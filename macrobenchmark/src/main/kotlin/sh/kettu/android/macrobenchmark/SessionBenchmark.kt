package cn.sparkon.tutti.macrobenchmark

import androidx.benchmark.macro.BaselineProfileMode
import androidx.benchmark.macro.CompilationMode
import androidx.benchmark.macro.ExperimentalMetricApi
import androidx.benchmark.macro.FrameTimingMetric
import androidx.benchmark.macro.MacrobenchmarkScope
import androidx.benchmark.macro.TraceSectionMetric
import androidx.benchmark.macro.TraceSectionMetric.Mode
import androidx.benchmark.macro.junit4.MacrobenchmarkRule
import org.junit.Rule
import org.junit.Test

/** The bench session's long thread: opening it from Home, scrolling it and a turn streaming into it. */
@OptIn(ExperimentalMetricApi::class)
class SessionBenchmark {
    @get:Rule
    val rule = MacrobenchmarkRule()

    private val compilation = CompilationMode.Partial(BaselineProfileMode.Require)

    @Test
    fun openSession() = rule.measureRepeated(
        packageName = PACKAGE,
        metrics = listOf(FrameTimingMetric(), TraceSectionMetric(OPEN_SESSION, Mode.Sum), TraceSectionMetric(BUILD_ROWS, Mode.Sum)),
        compilationMode = compilation,
        iterations = 10,
        setupBlock = {
            killProcess()
            startOnDemo()
        },
    ) {
        openBenchSession()
        // The rows on screen settle, with their code, tables and maths.
        Thread.sleep(2_000)
    }

    @Test
    fun scrollSession() = rule.measureRepeated(
        packageName = PACKAGE,
        metrics = listOf(FrameTimingMetric(), TraceSectionMetric(BUILD_ROWS, Mode.Sum)),
        compilationMode = compilation,
        // Each scroll draws thousands of frames, so three are plenty.
        iterations = 3,
        setupBlock = { openSettled() },
    ) {
        scrollThread()
    }

    @Test
    fun streamTurn() = rule.measureRepeated(
        packageName = PACKAGE,
        metrics = listOf(FrameTimingMetric(), TraceSectionMetric(APPLY_PATCHES, Mode.Sum), TraceSectionMetric(BUILD_ROWS, Mode.Sum)),
        compilationMode = compilation,
        iterations = 5,
        setupBlock = { openSettled() },
    ) {
        streamTurn()
    }

    private fun MacrobenchmarkScope.openSettled() {
        killProcess()
        startOnDemo()
        openBenchSession()
        Thread.sleep(3_000)
    }
}
