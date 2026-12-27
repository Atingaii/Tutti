package sh.kettu.kit.model

import java.net.URI
import java.util.Locale

/**
 * Resolved prefill state for an incoming `kettu://provider/import` link checked against the host's
 * preset catalog.
 *
 * Official preset identity (`verifiedPreset`) is retained only when every endpoint supplied by the
 * link strictly matches the preset's official origins (scheme, host, and port).
 */
data class ResolvedProviderImport(
    val verifiedPreset: ProviderPreset?,
    val matchedRoute: ProviderPresetRoute? = null,
    val mismatchedPreset: ProviderPreset? = null,
    val unknownPresetId: String? = null,
    val name: String,
    val endpoints: ProviderEndpoints,
    val authKind: ProviderAuthKind,
    val headers: Map<String, String>?,
    val models: List<ProviderModel>,
    val apiKey: String,
    val currency: String?,
)

/** Live assessment of configured endpoints against official presets and transport security. */
data class ProviderEndpointAssessment(
    val endpointUrls: List<String>,
    val targetHosts: List<String>,
    val mismatchedPreset: ProviderPreset?,
    val expectedOfficialHosts: List<String>,
    val matchesPresetOrigins: Boolean,
    val preservesPresetIdentity: Boolean,
    val unencryptedHttpUrls: List<String>,
) {
    val hasPresetMismatch: Boolean get() = mismatchedPreset != null
    val hasUnencryptedHttp: Boolean get() = unencryptedHttpUrls.isNotEmpty()
}

/**
 * Security checks for `kettu://provider/import` drafts and provider endpoint configuration:
 * - verifies whether endpoints belong to an official preset's origins before granting preset identity,
 * - flags mismatches when an official preset ID or name is paired with non-official addresses,
 * - detects non-loopback plaintext `http://` endpoints.
 */
object ProviderImportGuard {

    /** Resolves [draft] against [presets] without granting preset identity to mismatched endpoints. */
    fun resolveImport(
        draft: ProviderImportLink,
        presets: List<ProviderPreset>,
    ): ResolvedProviderImport {
        val suppliedEndpoints = ProviderEndpoints(
            anthropic = draft.endpoints?.anthropic?.trim()?.takeIf { it.isNotEmpty() },
            chat = (draft.endpoints?.chat ?: draft.baseUrl)?.trim()?.takeIf { it.isNotEmpty() },
            responses = draft.endpoints?.responses?.trim()?.takeIf { it.isNotEmpty() },
            gemini = draft.endpoints?.gemini?.trim()?.takeIf { it.isNotEmpty() },
        )
        val suppliedUrls = collectUrls(suppliedEndpoints, extraBaseUrl = draft.baseUrl)

        val claimedById = draft.presetId?.trim()?.takeIf { it.isNotEmpty() }?.let { pid ->
            presets.firstOrNull { it.id.equals(pid, ignoreCase = true) }
        }
        val claimedByName = draft.name?.trim()?.takeIf { it.isNotEmpty() }?.let { n ->
            findPresetByName(n, presets)
        }
        val claimed = claimedById ?: claimedByName

        if (claimed != null) {
            val officialOrigins = presetOfficialOrigins(claimed)
            val allMatchOfficial = suppliedUrls.isEmpty() ||
                (officialOrigins.isNotEmpty() && suppliedUrls.all { normalizedOrigin(it) in officialOrigins })
            if (allMatchOfficial) {
                val matchedRoute = matchPresetRoute(claimed, draft, suppliedUrls)
                val baseEndpoints = matchedRoute?.endpoints ?: claimed.endpoints
                val effectiveEndpoints = ProviderEndpoints(
                    anthropic = suppliedEndpoints.anthropic ?: baseEndpoints.anthropic,
                    chat = suppliedEndpoints.chat ?: baseEndpoints.chat,
                    responses = suppliedEndpoints.responses ?: baseEndpoints.responses,
                    gemini = suppliedEndpoints.gemini ?: baseEndpoints.gemini,
                )
                val models = buildImportedModels(draft.models, claimed)
                return ResolvedProviderImport(
                    verifiedPreset = claimed,
                    matchedRoute = matchedRoute,
                    mismatchedPreset = null,
                    unknownPresetId = null,
                    name = draft.name ?: claimed.name,
                    endpoints = effectiveEndpoints,
                    authKind = draft.authKind ?: claimed.authKind,
                    headers = mergeHeaders(claimed.headers, draft.headers),
                    models = models,
                    apiKey = draft.apiKey.orEmpty(),
                    currency = draft.currency ?: claimed.currency,
                )
            }

            // Endpoints diverge from the claimed official preset: keep the actual link URLs visible
            // for review, surface a mismatch warning, and drop preset identity.
            return ResolvedProviderImport(
                verifiedPreset = null,
                matchedRoute = null,
                mismatchedPreset = claimed,
                unknownPresetId = if (claimedById == null) draft.presetId else null,
                name = draft.name ?: claimed.name,
                endpoints = suppliedEndpoints,
                authKind = draft.authKind ?: ProviderAuthKind.BEARER,
                headers = draft.headers,
                models = buildImportedModels(draft.models, preset = null),
                apiKey = draft.apiKey.orEmpty(),
                currency = draft.currency,
            )
        }

        // No explicit preset matched: auto-match when every supplied URL uniquely belongs to one
        // non-loopback preset's official origins and auth kind does not conflict.
        if (draft.presetId == null && suppliedUrls.isNotEmpty()) {
            val matchedByOrigin = matchPresetByOrigins(suppliedUrls, draft.authKind, presets)
            if (matchedByOrigin != null) {
                val matchedRoute = matchPresetRoute(matchedByOrigin, draft, suppliedUrls)
                val baseEndpoints = matchedRoute?.endpoints ?: matchedByOrigin.endpoints
                val effectiveEndpoints = ProviderEndpoints(
                    anthropic = suppliedEndpoints.anthropic ?: baseEndpoints.anthropic,
                    chat = suppliedEndpoints.chat ?: baseEndpoints.chat,
                    responses = suppliedEndpoints.responses ?: baseEndpoints.responses,
                    gemini = suppliedEndpoints.gemini ?: baseEndpoints.gemini,
                )
                return ResolvedProviderImport(
                    verifiedPreset = matchedByOrigin,
                    matchedRoute = matchedRoute,
                    mismatchedPreset = null,
                    unknownPresetId = null,
                    name = draft.name ?: matchedByOrigin.name,
                    endpoints = effectiveEndpoints,
                    authKind = draft.authKind ?: matchedByOrigin.authKind,
                    headers = mergeHeaders(matchedByOrigin.headers, draft.headers),
                    models = buildImportedModels(draft.models, matchedByOrigin),
                    apiKey = draft.apiKey.orEmpty(),
                    currency = draft.currency ?: matchedByOrigin.currency,
                )
            }
        }

        val fallbackName = draft.name
            ?: suppliedUrls.firstNotNullOfOrNull { hostAndPort(it) }
            ?: ""
        return ResolvedProviderImport(
            verifiedPreset = null,
            matchedRoute = null,
            mismatchedPreset = null,
            unknownPresetId = draft.presetId,
            name = fallbackName,
            endpoints = suppliedEndpoints,
            authKind = draft.authKind ?: ProviderAuthKind.BEARER,
            headers = draft.headers,
            models = buildImportedModels(draft.models, preset = null),
            apiKey = draft.apiKey.orEmpty(),
            currency = draft.currency,
        )
    }

    /**
     * Evaluates current form values for preset-endpoint mismatch and non-loopback HTTP usage.
     *
     * When [fromImportLink] is false and the user picked a [ProviderPresetCategory.LOCAL] preset
     * (such as Ollama, LM Studio, or vLLM) by hand, LAN or custom local addresses keep the preset
     * identity without showing a mismatch warning; plain HTTP warnings still apply for non-loopback
     * addresses. Links ([fromImportLink] = true) apply the strict origin check to every preset.
     */
    fun assessEndpoints(
        selectedPreset: ProviderPreset?,
        claimedName: String,
        claimedPresetId: String?,
        endpoints: ProviderEndpoints,
        presets: List<ProviderPreset>,
        fromImportLink: Boolean = false,
    ): ProviderEndpointAssessment {
        val urls = collectUrls(endpoints)
        val hosts = urls.mapNotNull(::hostAndPort).distinct()
        val unencrypted = urls.filter(::isUnencryptedRemoteHttp)

        val referencePreset = selectedPreset
            ?: claimedPresetId?.trim()?.takeIf { it.isNotEmpty() }?.let { pid ->
                presets.firstOrNull { it.id.equals(pid, ignoreCase = true) }
            }
            ?: claimedName.trim().takeIf { it.isNotEmpty() }?.let { n ->
                findPresetByName(n, presets)
            }

        val officialOrigins = referencePreset?.let(::presetOfficialOrigins).orEmpty()
        val matchesOrigins = referencePreset != null &&
            officialOrigins.isNotEmpty() &&
            urls.isNotEmpty() &&
            urls.all { normalizedOrigin(it) in officialOrigins }

        val handPickedLocal = !fromImportLink &&
            referencePreset?.category == ProviderPresetCategory.LOCAL
        val preservesPresetIdentity = matchesOrigins || (handPickedLocal && urls.isNotEmpty())

        val mismatched = if (referencePreset != null && urls.isNotEmpty() && !preservesPresetIdentity) {
            referencePreset
        } else {
            null
        }
        val expectedHosts = mismatched?.let(::presetOfficialHosts).orEmpty()

        return ProviderEndpointAssessment(
            endpointUrls = urls,
            targetHosts = hosts,
            mismatchedPreset = mismatched,
            expectedOfficialHosts = expectedHosts,
            matchesPresetOrigins = matchesOrigins,
            preservesPresetIdentity = preservesPresetIdentity,
            unencryptedHttpUrls = unencrypted,
        )
    }

    /** Normalized `scheme://host[:port]` origin (omitting default 80/443 ports), or null if invalid. */
    fun normalizedOrigin(rawUrl: String): String? {
        val uri = parseHttpUri(rawUrl) ?: return null
        val scheme = uri.scheme.lowercase(Locale.ROOT)
        val host = uri.host.lowercase(Locale.ROOT)
        val defaultPort = if (scheme == "https") 443 else 80
        val port = uri.port
        return if (port == -1 || port == defaultPort) {
            "$scheme://$host"
        } else {
            "$scheme://$host:$port"
        }
    }

    /** `host[:port]` string (omitting default ports), or null if invalid. */
    fun hostAndPort(rawUrl: String): String? {
        val uri = parseHttpUri(rawUrl) ?: return null
        val scheme = uri.scheme.lowercase(Locale.ROOT)
        val host = uri.host.lowercase(Locale.ROOT)
        val defaultPort = if (scheme == "https") 443 else 80
        val port = uri.port
        return if (port == -1 || port == defaultPort) host else "$host:$port"
    }

    /** True when [rawUrl] uses `http://` targeting a non-loopback host. */
    fun isUnencryptedRemoteHttp(rawUrl: String): Boolean {
        val uri = parseHttpUri(rawUrl) ?: return false
        if (!uri.scheme.equals("http", ignoreCase = true)) return false
        return !isLoopbackHost(uri.host)
    }

    /** True for `localhost`, `127.0.0.0/8`, and IPv6 `::1`. */
    fun isLoopbackHost(rawHost: String): Boolean {
        val host = rawHost.trim().removePrefix("[").removeSuffix("]").lowercase(Locale.ROOT)
        if (host == "localhost" || host == "::1" || host == "0:0:0:0:0:0:0:1") return true
        val parts = host.split('.')
        if (parts.size == 4) {
            val octets = parts.map { part ->
                if (part.isEmpty() || part.length > 3 || !part.all(Char::isDigit)) return false
                part.toIntOrNull()?.takeIf { it in 0..255 } ?: return false
            }
            return octets[0] == 127
        }
        return false
    }

    /** All distinct normalized origins belonging to [preset]'s default and signed route endpoints. */
    fun presetOfficialOrigins(preset: ProviderPreset): Set<String> {
        val out = LinkedHashSet<String>()
        for (url in collectUrls(preset.endpoints)) {
            normalizedOrigin(url)?.let(out::add)
        }
        for (route in preset.routes) {
            for (url in collectUrls(route.endpoints)) {
                normalizedOrigin(url)?.let(out::add)
            }
        }
        return out
    }

    /** All distinct `host[:port]` values belonging to [preset]'s official endpoints. */
    fun presetOfficialHosts(preset: ProviderPreset): List<String> {
        val out = LinkedHashSet<String>()
        for (url in collectUrls(preset.endpoints)) {
            hostAndPort(url)?.let(out::add)
        }
        for (route in preset.routes) {
            for (url in collectUrls(route.endpoints)) {
                hostAndPort(url)?.let(out::add)
            }
        }
        return out.toList()
    }

    private fun parseHttpUri(rawUrl: String): URI? {
        val trimmed = rawUrl.trim()
        if (trimmed.isEmpty()) return null
        val uri = runCatching { URI(trimmed) }.getOrNull() ?: return null
        val scheme = uri.scheme?.lowercase(Locale.ROOT) ?: return null
        if (scheme != "http" && scheme != "https") return null
        if (uri.host.isNullOrBlank()) return null
        return uri
    }

    private fun collectUrls(endpoints: ProviderEndpoints, extraBaseUrl: String? = null): List<String> {
        val out = LinkedHashSet<String>()
        extraBaseUrl?.trim()?.takeIf { it.isNotEmpty() }?.let(out::add)
        for (proto in ProviderProtocol.entries) {
            endpoints.url(proto)?.let(out::add)
        }
        return out.toList()
    }

    private fun findPresetByName(name: String, presets: List<ProviderPreset>): ProviderPreset? {
        val trimmed = name.trim()
        if (trimmed.isEmpty()) return null
        return presets.firstOrNull { preset ->
            preset.name.equals(trimmed, ignoreCase = true) ||
                preset.id.equals(trimmed, ignoreCase = true) ||
                (!preset.zhName.isNullOrBlank() && preset.zhName.equals(trimmed, ignoreCase = true))
        }
    }

    private fun matchPresetByOrigins(
        urls: List<String>,
        authKind: ProviderAuthKind?,
        presets: List<ProviderPreset>,
    ): ProviderPreset? {
        val origins = urls.map { normalizedOrigin(it) ?: return null }
        if (urls.any { parseHttpUri(it)?.host?.let(::isLoopbackHost) == true }) return null

        val urlKeys = urls.map { normalizedUrlKey(it) ?: return null }
        val candidates = presets.filter { preset ->
            if (preset.category == ProviderPresetCategory.LOCAL) return@filter false
            if (authKind != null && authKind != preset.authKind) return@filter false
            val officialOrigins = presetOfficialOrigins(preset)
            officialOrigins.isNotEmpty() && origins.all { it in officialOrigins }
        }
        if (candidates.size == 1) return candidates.first()
        if (candidates.size > 1) {
            val exact = candidates.filter { preset ->
                val exactKeys = presetOfficialUrlKeys(preset)
                urlKeys.all { it in exactKeys }
            }
            if (exact.size == 1) return exact.first()
        }
        return null
    }

    private fun presetOfficialUrlKeys(preset: ProviderPreset): Set<String> {
        val out = LinkedHashSet<String>()
        for (url in collectUrls(preset.endpoints)) {
            normalizedUrlKey(url)?.let(out::add)
        }
        for (route in preset.routes) {
            for (url in collectUrls(route.endpoints)) {
                normalizedUrlKey(url)?.let(out::add)
            }
        }
        return out
    }

    private fun normalizedUrlKey(rawUrl: String): String? {
        val uri = parseHttpUri(rawUrl) ?: return null
        val origin = normalizedOrigin(rawUrl) ?: return null
        val path = uri.rawPath.orEmpty().trimEnd('/').ifEmpty { "/" }
        return if (uri.rawQuery.isNullOrEmpty()) "$origin$path" else "$origin$path?${uri.rawQuery}"
    }

    private fun matchPresetRoute(
        preset: ProviderPreset,
        draft: ProviderImportLink,
        suppliedUrls: List<String>,
    ): ProviderPresetRoute? {
        if (preset.routes.isEmpty()) return null
        if (!draft.routeId.isNullOrBlank()) {
            preset.routes.firstOrNull { it.id.equals(draft.routeId, ignoreCase = true) }?.let { return it }
        }
        val suppliedHosts = suppliedUrls.mapNotNull(::hostAndPort).toSet()
        if (suppliedHosts.isNotEmpty()) {
            for (route in preset.routes) {
                val routeHosts = collectUrls(route.endpoints).mapNotNull(::hostAndPort).toSet()
                if (routeHosts.any { it in suppliedHosts }) return route
            }
        }
        return null
    }

    private fun buildImportedModels(
        importedIds: List<String>?,
        preset: ProviderPreset?,
    ): List<ProviderModel> {
        if (!importedIds.isNullOrEmpty()) {
            return importedIds.map { id ->
                ProviderModel(id = id, enabled = true, source = ProviderModelSource.CUSTOM)
            }
        }
        return preset?.models?.map { pm ->
            pm.toProviderModel(enabled = pm.recommended != false)
        }.orEmpty()
    }

    private fun mergeHeaders(
        presetHeaders: Map<String, String>?,
        draftHeaders: Map<String, String>?,
    ): Map<String, String>? {
        val combined = LinkedHashMap<String, String>()
        presetHeaders?.let(combined::putAll)
        draftHeaders?.let(combined::putAll)
        return combined.takeIf { it.isNotEmpty() }
    }
}
