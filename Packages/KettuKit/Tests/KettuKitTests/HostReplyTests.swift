import Foundation
import Testing

@testable import KettuKit

// What the device makes of a host's answer that is not whole: half an emoji, as hosts before
// 0.1.99 cut summaries, and worse.

/// A session's summary as the hosts write it, its last turn's summary given as JSON text.
func summaryText(_ id: String, lastSummary: String = "Done") -> String {
  #"{"id":"\#(id)","agentId":"codex","projectPath":"/tmp/project","scratch":false,"title":"Title \#(id)","#
    + #""status":"ready","attention":"none","permissionCount":0,"createdAt":1,"updatedAt":2,"parentId":null,"#
    + #""origin":"user","description":null,"missing":false,"branch":null,"pr":null,"model":null,"pinnedAt":null,"#
    + #""archivedAt":null,"lastTurn":{"reason":"end_turn","endedAt":3,"summary":"\#(lastSummary)"}}"#
}

func listText(_ sessions: [String], revision: Int = 7) -> Data {
  Data(#"{"revision":\#(revision),"full":true,"changed":[\#(sessions.joined(separator: ","))],"removed":[]}"#.utf8)
}

/// What a host before 0.1.99 kept of a reply whose 140th UTF-16 unit fell inside an emoji.
private let cutSummary = String(repeating: "a", count: 139) + #"\ud83c"#

@Suite struct HostReplies {
  @Test(arguments: [
    (#""x\ud83c""#, "x\u{FFFD}"),
    (#""\uD83C and on""#, "\u{FFFD} and on"),
    (#""\udf0d first""#, "\u{FFFD} first"),
    (#""\ud83c\n""#, "\u{FFFD}\n"),
    // The first half stands alone; the pair after it is whole.
    (#""\ud83c\ud83c\udf0d""#, "\u{FFFD}🌍"),
    (#""\ud83c\ud83c""#, "\u{FFFD}\u{FFFD}"),
    (#""\udf0d\ud83c""#, "\u{FFFD}\u{FFFD}"),
    // An escaped backslash before a u is no escape of a character.
    (#""\\ud83c \ud83c""#, #"\ud83c "# + "\u{FFFD}"),
    (#""🌍\ud83c""#, "🌍\u{FFFD}"),
  ])
  func readsHalfAnEmojiAsTheReplacementCharacter(json: String, text: String) throws {
    #expect(try JSONValue(parsing: Data(json.utf8)) == .string(text))
  }

  @Test func replacesHalvesInNamesAndLeavesTheRest() throws {
    let json = #"{"a\ud83c":1,"b":["🌍","\ud83c\udf0d","👨‍👩‍👧‍👦","\ud83d\ude00\ud83d"],"c":"\u4f1a\u8bdd"}"#
    #expect(
      try JSONValue(parsing: Data(json.utf8)) == [
        "a\u{FFFD}": 1, "b": ["🌍", "🌍", "👨‍👩‍👧‍👦", "😀\u{FFFD}"], "c": "会话",
      ])
  }

  @Test func leavesWholeTextAsItWas() throws {
    let text = #"{"a":"🌍 \ud83c\udf0d \uD83D\uDE00 👩🏽‍💻 \\ud83c \ufffd \u0000 é"}"#
    #expect(
      try JSONValue(parsing: Data(text.utf8)) == ["a": .string("🌍 🌍 😀 👩🏽‍💻 \\ud83c \u{FFFD} \0 é")])
  }

  @Test(arguments: [#""\ud83""#, #""\ud8"#, #"{"a":"\ud83c"#, #""\ud83c\x""#, "{nope", ""])
  func stillRefusesTextThatIsBrokenBeyondThat(json: String) {
    #expect(throws: (any Error).self) { try JSONValue(parsing: Data(json.utf8)) }
  }

  @Test(arguments: [false, true])
  func opensAStreamedListWithOneBrokenSummary(deflated: Bool) async throws {
    let setup = await Setup()
    let list = listText([summaryText("a"), summaryText("b", lastSummary: cutSummary), summaryText("c")])
    await setup.host.answerRaw { $0 == "sessions.list" ? .streamed([list], deflated: deflated) : nil }
    let channel = setup.channel()
    let recorder = Recorder(channel.messages())
    let sync = try await HostClient(channel: channel).sessionsSync(since: 0)
    #expect(sync.sessions.map(\.id) == ["a", "b", "c"])
    #expect(sync.sessions[1].lastTurn?.summary == String(repeating: "a", count: 139) + "\u{FFFD}")
    #expect(sync.sessions[2].lastTurn?.summary == "Done")
    try await recorder.until { $0.states.contains(.connected) }
    #expect(recorder.states == [.connecting, .connected])
    await channel.stop()
  }

  /// The stream's messages may end anywhere, inside an escape or between the halves of a pair.
  @Test(arguments: [(#"\ud83c"#, "\u{FFFD}"), (#"\ud83c\udf0d"#, "🌍"), ("🌍", "🌍")])
  func readsAnEscapeCutBetweenTwoPartsOfAStream(written: String, read: String) async throws {
    let setup = await Setup()
    let list = listText([summaryText("a", lastSummary: "x\(written)"), summaryText("b")])
    let start = try #require(list.range(of: Data(written.utf8))).lowerBound
    let channel = setup.channel()
    let recorder = Recorder(channel.messages())
    let client = HostClient(channel: channel)
    for offset in 1..<Data(written.utf8).count {
      let parts = [Data(list[..<(start + offset)]), Data(list[(start + offset)...])]
      await setup.host.answerRaw { $0 == "sessions.list" ? .streamed(parts) : nil }
      let sync = try await client.sessionsSync(since: 0)
      #expect(sync.sessions.map(\.id) == ["a", "b"])
      #expect(sync.sessions.first?.lastTurn?.summary == "x\(read)")
    }
    try await recorder.until { $0.states.contains(.connected) }
    #expect(recorder.states == [.connecting, .connected])
    await channel.stop()
  }

  @Test func opensAListInOneMessageWithOneBrokenSummary() async throws {
    let setup = await Setup()
    let list = String(decoding: listText([summaryText("a", lastSummary: cutSummary), summaryText("b")]), as: UTF8.self)
    await setup.host.answerRaw { $0 == "sessions.list" ? .inline(list) : nil }
    let channel = setup.channel()
    let recorder = Recorder(channel.messages())
    let sync = try await HostClient(channel: channel).sessionsSync(since: 0)
    #expect(sync.sessions.map(\.id) == ["a", "b"])
    try await recorder.until { $0.states.contains(.connected) }
    #expect(recorder.states == [.connecting, .connected])
    #expect(await setup.host.connections == 1)
    await channel.stop()
  }

  /// Each way the sessions can fail to come, with the stage and code the log names.
  @Test(arguments: [
    (
      TestHost.RawAnswer.streamed([Data(#"{"revision":1,"full":true,"changed":[{"id":"secret""#.utf8)]), "parse", "3840"
    ),
    (.inline(#"{"revision":1,"changed":[{"id":"secret","#), "parse", "3840"),
    (.encoded(Data(repeating: 0xff, count: 64), "deflate"), "inflate", "malformedDeflate"),
    (.encoded(Data("[]".utf8), "secret"), "receive", "encoding"),
    (.inline(#"{"revision":1,"full":true,"removed":[]}"#), "decode", "typeMismatch"),
    (.inline(#""secret""#), "decode", "typeMismatch"),
  ])
  func aListThatCannotBeReadFailsAlone(answer: TestHost.RawAnswer, stage: String, code: String) async throws {
    let setup = await Setup()
    await setup.host.answerLists()
    await setup.host.answerRaw { $0 == "sessions.list" ? answer : nil }
    let channel = setup.channel()
    let recorder = Recorder(channel.messages())
    let lists = await HostClient(channel: channel).lists(since: 0)
    #expect(lists.gaps == [.sessions: .whole])
    #expect(!lists.isInterrupted)

    // The others are taken, and what was known of the sessions stays.
    var cache = HostCache()
    cache.apply(.sessionSummary(try JSONValue(parsing: Data(summaryText("before").utf8)).decode()))
    cache.load(lists)
    #expect(cache.summaries.keys.sorted() == ["before"])
    #expect(cache.projects.map(\.path) == ["/tmp/project", "/tmp/other"])
    #expect(cache.agents.map(\.id) == ["codex"])
    #expect(cache.known == [.projects, .agents, .agentOptions])

    // The log says which method failed where, and nothing of what the host sent.
    guard case .failure(let error) = lists.sessions else { return }
    let line = try #require(ReplyFailure(error)).line("sessions.list", after: .milliseconds(12))
    #expect(line == "sessions.list failed at \(stage): \(code), after 12 ms")

    // The connection goes on.
    #expect(try await channel.request("echo", ["still": "here"]) == ["still": "here"])
    try await recorder.until { $0.states.contains(.connected) }
    #expect(recorder.states == [.connecting, .connected])
    #expect(await setup.host.connections == 1)
    await channel.stop()
  }

  @Test(arguments: ["sessions.list", "projects.list", "agents.list", "agents.options"])
  func oneListThatFailsLeavesTheOthers(method: String) async throws {
    let setup = await Setup()
    await setup.host.answerLists()
    let channel = setup.channel()
    let recorder = Recorder(channel.messages())
    let client = HostClient(channel: channel)
    var cache = HostCache()
    cache.load(await client.lists(since: 0))
    #expect(cache.known == [.sessions, .projects, .agents, .agentOptions])
    let before = cache

    let list = try #require(
      [
        "sessions.list": .sessions, "projects.list": .projects, "agents.list": .agents, "agents.options": .agentOptions,
      ][
        method] as HostList?)
    await setup.host.answerLists(failing: method)
    let refused = await client.lists(since: 0)
    #expect(refused.gaps == [list: .whole])
    cache.load(refused)
    #expect(cache.summaries == before.summaries)
    #expect(cache.projects == before.projects)
    #expect(cache.agents == before.agents)
    #expect(cache.agentOptions == before.agentOptions)

    // On a device that knew none of them, the others are there all the same.
    var fresh = HostCache()
    fresh.load(refused)
    #expect(fresh.known == before.known.subtracting([list]))
    try await recorder.until { $0.states.contains(.connected) }
    #expect(recorder.states == [.connecting, .connected])
    await channel.stop()
  }

  @Test func anItemThatDoesNotFitLeavesTheOthersAndWhatWasKnownOfIt() async throws {
    let setup = await Setup()
    await setup.host.answerLists()
    let channel = setup.channel()
    let recorder = Recorder(channel.messages())
    let client = HostClient(channel: channel)
    var cache = HostCache()
    cache.load(await client.lists(since: 0))

    // One of a kind this version does not know, and one with no id at all.
    let odd = summaryText("b").replacingOccurrences(of: #""updatedAt":2"#, with: #""updatedAt":"today""#)
    let list = listText([summaryText("a", lastSummary: "New"), odd, "7", summaryText("d")])
    await setup.host.answerRaw {
      switch $0 {
      case "sessions.list": .streamed([list])
      case "projects.list": .inline(projectsText(#"7"#, #""Renamed""#))
      default: nil
      }
    }
    let lists = await client.lists(since: 0)
    #expect(lists.gaps == [.sessions: .part, .projects: .part])
    cache.load(lists)
    #expect(cache.summaries.keys.sorted() == ["a", "b", "d"])
    #expect(cache.summaries["a"]?.lastTurn?.summary == "New")
    #expect(cache.summaries["b"]?.updatedAt == 2)
    #expect(cache.projects.map(\.name) == ["project", "Renamed"])
    try await recorder.until { $0.states.contains(.connected) }
    #expect(recorder.states == [.connecting, .connected])
    await channel.stop()
  }

  @Test func aTaskOrTheBotsThatCannotBeReadLeaveTheRest() async throws {
    let setup = await Setup()
    let task =
      #"{"id":"t-1","projectPath":"/tmp/project","title":"Ship it","workflowId":"w","workflowName":"Ship","#
      + #""status":"running","steps":[],"needsYou":false,"error":false,"running":true,"agents":[],"unread":false,"#
      + #""createdAt":1,"updatedAt":2}"#
    await setup.host.answerRaw {
      switch $0 {
      case "tasks.list": .inline("[\(task),{\"id\":\"t-2\"}]")
      case "bots.list": .inline(#"{"bots":[{"id":7}]}"#)
      default: nil
      }
    }
    let channel = setup.channel()
    let recorder = Recorder(channel.messages())
    let client = HostClient(channel: channel)
    let work = await client.work()
    #expect(work.gaps == [.tasks: .part, .bots: .whole])
    var cache = HostCache()
    if case .success(let tasks) = work.tasks { cache.load(tasks: tasks) }
    #expect(cache.tasks.keys.sorted() == ["t-1"])

    // An older host has neither, and one that keeps them from this device says so: nothing failed.
    await setup.host.answerRaw { _ in nil }
    for code in ["unknown_method", "forbidden"] {
      await setup.host.onRequest { _, _, _ in .failure(HostRequestError(code: code, message: "")) }
      #expect(await client.work().gaps.isEmpty)
    }
    try await recorder.until { $0.states.contains(.connected) }
    #expect(recorder.states == [.connecting, .connected])
    await channel.stop()
  }

  @Test func aDroppedConnectionIsNoListThatFailed() {
    for code in ["offline", "host_restarted"] {
      let lost = HostListsReply(
        sessions: .failure(HostRequestError(code: code, message: "")), projects: .failure(CancellationError()),
        agents: .failure(CancellationError()), agentOptions: .failure(CancellationError()))
      #expect(lost.isInterrupted)
    }
  }

  @Test func logsNoWordsAHostPutInItsErrorCode() {
    let error = HostRequestError(code: "Could not read /Users/me/notes", message: "Secret")
    #expect(
      ReplyFailure(error)?.line("projects.list", after: .seconds(2))
        == "projects.list failed at receive: other, after 2000 ms")
    #expect(ReplyFailure(CancellationError()) == nil)
  }

  /// A copy saved while a list was missing says so, so the next launch does not take it for empty.
  @Test func remembersWhichListsWereNeverRead() async throws {
    let setup = await Setup()
    await setup.host.answerLists(failing: "agents.list")
    let channel = setup.channel()
    let recorder = Recorder(channel.messages())
    var cache = HostCache()
    cache.load(await HostClient(channel: channel).lists(since: 0))
    let saved = try JSONDecoder().decode(CachedLists.self, from: JSONEncoder().encode(cache.cached()))
    var restored = HostCache()
    restored.load(saved)
    #expect(restored.loaded)
    #expect(restored.known == [.sessions, .projects, .agentOptions])

    // What a version before this one saved had all of them.
    var older = saved
    older.known = nil
    restored.load(older)
    #expect(restored.known == Set(HostList.allCases))
    try await recorder.until { $0.states.contains(.connected) }
    #expect(recorder.states == [.connecting, .connected])
    await channel.stop()
  }
}

extension TestHost {
  /// Answers the lists a connection starts from, the one named with an error.
  func answerLists(failing: String? = nil) {
    onRequest { method, _, _ in
      if method == failing { return .failure(HostRequestError(code: "internal", message: "It broke")) }
      let text: String? =
        switch method {
        case "sessions.list":
          String(decoding: listText([summaryText("a"), summaryText("b"), summaryText("c")]), as: UTF8.self)
        case "projects.list": projectsText()
        case "agents.list": Self.agents
        case "agents.options": #"[{"agentId":"codex","config":[],"remembered":{},"observedAt":1}]"#
        default: nil
        }
      return text.flatMap { try? JSONValue(parsing: Data($0.utf8)) }.map { .success($0) }
    }
  }

  private static let agents = #"[{"id":"codex","name":"Codex","state":"available","limits":[]}]"#
}

/// `projects.list` with two projects of these names.
private func projectsText(_ first: String = #""project""#, _ second: String = #""other""#) -> String {
  """
  [{"path":"/tmp/project","name":\(first),"missing":false,"lastOpenedAt":2},\
  {"path":"/tmp/other","name":\(second),"missing":false,"lastOpenedAt":1}]
  """
}
