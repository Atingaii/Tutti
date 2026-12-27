package sh.kettu.kit.client

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.binaryUploadRef
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.bytes
import sh.kettu.kit.core.int
import sh.kettu.kit.core.str
import sh.kettu.kit.model.BotAvatar
import sh.kettu.kit.model.BotChangeEntry
import sh.kettu.kit.model.BotChanges
import sh.kettu.kit.model.BotChannelBinding
import sh.kettu.kit.model.BotChannelBindingPatch
import sh.kettu.kit.model.BotChannelConfigPatch
import sh.kettu.kit.model.BotChannelTestResult
import sh.kettu.kit.model.BotChannelView
import sh.kettu.kit.model.BotChatStart
import sh.kettu.kit.model.BotCheckFolderResult
import sh.kettu.kit.model.BotCopiedSessionResult
import sh.kettu.kit.model.BotDeliveryAction
import sh.kettu.kit.model.BotDispatchParams
import sh.kettu.kit.model.BotDraft
import sh.kettu.kit.model.BotExportResult
import sh.kettu.kit.model.BotGrantLevel
import sh.kettu.kit.model.BotGroupsState
import sh.kettu.kit.model.BotHandoffResult
import sh.kettu.kit.model.BotHostTarget
import sh.kettu.kit.model.BotList
import sh.kettu.kit.model.BotMemoryProposal
import sh.kettu.kit.model.BotNewChatResult
import sh.kettu.kit.model.BotPairingCode
import sh.kettu.kit.model.BotRequest
import sh.kettu.kit.model.BotSendMainResult
import sh.kettu.kit.model.BotSpaceList
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.BotWebhookInput
import sh.kettu.kit.model.BotWebhookSecretResult
import sh.kettu.kit.model.BotWorkspaceEntry
import sh.kettu.kit.model.BotWorkspaceFileContent
import sh.kettu.kit.model.BotWorkspaceList
import sh.kettu.kit.model.ModelJson
import sh.kettu.kit.model.PinScope
import sh.kettu.kit.model.UserContent
import sh.kettu.kit.model.WorktreeInspection

// ============================================================================
// HostClient RPC extensions for Kettu Bots v2, multi-chat, space, webhooks,
// and 1:1 / shared plugin-provided external channels.
// ============================================================================

/** True when the connected host predates the requested RPC method. */
val HostRpcException.isMethodUnavailable: Boolean
    get() = code == "unknown_method" || code == "method_not_found"

// ----------------------------------------------------------------------------
// Bot list, lifecycle, and visibility
// ----------------------------------------------------------------------------

/**
 * Lists all Bots, requests, and installed plugin Bot channels on this host (`bots.list`).
 * Returns an empty list without throwing on older hosts that do not support Bots yet.
 */
suspend fun HostClient.bots(): BotList = try {
    call("bots.list")
} catch (e: HostRpcException) {
    if (e.isMethodUnavailable) BotList.EMPTY else throw e
}

/** Fetches the latest full snapshot for a single Bot (`bots.get`). */
suspend fun HostClient.bot(botId: String): BotView = call(
    "bots.get",
    buildJsonObject { put("botId", botId) },
)

/**
 * Fetches host-side Bot groups and pins (`bots.groups`).
 * Returns [BotGroupsState.EMPTY] on older hosts that do not implement `bots.groups`.
 */
suspend fun HostClient.botGroups(): BotGroupsState = try {
    val raw = channel.request("bots.groups") as? JsonObject ?: return BotGroupsState.EMPTY
    BotGroupsState.fromJson(raw)
} catch (e: HostRpcException) {
    if (e.isMethodUnavailable) BotGroupsState.EMPTY else throw e
}

/**
 * Pins or unpins a Bot on its computer or globally (`bots.pin`).
 * Never sent to a host without `sidebarPins`.
 */
suspend fun HostClient.pinBot(
    botId: String,
    pinned: Boolean,
    scope: PinScope? = null,
    sidebarPins: Boolean = true,
) {
    if (!sidebarPins) {
        throw HostRpcException("unsupported", "Host does not support bots.pin")
    }
    if (pinned && scope == PinScope.PROJECT) {
        throw HostRpcException("invalid_params", "Bots cannot be pinned in project scope")
    }
    val wireScope = if (pinned) scope else null
    send("bots.pin", buildJsonObject {
        put("botId", botId)
        put("pinned", pinned)
        if (wireScope != null) put("scope", wireScope.rawValue)
    })
}

/**
 * Reports the currently visible Bot (and optional chat session) to clear unread completion state
 * (`bots.show`). Silently degrades on older hosts.
 */
suspend fun HostClient.showBot(botId: String?, chatSessionId: String? = null) {
    try {
        send(
            "bots.show",
            buildJsonObject {
                if (botId == null) put("botId", JsonNull) else put("botId", botId)
                if (chatSessionId != null) put("chatSessionId", chatSessionId)
            },
        )
    } catch (e: HostRpcException) {
        if (!e.isMethodUnavailable) throw e
    }
}

/** Creates a new Bot on this host (`bots.create`). */
suspend fun HostClient.createBot(draft: BotDraft): BotView = call(
    "bots.create",
    draft.toJsonObject(),
)

/** Updates an existing Bot's identity, grants, runtime, limits, collab/notify, or ROLE.md (`bots.update`). */
suspend fun HostClient.updateBot(botId: String, changes: BotChanges): BotView = call(
    "bots.update",
    buildJsonObject {
        put("botId", botId)
        put("changes", changes.toJsonObject())
    },
)

/** Deletes a Bot on this host, optionally keeping historical work sessions (`bots.delete`). */
suspend fun HostClient.deleteBot(botId: String, keepSessions: Boolean = true) {
    send(
        "bots.delete",
        buildJsonObject {
            put("botId", botId)
            put("keepSessions", keepSessions)
        },
    )
}

/** Exports a Bot `.zip` archive containing its definition, ROLE.md, chats, memory, and space (`bots.export`). */
suspend fun HostClient.exportBot(botId: String): BotExportResult {
    val result = channel.request(
        "bots.export",
        buildJsonObject { put("botId", botId) },
    ) as? JsonObject
    val fileName = result?.str("fileName")
    val data = result.bytes("bytes")
    if (fileName == null || data == null) {
        throw HostRpcException("internal", "The host sent a malformed answer.")
    }
    return BotExportResult(fileName = fileName, bytes = data)
}

/** Moves an idle Bot to another paired Home computer (`bots.moveHome`). */
suspend fun HostClient.moveBotHome(botId: String, hostId: String) {
    send(
        "bots.moveHome",
        buildJsonObject {
            put("botId", botId)
            put("hostId", hostId)
        },
    )
}

/** Dismisses the 30-day idle cleanup reminder for [botIds] and returns the dismissed count (`bots.dismissIdle`). */
suspend fun HostClient.dismissIdleBots(botIds: List<String>): Int {
    val result = channel.request(
        "bots.dismissIdle",
        buildJsonObject {
            put("botIds", buildJsonArray { botIds.forEach { add(JsonPrimitive(it)) } })
        },
    ) as? JsonObject
    return result?.int("dismissed") ?: 0
}

/** Pauses or resumes a Bot's dispatch activity and external triggers (`bots.setPaused`). */
suspend fun HostClient.setBotPaused(botId: String, paused: Boolean): BotView = call(
    "bots.setPaused",
    buildJsonObject {
        put("botId", botId)
        put("paused", paused)
    },
)

/** Resets a Bot's main conversation thread to a fresh context (`bots.resetMain`). */
suspend fun HostClient.resetBotMain(botId: String): BotView = call(
    "bots.resetMain",
    buildJsonObject { put("botId", botId) },
)

// ----------------------------------------------------------------------------
// Multi-chat management
// ----------------------------------------------------------------------------

/** Opens a new parallel user conversation (or reuses an existing blank one) (`bots.newChat`). */
suspend fun HostClient.newBotChat(botId: String): BotNewChatResult = call(
    "bots.newChat",
    buildJsonObject { put("botId", botId) },
)

/** Sends a message to a specific Bot conversation, with optional first-turn [start] overrides (`bots.sendChat`). */
suspend fun HostClient.sendBotChat(
    botId: String,
    chatId: String,
    text: String,
    content: List<UserContent>? = null,
    start: BotChatStart? = null,
    requestId: String? = null,
): BotSendMainResult = call(
    "bots.sendChat",
    buildJsonObject {
        put("botId", botId)
        put("chatId", chatId)
        put("text", text)
        if (content != null) put("content", ModelJson.encodeToJsonElement(content))
        if (start != null) put("start", start.toJsonObject())
        if (requestId != null) put("requestId", requestId)
    },
)

/** Sends a message to a Bot's isolated main conversation, creating the main session lazily if needed (`bots.sendMain`). */
suspend fun HostClient.sendBotMain(
    botId: String,
    text: String,
    content: List<UserContent>? = null,
    sourceSessionId: String? = null,
    sourceHostId: String? = null,
    start: BotChatStart? = null,
): BotSendMainResult = call(
    "bots.sendMain",
    buildJsonObject {
        put("botId", botId)
        put("text", text)
        if (content != null) put("content", ModelJson.encodeToJsonElement(content))
        if (sourceSessionId != null) put("sourceSessionId", sourceSessionId)
        if (sourceHostId != null) put("sourceHostId", sourceHostId)
        if (start != null) put("start", start.toJsonObject())
    },
)

/** Hands off a prompt from a regular session to a Bot (`bots.handoff`). */
suspend fun HostClient.handoffToBot(
    botId: String,
    sessionId: String,
    text: String,
    contextSummary: String? = null,
    requestId: String? = null,
): BotHandoffResult = call(
    "bots.handoff",
    buildJsonObject {
        put("botId", botId)
        put("sessionId", sessionId)
        put("text", text)
        if (!contextSummary.isNullOrBlank()) put("contextSummary", contextSummary)
        if (requestId != null) put("requestId", requestId)
    },
)

/** Archives a Bot conversation (`bots.archiveChat`). */
suspend fun HostClient.archiveBotChat(botId: String, chatId: String): BotView = call(
    "bots.archiveChat",
    buildJsonObject {
        put("botId", botId)
        put("chatId", chatId)
    },
)

/** Restores an archived Bot conversation (`bots.restoreChat`). */
suspend fun HostClient.restoreBotChat(botId: String, chatId: String): BotView = call(
    "bots.restoreChat",
    buildJsonObject {
        put("botId", botId)
        put("chatId", chatId)
    },
)

/** Permanently deletes a Bot conversation and its backing session (`bots.deleteChat`). */
suspend fun HostClient.deleteBotChat(botId: String, chatId: String): BotView = call(
    "bots.deleteChat",
    buildJsonObject {
        put("botId", botId)
        put("chatId", chatId)
    },
)

/** Renames a Bot conversation and syncs its backing session title (`bots.renameChat`). */
suspend fun HostClient.renameBotChat(botId: String, chatId: String, title: String): BotView = call(
    "bots.renameChat",
    buildJsonObject {
        put("botId", botId)
        put("chatId", chatId)
        put("title", title)
    },
)

/** Sets a personal Bot conversation as the Bot's dynamic default chat (`bots.setDefaultChat`). */
suspend fun HostClient.setBotDefaultChat(botId: String, chatId: String): BotView = call(
    "bots.setDefaultChat",
    buildJsonObject {
        put("botId", botId)
        put("chatId", chatId)
    },
)

/** Overrides the permission level for a single Bot conversation (`bots.setChatLevel`). */
suspend fun HostClient.setBotChatLevel(botId: String, chatId: String, level: BotGrantLevel): BotView = call(
    "bots.setChatLevel",
    buildJsonObject {
        put("botId", botId)
        put("chatId", chatId)
        put("level", level.rawValue)
    },
)

// ----------------------------------------------------------------------------
// Cross-computer targets, folder validation, and custom avatars
// ----------------------------------------------------------------------------

/**
 * Fetches available local and paired computer targets with their projects (`bots.listTargets`).
 * Degrades to an empty list on older hosts without Bots target RPC support.
 */
suspend fun HostClient.botTargets(botId: String? = null): List<BotHostTarget> = try {
    val result = channel.request(
        "bots.listTargets",
        buildJsonObject {
            if (!botId.isNullOrBlank()) put("botId", botId)
        },
    ) as? JsonObject
    val rawTargets = result?.get("targets") as? JsonArray ?: return emptyList()
    ModelJson.decodeFromJsonElement<List<BotHostTarget>>(rawTargets)
} catch (e: HostRpcException) {
    if (e.isMethodUnavailable) emptyList() else throw e
}

/** Validates a local or remote non-project folder path without adding it to sidebar projects (`bots.checkFolder`). */
suspend fun HostClient.checkBotFolder(hostId: String?, path: String): BotCheckFolderResult = call(
    "bots.checkFolder",
    buildJsonObject {
        if (hostId == null) put("hostId", JsonNull) else put("hostId", hostId)
        put("path", path)
    },
)

/** Uploads a custom avatar image (with optional crop rectangle) for a Bot (`bots.uploadAvatar`). */
suspend fun HostClient.uploadBotAvatar(
    botId: String,
    mimeType: String,
    dataBase64: String,
    crop: BotAvatar.Crop? = null,
): BotView = call(
    "bots.uploadAvatar",
    buildJsonObject {
        put("botId", botId)
        put("mimeType", mimeType)
        put("dataBase64", dataBase64)
        if (crop != null) put("crop", ModelJson.encodeToJsonElement(crop))
    },
)

/**
 * Reads a custom uploaded Bot avatar as a data URL (`data:image/...;base64,...`).
 * Returns null on older hosts or when the Bot has no custom uploaded image.
 */
suspend fun HostClient.readBotAvatar(botId: String): String? = try {
    val raw = channel.request("bots.readAvatar", buildJsonObject { put("botId", botId) })
    if (raw == null || raw is JsonNull) null else (raw as? JsonObject)?.str("dataUrl")
} catch (e: HostRpcException) {
    if (e.isMethodUnavailable) null else throw e
}

// ----------------------------------------------------------------------------
// Task dispatch, queue control, code delivery, and read-only session copy
// ----------------------------------------------------------------------------

/** Dispatches a new Bot work session to the local or an authorized paired computer (`bots.dispatch`). */
suspend fun HostClient.dispatchBot(params: BotDispatchParams): BotRequest = call(
    "bots.dispatch",
    params.toJsonObject(),
)

/** Retries an offline pending or failed Bot dispatch request immediately (`bots.retryPending`). */
suspend fun HostClient.retryPendingBotRequest(requestId: String): BotRequest = call(
    "bots.retryPending",
    buildJsonObject { put("requestId", requestId) },
)

/** Cancels an active or pending Bot dispatch request (`bots.cancelRequest`). */
suspend fun HostClient.cancelBotRequest(requestId: String): BotRequest = call(
    "bots.cancelRequest",
    buildJsonObject { put("requestId", requestId) },
)

/**
 * Executes a user delivery action (`push_pr`, `merge`, `discard`, `hold`, `continue`) (`bots.deliveryAction`).
 * [inspected] is what the user was shown before a discard that loses work: refused with `conflict`
 * when it changed since. Without it, a host that knows of such work keeps the worktree.
 */
suspend fun HostClient.botDeliveryAction(
    requestId: String,
    action: BotDeliveryAction,
    inspected: WorktreeInspection? = null,
): BotRequest = call(
    "bots.deliveryAction",
    buildJsonObject {
        put("requestId", requestId)
        put("action", action.rawValue)
        if (inspected != null) put("expected", inspected.expectedJson())
    },
)

/** Reassigns an offline-waiting request to another computer (`hostId == null` targets the Home Host) (`bots.moveRequest`). */
suspend fun HostClient.moveBotRequest(requestId: String, hostId: String?): BotRequest = call(
    "bots.moveRequest",
    buildJsonObject {
        put("requestId", requestId)
        if (hostId == null) put("hostId", JsonNull) else put("hostId", hostId)
    },
)

/** Moves a queued request to the front of its Bot queue (`bots.moveToFront`). */
suspend fun HostClient.moveBotRequestToFront(requestId: String): BotRequest = call(
    "bots.moveToFront",
    buildJsonObject { put("requestId", requestId) },
)

/** Archives all completed Bot dispatch requests for a Bot and returns the archived count (`bots.archiveDone`). */
suspend fun HostClient.archiveDoneBotRequests(botId: String): Int {
    val result = channel.request(
        "bots.archiveDone",
        buildJsonObject { put("botId", botId) },
    ) as? JsonObject
    return result?.int("archived") ?: 0
}

/** Dismisses specific finished or approval-timed-out requests from the Tasks list (`bots.archiveRequests`). */
suspend fun HostClient.archiveBotRequests(requestIds: List<String>): List<BotRequest> {
    if (requestIds.isEmpty()) return emptyList()
    val result = channel.request(
        "bots.archiveRequests",
        buildJsonObject {
            put("requestIds", buildJsonArray { requestIds.forEach { add(JsonPrimitive(it)) } })
        },
    ) as? JsonObject
    val raw = result?.get("requests") as? JsonArray ?: return emptyList()
    return ModelJson.decodeFromJsonElement<List<BotRequest>>(raw)
}

/** Restores previously dismissed requests back to the Tasks list (`bots.unarchiveRequests`). */
suspend fun HostClient.unarchiveBotRequests(requestIds: List<String>): List<BotRequest> {
    if (requestIds.isEmpty()) return emptyList()
    val result = channel.request(
        "bots.unarchiveRequests",
        buildJsonObject {
            put("requestIds", buildJsonArray { requestIds.forEach { add(JsonPrimitive(it)) } })
        },
    ) as? JsonObject
    val raw = result?.get("requests") as? JsonArray ?: return emptyList()
    return ModelJson.decodeFromJsonElement<List<BotRequest>>(raw)
}

/** Copies a Bot work session into a regular user-owned project session (`bots.copyAsMySession`). */
suspend fun HostClient.copyBotWorkAsMySession(sessionId: String): BotCopiedSessionResult = call(
    "bots.copyAsMySession",
    buildJsonObject { put("sessionId", sessionId) },
)

/** Detaches a single Bot work session and promotes it into a regular user project session (`bots.detachSession`). */
suspend fun HostClient.detachBotSession(sessionId: String): Boolean {
    val result = channel.request(
        "bots.detachSession",
        buildJsonObject { put("sessionId", sessionId) },
    ) as? JsonObject
    return result?.bool("ok") ?: true
}

/** Confirms or declines a Bot creation/update/delete/role-edit confirmation card (`bots.answerChange`). */
suspend fun HostClient.answerBotChange(
    sessionId: String,
    entryId: String,
    decision: BotChangeEntry.Decision,
    keepSessions: Boolean? = null,
    createdBotId: String? = null,
) {
    send(
        "bots.answerChange",
        buildJsonObject {
            put("sessionId", sessionId)
            put("entryId", entryId)
            put("decision", decision.rawValue)
            if (keepSessions != null) put("keepSessions", keepSessions)
            if (createdBotId != null) put("createdBotId", createdBotId)
        },
    )
}

// ----------------------------------------------------------------------------
// Bot space, workspace, and external memory proposals
// ----------------------------------------------------------------------------

/**
 * Lists files across a Bot's three space partitions (`notes`, `inbox`, `temp`) (`bots.spaceList`).
 * Falls back to `bots.workspaceList` on older hosts.
 */
suspend fun HostClient.botSpaceList(botId: String): BotSpaceList = try {
    call("bots.spaceList", buildJsonObject { put("botId", botId) })
} catch (e: HostRpcException) {
    if (!e.isMethodUnavailable) throw e
    val legacy = botWorkspaceList(botId)
    BotSpaceList(
        botId = legacy.botId,
        displayPath = legacy.displayPath,
        totalBytes = legacy.totalBytes,
        notes = legacy.entries,
        inbox = emptyList(),
        temp = emptyList(),
    )
}

/** Uploads a file into the Bot space's `inbox` partition using binary streaming (`bots.spaceAdd`). */
suspend fun HostClient.botSpaceAdd(botId: String, name: String, bytes: ByteArray): BotWorkspaceEntry = call(
    method = "bots.spaceAdd",
    params = buildJsonObject {
        put("botId", botId)
        put("name", name)
        put("bytes", binaryUploadRef("bytes"))
    },
    binaryUploads = mapOf("bytes" to bytes),
)

/** Lists entries in a Bot's isolated workspace directory (`bots.workspaceList`). */
suspend fun HostClient.botWorkspaceList(botId: String, path: String? = null): BotWorkspaceList = try {
    call(
        "bots.workspaceList",
        buildJsonObject {
            put("botId", botId)
            if (!path.isNullOrEmpty()) put("path", path)
        },
    )
} catch (e: HostRpcException) {
    if (e.isMethodUnavailable) BotWorkspaceList.empty(botId = botId, currentPath = path.orEmpty()) else throw e
}

/** Reads a text file preview from a Bot's workspace (`bots.workspaceRead`). */
suspend fun HostClient.botWorkspaceRead(botId: String, path: String): BotWorkspaceFileContent = call(
    "bots.workspaceRead",
    buildJsonObject {
        put("botId", botId)
        put("path", path)
    },
)

/** Cleans temporary files or a specific subpath inside a Bot's workspace (`bots.workspaceClean`). */
suspend fun HostClient.botWorkspaceClean(botId: String, path: String? = null): Int = try {
    val result = channel.request(
        "bots.workspaceClean",
        buildJsonObject {
            put("botId", botId)
            if (!path.isNullOrEmpty()) put("path", path)
        },
    ) as? JsonObject
    result?.int("removed") ?: 0
} catch (e: HostRpcException) {
    if (e.isMethodUnavailable) 0 else throw e
}

/** Reveals a Bot's space or a file inside it in the host desktop file manager (`bots.workspaceReveal`). */
suspend fun HostClient.botWorkspaceReveal(botId: String, path: String? = null): Boolean = try {
    val result = channel.request(
        "bots.workspaceReveal",
        buildJsonObject {
            put("botId", botId)
            if (!path.isNullOrEmpty()) put("path", path)
        },
    ) as? JsonObject
    result?.bool("ok") ?: false
} catch (e: HostRpcException) {
    if (e.isMethodUnavailable) false else throw e
}

/** Lists pending Bot memory proposals raised from external channel sessions (`bots.memoryProposals`). */
suspend fun HostClient.botMemoryProposals(botId: String): List<BotMemoryProposal> = try {
    call("bots.memoryProposals", buildJsonObject { put("botId", botId) })
} catch (e: HostRpcException) {
    if (e.isMethodUnavailable) emptyList() else throw e
}

/** Accepts (`remember = true`) or skips (`remember = false`) an external Bot memory proposal (`bots.answerMemoryProposal`). */
suspend fun HostClient.answerBotMemoryProposal(
    botId: String,
    sessionId: String,
    entryId: String,
    remember: Boolean,
) {
    send(
        "bots.answerMemoryProposal",
        buildJsonObject {
            put("botId", botId)
            put("sessionId", sessionId)
            put("entryId", entryId)
            put("decision", if (remember) "remember" else "skip")
        },
    )
}

// ----------------------------------------------------------------------------
// 1:1 and shared external channels
// ----------------------------------------------------------------------------

/**
 * Lists all installed plugin Bot channels with host-level config and live connection state (`bots.channelsList`).
 * Returns an empty list without throwing on older hosts.
 */
suspend fun HostClient.botChannelsList(): List<BotChannelView> = try {
    call("bots.channelsList")
} catch (e: HostRpcException) {
    if (e.isMethodUnavailable) emptyList() else throw e
}

/** Updates host-level shared config for an installed plugin Bot channel (`bots.channelConfigure`). */
suspend fun HostClient.configureBotChannel(
    channelKey: String,
    config: BotChannelConfigPatch,
): BotChannelView = call(
    "bots.channelConfigure",
    buildJsonObject {
        put("channelKey", channelKey)
        put("config", config.toJsonObject())
    },
)

/** Convenience overload for updating host-level shared channel config (`bots.channelConfigure`). */
suspend fun HostClient.configureBotChannel(
    channelKey: String,
    enabled: Boolean? = null,
    defaultBotId: String? = null,
    clearDefaultBotId: Boolean = false,
    ownerIds: List<String>? = null,
    allowGroupMention: Boolean? = null,
    allowedChatIds: List<String>? = null,
): BotChannelView = configureBotChannel(
    channelKey = channelKey,
    config = BotChannelConfigPatch(
        enabled = enabled,
        defaultBotId = defaultBotId,
        clearDefaultBotId = clearDefaultBotId,
        ownerIds = ownerIds,
        allowGroupMention = allowGroupMention,
        allowedChatIds = allowedChatIds,
    ),
)

/** Applies a partial binding patch for a single Bot on an external channel (`bots.channelBind`). */
suspend fun HostClient.bindBotChannel(
    botId: String,
    channelKey: String,
    binding: BotChannelBindingPatch,
): BotView = call(
    "bots.channelBind",
    buildJsonObject {
        put("botId", botId)
        put("channelKey", channelKey)
        put("binding", binding.toJsonObject())
    },
)

/** Updates a single Bot's full binding for a plugin channel (`bots.channelBind`). */
suspend fun HostClient.bindBotChannel(
    botId: String,
    channelKey: String,
    binding: BotChannelBinding,
): BotView = bindBotChannel(
    botId = botId,
    channelKey = channelKey,
    binding = BotChannelBindingPatch(
        enabled = binding.enabled,
        replyMode = binding.replyMode,
        replyLength = binding.replyLength,
        scope = binding.scope,
        maxLevel = binding.maxLevel,
        start = binding.start,
        project = binding.project,
    ),
)

/** Connects a Bot's dedicated 1:1 channel credentials (`bots.channelConnect`). */
suspend fun HostClient.connectBotChannel(
    botId: String,
    channelKey: String,
    credentials: Map<String, String>,
): BotView = call(
    "bots.channelConnect",
    buildJsonObject {
        put("botId", botId)
        put("channelKey", channelKey)
        put(
            "credentials",
            buildJsonObject {
                for ((k, v) in credentials) put(k, v)
            },
        )
    },
)

/** Disconnects and clears a Bot's dedicated 1:1 channel credentials (`bots.channelDisconnect`). */
suspend fun HostClient.disconnectBotChannel(botId: String, channelKey: String): BotView = call(
    "bots.channelDisconnect",
    buildJsonObject {
        put("botId", botId)
        put("channelKey", channelKey)
    },
)

/** Unbinds a paired owner identity from a Bot's channel connection (`bots.channelOwnerUnbind`). */
suspend fun HostClient.unbindBotChannelOwner(botId: String, channelKey: String, ownerId: String) {
    send(
        "bots.channelOwnerUnbind",
        buildJsonObject {
            put("botId", botId)
            put("channelKey", channelKey)
            put("ownerId", ownerId)
        },
    )
}

/** Approves (`join = true`) or declines (`join = false`) an external group join request (`bots.channelGroupAnswer`). */
suspend fun HostClient.answerBotChannelGroup(
    botId: String,
    channelKey: String,
    chatId: String,
    join: Boolean,
) {
    send(
        "bots.channelGroupAnswer",
        buildJsonObject {
            put("botId", botId)
            put("channelKey", channelKey)
            put("chatId", chatId)
            put("join", join)
        },
    )
}

/** Removes an external group chat from a Bot's joined groups (`bots.channelGroupRemove`). */
suspend fun HostClient.removeBotChannelGroup(botId: String, channelKey: String, chatId: String) {
    send(
        "bots.channelGroupRemove",
        buildJsonObject {
            put("botId", botId)
            put("channelKey", channelKey)
            put("chatId", chatId)
        },
    )
}

/** Approves sending (`sendToChannel = true`) or keeps internal (`sendToChannel = false`) a queued group reply (`bots.channelReplyAnswer`). */
suspend fun HostClient.answerBotChannelReply(
    botId: String,
    replyId: String,
    sendToChannel: Boolean,
    text: String? = null,
): BotView = call(
    "bots.channelReplyAnswer",
    buildJsonObject {
        put("botId", botId)
        put("replyId", replyId)
        put("action", if (sendToChannel) "send" else "keep")
        if (text != null) put("text", text)
    },
)

/** Tests channel credentials; pass [botId] for 1:1 channels or omit for shared channels (`bots.channelTest`). */
suspend fun HostClient.testBotChannel(
    channelKey: String,
    botId: String? = null,
): BotChannelTestResult = call(
    "bots.channelTest",
    buildJsonObject {
        put("channelKey", channelKey)
        if (botId != null) put("botId", botId)
    },
)

/** Generates a 6-digit `/pair <code>` owner token; pass [botId] for 1:1 channels (`bots.channelPairStart`). */
suspend fun HostClient.startBotChannelPairing(
    channelKey: String,
    botId: String? = null,
): BotPairingCode = call(
    "bots.channelPairStart",
    buildJsonObject {
        put("channelKey", channelKey)
        if (botId != null) put("botId", botId)
    },
)

// ----------------------------------------------------------------------------
// Webhooks
// ----------------------------------------------------------------------------

/** Creates a new webhook entry for a Bot and returns its one-time signing secret (`bots.webhookCreate`). */
suspend fun HostClient.createBotWebhook(
    botId: String,
    webhook: BotWebhookInput,
): BotWebhookSecretResult = call(
    "bots.webhookCreate",
    buildJsonObject {
        put("botId", botId)
        put("webhook", webhook.toJsonObject())
    },
)

/** Updates an existing Bot webhook configuration (`bots.webhookUpdate`). */
suspend fun HostClient.updateBotWebhook(
    botId: String,
    webhookId: String,
    changes: BotWebhookInput,
): BotView = call(
    "bots.webhookUpdate",
    buildJsonObject {
        put("botId", botId)
        put("webhookId", webhookId)
        put("changes", changes.toJsonObject())
    },
)

/** Rotates a Bot webhook signing secret and returns the new one-time secret (`bots.webhookRotate`). */
suspend fun HostClient.rotateBotWebhook(
    botId: String,
    webhookId: String,
): BotWebhookSecretResult = call(
    "bots.webhookRotate",
    buildJsonObject {
        put("botId", botId)
        put("webhookId", webhookId)
    },
)

/** Removes a Bot webhook entry (`bots.webhookRemove`). */
suspend fun HostClient.removeBotWebhook(
    botId: String,
    webhookId: String,
): BotView = call(
    "bots.webhookRemove",
    buildJsonObject {
        put("botId", botId)
        put("webhookId", webhookId)
    },
)
