package cn.sparkon.tutti.theme

import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import sh.kettu.kit.model.KettuResolvedRadii
import sh.kettu.kit.model.KettuThemeConstants
import sh.kettu.kit.model.KettuThemeVariant
import sh.kettu.kit.model.ProjectIconColor
import sh.kettu.kit.model.ThemeColorRGBA
import sh.kettu.kit.terminal.TerminalEmulator

/**
 * Semantic color palette for Kettu Android, aligned 1:1 with desktop and iOS light/dark tokens.
 * Theme packages may override mapped surface, border, text, accent, status, diff, syntax,
 * component, and terminal ANSI tokens; unmapped tokens fall back cleanly to built-in defaults,
 * and Kettu / agent brand marks stay invariant.
 */
@Immutable
data class KettuColors(
    val isDark: Boolean,
    // Grounds and surfaces
    val app: Color,
    val desk: Color,
    val card: Color,
    val subtle: Color,
    val raised: Color,
    val hover: Color,
    val selected: Color,
    val codeBlock: Color,
    val codeBlockRing: Color,
    val svgPaper: Color,
    val svgPaperMuted: Color,
    val planPaper: Color,
    val tray: Color,
    val composerCard: Color,
    val scrim: Color,
    // Text and hairlines
    val ink: Color,
    val ink2: Color,
    val ink3: Color,
    val faint: Color,
    val disabled: Color,
    val iconInk: Color,
    val prose: Color,
    val threadInk: Color,
    val threadText: Color,
    val threadMuted: Color,
    val threadFaint: Color,
    val threadRail: Color,
    val line: Color,
    val lineSubtle: Color,
    val lineStrong: Color,
    val folder: Color,
    val selection: Color,
    val searchMark: Color,
    // Ink-filled controls and toast
    val inkFill: Color,
    val onFill: Color,
    val toast: Color,
    val toastInk: Color,
    // Control accents
    val control: Color,
    val controlTint: Color,
    val primaryBg: Color,
    val primaryInk: Color,
    val switchOn: Color,
    val track: Color,
    // Brand fox orange (invariant across themes) and attention tokens
    val fox: Color,
    val att: Color,
    val attDot: Color,
    val attTint: Color,
    val attRing: Color,
    // Semantic status colors
    val success: Color,
    val ok: Color,
    val successTint: Color,
    val successEdge: Color,
    val online: Color,
    val warning: Color,
    val warningTint: Color,
    val danger: Color,
    val dangerStrong: Color,
    val dangerTint: Color,
    val dangerBorder: Color,
    val violet: Color,
    val violetTint: Color,
    val merged: Color,
    val mergedTint: Color,
    val info: Color,
    val infoTint: Color,
    val ultra: Color,
    // Code, diff, and GitHub states
    val codeInlineBg: Color,
    val codeInline: Color,
    val added: Color,
    val removed: Color,
    val diffAdd: Color,
    val diffDel: Color,
    val diffAddWord: Color,
    val diffDelWord: Color,
    val ghOpen: Color,
    val ghMerged: Color,
    val ghClosed: Color,
    val ghDraft: Color,
    // Syntax highlighting tokens
    val syntaxKeyword: Color,
    val syntaxString: Color,
    val syntaxNumber: Color,
    val syntaxFunction: Color,
    val syntaxType: Color,
    val syntaxComment: Color,
    // Terminal palette (background, foreground, cursor, selection, and 16 ANSI slots)
    val terminalBg: Color,
    val terminalFg: Color,
    val terminalCursor: Color,
    val terminalSelection: Color,
    val terminalAnsi: List<Color>,
    val hasCustomTerminalColors: Boolean = false,
    // Live pane operator states
    val paneAgent: Color,
    val paneAgentInk: Color,
    val paneAsks: Color,
    val paneAsksInk: Color,
    val paneYou: Color,
    val paneYouInk: Color,
    // Usage and chart tokens
    val limitOk: Color,
    val limitWarn: Color,
    val limitBad: Color,
    val ringTrack: Color,
    val chart: Color,
    val todBar: Color,
    val todPeak: Color,
    val activity: List<Color>,
    val chartSeries: List<Color>,
    val series: List<Color>,
    val share: List<Color>,
    val rest: Color,
    val tokenParts: List<Color>,
    val contextSources: List<Color>,
    val usageGreen: Color,
    val usageBlue: Color,
    val usageOrange: Color,
    val usageRed: Color,
    // Theme-adapted preset colors for custom project icons (matching desktop tokens.css).
    val projectIconRed: Color,
    val projectIconOrange: Color,
    val projectIconYellow: Color,
    val projectIconGreen: Color,
    val projectIconBlue: Color,
    val projectIconPurple: Color,
    val projectIconPink: Color,
    val projectIconSlate: Color,
) {
    val planWarnText: Color get() = warning
    val planBadText: Color get() = danger

    /** Resolves a theme-adapted preset color token for built-in project icons. */
    fun projectIconColor(color: ProjectIconColor): Color = when (color) {
        ProjectIconColor.Red -> projectIconRed
        ProjectIconColor.Orange -> projectIconOrange
        ProjectIconColor.Yellow -> projectIconYellow
        ProjectIconColor.Green -> projectIconGreen
        ProjectIconColor.Blue -> projectIconBlue
        ProjectIconColor.Purple -> projectIconPurple
        ProjectIconColor.Pink -> projectIconPink
        ProjectIconColor.Slate -> projectIconSlate
    }
}

private fun hex(rgb: Long, alpha: Float = 1f): Color = Color(rgb or 0xFF000000L).copy(alpha = alpha)

private val DefaultTerminalAnsiColors: List<Color> =
    (TerminalEmulator.ANSI_STD_COLORS.toList() + TerminalEmulator.ANSI_BRIGHT_COLORS.toList()).map { Color(it) }

private val AnsiTokenOrder: List<String> = listOf(
    "ansi-black",
    "ansi-red",
    "ansi-green",
    "ansi-yellow",
    "ansi-blue",
    "ansi-magenta",
    "ansi-cyan",
    "ansi-white",
    "ansi-bright-black",
    "ansi-bright-red",
    "ansi-bright-green",
    "ansi-bright-yellow",
    "ansi-bright-blue",
    "ansi-bright-magenta",
    "ansi-bright-cyan",
    "ansi-bright-white",
)

val LightKettuColors = KettuColors(
    isDark = false,
    app = hex(0xFFFFFF),
    desk = hex(0xF6F6F7),
    card = hex(0xFFFFFF),
    subtle = hex(0xF4F4F5),
    raised = hex(0xFFFFFF),
    hover = hex(0x000000, 0.04f),
    selected = hex(0x000000, 0.06f),
    codeBlock = hex(0xF5F5F7),
    codeBlockRing = Color.Transparent,
    svgPaper = Color.Transparent,
    svgPaperMuted = hex(0x000000, 0.52f),
    planPaper = hex(0xFBFAF7),
    tray = hex(0xF4F4F4),
    composerCard = hex(0xFFFFFF),
    scrim = hex(0x10161E, 0.32f),
    ink = hex(0x1F1F1F),
    ink2 = hex(0x5C5C5C),
    ink3 = hex(0x6E6E6E),
    faint = hex(0x9A9A9A),
    disabled = hex(0xB0B0B0),
    iconInk = hex(0x636363),
    prose = hex(0x000000, 0.80f),
    threadInk = hex(0x000000, 0.88f),
    threadText = hex(0x000000, 0.64f),
    threadMuted = hex(0x000000, 0.52f),
    threadFaint = hex(0x000000, 0.42f),
    threadRail = hex(0x7FAFEF),
    line = hex(0x000000, 0.10f),
    lineSubtle = hex(0x000000, 0.06f),
    lineStrong = hex(0x000000, 0.16f),
    folder = hex(0x47A5F5),
    selection = hex(0x0060E2, 0.18f),
    searchMark = hex(0xFACC15, 0.45f),
    inkFill = hex(0x1B1C1F),
    onFill = hex(0xFFFFFF),
    toast = hex(0x161C24),
    toastInk = hex(0xE9EDF2),
    control = hex(0x0060E2),
    controlTint = hex(0x0060E2, 0.07f),
    primaryBg = hex(0x0060E2, 0.09f),
    primaryInk = hex(0x0A59CC),
    switchOn = hex(0x3C85E9),
    track = hex(0xD5DAE1),
    fox = hex(0xF2581B),
    att = hex(0xC2410C),
    attDot = hex(0xFA5615),
    attTint = hex(0xFFF4EE),
    attRing = hex(0xFA5615, 0.30f),
    success = hex(0x2E7550),
    ok = hex(0x22A06B),
    successTint = hex(0xEAF1ED),
    successEdge = hex(0x2E7550, 0.22f),
    online = hex(0x2FB26A),
    warning = hex(0x936600),
    warningTint = hex(0xF9F4E6),
    danger = hex(0xAC3B2D),
    dangerStrong = hex(0xDC3F3A),
    dangerTint = hex(0xFAF3F2),
    dangerBorder = hex(0xF0DCD9),
    violet = hex(0x7A5CC0),
    violetTint = hex(0xF2EEFA),
    merged = hex(0x6F4C8E),
    mergedTint = hex(0xF3EFF6),
    info = hex(0x48525F),
    infoTint = hex(0xF1F2F4),
    ultra = hex(0x7C3AED),
    codeInlineBg = hex(0xF2581B, 0.10f),
    codeInline = hex(0xA8431C),
    added = hex(0x1A7F4B),
    removed = hex(0xDC2626),
    diffAdd = hex(0x1A7F4B, 0.09f),
    diffDel = hex(0xCF222E, 0.07f),
    diffAddWord = hex(0x1A7F4B, 0.22f),
    diffDelWord = hex(0xCF222E, 0.20f),
    ghOpen = hex(0x1A7F37),
    ghMerged = hex(0x8250DF),
    ghClosed = hex(0xCF222E),
    ghDraft = hex(0x6E7781),
    syntaxKeyword = hex(0xCF222E),
    syntaxString = hex(0x0A3069),
    syntaxNumber = hex(0x0550AE),
    syntaxFunction = hex(0x8250DF),
    syntaxType = hex(0x953800),
    syntaxComment = hex(0x6E7781),
    terminalBg = hex(0x121316),
    terminalFg = hex(0xE6E8EC),
    terminalCursor = hex(0xF2581B),
    terminalSelection = hex(0x0060E2, 0.28f),
    terminalAnsi = DefaultTerminalAnsiColors,
    paneAgent = hex(0xF2581B),
    paneAgentInk = hex(0xB33F0E),
    paneAsks = hex(0xA855F7),
    paneAsksInk = hex(0x7E22CE),
    paneYou = hex(0x0EA5E9),
    paneYouInk = hex(0x0369A1),
    limitOk = hex(0x2A78D6),
    limitWarn = hex(0xE5A000),
    limitBad = hex(0xDC3F3A),
    ringTrack = hex(0x000000, 0.09f),
    chart = hex(0x2A78D6),
    todBar = hex(0xF8AD88),
    todPeak = hex(0xFA5615),
    activity = listOf(hex(0x141A22, 0.06f), hex(0xFBD9C8), hex(0xF8AD88), hex(0xF47F47), hex(0xE8540F)),
    chartSeries = listOf(hex(0x2A78D6), hex(0xEB6834), hex(0x1BAF7A), hex(0xEDA100), hex(0x7E8792), hex(0xA3AAB3)),
    series = listOf(hex(0x2F6BFF), hex(0x8B5CF6), hex(0x14B8A6), hex(0xF59E0B), hex(0xEC4899), hex(0x64748B)),
    share = listOf(hex(0xC14B24), hex(0xFA5615), hex(0xFF9370), hex(0xFFBBA3), hex(0xFFDACD)),
    rest = hex(0xBEBEBE),
    tokenParts = listOf(hex(0x2A78D6), hex(0x7CB6F4), hex(0x1BAF7A), hex(0xEB6834), hex(0x8B5CF6)),
    contextSources = listOf(hex(0x2A78D6), hex(0xEB6834), hex(0x1BAF7A), hex(0xEDA100), hex(0x7E8792), hex(0xA3AAB3), hex(0xC5CAD1)),
    usageGreen = hex(0x2B9A3F),
    usageBlue = hex(0x2A78D6),
    usageOrange = hex(0xD46A00),
    usageRed = hex(0xDC3F3A),
    projectIconRed = hex(0xCF4237),
    projectIconOrange = hex(0xD45E16),
    projectIconYellow = hex(0xB07908),
    projectIconGreen = hex(0x2A854E),
    projectIconBlue = hex(0x246FD1),
    projectIconPurple = hex(0x7A56C4),
    projectIconPink = hex(0xC44474),
    projectIconSlate = hex(0x626D7C),
)

val DarkKettuColors = KettuColors(
    isDark = true,
    app = hex(0x141416),
    desk = hex(0x0E0E10),
    card = hex(0x212124),
    subtle = hex(0x2A2A2D),
    raised = hex(0x333336),
    hover = hex(0xFFFFFF, 0.06f),
    selected = hex(0xFFFFFF, 0.09f),
    codeBlock = hex(0x1B1B1F),
    codeBlockRing = hex(0xFFFFFF, 0.05f),
    svgPaper = hex(0xECECEF),
    svgPaperMuted = hex(0x5C5C63),
    planPaper = hex(0x1B1B1D),
    tray = hex(0x1D1D20),
    composerCard = hex(0x1B1B1E),
    scrim = hex(0x000000, 0.52f),
    ink = hex(0xE9E9EA),
    ink2 = hex(0xABABAD),
    ink3 = hex(0x98989B),
    faint = hex(0x77777A),
    disabled = hex(0x5E5E62),
    iconInk = hex(0xA5A5A7),
    prose = hex(0xFFFFFF, 0.84f),
    threadInk = hex(0xFFFFFF, 0.90f),
    threadText = hex(0xFFFFFF, 0.66f),
    threadMuted = hex(0xFFFFFF, 0.54f),
    threadFaint = hex(0xFFFFFF, 0.42f),
    threadRail = hex(0x3F6FB8),
    line = hex(0xFFFFFF, 0.12f),
    lineSubtle = hex(0xFFFFFF, 0.08f),
    lineStrong = hex(0xFFFFFF, 0.18f),
    folder = hex(0x4AA3F0),
    selection = hex(0x5B9AFF, 0.30f),
    searchMark = hex(0xFACC15, 0.30f),
    inkFill = hex(0xECECEE),
    onFill = hex(0x141416),
    toast = hex(0x2B2B2F),
    toastInk = hex(0xE9EDF2),
    control = hex(0x5B9AFF),
    controlTint = hex(0x5B9AFF, 0.11f),
    primaryBg = hex(0x5B9AFF, 0.16f),
    primaryInk = hex(0xA3C6FF),
    switchOn = hex(0x4D8DFF),
    track = hex(0x3A424D),
    fox = hex(0xF2581B),
    att = hex(0xFB8A55),
    attDot = hex(0xFA6E28),
    attTint = hex(0x2E211B),
    attRing = hex(0xFA6E28, 0.34f),
    success = hex(0x6FBF8F),
    ok = hex(0x3FBF86),
    successTint = hex(0x1C2B25),
    successEdge = hex(0x6FBF8F, 0.26f),
    online = hex(0x2FB26A),
    warning = hex(0xD9B463),
    warningTint = hex(0x2D281C),
    danger = hex(0xEA8A7D),
    dangerStrong = hex(0xE5605A),
    dangerTint = hex(0x2D2022),
    dangerBorder = hex(0x4A3034),
    violet = hex(0xA78DF0),
    violetTint = hex(0x29243A),
    merged = hex(0xB798D4),
    mergedTint = hex(0x2A2333),
    info = hex(0xAEB6C1),
    infoTint = hex(0x26292E),
    ultra = hex(0xB79CFF),
    codeInlineBg = hex(0xFF6A2B, 0.14f),
    codeInline = hex(0xF2A27C),
    added = hex(0x5CC08E),
    removed = hex(0xF87171),
    diffAdd = hex(0x3FB978, 0.13f),
    diffDel = hex(0xF85149, 0.11f),
    diffAddWord = hex(0x3FB978, 0.28f),
    diffDelWord = hex(0xF85149, 0.28f),
    ghOpen = hex(0x3FB950),
    ghMerged = hex(0xA371F7),
    ghClosed = hex(0xF85149),
    ghDraft = hex(0x8B949E),
    syntaxKeyword = hex(0xFF7B72),
    syntaxString = hex(0xA5D6FF),
    syntaxNumber = hex(0x79C0FF),
    syntaxFunction = hex(0xD2A8FF),
    syntaxType = hex(0xFFA657),
    syntaxComment = hex(0x8B949E),
    terminalBg = hex(0x121316),
    terminalFg = hex(0xE6E8EC),
    terminalCursor = hex(0xF2581B),
    terminalSelection = hex(0x5B9AFF, 0.34f),
    terminalAnsi = DefaultTerminalAnsiColors,
    paneAgent = hex(0xFF6A2B),
    paneAgentInk = hex(0xFFA47A),
    paneAsks = hex(0xC084FC),
    paneAsksInk = hex(0xE4C8FF),
    paneYou = hex(0x38BDF8),
    paneYouInk = hex(0xA5E0FB),
    limitOk = hex(0x3987E5),
    limitWarn = hex(0xD4A017),
    limitBad = hex(0xE5605A),
    ringTrack = hex(0xFFFFFF, 0.12f),
    chart = hex(0x3987E5),
    todBar = hex(0x8F4320),
    todPeak = hex(0xFA6E28),
    activity = listOf(hex(0x2A2A2D), hex(0x5A2F1D), hex(0x8F4320), hex(0xC9571C), hex(0xFF6A2B)),
    chartSeries = listOf(hex(0x3987E5), hex(0xD95926), hex(0x199E70), hex(0xC98500), hex(0x8A939E), hex(0x69727D)),
    series = listOf(hex(0x2F6BFF), hex(0x8B5CF6), hex(0x14B8A6), hex(0xF59E0B), hex(0xEC4899), hex(0x64748B)),
    share = listOf(hex(0xFA8F62), hex(0xFA6E28), hex(0xAF5630), hex(0x7A442F), hex(0x50342C)),
    rest = hex(0x5A5A5E),
    tokenParts = listOf(hex(0x3987E5), hex(0x7BB6F8), hex(0x22B57F), hex(0xEE7444), hex(0xA17DFF)),
    contextSources = listOf(hex(0x3987E5), hex(0xD95926), hex(0x199E70), hex(0xC98500), hex(0x8A939E), hex(0x69727D), hex(0x4F5761)),
    usageGreen = hex(0x4CC15A),
    usageBlue = hex(0x3987E5),
    usageOrange = hex(0xF2A03D),
    usageRed = hex(0xE5605A),
    projectIconRed = hex(0xF07B72),
    projectIconOrange = hex(0xF5904C),
    projectIconYellow = hex(0xE6B84C),
    projectIconGreen = hex(0x5CC185),
    projectIconBlue = hex(0x68A6F8),
    projectIconPurple = hex(0xA98BE8),
    projectIconPink = hex(0xEB7CA4),
    projectIconSlate = hex(0x9AA4B2),
)

val LocalKettuColors = staticCompositionLocalOf { LightKettuColors }
val LocalKettuRadii = staticCompositionLocalOf { KettuResolvedRadii.BUILT_IN }

/** Converts a parsed CSS [ThemeColorRGBA] into a Jetpack Compose [Color]. */
fun ThemeColorRGBA.toComposeColor(): Color = Color(
    red = clampedR.toFloat(),
    green = clampedG.toFloat(),
    blue = clampedB.toFloat(),
    alpha = clampedA.toFloat(),
)

/** Parses a resolved theme token map (`token -> CSS color or safe gradient`) into typed RGBA values. */
fun parseThemeColorOverrides(raw: Map<String, String>): Map<String, ThemeColorRGBA> {
    if (raw.isEmpty()) return emptyMap()
    val out = LinkedHashMap<String, ThemeColorRGBA>(raw.size)
    for ((token, css) in raw) {
        if (token !in KettuThemeConstants.knownColorTokens) continue
        val parsed = if (token in KettuThemeConstants.backgroundColorTokens) {
            ThemeColorRGBA.parseOrGradientFallback(css)
        } else {
            ThemeColorRGBA.parse(css)
        }
        if (parsed != null) out[token] = parsed
    }
    return out
}

/**
 * Applies desktop/iOS CSS theme token overrides onto this [KettuColors] palette.
 * Returns `this` unchanged when [overrides] is empty so built-in Kettu light/dark defaults
 * (including Kettu blue `#3C85E9` / `#4D8DFF` switches) stay exact.
 */
fun KettuColors.withThemeOverrides(overrides: Map<String, ThemeColorRGBA>): KettuColors {
    if (overrides.isEmpty()) return this

    fun pick(vararg keys: String): Color? {
        for (key in keys) {
            val hit = overrides[key]
            if (hit != null) return hit.toComposeColor()
        }
        return null
    }

    fun pickTinted(lightAlpha: Float, darkAlpha: Float, vararg keys: String): Color? {
        for (key in keys) {
            val hit = overrides[key]
            if (hit != null) {
                val alpha = if (isDark) darkAlpha else lightAlpha
                return Color(
                    red = hit.clampedR.toFloat(),
                    green = hit.clampedG.toFloat(),
                    blue = hit.clampedB.toFloat(),
                    alpha = alpha,
                )
            }
        }
        return null
    }

    var ansiCustomized = false
    val resolvedAnsi = AnsiTokenOrder.mapIndexed { idx, token ->
        val hit = overrides[token]
        if (hit != null) {
            ansiCustomized = true
            hit.toComposeColor()
        } else {
            terminalAnsi.getOrElse(idx) { DefaultTerminalAnsiColors[idx] }
        }
    }
    val termBg = pick("terminal-background")
    val termFg = pick("terminal-foreground")
    val termCursor = pick("terminal-cursor")
    val termSelection = pick("terminal-selection")
    val hasCustomTerm = ansiCustomized || termBg != null || termFg != null || termCursor != null || termSelection != null

    return copy(
        // Grounds
        app = pick("bg-app") ?: app,
        desk = pick("bg-sidebar", "bg-subtle") ?: desk,
        card = pick("bg-surface") ?: card,
        subtle = pick("bg-subtle") ?: subtle,
        raised = pick("bg-raised", "bg-surface") ?: raised,
        hover = pick("bg-hover") ?: hover,
        selected = pick("bg-selected") ?: selected,
        codeBlock = pick("bg-code-block") ?: codeBlock,
        planPaper = pick("bg-surface") ?: planPaper,
        tray = pick("composer-tray-bg", "bg-sidebar", "bg-subtle") ?: tray,
        composerCard = pick("composer-bg", "bg-surface") ?: composerCard,
        scrim = pick("scrim") ?: scrim,
        // Text & lines
        ink = pick("text-primary") ?: ink,
        ink2 = pick("text-secondary") ?: ink2,
        ink3 = pick("text-tertiary") ?: ink3,
        faint = pick("text-placeholder") ?: faint,
        disabled = pick("text-disabled") ?: disabled,
        iconInk = pick("icon-default") ?: iconInk,
        prose = pick("message-agent-fg", "text-primary") ?: prose,
        threadInk = pick("message-agent-fg", "text-primary") ?: threadInk,
        threadText = pick("text-secondary") ?: threadText,
        threadMuted = pick("text-tertiary") ?: threadMuted,
        threadFaint = pick("text-placeholder") ?: threadFaint,
        line = pick("border-default") ?: line,
        lineSubtle = pick("border-subtle") ?: lineSubtle,
        lineStrong = pick("border-strong") ?: lineStrong,
        selection = pick("selection") ?: selection,
        searchMark = pick("mark") ?: searchMark,
        // Ink fill & toast
        inkFill = pick("composer-send-bg", "text-primary") ?: inkFill,
        onFill = pick("composer-send-fg", "primary-foreground", "bg-surface") ?: onFill,
        toast = pick("toast") ?: toast,
        toastInk = pick("toast-foreground") ?: toastInk,
        // Controls
        control = pick("control-on", "primary-from", "attention") ?: control,
        controlTint = pickTinted(0.10f, 0.16f, "control-on", "primary-from", "attention") ?: controlTint,
        primaryBg = pickTinted(0.12f, 0.20f, "control-on", "primary-from", "attention") ?: primaryBg,
        primaryInk = pick("control-on", "primary-from", "attention") ?: primaryInk,
        switchOn = pick("switch-on", "control-on", "attention") ?: switchOn,
        track = pick("switch-off", "track", "border-default") ?: track,
        // Attention (`fox` remains fixed brand color across all themes)
        att = pick("attention") ?: att,
        attDot = pick("attention-dot", "attention") ?: attDot,
        attTint = pickTinted(0.10f, 0.16f, "attention") ?: attTint,
        attRing = pickTinted(0.30f, 0.34f, "attention-dot", "attention") ?: attRing,
        // States
        success = pick("success") ?: success,
        ok = pick("success") ?: ok,
        successTint = pick("success-tint") ?: successTint,
        successEdge = pickTinted(0.22f, 0.26f, "success") ?: successEdge,
        online = pick("status-dot-live", "success") ?: online,
        warning = pick("warning") ?: warning,
        warningTint = pick("warning-tint") ?: warningTint,
        danger = pick("danger") ?: danger,
        dangerStrong = pick("button-destructive-bg", "danger") ?: dangerStrong,
        dangerTint = pick("danger-tint") ?: dangerTint,
        dangerBorder = pick("danger-border") ?: dangerBorder,
        merged = pick("merged") ?: merged,
        mergedTint = pickTinted(0.12f, 0.18f, "merged") ?: mergedTint,
        info = pick("info") ?: info,
        infoTint = pick("info-tint") ?: infoTint,
        // Code, syntax, and diffs
        codeInlineBg = pick("bg-code-inline") ?: codeInlineBg,
        codeInline = pick("code-inline") ?: codeInline,
        added = pick("code-success", "success") ?: added,
        removed = pick("code-danger", "danger") ?: removed,
        diffAdd = pick("diff-add") ?: diffAdd,
        diffDel = pick("diff-del") ?: diffDel,
        diffAddWord = pick("diff-add-word") ?: diffAddWord,
        diffDelWord = pick("diff-del-word") ?: diffDelWord,
        syntaxKeyword = pick("syntax-keyword") ?: syntaxKeyword,
        syntaxString = pick("syntax-string") ?: syntaxString,
        syntaxNumber = pick("syntax-number") ?: syntaxNumber,
        syntaxFunction = pick("syntax-function") ?: syntaxFunction,
        syntaxType = pick("syntax-type") ?: syntaxType,
        syntaxComment = pick("syntax-comment") ?: syntaxComment,
        // Terminal palette
        terminalBg = termBg ?: terminalBg,
        terminalFg = termFg ?: terminalFg,
        terminalCursor = termCursor ?: terminalCursor,
        terminalSelection = termSelection ?: terminalSelection,
        terminalAnsi = resolvedAnsi,
        hasCustomTerminalColors = hasCustomTerm,
        // Usage limits and series
        limitOk = pick("limit-ok") ?: limitOk,
        limitWarn = pick("limit-warn") ?: limitWarn,
        limitBad = pick("limit-bad") ?: limitBad,
        usageGreen = pick("usage-green") ?: usageGreen,
        usageBlue = pick("usage-blue") ?: usageBlue,
        usageOrange = pick("usage-orange") ?: usageOrange,
        usageRed = pick("usage-red") ?: usageRed,
    )
}

/** Resolves a [KettuThemeVariant] (including fallback inheritance) onto this [KettuColors]. */
fun KettuColors.withThemeVariant(variant: KettuThemeVariant): KettuColors =
    withThemeOverrides(parseThemeColorOverrides(variant.resolvedColors()))

/** Convenient accessor for the active semantic palette and corner radii. */
object Palette {
    val colors: KettuColors
        @Composable
        get() = LocalKettuColors.current

    val radii: KettuResolvedRadii
        @Composable
        get() = LocalKettuRadii.current
}
