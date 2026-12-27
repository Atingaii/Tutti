package sh.kettu.kit.model

import java.util.Locale

/** What a sub-agent runs on, by the ids its agent reported; null where it reported none. */
data class SubagentRan(val model: String? = null, val effort: String? = null)

/** What a sub-agent runs on, by the names of its parent's menus. There is no effort without a model. */
data class SubagentNames(
    val model: String? = null,
    val effort: String? = null,
    /** Where the model comes from; null for one of the agent's own account. */
    val origin: ModelOrigin? = null,
) {
    /** All of it in one line of plain text; null without a model. */
    val text: String? get() = model?.let { listOfNotNull(modelWords(origin?.text, it), effort).joinToString(" ") }
}

/** Pi names a sub-agent's effort behind its model, as in `provider/model (medium)`. */
private val MODEL_WITH_EFFORT = Regex("^(\\S+) \\((off|minimal|low|medium|high|xhigh|max)\\)$")
private val CONTEXT_SUFFIX = Regex("\\[[^\\]]*\\]$")
private val DATE_SUFFIX = Regex("-\\d{8}$")
private val THINKING_HEADING = Regex("^thinking\\s*:\\s*", RegexOption.IGNORE_CASE)

/** The model and effort a sub-agent's agent reported for it, or the Swarm it is a member of. */
val SubagentInfo?.ran: SubagentRan
    get() {
        val model = (this?.swarmMember?.model?.ifBlank { null } ?: this?.model)?.trim()?.ifEmpty { null }
        val effort = this?.effort?.trim()?.ifEmpty { null }
        val named = if (model != null && effort == null) MODEL_WITH_EFFORT.matchEntire(model) else null
        return if (named != null) SubagentRan(named.groupValues[1], named.groupValues[2]) else SubagentRan(model, effort)
    }

/** One model under its several ids: without a context size or a date at the end. */
private fun canonicalModel(id: String): String =
    id.trim().replace(CONTEXT_SUFFIX, "").replace(DATE_SUFFIX, "").lowercase(Locale.ROOT)

/**
 * Names [ran] as the menus in [parentConfig] do. A model that is on no menu keeps its id, and
 * nothing of the parent's own model or effort is ever filled in.
 *
 * It comes from the model provider the parent is on, [providerId] of the [providers] its agent has in the
 * menu, when that lists the model, and else from the agent's own models under its [account].
 */
fun subagentNames(
    parentConfig: List<ConfigOption>,
    ran: SubagentRan,
    providerId: String? = null,
    providers: List<HostModelProvider> = emptyList(),
    account: AgentAccount? = null,
): SubagentNames {
    val id = ran.model ?: return SubagentNames()
    val models = parentConfig.firstOrNull { it.category == ConfigOption.Category.MODEL }?.choices.orEmpty()
    val levels = parentConfig.firstOrNull { it.category == ConfigOption.Category.THOUGHT_LEVEL }?.choices.orEmpty()
    val provider = providers.firstOrNull { it.id == providerId }

    fun listed(id: String): SubagentNames? {
        val key = canonicalModel(id)
        val choice = models.firstOrNull { it.modelId != null && canonicalModel(it.modelId) == key }
            ?: models.firstOrNull { canonicalModel(it.value) == key }
        val served = listOfNotNull(choice?.value, choice?.modelId, id)
            .firstNotNullOfOrNull { one -> provider?.models?.firstOrNull { it.id == one } }
        if (provider != null && served != null) {
            val name = AgentProviderRouting.displayModelName(served.id, served.name)
            return SubagentNames(name, origin = providers.originOf(provider.id, served.id))
        }
        if (choice == null) return null
        val shown = choice.shownAs?.let { alias -> models.firstOrNull { it.value == alias } } ?: choice
        val name = shown.modelName.full.ifBlank { null } ?: choice.modelName.full.ifBlank { null } ?: id
        return SubagentNames(name, origin = OwnModels(models, account, fallback = "").before(shown))
    }

    fun effortName(level: String): String {
        val listed = levels.firstOrNull { it.value == level }?.name.orEmpty()
        val bare = listed.replace(THINKING_HEADING, "")
        if (bare.isNotBlank() && bare == listed) return bare
        return bare.ifBlank { level }.replaceFirstChar { it.uppercase(Locale.ROOT) }
    }

    listed(id)?.let { return it.copy(effort = ran.effort?.let(::effortName)) }
    // The id of a Swarm worker can end with its effort, as in `gemini-4-neon-xhigh`.
    for (level in levels) {
        val end = "-${level.value}"
        if (id.length <= end.length || !id.endsWith(end, ignoreCase = true)) continue
        listed(id.dropLast(end.length))?.let { return it.copy(effort = effortName(ran.effort ?: level.value)) }
    }
    return SubagentNames(id, ran.effort?.let(::effortName))
}

/** At work, about to be, or waiting for an answer. */
val SessionSummary.subagentRunning: Boolean
    get() = status.isRunning || status == SessionStatus.STARTING

/** The sub-agents of every session in one list of summaries, those that sub-agents started included. */
class SubagentIndex(sessions: List<SessionSummary>) {
    private val byId = sessions.associateBy { it.id }
    private val children = sessions
        .filter { it.origin == SessionOrigin.SUBAGENT && it.parentId != null && it.archivedAt == null }
        .groupBy { it.parentId }

    /** Every sub-agent under [sessionId] that is not archived, each before those it started. */
    fun of(sessionId: String): List<SessionSummary> {
        if (sessionId !in children) return emptyList()
        val out = LinkedHashMap<String, SessionSummary>()
        fun add(parent: String) {
            for (child in children[parent].orEmpty()) {
                if (child.id == sessionId || child.id in out) continue
                out[child.id] = child
                add(child.id)
            }
        }
        add(sessionId)
        return out.values.toList()
    }

    /** How many run under [sessionId] now: those listed, or more when its agent reports more. */
    fun runningCount(sessionId: String): Int =
        maxOf(of(sessionId).count { it.subagentRunning }, byId[sessionId]?.stillRunning?.subagents ?: 0)
}

/** What a read of a sub-agent's thread tells about its work. */
data class SubagentProgress(
    /** Its tool calls; null while the start of its thread is not read. */
    val tools: Int? = null,
    /** How long its latest finished run took. */
    val durationMs: Double? = null,
    val stopReason: StopReason? = null,
)

/** Reads [SubagentProgress] from entries, [complete] when they reach back to the thread's start. */
fun subagentProgress(entries: List<ThreadEntry>, complete: Boolean): SubagentProgress {
    val end = entries.filterIsInstance<ThreadEntry.TurnEnd>().lastOrNull()?.entry
    return SubagentProgress(
        tools = if (complete) entries.count { it is ThreadEntry.Tool } else null,
        durationMs = end?.durationMs,
        stopReason = end?.stopReason,
    )
}

/**
 * How long a sub-agent runs or ran. A summary keeps the start of its first run, so a later one
 * counts from its turn, and has no known time when the host does not say when that began.
 */
fun subagentElapsedMs(session: SessionSummary, progress: SubagentProgress?, nowMs: Double): Double? {
    if (!session.subagentRunning) return progress?.durationMs
    val start = if (progress?.durationMs == null) session.createdAt else session.turnStartedAt ?: return null
    return (nowMs - start).coerceAtLeast(0.0)
}
