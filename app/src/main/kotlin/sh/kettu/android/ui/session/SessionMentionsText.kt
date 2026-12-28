package cn.sparkon.tutti.ui.session

import androidx.compose.foundation.text.InlineTextContent
import androidx.compose.foundation.text.appendInlineContent
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.sp
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.HostSystemIcon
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
import sh.kettu.kit.model.HostMentionRef
import sh.kettu.kit.model.HostMentionsPrompt
import sh.kettu.kit.model.LocalFileLink
import sh.kettu.kit.model.SessionMention
import sh.kettu.kit.model.SessionMentionPart
import sh.kettu.kit.model.SessionMentionsPrompt
import sh.kettu.kit.model.ThreadRefTarget
import sh.kettu.kit.model.findHostMentionTokens
import sh.kettu.kit.model.parts

private const val CHIP_ICON = "session"
private const val HOST_CHIP_ICON_PREFIX = "host:"

private fun hostIconInlineId(platform: String): String = "$HOST_CHIP_ICON_PREFIX$platform"

/**
 * A sent message whose referenced sessions and/or computers stand in its text as raised inline
 * chips (session chips open their session; computer chips display the target OS mark and name).
 */
@Composable
internal fun SessionMentionsText(
    prompt: SessionMentionsPrompt?,
    sessionId: String,
    host: HostModel,
    highlightQuery: String,
    onLinkClick: ((String) -> Unit)?,
    style: TextStyle,
    maxLines: Int,
    hostPrompt: HostMentionsPrompt? = null,
) {
    val colors = Palette.colors
    val refs = LocalThreadRefs.current
    val targets = remember(prompt, host.id) {
        prompt?.sessions?.associateWith {
            // A session without a computer is on the one the message was sent to.
            ThreadRefTarget(ThreadRefTarget.Kind.SESSION, it.sessionId, it.hostId ?: host.id)
        } ?: emptyMap()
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
    val hostsById = remember(hostPrompt) { hostPrompt?.hostsById ?: emptyMap() }
    val text = remember(prompt, hostPrompt, hostsById, targets, listed, suffixes, refs, colors, highlightQuery, onLinkClick) {
        val baseText = hostPrompt?.text ?: prompt?.text ?: ""
        val parts = if (prompt != null) {
            prompt.copy(text = baseText).parts()
        } else {
            listOf(SessionMentionPart.Text(baseText))
        }
        buildAnnotatedString {
            for (part in parts) {
                when (part) {
                    is SessionMentionPart.Text ->
                        appendTextWithHostChips(
                            text = part.text,
                            hostsById = hostsById,
                            inkColor = colors.ink,
                            linkColor = colors.control,
                            onLinkClick = onLinkClick,
                        )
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
    val hostPlatforms = remember(hostPrompt) {
        hostPrompt?.hosts?.map { it.platform }?.distinct() ?: emptyList()
    }
    val inlineContent = remember(style.fontSize, colors, hostPlatforms) {
        val iconSize = (style.fontSize.value * 0.875f).sp
        buildMap<String, InlineTextContent> {
            put(
                CHIP_ICON,
                threadRefInlineContent(iconSize) { size ->
                    KettuIconView(icon = KettuIcon.Chat, size = size, tint = colors.control)
                },
            )
            for (platform in hostPlatforms) {
                put(
                    hostIconInlineId(platform),
                    threadRefInlineContent(iconSize) { size ->
                        HostSystemIcon(system = platform, size = size, tint = colors.control)
                    },
                )
            }
        }
    }
    Text(
        text = text,
        inlineContent = inlineContent,
        style = style,
        color = colors.ink,
        maxLines = maxLines,
        overflow = TextOverflow.Ellipsis,
        onTextLayout = { layout = it },
        modifier = Modifier.inlinePills(chips, colors.card, colors.line) { layout },
    )
}

private fun AnnotatedString.Builder.appendTextWithHostChips(
    text: String,
    hostsById: Map<String, HostMentionRef>,
    inkColor: Color,
    linkColor: Color,
    onLinkClick: ((String) -> Unit)?,
) {
    if (hostsById.isEmpty() || "[[host:" !in text) {
        appendPlainTextLinks(parsePlainTextLinks(text), linkColor, onLinkClick)
        return
    }
    val tokens = findHostMentionTokens(text) { hostsById[it] }
    if (tokens.isEmpty()) {
        appendPlainTextLinks(parsePlainTextLinks(text), linkColor, onLinkClick)
        return
    }
    var cursor = 0
    for (token in tokens) {
        if (token.range.first > cursor) {
            appendPlainTextLinks(
                parsePlainTextLinks(text.substring(cursor, token.range.first)),
                linkColor,
                onLinkClick,
            )
        }
        val start = length
        append("\u202F")
        appendInlineContent(id = hostIconInlineId(token.host.platform), alternateText = "")
        append("\u00A0")
        withStyle(SpanStyle(color = inkColor, fontWeight = FontWeight.Medium)) {
            append(inlineRefTitle(token.host.name))
        }
        append("\u202F")
        addStringAnnotation(CHIP_ICON, "", start, length)
        cursor = token.range.last + 1
    }
    if (cursor < text.length) {
        appendPlainTextLinks(
            parsePlainTextLinks(text.substring(cursor)),
            linkColor,
            onLinkClick,
        )
    }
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
