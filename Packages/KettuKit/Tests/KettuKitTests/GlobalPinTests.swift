import Foundation
import Synchronization
import Testing

@testable import KettuKit

private final class PinRecordingChannel: HostChannel {
  private let results: [String: JSONValue]
  private let asked = Mutex<[(String, JSONValue)]>([])

  init(_ results: [String: JSONValue] = [:]) {
    self.results = results
  }

  var requests: [(method: String, params: JSONValue)] { asked.withLock { $0.map { ($0.0, $0.1) } } }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    asked.withLock { $0.append((method, params)) }
    return results[method] ?? .null
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

private func makeSessionJSON(
  id: String,
  scratch: Bool = false,
  pinnedAt: Double? = nil,
  pinScope: JSONValue? = nil
) -> JSONObject {
  var obj: JSONObject = [
    "id": .string(id),
    "agentId": "claude-code",
    "projectPath": .string(scratch ? "/Users/me/.kettu/scratch/\(id)" : "/Users/me/app"),
    "scratch": .bool(scratch),
    "title": .string(id),
    "status": "ready",
    "attention": "none",
    "permissionCount": 0,
    "createdAt": 1_000,
    "updatedAt": 2_000,
    "parentId": .null,
    "origin": "user",
    "description": .null,
    "missing": false,
    "branch": .null,
    "pr": .null,
    "model": .null,
    "pinnedAt": pinnedAt.map(JSONValue.double) ?? .null,
    "archivedAt": .null,
  ]
  if let pinScope { obj["pinScope"] = pinScope }
  return obj
}

private func makeTaskJSON(
  id: String,
  pinnedAt: Double? = nil,
  pinScope: JSONValue? = nil
) -> JSONObject {
  var obj: JSONObject = [
    "id": .string(id),
    "projectPath": "/Users/me/app",
    "title": .string(id),
    "workflowId": "wf",
    "workflowName": "Workflow",
    "status": "done",
    "end": "done",
    "steps": [],
    "at": .null,
    "needsYou": false,
    "error": false,
    "running": false,
    "branch": .null,
    "worktreePath": .null,
    "agents": ["claude-code"],
    "pinnedAt": pinnedAt.map(JSONValue.double) ?? .null,
    "archivedAt": .null,
    "unread": false,
    "createdAt": 1_000,
    "updatedAt": 2_000,
  ]
  if let pinScope { obj["pinScope"] = pinScope }
  return obj
}

private func makeTaskViewJSON(id: String, pinnedAt: Double? = nil, pinScope: JSONValue? = nil) -> JSONValue {
  var obj = makeTaskJSON(id: id, pinnedAt: pinnedAt, pinScope: pinScope)
  obj["text"] = "Run task"
  obj["workflow"] = ["format": 1, "name": "Workflow", "description": "", "sendBackLimit": 2, "steps": []]
  obj["rounds"] = []
  return .object(obj)
}

@Suite struct GlobalPinDecodingTests {
  @Test func decodesSessionAndTaskPinScopesAndTreatsUnknownAsAbsent() throws {
    let legacy: SessionSummary = try JSONValue.object(makeSessionJSON(id: "s1", pinnedAt: 10)).decode()
    #expect(legacy.pinScope == nil)
    #expect(legacy.effectivePinScope == .global)

    let project: SessionSummary = try JSONValue.object(
      makeSessionJSON(id: "s2", pinnedAt: 20, pinScope: "project")
    ).decode()
    #expect(project.pinScope == .project)
    #expect(project.effectivePinScope == .project)

    let sidebar: SessionSummary = try JSONValue.object(
      makeSessionJSON(id: "s3", pinnedAt: 30, pinScope: "sidebar")
    ).decode()
    #expect(sidebar.pinScope == .sidebar)
    #expect(sidebar.effectivePinScope == .sidebar)

    let unknown: SessionSummary = try JSONValue.object(
      makeSessionJSON(id: "s4", pinnedAt: 40, pinScope: "future_place")
    ).decode()
    #expect(unknown.pinScope == nil)
    #expect(unknown.effectivePinScope == .global)

    let nonString: SessionSummary = try JSONValue.object(
      makeSessionJSON(id: "s5", pinnedAt: 50, pinScope: 42)
    ).decode()
    #expect(nonString.pinScope == nil)
    #expect(nonString.effectivePinScope == .global)

    let taskSidebar: TaskSummary = try JSONValue.object(
      makeTaskJSON(id: "t1", pinnedAt: 100, pinScope: "sidebar")
    ).decode()
    #expect(taskSidebar.pinScope == .sidebar)
    #expect(taskSidebar.effectivePinScope == .sidebar)

    let taskUnknown: TaskSummary = try JSONValue.object(
      makeTaskJSON(id: "t2", pinnedAt: 200, pinScope: "weird")
    ).decode()
    #expect(taskUnknown.pinScope == nil)
    #expect(taskUnknown.effectivePinScope == .global)
  }

  @Test func decodesProjectNoProjectAndBotGroupsStateLeniently() throws {
    let projectSidebar: Project = try JSONValue.object([
      "path": "/p1", "name": "p1", "missing": false, "lastOpenedAt": 1, "pinnedAt": 50, "pinScope": "sidebar",
    ]).decode()
    #expect(projectSidebar.pinScope == .sidebar)
    #expect(projectSidebar.effectivePinScope == .sidebar)

    let projectUnknown: Project = try JSONValue.object([
      "path": "/p2", "name": "p2", "missing": false, "lastOpenedAt": 1, "pinnedAt": 50, "pinScope": "project",
    ]).decode()
    #expect(projectUnknown.pinScope == nil)
    #expect(projectUnknown.effectivePinScope == .global)

    let noProjectNew: NoProject = try JSONValue.object([
      "pinnedAt": 60, "pinScope": "sidebar", "sidebarPins": true,
    ]).decode()
    #expect(noProjectNew.pinScope == .sidebar)
    #expect(noProjectNew.effectivePinScope == .sidebar)
    #expect(noProjectNew.supportsSidebarPins)

    let noProjectOld: NoProject = try JSONValue.object([
      "pinnedAt": 60, "pinScope": "future",
    ]).decode()
    #expect(noProjectOld.pinScope == nil)
    #expect(noProjectOld.effectivePinScope == .global)
    #expect(!noProjectOld.supportsSidebarPins)

    let event = try HostEvent(
      json: [
        "type": "bot.groupsChanged",
        "state": [
          "groups": [["id": "g1", "name": "Ops", "order": 0, "pinnedAt": 10]],
          "members": ["b1": "g1"],
          "pins": [
            "b1": ["pinnedAt": 100, "pinScope": "sidebar"],
            "b2": ["pinnedAt": 200],
            "b3": ["pinnedAt": 300, "pinScope": "unknown"],
            "b4": ["pinnedAt": "not-a-number"],
          ],
        ],
      ]
    )
    guard case .botGroupsChanged(let state) = event else {
      Issue.record("Expected botGroupsChanged event")
      return
    }
    #expect(state.pins["b1"] == BotPin(pinnedAt: 100, pinScope: .sidebar))
    #expect(state.pins["b1"]?.effectiveScope == .sidebar)
    #expect(state.pins["b2"] == BotPin(pinnedAt: 200, pinScope: nil))
    #expect(state.pins["b2"]?.effectiveScope == .global)
    #expect(state.pins["b3"] == BotPin(pinnedAt: 300, pinScope: nil))
    #expect(state.pins["b3"]?.effectiveScope == .global)
    #expect(state.pins["b4"] == nil)
  }
}

@Suite struct GlobalPinWireTests {
  @Test func sendsNewScopesAndMethodsToHostWithSidebarPins() async throws {
    let channel = PinRecordingChannel([
      "tasks.update": makeTaskViewJSON(id: "t1", pinnedAt: 10, pinScope: "sidebar")
    ])
    let client = HostClient(channel: channel)

    try await client.pin("s1", pinned: true, scope: .sidebar, sidebarPins: true)
    try await client.pin("s1", pinned: true, scope: .project, sidebarPins: true)
    try await client.pin("s1", pinned: false, scope: .sidebar, sidebarPins: true)
    _ = try await client.updateTask("t1", pinned: true, pinScope: .sidebar, sidebarPins: true)
    _ = try await client.updateTask("t1", pinned: false, pinScope: .sidebar, sidebarPins: true)
    try await client.pinProject("/p", pinned: true, scope: .sidebar, sidebarPins: true)
    try await client.pinProject(nil, pinned: true, scope: .global, sidebarPins: true)
    try await client.pinProject(nil, pinned: false, scope: .sidebar, sidebarPins: true)
    try await client.pinBot("b1", pinned: true, scope: .sidebar, sidebarPins: true)
    try await client.pinBot("b1", pinned: true, scope: .global, sidebarPins: true)
    try await client.pinBot("b1", pinned: false, scope: .sidebar, sidebarPins: true)

    #expect(
      channel.requests.map(\.method) == [
        "sessions.pin", "sessions.pin", "sessions.pin",
        "tasks.update", "tasks.update",
        "projects.pin", "projects.pin", "projects.pin",
        "bots.pin", "bots.pin", "bots.pin",
      ])
    #expect(channel.requests[0].params == ["sessionId": "s1", "pinned": true, "scope": "sidebar"])
    #expect(channel.requests[1].params == ["sessionId": "s1", "pinned": true, "scope": "project"])
    #expect(channel.requests[2].params == ["sessionId": "s1", "pinned": false])
    #expect(channel.requests[3].params == ["taskId": "t1", "pinned": true, "pinScope": "sidebar"])
    #expect(channel.requests[4].params == ["taskId": "t1", "pinned": false])
    #expect(channel.requests[5].params == ["path": "/p", "pinned": true, "scope": "sidebar"])
    #expect(channel.requests[6].params == ["path": .null, "pinned": true, "scope": "global"])
    #expect(channel.requests[7].params == ["path": .null, "pinned": false])
    #expect(channel.requests[8].params == ["botId": "b1", "pinned": true, "scope": "sidebar"])
    #expect(channel.requests[9].params == ["botId": "b1", "pinned": true, "scope": "global"])
    #expect(channel.requests[10].params == ["botId": "b1", "pinned": false])
  }

  @Test func neverSendsNewScopesOrMethodsToHostWithoutSidebarPins() async throws {
    let channel = PinRecordingChannel([
      "tasks.update": makeTaskViewJSON(id: "t1", pinnedAt: 10)
    ])
    let client = HostClient(channel: channel)

    // Refused before touching the wire
    await #expect(throws: HostRequestError.self) {
      try await client.pin("s1", pinned: true, scope: .sidebar, sidebarPins: false)
    }
    await #expect(throws: HostRequestError.self) {
      _ = try await client.updateTask("t1", pinned: true, pinScope: .sidebar, sidebarPins: false)
    }
    await #expect(throws: HostRequestError.self) {
      _ = try await client.updateTask("t1", pinned: true, pinScope: .project, sidebarPins: false)
    }
    await #expect(throws: HostRequestError.self) {
      try await client.pinProject("/p", pinned: true, scope: .sidebar, sidebarPins: false)
    }
    await #expect(throws: HostRequestError.self) {
      try await client.pinBot("b1", pinned: true, scope: .global, sidebarPins: false)
    }
    await #expect(throws: HostRequestError.self) {
      try await client.pinBot("b1", pinned: false, sidebarPins: false)
    }
    #expect(channel.requests.isEmpty)

    // Allowed legacy calls omit new fields
    try await client.pin("s1", pinned: true, scope: .project, sidebarPins: false)
    try await client.pin("s1", pinned: true, scope: .global, sidebarPins: false)
    _ = try await client.updateTask("t1", pinned: true, pinScope: .global, sidebarPins: false)
    try await client.pinProject("/p", pinned: true, scope: .global, sidebarPins: false)
    try await client.pinProject(nil, pinned: true, scope: .global, sidebarPins: false)

    #expect(channel.requests[0].params == ["sessionId": "s1", "pinned": true, "scope": "project"])
    #expect(channel.requests[1].params == ["sessionId": "s1", "pinned": true, "scope": "global"])
    #expect(channel.requests[2].params == ["taskId": "t1", "pinned": true])
    #expect(channel.requests[3].params == ["path": "/p", "pinned": true])
    #expect(channel.requests[4].params == ["path": .null, "pinned": true])
  }
}

@Suite struct GlobalPinMenuModelTests {
  @Test func sessionMenuFollowsOrderTicksAndNoRewriteRule() {
    // By computer, several computers, sidebarPins true: 3 places in fixed order
    let byComputer = PinMenuModel.build(
      PinMenuInput(
        kind: .session(scratch: false), current: .global, showsComputerLevel: true, supportsSidebarPins: true,
        computerName: "MacBook Pro"))
    guard case .submenu(let choices, let canUnpin) = byComputer.style else {
      Issue.record("Expected submenu")
      return
    }
    #expect(choices.map(\.scope) == [.project, .global, .sidebar])
    #expect(choices.map(\.selected) == [false, true, false])
    #expect(choices.map(\.actionScope) == [.project, nil, .sidebar])
    #expect(canUnpin)

    // Flat list / single computer: no computer row; computer-pinned item ticks Pin globally with nil actionScope
    let flatLegacy = PinMenuModel.build(
      PinMenuInput(
        kind: .session(scratch: false), current: .global, showsComputerLevel: false, supportsSidebarPins: true,
        computerName: "MacBook Pro"))
    guard case .submenu(let flatChoices, let flatUnpin) = flatLegacy.style else {
      Issue.record("Expected submenu")
      return
    }
    #expect(flatChoices.map(\.scope) == [.project, .sidebar])
    #expect(flatChoices.map(\.selected) == [false, true])
    #expect(flatChoices.map(\.actionScope) == [.project, nil])
    #expect(flatUnpin)

    // Scratch session with sidebarPins offers Pin in project; without sidebarPins omits it
    let scratchNew = PinMenuModel.build(
      PinMenuInput(
        kind: .session(scratch: true), current: nil, showsComputerLevel: true, supportsSidebarPins: true,
        computerName: "MacBook Pro"))
    #expect(scratchNew.choices.map(\.scope) == [.project, .global, .sidebar])

    let scratchOld = PinMenuModel.build(
      PinMenuInput(
        kind: .session(scratch: true), current: nil, showsComputerLevel: true, supportsSidebarPins: false,
        computerName: "Workstation"))
    #expect(scratchOld.choices.map(\.scope) == [.global, .sidebar])
    #expect(scratchOld.choices[0].enabled)
    #expect(!scratchOld.choices[1].enabled)
    #expect(scratchOld.choices[1].updateComputerName == "Workstation")
  }

  @Test func projectAndBotCollapseToPlainItemWhenOnePlaceRemainsAndGuardLegacyHosts() {
    // Flat project with sidebarPins: plain Pin / Unpin
    let flatProject = PinMenuModel.build(
      PinMenuInput(
        kind: .project, current: nil, showsComputerLevel: false, supportsSidebarPins: true, computerName: "Mac"))
    #expect(flatProject.style == .plain(.pin(.sidebar)))

    let flatPinnedProject = PinMenuModel.build(
      PinMenuInput(
        kind: .project, current: .global, showsComputerLevel: false, supportsSidebarPins: true, computerName: "Mac"))
    #expect(flatPinnedProject.style == .plain(.unpin))

    // By-computer Bot with sidebarPins: 2-place submenu
    let computerBot = PinMenuModel.build(
      PinMenuInput(
        kind: .bot, current: .sidebar, showsComputerLevel: true, supportsSidebarPins: true, computerName: "Mac"))
    guard case .submenu(let botChoices, let botUnpin) = computerBot.style else {
      Issue.record("Expected Bot submenu")
      return
    }
    #expect(botChoices.map(\.scope) == [.global, .sidebar])
    #expect(botChoices.map(\.selected) == [false, true])
    #expect(botUnpin)

    // Flat Bot with sidebarPins: plain Pin / Unpin
    let flatBot = PinMenuModel.build(
      PinMenuInput(
        kind: .bot, current: nil, showsComputerLevel: false, supportsSidebarPins: true, computerName: "Mac"))
    #expect(flatBot.style == .plain(.pin(.sidebar)))

    // Bot on legacy host without sidebarPins: disabled plain item naming host
    let legacyBot = PinMenuModel.build(
      PinMenuInput(
        kind: .bot, current: nil, showsComputerLevel: true, supportsSidebarPins: false, computerName: "Workstation"))
    #expect(legacyBot.style == .plain(.disabled(updateComputerName: "Workstation")))
    #expect(!legacyBot.canUnpin)

    // Project on legacy host keeps computer pin enabled and disables global pin with host name
    let legacyProject = PinMenuModel.build(
      PinMenuInput(
        kind: .project, current: nil, showsComputerLevel: false, supportsSidebarPins: false,
        computerName: "Workstation"))
    guard case .submenu(let projChoices, _) = legacyProject.style else {
      Issue.record("Expected submenu on legacy project")
      return
    }
    #expect(projChoices.map(\.scope) == [.global, .sidebar])
    #expect(projChoices[0].enabled)
    #expect(!projChoices[1].enabled)
    #expect(projChoices[1].updateComputerName == "Workstation")
  }
}

@Suite struct GlobalPinPlacementAndCacheTests {
  @Test func placesItemsByComputerAndFlatWithStableOrderAndZeroDuplication() {
    let bots = [
      HomePinPlacement.BotEntry(
        id: "h1/b-late", hostId: "h1", pin: BotPin(pinnedAt: 20, pinScope: .sidebar), item: "b-late"),
      HomePinPlacement.BotEntry(
        id: "h2/b-early", hostId: "h2", pin: BotPin(pinnedAt: 10, pinScope: .sidebar), item: "b-early"),
      HomePinPlacement.BotEntry(id: "h1/b-host", hostId: "h1", pin: BotPin(pinnedAt: 5, pinScope: nil), item: "b-host"),
      HomePinPlacement.BotEntry(id: "h1/b-free", hostId: "h1", pin: nil, item: "b-free"),
    ]
    let byCompBots = HomePinPlacement.partitionBots(bots, byComputer: true)
    #expect(byCompBots.topPinned == ["b-early", "b-late"])
    #expect(byCompBots.computerPinnedByHost["h1"] == ["b-host"])
    #expect(byCompBots.unpinned == ["b-free"])

    let flatBots = HomePinPlacement.partitionBots(bots, byComputer: false)
    // Global pins first, then computer pins after them (even if computer pin has earlier timestamp)
    #expect(flatBots.topPinned == ["b-early", "b-late", "b-host"])
    #expect(flatBots.computerPinnedByHost.isEmpty)
    #expect(flatBots.unpinned == ["b-free"])

    let nodes = [
      HomePinPlacement.NodeEntry(id: "h1/s-proj", hostId: "h1", pinnedAt: 1, pinScope: .project, item: "s-proj"),
      HomePinPlacement.NodeEntry(id: "h1/s-host", hostId: "h1", pinnedAt: 2, pinScope: nil, item: "s-host"),
      HomePinPlacement.NodeEntry(id: "h2/s-glob-b", hostId: "h2", pinnedAt: 20, pinScope: .sidebar, item: "s-glob-b"),
      HomePinPlacement.NodeEntry(id: "h1/s-glob-a", hostId: "h1", pinnedAt: 10, pinScope: .sidebar, item: "s-glob-a"),
      HomePinPlacement.NodeEntry(id: "h1/s-plain", hostId: "h1", pinnedAt: nil, pinScope: nil, item: "s-plain"),
    ]
    let byCompNodes = HomePinPlacement.partitionNodes(nodes, byComputer: true)
    #expect(byCompNodes.topPinned == ["s-glob-a", "s-glob-b"])
    #expect(byCompNodes.computerPinnedByHost["h1"] == ["s-host"])
    #expect(byCompNodes.inProject == ["s-proj", "s-plain"])

    let flatNodes = HomePinPlacement.partitionNodes(nodes, byComputer: false)
    #expect(flatNodes.topPinned == ["s-glob-a", "s-glob-b", "s-host"])
    #expect(flatNodes.computerPinnedByHost.isEmpty)
    #expect(flatNodes.inProject == ["s-proj", "s-plain"])
  }

  @Test func optimisticPinRollbackAndArchiveClearPinInHostCache() throws {
    var cache = HostCache()
    let summary: SessionSummary = try JSONValue.object(
      makeSessionJSON(id: "s1", pinnedAt: 100, pinScope: "project")
    ).decode()
    cache.load(sessions: [summary], projects: [], agents: [], agentOptions: [])

    // Optimistic move to global and rollback on refusal
    let previousRaw = cache.setSessionPin("s1", pinnedAt: 500, pinScope: .sidebar)
    let previous = try #require(previousRaw)
    #expect(cache.summaries["s1"]?.pinScope == .sidebar)
    #expect(cache.summaries["s1"]?.pinnedAt == 500)
    cache.restoreSessionPin("s1", previous: previous, ifTimestamp: 500)
    #expect(cache.summaries["s1"]?.pinScope == .project)
    #expect(cache.summaries["s1"]?.pinnedAt == 100)

    // Archiving clears pinnedAt and pinScope; failure restores both
    cache.archiveNow("s1", subSessions: true, at: 900)
    #expect(cache.summaries["s1"]?.archivedAt == 900)
    #expect(cache.summaries["s1"]?.pinnedAt == nil)
    #expect(cache.summaries["s1"]?.pinScope == nil)
    cache.archiveSettled("s1", at: 900, archived: false)
    #expect(cache.summaries["s1"]?.archivedAt == nil)
    #expect(cache.summaries["s1"]?.pinnedAt == 100)
    #expect(cache.summaries["s1"]?.pinScope == .project)

    // Bot pins survive DeviceCache round-trip
    cache.load(botPins: ["b1": BotPin(pinnedAt: 77, pinScope: .sidebar)])
    let encoded = try JSONEncoder().encode(cache.cached())
    let decoded = try JSONDecoder().decode(CachedLists.self, from: encoded)
    var restored = HostCache()
    restored.load(decoded)
    #expect(restored.botPins["b1"] == BotPin(pinnedAt: 77, pinScope: .sidebar))

    // Optimistic pinned project reorder and refusal rollback preserve noProject pinScope and sidebarPins
    cache.load(
      noProject: NoProject(
        pinnedAt: 100, pinScope: .sidebar, sidebarPins: true, pinnedProjectOrder: ["/a", "/b"]
      )
    )
    let reorderedPinned = cache.setPinnedProjectOrder(["/b", "/a"])
    #expect(reorderedPinned)
    #expect(cache.noProject?.pinnedProjectOrder == ["/b", "/a"])
    #expect(cache.noProject?.pinScope == .sidebar)
    #expect(cache.noProject?.supportsSidebarPins == true)
    // Concurrent pin update on No project survives rollback of a failed pinned-order RPC
    _ = cache.setProjectPin(nil, pinnedAt: nil, pinScope: nil)
    cache.restorePinnedProjectOrder(["/a", "/b"], ifOrder: ["/b", "/a"])
    #expect(cache.noProject?.pinnedProjectOrder == ["/a", "/b"])
    #expect(cache.noProject?.pinnedAt == nil)
    #expect(cache.noProject?.supportsSidebarPins == true)
  }

  @Test func customDragRanksOrderWithinEachPinPlaceWithoutCrossingBoundaries() {
    let projects: [HomePinPlacement.ProjectEntry<String>] = [
      .init(id: "g1", hostId: "h1", pinnedAt: 10, pinScope: .sidebar, topPinRank: 1, item: "g1"),
      .init(id: "g2", hostId: "h2", pinnedAt: 20, pinScope: .sidebar, topPinRank: 0, item: "g2"),
      .init(id: "g3", hostId: "h1", pinnedAt: 30, pinScope: .sidebar, topPinRank: nil, item: "g3"),
      .init(id: "c1", hostId: "h1", pinnedAt: 5, pinScope: nil, topPinRank: 1, computerPinRank: 1, item: "c1"),
      .init(id: "c2", hostId: "h1", pinnedAt: 15, pinScope: nil, topPinRank: 0, computerPinRank: 0, item: "c2"),
      .init(id: "plain", hostId: "h1", pinnedAt: nil, pinScope: nil, item: "plain"),
    ]
    let byComputer = HomePinPlacement.partitionProjects(projects, byComputer: true)
    #expect(byComputer.topGlobal == ["g2", "g1", "g3"])
    #expect(byComputer.topComputer.isEmpty)
    #expect(byComputer.computerPinnedByHost["h1"] == ["c2", "c1"])
    #expect(byComputer.unpinned == ["plain"])

    let flat = HomePinPlacement.partitionProjects(projects, byComputer: false)
    #expect(flat.topGlobal == ["g2", "g1", "g3"])
    #expect(flat.topComputer == ["c2", "c1"])
    #expect(flat.topPinned == ["g2", "g1", "g3", "c2", "c1"])

    let bots: [HomePinPlacement.BotEntry<String>] = [
      .init(id: "bg1", hostId: "h1", pin: BotPin(pinnedAt: 10, pinScope: .sidebar), orderRank: 1, item: "bg1"),
      .init(id: "bg2", hostId: "h2", pin: BotPin(pinnedAt: 20, pinScope: .sidebar), orderRank: 0, item: "bg2"),
      .init(id: "bc1", hostId: "h1", pin: BotPin(pinnedAt: 5), orderRank: 1, item: "bc1"),
      .init(id: "bc2", hostId: "h1", pin: BotPin(pinnedAt: 15), orderRank: 0, item: "bc2"),
    ]
    let flatBots = HomePinPlacement.partitionBots(bots, byComputer: false)
    #expect(flatBots.topGlobal == ["bg2", "bg1"])
    #expect(flatBots.topComputer == ["bc2", "bc1"])
    #expect(flatBots.topPinned == ["bg2", "bg1", "bc2", "bc1"])
    let compBots = HomePinPlacement.partitionBots(bots, byComputer: true)
    #expect(compBots.topGlobal == ["bg2", "bg1"])
    #expect(compBots.computerPinnedByHost["h1"] == ["bc2", "bc1"])
  }

  private func makeTaskFromSession(
    taskId: String,
    sessionId: String,
    taskPin: PinScope?,
    sessionPin: PinScope?
  ) throws -> HostCache {
    var sessionObj = makeSessionJSON(
      id: sessionId,
      pinnedAt: sessionPin != nil ? 100 : nil,
      pinScope: sessionPin.map { .string($0.rawValue) }
    )
    sessionObj["projectPath"] = "/Users/me/app"
    var taskObj = makeTaskJSON(
      id: taskId,
      pinnedAt: taskPin != nil ? 200 : nil,
      pinScope: taskPin.map { .string($0.rawValue) }
    )
    taskObj["from"] = ["sessionId": .string(sessionId)]
    let summary = try JSONValue.object(sessionObj).decode(as: SessionSummary.self)
    let task = try JSONValue.object(taskObj).decode(as: TaskSummary.self)
    var cache = HostCache()
    cache.load(sessions: [summary], projects: [], agents: [], agentOptions: [])
    cache.load(tasks: [task])
    return cache
  }

  private func applyTransition(
    _ cache: inout HostCache,
    taskId: String,
    taskChange: TaskPinTransition.Change,
    sessionId: String,
    sessionChange: TaskPinTransition.Change,
    at timestamp: Double
  ) {
    switch taskChange {
    case .unchanged: break
    case .set(let scope): _ = cache.setTaskPin(taskId, pinnedAt: timestamp, pinScope: scope)
    case .unpin: _ = cache.setTaskPin(taskId, pinnedAt: nil, pinScope: nil)
    }
    switch sessionChange {
    case .unchanged: break
    case .set(let scope): _ = cache.setSessionPin(sessionId, pinnedAt: timestamp, pinScope: scope)
    case .unpin: _ = cache.setSessionPin(sessionId, pinnedAt: nil, pinScope: nil)
    }
  }

  @Test func taskRowPinnedOnlyThroughStartingSessionShowsItsPlaceAndUnpins() throws {
    var cache = try makeTaskFromSession(taskId: "t1", sessionId: "s1", taskPin: nil, sessionPin: .sidebar)
    let nodeBefore = try #require(
      HomeTreeBuilder.build(summaries: cache.summaries, tasks: cache.tasks, projects: []).nodes.first {
        $0.task?.id == "t1"
      }
    )
    let current = TaskPinTransition.effectiveScope(
      taskScope: nodeBefore.task?.effectivePinScope,
      originSessionScope: nodeBefore.startedHereSession?.effectivePinScope
    )
    #expect(nodeBefore.effectivePinScope == .sidebar)
    #expect(current == .sidebar)

    let menu = PinMenuModel.build(
      PinMenuInput(
        kind: .task(scratch: false),
        current: current,
        showsComputerLevel: true,
        supportsSidebarPins: true,
        computerName: "Mac"
      )
    )
    #expect(menu.canUnpin)
    #expect(menu.choices.first(where: { $0.scope == .sidebar })?.selected == true)
    #expect(menu.choices.first(where: { $0.scope == .project })?.selected == false)

    // Unpin clears only the starting session pin (no redundant task RPC) and removes the row from Pinned.
    let unpin = TaskPinTransition.plan(taskScope: nil, originSessionScope: .sidebar, target: nil)
    #expect(unpin.taskChange == .unchanged)
    #expect(unpin.originSessionChange == .unpin)
    #expect(unpin.undoTaskChange == .unchanged)
    #expect(unpin.undoOriginSessionChange == .set(.sidebar))

    applyTransition(
      &cache, taskId: "t1", taskChange: unpin.taskChange,
      sessionId: "s1", sessionChange: unpin.originSessionChange, at: 300
    )
    let nodeAfterUnpin = try #require(
      HomeTreeBuilder.build(summaries: cache.summaries, tasks: cache.tasks, projects: []).nodes.first {
        $0.task?.id == "t1"
      }
    )
    #expect(nodeAfterUnpin.effectivePinScope == nil)

    // Undo restores the starting session pin so the task row returns to global Pinned.
    applyTransition(
      &cache, taskId: "t1", taskChange: unpin.undoTaskChange,
      sessionId: "s1", sessionChange: unpin.undoOriginSessionChange, at: 400
    )
    let nodeAfterUndo = try #require(
      HomeTreeBuilder.build(summaries: cache.summaries, tasks: cache.tasks, projects: []).nodes.first {
        $0.task?.id == "t1"
      }
    )
    #expect(nodeAfterUndo.effectivePinScope == .sidebar)
    #expect(cache.tasks["t1"]?.effectivePinScope == nil)

    // Moving to .project pins the task itself so it overrides the inherited session pin.
    let move = TaskPinTransition.plan(taskScope: nil, originSessionScope: .sidebar, target: .project)
    #expect(move.taskChange == .set(.project))
    #expect(move.originSessionChange == .unchanged)
    #expect(move.undoTaskChange == .unpin)
    applyTransition(
      &cache, taskId: "t1", taskChange: move.taskChange,
      sessionId: "s1", sessionChange: move.originSessionChange, at: 500
    )
    let nodeAfterMove = try #require(
      HomeTreeBuilder.build(summaries: cache.summaries, tasks: cache.tasks, projects: []).nodes.first {
        $0.task?.id == "t1"
      }
    )
    #expect(nodeAfterMove.effectivePinScope == .project)
  }

  @Test func taskRowWithBothTaskAndStartingSessionPinnedUnpinsBothAndUndoesBoth() throws {
    var cache = try makeTaskFromSession(taskId: "t1", sessionId: "s1", taskPin: .project, sessionPin: .sidebar)
    let nodeBefore = try #require(
      HomeTreeBuilder.build(summaries: cache.summaries, tasks: cache.tasks, projects: []).nodes.first {
        $0.task?.id == "t1"
      }
    )
    let current = TaskPinTransition.effectiveScope(
      taskScope: nodeBefore.task?.effectivePinScope,
      originSessionScope: nodeBefore.startedHereSession?.effectivePinScope
    )
    #expect(nodeBefore.effectivePinScope == .project)
    #expect(current == .project)

    let menu = PinMenuModel.build(
      PinMenuInput(
        kind: .task(scratch: false),
        current: current,
        showsComputerLevel: true,
        supportsSidebarPins: true,
        computerName: "Mac"
      )
    )
    #expect(menu.canUnpin)
    #expect(menu.choices.first(where: { $0.scope == .project })?.selected == true)
    #expect(menu.choices.first(where: { $0.scope == .sidebar })?.selected == false)

    // Unpin clears both task and starting session so the task row does not fall back to Pinned.
    let unpin = TaskPinTransition.plan(taskScope: .project, originSessionScope: .sidebar, target: nil)
    #expect(unpin.taskChange == .unpin)
    #expect(unpin.originSessionChange == .unpin)
    #expect(unpin.undoTaskChange == .set(.project))
    #expect(unpin.undoOriginSessionChange == .set(.sidebar))

    applyTransition(
      &cache, taskId: "t1", taskChange: unpin.taskChange,
      sessionId: "s1", sessionChange: unpin.originSessionChange, at: 300
    )
    let nodeAfterUnpin = try #require(
      HomeTreeBuilder.build(summaries: cache.summaries, tasks: cache.tasks, projects: []).nodes.first {
        $0.task?.id == "t1"
      }
    )
    #expect(nodeAfterUnpin.effectivePinScope == nil)
    #expect(cache.tasks["t1"]?.effectivePinScope == nil)
    #expect(cache.summaries["s1"]?.effectivePinScope == nil)

    // Undo restores both task and starting session pins.
    applyTransition(
      &cache, taskId: "t1", taskChange: unpin.undoTaskChange,
      sessionId: "s1", sessionChange: unpin.undoOriginSessionChange, at: 400
    )
    let nodeAfterUndo = try #require(
      HomeTreeBuilder.build(summaries: cache.summaries, tasks: cache.tasks, projects: []).nodes.first {
        $0.task?.id == "t1"
      }
    )
    #expect(nodeAfterUndo.effectivePinScope == .project)
    #expect(cache.tasks["t1"]?.effectivePinScope == .project)
    #expect(cache.summaries["s1"]?.effectivePinScope == .sidebar)
  }

  @Test func taskRowPinnedOnlyOnTaskUnpinsOnlyTask() throws {
    var cache = try makeTaskFromSession(taskId: "t1", sessionId: "s1", taskPin: .global, sessionPin: nil)
    let nodeBefore = try #require(
      HomeTreeBuilder.build(summaries: cache.summaries, tasks: cache.tasks, projects: []).nodes.first {
        $0.task?.id == "t1"
      }
    )
    let current = TaskPinTransition.effectiveScope(
      taskScope: nodeBefore.task?.effectivePinScope,
      originSessionScope: nodeBefore.startedHereSession?.effectivePinScope
    )
    #expect(nodeBefore.effectivePinScope == .global)
    #expect(current == .global)

    let menu = PinMenuModel.build(
      PinMenuInput(
        kind: .task(scratch: false),
        current: current,
        showsComputerLevel: true,
        supportsSidebarPins: true,
        computerName: "Mac"
      )
    )
    #expect(menu.canUnpin)
    #expect(menu.choices.first(where: { $0.scope == .global })?.selected == true)

    let unpin = TaskPinTransition.plan(taskScope: .global, originSessionScope: nil, target: nil)
    #expect(unpin.taskChange == .unpin)
    #expect(unpin.originSessionChange == .unchanged)
    #expect(unpin.undoTaskChange == .set(.global))
    #expect(unpin.undoOriginSessionChange == .unchanged)

    applyTransition(
      &cache, taskId: "t1", taskChange: unpin.taskChange,
      sessionId: "s1", sessionChange: unpin.originSessionChange, at: 300
    )
    let nodeAfterUnpin = try #require(
      HomeTreeBuilder.build(summaries: cache.summaries, tasks: cache.tasks, projects: []).nodes.first {
        $0.task?.id == "t1"
      }
    )
    #expect(nodeAfterUnpin.effectivePinScope == nil)
    #expect(cache.summaries["s1"]?.effectivePinScope == nil)

    applyTransition(
      &cache, taskId: "t1", taskChange: unpin.undoTaskChange,
      sessionId: "s1", sessionChange: unpin.undoOriginSessionChange, at: 400
    )
    let nodeAfterUndo = try #require(
      HomeTreeBuilder.build(summaries: cache.summaries, tasks: cache.tasks, projects: []).nodes.first {
        $0.task?.id == "t1"
      }
    )
    #expect(nodeAfterUndo.effectivePinScope == .global)
    #expect(cache.summaries["s1"]?.effectivePinScope == nil)
  }
}
