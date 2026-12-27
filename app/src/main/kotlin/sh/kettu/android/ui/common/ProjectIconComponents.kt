package cn.sparkon.tutti.ui.common

import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Path
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.asComposePath
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.PlatformTextStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.parseSvgPathSafe
import sh.kettu.kit.model.Project
import sh.kettu.kit.model.ProjectIcon
import sh.kettu.kit.model.ProjectIconColor
import sh.kettu.kit.model.ProjectIconName
import java.util.Locale
import kotlin.math.min

/** Metadata for one curated built-in project icon in the picker catalog. */
data class ProjectIconOption(
    val name: ProjectIconName,
    val glyph: KettuIcon,
    val labelKey: String,
    /** Bilingual search terms (English and Simplified Chinese) aligned with desktop. */
    val keywords: List<String>,
)

/**
 * Shared catalog of all 42 built-in project icons, 8 preset colors (+ default), and 48 curated
 * emojis matching desktop `src/renderer/src/features/shell/project-icons.ts`.
 */
object ProjectIconCatalog {
    val iconOptions: List<ProjectIconOption> = listOf(
        ProjectIconOption(
            name = ProjectIconName.Folder,
            glyph = KettuIcon.Folder,
            labelKey = "Folder",
            keywords = listOf("folder", "dir", "directory", "文件夹", "目录"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Code,
            glyph = KettuIcon.Code,
            labelKey = "Source code",
            keywords = listOf("code", "dev", "source", "programming", "代码", "开发"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Terminal,
            glyph = KettuIcon.Terminal,
            labelKey = "Terminal",
            keywords = listOf("terminal", "cli", "shell", "console", "backend", "终端", "命令行", "后端"),
        ),
        ProjectIconOption(
            name = ProjectIconName.GitBranch,
            glyph = KettuIcon.Branch,
            labelKey = "Git branch",
            keywords = listOf("git", "branch", "repo", "version", "分支", "仓库"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Bug,
            glyph = KettuIcon.Bug,
            labelKey = "Bug",
            keywords = listOf("bug", "debug", "fix", "test", "调试", "测试", "修复"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Wrench,
            glyph = KettuIcon.Wrench,
            labelKey = "Tools",
            keywords = listOf("wrench", "tool", "tools", "build", "utils", "工具", "构建"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Settings,
            glyph = KettuIcon.Settings,
            labelKey = "Settings",
            keywords = listOf("settings", "config", "gear", "ops", "设置", "配置", "运维"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Globe,
            glyph = KettuIcon.Globe,
            labelKey = "Web",
            keywords = listOf("globe", "web", "frontend", "site", "network", "网页", "前端", "网站", "地球"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Server,
            glyph = KettuIcon.ServerStack,
            labelKey = "Server",
            keywords = listOf("server", "api", "infra", "service", "backend", "服务器", "服务", "接口"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Database,
            glyph = KettuIcon.DatabaseCylinder,
            labelKey = "Database",
            keywords = listOf("database", "db", "sql", "storage", "data", "数据库", "存储", "数据"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Cloud,
            glyph = KettuIcon.Cloud,
            labelKey = "Cloud",
            keywords = listOf("cloud", "deploy", "sync", "saas", "云", "云端", "部署"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Cpu,
            glyph = KettuIcon.Cpu,
            labelKey = "CPU",
            keywords = listOf("cpu", "chip", "hardware", "kernel", "system", "芯片", "硬件", "系统", "内核"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Smartphone,
            glyph = KettuIcon.Phone,
            labelKey = "Mobile",
            keywords = listOf("smartphone", "mobile", "phone", "ios", "android", "app", "手机", "移动", "客户端"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Laptop,
            glyph = KettuIcon.Laptop,
            labelKey = "Desktop",
            keywords = listOf("laptop", "desktop", "computer", "mac", "client", "桌面", "电脑", "客户端"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Sparkles,
            glyph = KettuIcon.Sparkles,
            labelKey = "AI",
            keywords = listOf("sparkles", "ai", "llm", "magic", "agent", "智能", "灵感", "星光"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Brain,
            glyph = KettuIcon.Brain,
            labelKey = "Brain",
            keywords = listOf("brain", "ai", "ml", "model", "research", "大脑", "人工智能", "模型", "研究"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Robot,
            glyph = KettuIcon.Robotic,
            labelKey = "Robot",
            keywords = listOf("robot", "bot", "agent", "automation", "机器人", "自动化", "智能体"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Flask,
            glyph = KettuIcon.Flask,
            labelKey = "Lab",
            keywords = listOf("flask", "lab", "labs", "experiment", "demo", "prototype", "实验", "试验", "原型"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Rocket,
            glyph = KettuIcon.Rocket,
            labelKey = "Rocket",
            keywords = listOf("rocket", "launch", "ship", "startup", "release", "火箭", "发布", "启动"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Bolt,
            glyph = KettuIcon.Bolt,
            labelKey = "Bolt",
            keywords = listOf("bolt", "flash", "fast", "speed", "performance", "闪电", "性能", "加速"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Palette,
            glyph = KettuIcon.Paint,
            labelKey = "Design",
            keywords = listOf("palette", "design", "ui", "art", "theme", "color", "设计", "调色板", "画板", "主题"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Layers,
            glyph = KettuIcon.Layers,
            labelKey = "Layers",
            keywords = listOf("layers", "stack", "architecture", "design", "图层", "架构", "栈"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Cube,
            glyph = KettuIcon.Cube,
            labelKey = "Module",
            keywords = listOf("cube", "module", "sdk", "3d", "block", "模块", "组件", "立方体"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Package,
            glyph = KettuIcon.Package,
            labelKey = "Package",
            keywords = listOf("package", "box", "library", "npm", "release", "包", "依赖", "组件库"),
        ),
        ProjectIconOption(
            name = ProjectIconName.File,
            glyph = KettuIcon.File,
            labelKey = "Document",
            keywords = listOf("file", "doc", "document", "text", "文件", "文档"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Book,
            glyph = KettuIcon.BookOpen,
            labelKey = "Book",
            keywords = listOf("book", "docs", "wiki", "guide", "manual", "书", "书本", "文档库", "知识库"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Notebook,
            glyph = KettuIcon.Notebook,
            labelKey = "Notes",
            keywords = listOf("notebook", "note", "notes", "journal", "memo", "笔记", "备忘"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Briefcase,
            glyph = KettuIcon.Briefcase,
            labelKey = "Work",
            keywords = listOf("briefcase", "work", "business", "client", "company", "工作", "商务", "公司", "客户"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Chart,
            glyph = KettuIcon.ChartLine,
            labelKey = "Analytics",
            keywords = listOf("chart", "analytics", "metrics", "finance", "report", "图表", "分析", "指标", "报表"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Shield,
            glyph = KettuIcon.Shield,
            labelKey = "Security",
            keywords = listOf("shield", "security", "auth", "guard", "safe", "安全", "盾牌", "防护"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Lock,
            glyph = KettuIcon.Padlock,
            labelKey = "Private",
            keywords = listOf("lock", "private", "secret", "vault", "crypto", "锁", "加密", "私密"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Compass,
            glyph = KettuIcon.Compass,
            labelKey = "Explore",
            keywords = listOf("compass", "explore", "roadmap", "navigation", "指南针", "探索", "路线图"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Home,
            glyph = KettuIcon.Home,
            labelKey = "Home",
            keywords = listOf("home", "personal", "local", "main", "首页", "个人", "主项目"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Star,
            glyph = KettuIcon.Star,
            labelKey = "Favorite",
            keywords = listOf("star", "favorite", "important", "featured", "星标", "收藏", "重要"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Heart,
            glyph = KettuIcon.Heart,
            labelKey = "Heart",
            keywords = listOf("heart", "love", "hobby", "life", "心", "喜欢", "生活", "爱好"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Flame,
            glyph = KettuIcon.Flame,
            labelKey = "Flame",
            keywords = listOf("flame", "fire", "hot", "urgent", "prod", "火焰", "热门", "紧急", "核心"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Bulb,
            glyph = KettuIcon.Bulb,
            labelKey = "Idea",
            keywords = listOf("bulb", "idea", "brainstorm", "draft", "灯泡", "想法", "创意"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Coffee,
            glyph = KettuIcon.Coffee,
            labelKey = "Coffee",
            keywords = listOf("coffee", "side", "casual", "daily", "咖啡", "日常", "副业"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Gamepad,
            glyph = KettuIcon.Gamepad,
            labelKey = "Game",
            keywords = listOf("gamepad", "game", "play", "fun", "游戏", "手柄", "娱乐"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Music,
            glyph = KettuIcon.Music,
            labelKey = "Music",
            keywords = listOf("music", "audio", "sound", "media", "音乐", "音频", "声音"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Camera,
            glyph = KettuIcon.Camera,
            labelKey = "Media",
            keywords = listOf("camera", "photo", "video", "media", "image", "相机", "影像", "图片", "视频"),
        ),
        ProjectIconOption(
            name = ProjectIconName.Bookmark,
            glyph = KettuIcon.Bookmark,
            labelKey = "Bookmark",
            keywords = listOf("bookmark", "reading", "reference", "archive", "书签", "参考", "归档"),
        ),
    )

    private val optionByName: Map<ProjectIconName, ProjectIconOption> =
        iconOptions.associateBy { it.name }

    /** Preset color swatches: `null` represents the default neutral tint, followed by all 8 tokens. */
    val colorOptions: List<ProjectIconColor?> = listOf(null) + ProjectIconColor.entries

    /** Curated single emojis aligned 1:1 with desktop `CURATED_PROJECT_EMOJIS`. */
    val curatedEmojis: List<String> = listOf(
        "🚀", "💻", "⚡", "🛠️", "🐛", "🧪", "🌐", "📡",
        "🗄️", "☁️", "🤖", "🧠", "✨", "🎨", "📦", "📱",
        "🖥️", "🔒", "🛡️", "📚", "📝", "📊", "📈", "💼",
        "🧭", "🎯", "🔥", "💡", "⭐", "❤️", "🌱", "🌿",
        "🦊", "🐱", "🐙", "🐳", "🦀", "🐍", "💎", "🔮",
        "🎵", "📷", "🎮", "☕", "🏠", "🌍", "🏁", "📌",
    )

    /** Resolves the Hugeicons glyph for a built-in project icon name. */
    fun glyphFor(name: ProjectIconName): KettuIcon = optionByName[name]?.glyph ?: KettuIcon.Folder

    /** Returns the English localization key for a built-in icon's accessible label. */
    fun labelKeyFor(name: ProjectIconName): String = optionByName[name]?.labelKey ?: "Folder"

    /** Returns the English localization key for a preset color swatch label. */
    fun colorLabelKeyFor(color: ProjectIconColor?): String = when (color) {
        null -> "Default"
        ProjectIconColor.Red -> "Red"
        ProjectIconColor.Orange -> "Orange"
        ProjectIconColor.Yellow -> "Yellow"
        ProjectIconColor.Green -> "Green"
        ProjectIconColor.Blue -> "Blue"
        ProjectIconColor.Purple -> "Purple"
        ProjectIconColor.Pink -> "Pink"
        ProjectIconColor.Slate -> "Slate"
    }

    /** Filters built-in project icons by English/Chinese keywords, localized labels, or wire names. */
    fun filterIcons(query: String): List<ProjectIconOption> {
        val needle = query.trim().lowercase(Locale.ROOT)
        if (needle.isEmpty()) return iconOptions
        val terms = needle.split(Regex("\\s+")).filter { it.isNotEmpty() }
        return iconOptions.filter { option ->
            val translatedLabel = KettuStrings.t(option.labelKey).lowercase(Locale.ROOT)
            val englishLabel = option.labelKey.lowercase(Locale.ROOT)
            terms.all { term ->
                option.name.wireName.contains(term) ||
                    englishLabel.contains(term) ||
                    translatedLabel.contains(term) ||
                    option.keywords.any { kw -> kw.lowercase(Locale.ROOT).contains(term) }
            }
        }
    }
}

/** Pure state helpers for project icon editing actions (unit-tested directly on JVM). */
internal object ProjectIconPickerLogic {
    fun pickBuiltInIcon(
        name: ProjectIconName,
        activeColor: ProjectIconColor?,
    ): ProjectIcon.Icon = ProjectIcon.Icon(value = name, color = activeColor)

    fun pickColor(
        current: ProjectIcon?,
        color: ProjectIconColor?,
    ): ProjectIcon.Icon {
        val targetName = (current as? ProjectIcon.Icon)?.value ?: ProjectIconName.Folder
        return ProjectIcon.Icon(value = targetName, color = color)
    }

    fun applyCustomEmoji(raw: String): ProjectIcon.Emoji? {
        val parsed = ProjectIcon.extractSingleEmoji(raw) ?: return null
        return ProjectIcon.Emoji(parsed)
    }

    fun hasChanges(initial: ProjectIcon?, draft: ProjectIcon?): Boolean =
        !ProjectIcon.equalsNormalized(initial, draft)
}

private val ProjectFolderTabColor = Color(0xFF1A8CF0)
private val ProjectFolderBodyColor = Color(0xFF45B6FF)

private object ProjectFolderVectorPaths {
    val tab: Path by lazy {
        parseSvgPathSafe(
            "M2.5 6.6A2.6 2.6 0 0 1 5.1 4h3.6c.7 0 1.4.3 1.9.8l.9.9c.2.2.5.3.8.3h6.1A2.6 2.6 0 0 1 21 8.6V12H2.5V6.6Z",
        )
    }

    val body: Path by lazy {
        parseSvgPathSafe(
            "M2 11.6A2.6 2.6 0 0 1 4.6 9h14.8a2.6 2.6 0 0 1 2.6 2.6v4.8a3.6 3.6 0 0 1-3.6 3.6H5.6A3.6 3.6 0 0 1 2 16.4v-4.8Z",
        )
    }

    val dashedOutline: Path by lazy {
        parseSvgPathSafe(
            "M8 7H16.75C18.8567 7 19.91 7 20.6667 7.50559C20.9943 7.72447 21.2755 8.00572 21.4944 8.33329C22 9.08996 22 10.1433 22 12.25C22 15.7612 22 17.5167 21.1573 18.7779C20.7926 19.3238 20.3238 19.7926 19.7779 20.1573C18.5167 21 16.7612 21 13.25 21H12C7.28595 21 4.92893 21 3.46447 19.5355C2 18.0711 2 15.714 2 11V7.94427C2 6.1278 2 5.21956 2.38032 4.53806C2.65142 4.05227 3.05227 3.65142 3.53806 3.38032C4.21956 3 5.1278 3 6.94427 3C8.10802 3 8.6899 3 9.19926 3.19101C10.3622 3.62712 10.8418 4.68358 11.3666 5.73313L12 7",
        )
    }
}

/**
 * Two-tone blue project folder mark (`24x24` viewBox) with an optional white Git branch emblem
 * centered on the front flap for Git repositories.
 */
@Composable
fun ProjectFolderMark(
    size: Dp = 16.dp,
    repo: Boolean = false,
    modifier: Modifier = Modifier,
) {
    val tabArgb = remember { ProjectFolderTabColor.toArgb() }
    val bodyArgb = remember { ProjectFolderBodyColor.toArgb() }
    val tabPaint = remember(tabArgb) {
        Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.FILL
            color = tabArgb
        }
    }
    val bodyPaint = remember(bodyArgb) {
        Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.FILL
            color = bodyArgb
        }
    }
    val matrix = remember { Matrix() }

    Box(
        modifier = modifier.size(size),
        contentAlignment = Alignment.Center,
    ) {
        Canvas(modifier = Modifier.fillMaxSize()) {
            val scale = min(this.size.width, this.size.height) / 24f
            val dx = (this.size.width - 24f * scale) / 2f
            val dy = (this.size.height - 24f * scale) / 2f
            matrix.reset()
            matrix.postScale(scale, scale)
            matrix.postTranslate(dx, dy)
            drawIntoCanvas { canvas ->
                val native = canvas.nativeCanvas
                native.save()
                native.concat(matrix)
                native.drawPath(ProjectFolderVectorPaths.tab, tabPaint)
                native.drawPath(ProjectFolderVectorPaths.body, bodyPaint)
                native.restore()
            }
        }
        if (repo) {
            KettuIconView(
                icon = KettuIcon.Branch,
                size = size * 0.5f,
                tint = Color.White,
                modifier = Modifier.offset(y = size * 0.12f),
            )
        }
    }
}

/** Dashed folder outline mark (`24x24` viewBox) used for `No project` / scratch sessions. */
@Composable
fun DashedFolderMark(
    size: Dp = 18.dp,
    color: Color = Palette.colors.iconInk,
    modifier: Modifier = Modifier,
) {
    val density = LocalDensity.current
    val scaledPath = remember { Path() }
    val composePath = remember(scaledPath) { scaledPath.asComposePath() }
    val matrix = remember { Matrix() }
    val stroke = remember(density) {
        with(density) {
            val dashPx = 2.dp.toPx()
            Stroke(
                width = 1.15.dp.toPx(),
                cap = StrokeCap.Round,
                pathEffect = PathEffect.dashPathEffect(floatArrayOf(dashPx, dashPx)),
            )
        }
    }
    Canvas(modifier = modifier.size(size)) {
        val scale = min(this.size.width, this.size.height) / 24f
        val dx = (this.size.width - 24f * scale) / 2f
        val dy = (this.size.height - 24f * scale) / 2f
        matrix.reset()
        matrix.postScale(scale, scale)
        matrix.postTranslate(dx, dy)
        scaledPath.set(ProjectFolderVectorPaths.dashedOutline)
        scaledPath.transform(matrix)
        drawPath(
            path = composePath,
            color = color,
            style = stroke,
        )
    }
}

/** Computes the rounded-square corner radius for custom image project icons (~25% of side, min 3dp). */
internal fun projectIconImageCornerRadius(size: Dp): Dp = (size * 0.25f).coerceAtLeast(3.dp)

@Composable
private fun ProjectIconFallback(
    size: Dp,
    defaultTint: Color,
    fallbackIcon: KettuIcon,
    isRepository: Boolean,
    useTwoToneFolder: Boolean,
    modifier: Modifier = Modifier,
) {
    if (useTwoToneFolder && (fallbackIcon == KettuIcon.Folder || fallbackIcon == KettuIcon.Branch)) {
        ProjectFolderMark(
            size = size,
            repo = isRepository || fallbackIcon == KettuIcon.Branch,
            modifier = modifier,
        )
    } else {
        KettuIconView(
            icon = fallbackIcon,
            modifier = modifier,
            size = size,
            tint = defaultTint,
        )
    }
}

/**
 * Renders a project's visual icon consistently across Home, Projects list, Project detail,
 * New session picker, Search, Artifacts, Routines, Board, Bots, Session top bar, and Composer tray.
 *
 * - When [icon] is null and [useTwoToneFolder] is true for folder/branch fallbacks, renders
 *   [ProjectFolderMark] (with a white Git branch emblem when [isRepository] is true).
 * - When [icon] is null otherwise, falls back to [fallbackIcon] with [defaultTint].
 * - When [icon] is a built-in icon, uses its mapped vector glyph and preset theme color
 *   (or [iconDefaultTint] when no preset color is selected).
 * - When [icon] is an emoji, renders it centered inside an exact [size] square without clipping.
 * - When [icon] is a custom image, decodes its `dataUrl` asynchronously off the main thread via
 *   [ProjectIconImageRegistry], clips it cleanly to a rounded square of [imageSize], and falls
 *   back to the default folder/Git branch icon when `dataUrl` is absent or decoding fails.
 */
@Composable
fun ProjectIconMark(
    icon: ProjectIcon?,
    modifier: Modifier = Modifier,
    size: Dp = 18.dp,
    imageSize: Dp = size,
    defaultTint: Color = Palette.colors.folder,
    iconDefaultTint: Color = Palette.colors.iconInk,
    fallbackIcon: KettuIcon = KettuIcon.Folder,
    isRepository: Boolean = false,
    useTwoToneFolder: Boolean = true,
) {
    val colors = Palette.colors
    when (icon) {
        null -> {
            ProjectIconFallback(
                size = size,
                defaultTint = defaultTint,
                fallbackIcon = fallbackIcon,
                isRepository = isRepository,
                useTwoToneFolder = useTwoToneFolder,
                modifier = modifier,
            )
        }
        is ProjectIcon.Icon -> {
            val glyph = remember(icon.value) { ProjectIconCatalog.glyphFor(icon.value) }
            val tint = icon.color?.let { colors.projectIconColor(it) } ?: iconDefaultTint
            KettuIconView(
                icon = glyph,
                modifier = modifier,
                size = size,
                tint = tint,
            )
        }
        is ProjectIcon.Emoji -> {
            val density = LocalDensity.current
            // Convert target dp box into unscaled sp so system font scaling never clips the glyph.
            val emojiFontSize = with(density) { (size * 0.80f).coerceAtLeast(10.dp).toSp() }
            Box(
                modifier = modifier.size(size),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = icon.value,
                    style = TextStyle(
                        fontSize = emojiFontSize,
                        lineHeight = emojiFontSize,
                        textAlign = TextAlign.Center,
                        platformStyle = PlatformTextStyle(includeFontPadding = false),
                    ),
                    maxLines = 1,
                    softWrap = false,
                )
            }
        }
        is ProjectIcon.Image -> {
            val dataUrl = icon.dataUrl
            if (dataUrl.isNullOrEmpty()) {
                ProjectIconFallback(
                    size = size,
                    defaultTint = defaultTint,
                    fallbackIcon = fallbackIcon,
                    isRepository = isRepository,
                    useTwoToneFolder = useTwoToneFolder,
                    modifier = modifier,
                )
            } else {
                val cachedEntry = remember(dataUrl) { ProjectIconImageRegistry.peek(dataUrl) }
                var decodedBitmap by remember(dataUrl) {
                    mutableStateOf((cachedEntry as? ProjectIconDecodeEntry.Ready)?.bitmap)
                }
                LaunchedEffect(dataUrl) {
                    if (cachedEntry == null) {
                        decodedBitmap = ProjectIconImageRegistry.load(dataUrl)
                    }
                }
                val bitmap = (cachedEntry as? ProjectIconDecodeEntry.Ready)?.bitmap ?: decodedBitmap
                if (bitmap != null) {
                    val cornerRadius = projectIconImageCornerRadius(imageSize)
                    Box(
                        modifier = modifier
                            .size(imageSize)
                            .clip(RoundedCornerShape(cornerRadius)),
                        contentAlignment = Alignment.Center,
                    ) {
                        Image(
                            bitmap = bitmap,
                            contentDescription = null,
                            contentScale = ContentScale.Fit,
                            filterQuality = FilterQuality.Medium,
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                } else {
                    ProjectIconFallback(
                        size = size,
                        defaultTint = defaultTint,
                        fallbackIcon = fallbackIcon,
                        isRepository = isRepository,
                        useTwoToneFolder = useTwoToneFolder,
                        modifier = modifier,
                    )
                }
            }
        }
    }
}

private enum class ProjectIconPickerTab { Icons, Emoji }

/**
 * Bottom sheet for customizing a project's sidebar icon:
 * - Two tabs: Icons (searchable 42-icon grid + theme-adapted 8-color + default swatch strip)
 *   and Emoji (custom single-emoji input + 48 curated emojis).
 * - Live header preview, one-tap reset to default folder, and Save action calling `projects.update`.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ProjectIconPickerSheet(
    project: Project,
    online: Boolean,
    onDismiss: () -> Unit,
    onSave: suspend (ProjectIcon?) -> Result<Project>,
    onSaved: (ProjectIcon?) -> Unit,
) {
    val colors = Palette.colors
    val haptic = LocalHapticFeedback.current
    val scope = rememberCoroutineScope()

    var draft by remember(project.path, project.icon) { mutableStateOf(project.icon) }
    var activeTab by remember(project.path) {
        mutableStateOf(
            if (project.icon is ProjectIcon.Emoji) ProjectIconPickerTab.Emoji else ProjectIconPickerTab.Icons,
        )
    }
    var selectedColor by remember(project.path, project.icon) {
        mutableStateOf((project.icon as? ProjectIcon.Icon)?.color)
    }
    var searchQuery by remember(project.path) { mutableStateOf("") }
    var customEmojiInput by remember(project.path) { mutableStateOf("") }
    var emojiError by remember(project.path) { mutableStateOf<String?>(null) }
    var saving by remember { mutableStateOf(false) }
    var saveError by remember { mutableStateOf<String?>(null) }

    val activeColor: ProjectIconColor? = (draft as? ProjectIcon.Icon)?.color ?: selectedColor
    val filteredIcons = remember(searchQuery) { ProjectIconCatalog.filterIcons(searchQuery) }
    val hasChanges = ProjectIconPickerLogic.hasChanges(project.icon, draft)

    fun commitCustomEmoji() {
        val parsed = ProjectIconPickerLogic.applyCustomEmoji(customEmojiInput)
        if (parsed == null) {
            emojiError = KettuStrings.t("Enter a single emoji.")
            return
        }
        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
        emojiError = null
        saveError = null
        customEmojiInput = ""
        draft = parsed
    }

    ModalBottomSheet(
        onDismissRequest = { if (!saving) onDismiss() },
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.card,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .imePadding()
                .padding(horizontal = 16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            // Header with live preview tile, title, and close action.
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(40.dp)
                        .clip(RoundedCornerShape(11.dp))
                        .background(colors.subtle)
                        .border(0.5.dp, colors.line, RoundedCornerShape(11.dp)),
                    contentAlignment = Alignment.Center,
                ) {
                    ProjectIconMark(
                        icon = draft,
                        size = 22.dp,
                        imageSize = 28.dp,
                        defaultTint = colors.folder,
                        iconDefaultTint = colors.iconInk,
                        isRepository = project.isRepository,
                    )
                }
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = KettuStrings.t("Customize icon"),
                        style = KettuType.navTitle,
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        text = project.name,
                        style = KettuType.facts,
                        color = colors.ink3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                Text(
                    text = KettuStrings.t("Cancel"),
                    style = KettuType.buttonSmall,
                    color = if (saving) colors.disabled else colors.ink2,
                    modifier = Modifier
                        .clip(RoundedCornerShape(8.dp))
                        .clickable(enabled = !saving, onClick = onDismiss)
                        .padding(horizontal = 8.dp, vertical = 6.dp),
                )
            }

            // Two-tab segmented control: Icons / Emoji.
            KettuSegmentedControl(
                options = listOf(
                    ProjectIconPickerTab.Icons to KettuStrings.t("Icons"),
                    ProjectIconPickerTab.Emoji to KettuStrings.t("Emoji"),
                ),
                selected = activeTab,
                onSelect = { tab ->
                    activeTab = tab
                    emojiError = null
                },
                modifier = Modifier.fillMaxWidth(),
            )

            if (activeTab == ProjectIconPickerTab.Icons) {
                // Search field for built-in icons.
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .background(colors.subtle)
                        .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
                        .padding(horizontal = 10.dp, vertical = 9.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Search, size = 15.dp, tint = colors.ink3)
                    Box(modifier = Modifier.weight(1f)) {
                        BasicTextField(
                            value = searchQuery,
                            onValueChange = { searchQuery = it },
                            enabled = !saving,
                            singleLine = true,
                            textStyle = KettuType.body.copy(fontSize = 14.5.sp, color = colors.ink),
                            cursorBrush = SolidColor(colors.control),
                            modifier = Modifier.fillMaxWidth(),
                            decorationBox = { inner ->
                                if (searchQuery.isEmpty()) {
                                    Text(
                                        text = KettuStrings.t("Search icons…"),
                                        style = KettuType.body.copy(fontSize = 14.5.sp),
                                        color = colors.faint,
                                    )
                                }
                                inner()
                            },
                        )
                    }
                    if (searchQuery.isNotEmpty()) {
                        val clearDesc = KettuStrings.t("Clear search")
                        Box(
                            modifier = Modifier
                                .size(22.dp)
                                .clip(CircleShape)
                                .clickable(enabled = !saving) { searchQuery = "" }
                                .semantics {
                                    role = Role.Button
                                    contentDescription = clearDesc
                                },
                            contentAlignment = Alignment.Center,
                        ) {
                            KettuIconView(icon = KettuIcon.Close, size = 13.dp, tint = colors.ink3)
                        }
                    }
                }

                // Preset color swatch row (default neutral ring + 8 theme-adapted preset colors).
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(
                        text = KettuStrings.t("Icon color"),
                        style = KettuType.tag,
                        color = colors.ink3,
                    )
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        ProjectIconCatalog.colorOptions.forEach { swatchColor ->
                            val isSelected = activeColor == swatchColor
                            val label = KettuStrings.t(ProjectIconCatalog.colorLabelKeyFor(swatchColor))
                            val fillColor = swatchColor?.let { colors.projectIconColor(it) }
                            Box(
                                modifier = Modifier
                                    .size(32.dp)
                                    .clip(CircleShape)
                                    .then(
                                        if (isSelected) {
                                            Modifier.border(2.dp, colors.ink, CircleShape)
                                        } else {
                                            Modifier
                                        },
                                    )
                                    .clickable(enabled = !saving) {
                                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                        selectedColor = swatchColor
                                        saveError = null
                                        draft = ProjectIconPickerLogic.pickColor(draft, swatchColor)
                                    }
                                    .semantics {
                                        role = Role.RadioButton
                                        selected = isSelected
                                        contentDescription = label
                                    },
                                contentAlignment = Alignment.Center,
                            ) {
                                if (fillColor != null) {
                                    Box(
                                        modifier = Modifier
                                            .size(22.dp)
                                            .clip(CircleShape)
                                            .background(fillColor),
                                    )
                                } else {
                                    Box(
                                        modifier = Modifier
                                            .size(22.dp)
                                            .clip(CircleShape)
                                            .border(2.dp, colors.lineStrong, CircleShape),
                                    )
                                }
                            }
                        }
                    }
                }

                // Scrollable 6-column built-in icon grid.
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(232.dp)
                        .clip(RoundedCornerShape(12.dp))
                        .background(colors.desk)
                        .border(0.5.dp, colors.lineSubtle, RoundedCornerShape(12.dp)),
                ) {
                    if (filteredIcons.isEmpty()) {
                        Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                            Text(
                                text = KettuStrings.t("No matching icons."),
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                        }
                    } else {
                        val iconTint = activeColor?.let { colors.projectIconColor(it) } ?: colors.iconInk
                        LazyVerticalGrid(
                            columns = GridCells.Fixed(6),
                            modifier = Modifier.fillMaxSize(),
                            contentPadding = PaddingValues(8.dp),
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                            verticalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            items(filteredIcons, key = { it.name.wireName }) { option ->
                                val isSelected = (draft as? ProjectIcon.Icon)?.value == option.name
                                val label = KettuStrings.t(option.labelKey)
                                Box(
                                    modifier = Modifier
                                        .height(44.dp)
                                        .clip(RoundedCornerShape(10.dp))
                                        .background(if (isSelected) colors.controlTint else Color.Transparent)
                                        .then(
                                            if (isSelected) {
                                                Modifier.border(
                                                    1.dp,
                                                    colors.control.copy(alpha = 0.45f),
                                                    RoundedCornerShape(10.dp),
                                                )
                                            } else {
                                                Modifier
                                            },
                                        )
                                        .clickable(enabled = !saving) {
                                            haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                            saveError = null
                                            draft = ProjectIconPickerLogic.pickBuiltInIcon(option.name, activeColor)
                                        }
                                        .semantics {
                                            role = Role.RadioButton
                                            selected = isSelected
                                            contentDescription = label
                                        },
                                    contentAlignment = Alignment.Center,
                                ) {
                                    KettuIconView(
                                        icon = option.glyph,
                                        size = 20.dp,
                                        tint = iconTint,
                                    )
                                }
                            }
                        }
                    }
                }
            } else {
                // Custom single-emoji input + Use action.
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .clip(RoundedCornerShape(10.dp))
                                .background(colors.subtle)
                                .border(
                                    0.5.dp,
                                    if (emojiError != null) colors.dangerStrong else colors.line,
                                    RoundedCornerShape(10.dp),
                                )
                                .padding(horizontal = 12.dp, vertical = 10.dp),
                        ) {
                            BasicTextField(
                                value = customEmojiInput,
                                onValueChange = {
                                    customEmojiInput = it
                                    emojiError = null
                                },
                                enabled = !saving,
                                singleLine = true,
                                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
                                keyboardActions = KeyboardActions(onDone = { commitCustomEmoji() }),
                                textStyle = KettuType.body.copy(fontSize = 15.sp, color = colors.ink),
                                cursorBrush = SolidColor(colors.control),
                                modifier = Modifier.fillMaxWidth(),
                                decorationBox = { inner ->
                                    if (customEmojiInput.isEmpty()) {
                                        Text(
                                            text = KettuStrings.t("Type or paste an emoji…"),
                                            style = KettuType.body.copy(fontSize = 14.5.sp),
                                            color = colors.faint,
                                        )
                                    }
                                    inner()
                                },
                            )
                        }
                        KettuButton(
                            text = KettuStrings.t("Use"),
                            style = KettuButtonStyle.Subtle,
                            compact = true,
                            enabled = !saving && customEmojiInput.trim().isNotEmpty(),
                            onClick = { commitCustomEmoji() },
                        )
                    }
                    if (!emojiError.isNullOrBlank()) {
                        SelectionContainer {
                            Text(
                                text = emojiError!!,
                                style = KettuType.tag,
                                color = colors.dangerStrong,
                            )
                        }
                    }
                }

                // Curated 48-emoji grid (6 columns).
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(264.dp)
                        .clip(RoundedCornerShape(12.dp))
                        .background(colors.desk)
                        .border(0.5.dp, colors.lineSubtle, RoundedCornerShape(12.dp)),
                ) {
                    LazyVerticalGrid(
                        columns = GridCells.Fixed(6),
                        modifier = Modifier.fillMaxSize(),
                        contentPadding = PaddingValues(8.dp),
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        items(ProjectIconCatalog.curatedEmojis, key = { it }) { emoji ->
                            val isSelected = (draft as? ProjectIcon.Emoji)?.value == emoji
                            Box(
                                modifier = Modifier
                                    .height(44.dp)
                                    .clip(RoundedCornerShape(10.dp))
                                    .background(if (isSelected) colors.controlTint else Color.Transparent)
                                    .then(
                                        if (isSelected) {
                                            Modifier.border(
                                                1.dp,
                                                colors.control.copy(alpha = 0.45f),
                                                RoundedCornerShape(10.dp),
                                            )
                                        } else {
                                            Modifier
                                        },
                                    )
                                    .clickable(enabled = !saving) {
                                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                        emojiError = null
                                        saveError = null
                                        draft = ProjectIcon.Emoji(emoji)
                                    }
                                    .semantics {
                                        role = Role.RadioButton
                                        selected = isSelected
                                        contentDescription = emoji
                                    },
                                contentAlignment = Alignment.Center,
                            ) {
                                ProjectIconMark(icon = ProjectIcon.Emoji(emoji), size = 24.dp)
                            }
                        }
                    }
                }
            }

            if (!online) {
                SelectionContainer {
                    Text(
                        text = KettuStrings.t("This computer is offline."),
                        style = KettuType.facts,
                        color = colors.warning,
                    )
                }
            }

            if (!saveError.isNullOrBlank()) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .background(colors.dangerTint)
                        .border(0.5.dp, colors.dangerBorder, RoundedCornerShape(10.dp))
                        .padding(horizontal = 12.dp, vertical = 9.dp),
                ) {
                    SelectionContainer {
                        Text(
                            text = saveError!!,
                            style = KettuType.facts,
                            color = colors.dangerStrong,
                        )
                    }
                }
            }

            // Footer action row: Reset to default + Save.
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                KettuButton(
                    text = KettuStrings.t("Reset to default"),
                    icon = KettuIcon.Undo,
                    style = KettuButtonStyle.Subtle,
                    enabled = !saving && draft != null,
                    modifier = Modifier.weight(1f),
                    onClick = {
                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        selectedColor = null
                        emojiError = null
                        saveError = null
                        customEmojiInput = ""
                        draft = null
                    },
                )
                KettuButton(
                    text = if (saving) KettuStrings.t("Saving…") else KettuStrings.t("Save"),
                    style = KettuButtonStyle.Primary,
                    enabled = online && !saving && hasChanges,
                    modifier = Modifier.weight(1f),
                    onClick = {
                        saving = true
                        saveError = null
                        val target = draft
                        scope.launch {
                            onSave(target)
                                .onSuccess {
                                    saving = false
                                    onSaved(target)
                                }
                                .onFailure { err ->
                                    saving = false
                                    saveError = err.message ?: KettuStrings.t("Could not update project icon")
                                }
                        }
                    },
                )
            }

            Spacer(Modifier.height(8.dp))
        }
    }
}
