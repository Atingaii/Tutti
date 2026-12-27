package sh.kettu.kit.model

/** Classification of where a single Home item is placed after resolving its pin state. */
enum class ResolvedPinPlace {
    NONE,
    IN_PROJECT,
    ON_COMPUTER,
    GLOBAL,
}

/** Input descriptor for a Bot participating in Home pin placement. */
data class HomePinBotInput<B>(
    val hostId: String,
    val botId: String,
    val hostPin: BotPin?,
    val localPhonePinned: Boolean,
    val payload: B,
) {
    val place: ResolvedPinPlace
        get() = when {
            hostPin != null && hostPin.isGlobal -> ResolvedPinPlace.GLOBAL
            hostPin != null || localPhonePinned -> ResolvedPinPlace.ON_COMPUTER
            else -> ResolvedPinPlace.NONE
        }

    /** Sort timestamp inside Pinned/computer-pinned (phone-only pins trail host-timestamped pins). */
    val sortPinnedAt: Double
        get() = hostPin?.pinnedAt ?: Double.MAX_VALUE
}

/** Input descriptor for a Project (or No project when [isNoProject] is true) in Home pin placement. */
data class HomePinProjectInput<P>(
    val hostId: String,
    /** Project path, or `":none"` for No project. */
    val projectKey: String,
    val isNoProject: Boolean,
    val pinnedAt: Double?,
    val pinScope: PinScope?,
    val payload: P,
) {
    val place: ResolvedPinPlace
        get() = when {
            pinnedAt == null -> ResolvedPinPlace.NONE
            pinScope == PinScope.SIDEBAR -> ResolvedPinPlace.GLOBAL
            else -> ResolvedPinPlace.ON_COMPUTER
        }

    val sortPinnedAt: Double
        get() = pinnedAt ?: Double.MAX_VALUE
}

/** Input descriptor for a top-level session or workflow task in Home pin placement. */
data class HomePinNodeInput<N>(
    val hostId: String,
    val itemId: String,
    val isTask: Boolean,
    val pinnedAt: Double?,
    val pinScope: PinScope?,
    val payload: N,
) {
    val stableKey: String get() = "$hostId/${if (isTask) "task" else "session"}/$itemId"

    val place: ResolvedPinPlace
        get() = when {
            pinnedAt == null -> ResolvedPinPlace.NONE
            pinScope == PinScope.SIDEBAR -> ResolvedPinPlace.GLOBAL
            pinScope == PinScope.PROJECT -> ResolvedPinPlace.IN_PROJECT
            else -> ResolvedPinPlace.ON_COMPUTER
        }

    val sortPinnedAt: Double
        get() = pinnedAt ?: Double.MAX_VALUE
}

/** Contents of the top cross-computer **Pinned** section on Home. */
data class HomePinnedSection<B, P, N>(
    val bots: List<B> = emptyList(),
    val projects: List<P> = emptyList(),
    val nodes: List<N> = emptyList(),
) {
    val totalCount: Int get() = bots.size + projects.size + nodes.size
    val isEmpty: Boolean get() = totalCount == 0
}

/** Items pinned on a specific computer (shown directly under that computer in By-computer mode). */
data class HostComputerPinnedSection<B, P, N>(
    val bots: List<B> = emptyList(),
    val projects: List<P> = emptyList(),
    val nodes: List<N> = emptyList(),
) {
    val isEmpty: Boolean get() = bots.isEmpty() && projects.isEmpty() && nodes.isEmpty()
}

/**
 * Full placement result for Home's Pinned section, per-computer computer-pinned sections,
 * and deduplicated remaining items.
 */
data class HomePinPlacementResult<B, P, N>(
    /** Top **Pinned** section (empty when nothing belongs there). */
    val pinned: HomePinnedSection<B, P, N>,
    /** Computer-pinned items per host (populated only when listed by computer with several hosts). */
    val computerPinnedByHost: Map<String, HostComputerPinnedSection<B, P, N>>,
    /** Bots not placed in Pinned or computer-pinned (for Home's Bots strip). */
    val remainingBots: List<B>,
    /** Projects/NoProject not placed in Pinned or computer-pinned, grouped by hostId. */
    val remainingProjectsByHost: Map<String, List<P>>,
    /**
     * Stable keys (`"$hostId/${if (isTask) "task" else "session"}/$itemId"`) of sessions/tasks
     * lifted out of their projects into Pinned or computer-pinned so they are never shown twice.
     */
    val liftedNodeKeys: Set<String>,
)

/**
 * Splits Bots, projects (including No project), and top-level sessions/tasks across:
 * 1. Top **Pinned** section (Bots -> projects -> sessions and tasks, each by `pinnedAt` asc, then id;
 *    when [byComputerMulti] is false, computer-pinned items follow global ones inside each category).
 * 2. Per-computer pinned area when [byComputerMulti] is true (Bots -> projects -> sessions and tasks).
 * 3. Remaining unpinned Bots and projects (plus `liftedNodeKeys` for project session deduplication).
 *
 * Nothing placed in Pinned appears anywhere else in the result.
 */
fun <B, P, N> computeHomePinPlacement(
    byComputerMulti: Boolean,
    bots: List<HomePinBotInput<B>>,
    projects: List<HomePinProjectInput<P>>,
    nodes: List<HomePinNodeInput<N>>,
    pinnedProjectOrderByHost: Map<String, List<String>> = emptyMap(),
): HomePinPlacementResult<B, P, N> {
    val botComparator = compareBy<HomePinBotInput<B>> { it.sortPinnedAt }
        .thenBy { it.botId }
        .thenBy { it.hostId }

    val projectComparator = compareBy<HomePinProjectInput<P>> { it.sortPinnedAt }
        .thenBy { it.projectKey }
        .thenBy { it.hostId }

    val nodeComparator = compareBy<HomePinNodeInput<N>> { it.sortPinnedAt }
        .thenBy { it.itemId }
        .thenBy { it.hostId }

    // 1. Bots
    val globalBots = bots.filter { it.place == ResolvedPinPlace.GLOBAL }.sortedWith(botComparator)
    val computerBots = bots.filter { it.place == ResolvedPinPlace.ON_COMPUTER }
    val unpinnedBots = bots.filter { it.place == ResolvedPinPlace.NONE }

    val pinnedSectionBots = if (byComputerMulti) {
        globalBots.map { it.payload }
    } else {
        (globalBots + computerBots.sortedWith(botComparator)).map { it.payload }
    }

    // 2. Projects & No project
    val globalProjects = projects.filter { it.place == ResolvedPinPlace.GLOBAL }.sortedWith(projectComparator)
    val computerProjects = projects.filter { it.place == ResolvedPinPlace.ON_COMPUTER }
    val unpinnedProjects = projects.filter { it.place == ResolvedPinPlace.NONE }

    val pinnedSectionProjects = if (byComputerMulti) {
        globalProjects.map { it.payload }
    } else {
        (globalProjects + computerProjects.sortedWith(projectComparator)).map { it.payload }
    }

    // 3. Top-level sessions & tasks
    val globalNodes = nodes.filter { it.place == ResolvedPinPlace.GLOBAL }.sortedWith(nodeComparator)
    val computerNodes = nodes.filter { it.place == ResolvedPinPlace.ON_COMPUTER }

    val pinnedSectionNodes = if (byComputerMulti) {
        globalNodes.map { it.payload }
    } else {
        (globalNodes + computerNodes.sortedWith(nodeComparator)).map { it.payload }
    }

    // Any session/task shown in Pinned or computer-pinned is lifted out of its project on Home.
    val liftedNodeKeys = HashSet<String>(globalNodes.size + computerNodes.size).apply {
        for (n in globalNodes) add(n.stableKey)
        for (n in computerNodes) add(n.stableKey)
    }

    // Per-computer computer-pinned buckets (only when listed by computer with several computers shown)
    val computerPinnedByHost = LinkedHashMap<String, HostComputerPinnedSection<B, P, N>>()
    if (byComputerMulti) {
        val hostIds = LinkedHashSet<String>().apply {
            computerBots.forEach { add(it.hostId) }
            computerProjects.forEach { add(it.hostId) }
            computerNodes.forEach { add(it.hostId) }
        }
        for (hostId in hostIds) {
            val hBots = computerBots
                .filter { it.hostId == hostId }
                .sortedWith(botComparator)
                .map { it.payload }

            val customOrder = pinnedProjectOrderByHost[hostId].orEmpty()
            val rank = HashMap<String, Int>(customOrder.size * 2)
            customOrder.forEachIndexed { idx, p -> rank.putIfAbsent(p, idx) }
            val hProjects = computerProjects
                .filter { it.hostId == hostId }
                .sortedWith { a, b ->
                    val ra = if (a.isNoProject) null else rank[a.projectKey]
                    val rb = if (b.isNoProject) null else rank[b.projectKey]
                    when {
                        ra != null && rb != null -> if (ra != rb) ra.compareTo(rb) else a.projectKey.compareTo(b.projectKey)
                        ra != null -> -1
                        rb != null -> 1
                        else -> projectComparator.compare(a, b)
                    }
                }
                .map { it.payload }

            val hNodes = computerNodes
                .filter { it.hostId == hostId }
                .sortedWith(nodeComparator)
                .map { it.payload }

            computerPinnedByHost[hostId] = HostComputerPinnedSection(
                bots = hBots,
                projects = hProjects,
                nodes = hNodes,
            )
        }
    }

    val remainingProjectsByHost = LinkedHashMap<String, MutableList<P>>()
    for (p in unpinnedProjects) {
        remainingProjectsByHost.getOrPut(p.hostId) { mutableListOf() }.add(p.payload)
    }

    return HomePinPlacementResult(
        pinned = HomePinnedSection(
            bots = pinnedSectionBots,
            projects = pinnedSectionProjects,
            nodes = pinnedSectionNodes,
        ),
        computerPinnedByHost = computerPinnedByHost,
        remainingBots = unpinnedBots.map { it.payload },
        remainingProjectsByHost = remainingProjectsByHost,
        liftedNodeKeys = liftedNodeKeys,
    )
}
