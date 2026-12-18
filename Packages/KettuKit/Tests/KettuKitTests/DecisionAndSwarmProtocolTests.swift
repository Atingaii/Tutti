import Foundation
import Testing

@testable import KettuKit

private let baseSessionJSON: JSONObject = [
  "id": "s1", "agentId": "claude-code", "projectPath": "/p", "acpSessionId": "acp-1", "status": "running",
  "title": nil, "config": [], "commands": [], "usage": nil, "error": nil, "turnStartedAt": 1_000,
  "turnStartUsed": nil, "createdAt": 1, "updatedAt": 1, "parentId": nil, "origin": "user", "subagent": nil,
  "routine": nil, "queue": [], "queuePaused": false,
]

@Suite struct DecisionProtocolTests {
  @Test func decodesDecisionEntryWithAllPreviewKindsAndHelpers() throws {
    let raw: JSONObject = [
      "kind": "decision",
      "id": "d-1",
      "at": 100_000,
      "title": "Pick a header layout",
      "prompt": "Compare the header options before I build.",
      "compare": "swipe",
      "status": "waiting",
      "options": [
        [
          "id": "opt-a",
          "label": "Branch badge",
          "summary": "Compact branch pill under title",
          "then": "I will wire the branch pill into SessionTitleLabel.",
          "recommended": true,
          "preview": [
            "kind": "image",
            "blobId": "blob-a",
            "mime": "image/png",
            "width": 1179,
            "height": 2556,
            "alt": "Branch badge mockup",
          ],
        ],
        [
          "id": "opt-cur",
          "label": "Existing header",
          "summary": "Keep current header",
          "role": "current",
          "preview": [
            "kind": "artifact",
            "artifactId": "art-1",
            "version": 3,
            "path": "header.html",
          ],
        ],
        [
          "id": "opt-b",
          "label": "Minimal inline",
          "summary": "Inline subtitle only",
          "preview": [
            "kind": "html",
            "html": "<div>Minimal</div>",
          ],
        ],
        [
          "id": "opt-c",
          "label": "Future 3D",
          "summary": "Unknown preview type",
          "preview": [
            "kind": "webgl_scene"
          ],
        ],
      ],
      "fallbackImages": [
        [
          "blobId": "blob-fallback-b",
          "mime": "image/png",
          "width": 800,
          "height": 600,
          "alt": "Fallback screenshot",
        ]
      ],
      "history": [
        [
          "id": "d-1-prev",
          "title": "Earlier round",
          "compare": "side",
          "options": [],
          "status": "answered",
          "answer": [
            "kind": "pick",
            "optionId": "opt-a",
            "note": "Try tighter padding",
            "at": 95_000,
            "device": ["clientId": "dev-1", "name": "iPhone"],
          ],
        ]
      ],
    ]

    let entry = ThreadEntry(json: raw)
    guard case .decision(let decision) = entry else {
      Issue.record("Expected .decision entry, got \(entry)")
      return
    }

    #expect(decision.id == "d-1")
    #expect(decision.title == "Pick a header layout")
    #expect(decision.compare == .swipe)
    #expect(decision.status == .waiting)
    #expect(decision.isWaiting == true)
    #expect(decision.defaultOptionId == "opt-a")
    #expect(decision.hasVisualPreviews == true)

    // Current option is always ordered first while non-current options keep their order and get A/B/C letters.
    let ordered = decision.orderedOptions
    #expect(ordered.map(\.id) == ["opt-cur", "opt-a", "opt-b", "opt-c"])
    #expect(decision.optionLetter(for: ordered[0].id) == nil)
    #expect(decision.optionLetter(for: ordered[1].id) == "A")
    #expect(decision.optionLetter(for: ordered[2].id) == "B")
    #expect(decision.optionLetter(for: ordered[3].id) == "C")
    #expect(decision.shortLabel(for: ordered[0]) == "Existing header")
    #expect(decision.shortLabel(for: ordered[1]) == "A")

    if case .image(let blobId, let mime, _, let w, let h, let alt) = ordered[1].preview {
      #expect(blobId == "blob-a")
      #expect(mime == "image/png")
      #expect(w == 1179)
      #expect(h == 2556)
      #expect(alt == "Branch badge mockup")
    } else {
      Issue.record("Expected .image preview")
    }

    if case .artifact(let artId, let ver, let path, _, _, _) = ordered[0].preview {
      #expect(artId == "art-1")
      #expect(ver == 3)
      #expect(path == "header.html")
    } else {
      Issue.record("Expected .artifact preview")
    }

    if case .html(_, let html, _, _, _) = ordered[2].preview {
      #expect(html == "<div>Minimal</div>")
    } else {
      Issue.record("Expected .html preview")
    }

    if case .unsupported(let kind) = ordered[3].preview {
      #expect(kind == "webgl_scene")
    } else {
      Issue.record("Expected .unsupported preview")
    }

    #expect(decision.artifactPreview(preferredOptionId: "opt-cur")?.artifactId == "art-1")
    #expect(decision.fallbackImages?.first?.blobId == "blob-fallback-b")
    #expect(decision.history?.count == 1)
    #expect(decision.history?.first?.answer?.device?.name == "iPhone")
  }

  @Test func evaluatesCanUndoGraceWindow() throws {
    let raw: JSONObject = [
      "kind": "decision",
      "id": "d-2",
      "title": "Choose variant",
      "options": [
        ["id": "a", "label": "A", "summary": "First", "preview": ["kind": "html", "html": "<p>A</p>"]]
      ],
      "status": "answered",
      "answer": [
        "kind": "pick",
        "optionId": "a",
        "at": 2_000,
        "undoUntil": 12_000,
      ],
    ]
    let entry = ThreadEntry(json: raw)
    guard case .decision(let decision) = entry else {
      Issue.record("Expected .decision")
      return
    }
    #expect(decision.isWaiting == false)
    #expect(decision.canUndo(nowMs: 11_999) == true)
    #expect(decision.canUndo(nowMs: 12_000) == false)
  }

  @Test func sendsDecisionAnswerAndUndoRPCs() async throws {
    let recorder = CallRecorder([
      "decisions.answer": ["answeredAt": 40_000, "undoUntil": 50_000],
      "decisions.undo": ["dispatched": false],
    ])
    let client = HostClient(channel: recorder)

    let answerRes = try await client.answerDecision(
      "s1", entryId: "d-1", kind: .pick, optionId: "opt-a", note: "Keep spacing tight")
    #expect(answerRes.answeredAt == 40_000)
    #expect(answerRes.undoUntil == 50_000)

    let req1 = try #require(recorder.requests.first)
    #expect(req1.method == "decisions.answer")
    #expect(req1.params["sessionId"]?.stringValue == "s1")
    #expect(req1.params["entryId"]?.stringValue == "d-1")
    #expect(req1.params["kind"]?.stringValue == "pick")
    #expect(req1.params["optionId"]?.stringValue == "opt-a")
    #expect(req1.params["note"]?.stringValue == "Keep spacing tight")

    let undoRes = try await client.undoDecision("s1", entryId: "d-1")
    #expect(undoRes.dispatched == false)
    let req2 = try #require(recorder.last)
    #expect(req2.method == "decisions.undo")
    #expect(req2.params["sessionId"]?.stringValue == "s1")
    #expect(req2.params["entryId"]?.stringValue == "d-1")
  }
}

@Suite struct SwarmAndDividerProtocolTests {
  @Test func decodesSwarmSnapshotOnThreadStateAndLivePatches() throws {
    var sessionJSON = baseSessionJSON
    sessionJSON["swarm"] = [
      "swarmId": "sw-1",
      "title": "Auth Refactor Swarm",
      "status": "active",
      "source": "disk",
      "createdAt": "2026-12-10T10:00:00Z",
      "members": [
        [
          "name": "coordinator",
          "role": "coordinator",
          "state": "waiting",
          "sessionId": "s1",
          "model": "claude-opus-4-6",
          "workspace": "inherit",
        ],
        [
          "name": "backend",
          "role": "worker",
          "state": "working",
          "sessionId": "s2",
          "model": "claude-sonnet-4-6",
          "workspace": "share",
          "branch": "swarm/backend",
          "task": "Migrate token signing",
        ],
        [
          "name": "verifier",
          "role": "verifier",
          "state": "waiting",
          "sessionId": "s3",
          "model": "gpt-5.4",
          "workspace": "inherit",
        ],
      ],
      "posts": [
        [
          "seq": 1, "agent": "coordinator", "text": "Kickoff", "time": "2026-12-10T10:01:00Z", "kind": "brief",
          "channel": "general", "mentions": ["backend"], "refs": [],
        ],
        [
          "seq": 2, "agent": "backend", "text": "Working on JWT", "time": "2026-12-10T10:02:00Z", "kind": "normal",
          "channel": "general", "mentions": [], "refs": [1],
        ],
      ],
      "overview": [
        "goal": "Refactor OAuth2 token pipeline",
        "doneCount": 1,
        "totalCount": 2,
        "streams": [
          [
            "id": "ws-1", "title": "Token signing", "status": "active", "members": ["backend"], "doneCount": 0,
            "totalCount": 1,
          ],
          ["id": "ws-2", "title": "Tests", "status": "done", "members": ["verifier"], "doneCount": 1, "totalCount": 1],
        ],
      ],
    ]

    var state = try ThreadState(snapshot: SessionSnapshot(session: sessionJSON, entries: [], seq: 1))
    let swarm = try #require(state.swarm)
    #expect(swarm.swarmId == "sw-1")
    #expect(swarm.source == .disk)
    #expect(swarm.createdAt == "2026-12-10T10:00:00Z")
    #expect(swarm.title == "Auth Refactor Swarm")
    #expect(swarm.status == .active)
    #expect(swarm.workerMembers.count == 2)
    #expect(swarm.activeCount == 1)
    #expect(swarm.posts.count == 2)
    #expect(swarm.overview.doneCount == 1)
    #expect(swarm.overview.totalCount == 2)

    // Live patch updates Swarm status to done
    try state.apply([
      .sessionUpdate([
        "swarm": [
          "id": "sw-1",
          "title": "Auth Refactor Swarm",
          "status": "done",
          "startedAt": 10_000,
          "members": [],
          "posts": [],
          "overview": ["goal": "Refactor OAuth2 token pipeline", "workstreams": []],
        ]
      ])
    ])
    #expect(state.swarm?.status == .done)
  }

  @Test func decodesFromKettuDividerEventsOnUserEntry() throws {
    let resumedJSON: JSONObject = [
      "kind": "user",
      "id": "u-resumed",
      "content": [["type": "text", "text": "Continue fixing the failing tests"]],
      "kettu": true,
      "from": [
        "sessionId": "s1",
        "title": nil,
        "event": [
          "kind": "resumed",
          "reason": "update",
          "waiting": "turn",
          "version": "1.9.2",
        ],
      ],
    ]
    let entry = ThreadEntry(json: resumedJSON)
    guard case .user(let user) = entry else {
      Issue.record("Expected .user entry")
      return
    }
    #expect(user.kettuEvent == .resumed(reason: "update", waiting: "turn", version: "1.9.2"))
    #expect(user.kettuEvent?.isKettuDivider == true)

    let retriedJSON: JSONObject = [
      "kind": "user",
      "id": "u-retried",
      "content": [["type": "text", "text": "Retry after timeout"]],
      "kettu": true,
      "event": ["kind": "retried"],
    ]
    let retryEntry = ThreadEntry(json: retriedJSON)
    guard case .user(let retryUser) = retryEntry else {
      Issue.record("Expected .user entry")
      return
    }
    #expect(retryUser.kettuEvent == .retried)
    #expect(retryUser.kettuEvent?.isKettuDivider == true)
  }
}

@Suite struct SessionExtendedRPCTests {
  @Test func decodesNativeBranchesAndSendsBranchForkCancelDelegateRPCs() async throws {
    let recorder = CallRecorder([
      "sessions.branches": [
        "activeLeafId": "b-2",
        "branchCount": 2,
        "hasBranches": true,
        "nodes": [
          [
            "id": "b-1",
            "parentId": nil,
            "depth": 0,
            "isCurrent": false,
            "onActivePath": true,
            "isLeaf": false,
            "preview": "Initial prompt",
            "turnCount": 2,
            "timestamp": 1_700_000_000_000,
          ],
          [
            "id": "b-2",
            "parentId": "b-1",
            "depth": 1,
            "isCurrent": true,
            "onActivePath": true,
            "isLeaf": true,
            "label": "Try SQLite",
            "preview": "Switch store to SQLite",
            "turnCount": 4,
            "timestamp": 1_700_000_100_000,
          ],
        ],
      ],
      "sessions.switchBranch": [
        "activeLeafId": "b-1",
        "branchCount": 2,
        "hasBranches": true,
        "nodes": [
          [
            "id": "b-1",
            "parentId": nil,
            "depth": 0,
            "isCurrent": true,
            "onActivePath": true,
            "isLeaf": false,
            "preview": "Initial prompt",
            "turnCount": 2,
          ]
        ],
      ],
      "sessions.fork": [
        "id": "s-forked",
        "agentId": "claude-code",
        "projectPath": "/p",
        "scratch": false,
        "status": "ready",
        "attention": "none",
        "permissionCount": 0,
        "origin": "user",
        "missing": false,
        "createdAt": 100,
        "updatedAt": 100,
      ],
      "sessions.cancelContinue": ["ok": true],
      "sessions.outline": [
        "entries": [
          [
            "entryId": "u-1",
            "pos": 0,
            "text": "Fix login bug",
            "body": "Fix login bug in AuthController",
            "at": 1_700_000_000_000,
          ]
        ]
      ],
      "sessions.delegateAgents": [
        "canDelegate": true,
        "agents": [
          [
            "id": "claude-code",
            "name": "Claude Code",
            "status": "ready",
            "defaultMode": "default",
            "modes": [["id": "default", "name": "Ask"]],
          ]
        ],
      ],
      "sessions.delegate": [
        "id": "s-delegated",
        "agentId": "claude-code",
        "projectPath": "/p",
        "scratch": false,
        "status": "running",
        "attention": "none",
        "permissionCount": 0,
        "origin": "user",
        "missing": false,
        "createdAt": 200,
        "updatedAt": 200,
      ],
    ])
    let client = HostClient(channel: recorder)

    let branches = try await client.branches("s1")
    #expect(branches.activeLeafId == "b-2")
    #expect(branches.branchCount == 2)
    #expect(branches.nodes.count == 2)
    #expect(branches.nodes[1].label == "Try SQLite")
    #expect(branches.nodes[1].isCurrent == true)

    let switched = try await client.switchBranch("s1", branchId: "b-1")
    #expect(switched.activeLeafId == "b-1")

    let forked = try await client.forkSession("s1", entryId: "a-5", worktree: .same)
    #expect(forked.id == "s-forked")
    let forkReq = try #require(recorder.requests.first { $0.method == "sessions.fork" })
    #expect(forkReq.params["entryId"]?.stringValue == "a-5")
    #expect(forkReq.params["worktree"]?.stringValue == "same")

    try await client.cancelContinue("s1")
    let cancelReq = try #require(recorder.requests.first { $0.method == "sessions.cancelContinue" })
    #expect(cancelReq.params["sessionId"]?.stringValue == "s1")

    let outline = try await client.outlineDetailed("s1")
    #expect(outline.count == 1)
    #expect(outline[0].body == "Fix login bug in AuthController")
    #expect(outline[0].at == 1_700_000_000_000)

    let agents = try await client.delegateAgents("s1")
    #expect(agents.agents.first?.id == "claude-code")

    let delegated = try await client.delegate(
      "s1", agentId: "claude-code", content: [.text("Carry on")], title: "Follow up")
    #expect(delegated.id == "s-delegated")
    let delReq = try #require(recorder.requests.first { $0.method == "sessions.delegate" })
    #expect(delReq.params["agentId"]?.stringValue == "claude-code")
    #expect(delReq.params["title"]?.stringValue == "Follow up")
  }
}
