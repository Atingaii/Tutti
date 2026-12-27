import Foundation
import Testing

@testable import KettuKit

/// The cases of `src/shared/empty-reply.test.ts` in KettuAI/Kettu, over entries as a host sends them.
@Suite struct EmptyReplyTests {
  private static func user(_ id: String = "ask", _ text: String = "Why is the build slow?", _ more: JSONObject = [:])
    -> ThreadEntry
  {
    var json: JSONObject = ["kind": "user", "id": .string(id), "content": [["type": "text", "text": .string(text)]]]
    json.merge(more) { _, new in new }
    return ThreadEntry(json: json)
  }

  private static func agent(_ markdown: String, id: String = "agent", attachments: JSONValue = []) -> ThreadEntry {
    ThreadEntry(
      json: [
        "kind": "agent", "id": .string(id), "markdown": .string(markdown), "attachments": attachments,
        "streaming": false,
      ])
  }

  private static let thought = ThreadEntry(
    json: ["kind": "thought", "id": "thought", "markdown": "Let me think.", "streaming": false])

  private static func notice(_ more: JSONObject = [:]) -> ThreadEntry {
    var json: JSONObject = ["kind": "notice", "id": "notice", "severity": "info", "title": "Something happened"]
    json.merge(more) { _, new in new }
    return ThreadEntry(json: json)
  }

  private static func end(_ id: String = "end", _ reason: String = "end_turn") -> ThreadEntry {
    ThreadEntry(json: ["kind": "turn_end", "id": .string(id), "stopReason": .string(reason), "durationMs": 90_000])
  }

  private static func other(_ kind: String, _ more: JSONObject = [:]) -> ThreadEntry {
    var json: JSONObject = ["kind": .string(kind), "id": .string(kind)]
    json.merge(more) { _, new in new }
    return ThreadEntry(json: json)
  }

  private func empty(_ entries: ThreadEntry...) -> Bool {
    EmptyReply.prompt(endingAt: "end", in: entries) != nil
  }

  @Test func findsATurnThatEndedOnNothing() {
    let turns: [[ThreadEntry]] = [
      [Self.thought, Self.agent("\n")],
      [Self.agent(" \t\n\u{a0}")],
      [Self.thought],
      [],
      [Self.notice(["configWarning": [:]]), Self.agent("\n")],
      [Self.notice(["restarted": true])],
      [Self.notice(["runsOn": ["providerId": nil]])],
    ]
    for entries in turns {
      #expect(EmptyReply.prompt(endingAt: "end", in: [Self.user()] + entries + [Self.end()])?.id == "ask")
    }
  }

  @Test func leavesOutATurnWithAnythingToShow() {
    let turns: [[ThreadEntry]] = [
      [Self.thought, Self.agent("Because of the cache.")],
      [Self.agent("Done.", id: "first"), Self.agent("\n")],
      [Self.agent("", attachments: [["kind": "link", "uri": "file:///a", "name": "a"]])],
      [
        Self.other(
          "tool", ["title": "Read", "toolKind": "read", "status": "completed", "content": [], "locations": []]),
        Self.agent("\n"),
      ],
      [Self.other("artifact")],
      [Self.other("subagent", ["sessionId": "s-2"])],
      [Self.other("session_started", ["sessionId": "s-2"])],
      [Self.other("session_message", ["content": [["type": "text", "text": "Done"]], "senderId": "s-2"])],
      [Self.other("plan", ["items": []])],
      [Self.other("genui")],
      [Self.other("compaction", ["status": "completed", "summary": ""])],
      [Self.other("something_new")],
      [Self.notice()],
      [Self.notice(["severity": "error"])],
      [Self.user("steer", "And this", ["steered": true]), Self.agent("\n")],
    ]
    for entries in turns {
      #expect(EmptyReply.prompt(endingAt: "end", in: [Self.user()] + entries + [Self.end()]) == nil)
    }
  }

  @Test(arguments: ["cancelled", "max_tokens", "max_turn_requests", "refusal", "a_reason_to_come"])
  func leavesOutATurnThatDidNotEndOnItsOwn(reason: String) {
    #expect(!empty(Self.user(), Self.thought, Self.agent("\n"), Self.end("end", reason)))
  }

  @Test func leavesOutATurnThatHasNotEnded() {
    let entries = [Self.user(), Self.agent("\n")]
    #expect(EmptyReply.prompt(endingAt: "agent", in: entries) == nil)
    #expect(EmptyReply.prompt(endingAt: "end", in: entries) == nil)
  }

  @Test(arguments: [
    ("/compact", false), ("  /review the diff", false), ("/tmp/build.log is long, why?", true),
    ("What does /compact do?", true),
  ])
  func tellsACommandFromAMessage(text: String, found: Bool) {
    #expect(empty(Self.user("ask", text), Self.end()) == found)
  }

  @Test func leavesOutAnExpandedCommandAndMessagesThatAskForNoAnswer() {
    let command: JSONValue = [
      "type": "text", "text": "x", "command": ["name": "x", "sent": "y", "origin": ["kind": "user"]],
    ]
    #expect(!empty(Self.user("ask", "x", ["content": [command]]), Self.end()))
    #expect(!empty(Self.user("ask", "x", ["approval": true]), Self.end()))
    #expect(!empty(Self.user("ask", "x", ["shown": true]), Self.end()))
  }

  @Test func leavesOutTheRoundsBackgroundWorkSetsOff() {
    let before = [Self.user(), Self.agent("Started.", id: "first"), Self.end("before")]
    let ended = Self.notice(["backgroundEnded": true])
    #expect(
      EmptyReply.prompt(endingAt: "end", in: before + [ended, Self.thought, Self.agent("\n"), Self.end()]) == nil)
    #expect(EmptyReply.prompt(endingAt: "end", in: before + [Self.agent("\n"), Self.end()]) == nil)
    // The empty end itself, once the agent went on after it.
    #expect(!empty(Self.user(), Self.end(), ended, Self.agent("All done."), Self.end("after")))
    #expect(!empty(Self.user(), Self.end(), Self.agent("All done."), Self.end("after")))
  }

  @Test func saysNothingOfATurnWhoseMessageIsNotLoaded() {
    #expect(!empty(Self.thought, Self.agent("\n"), Self.end()))
    #expect(!empty(Self.other("takeover", ["from": "a", "to": "b"]), Self.thought, Self.end()))
  }

  @Test func stillFindsAnEarlierTurnAndLooksAtNoOtherTurn() {
    let entries = [
      Self.user(), Self.agent("\n"), Self.end(), Self.user("next"), Self.agent("Here it is.", id: "reply"),
      Self.end("after"),
    ]
    #expect(EmptyReply.prompt(endingAt: "end", in: entries) != nil)
    #expect(EmptyReply.prompt(endingAt: "after", in: entries) == nil)
    // A turn read on its own, as the rows are made.
    #expect(EmptyReply.prompt(endingAt: "end", in: entries[..<3]) != nil)
  }

  @Test func aLineAboutWhereAReplyWentHidesNothing() {
    let line = Self.other("bot_channel_reply", ["status": "sent"])
    #expect(empty(Self.user(), line, Self.thought, Self.end()))
    #expect(empty(Self.user(), Self.thought, Self.end(), line))
  }

  @Test func looksAtTheLatestTurnThatEnded() {
    func endedEmpty(_ entries: [ThreadEntry]) -> Bool {
      Rewind.lastTurnEndId(in: entries).map { EmptyReply.prompt(endingAt: $0, in: entries) != nil } ?? false
    }
    let answered = [Self.user("first"), Self.agent("Because.", id: "a1"), Self.end("one")]
    let nothing = [Self.user("second"), Self.agent("\n"), Self.end("two")]
    let tool = Self.other(
      "tool", ["title": "Read", "toolKind": "read", "status": "completed", "content": [], "locations": []])
    #expect(!endedEmpty([]))
    #expect(!endedEmpty([Self.user("first"), Self.thought]))
    #expect(!endedEmpty(answered))
    #expect(endedEmpty(answered + nothing))
    #expect(endedEmpty(answered + nothing + [Self.user("third")]))
    #expect(!endedEmpty(answered + [Self.user("second"), tool, Self.end("two")]))
  }

  private static func turn(_ more: JSONObject = [:]) -> [ThreadEntry] {
    [user("ask", "Why is the build slow?", more), agent("\n"), end()]
  }

  private func retry(_ entries: [ThreadEntry], origin: SessionOrigin = .user) -> String? {
    EmptyReply.retryPrompt(endingAt: "end", in: entries, origin: origin)?.id
  }

  @Test func offersRetryForTheMessageOfTheLatestTurn() {
    #expect(retry(Self.turn()) == "ask")
    #expect(retry(Self.turn() + [Self.notice(["severity": "warning"])]) == "ask")
  }

  @Test func offersNoRetryOnceAnotherMessageWentOrAFailureFollowed() {
    #expect(retry(Self.turn() + [Self.user("next")]) == nil)
    #expect(retry(Self.turn() + [Self.notice(["severity": "error"])]) == nil)
  }

  @Test func offersNoRetryForAMessageTheUserDidNotSendHere() {
    #expect(retry(Self.turn(["kettu": true])) == nil)
    #expect(retry(Self.turn(["from": ["sessionId": "s-2"]])) == nil)
    #expect(retry(Self.turn(["channel": ["channelKey": "k", "title": "Telegram"]])) == nil)
    // One this version cannot read still came from a channel.
    #expect(retry(Self.turn(["channel": [:]])) == nil)
    #expect(retry(Self.turn(), origin: .botWork) == nil)
    #expect(retry(Self.turn(), origin: .subagent) == nil)
  }
}
