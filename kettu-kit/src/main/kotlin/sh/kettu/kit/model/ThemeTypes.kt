package sh.kettu.kit.model

import kotlinx.serialization.Serializable
import java.util.Locale
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin

// Host theme catalog, installed theme wire models, and pure CSS color parser matching desktop
// `src/shared/themes.ts` and iOS `ThemeTypes.swift`.

object KettuThemeConstants {
    const val BUILTIN_ID = "kettu"
    const val MAX_BYTES = 256 * 1024

    /** Fallback token derivation order matching desktop `THEME_FALLBACKS`. */
    val fallbacks: List<Pair<String, String>> = listOf(
        "primary-foreground" to "bg-surface",
        "bg-raised" to "bg-surface",
        "track" to "border-default",
        "control-on" to "attention",
        "switch-on" to "control-on",
        "send" to "control-on",
        "code-success" to "success",
        "code-danger" to "danger",
        "code-inline" to "text-primary",
    )
}

@Serializable
data class KettuThemeVariant(
    val colors: Map<String, String> = emptyMap(),
    val code: String? = null,
) {
    /** Resolves token color strings with desktop fallback inheritance applied. */
    fun resolvedColors(): Map<String, String> {
        val resolved = LinkedHashMap(colors)
        for ((token, from) in KettuThemeConstants.fallbacks) {
            if (token !in resolved) {
                val inherited = resolved[from]
                if (inherited != null) {
                    resolved[token] = inherited
                }
            }
        }
        return resolved
    }
}

@Serializable
data class KettuThemeFonts(
    val ui: String? = null,
    val prose: String? = null,
    val code: String? = null,
)

@Serializable
data class KettuThemeDefinition(
    val name: String,
    val author: String? = null,
    val version: String? = null,
    val fonts: KettuThemeFonts? = null,
    val light: KettuThemeVariant = KettuThemeVariant(),
    val dark: KettuThemeVariant = KettuThemeVariant(),
)

@Serializable
data class InstalledThemePlugin(
    val id: String,
    val title: String,
)

@Serializable
data class InstalledTheme(
    val id: String,
    val theme: KettuThemeDefinition,
    val ignored: List<String> = emptyList(),
    val catalog: String? = null,
    val plugin: InstalledThemePlugin? = null,
)

@Serializable
data class ThemeFileError(
    val code: String,
    val path: String? = null,
    val variant: String? = null,
)

@Serializable
data class ThemeLoadFailure(
    val code: String,
    val error: ThemeFileError? = null,
)

@Serializable
data class FailedThemeEntry(
    val id: String,
    val failure: ThemeLoadFailure,
)

@Serializable
data class HostThemes(
    val installed: List<InstalledTheme> = emptyList(),
    val failed: List<FailedThemeEntry> = emptyList(),
) {
    companion object {
        val EMPTY = HostThemes()
    }
}

@Serializable
data class CatalogThemePreview(
    val light: Map<String, String> = emptyMap(),
    val dark: Map<String, String> = emptyMap(),
)

@Serializable
data class CatalogTheme(
    val id: String,
    val name: String,
    val author: String,
    val version: String,
    val license: String,
    val preview: CatalogThemePreview = CatalogThemePreview(),
    /** `install`, `update`, or `installed`. */
    val action: String = "install",
)

@Serializable
data class ThemeCatalogState(
    /** `ok`, `unreachable`, `invalid`, or `newer-format`. */
    val status: String,
    val themes: List<CatalogTheme> = emptyList(),
) {
    val isOk: Boolean get() = status == "ok"
}

@Serializable
data class ThemeInstallResponse(
    /** `installed`, `conflict`, `failed`, or `cancelled`. */
    val status: String,
    val id: String? = null,
    val ignored: List<String> = emptyList(),
    val show: Boolean? = null,
    val token: String? = null,
    val name: String? = null,
    val installedName: String? = null,
    val file: String? = null,
    val error: ThemeFileError? = null,
)

/**
 * sRGB color channels in `0.0..1.0` parsed from theme CSS tokens
 * (`#hex`, `rgb()`, `rgba()`, `hsl()`, `hsla()`, `oklch()`, `oklab()`, `transparent`).
 */
data class ThemeColorRGBA(
    val r: Double,
    val g: Double,
    val b: Double,
    val a: Double = 1.0,
) {
    val clampedR: Double get() = r.coerceIn(0.0, 1.0)
    val clampedG: Double get() = g.coerceIn(0.0, 1.0)
    val clampedB: Double get() = b.coerceIn(0.0, 1.0)
    val clampedA: Double get() = a.coerceIn(0.0, 1.0)

    /** 32-bit ARGB integer suitable for Android / Compose Color constructors. */
    fun toArgb(): Int {
        val ai = (clampedA * 255.0 + 0.5).toInt().coerceIn(0, 255)
        val ri = (clampedR * 255.0 + 0.5).toInt().coerceIn(0, 255)
        val gi = (clampedG * 255.0 + 0.5).toInt().coerceIn(0, 255)
        val bi = (clampedB * 255.0 + 0.5).toInt().coerceIn(0, 255)
        return (ai shl 24) or (ri shl 16) or (gi shl 8) or bi
    }

    companion object {
        fun clamped(r: Double, g: Double, b: Double, a: Double = 1.0): ThemeColorRGBA =
            ThemeColorRGBA(
                r = r.coerceIn(0.0, 1.0),
                g = g.coerceIn(0.0, 1.0),
                b = b.coerceIn(0.0, 1.0),
                a = a.coerceIn(0.0, 1.0),
            )

        fun parse(raw: String): ThemeColorRGBA? {
            val source = raw.trim().lowercase(Locale.ROOT)
            if (source == "transparent") return ThemeColorRGBA(0.0, 0.0, 0.0, 0.0)

            if (source.startsWith("#")) {
                val hex = source.substring(1)
                if (hex.length !in setOf(3, 4, 6, 8) || !hex.all { it.isHexDigit() }) return null
                val full = if (hex.length <= 4) {
                    buildString(hex.length * 2) {
                        for (c in hex) {
                            append(c)
                            append(c)
                        }
                    }
                } else {
                    hex
                }
                fun byte(offset: Int): Double =
                    full.substring(offset, offset + 2).toInt(16) / 255.0
                return clamped(
                    r = byte(0),
                    g = byte(2),
                    b = byte(4),
                    a = if (full.length == 8) byte(6) else 1.0,
                )
            }

            val open = source.indexOf('(')
            if (open <= 0 || !source.endsWith(")")) return null
            val name = source.substring(0, open)
            if (name !in setOf("rgb", "rgba", "hsl", "hsla", "oklch", "oklab")) return null
            val args = source.substring(open + 1, source.length - 1)

            val parts: MutableList<String>
            var alphaPart: String? = null
            if (',' in args) {
                if ('/' in args) return null
                parts = args.split(',').map { it.trim() }.toMutableList()
                if (parts.size == 4) alphaPart = parts.removeAt(parts.lastIndex)
            } else {
                val slashSplit = args.split('/')
                if (slashSplit.size > 2) return null
                parts = slashSplit[0].trim().split(Regex("\\s+")).filter { it.isNotEmpty() }.toMutableList()
                if (slashSplit.size == 2) alphaPart = slashSplit[1].trim()
            }
            if (parts.size != 3 || parts.any { it.isEmpty() }) return null
            val x = parseComponent(parts[0]) ?: return null
            val y = parseComponent(parts[1]) ?: return null
            val z = parseComponent(parts[2]) ?: return null
            val alphaComp = if (alphaPart != null) parseComponent(alphaPart) ?: return null else Component(1.0, "")
            val alpha = amount(alphaComp, range = 1.0) ?: return null

            return when (name) {
                "rgb", "rgba" -> {
                    val r = amount(x, range = 255.0) ?: return null
                    val g = amount(y, range = 255.0) ?: return null
                    val b = amount(z, range = 255.0) ?: return null
                    clamped(r / 255.0, g / 255.0, b / 255.0, alpha)
                }
                "hsl", "hsla" -> {
                    val h = hue(x) ?: return null
                    val s = if (y.unit.isEmpty()) y.value / 100.0 else amount(y, range = 1.0) ?: return null
                    val l = if (z.unit.isEmpty()) z.value / 100.0 else amount(z, range = 1.0) ?: return null
                    fromHsl(h = h, s = s.coerceIn(0.0, 1.0), l = l.coerceIn(0.0, 1.0), alpha = alpha)
                }
                "oklch" -> {
                    val lightness = amount(x, range = 1.0) ?: return null
                    val chroma = amount(y, range = 0.4) ?: return null
                    val angle = hue(z) ?: return null
                    val rad = angle * PI / 180.0
                    fromOklab(l = lightness, a = chroma * cos(rad), b = chroma * sin(rad), alpha = alpha)
                }
                "oklab" -> {
                    val lightness = amount(x, range = 1.0) ?: return null
                    val a = amount(y, range = 0.4) ?: return null
                    val b = amount(z, range = 0.4) ?: return null
                    fromOklab(l = lightness, a = a, b = b, alpha = alpha)
                }
                else -> null
            }
        }

        private data class Component(val value: Double, val unit: String)

        private fun Char.isHexDigit(): Boolean =
            this in '0'..'9' || this in 'a'..'f' || this in 'A'..'F'

        private fun parseComponent(part: String): Component? {
            if (part == "none") return Component(0.0, "")
            val units = listOf("deg", "rad", "grad", "turn", "%")
            for (unit in units) {
                if (part.endsWith(unit)) {
                    val numStr = part.dropLast(unit.length)
                    val value = numStr.toDoubleOrNull()
                    return if (value != null && value.isFinite()) Component(value, unit) else null
                }
            }
            val value = part.toDoubleOrNull()
            return if (value != null && value.isFinite()) Component(value, "") else null
        }

        private fun amount(part: Component, range: Double): Double? = when (part.unit) {
            "%" -> (part.value / 100.0) * range
            "" -> part.value
            else -> null
        }

        private fun hue(part: Component): Double? {
            if (part.unit == "%") return null
            val factor = when (part.unit) {
                "", "deg" -> 1.0
                "rad" -> 180.0 / PI
                "grad" -> 0.9
                "turn" -> 360.0
                else -> return null
            }
            return (((part.value * factor) % 360.0) + 360.0) % 360.0
        }

        private fun encodeSRgb(linear: Double): Double {
            val c = linear.coerceIn(0.0, 1.0)
            return if (c <= 0.0031308) 12.92 * c else 1.055 * c.pow(1.0 / 2.4) - 0.055
        }

        private fun fromOklab(l: Double, a: Double, b: Double, alpha: Double): ThemeColorRGBA {
            val lCube = (l + 0.3963377774 * a + 0.2158037573 * b).pow(3)
            val mCube = (l - 0.1055613458 * a - 0.0638541728 * b).pow(3)
            val sCube = (l - 0.0894841775 * a - 1.291485548 * b).pow(3)
            return clamped(
                r = encodeSRgb(4.0767416621 * lCube - 3.3077115913 * mCube + 0.2309699292 * sCube),
                g = encodeSRgb(-1.2684380046 * lCube + 2.6097574011 * mCube - 0.3413193965 * sCube),
                b = encodeSRgb(-0.0041960863 * lCube - 0.7034186147 * mCube + 1.707614701 * sCube),
                a = alpha,
            )
        }

        private fun fromHsl(h: Double, s: Double, l: Double, alpha: Double): ThemeColorRGBA {
            fun channel(n: Double): Double {
                val k = (n + h / 30.0) % 12.0
                return l - s * min(l, 1.0 - l) * max(-1.0, min(min(k - 3.0, 9.0 - k), 1.0))
            }
            return clamped(r = channel(0.0), g = channel(8.0), b = channel(4.0), a = alpha)
        }
    }
}
