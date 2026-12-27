import Foundation
import Testing

@testable import KettuKit

// The desktop renderer's patch rules, so a device's copy never drifts from a window's.

private let session: JSONObject = [
  "id": "s1", "agentId": "fake-agent", "projectPath": "/tmp/project", "acpSessionId": "acp-1", "status": "ready",
  "title": nil, "config": [], "commands": [], "usage": nil, "error": nil, "turnStartedAt": nil, "turnStartUsed": nil,
  "createdAt": 1, "updatedAt": 1, "parentId": nil, "origin": "user", "subagent": nil, "routine": nil, "queue": [],
  "queuePaused": false,
]

private let user: JSONObject = ["kind": "user", "id": "e:1", "content": [["type": "text", "text": "Hi"]]]
private let agent: JSONObject = ["kind": "agent", "id": "m:1", "markdown": "Hel", "attachments": [], "streaming": true]

private func state(_ entries: [JSONObject] = [user, agent]) throws -> ThreadState {
  try ThreadState(snapshot: SessionSnapshot(session: session, entries: entries, seq: 0, older: nil, plan: nil))
}

private func markdown(_ state: ThreadState, _ id: String) -> String? {
  if case .agent(let entry) = state.byId[id] { entry.markdown } else { nil }
}

@Suite struct ApplyPatches {
  @Test func appendsTextAndLeavesTheOtherEntries() throws {
    var thread = try state()
    try thread.apply([.entryAppendText(id: "m:1", text: "lo")])
    #expect(markdown(thread, "m:1") == "Hello")
    #expect(thread.raw["e:1"] == user)
    #expect(thread.order == ["e:1", "m:1"])
  }

  @Test func addsInArrivalOrderAndUpsertsAnIdItHas() throws {
    let tool: JSONObject = [
      "kind": "tool", "id": "t:1", "title": "Read file", "toolKind": "read", "status": "pending", "content": [],
      "locations": [], "permission": nil, "permissionResult": nil,
    ]
    var edited = user
    edited["content"] = [["type": "text", "text": "Edited"]]
    var thread = try state()
    try thread.apply([.entryAdd(tool), .entryAdd(edited)])
    #expect(thread.order == ["e:1", "m:1", "t:1"])
    guard case .user(let entry) = thread.byId["e:1"] else { Issue.record("not a user entry"); return }
    #expect(entry.content == [.text("Edited")])
  }

  @Test func updatesOnlyTheFieldsGiven() throws {
    var thread = try state()
    try thread.apply([.entryUpdate(id: "m:1", changes: ["streaming": false])])
    var expected = agent
    expected["streaming"] = false
    #expect(thread.raw["m:1"] == expected)
  }

  @Test func updatesTheSessionWithoutTouchingEntries() throws {
    var thread = try state()
    try thread.apply([.sessionUpdate(["status": "running", "title": "Fix it"])])
    #expect(thread.session.status == .running)
    #expect(thread.session.title == "Fix it")
    #expect(thread.session.id == "s1")
    #expect(thread.raw == (try state()).raw)
  }

  @Test func clearsOnResetAndAcceptsEntriesAfter() throws {
    var again = agent
    again["id"] = "m:2"
    again["markdown"] = "Again"
    var thread = try state()
    try thread.apply([.threadReset, .entryAdd(again)])
    #expect(thread.entries.map(\.id) == ["m:2"])
  }

  @Test func truncatesFromAnEntryAndKeepsWhatCameBefore() throws {
    let later: JSONObject = ["kind": "user", "id": "e:2", "content": [["type": "text", "text": "Again"]]]
    var thread = try state([user, agent, later])
    try thread.apply([.threadTruncate(id: "m:1"), .entryAdd(later)])
    #expect(thread.order == ["e:1", "e:2"])
    #expect(thread.raw["m:1"] == nil)
    #expect(thread.byId["m:1"] == nil)
  }

  @Test func throwsForATruncateFromAnEntryItLacksEvenWhenPartial() throws {
    var thread = try state()
    #expect(throws: UnknownEntryError(entryId: "old")) { try thread.apply([.threadTruncate(id: "old")], partial: true) }
    #expect(thread.order == ["e:1", "m:1"])
  }

  @Test func decodesATruncateAsTheHostWritesIt() throws {
    let json = #"{"sessionId":"s1","seq":5,"patches":[{"op":"thread.truncate","id":"m:1"}]}"#
    let batch = try JSONDecoder().decode(PatchBatch.self, from: Data(json.utf8))
    #expect(batch.patches == [.threadTruncate(id: "m:1")])
    #expect(batch.patches[0].json == ["op": "thread.truncate", "id": "m:1"])
  }

  @Test func throwsForAnUnknownEntry() throws {
    var thread = try state()
    #expect(throws: UnknownEntryError(entryId: "nope")) { try thread.apply([.entryAppendText(id: "nope", text: "x")]) }
    #expect(throws: UnknownEntryError(entryId: "nope")) { try thread.apply([.entryUpdate(id: "nope", changes: [:])]) }
  }

  @Test func leavesTheStateAsItWasWhenAPatchFails() throws {
    var thread = try state()
    #expect(throws: UnknownEntryError.self) {
      try thread.apply([.entryAppendText(id: "m:1", text: "lo"), .entryAppendText(id: "nope", text: "x")])
    }
    #expect(markdown(thread, "m:1") == "Hel")
  }

  @Test func putsBackEveryChangeOfABatchWhenALaterPatchFails() throws {
    var thread = try state()
    let before = thread
    let added: JSONObject = ["kind": "agent", "id": "m:2", "markdown": "New", "attachments": [], "streaming": true]
    #expect(throws: UnknownEntryError(entryId: "nope")) {
      try thread.apply([
        .entryAppendText(id: "m:1", text: "lo"), .entryAdd(added), .entryUpdate(id: "e:1", changes: ["at": 5]),
        .entryAppendText(id: "m:2", text: "er"), .sessionUpdate(["status": "running"]),
        .entryAppendText(id: "nope", text: "x"),
      ])
    }
    #expect(thread.raw == before.raw)
    #expect(thread.byId == before.byId)
    #expect(thread.order == before.order)
    #expect(thread.sessionJSON == before.sessionJSON)
    #expect(thread.session == before.session)
  }

  @Test func appendsToACompactionSummary() throws {
    var thread = try state([["kind": "compaction", "id": "c:1", "status": "in_progress", "summary": "A"]])
    try thread.apply([.entryAppendText(id: "c:1", text: "B")])
    #expect(thread.raw["c:1"]?["summary"] == .string("AB"))
  }

  @Test func refusesToAppendToOtherKinds() throws {
    var thread = try state()
    #expect(throws: PatchError.self) { try thread.apply([.entryAppendText(id: "e:1", text: "x")]) }
  }
}

@Suite struct Pages {
  @Test func ignoresAPatchForAnUnloadedEntryOnlyWhenTold() throws {
    var thread = try state([agent])
    let patch = Patch.entryUpdate(id: "e:1", changes: ["content": []])
    #expect(throws: UnknownEntryError.self) { try thread.apply([patch]) }
    try thread.apply([patch, .entryAppendText(id: "gone", text: "x")], partial: true)
    #expect(thread.order == ["m:1"])
  }

  @Test func skipsBatchPatchesForUnloadedEntriesOnlyWhenTold() throws {
    var thread = try state([agent])
    let batch = PatchBatch(
      sessionId: "s1", seq: 1,
      patches: [.entryUpdate(id: "e:1", changes: ["content": []]), .entryAppendText(id: "m:1", text: "lo")])
    #expect(throws: UnknownEntryError.self) { _ = try thread.apply([batch], after: 0) }
    #expect(try thread.apply([batch], after: 0, partial: true) == 1)
    #expect(markdown(thread, "m:1") == "Hello")
  }

  @Test func prependsOlderEntriesSkippingAnyThere() throws {
    var thread = try state([agent])
    thread.prepend([user, agent])
    #expect(thread.order == ["e:1", "m:1"])
    thread.prepend([user])
    #expect(thread.order == ["e:1", "m:1"])
  }
}

@Suite struct Coalesce {
  @Test func mergesConsecutiveAppendsToTheSameEntryOnly() {
    let merged = coalesce([
      .entryAppendText(id: "m:1", text: "a"), .entryAppendText(id: "m:1", text: "b"),
      .entryAppendText(id: "m:2", text: "c"), .entryAppendText(id: "m:1", text: "d"),
    ])
    #expect(
      merged == [
        .entryAppendText(id: "m:1", text: "ab"), .entryAppendText(id: "m:2", text: "c"),
        .entryAppendText(id: "m:1", text: "d"),
      ])
  }
}

@Suite struct BatchRuns {
  private func batch(_ seq: Int, _ patches: [Patch]) -> PatchBatch {
    PatchBatch(sessionId: "s1", seq: seq, patches: patches)
  }

  private var run: [PatchBatch] {
    let tool: JSONObject = [
      "kind": "tool", "id": "t:1", "title": "Read file", "toolKind": "read", "status": "pending", "content": [],
      "locations": [], "permission": nil, "permissionResult": nil,
    ]
    return [
      batch(5, [.entryAppendText(id: "m:1", text: "lo")]),
      batch(6, [.entryAppendText(id: "m:1", text: " there"), .entryAdd(tool)]),
      batch(7, [.entryUpdate(id: "t:1", changes: ["status": "completed"]), .entryAppendText(id: "m:1", text: ".")]),
      batch(8, [.entryUpdate(id: "m:1", changes: ["streaming": false]), .sessionUpdate(["status": "running"])]),
    ]
  }

  @Test func appliesARunAsAppliedOneByOne() throws {
    var oneByOne = try state()
    for batch in run { try oneByOne.apply(batch.patches) }
    var together = try state()
    #expect(try together.apply(run, after: 4) == 8)
    #expect(together.raw == oneByOne.raw)
    #expect(together.order == oneByOne.order)
    #expect(together.sessionJSON == oneByOne.sessionJSON)
    #expect(markdown(together, "m:1") == "Hello there.")
  }

  @Test func skipsBatchesItHasAlready() throws {
    var thread = try state()
    #expect(try thread.apply(Array(run.prefix(2)), after: 4) == 6)
    #expect(try thread.apply(run, after: 6) == 8)
    #expect(markdown(thread, "m:1") == "Hello there.")
    #expect(try thread.apply(run, after: 8) == 8)
    #expect(markdown(thread, "m:1") == "Hello there.")
  }

  @Test func appliesABatchThatMergesSeveralWhenItStartsAtTheNextSeq() throws {
    var oneByOne = try state()
    #expect(try oneByOne.apply(run, after: 4) == 8)
    let merged = PatchBatch(sessionId: "s1", seq: 7, from: 6, patches: run[1].patches + run[2].patches)
    var thread = try state()
    #expect(try thread.apply([run[0], merged, run[3]], after: 4) == 8)
    #expect(thread.raw == oneByOne.raw)
    #expect(markdown(thread, "m:1") == "Hello there.")

    // One that starts before what the thread has would apply some of its patches twice.
    var behind = try state()
    #expect(try behind.apply(Array(run.prefix(2)), after: 4) == 6)
    let across = PatchBatch(sessionId: "s1", seq: 7, from: 5, patches: run[1].patches + run[2].patches)
    #expect(throws: PatchGap(after: 6, seq: 5)) { try behind.apply([across], after: 6) }
  }

  @Test func readsTheFirstSeqOfAMergedBatch() throws {
    let merged: PatchBatch = try JSONValue.object(["sessionId": "s1", "seq": 9, "from": 7, "patches": []]).decode()
    #expect(merged.first == 7)
    let single: PatchBatch = try JSONValue.object(["sessionId": "s1", "seq": 9, "patches": []]).decode()
    #expect(single.first == 9)
  }

  @Test func reportsAMissingBatchAndLeavesTheStateAsItWas() throws {
    let before = try state()
    var thread = before
    let gapped = [run[0], run[2]]
    #expect(throws: PatchGap(after: 5, seq: 7)) { try thread.apply(gapped, after: 4) }
    #expect(throws: PatchGap(after: 4, seq: 6)) { try thread.apply(Array(run.dropFirst()), after: 4) }
    #expect(thread.raw == before.raw)
    #expect(thread.order == before.order)
  }

  @Test func leavesTheStateAsItWasWhenAPatchInTheRunFails() throws {
    let before = try state()
    var thread = before
    let failing = [run[0], batch(6, [.entryAppendText(id: "nope", text: "x")])]
    #expect(throws: UnknownEntryError(entryId: "nope")) { try thread.apply(failing, after: 4) }
    #expect(thread.raw == before.raw)
  }
}

@Suite struct QuestionsWithoutAnAnswer {
  private let open: JSONObject = [
    "kind": "tool", "id": "q:1", "title": "Ask", "toolKind": "other", "status": "in_progress", "content": [],
    "locations": [], "question": "\nWhich format?\n1. ISO 8601",
    "permission": ["requestId": "r1", "options": [["id": "a", "name": "ISO 8601", "kind": "allow_once"]]],
    "permissionResult": nil,
  ]

  private func ended(_ changes: JSONObject) throws -> ToolEntry {
    var thread = try state([open])
    try thread.apply([.entryUpdate(id: "q:1", changes: changes)])
    guard case .tool(let tool) = thread.byId["q:1"] else { throw UnknownEntryError(entryId: "q:1") }
    return tool
  }

  @Test(arguments: [("cancelled", QuestionEnd.cancelled), ("interrupted", .interrupted), ("replaced", .replaced)])
  func readsWhyAQuestionEnded(_ word: String, _ end: QuestionEnd) throws {
    let tool = try ended(["permission": nil, "permissionResult": "withdrawn", "questionEnd": .string(word)])
    #expect(tool.permission == nil)
    #expect(tool.unanswered == end)
    #expect(tool.askedLine == "Which format?")
  }

  @Test func anUnknownOrMissingReasonIsNone() throws {
    #expect(try ended(["permission": nil, "permissionResult": "withdrawn", "questionEnd": "later"]).unanswered == nil)
    #expect(try ended(["permission": nil, "permissionResult": "withdrawn", "questionEnd": nil]).unanswered == nil)
    #expect(try ended(["permission": nil, "permissionResult": "cancelled"]).unanswered == nil)
  }

  @Test func anAnswerIsNeverShownAsUnanswered() throws {
    let tool = try ended([
      "permission": nil, "permissionResult": ["optionId": "a", "kind": "allow_once"], "questionEnd": "replaced",
    ])
    #expect(tool.unanswered == nil)
  }
}

@Suite struct Wire {
  @Test func decodesABatchAsTheHostWritesIt() throws {
    let json = """
      {"sessionId":"s1","seq":4,"patches":[
        {"op":"entry.appendText","id":"m:1","text":"lo"},
        {"op":"entry.update","id":"m:1","changes":{"streaming":false}},
        {"op":"session.update","changes":{"status":"running"}},
        {"op":"thread.reset"},
        {"op":"entry.add","entry":{"kind":"turn_end","id":"x","stopReason":"end_turn","durationMs":1200}}
      ]}
      """
    let batch = try JSONDecoder().decode(PatchBatch.self, from: Data(json.utf8))
    #expect(batch.seq == 4)
    var thread = try state()
    try thread.apply(batch.patches)
    #expect(thread.session.status == .running)
    guard case .turnEnd(let end) = thread.byId["x"] else { Issue.record("not a turn end"); return }
    #expect(end.durationMs == 1200)
  }

  @Test func keepsAnEntryItCannotDrawAsUnsupported() throws {
    let thread = try state([["kind": "hologram", "id": "h:1"], ["kind": "agent", "id": "m:9"]])
    #expect(thread.byId["h:1"] == .unsupported(id: "h:1", kind: "hologram"))
    #expect(thread.byId["m:9"] == .unsupported(id: "m:9", kind: "agent"))
  }

  @Test func readsImagesTheHostNamesByHash() throws {
    let hash = String(repeating: "ab", count: 32)
    let image: JSONValue = ["kind": "image", "mimeType": "image/png", "blob": .string(hash)]
    let thread = try state([
      [
        "kind": "tool", "id": "t:1", "title": "Screenshot", "toolKind": "other", "status": "completed",
        "content": [["type": "ref", "ref": image]], "locations": [],
      ],
      ["kind": "agent", "id": "m:2", "markdown": "Done", "attachments": [image], "streaming": false],
    ])
    guard case .tool(let tool) = thread.byId["t:1"] else { Issue.record("not a tool"); return }
    #expect(tool.content == [.ref(.image(mimeType: "image/png", data: nil, blob: hash))])
    guard case .agent(let reply) = thread.byId["m:2"] else { Issue.record("not an agent entry"); return }
    #expect(reply.attachments == [.image(mimeType: "image/png", data: nil, blob: hash)])
  }

  @Test func keepsFieldsItDoesNotKnowThroughAnUpdate() throws {
    var withExtra = agent
    withExtra["future"] = "kept"
    var thread = try state([withExtra])
    try thread.apply([.entryUpdate(id: "m:1", changes: ["streaming": false])])
    #expect(thread.raw["m:1"]?["future"] == "kept")
  }

  @Test func readsADeviceRequestWaitingAndAnswered() throws {
    let waiting: JSONObject = [
      "kind": "device_access", "id": "d:1", "deviceId": "ios-sim:1A2B", "deviceName": "iPhone 17 Pro",
      "decision": nil, "after": "m:1",
    ]
    var answered = waiting
    answered["id"] = "d:2"
    answered["decision"] = "always"
    answered["device"] = ["id": "9ed0", "name": "Lin's iPhone"]
    var later = waiting
    later["id"] = "d:3"
    later["decision"] = "maybe"
    var thread = try state([waiting, answered, later])
    guard case .deviceAccess(let open) = thread.byId["d:1"], case .deviceAccess(let done) = thread.byId["d:2"] else {
      Issue.record("not device requests")
      return
    }
    #expect(open.deviceName == "iPhone 17 Pro" && open.decision == nil && open.device == nil)
    #expect(done.decision == .always && done.device?.name == "Lin's iPhone")
    #expect(thread.byId["d:3"] == .unsupported(id: "d:3", kind: "device_access"))
    try thread.apply([.entryUpdate(id: "d:1", changes: ["decision": "timeout"])])
    guard case .deviceAccess(let timedOut) = thread.byId["d:1"] else { return }
    #expect(timedOut.decision == .timeout)
  }

  @Test func readsAFoldersMcpServersWaitingAndAnswered() throws {
    let waiting: JSONObject = [
      "kind": "project_mcp", "id": "p:1", "decision": nil, "after": "m:1",
      "servers": [
        ["name": "linear", "target": "https://mcp.linear.app/mcp"], ["name": "db", "target": "npx db-mcp"],
      ],
    ]
    var answered = waiting
    answered["id"] = "p:2"
    answered["decision"] = "all"
    answered["device"] = ["id": "9ed0", "name": "Lin's iPhone"]
    let thread = try state([waiting, answered])
    guard case .projectMcp(let open) = thread.byId["p:1"], case .projectMcp(let done) = thread.byId["p:2"] else {
      Issue.record("not MCP server requests")
      return
    }
    #expect(open.decision == nil && open.servers.map(\.name) == ["linear", "db"])
    #expect(open.servers.last?.target == "npx db-mcp")
    #expect(done.decision == .all && done.device?.name == "Lin's iPhone")
  }

  @Test func readsTheEntriesOfSessionsAndTakeovers() throws {
    let thread = try state([
      [
        "kind": "takeover", "id": "t:1", "agentId": "codex", "turns": 3, "omitted": 1, "carried": "Earlier turns",
        "after": "m:1",
      ],
      ["kind": "session_started", "id": "s:1", "sessionId": "abc", "after": nil],
      ["kind": "session_message", "id": "s:2", "senderId": "abc", "content": [["type": "text", "text": "Done"]]],
    ])
    guard case .takeover(let takeover) = thread.byId["t:1"], case .subagent(let started) = thread.byId["s:1"],
      case .user(let message) = thread.byId["s:2"]
    else {
      Issue.record("not read")
      return
    }
    #expect(takeover.agentId == "codex" && takeover.turns == 3)
    #expect(started.sessionId == "abc")
    #expect(message.content.count == 1)
  }

  @Test func readsWhatTheHostsOwnWindowsAnswer() throws {
    let thread = try state([
      [
        "kind": "browser_origin", "id": "b:1", "requestId": 4, "origin": "https://example.com", "decision": nil,
        "after": nil,
      ],
      [
        "kind": "computer_app", "id": "c:1", "requestId": 5, "appId": "com.apple.Safari", "appName": "Safari",
        "decision": "always", "device": ["id": "9ed0", "name": "Lin's iPhone"], "after": nil,
      ],
      [
        "kind": "computer_setup", "id": "c:2", "requestId": 6, "steps": ["enable"], "done": [], "outcome": "declined",
        "after": nil,
      ],
      ["kind": "computer_app", "id": "c:3", "requestId": 7, "appId": "x", "appName": "X", "decision": "maybe"],
    ])
    guard case .hostRequest(let site) = thread.byId["b:1"], case .hostRequest(let app) = thread.byId["c:1"],
      case .hostRequest(let setup) = thread.byId["c:2"]
    else {
      Issue.record("not host requests")
      return
    }
    #expect(site.subject == .site(origin: "https://example.com") && site.answer == nil)
    #expect(app.subject == .app(name: "Safari") && app.answer == .always && app.device?.name == "Lin's iPhone")
    #expect(setup.subject == .computerSetup && setup.answer == .declined)
    #expect(thread.byId["c:3"] == .unsupported(id: "c:3", kind: "computer_app"))
  }

  @Test func readsPermissionResults() throws {
    let tool: JSONObject = [
      "kind": "tool", "id": "t:1", "title": "Run", "toolKind": "execute", "status": "completed", "content": [],
      "locations": [], "permission": nil, "permissionResult": ["optionId": "yes", "kind": "allow_once"],
    ]
    var withdrawn = tool
    withdrawn["id"] = "t:2"
    withdrawn["permissionResult"] = "withdrawn"
    let thread = try state([tool, withdrawn])
    guard case .tool(let answered) = thread.byId["t:1"], case .tool(let gone) = thread.byId["t:2"] else {
      Issue.record("not tool entries")
      return
    }
    #expect(answered.permissionResult == .answered(optionId: "yes", kind: .allowOnce))
    #expect(gone.permissionResult == .withdrawn)
  }

  @Test func readsTheDeviceThatAnswered() throws {
    let tool: JSONObject = [
      "kind": "tool", "id": "t:1", "title": "Run", "toolKind": "execute", "status": "completed", "content": [],
      "locations": [], "permission": nil,
      "permissionResult": ["optionId": "yes", "kind": "allow_once", "device": ["id": "d1", "name": "Lin's iPad"]],
    ]
    let thread = try state([tool])
    guard case .tool(let answered) = thread.byId["t:1"],
      case .answered(_, _, let details) = answered.permissionResult
    else {
      Issue.record("not an answered tool entry")
      return
    }
    #expect(details?.device?.name == "Lin's iPad" && details?.note == nil)
  }

  @Test func readsQuestionsAndPlans() throws {
    let ask: JSONObject = [
      "kind": "tool", "id": "t:1", "title": "Ask", "toolKind": "other", "status": "pending", "content": [],
      "locations": [], "question": "Which version?",
      "permission": [
        "requestId": "r1",
        "options": [["id": "q0", "name": "45.1", "kind": "allow_once", "description": "Fixes restore"]],
        "questions": [
          [
            "header": "Version", "question": "Which version?", "multiSelect": false, "allowsText": true,
            "secret": false, "options": [["label": "45.0"], ["label": "45.1", "description": "Fixes restore"]],
          ]
        ],
      ],
      "permissionResult": nil,
    ]
    let plan: JSONObject = [
      "kind": "tool", "id": "t:2", "title": "Plan", "toolKind": "switch_mode", "status": "completed", "content": [],
      "locations": [], "planVersion": 2, "permission": nil,
      "permissionResult": ["optionId": "keep", "kind": "reject_once", "note": "Split the helper"],
    ]
    var pending = plan
    pending["id"] = "t:3"
    pending["permissionResult"] = nil
    pending["permission"] = [
      "requestId": "r2", "plan": ["markdown": "1. Normalize", "previous": nil],
      "options": [
        ["id": "auto", "name": "Auto", "kind": "allow_once", "preferred": true],
        ["id": "keep", "name": "Keep planning", "kind": "reject_once", "note": true],
      ],
    ]
    let thread = try state([ask, plan, pending])
    guard case .tool(let asked) = thread.byId["t:1"], case .tool(let planned) = thread.byId["t:2"],
      case .tool(let waiting) = thread.byId["t:3"]
    else {
      Issue.record("not tool entries")
      return
    }
    let question = try #require(asked.permission?.questions?.first)
    #expect(question.options.map(\.label) == ["45.0", "45.1"] && question.allowsText && !question.multiSelect)
    #expect(asked.question == "Which version?" && asked.permission?.options.first?.description == "Fixes restore")
    #expect(planned.planVersion == 2)
    #expect(
      planned.permissionResult
        == .answered(
          optionId: "keep", kind: .rejectOnce, details: .init(name: nil, questions: nil, note: "Split the helper")))
    #expect(waiting.permission?.plan?.markdown == "1. Normalize" && waiting.permission?.plan?.previous == nil)
    #expect(waiting.permission?.options.first?.preferred == true && waiting.permission?.options.last?.note == true)
  }
}

@Suite struct StartedThread {
  private func summary(status: String) throws -> SessionSummary {
    let json: JSONObject = [
      "id": "s1", "agentId": "claude-code", "projectPath": "/tmp/project", "scratch": false, "title": "Hi",
      "status": .string(status), "attention": "none", "permissionCount": 0, "createdAt": 1, "updatedAt": 1,
      "parentId": nil, "origin": "user", "description": nil, "missing": false, "branch": nil, "pr": nil,
      "model": nil, "pinnedAt": nil, "archivedAt": nil,
    ]
    return try JSONValue.object(json).decode()
  }

  @Test func drawsTheFirstMessageUnderTheSessionAsCreated() throws {
    let mode: ConfigOption = try JSONValue.object([
      "id": "mode", "name": "Mode", "category": "mode", "type": "select", "value": "default",
      "choices": [["value": "default", "name": "Default"]],
    ]).decode()
    let thread = try ThreadState(
      started: summary(status: "running"), config: [mode], prompt: [.text("Hi")], at: Date(timeIntervalSince1970: 2))
    #expect(thread.session.id == "s1")
    #expect(thread.session.status == .running)
    #expect(thread.session.title == "Hi")
    #expect(thread.session.turnStartedAt == 2000)
    #expect(thread.session.config == [mode])
    #expect(thread.entries.count == 1)
    guard case .user(let entry) = thread.entries.first else {
      Issue.record("no user entry")
      return
    }
    #expect(entry.content == [.text("Hi")])
    #expect(entry.at == 2000)
  }

  @Test func startsNoTurnClockForASessionThatIsNotRunning() throws {
    let thread = try ThreadState(
      started: summary(status: "ready"), config: [], prompt: [.text("Hi")], at: Date(timeIntervalSince1970: 2))
    #expect(thread.session.turnStartedAt == nil)
  }
}

@Suite struct ToolDigests {
  private let digested: JSONObject = [
    "kind": "tool", "id": "t:1", "title": "Run tests", "toolKind": "execute", "status": "completed",
    "content": [
      ["type": "digest", "of": "markdown", "size": 48_210, "lines": 912],
      ["type": "digest", "of": "diff", "path": "src/a.ts", "size": 20_480, "added": 12, "removed": nil],
    ],
    "locations": [], "permission": nil, "permissionResult": nil, "rawInputDigest": ["size": 4096, "lines": 80],
  ]

  @Test func readsAStepWhoseLongPartsTheHostLeftOut() throws {
    let thread = try state([digested])
    guard case .tool(let tool) = thread.byId["t:1"] else {
      Issue.record("not a tool entry")
      return
    }
    #expect(tool.isDigested)
    #expect(tool.rawInput == nil && tool.rawInputDigest == ToolEntry.InputDigest(size: 4096, lines: 80))
    #expect(
      tool.content == [
        .digest(ContentDigest(of: .markdown, size: 48_210, lines: 912)),
        .digest(ContentDigest(of: .diff, size: 20_480, path: "src/a.ts", added: 12, removed: nil)),
      ])
  }

  @Test func putsTheWholeEntryInPlaceOfTheDigest() throws {
    var thread = try state([user, digested])
    var whole = digested
    whole["content"] = [["type": "content", "markdown": "ok"]]
    whole["rawInput"] = "pnpm test"
    whole["rawInputDigest"] = nil
    thread.replace(whole)
    guard case .tool(let tool) = thread.byId["t:1"] else { return }
    #expect(!tool.isDigested && tool.rawInput == "pnpm test" && tool.content == [.markdown("ok")])
    #expect(thread.order == ["e:1", "t:1"])
    // An entry it lacks is not added.
    var other = whole
    other["id"] = "t:9"
    thread.replace(other)
    #expect(thread.byId["t:9"] == nil)
  }

  @Test func takesAnInputALaterPatchSetsOverItsDigest() throws {
    var thread = try state([digested])
    try thread.apply([.entryUpdate(id: "t:1", changes: ["rawInput": "pnpm test"])])
    guard case .tool(let tool) = thread.byId["t:1"] else { return }
    #expect(tool.rawInput == "pnpm test")
  }

  @Test func readsTheRunningTurnFromASummary() throws {
    let json: JSONValue = [
      "id": "s1", "agentId": "a", "projectPath": "/p", "scratch": false, "title": nil, "status": "running",
      "attention": "none", "permissionCount": 0, "createdAt": 1, "updatedAt": 2, "parentId": nil, "origin": "user",
      "description": nil, "missing": false, "branch": nil, "pr": nil, "model": nil, "pinnedAt": nil,
      "archivedAt": nil, "turnStartedAt": 1_731_600_000_000,
      "plan": ["done": 1, "total": 4, "current": ["index": 1, "text": "Find the second clock read"]],
    ]
    let summary = try json.decode(as: SessionSummary.self)
    #expect(summary.turnStartedAt == 1_731_600_000_000)
    #expect(
      summary.plan == PlanProgress(done: 1, total: 4, current: .init(index: 1, text: "Find the second clock read")))
  }

  @Test func worksInItsWorktreeWhenItHasOne() throws {
    var json: JSONObject = [
      "id": "s1", "agentId": "a", "projectPath": "/p", "scratch": false, "title": nil, "status": "ready",
      "attention": "none", "permissionCount": 0, "createdAt": 1, "updatedAt": 2, "parentId": nil, "origin": "user",
      "description": nil, "missing": false, "branch": "fix-login", "pr": nil, "model": nil, "pinnedAt": nil,
      "archivedAt": nil,
    ]
    // From an older host, or one working in its project.
    let plain = try JSONValue.object(json).decode(as: SessionSummary.self)
    #expect(plain.worktree == nil && plain.folder == "/p")
    json["worktree"] = [
      "path": "/p-worktrees/fix-login", "branch": "fix-login", "base": "main", "baseOid": "abc123",
      "state": "setup-failed", "failure": ["stage": "setup", "exitCode": 1, "message": "pnpm install failed"],
    ]
    let summary = try JSONValue.object(json).decode(as: SessionSummary.self)
    #expect(
      summary.worktree
        == SessionWorktree(
          path: "/p-worktrees/fix-login", branch: "fix-login", base: "main", baseOid: "abc123", state: "setup-failed",
          failure: WorktreeFailure(stage: "setup", exitCode: 1, message: "pnpm install failed")))
    #expect(summary.folder == "/p-worktrees/fix-login" && summary.projectPath == "/p")
  }
}

@Suite struct ToolOutputAppend {
  private func toolEntry(id: String = "t:1", content: [JSONValue] = []) -> JSONObject {
    [
      "kind": "tool", "id": .string(id), "title": "Run tests", "toolKind": "execute", "status": "in_progress",
      "content": .array(content), "locations": [], "permission": nil, "permissionResult": nil,
    ]
  }

  @Test func decodesAndEncodesAppendOutputPatchAndTrailingNewline() throws {
    let json = #"{"sessionId":"s1","seq":2,"patches":[{"op":"entry.appendOutput","id":"t:1","text":"line1\n"}]}"#
    let batch = try JSONDecoder().decode(PatchBatch.self, from: Data(json.utf8))
    #expect(batch.patches == [.entryAppendOutput(id: "t:1", text: "line1\n")])
    #expect(batch.patches[0].json == ["op": "entry.appendOutput", "id": "t:1", "text": "line1\n"])

    // 验证 ToolContent.markdown 兼容旧数据（无 trailingNewline）与新数据（带 trailingNewline）
    let legacy = try JSONValue.object(["type": "markdown", "markdown": "```\nhi\n```"]).decode(as: ToolContent.self)
    #expect(legacy == .markdown("```\nhi\n```", trailingNewline: nil))
    let modern = try JSONValue.object(["type": "markdown", "markdown": "```\nhi\n```", "trailingNewline": true])
      .decode(as: ToolContent.self)
    #expect(modern == .markdown("```\nhi\n```", trailingNewline: true))
  }

  @Test func appendsIncrementalOutputPreservingTrailingNewlineAndFencingBackticks() throws {
    var thread = try state([toolEntry()])
    // 第一段带末尾换行
    try thread.apply([.entryAppendOutput(id: "t:1", text: "hello\n")])
    guard case .tool(let first) = thread.byId["t:1"] else {
      Issue.record("预期为工具条目")
      return
    }
    #expect(first.content == [.markdown("```\nhello\n```", trailingNewline: true)])

    // 第二段无末尾换行，应拼接在换行后而不是粘到同一行
    try thread.apply([.entryAppendOutput(id: "t:1", text: "world")])
    guard case .tool(let second) = thread.byId["t:1"] else { return }
    #expect(second.content == [.markdown("```\nhello\nworld\n```", trailingNewline: nil)])

    // 第三段继续追加到同一行，并包含 3 个连续反引号，围栏自动升级为 4 个反引号
    try thread.apply([.entryAppendOutput(id: "t:1", text: "!\n  ```sh\necho ok\n  ```\n")])
    guard case .tool(let third) = thread.byId["t:1"] else { return }
    #expect(third.content == [.markdown("````\nhello\nworld!\n  ```sh\necho ok\n  ```\n````", trailingNewline: true)])

    // 空字符串静默返回，不修改条目版本
    let versionBefore = thread.versions["t:1"]
    try thread.apply([.entryAppendOutput(id: "t:1", text: "")])
    #expect(thread.versions["t:1"] == versionBefore)
  }

  @Test func appendsAfterNonMarkdownContentCreatesNewMarkdownBlock() throws {
    let diff: JSONValue = ["type": "diff", "path": "a.swift", "oldText": "a", "newText": "b"]
    var thread = try state([toolEntry(content: [diff])])
    try thread.apply([.entryAppendOutput(id: "t:1", text: "ok\n")])
    guard case .tool(let tool) = thread.byId["t:1"] else { return }
    #expect(tool.content.count == 2)
    #expect(tool.content.last == .markdown("```\nok\n```", trailingNewline: true))
  }

  @Test func enforces64KiBSlidingWindowIdenticalToHost() throws {
    let head = String(repeating: "a", count: toolOutputLimit)
    let tail = "TAIL_MARKER\n"
    var thread = try state([toolEntry()])
    try thread.apply([.entryAppendOutput(id: "t:1", text: head)])
    try thread.apply([.entryAppendOutput(id: "t:1", text: tail)])
    guard case .tool(let tool) = thread.byId["t:1"], case .markdown(let markdown, let trailing)? = tool.content.last
    else {
      Issue.record("缺少 markdown 工具输出")
      return
    }
    let expectedBody = "…\n" + String((head + tail).suffix(toolOutputLimit))
    #expect(markdown == fenceToolOutput(expectedBody))
    #expect(trailing == true)
    #expect(unwrapFencedOutput(markdown) + (trailing == true ? "\n" : "") == expectedBody)
  }

  @Test func handlesCRLFAndPartialModeAndInvalidKind() throws {
    // 验证 CRLF 在 Swift 中不被当作单个字素簇误删 `\r`
    let crlf = "line1\r\n"
    let fenced = fenceToolOutput(crlf)
    #expect(fenced == "```\nline1\r\n```")
    #expect(unwrapFencedOutput(fenced) == "line1\r")

    // partial 模式下缺失条目静默忽略，非 partial 抛出 UnknownEntryError
    var thread = try state([toolEntry()])
    #expect(throws: UnknownEntryError(entryId: "missing")) {
      try thread.apply([.entryAppendOutput(id: "missing", text: "x")], partial: false)
    }
    try thread.apply([.entryAppendOutput(id: "missing", text: "x")], partial: true)

    // 对非 tool 条目应用抛出 PatchError 并回滚整批变更
    var mixed = try state([user, toolEntry()])
    #expect(throws: PatchError.self) {
      try mixed.apply([
        .entryAppendOutput(id: "t:1", text: "ok"),
        .entryAppendOutput(id: "e:1", text: "bad"),
      ])
    }
    guard case .tool(let rolledBack) = mixed.byId["t:1"] else { return }
    #expect(rolledBack.content.isEmpty)
  }

  @Test func coalescesConsecutiveAppendOutputAndTrimsOversizedDelta() {
    let big = String(repeating: "x", count: toolOutputLimit + 100)
    let merged = coalesce([
      .entryAppendOutput(id: "t:1", text: "a"),
      .entryAppendOutput(id: "t:1", text: "b"),
      .entryAppendOutput(id: "t:2", text: "c"),
      .entryAppendOutput(id: "t:1", text: big),
      .entryAppendOutput(id: "t:1", text: big),
    ])
    #expect(merged.count == 3)
    #expect(merged[0] == .entryAppendOutput(id: "t:1", text: "ab"))
    #expect(merged[1] == .entryAppendOutput(id: "t:2", text: "c"))
    if case .entryAppendOutput(let id, let text) = merged[2] {
      #expect(id == "t:1")
      #expect(text.count == toolOutputLimit + 1)
    } else {
      Issue.record("预期合并为 entryAppendOutput")
    }
  }

  @Test func extractsCleanTailPreviewLinesStrippingFencesAndANSI() {
    let fenced = fenceToolOutput(
      "first line\n\u{1B}[32m✓ passed 12 tests\u{1B}[0m\n   \n\u{1B}[33mbuilding target...\u{1B}[0m\n")
    let preview = toolOutputTailPreview(from: [.markdown(fenced, trailingNewline: true)], maxLines: 2)
    #expect(preview == ["✓ passed 12 tests", "building target..."])
  }

  @Test func resolvesInheritedBooleanDefaultValue() throws {
    let decoder = JSONDecoder()
    let inheritedOn = try decoder.decode(
      ConfigOption.self,
      from: Data(
        #"{"id":"__ultracode","name":"Ultracode","category":"other","type":"boolean","value":"default","defaultValue":true}"#
          .utf8))
    let inheritedOff = try decoder.decode(
      ConfigOption.self,
      from: Data(
        #"{"id":"__ultracode","name":"Ultracode","category":"other","type":"boolean","value":"default","defaultValue":false}"#
          .utf8))
    let inheritedUnknown = try decoder.decode(
      ConfigOption.self,
      from: Data(
        #"{"id":"__ultracode","name":"Ultracode","category":"other","type":"boolean","value":"default","defaultValue":null}"#
          .utf8))
    let explicitOffOverDefaultOn = try decoder.decode(
      ConfigOption.self,
      from: Data(
        #"{"id":"__ultracode","name":"Ultracode","category":"other","type":"boolean","value":false,"defaultValue":true}"#
          .utf8))

    #expect(inheritedOn.defaultValue == true)
    #expect(inheritedOn.booleanValue == true)
    #expect(inheritedOn.isBooleanOn == true)
    #expect(inheritedOn.valueName == "On")

    #expect(inheritedOff.defaultValue == false)
    #expect(inheritedOff.booleanValue == false)
    #expect(inheritedOff.isBooleanOn == false)
    #expect(inheritedOff.valueName == "Off")

    #expect(inheritedUnknown.defaultValue == nil)
    #expect(inheritedUnknown.booleanValue == nil)
    #expect(inheritedUnknown.isBooleanOn == false)

    #expect(explicitOffOverDefaultOn.booleanValue == false)
    #expect(explicitOffOverDefaultOn.isBooleanOn == false)
  }

  private func select(_ id: String, _ category: ConfigOption.Category, _ value: String, of values: [String])
    -> ConfigOption
  {
    ConfigOption(
      id: id, name: id, description: nil, category: category, type: "select", value: .string(value),
      choices: values.map { ConfigOption.Choice(value: $0, name: $0) }, idleOnly: nil)
  }

  @Test func showsTheAgentsOwnEffortOverTheOneLastSeen() {
    let config = [
      select("model", .model, "opus", of: ["default", "sonnet"]),
      select("effort", .thoughtLevel, "high", of: ["low", "high", "max"]),
    ]
    let levels = [
      "opus": select("effort", .thoughtLevel, "max", of: ["low", "high", "max"]),
      "sonnet": select("effort", .thoughtLevel, "medium", of: ["low", "medium"]),
    ]
    func effort(_ picks: [String: ConfigValue], noLevels: [String] = []) -> ConfigOption? {
      config.showing(picks: picks, levels: levels, noLevels: noLevels).first { $0.id == "effort" }
    }

    // The agent took "high"; what its model was last seen at does not bring "max" back.
    #expect(effort([:])?.stringValue == "high")
    #expect(effort([:], noLevels: ["opus"])?.stringValue == "high")
    #expect(effort(["effort": .string("low")])?.stringValue == "low")
    #expect(config.showing(picks: [:], levels: levels).startValues(picks: [:])["effort"] == .string("high"))

    // Another model shows the levels it was last seen with until the agent answers for it.
    #expect(effort(["model": .string("sonnet")])?.choices?.map(\.value) == ["low", "medium"])
    #expect(effort(["model": .string("sonnet")])?.stringValue == "medium")
    #expect(effort(["model": .string("sonnet")], noLevels: ["sonnet"]) == nil)
  }

  @Test func takesAnEffortOnlyTheProvidersModelOffers() {
    let config = [
      select("model", .model, "opus", of: ["opus"]),
      select("effort", .thoughtLevel, "max", of: ["low", "high", "max"]),
    ]
    let provider = HostModelProvider(
      id: "gateway", name: "Gateway",
      models: [
        ProviderModel(
          id: "sol", reasoning: true, reasoningLevels: ["low", "medium", "high"], enabled: true, source: .synced),
        ProviderModel(id: "plain", reasoning: false, enabled: true, source: .synced),
      ])
    func served(_ model: String, picks: [String: ConfigValue]) -> [ConfigOption] {
      config.served(
        by: SessionProviderView(providerId: "gateway", model: model, protocol: .anthropic), agentId: "claude-code",
        record: provider, levels: nil, picks: picks)
    }

    let picks: [String: ConfigValue] = ["effort": .string("medium")]
    #expect(served("sol", picks: picks).startValues(picks: picks)["effort"] == .string("medium"))
    #expect(served("sol", picks: [:]).first { $0.id == "effort" }?.stringValue == "high")
    // Also before the agent's own options are known.
    let alone = [ConfigOption]().served(
      by: SessionProviderView(providerId: "gateway", model: "sol", protocol: .anthropic), agentId: "claude-code",
      record: provider, levels: nil, picks: picks)
    #expect(alone.map(\.stringValue) == ["medium"])
    #expect(!served("plain", picks: picks).contains { $0.category == .thoughtLevel })
    #expect(config.served(by: nil, agentId: "claude-code", record: nil, levels: nil, picks: picks) == config)

    // A session that reported its options on the provider's model shows those.
    func reported(on model: String, _ options: [ConfigOption]) -> [ConfigOption] {
      options.served(
        by: SessionProviderView(providerId: "gateway", model: "sol", protocol: .anthropic), agentId: "claude-code",
        record: provider, levels: nil, picks: picks,
        reportedOn: SessionProviderView(providerId: "gateway", model: model))
    }
    #expect(reported(on: "sol", config) == config)
    #expect(reported(on: "sol", []).map(\.stringValue) == ["medium"])
    // Another model was picked and the host has not answered yet.
    #expect(reported(on: "plain", config).first { $0.id == "effort" }?.stringValue == "medium")
  }

  @Test func readsTheLevelsOfARelaysClaudeModelFromItsName() {
    let all = ["low", "medium", "high", "xhigh", "max"]
    let usual = ["low", "medium", "high", "max"]
    func levels(_ id: String, _ listed: [String]? = nil) -> [String] {
      AgentProviderRouting.effortLevels(
        for: "claude-code", model: ProviderModel(id: id, reasoningLevels: listed, enabled: true, source: .synced))
    }
    for id in [
      "claude-opus-5-6", "anthropic/claude-sonnet-5.6", "claude-haiku-5-5", "claude-fable-5-2", "claude-opus-4-7",
    ] {
      #expect(levels(id) == all, "\(id)")
    }
    for id in [
      "claude-opus-4-6", "claude-haiku-4-5-20251001", "claude-sonnet-4-20250514", "claude-3-5-sonnet-20241022", "sol",
    ] {
      #expect(levels(id) == usual, "\(id)")
    }
    // What the provider lists goes first.
    #expect(levels("claude-opus-5-6", ["low", "high"]) == ["low", "high"])
  }
}
