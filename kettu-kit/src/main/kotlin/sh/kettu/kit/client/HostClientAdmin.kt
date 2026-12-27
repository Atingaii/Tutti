package sh.kettu.kit.client

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import sh.kettu.kit.account.DelegatedDaemon
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.arr
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.bytes
import sh.kettu.kit.core.int
import sh.kettu.kit.core.str
import sh.kettu.kit.core.strVal
import sh.kettu.kit.remote.RelayRoutingMode
import sh.kettu.kit.model.AgentStatus
import sh.kettu.kit.model.AutoCompactSettings
import sh.kettu.kit.model.ClaudeSettingChange
import sh.kettu.kit.model.ClaudeSettings
import sh.kettu.kit.model.ClockRequest
import sh.kettu.kit.model.ComputerUseStatus
import sh.kettu.kit.model.ContextBreakdown
import sh.kettu.kit.model.DeviceActivity
import sh.kettu.kit.model.DeviceReport
import sh.kettu.kit.model.DiagnosticsStopRecordingResult
import sh.kettu.kit.model.DiscoveryRequestEvent
import sh.kettu.kit.model.EnvironmentInfo
import sh.kettu.kit.model.HarnessUninstall
import sh.kettu.kit.model.HostDetails
import sh.kettu.kit.model.HostDiagnosticsStatus
import sh.kettu.kit.model.HostDrive
import sh.kettu.kit.model.HostLoadWatch
import sh.kettu.kit.model.HostSettings
import sh.kettu.kit.model.HostSettingsPatch
import sh.kettu.kit.model.HostUpdateStatus
import sh.kettu.kit.model.LightAgent
import sh.kettu.kit.model.MemoryBackendStatusResponse
import sh.kettu.kit.model.MemoryDraft
import sh.kettu.kit.model.MemoryEntry
import sh.kettu.kit.model.MemoryImportResult
import sh.kettu.kit.model.MemoryImportScan
import sh.kettu.kit.model.MemoryImportSource
import sh.kettu.kit.model.MemoryListResult
import sh.kettu.kit.model.MemoryOverview
import sh.kettu.kit.model.MemoryProvidersConfig
import sh.kettu.kit.model.MemoryScope
import sh.kettu.kit.model.ModelJson
import sh.kettu.kit.model.OwnRelayCheck
import sh.kettu.kit.model.OwnRelayProblem
import sh.kettu.kit.model.PathCompletion
import sh.kettu.kit.model.RemoteAccessStatus
import sh.kettu.kit.model.ReportContext
import sh.kettu.kit.model.ReportDraft
import sh.kettu.kit.model.ReportExtra
import sh.kettu.kit.model.ReportNotBuiltException
import sh.kettu.kit.model.ReportNotSubmittedException
import sh.kettu.kit.model.ReportOrigin
import sh.kettu.kit.model.ReportRange
import sh.kettu.kit.model.ResetSpendCode
import sh.kettu.kit.model.SshVaultSnapshot
import sh.kettu.kit.model.SubmittedReport
import sh.kettu.kit.model.UpdateConfirmationAction
import sh.kettu.kit.model.UsageScope
import sh.kettu.kit.model.UsageStatus
import sh.kettu.kit.model.UsageSummary
import sh.kettu.kit.model.UsageTotal
import java.util.Base64
import java.util.UUID

// ============================================================================
// 主机设置、远程访问、配对、更新、Harnesses、Memory、Usage 与 HostLoad RPC
// （1:1 对照 HostClient+Admin / Harnesses / Memory / Usage / HostLoad.swift）
// ============================================================================

// ----------------------------------------------------------------------------
// 主机设置
// ----------------------------------------------------------------------------

suspend fun HostClient.hostSettings(): HostSettings = call("settings.get")

suspend fun HostClient.updateHostSettings(patch: HostSettingsPatch): HostSettings =
    call("settings.update", buildJsonObject { put("patch", patch.json) })

suspend fun HostClient.setAgentBinary(harnessId: String, path: String): HostSettings =
    call("settings.setAgentBinary", buildJsonObject {
        put("harnessId", harnessId)
        put("path", path)
    })

suspend fun HostClient.setShellPath(path: String): HostSettings =
    call("settings.setShellPath", buildJsonObject { put("path", path) })

suspend fun HostClient.addAgent(harnessId: String, name: String, folder: String?): String =
    call("settings.addAgent", buildJsonObject {
        put("harnessId", harnessId)
        put("name", name)
        put("folder", folder?.let { JsonPrimitive(it) } ?: JsonNull)
    })

suspend fun HostClient.renameAgent(agentId: String, name: String) {
    send("settings.renameAgent", buildJsonObject {
        put("agentId", agentId)
        put("name", name)
    })
}

suspend fun HostClient.removeAgent(agentId: String, trash: Boolean) {
    send("settings.removeAgent", buildJsonObject {
        put("agentId", agentId)
        put("trash", trash)
    })
}

suspend fun HostClient.setAgentColor(agentId: String, color: String) {
    send("settings.setAgentColor", buildJsonObject {
        put("agentId", agentId)
        put("color", color)
    })
}

// ----------------------------------------------------------------------------
// 远程访问、配对设备与自建中继
// ----------------------------------------------------------------------------

suspend fun HostClient.remoteStatus(): RemoteAccessStatus = call("remote.status")

/** Host-only (or desktop/web-admin daemon) RPC: Android paired devices receive `forbidden`. */
suspend fun HostClient.openPairing(): Int? = callNullable("remote.pair")

/** Host-only (or desktop/web-admin daemon) RPC: Android paired devices receive `forbidden`. */
suspend fun HostClient.closePairing(codeId: Int) {
    send("remote.closePairing", buildJsonObject { put("codeId", codeId) })
}

/** Host-only (or desktop/web-admin daemon) RPC: Android paired devices receive `forbidden`. */
suspend fun HostClient.answerPairing(codeId: Int, add: Boolean, name: String) {
    send("remote.answerPairing", buildJsonObject {
        put("codeId", codeId)
        put("add", add)
        put("name", name)
    })
}

/** Fetches the currently waiting same-account discovery request on the host, or null if none. */
suspend fun HostClient.pendingDiscovery(): DiscoveryRequestEvent? {
    val raw = channel.requestNull("remote.pendingDiscovery") ?: return null
    if (raw is JsonNull) return null
    return DiscoveryRequestEvent.fromJson(raw)
}

/**
 * Approves or declines a same-account discovery pairing request on the host.
 * Returns true when this answer counted, or false when the host replied `"gone"`.
 */
suspend fun HostClient.answerDiscovery(requestId: Int, add: Boolean, name: String): Boolean {
    val raw = channel.request(
        "remote.answerDiscovery",
        buildJsonObject {
            put("requestId", requestId)
            put("add", add)
            put("name", name)
        },
    )
    val text = (raw as? JsonPrimitive)?.takeIf { it.isString }?.content
    return text != "gone"
}

/** daemon 对 `account.attach` RPC 的处理结果。 */
data class AccountAttachResult(
    val status: Status,
    val accountId: String?,
    val clientId: String?,
) {
    enum class Status(val rawValue: String) {
        ATTACHED("attached"),
        ALREADY_SIGNED_IN("already_signed_in"),
        OTHER_ACCOUNT("other_account"),
        UNSUPPORTED("unsupported");

        companion object {
            fun fromRaw(raw: String?): Status? = entries.firstOrNull { it.rawValue == raw }
        }
    }
}

/** 经端到端加密通道为未登录的 daemon 挂载代签发账号凭证。 */
suspend fun HostClient.accountAttach(delegated: DelegatedDaemon): AccountAttachResult {
    val result = channel.request(
        "account.attach",
        buildJsonObject {
            put(
                "account",
                buildJsonObject {
                    put("id", delegated.account.id)
                    put("email", delegated.account.email)
                    put("name", delegated.account.name?.let { JsonPrimitive(it) } ?: JsonNull)
                    put("avatarUrl", delegated.account.avatarUrl?.let { JsonPrimitive(it) } ?: JsonNull)
                },
            )
            put("subscription", delegated.subscription)
            put("refreshToken", delegated.refreshToken)
        },
    ) as? JsonObject
    val status = AccountAttachResult.Status.fromRaw(result?.str("status"))
        ?: throw HostRpcException("internal", "Invalid account.attach result")
    return AccountAttachResult(
        status = status,
        accountId = result?.str("accountId"),
        clientId = result?.str("clientId"),
    )
}

suspend fun HostClient.renameDevice(id: String, name: String) {
    val result = channel.request("remote.renameDevice", buildJsonObject {
        put("id", id)
        put("name", name)
    })
    val failure = (result as? JsonPrimitive)?.takeIf { it.isString }?.content
    if (failure != null) throw HostRpcException(failure, failure)
}

/** Removes a paired device; on current hosts a paired device may only remove itself. */
suspend fun HostClient.removeDevice(id: String) {
    val result = channel.request("remote.removeDevice", buildJsonObject { put("id", id) })
    val failure = (result as? JsonPrimitive)?.takeIf { it.isString }?.content
    if (failure != null) throw HostRpcException(failure, failure)
}

suspend fun HostClient.deviceActivity(id: String): List<DeviceActivity> =
    call("remote.activity", buildJsonObject { put("id", id) })

/** Host-only RPC: paired devices receive `forbidden` on current hosts. */
suspend fun HostClient.resetRemoteAccess() {
    send("remote.reset")
}

suspend fun HostClient.retryDirect() {
    send("remote.retryDirect")
}

suspend fun HostClient.retryRelay() {
    send("remote.retryRelay")
}

/** Triggers a fresh latency probe across official relay regions on the host. */
suspend fun HostClient.measureRelays() {
    send("remote.measureRelays")
}

private fun parseOwnRelayCheck(result: JsonObject?, fallbackUrl: String): OwnRelayCheck {
    if (result?.bool("ok") == true) {
        val features = result.arr("features")?.mapNotNull { it.strVal() }
        return OwnRelayCheck.Ok(
            url = result.str("url") ?: fallbackUrl,
            pin = result.str("pin"),
            version = result.str("version"),
            id = result.str("id"),
            features = features,
        )
    }
    return OwnRelayCheck.Failed(OwnRelayProblem.fromRaw(result?.str("problem")))
}

/** Host-only (or web-admin daemon) RPC: Android paired devices receive `forbidden`. */
suspend fun HostClient.useOwnRelay(url: String, key: String?, pin: String?): OwnRelayCheck {
    val result = channel.request("remote.useOwnRelay", buildJsonObject {
        put("url", url)
        put("key", key?.let { JsonPrimitive(it) } ?: JsonNull)
        put("pin", pin?.let { JsonPrimitive(it) } ?: JsonNull)
    }) as? JsonObject
    return parseOwnRelayCheck(result, url)
}

/** Host-only (or web-admin daemon) RPC: adds a self-hosted relay (`remote.addOwnRelay`; `forbidden` for Android). */
suspend fun HostClient.addOwnRelay(
    url: String,
    key: String?,
    pin: String?,
    name: String? = null,
): OwnRelayCheck {
    val result = channel.request("remote.addOwnRelay", buildJsonObject {
        put("url", url)
        put("key", key?.let { JsonPrimitive(it) } ?: JsonNull)
        put("pin", pin?.let { JsonPrimitive(it) } ?: JsonNull)
        if (name != null) put("name", JsonPrimitive(name))
    }) as? JsonObject
    return parseOwnRelayCheck(result, url)
}

/** Host-only (or web-admin daemon) RPC: updates a self-hosted relay (`remote.updateOwnRelay`; `forbidden` for Android). */
suspend fun HostClient.updateOwnRelay(
    id: String,
    name: String? = null,
    includeName: Boolean = name != null,
    url: String? = null,
    key: String? = null,
    includeKey: Boolean = key != null,
    pin: String? = null,
    includePin: Boolean = pin != null,
    enabled: Boolean? = null,
): OwnRelayCheck {
    val result = channel.request("remote.updateOwnRelay", buildJsonObject {
        put("id", id)
        if (includeName) put("name", name?.let { JsonPrimitive(it) } ?: JsonNull)
        if (url != null) put("url", url)
        if (includeKey) put("key", key?.let { JsonPrimitive(it) } ?: JsonNull)
        if (includePin) put("pin", pin?.let { JsonPrimitive(it) } ?: JsonNull)
        if (enabled != null) put("enabled", enabled)
    }) as? JsonObject
    return parseOwnRelayCheck(result, url ?: "")
}

/** Host-only (or web-admin daemon) RPC: removes a self-hosted relay (`remote.removeOwnRelay`; `forbidden` for Android). */
suspend fun HostClient.removeOwnRelay(id: String) {
    send("remote.removeOwnRelay", buildJsonObject { put("id", id) })
}

/** Host-only (or web-admin daemon) RPC: reorders relay slots (`remote.reorderRelays`; `forbidden` for Android). */
suspend fun HostClient.reorderRelays(order: List<String>) {
    send("remote.reorderRelays", buildJsonObject {
        put("order", JsonArray(order.map { JsonPrimitive(it) }))
    })
}

/** Host-only (or web-admin daemon) RPC: sets relay routing mode (`remote.setRelayMode`; `forbidden` for Android). */
suspend fun HostClient.setRelayMode(mode: RelayRoutingMode) {
    send("remote.setRelayMode", buildJsonObject { put("mode", mode.rawValue) })
}

// ----------------------------------------------------------------------------
// 主机详情、更新器、路径补全、清空会话与问题报告
// ----------------------------------------------------------------------------

suspend fun HostClient.hostDetails(): HostDetails = call("host.info")

/** Read-only computer use runtime status of the host (driver availability and system permissions). */
suspend fun HostClient.computerStatus(): ComputerUseStatus = call("computer.status")

suspend fun HostClient.updateStatus(): HostUpdateStatus = call("updates.status")

suspend fun HostClient.checkForUpdate(): HostUpdateStatus = call("updates.check")

/** 开始下载更新；新版主机同步返回最新更新状态，旧版主机返回 `null`。 */
suspend fun HostClient.downloadUpdate(): HostUpdateStatus? {
    val raw = channel.request("updates.download") ?: return null
    if (raw is JsonNull) return null
    return runCatching { ModelJson.decodeFromJsonElement<HostUpdateStatus>(raw) }.getOrNull()
}

/** 请求主机重启以安装已就绪的更新；新版主机同步返回最新更新状态，旧版主机返回 `null`。 */
suspend fun HostClient.restartToUpdate(): HostUpdateStatus? {
    val raw = channel.request("updates.restart") ?: return null
    if (raw is JsonNull) return null
    return runCatching { ModelJson.decodeFromJsonElement<HostUpdateStatus>(raw) }.getOrNull()
}

/** 取消正在进行的下载、待确认请求或空闲等待；新版主机同步返回最新更新状态，旧版主机返回 `null`。 */
suspend fun HostClient.cancelUpdate(): HostUpdateStatus? {
    val raw = channel.request("updates.cancel") ?: return null
    if (raw is JsonNull) return null
    return runCatching { ModelJson.decodeFromJsonElement<HostUpdateStatus>(raw) }.getOrNull()
}

/** 响应主机待确认的更新时机请求（立即重启 / 空闲后重启 / 取消），并返回最新更新状态。 */
suspend fun HostClient.confirmUpdate(
    requestId: String,
    action: UpdateConfirmationAction,
): HostUpdateStatus = call(
    "updates.confirm",
    buildJsonObject {
        put("requestId", requestId)
        put("action", action.rawValue)
    },
)

suspend fun HostClient.dismissUpdate() {
    send("updates.dismiss")
}

suspend fun HostClient.completePath(typed: String): PathCompletion =
    call("paths.complete", buildJsonObject { put("path", typed) })

/**
 * The ready drive roots of a Windows host (`C:\`, `D:\`, ...) in letter order; other systems
 * return an empty list. Older hosts without `paths.drives` throw `unknown_method`.
 */
suspend fun HostClient.listDrives(): List<String> = call("paths.drives")

/** Convenience wrapper returning ready drive roots as [HostDrive] entries. */
suspend fun HostClient.drives(): List<HostDrive> = listDrives().map(::HostDrive)

suspend fun HostClient.removeAllSessions() {
    send("sessions.removeAll")
}

// ----------------------------------------------------------------------------
// Diagnostics & Debug Mode
// ----------------------------------------------------------------------------

/** Current diagnostics state: active recording, debug mode status, and supported host actions. */
suspend fun HostClient.diagnosticsStatus(): HostDiagnosticsStatus = call("diagnostics.status")

/** Starts recording steps to reproduce on the host; desktop hosts only. */
suspend fun HostClient.startDiagnosticsRecording(): HostDiagnosticsStatus = call("diagnostics.startRecording")

/** Stops recording steps to reproduce on the host and returns the recorded span; desktop hosts only. */
suspend fun HostClient.stopDiagnosticsRecording(): DiagnosticsStopRecordingResult = call("diagnostics.stopRecording")

/** Deletes detailed record log files on the host; refused while detailed records are on. */
suspend fun HostClient.clearVerboseRecords() {
    send("diagnostics.clearVerbose")
}

/** Restarts the desktop app normally (leaving debug mode); never enables debug mode. */
suspend fun HostClient.restartNormally() {
    channel.requestNull("diagnostics.restartNormally")
}

suspend fun HostClient.buildReport(
    description: String,
    range: ReportRange,
    extras: List<ReportExtra>,
    context: ReportContext? = null,
): DeviceReport {
    val request = buildJsonObject {
        put("description", description)
        put("range", range.toJson())
        put("extras", JsonArray(extras.map { JsonPrimitive(it.rawValue) }))
        put("context", context?.toJson() ?: JsonNull)
    }
    val answer = channel.request("host.report", buildJsonObject { put("request", request) }) as? JsonObject
    if (answer?.bool("ok") != true) {
        throw ReportNotBuiltException(answer?.str("reason") ?: "failed")
    }
    val ref = answer.str("ref")
    val zip = answer.bytes("zip")
    if (ref == null || zip == null) throw ReportNotBuiltException("failed")
    val files = answer["files"]
        ?.let { runCatching { ModelJson.decodeFromJsonElement<List<DeviceReport.File>>(it) }.getOrNull() }
        ?: emptyList()
    return DeviceReport(
        files = files,
        size = answer.int("size") ?: zip.size,
        ref = ref,
        zip = zip,
    )
}

suspend fun HostClient.submitReport(ref: String): SubmittedReport {
    val answer = channel.request("host.submitReport", buildJsonObject { put("ref", ref) }) as? JsonObject
    val id = answer?.str("id")
    if (answer?.bool("ok") != true || id == null) {
        throw ReportNotSubmittedException(answer?.str("reason") ?: "failed")
    }
    return SubmittedReport(
        id = id,
        version = answer.str("version") ?: "",
        system = answer.str("system") ?: "",
    )
}

// ----------------------------------------------------------------------------
// Harnesses 生命周期、环境、认证、供应商凭据、自动压缩与重置额度
// ----------------------------------------------------------------------------

suspend fun HostClient.logOut(agentId: String) {
    send("agents.logout", buildJsonObject { put("agentId", agentId) })
}

suspend fun HostClient.updateProgram(agentId: String) {
    send("agents.updateCli", buildJsonObject { put("agentId", agentId) })
}

suspend fun HostClient.updateAgent(agentId: String) {
    send("agents.update", buildJsonObject { put("agentId", agentId) })
}

suspend fun HostClient.installAgent(agentId: String, method: String? = null) {
    send("agents.install", buildJsonObject {
        put("agentId", agentId)
        if (method != null) put("method", method)
    })
}

suspend fun HostClient.refreshAccount(agentId: String) {
    send("agents.refreshAccount", buildJsonObject { put("agentId", agentId) })
}

suspend fun HostClient.claudeSettings(agentId: String): ClaudeSettings =
    call("agents.claudeSettings", buildJsonObject { put("agentId", agentId) })

suspend fun HostClient.setClaudeSetting(agentId: String, change: ClaudeSettingChange) {
    send("agents.setClaudeSetting", buildJsonObject {
        put("agentId", agentId)
        put("change", change.toJson())
    })
}

suspend fun HostClient.autoCompact(agentId: String): AutoCompactSettings =
    call("agents.autoCompact", buildJsonObject { put("agentId", agentId) })

suspend fun HostClient.setAutoCompact(agentId: String, model: String?, value: Int?) {
    send("agents.setAutoCompact", buildJsonObject {
        put("agentId", agentId)
        put("change", buildJsonObject {
            put("model", model?.let { JsonPrimitive(it) } ?: JsonNull)
            put("value", value?.let { JsonPrimitive(it) } ?: JsonNull)
        })
    })
}

suspend fun HostClient.spendReset(agentId: String, creditId: String, requestId: UUID): ResetSpendCode {
    val result = channel.request("agents.spendReset", buildJsonObject {
        put("agentId", agentId)
        put("creditId", creditId)
        put("requestId", requestId.toString().lowercase())
    }) as? JsonObject
    val codeEl = result?.get("code") ?: JsonPrimitive("other")
    return ModelJson.decodeFromJsonElement(codeEl)
}

suspend fun HostClient.lightAgents(): List<LightAgent> {
    val result = channel.request("agents.lightAgents") as? JsonObject
    val agentsEl = result?.get("agents") ?: JsonArray(emptyList())
    return ModelJson.decodeFromJsonElement(agentsEl)
}

suspend fun HostClient.draftReport(
    origin: ReportOrigin?,
    sessionId: String?,
    agentId: String?,
    error: String?,
    language: String,
): ReportDraft = call("agents.draftReport", buildJsonObject {
    put("origin", origin?.let { JsonPrimitive(it.rawValue) } ?: JsonNull)
    put("sessionId", sessionId?.let { JsonPrimitive(it) } ?: JsonNull)
    put("agentId", agentId?.let { JsonPrimitive(it) } ?: JsonNull)
    put("error", error?.let { JsonPrimitive(it) } ?: JsonNull)
    put("language", language)
})

suspend fun HostClient.checkAgentUpdates(): List<AgentStatus> = call("agents.checkUpdates")

suspend fun HostClient.agentEnvironment(): EnvironmentInfo = call("agents.environment")

suspend fun HostClient.reloadEnvironment(): List<AgentStatus> = call("agents.reloadEnvironment")

suspend fun HostClient.checkAgents(agentId: String? = null): List<AgentStatus> =
    call("agents.check", buildJsonObject {
        if (agentId != null) put("agentId", agentId)
    })

suspend fun HostClient.reinstallHarness(agentId: String) {
    send("agents.reinstall", buildJsonObject { put("agentId", agentId) })
}

suspend fun HostClient.uninstallHarness(agentId: String, removeProgram: Boolean): HarnessUninstall =
    call("agents.uninstall", buildJsonObject {
        put("agentId", agentId)
        put("removeProgram", removeProgram)
    })

/**
 * Uninstalls a harness on the host in the same 3-step sequence as desktop and iOS:
 * 1. `agents.uninstall` to remove Kettu-managed files (and optionally run the CLI uninstaller).
 * 2. `settings.removeAgent(..., trash = false)` for every registered agent on this harness.
 * 3. `settings.update` with `agents.<harnessId> = { uninstalled: true, enabled: false }`.
 */
suspend fun HostClient.uninstallHarnessAndUpdateSettings(
    harnessId: String,
    agents: List<AgentStatus>,
    removeProgram: Boolean,
): HarnessUninstall {
    val result = uninstallHarness(harnessId, removeProgram = removeProgram)
    val registeredIds = agents
        .filter { it.harnessKey == harnessId && it.registered != false }
        .map { it.id }
        .distinct()
    for (id in registeredIds) {
        removeAgent(id, trash = false)
    }
    updateHostSettings(HostSettingsPatch().uninstalled(harnessId))
    return result
}

suspend fun HostClient.retryAgent(agentId: String) {
    send("agents.retry", buildJsonObject { put("agentId", agentId) })
}

suspend fun HostClient.cancelAgentTask(agentId: String) {
    send("agents.cancelTask", buildJsonObject { put("agentId", agentId) })
}

suspend fun HostClient.skipAgentUpdate(agentId: String) {
    send("agents.skipUpdate", buildJsonObject { put("agentId", agentId) })
}

suspend fun HostClient.unskipAgentUpdate(agentId: String) {
    send("agents.unskipUpdate", buildJsonObject { put("agentId", agentId) })
}

suspend fun HostClient.setApiKey(
    agentId: String,
    key: String,
    baseUrl: String? = null,
    model: String? = null,
) {
    send("agents.setApiKey", buildJsonObject {
        put("agentId", agentId)
        put("key", key)
        if (!baseUrl.isNullOrEmpty()) put("baseUrl", baseUrl)
        if (!model.isNullOrEmpty()) put("model", model)
    })
}

suspend fun HostClient.clearApiKey(agentId: String) {
    send("agents.clearApiKey", buildJsonObject { put("agentId", agentId) })
}

private suspend fun HostClient.providerAction(
    agentId: String,
    providerId: String,
    action: String,
    extra: Map<String, JsonPrimitive>,
) {
    send("agents.providerAction", buildJsonObject {
        put("agentId", agentId)
        put("providerId", providerId)
        put("action", action)
        for ((k, v) in extra) put(k, v)
    })
}

suspend fun HostClient.activateProvider(agentId: String, providerId: String, credentialId: String) {
    providerAction(agentId, providerId, "activate", mapOf("credentialId" to JsonPrimitive(credentialId)))
}

suspend fun HostClient.logOutProvider(agentId: String, providerId: String, credentialId: String) {
    providerAction(agentId, providerId, "logout", mapOf("credentialId" to JsonPrimitive(credentialId)))
}

suspend fun HostClient.setProviderKey(agentId: String, providerId: String, key: String) {
    providerAction(agentId, providerId, "set-key", mapOf("key" to JsonPrimitive(key)))
}

// ----------------------------------------------------------------------------
// Memory 记忆系统
// ----------------------------------------------------------------------------

suspend fun HostClient.memoryOverview(): MemoryOverview = call("memory.overview")

suspend fun HostClient.memoryEntries(scope: MemoryScope): List<MemoryEntry> =
    call("memory.list", buildJsonObject { put("scope", scope.toJson()) })

/**
 * Paged / semantic memory listing with `hasMore`, `total`, and `mode` metadata (`memory.query`).
 * Degrades cleanly to `memory.list` on older hosts that do not implement `memory.query`.
 */
suspend fun HostClient.queryMemory(
    scope: MemoryScope,
    query: String? = null,
    offset: Int? = null,
    limit: Int? = null,
): MemoryListResult = try {
    call(
        "memory.query",
        buildJsonObject {
            put("scope", scope.toJson())
            if (query != null) put("query", query)
            if (offset != null) put("offset", offset)
            if (limit != null) put("limit", limit)
        },
    )
} catch (e: HostRpcException) {
    if (!e.isMethodUnavailable) throw e
    val fallback = memoryEntries(scope)
    val q = query?.trim().orEmpty()
    val filtered = if (q.isEmpty()) {
        fallback
    } else {
        fallback.filter {
            it.title.contains(q, ignoreCase = true) ||
                it.description.contains(q, ignoreCase = true) ||
                it.body.contains(q, ignoreCase = true)
        }
    }
    val start = (offset ?: 0).coerceAtLeast(0).coerceAtMost(filtered.size)
    val slice = if (limit != null && limit > 0) {
        filtered.subList(start, (start + limit).coerceAtMost(filtered.size))
    } else {
        filtered.subList(start, filtered.size)
    }
    MemoryListResult(
        items = slice,
        hasMore = start + slice.size < filtered.size,
        total = filtered.size,
        mode = "keyword",
    )
}

/**
 * Reads a single memory entry by scope and ID (`memory.get`); returns null when absent
 * or when connected to an older host that does not implement `memory.get`.
 */
suspend fun HostClient.memoryEntry(scope: MemoryScope, id: String): MemoryEntry? = try {
    callNullable(
        "memory.get",
        buildJsonObject {
            put("scope", scope.toJson())
            put("id", id)
        },
    )
} catch (e: HostRpcException) {
    if (e.isMethodUnavailable) null else throw e
}

suspend fun HostClient.saveMemory(scope: MemoryScope, id: String?, draft: MemoryDraft): MemoryEntry =
    call("memory.save", buildJsonObject {
        put("scope", scope.toJson())
        put("id", id?.let { JsonPrimitive(it) } ?: JsonNull)
        put("draft", draft.toJson())
    })

suspend fun HostClient.removeMemory(scope: MemoryScope, id: String) {
    send("memory.remove", buildJsonObject {
        put("scope", scope.toJson())
        put("id", id)
    })
}

suspend fun HostClient.moveMemoryToGlobal(project: String, id: String): MemoryEntry =
    call("memory.moveToGlobal", buildJsonObject {
        put("project", project)
        put("id", id)
    })

suspend fun HostClient.setMemoryEnabled(enabled: Boolean) {
    send("memory.setEnabled", buildJsonObject { put("enabled", enabled) })
}

/** Updates default and per-layer memory provider routing (`memory.setProviders`). */
suspend fun HostClient.setMemoryProviders(providers: MemoryProvidersConfig): MemoryProvidersConfig =
    call("memory.setProviders", providers.toJson())

/** Probes live health, summary, counts, and quota for a memory backend (`memory.backendStatus`). */
suspend fun HostClient.memoryBackendStatus(backendId: String): MemoryBackendStatusResponse =
    call("memory.backendStatus", buildJsonObject { put("backendId", backendId) })

suspend fun HostClient.memoryImportScan(): MemoryImportScan = call("memory.importScan")

suspend fun HostClient.importMemory(
    sources: List<MemoryImportSource>,
    global: List<String>,
): MemoryImportResult = call("memory.import", buildJsonObject {
    put(
        "sources",
        JsonArray(
            sources.map { src ->
                buildJsonObject {
                    put("agentId", src.agentId)
                    put("project", src.project)
                }
            },
        ),
    )
    put("global", JsonArray(global.map { JsonPrimitive(it) }))
})

// ----------------------------------------------------------------------------
// Usage 用量统计与上下文拆解、HostLoad 实时负载监听
// ----------------------------------------------------------------------------

suspend fun HostClient.usageSummary(
    dayStarts: List<Double>,
    from: Double,
    to: Double,
    scope: UsageScope,
    clock: ClockRequest? = null,
): UsageSummary = call("usage.summary", buildJsonObject {
    put("dayStarts", JsonArray(dayStarts.map { JsonPrimitive(it) }))
    put("from", from)
    put("to", to)
    put("scope", scope.rawValue)
    if (clock != null) put("clock", ModelJson.encodeToJsonElement(clock))
})

suspend fun HostClient.usageTotal(from: Double, to: Double): UsageTotal =
    call("usage.total", buildJsonObject {
        put("from", from)
        put("to", to)
    })

suspend fun HostClient.usageStatus(): UsageStatus = call("usage.status")

suspend fun HostClient.syncUsage() {
    send("usage.sync")
}

suspend fun HostClient.reimportUsage(agentId: String) {
    send("usage.reimport", buildJsonObject { put("agentId", agentId) })
}

suspend fun HostClient.clearUsageRecord() {
    send("usage.clearRecord")
}

suspend fun HostClient.context(sessionId: String): ContextBreakdown? =
    callNullable("sessions.context", buildJsonObject { put("sessionId", sessionId) })

suspend fun HostClient.refreshLimits(agentId: String) {
    send("agents.refreshLimits", buildJsonObject { put("agentId", agentId) })
}

suspend fun HostClient.watchLoad(): HostLoadWatch = call("host.load.watch")

suspend fun HostClient.unwatchLoad() {
    send("host.load.unwatch")
}

// ----------------------------------------------------------------------------
// Managed SSH Vault
// ----------------------------------------------------------------------------

/**
 * Fetches the safe read-only snapshot of Kettu-managed SSH servers (`sshVault.get`).
 * Degrades cleanly to [SshVaultSnapshot.EMPTY] on older hosts.
 */
suspend fun HostClient.sshVault(): SshVaultSnapshot = try {
    call("sshVault.get")
} catch (e: HostRpcException) {
    if (e.isMethodUnavailable) SshVaultSnapshot.EMPTY else throw e
}
