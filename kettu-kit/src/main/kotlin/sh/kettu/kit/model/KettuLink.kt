package sh.kettu.kit.model

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.net.URI
import java.net.URLDecoder
import java.net.URLEncoder
import java.nio.charset.StandardCharsets
import java.util.Base64
import java.util.Locale

/** Parsed draft carried by a `kettu://provider/import` deep link. */
data class ProviderImportLink(
    val presetId: String? = null,
    val routeId: String? = null,
    val name: String? = null,
    val baseUrl: String? = null,
    val endpoints: ProviderEndpoints? = null,
    val authKind: ProviderAuthKind? = null,
    val headers: Map<String, String>? = null,
    val models: List<String>? = null,
    val apiKey: String? = null,
    val currency: String? = null,
) {
    /** Avoids ever leaking embedded API keys into logs or crash reports. */
    override fun toString(): String =
        "ProviderImportLink(presetId=$presetId, routeId=$routeId, name=$name, baseUrl=$baseUrl, " +
            "endpoints=$endpoints, authKind=$authKind, headers=${headers?.keys}, " +
            "modelsCount=${models?.size ?: 0}, hasApiKey=${!apiKey.isNullOrEmpty()}, currency=$currency)"
}

/**
 * Platform-independent parser for `kettu://` deep links and in-thread artifact/session URIs.
 *
 * Aligns with desktop's `kettu://artifact/<id>` location format (`/page/<id>`, `/frame/<id>`,
 * `/file/<path>`, `/section/<slug>[/<n>[-<slug>]]`, `/slide/<n>[-<slug>]`, `/range/<sheet>/<range>`)
 * and dispatches strictly by exact host (`artifact`, `session`, `provider`), producing structured
 * reasons for invalid links.
 */
sealed class KettuLink {
    /** Link to an artifact and an optional sub-location inside it. */
    data class Artifact(
        val artifactId: String,
        val place: Place? = null,
    ) : KettuLink() {
        sealed class Place {
            data class Page(val id: String) : Place()
            data class Frame(val id: String) : Place()
            data class File(val path: String) : Place()
            data class Section(
                val slug: String,
                val paragraphNumber: Int? = null,
                val paragraphSlug: String? = null,
            ) : Place()

            data class Slide(val number: Int, val slug: String? = null) : Place()
            data class Range(val sheet: String, val range: String) : Place()

            /** Encodes this sub-location as a canonical relative path for route state persistence. */
            fun toPathString(): String = when (this) {
                is Page -> "page/$id"
                is Frame -> "frame/$id"
                is File -> "file/" + path.split('/').joinToString("/") { encodeSegment(it) }
                is Section -> buildString {
                    append("section/")
                    append(encodeSegment(slug))
                    if (paragraphNumber != null) {
                        append('/')
                        append(formatNumbered(paragraphNumber, paragraphSlug))
                    }
                }
                is Slide -> "slide/${formatNumbered(number, slug)}"
                is Range -> "range/${encodeSegment(sheet)}/$range"
            }
        }
    }

    /** Link to a session (`kettu://session/<sessionId>` or `kettu://session/<hostId>/<sessionId>`). */
    data class Session(
        val sessionId: String,
        val hostId: String? = null,
    ) : KettuLink()

    /** Deep link importing a model provider preset or custom endpoint (`kettu://provider/import?...`). */
    data class ProviderImport(
        val draft: ProviderImportLink,
    ) : KettuLink()

    /** Recognized `kettu://` URI whose route, identifier, or sub-location is unsupported or malformed. */
    data class Invalid(
        val raw: String,
        val reason: InvalidReason,
    ) : KettuLink()

    enum class InvalidReason {
        UNKNOWN_ROUTE,
        INVALID_ARTIFACT_ID,
        INVALID_ARTIFACT_PLACE,
        INVALID_SESSION_ID,
        INVALID_PROVIDER_IMPORT,
    }

    companion object {
        const val SCHEME_PREFIX = "kettu://"

        private val ARTIFACT_ID_REGEX = Regex("""^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$""")
        private val SESSION_ID_REGEX = Regex("""^[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}$""")
        private val FRAME_ID_REGEX = Regex("""^[A-Za-z0-9_-]{1,64}$""")
        private val SLUG_REGEX = Regex("""^[\p{L}\p{N}_-]+$""")
        private val NUMBERED_REGEX = Regex("""^([1-9][0-9]{0,5})(?:-(.+))?$""")
        private val RANGE_REGEX = Regex("""^[A-Z]{1,3}[1-9][0-9]{0,6}(?::[A-Z]{1,3}[1-9][0-9]{0,6})?$""")
        private val NON_SLUG_CHARS_REGEX = Regex("""[^\p{L}\p{N}\s_-]""")
        private val SLUG_SPACES_REGEX = Regex("""[\s-]+""")

        private const val MAX_SLUG_CHARS = 120
        private const val MAX_SLIDE_NUMBER = 10_000
        private const val MAX_PARAGRAPH_NUMBER = 100_000
        private const val MAX_SHEET_NAME_CHARS = 120
        private const val MAX_PROVIDER_LINK_CHARS = 16_384
        private const val MAX_PROVIDER_URL_CHARS = 2_048
        private const val MAX_PROVIDER_NAME_CHARS = 80
        private const val MAX_PROVIDER_HEADERS = 16
        private const val MAX_PROVIDER_HEADER_NAME_CHARS = 64
        private const val MAX_PROVIDER_HEADER_VALUE_CHARS = 512
        private const val MAX_PROVIDER_MODELS = 200
        private const val MAX_PROVIDER_MODEL_ID_CHARS = 160
        private const val MAX_PROVIDER_KEY_BYTES = 16_384

        private val PROVIDER_ID_REGEX = Regex("""^[a-z0-9][a-z0-9_-]{0,63}$""")
        private val HEADER_NAME_REGEX = Regex("""^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$""")
        private val CURRENCY_REGEX = Regex("""^[A-Z]{3}$""")
        private val SENSITIVE_HEADER_NAME_REGEX = Regex(
            """(?:^|[_-])(?:api[_-]?key|apikey|token|secret|password|passwd|passphrase|credential|private[_-]?key|auth|authorization|bearer|cookie|set[_-]?cookie|proxy[_-]?authorization|session[_-]?key|gateway[_-]?key|access[_-]?key|client[_-]?secret|pat|jwt)(?:$|[_-])""",
            RegexOption.IGNORE_CASE,
        )

        /** Returns true when [raw] begins with the `kettu://` scheme and has no control characters. */
        fun isKettuUri(raw: String): Boolean {
            val trimmed = raw.trim()
            if (trimmed.length < SCHEME_PREFIX.length) return false
            if (trimmed.any { it == '\n' || it == '\r' || it == '\u0000' }) return false
            return trimmed.regionMatches(0, SCHEME_PREFIX, 0, SCHEME_PREFIX.length, ignoreCase = true)
        }

        /**
         * Parses a `kettu://` URI into a [KettuLink].
         * Returns `null` when [raw] does not use the `kettu://` scheme.
         */
        fun parse(raw: String): KettuLink? {
            val trimmed = raw.trim()
            if (!isKettuUri(trimmed)) return null

            val afterScheme = trimmed.substring(SCHEME_PREFIX.length)
            val hashIdx = afterScheme.indexOf('#')
            val beforeFragment = if (hashIdx >= 0) afterScheme.substring(0, hashIdx) else afterScheme
            val rawFragment = if (hashIdx >= 0) afterScheme.substring(hashIdx + 1) else null
            val queryIdx = beforeFragment.indexOf('?')
            val authorityAndPath = if (queryIdx >= 0) beforeFragment.substring(0, queryIdx) else beforeFragment
            val rawQuery = if (queryIdx >= 0) beforeFragment.substring(queryIdx + 1) else null

            val slashIdx = authorityAndPath.indexOf('/')
            val host = (if (slashIdx >= 0) authorityAndPath.substring(0, slashIdx) else authorityAndPath)
                .lowercase(Locale.ROOT)
            val path = if (slashIdx >= 0) authorityAndPath.substring(slashIdx) else ""

            return when (host) {
                "artifact" -> parseArtifact(trimmed, path)
                "session" -> parseSession(trimmed, path)
                "provider" -> parseProvider(trimmed, path, rawQuery, rawFragment)
                else -> Invalid(trimmed, InvalidReason.UNKNOWN_ROUTE)
            }
        }

        /** Parses a serialized [Artifact.Place.toPathString] back into an [Artifact.Place]. */
        fun parseArtifactPlace(serialized: String?): Artifact.Place? {
            if (serialized.isNullOrBlank()) return null
            val parts = serialized.trimStart('/').trimEnd('/').split('/')
            return parsePlaceParts(parts)
        }

        /**
         * Produces a lowercase hyphen-separated heading slug aligned with desktop `headingSlug`,
         * falling back to `"section"` when no letters or digits remain.
         */
        fun headingSlug(heading: String): String {
            val cleaned = NON_SLUG_CHARS_REGEX
                .replace(heading.lowercase(Locale.ROOT), "")
                .trim()
                .let { SLUG_SPACES_REGEX.replace(it, "-") }
            val limited = limitCodePoints(cleaned, MAX_SLUG_CHARS).trimEnd('-')
            return limited.ifEmpty { "section" }
        }

        /**
         * Finds the 0-based slide index for [place] in [slides], preferring a matching title slug
         * nearest to the requested 1-based slide number and falling back to the 1-based number.
         */
        fun resolveSlideIndex(slides: List<Slide>, place: Artifact.Place.Slide): Int? {
            if (slides.isEmpty()) return null
            val targetNumber = place.number
            val slug = place.slug
            if (slug != null) {
                val matching = slides.indices.filter { idx ->
                    val title = slideTitle(slides[idx])?.takeIf { it.isNotBlank() } ?: return@filter false
                    headingSlug(title) == slug
                }
                if (matching.isNotEmpty()) {
                    return matching.minByOrNull { idx -> kotlin.math.abs((idx + 1) - targetNumber) }
                }
            }
            val byNumber = targetNumber - 1
            return byNumber.takeIf { it in slides.indices }
        }

        private fun slideTitle(slide: Slide): String? = when (val layout = slide.layout) {
            is Slide.Layout.Title -> layout.title
            is Slide.Layout.Section -> layout.title
            is Slide.Layout.Bullets -> layout.title
            is Slide.Layout.TwoColumn -> layout.title
            is Slide.Layout.Image -> layout.title
            is Slide.Layout.Stats -> layout.title
            is Slide.Layout.Table -> layout.title
            is Slide.Layout.Quote -> null
            Slide.Layout.Blank -> slide.elements
                .filterIsInstance<SlideElement.Text>()
                .firstOrNull { it.role == "title" }
                ?.text
        }

        private fun parseArtifact(raw: String, path: String): KettuLink {
            val trimmedPath = path.removePrefix("/").removeSuffix("/")
            if (trimmedPath.isEmpty()) {
                return Invalid(raw, InvalidReason.INVALID_ARTIFACT_ID)
            }
            val parts = trimmedPath.split('/')
            val rawId = parts[0]
            if (!ARTIFACT_ID_REGEX.matches(rawId)) {
                return Invalid(raw, InvalidReason.INVALID_ARTIFACT_ID)
            }
            if (parts.size == 1) {
                return Artifact(artifactId = rawId, place = null)
            }
            val place = parsePlaceParts(parts.drop(1))
                ?: return Invalid(raw, InvalidReason.INVALID_ARTIFACT_PLACE)
            return Artifact(artifactId = rawId, place = place)
        }

        private fun parsePlaceParts(parts: List<String>): Artifact.Place? {
            if (parts.size < 2) return null
            val kind = parts[0]
            if (kind == "file" && parts.size >= 2) {
                val decodedSegments = ArrayList<String>(parts.size - 1)
                for (segment in parts.drop(1)) {
                    val decoded = LocalFileLink.percentDecode(segment) ?: return null
                    if (decoded.isEmpty()) return null
                    decodedSegments.add(decoded)
                }
                val filePath = decodedSegments.joinToString("/")
                return if (ArtifactPaths.pathProblem(filePath) == null && ArtifactPaths.isHtml(filePath)) {
                    Artifact.Place.File(filePath)
                } else {
                    null
                }
            }
            if (kind == "range" && parts.size == 3) {
                val sheet = LocalFileLink.percentDecode(parts[1]) ?: return null
                val range = parts[2]
                return if (isValidSheetName(sheet) && RANGE_REGEX.matches(range)) {
                    Artifact.Place.Range(sheet = sheet, range = range)
                } else {
                    null
                }
            }
            if (kind == "section" && parts.size == 3) {
                val slug = LocalFileLink.percentDecode(parts[1]) ?: return null
                val paragraphRaw = LocalFileLink.percentDecode(parts[2]) ?: return null
                val numbered = readNumbered(paragraphRaw, MAX_PARAGRAPH_NUMBER) ?: return null
                return if (isValidSlug(slug)) {
                    Artifact.Place.Section(
                        slug = slug,
                        paragraphNumber = numbered.first,
                        paragraphSlug = numbered.second,
                    )
                } else {
                    null
                }
            }
            if (parts.size != 2) return null
            val value = LocalFileLink.percentDecode(parts[1]) ?: return null
            return when (kind) {
                "page" -> if (FRAME_ID_REGEX.matches(value)) Artifact.Place.Page(value) else null
                "frame" -> if (FRAME_ID_REGEX.matches(value)) Artifact.Place.Frame(value) else null
                "section" -> if (isValidSlug(value)) Artifact.Place.Section(slug = value) else null
                "slide" -> readNumbered(value, MAX_SLIDE_NUMBER)?.let { (num, slug) ->
                    Artifact.Place.Slide(number = num, slug = slug)
                }
                else -> null
            }
        }

        private fun parseSession(raw: String, path: String): KettuLink {
            val trimmedPath = path.removePrefix("/").removeSuffix("/")
            if (trimmedPath.isEmpty()) {
                return Invalid(raw, InvalidReason.INVALID_SESSION_ID)
            }
            val parts = trimmedPath.split('/')
            return when (parts.size) {
                1 -> {
                    val sessionId = LocalFileLink.percentDecode(parts[0])
                    if (sessionId != null && SESSION_ID_REGEX.matches(sessionId)) {
                        Session(sessionId = sessionId, hostId = null)
                    } else {
                        Invalid(raw, InvalidReason.INVALID_SESSION_ID)
                    }
                }
                2 -> {
                    val hostId = LocalFileLink.percentDecode(parts[0])
                    val sessionId = LocalFileLink.percentDecode(parts[1])
                    if (
                        hostId != null &&
                        sessionId != null &&
                        SESSION_ID_REGEX.matches(hostId) &&
                        SESSION_ID_REGEX.matches(sessionId)
                    ) {
                        Session(sessionId = sessionId, hostId = hostId)
                    } else {
                        Invalid(raw, InvalidReason.INVALID_SESSION_ID)
                    }
                }
                else -> Invalid(raw, InvalidReason.INVALID_SESSION_ID)
            }
        }

        private fun isValidSlug(value: String): Boolean {
            if (value.isEmpty()) return false
            if (value.codePointCount(0, value.length) > MAX_SLUG_CHARS) return false
            return SLUG_REGEX.matches(value)
        }

        private fun isValidSheetName(name: String): Boolean {
            if (name.isEmpty() || name.length > MAX_SHEET_NAME_CHARS) return false
            return name.none { it.code < 0x20 || it.code == 0x7F || it == '/' || it == '\\' }
        }

        private fun readNumbered(value: String, max: Int): Pair<Int, String?>? {
            val match = NUMBERED_REGEX.matchEntire(value) ?: return null
            val number = match.groupValues[1].toIntOrNull() ?: return null
            if (number !in 1..max) return null
            val slug = match.groupValues[2].takeIf { it.isNotEmpty() }
            if (slug != null && !isValidSlug(slug)) return null
            return number to slug
        }

        private fun formatNumbered(number: Int, slug: String?): String =
            if (slug.isNullOrEmpty()) number.toString() else "$number-${encodeSegment(slug)}"

        private fun encodeSegment(segment: String): String =
            URLEncoder.encode(segment, StandardCharsets.UTF_8.name()).replace("+", "%20")

        private fun parseProvider(
            raw: String,
            path: String,
            rawQuery: String?,
            rawFragment: String?,
        ): KettuLink {
            val normalizedPath = path.lowercase(Locale.ROOT).trimEnd('/')
            if (normalizedPath != "/import") {
                return Invalid(raw, InvalidReason.UNKNOWN_ROUTE)
            }
            if (raw.length > MAX_PROVIDER_LINK_CHARS || hasControlChars(raw)) {
                return Invalid(raw, InvalidReason.INVALID_PROVIDER_IMPORT)
            }
            val query = parseQueryParams(rawQuery)
            val fragment = parseFragmentParams(rawFragment)

            var dataObj: JsonObject? = null
            val dataRaw = query["data"]?.trim()
            if (!dataRaw.isNullOrEmpty()) {
                val decoded = decodeBase64UrlUtf8(dataRaw)
                    ?: return Invalid(raw, InvalidReason.INVALID_PROVIDER_IMPORT)
                val parsed = runCatching { ModelJson.parseToJsonElement(decoded) as? JsonObject }.getOrNull()
                    ?: return Invalid(raw, InvalidReason.INVALID_PROVIDER_IMPORT)
                dataObj = parsed
            }

            fun pickStr(queryKeys: List<String>, dataKeys: List<String> = queryKeys): String? {
                for (key in queryKeys) {
                    val v = query[key]?.trim()
                    if (!v.isNullOrEmpty()) return v
                }
                val d = dataObj ?: return null
                for (key in dataKeys) {
                    val v = (d[key] as? JsonPrimitive)?.takeIf { it.isString }?.content?.trim()
                    if (!v.isNullOrEmpty()) return v
                }
                return null
            }

            val rawPreset = pickStr(listOf("preset", "presetId"))
            val presetId = if (rawPreset != null) {
                val normalized = rawPreset.lowercase(Locale.ROOT)
                if (!PROVIDER_ID_REGEX.matches(normalized)) {
                    return Invalid(raw, InvalidReason.INVALID_PROVIDER_IMPORT)
                }
                normalized
            } else {
                null
            }

            val rawRoute = pickStr(listOf("route", "routeId"))
            val routeId = if (rawRoute != null) {
                val normalized = rawRoute.lowercase(Locale.ROOT)
                if (!PROVIDER_ID_REGEX.matches(normalized)) {
                    return Invalid(raw, InvalidReason.INVALID_PROVIDER_IMPORT)
                }
                normalized
            } else {
                null
            }

            val name = sanitizeProviderName(pickStr(listOf("name")))
            val currency = sanitizeCurrency(pickStr(listOf("currency")))

            val rawAuth = pickStr(listOf("auth", "authKind"))
            val authKind = if (rawAuth != null) {
                when (rawAuth.lowercase(Locale.ROOT)) {
                    "bearer" -> ProviderAuthKind.BEARER
                    "x-api-key" -> ProviderAuthKind.X_API_KEY
                    "none" -> ProviderAuthKind.NONE
                    else -> return Invalid(raw, InvalidReason.INVALID_PROVIDER_IMPORT)
                }
            } else {
                null
            }

            val rawBaseUrl = pickStr(listOf("baseUrl", "base_url", "url"))
            val baseUrl = if (rawBaseUrl != null) {
                validateProviderHttpUrl(rawBaseUrl)
                    ?: return Invalid(raw, InvalidReason.INVALID_PROVIDER_IMPORT)
            } else {
                null
            }

            val dataEndpoints = dataObj?.get("endpoints") as? JsonObject
            fun pickEndpoint(aliases: List<String>): String? {
                for (alias in aliases) {
                    val qVal = query[alias]?.trim()
                    if (!qVal.isNullOrEmpty()) return qVal
                }
                if (dataEndpoints != null) {
                    for (alias in aliases) {
                        val dVal = (dataEndpoints[alias] as? JsonPrimitive)?.takeIf { it.isString }?.content?.trim()
                        if (!dVal.isNullOrEmpty()) return dVal
                    }
                }
                if (dataObj != null) {
                    for (alias in aliases) {
                        val dVal = (dataObj[alias] as? JsonPrimitive)?.takeIf { it.isString }?.content?.trim()
                        if (!dVal.isNullOrEmpty()) return dVal
                    }
                }
                return null
            }

            val anthropic = pickEndpoint(listOf("anthropic"))?.let {
                validateProviderHttpUrl(it) ?: return Invalid(raw, InvalidReason.INVALID_PROVIDER_IMPORT)
            }
            val chat = pickEndpoint(listOf("chat", "openai"))?.let {
                validateProviderHttpUrl(it) ?: return Invalid(raw, InvalidReason.INVALID_PROVIDER_IMPORT)
            }
            val responses = pickEndpoint(listOf("responses"))?.let {
                validateProviderHttpUrl(it) ?: return Invalid(raw, InvalidReason.INVALID_PROVIDER_IMPORT)
            }
            val gemini = pickEndpoint(listOf("gemini"))?.let {
                validateProviderHttpUrl(it) ?: return Invalid(raw, InvalidReason.INVALID_PROVIDER_IMPORT)
            }
            val endpoints = if (anthropic != null || chat != null || responses != null || gemini != null) {
                ProviderEndpoints(
                    anthropic = anthropic,
                    chat = chat,
                    responses = responses,
                    gemini = gemini,
                )
            } else {
                null
            }

            var headers = sanitizeHeaders(dataObj?.get("headers") as? JsonObject)
            val rawHeadersQuery = query["headers"]?.trim()
            if (!rawHeadersQuery.isNullOrEmpty()) {
                val parsedHeaders = runCatching { ModelJson.parseToJsonElement(rawHeadersQuery) as? JsonObject }.getOrNull()
                    ?: return Invalid(raw, InvalidReason.INVALID_PROVIDER_IMPORT)
                val queryHeaders = sanitizeHeaders(parsedHeaders)
                if (queryHeaders != null) {
                    headers = (headers ?: emptyMap()) + queryHeaders
                }
            }

            val modelsQuery = query["models"]
            val models = if (modelsQuery != null && modelsQuery.trim().isNotEmpty()) {
                sanitizeModelsList(modelsQuery.split(','))
            } else {
                val rawModels = dataObj?.get("models")
                when (rawModels) {
                    is JsonPrimitive -> if (rawModels.isString) sanitizeModelsList(rawModels.content.split(',')) else null
                    is JsonArray -> sanitizeModelsList(rawModels.mapNotNull { (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content })
                    else -> null
                }
            }

            val fragmentKey = fragment["key"] ?: fragment["apiKey"] ?: fragment["api_key"]
            val queryKey = query["key"] ?: query["apiKey"] ?: query["api_key"]
            val dataKey = dataObj?.let { d ->
                listOf("key", "apiKey", "api_key").firstNotNullOfOrNull { k ->
                    (d[k] as? JsonPrimitive)?.takeIf { it.isString }?.content?.trim()?.takeIf { it.isNotEmpty() }
                }
            }
            val apiKey = sanitizeApiKey(fragmentKey ?: queryKey ?: dataKey)

            if (presetId == null && baseUrl == null && endpoints == null) {
                return Invalid(raw, InvalidReason.INVALID_PROVIDER_IMPORT)
            }

            return ProviderImport(
                ProviderImportLink(
                    presetId = presetId,
                    routeId = routeId,
                    name = name,
                    baseUrl = baseUrl,
                    endpoints = endpoints,
                    authKind = authKind,
                    headers = headers,
                    models = models,
                    apiKey = apiKey,
                    currency = currency,
                ),
            )
        }

        private fun parseQueryParams(rawQuery: String?): Map<String, String> {
            if (rawQuery.isNullOrEmpty()) return emptyMap()
            val out = LinkedHashMap<String, String>()
            for (part in rawQuery.split('&')) {
                if (part.isEmpty()) continue
                val eq = part.indexOf('=')
                val rawKey = if (eq >= 0) part.substring(0, eq) else part
                val rawVal = if (eq >= 0) part.substring(eq + 1) else ""
                val key = runCatching { URLDecoder.decode(rawKey, StandardCharsets.UTF_8.name()) }.getOrDefault(rawKey).trim()
                val value = runCatching { URLDecoder.decode(rawVal, StandardCharsets.UTF_8.name()) }.getOrDefault(rawVal)
                if (key.isNotEmpty() && key !in out) {
                    out[key] = value
                }
            }
            return out
        }

        /** Parses fragment `a=b&c=d` without converting `+` to spaces so raw API keys stay intact. */
        private fun parseFragmentParams(rawFragment: String?): Map<String, String> {
            if (rawFragment.isNullOrEmpty()) return emptyMap()
            val out = LinkedHashMap<String, String>()
            for (part in rawFragment.split('&')) {
                val eq = part.indexOf('=')
                if (eq <= 0) continue
                val rawKey = part.substring(0, eq)
                val rawVal = part.substring(eq + 1)
                val key = (LocalFileLink.percentDecode(rawKey) ?: rawKey).trim()
                val value = LocalFileLink.percentDecode(rawVal) ?: rawVal
                if (key.isNotEmpty()) out[key] = value
            }
            return out
        }

        private fun decodeBase64UrlUtf8(encoded: String): String? {
            val compact = encoded.replace(Regex("\\s+"), "")
            if (compact.isEmpty()) return null
            val standard = compact.replace('-', '+').replace('_', '/')
            val rem = standard.length % 4
            if (rem == 1) return null
            val padded = if (rem == 0) standard else standard + "=".repeat(4 - rem)
            return runCatching {
                val bytes = Base64.getDecoder().decode(padded)
                val decoder = StandardCharsets.UTF_8.newDecoder()
                decoder.decode(java.nio.ByteBuffer.wrap(bytes)).toString()
            }.getOrNull()
        }

        private fun hasControlChars(value: String): Boolean =
            value.any { it.code <= 0x1F || it.code == 0x7F }

        private fun validateProviderHttpUrl(raw: String): String? {
            val trimmed = raw.trim()
            if (trimmed.isEmpty() || trimmed.length > MAX_PROVIDER_URL_CHARS || hasControlChars(trimmed)) return null
            val uri = runCatching { URI(trimmed) }.getOrNull() ?: return null
            val scheme = uri.scheme?.lowercase(Locale.ROOT)
            if (scheme != "http" && scheme != "https") return null
            if (uri.host.isNullOrBlank()) return null
            if (!uri.rawUserInfo.isNullOrEmpty()) return null
            return trimmed.trimEnd('/')
        }

        private fun sanitizeProviderName(raw: String?): String? {
            if (raw == null) return null
            val cleaned = raw.filter { it.code > 0x1F && it.code != 0x7F }.trim()
            return cleaned.takeIf { it.isNotEmpty() }?.take(MAX_PROVIDER_NAME_CHARS)
        }

        private fun sanitizeCurrency(raw: String?): String? {
            val upper = raw?.trim()?.uppercase(Locale.ROOT) ?: return null
            return upper.takeIf { CURRENCY_REGEX.matches(it) }
        }

        private fun sanitizeApiKey(raw: String?): String? {
            val trimmed = raw?.trim() ?: return null
            if (trimmed.isEmpty() || hasControlChars(trimmed)) return null
            if (trimmed.toByteArray(StandardCharsets.UTF_8).size > MAX_PROVIDER_KEY_BYTES) return null
            return trimmed
        }

        private fun sanitizeHeaders(obj: JsonObject?): Map<String, String>? {
            if (obj == null) return null
            val out = LinkedHashMap<String, String>()
            for ((rawName, rawValue) in obj) {
                if (out.size >= MAX_PROVIDER_HEADERS) break
                val valueStr = (rawValue as? JsonPrimitive)?.takeIf { it.isString }?.content ?: continue
                val name = rawName.trim()
                val value = valueStr.trim()
                if (name.isEmpty() || value.isEmpty()) continue
                if (name.length > MAX_PROVIDER_HEADER_NAME_CHARS || value.length > MAX_PROVIDER_HEADER_VALUE_CHARS) continue
                if (!HEADER_NAME_REGEX.matches(name) || hasControlChars(value)) continue
                if (SENSITIVE_HEADER_NAME_REGEX.containsMatchIn(name)) continue
                out[name] = value
            }
            return out.takeIf { it.isNotEmpty() }
        }

        private fun sanitizeModelsList(items: List<String>): List<String>? {
            val seen = LinkedHashSet<String>()
            for (item in items) {
                val id = item.trim()
                if (id.isEmpty() || id.length > MAX_PROVIDER_MODEL_ID_CHARS || hasControlChars(id)) continue
                seen.add(id)
                if (seen.size >= MAX_PROVIDER_MODELS) break
            }
            return seen.toList().takeIf { it.isNotEmpty() }
        }

        private fun limitCodePoints(text: String, maxCodePoints: Int): String {
            if (text.codePointCount(0, text.length) <= maxCodePoints) return text
            val endOffset = text.offsetByCodePoints(0, maxCodePoints)
            return text.substring(0, endOffset)
        }
    }
}
