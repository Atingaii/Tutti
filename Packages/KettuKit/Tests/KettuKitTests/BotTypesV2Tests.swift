import Foundation
import Testing

@testable import KettuKit

@Suite("Bot v2 domain models")
struct BotTypesV2Tests {
  @Test func decodesTwelveOrigamiPresetsAndLegacyAliases() throws {
    #expect(BotAvatarPreset.allPresets.count == 12)
    #expect(BotAvatarPreset(rawValue: "whale") == .whale)
    #expect(BotAvatarPreset(rawValue: "spark") == .whale)
    #expect(BotAvatarPreset(rawValue: "architect") == .fox)
    #expect(BotAvatarPreset(rawValue: "sentinel") == .penguin)
    #expect(BotAvatarPreset(rawValue: "scribe") == .bear)
    #expect(BotAvatarPreset(rawValue: "courier") == .rabbit)
    #expect(BotAvatarPreset(rawValue: "compass") == .lion)
    #expect(BotAvatarPreset(rawValue: "anvil") == .elephant)
    #expect(BotAvatarPreset(rawValue: "lamb") == .lamb)
    #expect(BotAvatarPreset(rawValue: "unknown_future").resolvedAnimal == .fox)
  }

  @Test func roundTripsUnifiedBotGrantsAndMerging() throws {
    let grants: [BotGrant] = [
      .project(hostId: nil, hostName: "friendMac", path: "/Users/me/app", name: "app", level: .commands),
      .folder(hostId: "h-win", hostName: "Win", path: "C:\\work\\docs", name: "docs", level: .write),
      .computer(hostId: "h-linux", hostName: "BuildBox", level: .full),
      .ssh(serverId: "srv-1", name: "prod-api", level: .read),
    ]
    let encoded = try JSONEncoder().encode(grants)
    let decoded = try JSONDecoder().decode([BotGrant].self, from: encoded)
    #expect(decoded == grants)

    let merged = BotGrant.merging(
      grants,
      with: [
        .project(hostId: nil, hostName: "friendMac", path: "/Users/me/app", name: "app", level: .full),
        .ssh(serverId: "srv-1", name: "prod-api", level: .exec),
      ]
    )
    #expect(merged.count == 4)
    #expect(merged[0].isFullAccess)
    if case .ssh(_, _, let lvl) = merged[3] {
      #expect(lvl == .exec)
    } else {
      Issue.record("Expected ssh grant")
    }
  }

  @Test func computesChatLevelsCeilingsAndIdleEligibility() throws {
    let bot = BotView(
      id: "b1", name: "Dev", handle: "dev",
      channels: [
        "plugin:feishu:chat": BotChannelBinding(enabled: false, maxLevel: .write)
      ],
      mainSessionId: "s-main",
      chats: [
        BotChat(id: "main", kind: .main, sessionId: "s-main", title: "", archived: false, createdAt: 1, updatedAt: 2),
        BotChat(
          id: "c-group", kind: .channel, sessionId: "s-grp", title: "Release Group", archived: false,
          createdAt: 1, updatedAt: 3, level: .full,
          channel: BotChatChannel(channelKey: "plugin:feishu:chat", chatId: "oc_123", chatTitle: "Release Group")),
      ],
      chatLevel: .commands,
      lastWorkAt: 1_000,
      createdAt: 1_000
    )

    let group = try #require(bot.chat(id: "c-group"))
    #expect(group.isOutsideGroup)
    #expect(bot.chatCeiling(for: group) == .write)
    #expect(bot.effectiveChatLevel(for: group) == .write)

    let main = try #require(bot.chat(id: "main"))
    #expect(bot.chatCeiling(for: main) == .full)
    #expect(bot.effectiveChatLevel(for: main) == .commands)

    // 外部渠道设为 full 时不再截断为 commands
    let fullBot = BotView(
      id: "b2", name: "Issue Bot", handle: "issue",
      channels: [
        "plugin:github-bot:github": BotChannelBinding(enabled: true, maxLevel: .full)
      ],
      chats: [
        BotChat(
          id: "c-gh", kind: .channel, sessionId: "s-gh", title: "KettuAI/Kettu", archived: false,
          createdAt: 1, updatedAt: 2,
          channel: BotChatChannel(channelKey: "plugin:github-bot:github", chatId: "KettuAI/Kettu"))
      ]
    )
    let ghChat = try #require(fullBot.chat(id: "c-gh"))
    #expect(fullBot.chatCeiling(for: ghChat) == .full)
    #expect(fullBot.effectiveChatLevel(for: ghChat) == .full)
    #expect(BotChannelBindingPatch(maxLevel: .full).json == .object(["maxLevel": .string("full")]))
    #expect(BotWebhook(id: "wh1", name: "CI", instruction: "Run", maxLevel: .full).maxLevel == .full)
    #expect(BotWebhookInput(maxLevel: .full).json == .object(["maxLevel": .string("full")]))

    // 31 天后无活跃入口符合闲置提示
    let after31Days = 1_000 + 31 * 24 * 60 * 60 * 1000.0
    #expect(bot.isIdleEligible(now: after31Days, hasRoutine: false))
    #expect(!bot.isIdleEligible(now: after31Days, hasRoutine: true))
  }

  @Test func decodesAllEightNewBotV2ThreadEntries() throws {
    let entriesJSON: [String] = [
      #"{"kind":"bot_target_access","id":"e1","botId":"b1","botName":"Dev","botHandle":"dev","hostId":null,"hostName":"Mac","platform":"darwin","online":true,"alreadyAuthorizedHost":false,"requestedProjectPath":"/repo","requestedProjectName":"repo","availableProjects":[],"existingProjects":[],"reason":"Run tests","level":"commands","expiresAt":999,"outcome":null,"after":null}"#,
      #"{"kind":"bot_ssh_access","id":"e2","botId":"b1","botName":"Dev","serverId":"s1","alias":"prod-1","endpoint":"root@10.0.0.1:22","production":true,"current":"read","level":"exec","reason":"Check logs","expiresAt":999,"outcome":null,"after":null}"#,
      #"{"kind":"bot_work_request","id":"e3","workSessionId":"ws1","workSessionTitle":"Fix auth","workAgentId":"claude-code","workHostId":null,"workHostName":"Mac","toolTitle":"Bash","toolKind":"execute","locations":[],"permission":null,"permissionResult":null,"after":null}"#,
      #"{"kind":"bot_channel_reply","id":"e4","botId":"b1","replyId":"r1","channelKey":"plugin:feishu:chat","channelTitle":"Feishu","chatTitle":"Dev Group","sendAs":"Dev Bot","body":"Fixed it.","state":"waiting","after":null}"#,
      #"{"kind":"bot_receipt","id":"e5","botId":"b1","jobs":[{"requestId":"req1","title":"Fix bug","agentId":"claude-code","targetHostId":null,"targetHostName":"Mac","projectPath":"/repo","projectName":"repo","branch":"fix/a","level":"commands","sessionId":"s1","status":"running"}],"after":null}"#,
      #"{"kind":"bot_notice","id":"e6","botId":"b1","requestId":"req2","sourceKind":"webhook","sourceLabel":"Sentry","senderLabel":"sentry-bot","asked":"Crash spike","job":{"requestId":"req2","title":"Investigate crash","agentId":"claude-code","targetHostId":null,"targetHostName":"Mac","projectPath":"/repo","projectName":"repo","branch":null,"sessionId":"s2","status":"queued"},"after":null}"#,
      #"{"kind":"bot_event","id":"e7","botId":"b1","botName":"Dev","event":"paused","at":12345,"after":null}"#,
      #"{"kind":"bot_delivery","id":"e8","botId":"b1","requestId":"req1","title":"Fix bug","projectName":"repo","projectPath":"/repo","targetHostId":null,"branch":"fix/a","sessionId":"s1","delivery":{"summary":"Added guard","checks":[{"name":"test","ok":true,"count":42}],"checksMs":1200,"rule":"push & PR","steps":[{"kind":"push","state":"done"},{"kind":"pr","state":"running","pr":12}],"base":"dev","added":18,"removed":4,"files":2,"reportedAt":5000},"after":null}"#,
    ]

    for raw in entriesJSON {
      let jsonVal = try JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8))
      guard case .object(let obj) = jsonVal else {
        Issue.record("Expected JSON object")
        continue
      }
      let entry = ThreadEntry(json: obj)
      if case .unsupported(let id, let kind) = entry {
        Issue.record("Unexpected unsupported entry \(id) of kind \(kind)")
      }
    }
  }

  @Test func encodesBotMemoryScopeAndDecodesBotDeliveryStates() throws {
    let scope = MemoryScope.bot("bot-42")
    #expect(scope.botId == "bot-42")
    #expect(scope.project == nil)
    #expect(scope.json == .object(["layer": .string("bot"), "botId": .string("bot-42")]))

    let unfinished = BotDelivery(
      summary: "Halfway",
      rule: "Push and open PR",
      steps: [BotDeliveryStep(kind: .push, state: .todo)],
      stoppedAt: 1000,
      reportedAt: 900
    )
    #expect(unfinished.isUnfinished)
    #expect(!unfinished.awaitsChoice)

    let needsPick = BotDelivery(summary: "Ready", rule: nil, reportedAt: 900)
    #expect(needsPick.awaitsChoice)
    #expect(!needsPick.isUnfinished)

    // Merged worktree kept open (merge: done, cleanedAt == nil) must NOT await choice or look unfinished.
    let mergedKept = BotDelivery(
      summary: "Merged into dev",
      rule: nil,
      steps: [
        BotDeliveryStep(kind: .merge, state: .done, into: "dev"),
        BotDeliveryStep(kind: .cleanup, state: .todo),
      ],
      stoppedAt: 1000,
      reportedAt: 900
    )
    #expect(mergedKept.isMerged)
    #expect(!mergedKept.awaitsChoice)
    #expect(!mergedKept.isUnfinished)
    #expect(!mergedKept.canHold)

    // Held merge with stoppedAt and only merge+cleanup remaining is not unfinished.
    let heldMerge = BotDelivery(
      summary: "Held before merge",
      rule: "Merge into dev",
      steps: [
        BotDeliveryStep(kind: .push, state: .done),
        BotDeliveryStep(kind: .merge, state: .todo),
        BotDeliveryStep(kind: .cleanup, state: .todo),
      ],
      held: true,
      stoppedAt: 1000,
      reportedAt: 900
    )
    #expect(!heldMerge.isUnfinished)

    // Failed non-cleanup step is unfinished even before stoppedAt is set.
    let failedStep = BotDelivery(
      summary: "CI failed",
      rule: "Push and merge",
      steps: [
        BotDeliveryStep(kind: .push, state: .done),
        BotDeliveryStep(kind: .ci, state: .failed),
      ],
      reportedAt: 900
    )
    #expect(failedStep.isUnfinished)
    #expect(failedStep.stuckStep?.failed == true)
    #expect(failedStep.stuckStep?.step.kind == .ci)

    // While the Bot's owning chat is triaging a stuck delivery, it must not wait for the user.
    let triagingPr = BotDelivery(
      summary: "CI failed on PR",
      rule: "Open PR and merge when CI passes",
      steps: [
        BotDeliveryStep(kind: .push, state: .done),
        BotDeliveryStep(kind: .pr, state: .done, pr: 13067),
        BotDeliveryStep(kind: .ci, state: .failed),
        BotDeliveryStep(kind: .merge, state: .todo, into: "dev"),
      ],
      stoppedAt: 1000,
      triaging: true,
      reportedAt: 900
    )
    #expect(triagingPr.hasPr)
    #expect(!triagingPr.isUnfinished)
    #expect(!triagingPr.waits)
    #expect(!triagingPr.canHold)
  }

  @Test("What a Bot's chat offers follows whether it is the main, a channel's, archived or the only empty one")
  func botChatChoices() {
    let main = BotChat(id: "main", kind: .main, sessionId: "s-main", updatedAt: 1)
    let other = BotChat(id: "c-1", kind: .user, sessionId: "s-1", updatedAt: 2)
    let empty = BotChat(id: "c-2", kind: .user, updatedAt: 3)
    let channel = BotChat(
      id: "c-3", kind: .channel, sessionId: "s-3", updatedAt: 4,
      channel: BotChatChannel(channelKey: "telegram", chatId: "1"))
    let away = BotChat(id: "c-4", kind: .user, sessionId: "s-4", archived: true, updatedAt: 5)
    let bot = BotView(
      id: "b1", name: "Dev", handle: "dev", mainSessionId: "s-main", defaultChatId: "main",
      chats: [main, other, empty, channel, away])
    func offers(_ chat: BotChat) -> BotChatChoices { bot.choices(for: chat, sessionId: chat.sessionId) }

    #expect(offers(main) == BotChatChoices(rename: true, archive: true, delete: true))
    #expect(offers(other) == BotChatChoices(rename: true, makeMain: true, archive: true, delete: true))
    #expect(offers(empty) == BotChatChoices(rename: true, makeMain: true, archive: true, delete: true))
    #expect(offers(channel) == BotChatChoices(rename: true, archive: true, delete: true))
    #expect(offers(away) == BotChatChoices(rename: true, delete: true))

    // The only open chat offers nothing until something was said in it.
    let sole = BotView(id: "b1", name: "Dev", handle: "dev", defaultChatId: "c-2", chats: [empty, away])
    #expect(sole.choices(for: empty, sessionId: nil) == BotChatChoices())
    #expect(sole.choices(for: empty, sessionId: "s-2") == BotChatChoices(rename: true, archive: true, delete: true))
  }

  @Test func resolvesDynamicDefaultChatAndExcludesChannelChats() throws {
    let channelChat = BotChat(
      id: "c-tg", kind: .channel, sessionId: "s-tg", title: "Telegram DM", archived: false,
      createdAt: 1, updatedAt: 99,
      channel: BotChatChannel(channelKey: "plugin:telegram:bot", chatId: "123", direct: true)
    )
    let userA = BotChat(
      id: "c-a", kind: .user, sessionId: "s-a", title: "Release", archived: false,
      createdAt: 1, updatedAt: 10
    )
    let userB = BotChat(
      id: "c-b", kind: .user, sessionId: "s-b", title: "CI", archived: false,
      createdAt: 2, updatedAt: 20
    )
    let archivedOld = BotChat(
      id: "main", kind: .user, sessionId: "s-old", title: "Old", archived: true,
      createdAt: 0, updatedAt: 5
    )

    // 显式 defaultChatId 优先并排到 allChats 首位。
    let bot = BotView(
      id: "b1", name: "Dev", handle: "dev",
      mainSessionId: "s-a",
      defaultChatId: "c-a",
      chats: [channelChat, userB, userA, archivedOld]
    )
    #expect(bot.defaultChat?.id == "c-a")
    #expect(bot.isDefaultChat(userA))
    #expect(!bot.isDefaultChat(userB))
    #expect(!channelChat.isDefaultCandidate)
    #expect(bot.allChats.first?.id == "c-a")

    // 无 defaultChatId 且 mainSessionId 为空时，由最近活跃个人对话接任，渠道对话永不抢占。
    let fallbackBot = BotView(
      id: "b1", name: "Dev", handle: "dev",
      mainSessionId: nil,
      defaultChatId: nil,
      chats: [channelChat, userA, userB]
    )
    #expect(fallbackBot.defaultChat?.id == "c-b")

    // 所有对话都已归档时，allChats 自动补齐未使用的空白默认槽位。
    let allArchivedBot = BotView(
      id: "b1", name: "Dev", handle: "dev",
      mainSessionId: nil,
      chats: [archivedOld]
    )
    #expect(allArchivedBot.allChats.count == 2)
    #expect(allArchivedBot.allChats.first?.archived == false)
    #expect(allArchivedBot.allChats.first?.sessionId == nil)
    #expect(allArchivedBot.allChats.first?.id != "main")

    // Stale `mainSessionId` pointing to an archived chat must not leak onto blank or newly created chats.
    let staleArchivedMainBot = BotView(
      id: "b1", name: "Dev", handle: "dev",
      mainSessionId: "s-old",
      chats: [archivedOld]
    )
    #expect(staleArchivedMainBot.defaultChat?.archived == false)
    #expect(staleArchivedMainBot.defaultChat?.sessionId == nil)
    #expect(staleArchivedMainBot.allChats.first?.archived == false)
    #expect(staleArchivedMainBot.allChats.first?.sessionId == nil)

    let archivedWithEmptyUser = BotView(
      id: "b1", name: "Dev", handle: "dev",
      mainSessionId: "s-old",
      chats: [
        archivedOld,
        BotChat(id: "c-empty", kind: .user, sessionId: nil, title: "", archived: false, createdAt: 10, updatedAt: 10),
      ]
    )
    #expect(archivedWithEmptyUser.defaultChat?.id == "c-empty")
    #expect(archivedWithEmptyUser.defaultChat?.sessionId == nil)
    #expect(archivedWithEmptyUser.allChats.count == 2)
    #expect(archivedWithEmptyUser.allChats.first?.id == "c-empty")
    #expect(archivedWithEmptyUser.allChats.first?.sessionId == nil)
  }

  @Test func resolvesBotChatTitlesByPriority() throws {
    let decoder = JSONDecoder()
    let encoder = JSONEncoder()

    // Manually renamed main chat decodes titleManuallySet and shows its custom title.
    let renamedMain = try decoder.decode(
      BotChat.self,
      from: Data(#"{"id":"main","kind":"main","sessionId":"s-1","title":"  Sprint 4  ","titleManuallySet":true}"#.utf8)
    )
    #expect(renamedMain.titleManuallySet == true)
    #expect(renamedMain.resolvedTitle(summaryTitle: "Old title", isDefault: true) == "Sprint 4")
    let roundTrippedMain = try decoder.decode(BotChat.self, from: try encoder.encode(renamedMain))
    #expect(roundTrippedMain.titleManuallySet == true)

    // Un-renamed default main chat with auto-generated title resolves to nil so UI shows "Main chat".
    let autoTitledMain = try decoder.decode(
      BotChat.self,
      from: Data(#"{"id":"main","kind":"main","sessionId":"s-1","title":"First message auto title"}"#.utf8)
    )
    #expect(autoTitledMain.titleManuallySet == nil)
    #expect(autoTitledMain.resolvedTitle(summaryTitle: "First message auto title", isDefault: true) == nil)
    // Once archived or no longer default, its auto-title can still identify it in Archived chats.
    #expect(
      autoTitledMain.resolvedTitle(summaryTitle: "First message auto title", isDefault: false)
        == "First message auto title")

    // A promoted user chat follows the same default-chat rule.
    let promotedAuto = BotChat(id: "c-promoted", kind: .user, sessionId: "s-p", title: "Auto topic")
    #expect(promotedAuto.resolvedTitle(summaryTitle: "Auto topic", isDefault: true) == nil)
    let promotedManual = BotChat(
      id: "c-promoted", kind: .user, sessionId: "s-p", title: "Release thread", titleManuallySet: true)
    #expect(promotedManual.resolvedTitle(summaryTitle: "Old", isDefault: true) == "Release thread")

    let unnamedMain = BotChat(id: "main", kind: .main, sessionId: "s-1", title: "")
    #expect(unnamedMain.resolvedTitle(summaryTitle: nil, isDefault: true) == nil)
    #expect(unnamedMain.resolvedTitle(summaryTitle: "   ", isDefault: true) == nil)

    // Manually renamed channel chat shows its custom title over channel.chatTitle.
    let renamedChannel = try decoder.decode(
      BotChat.self,
      from: Data(
        #"{"id":"c-tg","kind":"channel","sessionId":"s-tg","title":"Release sync","titleManuallySet":true,"channel":{"channelKey":"telegram","chatId":"42","chatTitle":"Dev Group"}}"#
          .utf8
      )
    )
    #expect(renamedChannel.resolvedTitle(summaryTitle: "Summary title") == "Release sync")

    // Un-renamed channel chat keeps channel.chatTitle even when chat.title or summary.title is populated.
    let unnamedChannel = try decoder.decode(
      BotChat.self,
      from: Data(
        #"{"id":"c-tg","kind":"channel","sessionId":"s-tg","title":"Old fallback","channel":{"channelKey":"telegram","chatId":"42","chatTitle":"  Sam  ","direct":true}}"#
          .utf8
      )
    )
    #expect(unnamedChannel.resolvedTitle(summaryTitle: nil) == "Sam")
    #expect(unnamedChannel.resolvedTitle(summaryTitle: "First message") == "Sam")

    // Un-renamed channel DM without channel.chatTitle falls back to chat.title, then summaryTitle.
    let dmChannel = BotChat(
      id: "c-dm", kind: .channel, sessionId: "s-dm", title: "Telegram DM",
      channel: BotChatChannel(channelKey: "telegram", chatId: "99", chatTitle: nil, direct: true))
    #expect(dmChannel.resolvedTitle(summaryTitle: "Hello") == "Telegram DM")

    let summaryOnly = BotChat(id: "c-user", kind: .user, sessionId: "s-2", title: "  ")
    #expect(summaryOnly.resolvedTitle(summaryTitle: "  Draft notes  ") == "Draft notes")

    let empty = BotChat(id: "c-empty", kind: .user, sessionId: nil, title: "")
    #expect(empty.resolvedTitle(summaryTitle: nil) == nil)
  }

  @Test func validatesNativePermissionModesAgainstEntryCeilingsAndEncodesStartMode() throws {
    #expect(BotPermissionMode.isAllowed(agentId: "antigravity", mode: "full-access", ceiling: .full))
    #expect(!BotPermissionMode.isAllowed(agentId: "antigravity", mode: "full-access", ceiling: .commands))
    #expect(BotPermissionMode.isAllowed(agentId: "antigravity", mode: "auto", ceiling: .commands))
    #expect(!BotPermissionMode.isAllowed(agentId: "antigravity", mode: "auto", ceiling: .write))
    #expect(BotPermissionMode.isAllowed(agentId: "antigravity", mode: "accept-edits", ceiling: .write))
    #expect(!BotPermissionMode.isAllowed(agentId: "antigravity", mode: "accept-edits", ceiling: .read))
    #expect(BotPermissionMode.isAllowed(agentId: "antigravity", mode: "default", ceiling: .read))
    #expect(BotPermissionMode.isAllowed(agentId: "claude-code~work", mode: "acceptEdits", ceiling: .write))
    #expect(!BotPermissionMode.isAllowed(agentId: "claude-code~work", mode: "bypassPermissions", ceiling: .commands))
    #expect(BotPermissionMode.isAllowed(agentId: "codex", mode: "agent", ceiling: .commands))
    #expect(!BotPermissionMode.isAllowed(agentId: "codex", mode: "agent-full-access", ceiling: .commands))

    let choices: [ConfigOption.Choice] = [
      .init(value: "default", name: "Default", description: nil),
      .init(value: "accept-edits", name: "Accept edits", description: nil),
      .init(value: "auto", name: "Auto", description: nil),
      .init(value: "full-access", name: "Full access", description: nil),
    ]
    #expect(BotPermissionMode.defaultMode(choices: choices, level: .commands) == "auto")
    #expect(BotPermissionMode.defaultMode(choices: choices, level: .write) == "accept-edits")
    #expect(BotPermissionMode.defaultMode(choices: choices, level: .read) == "default")
    #expect(BotPermissionMode.defaultMode(choices: choices, level: .full) == "full-access")

    let start = BotChatStart(agentId: "antigravity", model: "gemini-4-neon", effort: "high", mode: "full-access")
    let data = try JSONEncoder().encode(start)
    let decoded = try JSONDecoder().decode(BotChatStart.self, from: data)
    #expect(decoded == start)
  }

  @Test func mapsBotWorkRequestEntryToSyntheticToolEntryAcrossApprovalKinds() throws {
    let rawJSON = #"""
      {
        "kind": "bot_work_request",
        "id": "e-work-1",
        "workSessionId": "ws-1",
        "workSessionTitle": "Refactor theme",
        "workAgentId": "gemini",
        "workHostId": "host-b",
        "workHostName": "Elliots-Mini",
        "toolTitle": "Edit LynkTheme.kt",
        "toolKind": "edit",
        "locations": [{"path": "apps/android/LynkTheme.kt", "line": 12}],
        "rawInput": "LynkTheme.kt",
        "reason": "First write outside grant",
        "permission": {
          "requestId": "perm-1",
          "options": [
            {"id": "allow_once", "name": "Allow once", "kind": "allow_once"},
            {"id": "reject_once", "name": "Deny", "kind": "reject_once"}
          ],
          "plan": {"markdown": "## Plan\n- Step 1"}
        },
        "permissionResult": null,
        "after": null
      }
      """#
    let jsonVal = try JSONDecoder().decode(JSONValue.self, from: Data(rawJSON.utf8))
    guard case .object(let obj) = jsonVal, case .botWorkRequest(let work) = ThreadEntry(json: obj) else {
      Issue.record("Expected decoded bot_work_request entry")
      return
    }

    let synthetic = work.syntheticToolEntry
    #expect(synthetic.id == "e-work-1")
    #expect(synthetic.title == "Edit LynkTheme.kt")
    #expect(synthetic.toolKind == .edit)
    #expect(synthetic.status == .pending)
    #expect(synthetic.locations.first?.path == "apps/android/LynkTheme.kt")
    #expect(synthetic.rawInput == "LynkTheme.kt")
    // Why it came to the Bot's chat is a reason to ask, not the agent's words about the call.
    #expect(synthetic.description == nil)
    #expect(synthetic.permission?.reason == "First write outside grant")
    let subject = AskedSubject(synthetic)
    #expect(subject.reason == "First write outside grant")
    #expect(subject.agentWords.isEmpty)
    var explained = work
    explained.permission?.reason = "It writes a file"
    #expect(AskedSubject(explained.syntheticToolEntry).reason == "It writes a file\nFirst write outside grant")
    explained.permission?.reason = explained.reason
    #expect(AskedSubject(explained.syntheticToolEntry).reason == "First write outside grant")
    #expect(synthetic.permission?.requestId == "perm-1")
    #expect(synthetic.planVersion == 1)

    var settled = work
    settled.permission = nil
    settled.permissionResult = .answered(optionId: "allow_once", kind: .allowOnce)
    #expect(!settled.waits)
    #expect(settled.syntheticToolEntry.status == .completed)
    #expect(settled.syntheticToolEntry.permission == nil)
    #expect(settled.syntheticToolEntry.permissionResult != nil)
  }

  @Test func resolvesBotWorkApprovalTargetToOwningChatNeverWorkSession() throws {
    let mainChat = BotChat(
      id: "main", kind: .user, sessionId: "s-main", title: "Main", archived: false, createdAt: 1, updatedAt: 10)
    let parallelChat = BotChat(
      id: "c-topic", kind: .user, sessionId: "s-topic", title: "Android UI", archived: false, createdAt: 2,
      updatedAt: 20)
    let archivedChat = BotChat(
      id: "c-old", kind: .user, sessionId: "s-old", title: "Old", archived: true, createdAt: 1, updatedAt: 5)
    let bot = BotView(
      id: "bot-1",
      name: "BaoBao",
      handle: "baobao",
      mainSessionId: "s-main",
      defaultChatId: "main",
      chats: [mainChat, parallelChat, archivedChat]
    )

    // 1. 优先命中服务端写入的 escalatedSessionId 与 escalatedEntryId（指向并行对话，绝非工作会话）。
    let escalatedReq = BotRequest(
      id: "req-1",
      botId: "bot-1",
      title: "Refactor theme",
      source: BotRequestSource(kind: .main, sessionId: "s-topic"),
      sessionId: "s-work-999",
      status: .waitingUser,
      escalatedEntryId: "e-42",
      escalatedSessionId: "s-topic"
    )
    let target1 = BotWorkApprovalTarget.resolve(bot: bot, request: escalatedReq)
    #expect(target1.chatSessionId == "s-topic")
    #expect(target1.entryId == "e-42")
    #expect(target1.chatId == "c-topic")
    #expect(target1.chatSessionId != escalatedReq.sessionId)

    // 2. 来源对话未归档但未带 escalatedSessionId 时，回退到来源对话。
    let sourceFallbackReq = BotRequest(
      id: "req-2",
      botId: "bot-1",
      title: "Fallback",
      source: BotRequestSource(kind: .main, sessionId: "s-topic"),
      sessionId: "s-work-888",
      status: .waitingUser
    )
    let target2 = BotWorkApprovalTarget.resolve(bot: bot, request: sourceFallbackReq)
    #expect(target2.chatSessionId == "s-topic")
    #expect(target2.chatId == "c-topic")

    // 3. 来源对话已归档时，自动回退到 Bot 主对话。
    let archivedFallbackReq = BotRequest(
      id: "req-3",
      botId: "bot-1",
      title: "Archived source",
      source: BotRequestSource(kind: .main, sessionId: "s-old"),
      sessionId: "s-work-777",
      status: .waitingUser
    )
    let target3 = BotWorkApprovalTarget.resolve(bot: bot, request: archivedFallbackReq)
    #expect(target3.chatSessionId == "s-main")
    #expect(target3.chatId == "main")
  }

  // MARK: - Bot Parity (Attachments, chatLevel, Webhook Auth, MCP Grants, Project Promotion, bot_work)

  @Test func encodesSendBotMainWithContentAndStart() async throws {
    let channel = V2RecordingChannel { method, params in
      #expect(method == "bots.sendMain")
      #expect(params["botId"]?.stringValue == "bot-1")
      #expect(params["text"]?.stringValue == "")
      if case .array(let contentItems) = params["content"] {
        #expect(contentItems.count == 1)
        #expect(contentItems.first?["type"]?.stringValue == "ref")
        #expect(contentItems.first?["ref"]?["kind"]?.stringValue == "attachment")
        #expect(contentItems.first?["ref"]?["attachment"]?["id"]?.stringValue == "att-1")
      } else {
        Issue.record("Expected content array in bots.sendMain params")
      }
      #expect(params["start"]?["agentId"]?.stringValue == "antigravity")
      #expect(params["start"]?["model"]?.stringValue == "gemini-4-neon")
      #expect(params["start"]?["effort"]?.stringValue == "xhigh")
      #expect(params["start"]?["mode"]?.stringValue == "full-access")
      let bot = try JSONValue(encoding: BotView(id: "bot-1", name: "Dev", handle: "dev", mainSessionId: "s-main-1"))
      return .object(["sessionId": .string("s-main-1"), "bot": bot])
    }
    let client = HostClient(channel: channel)
    let attachment = Attachment(
      id: "att-1",
      type: "file",
      name: "screenshot.png",
      uri: "file:///tmp/screenshot.png",
      mimeType: "image/png",
      size: 12_345
    )
    let result = try await client.sendBotMain(
      botId: "bot-1",
      text: "",
      content: [.ref(.attachment(attachment))],
      start: BotChatStart(agentId: "antigravity", model: "gemini-4-neon", effort: "xhigh", mode: "full-access")
    )
    #expect(result.sessionId == "s-main-1")
  }

  @Test func encodesPersistentChatLevelInBotChanges() throws {
    let changes = BotChanges(chatLevel: .write)
    let data = try JSONEncoder().encode(changes)
    let json = try JSONDecoder().decode(JSONValue.self, from: data)
    #expect(json["chatLevel"]?.stringValue == "write")

    let decoded = try JSONDecoder().decode(BotChanges.self, from: data)
    #expect(decoded.chatLevel == .write)
  }

  @Test func decodesCleansAndEncodesWebhookAuthModesAndCustomHeader() throws {
    // Unknown or omitted authMode defaults to .signature for older hosts.
    let legacyJSON = #"{"id":"wh-legacy","name":"CI","instruction":"Check"}"#
    let legacy = try JSONDecoder().decode(BotWebhook.self, from: Data(legacyJSON.utf8))
    #expect(legacy.authMode == .signature)
    #expect(legacy.authHeader == nil)

    let unknownModeJSON = #"{"id":"wh-u","name":"Future","instruction":"Run","authMode":"mtls"}"#
    let unknownMode = try JSONDecoder().decode(BotWebhook.self, from: Data(unknownModeJSON.utf8))
    #expect(unknownMode.authMode == .signature)

    let tokenJSON =
      #"{"id":"wh-tok","name":"Codeup","instruction":"Review","authMode":"token","authHeader":"  X-Codeup-Token  "}"#
    let tokenWebhook = try JSONDecoder().decode(BotWebhook.self, from: Data(tokenJSON.utf8))
    #expect(tokenWebhook.authMode == .token)
    #expect(tokenWebhook.authHeader == "x-codeup-token")

    let noneJSON = #"{"id":"wh-none","name":"Open","instruction":"Ping","authMode":"none"}"#
    let noneWebhook = try JSONDecoder().decode(BotWebhook.self, from: Data(noneJSON.utf8))
    #expect(noneWebhook.authMode == .none)

    // Header cleaning and validation rules: ASCII letters/digits/hyphens, max 64 chars, lowercased.
    #expect(cleanBotWebhookAuthHeader("  X-GitLab-Token ") == "x-gitlab-token")
    #expect(cleanBotWebhookAuthHeader("   ") == nil)
    #expect(cleanBotWebhookAuthHeader("bad_underscore") == nil)
    #expect(cleanBotWebhookAuthHeader("has space") == nil)
    #expect(cleanBotWebhookAuthHeader(String(repeating: "a", count: 64))?.count == 64)
    #expect(cleanBotWebhookAuthHeader(String(repeating: "a", count: 65)) == nil)
    #expect(isValidBotWebhookAuthHeaderInput(""))
    #expect(isValidBotWebhookAuthHeaderInput("  "))
    #expect(isValidBotWebhookAuthHeaderInput("X-Codeup-Token"))
    #expect(!isValidBotWebhookAuthHeaderInput("X_Invalid_Header"))
    #expect(!isValidBotWebhookAuthHeaderInput(String(repeating: "h", count: 65)))

    // BotWebhookInput encoding: explicit set, explicit null clear, and omitted field.
    let setInput = BotWebhookInput(authMode: .token, authHeader: .some("X-Codeup-Token"))
    #expect(setInput.json["authMode"]?.stringValue == "token")
    #expect(setInput.json["authHeader"]?.stringValue == "x-codeup-token")

    let clearNilInput = BotWebhookInput(authMode: .token, authHeader: .some(nil))
    #expect(clearNilInput.json["authHeader"] == .null)

    let clearEmptyInput = BotWebhookInput(authMode: .signature, authHeader: .some("   "))
    #expect(clearEmptyInput.json["authMode"]?.stringValue == "signature")
    #expect(clearEmptyInput.json["authHeader"] == .null)

    let omittedInput = BotWebhookInput(enabled: false)
    #expect(omittedInput.json["authMode"] == nil)
    #expect(omittedInput.json["authHeader"] == nil)
  }

  @Test func roundTripsMcpToolGrantsAndPreservesThemAcrossPlaceGrantEdits() throws {
    #expect(kettuAllowBotMcpOptionId == "__kettu_allow_bot_mcp__")
    #expect(kettuAllowSessionOptionId == "__kettu_allow_session__")

    let mcpWithTime = BotGrant.mcpTool(server: "github", tool: "create_issue", grantedAt: 1_700_000_000_000)
    let mcpWithoutTime = BotGrant.mcpTool(server: "linear", tool: "list_issues", grantedAt: nil)
    #expect(mcpWithTime.isMcpToolGrant)
    #expect(!mcpWithTime.isPlaceGrant)
    #expect(mcpWithTime.displayName == "github / create_issue")

    let encodedWithTime = try JSONEncoder().encode(mcpWithTime)
    let jsonWithTime = try JSONDecoder().decode(JSONValue.self, from: encodedWithTime)
    #expect(jsonWithTime["kind"]?.stringValue == "mcp_tool")
    #expect(jsonWithTime["server"]?.stringValue == "github")
    #expect(jsonWithTime["tool"]?.stringValue == "create_issue")
    #expect(jsonWithTime["grantedAt"] == .int(1_700_000_000_000))
    #expect(try JSONDecoder().decode(BotGrant.self, from: encodedWithTime) == mcpWithTime)

    let encodedWithoutTime = try JSONEncoder().encode(mcpWithoutTime)
    let jsonWithoutTime = try JSONDecoder().decode(JSONValue.self, from: encodedWithoutTime)
    #expect(jsonWithoutTime["kind"]?.stringValue == "mcp_tool")
    #expect(jsonWithoutTime["grantedAt"] == nil)
    #expect(try JSONDecoder().decode(BotGrant.self, from: encodedWithoutTime) == mcpWithoutTime)

    // Tolerant decoding when grantedAt arrives as a JSON floating-point number.
    let doubleTimeJSON = #"{"kind":"mcp_tool","server":"slack","tool":"post","grantedAt":1700000000123.0}"#
    let decodedDouble = try JSONDecoder().decode(BotGrant.self, from: Data(doubleTimeJSON.utf8))
    #expect(decodedDouble == .mcpTool(server: "slack", tool: "post", grantedAt: 1_700_000_000_123))

    let existing: [BotGrant] = [
      .project(hostId: nil, hostName: "Mac", path: "/repo/a", name: "a", level: .write),
      .ssh(serverId: "srv-1", name: "prod", level: .read),
      mcpWithTime,
      mcpWithoutTime,
    ]
    let replacementPlaces: [BotGrant] = [
      .folder(hostId: nil, hostName: "Mac", path: "/tmp/docs", name: "docs", level: .read)
    ]

    let replaced = BotGrant.replacingPlaceGrants(existing, with: replacementPlaces)
    #expect(replaced.filter(\.isPlaceGrant) == replacementPlaces)
    #expect(replaced.filter(\.isMcpToolGrant) == [mcpWithTime, mcpWithoutTime])
    #expect(replaced.contains(.ssh(serverId: "srv-1", name: "prod", level: .read)))

    let preserved = BotGrant.preservingMcpTools(in: replacementPlaces, from: existing)
    #expect(preserved.filter(\.isPlaceGrant) == replacementPlaces)
    #expect(preserved.filter(\.isMcpToolGrant) == [mcpWithTime, mcpWithoutTime])

    // Merging updates an existing MCP tool grant by (server, tool) without duplicating it.
    let updatedMcp = BotGrant.mcpTool(server: "github", tool: "create_issue", grantedAt: 1_800_000_000_000)
    let merged = BotGrant.merging(existing, with: [updatedMcp])
    #expect(merged.filter(\.isMcpToolGrant).count == 2)
    #expect(merged.contains(updatedMcp))
  }

  @Test func decodesAndEncodesBotTargetAccessProjectPromotion() async throws {
    let registerOnlyRaw = #"""
      {
        "kind": "bot_target_access",
        "id": "e-reg",
        "botId": "b1",
        "botName": "Dev",
        "hostId": null,
        "hostName": "Mac",
        "platform": "darwin",
        "online": true,
        "alreadyAuthorizedHost": true,
        "requestedProjectPath": "/Users/me/scratch",
        "requestedProjectName": "scratch",
        "requestedFolder": true,
        "registerProjectOnly": true,
        "reason": "Register folder as project",
        "level": "write",
        "expiresAt": 999,
        "outcome": {
          "decision": "allow_permanent",
          "projectMode": "selected_projects",
          "projectPaths": ["/Users/me/scratch"],
          "level": "write",
          "promotedProject": true
        }
      }
      """#
    let regVal = try JSONDecoder().decode(JSONValue.self, from: Data(registerOnlyRaw.utf8))
    guard case .object(let regObj) = regVal, case .botTargetAccess(let regEntry) = ThreadEntry(json: regObj) else {
      Issue.record("Expected bot_target_access entry")
      return
    }
    #expect(regEntry.registerProjectOnly)
    #expect(!regEntry.canPromoteLocalFolderToProject)
    if case .allowed(let permanent, _, let paths, let level, let promotedProject) = regEntry.outcome {
      #expect(permanent)
      #expect(paths == ["/Users/me/scratch"])
      #expect(level == .write)
      #expect(promotedProject)
    } else {
      Issue.record("Expected allowed outcome with promotedProject")
    }

    let localFolder = BotTargetAccessEntry(
      id: "e-local",
      botId: "b1",
      botName: "Dev",
      botHandle: "dev",
      hostId: nil,
      requestedProjectPath: "/Users/me/notes",
      requestedFolder: true,
      registerProjectOnly: false
    )
    #expect(localFolder.canPromoteLocalFolderToProject)

    let remoteFolder = BotTargetAccessEntry(
      id: "e-remote",
      botId: "b1",
      botName: "Dev",
      botHandle: "dev",
      hostId: "h-linux",
      requestedProjectPath: "/srv/notes",
      requestedFolder: true,
      registerProjectOnly: false
    )
    #expect(!remoteFolder.canPromoteLocalFolderToProject)

    let askJSON =
      #"{"sessionId":"s1","entryId":"e1","botId":"b1","hostId":null,"hostName":"Mac","path":"/tmp/x","level":"write","registerProjectOnly":true}"#
    let ask = try JSONDecoder().decode(BotGrantAsk.self, from: Data(askJSON.utf8))
    #expect(ask.registerProjectOnly)

    let promoteChannel = V2RecordingChannel { method, params in
      #expect(method == "sessions.answerBotTargetAccess")
      #expect(params["decision"]?.stringValue == "allow_permanent")
      #expect(params["registerProject"] == .bool(true))
      return .null
    }
    try await HostClient(channel: promoteChannel).answerBotTargetAccess(
      "s1", entryId: "e-local", decision: .allowPermanent,
      projectMode: .selectedProjects, projectPaths: ["/Users/me/notes"], level: .write,
      registerProject: true
    )

    let plainChannel = V2RecordingChannel { method, params in
      #expect(method == "sessions.answerBotTargetAccess")
      #expect(params["registerProject"] == nil)
      return .null
    }
    try await HostClient(channel: plainChannel).answerBotTargetAccess(
      "s1", entryId: "e-local", decision: .allowOnce,
      projectMode: .selectedProjects, projectPaths: ["/Users/me/notes"], level: .read
    )
  }

  @Test func resolvesBotWorkApprovalRoutingFallbackAndExecutionLevel() {
    let runningReq = BotRequest(
      id: "req-run", botId: "b1", title: "Run tests",
      source: BotRequestSource(kind: .main, sessionId: "s-main"),
      level: .commands, sessionId: "ws-1", status: .running
    )
    let waitingSameHost = BotRequest(
      id: "req-wait", botId: "b1", title: "Edit config",
      source: BotRequestSource(kind: .main, sessionId: "s-main"),
      level: .write, sessionId: "ws-2", status: .waitingUser,
      escalatedSessionId: "s-chat"
    )
    let waitingCrossHost = BotRequest(
      id: "req-cross", botId: "b1", title: "Deploy",
      source: BotRequestSource(kind: .main, sessionId: "s-main"),
      targetHostId: "host-linux", sessionId: "ws-3", status: .waitingUser,
      escalatedSessionId: "s-home-chat"
    )

    #expect(
      BotWorkApprovalRouting.findWorkRequest(
        in: [runningReq, waitingSameHost], workSessionId: "ws-2", requestId: nil
      )?.id == "req-wait"
    )
    #expect(
      BotWorkApprovalRouting.findWorkRequest(
        in: [runningReq, waitingSameHost], workSessionId: "other", requestId: "req-run"
      )?.id == "req-run"
    )

    #expect(BotWorkApprovalRouting.shouldFallback(from: HostRequestError(code: "restricted", message: "read-only")))
    #expect(
      !BotWorkApprovalRouting.shouldFallback(from: HostRequestError(code: "conflict", message: "already settled")))

    // Still running (not awaiting user) stays .botHandling.
    #expect(
      BotWorkApprovalRouting.resolveRoute(
        workHostId: "h-mac", workSessionId: "ws-1", workRequest: runningReq,
        botHomeHostId: "h-mac", botHomeHostOnline: true, botMainSessionId: "s-main"
      ) == .botHandling
    )

    // Same-host waiting request submits directly to work session with fallback to escalated chat session.
    #expect(
      BotWorkApprovalRouting.resolveRoute(
        workHostId: "h-mac", workSessionId: "ws-2", workRequest: waitingSameHost,
        botHomeHostId: "h-mac", botHomeHostOnline: true, botMainSessionId: "s-main"
      )
        == .direct(
          targetHostId: "h-mac", targetSessionId: "ws-2",
          fallbackHostId: "h-mac", fallbackSessionId: "s-chat"
        )
    )

    // Cross-host escalation with Home Host online routes directly to escalated chat session on Home Host.
    #expect(
      BotWorkApprovalRouting.resolveRoute(
        workHostId: "host-linux", workSessionId: "ws-3", workRequest: waitingCrossHost,
        botHomeHostId: "h-mac", botHomeHostOnline: true, botMainSessionId: "s-main"
      ) == .direct(targetHostId: "h-mac", targetSessionId: "s-home-chat")
    )

    // Once host rejects direct submission with restricted and no fallback could handle it, show fallback banner.
    #expect(
      BotWorkApprovalRouting.resolveRoute(
        workHostId: "h-mac", workSessionId: "ws-2", workRequest: waitingSameHost,
        botHomeHostId: "h-mac", botHomeHostOnline: true, botMainSessionId: "s-main",
        directRestrictedByHost: true
      ) == .fallbackBanner
    )

    // Execution level precedence: explicit request.level -> request.scope.level -> config mode.
    #expect(BotWorkApprovalRouting.executionLevel(agentId: "claude-code", request: runningReq) == .commands)
    let scopeOnlyReq = BotRequest(
      id: "req-scope", botId: "b1", title: "Edit",
      source: BotRequestSource(kind: .main),
      scope: PermissionScope(level: .edit, web: false),
      status: .running
    )
    #expect(BotWorkApprovalRouting.executionLevel(agentId: "claude-code", request: scopeOnlyReq) == .write)
    let modeOption = ConfigOption(
      id: "mode", name: "Mode", description: nil, category: .mode, type: "select",
      value: .string("accept-edits"), choices: nil
    )
    #expect(
      BotWorkApprovalRouting.executionLevel(agentId: "antigravity", request: nil, config: [modeOption]) == .write
    )
    let fullModeOption = ConfigOption(
      id: "mode", name: "Mode", description: nil, category: .mode, type: "select",
      value: .string("full-access"), choices: nil
    )
    #expect(
      BotWorkApprovalRouting.executionLevel(agentId: "antigravity", request: nil, config: [fullModeOption]) == .full
    )
  }
}

private struct V2RecordingChannel: HostChannel {
  let handler: @Sendable (String, JSONValue) async throws -> JSONValue

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    try await handler(method, params)
  }

  func messages() -> AsyncStream<ChannelMessage> {
    AsyncStream { $0.finish() }
  }
}
