package cn.sparkon.tutti.system

import android.os.Build
import android.os.Trace
import java.util.concurrent.atomic.AtomicInteger

/** Sections that system traces show; the benches in `:macrobenchmark` measure them by these names. */
object Traces {
    const val START_APP = "Start app"
    const val START_ACTIVITY = "Start activity"
    const val OPEN_SESSION = "Open session"
    const val APPLY_PATCHES = "Apply patches"
    const val BUILD_ROWS = "Build rows"

    private val cookies = AtomicInteger()

    inline fun <T> section(name: String, block: () -> T): T {
        // 本地 JVM 单元测试中 Android framework 的 Trace 为未 mock 的 stub（SDK_INT == 0），直接执行闭包
        if (Build.VERSION.SDK_INT == 0) return block()
        Trace.beginSection(name)
        try {
            return block()
        } finally {
            Trace.endSection()
        }
    }

    /** Starts a section that ends after a suspension or on another thread; [end] takes the cookie it returns. */
    fun begin(name: String): Int {
        val cookie = cookies.incrementAndGet()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) Trace.beginAsyncSection(name, cookie)
        return cookie
    }

    fun end(name: String, cookie: Int) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) Trace.endAsyncSection(name, cookie)
    }
}
