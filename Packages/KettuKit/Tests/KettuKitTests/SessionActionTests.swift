import Foundation
import Synchronization
import Testing

@testable import KettuKit

// A session page's actions as the host's contract shapes them (`src/shared/agent-host.ts`,
// `src/shared/terminal-host.ts`, `src/shared/device-host.ts`).

private final class RecordingChannel: HostChannel {
  private let results: [String: JSONValue]
  private let asked = Mutex<[(String, JSONValue)]>([])

  init(_ results: [String: JSONValue] = [:]) {
    self.results = results
  }

  var requests: [(method: String, params: JSONValue)] { asked.withLock { $0.map { ($0.0, $0.1) } } }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    asked.withLock { $0.append((method, params)) }
    return results[method] ?? .null
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

private let session: JSONObject = [
  "id": "s1", "agentId": "claude-code", "projectPath": "/p", "acpSessionId": "acp-1", "status": "running",
  "title": nil, "config": [], "commands": [], "usage": nil, "error": nil, "turnStartedAt": 1, "turnStartUsed": nil,
  "createdAt": 1, "updatedAt": 1, "parentId": nil, "origin": "user", "subagent": nil, "routine": nil, "queue": [],
  "queuePaused": false,
]

private let summary: JSONObject = [
  "id": "s1", "agentId": "claude-code", "projectPath": "/p", "scratch": false, "title": nil, "status": "ready",
  "attention": "none", "permissionCount": 0, "createdAt": 1, "updatedAt": 1, "parentId": nil, "origin": "user",
  "description": nil, "missing": false, "branch": "feat/x", "pr": nil, "model": nil, "pinnedAt": nil,
  "archivedAt": nil,
]

private let status: JSONValue = [
  "projectPath": "/p", "repo": ["root": "/p", "gitDir": "/p/.git"],
  "head": ["branch": "feat/x", "oid": "abc", "detached": false], "upstream": nil, "base": nil,
  "changes": ["staged": 0, "unstaged": 0, "untracked": 0, "conflicted": 0, "insertions": 0, "deletions": 0],
  "operation": nil, "commits": [], "remote": nil, "defaultBranch": "main", "push": nil, "lastFetchedAt": nil,
  "updatedAt": 1, "stale": false,
]

private let inspection: JSONValue = [
  "exists": true, "branchExists": true, "head": "abc", "uncommitted": 3, "unpushed": 2, "merged": false,
  "others": ["s2"],
]

private struct FailingChannel: HostChannel {
  let code: String

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    throw HostRequestError(code: code, message: "")
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

@Suite struct SessionActionDecoding {
  @Test func readsTheBackgroundCommandsAndKeepsAnUnknownStatus() throws {
    var json = session
    json["background"] = [
      [
        "id": "t1", "kind": "shell", "title": "Dev server", "command": "pnpm dev", "status": "running",
        "startedAt": 10, "endedAt": nil, "summary": nil,
      ],
      [
        "id": "t2", "kind": "monitor", "title": "Watch", "status": "paused", "startedAt": 5, "endedAt": 9,
        "summary": nil,
      ],
    ]
    let view: SessionView = try JSONValue.object(json).decode()
    #expect(view.background?.map(\.status) == [.running, .other])
    #expect(view.background?.first?.command == "pnpm dev")
    #expect(view.background?.last?.command == nil)
  }

  @Test func readsAnAgentWithoutBackgroundOrComputer() throws {
    let view: SessionView = try JSONValue.object(session).decode()
    #expect(view.background == nil)
    #expect(view.computer == nil)
  }

  @Test func readsTheComputerItHolds() throws {
    var json = session
    json["computer"] = [
      "app": "Safari", "appPath": "/Applications/Safari.app", "action": "act", "control": "you",
      "window": ["id": 3, "title": nil], "act": nil,
    ]
    let view: SessionView = try JSONValue.object(json).decode()
    #expect(view.computer?.app == "Safari")
    #expect(view.computer?.heldByYou == true)
    json["computer"] = nil
    #expect(try JSONValue.object(json).decode(as: SessionView.self).computer == nil)
  }

  @Test func readsEveryPullRequestTheResumeIdAndAWorktreeFailure() throws {
    var json = summary
    json["acpSessionId"] = "acp-1"
    json["prs"] = [
      [
        "url": "https://github.com/o/r/pull/2", "owner": "o", "repo": "r", "number": 2, "state": "open",
        "failing": true,
      ],
      ["url": "https://github.com/o/r/pull/1", "owner": "o", "repo": "r", "number": 1, "state": nil, "failing": false],
    ]
    json["worktree"] = [
      "path": "/p-worktrees/x", "branch": "feat/x", "base": "main", "baseOid": "abc", "state": "setup-failed",
      "failure": ["stage": "setup", "exitCode": 1, "message": "Error: Cannot find module 'sharp'"],
    ]
    let read: SessionSummary = try JSONValue.object(json).decode()
    #expect(read.acpSessionId == "acp-1")
    #expect(read.prs?.map(\.number) == [2, 1])
    #expect(read.prs?.last?.state == nil)
    #expect(read.worktree?.failure?.exitCode == 1)
    #expect(read.worktree?.canRemove == true)
  }

  @Test func offersRemovingOnlyALiveSettledWorktree() throws {
    func worktree(_ state: String, path: String = "/w") throws -> SessionWorktree {
      try JSONValue.object([
        "path": .string(path), "branch": "b", "base": "main", "baseOid": "o", "state": .string(state),
      ])
      .decode()
    }
    #expect(try worktree("ready").canRemove)
    #expect(try worktree("missing").canRemove)
    #expect(try !worktree("setup").canRemove)
    #expect(try !worktree("removed").canRemove)
    #expect(try !worktree("gone").isLive)
    #expect(try !worktree("ready", path: "").isLive)
  }

  @Test func readsWhoUsesATerminalAndAnOlderHostsTerminal() throws {
    let terminal: JSONValue = [
      "id": "t1", "projectPath": "/p", "sessionId": "s1", "shell": "zsh", "title": "brew", "busy": true,
      "exitCode": nil, "createdAt": 1, "owner": ["agentId": "claude-code", "sessionId": "s1", "fromReply": true],
      "control": ["kind": "agent", "acting": true], "waiting": "password",
    ]
    let info: TerminalInfo = try terminal.decode()
    #expect(info.owner?.fromReply == true)
    #expect(info.control == .agent(acting: true))
    #expect(info.waiting == "password")
    let older: TerminalInfo = try JSONValue.object([
      "id": "t1", "projectPath": "/p", "shell": "zsh", "title": "", "busy": false, "exitCode": nil, "createdAt": 1,
    ]).decode()
    #expect(older.owner == nil && older.control == nil)
  }

  @Test func readsEverySurfaceControl() throws {
    #expect(try JSONValue.object(["kind": "idle"]).decode(as: SurfaceControl.self) == .idle)
    #expect(try JSONValue.object(["kind": "you", "since": 5]).decode(as: SurfaceControl.self) == .you(since: 5))
    let asks: SurfaceControl = try JSONValue.object([
      "kind": "asks", "ask": ["id": 1, "step": "code", "target": nil, "reason": "2FA"],
    ]).decode()
    #expect(asks == .asks)
    #expect(try JSONValue.object(["kind": "later"]).decode(as: SurfaceControl.self) == .other("later"))
  }

  @Test func readsTheOtherViewersOfASession() {
    let event: JSONValue = [
      "type": "session.viewers", "sessionId": "s1",
      "viewers": [["kind": "host"], ["kind": "device", "id": "d1", "name": "iPad"]],
    ]
    let read = SessionViewer.event(event)
    #expect(read?.sessionId == "s1")
    #expect(read?.viewers == [SessionViewer(kind: "host"), SessionViewer(kind: "device", id: "d1", name: "iPad")])
    #expect(SessionViewer.event(["type": "session.summary"]) == nil)
  }

  @Test func choosesTheOneRemovalTheDesktopOffers() {
    func inspect(uncommitted: Int = 0, unpushed: Int = 0, merged: Bool, branch: Bool = true) -> WorktreeInspection {
      WorktreeInspection(
        state: WorktreeState(
          exists: true, branchExists: branch, head: "a", uncommitted: uncommitted, unpushed: unpushed, merged: merged))
    }
    #expect(inspect(uncommitted: 1, merged: true).choice == .atStake)
    #expect(inspect(unpushed: 2, merged: false).choice == .atStake)
    #expect(inspect(unpushed: 2, merged: true).choice == .branch)
    #expect(inspect(merged: true, branch: false).choice == .worktree)
    #expect(inspect(merged: false).choice == .worktree)
  }
}

@Suite struct SessionActionRequests {
  @Test func readsAndStopsABackgroundCommand() async throws {
    let channel = RecordingChannel(["sessions.taskOutput": ["output": "ready on :5173", "truncated": true]])
    let client = HostClient(channel: channel)
    let read = try await client.taskOutput("s1", taskId: "t1")
    #expect(read.output == "ready on :5173" && read.truncated)
    try await client.stopTask("s1", taskId: "t1")
    #expect(channel.requests.map(\.method) == ["sessions.taskOutput", "sessions.stopTask"])
    #expect(channel.requests.allSatisfy { $0.params == ["sessionId": "s1", "taskId": "t1"] })
  }

  @Test func removesAWorktreeWithWhatWasShownAndNotTheOtherSessions() async throws {
    let channel = RecordingChannel(["worktrees.inspect": inspection, "worktrees.remove": .object(summary)])
    let client = HostClient(channel: channel)
    let inspected = try await client.inspectWorktree("s1")
    #expect(inspected.others == ["s2"])
    #expect(inspected.choice == .atStake)
    _ = try await client.removeWorktree("s1", deleteBranch: false, inspected: inspected)
    #expect(
      channel.requests.last?.params
        == [
          "sessionId": "s1", "branch": "keep",
          "expected": [
            "exists": true, "branchExists": true, "head": "abc", "uncommitted": 3, "unpushed": 2, "merged": false,
          ],
        ])
  }

  @Test func asksTheAgentForItsModelsAgain() async throws {
    let channel = RecordingChannel()
    try await HostClient(channel: channel).refreshModels("s1")
    #expect(channel.requests.map(\.method) == ["sessions.refreshModels"])
    #expect(channel.requests.first?.params == ["sessionId": "s1"])
  }

  @Test func keepsTheModelsAnOlderHostCannotReadAgain() async throws {
    try await HostClient(channel: FailingChannel(code: "unknown_method")).refreshModels("s1")
    await #expect(throws: HostRequestError.self) {
      try await HostClient(channel: FailingChannel(code: "unavailable")).refreshModels("s1")
    }
  }

  @Test func retriesSkipsAndReadsAWorktreeSetup() async throws {
    let channel = RecordingChannel(["worktrees.setupLog": ["log": "$ pnpm install\nDone", "start": 0, "end": 18]])
    let client = HostClient(channel: channel)
    try await client.retryWorktreeSetup("s1")
    try await client.skipWorktreeSetup("s1")
    #expect(try await client.worktreeSetupLog("s1") == "$ pnpm install\nDone")
    #expect(channel.requests.map(\.method) == ["worktrees.retrySetup", "worktrees.skipSetup", "worktrees.setupLog"])
    #expect(channel.requests.allSatisfy { $0.params == ["sessionId": "s1"] })
  }

  @Test func runsAReplysCodeBlockToldOrNot() async throws {
    let channel = RecordingChannel(["sessions.runCommand": ["terminalId": "term-1", "notified": false]])
    let client = HostClient(channel: channel)
    let run = try await client.runCommand("s1", command: "brew install ffmpeg", notify: false)
    #expect(run.terminalId == "term-1" && !run.notified)
    #expect(
      channel.requests.first?.params == ["sessionId": "s1", "command": "brew install ffmpeg", "notify": false])
  }

  @Test func stopsAndHandsBackTheComputer() async throws {
    let channel = RecordingChannel()
    let client = HostClient(channel: channel)
    try await client.stopComputer("s1")
    try await client.handBackComputer("s1")
    #expect(channel.requests.map(\.method) == ["computer.stop", "computer.handBack"])
    #expect(channel.requests.allSatisfy { $0.params == ["sessionId": "s1"] })
  }

  @Test func attachesAMentionedFileByItsPathInTheProject() async throws {
    let channel = RecordingChannel([
      "attachments.add": ["id": "a1", "type": "file", "name": "report.ts", "uri": "file:///p/src/report.ts"]
    ])
    let client = HostClient(channel: channel)
    let added = try await client.addProjectAttachment(projectPath: "/p", path: "src/report.ts")
    #expect(added.id == "a1")
    #expect(
      channel.requests.first?.params == ["source": ["projectPath": "/p", "path": "src/report.ts"], "thumb": nil])
  }

  @Test func listsTheOutline() async throws {
    let channel = RecordingChannel([
      "sessions.outline": ["entries": [["pos": 0, "entryId": "u1", "text": "Add a flag", "title": nil]]]
    ])
    let entries = try await HostClient(channel: channel).outline("s1")
    #expect(entries.map(\.entryId) == ["u1"])
  }

  @Test func discardsSwitchesAndPublishes() async throws {
    let channel = RecordingChannel([
      "git.discardChanges": ["status": status, "log": ""], "git.switchBranch": ["status": status, "log": ""],
      "git.publishBranch": ["status": status, "log": ""],
    ])
    let client = HostClient(channel: channel)
    let after = try await client.gitDiscard("/p", paths: ["test/a b.ts"])
    #expect(after.head.branch == "feat/x")
    _ = try await client.gitSwitchBranch("/p", branch: "fix/y", create: true)
    _ = try await client.gitPublishBranch("/p", remote: "origin")
    #expect(
      channel.requests.map(\.params) == [
        ["projectPath": "/p", "paths": ["test/a b.ts"]],
        ["projectPath": "/p", "branch": "fix/y", "create": true],
        ["projectPath": "/p", "remote": "origin"],
      ])
  }

  @Test func takesOverAndHandsBackATerminal() async throws {
    let channel = RecordingChannel(["terminals.takeOver": true, "terminals.handBack": false])
    let client = TerminalClient(channel: channel)
    #expect(try await client.takeOver("t1"))
    #expect(try await !client.handBack("t1"))
    #expect(channel.requests.allSatisfy { $0.params == ["id": "t1"] })
  }

  @Test func readsAndSetsADevicesAppearance() async throws {
    let channel = RecordingChannel(["devices.appearance": ["appearance": "dark"]])
    let client = MobileDeviceClient(channel: channel)
    #expect(try await client.appearance("ios-sim:1", sessionId: "s1") == "dark")
    try await client.setAppearance("ios-sim:1", sessionId: "s1", dark: false)
    #expect(
      channel.requests.last?.params == ["deviceId": "ios-sim:1", "sessionId": "s1", "appearance": "light"])
  }

  @Test func readsWhetherTheHostBootedADevice() throws {
    let booted = try JSONDecoder().decode(
      MobileDevice.self,
      from: Data(
        #"{"id":"ios-sim:1","platform":"ios","kind":"simulator","name":"iPhone 17","state":"booted","problems":[],"bootedByHost":true}"#
          .utf8))
    #expect(booted.bootedByHost)
    let older = try JSONDecoder().decode(
      MobileDevice.self,
      from: Data(
        #"{"id":"ios:2","platform":"ios","kind":"physical","name":"Phone","state":"connected","problems":[]}"#.utf8))
    #expect(!older.bootedByHost)
  }
}
