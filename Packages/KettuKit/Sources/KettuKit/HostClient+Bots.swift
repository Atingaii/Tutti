import Foundation

extension HostRequestError {
  /// 当连接的宿主机早于对应 Bot RPC 方法时为 true。
  public var isMethodUnavailable: Bool {
    code == "unknown_method" || code == "method_not_found"
  }
}

extension HostClient {
  // MARK: - Bot 列表、生命周期与基础配置

  /// 获取宿主机上的全部 Bot、派发任务及已安装渠道插件快照（`bots.list`）。
  /// 旧版宿主机尚未支持 Bot 时静默返回空列表。
  public func bots() async throws -> BotList {
    do {
      return try await call("bots.list")
    } catch let error as HostRequestError where error.isMethodUnavailable {
      return .empty
    }
  }

  /// Reads per-Bot pin state kept beside the Bots' definitions (`bots.groups`).
  /// Older hosts without `bots.groups` return an empty state.
  public func botGroups() async throws -> BotGroupsState {
    do {
      return try await call("bots.groups")
    } catch let error as HostRequestError where error.isMethodUnavailable {
      return BotGroupsState()
    }
  }

  /// Pins or unpins a Bot on its host (`bots.pin`). Refused locally when `sidebarPins` is false.
  public func pinBot(
    _ botId: String,
    pinned: Bool,
    scope: PinScope? = nil,
    sidebarPins: Bool
  ) async throws {
    let params = try PinWireParams.botPin(
      botId: botId, pinned: pinned, scope: scope, sidebarPins: sidebarPins)
    try await send("bots.pin", .object(params))
  }

  /// 读取单个 Bot 的最新完整视图（`bots.get`）。
  public func bot(_ botId: String) async throws -> BotView {
    try await call("bots.get", ["botId": .string(botId)])
  }

  /// 上报当前正在查看的 Bot 与对话会话，用于清除未读完成状态（`bots.show`）。
  public func showBot(_ botId: String?, chatSessionId: String? = nil) async throws {
    var params: JSONObject = ["botId": botId.map(JSONValue.string) ?? .null]
    if let chatSessionId { params["chatSessionId"] = .string(chatSessionId) }
    do {
      try await send("bots.show", .object(params))
    } catch let error as HostRequestError where error.isMethodUnavailable {
      return
    }
  }

  /// 在宿主机上创建新的 Bot（`bots.create`）；若旧版宿主机拒绝新折纸预设 ID，则自动回退旧 ID 重试。
  public func createBot(_ draft: BotDraft) async throws -> BotView {
    do {
      return try await call("bots.create", try JSONValue(encoding: draft))
    } catch let error as HostRequestError
      where Self.isLegacyAvatarPresetRejection(error, avatar: draft.avatar)
    {
      var fallback = draft
      fallback.avatar = draft.avatar?.legacyCompat
      return try await call("bots.create", try JSONValue(encoding: fallback))
    }
  }

  /// 增量更新已有 Bot 的配置、资源授权、权限上限、协作/通知开关或 ROLE.md（`bots.update`）；
  /// 若旧版宿主机拒绝新折纸预设 ID，则自动回退旧 ID 重试。
  public func updateBot(_ botId: String, changes: BotChanges) async throws -> BotView {
    do {
      return try await call(
        "bots.update",
        [
          "botId": .string(botId),
          "changes": try JSONValue(encoding: changes),
        ]
      )
    } catch let error as HostRequestError
      where Self.isLegacyAvatarPresetRejection(error, avatar: changes.avatar)
    {
      var fallback = changes
      fallback.avatar = changes.avatar?.legacyCompat
      return try await call(
        "bots.update",
        [
          "botId": .string(botId),
          "changes": try JSONValue(encoding: fallback),
        ]
      )
    }
  }

  /// 判断宿主机错误是否由旧版本不认识新版 12 折纸动物 preset ID 所引起。
  private static func isLegacyAvatarPresetRejection(_ error: HostRequestError, avatar: BotAvatar?) -> Bool {
    guard let avatar, case .preset(let preset, _) = avatar, preset.legacyCompatPreset != preset else {
      return false
    }
    guard error.code == "invalid_params" || error.code == "invalid" else { return false }
    let text = error.message.lowercased()
    return text.contains("preset") || text.contains("avatar")
  }

  /// 删除指定 Bot，可选是否保留其历史派发工作会话（`bots.delete`）。
  public func deleteBot(_ botId: String, keepSessions: Bool = true) async throws {
    try await send(
      "bots.delete",
      [
        "botId": .string(botId),
        "keepSessions": .bool(keepSessions),
      ]
    )
  }

  /// 导出 Bot 的 `.zip` 归档包（含定义、ROLE.md、对话、记忆与空间，`bots.export`）。
  public func exportBot(_ botId: String) async throws -> BotExportResult {
    let result = try await channel.request("bots.export", ["botId": .string(botId)])
    guard let fileName = result["fileName"]?.stringValue, let data = result["bytes"]?.bytesValue else {
      throw HostRequestError(code: "internal", message: t("The host sent a malformed answer."))
    }
    return BotExportResult(fileName: fileName, data: data)
  }

  /// 将已无进行中任务的 Bot 迁移到另一台已配对的主电脑（`bots.moveHome`）。
  public func moveBotHome(_ botId: String, hostId: String) async throws {
    try await send("bots.moveHome", ["botId": .string(botId), "hostId": .string(hostId)])
  }

  /// 忽略一批 30 天闲置 Bot 的清理提示，直到其再次工作并闲置满 30 天（`bots.dismissIdle`）。
  public func dismissIdleBots(_ botIds: [String]) async throws -> Int {
    let result = try await channel.request(
      "bots.dismissIdle", ["botIds": .array(botIds.map(JSONValue.string))])
    return result["dismissed"]?.intValue ?? 0
  }

  /// 暂停或恢复 Bot 的派发与外部响应（`bots.setPaused`）。
  public func setBotPaused(_ botId: String, paused: Bool) async throws -> BotView {
    try await call("bots.setPaused", ["botId": .string(botId), "paused": .bool(paused)])
  }

  /// 重置 Bot 主对话线程，开启全新干净的主上下文（`bots.resetMain`）。
  public func resetBotMain(_ botId: String) async throws -> BotView {
    try await call("bots.resetMain", ["botId": .string(botId)])
  }

  // MARK: - 多对话管理

  /// 在主对话之外新建一条并行对话，或复用已有的空白新对话（`bots.newChat`）。
  public func newBotChat(_ botId: String) async throws -> BotNewChatResult {
    try await call("bots.newChat", ["botId": .string(botId)])
  }

  /// 向指定 Bot 对话发送消息；首条消息可选指定启动 Agent、模型与推理强度（`bots.sendChat`）。
  public func sendBotChat(
    botId: String, chatId: String, text: String, content: [UserContent]? = nil, start: BotChatStart? = nil,
    requestId: String? = nil
  ) async throws -> BotSendMainResult {
    var params: JSONObject = [
      "botId": .string(botId),
      "chatId": .string(chatId),
      "text": .string(text),
    ]
    if let content { params["content"] = try JSONValue(encoding: content) }
    if let start { params["start"] = try JSONValue(encoding: start) }
    // The message's own id: the host runs one sent again with it once.
    if let requestId { params["requestId"] = .string(requestId) }
    return try await call("bots.sendChat", .object(params))
  }

  /// Sends a message to a Bot's main chat, creating the main session lazily when needed (`bots.sendMain`).
  /// Supports rich `content` blocks (attachments) and optional first-message `start` overrides.
  public func sendBotMain(
    botId: String, text: String, content: [UserContent]? = nil, sourceSessionId: String? = nil,
    sourceHostId: String? = nil, start: BotChatStart? = nil
  ) async throws -> BotSendMainResult {
    var params: JSONObject = [
      "botId": .string(botId),
      "text": .string(text),
    ]
    if let content { params["content"] = try JSONValue(encoding: content) }
    if let sourceSessionId { params["sourceSessionId"] = .string(sourceSessionId) }
    if let sourceHostId { params["sourceHostId"] = .string(sourceHostId) }
    if let start { params["start"] = try JSONValue(encoding: start) }
    return try await call("bots.sendMain", .object(params))
  }

  /// 归档 Bot 对话（平权模型 X：支持归档默认对话，必要时自动由最近活跃个人对话接任，`bots.archiveChat`）。
  public func archiveBotChat(botId: String, chatId: String) async throws -> BotView {
    try await call("bots.archiveChat", ["botId": .string(botId), "chatId": .string(chatId)])
  }

  /// 恢复已归档的 Bot 对话（`bots.restoreChat`）。
  public func restoreBotChat(botId: String, chatId: String) async throws -> BotView {
    try await call("bots.restoreChat", ["botId": .string(botId), "chatId": .string(chatId)])
  }

  /// 永久删除一条 Bot 对话及其底层会话，不影响 Bot 记忆、空间与工作会话（`bots.deleteChat`）。
  public func deleteBotChat(botId: String, chatId: String) async throws -> BotView {
    try await call("bots.deleteChat", ["botId": .string(botId), "chatId": .string(chatId)])
  }

  /// 重命名指定 Bot 对话并同步其会话标题（`bots.renameChat`）。
  public func renameBotChat(botId: String, chatId: String, title: String) async throws -> BotView {
    try await call(
      "bots.renameChat",
      [
        "botId": .string(botId),
        "chatId": .string(chatId),
        "title": .string(title),
      ]
    )
  }

  /// 将指定个人对话设为 Bot 当前默认对话（`bots.setDefaultChat`）。
  public func setBotDefaultChat(botId: String, chatId: String) async throws -> BotView {
    try await call("bots.setDefaultChat", ["botId": .string(botId), "chatId": .string(chatId)])
  }

  /// 单独调整某条对话的权限级别（不影响新建对话默认值，`bots.setChatLevel`）。
  public func setBotChatLevel(botId: String, chatId: String, level: BotGrantLevel) async throws -> BotView {
    try await call(
      "bots.setChatLevel",
      [
        "botId": .string(botId),
        "chatId": .string(chatId),
        "level": .string(level.rawValue),
      ]
    )
  }

  // MARK: - 跨机目标、目录校验与头像

  /// 获取本地及已配对远端目标电脑列表（`bots.listTargets`）；传入 `botId` 按该 Bot 授权过滤。
  public func botTargets(botId: String? = nil) async throws -> [BotHostTarget] {
    var params: JSONObject = [:]
    if let botId, !botId.isEmpty { params["botId"] = .string(botId) }
    do {
      let result = try await channel.request("bots.listTargets", .object(params))
      return try (result["targets"] ?? .array([])).decode()
    } catch let error as HostRequestError where error.isMethodUnavailable {
      return []
    }
  }

  /// 校验本地或远端普通文件夹路径是否安全存在，不会将其加入侧边栏项目（`bots.checkFolder`）。
  public func checkBotFolder(hostId: String?, path: String) async throws -> BotCheckFolderResult {
    try await call(
      "bots.checkFolder",
      [
        "hostId": hostId.map(JSONValue.string) ?? .null,
        "path": .string(path),
      ]
    )
  }

  /// 上传自定义图片作为 Bot 头像（`bots.uploadAvatar`）。
  public func uploadBotAvatar(
    botId: String, mimeType: String, dataBase64: String, crop: BotAvatar.Crop? = nil
  ) async throws -> BotView {
    var params: JSONObject = [
      "botId": .string(botId),
      "mimeType": .string(mimeType),
      "dataBase64": .string(dataBase64),
    ]
    if let crop { params["crop"] = try JSONValue(encoding: crop) }
    return try await call("bots.uploadAvatar", .object(params))
  }

  /// Reads a custom uploaded or installed pack Bot avatar asset data URL (`bots.readAvatar`).
  /// Pass `file` to request a specific state file of a `kind: "pack"` avatar; omit for the primary file.
  public func readBotAvatar(_ botId: String, file: String? = nil) async throws -> String? {
    var params: JSONObject = ["botId": .string(botId)]
    if let file, !file.isEmpty {
      params["file"] = .string(file)
    }
    do {
      let result = try await channel.request("bots.readAvatar", .object(params))
      if result == .null { return nil }
      return result["dataUrl"]?.stringValue
    } catch let error as HostRequestError where error.isMethodUnavailable {
      return nil
    }
  }

  // MARK: - 任务派发、队列调度、交付与只读工作会话复制

  /// 派发一条新的 Bot 工作会话到本机或已授权配对电脑（`bots.dispatch`）。
  public func dispatchBot(_ params: BotDispatchParams) async throws -> BotRequest {
    try await call("bots.dispatch", params.json)
  }

  /// 立即重试离线等待或失败的派发请求（`bots.retryPending`）。
  public func retryPendingBotRequest(_ requestId: String) async throws -> BotRequest {
    try await call("bots.retryPending", ["requestId": .string(requestId)])
  }

  /// 取消进行中、排队中或等待中的派发请求（`bots.cancelRequest`）。
  public func cancelBotRequest(_ requestId: String) async throws -> BotRequest {
    try await call("bots.cancelRequest", ["requestId": .string(requestId)])
  }

  /// The user's answer on a delivery card (`bots.deliveryAction`). `inspected` is what they were
  /// shown before a discard that loses work: refused with `conflict` when it changed since. Without
  /// it, a host that knows of such work keeps the worktree while it holds any.
  public func botDeliveryAction(
    requestId: String, action: BotDeliveryAction, inspected: WorktreeInspection? = nil
  ) async throws -> BotRequest {
    var params: JSONObject = ["requestId": .string(requestId), "action": .string(action.rawValue)]
    if let inspected { params["expected"] = inspected.expected }
    return try await call("bots.deliveryAction", .object(params))
  }

  /// 将等待离线电脑的任务改派到另一台电脑（`hostId == nil` 表示本机，`bots.moveRequest`）。
  public func moveBotRequest(requestId: String, hostId: String?) async throws -> BotRequest {
    try await call(
      "bots.moveRequest",
      [
        "requestId": .string(requestId),
        "hostId": hostId.map(JSONValue.string) ?? .null,
      ]
    )
  }

  /// 将排队中的任务提到队列最前（`bots.moveToFront`）。
  public func moveBotRequestToFront(requestId: String) async throws -> BotRequest {
    try await call("bots.moveToFront", ["requestId": .string(requestId)])
  }

  /// 归档该 Bot 所有已完成的任务记录并返回归档条数（`bots.archiveDone`）。
  public func archiveDoneBotRequests(_ botId: String) async throws -> Int {
    let result = try await channel.request("bots.archiveDone", ["botId": .string(botId)])
    return result["archived"]?.intValue ?? 0
  }

  /// Dismisses specific finished or approval-timed-out requests from the Tasks panel (`bots.archiveRequests`).
  public func archiveBotRequests(_ requestIds: [String]) async throws -> [BotRequest] {
    guard !requestIds.isEmpty else { return [] }
    let result = try await channel.request(
      "bots.archiveRequests",
      ["requestIds": .array(requestIds.map(JSONValue.string))]
    )
    return try (result["requests"] ?? .array([])).decode()
  }

  /// Restores previously dismissed requests back to the Tasks panel (`bots.unarchiveRequests`).
  public func unarchiveBotRequests(_ requestIds: [String]) async throws -> [BotRequest] {
    guard !requestIds.isEmpty else { return [] }
    let result = try await channel.request(
      "bots.unarchiveRequests",
      ["requestIds": .array(requestIds.map(JSONValue.string))]
    )
    return try (result["requests"] ?? .array([])).decode()
  }

  /// 停止指定只读工作会话并将其完整对话复制为当前用户的普通项目会话（`bots.copyAsMySession`）。
  public func copyBotWorkAsMySession(_ sessionId: String) async throws -> BotCopiedSessionResult {
    try await call("bots.copyAsMySession", ["sessionId": .string(sessionId)])
  }

  /// Shows a Bot's work session under its project, or with its Bot alone
  /// (`sessions.setBotWorkVisibility`).
  public func setBotWorkVisibility(_ sessionId: String, _ visibility: BotWorkVisibility) async throws {
    _ = try await channel.request(
      "sessions.setBotWorkVisibility",
      ["sessionId": .string(sessionId), "visibility": .string(visibility.rawValue)])
  }

  /// 兼容旧主机：将单个 Bot 工作会话直接剥离为普通用户项目会话（`bots.detachSession`）。
  public func detachBotSession(_ sessionId: String) async throws -> Bool {
    let result = try await channel.request("bots.detachSession", ["sessionId": .string(sessionId)])
    return result["ok"]?.boolValue ?? true
  }

  /// 确认或拒绝 Bot 创建/修改/删除/改 ROLE.md 确认卡片（`bots.answerChange`）。
  public func answerBotChange(
    _ sessionId: String, entryId: String, decision: BotChangeEntry.Decision,
    keepSessions: Bool? = nil, createdBotId: String? = nil
  ) async throws {
    var params: JSONObject = [
      "sessionId": .string(sessionId),
      "entryId": .string(entryId),
      "decision": .string(decision.rawValue),
    ]
    if let keepSessions { params["keepSessions"] = .bool(keepSessions) }
    if let createdBotId { params["createdBotId"] = .string(createdBotId) }
    try await send("bots.answerChange", .object(params))
  }

  // MARK: - Bot 空间与外部记忆提议

  /// 获取 Bot 空间三分区文件清单：notes / inbox / temp（`bots.spaceList`）。
  /// 旧主机不支持时回退至 `bots.workspaceList`。
  public func botSpaceList(_ botId: String) async throws -> BotSpaceList {
    do {
      return try await call("bots.spaceList", ["botId": .string(botId)])
    } catch let error as HostRequestError where error.isMethodUnavailable {
      let legacy = try await botWorkspaceList(botId)
      return BotSpaceList(
        botId: legacy.botId, displayPath: legacy.displayPath, totalBytes: legacy.totalBytes,
        notes: legacy.entries, inbox: [], temp: [])
    }
  }

  /// 上传文件到 Bot 空间的 `From you`（inbox）分区（`bots.spaceAdd`）。
  public func botSpaceAdd(botId: String, name: String, bytes: Data) async throws -> BotWorkspaceEntry {
    try await call(
      "bots.spaceAdd",
      [
        "botId": .string(botId),
        "name": .string(name),
        "bytes": .bytes(bytes),
      ]
    )
  }

  /// 列出 Bot 专属工作域下的目录与文件（`bots.workspaceList`）。
  public func botWorkspaceList(_ botId: String, path: String? = nil) async throws -> BotWorkspaceList {
    var params: JSONObject = ["botId": .string(botId)]
    if let path, !path.isEmpty { params["path"] = .string(path) }
    do {
      return try await call("bots.workspaceList", .object(params))
    } catch let error as HostRequestError where error.isMethodUnavailable {
      return .empty(botId: botId, currentPath: path ?? "")
    }
  }

  /// 读取 Bot 空间中的单个文本文件内容（`bots.workspaceRead`）。
  public func botWorkspaceRead(_ botId: String, path: String) async throws -> BotWorkspaceFileContent {
    try await call(
      "bots.workspaceRead",
      [
        "botId": .string(botId),
        "path": .string(path),
      ]
    )
  }

  /// 清理 Bot 空间的临时文件或指定子路径（`bots.workspaceClean`）。
  public func botWorkspaceClean(_ botId: String, path: String? = nil) async throws -> Int {
    var params: JSONObject = ["botId": .string(botId)]
    if let path, !path.isEmpty { params["path"] = .string(path) }
    do {
      let result = try await channel.request("bots.workspaceClean", .object(params))
      return result["removed"]?.intValue ?? 0
    } catch let error as HostRequestError where error.isMethodUnavailable {
      return 0
    }
  }

  /// 在宿主机桌面文件管理器中显示 Bot 空间或指定文件（`bots.workspaceReveal`）。
  public func botWorkspaceReveal(_ botId: String, path: String? = nil) async throws -> Bool {
    var params: JSONObject = ["botId": .string(botId)]
    if let path, !path.isEmpty { params["path"] = .string(path) }
    do {
      let result = try await channel.request("bots.workspaceReveal", .object(params))
      return result["ok"]?.boolValue ?? false
    } catch let error as HostRequestError where error.isMethodUnavailable {
      return false
    }
  }

  /// 获取外部会话提出但尚未确认写入的 Bot 记忆提议（`bots.memoryProposals`）。
  public func botMemoryProposals(_ botId: String) async throws -> [BotMemoryProposal] {
    do {
      return try await call("bots.memoryProposals", ["botId": .string(botId)])
    } catch let error as HostRequestError where error.isMethodUnavailable {
      return []
    }
  }

  /// 在 Bot 面板中同意或忽略一条外部记忆提议（`bots.answerMemoryProposal`）。
  public func answerBotMemoryProposal(
    botId: String, sessionId: String, entryId: String, remember: Bool
  ) async throws {
    try await send(
      "bots.answerMemoryProposal",
      [
        "botId": .string(botId),
        "sessionId": .string(sessionId),
        "entryId": .string(entryId),
        "decision": .string(remember ? "remember" : "skip"),
      ]
    )
  }

  // MARK: - 一对一与共享外部渠道

  /// 获取所有已安装的渠道插件快照（`bots.channelsList`）。
  public func botChannels() async throws -> [BotChannelView] {
    do {
      return try await call("bots.channelsList")
    } catch let error as HostRequestError where error.isMethodUnavailable {
      return []
    }
  }

  /// 更新共享应用渠道（如 GitHub）的宿主机级配置（`bots.channelConfigure`）。
  public func configureBotChannel(_ channelKey: String, config: BotChannelConfigPatch) async throws -> BotChannelView {
    try await call(
      "bots.channelConfigure",
      [
        "channelKey": .string(channelKey),
        "config": config.json,
      ]
    )
  }

  /// 更新单个 Bot 在指定渠道上的入口配置（`bots.channelBind`）。
  public func bindBotChannel(
    botId: String, channelKey: String, binding: BotChannelBindingPatch
  ) async throws -> BotView {
    try await call(
      "bots.channelBind",
      [
        "botId": .string(botId),
        "channelKey": .string(channelKey),
        "binding": binding.json,
      ]
    )
  }

  /// 为单个 Bot 填写独立凭据并连接一对一外部渠道（`bots.channelConnect`）。
  public func connectBotChannel(
    botId: String, channelKey: String, credentials: [String: String]
  ) async throws -> BotView {
    try await call(
      "bots.channelConnect",
      [
        "botId": .string(botId),
        "channelKey": .string(channelKey),
        "credentials": .object(credentials.mapValues(JSONValue.string)),
      ]
    )
  }

  /// 断开并清除单个 Bot 在一对一外部渠道的凭据（`bots.channelDisconnect`）。
  public func disconnectBotChannel(botId: String, channelKey: String) async throws -> BotView {
    try await call(
      "bots.channelDisconnect",
      [
        "botId": .string(botId),
        "channelKey": .string(channelKey),
      ]
    )
  }

  /// 解绑某个已配对的主人账号（`bots.channelOwnerUnbind`）。
  public func unbindBotChannelOwner(botId: String, channelKey: String, ownerId: String) async throws {
    try await send(
      "bots.channelOwnerUnbind",
      [
        "botId": .string(botId),
        "channelKey": .string(channelKey),
        "ownerId": .string(ownerId),
      ]
    )
  }

  /// 同意或拒绝某个群聊的加入申请（`bots.channelGroupAnswer`）。
  public func answerBotChannelGroup(
    botId: String, channelKey: String, chatId: String, join: Bool
  ) async throws {
    try await send(
      "bots.channelGroupAnswer",
      [
        "botId": .string(botId),
        "channelKey": .string(channelKey),
        "chatId": .string(chatId),
        "join": .bool(join),
      ]
    )
  }

  /// 将群聊从已接群名单中移除（`bots.channelGroupRemove`）。
  public func removeBotChannelGroup(botId: String, channelKey: String, chatId: String) async throws {
    try await send(
      "bots.channelGroupRemove",
      [
        "botId": .string(botId),
        "channelKey": .string(channelKey),
        "chatId": .string(chatId),
      ]
    )
  }

  /// 审核发送或留在 Kettu 内的待确认群回复（`bots.channelReplyAnswer`）。
  public func answerBotChannelReply(
    botId: String, replyId: String, sendToChannel: Bool, text: String? = nil
  ) async throws -> BotView {
    var params: JSONObject = [
      "botId": .string(botId),
      "replyId": .string(replyId),
      "action": .string(sendToChannel ? "send" : "keep"),
    ]
    if let text { params["text"] = .string(text) }
    return try await call("bots.channelReplyAnswer", .object(params))
  }

  /// 测试渠道凭据连接；一对一渠道传入 `botId`，共享渠道省略 `botId`（`bots.channelTest`）。
  public func testBotChannel(_ channelKey: String, botId: String? = nil) async throws -> BotChannelTestResult {
    var params: JSONObject = ["channelKey": .string(channelKey)]
    if let botId { params["botId"] = .string(botId) }
    return try await call("bots.channelTest", .object(params))
  }

  /// 生成 6 位 `/pair <code>` 主人配对码；一对一渠道传入 `botId`（`bots.channelPairStart`）。
  public func startBotChannelPairing(_ channelKey: String, botId: String? = nil) async throws -> BotPairingCode {
    var params: JSONObject = ["channelKey": .string(channelKey)]
    if let botId { params["botId"] = .string(botId) }
    return try await call("bots.channelPairStart", .object(params))
  }

  // MARK: - Webhook 入口

  /// 为 Bot 新建 Webhook 入口，返回一次性签名密钥（`bots.webhookCreate`）。
  public func createBotWebhook(botId: String, webhook: BotWebhookInput) async throws -> BotWebhookSecretResult {
    try await call(
      "bots.webhookCreate",
      [
        "botId": .string(botId),
        "webhook": webhook.json,
      ]
    )
  }

  /// 更新已有 Webhook 入口配置（`bots.webhookUpdate`）。
  public func updateBotWebhook(botId: String, webhookId: String, changes: BotWebhookInput) async throws -> BotView {
    try await call(
      "bots.webhookUpdate",
      [
        "botId": .string(botId),
        "webhookId": .string(webhookId),
        "changes": changes.json,
      ]
    )
  }

  /// 轮换 Webhook 签名密钥，旧密钥立即失效并返回新的一次性密钥（`bots.webhookRotate`）。
  public func rotateBotWebhook(botId: String, webhookId: String) async throws -> BotWebhookSecretResult {
    try await call(
      "bots.webhookRotate",
      [
        "botId": .string(botId),
        "webhookId": .string(webhookId),
      ]
    )
  }

  /// 删除指定 Webhook 入口（`bots.webhookRemove`）。
  public func removeBotWebhook(botId: String, webhookId: String) async throws -> BotView {
    try await call(
      "bots.webhookRemove",
      [
        "botId": .string(botId),
        "webhookId": .string(webhookId),
      ]
    )
  }
}
