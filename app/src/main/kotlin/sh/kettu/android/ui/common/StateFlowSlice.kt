package cn.sparkon.tutti.ui.common

import androidx.compose.runtime.Composable
import androidx.compose.runtime.State
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.remember
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map

/**
 * 订阅 [StateFlow] 的精确派生切片：
 * 仅当 [selector] 产出的切片值发生变更时触发重组，并同步取当前快照作为首帧初始值，
 * 避免大状态容器（如 `AppUiState`、`HostUiState`、`RequestStore.Snapshot`）无关字段更新引发整页重组。
 */
@Composable
internal fun <T, R> StateFlow<T>.collectSliceAsState(
    vararg keys: Any?,
    selector: (T) -> R,
): State<R> {
    val initial = remember(this, *keys) { selector(snapshotValue(this)) }
    val sliceFlow = remember(this, *keys) { map(selector).distinctUntilChanged() }
    return sliceFlow.collectAsState(initial = initial)
}

/** 读取 StateFlow 当前瞬间快照，供 [collectSliceAsState] 在 `remember` 内初始化首帧值。 */
private fun <T> snapshotValue(flow: StateFlow<T>): T = flow.value
