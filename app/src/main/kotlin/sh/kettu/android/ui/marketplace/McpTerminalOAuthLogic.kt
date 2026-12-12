package cn.sparkon.tutti.ui.marketplace

import java.net.URI
import cn.sparkon.tutti.app.KettuStrings
import sh.kettu.kit.client.HostClient
import sh.kettu.kit.client.marketOpenConnect
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.model.MarketServer
import sh.kettu.kit.model.McpTerminalApps
import sh.kettu.kit.model.McpTerminalRow

// ============================================================================
// MCP 单服务“同时用于终端”开关（D5）与远程主机浏览器 OAuth 登录纯逻辑
// ============================================================================

/** 单个 MCP 服务详情页中“同时用于终端”行的展示状态快照。 */
internal data class McpServerTerminalUiState(
    /** 当前已开启接管的终端/第三方应用展示名称（去重保序）。 */
    val activeTerminalNames: List<String>,
    /** 主机上是否至少有一个终端/应用开启了 Kettu 接管。 */
    val hasTerminalTakeover: Boolean,
    /** 单服务开关勾选态：`hasTerminalTakeover && server.terminal != false`。 */
    val checked: Boolean,
    /** 存在在 Kettu 之外被改动的配置漂移行列表。 */
    val driftedRows: List<McpTerminalRow>,
)

/** 用户切换单服务“同时用于终端”开关时应执行的动作决策。 */
internal sealed interface McpTerminalToggleAction {
    /** 主机已有终端接管：仅更新此单个服务的 `terminal` 布尔值，绝不改写整机接管开关。 */
    data class UpdateServerTerminal(val updatedServer: MarketServer) : McpTerminalToggleAction

    /**
     * 主机尚未开启任何终端接管，且用户尝试打开此开关：
     * 若之前单独排除过此服务（`terminal == false`），需先确保其不再为 `false`，随后打开终端接管管理弹窗。
     */
    data class OpenTakeoverSetup(val serverToEnable: MarketServer?) : McpTerminalToggleAction

    /** 主机尚无任何终端接管且用户切换为关闭：无需操作。 */
    data object NoOp : McpTerminalToggleAction
}

/** 根据单个服务配置与主机 `market.mcpTerminal` 状态计算终端开关展示态。 */
internal fun computeMcpServerTerminalState(
    server: MarketServer,
    terminalRows: List<McpTerminalRow>,
    agentNames: Map<String, String>,
): McpServerTerminalUiState {
    val activeNames = terminalRows
        .filter { it.on }
        .map { McpTerminalApps.displayName(it.target, agentNames[it.target]) }
        .distinct()
    val hasTakeover = activeNames.isNotEmpty()
    val checked = hasTakeover && server.terminal != false
    val drifted = terminalRows.filter { it.changed > 0 }
    return McpServerTerminalUiState(
        activeTerminalNames = activeNames,
        hasTerminalTakeover = hasTakeover,
        checked = checked,
        driftedRows = drifted,
    )
}

/** 决策单服务“同时用于终端”开关切换后的行为（1:1 对齐桌面端 `mcp-server-page.tsx`）。 */
internal fun decideMcpServerTerminalToggle(
    server: MarketServer,
    hasTerminalTakeover: Boolean,
    desiredChecked: Boolean,
): McpTerminalToggleAction {
    if (!hasTerminalTakeover) {
        if (!desiredChecked) return McpTerminalToggleAction.NoOp
        val toEnable = if (server.terminal == false) server.withTerminal(true) else null
        return McpTerminalToggleAction.OpenTakeoverSetup(serverToEnable = toEnable)
    }
    return McpTerminalToggleAction.UpdateServerTerminal(
        updatedServer = server.withTerminal(desiredChecked),
    )
}

/** 将已接管的终端应用名称列表格式化为自然语言并列短语。 */
internal fun formatTerminalNameList(names: List<String>, isChinese: Boolean): String = when (names.size) {
    0 -> ""
    1 -> names[0]
    2 -> if (isChinese) "${names[0]} 和 ${names[1]}" else "${names[0]} and ${names[1]}"
    else -> if (isChinese) {
        "${names.dropLast(1).joinToString("、")} 和 ${names.last()}"
    } else {
        "${names.dropLast(1).joinToString(", ")}, and ${names.last()}"
    }
}

/** 生成单服务“同时用于终端”行的副标题文案。 */
internal fun formatTerminalSwitchSubtitle(
    state: McpServerTerminalUiState,
    hostName: String,
    isChinese: Boolean = KettuStrings.isChinese(),
): String = if (state.hasTerminalTakeover) {
    val namesPhrase = formatTerminalNameList(state.activeTerminalNames, isChinese)
    KettuStrings.tf("%@ use Kettu's copy when you run them yourself on %@", namesPhrase, hostName)
} else {
    KettuStrings.t("Turn on to choose which terminal apps sync with Kettu")
}

/**
 * 判断 `settings.update` 抛出的异常是否为旧版主机（`< v0.1.57`）不支持 `MarketServer.terminal` 字段。
 */
internal fun isUnsupportedServerTerminalError(error: Throwable): Boolean {
    val rpc = error as? HostRpcException
    val msg = error.message.orEmpty()
    val mentionsTerminal = msg.contains(".terminal") ||
        msg.contains("\"terminal\"") ||
        (msg.contains("terminal", ignoreCase = true) &&
            (msg.contains("Unknown setting", ignoreCase = true) ||
                msg.contains("Unknown key", ignoreCase = true)))
    if (!mentionsTerminal) return false
    return rpc == null ||
        rpc.code == "invalid_params" ||
        rpc.code == "bad_request" ||
        rpc.code == "unsupported"
}

/** 生成旧版主机拒绝 `terminal` 字段时的清晰提示文案。 */
internal fun formatUnsupportedServerTerminalMessage(hostName: String): String =
    KettuStrings.tf(
        "Per-server terminal sync requires a newer version of Tutti on %@. Update Tutti or manage terminal apps directly.",
        hostName,
    )

/** 从 OAuth 链接、官网或服务地址中提取适合按钮与说明展示的域名（不依赖 Android Uri）。 */
internal fun extractOAuthDisplayDomain(
    authUrl: String? = null,
    website: String? = null,
    serverUrl: String? = null,
    fallback: String,
): String {
    fun hostOf(raw: String?): String? {
        val trimmed = raw?.trim().orEmpty()
        if (trimmed.isEmpty()) return null
        val parsed = runCatching { URI(trimmed).host }.getOrNull()
        if (!parsed.isNullOrBlank()) return parsed.removePrefix("www.")
        // 兜底提取 http(s):// 后的首段主机名
        val withoutScheme = trimmed
            .removePrefix("https://")
            .removePrefix("http://")
            .substringBefore('/')
            .substringBefore('?')
            .substringBefore('#')
            .substringBefore(':')
        return withoutScheme.takeIf { it.contains('.') }?.removePrefix("www.")
    }
    return hostOf(authUrl) ?: hostOf(website) ?: hostOf(serverUrl) ?: fallback
}

/** 调用 `market.openConnect` 重新在主机打开 OAuth 登录页的结果分类。 */
internal sealed interface ReopenBrowserOutcome {
    /** 主机成功再次拉起浏览器。 */
    data object Reopened : ReopenBrowserOutcome

    /** 主机无头（`opened == false`）或旧版主机未实现该方法（`unknown_method`），应降级为复制链接。 */
    data object FallbackToCopyLink : ReopenBrowserOutcome

    /** 登录会话已结束或过期（`not_found`），调用方可刷新连接状态确认是否已完成。 */
    data object LoginNotFound : ReopenBrowserOutcome

    /** 其他错误。 */
    data class Failed(val message: String) : ReopenBrowserOutcome
}

/** 统一执行 `market.openConnect` 并分类结果，供安装/重登/会话 OAuth 弹窗复用。 */
internal suspend fun executeMarketOpenConnect(
    client: HostClient,
    loginId: String,
): ReopenBrowserOutcome = try {
    val result = client.marketOpenConnect(loginId)
    if (result.opened) ReopenBrowserOutcome.Reopened else ReopenBrowserOutcome.FallbackToCopyLink
} catch (e: HostRpcException) {
    when (e.code) {
        "unknown_method" -> ReopenBrowserOutcome.FallbackToCopyLink
        "not_found" -> ReopenBrowserOutcome.LoginNotFound
        else -> ReopenBrowserOutcome.Failed(e.message)
    }
} catch (e: Throwable) {
    ReopenBrowserOutcome.Failed(e.message ?: KettuStrings.t("Could not sign in"))
}
