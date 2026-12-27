import Foundation
import Testing

@testable import KettuKit

// The thread entries and fields the 2026-11 screens draw, as the agent host writes them
// (`src/shared/thread.ts`, `src/agent-host/sessions.ts`, the fixtures of `src/shared/thread.test.ts`),
// and the answers it takes (`src/agent-host/validate.ts`).

private let item: JSONValue = [
  "id": "appearance.color-mode", "place": "Appearance › Theme", "name": "Color mode",
  "from": ["value": "system", "text": "System"], "to": ["value": "dark", "text": "Dark"],
  "section": "appearance", "item": nil, "row": "color-mode",
]

private let warned: JSONValue = [
  "id": "remote.terminal", "place": "Remote access", "name": "Allow terminal",
  "from": ["value": false, "text": "Off"], "to": ["value": true, "text": "On"],
  "warning": "Paired devices can run commands on this computer.", "section": "remote", "item": nil,
  "row": "terminal",
]

@Suite struct SettingsChangeEntries {
  @Test func readsACardWaitingForTheUser() throws {
    let entry = ThreadEntry(json: [
      "kind": "settings_change", "id": "e:5", "items": [item, warned], "asked": true, "expiresAt": 1_700_000_600_000,
      "outcome": nil, "after": "a:4",
    ])
    guard case .settingsChange(let change) = entry else { Issue.record("not decoded: \(entry)"); return }
    #expect(change.asked && change.outcome == nil)
    #expect(change.expiresAt == 1_700_000_600_000)
    #expect(change.items[0].to.value == "dark")
    #expect(change.items[1].from.value == false)
    #expect(change.items[1].warning != nil)
    #expect(change.items[0].row == "color-mode")
  }

  @Test func readsEachOutcome() throws {
    func outcome(_ value: JSONValue) -> SettingsChangeEntry.Outcome? {
      guard
        case .settingsChange(let change) = ThreadEntry(json: [
          "kind": "settings_change", "id": "e:5", "items": [item], "asked": false, "expiresAt": nil,
          "outcome": value, "after": nil, "device": ["id": "d1", "name": "iPhone"],
        ])
      else { return nil }
      return change.outcome
    }
    #expect(outcome(["kind": "changed"]) == .changed(undone: false, stale: false))
    #expect(outcome(["kind": "changed", "undone": true]) == .changed(undone: true, stale: false))
    #expect(outcome(["kind": "changed", "stale": true]) == .changed(undone: false, stale: true))
    #expect(outcome(["kind": "expired"]) == .expired)
    #expect(outcome(["kind": "failed", "message": "Unknown row"]) == .failed(message: "Unknown row"))
  }

  @Test func leavesAnOutcomeItDoesNotKnowToTheHostOnlyCard() {
    let entry = ThreadEntry(json: [
      "kind": "settings_change", "id": "e:5", "items": [item], "asked": true, "expiresAt": 1,
      "outcome": ["kind": "later"],
      "after": nil,
    ])
    #expect(entry == .unsupported(id: "e:5", kind: "settings_change"))
  }

  @Test func answersAndUndoes() async throws {
    let channel = CallRecorder()
    let client = HostClient(channel: channel)
    try await client.answerSettingsChange("s1", entryId: "e:5", decision: .keep)
    try await client.undoSettingsChange("s1", entryId: "e:5")
    #expect(channel.requests[0].method == "settings.answerChange")
    #expect(channel.requests[0].params == ["sessionId": "s1", "entryId": "e:5", "decision": "keep"])
    #expect(channel.requests[1].method == "settings.undoChange")
    #expect(channel.requests[1].params == ["sessionId": "s1", "entryId": "e:5"])
  }
}

@Suite struct SurfaceAccessEntries {
  @Test func readsARequestAndItsAnswer() throws {
    let waiting = ThreadEntry(json: [
      "kind": "surface_access", "id": "e:7", "surface": "terminal", "targetId": "term-1", "targetName": "pnpm dev",
      "rename": "Dev server", "decision": nil, "expiresAt": 1_700_000_120_000, "after": nil,
    ])
    guard case .surfaceAccess(let access) = waiting else { Issue.record("not decoded"); return }
    #expect(access.surface == .terminal && access.decision == nil)
    #expect(access.rename == "Dev server" && access.readOnly == nil)

    let answered = ThreadEntry(json: [
      "kind": "surface_access", "id": "e:8", "surface": "browser", "targetId": "tab-2", "targetName": "Dashboard",
      "readOnly": true, "decision": "allow", "revoked": true, "device": ["id": "d1", "name": "iPhone"], "after": "a:3",
    ])
    guard case .surfaceAccess(let allowed) = answered else { Issue.record("not decoded"); return }
    #expect(allowed.decision == .allow && allowed.revoked == true && allowed.readOnly == true)
    #expect(allowed.device?.name == "iPhone")
  }

  @Test func answersAndTakesATerminalBack() async throws {
    let channel = CallRecorder()
    let client = HostClient(channel: channel)
    try await client.answerSurfaceAccess("s1", entryId: "e:7", choice: .allow)
    try await client.revokeTerminalAccess("s1", terminalId: "term-1")
    #expect(channel.requests[0].method == "surfaces.answerAccess")
    #expect(channel.requests[0].params == ["sessionId": "s1", "entryId": "e:7", "decision": "allow"])
    #expect(channel.requests[1].method == "terminals.revokeAccess")
    #expect(channel.requests[1].params == ["sessionId": "s1", "terminalId": "term-1"])
  }
}

@Suite struct TaskDeliveryEntries {
  @Test func readsTheHostsFixtures() throws {
    let done = ThreadEntry(json: [
      "kind": "task_delivery", "id": "e:17", "taskId": "t-1", "title": "Ship the release", "status": "done",
      "steps": 3, "durationMs": 60_000,
      "deliverables": [
        ["kind": "pull_request", "url": "https://github.com/o/r/pull/1"],
        ["kind": "document", "artifactId": "art_1", "version": 2, "title": "Design"],
        ["kind": "file", "title": "App.dmg", "detail": nil, "path": "/w/App.dmg"],
        ["kind": "link", "title": "Build 42", "detail": "iOS", "url": "https://example.com/b/42"],
      ],
      "written": ["agentId": "claude-code"], "publishAsked": 1_700_000_000_000, "after": nil,
    ])
    guard case .taskDelivery(let delivery) = done else { Issue.record("not decoded"); return }
    #expect(delivery.status == .done && delivery.steps == 3)
    #expect(
      delivery.deliverables == [
        .pullRequest(url: "https://github.com/o/r/pull/1"),
        .document(artifactId: "art_1", version: 2, title: "Design"),
        .file(title: "App.dmg", detail: nil, path: "/w/App.dmg"),
        .link(title: "Build 42", detail: "iOS", url: "https://example.com/b/42"),
      ])
    #expect(delivery.written?.agentId == "claude-code")

    let cancelled = ThreadEntry(json: [
      "kind": "task_delivery", "id": "e:18", "taskId": "t-2", "title": "Try an idea", "status": "cancelled",
      "steps": 1, "durationMs": 5, "deliverables": [], "written": nil, "after": "m:1",
    ])
    guard case .taskDelivery(let other) = cancelled else { Issue.record("not decoded"); return }
    #expect(other.written == nil && other.publishAsked == nil)
  }
}

@Suite struct MessageSenders {
  @Test func readsKettusOwnMessagesAndApprovals() throws {
    let kettu = ThreadEntry(json: [
      "kind": "user", "id": "u1", "content": [["type": "text", "text": "Report your step."]], "kettu": true,
    ])
    let approval = ThreadEntry(json: [
      "kind": "user", "id": "u2", "content": [["type": "text", "text": "Approved."]], "approval": true,
    ])
    guard case .user(let reminder) = kettu, case .user(let approved) = approval else {
      Issue.record("not decoded")
      return
    }
    #expect(reminder.kettu == true && reminder.approval == nil)
    #expect(approved.approval == true)
  }

  @Test func readsAReportOfAStartedSessionsTurn() throws {
    let entry = ThreadEntry(json: [
      "kind": "user", "id": "u3", "content": [["type": "text", "text": "Codex finished."]],
      "from": ["sessionId": "s2", "title": "Review", "ended": ["agent": "Codex", "stopReason": "end_turn"]],
    ])
    let failed = ThreadEntry(json: [
      "kind": "user", "id": "u4", "content": [["type": "text", "text": "It failed."]],
      "from": ["sessionId": "s2", "title": "Review", "ended": ["agent": "Codex", "stopReason": nil]],
    ])
    guard case .user(let report) = entry, case .user(let failure) = failed else {
      Issue.record("not decoded")
      return
    }
    #expect(report.from?.ended == FromSession.Ended(agent: "Codex", stopReason: .endTurn))
    #expect(failure.from?.ended?.stopReason == nil)
  }

  @Test func readsAndSendsTheSessionsResourceReferences() throws {
    let refs: [JSONValue] = [
      ["type": "ref", "ref": ["kind": "terminal", "terminalId": "term-1", "name": "pnpm dev"]],
      ["type": "ref", "ref": ["kind": "page", "tabId": "tab-2", "name": "Dashboard"]],
      ["type": "ref", "ref": ["kind": "device", "deviceId": "sim-1", "name": "iPhone 17 Pro"]],
    ]
    let content: [UserContent] = try JSONValue.array(refs).decode()
    #expect(
      content == [
        .ref(.terminal(id: "term-1", name: "pnpm dev")), .ref(.page(tabId: "tab-2", name: "Dashboard")),
        .ref(.device(id: "sim-1", name: "iPhone 17 Pro")),
      ])
    #expect(try JSONValue(encoding: content) == .array(refs))
  }
}

@Suite struct ExtensionChangeEntries {
  private func read(_ fields: [String: JSONValue]) -> ExtensionChangeEntry? {
    var json: JSONObject = [
      "kind": "extension_change", "id": "e:9", "action": "install", "install": nil, "items": [], "restore": nil,
      "expiresAt": 1_700_000_600_000, "outcome": nil, "after": nil,
    ]
    for (key, value) in fields { json[key] = value }
    if case .extensionChange(let change) = ThreadEntry(json: json) { return change }
    return nil
  }

  private let plugin: JSONValue = [
    "kind": "plugin", "installedId": nil, "listingId": "l1", "name": "formatter", "title": "Formatter",
    "publisher": "kettu-labs", "trust": "official", "sourceKind": "github", "sourceLabel": "github.com/a/b",
    "risk": "high", "runtimeTier": 3, "counts": ["skills": 2],
    "servers": [["name": "fmt", "type": "stdio", "runs": "npx fmt"]],
    "permissions": [["permission": "sessions.content", "risk": "high"]], "hasHooks": true,
  ]

  @Test func readsAnInstallWaitingForTheUser() throws {
    let change = try #require(read(["install": plugin]))
    let install = try #require(change.install)
    #expect(change.outcome == nil && !change.canUndo)
    #expect(install.kind == .plugin && install.trust == .official && install.unreviewed)
    #expect(install.runtimeTier == 3 && install.counts?.skills == 2 && install.hasHooks)
    #expect(install.servers.first?.runs == "npx fmt")
    #expect(install.permissions == ["sessions.content"])
  }

  @Test func readsSwitchesAndEachOutcome() throws {
    let items: JSONValue = [
      ["kind": "skill", "id": "s1", "title": "Notes", "field": "enabled", "from": true, "to": false],
      ["kind": "theme", "id": "t1", "title": "Dusk", "field": "theme", "from": "Kettu", "to": "Dusk"],
    ]
    func done(_ outcome: JSONValue, restore: JSONValue = [["kind": "theme_active", "from": "a", "to": "b"]])
      -> ExtensionChangeEntry?
    {
      read(["action": "switch", "items": items, "restore": restore, "outcome": outcome])
    }
    let change = try #require(done(["kind": "done"]))
    #expect(change.items[0].to == .on(false) && change.items[1].to == .word("Dusk"))
    #expect(change.canUndo)
    #expect(done(["kind": "done", "undone": true])?.canUndo == false)
    #expect(done(["kind": "done", "stale": true])?.canUndo == false)
    #expect(done(["kind": "done"], restore: nil)?.canUndo == false)
    #expect(done(["kind": "failed", "message": "No"])?.outcome == .failed(message: "No"))
    #expect(done(["kind": "expired"])?.outcome == .expired)
  }

  @Test func leavesWhatItCannotReadToTheHostOnlyCard() {
    #expect(read(["install": plugin, "outcome": ["kind": "later"]]) == nil)
    #expect(read([:]) == nil)
  }
}
