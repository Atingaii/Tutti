import Foundation
import Testing

@testable import KettuKit

// Which turns of a thread are made again when it changes, and that what is kept is what a whole
// read would make.

private let session: JSONObject = [
  "id": "s1", "agentId": "fake-agent", "projectPath": "/tmp/project", "acpSessionId": "acp-1", "status": "running",
  "title": nil, "config": [], "commands": [], "usage": nil, "error": nil, "turnStartedAt": nil, "turnStartUsed": nil,
  "createdAt": 1, "updatedAt": 1, "parentId": nil, "origin": "user", "subagent": nil, "routine": nil, "queue": [],
  "queuePaused": false,
]

private func user(_ id: String) -> JSONObject {
  ["kind": "user", "id": .string(id), "content": [["type": "text", "text": "Hi"]]]
}

private func agent(_ id: String) -> JSONObject {
  ["kind": "agent", "id": .string(id), "markdown": "Hel", "attachments": [], "streaming": true]
}

/// The turns each make made, by the id of their first entry.
private final class Made {
  var turns: [String] = []
}

private func turns(_ made: Made) -> ThreadTurns<String, Int> {
  ThreadTurns(
    starts: { entry in
      if case .user(let user) = entry { user.approval != true } else { false }
    },
    make: { entries in
      made.turns.append(entries.first?.id ?? "")
      return (entries.map(\.id), entries.count)
    })
}

/// What a whole read of the thread makes, to compare with what was kept.
private func whole(_ thread: ThreadState) -> (rows: [String], turns: [Range<Int>]) {
  var fresh = turns(Made())
  fresh.read(thread)
  return (fresh.rows, fresh.turns.map(\.entries))
}

@Suite struct ThreadTurnsKept {
  @Test func makesAgainOnlyTheTurnsAChangeIsIn() throws {
    var thread = try ThreadState(
      snapshot: SessionSnapshot(
        session: session, entries: [user("u1"), agent("a1"), agent("a2"), user("u2"), agent("a3")], seq: 0))
    let made = Made()
    var kept = turns(made)
    let first = kept.read(thread)
    #expect(first)
    #expect(made.turns == ["u1", "u2"])

    func apply(_ patches: [Patch], changed: [String], makes: [String]) throws {
      made.turns = []
      try thread.apply(patches)
      let updated = kept.update(thread, changed: changed)
      #expect(updated)
      #expect(made.turns == makes)
      #expect(kept.rows == whole(thread).rows)
      #expect(kept.turns.map(\.entries) == whole(thread).turns)
      #expect(kept.entries == thread.entries)
    }
    // A reply written in the running turn.
    try apply([.entryAppendText(id: "a3", text: "lo")], changed: ["a3"], makes: ["u2"])
    // A step added to it.
    try apply([.entryAdd(agent("a4"))], changed: ["a4"], makes: ["u2"])
    // A message of the user's starts a turn after it.
    try apply([.entryAdd(user("u3")), .entryAdd(agent("a5"))], changed: ["u3", "a5"], makes: ["u2", "u3"])
    // An entry of a finished turn changes.
    try apply([.entryUpdate(id: "a1", changes: ["streaming": false])], changed: ["a1"], makes: ["u1"])
    // A message that turns out to be a card's answer no longer starts a turn: its turn joins the one before.
    try apply([.entryUpdate(id: "u2", changes: ["approval": true])], changed: ["u2"], makes: ["u1", "u3"])
    // A patch that changes nothing makes nothing.
    made.turns = []
    try thread.apply([.entryUpdate(id: "a5", changes: ["streaming": true])])
    let unchanged = kept.update(thread, changed: ["a5"])
    #expect(!unchanged)
    #expect(made.turns.isEmpty)
  }

  @Test func keepsTheTurnsAWholeReadFindsUnchanged() throws {
    var thread = try ThreadState(
      snapshot: SessionSnapshot(session: session, entries: [agent("a2"), user("u2"), agent("a3")], seq: 0, older: 2))
    let made = Made()
    var kept = turns(made)
    kept.read(thread)
    #expect(made.turns == ["a2", "u2"])
    made.turns = []
    // An earlier page: the turn it ends is whole now, and the turn after it is kept.
    thread.prepend([user("u1"), agent("a1")])
    let prepended = kept.read(thread)
    #expect(prepended)
    #expect(made.turns == ["u1"])
    #expect(kept.rows == ["u1", "a1", "a2", "u2", "a3"])
    #expect(kept.turns.map(\.entries) == [0..<3, 3..<5])
    let again = kept.read(thread)
    #expect(!again)
  }
}

/// Turns that make their facts alone, each recorded by the id of its first entry beside the turns
/// whose rows are made.
private func waitingTurns(_ made: Made, facts: Made) -> ThreadTurns<String, Int> {
  ThreadTurns(
    starts: { entry in
      if case .user(let user) = entry { user.approval != true } else { false }
    },
    make: { entries in
      made.turns.append(entries.first?.id ?? "")
      return (entries.map(\.id), entries.count)
    },
    facts: { entries in
      facts.turns.append(entries.first?.id ?? "")
      return entries.count
    })
}

@Suite struct ThreadTurnsWaiting {
  private let thread: ThreadState

  init() throws {
    thread = try ThreadState(
      snapshot: SessionSnapshot(
        session: session,
        entries: [user("u1"), agent("a1"), agent("a2"), user("u2"), agent("a3"), user("u3"), agent("a4")], seq: 0))
  }

  @Test func makesTheRowsOfTheLatestTurnsAndTheFactsOfAll() {
    let made = Made()
    let facts = Made()
    var kept = waitingTurns(made, facts: facts)
    let read = kept.read(thread, rowsForLast: 2)
    #expect(read)
    #expect(made.turns == ["u3"])
    #expect(facts.turns == ["u1", "u2"])
    #expect(kept.waiting == 2)
    #expect(kept.rows == ["u3", "a4"])
    #expect(kept.entries == thread.entries)
    #expect(kept.turns.map(\.facts) == [3, 2, 2])
    #expect(kept.turns.map(\.rows) == [0..<0, 0..<0, 0..<2])

    // The latest turn waiting, then the rest, each put before the rows there.
    kept.makeRows(turns: 1)
    #expect(made.turns == ["u3", "u2"])
    #expect(kept.waiting == 1)
    #expect(kept.rows == ["u2", "a3", "u3", "a4"])
    #expect(kept.turns.map(\.rows) == [0..<0, 0..<2, 2..<4])
    kept.makeRows()
    #expect(made.turns == ["u3", "u2", "u1"])
    #expect(kept.waiting == 0)
    #expect(kept.rows == whole(thread).rows)
    #expect(kept.turns.map(\.entries) == whole(thread).turns)
    #expect(kept.turns.map(\.rows) == [0..<3, 3..<5, 5..<7])
  }

  @Test func makesTheRowsStillWaitingOnAWholeRead() {
    let made = Made()
    var kept = waitingTurns(made, facts: Made())
    kept.read(thread, rowsForLast: 1)
    made.turns = []
    let read = kept.read(thread)
    #expect(read)
    #expect(made.turns == ["u1", "u2"])
    #expect(kept.waiting == 0)
    #expect(kept.rows == whole(thread).rows)
    let again = kept.read(thread)
    #expect(!again)
  }

  @Test func keepsTheRowsMadeWhenALaterPageReplacesTheThread() throws {
    let made = Made()
    var kept = waitingTurns(made, facts: Made())
    kept.read(thread, rowsForLast: 2)
    made.turns = []
    // The host's latest page: the turn that waited is made, the one with rows kept.
    let page = try ThreadState(
      snapshot: SessionSnapshot(session: session, entries: [user("u2"), agent("a3"), user("u3"), agent("a4")], seq: 0))
    let read = kept.read(page)
    #expect(read)
    #expect(made.turns == ["u2"])
    #expect(kept.waiting == 0)
    #expect(kept.rows == ["u2", "a3", "u3", "a4"])
  }

  @Test func keepsWaitingTurnsUnbuiltDuringBatch() throws {
    var changed = thread
    let made = Made()
    let facts = Made()
    var kept = waitingTurns(made, facts: facts)
    kept.read(changed, rowsForLast: 2)
    made.turns = []
    facts.turns = []
    try changed.apply([.entryAppendText(id: "a4", text: "lo")])
    let updated = kept.update(changed, changed: ["a4"])
    #expect(updated)
    #expect(made.turns == ["u3"])
    #expect(facts.turns.isEmpty)
    #expect(kept.waiting == 2)
    #expect(kept.rows == ["u3", "a4"])
    #expect(kept.entries == changed.entries)

    kept.makeRows(turns: 1)
    #expect(kept.waiting == 1)
    #expect(kept.rows == ["u2", "a3", "u3", "a4"])
    kept.makeRows()
    #expect(kept.waiting == 0)
    #expect(kept.rows == whole(changed).rows)
    #expect(kept.turns.map(\.entries) == whole(changed).turns)
  }

  @Test func updatesFactsWithoutBuildingRowsWhenWaitingTurnChanges() throws {
    var changed = thread
    let made = Made()
    let facts = Made()
    var kept = waitingTurns(made, facts: facts)
    kept.read(changed, rowsForLast: 2)
    made.turns = []
    facts.turns = []

    try changed.apply([.entryUpdate(id: "a1", changes: ["streaming": false])])
    let updated = kept.update(changed, changed: ["a1"])
    #expect(updated)
    #expect(made.turns.isEmpty)
    #expect(facts.turns == ["u1"])
    #expect(kept.waiting == 2)
    #expect(kept.rows == ["u3", "a4"])
    #expect(kept.entries == changed.entries)

    kept.makeRows()
    #expect(kept.waiting == 0)
    #expect(kept.rows == whole(changed).rows)
    #expect(kept.turns.map(\.entries) == whole(changed).turns)
  }

  @Test func appendsNewTurnWithoutBuildingWaitingTurns() throws {
    var changed = thread
    let made = Made()
    let facts = Made()
    var kept = waitingTurns(made, facts: facts)
    kept.read(changed, rowsForLast: 2)
    made.turns = []
    facts.turns = []

    try changed.apply([.entryAdd(user("u4")), .entryAdd(agent("a5"))])
    let updated = kept.update(changed, changed: ["u4", "a5"])
    #expect(updated)
    #expect(made.turns == ["u3", "u4"])
    #expect(facts.turns.isEmpty)
    #expect(kept.waiting == 2)
    #expect(kept.rows == ["u3", "a4", "u4", "a5"])
    #expect(kept.entries == changed.entries)

    kept.makeRows()
    #expect(kept.waiting == 0)
    #expect(kept.rows == whole(changed).rows)
    #expect(kept.turns.map(\.entries) == whole(changed).turns)
  }

  @Test func resplitsAffectedWaitingTurnWhenStartBoundaryChanges() throws {
    var changed = thread
    let made = Made()
    let facts = Made()
    var kept = waitingTurns(made, facts: facts)
    kept.read(changed, rowsForLast: 2)
    made.turns = []
    facts.turns = []

    // Flipping `u3` to non-starting merges it into waiting turn `u2` while leaving `u1` waiting.
    try changed.apply([.entryUpdate(id: "u3", changes: ["approval": true])])
    let updated = kept.update(changed, changed: ["u3"])
    #expect(updated)
    #expect(kept.waiting == 1)
    #expect(made.turns == ["u2"])
    #expect(kept.rows == ["u2", "a3", "u3", "a4"])

    kept.makeRows()
    #expect(kept.waiting == 0)
    #expect(kept.rows == whole(changed).rows)
    #expect(kept.turns.map(\.entries) == whole(changed).turns)
  }

  @Test func updatesLastTurnRunStateWithoutBuildingWaitingTurns() throws {
    var changed = try ThreadState(
      snapshot: SessionSnapshot(
        session: session,
        entries: [
          user("u1"), settledAgent("a1"), turnEnd("e1"),
          user("u2"), settledAgent("a2"), turnEnd("e2"),
          user("u3"), settledAgent("a3"), turnEnd("e3"),
        ],
        seq: 0))
    let made = Made()
    let facts = Made()
    var kept = ThreadTurns<String, Int>(
      starts: { entry in
        if case .user(let user) = entry { user.approval != true } else { false }
      },
      make: { entries, runState in
        made.turns.append(entries.first?.id ?? "")
        let closed = TurnSettlement.allowsClosingItems(in: entries, runState: runState)
        return (entries.map(\.id) + (closed ? ["closing:\(entries.first?.id ?? "")"] : []), entries.count)
      },
      facts: { entries in
        facts.turns.append(entries.first?.id ?? "")
        return entries.count
      })

    kept.read(changed, rowsForLast: 3, lastTurnRunState: .running)
    #expect(kept.waiting == 2)
    #expect(made.turns == ["u3"])
    #expect(!kept.rows.contains("closing:u3"))

    made.turns = []
    facts.turns = []
    try changed.apply([.sessionUpdate(["status": "ready"])])
    let updated = kept.update(changed, changed: [], lastTurnRunState: .idle)
    #expect(updated)
    #expect(made.turns == ["u3"])
    #expect(facts.turns.isEmpty)
    #expect(kept.waiting == 2)
    #expect(kept.rows.contains("closing:u3"))
  }
}

private func tool(
  _ id: String,
  kind: String = "read",
  status: String = "completed",
  permission: JSONValue = .null
) -> JSONObject {
  [
    "kind": "tool", "id": .string(id), "title": "Step", "toolKind": .string(kind),
    "status": .string(status), "content": [], "locations": [],
    "permission": permission, "permissionResult": .null,
  ]
}

private func turnEnd(_ id: String, durationMs: Double = 12_000, stopReason: String = "end_turn") -> JSONObject {
  ["kind": "turn_end", "id": .string(id), "stopReason": .string(stopReason), "durationMs": .double(durationMs)]
}

private func settledAgent(_ id: String, streaming: Bool = false) -> JSONObject {
  ["kind": "agent", "id": .string(id), "markdown": "Reply", "attachments": [], "streaming": .bool(streaming)]
}

private func thought(_ id: String, streaming: Bool = false) -> JSONObject {
  ["kind": "thought", "id": .string(id), "markdown": "Thinking", "streaming": .bool(streaming)]
}

private func notice(_ id: String) -> JSONObject {
  ["kind": "notice", "id": .string(id), "severity": "info", "title": "Info"]
}

private func entriesOf(_ raw: [JSONObject], sessionOverride: JSONObject? = nil) throws -> [ThreadEntry] {
  try ThreadState(
    snapshot: SessionSnapshot(session: sessionOverride ?? session, entries: raw, seq: 0)
  ).entries
}

@Suite struct TurnSettlementTests {
  @Test func defersClosingItemsWhileTurnIsActivelyRunningAfterMidTurnEnd() throws {
    // 复现核心场景：中途发出 turn_end 后紧接着继续执行工具调用，会话仍在活跃运行。
    let entries = try entriesOf([
      user("u1"),
      tool("t1", kind: "edit", status: "completed"),
      settledAgent("a1"),
      turnEnd("e1", durationMs: 416_000),
      tool("t2", kind: "read", status: "completed"),
    ])
    #expect(!TurnSettlement.allowsClosingItems(in: entries[...], runState: .running))
  }

  @Test func defersClosingItemsRightAfterWakeupBeforeNextToolArrives() throws {
    let entries = try entriesOf([
      user("u1"),
      tool("t1", kind: "edit", status: "completed"),
      settledAgent("a1"),
      turnEnd("e1", durationMs: 416_000),
    ])
    #expect(!TurnSettlement.allowsClosingItems(in: entries[...], runState: .running))
    // 真正停下（idle 或无续跑条目的 waitingBackground）才允许展示收尾项。
    #expect(TurnSettlement.allowsClosingItems(in: entries[...], runState: .waitingBackground))
    #expect(TurnSettlement.allowsClosingItems(in: entries[...], runState: .idle))
  }

  @Test func defersClosingItemsDuringWaitingBackgroundWhenContinuationFollowsTurnEnd() throws {
    let entries = try entriesOf([
      user("u1"),
      tool("t1", kind: "edit", status: "completed"),
      settledAgent("a1"),
      turnEnd("e1", durationMs: 416_000),
      tool("t2", kind: "read", status: "completed"),
    ])
    #expect(!TurnSettlement.allowsClosingItems(in: entries[...], runState: .waitingBackground))
  }

  @Test func allowsClosingItemsOnceFinalTurnEndArrivesAndTurnStops() throws {
    let entries = try entriesOf([
      user("u1"),
      tool("t1", kind: "edit", status: "completed"),
      settledAgent("a1"),
      turnEnd("e1", durationMs: 416_000),
      tool("t2", kind: "read", status: "completed"),
      settledAgent("a2"),
      turnEnd("e2", durationMs: 25_000),
      notice("n1"),
    ])
    #expect(TurnSettlement.allowsClosingItems(in: entries[...], runState: .idle))
    #expect(TurnSettlement.allowsClosingItems(in: entries[...], runState: .waitingBackground))
    #expect(!TurnSettlement.allowsClosingItems(in: entries[...], runState: .running))
  }

  @Test func defersClosingItemsWhenOngoingToolOrStreamingFollowsLastTurnEnd() throws {
    let activeTool = try entriesOf([
      user("u1"),
      settledAgent("a1"),
      turnEnd("e1"),
      tool("t2", kind: "read", status: "in_progress"),
    ])
    #expect(!TurnSettlement.allowsClosingItems(in: activeTool[...], runState: .idle))

    let streamingReply = try entriesOf([
      user("u1"),
      settledAgent("a1"),
      turnEnd("e1"),
      settledAgent("a2", streaming: true),
    ])
    #expect(!TurnSettlement.allowsClosingItems(in: streamingReply[...], runState: .idle))

    let streamingThought = try entriesOf([
      user("u1"),
      settledAgent("a1"),
      turnEnd("e1"),
      thought("h1", streaming: true),
    ])
    #expect(!TurnSettlement.allowsClosingItems(in: streamingThought[...], runState: .idle))
  }

  @Test func decodesSessionWaitingBackgroundAndDerivesRunState() throws {
    var runningJSON = session
    runningJSON["status"] = "running"
    let runningView: SessionView = try JSONValue.object(runningJSON).decode()
    #expect(runningView.isActivelyRunning)
    #expect(!runningView.isWaitingBackground)
    #expect(runningView.turnRunState == .running)

    var waitingJSON = session
    waitingJSON["status"] = "running"
    waitingJSON["waitingBackground"] = true
    let waitingView: SessionView = try JSONValue.object(waitingJSON).decode()
    #expect(!waitingView.isActivelyRunning)
    #expect(waitingView.isWaitingBackground)
    #expect(waitingView.turnRunState == .waitingBackground)

    var permissionJSON = session
    permissionJSON["status"] = "awaiting_permission"
    permissionJSON["waitingBackground"] = true
    let permissionView: SessionView = try JSONValue.object(permissionJSON).decode()
    #expect(permissionView.isActivelyRunning)
    #expect(!permissionView.isWaitingBackground)
    #expect(permissionView.turnRunState == .running)

    var readyJSON = session
    readyJSON["status"] = "ready"
    let readyView: SessionView = try JSONValue.object(readyJSON).decode()
    #expect(!readyView.isActivelyRunning)
    #expect(!readyView.isWaitingBackground)
    #expect(readyView.turnRunState == .idle)
  }
}

@Suite struct ThreadTurnsRunStateTests {
  private func runStateTurns(_ made: Made) -> ThreadTurns<String, Int> {
    ThreadTurns(
      starts: { entry in
        if case .user(let user) = entry { user.approval != true } else { false }
      },
      make: { entries, runState in
        made.turns.append(entries.first?.id ?? "")
        let closed = TurnSettlement.allowsClosingItems(in: entries, runState: runState)
        let rows = entries.map(\.id) + (closed ? ["closing:\(entries.first?.id ?? "")"] : [])
        return (rows, entries.count)
      })
  }

  @Test func remakesOnlyLastTurnWhenRunStateTransitionsWithoutEntryChanges() throws {
    var thread = try ThreadState(
      snapshot: SessionSnapshot(
        session: session,
        entries: [user("u1"), settledAgent("a1"), turnEnd("e1"), user("u2"), settledAgent("a2"), turnEnd("e2")],
        seq: 0))
    let made = Made()
    var kept = runStateTurns(made)

    // 初始：Turn 0 为历史回合（允许收尾），Turn 1 仍在活跃运行（延后收尾）。
    let initialRead = kept.read(thread, lastTurnRunState: .running)
    #expect(initialRead)
    #expect(made.turns == ["u1", "u2"])
    #expect(kept.rows.contains("closing:u1"))
    #expect(!kept.rows.contains("closing:u2"))

    // 仅 session.update 将状态切为 ready（无 entry 变更）：只重建 Turn 1，并立即产出收尾项。
    made.turns = []
    try thread.apply([.sessionUpdate(["status": "ready"])])
    let toReady = kept.update(thread, changed: [], lastTurnRunState: thread.session.turnRunState)
    #expect(toReady)
    #expect(made.turns == ["u2"])
    #expect(kept.rows.contains("closing:u1"))
    #expect(kept.rows.contains("closing:u2"))

    // 状态不变且无条目变化时不重复重建。
    made.turns = []
    let unchanged = kept.update(thread, changed: [], lastTurnRunState: .idle)
    #expect(!unchanged)
    #expect(made.turns.isEmpty)

    // 后台任务唤醒再次进入活跃运行态：只重建末尾回合，立即隐藏中途收尾项。
    made.turns = []
    try thread.apply([.sessionUpdate(["status": "running", "waitingBackground": false])])
    let resumed = kept.update(thread, changed: [], lastTurnRunState: thread.session.turnRunState)
    #expect(resumed)
    #expect(made.turns == ["u2"])
    #expect(kept.rows.contains("closing:u1"))
    #expect(!kept.rows.contains("closing:u2"))
  }

  @Test func settlesPreviousLastTurnWhenNextUserMessageStarts() throws {
    var thread = try ThreadState(
      snapshot: SessionSnapshot(
        session: session,
        entries: [user("u1"), settledAgent("a1"), turnEnd("e1")],
        seq: 0))
    let made = Made()
    var kept = runStateTurns(made)
    let firstRead = kept.read(thread, lastTurnRunState: .running)
    #expect(firstRead)
    #expect(!kept.rows.contains("closing:u1"))

    // 新用户消息到达：Turn 0 变为历史回合（idle）立刻补齐收尾项，Turn 1 进入 running。
    made.turns = []
    try thread.apply([.entryAdd(user("u2")), .entryAdd(settledAgent("a2")), .entryAdd(turnEnd("e2"))])
    let updated = kept.update(thread, changed: ["u2", "a2", "e2"], lastTurnRunState: .running)
    #expect(updated)
    #expect(kept.rows.contains("closing:u1"))
    #expect(!kept.rows.contains("closing:u2"))
  }

  @Test func wholeReadInvalidatesCachedLastTurnWhenOnlyRunStateChanges() throws {
    let thread = try ThreadState(
      snapshot: SessionSnapshot(
        session: session,
        entries: [user("u1"), settledAgent("a1"), turnEnd("e1"), user("u2"), settledAgent("a2"), turnEnd("e2")],
        seq: 0))
    let made = Made()
    var kept = runStateTurns(made)
    let firstRead = kept.read(thread, lastTurnRunState: .running)
    #expect(firstRead)
    #expect(!kept.rows.contains("closing:u2"))

    made.turns = []
    let secondRead = kept.read(thread, lastTurnRunState: .idle)
    #expect(secondRead)
    #expect(made.turns == ["u2"])
    #expect(kept.rows.contains("closing:u2"))
  }
}
