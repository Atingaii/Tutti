package cn.sparkon.tutti.app

import android.app.Application
import android.content.ComponentCallbacks2
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.ProcessLifecycleOwner
import cn.sparkon.tutti.system.Traces
import cn.sparkon.tutti.ui.common.RichBlockRenderer

/** Kettu Android 应用入口类，负责初始化全局 [AppModel] 并监听前后台切换。 */
class KettuApplication : Application() {
    lateinit var appModel: AppModel
        private set

    override fun onCreate() {
        super.onCreate()
        appModel = Traces.section(Traces.START_APP) { AppModel(applicationContext) }
        ProcessLifecycleOwner.get().lifecycle.addObserver(
            object : DefaultLifecycleObserver {
                override fun onStart(owner: LifecycleOwner) {
                    appModel.onEnterForeground()
                }

                override fun onStop(owner: LifecycleOwner) {
                    appModel.onEnterBackground()
                }
            },
        )
    }

    @Suppress("DEPRECATION")
    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        if (!::appModel.isInitialized) return
        val aggressive = level >= ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW ||
            level >= ComponentCallbacks2.TRIM_MEMORY_BACKGROUND
        val hidden = level >= ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN
        if (aggressive || hidden) {
            RichBlockRenderer.trimMemory(aggressive = aggressive)
            appModel.onTrimMemory(aggressive = aggressive)
        }
    }

    override fun onLowMemory() {
        super.onLowMemory()
        if (!::appModel.isInitialized) return
        RichBlockRenderer.trimMemory(aggressive = true)
        appModel.onTrimMemory(aggressive = true)
    }
}
