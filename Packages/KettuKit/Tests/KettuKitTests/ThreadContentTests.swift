import Foundation
import Testing

@testable import KettuKit

// What a thread carries besides text, as the host writes it (`src/shared/thread.ts`): media in
// messages and tool output, who sent a message, git events, artifact writes and takeovers.

private let session: JSONObject = [
  "id": "s1", "agentId": "claude-code", "projectPath": "/tmp/project", "acpSessionId": "acp-1", "status": "ready",
  "title": nil, "config": [], "commands": [], "usage": nil, "error": nil, "turnStartedAt": nil, "turnStartUsed": nil,
  "createdAt": 1, "updatedAt": 1, "parentId": nil, "origin": "routine", "subagent": nil, "queue": [],
  "queuePaused": false,
  "routine": [
    "routineId": "r-1a2b3c4d5e6f", "runId": "run-1", "trigger": "schedule", "scheduledFor": 1_763_200_800_000,
  ],
]

private let ipad: JSONValue = ["id": "4f1c", "name": "Lin's iPad"]

@Suite struct ReadsThreadContent {
  @Test func readsWhoSentAMessageAndWhen() throws {
    let entry = ThreadEntry(json: [
      "kind": "user", "id": "u:1", "content": [["type": "text", "text": "Skip the archived repos."]],
      "at": 1_763_201_640_000, "steered": true, "device": ipad,
    ])
    guard case .user(let user) = entry else {
      Issue.record("not a user message")
      return
    }
    #expect(user.steered == true && user.at == 1_763_201_640_000)
    #expect(user.device == FromDevice(id: "4f1c", name: "Lin's iPad"))
    let own = ThreadEntry(json: ["kind": "user", "id": "u:2", "content": [["type": "text", "text": "Hi"]]])
    guard case .user(let plain) = own else {
      Issue.record("not a user message")
      return
    }
    #expect(plain.device == nil && plain.steered == nil && plain.at == nil)
  }

  @Test func readsTheRoutineARunsSessionCameFrom() throws {
    let view = try JSONValue.object(session).decode(as: SessionView.self)
    #expect(view.routine?.routineId == "r-1a2b3c4d5e6f")
    #expect(view.routine?.trigger == .schedule && view.routine?.scheduledFor == 1_763_200_800_000)
    var manual = session
    manual["routine"] = ["routineId": "r-1", "runId": "run-2", "trigger": "manual", "scheduledFor": nil]
    #expect(try JSONValue.object(manual).decode(as: SessionView.self).routine?.trigger == .manual)
    var none = session
    none["routine"] = nil
    none["origin"] = "user"
    #expect(try JSONValue.object(none).decode(as: SessionView.self).routine == nil)
  }

  @Test func readsPicturesSoundsAndLinksInAMessage() {
    let entry = ThreadEntry(json: [
      "kind": "user", "id": "u:3",
      "content": [
        ["type": "text", "text": "This is the last screen:"],
        ["type": "ref", "ref": ["kind": "image", "mimeType": "image/png", "data": "iVBORw0KGgo="]],
        [
          "type": "ref",
          "ref": ["kind": "image", "mimeType": "image/png", "blob": .string(String(repeating: "a", count: 64))],
        ],
        [
          "type": "ref",
          "ref": ["kind": "audio", "mimeType": "audio/mp4", "data": "AAAA", "size": 3, "name": "Voice note.m4a"],
        ],
        ["type": "ref", "ref": ["kind": "link", "uri": "https://sentry.io/issues/1", "name": "Crash log"]],
        ["type": "ref", "ref": ["kind": "unsupported", "label": "A resource"]],
      ],
      "from": ["sessionId": "s0", "title": "Triage inbox"],
    ])
    guard case .user(let user) = entry else {
      Issue.record("not a user message")
      return
    }
    #expect(user.content.count == 6)
    #expect(user.content[1] == UserContent.ref(.image(mimeType: "image/png", data: "iVBORw0KGgo=", blob: nil)))
    let blob = String(repeating: "a", count: 64)
    #expect(user.content[2] == UserContent.ref(.image(mimeType: "image/png", data: nil, blob: blob)))
    let sound = ContentRef.audio(mimeType: "audio/mp4", data: "AAAA", size: 3, name: "Voice note.m4a")
    #expect(user.content[3] == UserContent.ref(sound))
    #expect(user.content[4] == UserContent.ref(.link(uri: "https://sentry.io/issues/1", name: "Crash log")))
    #expect(user.content[5] == UserContent.ref(.unsupported(label: "A resource")))
    #expect(user.from?.title == "Triage inbox")
  }

  @Test func readsWhatAReplyAndAToolCarry() {
    let reply = ThreadEntry(json: [
      "kind": "agent", "id": "m:1", "markdown": "Attached.", "streaming": false,
      "attachments": [
        ["kind": "image", "mimeType": "image/png", "data": "iVBORw0KGgo="],
        ["kind": "video", "mimeType": "video/quicktime", "data": "AAAA", "size": 3, "name": nil],
        ["kind": "link", "uri": "https://habits-git-weekly.vercel.app", "name": "Preview deployment"],
      ],
    ])
    guard case .agent(let agent) = reply else {
      Issue.record("not a reply")
      return
    }
    #expect(agent.attachments.count == 3)
    #expect(agent.attachments[1] == ContentRef.video(mimeType: "video/quicktime", data: "AAAA", size: 3, name: nil))
    let tool = ThreadEntry(json: [
      "kind": "tool", "id": "t:1", "title": "mcp__elevenlabs__text_to_speech", "toolKind": "other",
      "status": "completed", "locations": [], "permission": nil, "permissionResult": nil,
      "content": [
        ["type": "markdown", "markdown": "Generated 1 clip, 48 seconds."],
        [
          "type": "ref",
          "ref": ["kind": "audio", "mimeType": "audio/mpeg", "data": "AAAA", "size": 3, "name": "release-0.4.mp3"],
        ],
        ["type": "ref", "ref": ["kind": "image", "mimeType": "image/png", "data": "iVBORw0KGgo="]],
        ["type": "ref", "ref": ["kind": "link", "uri": "https://elevenlabs.io/history", "name": "History"]],
      ],
    ])
    guard case .tool(let call) = tool else {
      Issue.record("not a tool call")
      return
    }
    #expect(call.content.count == 4)
    #expect(
      call.content[1] == ToolContent.ref(.audio(mimeType: "audio/mpeg", data: "AAAA", size: 3, name: "release-0.4.mp3"))
    )
    #expect(call.content[3] == ToolContent.ref(.link(uri: "https://elevenlabs.io/history", name: "History")))
  }

  @Test func readsWhatATakeoverCarried() {
    let entry = ThreadEntry(json: [
      "kind": "takeover", "id": "t:1", "agentId": "codex", "turns": 6, "omitted": 2,
      "carried": "User: Add a --json flag.\nAssistant: Done.", "summarize": true, "after": "m:3",
    ])
    guard case .takeover(let takeover) = entry else {
      Issue.record("not a takeover")
      return
    }
    #expect(takeover.turns == 6 && takeover.omitted == 2 && takeover.summarize == true)
    #expect(takeover.carried == "User: Add a --json flag.\nAssistant: Done.")
    let older = ThreadEntry(json: ["kind": "takeover", "id": "t:2", "agentId": "codex", "turns": 1])
    guard case .takeover(let plain) = older else {
      Issue.record("not a takeover")
      return
    }
    #expect(plain.omitted == nil && plain.carried == nil && plain.summarize == nil)
  }

  @Test func readsGitEventsAndArtifactWrites() {
    let commit = ThreadEntry(json: [
      "kind": "git", "id": "g:1", "event": "commit", "more": 2, "after": "m:1",
      "commits": [
        ["oid": "a1c9e2f0c3d4b5a6978812345678901234567890", "subject": "feat(report): add json output"],
        ["oid": "7b3d0aa0c3d4b5a6978812345678901234567890", "subject": "test(report): cover json output"],
      ],
    ])
    let push = ThreadEntry(json: [
      "kind": "git", "id": "g:2", "event": "push", "upstream": "origin/feat/report-json", "count": 4,
    ])
    let pr = ThreadEntry(json: [
      "kind": "git", "id": "g:3", "event": "pull_request", "url": "https://github.com/KettuAI/habits/pull/482",
    ])
    guard case .git(let commits) = commit, case .git(let pushed) = push, case .git(let opened) = pr else {
      Issue.record("not git events")
      return
    }
    #expect(commits.commits?.count == 2 && commits.more == 2)
    #expect(pushed.upstream == "origin/feat/report-json" && pushed.count == 4)
    #expect(opened.url == "https://github.com/KettuAI/habits/pull/482")
    let deletion = ThreadEntry(json: [
      "kind": "artifact", "id": "a:1", "artifactId": "art-1", "title": "Habits draft", "action": "delete",
      "version": nil, "writes": 1, "after": nil,
    ])
    guard case .artifact(let deleted) = deletion else {
      Issue.record("not an artifact write")
      return
    }
    #expect(deleted.action == "delete" && deleted.version == nil)
  }

  @Test func readsANoticeThatEndedATurn() {
    let entry = ThreadEntry(json: [
      "kind": "notice", "id": "n:1", "severity": "error", "title": "Codex exited unexpectedly",
      "description": "The process ended with code 137 while the turn was running.", "cause": "agent_stopped",
      "after": "m:1",
    ])
    guard case .notice(let notice) = entry else {
      Issue.record("not a notice")
      return
    }
    #expect(notice.cause == "agent_stopped")
  }
}
