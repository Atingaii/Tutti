package cn.sparkon.tutti.system

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import java.util.Locale

/** 实时活动 / 流体云所属的设备系统品牌类别。 */
enum class OemLiveBrand {
    /** OPPO / 一加国内版 ColorOS（流体云）。 */
    COLOR_OS,
    /** 一加国际版 OxygenOS（Live Alerts）。 */
    OXYGEN_OS,
    /** 真我 realme UI（流体云 / 流体云胶囊）。 */
    REALME_UI,
    /** 原生 Android 或其他厂商系统（标准 Live Updates）。 */
    STANDARD,
}

/** 当前设备的实时活动 / ColorOS 流体云能力快照，供控制层与设置页统一判断。 */
data class OemLiveEnvironment(
    val brand: OemLiveBrand,
    val majorVersion: Int?,
    val rawRomVersion: String?,
    val sdkInt: Int,
) {
    /** 是否属于 OPLUS 体系（OPPO ColorOS / OnePlus OxygenOS / realme UI）。 */
    val isOplusFamily: Boolean
        get() = brand != OemLiveBrand.STANDARD

    /** 是否支持原生 Android 16（API 36+）Promoted Live Updates。 */
    val supportsPromotedLiveUpdates: Boolean
        get() = sdkInt >= Build.VERSION_CODES.BAKLAVA

    /** 是否为原生开放标准流体云接口的 ColorOS 16+ / OxygenOS 16+ / realme UI 7+ 设备。 */
    val supportsNativeFluidCloud: Boolean
        get() = isOplusFamily && supportsPromotedLiveUpdates

    /** 是否为 ColorOS 15 及以下（API <= 35）的 OPLUS 旧版系统，需要明确降级说明。 */
    val isLegacyOplus: Boolean
        get() = isOplusFamily && !supportsPromotedLiveUpdates

    /** 构造用于设置页分组头的品牌与版本标签（非 OPLUS 设备返回 null）。 */
    fun romBadgeLabel(): String? {
        if (!isOplusFamily) return null
        val versionSuffix = majorVersion?.let { " $it" }.orEmpty()
        val romName = when (brand) {
            OemLiveBrand.COLOR_OS -> "ColorOS$versionSuffix"
            OemLiveBrand.OXYGEN_OS -> "OxygenOS$versionSuffix"
            OemLiveBrand.REALME_UI -> "realme UI$versionSuffix"
            OemLiveBrand.STANDARD -> return null
        }
        return if (isLegacyOplus) {
            val androidVer = androidVersionNumber(sdkInt)
            if (androidVer != null) "$romName · Android $androidVer" else romName
        } else {
            romName
        }
    }

    /** 根据品牌与界面语言返回本机实况能力名称。 */
    fun featureTitle(isChinese: Boolean): String = when {
        supportsNativeFluidCloud -> when (brand) {
            OemLiveBrand.OXYGEN_OS -> if (isChinese) "流体云实时状态" else "Live Alerts"
            OemLiveBrand.COLOR_OS, OemLiveBrand.REALME_UI ->
                if (isChinese) "流体云实时状态" else "Fluid Cloud live updates"
            OemLiveBrand.STANDARD -> if (isChinese) "实时更新" else "Live updates"
        }
        else -> if (isChinese) "实时更新" else "Live updates"
    }

    /** 根据品牌与界面语言返回权限条目名称。 */
    fun permissionRowTitle(isChinese: Boolean): String = when {
        supportsNativeFluidCloud -> when (brand) {
            OemLiveBrand.OXYGEN_OS -> if (isChinese) "系统流体云权限" else "Live Alerts permission"
            OemLiveBrand.COLOR_OS, OemLiveBrand.REALME_UI ->
                if (isChinese) "系统流体云权限" else "Fluid Cloud permission"
            OemLiveBrand.STANDARD -> if (isChinese) "系统实时更新权限" else "System live updates permission"
        }
        else -> if (isChinese) "系统实时更新权限" else "System live updates permission"
    }
}

/**
 * OPPO ColorOS / 一加 OxygenOS / realme UI 流体云环境检测与系统设置跳转辅助类。
 * 核心检测逻辑纯 JVM 实现，无静态 Android 状态耦合，便于全覆盖单元测试。
 */
object OemLiveUpdates {

    private val MAJOR_VERSION_REGEX = Regex("""(\d+)""")

    /** 检测当前运行设备的流体云 / 实时更新环境。 */
    fun detect(): OemLiveEnvironment = detectEnvironment(
        manufacturer = Build.MANUFACTURER.orEmpty(),
        brand = Build.BRAND.orEmpty(),
        display = Build.DISPLAY.orEmpty(),
        oplusRomProp = readSystemProperty("ro.build.version.oplusrom"),
        oxygenProp = readSystemProperty("ro.oxygen.version"),
        realmeProp = readSystemProperty("ro.build.version.realmeui"),
        sdkInt = Build.VERSION.SDK_INT,
    )

    /** 纯函数环境识别入口，便于单元测试各种机型、版本与 ROM 组合。 */
    internal fun detectEnvironment(
        manufacturer: String,
        brand: String,
        display: String = "",
        oplusRomProp: String? = null,
        oxygenProp: String? = null,
        realmeProp: String? = null,
        sdkInt: Int,
    ): OemLiveEnvironment {
        val m = manufacturer.trim().lowercase(Locale.ROOT)
        val b = brand.trim().lowercase(Locale.ROOT)
        val d = display.trim().lowercase(Locale.ROOT)
        val oplus = oplusRomProp?.trim()?.takeIf { it.isNotEmpty() }
        val oxygen = oxygenProp?.trim()?.takeIf { it.isNotEmpty() }
        val realme = realmeProp?.trim()?.takeIf { it.isNotEmpty() }

        val isRealme = b == "realme" || m == "realme" || realme != null
        val isOnePlus = b == "oneplus" || m == "oneplus"
        val isOppo = b == "oppo" || m == "oppo" || oplus != null

        val detectedBrand = when {
            isRealme -> OemLiveBrand.REALME_UI
            isOnePlus && (oxygen != null || d.contains("oxygen")) -> OemLiveBrand.OXYGEN_OS
            isOnePlus || isOppo -> OemLiveBrand.COLOR_OS
            else -> OemLiveBrand.STANDARD
        }

        val rawVersion = when (detectedBrand) {
            OemLiveBrand.REALME_UI -> realme ?: oplus
            OemLiveBrand.OXYGEN_OS -> oxygen ?: oplus
            OemLiveBrand.COLOR_OS -> oplus
            OemLiveBrand.STANDARD -> null
        }
        val parsedMajor = parseMajorVersion(rawVersion) ?: inferDefaultOplusMajor(detectedBrand, sdkInt)

        return OemLiveEnvironment(
            brand = detectedBrand,
            majorVersion = parsedMajor,
            rawRomVersion = rawVersion,
            sdkInt = sdkInt,
        )
    }

    /** 从形如 "V16.0.0"、"V15.0.1"、"16.0"、"OxygenOS 16.0" 的属性串中解析主版本号。 */
    internal fun parseMajorVersion(raw: String?): Int? {
        if (raw.isNullOrBlank()) return null
        val num = MAJOR_VERSION_REGEX.find(raw)?.groupValues?.getOrNull(1)?.toIntOrNull() ?: return null
        return num.takeIf { it in 1..99 }
    }

    /** 当部分机型屏蔽系统属性读取时，按 Android SDK 级别保守推断 OPLUS 主版本。 */
    private fun inferDefaultOplusMajor(brand: OemLiveBrand, sdkInt: Int): Int? = when (brand) {
        OemLiveBrand.COLOR_OS, OemLiveBrand.OXYGEN_OS -> when {
            sdkInt >= 36 -> 16
            sdkInt == 35 -> 15
            sdkInt == 34 -> 14
            sdkInt == 33 -> 13
            else -> null
        }
        OemLiveBrand.REALME_UI -> when {
            sdkInt >= 36 -> 7
            sdkInt == 35 -> 6
            sdkInt == 34 -> 5
            else -> null
        }
        OemLiveBrand.STANDARD -> null
    }

    /** 安全反射读取只读系统属性，兼容非公开 API 拦截与 JVM 单测环境。 */
    @SuppressLint("PrivateApi")
    private fun readSystemProperty(key: String): String? = runCatching {
        val cls = Class.forName("android.os.SystemProperties")
        val method = cls.getMethod("get", String::class.java, String::class.java)
        (method.invoke(null, key, "") as? String)?.trim()?.takeIf { it.isNotEmpty() }
    }.getOrNull()

    /**
     * 打开 ColorOS 流体云 / Android 16 实时更新系统授权页面。
     * 按以下顺序多级安全兜底：
     * 1. Android 16 原生 `ACTION_APP_NOTIFICATION_PROMOTION_SETTINGS`（ColorOS 16 优先直达）
     * 2. ColorOS 专属流体云 / Live Alerts 设置页 Intent
     * 3. 标准应用通知设置页 → 应用详情页
     */
    fun openFluidCloudSettings(context: Context, env: OemLiveEnvironment = detect()) {
        val candidates = ArrayList<Intent>()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA && env.supportsPromotedLiveUpdates) {
            candidates += Intent(Settings.ACTION_APP_NOTIFICATION_PROMOTION_SETTINGS).apply {
                putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
            }
        }

        if (env.isOplusFamily) {
            candidates += Intent("com.oplus.settings.action.LIVE_ALERTS_SETTINGS").apply {
                putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
            }
            candidates += Intent().setClassName(
                "com.android.settings",
                "com.oplus.settings.feature.accessibility.LiveAlertsSettingsActivity",
            )
            candidates += Intent("com.coloros.settings.action.LIVE_ALERTS_SETTINGS")
        }

        candidates += Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
            putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
        }
        candidates += Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
            data = Uri.fromParts("package", context.packageName, null)
        }

        for (intent in candidates) {
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            if (runCatching { context.startActivity(intent) }.isSuccess) {
                return
            }
        }
    }

    /** 打开应用详情页以便用户在 ColorOS 中检查电池后台活动策略与后台保活权限。 */
    fun openBackgroundBatterySettings(context: Context) {
        val details = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
            data = Uri.fromParts("package", context.packageName, null)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        if (runCatching { context.startActivity(details) }.isSuccess) return
        val fallback = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
            putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        runCatching { context.startActivity(fallback) }
    }
}

/** 将 Android API 级别映射为人类可读的版本号，用于旧版降级提示标签。 */
private fun androidVersionNumber(sdkInt: Int): Int? = when (sdkInt) {
    36 -> 16
    35 -> 15
    34 -> 14
    33 -> 13
    32, 31 -> 12
    30 -> 11
    29 -> 10
    28 -> 9
    27, 26 -> 8
    else -> null
}
