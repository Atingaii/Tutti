package cn.sparkon.tutti.testing

import androidx.compose.runtime.AbstractApplier
import androidx.compose.runtime.BroadcastFrameClock
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Composition
import androidx.compose.runtime.Recomposer
import androidx.compose.runtime.snapshots.Snapshot
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent

private class NoOpApplier : AbstractApplier<Unit>(Unit) {
    override fun insertTopDown(index: Int, instance: Unit) = Unit
    override fun insertBottomUp(index: Int, instance: Unit) = Unit
    override fun remove(index: Int, count: Int) = Unit
    override fun move(from: Int, to: Int, count: Int) = Unit
    override fun onClear() = Unit
}

/** Runs [content], which draws nothing, on the JVM so its effects can be tested. `pumpFrame` recomposes. */
@OptIn(ExperimentalCoroutinesApi::class)
internal suspend fun TestScope.withComposition(
    content: @Composable () -> Unit,
    block: suspend (pumpFrame: () -> Unit) -> Unit,
) {
    val frameClock = BroadcastFrameClock()
    val recomposer = Recomposer(coroutineContext + frameClock)
    val recomposeJob = launch(frameClock, start = CoroutineStart.UNDISPATCHED) {
        recomposer.runRecomposeAndApplyChanges()
    }
    val composition = Composition(NoOpApplier(), recomposer)
    var frameNanos = 0L
    val pumpFrame: () -> Unit = {
        runCurrent()
        Snapshot.sendApplyNotifications()
        runCurrent()
        frameNanos += 16_000_000L
        frameClock.sendFrame(frameNanos)
        runCurrent()
    }
    try {
        composition.setContent(content)
        pumpFrame()
        block(pumpFrame)
    } finally {
        composition.dispose()
        recomposer.cancel()
        recomposeJob.cancelAndJoin()
    }
}
