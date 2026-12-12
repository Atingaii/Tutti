package cn.sparkon.tutti.macrobenchmark

import android.content.res.Resources
import android.os.SystemClock
import android.view.InputDevice
import android.view.MotionEvent
import androidx.benchmark.macro.MacrobenchmarkScope
import androidx.test.uiautomator.By
import androidx.test.uiautomator.Until
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.sign

internal const val PACKAGE = "cn.sparkon.tutti"

/** The sections the app traces, by the names its `Traces` gives them. */
internal const val START_APP = "Start app"
internal const val START_ACTIVITY = "Start activity"
internal const val OPEN_SESSION = "Open session"
internal const val APPLY_PATCHES = "Apply patches"
internal const val BUILD_ROWS = "Build rows"

/** The demo computer's bench session, as the kit's `BenchThread` titles it. */
private const val BENCH_TITLE = "Add a --json flag to the report command"
private const val WAIT_MS = 30_000L

/** Starts Kettu on its demo computer, which holds the bench session, and waits for Home to list it. */
internal fun MacrobenchmarkScope.startOnDemo() {
    startActivityAndWait { intent ->
        intent.putExtra("kettu_demo", true)
        intent.putExtra("kettu_bench", true)
    }
    check(device.wait(Until.hasObject(By.text(BENCH_TITLE)), WAIT_MS)) { "Home never listed the bench session" }
}

/** Opens the bench session from Home and waits for its thread. */
internal fun MacrobenchmarkScope.openBenchSession() {
    device.findObject(By.text(BENCH_TITLE)).click()
    checkNotNull(device.wait(Until.findObject(By.res("thread")), WAIT_MS)) { "The bench session's thread never showed" }
}

/**
 * Moves the thread [distanceDp] up from where it is and back down, 30 dp every 16 ms or, when the
 * app falls behind, once it took the last move, as the iPhone bench moves 30 points a frame. The
 * finger rests before it lifts, so the list never flings.
 */
internal fun MacrobenchmarkScope.scrollThread(distanceDp: Int = 40_000) {
    val bounds = checkNotNull(device.findObject(By.res("thread"))) { "No thread on screen" }.visibleBounds
    val density = Resources.getSystem().displayMetrics.density
    val x = bounds.exactCenterX()
    val top = bounds.top + bounds.height() * 0.1f
    val bottom = bounds.bottom - bounds.height() * 0.1f
    val strokes = ceil(distanceDp * density / (bottom - top)).toInt()
    repeat(strokes) { stroke(x, from = top, to = bottom, step = 30 * density) }
    repeat(strokes) { stroke(x, from = bottom, to = top, step = 30 * density) }
}

/** A finger stroke moving [step] pixels every 16 ms, injected since UiAutomator's scroll waits after each swipe. */
private fun MacrobenchmarkScope.stroke(x: Float, from: Float, to: Float, step: Float) {
    val down = SystemClock.uptimeMillis()
    var at = down
    fun send(action: Int, y: Float) {
        val event = MotionEvent.obtain(down, at, action, x, y, 0)
        event.source = InputDevice.SOURCE_TOUCHSCREEN
        uiAutomation.injectInputEvent(event, true)
        event.recycle()
    }
    fun next() {
        at += 16
        SystemClock.sleep(max(0L, at - SystemClock.uptimeMillis()))
    }
    send(MotionEvent.ACTION_DOWN, from)
    var y = from
    while (y != to) {
        next()
        y = if (abs(to - y) <= step) to else y + sign(to - y) * step
        send(MotionEvent.ACTION_MOVE, y)
    }
    repeat(6) {
        next()
        send(MotionEvent.ACTION_MOVE, y)
    }
    send(MotionEvent.ACTION_UP, y)
}

/** Plays the rest of the bench session's running turn, at an agent's pace, and waits for its end. */
internal fun MacrobenchmarkScope.streamTurn() {
    device.executeShellCommand("am start -n $PACKAGE/.app.MainActivity --ez kettu_bench_stream true")
    check(device.wait(Until.hasObject(By.res("turn_end")), 180_000)) { "The streamed turn never ended" }
}
