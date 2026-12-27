package cn.sparkon.tutti.theme

import android.graphics.Color
import android.os.Build
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material.ripple.RippleAlpha
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.LocalRippleConfiguration
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RippleConfiguration
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.ExperimentalTextApi
import androidx.compose.ui.text.PlatformTextStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineHeightStyle
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.sp
import cn.sparkon.tutti.R
import cn.sparkon.tutti.system.KettuAppIcon
import cn.sparkon.tutti.ui.common.KettuPressIndication
import sh.kettu.kit.model.KettuColorModePolicy
import sh.kettu.kit.model.KettuColorModePreference
import sh.kettu.kit.model.KettuResolvedRadii
import kotlin.math.roundToInt

/** In-app appearance mode (follow system, light, or dark). */
enum class AppearanceMode(val key: String) {
    System("system"),
    Light("light"),
    Dark("dark");

    fun toPolicyPreference(): KettuColorModePreference = when (this) {
        System -> KettuColorModePreference.SYSTEM
        Light -> KettuColorModePreference.LIGHT
        Dark -> KettuColorModePreference.DARK
    }

    companion object {
        fun fromKey(key: String?): AppearanceMode = entries.firstOrNull { it.key == key } ?: System
    }
}

/** Seven-step text scale presets matching Appearance settings (`null` follows the system). */
enum class TextSizeStep(val index: Int, val scale: Float, val label: String) {
    XSmall(0, 0.85f, "Extra Small"),
    Small(1, 0.92f, "Small"),
    Medium(2, 0.96f, "Medium"),
    Large(3, 1.00f, "Large"),
    XLarge(4, 1.08f, "Extra Large"),
    XXLarge(5, 1.18f, "XX Large"),
    XXXLarge(6, 1.30f, "XXX Large");

    companion object {
        fun fromIndex(index: Int?): TextSizeStep? = index?.let { i -> entries.firstOrNull { it.index == i } }
    }
}

internal const val MIN_EFFECTIVE_FONT_SCALE: Float = 0.75f
internal const val MAX_MULTIPLIED_FONT_SCALE: Float = 2.35f

/**
 * Multiplies the OS [systemFontScale] by the chosen in-app [TextSizeStep] factor instead of
 * replacing it with an absolute value.
 *
 * - Default system font scale (`1.0f`) keeps every step (`0.85..1.30`) identical across upgrades.
 * - Large system scales (e.g. `2.0f`) scale proportionally while staying within readable and
 *   layout-safe bounds (`[MIN_EFFECTIVE_FONT_SCALE, max(base, MAX_MULTIPLIED_FONT_SCALE)]`).
 */
internal fun resolveEffectiveFontScale(
    systemFontScale: Float,
    step: TextSizeStep?,
): Float {
    val base = systemFontScale.takeIf { it.isFinite() && it > 0f } ?: 1.0f
    if (step == null) return base
    val upperBound = maxOf(base, MAX_MULTIPLIED_FONT_SCALE)
    return (base * step.scale).coerceIn(MIN_EFFECTIVE_FONT_SCALE, upperBound)
}

internal fun displayedTextSizePercent(
    systemFontScale: Float,
    step: TextSizeStep?,
): Int = (resolveEffectiveFontScale(systemFontScale, step) * 100f).roundToInt()

@OptIn(ExperimentalTextApi::class)
val KettuMonoFont = FontFamily(
    Font(
        resId = R.font.jetbrains_mono,
        weight = FontWeight.Normal,
        variationSettings = FontVariation.Settings(FontVariation.weight(400)),
    ),
    Font(
        resId = R.font.jetbrains_mono,
        weight = FontWeight.Medium,
        variationSettings = FontVariation.Settings(FontVariation.weight(500)),
    ),
    Font(
        resId = R.font.jetbrains_mono,
        weight = FontWeight.SemiBold,
        variationSettings = FontVariation.Settings(FontVariation.weight(600)),
    ),
    Font(
        resId = R.font.jetbrains_mono,
        weight = FontWeight.Bold,
        variationSettings = FontVariation.Settings(FontVariation.weight(700)),
    ),
)

val KettuSerifFont = FontFamily(
    SerifFallbackResourceFont(
        resId = R.font.source_serif_4,
        weight = FontWeight.Normal,
    ),
    SerifFallbackResourceFont(
        resId = R.font.source_serif_4,
        weight = FontWeight.Medium,
    ),
    SerifFallbackResourceFont(
        resId = R.font.source_serif_4,
        weight = FontWeight.SemiBold,
    ),
    SerifFallbackResourceFont(
        resId = R.font.source_serif_4,
        weight = FontWeight.Bold,
    ),
    SerifFallbackResourceFont(
        resId = R.font.source_serif_4_italic,
        weight = FontWeight.Normal,
        style = FontStyle.Italic,
    ),
    SerifFallbackResourceFont(
        resId = R.font.source_serif_4_italic,
        weight = FontWeight.Medium,
        style = FontStyle.Italic,
    ),
    SerifFallbackResourceFont(
        resId = R.font.source_serif_4_italic,
        weight = FontWeight.SemiBold,
        style = FontStyle.Italic,
    ),
    SerifFallbackResourceFont(
        resId = R.font.source_serif_4_italic,
        weight = FontWeight.Bold,
        style = FontStyle.Italic,
    ),
)

private val KettuPlatformTextStyle = PlatformTextStyle(includeFontPadding = false)
private val KettuLineHeightStyle = LineHeightStyle(
    alignment = LineHeightStyle.Alignment.Center,
    trim = LineHeightStyle.Trim.None,
)

/** Enables OpenType tabular numerals (`tnum`) so counters, timers, and clocks stay aligned. */
val TextStyle.tabular: TextStyle
    get() = copy(fontFeatureSettings = "tnum")

/** Resolved Kettu typography token set propagated via [LocalKettuTypography]. */
@Immutable
data class KettuTypography(
    val hello: TextStyle,
    val pageTitle: TextStyle,
    val navTitle: TextStyle,
    val rowTitle: TextStyle,
    val body: TextStyle,
    val facts: TextStyle,
    val section: TextStyle,
    val buttonSmall: TextStyle,
    val button: TextStyle,
    val buttonLarge: TextStyle,
    val pill: TextStyle,
    val tag: TextStyle,
    val proseGreeting: TextStyle,
    val code: TextStyle,
    val mono: TextStyle,
) {
    companion object {
        private fun token(
            fontSize: TextUnit,
            fontWeight: FontWeight,
            lineHeight: TextUnit,
            letterSpacing: TextUnit = TextUnit.Unspecified,
            fontFamily: FontFamily? = null,
        ): TextStyle = TextStyle(
            fontFamily = fontFamily,
            fontSize = fontSize,
            fontWeight = fontWeight,
            lineHeight = lineHeight,
            letterSpacing = letterSpacing,
            platformStyle = KettuPlatformTextStyle,
            lineHeightStyle = KettuLineHeightStyle,
        )

        val BUILT_IN = KettuTypography(
            hello = token(fontSize = 26.sp, fontWeight = FontWeight.SemiBold, lineHeight = 32.sp, letterSpacing = (-0.4).sp),
            pageTitle = token(fontSize = 28.sp, fontWeight = FontWeight.SemiBold, lineHeight = 34.sp, letterSpacing = (-0.5).sp),
            navTitle = token(fontSize = 17.sp, fontWeight = FontWeight.SemiBold, lineHeight = 22.sp),
            rowTitle = token(fontSize = 16.sp, fontWeight = FontWeight.Medium, lineHeight = 21.sp),
            body = token(fontSize = 16.sp, fontWeight = FontWeight.Normal, lineHeight = 23.sp),
            facts = token(fontSize = 13.sp, fontWeight = FontWeight.Normal, lineHeight = 18.sp),
            section = token(fontSize = 13.5.sp, fontWeight = FontWeight.Medium, lineHeight = 18.sp),
            buttonSmall = token(fontSize = 13.5.sp, fontWeight = FontWeight.Medium, lineHeight = 18.sp),
            button = token(fontSize = 15.sp, fontWeight = FontWeight.Medium, lineHeight = 20.sp),
            buttonLarge = token(fontSize = 16.sp, fontWeight = FontWeight.SemiBold, lineHeight = 22.sp),
            pill = token(fontSize = 12.5.sp, fontWeight = FontWeight.Medium, lineHeight = 16.sp),
            tag = token(fontSize = 11.sp, fontWeight = FontWeight.Medium, lineHeight = 14.sp),
            proseGreeting = token(fontFamily = KettuSerifFont, fontSize = 24.sp, fontWeight = FontWeight.Normal, lineHeight = 30.sp),
            code = token(fontFamily = KettuMonoFont, fontSize = 13.sp, fontWeight = FontWeight.Normal, lineHeight = 19.sp),
            mono = token(fontFamily = KettuMonoFont, fontSize = 14.sp, fontWeight = FontWeight.Normal, lineHeight = 20.sp),
        )

        /** Resolves all typography tokens for [activeFonts], returning [BUILT_IN] when unchanged. */
        fun from(activeFonts: ActiveThemeFonts): KettuTypography {
            val uiFamily = activeFonts.ui
            val headingFamily = activeFonts.heading ?: uiFamily
            val proseFamily = activeFonts.prose ?: uiFamily
            val codeFamily = activeFonts.code
            if (uiFamily == null && headingFamily == null && proseFamily == null && codeFamily == null) {
                return BUILT_IN
            }
            fun TextStyle.withFamily(family: FontFamily?): TextStyle =
                if (family != null) copy(fontFamily = family) else this
            val greetingFamily = proseFamily ?: headingFamily
            return KettuTypography(
                hello = BUILT_IN.hello.withFamily(headingFamily),
                pageTitle = BUILT_IN.pageTitle.withFamily(headingFamily),
                navTitle = BUILT_IN.navTitle.withFamily(headingFamily),
                rowTitle = BUILT_IN.rowTitle.withFamily(uiFamily),
                body = BUILT_IN.body.withFamily(proseFamily),
                facts = BUILT_IN.facts.withFamily(uiFamily),
                section = BUILT_IN.section.withFamily(uiFamily),
                buttonSmall = BUILT_IN.buttonSmall.withFamily(uiFamily),
                button = BUILT_IN.button.withFamily(uiFamily),
                buttonLarge = BUILT_IN.buttonLarge.withFamily(uiFamily),
                pill = BUILT_IN.pill.withFamily(uiFamily),
                tag = BUILT_IN.tag.withFamily(uiFamily),
                proseGreeting = BUILT_IN.proseGreeting.withFamily(greetingFamily),
                code = BUILT_IN.code.withFamily(codeFamily),
                mono = BUILT_IN.mono.withFamily(codeFamily),
            )
        }
    }
}

/** CompositionLocal exposing the active [KettuTypography] token set across the Compose tree. */
val LocalKettuTypography = staticCompositionLocalOf { KettuTypography.BUILT_IN }

/**
 * Type scale matching Kettu's cross-platform typography tokens with clean vertical metrics.
 * Each token reads [LocalKettuTypography] so switching Appearance reading font or applying a
 * theme font updates all text surfaces reactively.
 */
object KettuType {
    val hello: TextStyle
        @Composable
        get() = LocalKettuTypography.current.hello
    val pageTitle: TextStyle
        @Composable
        get() = LocalKettuTypography.current.pageTitle
    val navTitle: TextStyle
        @Composable
        get() = LocalKettuTypography.current.navTitle
    val rowTitle: TextStyle
        @Composable
        get() = LocalKettuTypography.current.rowTitle
    val body: TextStyle
        @Composable
        get() = LocalKettuTypography.current.body
    val facts: TextStyle
        @Composable
        get() = LocalKettuTypography.current.facts
    val section: TextStyle
        @Composable
        get() = LocalKettuTypography.current.section
    val buttonSmall: TextStyle
        @Composable
        get() = LocalKettuTypography.current.buttonSmall
    val button: TextStyle
        @Composable
        get() = LocalKettuTypography.current.button
    val buttonLarge: TextStyle
        @Composable
        get() = LocalKettuTypography.current.buttonLarge
    val pill: TextStyle
        @Composable
        get() = LocalKettuTypography.current.pill
    val tag: TextStyle
        @Composable
        get() = LocalKettuTypography.current.tag
    val proseGreeting: TextStyle
        @Composable
        get() = LocalKettuTypography.current.proseGreeting
    val code: TextStyle
        @Composable
        get() = LocalKettuTypography.current.code
    val mono: TextStyle
        @Composable
        get() = LocalKettuTypography.current.mono
}

private fun TextStyle.withKettuMetrics(): TextStyle = copy(
    platformStyle = KettuPlatformTextStyle,
    lineHeightStyle = KettuLineHeightStyle,
)

private val KettuMaterialTypography: Typography by lazy {
    val baseTokens = KettuTypography.BUILT_IN
    Typography().let { base ->
        Typography(
            displayLarge = base.displayLarge.withKettuMetrics(),
            displayMedium = base.displayMedium.withKettuMetrics(),
            displaySmall = base.displaySmall.withKettuMetrics(),
            headlineLarge = base.headlineLarge.withKettuMetrics(),
            headlineMedium = base.headlineMedium.withKettuMetrics(),
            headlineSmall = base.headlineSmall.withKettuMetrics(),
            titleLarge = baseTokens.navTitle,
            titleMedium = baseTokens.rowTitle,
            titleSmall = baseTokens.section,
            bodyLarge = baseTokens.body,
            bodyMedium = baseTokens.body.copy(fontSize = 15.sp, lineHeight = 21.sp),
            bodySmall = baseTokens.facts,
            labelLarge = baseTokens.button,
            labelMedium = baseTokens.pill,
            labelSmall = baseTokens.tag,
        )
    }
}

private val KettuSubtleRippleAlpha = RippleAlpha(
    draggedAlpha = 0.08f,
    focusedAlpha = 0.05f,
    hoveredAlpha = 0.04f,
    pressedAlpha = 0.05f,
)

/** Version counter incremented on in-app language switches to trigger live string recomposition. */
val LocalLanguageVersion = staticCompositionLocalOf { 0 }

/** Active user-selected app icon propagated to brand icon surfaces. */
val LocalKettuAppIcon = staticCompositionLocalOf { KettuAppIcon.Default }

/** True inside trust, pairing, sign-in, security, and recovery surfaces where themes never apply. */
val LocalProtectedSurface = staticCompositionLocalOf { false }

internal fun kettuMaterialTypography(themeFonts: ActiveThemeFonts): Typography {
    val kettuType = KettuTypography.from(themeFonts)
    val headingFamily = themeFonts.heading ?: themeFonts.ui
    if (kettuType === KettuTypography.BUILT_IN && headingFamily == null) return KettuMaterialTypography
    fun TextStyle.withFamily(family: FontFamily?): TextStyle =
        if (family != null) copy(fontFamily = family) else this
    return Typography(
        displayLarge = KettuMaterialTypography.displayLarge.withFamily(headingFamily),
        displayMedium = KettuMaterialTypography.displayMedium.withFamily(headingFamily),
        displaySmall = KettuMaterialTypography.displaySmall.withFamily(headingFamily),
        headlineLarge = KettuMaterialTypography.headlineLarge.withFamily(headingFamily),
        headlineMedium = KettuMaterialTypography.headlineMedium.withFamily(headingFamily),
        headlineSmall = KettuMaterialTypography.headlineSmall.withFamily(headingFamily),
        titleLarge = kettuType.navTitle,
        titleMedium = kettuType.rowTitle,
        titleSmall = kettuType.section,
        bodyLarge = kettuType.body,
        bodyMedium = kettuType.body.copy(fontSize = 15.sp, lineHeight = 21.sp),
        bodySmall = kettuType.facts,
        labelLarge = kettuType.button,
        labelMedium = kettuType.pill,
        labelSmall = kettuType.tag,
    )
}

private fun buildMaterialColorScheme(colors: KettuColors) = if (colors.isDark) {
    darkColorScheme(
        primary = colors.control,
        onPrimary = colors.onFill,
        secondary = colors.fox,
        background = colors.app,
        onBackground = colors.ink,
        surface = colors.card,
        onSurface = colors.ink,
        surfaceVariant = colors.subtle,
        onSurfaceVariant = colors.ink2,
        outline = colors.line,
        outlineVariant = colors.lineSubtle,
        error = colors.dangerStrong,
    )
} else {
    lightColorScheme(
        primary = colors.control,
        onPrimary = colors.onFill,
        secondary = colors.fox,
        background = colors.app,
        onBackground = colors.ink,
        surface = colors.card,
        onSurface = colors.ink,
        surfaceVariant = colors.subtle,
        onSurfaceVariant = colors.ink2,
        outline = colors.line,
        outlineVariant = colors.lineSubtle,
        error = colors.dangerStrong,
    )
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun KettuTheme(
    appearance: AppearanceMode = AppearanceMode.System,
    textSizeStep: TextSizeStep? = null,
    languageVersion: Int = 0,
    appIcon: KettuAppIcon = KettuAppIcon.Default,
    themeStore: ThemeStore? = null,
    content: @Composable () -> Unit,
) {
    val context = LocalContext.current
    val resolvedStore = themeStore ?: remember(context) { ThemeStore.getInstance(context) }
    val themeState by resolvedStore.state.collectAsState()
    val systemDark = isSystemInDarkTheme()

    // Single-mode themes pin the effective color mode while keeping user's own preference intact.
    val modePolicy = remember(appearance, themeState.pinnedMode) {
        KettuColorModePolicy(
            userPreference = appearance.toPolicyPreference(),
            pinnedMode = themeState.pinnedMode,
        )
    }
    val isDark = modePolicy.isDark(systemIsDark = systemDark)

    val resolvedTheme = remember(
        isDark,
        themeState.selectedId,
        themeState.installed,
        themeState.activeSnapshot,
        themeState.brokenActiveTheme,
        themeState.optionValuesByTheme,
        themeState.generation,
    ) {
        themeState.resolveTheme(isDark = isDark)
    }
    val colors = remember(isDark, resolvedTheme) {
        val base = if (isDark) DarkKettuColors else LightKettuColors
        base.withThemeOverrides(resolvedTheme.colors)
    }
    val activeFonts = remember(resolvedTheme.fonts, themeState.cachedAssets, themeState.fontPreference) {
        ThemeFontLoader.resolve(
            resolved = resolvedTheme.fonts,
            cachedAssets = themeState.cachedAssets,
            userFontPref = themeState.fontPreference,
        )
    }
    val kettuTypography = remember(activeFonts) {
        KettuTypography.from(activeFonts)
    }
    val typography = remember(activeFonts) {
        kettuMaterialTypography(activeFonts)
    }
    val m3Scheme = remember(colors) { buildMaterialColorScheme(colors) }

    // Text size multiplies the OS font scale rather than replacing it; themes never override it.
    val currentDensity = LocalDensity.current
    val systemFontScale = LocalConfiguration.current.fontScale
    val effectiveFontScale = resolveEffectiveFontScale(systemFontScale, textSizeStep)
    val effectiveDensity = if (effectiveFontScale != currentDensity.fontScale) {
        Density(density = currentDensity.density, fontScale = effectiveFontScale)
    } else {
        currentDensity
    }
    val pressIndication = remember(colors.hover) { KettuPressIndication(colors.hover) }
    val rippleConfig = remember(colors.ink) {
        RippleConfiguration(color = colors.ink, rippleAlpha = KettuSubtleRippleAlpha)
    }

    CompositionLocalProvider(
        LocalKettuColors provides colors,
        LocalKettuRadii provides resolvedTheme.radii,
        LocalActiveThemeFonts provides activeFonts,
        LocalKettuTypography provides kettuTypography,
        LocalThemeStore provides resolvedStore,
        LocalFontPreference provides themeState.fontPreference,
        LocalProtectedSurface provides false,
        LocalDensity provides effectiveDensity,
        LocalLanguageVersion provides languageVersion,
        LocalKettuAppIcon provides appIcon,
    ) {
        MaterialTheme(
            colorScheme = m3Scheme,
            typography = typography,
        ) {
            // Provided inside MaterialTheme so M3's default ripple does not override KettuPressIndication.
            CompositionLocalProvider(
                LocalIndication provides pressIndication,
                LocalRippleConfiguration provides rippleConfig,
                content = content,
            )
        }
    }
}

/**
 * Forces built-in Kettu palette, radii, and typography (following only light/dark color mode)
 * for trust, pairing approval, sign-in, security lock, destructive confirmation, and broken-theme
 * recovery surfaces so third-party themes cannot obscure or spoof critical actions.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun KettuProtectedSurface(
    content: @Composable () -> Unit,
) {
    val isDark = Palette.colors.isDark
    val builtInColors = if (isDark) DarkKettuColors else LightKettuColors
    val m3Scheme = remember(isDark) { buildMaterialColorScheme(builtInColors) }
    val pressIndication = remember(builtInColors.hover) { KettuPressIndication(builtInColors.hover) }
    val rippleConfig = remember(builtInColors.ink) {
        RippleConfiguration(color = builtInColors.ink, rippleAlpha = KettuSubtleRippleAlpha)
    }

    CompositionLocalProvider(
        LocalProtectedSurface provides true,
        LocalKettuColors provides builtInColors,
        LocalKettuRadii provides KettuResolvedRadii.BUILT_IN,
        LocalActiveThemeFonts provides ActiveThemeFonts.BUILT_IN,
        LocalKettuTypography provides KettuTypography.BUILT_IN,
    ) {
        MaterialTheme(
            colorScheme = m3Scheme,
            typography = KettuMaterialTypography,
        ) {
            CompositionLocalProvider(
                LocalIndication provides pressIndication,
                LocalRippleConfiguration provides rippleConfig,
                content = content,
            )
        }
    }
}

/**
 * Lays the system bars out for Kettu's own light or dark, which can differ from the phone's, so
 * their icons stay readable over the app while keeping gesture navigation truly edge-to-edge.
 */
@Composable
fun SystemBarsFollowTheme(activity: ComponentActivity) {
    val dark = Palette.colors.isDark
    DisposableEffect(activity, dark) {
        activity.enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.auto(Color.TRANSPARENT, Color.TRANSPARENT) { dark },
            navigationBarStyle = SystemBarStyle.auto(LIGHT_SCRIM, DARK_SCRIM) { dark },
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            activity.window.isNavigationBarContrastEnforced = false
        }
        onDispose { }
    }
}

// The scrims enableEdgeToEdge puts behind three-button navigation by default on older Android.
private const val LIGHT_SCRIM = 0xe6FFFFFF.toInt()
private const val DARK_SCRIM = 0x801b1b1b.toInt()
