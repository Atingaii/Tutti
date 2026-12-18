import Foundation
import KettuKit
import Testing

@Suite struct RoutineAgentSelectionTests {
  private func makeAgent(
    id: String,
    name: String,
    harnessName: String? = nil,
    state: String = "ready",
    registered: Bool? = true,
    disabled: Bool? = false,
    hidden: Bool? = false,
    email: String? = nil
  ) throws -> AgentStatus {
    var obj: JSONObject = [
      "id": .string(id),
      "name": .string(name),
      "state": .string(state),
      "limits": [],
    ]
    if let harnessName { obj["harnessName"] = .string(harnessName) }
    if let registered { obj["registered"] = .bool(registered) }
    if let disabled { obj["disabled"] = .bool(disabled) }
    if let hidden { obj["hidden"] = .bool(hidden) }
    if let email { obj["account"] = ["kind": "oauth", "label": "OAuth", "email": .string(email)] }
    return try JSONValue.object(obj).decode(as: AgentStatus.self)
  }

  @Test func includesAllSupportedHarnessesWithoutLegacyWhitelist() throws {
    let agents = try [
      makeAgent(id: "claude-code", name: "Claude Code", harnessName: "Claude Code"),
      makeAgent(id: "codex", name: "Codex", harnessName: "Codex"),
      makeAgent(
        id: "antigravity~ultra", name: "Ultra 20", harnessName: "Antigravity", email: "ultra@example.com"),
      makeAgent(
        id: "antigravity~pro", name: "AI Pro", harnessName: "Antigravity", email: "pro@example.com"),
      makeAgent(id: "pi", name: "Pi", harnessName: "Pi"),
      makeAgent(id: "opencode", name: "OpenCode", harnessName: "OpenCode"),
      makeAgent(id: "grok", name: "Grok", harnessName: "Grok"),
      makeAgent(id: "deepseek", name: "DeepSeek", harnessName: "DeepSeek", disabled: true),
      makeAgent(id: "zcode", name: "ZCode", harnessName: "ZCode", hidden: true),
      makeAgent(id: "missing-cli", name: "Missing", state: "not-installed"),
    ]

    let selectable = Routine.selectableAgents(from: agents, selectedAgentId: "antigravity~ultra")
    #expect(
      selectable.map(\.id) == [
        "claude-code", "codex", "antigravity~ultra", "antigravity~pro", "pi", "opencode", "grok",
      ])
    #expect(selectable.first(where: { $0.id == "antigravity~ultra" })?.harnessName == "Antigravity")
    #expect(selectable.first(where: { $0.id == "antigravity~ultra" })?.email == "ultra@example.com")
  }

  @Test func preservesSelectedAgentFallbackWhenHiddenOrRemoved() throws {
    let agents = try [
      makeAgent(id: "claude-code", name: "Claude Code", harnessName: "Claude Code"),
      makeAgent(
        id: "antigravity~hidden", name: "Hidden AGY", harnessName: "Antigravity", hidden: true,
        email: "hidden@example.com"),
    ]

    let withHiddenSelected = Routine.selectableAgents(from: agents, selectedAgentId: "antigravity~hidden")
    #expect(withHiddenSelected.map(\.id) == ["claude-code", "antigravity~hidden"])
    #expect(withHiddenSelected.last?.name == "Hidden AGY")
    #expect(withHiddenSelected.last?.harnessName == "Antigravity")
    #expect(withHiddenSelected.last?.email == "hidden@example.com")

    let withRemovedSelected = Routine.selectableAgents(from: agents, selectedAgentId: "antigravity~removed")
    #expect(withRemovedSelected.map(\.id) == ["claude-code", "antigravity~removed"])
    #expect(withRemovedSelected.last?.name == "antigravity~removed")
  }

  @Test func selectsDefaultAgentAcrossAnyHarness() throws {
    let agyOnly = try [
      makeAgent(id: "claude-code", name: "Claude Code", disabled: true),
      makeAgent(id: "antigravity~ultra", name: "Ultra 20", harnessName: "Antigravity"),
      makeAgent(id: "pi", name: "Pi", harnessName: "Pi"),
    ]
    #expect(Routine.defaultAgent(in: agyOnly) == "antigravity~ultra")

    let listedFallback = try [
      makeAgent(id: "pi", name: "Pi", state: "not-installed", registered: true, disabled: false)
    ]
    #expect(Routine.defaultAgent(in: listedFallback) == "pi")

    #expect(Routine.defaultAgent(in: []) == "claude-code")
  }
}

@Suite struct SessionsSnapshotBotTests {
  private func makeSummary(
    id: String,
    origin: String,
    status: String = "ready",
    attention: String = "none",
    permissionCount: Int = 0,
    updatedAt: Double = 2_000,
    archivedAt: Double? = nil,
    prepared: Bool = false
  ) throws -> SessionSummary {
    var obj: JSONObject = [
      "id": .string(id),
      "agentId": "claude-code",
      "projectPath": "/repo",
      "scratch": false,
      "title": "Task",
      "status": .string(status),
      "attention": .string(attention),
      "permissionCount": .int(permissionCount),
      "createdAt": 1_000,
      "updatedAt": .double(updatedAt),
      "parentId": nil,
      "origin": .string(origin),
      "description": nil,
      "missing": false,
      "branch": nil,
      "pr": nil,
      "model": nil,
      "pinnedAt": nil,
      "archivedAt": archivedAt.map(JSONValue.double) ?? .null,
    ]
    if prepared {
      obj["prepared"] = ["config": [], "openedAt": 1_000]
    }
    return try JSONValue.object(obj).decode(as: SessionSummary.self)
  }

  @Test func classifiesBotMainAndIsolatesReadOnlyBotWorkApprovals() throws {
    let startOfDay: Double = 1_500

    let waitingBotMain = try makeSummary(
      id: "bm-wait", origin: "bot_main", status: "ready", attention: "permission", permissionCount: 2)
    #expect(SessionsSnapshot.classifyBotSession(waitingBotMain, startOfDayMs: startOfDay) == .waiting(requests: 2))

    let waitingBotMainAttentionOnly = try makeSummary(
      id: "bm-att", origin: "bot_main", status: "awaiting_permission", attention: "permission", permissionCount: 0)
    #expect(
      SessionsSnapshot.classifyBotSession(waitingBotMainAttentionOnly, startOfDayMs: startOfDay)
        == .waiting(requests: 1))

    let runningBotMain = try makeSummary(id: "bm-run", origin: "bot_main", status: "running")
    #expect(SessionsSnapshot.classifyBotSession(runningBotMain, startOfDayMs: startOfDay) == .running)

    let finishedBotMain = try makeSummary(id: "bm-done", origin: "bot_main", status: "ready", updatedAt: 1_800)
    #expect(SessionsSnapshot.classifyBotSession(finishedBotMain, startOfDayMs: startOfDay) == .finishedToday)

    let oldBotMain = try makeSummary(id: "bm-old", origin: "bot_main", status: "ready", updatedAt: 1_000)
    #expect(SessionsSnapshot.classifyBotSession(oldBotMain, startOfDayMs: startOfDay) == .idle)

    // Read-only bot_work permissions never count as waiting approvals; active work stays running.
    let awaitingBotWork = try makeSummary(
      id: "bw-wait", origin: "bot_work", status: "awaiting_permission", attention: "permission", permissionCount: 1)
    #expect(SessionsSnapshot.classifyBotSession(awaitingBotWork, startOfDayMs: startOfDay) == .running)

    let runningBotWork = try makeSummary(id: "bw-run", origin: "bot_work", status: "running")
    #expect(SessionsSnapshot.classifyBotSession(runningBotWork, startOfDayMs: startOfDay) == .running)

    let finishedBotWork = try makeSummary(id: "bw-done", origin: "bot_work", status: "ready", updatedAt: 1_900)
    #expect(SessionsSnapshot.classifyBotSession(finishedBotWork, startOfDayMs: startOfDay) == .finishedToday)

    // Archived, prepared, and non-Bot sessions are excluded.
    let archivedBot = try makeSummary(id: "bm-arch", origin: "bot_main", status: "running", archivedAt: 1_999)
    #expect(SessionsSnapshot.classifyBotSession(archivedBot, startOfDayMs: startOfDay) == nil)

    let preparedBot = try makeSummary(id: "bm-prep", origin: "bot_main", status: "running", prepared: true)
    #expect(SessionsSnapshot.classifyBotSession(preparedBot, startOfDayMs: startOfDay) == nil)

    let userSession = try makeSummary(id: "u-1", origin: "user", status: "running")
    #expect(SessionsSnapshot.classifyBotSession(userSession, startOfDayMs: startOfDay) == nil)
  }

  @Test func formatsBotRowTitlesWithoutDuplication() {
    #expect(SessionsSnapshot.botRowTitle(botName: "Dev Manager", sessionTitle: "Fix CI") == "Dev Manager · Fix CI")
    #expect(SessionsSnapshot.botRowTitle(botName: "Dev Manager", sessionTitle: nil) == "Dev Manager")
    #expect(SessionsSnapshot.botRowTitle(botName: "Dev Manager", sessionTitle: "   ") == "Dev Manager")
    #expect(SessionsSnapshot.botRowTitle(botName: "Dev Manager", sessionTitle: "Dev Manager") == "Dev Manager")
    #expect(
      SessionsSnapshot.botRowTitle(botName: "Dev Manager", sessionTitle: "Dev Manager · Release")
        == "Dev Manager · Release")
    #expect(SessionsSnapshot.botRowTitle(botName: nil, sessionTitle: "Fix CI") == "Fix CI")
    #expect(SessionsSnapshot.botRowTitle(botName: nil, sessionTitle: nil) == "")
  }

  @Test func encodesAndDecodesBotRowFieldsWithBackwardCompatibility() throws {
    let botRow = SessionsSnapshot.Row(
      hostId: "h1", itemId: "s-bot", title: "Dev Manager · PR review", agentId: "claude-code",
      waits: true, line: "Run git status", since: 1_000, hostName: "Mac Studio", platform: "macOS",
      isBot: true, botName: "Dev Manager")
    let encoded = try JSONEncoder().encode(SessionsSnapshot(needs: 1, running: 0, rows: [botRow]))
    let decoded = try JSONDecoder().decode(SessionsSnapshot.self, from: encoded)
    #expect(decoded.rows.count == 1)
    #expect(decoded.rows[0].isBot == true)
    #expect(decoded.rows[0].botName == "Dev Manager")

    // Legacy snapshot JSON without `isBot` / `botName` decodes cleanly with nil values.
    let legacyJSON = """
      {
        "needs": 0,
        "running": 1,
        "rows": [
          {
            "hostId": "h1",
            "itemId": "s-legacy",
            "isTask": false,
            "title": "Legacy session",
            "waits": false,
            "since": 500
          }
        ]
      }
      """
    let legacy = try JSONDecoder().decode(SessionsSnapshot.self, from: Data(legacyJSON.utf8))
    #expect(legacy.rows.count == 1)
    #expect(legacy.rows[0].itemId == "s-legacy")
    #expect(legacy.rows[0].isBot == nil)
    #expect(legacy.rows[0].botName == nil)
  }
}

@Suite struct ExternalNavigationBotDeepLinkTests {
  @Test func routesBotMainWithChatIdDirectlyToBotChatUnderBotPage() {
    let context = ExternalSessionContext(
      hostId: "h1",
      sessionId: "s-main-2",
      origin: .botMain,
      botId: "bot-1",
      botHomeHostId: "h1",
      botChatId: "chat-2",
      botKnown: true)

    let action = ExternalNavigationPlanner.planSession(
      currentTab: .usage,
      currentStacks: [.usage: []],
      hostId: "h1",
      sessionId: "s-main-2",
      context: context)

    #expect(
      action
        == .replace(
          tab: .sessions,
          stack: [
            .bot(hostId: "h1", botId: "bot-1"),
            .botChat(hostId: "h1", botId: "bot-1", chatId: "chat-2"),
          ],
          needsBackfill: false))
  }

  @Test func preservesExistingBotPageAndKeepsCurrentWhenAlreadyOnTargetBotChat() {
    let context = ExternalSessionContext(
      hostId: "h1",
      sessionId: "s-main-2",
      origin: .botMain,
      botId: "bot-1",
      botHomeHostId: "h1",
      botChatId: "chat-2",
      botKnown: true)

    // Viewing BotPage pushes BotChat on top of the preserved BotPage.
    let fromBotPage = ExternalNavigationPlanner.planSession(
      currentTab: .sessions,
      currentStacks: [.sessions: [.bot(hostId: "h1", botId: "bot-1")]],
      hostId: "h1",
      sessionId: "s-main-2",
      context: context)
    #expect(
      fromBotPage
        == .replace(
          tab: .sessions,
          stack: [
            .bot(hostId: "h1", botId: "bot-1"),
            .botChat(hostId: "h1", botId: "bot-1", chatId: "chat-2"),
          ],
          needsBackfill: false))

    // Already viewing the target BotChat keeps the existing stack unchanged.
    let fromSameChat = ExternalNavigationPlanner.planSession(
      currentTab: .sessions,
      currentStacks: [
        .sessions: [
          .bot(hostId: "h1", botId: "bot-1"),
          .botChat(hostId: "h1", botId: "bot-1", chatId: "chat-2"),
        ]
      ],
      hostId: "h1",
      sessionId: "s-main-2",
      context: context)
    #expect(fromSameChat == .keepCurrent)
  }

  @Test func fallsBackToBotPageWhenChatIdIsMissingAndRoutesBotWorkUnderBot() {
    let mainWithoutChat = ExternalSessionContext(
      hostId: "h1",
      sessionId: "s-main",
      origin: .botMain,
      botId: "bot-1",
      botHomeHostId: "h1",
      botChatId: nil,
      botKnown: true)

    let mainAction = ExternalNavigationPlanner.planSession(
      currentTab: .sessions,
      currentStacks: [:],
      hostId: "h1",
      sessionId: "s-main",
      context: mainWithoutChat)
    #expect(
      mainAction == .replace(tab: .sessions, stack: [.bot(hostId: "h1", botId: "bot-1")], needsBackfill: false))

    let workContext = ExternalSessionContext(
      hostId: "h2",
      sessionId: "s-work",
      origin: .botWork,
      botId: "bot-1",
      botHomeHostId: "h1",
      botKnown: true)
    let workAction = ExternalNavigationPlanner.planSession(
      currentTab: .sessions,
      currentStacks: [:],
      hostId: "h2",
      sessionId: "s-work",
      context: workContext)
    #expect(
      workAction
        == .replace(
          tab: .sessions,
          stack: [.bot(hostId: "h1", botId: "bot-1"), .session(hostId: "h2", sessionId: "s-work")],
          needsBackfill: false))

    // Cold-launch backfill prepends BotPage beneath a single-layer session.
    let backfilled = ExternalNavigationPlanner.backfillSession(
      tab: .sessions,
      currentStack: [.session(hostId: "h1", sessionId: "s-main-2")],
      context: ExternalSessionContext(
        hostId: "h1",
        sessionId: "s-main-2",
        origin: .botMain,
        botId: "bot-1",
        botHomeHostId: "h1",
        botChatId: "chat-2",
        botKnown: true))
    #expect(backfilled == [.bot(hostId: "h1", botId: "bot-1"), .session(hostId: "h1", sessionId: "s-main-2")])
  }
}
