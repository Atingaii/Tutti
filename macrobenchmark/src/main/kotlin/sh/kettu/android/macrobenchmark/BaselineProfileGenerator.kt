package cn.sparkon.tutti.macrobenchmark

import androidx.benchmark.macro.junit4.BaselineProfileRule
import org.junit.Rule
import org.junit.Test

/** Writes the app's Baseline Profile and Startup Profile: `./gradlew :app:generateBaselineProfile`. */
class BaselineProfileGenerator {
    @get:Rule
    val rule = BaselineProfileRule()

    /** A cold start to Home, which also makes the Startup Profile. */
    @Test
    fun startup() = rule.collect(packageName = PACKAGE, includeInStartupProfile = true) {
        killProcess()
        startOnDemo()
    }

    /** Home and a session: opening it, scrolling its thread and a turn streaming into it. */
    @Test
    fun session() = rule.collect(packageName = PACKAGE) {
        killProcess()
        startOnDemo()
        openBenchSession()
        scrollThread(distanceDp = 5_000)
        streamTurn()
        device.pressBack()
    }
}
