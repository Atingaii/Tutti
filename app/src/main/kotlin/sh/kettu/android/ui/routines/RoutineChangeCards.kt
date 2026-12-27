package cn.sparkon.tutti.ui.routines

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.formatModelChoiceLabel
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.home.projectDisplayName
import sh.kettu.kit.model.PermissionScope
import sh.kettu.kit.model.Routine
import sh.kettu.kit.model.RoutineChangeEntry
import java.util.Locale

/** Ordered settings rows shown on a routine confirmation card. */
internal enum class RoutineChangeField {
    NAME,
    ENABLED,
    SCHEDULE,
    PROJECT,
    AGENT,
    SCOPE,
    PERMISSION_MODE,
    ALLOW_SUBSESSIONS,
    TIME_LIMIT,
}

/** One formatted setting row on a routine confirmation card, with optional prior value for diffs. */
internal data class RoutineChangeRow(
    val field: RoutineChangeField,
    val from: String?,
    val to: String,
    val danger: Boolean,
)

/** Fields displayed for each routine action, matching desktop and iOS order. */
internal fun routineChangeFieldsFor(action: RoutineChangeEntry.Action): List<RoutineChangeField> = when (action) {
    RoutineChangeEntry.Action.CREATE -> listOf(
        RoutineChangeField.NAME,
        RoutineChangeField.SCHEDULE,
        RoutineChangeField.PROJECT,
        RoutineChangeField.AGENT,
        RoutineChangeField.SCOPE,
        RoutineChangeField.PERMISSION_MODE,
        RoutineChangeField.ALLOW_SUBSESSIONS,
        RoutineChangeField.TIME_LIMIT,
    )
    RoutineChangeEntry.Action.UPDATE -> listOf(
        RoutineChangeField.NAME,
        RoutineChangeField.ENABLED,
        RoutineChangeField.SCHEDULE,
        RoutineChangeField.PROJECT,
        RoutineChangeField.AGENT,
        RoutineChangeField.SCOPE,
        RoutineChangeField.PERMISSION_MODE,
        RoutineChangeField.ALLOW_SUBSESSIONS,
        RoutineChangeField.TIME_LIMIT,
    )
    RoutineChangeEntry.Action.DELETE -> listOf(
        RoutineChangeField.NAME,
        RoutineChangeField.SCHEDULE,
        RoutineChangeField.PROJECT,
        RoutineChangeField.AGENT,
    )
    RoutineChangeEntry.Action.RUN -> listOf(
        RoutineChangeField.NAME,
        RoutineChangeField.SCOPE,
        RoutineChangeField.PERMISSION_MODE,
        RoutineChangeField.ALLOW_SUBSESSIONS,
    )
}

/** Computes visible settings rows for [entry]; updates list only fields that changed plus Name. */
internal fun buildRoutineChangeRows(
    entry: RoutineChangeEntry,
    resolveProjectName: (String) -> String,
    resolveAgentName: (String) -> String,
    resolveModelName: (agentId: String, model: String?) -> String?,
    isChinese: Boolean = KettuStrings.isChinese(),
): List<RoutineChangeRow> {
    val rows = ArrayList<RoutineChangeRow>()
    for (field in routineChangeFieldsFor(entry.action)) {
        if (entry.before == null) {
            if (field == RoutineChangeField.PERMISSION_MODE && entry.routine.permissionMode == null) continue
            if (field == RoutineChangeField.ALLOW_SUBSESSIONS && entry.routine.allowSubsessions != true) continue
        }
        val to = formatRoutineFieldValue(field, entry.routine, resolveProjectName, resolveAgentName, resolveModelName, isChinese)
        val from = entry.before?.let {
            formatRoutineFieldValue(field, it, resolveProjectName, resolveAgentName, resolveModelName, isChinese)
        }
        if (entry.before != null && field != RoutineChangeField.NAME && from == to) continue
        rows.add(
            RoutineChangeRow(
                field = field,
                from = if (from == to) null else from,
                to = to,
                danger = field == RoutineChangeField.PERMISSION_MODE &&
                    entry.routine.permissionMode == RoutineChangeEntry.PermissionMode.FullAccess,
            ),
        )
    }
    return rows
}

internal fun routineChangeFieldLabel(field: RoutineChangeField): String = when (field) {
    RoutineChangeField.NAME -> KettuStrings.t("Name")
    RoutineChangeField.ENABLED -> KettuStrings.t("State")
    RoutineChangeField.SCHEDULE -> KettuStrings.t("Schedule (routine)")
    RoutineChangeField.PROJECT -> KettuStrings.t("Project")
    RoutineChangeField.AGENT -> KettuStrings.t("Agent")
    RoutineChangeField.SCOPE -> KettuStrings.t("Permissions")
    RoutineChangeField.PERMISSION_MODE -> KettuStrings.t("Session permission mode")
    RoutineChangeField.ALLOW_SUBSESSIONS -> KettuStrings.t("Sub-sessions")
    RoutineChangeField.TIME_LIMIT -> KettuStrings.t("Time limit")
}

internal fun formatRoutineFieldValue(
    field: RoutineChangeField,
    routine: RoutineChangeEntry.CardFields,
    resolveProjectName: (String) -> String,
    resolveAgentName: (String) -> String,
    resolveModelName: (agentId: String, model: String?) -> String?,
    isChinese: Boolean = KettuStrings.isChinese(),
): String = when (field) {
    RoutineChangeField.NAME -> routine.name
    RoutineChangeField.ENABLED -> if (routine.enabled) KettuStrings.t("On") else KettuStrings.t("Off")
    RoutineChangeField.SCHEDULE -> routine.schedule.describe(
        if (isChinese) Locale.SIMPLIFIED_CHINESE else Locale.ENGLISH,
    )
    RoutineChangeField.PROJECT -> routine.projectPath?.let(resolveProjectName) ?: KettuStrings.t("No project")
    RoutineChangeField.AGENT -> listOfNotNull(
        resolveAgentName(routine.agentId),
        resolveModelName(routine.agentId, routine.model),
        routine.effort,
    ).filter { it.isNotBlank() }.joinToString(" · ")
    RoutineChangeField.SCOPE -> formatRoutineScope(routine.scope)
    RoutineChangeField.PERMISSION_MODE -> formatRoutinePermissionMode(routine.permissionMode)
    RoutineChangeField.ALLOW_SUBSESSIONS -> if (routine.allowSubsessions == true) {
        KettuStrings.t("Allowed")
    } else {
        KettuStrings.t("Not allowed")
    }
    RoutineChangeField.TIME_LIMIT -> formatRoutineTimeLimit(routine.timeLimitMinutes)
}

internal fun formatRoutineScope(scope: PermissionScope): String {
    val level = when (scope.level) {
        PermissionScope.Level.READ -> KettuStrings.t("Read only")
        PermissionScope.Level.EDIT -> KettuStrings.t("Edit the project")
        PermissionScope.Level.COMMANDS -> KettuStrings.t("Edit and run commands")
    }
    val web = if (scope.web) KettuStrings.t("uses the web") else KettuStrings.t("no web")
    return "$level · $web"
}

internal fun formatRoutinePermissionMode(mode: RoutineChangeEntry.PermissionMode?): String = when (mode) {
    RoutineChangeEntry.PermissionMode.Ask -> KettuStrings.t("Ask (permission)")
    RoutineChangeEntry.PermissionMode.AcceptEdits -> KettuStrings.t("Accept edits")
    RoutineChangeEntry.PermissionMode.Auto -> KettuStrings.t("Auto")
    RoutineChangeEntry.PermissionMode.FullAccess -> KettuStrings.t("Full access")
    is RoutineChangeEntry.PermissionMode.Other -> mode.value
    null -> KettuStrings.t("Follow scope above")
}

internal fun formatRoutineTimeLimit(minutes: Int): String = when {
    minutes == 60 -> KettuStrings.t("1 hour")
    minutes > 0 && minutes % 60 == 0 -> KettuStrings.tf("%lld hours", minutes / 60)
    else -> KettuStrings.tf("%lld minutes", minutes)
}

internal fun shouldShowRoutinePrompt(entry: RoutineChangeEntry): Boolean {
    val before = entry.before
    val promptChanged = before != null && before.prompt != entry.routine.prompt
    if (entry.action != RoutineChangeEntry.Action.CREATE && !promptChanged) return false
    return entry.routine.prompt.isNotBlank() || !before?.prompt.isNullOrBlank()
}

internal fun isRoutinePromptLong(entry: RoutineChangeEntry): Boolean {
    val before = entry.before
    val promptChanged = before != null && before.prompt != entry.routine.prompt
    val current = entry.routine.prompt
    val prior = if (promptChanged) before.prompt else ""
    return current.length > 120 || '\n' in current || prior.length > 120 || '\n' in prior
}

internal fun routineChangeFooterNote(entry: RoutineChangeEntry): String? = when (entry.action) {
    RoutineChangeEntry.Action.DELETE -> {
        val count = entry.sessions ?: 0
        if (count > 0) {
            KettuStrings.tf("Its %lld run sessions are deleted with it.", count)
        } else {
            KettuStrings.t("It has no run sessions.")
        }
    }
    RoutineChangeEntry.Action.RUN -> KettuStrings.tf(
        "It takes one of the %lld slots for runs that work at once.",
        Routine.WORKING_RUNS,
    )
    RoutineChangeEntry.Action.CREATE,
    RoutineChangeEntry.Action.UPDATE,
    -> null
}

internal fun routineChangeActionTitle(action: RoutineChangeEntry.Action): String = when (action) {
    RoutineChangeEntry.Action.CREATE -> KettuStrings.t("New routine")
    RoutineChangeEntry.Action.UPDATE -> KettuStrings.t("Change routine")
    RoutineChangeEntry.Action.DELETE -> KettuStrings.t("Delete routine")
    RoutineChangeEntry.Action.RUN -> KettuStrings.t("Run routine now")
}

internal fun routineChangeTargetSummary(action: RoutineChangeEntry.Action, name: String): String = when (action) {
    RoutineChangeEntry.Action.CREATE -> KettuStrings.tf("Create routine %@", name)
    RoutineChangeEntry.Action.UPDATE -> KettuStrings.tf("Change routine %@", name)
    RoutineChangeEntry.Action.DELETE -> KettuStrings.tf("Delete routine %@", name)
    RoutineChangeEntry.Action.RUN -> KettuStrings.tf("Run routine %@", name)
}

internal fun routineChangeWhoLine(
    action: RoutineChangeEntry.Action,
    agentName: String,
    hostName: String,
): String = when (action) {
    RoutineChangeEntry.Action.CREATE -> KettuStrings.tf("%@ wants to create a routine on %@", agentName, hostName)
    RoutineChangeEntry.Action.UPDATE -> KettuStrings.tf("%@ wants to change a routine on %@", agentName, hostName)
    RoutineChangeEntry.Action.DELETE -> KettuStrings.tf("%@ wants to delete a routine on %@", agentName, hostName)
    RoutineChangeEntry.Action.RUN -> KettuStrings.tf("%@ wants to run a routine on %@ now", agentName, hostName)
}

internal fun routineChangeSettledPhrase(entry: RoutineChangeEntry): String {
    val name = entry.routine.name
    return if (entry.outcome is RoutineChangeEntry.Outcome.Done) {
        when (entry.action) {
            RoutineChangeEntry.Action.CREATE -> KettuStrings.tf("Created the routine %@", name)
            RoutineChangeEntry.Action.UPDATE -> KettuStrings.tf("Changed the routine %@", name)
            RoutineChangeEntry.Action.DELETE -> KettuStrings.tf("Deleted the routine %@", name)
            RoutineChangeEntry.Action.RUN -> KettuStrings.tf("Started a run of %@", name)
        }
    } else {
        when (entry.action) {
            RoutineChangeEntry.Action.CREATE -> KettuStrings.tf("Didn’t create the routine %@", name)
            RoutineChangeEntry.Action.UPDATE -> KettuStrings.tf("Didn’t change the routine %@", name)
            RoutineChangeEntry.Action.DELETE -> KettuStrings.tf("Didn’t delete the routine %@", name)
            RoutineChangeEntry.Action.RUN -> KettuStrings.tf("Didn’t run the routine %@", name)
        }
    }
}

internal fun routineChangeOutcomeNote(outcome: RoutineChangeEntry.Outcome?): String? = when (outcome) {
    RoutineChangeEntry.Outcome.Expired -> KettuStrings.t("no answer in time")
    RoutineChangeEntry.Outcome.Ended -> KettuStrings.t("the turn ended first")
    is RoutineChangeEntry.Outcome.Failed -> outcome.message.takeIf { it.isNotBlank() }
    else -> null
}

internal fun routineChangeOpenId(entry: RoutineChangeEntry): String? {
    val done = entry.outcome as? RoutineChangeEntry.Outcome.Done ?: return null
    if (entry.action == RoutineChangeEntry.Action.DELETE || done.routineId.isBlank()) return null
    return done.routineId
}

private fun resolveProjectLabel(hostState: HostUiState?, path: String): String {
    if (path.isBlank()) return KettuStrings.t("No project")
    if (hostState != null) {
        val matched = hostState.projects.firstOrNull { it.path == path }?.name
        if (!matched.isNullOrBlank()) return matched
    }
    val trimmed = path.trimEnd('/', '\\')
    val base = trimmed.substringAfterLast('/').substringAfterLast('\\')
    return base.ifBlank { hostState?.projectDisplayName(path) ?: path }
}

private fun resolveAgentLabel(hostState: HostUiState?, agentId: String): String =
    hostState?.agents?.firstOrNull { it.id == agentId }?.name?.takeIf { it.isNotBlank() } ?: agentId

/**
 * Timeline representation of a `routine_change` entry:
 * - While waiting (`outcome == null`), draws a prominent confirmation card that focuses the dock
 *   and offers direct navigation to the target routine when applicable.
 * - Once settled (`outcome != null`), draws a muted summary line with status mark, outcome note,
 *   device attribution, and an Open action for surviving routines.
 */
@Composable
fun RoutineChangeTimelineCard(
    entry: RoutineChangeEntry,
    agentName: String,
    hostName: String,
    onJumpToPending: (() -> Unit)? = null,
    onOpenRoutine: ((String) -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    if (entry.outcome == null) {
        RoutineChangeWaitingTimelineCard(
            entry = entry,
            agentName = agentName,
            hostName = hostName,
            onJumpToPending = onJumpToPending,
            onOpenRoutine = onOpenRoutine,
            modifier = modifier,
        )
    } else {
        RoutineChangeSettledLine(
            entry = entry,
            onOpenRoutine = onOpenRoutine,
            modifier = modifier,
        )
    }
}

@Composable
private fun RoutineChangeWaitingTimelineCard(
    entry: RoutineChangeEntry,
    agentName: String,
    hostName: String,
    onJumpToPending: (() -> Unit)?,
    onOpenRoutine: ((String) -> Unit)?,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val langVersion = LocalLanguageVersion.current
    val isZh = remember(langVersion) { KettuStrings.isChinese() }
    val shape = RoundedCornerShape(14.dp)
    val a11yLabel = KettuStrings.t("Routine change request")
    val scheduleText = remember(entry.routine.schedule, isZh) {
        entry.routine.schedule.describe(if (isZh) Locale.SIMPLIFIED_CHINESE else Locale.ENGLISH)
    }

    Surface(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 4.dp)
            .semantics { contentDescription = a11yLabel }
            .clip(shape)
            .then(
                if (onJumpToPending != null) {
                    Modifier.clickable(onClick = onJumpToPending)
                } else {
                    Modifier
                },
            ),
        shape = shape,
        color = colors.card,
        border = BorderStroke(1.dp, colors.attRing),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 12.dp, vertical = 11.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.Top,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Box(
                    modifier = Modifier
                        .padding(top = 1.dp)
                        .size(28.dp)
                        .clip(RoundedCornerShape(8.dp))
                        .background(
                            if (entry.action == RoutineChangeEntry.Action.DELETE) {
                                colors.dangerTint
                            } else {
                                colors.attTint
                            },
                        ),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(
                        icon = KettuIcon.Routines,
                        size = 16.dp,
                        tint = if (entry.action == RoutineChangeEntry.Action.DELETE) {
                            colors.dangerStrong
                        } else {
                            colors.attDot
                        },
                    )
                }
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Text(
                        text = routineChangeActionTitle(entry.action),
                        style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        text = routineChangeWhoLine(entry.action, agentName, hostName),
                        style = KettuType.facts,
                        color = colors.threadMuted,
                        softWrap = true,
                    )
                }
            }

            if (entry.routine.name.isNotBlank()) {
                val summary = if (entry.action == RoutineChangeEntry.Action.RUN) {
                    entry.routine.name
                } else {
                    "${entry.routine.name} · $scheduleText"
                }
                Text(
                    text = summary,
                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                    color = colors.ink2,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(start = 38.dp),
                )
            }

            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 38.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                val targetId = entry.routineId?.takeIf { it.isNotBlank() }
                if (targetId != null && onOpenRoutine != null) {
                    Row(
                        modifier = Modifier
                            .clip(RoundedCornerShape(6.dp))
                            .clickable { onOpenRoutine(targetId) }
                            .padding(vertical = 2.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(3.dp),
                    ) {
                        Text(
                            text = KettuStrings.t("View in Routines"),
                            style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                            color = colors.control,
                        )
                        KettuIconView(icon = KettuIcon.ChevronRight, size = 12.dp, tint = colors.control)
                    }
                } else {
                    Spacer(Modifier.width(1.dp))
                }
                Text(
                    text = if (onJumpToPending != null) {
                        KettuStrings.t("Waiting below")
                    } else {
                        KettuStrings.t("Waiting for confirmation")
                    },
                    style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                    color = colors.att,
                )
            }
        }
    }
}

@Composable
private fun RoutineChangeSettledLine(
    entry: RoutineChangeEntry,
    onOpenRoutine: ((String) -> Unit)?,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val outcome = entry.outcome
    val icon = if (outcome is RoutineChangeEntry.Outcome.Done) {
        KettuIcon.CheckCircle
    } else {
        KettuIcon.XCircle
    }
    val iconTint = when (outcome) {
        is RoutineChangeEntry.Outcome.Done -> colors.ok
        is RoutineChangeEntry.Outcome.Failed -> colors.dangerStrong
        else -> colors.threadFaint
    }
    val phrase = routineChangeSettledPhrase(entry)
    val outcomeNote = routineChangeOutcomeNote(outcome)
    val deviceNote = entry.device?.name?.takeIf { it.isNotBlank() }?.let {
        KettuStrings.tf("Answered on %@", it)
    }
    val openId = routineChangeOpenId(entry)
    val isFailed = outcome is RoutineChangeEntry.Outcome.Failed

    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 5.dp),
        verticalArrangement = Arrangement.spacedBy(3.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(7.dp),
        ) {
            KettuIconView(icon = icon, size = 14.dp, tint = iconTint)
            Text(
                text = phrase,
                style = KettuType.facts.copy(fontSize = 13.5.sp),
                color = colors.threadMuted,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            if (openId != null && onOpenRoutine != null) {
                Row(
                    modifier = Modifier
                        .clip(RoundedCornerShape(6.dp))
                        .clickable { onOpenRoutine(openId) }
                        .padding(horizontal = 4.dp, vertical = 2.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Text(
                        text = KettuStrings.t("Open"),
                        style = KettuType.facts.copy(fontSize = 13.sp, fontWeight = FontWeight.Medium),
                        color = colors.control,
                    )
                    KettuIconView(icon = KettuIcon.ChevronRight, size = 12.dp, tint = colors.control)
                }
            }
        }
        val metaParts = buildList {
            if (!isFailed && !outcomeNote.isNullOrBlank()) add(outcomeNote)
            if (!deviceNote.isNullOrBlank()) add(deviceNote)
        }
        if (metaParts.isNotEmpty()) {
            Text(
                text = metaParts.joinToString(" · "),
                style = KettuType.tag,
                color = colors.threadFaint,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(start = 21.dp),
            )
        }
        if (isFailed && !outcomeNote.isNullOrBlank()) {
            SelectionContainer(modifier = Modifier.padding(start = 21.dp)) {
                Text(
                    text = outcomeNote,
                    style = KettuType.tag,
                    color = colors.dangerStrong,
                    softWrap = true,
                )
            }
        }
    }
}

/**
 * Interactive confirmation body for `routine_change` inside both the session RequestDock
 * (`compact = false`, full structured settings/diff rows) and Home's Needs you card
 * (`compact = true`, concise summary and prompt/delete preview).
 */
@Composable
fun RoutineChangeRequestBody(
    entry: RoutineChangeEntry,
    compact: Boolean,
    onAnswer: (String, Map<String, Any?>) -> Unit,
    hostState: HostUiState? = null,
    onOpenRoutine: ((String) -> Unit)? = null,
) {
    val colors = Palette.colors
    val langVersion = LocalLanguageVersion.current
    val isZh = remember(langVersion) { KettuStrings.isChinese() }
    val locale = if (isZh) Locale.SIMPLIFIED_CHINESE else Locale.ENGLISH

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (compact) {
            RoutineChangeCompactSummary(entry = entry, locale = locale)
        } else {
            RoutineChangeDetailedBody(
                entry = entry,
                hostState = hostState,
                isChinese = isZh,
                onOpenRoutine = onOpenRoutine,
            )
        }

        val confirmStyle = if (entry.action == RoutineChangeEntry.Action.DELETE) {
            KettuButtonStyle.Danger
        } else {
            KettuButtonStyle.Primary
        }
        val confirmIcon = when (entry.action) {
            RoutineChangeEntry.Action.CREATE,
            RoutineChangeEntry.Action.UPDATE,
            -> KettuIcon.Check
            RoutineChangeEntry.Action.DELETE -> KettuIcon.Trash
            RoutineChangeEntry.Action.RUN -> KettuIcon.Play
        }
        val confirmText = when (entry.action) {
            RoutineChangeEntry.Action.CREATE -> KettuStrings.t("Create")
            RoutineChangeEntry.Action.UPDATE -> KettuStrings.t("Change")
            RoutineChangeEntry.Action.DELETE -> KettuStrings.t("Delete")
            RoutineChangeEntry.Action.RUN -> KettuStrings.t("Run")
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            KettuButton(
                text = KettuStrings.t("Don’t"),
                onClick = { onAnswer("decline", emptyMap()) },
                style = KettuButtonStyle.Subtle,
                icon = KettuIcon.Close,
                modifier = Modifier.weight(1f),
                compact = compact,
            )
            KettuButton(
                text = confirmText,
                onClick = { onAnswer("confirm", emptyMap()) },
                style = confirmStyle,
                icon = confirmIcon,
                modifier = Modifier.weight(1.4f),
                compact = compact,
            )
        }
    }
}

@Composable
private fun RoutineChangeCompactSummary(
    entry: RoutineChangeEntry,
    locale: Locale,
) {
    val colors = Palette.colors
    val scheduleText = remember(entry.routine.schedule, locale) {
        entry.routine.schedule.describe(locale)
    }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(colors.subtle)
            .padding(horizontal = 11.dp, vertical = 9.dp),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(9.dp),
    ) {
        KettuIconView(
            icon = KettuIcon.Routines,
            size = 16.dp,
            tint = if (entry.action == RoutineChangeEntry.Action.DELETE) colors.dangerStrong else colors.ink2,
            modifier = Modifier.padding(top = 2.dp),
        )
        SelectionContainer(modifier = Modifier.weight(1f)) {
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    text = entry.routine.name,
                    style = KettuType.facts.copy(fontSize = 14.5.sp, fontWeight = FontWeight.Medium),
                    color = colors.ink,
                    softWrap = true,
                )
                if (entry.action != RoutineChangeEntry.Action.RUN) {
                    Text(
                        text = scheduleText,
                        style = KettuType.tag,
                        color = colors.ink3,
                        softWrap = true,
                    )
                }
            }
        }
    }

    val before = entry.before
    val previewNote = when {
        entry.action == RoutineChangeEntry.Action.CREATE && entry.routine.prompt.isNotBlank() ->
            entry.routine.prompt.trim()
        entry.action == RoutineChangeEntry.Action.UPDATE &&
            before != null &&
            before.prompt != entry.routine.prompt &&
            entry.routine.prompt.isNotBlank() ->
            entry.routine.prompt.trim()
        entry.action == RoutineChangeEntry.Action.DELETE && (entry.sessions ?: 0) > 0 ->
            KettuStrings.tf("Its %lld run sessions are deleted with it.", entry.sessions ?: 0)
        else -> null
    }
    if (!previewNote.isNullOrBlank()) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Box(
                modifier = Modifier
                    .width(2.dp)
                    .heightIn(min = 18.dp)
                    .background(colors.lineStrong, RoundedCornerShape(1.dp)),
            )
            Text(
                text = previewNote,
                style = KettuType.facts,
                color = colors.threadMuted,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
        }
    }
}

@Composable
private fun RoutineChangeDetailedBody(
    entry: RoutineChangeEntry,
    hostState: HostUiState?,
    isChinese: Boolean,
    onOpenRoutine: ((String) -> Unit)?,
) {
    val colors = Palette.colors
    var promptExpanded by remember(entry.id) { mutableStateOf(false) }

    val rows = remember(entry, hostState, isChinese) {
        buildRoutineChangeRows(
            entry = entry,
            resolveProjectName = { path -> resolveProjectLabel(hostState, path) },
            resolveAgentName = { agentId -> resolveAgentLabel(hostState, agentId) },
            resolveModelName = { agentId, model -> hostState?.formatModelChoiceLabel(agentId, model) ?: model },
            isChinese = isChinese,
        )
    }
    val showPrompt = remember(entry) { shouldShowRoutinePrompt(entry) }
    val before = entry.before
    val promptChanged = before != null && before.prompt != entry.routine.prompt
    val promptLong = remember(entry) { isRoutinePromptLong(entry) }
    val footerNote = routineChangeFooterNote(entry)

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(max = 260.dp)
            .verticalScroll(rememberScrollState()),
        verticalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(12.dp))
                .background(colors.subtle)
                .padding(horizontal = 12.dp, vertical = 4.dp),
        ) {
            rows.forEachIndexed { index, row ->
                if (index > 0) HorizontalDivider(color = colors.line, thickness = 0.5.dp)
                RoutineChangeFactRow(
                    label = routineChangeFieldLabel(row.field),
                    row = row,
                    agentId = entry.routine.agentId,
                )
            }
            if (showPrompt) {
                if (rows.isNotEmpty()) HorizontalDivider(color = colors.line, thickness = 0.5.dp)
                RoutineChangePromptRow(
                    priorPrompt = if (promptChanged) entry.before?.prompt else null,
                    currentPrompt = entry.routine.prompt,
                    expanded = promptExpanded,
                    showToggle = promptLong || promptExpanded,
                    onToggle = { promptExpanded = !promptExpanded },
                )
            }
        }

        if (!footerNote.isNullOrBlank()) {
            Text(
                text = footerNote,
                style = KettuType.facts,
                color = colors.ink2,
                softWrap = true,
                modifier = Modifier.padding(horizontal = 4.dp),
            )
        }

        val targetId = entry.routineId?.takeIf { it.isNotBlank() }
        if (targetId != null && onOpenRoutine != null) {
            Row(
                modifier = Modifier
                    .clip(RoundedCornerShape(6.dp))
                    .clickable { onOpenRoutine(targetId) }
                    .padding(horizontal = 4.dp, vertical = 2.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(3.dp),
            ) {
                Text(
                    text = KettuStrings.t("View in Routines"),
                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                    color = colors.control,
                )
                KettuIconView(icon = KettuIcon.ChevronRight, size = 13.dp, tint = colors.control)
            }
        }
    }
}

@Composable
private fun RoutineChangeFactRow(
    label: String,
    row: RoutineChangeRow,
    agentId: String,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 7.dp),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Text(
            text = label,
            style = KettuType.facts,
            color = colors.ink3,
            softWrap = true,
            modifier = Modifier.width(88.dp),
        )
        SelectionContainer(modifier = Modifier.weight(1f)) {
            if (row.from != null) {
                Text(
                    text = buildAnnotatedString {
                        withStyle(
                            SpanStyle(
                                color = colors.faint,
                                textDecoration = TextDecoration.LineThrough,
                            ),
                        ) {
                            append(row.from)
                        }
                        withStyle(SpanStyle(color = colors.ink3)) {
                            append(" → ")
                        }
                        withStyle(
                            SpanStyle(
                                color = if (row.danger) colors.dangerStrong else colors.ink,
                                fontWeight = FontWeight.Medium,
                            ),
                        ) {
                            append(row.to)
                        }
                    },
                    style = KettuType.facts,
                    softWrap = true,
                )
            } else if (row.field == RoutineChangeField.AGENT) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    AgentMark(agentId = agentId, size = 14.dp)
                    Text(
                        text = row.to,
                        style = KettuType.facts,
                        color = colors.ink,
                        softWrap = true,
                    )
                }
            } else {
                Text(
                    text = row.to,
                    style = KettuType.facts.copy(
                        fontWeight = if (row.field == RoutineChangeField.NAME) FontWeight.Medium else FontWeight.Normal,
                    ),
                    color = if (row.danger) colors.dangerStrong else colors.ink,
                    softWrap = true,
                )
            }
        }
    }
}

@Composable
private fun RoutineChangePromptRow(
    priorPrompt: String?,
    currentPrompt: String,
    expanded: Boolean,
    showToggle: Boolean,
    onToggle: () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 7.dp),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Text(
            text = KettuStrings.t("Prompt"),
            style = KettuType.facts,
            color = colors.ink3,
            modifier = Modifier.width(88.dp),
        )
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            SelectionContainer {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    if (!priorPrompt.isNullOrBlank()) {
                        Text(
                            text = priorPrompt,
                            style = KettuType.facts.copy(textDecoration = TextDecoration.LineThrough),
                            color = colors.faint,
                            maxLines = if (expanded) Int.MAX_VALUE else 3,
                            overflow = if (expanded) TextOverflow.Clip else TextOverflow.Ellipsis,
                            softWrap = true,
                        )
                    }
                    if (currentPrompt.isNotBlank()) {
                        Text(
                            text = currentPrompt,
                            style = KettuType.facts,
                            color = colors.ink,
                            maxLines = if (expanded) Int.MAX_VALUE else 3,
                            overflow = if (expanded) TextOverflow.Clip else TextOverflow.Ellipsis,
                            softWrap = true,
                        )
                    }
                }
            }
            if (showToggle) {
                Text(
                    text = if (expanded) KettuStrings.t("Show less") else KettuStrings.t("Show all"),
                    style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                    color = colors.control,
                    modifier = Modifier
                        .clip(RoundedCornerShape(4.dp))
                        .clickable(onClick = onToggle)
                        .padding(vertical = 2.dp),
                )
            }
        }
    }
}
