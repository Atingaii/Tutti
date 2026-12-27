import Foundation
import Synchronization
import Testing

@testable import KettuKit

/// A host that runs each `requestId` once, and whose answers can be lost on the way back.
private final class LossyHost: HostChannel {
  struct State {
    var ran: [String] = []
    var ids: [String] = []
    var known: Set<String> = []
    var lost = 0
    var checks = 0
    var knowsChecks = true
  }

  let state = Mutex(State())

  func loseAnswers(_ count: Int) { state.withLock { $0.lost = count } }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    try state.withLock { state in
      if method == "sessions.checkSend" {
        state.checks += 1
        guard state.knowsChecks else { throw HostRequestError(code: "unknown_method", message: "") }
        return ["sent": .bool(state.known.contains(params["requestId"]?.stringValue ?? ""))]
      }
      let id = params["requestId"]?.stringValue
      if let id { state.ids.append(id) }
      if id.map({ state.known.insert($0).inserted }) ?? true { state.ran.append(method) }
      if state.lost > 0 {
        state.lost -= 1
        throw HostRequestError(code: "host_restarted", message: "")
      }
      return ["itemId": nil]
    }
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

private let dropped = HostRequestError(code: "host_restarted", message: "")
private let refused = HostRequestError(code: "invalid_params", message: "No")

@Suite struct PendingSendTests {
  private func next(_ before: PendingSend?, _ text: String, options: String = "a") -> PendingSend {
    .next(after: before, scope: "s1", message: PendingSend.message(text: text), options: options)
  }

  @Test func everySendCarriesItsId() async throws {
    let session: JSONValue = ["id": "s2", "agentId": "codex", "title": nil, "status": "idle"]
    let channel = CallRecorder(["sessions.delegate": session])
    let client = HostClient(channel: channel)
    let text: [UserContent] = [.text("Go")]
    try await client.prompt("s1", content: text, requestId: "r1")
    _ = try await client.queue("s1", content: text, requestId: "r1")
    try await client.switchAgent("s1", agentId: "codex", content: text, requestId: "r1")
    try await client.sideAsk("s1", question: "Why?", requestId: "r1")
    _ = try? await client.delegate("s1", agentId: "codex", content: text, requestId: "r1")
    _ = try? await client.sendBotChat(botId: "b1", chatId: "main", text: "Go", requestId: "r1")
    #expect(channel.requests.count == 6)
    #expect(channel.requests.allSatisfy { $0.params["requestId"] == "r1" })
    try await client.prompt("s1", content: text)
    #expect(channel.last?.params["requestId"] == nil)
  }

  @Test func onlyAnUnchangedRetryKeepsTheId() throws {
    let first = next(nil, "Run the tests")
    let kept = try #require(first.failed(with: dropped))
    #expect(kept.unsure)
    #expect(next(kept, "Run the tests").requestId == first.requestId)
    #expect(next(kept, " Run the tests\n").requestId == first.requestId)
    #expect(next(kept, "Run all the tests").requestId != first.requestId)
    #expect(next(kept, "Run the tests", options: "b").requestId != first.requestId)
    // Confirmed, or refused by the host: a new send.
    #expect(next(nil, "Run the tests").requestId != first.requestId)
    #expect(first.failed(with: refused) == nil)
  }

  @Test func theMessageIsItsTextAttachmentsMentionsAndComments() {
    let plain = PendingSend.message(text: "Fix")
    #expect(plain == PendingSend.message(text: "Fix"))
    #expect(plain != PendingSend.message(text: "Fix", attachments: ["a1"]))
    #expect(PendingSend.message(text: "Fix", attachments: ["x"]) != PendingSend.message(text: "Fix", surfaces: ["x"]))
    #expect(plain != PendingSend.message(text: "Fix", comments: [PassageComment(passage: "p", note: "n")]))
    // A comment is the same one after it was put back.
    #expect(
      PendingSend.message(text: "", comments: [PassageComment(passage: "p", note: "n")])
        == PendingSend.message(text: "", comments: [PassageComment(passage: "p", note: "n")]))
  }

  @Test func aSendThatMayHaveArrivedStaysSoWhateverTheNextTrySays() throws {
    let kept = try #require(next(nil, "Go").failed(with: HostRequestError(code: "timeout", message: "")))
    #expect(kept.failed(with: refused) == kept)
    #expect(kept.failed(with: HostRequestError(code: "offline", message: "")) == kept)
    // Never left the phone.
    #expect(next(nil, "Go").failed(with: HostRequestError(code: "offline", message: "")) == nil)
  }

  @Test func outlivesTheAppWithTheDraftAndTheHeldMessages() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "kettu-pending-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let kept = try #require(next(nil, "Go").failed(with: dropped))
    let held = next(nil, "Later")
    let store = DraftStore(folder: folder, delay: 60)
    await store.saveAndFlush(
      SessionDraft(text: "Go", held: [.init(text: "Later", pending: held)], pending: kept), for: "s1", on: "h1")
    let read = try #require(DraftStore(folder: folder, delay: 60).draft("s1", on: "h1"))
    #expect(read.pending == kept)
    #expect(read.held.first?.pending == held)
    // Nothing left to send: the send goes with the draft.
    #expect(SessionDraft(text: "", pending: kept).isEmpty)
  }

  @Test func readsDraftsFromBeforeSendsHadIds() throws {
    let old: JSONValue = [
      "text": "Go", "items": [], "surfaces": [],
      "held": [["text": "Later", "comments": [], "items": [], "surfaces": []]],
    ]
    let draft = try old.decode(as: SessionDraft.self)
    #expect(draft.pending == nil && draft.held.first?.pending == nil)
  }

  @MainActor @Test func asksUntilTheHostSaysItArrived() async throws {
    let host = LossyHost()
    let pending = next(nil, "Go")
    var waited: [Duration] = []
    let arrived = await pending.confirm(
      with: HostClient(channel: host), isCurrent: { true },
      wait: {
        waited.append($0)
        if waited.count == 3 { host.state.withLock { _ = $0.known.insert(pending.requestId) } }
      })
    #expect(arrived)
    #expect(waited == Array(PendingSend.waits[1...3]))
  }

  @MainActor @Test func stopsAskingAnOldHostAndForASendNobodyWaitsFor() async throws {
    let host = LossyHost()
    let client = HostClient(channel: host)
    #expect(await next(nil, "Go").confirm(with: client, isCurrent: { false }, wait: { _ in }) == false)
    #expect(host.state.withLock { $0.checks } == 0)
    host.state.withLock { $0.knowsChecks = false }
    #expect(await next(nil, "Go").confirm(with: client, isCurrent: { true }, wait: { _ in }) == false)
    #expect(host.state.withLock { $0.checks } == 1)
  }
}

@MainActor @Suite struct SendOnceTests {
  private func send(
    _ once: SendOnce, _ host: LossyHost, _ text: String = "Continue",
    arrived: @escaping @MainActor @Sendable () -> Void = {}
  )
    async throws
  {
    let client = HostClient(channel: host)
    _ = try await once(
      from: "continue", on: "h1", to: "s1", sent: text, client: client, arrived: arrived,
      send: { try await client.queue("s1", content: [.text(text)], requestId: $0) })
  }

  @Test func aRetryAfterALostAnswerRunsOnce() async throws {
    let host = LossyHost()
    // Never asks the host, as while it is away.
    let once = SendOnce(wait: { _ in throw CancellationError() })
    host.state.withLock { $0.knowsChecks = false }
    host.loseAnswers(1)
    await #expect(throws: HostRequestError.self) { try await send(once, host) }
    try await send(once, host)
    #expect(host.state.withLock { $0.ran.count } == 1)
    #expect(host.state.withLock { Set($0.ids).count } == 1)
    // The same words after the first were confirmed are another message.
    try await send(once, host)
    #expect(host.state.withLock { $0.ran.count } == 2)
  }

  @Test func theSameCommentsSentAgainAfterALostAnswerRunOnce() async throws {
    let host = LossyHost()
    let once = SendOnce(wait: { _ in throw CancellationError() })
    host.state.withLock { $0.knowsChecks = false }
    let client = HostClient(channel: host)
    var texts: [String] = []
    func thread(_ id: String, _ body: String) -> CommentThread {
      CommentThread(
        id: id, anchor: .page(version: 1, page: nil),
        comments: [ArtifactComment(author: .init(person: "me"), createdAt: 0, body: body)])
    }
    func send(_ threads: [CommentThread], version: Int = 1) async throws {
      let message = Comments.message(artifactId: "a1", title: "Plan", version: version, threads: threads)
      texts.append(message.text)
      _ = try await once(
        from: "comments:a1", on: "h1", to: "s1", sent: message.sent, client: client,
        send: { try await client.queue("s1", content: [.text(message.text)], requestId: $0) })
    }
    let one = [thread("t1", "Shorter")]
    host.loseAnswers(1)
    await #expect(throws: HostRequestError.self) { try await send(one) }
    try await send(one)
    #expect(host.state.withLock { $0.ran.count } == 1)
    #expect(host.state.withLock { Set($0.ids).count } == 1)
    #expect(texts[0] != texts[1])

    // Anything else to say after a lost answer is another message.
    host.loseAnswers(1)
    await #expect(throws: HostRequestError.self) { try await send(one) }
    try await send(one + [thread("t2", "Add a date")])
    try await send([thread("t1", "Longer")])
    try await send(one, version: 2)
    #expect(host.state.withLock { $0.ran.count } == 5)
    #expect(host.state.withLock { Set($0.ids).count } == 5)
  }

  @Test func saysWhenALostSendHadArrived() async throws {
    let host = LossyHost()
    let once = SendOnce(wait: { _ in })
    host.loseAnswers(1)
    await withCheckedContinuation { done in
      Task { try? await send(once, host, arrived: { done.resume() }) }
    }
    // Confirmed, so the same words are a new message.
    try await send(once, host)
    #expect(host.state.withLock { $0.ran.count } == 2)
  }

  @Test func workHandedOverAgainAfterALostAnswerGetsTheFirstWorktree() async throws {
    let host = StartingHost()
    let once = SendOnce(wait: { _ in })
    let client = HostClient(channel: host)
    func start(_ text: String = "Continue") async throws -> SessionSummary {
      try await once.startSession(
        from: "s1", on: "h1", agentId: "codex", projectPath: "/repo", prompt: [.text(text)],
        worktree: NewWorktree(base: "HEAD", branch: nil), client: client)
    }
    host.state.withLock { $0.lost = 2 }
    for _ in 0..<2 {
      await #expect(throws: HostRequestError.self) { try await start() }
      // Whatever the host was asked meanwhile has been answered.
      for _ in 0..<100 { await Task.yield() }
    }
    let first = try await start()
    #expect(first.id == "made-1")
    #expect(host.state.withLock { $0.worktrees } == 1)
    // Other work, or the same once the first was answered, is a start of its own.
    #expect(try await start("Something else").id == "made-2")
    #expect(try await start().id == "made-3")
  }

  @Test func aNewSessionPressedAgainAfterALostAnswerIsTheFirstOne() async throws {
    let host = StartingHost()
    let once = SendOnce(wait: { _ in })
    let client = HostClient(channel: host)
    func press(_ start: SessionStart) async throws -> String {
      try await once.startSession(start, on: "h1", client: client).id
    }
    let picks = SessionStart.Picks(options: ["model": .string("large")])
    let first = SessionStart(
      agentId: "codex", projectPath: "/repo", prompt: [.text("Fix the test")],
      options: ["model": .string("large"), "mode": .string("ask")], preparedId: "p1",
      worktree: NewWorktree(base: "main", branch: nil), provider: .official, picks: picks)
    host.state.withLock { $0.lost = 1 }
    await #expect(throws: HostRequestError.self) { try await press(first) }
    // The prepared session went with the connection, and what the page read from it.
    var again = first
    again.preparedId = "p2"
    again.options = ["model": .string("large")]
    again.worktree = NewWorktree(base: "HEAD", branch: nil)
    again.provider = nil
    #expect(try await press(again) == "made-1")
    #expect(host.state.withLock { $0.worktrees } == 1)
    // Answered: the next one is a session of its own.
    #expect(try await press(first) == "made-2")
  }

  @Test func aNewSessionChangedAfterALostAnswerIsAnother() async throws {
    let first = SessionStart(
      agentId: "codex", projectPath: "/repo", prompt: [.text("Fix the test")], parentId: "s1",
      worktree: NewWorktree(base: "main", branch: nil), picks: .init())
    let changes: [(inout SessionStart) -> Void] = [
      { $0.agentId = "claude-code" }, { $0.projectPath = nil }, { $0.prompt = [.text("Fix all tests")] },
      { $0.parentId = "s2" }, { $0.parentId = nil }, { $0.role = "reviewer" }, { $0.worktree = nil },
      { $0.worktree?.branch = "fix" }, { $0.picks.base = "dev" }, { $0.picks.options = ["mode": .string("ask")] },
      { $0.picks.provider = .official },
      { $0.picks.provider = .provider(SessionProviderView(providerId: "p", model: "m")) },
    ]
    for change in changes {
      let host = StartingHost()
      let once = SendOnce(wait: { _ in })
      let client = HostClient(channel: host)
      host.state.withLock { $0.lost = 1 }
      await #expect(throws: HostRequestError.self) { try await once.startSession(first, on: "h1", client: client) }
      var changed = first
      change(&changed)
      #expect(try await once.startSession(changed, on: "h1", client: client).id == "made-2")
      #expect(try await once.startSession(first, on: "h1", client: client).id == "made-1")
    }
  }
}

/// A host that makes one session and worktree for each `requestId` and answers a repeat with them.
private final class StartingHost: HostChannel {
  struct State {
    var made: [String: String] = [:]
    var worktrees = 0
    var lost = 0
  }

  let state = Mutex(State())

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    try state.withLock { state in
      if method == "sessions.checkSend" {
        return ["sent": .bool(state.made[params["requestId"]?.stringValue ?? ""] != nil)]
      }
      let key = params["requestId"]?.stringValue ?? UUID().uuidString
      if state.made[key] == nil {
        if params["worktree"] != nil { state.worktrees += 1 }
        state.made[key] = "made-\(state.made.count + 1)"
      }
      if state.lost > 0 {
        state.lost -= 1
        throw dropped
      }
      return [
        "id": .string(state.made[key]!), "agentId": "codex", "projectPath": "/repo", "scratch": false,
        "status": "idle", "attention": "none", "permissionCount": 0, "createdAt": 1, "updatedAt": 1, "origin": "user",
        "missing": false,
      ]
    }
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

/// What a host says of a send the app closed on, answer by answer.
private final class CheckingHost: HostChannel {
  let answers: Mutex<[Result<JSONValue, any Error>]>

  init(_ answers: [Result<JSONValue, any Error>]) { self.answers = Mutex(answers) }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    try answers.withLock { $0.isEmpty ? .failure(dropped) : $0.removeFirst() }.get()
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

@MainActor @Suite struct SendFateTests {
  private let send = PendingSend(scope: "s1", message: "m", options: "a")

  private func fate(_ answers: [Result<JSONValue, any Error>]) async -> PendingSend.Fate? {
    await send.fate(with: HostClient(channel: CheckingHost(answers)), wait: { _ in })
  }

  @Test(.timeLimit(.minutes(1))) func theHostSaysWhetherASendRan() async {
    #expect(await fate([.success(["sent": true])]) == .arrived)
    #expect(await fate([.success(["sent": false])]) == .missing)
    // One still running there, or a host not reached, is asked again.
    #expect(await fate([.success(["sent": false, "pending": true]), .success(["sent": true])]) == .arrived)
    let offline = HostRequestError(code: "offline", message: "")
    #expect(await fate([.failure(offline), .success(["sent": false])]) == .missing)
    #expect(await fate([.failure(HostRequestError(code: "unknown_method", message: ""))]) == .unknown)
    // Never reached: nothing is decided, and the message stays kept.
    #expect(await fate([]) == nil)
  }

  @Test(.timeLimit(.minutes(1))) func aMessageOnItsWayKeepsTheDraftFile() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "kettu-sending-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let draft = SessionDraft(text: "", sending: [.init(text: "Go", pending: send)])
    #expect(!draft.isEmpty)
    let store = DraftStore(folder: folder, delay: 60)
    await store.saveAndFlush(draft, for: "s1", on: "h1")
    #expect(DraftStore(folder: folder).draft("s1", on: "h1") == draft)
    let old: JSONValue = ["text": "Go", "items": [], "surfaces": []]
    #expect(try old.decode(as: SessionDraft.self).sending.isEmpty)
  }

  @Test(.timeLimit(.minutes(1))) func aMessageOfAttachmentsAloneOutlastsTheWritesQueuedBeforeIt() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "kettu-sending-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = DraftStore(folder: folder, delay: 0.05)
    let attachment = Attachment(id: "a1", type: "file", name: "notes.pdf")
    let sending = SessionDraft(
      text: "", sending: [.init(text: "", items: [.init(attachment: attachment)], pending: send)])
    // What the box saved on its way to empty: typing not written yet, then its removal.
    store.save(SessionDraft(text: "typed"), for: "s1", on: "h1")
    store.save(SessionDraft(text: ""), for: "s1", on: "h1")
    store.save(sending, for: "s1", on: "h1", immediate: true)
    // Past the delayed write, which must not take the message with it.
    try await Task.sleep(for: .milliseconds(300))
    #expect(DraftStore(folder: folder).draft("s1", on: "h1") == sending)
    // Answered, it goes, so the next launch has nothing to ask about.
    store.save(SessionDraft(text: ""), for: "s1", on: "h1", immediate: true)
    await store.flushAndWait()
    #expect(DraftStore(folder: folder).draft("s1", on: "h1") == nil)
  }
}
