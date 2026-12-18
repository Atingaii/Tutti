import Foundation
import Synchronization
import Testing

@testable import KettuKit

private final class StubHostChannel: HostChannel {
  private let handler: @Sendable (String, JSONValue) throws -> JSONValue
  private let recorded = Mutex<[(String, JSONValue)]>([])

  init(_ handler: @escaping @Sendable (String, JSONValue) throws -> JSONValue) {
    self.handler = handler
  }

  var requests: [(method: String, params: JSONValue)] {
    recorded.withLock { $0.map { ($0.0, $0.1) } }
  }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    recorded.withLock { $0.append((method, params)) }
    return try handler(method, params)
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

@Suite struct FileWriteAndConflictTests {
  @Test func writeFileSendsVersionAndDecodesResponse() async throws {
    let channel = StubHostChannel { method, _ in
      #expect(method == "files.write")
      return ["version": "sha256:new999", "size": 42]
    }
    let client = HostClient(channel: channel)
    let written = try await client.writeFile("/repo", path: "src/app.swift", text: "print(1)\n", version: "sha256:old1")
    #expect(written == FileWritten(version: "sha256:new999", size: 42))
    #expect(channel.requests.count == 1)
    #expect(
      channel.requests[0].params == [
        "projectPath": "/repo",
        "path": "src/app.swift",
        "text": "print(1)\n",
        "version": "sha256:old1",
      ])
  }

  @Test func writeFileForceOverwriteSendsNullVersion() async throws {
    let channel = StubHostChannel { _, _ in ["version": "sha256:forced", "size": 10] }
    let client = HostClient(channel: channel)
    let written = try await client.writeFile("/repo", path: "README.md", text: "# Hi", version: nil)
    #expect(written.version == "sha256:forced")
    #expect(channel.requests[0].params["version"] == .null)
  }

  @Test func detectsOptimisticConflictAndTrashUnavailableErrors() async {
    let conflict = HostRequestError(code: "conflict", message: "Changed on disk")
    #expect(conflict.isFileConflict)
    #expect(!conflict.isTrashUnavailable)

    let noTrash = HostRequestError(code: "unavailable", message: "No trash directory")
    #expect(noTrash.isTrashUnavailable)
    #expect(!noTrash.isFileConflict)

    let other = HostRequestError(code: "invalid_params", message: "Bad path")
    #expect(!other.isFileConflict)
    #expect(!other.isTrashUnavailable)

    let channel = StubHostChannel { _, _ in
      throw HostRequestError(code: "conflict", message: "File changed since read")
    }
    let client = HostClient(channel: channel)
    await #expect {
      _ = try await client.writeFile("/repo", path: "a.txt", text: "x", version: "v1")
    } throws: { error in
      (error as? HostRequestError)?.isFileConflict == true
    }
  }

  @Test func fileWriteLimitsMatchTextAndHtmlCaps() {
    #expect(FileWriteLimits.limit(for: "Sources/Main.swift") == 1_048_576)
    #expect(FileWriteLimits.limit(for: "index.html") == 10_000_000)
    #expect(FileWriteLimits.limit(for: "PAGE.HTM") == 10_000_000)
  }
}

@Suite struct PluginViewDecodingAndClientTests {
  @Test func decodesListDetailFormActionsAndErrorResults() throws {
    let listJSON: JSONValue = [
      "ok": true,
      "view": [
        "kind": "list",
        "scope": ["ENG", "Sprint 14"],
        "rows": [
          [
            "id": "ENG-412",
            "title": "Fix OAuth refresh race",
            "subtitle": "In Progress",
            "mono": false,
            "icon": "bug",
            "badges": [["text": "High", "tone": "warning"], ["text": "Custom", "tone": "unknown-tone"]],
            "end": "2h",
            "actions": [
              [
                "id": "open", "label": "Inspect", "primary": true,
                "open": ["view": "detail", "params": ["id": "ENG-412"]],
              ]
            ],
          ]
        ],
        "truncated": false,
        "empty": ["title": "No issues", "description": "All caught up"],
      ],
    ]
    let listResult: PluginViewResult = try listJSON.decode()
    #expect(listResult.ok)
    guard case .list(let list) = listResult.view else {
      Issue.record("Expected list content")
      return
    }
    #expect(list.scope == ["ENG", "Sprint 14"])
    #expect(list.rows.count == 1)
    #expect(list.rows[0].badges?.map(\.parsedTone) == [.warning, .neutral])
    #expect(list.rows[0].actions?.first?.open == PluginViewOpenTarget(view: "detail", params: ["id": "ENG-412"]))

    let detailJSON: JSONValue = [
      "ok": true,
      "view": [
        "kind": "detail",
        "title": "ENG-412",
        "subtitle": "Backend",
        "badges": [["text": "Done", "tone": "success"]],
        "fields": [["label": "Assignee", "value": "Alex", "mono": false]],
        "body": "### Root cause\nMissing lock.",
      ],
    ]
    let detailResult: PluginViewResult = try detailJSON.decode()
    guard case .detail(let detail) = detailResult.view else {
      Issue.record("Expected detail content")
      return
    }
    #expect(detail.title == "ENG-412")
    #expect(detail.fields?.first?.label == "Assignee")
    #expect(detail.body?.contains("Root cause") == true)

    let formJSON: JSONValue = [
      "ok": true,
      "view": [
        "kind": "form",
        "fields": [
          ["type": "switch", "key": "notify", "label": "Notify team", "value": true],
          [
            "type": "choice", "key": "priority", "label": "Priority",
            "options": [["value": "p0", "label": "Urgent"], ["value": "p1", "label": "High"]],
            "value": "p1",
          ],
          ["type": "text", "key": "title", "label": "Title", "placeholder": "Summary", "required": true],
        ],
        "submit": ["id": "create", "label": "Create issue", "primary": true],
      ],
    ]
    let formResult: PluginViewResult = try formJSON.decode()
    guard case .form(let form) = formResult.view else {
      Issue.record("Expected form content")
      return
    }
    #expect(form.fields.count == 3)
    #expect(form.fields[0].defaultValue == .bool(true))
    #expect(form.fields[1].defaultValue == .string("p1"))
    #expect(form.fields[2].defaultValue == .string(""))

    let actionsJSON: JSONValue = [
      "ok": true,
      "view": [
        "kind": "actions",
        "text": "Quick triggers",
        "actions": [["id": "sync", "label": "Sync now", "confirm": "Run sync?"]],
      ],
    ]
    let actionsResult: PluginViewResult = try actionsJSON.decode()
    guard case .actions(let actions) = actionsResult.view else {
      Issue.record("Expected actions content")
      return
    }
    #expect(actions.actions.first?.confirm == "Run sync?")

    let errJSON: JSONValue = [
      "ok": false,
      "error": ["code": "not_found", "detail": "API token missing"],
    ]
    let errResult: PluginViewResult = try errJSON.decode()
    #expect(!errResult.ok)
    #expect(errResult.error?.parsedCode == .notFound)
    #expect(errResult.error?.detail == "API token missing")
  }

  @Test func parsesPluginPanelID() {
    let parsed = PluginPanelID(rawValue: "linear/issues")
    #expect(parsed == PluginPanelID(pluginId: "linear", viewId: "issues"))
    #expect(parsed?.rawValue == "linear/issues")
    #expect(PluginPanelID(rawValue: "linear/nested/view") == PluginPanelID(pluginId: "linear", viewId: "nested/view"))
    #expect(PluginPanelID(rawValue: "no-slash") == nil)
    #expect(PluginPanelID(rawValue: "/view") == nil)
    #expect(PluginPanelID(rawValue: "plugin/") == nil)
  }

  @Test func sendsPluginViewDataAndActionRequests() async throws {
    let channel = StubHostChannel { method, _ in
      switch method {
      case "plugins.viewData":
        return ["ok": true, "view": ["kind": "list", "rows": []]]
      case "plugins.viewAction":
        return ["ok": true, "notice": "Assigned", "open": ["view": "detail", "params": ["id": "1"]]]
      default:
        return .null
      }
    }
    let client = HostClient(channel: channel)
    let data = try await client.pluginViewData(pluginId: "p1", viewId: "issues", params: ["team": "ENG"])
    #expect(data.ok)
    #expect(channel.requests[0].method == "plugins.viewData")
    #expect(
      channel.requests[0].params == [
        "pluginId": "p1",
        "viewId": "issues",
        "params": ["team": "ENG"],
      ])

    let act = try await client.pluginViewAction(
      pluginId: "p1", viewId: "issues", action: "assign", row: "ENG-1",
      values: ["notify": .bool(true), "note": .string("on it")])
    #expect(act.ok && act.notice == "Assigned" && act.open?.view == "detail")
    #expect(channel.requests[1].method == "plugins.viewAction")
    #expect(channel.requests[1].params["row"] == "ENG-1")
    #expect(channel.requests[1].params["values"] == ["notify": true, "note": "on it"])
  }
}

@Suite struct SwarmTypesAndClientTests {
  private func sampleSnapshotJSON() -> JSONValue {
    [
      "swarmId": "sw-1",
      "title": "Checkout v2",
      "status": "active",
      "createdAt": "2026-04-01T10:00:00Z",
      "source": "disk",
      "channels": ["general", "backend"],
      "overview": [
        "goal": "Ship unified checkout flow",
        "doneCount": 2,
        "totalCount": 5,
        "streams": [
          [
            "id": "ws-1", "title": "API", "members": ["api-worker"],
            "doneCount": 2, "totalCount": 2, "status": "done",
          ]
        ],
      ],
      "members": [
        [
          "name": "coordinator", "conversationId": "c-0", "sessionId": "s-0",
          "role": "coordinator", "state": "working", "model": "claude-sonnet-4",
          "workspaceMode": "inherit", "channels": ["general"], "lastReadSeq": 3, "lastPostSeq": 1,
        ],
        [
          "name": "api-worker", "conversationId": "c-1", "sessionId": "s-1",
          "role": "worker", "state": "working", "model": "gpt-5",
          "workspaceMode": "share", "channels": ["general", "backend"], "lastReadSeq": 3, "lastPostSeq": 2,
          "summary": "Implementing token refresh",
        ],
        [
          "name": "ui-worker", "conversationId": "c-2", "sessionId": "s-2",
          "role": "worker", "state": "waiting", "model": "claude-sonnet-4",
          "workspaceMode": "branch", "channels": ["general"], "lastReadSeq": 2, "lastPostSeq": 3,
        ],
        [
          "name": "old-worker", "conversationId": "c-3", "sessionId": "s-3",
          "role": "worker", "state": "killed",
          "workspaceMode": "share", "channels": [], "lastReadSeq": 1, "lastPostSeq": 0,
        ],
      ],
      "posts": [
        [
          "seq": 1, "agent": "coordinator", "text": "Kickoff @all see plan",
          "time": "10:01", "kind": "brief", "channel": "general", "mentions": ["all"], "refs": [],
        ],
        [
          "seq": 2, "agent": "api-worker", "text": "@coordinator @ui-worker schema ready after #1",
          "time": "10:05", "kind": "done", "channel": "backend", "mentions": ["coordinator", "ui-worker"], "refs": [1],
        ],
        [
          "seq": 3, "agent": "ui-worker", "text": "@api-worker wired UI against #2",
          "time": "10:08", "kind": "normal", "channel": "general", "mentions": ["api-worker", "#backend"], "refs": [2],
        ],
      ],
    ]
  }

  @Test func decodesSnapshotAndDerivesBadgeSummary() throws {
    let snapshot: SwarmSnapshot = try sampleSnapshotJSON().decode()
    #expect(snapshot.swarmId == "sw-1")
    #expect(snapshot.overview.progress == 0.4)
    #expect(snapshot.activeMembers.map(\.name) == ["coordinator", "api-worker"])
    #expect(snapshot.liveMembers.count == 3)
    #expect(snapshot.latestPost?.seq == 3)

    let badge = snapshot.badgeSummary(waitingApprovalCount: 1)
    #expect(badge.title == "Checkout v2")
    #expect(badge.activeCount == 2)
    #expect(badge.totalCount == 3)
    #expect(badge.postCount == 3)
    #expect(badge.waitingApprovalCount == 1)
    #expect(badge.latestPost?.seq == 3)
  }

  @Test func extractsSwarmSnapshotFromSessionPatchEvent() throws {
    let event: JSONValue = [
      "type": "session.patch",
      "sessionId": "s-0",
      "patches": [
        ["op": "session", "session": ["swarm": sampleSnapshotJSON()]]
      ],
    ]
    let matched = SwarmSnapshot.fromEvent(event, sessionId: "s-0")
    #expect(matched?.title == "Checkout v2")
    #expect(SwarmSnapshot.fromEvent(event, sessionId: "other") == nil)
  }

  @Test func loadsWorkerSwarmStateFromCoordinator() async throws {
    let snapJSON = sampleSnapshotJSON()
    let channel = StubHostChannel { method, params in
      switch method {
      case "sessions.snapshot":
        if params["sessionId"] == "s-1" {
          return [
            "session": [
              "id": "s-1",
              "subagent": [
                "swarmMember": [
                  "coordinatorSessionId": "s-0",
                  "name": "api-worker",
                  "role": "worker",
                  "model": "gpt-5",
                  "workspaceMode": "share",
                  "killed": false,
                  "directPromptable": true,
                ]
              ],
            ]
          ]
        }
        return ["session": ["id": "s-0", "swarm": snapJSON]]
      default:
        return .null
      }
    }
    let client = HostClient(channel: channel)
    let state = try await client.sessionSwarmState("s-1")
    #expect(state.hasSwarm)
    #expect(state.coordinatorSessionId == "s-0")
    #expect(state.memberInfo?.name == "api-worker")
    #expect(state.snapshot?.title == "Checkout v2")
  }
}

@Suite struct LiveSurfaceProtocolTests {
  @Test func decodesLegacyAndExtendedBrowserTab() throws {
    let legacy: JSONValue = [
      "id": "tab:1", "url": "https://kettu.ai", "title": "Kettu", "active": true, "by": "agent", "allowed": true,
    ]
    let decodedLegacy: SessionBrowserTab = try legacy.decode()
    #expect(!decodedLegacy.released)
    #expect(decodedLegacy.control == nil)
    #expect(decodedLegacy.asks == nil)

    let extended: JSONValue = [
      "id": "tab:2", "url": "https://app.linear.app", "title": "Linear", "active": false, "by": "user",
      "allowed": true, "released": true, "control": "asks",
      "asks": ["entryId": "ask-7", "title": "Sign in to Linear", "reason": "SSO required"],
      "viewport": ["name": "desktop", "width": 1280, "height": 800, "mobile": false],
      "canGoBack": true, "canGoForward": false, "loading": false,
    ]
    let decodedExt: SessionBrowserTab = try extended.decode()
    #expect(decodedExt.released)
    #expect(decodedExt.control == .asks)
    #expect(decodedExt.asks?.entryId == "ask-7")
    #expect(decodedExt.viewport?.width == 1280)
    #expect(decodedExt.canGoBack == true)
  }

  @Test func computesUniformViewportFitWithoutUpscaling() {
    let down = BrowserViewportFit.fit(
      viewportWidth: 1280, viewportHeight: 800, containerWidth: 320, containerHeight: 400)
    #expect(down.percent == 25)
    #expect(down.width == 320)
    #expect(down.height == 200)

    let noUpscale = BrowserViewportFit.fit(
      viewportWidth: 390, viewportHeight: 844, containerWidth: 1000, containerHeight: 1000)
    #expect(noUpscale.scale == 1)
    #expect(noUpscale.width == 390)
    #expect(noUpscale.height == 844)
  }

  @Test func sendsSurfaceControlRPCs() async throws {
    let channel = StubHostChannel { _, _ in .null }
    let client = HostClient(channel: channel)
    try await client.answerControlAsk(sessionId: "s-1", entryId: "e-9", done: true)
    try await client.takeOverComputer("s-1")
    try await client.browserTakeOver("s-1", tabId: "t-1")
    try await client.browserHandBack("s-1", durationMs: 4200)

    #expect(
      channel.requests.map(\.method) == [
        "control.answerAsk",
        "computer.takeOver",
        "browser.takeOver",
        "browser.handedBack",
      ])
    #expect(channel.requests[0].params["outcome"] == "done")
    #expect(channel.requests[3].params["durationMs"] == 4200)
  }
}
