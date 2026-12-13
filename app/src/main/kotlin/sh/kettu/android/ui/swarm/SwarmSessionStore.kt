package cn.sparkon.tutti.ui.swarm

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import cn.sparkon.tutti.app.HostModel
import sh.kettu.kit.client.sessionSwarmState
import sh.kettu.kit.model.SessionSwarmState
import sh.kettu.kit.model.SwarmSnapshot

/**
 * Reactive per-session swarm state holder loading `sessionSwarmState` and patching live
 * from host `session.patch` / `session.update` events.
 */
@Stable
class SwarmSessionStateHolder(
    val hostId: String,
    val sessionId: String,
) {
    var swarmState by mutableStateOf(SessionSwarmState())
        internal set
    var loading by mutableStateOf(true)
        internal set
    var error by mutableStateOf<String?>(null)
        internal set
    var seenPostSeq by mutableIntStateOf(0)
        internal set

    val swarm: SwarmSnapshot? get() = swarmState.swarm

    val unreadCount: Int
        get() {
            val posts = swarm?.posts.orEmpty()
            if (posts.isEmpty()) return 0
            return posts.count { it.seq > seenPostSeq }
        }

    fun markAllRead() {
        val latest = swarm?.latestPost?.seq ?: return
        if (latest > seenPostSeq) seenPostSeq = latest
    }

    internal fun applyLivePatch(updated: SwarmSnapshot) {
        swarmState = swarmState.copy(swarm = updated)
    }
}

/** Remembers and live-syncs [SwarmSessionStateHolder] for a given `(host, sessionId)`. */
@Composable
fun rememberSwarmSessionState(
    host: HostModel,
    sessionId: String,
): SwarmSessionStateHolder {
    val holder = remember(host.id, sessionId) {
        SwarmSessionStateHolder(host.id, sessionId)
    }

    LaunchedEffect(host.id, sessionId) {
        holder.loading = true
        holder.error = null
        runCatching { host.client.sessionSwarmState(sessionId) }
            .onSuccess { state ->
                holder.swarmState = state
                if (holder.seenPostSeq == 0) {
                    holder.seenPostSeq = state.swarm?.latestPost?.seq ?: 0
                }
            }
            .onFailure { err ->
                holder.error = err.message
            }
        holder.loading = false
    }

    LaunchedEffect(host.id, sessionId, holder.swarmState.resolvedCoordinatorSessionId) {
        val watchId = holder.swarmState.resolvedCoordinatorSessionId ?: sessionId
        host.channel.events.collect { raw ->
            val patched = SwarmSnapshot.fromEvent(raw.payload, watchId)
                ?: if (watchId != sessionId) SwarmSnapshot.fromEvent(raw.payload, sessionId) else null
            if (patched != null) {
                holder.applyLivePatch(patched)
            }
        }
    }

    return holder
}
