package cn.sparkon.tutti.ui.remotedesktop

import android.os.SystemClock
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import sh.kettu.kit.model.RemoteDesktopModifier
import sh.kettu.kit.model.RemoteDesktopQuality
import sh.kettu.kit.model.StickyModifierMode
import sh.kettu.kit.model.StickyModifierState

private val GlassSurface = Color(0xDF14161B)
private val GlassSurfaceInner = Color(0xFF20242D)
private val GlassBorder = Color(0x2BFFFFFF)
private val GlassInk = Color(0xFFF5F7FA)
private val GlassInkMuted = Color(0xB8E2E7F0)
private val KettuBlueLight = Color(0xFF3C85E9)
private val KettuBlueDark = Color(0xFF4D8DFF)

/**
 * Collapsible floating dark glass toolbar for the Remote Desktop viewer.
 *
 * Provides:
 * - Collapsed compact edge pill showing active modifier dots and one-tap expand.
 * - Direct IME text input bar for atomic CJK/Pinyin/voice commits via `RemoteDesktopInputEvent.Text`.
 * - Sticky modifier keys (single-tap one-shot highlight in Kettu Blue, double-tap lock) + navigation keys.
 * - Quick macros (`Copy`, `Paste`, `Undo`, `Switch App`), 4-tier quality selector, read-only touch lock,
 *   zoom reset pill, and danger-tinted `Disconnect` button.
 */
@Composable
internal fun RemoteDesktopFloatingToolbar(
    expanded: Boolean,
    onExpandedChange: (Boolean) -> Unit,
    isMacHost: Boolean,
    canControl: Boolean,
    touchLocked: Boolean,
    onToggleTouchLock: () -> Unit,
    quality: RemoteDesktopQuality,
    onSelectQuality: (RemoteDesktopQuality) -> Unit,
    zoom: Float,
    onResetZoom: () -> Unit,
    stickyModifiers: StickyModifierState,
    onStickyModifiersChange: (StickyModifierState) -> Unit,
    onSendKey: (code: String, extraModifiers: List<RemoteDesktopModifier>) -> Unit,
    /** Pastes what was copied on this phone, if that is newer; false when there is no such text. */
    onPasteFromPhone: () -> Boolean,
    onSendText: (String) -> Unit,
    onDisconnect: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val kettuBlue = if (colors.isDark) KettuBlueDark else KettuBlueLight
    var showImeBar by remember { mutableStateOf(false) }
    var showQualityStrip by remember { mutableStateOf(false) }
    var imeDraft by remember { mutableStateOf("") }
    val lastModTapMs = remember { mutableStateMapOf<RemoteDesktopModifier, Long>() }
    val focusRequester = remember { FocusRequester() }
    val keyboardController = LocalSoftwareKeyboardController.current

    val primaryMod = if (isMacHost) RemoteDesktopModifier.META else RemoteDesktopModifier.CTRL
    val switchAppMod = if (isMacHost) RemoteDesktopModifier.META else RemoteDesktopModifier.ALT

    LaunchedEffect(showImeBar) {
        if (showImeBar) {
            runCatching { focusRequester.requestFocus() }
            keyboardController?.show()
        } else {
            keyboardController?.hide()
        }
    }

    LaunchedEffect(canControl) {
        if (!canControl && showImeBar) {
            showImeBar = false
        }
    }

    Box(
        modifier = modifier
            .fillMaxWidth()
            .navigationBarsPadding()
            .imePadding()
            .padding(horizontal = 12.dp, vertical = 10.dp),
        contentAlignment = if (expanded) Alignment.BottomCenter else Alignment.BottomEnd,
    ) {
        if (!expanded) {
            // Compact edge pill when collapsed.
            Row(
                modifier = Modifier
                    .clip(CircleShape)
                    .background(GlassSurface)
                    .border(0.75.dp, GlassBorder, CircleShape)
                    .clickable { onExpandedChange(true) }
                    .padding(horizontal = 14.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                KettuIconView(icon = KettuIcon.Keyboard, size = 16.dp, tint = GlassInk)
                val activeMods = stickyModifiers.activeModifiers()
                if (activeMods.isNotEmpty()) {
                    Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                        activeMods.forEach { mod ->
                            Box(
                                modifier = Modifier
                                    .size(7.dp)
                                    .clip(CircleShape)
                                    .background(kettuBlue),
                            )
                        }
                    }
                }
                if (touchLocked) {
                    KettuIconView(icon = KettuIcon.Lock, size = 14.dp, tint = colors.warning)
                }
                KettuIconView(icon = KettuIcon.ChevronUp, size = 14.dp, tint = GlassInkMuted)
            }
        } else {
            Column(
                modifier = Modifier
                    .widthIn(max = 680.dp)
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(20.dp))
                    .background(GlassSurface)
                    .border(0.75.dp, GlassBorder, RoundedCornerShape(20.dp))
                    .padding(horizontal = 10.dp, vertical = 10.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                // 1. Direct IME text input bar (atomic Unicode commit for Chinese Pinyin / voice).
                AnimatedVisibility(
                    visible = showImeBar && canControl,
                    enter = expandVertically() + fadeIn(),
                    exit = shrinkVertically() + fadeOut(),
                ) {
                    fun commitImeText() {
                        val payload = imeDraft
                        if (payload.isNotEmpty()) {
                            onSendText(payload)
                            imeDraft = ""
                        } else {
                            onSendKey("Enter", emptyList())
                        }
                    }

                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(14.dp))
                            .background(GlassSurfaceInner)
                            .border(0.75.dp, GlassBorder, RoundedCornerShape(14.dp))
                            .padding(horizontal = 12.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Box(modifier = Modifier.weight(1f)) {
                            if (imeDraft.isEmpty()) {
                                Text(
                                    text = KettuStrings.t("Type or dictate text to send…"),
                                    style = KettuType.body.copy(fontSize = 14.sp),
                                    color = GlassInkMuted,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            BasicTextField(
                                value = imeDraft,
                                onValueChange = { imeDraft = it },
                                singleLine = true,
                                textStyle = KettuType.body.copy(fontSize = 14.sp, color = GlassInk),
                                cursorBrush = SolidColor(kettuBlue),
                                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send),
                                keyboardActions = KeyboardActions(onSend = { commitImeText() }),
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .focusRequester(focusRequester),
                            )
                        }
                        Box(
                            modifier = Modifier
                                .clip(RoundedCornerShape(10.dp))
                                .background(if (imeDraft.isNotEmpty()) kettuBlue else Color(0x29FFFFFF))
                                .clickable { commitImeText() }
                                .padding(horizontal = 12.dp, vertical = 6.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            KettuIconView(
                                icon = KettuIcon.Send,
                                size = 15.dp,
                                tint = if (imeDraft.isNotEmpty()) Color.White else GlassInkMuted,
                            )
                        }
                        Box(
                            modifier = Modifier
                                .size(30.dp)
                                .clip(CircleShape)
                                .background(Color(0x1FFFFFFF))
                                .clickable { showImeBar = false },
                            contentAlignment = Alignment.Center,
                        ) {
                            KettuIconView(icon = KettuIcon.Close, size = 14.dp, tint = GlassInkMuted)
                        }
                    }
                }

                // 2. Expandable 4-tier quality selector strip.
                AnimatedVisibility(
                    visible = showQualityStrip,
                    enter = expandVertically() + fadeIn(),
                    exit = shrinkVertically() + fadeOut(),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(12.dp))
                            .background(GlassSurfaceInner)
                            .padding(4.dp),
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        val tiers = listOf(
                            RemoteDesktopQuality.SMOOTH to KettuStrings.t("Smooth"),
                            RemoteDesktopQuality.AUTO to KettuStrings.t("Auto"),
                            RemoteDesktopQuality.CRISP to KettuStrings.t("Crisp"),
                            RemoteDesktopQuality.NATIVE to KettuStrings.t("Native"),
                        )
                        tiers.forEach { (tier, label) ->
                            val selected = quality == tier
                            Box(
                                modifier = Modifier
                                    .weight(1f)
                                    .clip(RoundedCornerShape(9.dp))
                                    .background(if (selected) kettuBlue else Color.Transparent)
                                    .clickable {
                                        onSelectQuality(tier)
                                        showQualityStrip = false
                                    }
                                    .padding(vertical = 7.dp),
                                contentAlignment = Alignment.Center,
                            ) {
                                Text(
                                    text = label,
                                    style = KettuType.buttonSmall.copy(
                                        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                                    ),
                                    color = if (selected) Color.White else GlassInkMuted,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                    }
                }

                // 3. Sticky modifiers + navigation keys row.
                if (canControl) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        val modifierOrder = if (isMacHost) {
                            listOf(
                                RemoteDesktopModifier.META to "⌘",
                                RemoteDesktopModifier.ALT to "⌥",
                                RemoteDesktopModifier.CTRL to "⌃",
                                RemoteDesktopModifier.SHIFT to "⇧",
                            )
                        } else {
                            listOf(
                                RemoteDesktopModifier.CTRL to "Ctrl",
                                RemoteDesktopModifier.ALT to "Alt",
                                RemoteDesktopModifier.META to "Win",
                                RemoteDesktopModifier.SHIFT to "⇧",
                            )
                        }

                        modifierOrder.forEach { (mod, label) ->
                            val modState = stickyModifiers.modeOf(mod)
                            StickyModifierKeyCap(
                                label = label,
                                mode = modState,
                                activeBlue = kettuBlue,
                                onClick = {
                                    val now = SystemClock.uptimeMillis()
                                    val prev = lastModTapMs[mod]
                                    val (nextState, locked) = stickyModifiers.onTimedTap(
                                        modifier = mod,
                                        nowMs = now,
                                        previousTapMs = prev,
                                    )
                                    lastModTapMs[mod] = if (locked) 0L else now
                                    onStickyModifiersChange(nextState)
                                },
                            )
                        }

                        Box(
                            modifier = Modifier
                                .width(1.dp)
                                .height(20.dp)
                                .background(GlassBorder),
                        )

                        ToolbarKeyCap(label = "Esc", onClick = { onSendKey("Escape", emptyList()) })
                        ToolbarKeyCap(label = "Tab", onClick = { onSendKey("Tab", emptyList()) })
                        ToolbarKeyCap(label = "⏎", onClick = { onSendKey("Enter", emptyList()) })
                        ToolbarKeyCap(label = "⌫", onClick = { onSendKey("Backspace", emptyList()) })
                        ToolbarIconKeyCap(icon = KettuIcon.ArrowLeft, contentDescription = "Left", onClick = { onSendKey("ArrowLeft", emptyList()) })
                        ToolbarIconKeyCap(icon = KettuIcon.ArrowUp, contentDescription = "Up", onClick = { onSendKey("ArrowUp", emptyList()) })
                        ToolbarIconKeyCap(icon = KettuIcon.ArrowDown, contentDescription = "Down", onClick = { onSendKey("ArrowDown", emptyList()) })
                        ToolbarIconKeyCap(icon = KettuIcon.ArrowRight, contentDescription = "Right", onClick = { onSendKey("ArrowRight", emptyList()) })
                    }
                }

                // 4. Primary action bar: IME, quick macros, quality, read-only lock, zoom reset, disconnect, collapse.
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (canControl) {
                        ToolbarPillAction(
                            icon = KettuIcon.Keyboard,
                            label = KettuStrings.t("Keyboard"),
                            selected = showImeBar,
                            accent = kettuBlue,
                            onClick = { showImeBar = !showImeBar },
                        )
                        ToolbarPillAction(
                            icon = KettuIcon.Copy,
                            label = KettuStrings.t("Copy"),
                            onClick = { onSendKey("KeyC", listOf(primaryMod)) },
                        )
                        ToolbarPillAction(
                            icon = KettuIcon.FileEdit,
                            label = KettuStrings.t("Paste"),
                            onClick = { if (!onPasteFromPhone()) onSendKey("KeyV", listOf(primaryMod)) },
                        )
                        ToolbarPillAction(
                            icon = KettuIcon.Undo,
                            label = KettuStrings.t("Undo"),
                            onClick = { onSendKey("KeyZ", listOf(primaryMod)) },
                        )
                        ToolbarPillAction(
                            icon = KettuIcon.Swap,
                            label = KettuStrings.t("Switch App"),
                            onClick = { onSendKey("Tab", listOf(switchAppMod)) },
                        )
                    }

                    ToolbarPillAction(
                        icon = KettuIcon.Sliders,
                        label = localizedQualityLabel(quality),
                        selected = showQualityStrip,
                        accent = kettuBlue,
                        onClick = { showQualityStrip = !showQualityStrip },
                    )

                    ToolbarPillAction(
                        icon = if (touchLocked) KettuIcon.Lock else KettuIcon.Eye,
                        label = if (touchLocked) KettuStrings.t("Touch locked") else KettuStrings.t("Read-only"),
                        selected = touchLocked,
                        accent = colors.warning,
                        onClick = onToggleTouchLock,
                    )

                    if (zoom > 1.05f) {
                        ToolbarPillAction(
                            icon = KettuIcon.Fit,
                            label = "${String.format("%.1f", zoom)}×",
                            onClick = onResetZoom,
                        )
                    }

                    // Danger-tinted Disconnect pill.
                    Row(
                        modifier = Modifier
                            .clip(RoundedCornerShape(12.dp))
                            .background(colors.dangerTint.copy(alpha = 0.85f))
                            .border(0.75.dp, colors.dangerStrong.copy(alpha = 0.45f), RoundedCornerShape(12.dp))
                            .clickable(onClick = onDisconnect)
                            .padding(horizontal = 10.dp, vertical = 7.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.Power, size = 14.dp, tint = colors.dangerStrong)
                        Text(
                            text = KettuStrings.t("Disconnect"),
                            style = KettuType.buttonSmall.copy(fontWeight = FontWeight.SemiBold),
                            color = colors.dangerStrong,
                            maxLines = 1,
                        )
                    }

                    // Collapse toolbar to compact edge pill.
                    Box(
                        modifier = Modifier
                            .size(32.dp)
                            .clip(CircleShape)
                            .background(GlassSurfaceInner)
                            .border(0.75.dp, GlassBorder, CircleShape)
                            .clickable {
                                showImeBar = false
                                showQualityStrip = false
                                onExpandedChange(false)
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        KettuIconView(icon = KettuIcon.ChevronDown, size = 15.dp, tint = GlassInkMuted)
                    }
                }
            }
        }
    }
}

@Composable
private fun StickyModifierKeyCap(
    label: String,
    mode: StickyModifierMode,
    activeBlue: Color,
    onClick: () -> Unit,
) {
    val bg = when (mode) {
        StickyModifierMode.OFF -> GlassSurfaceInner
        StickyModifierMode.ONE_SHOT -> activeBlue.copy(alpha = 0.30f)
        StickyModifierMode.LOCKED -> activeBlue
    }
    val border = when (mode) {
        StickyModifierMode.OFF -> GlassBorder
        StickyModifierMode.ONE_SHOT -> activeBlue
        StickyModifierMode.LOCKED -> activeBlue
    }
    val fg = when (mode) {
        StickyModifierMode.OFF -> GlassInk
        StickyModifierMode.ONE_SHOT -> Color.White
        StickyModifierMode.LOCKED -> Color.White
    }

    Row(
        modifier = Modifier
            .clip(RoundedCornerShape(10.dp))
            .background(bg)
            .border(1.dp, border, RoundedCornerShape(10.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 11.dp, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Text(
            text = label,
            style = KettuType.buttonSmall.copy(fontWeight = FontWeight.SemiBold, fontSize = 13.sp),
            color = fg,
            maxLines = 1,
        )
        if (mode == StickyModifierMode.LOCKED) {
            Box(
                modifier = Modifier
                    .size(5.dp)
                    .clip(CircleShape)
                    .background(Color.White),
            )
        }
    }
}

@Composable
private fun ToolbarKeyCap(
    label: String,
    onClick: () -> Unit,
) {
    Box(
        modifier = Modifier
            .clip(RoundedCornerShape(10.dp))
            .background(GlassSurfaceInner)
            .border(0.75.dp, GlassBorder, RoundedCornerShape(10.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 7.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = label,
            style = KettuType.buttonSmall.copy(fontWeight = FontWeight.Medium, fontSize = 12.sp),
            color = GlassInk,
            maxLines = 1,
        )
    }
}

@Composable
private fun ToolbarIconKeyCap(
    icon: KettuIcon,
    contentDescription: String,
    onClick: () -> Unit,
) {
    Box(
        modifier = Modifier
            .size(32.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(GlassSurfaceInner)
            .border(0.75.dp, GlassBorder, RoundedCornerShape(10.dp))
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        KettuIconView(icon = icon, size = 14.dp, tint = GlassInk, contentDescription = contentDescription)
    }
}

@Composable
private fun ToolbarPillAction(
    icon: KettuIcon,
    label: String,
    selected: Boolean = false,
    accent: Color = KettuBlueDark,
    onClick: () -> Unit,
) {
    Row(
        modifier = Modifier
            .clip(RoundedCornerShape(12.dp))
            .background(if (selected) accent.copy(alpha = 0.28f) else GlassSurfaceInner)
            .border(0.75.dp, if (selected) accent else GlassBorder, RoundedCornerShape(12.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        KettuIconView(
            icon = icon,
            size = 14.dp,
            tint = if (selected) Color.White else GlassInkMuted,
        )
        Text(
            text = label,
            style = KettuType.buttonSmall.copy(fontWeight = FontWeight.Medium),
            color = if (selected) Color.White else GlassInk,
            maxLines = 1,
        )
    }
}

internal fun localizedQualityLabel(quality: RemoteDesktopQuality): String = when (quality) {
    RemoteDesktopQuality.AUTO -> KettuStrings.t("Auto")
    RemoteDesktopQuality.SMOOTH -> KettuStrings.t("Smooth")
    RemoteDesktopQuality.CRISP -> KettuStrings.t("Crisp")
    RemoteDesktopQuality.NATIVE -> KettuStrings.t("Native")
}
