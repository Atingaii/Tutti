package sh.kettu.kit.client

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.put
import sh.kettu.kit.core.HostChannel
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.bytes
import sh.kettu.kit.core.str
import sh.kettu.kit.model.MobileDevice
import sh.kettu.kit.model.MobileDeviceChrome
import sh.kettu.kit.model.MobileDeviceEnvironment
import sh.kettu.kit.model.MobileDeviceInput
import sh.kettu.kit.model.MobileDeviceScreen
import sh.kettu.kit.model.ModelJson
import java.util.Base64

// ============================================================================
// 主机移动设备（模拟器 / 仿真器 / 真机）投屏与控制 RPC 客户端
// （1:1 对照 MobileDeviceClient.swift 与 SessionActions.swift）
// ============================================================================

/**
 * 面向主机 `devices.*` 接口的强类型 RPC 客户端。
 */
class MobileDeviceClient(
    val channel: HostChannel,
) {
    private fun held(deviceId: String, sessionId: String): JsonObject = buildJsonObject {
        put("deviceId", deviceId)
        put("sessionId", sessionId)
    }

    /** 查询主机可运行哪些移动设备环境及缺失依赖项。 */
    suspend fun environment(): MobileDeviceEnvironment {
        val raw = channel.request("devices.environment")
            ?: throw HostRpcException("internal", "主机对 devices.environment 返回了空响应")
        return ModelJson.decodeFromJsonElement(raw)
    }

    /** 列出主机上所有移动设备（iOS 模拟器、Android 仿真器、USB/网络真机）。 */
    suspend fun list(): List<MobileDevice> {
        val raw = channel.request("devices.list")
        if (raw !is JsonArray) {
            throw HostRpcException("internal", "主机返回了格式错误的设备列表")
        }
        return MobileDevice.listFromJson(raw)
    }

    /**
     * Asks the host to poll simulators and phones while the device list is on screen.
     * Ignores `unknown_method` from older hosts that predate `devices.watchList`.
     */
    suspend fun watchList() {
        try {
            channel.request("devices.watchList")
        } catch (err: HostRpcException) {
            if (err.code != "unknown_method" && err.code != "method_not_found") throw err
        }
    }

    /**
     * Asks the host to stop polling simulators and phones once the device list leaves the screen.
     * Ignores `unknown_method` from older hosts that predate `devices.unwatchList`.
     */
    suspend fun unwatchList() {
        try {
            channel.request("devices.unwatchList")
        } catch (err: HostRpcException) {
            if (err.code != "unknown_method" && err.code != "method_not_found") throw err
        }
    }

    /** 列出已获免审批长期授权的设备 ID 列表。 */
    suspend fun allowed(): List<String> {
        val result = channel.request("devices.allowed") as? JsonObject
        val ids = result?.get("deviceIds") as? JsonArray
            ?: throw HostRpcException("internal", "主机返回了格式错误的授权设备列表")
        return ids.mapNotNull { (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content }
    }

    /** 撤销设备的免审批授权，下次访问需重新征求确认。 */
    suspend fun forget(deviceId: String) {
        channel.request("devices.forget", buildJsonObject { put("deviceId", deviceId) })
    }

    /** 为会话打开（并按需启动）一台设备；仿真器启动后会返回运行期设备 ID。 */
    suspend fun open(deviceId: String, sessionId: String): MobileDevice {
        val raw = channel.request("devices.open", held(deviceId, sessionId))
            ?: throw HostRpcException("internal", "主机对 devices.open 返回了空响应")
        return ModelJson.decodeFromJsonElement(raw)
    }

    /** 从会话释放设备；`shutdown = true` 时同时关闭虚拟设备。 */
    suspend fun close(deviceId: String, sessionId: String, shutdown: Boolean = false) {
        channel.request("devices.close", buildJsonObject {
            put("deviceId", deviceId)
            put("sessionId", sessionId)
            put("shutdown", shutdown)
        })
    }

    /** 开始接收视频流（自下一个关键帧起推帧），并返回已知的屏幕规格。 */
    suspend fun watch(deviceId: String, sessionId: String): MobileDeviceScreen? {
        val result = channel.request("devices.watch", held(deviceId, sessionId)) as? JsonObject ?: return null
        val screenEl = result["screen"] ?: return null
        return runCatching { ModelJson.decodeFromJsonElement<MobileDeviceScreen>(screenEl) }.getOrNull()
    }

    /** 读取模拟器专属外观边框；无边框信息时返回 null。 */
    suspend fun chrome(deviceId: String, sessionId: String): MobileDeviceChrome? {
        val result = channel.request("devices.frame", held(deviceId, sessionId)) as? JsonObject
            ?: throw MobileDeviceChrome.MalformedException()
        return MobileDeviceChrome.read(result)
    }

    /** 停止接收该设备视频流。 */
    suspend fun unwatch(deviceId: String, sessionId: String) {
        channel.request("devices.unwatch", held(deviceId, sessionId))
    }

    /** 确认已解码至序号 `seq`，驱动主机继续下发后续帧。 */
    suspend fun ack(deviceId: String, sessionId: String, seq: Int) {
        channel.request("devices.ack", buildJsonObject {
            put("deviceId", deviceId)
            put("sessionId", sessionId)
            put("seq", seq)
        })
    }

    /** 向设备派发触控、按键、文本或硬件按钮事件。 */
    suspend fun input(deviceId: String, sessionId: String, input: MobileDeviceInput) {
        channel.request("devices.input", buildJsonObject {
            put("deviceId", deviceId)
            put("sessionId", sessionId)
            put("input", input.toJson())
        })
    }

    /** 截取当前设备屏幕并返回原始 PNG 字节数组。 */
    suspend fun screenshot(deviceId: String, sessionId: String): ByteArray {
        val result = channel.request("devices.screenshot", held(deviceId, sessionId)) as? JsonObject
        return result.bytes("png")
            ?: throw HostRpcException("internal", "主机返回了无效的截图数据")
    }

    /** 用户手动接管后将设备交还给 Agent。 */
    suspend fun handBack(deviceId: String, sessionId: String) {
        channel.request("devices.handBack", held(deviceId, sessionId))
    }

    /** 中止 Agent 当前在设备上的操作并将控制权交给用户。 */
    suspend fun stopAgent(deviceId: String, sessionId: String) {
        channel.request("devices.stopAgent", held(deviceId, sessionId))
    }

    /** 读取虚拟设备当前外观主题（`light` 或 `dark`）；不支持时返回 null。 */
    suspend fun appearance(deviceId: String, sessionId: String): String? {
        val result = channel.request("devices.appearance", held(deviceId, sessionId)) as? JsonObject
        return result?.str("appearance")
    }

    /** 切换虚拟设备外观主题为深色或浅色。 */
    suspend fun setAppearance(deviceId: String, sessionId: String, dark: Boolean) {
        channel.request("devices.setAppearance", buildJsonObject {
            put("deviceId", deviceId)
            put("sessionId", sessionId)
            put("appearance", if (dark) "dark" else "light")
        })
    }
}
