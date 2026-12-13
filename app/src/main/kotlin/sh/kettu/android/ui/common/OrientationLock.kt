package cn.sparkon.tutti.ui.common

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.content.pm.ActivityInfo
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalContext
import java.util.UUID

/**
 * 纯逻辑的屏幕方向策略状态机（1:1 对齐 iOS `OrientationLock.swift`）：
 * - 平板（`smallestScreenWidthDp >= 600`）：始终自由旋转；
 * - 手机（`smallestScreenWidthDp < 600`）：默认锁定竖屏；进入看图、幻灯片/Artifact 查看器、设备投屏时
 *   注册令牌自动解锁横屏，所有查看器退出后自动恢复竖屏。
 */
internal class OrientationPolicyState {
    private val landscapeTokens = LinkedHashSet<String>()

    val allowsLandscape: Boolean
        get() = landscapeTokens.isNotEmpty()

    /** 注册一个允许横屏的查看器令牌，返回是否从锁定切换为放开。 */
    fun allow(token: String): Boolean {
        val wasEmpty = landscapeTokens.isEmpty()
        landscapeTokens.add(token)
        return wasEmpty
    }

    /** 注销一个允许横屏的查看器令牌，返回是否重新回到全部锁定竖屏状态。 */
    fun disallow(token: String): Boolean {
        landscapeTokens.remove(token)
        return landscapeTokens.isEmpty()
    }

    /** 根据设备形态（是否平板）与当前令牌集合，计算 Activity 应设置的 `requestedOrientation`。 */
    fun desiredOrientation(isTablet: Boolean): Int {
        if (isTablet || landscapeTokens.isNotEmpty()) {
            return ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
        }
        return ActivityInfo.SCREEN_ORIENTATION_USER_PORTRAIT
    }
}

/**
 * Kettu Android 全局动态屏幕方向控制器（对齐 iOS `OrientationLock`）。
 */
object AppOrientationLock {
    private val policy = OrientationPolicyState()

    /** 判断当前窗口所属设备是否为平板或处于分屏/多窗口模式（均应自由适配方向）。 */
    fun isTablet(activity: Activity): Boolean =
        activity.isInMultiWindowMode || activity.resources.configuration.smallestScreenWidthDp >= 600

    /** 将当前策略同步到目标 Activity（手机默认锁竖屏，平板自由旋转）。 */
    fun apply(activity: Activity) {
        val desired = policy.desiredOrientation(isTablet(activity))
        if (activity.requestedOrientation != desired) {
            activity.requestedOrientation = desired
        }
    }

    /** 为某个查看器申请解锁横屏权限。 */
    fun allowLandscape(activity: Activity?, token: String) {
        policy.allow(token)
        if (activity != null) apply(activity)
    }

    /** 释放查看器的横屏权限；若已无任何查看器需要横屏，手机端自动恢复竖屏。 */
    fun disallowLandscape(activity: Activity?, token: String) {
        policy.disallow(token)
        if (activity != null) apply(activity)
    }
}

/**
 * 声明式横屏解锁副作用：在组件挂载期间允许手机端横屏（如全屏看图、Artifact/幻灯片查看器、设备投屏），
 * 退出后自动恢复手机竖屏锁定（平板不受影响，始终自由旋转）。
 */
@Composable
fun AllowLandscapeEffect(enabled: Boolean = true) {
    val context = LocalContext.current
    val activity = remember(context) { context.findActivity() }
    val token = remember { UUID.randomUUID().toString() }

    DisposableEffect(activity, enabled, token) {
        if (enabled) {
            AppOrientationLock.allowLandscape(activity, token)
        }
        onDispose {
            if (enabled) {
                AppOrientationLock.disallowLandscape(activity, token)
            }
        }
    }
}

private tailrec fun Context.findActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.findActivity()
    else -> null
}
