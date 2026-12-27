package cn.sparkon.tutti.theme

import android.content.Context
import android.graphics.Paint
import android.graphics.Typeface
import android.os.Build
import androidx.annotation.FontRes
import androidx.annotation.RequiresApi
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.text.ExperimentalTextApi
import androidx.compose.ui.text.font.AndroidFont
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontLoadingStrategy
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.core.content.res.ResourcesCompat
import sh.kettu.kit.model.KettuResolvedFontChoice
import sh.kettu.kit.model.KettuResolvedFonts
import java.io.File
import java.util.concurrent.ConcurrentHashMap

/**
 * Bundled variable serif font (`Source Serif 4`) whose native Android [Typeface] delegates missing
 * glyphs (such as CJK) to the system `"serif"` fallback chain (`NotoSerifCJK` / vendor Songti) on
 * API 29+ instead of Android's default `"sans-serif"` fallback.
 */
@OptIn(ExperimentalTextApi::class)
internal class SerifFallbackResourceFont(
    @FontRes val resId: Int,
    override val weight: FontWeight,
    override val style: FontStyle = FontStyle.Normal,
) : AndroidFont(
    loadingStrategy = FontLoadingStrategy.Blocking,
    typefaceLoader = Loader,
    variationSettings = FontVariation.Settings(FontVariation.weight(weight.weight)),
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is SerifFallbackResourceFont) return false
        return resId == other.resId && weight == other.weight && style == other.style
    }

    override fun hashCode(): Int {
        var result = resId
        result = 31 * result + weight.hashCode()
        result = 31 * result + style.hashCode()
        return result
    }

    override fun toString(): String =
        "SerifFallbackResourceFont(resId=$resId, weight=$weight, style=$style)"

    private object Loader : TypefaceLoader {
        override fun loadBlocking(context: Context, font: AndroidFont): Typeface? {
            if (font !is SerifFallbackResourceFont) return null
            return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                loadApi29(context, font) ?: loadPreQ(context, font)
            } else {
                loadPreQ(context, font)
            }
        }

        override suspend fun awaitLoad(context: Context, font: AndroidFont): Typeface? =
            loadBlocking(context, font)

        @RequiresApi(Build.VERSION_CODES.Q)
        private fun loadApi29(context: Context, font: SerifFallbackResourceFont): Typeface? =
            runCatching {
                val slant = if (font.style == FontStyle.Italic) {
                    android.graphics.fonts.FontStyle.FONT_SLANT_ITALIC
                } else {
                    android.graphics.fonts.FontStyle.FONT_SLANT_UPRIGHT
                }
                val platformFont = android.graphics.fonts.Font.Builder(context.resources, font.resId)
                    .setWeight(font.weight.weight)
                    .setSlant(slant)
                    .setFontVariationSettings("'wght' ${font.weight.weight}")
                    .build()
                val family = android.graphics.fonts.FontFamily.Builder(platformFont).build()
                Typeface.CustomFallbackBuilder(family)
                    .setStyle(android.graphics.fonts.FontStyle(font.weight.weight, slant))
                    .setSystemFallback(SYSTEM_SERIF_FALLBACK)
                    .build()
            }.getOrNull()

        private fun loadPreQ(context: Context, font: SerifFallbackResourceFont): Typeface? {
            val base = runCatching { ResourcesCompat.getFont(context, font.resId) }.getOrNull()
            if (base != null) {
                return runCatching {
                    val paint = Paint().apply {
                        typeface = base
                        fontVariationSettings = "'wght' ${font.weight.weight}"
                    }
                    paint.typeface ?: base
                }.getOrDefault(base)
            }
            val italic = font.style == FontStyle.Italic
            return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                Typeface.create(Typeface.SERIF, font.weight.weight, italic)
            } else {
                val styleInt = when {
                    font.weight >= FontWeight.SemiBold && italic -> Typeface.BOLD_ITALIC
                    font.weight >= FontWeight.SemiBold -> Typeface.BOLD
                    italic -> Typeface.ITALIC
                    else -> Typeface.NORMAL
                }
                Typeface.create(Typeface.SERIF, styleInt)
            }
        }
    }

    companion object {
        internal const val SYSTEM_SERIF_FALLBACK = "serif"
    }
}

/** Resolved CSS `font-family` stack for embedded WebView surfaces (GenUI HTML and decision previews). */
internal fun ThemeFontPreference.toCssFontFamily(): String = when (this) {
    ThemeFontPreference.Default -> """-apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif"""
    ThemeFontPreference.Serif -> """"Noto Serif CJK SC", "Source Han Serif SC", "Songti SC", Georgia, serif"""
    ThemeFontPreference.Monospace -> """"JetBrains Mono", ui-monospace, monospace"""
}

/** Resolved Compose [FontFamily] and Android [Typeface] handles for the active theme. */
@Immutable
data class ActiveThemeFonts(
    val ui: FontFamily? = null,
    val prose: FontFamily? = null,
    val heading: FontFamily? = null,
    val code: FontFamily? = null,
    val codeTypeface: Typeface? = null,
) {
    companion object {
        val BUILT_IN = ActiveThemeFonts()
    }
}

val LocalActiveThemeFonts = staticCompositionLocalOf { ActiveThemeFonts.BUILT_IN }

/**
 * Loads package-bundled `.ttf` / `.otf` fonts via [Typeface.createFromFile] with silent fallback
 * whenever a file is missing, unreadable, or unsupported (such as `.woff2`).
 */
object ThemeFontLoader {
    private val cache = ConcurrentHashMap<String, Pair<Typeface, FontFamily>>()

    fun loadTypeface(file: File?): Typeface? = loadEntry(file)?.first

    fun loadFontFamily(file: File?): FontFamily? = loadEntry(file)?.second

    fun clear() {
        cache.clear()
    }

    private fun loadEntry(file: File?): Pair<Typeface, FontFamily>? {
        if (file == null || !file.isFile) return null
        val key = "${file.absolutePath}:${file.lastModified()}:${file.length()}"
        cache[key]?.let { return it }
        val loaded = runCatching {
            val typeface = Typeface.createFromFile(file) ?: return null
            typeface to FontFamily(typeface)
        }.getOrNull() ?: return null
        if (cache.size > 32) cache.clear()
        cache[key] = loaded
        return loaded
    }

    /**
     * Resolves Compose font families for UI, prose, heading, and code roles.
     * An explicit user reading font preference (`Serif` / `Monospace`) overrides theme UI/prose/heading
     * faces, while `Default` delegates to the active theme (or built-in Kettu typography).
     */
    fun resolve(
        resolved: KettuResolvedFonts,
        cachedAssets: Map<String, File>,
        userFontPref: ThemeFontPreference,
    ): ActiveThemeFonts {
        val userOverride = userFontPref.resolveBodyFontFamily()
        val ui = userOverride ?: resolveFamily(resolved.ui, cachedAssets, isCode = false)
        val prose = userOverride ?: resolveFamily(resolved.prose, cachedAssets, isCode = false) ?: ui
        val heading = userOverride ?: resolveFamily(resolved.heading, cachedAssets, isCode = false) ?: ui
        val codePair = resolveCodeFont(resolved.code, cachedAssets)
        return ActiveThemeFonts(
            ui = ui,
            prose = prose,
            heading = heading,
            code = codePair.first,
            codeTypeface = codePair.second,
        )
    }

    private fun resolveFamily(
        choice: KettuResolvedFontChoice,
        cachedAssets: Map<String, File>,
        isCode: Boolean,
    ): FontFamily? = when (choice) {
        KettuResolvedFontChoice.Default -> null
        KettuResolvedFontChoice.System -> if (isCode) FontFamily.Monospace else FontFamily.Default
        is KettuResolvedFontChoice.BuiltIn -> when (choice.name) {
            "inter" -> FontFamily.SansSerif
            "source-serif-4" -> KettuSerifFont
            "jetbrains-mono" -> KettuMonoFont
            "system" -> if (isCode) FontFamily.Monospace else FontFamily.Default
            else -> null
        }
        is KettuResolvedFontChoice.PackageFont -> loadFontFamily(cachedAssets[choice.assetPath])
    }

    private fun resolveCodeFont(
        choice: KettuResolvedFontChoice,
        cachedAssets: Map<String, File>,
    ): Pair<FontFamily?, Typeface?> = when (choice) {
        KettuResolvedFontChoice.Default -> null to null
        KettuResolvedFontChoice.System -> FontFamily.Monospace to Typeface.MONOSPACE
        is KettuResolvedFontChoice.BuiltIn -> when (choice.name) {
            "jetbrains-mono" -> KettuMonoFont to null
            "system" -> FontFamily.Monospace to Typeface.MONOSPACE
            else -> null to null
        }
        is KettuResolvedFontChoice.PackageFont -> {
            val entry = loadEntry(cachedAssets[choice.assetPath])
            if (entry != null) entry.second to entry.first else null to null
        }
    }
}
