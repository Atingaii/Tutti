import Foundation
import Testing

@testable import KettuKit

@Suite struct SwarmDerivationTests {
  private static var utcCalendar: Calendar {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(secondsFromGMT: 0)!
    return cal
  }

  private func at(_ hour: Int, _ minute: Int, _ second: Int = 0) -> Double {
    var comps = DateComponents()
    comps.calendar = Self.utcCalendar
    comps.timeZone = TimeZone(secondsFromGMT: 0)
    comps.year = 2026
    comps.month = 12
    comps.day = 13
    comps.hour = hour
    comps.minute = minute
    comps.second = second
    return Self.utcCalendar.date(from: comps)!.timeIntervalSince1970 * 1000
  }

  private func iso(_ hour: Int, _ minute: Int, _ second: Int = 0) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.string(from: Date(timeIntervalSince1970: at(hour, minute, second) / 1000))
  }

  private func makeMember(
    name: String,
    role: SwarmMemberRole? = nil,
    state: SwarmMemberState = .waiting,
    model: String? = "gemini-4-neon",
    summary: String? = nil,
    sessionId: String? = nil
  ) -> SwarmMember {
    SwarmMember(
      name: name,
      conversationId: "conv-\(name)",
      sessionId: sessionId,
      role: role ?? inferSwarmMemberRole(name),
      state: state,
      model: model,
      workspaceMode: .inherit,
      channels: [defaultSwarmChannel],
      lastReadSeq: 0,
      lastPostSeq: 0,
      summary: summary)
  }

  private func makePost(
    seq: Int,
    agent: String,
    text: String,
    time: String = "2026-12-08 12:00:00",
    kind: SwarmPostKind? = nil,
    channel: String = defaultSwarmChannel
  ) -> SwarmPost {
    SwarmPost(
      seq: seq,
      agent: agent,
      text: text,
      time: time,
      kind: kind ?? inferSwarmPostKind(text),
      channel: channel,
      mentions: parseSwarmMentions(text),
      refs: parseSwarmRefs(text))
  }

  private func makeSnapshot(
    members: [SwarmMember],
    posts: [SwarmPost],
    createdAt: String? = nil
  ) -> SwarmSnapshot {
    SwarmSnapshot(
      swarmId: "swarm-1",
      title: "Refactor ACP stream parser",
      status: members.contains { $0.state == .working } ? .active : .idle,
      createdAt: createdAt ?? iso(11, 41),
      source: .disk,
      members: members,
      posts: posts,
      channels: [defaultSwarmChannel],
      overview: SwarmOverview())
  }

  // MARK: - Role, workspace, mentions, refs & post kind

  @Test func infersMemberRolesAndWorkspaceModes() {
    #expect(inferSwarmMemberRole("coordinator") == .coordinator)
    #expect(inferSwarmMemberRole("coordinator-1") == .coordinator)
    #expect(inferSwarmMemberRole("verifier") == .verifier)
    #expect(inferSwarmMemberRole("ui-verifier") == .verifier)
    #expect(inferSwarmMemberRole("api_verifier-2") == .verifier)
    #expect(inferSwarmMemberRole("monitor") == .monitor)
    #expect(inferSwarmMemberRole("monitor-1") == .monitor)
    #expect(inferSwarmMemberRole("monitor-health") == .monitor)
    #expect(inferSwarmMemberRole("swarm-monitor") == .monitor)
    #expect(inferSwarmMemberRole("auditor") == .worker)
    #expect(inferSwarmMemberRole("worker-1") == .worker)
    #expect(inferSwarmMemberRole("custom", explicitRole: "verifier") == .verifier)
    #expect(inferSwarmMemberRole("custom", explicitRole: "monitor") == .monitor)

    #expect(normalizeSwarmWorkspaceMode("share") == .share)
    #expect(normalizeSwarmWorkspaceMode("BRANCH") == .branch)
    #expect(normalizeSwarmWorkspaceMode("inherit") == .inherit)
    #expect(normalizeSwarmWorkspaceMode("unknown") == .inherit)
    #expect(normalizeSwarmWorkspaceMode(nil) == .inherit)
  }

  @Test func parsesMentionsIgnoringEmailsScopedPackagesAndCode() {
    let basic = "@coordinator @all notify @#frontend and @worker-1 (confirm @Worker-1)"
    #expect(parseSwarmMentions(basic) == ["coordinator", "all", "#frontend", "worker-1"])

    let mixed = [
      "Contact dev@example.com or install @types/node, ignore `@fake-inline`.",
      "```ts",
      "// @code-worker @all @#secret",
      "const mail = \"bot@kettu.sh\"",
      "```",
      "~~~md",
      "@tilde-worker",
      "~~~",
      "Real mentions: (@echo), followed by @verifier-1.",
    ].joined(separator: "\n")
    #expect(parseSwarmMentions(mixed) == ["echo", "verifier-1"])
  }

  @Test func parsesPostRefsIgnoringHexColorsCodeAnchorsAndChannels() {
    let text = [
      "See #12, #3 and duplicate #12; ignore #0, #123abc, #fff, &#39;, https://a.b/#99 and @#42.",
      "Inline `#77` and fenced:",
      "```",
      "see #88",
      "```",
      "Finally #105!",
    ].joined(separator: "\n")
    #expect(parseSwarmRefs(text) == [12, 3, 105])
  }

  @Test func infersPostKindRespectingExplicitBriefAndIgnoringCode() {
    #expect(inferSwarmPostKind("@echo Do work", explicitKind: "brief") == .brief)
    #expect(inferSwarmPostKind("@coordinator [done] verification complete") == .done)
    #expect(inferSwarmPostKind("@coordinator [DONE] all green") == .done)
    #expect(inferSwarmPostKind("@coordinator [stall] missing test credentials") == .stall)
    #expect(inferSwarmPostKind("@coordinator [stalled] stuck building") == .stall)
    #expect(inferSwarmPostKind("Regular discussion with no tag") == .normal)
    #expect(inferSwarmPostKind("Example: `[done]`\n```\n[stall]\n```") == .normal)
  }

  // MARK: - Colors & Title Stripping

  @Test func assignsMemberColorsInJoinOrderWithBlueCoordinator() {
    let colors = assignSwarmMemberColors([
      makeMember(name: "coordinator", role: .coordinator),
      makeMember(name: "parser"),
      makeMember(name: "api"),
      makeMember(name: "verifier"),
      makeMember(name: "monitor"),
      makeMember(name: "extra"),
    ])
    #expect(
      colors == [
        "coordinator": .blue,
        "parser": .purple,
        "api": .green,
        "verifier": .cyan,
        "monitor": .pink,
        "extra": .purple,
      ])
    #expect(swarmMemberInitial("@parser") == "P")
    #expect(swarmMemberInitial("coordinator") == "C")
  }

  @Test func stripsMarkdownAndStatusTagsForBlockTitles() {
    #expect(
      stripSwarmPostTitle("[done] **Chunk parsing** now lives in `parseChunk()`")
        == "Chunk parsing now lives in parseChunk()")
    #expect(stripSwarmPostTitle("## [done]: [Fix mapper](https://example.com)\nsecond line") == "Fix mapper")
    #expect(stripSwarmPostTitle("[done]\n- Actual title on second line") == "Actual title on second line")
    #expect(
      stripSwarmPostTitle("[stall] Blocked: merge conflict in `connection.ts`")
        == "Blocked: merge conflict in connection.ts")
  }

  // MARK: - Lanes Derivation

  @Test func derivesDoneBlocksHandoffCurvesAndIdleCoordinator() {
    let members = [
      makeMember(name: "coordinator", state: .waiting, model: "Gemini 4 Neon"),
      makeMember(name: "parser", state: .working, model: "Gemini 4 Neon", summary: "Tidying chunk types"),
      makeMember(name: "api", state: .waiting, model: "Gemini 4 Carbon"),
      makeMember(name: "verifier", state: .waiting, model: "Claude Opus 5.5"),
    ]
    let posts = [
      makePost(
        seq: 1, agent: "coordinator",
        text: "@parser Split stream chunk parsing out of mapToolCall.",
        time: iso(11, 42), kind: .brief),
      makePost(
        seq: 2, agent: "coordinator",
        text: "@api Own session/fork in connection.ts.",
        time: iso(11, 43), kind: .brief),
      makePost(
        seq: 3, agent: "parser",
        text: "[done] **Chunk parsing** now lives in `parseChunk()`\ncommit 8f31c9a\n18 new tests pass @verifier",
        time: iso(11, 48)),
      makePost(
        seq: 4, agent: "verifier",
        text: "Edge case in #3: empty chunk returns early.",
        time: iso(11, 52)),
      makePost(
        seq: 5, agent: "parser",
        text: "@verifier Fixed. Empty chunks now fall through.",
        time: iso(11, 54)),
    ]
    let now = at(12, 4)
    let lanes = deriveSwarmLanes(
      snapshot: makeSnapshot(members: members, posts: posts), pendingApprovals: [], now: now, calendar: Self.utcCalendar
    )

    // Coordinator is waiting for teammates -> idle, no running block.
    #expect(lanes.tasks.filter { $0.agentId == "coordinator" && $0.status == .running }.isEmpty)
    #expect(lanes.workingCount == 1)
    #expect(lanes.needsYouCount == 0)

    // Brief -> Done for parser (#1 -> #3), stripped Markdown & [done], plus tooltip summary lines.
    let parserDone1 = lanes.tasks.first { $0.id == "p-3" }
    #expect(parserDone1?.agentId == "parser")
    #expect(parserDone1?.status == .done)
    #expect(parserDone1?.title == "Chunk parsing now lives in parseChunk()")
    #expect(parserDone1?.start == at(11, 42))
    #expect(parserDone1?.end == at(11, 48))
    #expect(parserDone1?.summary == ["commit 8f31c9a", "18 new tests pass @verifier"])
    #expect(parserDone1?.handoffTo == ["p-4"])

    // Coordinator brief #1 connects to parser's first block #3.
    #expect(lanes.tasks.first { $0.id == "p-1" }?.handoffTo == ["p-3"])

    // Verifier's post #4 starts from parser's @verifier post #3 and hands off via #3 ref to parser #5.
    let verifierReview = lanes.tasks.first { $0.id == "p-4" }
    #expect(verifierReview?.agentId == "verifier")
    #expect(verifierReview?.status == .done)
    #expect(verifierReview?.start == at(11, 48))
    #expect(verifierReview?.end == at(11, 52))
    #expect(verifierReview?.handoffTo == ["p-5"])

    // Parser's post #5 was triggered by verifier's #3 reference at 11:52.
    let parserFix = lanes.tasks.first { $0.id == "p-5" }
    #expect(parserFix?.agentId == "parser")
    #expect(parserFix?.status == .done)
    #expect(parserFix?.start == at(11, 52))
    #expect(parserFix?.end == at(11, 54))

    // Parser's ongoing work extends to now (end nil) with member summary title.
    let parserRun = lanes.tasks.first { $0.id == "run-parser" }
    #expect(parserRun?.agentId == "parser")
    #expect(parserRun?.status == .running)
    #expect(parserRun?.title == "Tidying chunk types")
    #expect(parserRun?.start == at(11, 54))
    #expect(parserRun?.end == nil)
  }

  @Test func handlesAllMentionTriggersAndUnpromptedFallback() {
    let members = [
      makeMember(name: "coordinator", state: .waiting),
      makeMember(name: "monitor", state: .waiting),
      makeMember(name: "worker", state: .waiting),
    ]
    let posts = [
      makePost(seq: 1, agent: "monitor", text: "Watch started.", time: iso(11, 50)),
      makePost(seq: 2, agent: "monitor", text: "Heartbeat ok.", time: iso(11, 50, 30)),
      makePost(seq: 3, agent: "monitor", text: "Still quiet.", time: iso(11, 55, 30)),
      makePost(seq: 4, agent: "coordinator", text: "@all Wrap up now.", time: iso(11, 56)),
      makePost(seq: 5, agent: "worker", text: "[done] Wrapped up.", time: iso(11, 58)),
    ]
    let lanes = deriveSwarmLanes(
      snapshot: makeSnapshot(members: members, posts: posts), pendingApprovals: [], now: at(12, 0),
      calendar: Self.utcCalendar)

    #expect(lanes.tasks.first { $0.id == "p-1" }?.start == at(11, 49))
    #expect(lanes.tasks.first { $0.id == "p-1" }?.end == at(11, 50))
    #expect(lanes.tasks.first { $0.id == "p-2" }?.start == at(11, 50))
    #expect(lanes.tasks.first { $0.id == "p-2" }?.end == at(11, 50, 30))
    #expect(lanes.tasks.first { $0.id == "p-3" }?.start == at(11, 54, 30))
    #expect(lanes.tasks.first { $0.id == "p-3" }?.end == at(11, 55, 30))
    #expect(lanes.tasks.first { $0.id == "p-4" }?.handoffTo == ["p-5"])
    #expect(lanes.tasks.first { $0.id == "p-5" }?.start == at(11, 56))
    #expect(lanes.tasks.first { $0.id == "p-5" }?.end == at(11, 58))
  }

  @Test func derivesRedStalledBlocksClosedAndOpen() {
    let members = [
      makeMember(name: "coordinator", state: .waiting),
      makeMember(name: "api", state: .waiting),
      makeMember(name: "parser", state: .waiting),
    ]
    let posts = [
      makePost(seq: 1, agent: "api", text: "[stall] Blocked: merge conflict in connection.ts", time: iso(11, 45)),
      makePost(seq: 2, agent: "api", text: "Resolved conflict and continued.", time: iso(11, 52)),
      makePost(seq: 3, agent: "parser", text: "[stall] Waiting on fixture schema", time: iso(11, 50)),
    ]
    let lanes = deriveSwarmLanes(
      snapshot: makeSnapshot(members: members, posts: posts), pendingApprovals: [], now: at(12, 0),
      calendar: Self.utcCalendar)

    let closedStall = lanes.tasks.first { $0.id == "stall-1" }
    #expect(closedStall?.agentId == "api")
    #expect(closedStall?.status == .failed)
    #expect(closedStall?.title == "Blocked: merge conflict in connection.ts")
    #expect(closedStall?.start == at(11, 45))
    #expect(closedStall?.end == at(11, 52))

    let openStall = lanes.tasks.first { $0.id == "stall-3" }
    #expect(openStall?.agentId == "parser")
    #expect(openStall?.status == .failed)
    #expect(openStall?.title == "Waiting on fixture schema")
    #expect(openStall?.start == at(11, 50))
    #expect(openStall?.end == nil)

    // Stalled blocks never count as running or needs you.
    #expect(lanes.workingCount == 0)
    #expect(lanes.needsYouCount == 0)
  }

  @Test func derivesNeedsYouOnlyFromPendingApprovalsAndAlignsCountsAndBoard() {
    let members = [
      makeMember(name: "coordinator", state: .waiting),
      makeMember(name: "parser", state: .working, summary: "Tidying chunk types"),
      makeMember(name: "verifier", state: .working, summary: "Running tests"),
      makeMember(name: "api", state: .waiting),
    ]
    let posts = [
      makePost(
        seq: 1, agent: "verifier",
        text: "@you Can I run the integration suite? It opens a local port on 4319.",
        time: iso(11, 57))
    ]
    let approvals = [
      SwarmPendingApproval(
        memberName: "verifier",
        sessionId: "sess-verifier",
        entryId: "entry-42",
        requestId: "req-42",
        title: "Run the integration suite",
        ask: "pnpm vitest --project acp-integration opens a local port on 4319.",
        requestedAt: at(11, 57, 30),
        approveOptionId: "allow_once",
        rejectOptionId: "reject_once")
    ]
    let snapshot = makeSnapshot(members: members, posts: posts)
    let lanes = deriveSwarmLanes(
      snapshot: snapshot, pendingApprovals: approvals, now: at(12, 4), calendar: Self.utcCalendar)

    #expect(lanes.workingCount == 1)
    #expect(lanes.needsYouCount == 1)
    #expect(
      countSwarmActivity(snapshot: snapshot, pendingApprovals: approvals)
        == SwarmActivityCounts(workingCount: 1, needsYouCount: 1))

    let waitingTask = lanes.tasks.first { $0.status == .waiting }
    #expect(waitingTask?.agentId == "verifier")
    #expect(waitingTask?.title == "Run the integration suite")
    #expect(waitingTask?.ask == "pnpm vitest --project acp-integration opens a local port on 4319.")
    #expect(waitingTask?.start == at(11, 57, 30))
    #expect(waitingTask?.end == nil)
    // Verifier must not also emit a running block while awaiting approval.
    #expect(!lanes.tasks.contains { $0.agentId == "verifier" && $0.status == .running })

    // Board question to `you` carries `.question` (Needs you) while pending, and flips to `.ask` once settled.
    let boardPending = deriveSwarmBoardMessages(
      snapshot: snapshot, pendingApprovals: approvals, calendar: Self.utcCalendar)
    #expect(boardPending.first?.from == "verifier")
    #expect(boardPending.first?.to == ["you"])
    #expect(boardPending.first?.kind == .question)
    #expect(boardPending.first?.at == "11:57")

    let boardSettled = deriveSwarmBoardMessages(snapshot: snapshot, pendingApprovals: [], calendar: Self.utcCalendar)
    #expect(boardSettled.first?.from == "verifier")
    #expect(boardSettled.first?.to == ["you"])
    #expect(boardSettled.first?.kind == .ask)
  }

  @Test func computesTimelineSpanForPanelAndMaximizedWindows() {
    #expect(
      computeSwarmTimelineSpan(startedAt: at(11, 41), now: at(12, 4), maximized: false) == SwarmTimeline.panelSpanMs)
    #expect(computeSwarmTimelineSpan(startedAt: at(11, 41), now: at(12, 4), maximized: true) == 23 * 60_000)
    #expect(
      computeSwarmTimelineSpan(startedAt: at(12, 0), now: at(12, 3), maximized: true) == SwarmTimeline.maxMinSpanMs)
    #expect(
      computeSwarmTimelineSpan(startedAt: at(9, 0), now: at(12, 30), maximized: true) == SwarmTimeline.maxMaxSpanMs)
  }

  @Test func countsActivityFromBadgeFallbackWhenSnapshotUnavailable() {
    let badge = SwarmBadgeSummary(title: "Swarm", activeCount: 3, totalCount: 4, postCount: 5, waitingApprovalCount: 1)
    #expect(
      countSwarmActivity(snapshot: nil, pendingApprovals: [], badge: badge)
        == SwarmActivityCounts(workingCount: 2, needsYouCount: 1))
  }

  @Test func derivesSidebarMembersFromSnapshotAndSubagentFallback() throws {
    let parserJSON: JSONValue = [
      "id": "sub-1", "agentId": "agent-1", "projectPath": "/tmp/kettu", "scratch": false,
      "title": "@parser", "status": "running", "attention": "none", "permissionCount": 0,
      "createdAt": 1000, "updatedAt": 2000, "parentId": "coord-1", "origin": "subagent", "missing": false,
    ]
    let verifierJSON: JSONValue = [
      "id": "sub-2", "agentId": "agent-1", "projectPath": "/tmp/kettu", "scratch": false,
      "title": "@verifier", "status": "awaiting_permission", "attention": "permission", "permissionCount": 1,
      "createdAt": 2000, "updatedAt": 3000, "parentId": "coord-1", "origin": "subagent", "missing": false,
    ]
    let parserSummary: SessionSummary = try parserJSON.decode()
    let verifierSummary: SessionSummary = try verifierJSON.decode()

    let fallback = deriveSwarmSidebarMembers(
      hasSwarm: true, snapshot: nil, subagents: [verifierSummary, parserSummary])
    #expect(fallback.map(\.name) == ["parser", "verifier"])
    #expect(fallback.map(\.colorKey) == [.purple, .green])
    #expect(fallback[0].working == true)
    #expect(fallback[0].needsYou == false)
    #expect(fallback[1].working == false)
    #expect(fallback[1].needsYou == true)

    let snapshot = makeSnapshot(
      members: [
        makeMember(name: "coordinator", state: .waiting, sessionId: "coord-1"),
        makeMember(name: "parser", state: .working, sessionId: "sub-1"),
        makeMember(name: "api", state: .waiting),
        makeMember(name: "verifier", state: .working, sessionId: "sub-2"),
      ],
      posts: [])
    let fromSnap = deriveSwarmSidebarMembers(
      hasSwarm: true, snapshot: snapshot, subagents: [parserSummary, verifierSummary])
    #expect(fromSnap.map(\.name) == ["parser", "api", "verifier"])
    #expect(fromSnap.map(\.colorKey) == [.purple, .green, .cyan])
    #expect(fromSnap[0].working == true)
    #expect(fromSnap[1].working == false)
    #expect(fromSnap[2].working == false)
    #expect(fromSnap[2].needsYou == true)
  }

  @Test func decodesSessionSummarySwarmBadge() throws {
    let json: JSONValue = [
      "id": "coord-1", "agentId": "agent-1", "projectPath": "/tmp/kettu", "scratch": false,
      "title": "Refactor ACP stream parser", "status": "running", "attention": "none", "permissionCount": 0,
      "createdAt": 1000, "updatedAt": 2000, "origin": "user", "missing": false,
      "swarm": [
        "title": "Refactor ACP stream parser",
        "activeCount": 2,
        "totalCount": 5,
        "postCount": 6,
        "waitingApprovalCount": 1,
      ],
    ]
    let summary: SessionSummary = try json.decode()
    #expect(summary.swarm?.title == "Refactor ACP stream parser")
    #expect(summary.swarm?.activeCount == 2)
    #expect(summary.swarm?.waitingApprovalCount == 1)
  }
}
