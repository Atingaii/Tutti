package cn.sparkon.tutti.ui.session

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AlertDialog
import sh.kettu.kit.model.EditFromFacts
import sh.kettu.kit.model.KnownPromptCacheExpiry
import sh.kettu.kit.model.PromptCachePhase
import java.util.Locale

private const val SECONDS_LEFT_THRESHOLD_MS: Long = 5L * 60_000L

/** Single bullet row rendered inside [EditFromHereDialog]. */
internal data class EditConfirmFactRow(
    val icon: KettuIcon,
    val text: String,
    val warn: Boolean = false,
)

/** Localized copy and structured fact rows shown in the Edit from here confirmation dialog. */
internal data class EditConfirmPresentation(
    val title: String,
    val body: String,
    val rows: List<EditConfirmFactRow>,
)

/** Formats remaining prompt cache lifetime: whole minutes above 5 min, `m:ss` countdown within 5 min. */
internal fun formatCacheTimeLeft(remainingMs: Long): String {
    val clamped = remainingMs.coerceAtLeast(0L)
    if (clamped > SECONDS_LEFT_THRESHOLD_MS) {
        return KettuStrings.tf("%lld min", clamped / 60_000L)
    }
    val totalSeconds = (clamped + 999L) / 1_000L
    val minutes = totalSeconds / 60L
    val seconds = totalSeconds % 60L
    return String.format(Locale.US, "%d:%02d", minutes, seconds)
}

/** Formats token counts compactly (e.g. `850`, `12.4k`, `1.2M`). */
internal fun formatCompactTokens(tokens: Int): String = when {
    tokens >= 1_000_000 -> {
        val scaled = tokens / 1_000_000.0
        val raw = String.format(Locale.US, "%.1f", scaled)
        "${raw.removeSuffix(".0")}M"
    }
    tokens >= 1_000 -> {
        val scaled = tokens / 1_000.0
        val raw = String.format(Locale.US, "%.1f", scaled)
        "${raw.removeSuffix(".0")}k"
    }
    else -> tokens.toString()
}

/** Formats the composer header text for set-aside turns after Edit from here. */
internal fun formatRewoundTurnsLabel(turns: Int): String =
    if (turns == 1) KettuStrings.t("Rewound 1 turn")
    else KettuStrings.tf("Rewound %lld turns", turns)

/** Builds localized dialog copy and applicable fact rows matching desktop `EditConfirm`. */
internal fun buildEditConfirmPresentation(
    facts: EditFromFacts,
    cacheExpiry: KnownPromptCacheExpiry?,
    nowMs: Long,
): EditConfirmPresentation {
    val title = KettuStrings.t("Edit from here?")
    val body = if (facts.turns == 1) {
        KettuStrings.t(
            "This message and everything after it leave the conversation, 1 turn in all. The message goes back to the composer.",
        )
    } else {
        KettuStrings.tf(
            "This message and everything after it leave the conversation, %lld turns in all. The message goes back to the composer.",
            facts.turns,
        )
    }

    val rows = buildList {
        if (facts.running) {
            add(EditConfirmFactRow(KettuIcon.StopCircle, KettuStrings.t("Stops the running turn")))
        }
        if (facts.tasks > 0) {
            val taskText = if (facts.tasks == 1) {
                KettuStrings.t("Stops 1 background task")
            } else {
                KettuStrings.tf("Stops %lld background tasks", facts.tasks)
            }
            add(EditConfirmFactRow(KettuIcon.Terminal, taskText))
        }
        when {
            facts.filesBack -> {
                if (facts.files > 0 || facts.commands) {
                    add(
                        EditConfirmFactRow(
                            KettuIcon.File,
                            KettuStrings.t("Files changed since go back as they were; Put back restores them"),
                        ),
                    )
                }
            }
            facts.files > 0 -> {
                val fileText = if (facts.files == 1) {
                    KettuStrings.t("1 file changed since stays as it is")
                } else {
                    KettuStrings.tf("%lld files changed since stay as they are", facts.files)
                }
                add(EditConfirmFactRow(KettuIcon.File, fileText))
            }
            facts.commands -> {
                add(
                    EditConfirmFactRow(
                        KettuIcon.File,
                        KettuStrings.t("File changes since stay as they are"),
                    ),
                )
            }
        }
        if (cacheExpiry != null) {
            when (cacheExpiry.phaseAt(nowMs)) {
                PromptCachePhase.WARM, PromptCachePhase.ENDING -> {
                    val left = formatCacheTimeLeft(cacheExpiry.remainingMs(nowMs))
                    add(
                        EditConfirmFactRow(
                            icon = KettuIcon.Timer,
                            text = KettuStrings.tf("Prompt cache kept · %@ left", left),
                            warn = false,
                        ),
                    )
                }
                PromptCachePhase.EXPIRED -> {
                    val kept = facts.keptTokens
                    val cacheText = if (kept != null && kept > 0) {
                        KettuStrings.tf(
                            "Prompt cache expired · %@ tokens sent again",
                            formatCompactTokens(kept),
                        )
                    } else {
                        KettuStrings.t("Prompt cache expired")
                    }
                    add(
                        EditConfirmFactRow(
                            icon = KettuIcon.Timer,
                            text = cacheText,
                            warn = true,
                        ),
                    )
                }
            }
        }
    }

    return EditConfirmPresentation(title = title, body = body, rows = rows)
}

/**
 * Confirmation dialog for Edit from here showing removed turns, running work that will stop,
 * whether changed files stay untouched or revert on disk, and prompt cache status.
 */
@Composable
internal fun EditFromHereDialog(
    facts: EditFromFacts,
    cacheExpiry: KnownPromptCacheExpiry?,
    onDismiss: () -> Unit,
    onConfirm: () -> Unit,
) {
    val colors = Palette.colors
    var nowMs by remember(facts.entryId, cacheExpiry) { mutableLongStateOf(System.currentTimeMillis()) }

    LaunchedEffect(cacheExpiry) {
        if (cacheExpiry == null) return@LaunchedEffect
        while (true) {
            nowMs = System.currentTimeMillis()
            val remaining = cacheExpiry.expiresAtMs - nowMs
            if (remaining <= 0L) break
            val stepMs = if (remaining <= SECONDS_LEFT_THRESHOLD_MS) 1_000L else 15_000L
            delay(stepMs)
        }
    }

    val presentation = remember(facts, cacheExpiry, nowMs, KettuStrings.currentLocale) {
        buildEditConfirmPresentation(facts, cacheExpiry, nowMs)
    }

    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = colors.card,
        title = {
            Text(
                text = presentation.title,
                style = KettuType.navTitle,
                color = colors.ink,
            )
        },
        text = {
            Column(
                modifier = Modifier.fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Text(
                    text = presentation.body,
                    style = KettuType.body,
                    color = colors.ink2,
                )
                if (presentation.rows.isNotEmpty()) {
                    Column(
                        modifier = Modifier.fillMaxWidth(),
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        presentation.rows.forEach { row ->
                            val rowColor = if (row.warn) colors.att else colors.ink2
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.Top,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                KettuIconView(
                                    icon = row.icon,
                                    size = 15.dp,
                                    tint = rowColor,
                                    modifier = Modifier.padding(top = 2.dp),
                                )
                                Text(
                                    text = row.text,
                                    style = KettuType.facts,
                                    color = rowColor,
                                    modifier = Modifier.weight(1f),
                                )
                            }
                        }
                    }
                }
            }
        },
        confirmButton = {
            TextButton(onClick = onConfirm) {
                Text(
                    text = KettuStrings.t("Edit"),
                    fontWeight = FontWeight.SemiBold,
                    color = colors.control,
                )
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) {
                Text(
                    text = KettuStrings.t("Cancel"),
                    color = colors.ink2,
                )
            }
        },
    )
}
