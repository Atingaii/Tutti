import Foundation
import Testing

@testable import KettuKit

private let hostId = Relay.hostId(publicKey: Data("attention-parts-tests".utf8))

/// What a host seals, with the text it wrote in its own language.
private func content(_ kind: String, _ parts: JSONValue?, _ more: [String: JSONValue] = [:]) throws -> PushContent {
  var json: [String: JSONValue] = [
    "v": 1, "host": .string(hostId), "hostName": "Studio", "at": 1_762_560_000_000, "tag": "t",
    "kind": .string(kind), "sessionId": "s-1", "title": "修登录 · 已完成", "body": "原文",
  ]
  if let parts { json["parts"] = parts }
  json.merge(more) { _, new in new }
  return try #require(PushContent(json: .object(json)))
}

private func notification(_ kind: String, _ parts: JSONValue?, _ more: [String: JSONValue] = [:]) throws
  -> PushPresentation
{
  try #require(PushPresentation(content(kind, parts, more)))
}

@Suite struct AttentionPartsTests {
  @Test(
    arguments: [
      (["kind": "run", "command": "npm test"], "Wants to run npm test"),
      (["kind": "run", "command": "ls %@", "moreLines": 2], "Wants to run ls %@ … and 2 more lines"),
      (["kind": "run", "agentWords": "Runs it", "moreLines": 2], "Wants to run a command. The agent says: Runs it"),
      (["kind": "run"], "Wants to run a command"),
      (["kind": "edit", "file": "src/a.ts"], "Wants to edit src/a.ts"),
      (["kind": "delete", "file": "a.ts", "moreFiles": 3], "Wants to delete a.ts and 3 more files"),
      (["kind": "move", "agentWords": "Old notes"], "Wants to move Old notes"),
      (["kind": "use", "tool": "search"], "Wants to use search"),
      (["kind": "ask", "question": "哪一个？"], "Asks: 哪一个？"),
      (["kind": "permission"], "Asks for permission"),
    ] as [(JSONValue, String)])
  func saysARequestInThisLanguage(parts: JSONValue, words: String) throws {
    let shown = try notification("permission", parts)
    #expect(shown.body == words)
    #expect(shown.title == "修登录 · 已完成")
    #expect(LiveActivityShown(try content("waiting", parts, ["count": 1])).text == words)
  }

  @Test(
    arguments: [
      (["reply": "修好了。", "done": true, "changedFiles": 2], "Fix login · done", "修好了。 2 files changed."),
      (["reply": "ok", "backgroundTasks": 2], "Fix login", "Replied, 2 background tasks still running · ok"),
      (["reason": "end_turn", "done": true], "Fix login · done", "Finished"),
      (["reason": "cancelled"], "Fix login", "Cancelled"),
      (["reason": "max_tokens"], "Fix login", "Stopped at the token limit"),
      (["reason": "max_turn_requests"], "Fix login", "Stopped at the request limit"),
      (["reason": "refusal"], "Fix login", "The agent refused"),
      // The reply was too long to send twice, so only the text has it.
      (["done": true, "changedFiles": 2], "Fix login · done", "原文"),
    ] as [(JSONObject, String, String)])
  func saysHowATurnEndedInThisLanguage(facts: JSONObject, title: String, body: String) throws {
    let parts = facts.merging(["kind": "turn-ended", "session": "Fix login"]) { _, new in new }
    let shown = try notification("turn-ended", .object(parts))
    #expect(shown.title == title)
    #expect(shown.body == body)
  }

  @Test(
    arguments: [
      nil, .null, 3, [:], ["kind": "dance"], ["kind": "use"], ["kind": "ask", "question": ""],
      ["kind": "run", "command": 3], ["kind": "run", "command": "a", "moreLines": 0],
      ["kind": "run", "command": "a", "moreLines": "2"], ["kind": "edit", "file": "a", "moreFiles": 1.5],
      ["kind": "edit"], ["kind": "turn-ended", "session": "s", "reason": "end_turn"],
      ["kind": "run", "command": .string(String(repeating: "x", count: 401))],
      // Its words would not fit where the command alone does.
      ["kind": "run", "command": .string(String(repeating: "x", count: 400))],
    ] as [JSONValue?])
  func keepsTheTextAsSentWhenThePartsCannotSayIt(parts: JSONValue?) throws {
    let shown = try notification("permission", parts)
    #expect(shown.title == "修登录 · 已完成")
    #expect(shown.body == "原文")
  }

  @Test func keepsTheTextOfATurnWithMalformedParts() throws {
    for parts: JSONValue in [
      ["kind": "turn-ended"], ["kind": "turn-ended", "session": "s", "reason": "tired"], ["kind": "permission"],
      ["kind": "turn-ended", "session": "s", "reply": "r", "changedFiles": -1],
    ] {
      let shown = try notification("turn-ended", parts)
      #expect(shown.title == "修登录 · 已完成")
      #expect(shown.body == "原文")
    }
  }

  @Test func leavesTheAnswersToTheHost() throws {
    let answers: [String: JSONValue] = [
      "requestId": "r-1", "agentId": "codex",
      "actions": ["allow": ["optionId": "allow", "label": "允许"], "deny": ["optionId": "deny", "label": "拒绝"]],
    ]
    let parts: JSONValue = ["kind": "run", "command": "npm test"]
    let plain = try notification("permission", nil, answers)
    let worded = try notification("permission", parts, answers)
    #expect(worded.notice.requestText == "Wants to run npm test")
    #expect(plain.notice.requestText == "原文")
    var wordedNotice = worded.notice
    var plainNotice = plain.notice
    wordedNotice.requestText = nil
    plainNotice.requestText = nil
    #expect(wordedNotice == plainNotice)
    #expect(worded.category == PushNotice.permissionCategory)
    // Without the host's answers the parts add none.
    #expect(try notification("permission", parts, ["requestId": "r-1"]).category == "")
    let live = answers.merging(["count": 1]) { _, new in new }
    var wordedLive = try #require(LiveActivityShown(try content("waiting", parts, live)).answer)
    var plainLive = try #require(LiveActivityShown(try content("waiting", nil, live)).answer)
    #expect(wordedLive.requestText == "Wants to run npm test")
    #expect(plainLive.requestText == "原文")
    wordedLive.requestText = nil
    plainLive.requestText = nil
    #expect(wordedLive == plainLive)
  }

  @Test func addsNothingWhereDetailsAreOff() throws {
    var hidden = try content("permission", ["kind": "run", "command": "npm test"])
    hidden.title = nil
    hidden.body = nil
    #expect(try #require(PushPresentation(hidden)).body.contains("npm") == false)
    var waiting = try content("waiting", ["kind": "run", "command": "npm test"], ["count": 1])
    waiting.title = nil
    waiting.body = nil
    #expect(LiveActivityShown(waiting).text == nil)
  }
}
