import Foundation
import Synchronization
import Testing

@testable import KettuKit

// The session calls and view fields the 2026-11 screens use, as the agent host validates the
// requests (`src/agent-host/validate.ts`) and `src/shared/agent-host.ts`, `src/shared/thread.ts`,
// `src/shared/output-speed.ts` and `src/shared/model-requests.ts` shape what it sends.

/// Answers each method with a fixed result, or throws its error, and records what was asked.
final class CallRecorder: HostChannel {
  private let results: [String: JSONValue]
  private let errors: [String: HostRequestError]
  private let asked = Mutex<[(String, JSONValue)]>([])

  init(_ results: [String: JSONValue] = [:], errors: [String: HostRequestError] = [:]) {
    self.results = results
    self.errors = errors
  }

  var requests: [(method: String, params: JSONValue)] { asked.withLock { $0.map { ($0.0, $0.1) } } }
  var last: (method: String, params: JSONValue)? { requests.last }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    asked.withLock { $0.append((method, params)) }
    if let error = errors[method] { throw error }
    return results[method] ?? .null
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

private let session: JSONObject = [
  "id": "s1", "agentId": "claude-code", "projectPath": "/p", "acpSessionId": "acp-1", "status": "running",
  "title": nil, "config": [], "commands": [], "usage": nil, "error": nil, "turnStartedAt": 1_000,
  "turnStartUsed": nil, "createdAt": 1, "updatedAt": 1, "parentId": nil, "origin": "user", "subagent": nil,
  "routine": nil, "queue": [], "queuePaused": false,
]

@Suite struct SessionViewFields {
  @Test func readsSpeedLastRequestAndHeldOutside() throws {
    var json = session
    json["speed"] = [
      "last": ["tokens": 812, "ms": 9_400, "approx": false, "firstTokenMs": 1_250],
      "recent": [["rate": 74.2, "approx": false], ["rate": 31.0, "approx": true]],
      "turn": ["tokens": 1_600, "ms": 20_000, "requests": 3, "approx": 1, "since": 1_000],
      "session": ["tokens": 9_000, "ms": 120_000, "requests": 14, "approx": 2],
    ]
    json["lastRequest"] = [
      "at": 1_700_000_000_000, "input": 12, "cacheRead": 64_000, "cacheWrite": 900, "output": nil, "ms": nil,
    ]
    json["heldOutside"] = true
    let view: SessionView = try JSONValue.object(json).decode()
    #expect(view.speed?.last.firstTokenMs == 1_250)
    #expect(view.speed?.recent.map(\.approx) == [false, true])
    #expect(view.speed?.turn.since == 1_000)
    #expect(view.speed?.session.since == nil)
    #expect(view.speed?.turn.rate == 80)
    #expect(view.lastRequest?.cacheRead == 64_000)
    #expect(view.lastRequest?.output == nil)
    #expect(view.heldOutside == true)
  }

  @Test func readsAViewWithoutTheNewFields() throws {
    let view: SessionView = try JSONValue.object(session).decode()
    #expect(view.speed == nil && view.lastRequest == nil && view.sideChat == nil && view.heldOutside == nil)
  }

  @Test func readsTheSideChatAndKeepsARouteItDoesNotKnow() throws {
    var json = session
    json["sideChat"] = [
      "route": "none", "answerAgent": "claude-code",
      "entries": [
        [
          "id": "q1", "question": "Why this approach?", "quote": "We cache the index", "agentId": "claude-code",
          "route": "hidden", "status": "answered", "answer": "Because", "steps": [["kind": "read", "title": "a.ts"]],
          "saw": [
            "source": "copy", "compacted": 2,
            "copy": ["turns": 6, "total": 9, "first": true, "bytes": 18_000], "fellBackFrom": "fork",
          ],
          "error": nil, "askedAt": 10, "answeredAt": 20,
        ],
        [
          "id": "q2", "question": "And now?", "quote": nil, "agentId": "claude-code", "route": "telepathy",
          "status": "pondering", "answer": "", "steps": [], "saw": nil, "error": nil, "askedAt": 30,
          "answeredAt": nil,
        ],
      ],
    ]
    let chat = try #require(try JSONValue.object(json).decode(as: SessionView.self).sideChat)
    #expect(chat.route == .none)
    #expect(chat.answerAgent == "claude-code")
    #expect(chat.entries[0].saw?.copy?.turns == 6)
    #expect(chat.entries[0].saw?.fellBackFrom == "fork")
    #expect(chat.entries[1].route == .other)
    #expect(chat.entries[1].status == .other)
  }

  @Test func appliesASideChatPatch() throws {
    var state = try ThreadState(snapshot: SessionSnapshot(session: session, entries: [], seq: 1))
    try state.apply([
      .sessionUpdate([
        "sideChat": [
          "route": "claude", "answerAgent": nil,
          "entries": [
            [
              "id": "q1", "question": "What next?", "quote": nil, "agentId": "claude-code", "route": "claude",
              "status": "answering", "answer": "Fir", "steps": [], "saw": nil, "error": nil, "askedAt": 5,
              "answeredAt": nil,
            ]
          ],
        ]
      ])
    ])
    #expect(state.session.sideChat?.entries.first?.status == .answering)
  }

  @Test func readsTheQueuedPromptsSenders() throws {
    var json = session
    json["queue"] = [
      ["id": "q1", "content": [["type": "text", "text": "a"]], "at": 1, "device": ["id": "d1", "name": "iPhone"]],
      ["id": "q2", "content": [["type": "text", "text": "b"]], "at": 2, "kettu": true],
      ["id": "q3", "content": [["type": "text", "text": "c"]], "at": 3, "approval": true],
      [
        "id": "q4", "content": [["type": "text", "text": "d"]], "at": 4,
        "comments": ["count": 3, "text": "Rename this"],
      ],
      [
        "id": "q5", "content": [["type": "text", "text": "e"]], "at": 5,
        "from": ["sessionId": "s2", "title": "Review", "report": false],
      ],
    ]
    let queue = try JSONValue.object(json).decode(as: SessionView.self).queue
    #expect(queue[0].device?.name == "iPhone")
    #expect(queue[1].kettu == true)
    #expect(queue[2].approval == true)
    #expect(queue[3].comments == QueuedComments(count: 3, text: "Rename this"))
    #expect(queue[4].from?.report == false)
  }
}

@Suite struct SideChatCalls {
  @Test func asksWithAQuoteAndAnAgent() async throws {
    let channel = CallRecorder()
    let client = HostClient(channel: channel)
    try await client.sideAsk("s1", question: "Why?", quote: "the cache", agentId: "codex")
    try await client.sideAsk("s1", question: "Plain")
    #expect(
      channel.requests[0].params
        == ["sessionId": "s1", "question": "Why?", "quote": "the cache", "agentId": "codex"])
    #expect(channel.requests[1].params == ["sessionId": "s1", "question": "Plain"])
  }

  @Test func stopsClearsAndUndoes() async throws {
    let channel = CallRecorder()
    let client = HostClient(channel: channel)
    try await client.sideStop("s1")
    try await client.sideClear("s1")
    try await client.sideClear("s1", undo: true)
    #expect(channel.requests.map(\.method) == ["sessions.sideStop", "sessions.sideClear", "sessions.sideClear"])
    #expect(channel.requests[1].params == ["sessionId": "s1"])
    #expect(channel.requests[2].params == ["sessionId": "s1", "undo": true])
  }

  @Test func listsTheAgentsThatCanAnswer() async throws {
    let channel = CallRecorder(["sessions.sideAgents": ["agents": [["agentId": "claude-code", "name": "Claude Code"]]]])
    let agents = try await HostClient(channel: channel).sideAgents("s1")
    #expect(agents.map(\.id) == ["claude-code"])
  }

  @Test func anOlderHostSaysItDoesNotKnowTheMethod() async throws {
    let channel = CallRecorder(errors: [
      "sessions.sideAgents": HostRequestError(code: "unknown_method", message: "Unknown method")
    ])
    await #expect(throws: HostRequestError.self) { try await HostClient(channel: channel).sideAgents("s1") }
    do {
      _ = try await HostClient(channel: channel).sideAgents("s1")
    } catch let error as HostRequestError {
      #expect(error.unknownMethod)
    }
  }
}

@Suite struct SearchCalls {
  @Test func searchesConversationsWhileTheIndexBuilds() async throws {
    let channel = CallRecorder([
      "sessions.search": [
        "hits": [
          [
            "sessionId": "s1", "pos": 42, "entryId": "e:9", "role": "agent", "snippet": "…the export shortcut…",
            "matches": 3,
          ],
          ["sessionId": "s2", "pos": 3, "entryId": "e:1", "role": "user", "snippet": "export it"],
        ],
        "indexing": ["done": 12, "total": 80],
      ]
    ])
    let found = try await HostClient(channel: channel).searchConversations("export")
    #expect(channel.last?.params == ["query": "export"])
    #expect(found.hits.map(\.role) == [.agent, .user])
    #expect(found.hits[1].matches == nil)
    #expect(found.indexing == SearchIndexing(done: 12, total: 80))
  }

  @Test func findsInASessionAndPagesBackToAHit() async throws {
    let channel = CallRecorder([
      "sessions.find": [
        "matches": [["pos": 4, "entryId": "e:4", "role": "user"], ["pos": 40, "entryId": "e:40", "role": "agent"]],
        "capped": false, "indexing": nil,
      ],
      "sessions.page": ["entries": [], "older": 2],
    ])
    let client = HostClient(channel: channel)
    let find = try await client.find("s1", query: "cache")
    #expect(find.matches.map(\.pos) == [4, 40])
    #expect(!find.capped && find.indexing == nil)
    _ = try await client.page("s1", before: 100, from: 4)
    _ = try await client.page("s1", before: 100)
    #expect(channel.requests[1].params == ["sessionId": "s1", "before": 100, "from": 4])
    #expect(channel.requests[2].params == ["sessionId": "s1", "before": 100])
  }

  @Test func readsTheOutlineTitles() async throws {
    let channel = CallRecorder(["sessions.outlineTitles": ["titles": [["pos": 3, "title": "Set up the export"]]]])
    let titles = try await HostClient(channel: channel).outlineTitles("s1")
    #expect(titles == [OutlineTitle(pos: 3, title: "Set up the export")])
  }
}

@Suite struct SessionWorkCalls {
  @Test func archivesOnlyTheSessionWhenAsked() async throws {
    let channel = CallRecorder()
    let client = HostClient(channel: channel)
    try await client.archive("s1")
    try await client.archive("s1", subSessions: false)
    #expect(channel.requests[0].params == ["sessionId": "s1"])
    #expect(channel.requests[1].params == ["sessionId": "s1", "subSessions": false])
  }

  @Test func readsWhatEndingSessionsStops() async throws {
    let channel = CallRecorder([
      "sessions.runningWork": [
        "sessions": [
          [
            "sessionId": "s2", "agentId": "codex", "title": "Review", "turn": true, "waiting": 1,
            "commands": ["pnpm dev"], "tasks": [], "subagents": ["Search the docs"], "scheduled": 0, "unnamed": false,
          ]
        ]
      ]
    ])
    let work = try await HostClient(channel: channel).runningWork(["s1", "s2"])
    #expect(channel.last?.params == ["sessionIds": ["s1", "s2"]])
    #expect(work.first?.commands == ["pnpm dev"])
    #expect(work.first?.waiting == 1)
  }

  @Test func queuesCommentsWithTheirRow() async throws {
    let channel = CallRecorder(["sessions.queue": ["itemId": "q9"]])
    let id = try await HostClient(channel: channel).queue(
      "s1", content: [.text("Fix these")], comments: QueuedComments(count: 2, text: "Rename this"))
    #expect(id == "q9")
    #expect(channel.last?.params["comments"] == ["count": 2, "text": "Rename this"])
  }

  @Test func readsTheIdleRuleAndTheContextEstimates() async throws {
    let channel = CallRecorder([
      "sessions.idleRelease": [
        "memory": "plenty", "rule": ["outOfView": 30, "inView": 60, "limit": nil, "now": false],
        "fallback": ["2.1.300"],
      ],
      "sessions.contextEstimates": [
        "skills": [["name": "kettu-artifacts", "tokens": 420]], "mcpServers": nil,
      ],
    ])
    let client = HostClient(channel: channel)
    let idle = try await client.idleRelease()
    #expect(idle.rule?.outOfView == 30 && idle.rule?.limit == nil)
    #expect(idle.fallback == ["2.1.300"])
    let estimates = try await client.contextEstimates("s1")
    #expect(estimates?.skills?.first?.tokens == 420)
    #expect(estimates?.mcpServers == nil)
  }

  @Test func readsNoEstimatesForAnAgentWithout() async throws {
    let estimates = try await HostClient(channel: CallRecorder()).contextEstimates("s1")
    #expect(estimates == nil)
  }
}

@Suite struct ModelRequestCalls {
  private let page: JSONValue = [
    "source": "claude",
    "turns": [
      [
        "id": "u1", "index": 7, "prompt": "Add the export shortcut", "startedAt": 1_000,
        "requests": [
          [
            "id": "msg_1", "turnId": "u1", "sentAt": 1_000, "endedAt": 4_000, "model": "claude-fable-5",
            "params": [["name": "effort", "value": "high"]], "requestId": "req_1", "stop": "tool_use",
            "tokens": [
              "input": 12, "cacheRead": 60_000, "cacheWrite": 800, "cacheWrite1h": nil, "output": 300,
              "reasoning": 120,
            ],
            "actions": [["kind": "read", "label": "Read", "count": 2]],
            "sent": [["kind": "prompt", "label": "Prompt", "preview": "Add the", "bytes": 24]],
            "received": [
              ["kind": "tool-call", "label": "Read", "preview": "a.ts", "bytes": nil, "count": 2],
              ["kind": "text", "label": "Text", "preview": "Done", "bytes": 4, "error": true],
            ],
            "kept": 40, "added": 2, "status": "done", "error": nil, "records": 3, "raw": "r:msg_1",
          ]
        ],
      ]
    ],
    "before": "c:12",
  ]

  @Test func readsAPage() async throws {
    let channel = CallRecorder(["sessions.modelRequests": page])
    let read = try #require(try await HostClient(channel: channel).modelRequests("s1", before: "c:40"))
    #expect(channel.last?.params == ["sessionId": "s1", "before": "c:40"])
    let request = try #require(read.turns.first?.requests.first)
    #expect(request.tokens.inputTotal == 60_812)
    #expect(request.received.last?.error == true)
    #expect(request.status == .done)
    #expect(read.before == "c:12")
  }

  @Test func readsTheOverviewAndTheRawRecords() async throws {
    let channel = CallRecorder([
      "sessions.modelRequestsOverview": [
        "source": "codex", "requests": 42, "costUsd": 3.84,
        "tokens": [
          "input": 1, "cacheRead": 2, "cacheWrite": nil, "cacheWrite1h": nil, "output": 3, "reasoning": nil,
        ],
        "system": [
          "kind": "instructions", "blocks": [["preview": "You are", "chars": 9_000]],
          "groups": [["kind": "mcp", "name": "kettu", "tools": ["create_artifact"]]], "toolCount": 31,
          "changes": [["at": nil, "added": ["find_settings"], "removed": []]],
        ],
        "turns": ["u1": 1],
      ],
      "sessions.modelRequestRaw": [
        "records": [["type": "assistant", "text": ["\u{0}folded": 9_000]]], "folded": true,
      ],
    ])
    let client = HostClient(channel: channel)
    let overview = try #require(try await client.modelRequestsOverview("s1"))
    #expect(overview.requests == 42 && overview.costUsd == 3.84)
    #expect(overview.system?.groups.first?.tools == ["create_artifact"])
    let raw = try await client.modelRequestRaw("s1", raw: "system", full: true)
    #expect(channel.last?.params == ["sessionId": "s1", "raw": "system", "full": true])
    #expect(raw.folded && raw.records.count == 1)
  }

  @Test func readsNothingForAnAgentWithoutARecord() async throws {
    #expect(try await HostClient(channel: CallRecorder()).modelRequests("s1") == nil)
  }
}

@Suite struct HomeSummaryFields {
  private let summary: JSONObject = [
    "id": "s1", "agentId": "claude-code", "projectPath": "/p", "scratch": false, "title": "T", "status": "ready",
    "attention": "error", "permissionCount": 0, "createdAt": 1, "updatedAt": 2, "parentId": nil, "origin": "user",
    "description": nil, "missing": false, "branch": nil, "pr": nil, "pinnedAt": nil, "archivedAt": nil,
  ]

  @Test func readsALimitStop() throws {
    var json = summary
    json["lastTurn"] = [
      "reason": "limit", "endedAt": 1_700_000_000_000, "error": "You've hit your limit",
      "limit": ["window": "5h", "label": "5-hour", "account": "me@example.com", "resetsAt": 1_700_000_600_000],
    ]
    let read: SessionSummary = try JSONValue.object(json).decode()
    #expect(read.lastTurn?.reason == .limit)
    #expect(read.lastTurn?.error == "You've hit your limit")
    #expect(read.lastTurn?.limit?.label == "5-hour")
    #expect(read.lastTurn?.limit?.resetsAt == 1_700_000_600_000)
  }

  @Test func readsAnUnknownResetAndReasonAndAnOlderHost() throws {
    var json = summary
    json["lastTurn"] = [
      "reason": "limit", "endedAt": 1,
      "limit": ["window": "7d", "label": "Weekly", "account": "Claude Code", "resetsAt": nil],
    ]
    #expect(try JSONValue.object(json).decode(as: SessionSummary.self).lastTurn?.limit?.resetsAt == nil)
    json["lastTurn"] = ["reason": "something_new", "endedAt": 1]
    #expect(try JSONValue.object(json).decode(as: SessionSummary.self).lastTurn?.reason == .other)
    json["lastTurn"] = nil
    #expect(try JSONValue.object(summary).decode(as: SessionSummary.self).lastTurn == nil)
  }
}
