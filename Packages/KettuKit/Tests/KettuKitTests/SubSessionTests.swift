import Foundation
import Synchronization
import Testing

@testable import KettuKit

// Sub-sessions as the host writes them (`src/shared/thread.ts`, `src/shared/agent-host.ts`): who
// sent a message, which entries are sessions the agent started, and New sub-session's request.

private let session: JSONObject = [
  "id": "child", "agentId": "codex", "projectPath": "/tmp/project", "acpSessionId": "acp-1", "status": "ready",
  "title": "Review the --json flag", "config": [], "commands": [], "usage": nil, "error": nil, "turnStartedAt": nil,
  "turnStartUsed": nil, "createdAt": 1, "updatedAt": 1, "parentId": "parent", "origin": "user", "subagent": nil,
  "routine": nil, "queue": [], "queuePaused": false,
]

private func thread(_ entries: [JSONObject], session: JSONObject = session) throws -> ThreadState {
  try ThreadState(snapshot: SessionSnapshot(session: session, entries: entries, seq: 0, older: nil, plan: nil))
}

private func user(_ thread: ThreadState, _ id: String) -> UserEntry? {
  if case .user(let entry) = thread.byId[id] { entry } else { nil }
}

private func started(_ thread: ThreadState, _ id: String) -> SubagentEntry? {
  if case .subagent(let entry) = thread.byId[id] { entry } else { nil }
}

private final class RecordingChannel: HostChannel {
  private let asked = Mutex<[(String, JSONValue)]>([])

  var requests: [(method: String, params: JSONValue)] { asked.withLock { $0.map { ($0.0, $0.1) } } }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    asked.withLock { $0.append((method, params)) }
    return [
      "id": "new", "agentId": "fake-agent", "projectPath": "/tmp/project", "scratch": false, "title": nil,
      "status": "starting", "attention": "none", "permissionCount": 0, "createdAt": 1, "updatedAt": 1,
      "parentId": "parent", "origin": "user", "description": nil, "missing": false, "branch": nil, "pr": nil,
      "model": nil, "pinnedAt": nil, "archivedAt": nil,
    ]
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

@Suite struct SubSessionThreads {
  @Test func readsWhoSentAMessageFromAnotherSession() throws {
    let state = try thread([
      [
        "kind": "user", "id": "e:1", "content": [["type": "text", "text": "Review it"]],
        "from": ["sessionId": "parent", "title": "JSON flag for habits report"],
      ],
      [
        "kind": "user", "id": "e:2", "content": [["type": "text", "text": "And the tests"]],
        "from": ["sessionId": "parent", "title": "JSON flag for habits report", "report": false],
      ],
      ["kind": "user", "id": "e:3", "content": [["type": "text", "text": "Mine"]]],
    ])
    #expect(user(state, "e:1")?.from == FromSession(sessionId: "parent", title: "JSON flag for habits report"))
    #expect(user(state, "e:2")?.from?.sessionId == "parent")
    #expect(user(state, "e:3") != nil)
    #expect(user(state, "e:3")?.from == nil)
  }

  @Test func keepsTheSenderOfASubagentsInstructions() throws {
    let state = try thread([
      ["kind": "session_message", "id": "sm:1", "senderId": "parent", "content": [["type": "text", "text": "Audit"]]],
      ["kind": "session_message", "id": "sm:2", "senderId": nil, "content": [["type": "text", "text": "Go"]]],
      [
        "kind": "session_message", "id": "sm:3", "senderId": "parent",
        "from": ["sessionId": "parent", "title": "Weekly habit grid view"], "content": [],
      ],
    ])
    #expect(user(state, "sm:1")?.from == FromSession(sessionId: "parent", title: nil))
    #expect(user(state, "sm:1")?.content == [.text("Audit")])
    #expect(user(state, "sm:2") != nil)
    #expect(user(state, "sm:2")?.from == nil)
    #expect(user(state, "sm:3")?.from?.title == "Weekly habit grid view")
  }

  @Test func tellsAStartedSessionFromASubagent() throws {
    let state = try thread([
      ["kind": "session_started", "id": "e:4", "sessionId": "child", "after": "m:1"],
      ["kind": "subagent", "id": "e:5", "sessionId": "task-1"],
    ])
    #expect(started(state, "e:4")?.sessionId == "child")
    #expect(started(state, "e:4")?.startedSession == true)
    #expect(started(state, "e:5")?.startedSession == false)
  }

  @Test func readsWhoQueuedAPrompt() throws {
    var queued = session
    queued["queue"] = [
      [
        "id": "q1", "content": [["type": "text", "text": "Kettu: the turn ended."]], "at": 5,
        "from": ["sessionId": "child", "title": "Review the --json flag"],
      ],
      ["id": "q2", "content": [["type": "text", "text": "Mine"]], "at": 6],
    ]
    let state = try thread([], session: queued)
    #expect(state.session.queue.first?.from == FromSession(sessionId: "child", title: "Review the --json flag"))
    #expect(state.session.queue.last?.from == nil)
  }
}

@Suite struct SubSessionRequests {
  @Test func startsASubSessionUnderItsParent() async throws {
    let channel = RecordingChannel()
    let client = HostClient(channel: channel)
    _ = try await client.createSession(
      agentId: "fake-agent", projectPath: "/tmp/project", prompt: [.text("Write a note")], parentId: "parent")
    _ = try await client.createSession(agentId: "fake-agent", projectPath: "/tmp/project", prompt: [.text("Hi")])
    let sub = channel.requests[0]
    #expect(sub.method == "sessions.create")
    #expect(sub.params["parentId"] == "parent")
    #expect(sub.params["projectPath"] == "/tmp/project")
    #expect(sub.params["prompt"] == [["type": "text", "text": "Write a note"]])
    #expect(channel.requests[1].params["parentId"] == nil)
  }
}
