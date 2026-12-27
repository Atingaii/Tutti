package sh.kettu.kit.client

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import sh.kettu.kit.core.HostChannel
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.str
import sh.kettu.kit.model.ModelJson
import sh.kettu.kit.model.TerminalCommand
import sh.kettu.kit.model.TerminalInfo

// ============================================================================
// 主机终端服务强类型 RPC 客户端（1:1 对照 TerminalClient.swift 与 SessionActions.swift）
// ============================================================================

/** The host's answer to `terminals.attach`: the output so far, and the answer's place among the events. */
class TerminalReplay(
    val text: String,
    /** As in `PlacedAnswer.place`. */
    val place: Long?,
)

/**
 * 面向主机终端子进程的强类型 RPC 客户端。
 */
class TerminalClient(
    val channel: HostChannel,
) {
    /** 在项目（或指定子目录）下新建一个终端。 */
    suspend fun create(
        projectPath: String,
        cols: Int,
        rows: Int,
        command: TerminalCommand? = null,
        folder: String? = null,
        sessionId: String? = null,
    ): TerminalInfo {
        val raw = channel.request("terminals.create", buildJsonObject {
            put("projectPath", projectPath)
            put("cols", cols)
            put("rows", rows)
            if (command != null) put("command", ModelJson.encodeToJsonElement(command))
            if (folder != null) put("folder", folder)
            if (sessionId != null) put("sessionId", sessionId)
        }) ?: throw HostRpcException("internal", "主机对 terminals.create 返回了空响应")
        return ModelJson.decodeFromJsonElement(raw)
    }

    /** 列出全部或指定项目的终端（自动忽略旧客户端无法解码的条目）。 */
    suspend fun list(projectPath: String? = null): List<TerminalInfo> {
        val params = buildJsonObject {
            if (projectPath != null) put("projectPath", projectPath)
        }
        val arr = channel.request("terminals.list", params) as? JsonArray ?: return emptyList()
        return arr.mapNotNull { runCatching { ModelJson.decodeFromJsonElement<TerminalInfo>(it) }.getOrNull() }
    }

    /** 重命名终端标签；传入空字符串恢复为自动命令标题。 */
    suspend fun rename(id: String, name: String): TerminalInfo {
        val raw = channel.request("terminals.rename", buildJsonObject {
            put("id", id)
            put("name", name)
        }) ?: throw HostRpcException("internal", "主机对 terminals.rename 返回了空响应")
        return ModelJson.decodeFromJsonElement(raw)
    }

    /**
     * Attaches to a terminal: the output so far, to show first. The `terminal.data` events after
     * [TerminalReplay.place] go on from where it ends; `TerminalStreamCoordinator` joins the two.
     */
    suspend fun attach(id: String): TerminalReplay {
        val answer = channel.requestPlaced("terminals.attach", buildJsonObject { put("id", id) })
        return TerminalReplay((answer.result as? JsonObject)?.str("replay") ?: "", answer.place)
    }

    /** 向终端写入键盘输入数据。 */
    suspend fun input(id: String, data: String) {
        channel.request("terminals.input", buildJsonObject {
            put("id", id)
            put("data", data)
        })
    }

    /** 调整终端行列尺寸。 */
    suspend fun resize(id: String, cols: Int, rows: Int) {
        channel.request("terminals.resize", buildJsonObject {
            put("id", id)
            put("cols", cols)
            put("rows", rows)
        })
    }

    /** 上报已渲染的 UTF-16 字符数，用于终端流控背压。 */
    suspend fun ack(id: String, chars: Int) {
        channel.request("terminals.ack", buildJsonObject {
            put("id", id)
            put("chars", chars)
        })
    }

    /** 终止并移除终端。 */
    suspend fun kill(id: String) {
        channel.request("terminals.kill", buildJsonObject { put("id", id) })
    }

    /** 在已退出的终端槽位重新拉起一个 Shell。 */
    suspend fun restart(id: String): TerminalInfo {
        val raw = channel.request("terminals.restart", buildJsonObject { put("id", id) })
            ?: throw HostRpcException("internal", "主机对 terminals.restart 返回了空响应")
        return ModelJson.decodeFromJsonElement(raw)
    }

    /** 人工接管正在被 Agent 使用的终端；若当前没有运行中的轮次占用则返回 false。 */
    suspend fun takeOver(id: String): Boolean {
        val raw = channel.request("terminals.takeOver", buildJsonObject { put("id", id) })
        return (raw as? JsonPrimitive)?.content?.toBooleanStrictOrNull() ?: false
    }

    /** 将人工接管的终端交还给 Agent 继续执行。 */
    suspend fun handBack(id: String): Boolean {
        val raw = channel.request("terminals.handBack", buildJsonObject { put("id", id) })
        return (raw as? JsonPrimitive)?.content?.toBooleanStrictOrNull() ?: false
    }
}
