package sh.kettu.kit.model

import java.util.Locale
import kotlin.math.roundToInt
import kotlin.math.roundToLong

private const val CACHE_MINUTE_MS: Long = 60_000L
private const val CACHE_HOUR_MS: Long = 60L * CACHE_MINUTE_MS

private val GPT_VERSION_REGEX = Regex("""^(?:[^/]+/)?gpt-(\d+)(?:\.(\d+))?""", RegexOption.IGNORE_CASE)
private val CLAUDE_MODEL_REGEX = Regex("""^(?:[^/]+/)?claude-""", RegexOption.IGNORE_CASE)

/** Retention phase of a session's prompt cache relative to its expiry timestamp. */
enum class PromptCachePhase {
    WARM,
    ENDING,
    EXPIRED,
}

/** A session prompt cache whose retention lifetime and expiry timestamp are known. */
data class KnownPromptCacheExpiry(
    val lastRequestAtMs: Long,
    val ttlMs: Long,
    /** By the computer's clock, until [onPhoneClock]. */
    val expiresAtMs: Long,
    /** True when [ttlMs] comes from the provider's documented minimum rather than the agent transcript. */
    val estimate: Boolean,
) {
    /** Final countdown window before expiry: 5 minutes for >= 1 hour TTLs, else 1 minute. */
    val endingWindowMs: Long
        get() = if (ttlMs >= CACHE_HOUR_MS) 5L * CACHE_MINUTE_MS else CACHE_MINUTE_MS

    /** The same end by a phone's clock that is [clockOffsetMs] ahead of the computer's. */
    fun onPhoneClock(clockOffsetMs: Long): KnownPromptCacheExpiry =
        copy(expiresAtMs = expiresAtMs + clockOffsetMs)

    fun remainingMs(nowMs: Long): Long = (expiresAtMs - nowMs).coerceAtLeast(0L)

    /** Fraction of TTL remaining at [nowMs], clamped to `[0.0, 1.0]`. */
    fun remainingShare(nowMs: Long): Double =
        if (ttlMs > 0L) (remainingMs(nowMs).toDouble() / ttlMs.toDouble()).coerceIn(0.0, 1.0) else 0.0

    fun phaseAt(nowMs: Long): PromptCachePhase = when {
        nowMs >= expiresAtMs -> PromptCachePhase.EXPIRED
        expiresAtMs - nowMs <= endingWindowMs -> PromptCachePhase.ENDING
        else -> PromptCachePhase.WARM
    }
}

/** Measured prompt cache hit breakdown from either the latest completed request or session totals. */
data class PromptCacheHit(
    /** Epoch ms of the latest request when [source] is [Source.LAST_REQUEST], else null. */
    val atMs: Long?,
    val cacheRead: Long,
    val cacheWrite: Long?,
    val uncachedInput: Long,
    val totalInput: Long,
    /** Share of total input served from cache (`cacheRead / totalInput`), clamped to `[0.0, 1.0]`. */
    val share: Double,
    val source: Source,
) {
    enum class Source {
        LAST_REQUEST,
        SESSION_TOTALS,
    }

    /** Rounded whole-percent hit rate in `[0, 100]`. */
    val percent: Int
        get() = (share * 100.0).roundToInt().coerceIn(0, 100)
}

/** Combined prompt cache state for a session used by composer footer and Session Info surfaces. */
data class PromptCacheSnapshot(
    val expiry: KnownPromptCacheExpiry?,
    val hit: PromptCacheHit?,
    val drop: PromptCacheDrop?,
    /** Context tokens that would be re-read at full price once a timed cache expires. */
    val cachedContextTokens: Int,
) {
    /** True when the session carries at least a known TTL expiry or a valid cache hit rate. */
    val hasAnyData: Boolean
        get() = expiry != null || hit != null
}

/**
 * Computes prompt cache hit breakdown from a completed [LastRequest], matching desktop `cacheHitOf`.
 * Returns null while the request is still running (`output == null`), when input/cache-read counts
 * are missing or negative, or when total input is not positive.
 */
fun promptCacheHitOf(lastRequest: LastRequest?): PromptCacheHit? {
    if (
        lastRequest == null ||
        lastRequest.output == null ||
        lastRequest.input == null ||
        lastRequest.cacheRead == null
    ) {
        return null
    }
    val uncachedInput = lastRequest.input
    val cacheRead = lastRequest.cacheRead
    val cacheWrite = lastRequest.cacheWrite
    if (uncachedInput < 0L || cacheRead < 0L || (cacheWrite != null && cacheWrite < 0L)) {
        return null
    }
    val totalInput = uncachedInput + cacheRead + (cacheWrite ?: 0L)
    if (totalInput <= 0L) return null
    val atMs = lastRequest.at.takeIf { it.isFinite() && it > 0.0 }?.roundToLong()
    val share = (cacheRead.toDouble() / totalInput.toDouble()).coerceIn(0.0, 1.0)
    return PromptCacheHit(
        atMs = atMs,
        cacheRead = cacheRead,
        cacheWrite = cacheWrite,
        uncachedInput = uncachedInput,
        totalInput = totalInput,
        share = share,
        source = PromptCacheHit.Source.LAST_REQUEST,
    )
}

/**
 * Computes prompt cache hit breakdown from cumulative [TokenTotals] as a fallback when no
 * ephemeral [LastRequest] is available (for example after reopening a session).
 */
fun promptCacheHitOf(tokens: TokenTotals?): PromptCacheHit? {
    if (tokens == null || tokens.cacheRead == null) return null
    val uncachedInput = tokens.input
    val cacheRead = tokens.cacheRead
    val cacheWrite = tokens.cacheWrite
    if (uncachedInput < 0L || cacheRead < 0L || (cacheWrite != null && cacheWrite < 0L)) {
        return null
    }
    val totalInput = uncachedInput + cacheRead + (cacheWrite ?: 0L)
    if (totalInput <= 0L) return null
    val share = (cacheRead.toDouble() / totalInput.toDouble()).coerceIn(0.0, 1.0)
    return PromptCacheHit(
        atMs = null,
        cacheRead = cacheRead,
        cacheWrite = cacheWrite,
        uncachedInput = uncachedInput,
        totalInput = totalInput,
        share = share,
        source = PromptCacheHit.Source.SESSION_TOTALS,
    )
}

/**
 * Resolves the best available cache hit breakdown for [session], preferring [SessionView.lastRequest]
 * and falling back to [SessionUsage.tokens] when `lastRequest` is absent or incomplete.
 */
fun resolvePromptCacheHit(session: SessionView?): PromptCacheHit? {
    if (session == null) return null
    return promptCacheHitOf(session.lastRequest) ?: promptCacheHitOf(session.usage?.tokens)
}

private fun isGpt55OrLater(model: String): Boolean {
    val match = GPT_VERSION_REGEX.find(model) ?: return false
    val major = match.groupValues[1].toIntOrNull() ?: return false
    val minor = match.groupValues[2].toIntOrNull() ?: 0
    return major > 5 || (major == 5 && minor >= 5)
}

private fun documentedCacheTtlMs(provider: String?, model: String?): Long? = when (provider) {
    "anthropic" -> 5L * CACHE_MINUTE_MS
    "openai" -> if (model != null && isGpt55OrLater(model)) 30L * CACHE_MINUTE_MS else 5L * CACHE_MINUTE_MS
    else -> null
}

private fun cacheProviderOf(
    agentId: String,
    model: String?,
    account: AgentAccount?,
): String? = when (harnessOf(agentId)) {
    "codex" -> if (account?.kind == "account" || account?.kind == "api_key") "openai" else null
    "antigravity" -> if (model != null && CLAUDE_MODEL_REGEX.containsMatchIn(model)) "anthropic" else null
    "opencode" -> {
        val slash = model?.indexOf('/') ?: -1
        if (slash > 0) model!!.substring(0, slash).lowercase(Locale.ROOT) else null
    }
    else -> null
}

/**
 * Resolves a known prompt cache expiry from explicit host metadata or provider-documented minimum
 * retention, matching desktop `knownExpiry(expiryOf(...))`.
 */
fun knownPromptCacheExpiry(
    agentId: String?,
    cache: PromptCache?,
    model: String?,
    account: AgentAccount?,
): KnownPromptCacheExpiry? {
    if (agentId.isNullOrBlank() || cache == null) return null
    if (!cache.lastRequestAt.isFinite() || cache.lastRequestAt <= 0.0) return null
    val lastRequestAtMs = cache.lastRequestAt.roundToLong()
    val explicitTtl = cache.ttl
    if (explicitTtl != null) {
        if (!explicitTtl.isFinite() || explicitTtl <= 0.0) return null
        val ttlMs = explicitTtl.roundToLong()
        return KnownPromptCacheExpiry(
            lastRequestAtMs = lastRequestAtMs,
            ttlMs = ttlMs,
            expiresAtMs = lastRequestAtMs + ttlMs,
            estimate = false,
        )
    }
    val documented = documentedCacheTtlMs(cacheProviderOf(agentId, model, account), model)
        ?: return null
    return KnownPromptCacheExpiry(
        lastRequestAtMs = lastRequestAtMs,
        ttlMs = documented,
        expiresAtMs = lastRequestAtMs + documented,
        estimate = true,
    )
}

/**
 * Resolves the session's known prompt cache expiry, matching desktop `knownExpiry(cacheExpiry(...))`.
 * Returns null when the host has not reported a cache timestamp or no TTL can be determined.
 */
fun knownPromptCacheExpiry(
    session: SessionView?,
    account: AgentAccount?,
): KnownPromptCacheExpiry? = knownPromptCacheExpiry(
    session = session,
    summary = null,
    account = account,
)

/**
 * Resolves the session's known prompt cache expiry, falling back to [SessionSummary.cache] and
 * [SessionSummary.model] when [SessionView] has not yet populated them.
 */
fun knownPromptCacheExpiry(
    session: SessionView?,
    summary: SessionSummary?,
    account: AgentAccount?,
): KnownPromptCacheExpiry? {
    val agentId = session?.agentId ?: summary?.agentId ?: return null
    val cache = session?.usage?.cache ?: summary?.cache ?: return null
    val modelFromConfig = (
        session?.config
            ?.firstOrNull { it.category == ConfigOption.Category.MODEL }
            ?.value as? ConfigValue.Text
        )?.value
    val model = modelFromConfig ?: summary?.model
    return knownPromptCacheExpiry(
        agentId = agentId,
        cache = cache,
        model = model,
        account = account,
    )
}

/**
 * Resolves the unified [PromptCacheSnapshot] for a session view, optional summary, and agent account.
 * Its expiry is by the clock of a phone that is [clockOffsetMs] ahead of the computer's.
 */
fun resolvePromptCacheSnapshot(
    session: SessionView?,
    summary: SessionSummary?,
    account: AgentAccount?,
    clockOffsetMs: Long,
): PromptCacheSnapshot = PromptCacheSnapshot(
    expiry = knownPromptCacheExpiry(session = session, summary = summary, account = account)
        ?.onPhoneClock(clockOffsetMs),
    hit = resolvePromptCacheHit(session),
    drop = session?.cacheDrop,
    cachedContextTokens = (session?.usage?.used ?: 0).coerceAtLeast(0),
)
