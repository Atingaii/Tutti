package cn.sparkon.tutti.ui.common

import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.key
import kotlinx.coroutines.flow.StateFlow
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState

/**
 * Collects per-item [StateFlow] values across a dynamic list inside stable Compose `key(...)`
 * groups so adding, removing, or reordering entries preserves each item's subscription slot and
 * avoids briefly reading another item's cached state on the mutation frame.
 *
 * Keying on both the logical item key and the [StateFlow] instance ensures that replacing an item
 * with the same logical ID also resets its `collectAsState` slot cleanly on the same frame.
 */
@Composable
internal fun <T, S> collectKeyedStates(
    items: List<T>,
    keyOf: (T) -> Any,
    stateFlowOf: (T) -> StateFlow<S>,
): List<Pair<T, S>> =
    items.map { item ->
        val flow = stateFlowOf(item)
        key(keyOf(item), flow) {
            item to flow.collectAsState().value
        }
    }

/**
 * Collects reactive [HostUiState] snapshots for every host in a dynamic list, keyed by each
 * host's stable ID and state flow instance.
 */
@Composable
internal fun collectKeyedHostStates(
    hosts: List<HostModel>,
): List<Pair<HostModel, HostUiState>> =
    collectKeyedStates(
        items = hosts,
        keyOf = HostModel::id,
        stateFlowOf = HostModel::state,
    )

/**
 * Filters a pre-collected `(host, state)` snapshot list to hosts whose effective link status is
 * online, optionally excluding a specific host ID (for example the current Bot's home host).
 */
internal fun <H> filterEffectiveOnlineHosts(
    hostStates: List<Pair<H, HostUiState>>,
    hostIdOf: (H) -> String,
    excludeHostId: String? = null,
): List<Pair<H, HostUiState>> =
    hostStates.filter { (host, state) ->
        (excludeHostId == null || hostIdOf(host) != excludeHostId) &&
            state.effectiveLinkVisual() == HostLinkVisual.Online
    }
