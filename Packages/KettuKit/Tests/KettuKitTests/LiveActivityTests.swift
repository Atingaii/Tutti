import CryptoKit
import Foundation
import Security
import Testing

@testable import KettuKit

private let hostId = Relay.hostId(publicKey: Data("live-activity-tests".utf8))

/// A Live Activity's state as a host seals it, before sealing.
private func content(_ fields: [String: JSONValue]) -> PushContent? {
  var json: [String: JSONValue] = [
    "v": 1, "host": .string(hostId), "hostName": "Studio", "at": 1_762_560_000_000, "tag": "t",
  ]
  json.merge(fields) { _, new in new }
  return PushContent(json: .object(json))
}

@Suite struct LiveActivityOwners {
  @Test func belongsToTheHostThatSealedIt() throws {
    let file = try #require(PushVectors.file)
    let sealed = try #require(file.sealed.first { $0.name == "waiting" }).envelope
    let hosts = PushHosts(hosts: [.init(id: file.keys.hostId, key: file.hostKey, appId: "studio", name: "Studio")])
    #expect(
      LiveActivityOwner(attributes: sealed, opener: hosts.opener(deviceKey: file.device), hosts: hosts)
        == .host("studio"))
  }

  @Test func belongsToNobodyOnceItsHostIsGoneOrTheKeyChanged() throws {
    let file = try #require(PushVectors.file)
    let sealed = try #require(file.sealed.first { $0.name == "waiting" }).envelope
    let known = PushHosts(hosts: [.init(id: file.keys.hostId, key: file.hostKey, appId: "studio", name: "Studio")])
    let removed = PushHosts()
    #expect(
      LiveActivityOwner(attributes: sealed, opener: removed.opener(deviceKey: file.device), hosts: removed)
        == .nobody)
    #expect(
      LiveActivityOwner(attributes: sealed, opener: known.opener(deviceKey: NoiseKeyPair()), hosts: known) == .nobody)
    #expect(
      LiveActivityOwner(attributes: "not sealed", opener: known.opener(deviceKey: file.device), hosts: known) == .nobody
    )
  }

  @Test func waitsWhileTheKeyOrHostsCannotBeRead() throws {
    let file = try #require(PushVectors.file)
    let sealed = try #require(file.sealed.first { $0.name == "waiting" }).envelope
    let hosts = PushHosts(hosts: [.init(id: file.keys.hostId, key: file.hostKey, appId: "studio", name: "Studio")])
    #expect(LiveActivityOwner(attributes: sealed, opener: nil, hosts: hosts) == .unknown)
    #expect(LiveActivityOwner(attributes: sealed, opener: hosts.opener(deviceKey: file.device), hosts: nil) == .unknown)
  }
}

@Suite struct LiveActivityStates {
  @Test func showsUnavailableInsteadOfRequestsWhenTheStateDoesNotOpen() {
    let shown = LiveActivityShown(nil)
    #expect(shown.kind == .unavailable)
    #expect(shown.count == nil)
    #expect(!shown.hasContent)
  }

  @Test func showsTheWaitingCountAndTheNewestRequestsAnswers() throws {
    let waiting = try #require(
      content([
        "kind": "waiting", "count": 2, "sessionId": "s-1", "title": "Fix the login form", "body": "Run pnpm test",
        "since": 1_762_559_940_000, "requestId": "r-1",
        "actions": ["allow": ["optionId": "allow", "label": "Allow"], "deny": ["optionId": "deny", "label": "Deny"]],
      ]))
    let shown = LiveActivityShown(waiting)
    #expect(shown.kind == .requests)
    #expect(shown.count == 2)
    #expect(shown.text == "Run pnpm test")
    #expect(shown.facts.since == Date(timeIntervalSince1970: 1_762_559_940))
    #expect(
      shown.answer
        == PushNotice(
          host: hostId, hostName: "Studio", tag: "t", kind: .permission, sessionId: "s-1", requestId: "r-1",
          allow: "allow", deny: "deny", requestText: "Run pnpm test"))

    // Privacy-hidden waiting payloads carry only the positive count and still show requests.
    let privatePayload: PushContent = try #require(content(["kind": "waiting", "count": 3]))
    let privateWaiting = LiveActivityShown(privatePayload)
    #expect(privateWaiting.kind == .requests)
    #expect(privateWaiting.count == 3)
    #expect(privateWaiting.hasContent)

    // Zero waiting requests (for example an `end` push payload) never render as waiting requests.
    let zeroPayload: PushContent = try #require(
      content(["kind": "waiting", "count": 0, "title": "Stale title", "body": "Stale body"]))
    let zeroWaiting = LiveActivityShown(zeroPayload)
    #expect(zeroWaiting.kind == .unavailable)
    #expect(zeroWaiting.count == nil)
    #expect(zeroWaiting.title == nil)
    #expect(zeroWaiting.text == nil)
    #expect(zeroWaiting.answer == nil)
    #expect(!zeroWaiting.hasContent)
  }

  @Test func parsesQuickOptionsForQuestionsAndCapsAtThree() throws {
    let asking = try #require(
      content([
        "kind": "waiting", "count": 1, "sessionId": "s-2", "title": "Choose style",
        "body": "Pick a progress ring style", "actionKind": "question", "requestId": "req-q1",
        "quickOptions": [
          "target": "question", "total": 4, "questionCount": 1, "multiSelect": false,
          "items": [
            ["id": "0", "label": "270° arc", "style": "recommended"],
            ["id": "1", "label": "360° ring", "style": "normal"],
            ["id": "2", "label": "Dual ring", "style": "normal"],
            ["id": "3", "label": "Should be dropped", "style": "normal"],
          ],
        ],
      ]))
    let shown = LiveActivityShown(asking)
    #expect(shown.kind == .requests)
    #expect(shown.facts.actionKind == "question")
    let quick = try #require(shown.facts.quickOptions)
    #expect(quick.target == .question)
    #expect(quick.total == 4)
    #expect(quick.items.count == 3)
    #expect(quick.items[0] == LiveQuickOption(id: "0", label: "270° arc", style: .recommended))
    // 即使没有传统的 allow/deny actions，快捷选项也会生成可供 LiveActivityIntent 回传的 PushNotice。
    #expect(shown.answer?.sessionId == "s-2")
    #expect(shown.answer?.requestId == "req-q1")
  }

  @Test func showsTheRunningSessionsPlan() throws {
    let running = try #require(
      content([
        "kind": "running", "sessionId": "s-1", "agentId": "claude-code", "turnStartedAt": 1_762_559_928_000,
        "plan": ["done": 2, "total": 5, "current": "Run the test suite"],
      ]))
    let shown = LiveActivityShown(running)
    #expect(shown.kind == .running)
    #expect(shown.facts.plan == ActivityFacts.Plan(done: 2, total: 5, current: "Run the test suite"))
    #expect(shown.facts.agentId == "claude-code")
    #expect(shown.hasContent)
    // A running state names its session.
    #expect(content(["kind": "running"]) == nil)
  }

  @Test func showsAnEndedTurnAndAUsedUpLimit() throws {
    let ended = LiveActivityShown(
      try #require(content(["kind": "turn-ended", "sessionId": "s-1", "body": "3 files changed", "workedMs": 64_000])))
    #expect(ended.kind == .ended)
    #expect(ended.facts.worked == 64)

    let limit = LiveActivityShown(
      try #require(
        content(["kind": "limit", "agentId": "codex", "label": "5-hour", "resetsAt": 1_762_565_880_000])))
    #expect(limit.kind == .limit)
    #expect(limit.facts.window == "5-hour")
    #expect(limit.sessionId == nil)
    #expect(limit.hasContent)
    #expect(!LiveActivityShown(try #require(content(["kind": "limit", "agentId": "codex"]))).hasContent)
  }

  @Test func dropsFactsOutOfRange() throws {
    let state = try #require(
      content([
        "kind": "running", "sessionId": "s-1", "plan": ["done": 6, "total": 5], "workedMs": -1,
        "agentId": .string(String(repeating: "a", count: 201)), "label": "",
      ]))
    #expect(state.facts.plan == nil)
    #expect(state.facts.worked == nil)
    #expect(state.facts.agentId == nil)
    #expect(state.facts.window == nil)
  }

  @Test func showsAnErrorTurnAndExtraFacts() throws {
    let error: PushContent = try #require(
      content([
        "kind": "error", "sessionId": "s-1", "agentId": "codex", "title": "Speed up the sync job",
        "body": "Command exited with code 1", "exitCode": 1, "project": "notes-api",
      ]))
    let shown = LiveActivityShown(error)
    #expect(shown.kind == .error)
    #expect(shown.facts.exitCode == 1)
    #expect(shown.facts.projectName == "notes-api")
    #expect(shown.hasContent)
  }

  @Test func showsAKindNoActivityTakesAsUnavailable() throws {
    let withdraw: PushContent = try #require(content(["kind": "withdraw", "sessionId": "s-1"]))
    let shown = LiveActivityShown(withdraw)
    #expect(shown == LiveActivityShown(nil))
    #expect(shown.kind == .unavailable)
    #expect(!shown.hasContent)
  }

  @Test func retainsRecentLocalTokensAcrossTransitionsAndRejectsUnknownTokens() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "kettu-local-history-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = AppGroupFile.liveActivity(in: folder)

    func makeEntry(token: String, sessionId: String) -> LocalActivityEntry {
      LocalActivityEntry(
        token: token, appHostId: "host-a", platform: "macOS",
        payload: [
          "v": 1, "host": .string(hostId), "hostName": "MacBook Pro", "at": 1_762_560_000_000,
          "tag": "local-activity", "kind": "running", "sessionId": .string(sessionId),
        ])
    }

    var snapshot = LocalActivitySnapshot()
    let total = LocalActivitySnapshot.maxPreviousEntries + 2
    for i in 1...total {
      snapshot.set(makeEntry(token: "t\(i)", sessionId: "s-\(i)"), for: "host-a")
    }
    try file.write(snapshot)

    let loaded = try #require(file.read())
    // Current token and up to `maxPreviousEntries` prior tokens remain resolvable during transitions.
    #expect(loaded.entry(hostId: "host-a", token: "t\(total)")?.payload["sessionId"] == .string("s-\(total)"))
    #expect(
      loaded.entry(hostId: "host-a", token: "t\(total - 1)")?.payload["sessionId"] == .string("s-\(total - 1)"))
    #expect(loaded.entry(hostId: "host-a", token: "t2")?.payload["sessionId"] == "s-2")
    // Tokens beyond the retention cap and unknown forged tokens do not resolve.
    #expect(loaded.entry(hostId: "host-a", token: "t1") == nil)
    #expect(loaded.entry(hostId: "host-a", token: "forged") == nil)

    // Passing `preservingToken` guarantees an active ActivityKit token is never evicted across
    // rapid background updates.
    var preserved = LocalActivitySnapshot()
    preserved.set(makeEntry(token: "active", sessionId: "s-active"), for: "host-a")
    for i in 1...(LocalActivitySnapshot.maxPreviousEntries + 5) {
      preserved.set(makeEntry(token: "n\(i)", sessionId: "s-\(i)"), for: "host-a", preservingToken: "active")
    }
    #expect(preserved.entry(hostId: "host-a", token: "active")?.payload["sessionId"] == "s-active")
    #expect(
      preserved.entry(hostId: "host-a", token: "n\(LocalActivitySnapshot.maxPreviousEntries + 5)")?.payload["sessionId"]
        == .string("s-\(LocalActivitySnapshot.maxPreviousEntries + 5)"))

    // Backward compatibility: decoding legacy snapshot JSON without `previous`.
    let legacyData = try JSONEncoder().encode(["entries": ["host-a": makeEntry(token: "legacy1", sessionId: "s-0")]])
    let legacy = try JSONDecoder().decode(LocalActivitySnapshot.self, from: legacyData)
    #expect(legacy.entry(hostId: "host-a", token: "legacy1")?.payload["sessionId"] == "s-0")
    #expect(legacy.previous.isEmpty)
  }

  @Test func reconcilesMultiHostZeroPendingStaleAndOrphanedActivities() throws {
    let now = Date(timeIntervalSince1970: 1_762_560_100)
    let runningPayload: JSONValue = [
      "v": 1, "host": .string(hostId), "hostName": "Mac A", "at": 1_762_560_000_000,
      "tag": "local-activity", "kind": "running", "sessionId": "s-run",
    ]
    let zeroWaitingPayload: JSONValue = [
      "v": 1, "host": .string(hostId), "hostName": "Mac C", "at": 1_762_560_000_000,
      "tag": "local-activity", "kind": "waiting", "count": 0,
    ]
    var snapshot = LocalActivitySnapshot()
    snapshot.set(
      LocalActivityEntry(token: "tok-a", appHostId: "host-a", platform: "macOS", payload: runningPayload),
      for: "host-a")
    snapshot.set(
      LocalActivityEntry(token: "tok-b", appHostId: "host-b", platform: "macOS", payload: runningPayload),
      for: "host-b")
    snapshot.set(
      LocalActivityEntry(token: "tok-c", appHostId: "host-c", platform: "macOS", payload: zeroWaitingPayload),
      for: "host-c")
    snapshot.set(
      LocalActivityEntry(token: "tok-d", appHostId: "host-d", platform: "macOS", payload: runningPayload),
      for: "host-d")

    let activities: [LiveActivityDescriptor] = [
      // Host A is live with zero pending/running drafts -> must end and prune snapshot after ending.
      .init(
        id: "act-a", owner: .host("host-a"),
        stateSealed: LocalActivitySnapshot.stateMarker(hostId: "host-a", token: "tok-a")),
      // Host B is live with a running draft and has a duplicate old activity -> keep latest, end older.
      .init(
        id: "act-b-old", owner: .host("host-b"),
        stateSealed: LocalActivitySnapshot.stateMarker(hostId: "host-b", token: "tok-b")),
      .init(
        id: "act-b-new", owner: .host("host-b"),
        stateSealed: LocalActivitySnapshot.stateMarker(hostId: "host-b", token: "tok-b")),
      // Host C is offline, but its activity carries waiting(count: 0) -> must end immediately.
      .init(
        id: "act-c-zero", owner: .host("host-c"),
        stateSealed: LocalActivitySnapshot.stateMarker(hostId: "host-c", token: "tok-c")),
      // Host D is offline with a valid non-expired running activity -> keep alive and keep its snapshot.
      .init(
        id: "act-d-ok", owner: .host("host-d"),
        stateSealed: LocalActivitySnapshot.stateMarker(hostId: "host-d", token: "tok-d"),
        staleDate: now.addingTimeInterval(60)),
      // Host E is offline, but its local token is missing from snapshot -> orphaned, must end.
      .init(
        id: "act-e-orphan", owner: .host("host-e"),
        stateSealed: LocalActivitySnapshot.stateMarker(hostId: "host-e", token: "missing")),
      // Host F is offline, but its staleDate already elapsed -> expired, must end.
      .init(
        id: "act-f-expired", owner: .host("host-f"),
        stateSealed: LocalActivitySnapshot.stateMarker(hostId: "host-d", token: "tok-d"),
        staleDate: now.addingTimeInterval(-1)),
      // Removed/unknown-key remote activity -> must end.
      .init(id: "act-nobody", owner: .nobody, stateSealed: "remote-garbage"),
    ]

    let plan = LiveActivityReconciler.plan(
      activities: activities,
      draftHostIds: ["host-b"],
      liveHostIds: ["host-a", "host-b"],
      activeHostIds: ["host-a", "host-b", "host-c", "host-d", "host-e", "host-f"],
      snapshot: snapshot,
      opener: nil,
      enabled: true,
      now: now)

    #expect(plan.idsToEnd == ["act-a", "act-b-old", "act-c-zero", "act-e-orphan", "act-f-expired", "act-nobody"])
    #expect(plan.primaryByHost["host-b"]?.id == "act-b-new")
    #expect(plan.snapshotHostIdsToPrune == ["host-a", "host-c"])
    #expect(!plan.snapshotHostIdsToPrune.contains("host-b"))
    #expect(!plan.snapshotHostIdsToPrune.contains("host-d"))
  }

  @Test func reconcilesRemotePushToStartForResolvedOrUnreadableStatesSafely() throws {
    let file = try #require(PushVectors.file)
    let waitingSealed = try #require(file.sealed.first { $0.name == "waiting" }).envelope
    let hosts = PushHosts(hosts: [.init(id: file.keys.hostId, key: file.hostKey, appId: "studio", name: "Studio")])
    let opener = hosts.opener(deviceKey: file.device)
    let now = Date(timeIntervalSince1970: 1_762_560_100)

    // Before first unlock (`opener == nil`), an offline host's remote activity is preserved rather than killed.
    let lockedPlan = LiveActivityReconciler.plan(
      activities: [.init(id: "remote-1", owner: .unknown, stateSealed: waitingSealed)],
      draftHostIds: [],
      liveHostIds: [],
      activeHostIds: ["studio"],
      snapshot: LocalActivitySnapshot(),
      opener: nil,
      enabled: true,
      now: now)
    #expect(lockedPlan.idsToEnd.isEmpty)

    // Once unlocked and the host is live with zero pending requests, the stale remote push-to-start ends.
    let resolvedPlan = LiveActivityReconciler.plan(
      activities: [.init(id: "remote-1", owner: .host("studio"), stateSealed: waitingSealed)],
      draftHostIds: [],
      liveHostIds: ["studio"],
      activeHostIds: ["studio"],
      snapshot: LocalActivitySnapshot(),
      opener: opener,
      enabled: true,
      now: now)
    #expect(resolvedPlan.idsToEnd == ["remote-1"])

    // An unreadable remote envelope with an available opener cannot display anything valid and ends.
    let invalidRemotePlan = LiveActivityReconciler.plan(
      activities: [.init(id: "remote-bad", owner: .host("studio"), stateSealed: "not-a-valid-envelope")],
      draftHostIds: [],
      liveHostIds: [],
      activeHostIds: ["studio"],
      snapshot: LocalActivitySnapshot(),
      opener: opener,
      enabled: true,
      now: now)
    #expect(invalidRemotePlan.idsToEnd == ["remote-bad"])
  }

  @Test func endsOnlyMatchingSingleWaitingActivityOnBackgroundWithdraw() {
    var snapshot = LocalActivitySnapshot()
    let singleWaiting: JSONValue = [
      "v": 1, "host": .string(hostId), "hostName": "Studio", "at": 1_762_560_000_000,
      "tag": "local-activity", "kind": "waiting", "count": 1, "sessionId": "s-1",
    ]
    let multiWaiting: JSONValue = [
      "v": 1, "host": .string(hostId), "hostName": "Studio", "at": 1_762_560_000_000,
      "tag": "local-activity", "kind": "waiting", "count": 2, "sessionId": "s-1",
    ]
    let running: JSONValue = [
      "v": 1, "host": .string(hostId), "hostName": "Studio", "at": 1_762_560_000_000,
      "tag": "local-activity", "kind": "running", "sessionId": "s-1",
    ]
    snapshot.set(
      LocalActivityEntry(token: "t1", appHostId: "host-a", platform: "macOS", payload: singleWaiting), for: "host-a")
    snapshot.set(
      LocalActivityEntry(token: "t2", appHostId: "host-b", platform: "macOS", payload: multiWaiting), for: "host-b")
    snapshot.set(
      LocalActivityEntry(token: "t3", appHostId: "host-c", platform: "macOS", payload: running), for: "host-c")

    let singleDesc = LiveActivityDescriptor(
      id: "a1", owner: .host("host-a"), stateSealed: LocalActivitySnapshot.stateMarker(hostId: "host-a", token: "t1"))
    let multiDesc = LiveActivityDescriptor(
      id: "a2", owner: .host("host-b"), stateSealed: LocalActivitySnapshot.stateMarker(hostId: "host-b", token: "t2"))
    let runDesc = LiveActivityDescriptor(
      id: "a3", owner: .host("host-c"), stateSealed: LocalActivitySnapshot.stateMarker(hostId: "host-c", token: "t3"))

    // 同主机、同会话且仅 1 条待审批：撤回推送应联动结束灵动岛。
    #expect(
      LiveActivityReconciler.shouldEndOnWithdraw(
        descriptor: singleDesc, hostId: "host-a", sessionId: "s-1", snapshot: snapshot, opener: nil))
    // 其他会话的撤回推送不误杀。
    #expect(
      !LiveActivityReconciler.shouldEndOnWithdraw(
        descriptor: singleDesc, hostId: "host-a", sessionId: "s-other", snapshot: snapshot, opener: nil))
    // 仍有多条待审批请求（count == 2）时不误杀。
    #expect(
      !LiveActivityReconciler.shouldEndOnWithdraw(
        descriptor: multiDesc, hostId: "host-b", sessionId: "s-1", snapshot: snapshot, opener: nil))
    // 运行中态不误杀。
    #expect(
      !LiveActivityReconciler.shouldEndOnWithdraw(
        descriptor: runDesc, hostId: "host-c", sessionId: "s-1", snapshot: snapshot, opener: nil))
  }

  @Test func keepsNewestUpdateTokenWhenOlderDuplicateActivityEnds() {
    var tracker = LiveActivityTokenTracker()
    tracker.register(activityId: "old-remote", hostId: "host-a")
    let setOld = tracker.setToken("tok-old", for: "old-remote", hostId: "host-a")
    #expect(setOld)
    #expect(tracker.token(for: "host-a") == "tok-old")

    tracker.register(activityId: "new-local", hostId: "host-a")
    let setNew = tracker.setToken("tok-new", for: "new-local", hostId: "host-a")
    #expect(setNew)
    #expect(tracker.token(for: "host-a") == "tok-new")

    // Ending the superseded activity must NOT wipe the newer activity's update token.
    let endedOld = tracker.remove(activityId: "old-remote")
    #expect(endedOld?.hostId == "host-a")
    #expect(endedOld?.hostStillActive == true)
    #expect(endedOld?.tokenChanged == false)
    #expect(tracker.token(for: "host-a") == "tok-new")

    // Ending the last remaining activity clears the host's token and reports the change.
    let endedNew = tracker.remove(activityId: "new-local")
    #expect(endedNew?.hostId == "host-a")
    #expect(endedNew?.hostStillActive == false)
    #expect(endedNew?.tokenChanged == true)
    #expect(tracker.token(for: "host-a") == nil)
  }

  @Test func parsesLocalActivityMarkersAndOwnership() throws {
    let attr = LocalActivitySnapshot.attributesMarker(hostId: "host-a:1")
    #expect(LocalActivitySnapshot.parseAttributesHostId(attr) == "host-a:1")
    #expect(LocalActivitySnapshot.parseAttributesHostId("sealed-base64") == nil)

    let state = LocalActivitySnapshot.stateMarker(hostId: "host-a:1", token: "abc12345")
    let parsed = try #require(LocalActivitySnapshot.parseStateMarker(state))
    #expect(parsed.hostId == "host-a:1")
    #expect(parsed.token == "abc12345")
    #expect(LocalActivitySnapshot.parseStateMarker("local:onlyhost") == nil)

    // 本地启动的实时活动不依赖远程 PushHosts 也能正确认领所属主机
    let owner = LiveActivityOwner(attributes: attr, opener: nil, hosts: nil)
    #expect(owner == .host("host-a:1"))

    let folder = FileManager.default.temporaryDirectory.appending(path: "kettu-local-activity-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = AppGroupFile.liveActivity(in: folder)
    let payload: JSONValue = [
      "v": 1, "host": .string(Relay.hostId(publicKey: Data("host-key".utf8))),
      "hostName": "MacBook Pro", "at": 1_762_560_000_000, "tag": "local-activity",
      "kind": "running", "sessionId": "s-9", "agentId": "claude-code", "title": "Build island",
      "turnStartedAt": 1_762_559_940_000,
    ]
    let snapshot = LocalActivitySnapshot(entries: [
      "host-a:1": LocalActivityEntry(token: "abc12345", appHostId: "host-a:1", platform: "macOS", payload: payload)
    ])
    try file.write(snapshot)
    let loaded = try #require(file.read()?.entries["host-a:1"])
    #expect(loaded.token == "abc12345")
    let decoded = try #require(PushContent(localJSON: loaded.payload))
    let shown = LiveActivityShown(decoded)
    #expect(shown.kind == .running)
    #expect(shown.sessionId == "s-9")
    #expect(shown.title == "Build island")
  }

  @Test func parsesRunningPhaseActivityKindAndRunningCount() throws {
    let payload: JSONValue = [
      "v": 1, "host": "a2b3c4d5e6f7g2h3i4j5k6l7m2", "hostName": "MacBook Pro", "at": 1_762_560_000_000,
      "tag": "local-activity", "kind": "running", "sessionId": "s-10", "agentId": "antigravity",
      "title": "安卓和iOS性能体验优化", "body": "xcodebuild -scheme Kettu archive",
      "phase": "writing", "activityKind": "execute", "runningCount": 2,
      "plan": ["done": 4, "total": 4, "lastCompleted": "完成双端压测与回归验证"],
    ]
    let parsed = try #require(PushContent(localJSON: payload))
    let shown = LiveActivityShown(parsed)
    #expect(shown.kind == .running)
    #expect(shown.text == "xcodebuild -scheme Kettu archive")
    #expect(shown.facts.phase == "writing")
    #expect(shown.facts.activityKind == "execute")
    #expect(shown.facts.runningCount == 2)
    #expect(shown.facts.plan?.done == 4)
    #expect(shown.facts.plan?.total == 4)
    #expect(shown.facts.plan?.current == nil)
    #expect(shown.facts.plan?.lastCompleted == "完成双端压测与回归验证")
  }

  @Test func opensSealedRunningUpdateEnvelopeFromHostAndMergesLiveKeys() throws {
    let device = NoiseKeyPair()
    let signer = Curve25519.Signing.PrivateKey()
    let hostPub = signer.publicKey.rawRepresentation
    let signingId = Relay.hostId(publicKey: hostPub)

    // Build a full v2 running payload matching desktop `push-sender.ts`.
    let payload: JSONValue = [
      "v": 1,
      "host": .string(signingId),
      "hostName": "Studio Mac",
      "at": 1_795_800_000_000,
      "tag": "activity-tag-1",
      "kind": "running",
      "sessionId": "sess-running-1",
      "title": "Fix Live Activity regression",
      "body": "swift test --package-path Packages/KettuKit",
      "agentId": "claude-code",
      "turnStartedAt": 1_795_799_940_000,
      "runningCount": 2,
      "phase": "execute",
      "activityKind": "execute",
      "plan": [
        "done": 2,
        "total": 4,
        "current": "Verify simulator tests",
        "lastCompleted": "Update shared keychain access group",
      ],
      "project": "ios",
    ]
    let body = try JSONEncoder().encode(payload)
    let ephemeral = Curve25519.KeyAgreement.PrivateKey()
    let shared = try ephemeral.sharedSecretFromKeyAgreement(
      with: Curve25519.KeyAgreement.PublicKey(rawRepresentation: device.publicKey)
    ).withUnsafeBytes { Data($0) }
    let header = Data([1]) + ephemeral.publicKey.rawRepresentation
    let (key, nonce) = Push.keys(
      shared: shared, ephemeral: ephemeral.publicKey.rawRepresentation, device: device.publicKey)
    let signature = try signer.signature(
      for: Push.signedText(device: device.publicKey, ephemeral: ephemeral.publicKey.rawRepresentation, body: body))
    let box = try AES.GCM.seal(signature + body, using: key, nonce: AES.GCM.Nonce(data: nonce), authenticating: header)
    let sealed = (header + box.ciphertext + box.tag).base64URL

    // Even when `KnownHost.signingKey` has not yet been persisted, `liveKeys` supplies the host key
    // for non-removed hosts while still excluding removed hosts.
    let knownWithoutPersistedKey = KnownHost(
      name: "Studio Mac", publicKey: Data(repeating: 0x11, count: 32), addresses: [], platform: "darwin")
    var removedHost = KnownHost(
      name: "Old Mac", publicKey: Data(repeating: 0x22, count: 32), addresses: [], platform: "darwin")
    removedHost.wasRemoved = true
    let pushHosts = PushHosts(
      known: [knownWithoutPersistedKey, removedHost],
      liveKeys: [knownWithoutPersistedKey.id: hostPub, removedHost.id: hostPub])
    #expect(pushHosts.hosts.count == 1)
    #expect(pushHosts.host(signingId)?.appId == knownWithoutPersistedKey.id)

    let opener = pushHosts.opener(deviceKey: device)
    let opened = try #require(opener.open(sealed))
    let shown = LiveActivityShown(opened)
    #expect(shown.kind == .running)
    #expect(shown.hasContent)
    #expect(shown.hostName == "Studio Mac")
    #expect(shown.sessionId == "sess-running-1")
    #expect(shown.title == "Fix Live Activity regression")
    #expect(shown.text == "swift test --package-path Packages/KettuKit")
    #expect(shown.facts.agentId == "claude-code")
    #expect(shown.facts.phase == "execute")
    #expect(shown.facts.activityKind == "execute")
    #expect(shown.facts.runningCount == 2)
    #expect(shown.facts.projectName == "ios")
    #expect(shown.facts.plan?.done == 2)
    #expect(shown.facts.plan?.total == 4)
    #expect(shown.facts.plan?.current == "Verify simulator tests")
    #expect(shown.facts.plan?.lastCompleted == "Update shared keychain access group")
  }

  @Test func resolvesSharedAccessGroupFromAppAndExtensionGroupsOnly() {
    #expect(KeychainStore.accessGroup(fromDiscoveredGroup: "ABCDE12345.sh.kettu.ios") == "ABCDE12345.sh.kettu.ios")
    #expect(
      KeychainStore.accessGroup(fromDiscoveredGroup: "ABCDE12345.sh.kettu.ios.widgets") == "ABCDE12345.sh.kettu.ios")
    #expect(
      KeychainStore.accessGroup(fromDiscoveredGroup: "ABCDE12345.sh.kettu.ios.notifications")
        == "ABCDE12345.sh.kettu.ios")
    #expect(KeychainStore.accessGroup(fromDiscoveredGroup: "$(AppIdentifierPrefix)sh.kettu.ios") == nil)
    #expect(KeychainStore.accessGroup(fromDiscoveredGroup: "com.apple.token") == nil)
    #expect(KeychainStore.accessGroup(fromDiscoveredGroup: "sh.kettu.ios") == nil)
    #expect(KeychainStore.accessGroup(fromDiscoveredGroup: "") == nil)
    #expect(KeychainStore.accessGroup(fromDiscoveredGroup: nil) == nil)
  }

  @Test func detectsLegacyKeychainAccessibilityNeedingUpgrade() {
    #expect(!KeychainStore.needsAccessibilityUpgrade(kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String))
    #expect(KeychainStore.needsAccessibilityUpgrade(kSecAttrAccessibleWhenUnlocked as String))
    #expect(KeychainStore.needsAccessibilityUpgrade(kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String))
    #expect(KeychainStore.needsAccessibilityUpgrade(kSecAttrAccessibleAfterFirstUnlock as String))
    #expect(KeychainStore.needsAccessibilityUpgrade(nil))
  }

  @Test func throttlesMinorLocalRunningChurnWhileFlushingUrgentTransitionsImmediately() {
    let base = Date(timeIntervalSince1970: 1_795_800_000)
    let fpA: JSONValue = ["kind": "running", "sessionId": "s-1", "body": "cmd 1", "phase": "execute"]
    let fpB: JSONValue = ["kind": "running", "sessionId": "s-1", "body": "cmd 2", "phase": "read"]
    let urgentSame: JSONValue = ["kind": "running", "sessionId": "s-1", "title": "Build"]
    let urgentNextStep: JSONValue = [
      "kind": "running", "sessionId": "s-1", "title": "Build", "plan": ["done": 2, "total": 4],
    ]

    // Identical fingerprint on the active local token skips immediately.
    #expect(
      LiveActivityThrottle.decision(
        previousFingerprint: fpA, previousUrgentFingerprint: urgentSame, previousAppliedAt: base,
        activeMatchesCurrentEntry: true, nextFingerprint: fpA, nextUrgentFingerprint: urgentSame,
        isRunning: true, force: false, now: base.addingTimeInterval(1)
      ) == .skip)

    // Minor running body/phase change within the 10s window defers by the remaining cooldown.
    #expect(
      LiveActivityThrottle.decision(
        previousFingerprint: fpA, previousUrgentFingerprint: urgentSame, previousAppliedAt: base,
        activeMatchesCurrentEntry: true, nextFingerprint: fpB, nextUrgentFingerprint: urgentSame,
        isRunning: true, force: false, now: base.addingTimeInterval(3)
      ) == .deferFor(7))

    // Once the 10s cooldown elapses, the deferred update applies immediately.
    #expect(
      LiveActivityThrottle.decision(
        previousFingerprint: fpA, previousUrgentFingerprint: urgentSame, previousAppliedAt: base,
        activeMatchesCurrentEntry: true, nextFingerprint: fpB, nextUrgentFingerprint: urgentSame,
        isRunning: true, force: false, now: base.addingTimeInterval(10)
      ) == .applyNow)

    // Plan step transitions bypass the cooldown immediately.
    #expect(
      LiveActivityThrottle.decision(
        previousFingerprint: fpA, previousUrgentFingerprint: urgentSame, previousAppliedAt: base,
        activeMatchesCurrentEntry: true, nextFingerprint: fpB, nextUrgentFingerprint: urgentNextStep,
        isRunning: true, force: false, now: base.addingTimeInterval(1)
      ) == .applyNow)

    // Forced updates (such as background handover) and non-running transitions bypass the cooldown.
    #expect(
      LiveActivityThrottle.decision(
        previousFingerprint: fpA, previousUrgentFingerprint: urgentSame, previousAppliedAt: base,
        activeMatchesCurrentEntry: true, nextFingerprint: fpB, nextUrgentFingerprint: urgentSame,
        isRunning: true, force: true, now: base.addingTimeInterval(1)
      ) == .applyNow)
    #expect(
      LiveActivityThrottle.decision(
        previousFingerprint: fpA, previousUrgentFingerprint: urgentSame, previousAppliedAt: base,
        activeMatchesCurrentEntry: true, nextFingerprint: fpB, nextUrgentFingerprint: urgentSame,
        isRunning: false, force: false, now: base.addingTimeInterval(1)
      ) == .applyNow)
  }

  @Test func recordsRedactedPushDiagnosticsWithCapAndDeduplication() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "kettu-push-diag-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let t0 = Date(timeIntervalSince1970: 1_795_800_000)

    // Duplicate identical codes within 5s are coalesced.
    PushDiagnostics.record(code: "keychain:-25308", source: "widgets", folder: folder, now: t0)
    PushDiagnostics.record(code: "keychain:-25308", source: "widgets", folder: folder, now: t0.addingTimeInterval(2))
    PushDiagnostics.record(code: "aead-fail", source: "widgets", folder: folder, now: t0.addingTimeInterval(3))
    PushDiagnostics.record(code: "keychain:-25308", source: "widgets", folder: folder, now: t0.addingTimeInterval(6))

    let stored = try #require(AppGroupFile.pushDiagnostics(in: folder).read())
    #expect(stored.entries.map(\.code) == ["keychain:-25308", "aead-fail", "keychain:-25308"])
    #expect(stored.entries.allSatisfy { $0.source == "widgets" })
    #expect(stored.formattedText().contains("widgets keychain:-25308"))

    // Ring buffer caps at PushDiagnostics.maxEntries.
    var ring = PushDiagnostics()
    for idx in 1...(PushDiagnostics.maxEntries + 5) {
      ring.append(.init(at: t0.addingTimeInterval(Double(idx)), source: "widgets", code: "c\(idx)"))
    }
    #expect(ring.entries.count == PushDiagnostics.maxEntries)
    #expect(ring.entries.first?.code == "c6")
    #expect(ring.entries.last?.code == "c\(PushDiagnostics.maxEntries + 5)")
  }

  @Test func liveActivityKeyStorePersistsInAppGroupAndOpensWithoutTouchingKeychain() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "kettu-live-key-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }

    let keyStore = LiveActivityKeyStore(folder: { folder })
    #expect(keyStore.existingKey() == nil)
    let created = try keyStore.key()
    #expect(keyStore.publicKeyBase64URL == created.publicKey.base64URL)

    // Reloading from disk in a fresh store (simulating KettuWidgets) returns the exact key with zero Keychain calls.
    let widgetStore = LiveActivityKeyStore(folder: { folder })
    let loaded = try #require(widgetStore.existingKey())
    #expect(loaded.publicKey == created.publicKey)

    // A Poisoned SecretStore that always throws -25291 simulates iOS 27's blocked securityd sandbox.
    struct BlockedKeychain: SecretStore {
      func read(account: String) throws -> Data? { throw KeychainError(status: -25291) }
      func add(_ secret: Data, account: String) throws -> Data { throw KeychainError(status: -25291) }
      func write(_ secret: Data, account: String) throws { throw KeychainError(status: -25291) }
      func delete(account: String) throws { throw KeychainError(status: -25291) }
    }
    let blockedDeviceKeys = DeviceKeyStore(store: BlockedKeychain())
    let hostSigning = Curve25519.Signing.PrivateKey()
    let hostPub = Data(hostSigning.publicKey.rawRepresentation)
    let hostId = Relay.hostId(publicKey: hostPub)
    try AppGroupFile.pushHosts(in: folder).write(
      PushHosts(hosts: [.init(id: hostId, key: hostPub, appId: "host-a", name: "MacBook Pro", platform: "darwin")]))

    // Seal a Live Activity payload specifically to the dedicated Live Activity key.
    let payload: JSONValue = [
      "v": 1, "host": .string(hostId), "hostName": "MacBook Pro", "at": 1_795_800_000_000, "tag": "activity",
      "kind": "waiting", "count": 2, "sessionId": "s-1", "title": "Deploy", "body": "Run pnpm test",
    ]
    let sealed = try Self.seal(payload, to: created.publicKey, signedBy: hostSigning)

    let opener = try #require(
      PushOpener.sharedForLiveActivity(liveKeys: widgetStore, deviceKeys: blockedDeviceKeys, folder: folder))
    let opened = try #require(opener.open(sealed))
    let shown = LiveActivityShown(opened)
    #expect(shown.kind == .requests)
    #expect(shown.count == 2)
    #expect(shown.title == "Deploy")
  }

  @Test func planGlobalEnforcesSingleAuthoritativeActivityAcrossHosts() {
    let now = Date(timeIntervalSince1970: 1_795_800_000)
    var snapshot = LocalActivitySnapshot()
    let payloadA: JSONValue = [
      "v": 1, "host": .string(Relay.hostId(publicKey: Data("host-a".utf8))), "hostName": "Mac", "at": 1_000,
      "tag": "local", "kind": "waiting", "count": 1, "sessionId": "s-a",
    ]
    let payloadB: JSONValue = [
      "v": 1, "host": .string(Relay.hostId(publicKey: Data("host-b".utf8))), "hostName": "Linux", "at": 1_000,
      "tag": "local", "kind": "running", "sessionId": "s-b",
    ]
    snapshot.set(
      LocalActivityEntry(token: "t-a", appHostId: "host-a", platform: "darwin", payload: payloadA), for: "host-a")
    snapshot.set(
      LocalActivityEntry(token: "t-b", appHostId: "host-b", platform: "linux", payload: payloadB), for: "host-b")

    let activities: [LiveActivityDescriptor] = [
      LiveActivityDescriptor(
        id: "act-a-old", owner: .host("host-a"),
        stateSealed: LocalActivitySnapshot.stateMarker(hostId: "host-a", token: "t-a"),
        staleDate: now.addingTimeInterval(600)),
      LiveActivityDescriptor(
        id: "act-a-new", owner: .host("host-a"),
        stateSealed: LocalActivitySnapshot.stateMarker(hostId: "host-a", token: "t-a"),
        staleDate: now.addingTimeInterval(600)),
      LiveActivityDescriptor(
        id: "act-b", owner: .host("host-b"),
        stateSealed: LocalActivitySnapshot.stateMarker(hostId: "host-b", token: "t-b"),
        staleDate: now.addingTimeInterval(600)),
      LiveActivityDescriptor(id: "act-orphan", owner: .nobody, stateSealed: "broken", staleDate: nil),
    ]

    let plan = LiveActivityReconciler.planGlobal(
      activities: activities,
      winningHostId: "host-a",
      liveHostIds: ["host-a", "host-b"],
      activeHostIds: ["host-a", "host-b"],
      snapshot: snapshot,
      opener: nil,
      enabled: true,
      now: now)

    #expect(plan.primary?.id == "act-a-new")
    #expect(plan.idsToEnd == ["act-a-old", "act-b", "act-orphan"])
    #expect(plan.snapshotHostIdsToPrune == ["host-b"])

    // When no host needs an activity and all hosts are live, every activity ends.
    let idlePlan = LiveActivityReconciler.planGlobal(
      activities: activities,
      winningHostId: nil,
      liveHostIds: ["host-a", "host-b"],
      activeHostIds: ["host-a", "host-b"],
      snapshot: snapshot,
      opener: nil,
      enabled: true,
      now: now)
    #expect(idlePlan.primary == nil)
    #expect(idlePlan.idsToEnd == ["act-a-old", "act-a-new", "act-b", "act-orphan"])
    #expect(idlePlan.snapshotHostIdsToPrune == ["host-a", "host-b"])
  }

  @Test func decodesFeedbackDenyOnlyRedactedAndDismissedKeys() throws {
    let host = Relay.hostId(publicKey: Data("host-f".utf8))
    let faceIdPayload: JSONValue = [
      "v": 1, "host": .string(host), "hostName": "MacBook Pro", "at": 1_000, "tag": "local",
      "kind": "waiting", "count": 1, "sessionId": "s-1", "requestId": "r-1",
      "title": "Prod DB", "body": "Run psql", "requireFaceIDToAllow": true,
      "denyOnly": ["optionId": "reject-once", "label": "Deny"],
    ]
    let faceIdShown = LiveActivityShown(PushContent(localJSON: faceIdPayload))
    #expect(faceIdShown.kind == .requests)
    #expect(faceIdShown.facts.requireFaceIDToAllow)
    #expect(faceIdShown.answer?.allow == nil)
    #expect(faceIdShown.answer?.deny == "reject-once")

    let feedbackPayload: JSONValue = [
      "v": 1, "host": .string(host), "hostName": "MacBook Pro", "at": 1_000, "tag": "local",
      "kind": "feedback", "tone": "allow", "title": "Allowed once", "body": "pnpm test",
      "feedbackPill": "Sent", "feedbackSubnote": "1 more waiting", "feedbackRemaining": 1,
    ]
    let feedbackShown = LiveActivityShown(PushContent(localJSON: feedbackPayload))
    #expect(feedbackShown.kind == .feedback)
    #expect(feedbackShown.feedbackTone == "allow")
    #expect(feedbackShown.hasContent)
    #expect(feedbackShown.facts.feedbackPill == "Sent")
    #expect(feedbackShown.facts.feedbackSubnote == "1 more waiting")
    #expect(feedbackShown.facts.feedbackRemaining == 1)

    var snap = LocalActivitySnapshot()
    let now = Date(timeIntervalSince1970: 1_795_800_000)
    snap.markDismissed("error:host-a:s-1:100", now: now, ttl: 60)
    #expect(snap.isDismissed("error:host-a:s-1:100", now: now.addingTimeInterval(30)))
    #expect(!snap.isDismissed("error:host-a:s-1:100", now: now.addingTimeInterval(61)))
  }

  @Test func feedbackCarriesAnsweredTextKeepsCountAndStaysOutOfPausedWhenStale() throws {
    let otherWaiting = LiveActivityShown(
      try #require(
        content([
          "kind": "waiting", "count": 3, "sessionId": "s-a", "title": "Deploy", "body": "Run git push -u origin main",
          "requestId": "req-a",
        ])))

    // First confirmation ("Sending…") uses the answered request's text, never the card's other request.
    let sending = LiveActivityFeedback(
      requestText: "  Run pnpm test  ",
      knownPreviousCount: nil,
      previousShown: otherWaiting)
    #expect(sending.previousCount == 3)
    #expect(sending.remaining == 2)
    #expect(sending.bodyText == "Run pnpm test")

    let sendingShown = LiveActivityShown(
      try #require(
        content([
          "kind": "feedback", "tone": "allow", "title": "Allowed once", "body": "Run pnpm test",
          "feedbackPill": "Sending…", "feedbackSubnote": "2 more waiting…", "feedbackRemaining": 2,
        ])))

    // Second confirmation ("Sent") keeps the count from "Sending…" instead of collapsing to 1/0.
    let sent = LiveActivityFeedback(
      requestText: "Run pnpm test",
      knownPreviousCount: sending.previousCount,
      previousShown: sendingShown)
    #expect(sent.previousCount == 3)
    #expect(sent.remaining == 2)
    #expect(sent.bodyText == "Run pnpm test")

    // Missing or blank text stays nil rather than borrowing the card's waiting request body.
    let noText = LiveActivityFeedback(
      requestText: "   \n  ",
      knownPreviousCount: nil,
      previousShown: otherWaiting)
    #expect(noText.bodyText == nil)
    #expect(noText.previousCount == 3)
    #expect(noText.remaining == 2)

    // A rapid follow-up answer while a feedback card is up decrements its stored remaining count.
    let consecutive = LiveActivityFeedback(
      requestText: "Run swift test",
      knownPreviousCount: nil,
      previousShown: sendingShown)
    #expect(consecutive.previousCount == 2)
    #expect(consecutive.remaining == 1)

    // Single waiting request ends at zero remaining; negative feedbackRemaining is ignored on decode.
    let lastWaiting = LiveActivityShown(
      try #require(content(["kind": "waiting", "count": 1, "sessionId": "s-last", "body": "Run ls"])))
    let last = LiveActivityFeedback(requestText: "Run ls", knownPreviousCount: nil, previousShown: lastWaiting)
    #expect(last.previousCount == 1)
    #expect(last.remaining == 0)

    let negativeRemaining = LiveActivityShown(
      try #require(content(["kind": "feedback", "tone": "allow", "title": "Allowed once", "feedbackRemaining": -1])))
    #expect(negativeRemaining.facts.feedbackRemaining == nil)

    // Overlong request text is capped at AttentionParts.maxText.
    let longText = String(repeating: "a", count: AttentionParts.maxText + 50)
    #expect(LiveActivityFeedback.normalizeText(longText)?.count == AttentionParts.maxText)

    // Stale confirmation stays `.feedback` and exposes remaining waiting count; non-feedback goes `.paused`.
    #expect(sendingShown.resolvedKind(isStale: false) == .feedback)
    #expect(sendingShown.staleWaitingCount(isStale: false) == nil)
    #expect(sendingShown.resolvedKind(isStale: true) == .feedback)
    #expect(sendingShown.staleWaitingCount(isStale: true) == 2)

    let zeroFeedback = LiveActivityShown(
      try #require(
        content(["kind": "feedback", "tone": "allow", "title": "Allowed once", "feedbackRemaining": 0])))
    #expect(zeroFeedback.resolvedKind(isStale: true) == .feedback)
    #expect(zeroFeedback.staleWaitingCount(isStale: true) == nil)

    #expect(negativeRemaining.resolvedKind(isStale: true) == .feedback)
    #expect(negativeRemaining.staleWaitingCount(isStale: true) == nil)

    let running = LiveActivityShown(try #require(content(["kind": "running", "sessionId": "s-1"])))
    #expect(otherWaiting.resolvedKind(isStale: true) == .paused)
    #expect(otherWaiting.staleWaitingCount(isStale: true) == nil)
    #expect(running.resolvedKind(isStale: true) == .paused)
    #expect(running.staleWaitingCount(isStale: true) == nil)
    #expect(LiveActivityShown(nil).resolvedKind(isStale: false) == .paused)

    // Widget row notices also carry their own request line when present.
    let row = SessionsSnapshot.Row(
      hostId: "h", itemId: "s-w", title: "Session", agentId: "claude-code", waits: true,
      line: "  Run cargo check  ", since: 1,
      signingHostId: hostId, requestId: "req-w", allowOptionId: "allow", denyOptionId: "deny")
    let widgetNotice = try #require(row.inlineNotice)
    #expect(widgetNotice.requestText == "Run cargo check")
    // When Lock Screen details are hidden, confirmation cards strip both agentId and requestText.
    let hiddenDetails = widgetNotice.feedbackDetails(showDetails: false)
    #expect(hiddenDetails.agentId == nil)
    #expect(hiddenDetails.requestText == nil)
    let visibleDetails = widgetNotice.feedbackDetails(showDetails: true)
    #expect(visibleDetails.agentId == "claude-code")
    #expect(visibleDetails.requestText == "Run cargo check")
    var qRow = row
    qRow.isQuestion = true
    qRow.options = [.init(id: "0", name: "Yes")]
    #expect(qRow.questionNotice?.requestText == "Run cargo check")

    // Live Activity and notification notices use localized shownText from AttentionParts and
    // suppress requestText whenever facts.redacted is true.
    let localizedWaiting = LiveActivityShown(
      try #require(
        content([
          "kind": "waiting", "count": 2, "sessionId": "s-loc", "requestId": "req-loc",
          "title": "Repo", "body": "RAW HOST BODY",
          "parts": ["kind": "run", "command": "pnpm test"],
          "actions": ["allow": ["optionId": "allow", "label": "Allow once"]],
        ])))
    let localizedWaitingAnswer = try #require(localizedWaiting.answer)
    #expect(localizedWaitingAnswer.requestText == localizedWaiting.text)
    #expect(localizedWaitingAnswer.requestText != "RAW HOST BODY")

    let redactedWaiting = LiveActivityShown(
      try #require(
        content([
          "kind": "waiting", "count": 2, "sessionId": "s-red", "requestId": "req-red",
          "title": "Repo", "body": "Secret command", "redacted": true,
          "actions": ["allow": ["optionId": "allow", "label": "Allow once"]],
        ])))
    let redactedWaitingAnswer = try #require(redactedWaiting.answer)
    #expect(redactedWaitingAnswer.requestText == nil)

    let localizedPermissionContent = try #require(
      content([
        "kind": "permission", "sessionId": "s-loc", "requestId": "req-loc",
        "title": "Repo", "body": "RAW HOST BODY",
        "parts": ["kind": "run", "command": "pnpm test"],
        "actions": ["allow": ["optionId": "allow", "label": "Allow once"]],
      ]))
    let localizedPermission = try #require(PushNotice(localizedPermissionContent))
    #expect(localizedPermission.requestText == localizedPermissionContent.shownText.body)
    #expect(localizedPermission.requestText != "RAW HOST BODY")

    let redactedPermissionContent = try #require(
      content([
        "kind": "permission", "sessionId": "s-red", "requestId": "req-red",
        "title": "Repo", "body": "Secret command", "redacted": true,
        "actions": ["allow": ["optionId": "allow", "label": "Allow once"]],
      ]))
    let redactedPermission = try #require(PushNotice(redactedPermissionContent))
    #expect(redactedPermission.requestText == nil)
  }

  @Test func sessionPickerFollowsFocusedSessionAcrossRunningAndCrossHostArbitration() throws {
    struct Candidate: Equatable {
      var id: String
      var parentId: String? = nil
      var startedAt: Double
    }
    let candidates: [Candidate] = [
      Candidate(id: "top-newest", parentId: nil, startedAt: 300),
      Candidate(id: "top-older", parentId: nil, startedAt: 100),
      Candidate(id: "child-old", parentId: "idle-parent", startedAt: 150),
      Candidate(id: "child-new", parentId: "idle-parent", startedAt: 250),
    ]

    // Exact match on an older top-level session beats the newest top-level session.
    let olderRaw = LiveActivitySessionPicker.pickRunning(
      candidates, focusedSessionId: "top-older", id: \.id, parentId: \.parentId, timestamp: \.startedAt)
    let pickedOlder = try #require(olderRaw)
    #expect(pickedOlder.session.id == "top-older")
    #expect(pickedOlder.isFocused)

    // Exact match on a subagent beats top-level sessions.
    let childRaw = LiveActivitySessionPicker.pickRunning(
      candidates, focusedSessionId: "child-old", id: \.id, parentId: \.parentId, timestamp: \.startedAt)
    let pickedChild = try #require(childRaw)
    #expect(pickedChild.session.id == "child-old")
    #expect(pickedChild.isFocused)

    // Focusing an idle parent picks its newest running child.
    let parentChildRaw = LiveActivitySessionPicker.pickRunning(
      candidates, focusedSessionId: "idle-parent", id: \.id, parentId: \.parentId, timestamp: \.startedAt)
    let pickedParentChild = try #require(parentChildRaw)
    #expect(pickedParentChild.session.id == "child-new")
    #expect(pickedParentChild.isFocused)

    // Unrelated or nil focus falls back to the newest top-level session.
    let fallbackIdleRaw = LiveActivitySessionPicker.pickRunning(
      candidates, focusedSessionId: "unrelated", id: \.id, parentId: \.parentId, timestamp: \.startedAt)
    let fallbackIdle = try #require(fallbackIdleRaw)
    #expect(fallbackIdle.session.id == "top-newest")
    #expect(!fallbackIdle.isFocused)

    let fallbackNilRaw = LiveActivitySessionPicker.pickRunning(
      candidates, focusedSessionId: nil, id: \.id, parentId: \.parentId, timestamp: \.startedAt)
    let fallbackNil = try #require(fallbackNilRaw)
    #expect(fallbackNil.session.id == "top-newest")
    #expect(!fallbackNil.isFocused)

    // Same-tier timestamp picker prefers focused session over newer entries.
    let byTimeRaw = LiveActivitySessionPicker.pickByTimestamp(
      candidates, focusedSessionId: "top-older", id: \.id, timestamp: \.startedAt)
    let pickedByTime = try #require(byTimeRaw)
    #expect(pickedByTime.session.id == "top-older")
    #expect(pickedByTime.isFocused)

    // Cross-host arbitration: focused running beats newer unfocused running; higher priority still wins.
    #expect(
      LiveActivitySessionPicker.isPreferred(
        candidatePriority: 3, candidateFocused: true, candidateTimestamp: 100,
        overPriority: 3, currentFocused: false, currentTimestamp: 500))
    #expect(
      !LiveActivitySessionPicker.isPreferred(
        candidatePriority: 3, candidateFocused: false, candidateTimestamp: 500,
        overPriority: 3, currentFocused: true, currentTimestamp: 100))
    #expect(
      LiveActivitySessionPicker.isPreferred(
        candidatePriority: 1, candidateFocused: false, candidateTimestamp: 50,
        overPriority: 3, currentFocused: true, currentTimestamp: 500))
    #expect(
      !LiveActivitySessionPicker.isPreferred(
        candidatePriority: 3, candidateFocused: true, candidateTimestamp: 500,
        overPriority: 1, currentFocused: false, currentTimestamp: 50))
  }

  /// The states of one session as a computer pushes them to an app that registered with version 3.
  @Test func showsPushedBackgroundTasksThenDoneOrRunning() throws {
    let device = NoiseKeyPair()
    let signer = Curve25519.Signing.PrivateKey()
    let hostKey = Data(signer.publicKey.rawRepresentation)
    let id = Relay.hostId(publicKey: hostKey)
    let opener = PushHosts(hosts: [.init(id: id, key: hostKey, appId: "studio", name: "Studio")])
      .opener(deviceKey: device)
    func pushed(_ fields: [String: JSONValue]) throws -> LiveActivityShown {
      var json: [String: JSONValue] = [
        "v": 1, "host": .string(id), "hostName": "Studio", "at": 1_795_800_000_000, "tag": "activity",
        "sessionId": "s-1",
      ]
      json.merge(fields) { _, new in new }
      let sealed = try Self.seal(.object(json), to: device.publicKey, signedBy: signer)
      return LiveActivityShown(try #require(opener.open(sealed)))
    }
    let reply: [String: JSONValue] = [
      "kind": "turn-ended", "title": "Build it", "body": "Started the build", "agentId": "claude-code",
    ]

    let counted = try pushed(reply.merging(["waitsOnBackground": true, "backgroundTasks": 2]) { $1 })
    #expect(counted.kind == .background)
    #expect(counted.facts.backgroundTasks == 2)
    #expect(counted.title == "Build it")
    #expect(counted.text == "Started the build")
    #expect(!counted.facts.redacted)
    #expect(counted.hasContent)

    let uncounted = try pushed(reply.merging(["waitsOnBackground": true]) { $1 })
    #expect(uncounted.kind == .background)
    #expect(uncounted.facts.backgroundTasks == nil)
    #expect(uncounted.hasContent)

    // With details off only the state and the count are sent.
    let hidden = try pushed([
      "kind": "turn-ended", "waitsOnBackground": true, "backgroundTasks": 2, "redacted": true,
    ])
    #expect(hidden.kind == .background)
    #expect(hidden.facts.redacted)
    #expect(hidden.facts.backgroundTasks == 2)
    #expect(hidden.title == nil)
    #expect(hidden.text == nil)
    #expect(hidden.facts.agentId == nil)
    #expect(hidden.hasContent)

    // The last task ended.
    let done = try pushed(reply)
    #expect(done.kind == .ended)
    #expect(done.facts.backgroundTasks == nil)
    #expect(done.hasContent)

    // A task woke the agent instead.
    let woken = try pushed([
      "kind": "running", "title": "Build it", "agentId": "claude-code", "turnStartedAt": 1_795_800_000_000,
      "runningCount": 1,
    ])
    #expect(woken.kind == .running)
    #expect(!woken.facts.waitsOnBackground)
    #expect(woken.hasContent)
  }

  private static func seal(
    _ content: JSONValue, to devicePublicKey: Data, signedBy hostKey: Curve25519.Signing.PrivateKey
  ) throws -> String {
    let body = try JSONEncoder().encode(content)
    let ephemeral = NoiseKeyPair()
    let signed = Push.signedText(device: devicePublicKey, ephemeral: ephemeral.publicKey, body: body)
    let signature = try hostKey.signature(for: signed)
    let remotePub = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: devicePublicKey)
    let shared = try ephemeral.privateKey.sharedSecretFromKeyAgreement(with: remotePub).withUnsafeBytes { Data($0) }
    let (key, nonce) = Push.keys(shared: shared, ephemeral: ephemeral.publicKey, device: devicePublicKey)
    let header = Data([Push.sealVersion]) + ephemeral.publicKey
    let box = try AES.GCM.seal(
      signature + body, using: key, nonce: AES.GCM.Nonce(data: nonce), authenticating: header)
    return (header + box.ciphertext + box.tag).base64URL
  }
}

@Suite struct SessionsWidgetSnapshot {
  @Test func putsWhatWaitsFirstThenWhatRunsAndCapsAtShown() {
    var rows: [SessionsSnapshot.Row] = (1...SessionsSnapshot.shown).map { i in
      .init(hostId: "h", itemId: "run-\(i)", title: "R\(i)", waits: false, since: Double(i) * 1_000)
    }
    rows.append(.init(hostId: "h", itemId: "wait-old", title: "W1", waits: true, since: 500))
    rows.append(.init(hostId: "h", itemId: "wait-new", title: "W2", waits: true, since: 900))
    let snapshot = SessionsSnapshot(needs: 2, running: SessionsSnapshot.shown, rows: rows)
    #expect(snapshot.rows.count == SessionsSnapshot.shown)
    #expect(
      snapshot.rows.prefix(4).map(\.itemId) == [
        "wait-new", "wait-old", "run-\(SessionsSnapshot.shown)", "run-\(SessionsSnapshot.shown - 1)",
      ])
  }

  @Test func tellsATaskFromASessionOfTheSameId() {
    let session = SessionsSnapshot.Row(hostId: "h", itemId: "x", title: "A", waits: true, since: 0)
    let task = SessionsSnapshot.Row(hostId: "h", itemId: "x", isTask: true, title: "A", waits: true, since: 0)
    #expect(session.id != task.id)
  }
}

@Suite struct PlanLimitsWidgetAccount {
  @Test func putsTheChosenAccountFirst() throws {
    let snapshot = UsageSnapshot.sample(now: Date(timeIntervalSince1970: 1_000))
    let last = try #require(snapshot.accounts.last)
    #expect(snapshot.leading(last.key).first == last)
    #expect(snapshot.leading(last.key).count == snapshot.accounts.count)
    // An account no longer in the snapshot leaves the tightest first.
    #expect(snapshot.leading("gone") == snapshot.accounts)
    #expect(snapshot.leading(nil) == snapshot.accounts)
  }

  @Test func resolvesMarkAgentIdFromHarnessIdWithLegacyFallback() throws {
    let json = """
      {
        "id": "work-business",
        "name": "Codex",
        "harnessId": "codex",
        "state": "available",
        "account": { "kind": "account", "label": "ChatGPT", "tier": "Business", "email": "dev@corp.example" },
        "limits": [
          { "window": "five_hour", "label": "5-hour", "usedPercent": 42, "state": "ok", "observedAt": 1000 }
        ]
      }
      """
    let agent = try JSONDecoder().decode(AgentStatus.self, from: Data(json.utf8))
    let snapshot = UsageSnapshot(hosts: [(id: "h1", agents: [agent])], previous: nil, now: 1_000)
    let account = try #require(snapshot.accounts.first)
    #expect(account.harnessId == "codex")
    #expect(account.markAgentId == "codex")

    // Legacy snapshots encoded before `harnessId` existed still decode and fall back to `agentId`.
    let legacyJSON = """
      {
        "accounts": [
          {
            "hostId": "h1",
            "agentId": "codex~business",
            "agentName": "Codex",
            "tier": "Business",
            "limit": { "window": "five_hour", "label": "5-hour", "usedPercent": 30, "state": "ok", "observedAt": 1000 }
          }
        ]
      }
      """
    let decoded = try JSONDecoder().decode(UsageSnapshot.self, from: Data(legacyJSON.utf8))
    let legacyAccount = try #require(decoded.accounts.first)
    #expect(legacyAccount.harnessId == nil)
    #expect(legacyAccount.markAgentId == "codex~business")
  }
}

@Suite struct LiveActivityAnswerFeedbackTests {
  @Test func sendingPhaseDoesNotClaimAnOutcomeYet() {
    let allowOnce = LiveActivityAnswerDisplay.display(for: .allowOnce, phase: .sending)
    #expect(allowOnce.tone == .sending)
    #expect(allowOnce.headingKey == "Allowing…")
    #expect(allowOnce.pillKey == nil)
    #expect(!allowOnce.showsRemainingSubnote)

    let allowOption = LiveActivityAnswerDisplay.display(for: .allowOption, phase: .sending)
    #expect(allowOption.tone == .sending)
    #expect(allowOption.headingKey == "Allowing…")
    #expect(allowOption.pillKey == nil)

    let deny = LiveActivityAnswerDisplay.display(for: .deny, phase: .sending)
    #expect(deny.tone == .sending)
    #expect(deny.headingKey == "Denying…")
    #expect(deny.pillKey == nil)

    let choice = LiveActivityAnswerDisplay.display(for: .questionChoice, phase: .sending)
    #expect(choice.tone == .sending)
    #expect(choice.headingKey == "Sending your answer…")
    #expect(choice.pillKey == nil)

    let reply = LiveActivityAnswerDisplay.display(for: .questionText, phase: .sending)
    #expect(reply.tone == .sending)
    #expect(reply.headingKey == "Sending your answer…")
    #expect(reply.pillKey == nil)
  }

  @Test func acceptedPhaseShowsConfirmedOutcomeAfterHostAccepts() {
    let allowOnce = LiveActivityAnswerDisplay.display(for: .allowOnce, phase: .accepted)
    #expect(allowOnce.tone == .allow && allowOnce.headingKey == "Allowed once" && allowOnce.pillKey == "Sent")
    #expect(allowOnce.showsRemainingSubnote)

    let allowOption = LiveActivityAnswerDisplay.display(for: .allowOption, phase: .accepted)
    #expect(allowOption.tone == .allow && allowOption.headingKey == "Allowed" && allowOption.pillKey == "Sent")

    let deny = LiveActivityAnswerDisplay.display(for: .deny, phase: .accepted)
    #expect(deny.tone == .deny && deny.headingKey == "Denied" && deny.pillKey == "Sent")

    let choice = LiveActivityAnswerDisplay.display(for: .questionChoice, phase: .accepted)
    #expect(choice.tone == .option && choice.headingKey == "Choice sent" && choice.pillKey == "Sent")

    let reply = LiveActivityAnswerDisplay.display(for: .questionText, phase: .accepted)
    #expect(reply.tone == .option && reply.headingKey == "Answer sent" && reply.pillKey == "Sent")
  }

  @Test func gonePhaseSaysAlreadyAnsweredOrWithdrawnAndNotifiesNotificationButtons() {
    for action in [
      LiveActivityAnswerAction.allowOnce, .allowOption, .deny, .questionChoice, .questionText,
    ] {
      let gone = LiveActivityAnswerDisplay.display(for: action, phase: .gone)
      #expect(gone.tone == .gone)
      #expect(gone.headingKey == "Already answered or withdrawn")
      #expect(gone.pillKey == nil)
      #expect(!gone.showsRemainingSubnote)
    }

    #expect(LiveActivityAnswerDisplay.shouldNotifyGone(fromNotification: true, hadActiveLiveActivity: true))
    #expect(LiveActivityAnswerDisplay.shouldNotifyGone(fromNotification: true, hadActiveLiveActivity: false))
    #expect(LiveActivityAnswerDisplay.shouldNotifyGone(fromNotification: false, hadActiveLiveActivity: false))
    #expect(!LiveActivityAnswerDisplay.shouldNotifyGone(fromNotification: false, hadActiveLiveActivity: true))
  }

  @Test func detectsGoneRequestErrorsAndParsesFeedbackTones() throws {
    #expect(HostRequestError(code: "not_found", message: "").isRequestGone)
    #expect(HostRequestError(code: "not_found", message: "", reason: "already_answered").isRequestGone)
    #expect(HostRequestError(code: "conflict", message: "", reason: "already_answered").isRequestGone)
    #expect(!HostRequestError(code: "internal", message: "boom").isRequestGone)
    #expect(!HostRequestError(code: "timeout", message: "").isRequestGone)

    for (raw, expected) in [
      ("sending", LiveActivityFeedbackTone.sending),
      ("allow", .allow),
      ("deny", .deny),
      ("option", .option),
      ("gone", .gone),
    ] {
      let payload = try #require(
        content(["kind": "feedback", "tone": .string(raw), "title": "Status"]))
      let shown = LiveActivityShown(payload)
      #expect(shown.kind == .feedback)
      #expect(shown.resolvedFeedbackTone == expected)
    }
  }
}

@Suite struct LiveActivityCommandFitTests {
  private func waiting(
    actionKind: String?,
    title: String? = "Deploy",
    ask: String? = nil,
    body: String?,
    caution: String? = nil,
    risk: String? = nil,
    diffAdded: Int? = nil,
    diffRemoved: Int? = nil,
    requireFaceIDToAllow: Bool = false
  ) throws -> LiveActivityShown {
    var fields: [String: JSONValue] = [
      "kind": "waiting",
      "count": 1,
      "sessionId": "s-1",
      "requestId": "req-1",
    ]
    if let title { fields["title"] = .string(title) }
    if let actionKind { fields["actionKind"] = .string(actionKind) }
    if let ask { fields["ask"] = .string(ask) }
    if let body { fields["body"] = .string(body) }
    if let caution { fields["caution"] = .string(caution) }
    if let risk { fields["risk"] = .string(risk) }
    if let diffAdded { fields["diffAdded"] = .int(diffAdded) }
    if let diffRemoved { fields["diffRemoved"] = .int(diffRemoved) }
    if requireFaceIDToAllow {
      fields["requireFaceIDToAllow"] = .bool(true)
      fields["denyOnly"] = ["optionId": "deny", "label": "Deny"]
    } else {
      fields["actions"] = [
        "allow": ["optionId": "allow", "label": "Allow once"],
        "deny": ["optionId": "deny", "label": "Deny"],
      ]
    }
    return LiveActivityShown(try #require(content(fields)))
  }

  @Test(arguments: ["execute", "edit"])
  func missingBodyNeverOffersAllowOnLockScreenOrIsland(actionKind: String) throws {
    for requireFaceID in [false, true] {
      let shown = try waiting(actionKind: actionKind, body: nil, requireFaceIDToAllow: requireFaceID)
      let heading = shown.requestHeading()
      #expect(shown.requestCommand(heading: heading) == nil)
      for inIsland in [false, true] {
        #expect(!shown.commandFit(heading: heading, inIsland: inIsland).fitsWhole)
        #expect(!shown.isShownWhole(heading: heading, inIsland: inIsland))
        #expect(shown.primaryAction(heading: heading, inIsland: inIsland) == .open)
      }
    }
  }

  @Test func bodyMatchingHeadingNeverOffersAllowOnLockScreenOrIsland() throws {
    let cases: [(actionKind: String, ask: String?, body: String)] = [
      ("execute", nil, "Run a command"),
      ("execute", "Run npm test", "Run npm test"),
      ("edit", nil, "Change a file"),
      ("edit", "Sources/App.swift", "Sources/App.swift"),
    ]
    for item in cases {
      for requireFaceID in [false, true] {
        let shown = try waiting(
          actionKind: item.actionKind, ask: item.ask, body: item.body, requireFaceIDToAllow: requireFaceID)
        let heading = shown.requestHeading()
        #expect(shown.requestCommand(heading: heading) == nil)
        for inIsland in [false, true] {
          #expect(!shown.commandFit(heading: heading, inIsland: inIsland).fitsWhole)
          #expect(shown.primaryAction(heading: heading, inIsland: inIsland) == .open)
        }
      }
    }
  }

  @Test func bodyThatFitsOffersAllowAndRespectsFaceID() throws {
    // Short command fits on both Lock Screen (1 line) and expanded Dynamic Island.
    for (actionKind, body) in [("execute", "Run npm test"), ("edit", "Edit Sources/App/Main.swift")] {
      let direct = try waiting(actionKind: actionKind, body: body, requireFaceIDToAllow: false)
      let faceID = try waiting(actionKind: actionKind, body: body, requireFaceIDToAllow: true)
      for inIsland in [false, true] {
        #expect(direct.isShownWhole(heading: direct.requestHeading(), inIsland: inIsland))
        #expect(direct.primaryAction(heading: direct.requestHeading(), inIsland: inIsland) == .allowOnce)
        #expect(faceID.isShownWhole(heading: faceID.requestHeading(), inIsland: inIsland))
        #expect(faceID.primaryAction(heading: faceID.requestHeading(), inIsland: inIsland) == .allowOnceWithFaceID)
      }
    }

    // 60-character command fits across two lines in the expanded island without caution, but not on
    // the 1-line Lock Screen card or in the island when a caution line restricts it to 1 line.
    let sixty = "Run cp -R build/web ../shop-live/public --remove-destination -v2"
    for requireFaceID in [false, true] {
      let expectedWhenFits: LiveActivityPrimaryAction = requireFaceID ? .allowOnceWithFaceID : .allowOnce
      let clear = try waiting(actionKind: "execute", body: sixty, requireFaceIDToAllow: requireFaceID)
      let heading = clear.requestHeading()
      #expect(!clear.isShownWhole(heading: heading, inIsland: false))
      #expect(clear.primaryAction(heading: heading, inIsland: false) == .open)
      let islandFit = clear.commandFit(heading: heading, inIsland: true)
      #expect(islandFit.fitsWhole && islandFit.lines == 2)
      #expect(clear.primaryAction(heading: heading, inIsland: true) == expectedWhenFits)

      let cautioned = try waiting(
        actionKind: "execute", body: sixty, caution: "Everyone in the repository will see it",
        requireFaceIDToAllow: requireFaceID)
      #expect(!cautioned.isShownWhole(heading: cautioned.requestHeading(), inIsland: true))
      #expect(cautioned.primaryAction(heading: cautioned.requestHeading(), inIsland: true) == .open)
    }
  }

  @Test func bodyThatDoesNotFitOffersOpenOnly() throws {
    let unallowable = [
      "Run " + String(repeating: "a", count: AskedSubject.lineLength + 1),
      "Run npm test && rm -rf build",
      "Run npm test\necho done",
      "Run rm \u{202E}txt.sh",
      "Run    ",
    ]
    for body in unallowable {
      for requireFaceID in [false, true] {
        let shown = try waiting(actionKind: "execute", body: body, requireFaceIDToAllow: requireFaceID)
        let heading = shown.requestHeading()
        for inIsland in [false, true] {
          #expect(!shown.isShownWhole(heading: heading, inIsland: inIsland), "\(body.debugDescription)")
          #expect(shown.primaryAction(heading: heading, inIsland: inIsland) == .open, "\(body.debugDescription)")
        }
      }
    }
  }

  @Test func nonCodeRequestsStillCountAsWholeEvenWithoutBody() throws {
    for actionKind in [nil, "review"] as [String?] {
      for body in [nil, "Let Dev change habits-web?"] as [String?] {
        let direct = try waiting(
          actionKind: actionKind, ask: "Let Dev change habits-web?", body: body, requireFaceIDToAllow: false)
        let faceID = try waiting(
          actionKind: actionKind, ask: "Let Dev change habits-web?", body: body, requireFaceIDToAllow: true)
        for inIsland in [false, true] {
          #expect(direct.isShownWhole(heading: direct.requestHeading(), inIsland: inIsland))
          #expect(direct.primaryAction(heading: direct.requestHeading(), inIsland: inIsland) == .allowOnce)
          #expect(faceID.isShownWhole(heading: faceID.requestHeading(), inIsland: inIsland))
          #expect(faceID.primaryAction(heading: faceID.requestHeading(), inIsland: inIsland) == .allowOnceWithFaceID)
        }
      }
    }
  }

  @Test func destructiveRequestsAlwaysOpenEvenWithFaceIDAndShortCommand() throws {
    for requireFaceID in [false, true] {
      let shown = try waiting(
        actionKind: "execute", body: "Run rm -rf tmp", risk: "destructive", requireFaceIDToAllow: requireFaceID)
      for inIsland in [false, true] {
        #expect(shown.primaryAction(heading: shown.requestHeading(), inIsland: inIsland) == .open)
      }
    }
  }

  @Test func homeWidgetInlineNoticeFollowsSameCompletenessRule() {
    func row(
      isCommand: Bool? = true, isFile: Bool? = nil, ask: String? = nil, line: String?, destructive: Bool? = nil
    ) -> SessionsSnapshot.Row {
      var item = SessionsSnapshot.Row(
        hostId: "h1", itemId: "s1", title: "Deploy", agentId: "claude-code", waits: true,
        line: line, since: 1000, hostName: "MacBook Pro", platform: "macOS", isCommand: isCommand,
        signingHostId: hostId, requestId: "req-1", allowOptionId: "allow", denyOptionId: "deny")
      item.isFile = isFile
      item.ask = ask
      item.destructive = destructive
      return item
    }

    // Missing command or command matching heading never offers Allow.
    #expect(row(line: nil).inlineNotice == nil)
    #expect(row(line: "   ").inlineNotice == nil)
    #expect(row(ask: "npm test", line: "npm test").inlineNotice == nil)
    #expect(row(line: "Run a command").inlineNotice == nil)
    #expect(row(line: "npm test && rm -rf tmp").inlineNotice == nil)
    #expect(row(line: "npm test", destructive: true).inlineNotice == nil)

    // File requests follow the same rule when the path is missing or hidden behind the heading.
    #expect(row(isCommand: false, isFile: true, ask: "Change a file", line: nil).inlineNotice == nil)
    #expect(row(isCommand: false, isFile: true, ask: "Change a file", line: "Change a file").inlineNotice == nil)
    #expect(row(isCommand: false, isFile: true, ask: "Change a file", line: "App/Main.swift").inlineNotice != nil)

    // Non-code Bot approvals still offer Allow.
    let botApproval = row(
      isCommand: nil, isFile: nil, ask: "Let Dev change habits-web?", line: "Let Dev change habits-web?")
    #expect(botApproval.inlineNotice?.allow == "allow")

    // Slot-aware widget fit: short commands fit everywhere, while 60-character commands only allow
    // in multi-line widget slots and fall back to Open on 1-line slots.
    let push = row(line: "git push -u origin fix/streak-reset")
    #expect(
      push.inlineNotice(
        heading: push.requestHeading(), maxLines: 1, availableWidth: AskedSubject.CardCommandFit.widgetRequestBoxWidth)
        != nil)
    #expect(
      push.inlineNotice(
        heading: push.requestHeading(), maxLines: 1, availableWidth: AskedSubject.CardCommandFit.widgetMediumWidth)
        != nil)

    let sixty = row(line: "cp -R build/web ../shop-live/public --remove-destination -v2")
    #expect(
      sixty.inlineNotice(
        heading: sixty.requestHeading(), maxLines: 1, availableWidth: AskedSubject.CardCommandFit.widgetRequestBoxWidth)
        == nil)
    #expect(
      sixty.inlineNotice(
        heading: sixty.requestHeading(), maxLines: 1, availableWidth: AskedSubject.CardCommandFit.widgetMediumWidth)
        == nil)
    #expect(
      sixty.inlineNotice(
        heading: sixty.requestHeading(), maxLines: 2, availableWidth: AskedSubject.CardCommandFit.widgetBotLargeWidth)
        != nil)
    #expect(
      sixty.inlineNotice(
        heading: sixty.requestHeading(), maxLines: 3, availableWidth: AskedSubject.CardCommandFit.widgetBotMediumWidth)
        != nil)
  }
}
