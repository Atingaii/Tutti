package sh.kettu.kit.model

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.sync.Mutex
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import sh.kettu.kit.core.HostRpcException

// Removing a worktree without losing what the user was not shown: what it holds as the host reads
// it, the question about it, and what the removal left to get back.

/** A commit the question about a removal lists. */
@Serializable
data class WorktreeCommit(
    val oid: String,
    val subject: String = "",
)

/** The commits only the folder's own checkout leads to. */
@Serializable
data class WorktreeUnsavedCommits(
    /** The other local branch checked out there, which keeps them; null when no branch does. */
    val branch: String? = null,
    val count: Int = 0,
    /** The newest of them. */
    val commits: List<WorktreeCommit> = emptyList(),
)

/** Commits a removal left no branch for, under a ref of the host's own until [until]. */
@Serializable
data class WorktreeSavedCommits(
    val repo: String,
    val ref: String,
    val count: Int = 0,
    /** In ms since 1970. */
    val until: Double = 0.0,
) {
    companion object {
        /** How long the host keeps them, as the desktop says it. */
        const val DAYS = 30

        /** Where the host keeps them. */
        const val REFS = "refs/kettu/removed"
    }
}

/** A repository of a worktree that a removal left on disk, and why. */
@Serializable
data class WorktreeKeptRepository(
    val repo: String = "",
    val path: String = "",
    val reason: String = "",
)

/** What one checkout holds: a worktree, or one repository of a worktree with several. */
interface WorktreeState {
    /** The folder is there and git lists it as a worktree of the project. */
    val exists: Boolean
    val branchExists: Boolean

    /** The branch's tip, or null without a branch. */
    val head: String?

    /** Changed, staged and untracked files in it. */
    val uncommitted: Int

    /** Commits on the branch that no remote branch has. */
    val unpushed: Int

    /** Every change of the branch is in its base already. */
    val merged: Boolean

    /** The commit checked out in the folder; null when it cannot be read and from older hosts. */
    val checkout: String?

    /** The newest of the branch's commits that are neither pushed nor merged. */
    val commits: List<WorktreeCommit>?

    /**
     * The folder has a commit checked out that is not the branch's and is neither pushed nor
     * merged, or it cannot be read.
     */
    val unsavedHead: Boolean?

    /** With [unsavedHead], when it can be read: the commits. */
    val unsaved: WorktreeUnsavedCommits?

    /** The folder is there but git no longer lists it, so its files cannot be checked. */
    val unlisted: Boolean?

    /** The folder may be on a drive that is not there, so nothing says it is gone. */
    val unreachable: Boolean?
}

/** The branch holds commits that are nowhere else. */
private val WorktreeState.hasUnpushed: Boolean get() = unpushed > 0 && !merged

/** It has commits that are kept nowhere else, or cannot tell. */
private val WorktreeState.losesCommits: Boolean
    get() = hasUnpushed || unsavedHead == true || unlisted == true || unreachable == true

/** The host tells commits apart by what keeps them, and refuses to lose what was not shown. */
private val WorktreeState.namesLosses: Boolean
    get() = checkout != null || commits != null || unsaved != null || unreachable != null

/** The part of it the host checks again before it removes anything. */
private fun WorktreeState.shown(): Map<String, JsonElement> = buildMap {
    put("exists", JsonPrimitive(exists))
    put("branchExists", JsonPrimitive(branchExists))
    put("head", head?.let(::JsonPrimitive) ?: JsonNull)
    put("uncommitted", JsonPrimitive(uncommitted))
    put("unpushed", JsonPrimitive(unpushed))
    put("merged", JsonPrimitive(merged))
    checkout?.let { put("checkout", JsonPrimitive(it)) }
    if (unsavedHead == true) put("unsavedHead", JsonPrimitive(true))
}

/** What removing a worktree would lose, as the host read it when asked. */
@Serializable
data class WorktreeInspection(
    override val exists: Boolean,
    override val branchExists: Boolean,
    override val head: String? = null,
    override val uncommitted: Int = 0,
    override val unpushed: Int = 0,
    override val merged: Boolean = false,
    override val checkout: String? = null,
    override val commits: List<WorktreeCommit>? = null,
    override val unsavedHead: Boolean? = null,
    override val unsaved: WorktreeUnsavedCommits? = null,
    override val unlisted: Boolean? = null,
    override val unreachable: Boolean? = null,
    /** Each repository of a worktree that has several. */
    val repositories: List<Repository>? = null,
    /** The other sessions still working in it; none for a task's worktree, whose host does not say. */
    val others: List<String> = emptyList(),
) : WorktreeState {
    /** One repository of a worktree that has several. */
    @Serializable
    data class Repository(
        val repo: String,
        val path: String,
        override val exists: Boolean,
        override val branchExists: Boolean,
        override val head: String? = null,
        override val uncommitted: Int = 0,
        override val unpushed: Int = 0,
        override val merged: Boolean = false,
        override val checkout: String? = null,
        override val commits: List<WorktreeCommit>? = null,
        override val unsavedHead: Boolean? = null,
        override val unsaved: WorktreeUnsavedCommits? = null,
        override val unlisted: Boolean? = null,
        override val unreachable: Boolean? = null,
    ) : WorktreeState

    enum class Choice {
        /** Remove the worktree and its merged branch; nothing is lost. */
        BRANCH,

        /** Remove only the folder; nothing is lost and the branch stays. */
        WORKTREE,

        /** Remove the folder, which loses what the warning says. */
        AT_STAKE,
    }

    /** Its repositories, or the worktree itself when it has one. */
    private val parts: List<WorktreeState>
        get() = repositories?.takeIf { it.isNotEmpty() } ?: listOf(this)

    /** It holds something that is neither pushed nor merged, or cannot be checked. */
    val isAtStake: Boolean
        get() = uncommitted > 0 || losesCommits || parts.any { it.losesCommits }

    /** It may be on a drive that is not there, so nothing can be removed now. */
    val isUnreachable: Boolean
        get() = unreachable == true || parts.any { it.unreachable == true }

    /** The host names what a removal would lose, which older ones do not. */
    val saysWhatIsLost: Boolean
        get() = namesLosses || parts.any { it.namesLosses }

    /**
     * The one removal the question offers, as the desktop decides it. Unpushed commits count as
     * safe once the branch is merged, since its changes are in the base then.
     */
    val choice: Choice
        get() = when {
            isAtStake -> Choice.AT_STAKE
            merged && branchExists -> Choice.BRANCH
            else -> Choice.WORKTREE
        }

    /** What becomes of the worktree's commits when it is removed. */
    data class Commits(
        /** How many no branch leads to afterwards, and the newest of them. */
        val lost: Int = 0,
        val lostNewest: List<WorktreeCommit> = emptyList(),
        /** How many stay on the worktree's own branch. */
        val onBranch: Int = 0,
        /** Those that stay on another branch, checked out in the folder. */
        val elsewhere: List<Elsewhere> = emptyList(),
        /** Something in it could not be read, so there may be more. */
        val unknown: Boolean = false,
    ) {
        data class Elsewhere(val branch: String, val count: Int)
    }

    /** [droppingBranch] when the worktree's own branch goes too, whatever it holds. */
    fun commitsAfterRemoval(droppingBranch: Boolean = false): Commits {
        var lost = 0
        val newest = mutableListOf<WorktreeCommit>()
        var onBranch = 0
        val elsewhere = mutableListOf<Commits.Elsewhere>()
        var unknown = false
        for (part in parts) {
            val held = part.unsaved
            if (part.unlisted == true || part.unreachable == true || (part.unsavedHead == true && held == null)) {
                unknown = true
            }
            if (held != null) {
                val keeper = held.branch
                if (keeper != null) {
                    elsewhere += Commits.Elsewhere(keeper, held.count)
                } else {
                    lost += held.count
                    newest += held.commits
                }
            }
            if (part.hasUnpushed) {
                if (droppingBranch) {
                    lost += part.unpushed
                    newest += part.commits.orEmpty()
                } else {
                    onBranch += part.unpushed
                }
            }
        }
        return Commits(lost, newest, onBranch, elsewhere, unknown)
    }

    /**
     * What the user was shown, which the host checks has not changed since: everything but the
     * other sessions and the lists that only say it in words.
     */
    fun expectedJson(): JsonObject {
        val expected = LinkedHashMap(shown())
        repositories?.let { entries ->
            expected["repositories"] = JsonArray(
                entries.map { entry ->
                    JsonObject(entry.shown() + mapOf("repo" to JsonPrimitive(entry.repo), "path" to JsonPrimitive(entry.path)))
                },
            )
        }
        return JsonObject(expected)
    }
}

/** Why a repository of a worktree stays on disk. */
@Serializable
data class WorktreeHold(
    val repo: String = "",
    val path: String = "",
    val why: Why = Why.UNKNOWN,
    /** The files or commits. */
    val count: Int? = null,
    /** What Git said, with [Why.FAILED]. */
    val message: String? = null,
) {
    @Serializable(with = WorktreeHoldWhySerializer::class)
    enum class Why(val rawValue: String) {
        UNCOMMITTED("uncommitted"),
        UNPUSHED("unpushed"),
        UNKNOWN("unknown"),
        FAILED("failed"),
    }
}

/** A reason this version does not know counts as one that could not be checked. */
private object WorktreeHoldWhySerializer : KSerializer<WorktreeHold.Why> {
    override val descriptor = PrimitiveSerialDescriptor("WorktreeHoldWhy", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: WorktreeHold.Why) = encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): WorktreeHold.Why {
        val raw = decoder.decodeString()
        return WorktreeHold.Why.entries.firstOrNull { it.rawValue == raw } ?: WorktreeHold.Why.UNKNOWN
    }
}

/** A parallel branch's worktree that an ended task left on disk, since it holds work. */
@Serializable
data class TaskKeptWorktree(
    /** The parallel branch of the task, which names the worktree to the host. */
    val lane: String,
    val path: String,
    val branch: String,
    val holds: List<WorktreeHold> = emptyList(),
) {
    /** It could not be checked when the task ended, such as on a drive that is not there. */
    val isUnchecked: Boolean get() = holds.any { it.why == WorktreeHold.Why.UNKNOWN }
}

/** What removing a task's worktree did. */
@Serializable
data class TaskWorktreeRemoved(
    val task: TaskView,
    /** What keeps the rest of it on disk, when not all of it could go. */
    val kept: List<WorktreeHold>? = null,
    /** The commits no branch has any more. */
    val saved: List<WorktreeSavedCommits>? = null,
)

/** What a removal did. */
data class WorktreeRemoved(
    /** In words, for the page to say. */
    val text: String,
    /** Why parts of it stayed on disk. */
    val kept: List<String> = emptyList(),
    /** The commits it left no branch for, which can be got back for a while. */
    val saved: List<WorktreeSavedCommits> = emptyList(),
)

/**
 * A question about removing a worktree. It reads what the worktree holds, and the answer goes out
 * with exactly what was read. When the worktree changed meanwhile, the host refuses; the question
 * then reads it again and waits for a new answer, which it never gives by itself.
 */
class WorktreeRemoval(
    inspected: WorktreeInspection? = null,
    private val inspect: suspend () -> WorktreeInspection,
    private val remove: suspend (WorktreeInspection) -> WorktreeRemoved,
) {
    data class State(
        /** What the user is shown; null while it is read and when it could not be. */
        val inspected: WorktreeInspection? = null,
        /** Why it could not be read. */
        val unread: Throwable? = null,
        /** The host refused the last answer because this is not what was shown then. */
        val changed: Boolean = false,
        /** Why the last answer failed; with [changed], what the host said to that. */
        val failure: Throwable? = null,
        /** The answer is on its way. */
        val removing: Boolean = false,
        /** What it did, once it is done. */
        val removed: WorktreeRemoved? = null,
    )

    private val _state = MutableStateFlow(State(inspected = inspected))
    val state: StateFlow<State> = _state.asStateFlow()
    private val answering = Mutex()

    /** Reads what the worktree holds now. */
    suspend fun read() {
        _state.update { State(removing = it.removing) }
        try {
            val read = inspect()
            _state.update { it.copy(inspected = read) }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            _state.update { it.copy(unread = e) }
        }
    }

    /** Removes it as [shown], what the user had on screen when they tapped. */
    suspend fun answer(shown: WorktreeInspection) {
        if (!answering.tryLock()) return
        try {
            if (_state.value.inspected != shown || _state.value.removed != null) return
            _state.update { it.copy(removing = true, failure = null, changed = false) }
            val removed = remove(shown)
            _state.update { it.copy(removed = removed) }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            if ((e as? HostRpcException)?.code == "conflict") {
                read()
                // A host refuses for other reasons too, such as a session at work in it.
                _state.update { if (it.inspected == null) it else it.copy(changed = it.inspected != shown, failure = e) }
            } else {
                _state.update { it.copy(failure = e) }
            }
        } finally {
            _state.update { it.copy(removing = false) }
            answering.unlock()
        }
    }
}
