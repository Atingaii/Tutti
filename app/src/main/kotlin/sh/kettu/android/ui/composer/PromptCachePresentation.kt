package cn.sparkon.tutti.ui.composer

import cn.sparkon.tutti.app.KettuStrings
import sh.kettu.kit.model.KnownPromptCacheExpiry
import sh.kettu.kit.model.PromptCacheDrop
import sh.kettu.kit.model.PromptCacheHit
import sh.kettu.kit.model.PromptCachePhase
import sh.kettu.kit.model.PromptCacheSnapshot
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import kotlin.math.roundToInt
import kotlin.math.roundToLong

private const val PROMPT_CACHE_MINUTE_MS: Long = 60_000L
private const val PROMPT_CACHE_HOUR_MS: Long = 60L * PROMPT_CACHE_MINUTE_MS
internal const val PROMPT_CACHE_SECONDS_THRESHOLD_MS: Long = 5L * PROMPT_CACHE_MINUTE_MS
private const val PROMPT_CACHE_MAX_COARSE_TICK_MS: Long = 15_000L

private const val MID_DOT = "\u00B7"
private const val RIGHT_ARROW = "\u2192"

/** Semantic color tone for prompt cache indicators and Session Info status text. */
internal enum class PromptCacheTone {
    NEUTRAL,
    WARNING,
}

/** Semantic glyph shown alongside prompt cache indicators. */
internal enum class PromptCacheIconKind {
    TIMER,
    DATABASE,
}

/** Compact prompt cache pill presentation rendered in the composer footer beside context usage. */
internal data class PromptCacheFooterIndicator(
    val label: String,
    /** Shorter fallback readout used on narrow viewports before dropping the cache pill. */
    val compactLabel: String,
    val contentDescription: String,
    val iconKind: PromptCacheIconKind,
    val tone: PromptCacheTone,
    val hasCountdown: Boolean,
)

/** Single key-value row shown in the Session Info Prompt cache section. */
internal data class PromptCacheInfoRow(
    val label: String,
    val value: String,
)

/** Warning callout rendered in Session Info when a prompt cache hit drop was observed. */
internal data class PromptCacheDropPresentation(
    val title: String,
    val detail: String,
)

/** Full presentation model for the Prompt cache section inside SessionInfoSheet. */
internal data class PromptCacheInfoPresentation(
    val detail: String,
    val detailTone: PromptCacheTone,
    val iconKind: PromptCacheIconKind,
    val progressShare: Float,
    val progressTone: PromptCacheTone,
    val statusSummary: String?,
    val dropNotice: PromptCacheDropPresentation?,
    val rows: List<PromptCacheInfoRow>,
    val footnote: String?,
)

/**
 * Formats compact remaining cache lifetime for the composer footer pill:
 * `m:ss` (rounded up) within 5 minutes, else whole minutes (`42m`) or exact whole hours (`1h`).
 */
internal fun formatPromptCacheCountdown(remainingMs: Long): String {
    val clamped = remainingMs.coerceAtLeast(0L)
    if (clamped > PROMPT_CACHE_SECONDS_THRESHOLD_MS) {
        val mins = clamped / PROMPT_CACHE_MINUTE_MS
        return if (mins >= 60L && mins % 60L == 0L) {
            "${mins / 60L}h"
        } else {
            "${mins}m"
        }
    }
    val totalSeconds = (clamped + 999L) / 1_000L
    val minutes = totalSeconds / 60L
    val seconds = totalSeconds % 60L
    return String.format(Locale.US, "%d:%02d", minutes, seconds)
}

/**
 * Formats remaining cache lifetime for the Session Info sheet:
 * localized whole minutes above 5 minutes, and `m:ss` countdown within the last 5 minutes.
 */
internal fun formatPromptCacheInfoRemaining(remainingMs: Long): String {
    val clamped = remainingMs.coerceAtLeast(0L)
    if (clamped > PROMPT_CACHE_SECONDS_THRESHOLD_MS) {
        return KettuStrings.tf("%lld min", clamped / PROMPT_CACHE_MINUTE_MS)
    }
    return formatPromptCacheCountdown(clamped)
}

/** Formats a known cache TTL duration aligned with desktop `composer.json` wording. */
internal fun formatPromptCacheLifetime(expiry: KnownPromptCacheExpiry): String {
    val exactHours = expiry.ttlMs >= PROMPT_CACHE_HOUR_MS && expiry.ttlMs % PROMPT_CACHE_HOUR_MS == 0L
    if (exactHours) {
        val hours = expiry.ttlMs / PROMPT_CACHE_HOUR_MS
        return if (expiry.estimate) {
            if (hours == 1L) KettuStrings.tf("Lasts about %lld hour", hours)
            else KettuStrings.tf("Lasts about %lld hours", hours)
        } else {
            if (hours == 1L) KettuStrings.tf("Lasts %lld hour", hours)
            else KettuStrings.tf("Lasts %lld hours", hours)
        }
    }
    val minutes = (expiry.ttlMs.toDouble() / PROMPT_CACHE_MINUTE_MS.toDouble())
        .roundToLong()
        .coerceAtLeast(1L)
    return if (expiry.estimate) {
        KettuStrings.tf("Lasts about %lld min", minutes)
    } else {
        KettuStrings.tf("Lasts %lld min", minutes)
    }
}

/** Formats an epoch timestamp as 24-hour clock time (`HH:mm`) in [timeZone]. */
internal fun formatPromptCacheClockTime(
    epochMs: Long,
    timeZone: TimeZone = TimeZone.getDefault(),
): String {
    val formatter = SimpleDateFormat("HH:mm", Locale.US).apply {
        this.timeZone = timeZone
    }
    return formatter.format(Date(epochMs))
}

/**
 * Computes the next refresh delay in milliseconds for a live prompt cache countdown, or null when
 * no timed expiry is active or it has already expired.
 */
internal fun nextPromptCacheTickDelayMs(
    expiry: KnownPromptCacheExpiry?,
    nowMs: Long,
): Long? {
    if (expiry == null) return null
    val remaining = expiry.expiresAtMs - nowMs
    if (remaining <= 0L) return null
    if (remaining <= PROMPT_CACHE_SECONDS_THRESHOLD_MS) {
        val modSec = remaining % 1_000L
        val wait = if (modSec == 0L) 1_000L else modSec
        return wait.coerceIn(200L, 1_000L)
    }
    val toNextMinute = (remaining % PROMPT_CACHE_MINUTE_MS).let {
        if (it == 0L) PROMPT_CACHE_MINUTE_MS else it
    } + 50L
    val toSecondsBoundary = (remaining - PROMPT_CACHE_SECONDS_THRESHOLD_MS) + 50L
    return minOf(toNextMinute, toSecondsBoundary, PROMPT_CACHE_MAX_COARSE_TICK_MS)
        .coerceAtLeast(250L)
}

/**
 * Returns true when the composer tray should surface a prompt cache alert:
 * completely hidden while a turn is running or while the cache is healthy/warm, appearing only
 * when idle with an ending/expired TTL or an observed cache hit drop.
 */
internal fun shouldShowPromptCacheTrayAlert(
    snapshot: PromptCacheSnapshot,
    running: Boolean,
    nowMs: Long,
): Boolean {
    if (running) return false
    val phase = snapshot.expiry?.phaseAt(nowMs)
    if (phase == PromptCachePhase.ENDING || phase == PromptCachePhase.EXPIRED) {
        return true
    }
    return snapshot.drop != null
}

/**
 * Builds the alert-only prompt cache indicator for the composer tray row, or null when a turn is
 * running, when no cache alert is active, or when cache data is absent.
 */
internal fun buildPromptCacheFooterIndicator(
    snapshot: PromptCacheSnapshot,
    running: Boolean,
    nowMs: Long,
): PromptCacheFooterIndicator? {
    if (!shouldShowPromptCacheTrayAlert(snapshot, running, nowMs)) return null
    val expiry = snapshot.expiry
    val hit = snapshot.hit
    val drop = snapshot.drop
    val phase = expiry?.phaseAt(nowMs)
    val isExpiryAlert = phase == PromptCachePhase.ENDING || phase == PromptCachePhase.EXPIRED

    if (expiry != null && isExpiryAlert) {
        if (phase == PromptCachePhase.EXPIRED) {
            val expiredA11y = KettuStrings.t(if (expiry.estimate) "Probably expired" else "Expired")
            val expiredLabel = KettuStrings.t("Expired")
            return PromptCacheFooterIndicator(
                label = expiredLabel,
                compactLabel = expiredLabel,
                contentDescription = KettuStrings.tf("Prompt cache: %@", expiredA11y),
                iconKind = PromptCacheIconKind.TIMER,
                tone = PromptCacheTone.WARNING,
                hasCountdown = true,
            )
        }
        val rawTime = formatPromptCacheCountdown(expiry.remainingMs(nowMs))
        val timeText = if (expiry.estimate) "~$rawTime" else rawTime
        val a11yDetail = if (hit != null) {
            KettuStrings.tf("%lld%% hit $MID_DOT %@", hit.percent, timeText)
        } else {
            timeText
        }
        return PromptCacheFooterIndicator(
            label = timeText,
            compactLabel = timeText,
            contentDescription = KettuStrings.tf("Prompt cache: %@", a11yDetail),
            iconKind = PromptCacheIconKind.TIMER,
            tone = PromptCacheTone.WARNING,
            hasCountdown = true,
        )
    }

    if (hit != null) {
        val label = "${hit.percent}%"
        return PromptCacheFooterIndicator(
            label = label,
            compactLabel = label,
            contentDescription = KettuStrings.tf("Prompt cache: %lld%% hit", hit.percent),
            iconKind = PromptCacheIconKind.DATABASE,
            tone = PromptCacheTone.WARNING,
            hasCountdown = false,
        )
    }

    if (drop != null) {
        val percent = (drop.currentShare * 100.0).roundToInt().coerceIn(0, 100)
        val label = "$percent%"
        return PromptCacheFooterIndicator(
            label = label,
            compactLabel = label,
            contentDescription = KettuStrings.tf("Prompt cache: %lld%% hit", percent),
            iconKind = PromptCacheIconKind.DATABASE,
            tone = PromptCacheTone.WARNING,
            hasCountdown = false,
        )
    }

    return null
}

/**
 * Builds the detailed Prompt cache section presentation for SessionInfoSheet, aligned with desktop
 * `composer.json` wording and supporting timed TTL, dynamic hit-rate-only models, and hit drops.
 */
internal fun buildPromptCacheInfoPresentation(
    snapshot: PromptCacheSnapshot,
    running: Boolean,
    nowMs: Long,
    timeZone: TimeZone = TimeZone.getDefault(),
): PromptCacheInfoPresentation? {
    if (!snapshot.hasAnyData) return null
    val expiry = snapshot.expiry
    val hit = snapshot.hit
    val drop = snapshot.drop

    val phase = expiry?.phaseAt(nowMs)
    val expired = phase == PromptCachePhase.EXPIRED

    val detail: String
    val detailTone: PromptCacheTone
    val iconKind: PromptCacheIconKind
    val progressShare: Float
    val progressTone: PromptCacheTone
    val statusSummary: String?
    val footnote: String?

    if (expiry != null) {
        iconKind = PromptCacheIconKind.TIMER
        if (expired) {
            detail = KettuStrings.t(if (expiry.estimate) "Probably expired" else "Expired")
            detailTone = if (running) PromptCacheTone.NEUTRAL else PromptCacheTone.WARNING
            progressShare = 0f
            progressTone = detailTone
            statusSummary = if (snapshot.cachedContextTokens > 0) {
                KettuStrings.tf(
                    if (expiry.estimate) {
                        "If it has expired, the next message reads about %@ tokens again at full price."
                    } else {
                        "The next message reads about %@ tokens again at full price."
                    },
                    formatCompactTokenCount(snapshot.cachedContextTokens),
                )
            } else {
                null
            }
            footnote = null
        } else {
            val remainingText = formatPromptCacheInfoRemaining(expiry.remainingMs(nowMs))
            val remainingLabel = KettuStrings.tf(
                if (expiry.estimate) "About %@ remaining" else "%@ remaining",
                remainingText,
            )
            detail = if (hit != null) {
                KettuStrings.tf("%lld%% hit $MID_DOT %@", hit.percent, remainingLabel)
            } else {
                remainingLabel
            }
            val warn = !running && (phase == PromptCachePhase.ENDING || drop != null)
            detailTone = if (warn) PromptCacheTone.WARNING else PromptCacheTone.NEUTRAL
            progressShare = expiry.remainingShare(nowMs).toFloat()
            progressTone = if (!running && phase == PromptCachePhase.ENDING) {
                PromptCacheTone.WARNING
            } else {
                PromptCacheTone.NEUTRAL
            }
            statusSummary = if (snapshot.cachedContextTokens > 0) {
                KettuStrings.tf(
                    if (expiry.estimate) {
                        "About %@ left $MID_DOT %@ tokens cached"
                    } else {
                        "%@ left $MID_DOT %@ tokens cached"
                    },
                    remainingText,
                    formatCompactTokenCount(snapshot.cachedContextTokens),
                )
            } else {
                null
            }
            footnote = KettuStrings.t(
                "Reply before it runs out and the cached part costs about a tenth as much.",
            )
        }
    } else {
        val measured = hit ?: return null
        iconKind = PromptCacheIconKind.DATABASE
        detail = KettuStrings.tf("%lld%% hit", measured.percent)
        val warn = !running && drop != null
        detailTone = if (warn) PromptCacheTone.WARNING else PromptCacheTone.NEUTRAL
        progressShare = measured.share.toFloat().coerceIn(0f, 1f)
        progressTone = detailTone
        statusSummary = null
        footnote = KettuStrings.t(
            "This model's cache lifetime is managed dynamically by the server, with no fixed countdown.",
        )
    }

    val dropNotice = drop?.let { d ->
        val before = (d.baselineShare * 100.0).roundToInt().coerceIn(0, 100)
        val after = (d.currentShare * 100.0).roundToInt().coerceIn(0, 100)
        val reasonText = when (d.reason) {
            PromptCacheDrop.Reason.MODEL_CHANGED -> KettuStrings.t("Model changed")
            PromptCacheDrop.Reason.COMPACTED -> KettuStrings.t("Context compacted")
            PromptCacheDrop.Reason.EXPIRED -> KettuStrings.t("Cache expired mid-turn")
            PromptCacheDrop.Reason.OTHER, null -> null
        }
        val change = "$before% $RIGHT_ARROW $after%"
        PromptCacheDropPresentation(
            title = KettuStrings.t("Prompt cache hit dropped"),
            detail = listOfNotNull(change, reasonText).joinToString(" $MID_DOT "),
        )
    }

    val rows = buildList {
        if (hit != null) {
            val hitLabel = if (hit.source == PromptCacheHit.Source.SESSION_TOTALS) {
                KettuStrings.t("Session cache hit")
            } else {
                KettuStrings.t("Cache hit")
            }
            add(
                PromptCacheInfoRow(
                    label = hitLabel,
                    value = "${hit.percent}% (${formatCompactTokenCount(hit.cacheRead)} / ${formatCompactTokenCount(hit.totalInput)})",
                ),
            )
            add(
                PromptCacheInfoRow(
                    label = KettuStrings.t("Cache read"),
                    value = formatCompactTokenCount(hit.cacheRead),
                ),
            )
            val cacheWrite = hit.cacheWrite
            if (cacheWrite != null && cacheWrite > 0) {
                add(
                    PromptCacheInfoRow(
                        label = KettuStrings.t("Cache write"),
                        value = formatCompactTokenCount(cacheWrite),
                    ),
                )
            }
            add(
                PromptCacheInfoRow(
                    label = KettuStrings.t("Uncached input"),
                    value = formatCompactTokenCount(hit.uncachedInput),
                ),
            )
        }
        add(
            PromptCacheInfoRow(
                label = KettuStrings.t("Retention"),
                value = if (expiry != null) {
                    formatPromptCacheLifetime(expiry)
                } else {
                    KettuStrings.t("Dynamic lifetime")
                },
            ),
        )
        val lastTimestamp = hit?.atMs ?: expiry?.lastRequestAtMs
        if (lastTimestamp != null && lastTimestamp > 0L) {
            add(
                PromptCacheInfoRow(
                    label = KettuStrings.t("Last request"),
                    value = formatPromptCacheClockTime(lastTimestamp, timeZone),
                ),
            )
        }
    }

    return PromptCacheInfoPresentation(
        detail = detail,
        detailTone = detailTone,
        iconKind = iconKind,
        progressShare = progressShare,
        progressTone = progressTone,
        statusSummary = statusSummary,
        dropNotice = dropNotice,
        rows = rows,
        footnote = footnote,
    )
}
