import Foundation
import Synchronization
import Testing

@testable import KettuKit

@Suite("A held message for another agent")
@MainActor
struct HeldSwitchTests {
  private final class Channel: HostChannel, Sendable {
    private struct State {
      var calls: [(method: String, params: JSONValue)] = []
      var failures: [any Error]
    }

    private let state: Mutex<State>

    init(failing failures: [any Error] = []) { state = Mutex(State(failures: failures)) }

    var calls: [(method: String, params: JSONValue)] { state.withLock { $0.calls } }

    func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
      let failure: (any Error)? = state.withLock {
        $0.calls.append((method, params))
        return $0.failures.isEmpty ? nil : $0.failures.removeFirst()
      }
      if let failure { throw failure }
      return ["itemId": "q1"]
    }

    func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
  }

  private struct Message: Identifiable, Sendable {
    let id = UUID()
    let text: String
  }

  private let target = SessionDraft.Held.Switch(
    agentId: "codex", options: ["model": .string("m2"), "fast": .bool(true)], summarize: true,
    provider: .provider(SessionProviderView(providerId: "p1", model: "m2")))

  private let model = ConfigOption(id: "model", name: "Model", category: .model, type: "select", value: .string("m2"))

  private func send(
    _ channel: Channel, step: SessionDraft.Held.Switch.Step, text: String = "go"
  ) async throws -> HeldDelivery {
    try await HostClient(channel: channel).sendHeld(
      "s1", content: [.text(text)], requestId: "r1", to: target, step: step)
  }

  @Test("the pick outlives the app, and a draft saved before still reads")
  func savedWithItsMessage() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = DraftStore(folder: folder, delay: 0)
    let official = SessionDraft.Held.Switch(agentId: "claude-code", provider: .official)
    let held = [
      SessionDraft.Held(text: "one", switchTo: target), SessionDraft.Held(text: "two", switchTo: official),
      SessionDraft.Held(text: "three"),
    ]
    store.save(SessionDraft(text: "", held: held), for: "s1", on: "h1")
    store.flushNow()
    #expect(DraftStore(folder: folder).draft("s1", on: "h1")?.held == held)

    let old = #"{"text":"","items":[],"surfaces":[],"held":[{"text":"a","comments":[],"items":[],"surfaces":[]}]}"#
    let draft = try JSONDecoder().decode(SessionDraft.self, from: Data(old.utf8))
    #expect(draft.held == [SessionDraft.Held(text: "a")])
  }

  @Test("what it does next follows where the session is")
  func steps() {
    let provider = SessionProviderView(providerId: "p1", model: "m2")
    let other = ConfigOption(id: "model", name: "Model", category: .model, type: "select", value: .string("m1"))
    func step(_ agent: String, _ provider: SessionProviderView?, _ config: [ConfigOption], busy: Bool)
      -> SessionDraft.Held.Switch.Step
    {
      target.step(agentId: agent, provider: provider, config: config, isBusy: busy)
    }
    #expect(step("claude-code", provider, [model], busy: false) == .switchAgent)
    #expect(step("claude-code", provider, [model], busy: true) == .wait)
    #expect(step("codex", nil, [model], busy: false) == .switchAgent)
    #expect(step("codex", provider, [model], busy: true) == .queue)
    #expect(step("codex", provider, [other], busy: true) == .wait)
    #expect(step("codex", provider, [other], busy: false) == .setOptions(["model": .string("m2")]))
  }

  @Test("it switches with everything picked, under its own request id")
  func switches() async throws {
    let channel = Channel()
    #expect(try await send(channel, step: .switchAgent) == .switched)
    let call = try #require(channel.calls.first)
    #expect(channel.calls.count == 1)
    #expect(call.method == "sessions.switchAgent")
    #expect(call.params["agentId"] == "codex")
    #expect(call.params["options"] == ["model": "m2", "fast": true])
    #expect(call.params["summarize"] == true)
    #expect(call.params["provider"] == ["providerId": "p1", "model": "m2"])
    #expect(call.params["requestId"] == "r1")
  }

  @Test("once the session is there it queues under the same id, values set first")
  func queues() async throws {
    let channel = Channel()
    let delivery = try await send(channel, step: .setOptions(["model": .string("m2")]))
    #expect(delivery == .queued("q1"))
    #expect(channel.calls.map(\.method) == ["sessions.setConfigOption", "sessions.queue"])
    #expect(channel.calls.last?.params["requestId"] == "r1")
  }

  @Test("while the session is busy it stays, with those behind it in order")
  func waits() async throws {
    let busy = HostRequestError(code: "busy", message: "")
    let steps: [(SessionDraft.Held.Switch.Step, [String])] = [
      (.wait, []),
      (.switchAgent, ["sessions.switchAgent"]),
      (.setOptions(["model": .string("m2")]), ["sessions.setConfigOption"]),
    ]
    for (step, expectedCalls) in steps {
      let channel = Channel(failing: [busy])
      let queue = HeldMessageQueue<Message>()
      queue.append(Message(text: "one"))
      queue.append(Message(text: "two"))
      var back: [String] = []
      let drain = queue.startDrain(
        canSend: { true },
        send: { _ = try await self.send(channel, step: step, text: $0.text) },
        onPutBack: { message, _ in back.append(message.text) },
        persistAndFlush: {})
      await drain?.value
      #expect(queue.messages.map(\.text) == ["one", "two"])
      #expect(back.isEmpty)
      #expect(channel.calls.map(\.method) == expectedCalls)
    }
  }

  @Test("a second held message waits for the session to reflect an earlier switch instead of switching twice")
  func waitsForSwitchConfirmationBeforeDrainingSecondMessage() async throws {
    let channel = Channel()
    let queue = HeldMessageQueue<Message>()
    queue.append(Message(text: "one"))
    queue.append(Message(text: "two"))
    var currentAgent = "claude-code"
    var currentProvider: SessionProviderView? = nil
    var awaitingSwitch: SessionDraft.Held.Switch?

    let firstDrain = queue.startDrain(
      canSend: { true },
      send: { message in
        let step = self.target.step(
          agentId: currentAgent, provider: currentProvider, config: [self.model], isBusy: false,
          awaitingSwitch: awaitingSwitch)
        if case .switched = try await self.send(channel, step: step, text: message.text) {
          if !self.target.matches(agentId: currentAgent, provider: currentProvider) {
            awaitingSwitch = self.target
          }
        }
      },
      onPutBack: { _, _ in Issue.record("Expected held message to wait, not be put back") },
      persistAndFlush: {})
    await firstDrain?.value

    // First message switched; second waited because the host session event had not arrived yet.
    #expect(channel.calls.map(\.method) == ["sessions.switchAgent"])
    #expect(queue.messages.map(\.text) == ["two"])

    // Once the host updates the session to the switched agent/provider, the second message queues.
    currentAgent = "codex"
    currentProvider = SessionProviderView(providerId: "p1", model: "m2")
    if let waiting = awaitingSwitch, waiting.matches(agentId: currentAgent, provider: currentProvider) {
      awaitingSwitch = nil
    }
    let secondDrain = queue.startDrain(
      canSend: { true },
      send: { message in
        let step = self.target.step(
          agentId: currentAgent, provider: currentProvider, config: [self.model], isBusy: true,
          awaitingSwitch: awaitingSwitch)
        _ = try await self.send(channel, step: step, text: message.text)
      },
      onPutBack: { _, _ in Issue.record("Expected second held message to queue") },
      persistAndFlush: {})
    await secondDrain?.value

    #expect(channel.calls.map(\.method) == ["sessions.switchAgent", "sessions.queue"])
    #expect(queue.messages.isEmpty)
  }

  @Test("a refused switch takes what is behind it back too, none of it sent")
  func refused() async {
    let channel = Channel(failing: [HostRequestError(code: "invalid_params", message: "Unknown agent")])
    let queue = HeldMessageQueue<Message>()
    queue.append(Message(text: "one"))
    queue.append(Message(text: "two"))
    var back: [String] = []
    let drain = queue.startDrain(
      canSend: { true },
      send: { _ = try await self.send(channel, step: .switchAgent, text: $0.text) },
      onPutBack: { message, _ in back = [message.text] + queue.takeAll().map(\.text) },
      persistAndFlush: {})
    await drain?.value
    #expect(back == ["one", "two"])
    #expect(queue.messages.isEmpty)
    #expect(channel.calls.count == 1)
  }
}
