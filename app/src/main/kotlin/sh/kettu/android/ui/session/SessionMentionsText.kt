package cn.sparkon.tutti.ui.session

import androidx.compose.foundation.text.InlineTextContent
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.sp
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.LocalThreadRefs
import cn.sparkon.tutti.ui.common.ThreadRefLook
import cn.sparkon.tutti.ui.common.appendThreadRef
import cn.sparkon.tutti.ui.common.findProjectForPath
import cn.sparkon.tutti.ui.common.inlinePills
import cn.sparkon.tutti.ui.common.inlineRefTitle
import cn.sparkon.tutti.ui.common.parsePlainTextLinks
import cn.sparkon.tutti.ui.common.projectBaseName
import cn.sparkon.tutti.ui.common.threadRefInlineContent
import sh.kettu.kit.model.LocalFileLink
import sh.kettu.kit.model.SessionMention
import sh.kettu.kit.model.SessionMentionPart
import sh.kettu.kit.model.SessionMentionsPrompt
import sh.kettu.kit.model.ThreadRefTarget
import sh.kettu.kit.model.parts

private const val CHIP_ICON = "session"

/** A sent message whose referenced sessions stand in its text as chips, each opening its session. */
@Composable
internal fun SessionMentionsText(
    prompt: SessionMentionsPrompt,
    sessionId: String,
    host: HostModel,
    highlightQuery: String,
    onLinkClick: ((String) -> Unit)?,
    style: TextStyle,
    maxLines: Int,
) {
    val colors = Palette.colors
    val refs = LocalThreadRefs.current
    val targets = remember(prompt, host.id) {
        prompt.sessions.associateWith {
            // A session without a computer is on the one the message was sent to.
            ThreadRefTarget(ThreadRefTarget.Kind.SESSION, it.sessionId, it.hostId ?: host.id)
        }
    }
    val listed by remember(refs, targets) {
        derivedStateOf { targets.values.filterTo(HashSet()) { refs?.find(it) != null } }
    }
    val suffixes by remember(refs, targets, sessionId) {
        derivedStateOf {
            val ownProject = host.sessionSummary(sessionId)?.projectPath
            targets.mapValues { (session, target) ->
                val computer = refs?.computer(target.hostId)
                listOfNotNull(
                    projectLabel(session, host.takeIf { target.hostId == it.id }, ownProject),
                    (computer?.name ?: session.hostName).takeIf { target.hostId != host.id },
                ).joinToString(" · ").ifEmpty { null }
            }
        }
    }
    val text = remember(prompt, targets, listed, suffixes, refs, colors, highlightQuery, onLinkClick) {
        buildAnnotatedString {
            for (part in prompt.parts()) {
                when (part) {
                    is SessionMentionPart.Text ->
                        appendPlainTextLinks(parsePlainTextLinks(part.text), colors.control, onLinkClick)
                    is SessionMentionPart.Mention -> {
                        val target = targets.getValue(part.session)
                        val start = length
                        append("\u202F")
                        appendThreadRef(
                            id = CHIP_ICON,
                            target = target,
                            label = inlineRefTitle(part.session.title),
                            suffix = suffixes[part.session],
                            look = ThreadRefLook.chip(colors, listed = target in listed),
                            iconDescription = KettuStrings.t("Session"),
                            onOpen = { refs?.open(target) },
                        )
                        append("\u202F")
                        addStringAnnotation(CHIP_ICON, "", start, length)
                    }
                }
            }
            markMatches(highlightQuery, colors.searchMark)
        }
    }
    val chips = remember(text) { text.chipRanges() }
    var layout by remember(text) { mutableStateOf<TextLayoutResult?>(null) }
    val icon = remember(style.fontSize, colors) {
        mapOf<String, InlineTextContent>(
            CHIP_ICON to threadRefInlineContent((style.fontSize.value * 0.875f).sp) { size ->
                KettuIconView(icon = KettuIcon.Chat, size = size, tint = colors.control)
            },
        )
    }
    Text(
        text = text,
        inlineContent = icon,
        style = style,
        color = colors.ink,
        maxLines = maxLines,
        overflow = TextOverflow.Ellipsis,
        onTextLayout = { layout = it },
        modifier = Modifier.inlinePills(chips, colors.card, colors.line) { layout },
    )
}

private fun AnnotatedString.chipRanges(): List<TextRange> =
    getStringAnnotations(CHIP_ICON, 0, length).map { TextRange(it.start, it.end) }

/** The session's project, unless it is the one the message was sent in. */
private fun projectLabel(session: SessionMention, sameHost: HostModel?, ownProject: String?): String? {
    if (session.projectPath.isBlank()) return null
    if (sameHost != null && ownProject != null && LocalFileLink.sameProjectRoot(session.projectPath, ownProject)) {
        return null
    }
    return sameHost?.state?.value?.projects?.let { findProjectForPath(it, session.projectPath) }?.name
        ?: projectBaseName(session.projectPath)
}
