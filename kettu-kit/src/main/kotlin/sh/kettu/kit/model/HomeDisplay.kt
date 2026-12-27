package sh.kettu.kit.model

import java.text.Collator
import java.util.Locale

/**
 * 首页项目区域的展示布局偏好（多台电脑且范围为「全部」时生效）。
 */
enum class HomeProjectLayout(val rawValue: String) {
    /** 先按电脑分组、再列各自项目（对齐桌面端侧边栏，默认）。 */
    COMPUTER("computer"),

    /** 所有电脑的项目平铺展示，每行附带电脑标识。 */
    FLAT("flat");

    companion object {
        /** 从持久化原始值解析布局偏好，未知或空值回退为按电脑分组。 */
        fun fromRawValue(raw: String?): HomeProjectLayout =
            entries.firstOrNull { it.rawValue == raw } ?: COMPUTER
    }
}

/**
 * 首页项目区的浏览样式偏好（两层项目列表 ↔ 桌面同款展开树），与 [HomeProjectLayout] 正交。
 */
enum class HomeProjectStyle(val rawValue: String) {
    /** 两层项目列表（默认）：单项目两行摘要，点击进入项目详情页。 */
    DRILLDOWN("drilldown"),

    /** 桌面同款展开树：点击项目行就地展开子会话，一步直达会话。 */
    TREE("tree");

    companion object {
        /** 从持久化原始值解析浏览样式，未知或空值回退为两层项目列表。 */
        fun fromRawValue(raw: String?): HomeProjectStyle =
            entries.firstOrNull { it.rawValue == raw } ?: DRILLDOWN
    }
}

/**
 * 首页项目区域的排序方式偏好。
 */
enum class HomeProjectSort(val rawValue: String) {
    /** 自定义拖拽顺序（按电脑分组时同步桌面端 project.order；平铺时存本机跨机顺序，默认）。 */
    CUSTOM("custom"),

    /** 按最近活跃时间倒序。 */
    RECENT("recent"),

    /** 按名称本地化自然顺序升序。 */
    NAME("name");

    companion object {
        /** 从持久化原始值解析排序偏好，未知或空值回退为自定义顺序。 */
        fun fromRawValue(raw: String?): HomeProjectSort =
            entries.firstOrNull { it.rawValue == raw } ?: CUSTOM
    }
}

/**
 * 首页展示偏好在本地持久化中的键名，与 iOS / HarmonyOS 三端保持严格一致。
 */
object HomeDisplayStorageKeys {
    const val HOST_ORDER = "homeHostOrder"
    const val PROJECT_LAYOUT = "homeProjectLayout"
    const val PROJECT_STYLE = "homeProjectStyle"
    const val PROJECT_SORT = "homeProjectSort"
    const val SHOW_EMPTY_PROJECTS = "homeShowEmptyProjects"
    const val SHOW_BOTS = "homeShowBots"
    const val FLAT_PROJECT_ORDER = "homeFlatProjectOrder"
}

/**
 * 解析首页展示配置菜单中 `Show Bots` 开关的当前生效态（方案 A1，三端严格对齐）：
 * - 若用户曾显式切换（[preference] 非空），始终遵循用户选择；
 * - 若未手动设置（[preference] 为 `null`），当前视野下有 Bot 时默认开启，0 个 Bot 时默认关闭。
 */
fun resolveHomeShowBots(preference: Boolean?, hasBots: Boolean): Boolean =
    preference ?: hasBots

/**
 * 判定首页是否实际渲染顶部 Bots 区块：
 * 在 [resolveHomeShowBots] 为 `true` 且当前至少存在一个 Bot 或一台在线主机可新建时渲染，否则彻底 0 占位隐藏。
 */
fun shouldShowHomeBotsSection(
    preference: Boolean?,
    hasBots: Boolean,
    hasOnlineHost: Boolean,
): Boolean = resolveHomeShowBots(preference = preference, hasBots = hasBots) && (hasBots || hasOnlineHost)

/** 展开树每个项目默认展示的根会话/任务条数上限（与桌面端侧边栏 `ROWS_SHOWN = 5` 一致）。 */
const val HOME_TREE_ROWS_SHOWN: Int = 5

/** Stable fold key in `homeFolds` for Home's collapsible Pinned section. */
const val HOME_PINNED_FOLD_KEY: String = "section:pinned"

/** Stable fold key in `homeFolds` for Home's collapsible Bots strip section. */
const val HOME_BOTS_FOLD_KEY: String = "section:bots"

/**
 * 生成首页展开树单个项目在 `homeFolds` 中的持久化键名，避免与主机分组键 `host:<hostId>` 冲突。
 * 无项目（[projectPath] 为 `null`）统一使用 `:none` 占位，与 iOS / HarmonyOS 三端保持一致。
 */
fun homeProjectFoldKey(hostId: String, projectPath: String?): String =
    "project:$hostId/${projectPath ?: ":none"}"

/**
 * 首页展开树项目默认展开判定用的轻量元数据描述符。
 *
 * @property id 项目在折叠映射中的稳定键（通常为 [homeProjectFoldKey]）。
 * @property isEmpty 该项目是否尚无任何根会话/任务。
 * @property hasActiveAttention 该项目是否存在等待审批（waiting）或正在运行（running）的会话/任务。
 */
data class HomeTreeProjectMeta(
    val id: String,
    val isEmpty: Boolean,
    val hasActiveAttention: Boolean,
)

/**
 * 批量解析首页展开树各可见项目的最终展开状态映射。
 *
 * 规则（与三端规格严格对齐）：
 * 1. 空项目恒为 `false`（不可展开，点击直接进入项目页）；
 * 2. 若 [savedFolds] 存在该项目的显式值，以显式值为准；
 * 3. 否则进入默认展开判定：
 *    - 若任意非空项目存在活跃状态（[HomeTreeProjectMeta.hasActiveAttention] 为 `true`），
 *      则仅默认展开这些活跃项目；
 *    - 若全局均无活跃状态，则默认展开前 [defaultOpenLimit]（默认 2）个非空项目，其余折叠。
 */
fun resolveHomeTreeExpanded(
    projects: List<HomeTreeProjectMeta>,
    savedFolds: Map<String, Boolean>,
    defaultOpenLimit: Int = 2,
): Map<String, Boolean> {
    if (projects.isEmpty()) return emptyMap()
    val anyActive = projects.any { !it.isEmpty && it.hasActiveAttention }
    val defaultTopIds = if (anyActive) {
        emptySet()
    } else {
        projects.asSequence()
            .filterNot { it.isEmpty }
            .take(defaultOpenLimit.coerceAtLeast(0))
            .map { it.id }
            .toHashSet()
    }
    val result = LinkedHashMap<String, Boolean>(projects.size * 2)
    for (project in projects) {
        result[project.id] = if (project.isEmpty) {
            false
        } else {
            savedFolds[project.id] ?: if (anyActive) {
                project.hasActiveAttention
            } else {
                project.id in defaultTopIds
            }
        }
    }
    return result
}

/**
 * 展开树子会话截断保活纯函数（复用桌面端 `ROWS_SHOWN = 5` 规则）。
 *
 * - 若总数不超过 [maxShown]，原样返回全部；
 * - 否则保留索引 `< maxShown` 的项，以及排在后面但 [keepInSight] 为 `true`（waiting 或 running）的项，
 *   整体保持原顺序不变。
 */
fun <T> limitHomeTreeRows(
    items: List<T>,
    maxShown: Int = HOME_TREE_ROWS_SHOWN,
    keepInSight: (T) -> Boolean,
): List<T> {
    val limit = maxShown.coerceAtLeast(0)
    if (items.size <= limit) return items
    return items.filterIndexed { index, item ->
        index < limit || keepInSight(item)
    }
}

/**
 * 通用的本机顺序编排工具，供主机顺序与平铺跨机项目顺序复用。
 *
 * - 已保存的 ID 按既定顺序排在前面，未记录过的新项保持原有相对顺序接在末尾；
 * - 移动操作只改写当前可见项所占槽位，其他账号或当前被过滤隐藏的项维持原位不丢失。
 */
object HomeSequenceOrder {
    /**
     * 按 [savedOrder] 对 [items] 进行稳定重排。
     */
    fun <T> ordered(
        items: List<T>,
        savedOrder: List<String>,
        id: (T) -> String,
    ): List<T> {
        if (savedOrder.isEmpty() || items.size <= 1) return items
        val rank = HashMap<String, Int>(savedOrder.size * 2)
        savedOrder.forEachIndexed { index, key ->
            rank.putIfAbsent(key, index)
        }
        return items.withIndex()
            .sortedWith { lhs, rhs ->
                val lr = rank[id(lhs.value)]
                val rr = rank[id(rhs.value)]
                when {
                    lr != null && rr != null -> if (lr != rr) lr.compareTo(rr) else lhs.index.compareTo(rhs.index)
                    lr != null -> -1
                    rr != null -> 1
                    else -> lhs.index.compareTo(rhs.index)
                }
            }
            .map { it.value }
    }

    /**
     * 将 [shownIds] 中位于 [fromIndex] 的元素移动到目标索引 [toIndex]（0..lastIndex），
     * 返回回填至 [savedOrder] 后的全量序列，保留隐藏或其他账号项原槽位。
     */
    fun move(
        fromIndex: Int,
        toIndex: Int,
        shownIds: List<String>,
        savedOrder: List<String>,
    ): List<String> {
        if (shownIds.isEmpty()) return savedOrder
        if (fromIndex !in shownIds.indices || toIndex !in shownIds.indices || fromIndex == toIndex) {
            return savedOrder
        }
        val reordered = shownIds.toMutableList()
        val moving = reordered.removeAt(fromIndex)
        reordered.add(toIndex, moving)
        return merge(shownReordered = reordered, savedOrder = savedOrder)
    }

    /**
     * 执行与 SwiftUI `onMove(fromOffsets:toOffset:)` 同构的批量偏移重排，
     * [toOffset] 为插入前目标偏移（0..shownIds.size），返回更新后的全量保存序列。
     */
    fun move(
        fromOffsets: Collection<Int>,
        toOffset: Int,
        shownIds: List<String>,
        savedOrder: List<String>,
    ): List<String> {
        if (shownIds.isEmpty()) return savedOrder
        val validSource = fromOffsets
            .filter { it in shownIds.indices }
            .distinct()
            .sorted()
        if (validSource.isEmpty()) return savedOrder
        val reordered = shownIds.toMutableList()
        val clampedDestination = toOffset.coerceIn(0, reordered.size)
        val moving = validSource.map { reordered[it] }
        val removedBeforeDestination = validSource.count { it < clampedDestination }
        for (index in validSource.asReversed()) {
            reordered.removeAt(index)
        }
        val insertAt = (clampedDestination - removedBeforeDestination).coerceIn(0, reordered.size)
        reordered.addAll(insertAt, moving)
        return merge(shownReordered = reordered, savedOrder = savedOrder)
    }

    /**
     * 将当前可见顺序作为自定义顺序种子写入全量序列（例如从最近活跃或按名称切入平铺拖拽时避免视觉跳变）。
     */
    fun seed(shownIds: List<String>, savedOrder: List<String>): List<String> =
        merge(shownReordered = shownIds, savedOrder = savedOrder)

    /**
     * 从保存序列中移除不再需要的 ID（如删除主机时清理）。
     */
    fun removing(removedId: String, from: List<String>): List<String> =
        from.filter { it != removedId }

    /**
     * 从保存序列中移除以指定前缀开头的全部 ID（如删除主机时清理其平铺项目序列）。
     */
    fun removingPrefix(prefix: String, from: List<String>): List<String> =
        from.filterNot { it.startsWith(prefix) }

    /**
     * 将重排后的可见 ID 列表回填进原有全量序列的对应槽位，保留隐藏项原本的相对位置。
     */
    private fun merge(shownReordered: List<String>, savedOrder: List<String>): List<String> {
        val all = ArrayList<String>(savedOrder.size + shownReordered.size)
        val seen = HashSet<String>((savedOrder.size + shownReordered.size) * 2)
        for (id in savedOrder) {
            if (seen.add(id)) all.add(id)
        }
        for (id in shownReordered) {
            if (seen.add(id)) all.add(id)
        }
        val shownSet = shownReordered.toHashSet()
        val iterator = shownReordered.iterator()
        for (index in all.indices) {
            if (all[index] in shownSet && iterator.hasNext()) {
                all[index] = iterator.next()
            }
        }
        return all
    }
}

/**
 * Lightweight metadata descriptor for Home project sorting, decoupling UI from sort logic.
 */
data class HomeSortableProject(
    val id: String,
    val isNoProject: Boolean,
    val name: String,
    val updatedAt: Double,
    val isPinned: Boolean = false,
)

/**
 * 首页项目与主机排序算法集合。
 */
object HomeProjectSorter {
    /**
     * Sorts a project collection (within a computer group or in the flat list):
     * - In [HomeProjectSort.CUSTOM], keeps `No project` first when [keepNoProjectFirstInCustom]
     *   is true, then pinned projects among pinned, then unpinned projects among unpinned.
     * - In [HomeProjectSort.RECENT] / [HomeProjectSort.NAME], keeps `No project` first and
     *   pinned projects before unpinned projects before applying activity/name comparison.
     */
    fun <T> sortProjects(
        items: List<T>,
        sort: HomeProjectSort,
        keepNoProjectFirstInCustom: Boolean,
        locale: Locale = Locale.getDefault(),
        descriptor: (T) -> HomeSortableProject,
    ): List<T> {
        if (items.size <= 1) return items
        val indexed = items.mapIndexed { index, element ->
            Triple(index, element, descriptor(element))
        }
        return when (sort) {
            HomeProjectSort.CUSTOM -> {
                indexed.sortedWith { lhs, rhs ->
                    if (keepNoProjectFirstInCustom) {
                        val ln = lhs.third.isNoProject
                        val rn = rhs.third.isNoProject
                        if (ln != rn) return@sortedWith if (ln) -1 else 1
                    }
                    val lp = lhs.third.isPinned
                    val rp = rhs.third.isPinned
                    if (lp != rp) {
                        if (lp) -1 else 1
                    } else {
                        lhs.first.compareTo(rhs.first)
                    }
                }.map { it.second }
            }

            HomeProjectSort.RECENT -> {
                indexed.sortedWith { lhs, rhs ->
                    val ln = lhs.third.isNoProject
                    val rn = rhs.third.isNoProject
                    if (ln != rn) return@sortedWith if (ln) -1 else 1
                    val lp = lhs.third.isPinned
                    val rp = rhs.third.isPinned
                    if (lp != rp) return@sortedWith if (lp) -1 else 1
                    val la = lhs.third.updatedAt
                    val ra = rhs.third.updatedAt
                    if (la != ra) {
                        ra.compareTo(la)
                    } else {
                        lhs.first.compareTo(rhs.first)
                    }
                }.map { it.second }
            }

            HomeProjectSort.NAME -> {
                val collator = createNaturalCollator(locale)
                indexed.sortedWith { lhs, rhs ->
                    val ln = lhs.third.isNoProject
                    val rn = rhs.third.isNoProject
                    if (ln != rn) return@sortedWith if (ln) -1 else 1
                    val lp = lhs.third.isPinned
                    val rp = rhs.third.isPinned
                    if (lp != rp) return@sortedWith if (lp) -1 else 1
                    val cmp = naturalCompare(lhs.third.name, rhs.third.name, collator)
                    if (cmp != 0) cmp else lhs.first.compareTo(rhs.first)
                }.map { it.second }
            }
        }
    }

    /**
     * 按指定排序策略重排主机分组顺序。
     *
     * - [HomeProjectSort.CUSTOM] 保持本机自定义主机顺序；
     * - [HomeProjectSort.RECENT] 按主机下最近活跃时间降序；
     * - [HomeProjectSort.NAME] 按主机名本地化自然顺序升序。
     */
    fun <T> sortHosts(
        hosts: List<T>,
        sort: HomeProjectSort,
        name: (T) -> String,
        latestActivity: (T) -> Double,
        locale: Locale = Locale.getDefault(),
    ): List<T> {
        if (hosts.size <= 1) return hosts
        val indexed = hosts.withIndex().toList()
        return when (sort) {
            HomeProjectSort.CUSTOM -> hosts
            HomeProjectSort.RECENT -> {
                indexed.sortedWith { lhs, rhs ->
                    val la = latestActivity(lhs.value)
                    val ra = latestActivity(rhs.value)
                    if (la != ra) ra.compareTo(la) else lhs.index.compareTo(rhs.index)
                }.map { it.value }
            }

            HomeProjectSort.NAME -> {
                val collator = createNaturalCollator(locale)
                indexed.sortedWith { lhs, rhs ->
                    val cmp = naturalCompare(name(lhs.value), name(rhs.value), collator)
                    if (cmp != 0) cmp else lhs.index.compareTo(rhs.index)
                }.map { it.value }
            }
        }
    }

    /** 创建忽略大小写的本地化文本比较器，对齐 Apple `localizedStandardCompare` 排序习惯。 */
    private fun createNaturalCollator(locale: Locale): Collator =
        Collator.getInstance(locale).apply {
            strength = Collator.SECONDARY
            decomposition = Collator.CANONICAL_DECOMPOSITION
        }

    /**
     * 本地化自然排序比较：数字片段按数值大小比较（如 `item2` < `item10`），
     * 非数字片段按本地化规则忽略大小写比较。
     */
    internal fun naturalCompare(a: String, b: String, collator: Collator = createNaturalCollator(Locale.getDefault())): Int {
        var ia = 0
        var ib = 0
        val na = a.length
        val nb = b.length
        while (ia < na && ib < nb) {
            val ca = a[ia]
            val cb = b[ib]
            if (ca.isAsciiDigit() && cb.isAsciiDigit()) {
                val startA = ia
                while (ia < na && a[ia].isAsciiDigit()) ia++
                val startB = ib
                while (ib < nb && b[ib].isAsciiDigit()) ib++
                val cmp = compareDigitSlices(a, startA, ia, b, startB, ib)
                if (cmp != 0) return cmp
            } else {
                val startA = ia
                while (ia < na && !a[ia].isAsciiDigit()) ia++
                val startB = ib
                while (ib < nb && !b[ib].isAsciiDigit()) ib++
                val cmp = collator.compare(a.substring(startA, ia), b.substring(startB, ib))
                if (cmp != 0) return cmp
            }
        }
        return when {
            ia < na -> 1
            ib < nb -> -1
            else -> a.compareTo(b)
        }
    }

    /** 比较两个纯 ASCII 数字子串的数值大小，避免超长数字溢出 Long。 */
    private fun compareDigitSlices(
        a: String,
        startA: Int,
        endA: Int,
        b: String,
        startB: Int,
        endB: Int,
    ): Int {
        var pa = startA
        while (pa < endA && a[pa] == '0') pa++
        var pb = startB
        while (pb < endB && b[pb] == '0') pb++
        val lenA = endA - pa
        val lenB = endB - pb
        if (lenA != lenB) return lenA.compareTo(lenB)
        for (offset in 0 until lenA) {
            val da = a[pa + offset]
            val db = b[pb + offset]
            if (da != db) return da.compareTo(db)
        }
        // 数值相等时，总长度较短（前导零更少）的排在前
        return (endA - startA).compareTo(endB - startB)
    }

    private fun Char.isAsciiDigit(): Boolean = this in '0'..'9'
}
