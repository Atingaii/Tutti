package cn.sparkon.tutti.ui.bots

import androidx.compose.foundation.Canvas
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Fill
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.withTransform
import cn.sparkon.tutti.app.KettuStrings
import sh.kettu.kit.model.BotAvatarPalette
import sh.kettu.kit.model.BotAvatarPreset
import sh.kettu.kit.model.BotStatus
import kotlin.math.min

/**
 * Pure programmatic vector engine for all 12 flat origami Bot animals across 8 palettes.
 * Coordinates live in a 0..100 space centered by `fit` and `at`, with facets blended from
 * each palette's paper color toward highlight, warm, and ink tones.
 */
internal data class BotOrigamiPaletteColors(
    val paper: Color,
    val light: Color,
    val warm: Color,
    val ink: Color,
    val paperWhite: Color,
    val paperWhite2: Color,
    val spout: Color,
    val beak: Color,
) {
    private val toneL: Color = mix(paper, 0.66f, light)
    private val toneML: Color = mix(paper, 0.84f, warm)
    private val toneMD: Color = mix(paper, 0.86f, ink)
    private val toneD: Color = mix(paper, 0.72f, ink)
    private val toneDD: Color = mix(paper, 0.58f, ink)

    fun color(tone: BotOrigamiFigure.Tone): Color = when (tone) {
        BotOrigamiFigure.Tone.L -> toneL
        BotOrigamiFigure.Tone.M -> paper
        BotOrigamiFigure.Tone.ML -> toneML
        BotOrigamiFigure.Tone.MD -> toneMD
        BotOrigamiFigure.Tone.D -> toneD
        BotOrigamiFigure.Tone.DD -> toneDD
        BotOrigamiFigure.Tone.W -> paperWhite
        BotOrigamiFigure.Tone.W2 -> paperWhite2
        BotOrigamiFigure.Tone.INK -> ink
        BotOrigamiFigure.Tone.BEAK -> beak
    }

    fun stroke(kind: BotOrigamiFigure.LineKind): Pair<Color, Float> = when (kind) {
        BotOrigamiFigure.LineKind.PLEAT -> paperWhite2 to 1.3f
        BotOrigamiFigure.LineKind.CURL -> toneML to 2.6f
        BotOrigamiFigure.LineKind.SPIRAL -> toneML to 4.6f
        BotOrigamiFigure.LineKind.SPOUT -> spout to 2.6f
    }

    fun strokeColor(kind: BotOrigamiFigure.LineKind): Color = when (kind) {
        BotOrigamiFigure.LineKind.PLEAT -> paperWhite2
        BotOrigamiFigure.LineKind.CURL -> toneML
        BotOrigamiFigure.LineKind.SPIRAL -> toneML
        BotOrigamiFigure.LineKind.SPOUT -> spout
    }

    companion object {
        /** 预缓存 8 套固定折纸调色板及其混色表，避免头像绘制阶段重复分配和混色。 */
        private val paletteCache: Map<BotAvatarPalette, BotOrigamiPaletteColors> =
            BotAvatarPalette.entries.associateWith { createPalette(it) }

        fun forPalette(palette: BotAvatarPalette): BotOrigamiPaletteColors =
            paletteCache[palette] ?: createPalette(palette)

        private fun createPalette(palette: BotAvatarPalette): BotOrigamiPaletteColors {
            val paperHex = when (palette) {
                BotAvatarPalette.FOX -> 0xFFFA5615
                BotAvatarPalette.SLATE -> 0xFF5D6E84
                BotAvatarPalette.SAGE -> 0xFF2E9E64
                BotAvatarPalette.INDIGO -> 0xFF4F5BE6
                BotAvatarPalette.AMBER -> 0xFFF2A516
                BotAvatarPalette.ROSE -> 0xFFE8457A
                BotAvatarPalette.CYAN -> 0xFF169CB8
                BotAvatarPalette.PLUM -> 0xFF9455D0
            }
            return BotOrigamiPaletteColors(
                paper = Color(paperHex),
                light = Color(0xFFFFFFFF),
                warm = Color(0xFFFFF3C4),
                ink = Color(0xFF1C1B18),
                paperWhite = Color(0xFFFFFAF4),
                paperWhite2 = Color(0xFFEFE5DA),
                spout = Color(0xFF8FB5FF),
                beak = Color(0xFFF5B000),
            )
        }

        internal fun mix(a: Color, ratioA: Float, b: Color): Color {
            val ratioB = 1f - ratioA
            return Color(
                red = (a.red * ratioA + b.red * ratioB).coerceIn(0f, 1f),
                green = (a.green * ratioA + b.green * ratioB).coerceIn(0f, 1f),
                blue = (a.blue * ratioA + b.blue * ratioB).coerceIn(0f, 1f),
                alpha = 1f,
            )
        }
    }
}

/** Light/dark tile background color aligned with Kettu avatar tokens. */
fun BotAvatarPalette.tileBackground(isDark: Boolean): Color = when (this) {
    BotAvatarPalette.FOX -> if (isDark) Color(0xFF362219) else Color(0xFFFFF0E8)
    BotAvatarPalette.SLATE -> if (isDark) Color(0xFF252A32) else Color(0xFFEFF1F5)
    BotAvatarPalette.SAGE -> if (isDark) Color(0xFF1C2E24) else Color(0xFFEAF4EE)
    BotAvatarPalette.INDIGO -> if (isDark) Color(0xFF22253A) else Color(0xFFEEF0FF)
    BotAvatarPalette.AMBER -> if (isDark) Color(0xFF312819) else Color(0xFFFDF5E4)
    BotAvatarPalette.ROSE -> if (isDark) Color(0xFF361F27) else Color(0xFFFDEEF2)
    BotAvatarPalette.CYAN -> if (isDark) Color(0xFF192D33) else Color(0xFFE8F5F8)
    BotAvatarPalette.PLUM -> if (isDark) Color(0xFF2C2136) else Color(0xFFF5EFFA)
}

/** Foreground ink color for monogram letters and palette accents. */
fun BotAvatarPalette.ink(isDark: Boolean): Color = when (this) {
    BotAvatarPalette.FOX -> if (isDark) Color(0xFFFF9A6C) else Color(0xFFC2410C)
    BotAvatarPalette.SLATE -> if (isDark) Color(0xFFC2CBD6) else Color(0xFF3B4656)
    BotAvatarPalette.SAGE -> if (isDark) Color(0xFF7FD4A0) else Color(0xFF266945)
    BotAvatarPalette.INDIGO -> if (isDark) Color(0xFF9CA8FF) else Color(0xFF3E47B8)
    BotAvatarPalette.AMBER -> if (isDark) Color(0xFFEBBD62) else Color(0xFF8C5C00)
    BotAvatarPalette.ROSE -> if (isDark) Color(0xFFF08CA9) else Color(0xFFAB2E52)
    BotAvatarPalette.CYAN -> if (isDark) Color(0xFF72CFE0) else Color(0xFF146375)
    BotAvatarPalette.PLUM -> if (isDark) Color(0xFFCCA2F0) else Color(0xFF6B3D96)
}

/** Primary origami paper swatch color for palette picker dots. */
fun BotAvatarPalette.swatchColor(): Color = when (this) {
    BotAvatarPalette.FOX -> Color(0xFFFA5615)
    BotAvatarPalette.SLATE -> Color(0xFF5D6E84)
    BotAvatarPalette.SAGE -> Color(0xFF2E9E64)
    BotAvatarPalette.INDIGO -> Color(0xFF4F5BE6)
    BotAvatarPalette.AMBER -> Color(0xFFF2A516)
    BotAvatarPalette.ROSE -> Color(0xFFE8457A)
    BotAvatarPalette.CYAN -> Color(0xFF169CB8)
    BotAvatarPalette.PLUM -> Color(0xFF9455D0)
}

/** Localized animal display label for all 12 origami presets. */
fun BotAvatarPreset.displayLabel(): String = when (animalName) {
    "whale" -> KettuStrings.t("Whale")
    "fox" -> KettuStrings.t("Fox")
    "elephant" -> KettuStrings.t("Elephant")
    "penguin" -> KettuStrings.t("Penguin")
    "rabbit" -> KettuStrings.t("Rabbit")
    "bear" -> KettuStrings.t("Bear")
    "owl" -> KettuStrings.t("Owl")
    "lion" -> KettuStrings.t("Lion")
    "turtle" -> KettuStrings.t("Turtle")
    "snail" -> KettuStrings.t("Snail")
    "bat" -> KettuStrings.t("Bat")
    "lamb" -> KettuStrings.t("Lamb")
    else -> KettuStrings.t("Fox")
}

/** Eye expression state derived from Bot status and unread state. */
internal enum class BotOrigamiEyeStyle {
    NORMAL,
    FOCUSED,
    ALERT,
    SLEEPING,
    HAPPY,
}

/** Vector geometry definition for a flat origami animal in 0..100 coordinates. */
internal data class BotOrigamiFigure(
    val fit: Float,
    val at: Offset,
    val nodes: List<Node>,
) {
    enum class Tone { L, ML, M, MD, D, DD, W, W2, INK, BEAK }
    enum class LineKind { PLEAT, CURL, SPIRAL, SPOUT }

    sealed class Node {
        data class Poly(val tone: Tone, val points: List<Offset>) : Node() {
            /** 惰性缓存多边形原生路径，避免每个折纸头像每帧重绘都重建十余个 Path。 */
            internal val cachedPath: Path by lazy(LazyThreadSafetyMode.PUBLICATION) {
                Path().apply {
                    if (points.size >= 2) {
                        moveTo(points[0].x, points[0].y)
                        for (i in 1 until points.size) {
                            lineTo(points[i].x, points[i].y)
                        }
                        close()
                    }
                }
            }
        }

        data class Line(val kind: LineKind, val d: String) : Node() {
            /** 惰性缓存解析后的折痕/喷水 SVG 路径，避免每帧重复分词解析。 */
            internal val cachedPath: Path by lazy(LazyThreadSafetyMode.PUBLICATION) {
                parseOrigamiSvgPath(d)
            }
        }

        data class Drop(val center: Offset, val radius: Float) : Node()
        data class Part(val name: String, val pivot: Offset, val kids: List<Node>) : Node()
        data class Eyes(val points: List<Offset>, val radius: Float) : Node() {
            internal val sleepingPaths: List<Path> by lazy(LazyThreadSafetyMode.PUBLICATION) {
                points.map { pt ->
                    Path().apply {
                        moveTo(pt.x - radius * 1.1f, pt.y)
                        quadraticTo(pt.x, pt.y + radius * 0.9f, pt.x + radius * 1.1f, pt.y)
                    }
                }
            }

            internal val happyPaths: List<Path> by lazy(LazyThreadSafetyMode.PUBLICATION) {
                points.map { pt ->
                    Path().apply {
                        moveTo(pt.x - radius * 1.15f, pt.y + radius * 0.25f)
                        quadraticTo(pt.x, pt.y - radius * 1.05f, pt.x + radius * 1.15f, pt.y + radius * 0.25f)
                    }
                }
            }
        }
    }

    companion object {
        fun forPreset(preset: BotAvatarPreset): BotOrigamiFigure = when (preset.animalName) {
            "whale" -> whale
            "fox" -> fox
            "elephant" -> elephant
            "penguin" -> penguin
            "rabbit" -> rabbit
            "bear" -> bear
            "owl" -> owl
            "lion" -> lion
            "turtle" -> turtle
            "snail" -> snail
            "bat" -> bat
            "lamb" -> lamb
            else -> fox
        }

        private fun p(tone: Tone, raw: String): Node.Poly {
            val pts = raw.split(' ').mapNotNull { pair ->
                val comps = pair.split(',')
                if (comps.size == 2) {
                    val x = comps[0].toFloatOrNull()
                    val y = comps[1].toFloatOrNull()
                    if (x != null && y != null) Offset(x, y) else null
                } else {
                    null
                }
            }
            return Node.Poly(tone, pts)
        }

        private fun line(kind: LineKind, d: String) = Node.Line(kind, d)
        private fun drop(x: Float, y: Float, r: Float) = Node.Drop(Offset(x, y), r)
        private fun part(name: String, x: Float, y: Float, kids: List<Node>) =
            Node.Part(name, Offset(x, y), kids)

        private fun eyes(vararg pts: Pair<Float, Float>, r: Float) =
            Node.Eyes(pts.map { Offset(it.first, it.second) }, r)

        val whale = BotOrigamiFigure(
            fit = 0.92f,
            at = Offset(54f, 58f),
            nodes = listOf(
                part(
                    "spout", 70f, 37f,
                    listOf(
                        line(LineKind.SPOUT, "M70 35 V22 M67 35 Q63 29 59 26 M73 35 Q77 29 81 26"),
                        drop(58f, 24f, 1.6f),
                        drop(82f, 24f, 1.6f),
                        drop(70f, 19f, 1.8f),
                    ),
                ),
                part(
                    "tail", 26f, 56f,
                    listOf(
                        p(Tone.M, "20.6,35.6 28,35.4 30,51.6 15,58.6"),
                        p(Tone.L, "11,21 24.4,26.4 20.6,35.6"),
                        p(Tone.M, "24.4,26.4 39,21.4 30.6,34"),
                        p(Tone.MD, "20.6,35.6 24.4,26.4 30.6,34 28,36"),
                    ),
                ),
                p(Tone.MD, "15,58.6 54.6,37 40,72.6 30.4,78.2"),
                p(Tone.ML, "54.6,37 79,37 89.4,47.6 89.4,59 40,72.6"),
                p(Tone.W, "89.4,59 72.6,79.4 30.4,78.2 40,72.6"),
                line(LineKind.PLEAT, "M81 61.3 L73 79 M71 64.1 L61 79 M61 66.8 L50 78.8"),
                eyes(65.4f to 51.6f, 83.4f to 51.6f, r = 2.3f),
            ),
        )

        val fox = BotOrigamiFigure(
            fit = 0.94f,
            at = Offset(52f, 55f),
            nodes = listOf(
                p(Tone.MD, "44,58 66,62 62,86 42,86"),
                part(
                    "tail", 42f, 80f,
                    listOf(
                        p(Tone.W, "8,42 15,21 34,30"),
                        p(Tone.M, "8,42 34,30 42,52 52,84"),
                        p(Tone.ML, "8,42 52,84 24,84"),
                        p(Tone.MD, "8,42 52,84 36,70"),
                    ),
                ),
                p(Tone.W, "52,58 68,62 76,56 74,86 54,86"),
                p(Tone.W2, "68,62 76,56 74,86 66,86"),
                line(LineKind.PLEAT, "M62 70 L58 83 M68 68 L64 84"),
                part(
                    "head", 66f, 62f,
                    listOf(
                        part("earL", 49f, 40f, listOf(p(Tone.MD, "47,21 56,32 50,40"), p(Tone.D, "47,21 50,40 41,47"))),
                        part("earR", 84f, 40f, listOf(p(Tone.MD, "89,21 75,32 84,40"), p(Tone.D, "89,21 84,40 92,47"))),
                        p(Tone.ML, "40,48 56,32 68,62"),
                        p(Tone.M, "56,32 75,32 68,62"),
                        p(Tone.MD, "75,32 92,48 68,62"),
                        eyes(58f to 50f, 78f to 50f, r = 2.1f),
                    ),
                ),
            ),
        )

        val elephant = BotOrigamiFigure(
            fit = 0.96f,
            at = Offset(51f, 52f),
            nodes = listOf(
                part(
                    "earL", 36f, 34f,
                    listOf(
                        p(Tone.ML, "6,40 20,16 36,20 35,40"),
                        p(Tone.M, "6,40 35,40 37,56 22,62"),
                        p(Tone.MD, "6,40 22,62 9,55"),
                    ),
                ),
                part(
                    "earR", 64f, 34f,
                    listOf(
                        p(Tone.M, "94,40 80,16 64,20 65,40"),
                        p(Tone.MD, "94,40 65,40 63,56 78,62"),
                        p(Tone.D, "94,40 78,62 91,55"),
                    ),
                ),
                p(Tone.MD, "33,62 50,58 49,92 30,92 27,80"),
                p(Tone.M, "50,58 67,62 73,80 71,92 51,92"),
                p(Tone.W, "29,86 38,92 28,92"),
                p(Tone.W, "64,86 72,92 62,92"),
                p(Tone.L, "36,20 50,16 52,38 38,50"),
                p(Tone.ML, "50,16 64,20 52,38"),
                p(Tone.MD, "64,20 67,46 52,38"),
                p(Tone.M, "38,50 52,38 67,46 60,60 44,60"),
                eyes(44f to 42f, 60f to 42f, r = 2.1f),
                part(
                    "trunk", 52f, 56f,
                    listOf(
                        p(Tone.L, "46,56 57,55 60,72 52,76"),
                        p(Tone.ML, "52,76 60,72 72,70 75,76 62,80"),
                        line(LineKind.CURL, "M74 73 q6 -3 5 -9 q-1 -5 -6 -3 q-3 2 0 5"),
                    ),
                ),
            ),
        )

        val penguin = BotOrigamiFigure(
            fit = 0.94f,
            at = Offset(53f, 55f),
            nodes = listOf(
                p(Tone.MD, "26,38 49,21 52,34 42,52 38,86 22,86 22,64"),
                p(Tone.M, "49,21 70,21 81,33 52,34"),
                p(Tone.W, "52,34 81,33 78,62 70,86 40,86 42,52"),
                p(Tone.W2, "42,52 52,62 48,86 40,86"),
                line(LineKind.PLEAT, "M58 68 L53 84 M65 66 L60 84"),
                part("flipL", 30f, 46f, listOf(p(Tone.M, "10,72 26,42 36,56"))),
                part("flipR", 71f, 57f, listOf(p(Tone.M, "70,54 83,75 68,75"))),
                p(Tone.BEAK, "62,40 70,40 66,44"),
                eyes(52f to 40f, 78f to 40f, r = 2.1f),
            ),
        )

        val rabbit = BotOrigamiFigure(
            fit = 0.96f,
            at = Offset(51f, 52f),
            nodes = listOf(
                part("earL", 43f, 40f, listOf(p(Tone.M, "33,3 44,13 47,40 39,40"), p(Tone.W, "35,9 42,15 44,33 40,28"))),
                part("earR", 59f, 40f, listOf(p(Tone.MD, "70,3 60,13 56,40 64,40"), p(Tone.W, "68,9 61,15 59,33 63,28"))),
                p(Tone.M, "36,62 51,62 51,94 34,94 29,80"),
                p(Tone.MD, "51,62 66,62 73,80 68,94 51,94"),
                p(Tone.W, "45,64 57,64 56,80 51,90 46,80"),
                p(Tone.W, "33,88 42,94 32,94"),
                p(Tone.W, "60,88 70,94 59,94"),
                p(Tone.M, "41,36 61,36 51,54"),
                p(Tone.ML, "41,36 32,50 43,62 51,54"),
                p(Tone.MD, "61,36 70,50 59,62 51,54"),
                p(Tone.D, "43,62 51,54 59,62 51,65"),
                p(Tone.W, "48,55 54,55 51,59"),
                eyes(42f to 49f, 60f to 49f, r = 2.1f),
            ),
        )

        val bear = BotOrigamiFigure(
            fit = 0.94f,
            at = Offset(52f, 55f),
            nodes = listOf(
                p(Tone.M, "34,58 51,62 48,92 32,92 28,70"),
                p(Tone.MD, "51,62 68,58 74,70 70,92 54,92"),
                p(Tone.D, "40,58 62,58 51,74"),
                part(
                    "legL", 26f, 76f,
                    listOf(
                        p(Tone.M, "12,72 28,70 32,90 20,92 12,82"),
                        p(Tone.W, "16,78 26,78 29,88 21,91 15,85"),
                    ),
                ),
                part(
                    "legR", 78f, 76f,
                    listOf(
                        p(Tone.MD, "90,72 74,70 70,90 82,92 90,82"),
                        p(Tone.W, "86,78 76,78 73,88 81,91 87,85"),
                    ),
                ),
                part(
                    "head", 51f, 58f,
                    listOf(
                        part(
                            "earL", 29f, 24f,
                            listOf(
                                p(Tone.M, "20,17 26,11 36,12 38,22 30,29 21,27"),
                                p(Tone.W, "27,18 34,18 31,25"),
                            ),
                        ),
                        part(
                            "earR", 73f, 24f,
                            listOf(
                                p(Tone.MD, "82,17 76,11 66,12 64,22 72,29 81,27"),
                                p(Tone.W, "75,18 68,18 71,25"),
                            ),
                        ),
                        p(Tone.ML, "36,14 66,14 51,40"),
                        p(Tone.M, "36,14 24,26 24,46 38,58 51,40"),
                        p(Tone.MD, "66,14 78,26 78,46 64,58 51,40"),
                        p(Tone.W, "41,47 51,41 61,47 58,56 51,59 44,56"),
                        p(Tone.INK, "47,45 55,45 51,50"),
                        eyes(40f to 38f, 62f to 38f, r = 2.1f),
                    ),
                ),
            ),
        )

        val owl = BotOrigamiFigure(
            fit = 0.94f,
            at = Offset(53f, 55f),
            nodes = listOf(
                part("wingL", 30f, 44f, listOf(p(Tone.DD, "22,44 40,60 32,86"), p(Tone.MD, "22,44 32,86 10,79"))),
                p(Tone.W, "56,45 73,57 73,80 66,86 32,86 40,60"),
                line(LineKind.PLEAT, "M52 66 L46 84 M60 64 L55 84 M67 64 L63 84"),
                part("wingR", 76f, 46f, listOf(p(Tone.MD, "80,44 78,78 72,80 72,56"))),
                part(
                    "head", 52f, 46f,
                    listOf(
                        p(Tone.MD, "18,18 38,28 66,28 86,16 76,36 28,38"),
                        p(Tone.L, "30,38 48,36 52,46 40,52 26,46"),
                        p(Tone.L, "52,36 74,36 80,46 70,54 56,46"),
                        p(Tone.M, "26,46 40,52 40,60 22,44"),
                        p(Tone.BEAK, "53,45 61,45 57,52"),
                        eyes(46f to 42f, 68f to 42f, r = 2.1f),
                    ),
                ),
            ),
        )

        val lion = BotOrigamiFigure(
            fit = 0.94f,
            at = Offset(52f, 54f),
            nodes = listOf(
                part("tail", 24f, 86f, listOf(p(Tone.MD, "16,72 21,72 26,86 22,88"), p(Tone.M, "8,61 19,62 21,72 13,73"))),
                p(Tone.M, "36,66 51,72 46,92 28,92 30,82"),
                p(Tone.MD, "51,72 66,66 72,82 74,92 56,92"),
                p(Tone.ML, "44,68 58,68 51,86"),
                p(Tone.W, "30,86 44,86 46,92 28,92"),
                p(Tone.W, "56,86 70,86 74,92 56,92"),
                part(
                    "head", 51f, 66f,
                    listOf(
                        part(
                            "mane", 51f, 40f,
                            listOf(
                                p(Tone.D, "30,13 51,8 51,40"),
                                p(Tone.MD, "51,8 71,13 51,40"),
                                p(Tone.D, "71,13 84,28 51,40"),
                                p(Tone.MD, "84,28 88,48 51,40"),
                                p(Tone.D, "88,48 78,62 51,40"),
                                p(Tone.MD, "78,62 62,68 51,40"),
                                p(Tone.D, "62,68 51,72 40,68 51,40"),
                                p(Tone.MD, "40,68 24,62 51,40"),
                                p(Tone.D, "24,62 14,48 51,40"),
                                p(Tone.MD, "14,48 16,28 51,40"),
                                p(Tone.D, "16,28 30,13 51,40"),
                            ),
                        ),
                        p(Tone.W, "26,24 36,25 27,33"),
                        p(Tone.W, "66,25 76,24 75,32"),
                        p(Tone.L, "36,26 66,26 51,46"),
                        p(Tone.L, "36,26 28,38 30,54 51,46"),
                        p(Tone.ML, "66,26 74,38 71,54 51,46"),
                        p(Tone.L, "30,54 40,62 51,64 51,46"),
                        p(Tone.ML, "71,54 62,62 51,64 51,46"),
                        p(Tone.W, "40,56 51,50 62,56 58,62 51,64 44,62"),
                        p(Tone.DD, "47,49 55,49 51,53"),
                        eyes(40f to 43f, 62f to 43f, r = 2.1f),
                    ),
                ),
            ),
        )

        val turtle = BotOrigamiFigure(
            fit = 0.94f,
            at = Offset(52f, 48f),
            nodes = listOf(
                part("flipBL", 24f, 64f, listOf(p(Tone.M, "8,62 22,57 26,61 14,63"), p(Tone.MD, "8,80 20,66 31,67 23,76"))),
                part("flipFL", 60f, 60f, listOf(p(Tone.MD, "56,58 66,58 54,74 43,84"))),
                part("flipFR", 72f, 58f, listOf(p(Tone.D, "68,58 76,56 86,76 76,72"))),
                part(
                    "head", 64f, 52f,
                    listOf(
                        p(Tone.M, "58,56 66,38 74,46 70,56"),
                        p(Tone.ML, "68,32 86,30 92,38 88,46 74,46 66,38"),
                        p(Tone.W, "74,46 88,46 80,51"),
                        eyes(79f to 37f, 88f to 37f, r = 2.1f),
                    ),
                ),
                p(Tone.W, "20,57 62,55 56,63 30,66"),
                line(LineKind.PLEAT, "M36 58 L33 64 M46 57 L43 64 M55 57 L52 62"),
                p(Tone.D, "10,50 19,36 26,48"),
                p(Tone.M, "19,36 34,26 40,40 26,48"),
                p(Tone.ML, "34,26 54,26 58,36 40,40"),
                p(Tone.MD, "54,26 66,30 72,40 58,36"),
                p(Tone.M, "26,48 40,40 58,36 62,48 44,52"),
                p(Tone.MD, "58,36 72,40 68,52 62,48"),
                p(Tone.D, "10,50 26,48 44,52 62,48 68,52 62,57 20,58"),
            ),
        )

        val snail = BotOrigamiFigure(
            fit = 0.94f,
            at = Offset(52f, 51f),
            nodes = listOf(
                part(
                    "neck", 66f, 80f,
                    listOf(
                        p(Tone.ML, "60,52 74,34 80,44 70,80 56,80"),
                        p(Tone.W, "80,44 86,44 76,82 68,82"),
                        p(Tone.ML, "74,32 88,30 92,34 92,42 78,42"),
                        eyes(80f to 36f, 89f to 36f, r = 1.9f),
                    ),
                ),
                p(Tone.M, "40,78 76,78 74,82 40,82"),
                part(
                    "shell", 35f, 53f,
                    listOf(
                        p(Tone.MD, "8,46 28,24 52,24 62,36 62,66 50,82 22,82 8,66"),
                        p(Tone.D, "8,66 22,82 50,82 35,53"),
                        line(
                            LineKind.SPIRAL,
                            "M20 70 L20 50 L32 38 L50 38 L56 50 L52 66 L38 70 L30 62 L32 52 L42 48 L46 56 L40 60",
                        ),
                    ),
                ),
            ),
        )

        val bat = BotOrigamiFigure(
            fit = 0.96f,
            at = Offset(50f, 50f),
            nodes = listOf(
                part(
                    "wingL", 44f, 48f,
                    listOf(
                        p(Tone.ML, "4,42 29,29 14,50"),
                        p(Tone.D, "29,29 20,67 14,50"),
                        p(Tone.M, "29,29 44,48 34,60 20,67"),
                        p(Tone.MD, "44,48 53,80 34,60"),
                    ),
                ),
                part(
                    "wingR", 56f, 48f,
                    listOf(
                        p(Tone.M, "96,42 71,29 86,50"),
                        p(Tone.DD, "71,29 80,67 86,50"),
                        p(Tone.MD, "71,29 56,48 66,60 80,67"),
                        p(Tone.D, "56,48 47,80 66,60"),
                    ),
                ),
                p(Tone.W, "46,51 62,51 53,80"),
                p(Tone.W2, "53,51 62,51 53,80"),
                part("earL", 44f, 34f, listOf(p(Tone.M, "41,24 48,33 40,40"))),
                part("earR", 62f, 34f, listOf(p(Tone.MD, "66,23 67,40 58,33"))),
                p(Tone.L, "39,40 46,33 60,33 67,40 66,51 40,51"),
                eyes(47f to 43f, 60f to 43f, r = 1.9f),
            ),
        )

        val lamb = BotOrigamiFigure(
            fit = 0.94f,
            at = Offset(52f, 53f),
            nodes = listOf(
                part("legL", 35f, 78f, listOf(p(Tone.MD, "30,77 40,78 40,92 32,92"))),
                part("legM", 49f, 82f, listOf(p(Tone.M, "44,82 54,82 52,92 45,92"))),
                part("legR", 70f, 78f, listOf(p(Tone.MD, "64,78 76,78 72,92 66,92"))),
                part(
                    "wool", 53f, 68f,
                    listOf(
                        p(Tone.W, "22,56 28,50 38,56 62,56 74,50 84,56 86,68 74,78 60,80 40,80 24,76 20,66"),
                        p(Tone.W2, "62,56 74,50 84,56 86,68 74,78 60,80 66,66"),
                        p(Tone.W2, "24,76 20,66 32,68 40,80"),
                    ),
                ),
                part(
                    "earL", 31f, 42f,
                    listOf(
                        p(Tone.M, "12,41 21,34 31,38 30,45 18,47"),
                        p(Tone.DD, "24,40 31,38 30,45 19,47"),
                    ),
                ),
                part(
                    "earR", 69f, 42f,
                    listOf(
                        p(Tone.MD, "88,41 79,34 69,38 70,45 82,47"),
                        p(Tone.DD, "76,40 69,38 70,45 81,47"),
                    ),
                ),
                p(Tone.W, "24,26 30,16 52,12 66,15 74,26 72,36 62,40 40,40 24,36"),
                p(Tone.W2, "52,12 66,15 74,26 72,36 62,40 54,28"),
                p(Tone.M, "32,38 46,40 50,62 38,58 34,50"),
                p(Tone.MD, "46,40 56,40 68,38 66,52 62,58 50,62"),
                p(Tone.W, "46,53 54,53 50,57"),
                eyes(40f to 45f, 59f to 45f, r = 2.1f),
            ),
        )
    }
}

// Artwork from https://github.com/AdityaKodez/winkfold (MIT, see raw/winkfold_license.txt).
// Match the web and desktop ordering of stored preset and palette pairs.
private val winkfold = intArrayOf(
    cn.sparkon.tutti.R.drawable.winkfold_doodles_side_eye_5db74716,
    cn.sparkon.tutti.R.drawable.winkfold_doodles_frustrated_f30d9b34,
    cn.sparkon.tutti.R.drawable.winkfold_doodles_frowning_9b5b7376,
    cn.sparkon.tutti.R.drawable.winkfold_doodles_gritting_teeth_5d9050fc,
    cn.sparkon.tutti.R.drawable.winkfold_doodles_outraged_a681fea5,
    cn.sparkon.tutti.R.drawable.winkfold_doodles_grimacing_517cee7c,
    cn.sparkon.tutti.R.drawable.winkfold_doodles_unimpressed_7636f453,
    cn.sparkon.tutti.R.drawable.winkfold_doodles_sulking_3b3a3e76,
    cn.sparkon.tutti.R.drawable.winkfold_doodles_squealing_991d57b6,
    cn.sparkon.tutti.R.drawable.winkfold_doodles_tongue_out_59a63974,
    cn.sparkon.tutti.R.drawable.winkfold_doodles_winking_06717e3f,
    cn.sparkon.tutti.R.drawable.winkfold_doodles_sparkling_e8861424,
    cn.sparkon.tutti.R.drawable.winkfold_doodles_starry_grin_803bf007,
    cn.sparkon.tutti.R.drawable.winkfold_doodles_smirking_244e56aa,
    cn.sparkon.tutti.R.drawable.winkfold_doodles_blissful_76162958,
    cn.sparkon.tutti.R.drawable.winkfold_doodles_beaming_0ae550d1,
    cn.sparkon.tutti.R.drawable.winkfold_doodles_laughing_tear_f06c926b,
    cn.sparkon.tutti.R.drawable.winkfold_doodles_sunglasses_47e94497,
    cn.sparkon.tutti.R.drawable.winkfold_doodles_heart_eyes_7ad026cc,
    cn.sparkon.tutti.R.drawable.winkfold_doodles_shy_cebdde39,
    cn.sparkon.tutti.R.drawable.winkfold_blocks_dismayed_towers_310b2b72,
    cn.sparkon.tutti.R.drawable.winkfold_blocks_bright_eyed_3de0ead5,
    cn.sparkon.tutti.R.drawable.winkfold_blocks_bummed_stagger_5aaa4133,
    cn.sparkon.tutti.R.drawable.winkfold_blocks_tall_deadpan_66f9c68e,
    cn.sparkon.tutti.R.drawable.winkfold_blocks_side_eye_smirk_1f5eb37c,
    cn.sparkon.tutti.R.drawable.winkfold_blocks_suspicious_glare_f58c60b6,
    cn.sparkon.tutti.R.drawable.winkfold_blocks_squint_grumble_5257d24d,
    cn.sparkon.tutti.R.drawable.winkfold_blocks_manic_glee_a10faf3a,
    cn.sparkon.tutti.R.drawable.winkfold_blocks_unbothered_lids_1496d112,
    cn.sparkon.tutti.R.drawable.winkfold_blocks_shocked_monolith_9755f742,
    cn.sparkon.tutti.R.drawable.winkfold_blocks_mischievous_plot_c25919df,
    cn.sparkon.tutti.R.drawable.winkfold_blocks_zen_bliss_45acadf5,
    cn.sparkon.tutti.R.drawable.winkfold_blocks_existential_void_abcb3aef,
    cn.sparkon.tutti.R.drawable.winkfold_blocks_furious_furnace_af362e4b,
    cn.sparkon.tutti.R.drawable.winkfold_blocks_shy_glance_b24b0980,
    cn.sparkon.tutti.R.drawable.winkfold_blocks_wink_swagger_38e5f58c,
    cn.sparkon.tutti.R.drawable.winkfold_blocks_dizzy_scale_cb122118,
    cn.sparkon.tutti.R.drawable.winkfold_blocks_snooze_drift_ff88f78c,
    cn.sparkon.tutti.R.drawable.winkfold_blocks_cheeky_bleb_0e82aa9e,
    cn.sparkon.tutti.R.drawable.winkfold_blocks_ecstatic_pop_1c0ab4aa,
    cn.sparkon.tutti.R.drawable.winkfold_blocks_sunny_grin_5f4b82bb,
    cn.sparkon.tutti.R.drawable.winkfold_blocks_curious_tilt_26109af1,
    cn.sparkon.tutti.R.drawable.winkfold_blocks_cozy_doze_a2eee01c,
    cn.sparkon.tutti.R.drawable.winkfold_blocks_gentle_calm_7ac0157e,
    cn.sparkon.tutti.R.drawable.winkfold_blocks_starry_beam_d081ff99,
    cn.sparkon.tutti.R.drawable.winkfold_blocks_thoughtful_hm_8c3a6381,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_bald_moustache_39c604c1,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_blue_boater_07476547,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_blue_visor_258873b3,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_brush_pompadour_9df12859,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_charcoal_fade_7764de4c,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_chestnut_fringe_ee5e3227,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_combed_side_part_867fb555,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_copper_side_part_228de8e0,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_crown_tuft_fc83c54a,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_felt_fedora_f80ea8ae,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_first_curl_816f1209,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_flat_top_5367869a,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_floppy_dog_d5dcf164,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_flower_bob_6da297e3,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_golden_quiff_89a111b9,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_green_helmet_758ce081,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_grey_ball_cap_2af9670a,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_hero_side_part_57196823,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_hero_yellow_band_f43bedba,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_notched_fringe_63db7a93,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_rolled_quiff_f9b9dce2,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_round_frames_320ad160,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_scalloped_bob_c9bc47c3,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_silver_bun_91bb5aeb,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_square_frames_1f23c742,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_swept_bun_e7677c23,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_tabby_cat_901c6ea2,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_temple_comb_f333c454,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_victory_roll_439e5794,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_warm_receding_fca00df9,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_yellow_bow_91e2a591,
    cn.sparkon.tutti.R.drawable.winkfold_profiles_yellow_hard_hat_0ab74793,
    cn.sparkon.tutti.R.drawable.winkfold_bloom_chuckle_cccea1de,
    cn.sparkon.tutti.R.drawable.winkfold_bloom_peeking_3f48b67e,
    cn.sparkon.tutti.R.drawable.winkfold_bloom_drowsy_4d942b2e,
    cn.sparkon.tutti.R.drawable.winkfold_bloom_wink_2a98b41c,
    cn.sparkon.tutti.R.drawable.winkfold_bloom_oops_e55126a6,
    cn.sparkon.tutti.R.drawable.winkfold_bloom_pout_66b0bf1a,
    cn.sparkon.tutti.R.drawable.winkfold_bloom_smirk_41d7ced8,
    cn.sparkon.tutti.R.drawable.winkfold_bloom_giddy_5f01bf0a,
    cn.sparkon.tutti.R.drawable.winkfold_stamps_wink_b397f506,
    cn.sparkon.tutti.R.drawable.winkfold_stamps_smirk_25fd4c1d,
    cn.sparkon.tutti.R.drawable.winkfold_stamps_deadpan_4ac14bea,
    cn.sparkon.tutti.R.drawable.winkfold_stamps_side_eye_329759f3,
    cn.sparkon.tutti.R.drawable.winkfold_stamps_shades_26fca101,
    cn.sparkon.tutti.R.drawable.winkfold_stamps_beaming_0a5cb2eb,
    cn.sparkon.tutti.R.drawable.winkfold_stamps_dissociate_7ab3e06c,
    cn.sparkon.tutti.R.drawable.winkfold_stamps_under_review_6881c350,
    cn.sparkon.tutti.R.drawable.winkfold_stamps_bluffing_1afb1c13,
    cn.sparkon.tutti.R.drawable.winkfold_stamps_stifled_laugh_9836e76b,
)
@Composable
fun BotOrigamiFigureView(
    preset: BotAvatarPreset,
    palette: BotAvatarPalette,
    modifier: Modifier = Modifier,
    status: BotStatus? = null,
    unread: Boolean = false,
) {
    val presets = BotAvatarPreset.ALL_PRESETS
    val index = presets.indexOf(preset)
    if (index >= 0) {
        androidx.compose.foundation.Image(
            painter = androidx.compose.ui.res.painterResource(winkfold[palette.ordinal * presets.size + index]),
            contentDescription = null,
            modifier = modifier,
            contentScale = androidx.compose.ui.layout.ContentScale.Crop,
            alpha = if (status == BotStatus.PAUSED) 0.62f else 1f,
        )
        return
    }
    val figure = BotOrigamiFigure.forPreset(preset)
    val paletteColors = BotOrigamiPaletteColors.forPalette(palette)
    val eyeStyle = resolveEyeStyle(status, unread)
    val showSpout = status == BotStatus.RUNNING || status == BotStatus.NEEDS_YOU || unread
    val alpha = if (status == BotStatus.PAUSED) 0.62f else 1f

    Canvas(modifier = modifier) {
        val scale = min(size.width, size.height) * figure.fit / 100f
        if (scale <= 0f) return@Canvas
        val tx = size.width * 0.5f - figure.at.x * scale
        val ty = size.height * 0.5f - figure.at.y * scale
        withTransform({
            translate(left = tx, top = ty)
            scale(scaleX = scale, scaleY = scale, pivot = Offset.Zero)
        }) {
            figure.nodes.forEach { node ->
                drawOrigamiNode(
                    node = node,
                    colors = paletteColors,
                    eyeStyle = eyeStyle,
                    showSpout = showSpout,
                    alpha = alpha,
                )
            }
        }
    }
}

internal fun resolveEyeStyle(status: BotStatus?, unread: Boolean): BotOrigamiEyeStyle = when (status) {
    BotStatus.PAUSED -> BotOrigamiEyeStyle.SLEEPING
    BotStatus.RUNNING -> BotOrigamiEyeStyle.FOCUSED
    BotStatus.NEEDS_YOU -> BotOrigamiEyeStyle.ALERT
    BotStatus.IDLE, null -> if (unread) BotOrigamiEyeStyle.HAPPY else BotOrigamiEyeStyle.NORMAL
}

private val OrigamiPolySeamStroke = Stroke(width = 0.55f, join = StrokeJoin.Round)
private val OrigamiPleatStroke = Stroke(width = 1.3f, cap = StrokeCap.Round, join = StrokeJoin.Round)
private val OrigamiCurlStroke = Stroke(width = 2.6f, cap = StrokeCap.Round, join = StrokeJoin.Round)
private val OrigamiSpiralStroke = Stroke(width = 4.6f, cap = StrokeCap.Round, join = StrokeJoin.Round)
private val OrigamiSpoutStroke = Stroke(width = 2.6f, cap = StrokeCap.Round, join = StrokeJoin.Round)
private val OrigamiSleepingEyeStroke = Stroke(width = 1.5f, cap = StrokeCap.Round)
private val OrigamiHappyEyeStroke = Stroke(width = 1.6f, cap = StrokeCap.Round)

private fun origamiLineStroke(kind: BotOrigamiFigure.LineKind): Stroke = when (kind) {
    BotOrigamiFigure.LineKind.PLEAT -> OrigamiPleatStroke
    BotOrigamiFigure.LineKind.CURL -> OrigamiCurlStroke
    BotOrigamiFigure.LineKind.SPIRAL -> OrigamiSpiralStroke
    BotOrigamiFigure.LineKind.SPOUT -> OrigamiSpoutStroke
}

private fun DrawScope.drawOrigamiNode(
    node: BotOrigamiFigure.Node,
    colors: BotOrigamiPaletteColors,
    eyeStyle: BotOrigamiEyeStyle,
    showSpout: Boolean,
    alpha: Float,
) {
    when (node) {
        is BotOrigamiFigure.Node.Poly -> {
            if (node.points.size < 2) return
            val path = node.cachedPath
            val color = colors.color(node.tone)
            drawPath(path = path, color = color, alpha = alpha, style = Fill)
            // Same-color 0.55px stroke eliminates hairline anti-aliasing seams between facets.
            drawPath(
                path = path,
                color = color,
                alpha = alpha,
                style = OrigamiPolySeamStroke,
            )
        }

        is BotOrigamiFigure.Node.Line -> {
            drawPath(
                path = node.cachedPath,
                color = colors.strokeColor(node.kind),
                alpha = alpha,
                style = origamiLineStroke(node.kind),
            )
        }

        is BotOrigamiFigure.Node.Drop -> {
            drawCircle(
                color = colors.spout,
                radius = node.radius,
                center = node.center,
                alpha = alpha,
            )
        }

        is BotOrigamiFigure.Node.Part -> {
            if (node.name == "spout" && !showSpout) return
            node.kids.forEach { kid ->
                drawOrigamiNode(kid, colors, eyeStyle, showSpout, alpha)
            }
        }

        is BotOrigamiFigure.Node.Eyes -> {
            val ink = colors.ink
            val r = node.radius
            when (eyeStyle) {
                BotOrigamiEyeStyle.SLEEPING -> {
                    for (arc in node.sleepingPaths) {
                        drawPath(
                            path = arc,
                            color = ink,
                            alpha = alpha,
                            style = OrigamiSleepingEyeStroke,
                        )
                    }
                }

                BotOrigamiEyeStyle.HAPPY -> {
                    for (arc in node.happyPaths) {
                        drawPath(
                            path = arc,
                            color = ink,
                            alpha = alpha,
                            style = OrigamiHappyEyeStroke,
                        )
                    }
                }

                BotOrigamiEyeStyle.FOCUSED -> {
                    for (pt in node.points) {
                        drawOval(
                            color = ink,
                            topLeft = Offset(pt.x - r, pt.y - r * 0.72f),
                            size = Size(r * 2f, r * 1.44f),
                            alpha = alpha,
                        )
                    }
                }

                BotOrigamiEyeStyle.ALERT -> {
                    val big = r * 1.24f
                    val diameter = big * 2f
                    val ovalSize = Size(diameter, diameter)
                    for (pt in node.points) {
                        drawOval(
                            color = ink,
                            topLeft = Offset(pt.x - big, pt.y - big),
                            size = ovalSize,
                            alpha = alpha,
                        )
                    }
                }

                BotOrigamiEyeStyle.NORMAL -> {
                    for (pt in node.points) {
                        drawCircle(
                            color = ink,
                            radius = r,
                            center = pt,
                            alpha = alpha,
                        )
                    }
                }
            }
        }
    }
}

/** Minimal SVG path parser supporting the M/L/V/Q/q commands used by the 12 origami figures. */
internal fun parseOrigamiSvgPath(d: String): Path {
    val path = Path()
    val tokens = tokenizeOrigamiSvgPath(d)
    var idx = 0
    var cur = Offset.Zero
    var cmd = 'M'

    fun nextNum(): Float? {
        if (idx >= tokens.size) return null
        val v = tokens[idx].toFloatOrNull() ?: return null
        idx++
        return v
    }

    while (idx < tokens.size) {
        val tok = tokens[idx]
        if (tok.length == 1 && tok[0].isLetter()) {
            cmd = tok[0]
            idx++
            continue
        }
        when (cmd) {
            'M' -> {
                val x = nextNum() ?: break
                val y = nextNum() ?: break
                cur = Offset(x, y)
                path.moveTo(x, y)
                cmd = 'L'
            }

            'L' -> {
                val x = nextNum() ?: break
                val y = nextNum() ?: break
                cur = Offset(x, y)
                path.lineTo(x, y)
            }

            'V' -> {
                val y = nextNum() ?: break
                cur = Offset(cur.x, y)
                path.lineTo(cur.x, cur.y)
            }

            'Q' -> {
                val cx = nextNum() ?: break
                val cy = nextNum() ?: break
                val x = nextNum() ?: break
                val y = nextNum() ?: break
                cur = Offset(x, y)
                path.quadraticTo(cx, cy, x, y)
            }

            'q' -> {
                val dcx = nextNum() ?: break
                val dcy = nextNum() ?: break
                val dx = nextNum() ?: break
                val dy = nextNum() ?: break
                val cx = cur.x + dcx
                val cy = cur.y + dcy
                cur = Offset(cur.x + dx, cur.y + dy)
                path.quadraticTo(cx, cy, cur.x, cur.y)
            }

            else -> idx++
        }
    }
    return path
}

internal fun tokenizeOrigamiSvgPath(d: String): List<String> {
    val out = ArrayList<String>()
    val buf = StringBuilder()
    fun flush() {
        if (buf.isNotEmpty()) {
            out += buf.toString()
            buf.setLength(0)
        }
    }
    for (ch in d) {
        when {
            ch.isLetter() -> {
                flush()
                out += ch.toString()
            }

            ch == ' ' || ch == ',' || ch == '\t' || ch == '\n' -> flush()
            ch == '-' && buf.isNotEmpty() -> {
                flush()
                buf.append(ch)
            }

            else -> buf.append(ch)
        }
    }
    flush()
    return out
}
