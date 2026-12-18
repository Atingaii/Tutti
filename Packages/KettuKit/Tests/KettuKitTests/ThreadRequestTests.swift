import Foundation
import Synchronization
import Testing

@testable import KettuKit

// The thread's requests besides permissions, as the host writes them (`src/shared/thread.ts`), and
// the answers as its contract takes them (`src/shared/agent-host.ts`).

private let lin: JSONValue = ["id": "9ed0", "name": "Lin's iPhone"]

@Suite struct ReadsThreadRequests {
  @Test func readsProjectWritesAndGlobalProposals() {
    let written = ThreadEntry(json: [
      "kind": "memory", "id": "w:1", "layer": "project", "action": "remember", "memoryId": "tests-use-vitest",
      "title": "Tests use vitest", "status": "written", "undo": "u1", "draft": nil, "after": "m:1",
    ])
    let proposed = ThreadEntry(json: [
      "kind": "memory", "id": "w:2", "layer": "global", "action": "update", "memoryId": "tz", "title": "Time zone",
      "status": "proposed", "undo": nil, "after": nil,
      "draft": [
        "title": "Works in Central European Time", "description": "Where they work", "body": "Lives in Berlin.",
      ],
    ])
    let declined = ThreadEntry(json: [
      "kind": "memory", "id": "w:3", "layer": "global", "action": "remember", "memoryId": nil, "title": "pnpm",
      "status": "declined", "undo": nil, "draft": nil, "device": lin, "after": nil,
    ])
    guard case .memory(let project) = written, case .memory(let global) = proposed,
      case .memory(let no) = declined
    else {
      Issue.record("not memory writes")
      return
    }
    #expect(project.layer == .project && project.status == .written && project.undo == "u1")
    #expect(global.action == .update && global.status == .proposed && global.draft?.body == "Lives in Berlin.")
    #expect(no.memoryId == nil && no.status == .declined && no.device?.name == "Lin's iPhone")
    let later = ThreadEntry(json: ["kind": "memory", "id": "w:4", "layer": "team", "action": "remember"])
    #expect(later == .unsupported(id: "w:4", kind: "memory"))
  }

  @Test func readsStepsOnlyAPersonCanDoAndTakeovers() {
    let ask = ThreadEntry(json: [
      "kind": "control_ask", "id": "c:1", "surface": "browser", "step": "sign_in", "target": "github.com",
      "reason": "Settings need a sign-in.", "outcome": nil, "after": nil,
    ])
    let ended = ThreadEntry(json: [
      "kind": "control_ask", "id": "c:2", "surface": "device", "step": "code", "target": nil, "reason": "",
      "outcome": "ended", "after": nil,
    ])
    let handedBack = ThreadEntry(json: [
      "kind": "control_note", "id": "n:1", "surface": "browser", "event": "handed_back", "durationMs": 130_000,
      "after": nil,
    ])
    let paused = ThreadEntry(json: [
      "kind": "control_note", "id": "n:2", "surface": "computer", "event": "paused", "app": "Xcode", "after": nil,
    ])
    let later = ThreadEntry(json: ["kind": "control_note", "id": "n:3", "surface": "browser", "event": "waved"])
    guard case .controlAsk(let open) = ask, case .controlAsk(let over) = ended,
      case .controlNote(let back) = handedBack, case .controlNote(let pause) = paused
    else {
      Issue.record("not control entries")
      return
    }
    #expect(open.step == .signIn && open.target == "github.com" && open.outcome == nil)
    #expect(over.surface == .device && over.target == nil && over.outcome == .ended)
    #expect(back.event == .handedBack(durationMs: 130_000))
    #expect(pause.surface == .computer && pause.event == .paused(app: "Xcode"))
    guard case .controlNote(let unknownNote) = later else {
      Issue.record("Expected forward-compatible .controlNote fallback, got \(later)")
      return
    }
    #expect(unknownNote.event == .other(event: "waved"))
  }

  @Test func readsAFoldersHooksAndProblemReports() {
    let hooks = ThreadEntry(json: [
      "kind": "project_hooks", "id": "h:1", "decision": "skip", "device": lin, "after": nil,
      "hooks": [["event": "SessionStart", "target": "./scripts/dev-env.sh"]],
    ])
    let sent = ThreadEntry(json: [
      "kind": "problem_report", "id": "r:1", "title": "Preview blank", "details": "After update_artifact",
      "error": "timeout", "at": 1_763_200_000_000, "outcome": ["kind": "sent", "reportId": "KR-7F3A"], "after": nil,
    ])
    let waiting = ThreadEntry(json: [
      "kind": "problem_report", "id": "r:2", "title": "Copy", "details": "Old version", "error": nil, "at": 1,
      "outcome": nil, "after": nil,
    ])
    guard case .projectHooks(let hook) = hooks, case .problemReport(let done) = sent,
      case .problemReport(let open) = waiting
    else {
      Issue.record("not read")
      return
    }
    #expect(hook.decision == .skip && hook.hooks.first?.event == "SessionStart" && hook.device?.id == "9ed0")
    #expect(done.outcome == .sent(reportId: "KR-7F3A") && done.error == "timeout")
    #expect(open.outcome == nil && open.error == nil)
  }

  @Test func readsMarketplaceCardsAndWhatBecameOfThem() {
    var card: JSONObject = [
      "kind": "market_publish", "id": "p:1", "action": "publish",
      "item": [
        "name": "Release notes", "slug": "release-notes", "kind": "skill", "harness": nil,
        "description": "Drafts release notes",
      ],
      "listingId": nil, "version": "1.0.0", "previous": nil, "installs": 0, "visibility": "public", "notes": nil,
      "adds": [["label": "skills", "items": ["release-notes"]]], "runs": [], "manifest": "SKILL.md",
      "folder": "~/skills/release-notes", "files": [["path": "SKILL.md", "size": 3200]], "bytes": 3200,
      "changes": nil, "publisher": ["suggested": "amigo"], "expiresAt": 1_763_200_000_000, "outcome": nil,
      "after": nil,
    ]
    guard case .marketPublish(let fresh) = ThreadEntry(json: card) else {
      Issue.record("not a publish card")
      return
    }
    #expect(fresh.isNewListing && fresh.suggestedPublisher == "amigo" && fresh.visibility == .everyone)
    #expect(fresh.files.first?.size == 3200 && fresh.adds.first?.items == ["release-notes"])

    card["id"] = "p:2"
    card["listingId"] = "abcdefghij"
    card["previous"] = "1.0.0"
    card["version"] = "1.1.0"
    card["publisher"] = nil
    card["changes"] = [["path": "SKILL.md", "status": "changed", "added": 12, "removed": 3]]
    card["outcome"] = [
      "kind": "failed", "message": "Checks failed", "problems": [["path": ".env", "message": "Looks like a secret"]],
    ]
    guard case .marketPublish(let version) = ThreadEntry(json: card) else {
      Issue.record("not a publish card")
      return
    }
    #expect(version.isNewVersion && version.suggestedPublisher == nil && version.changes?.first?.added == 12)
    #expect(
      version.outcome
        == .failed(message: "Checks failed", problems: [.init(path: ".env", message: "Looks like a secret")]))

    card["id"] = "p:3"
    card["outcome"] = ["kind": "published", "listingId": "abcdefghij", "handle": "amigo", "version": "1.1.0"]
    guard case .marketPublish(let published) = ThreadEntry(json: card) else { return }
    #expect(published.outcome == .published(handle: "amigo", version: "1.1.0"))

    // A version the service holds for review; a host older than the field never sends it.
    card["id"] = "p:5"
    card["outcome"] = [
      "kind": "published", "listingId": "abcdefghij", "handle": "amigo", "version": "1.1.0", "held": true,
    ]
    guard case .marketPublish(let held) = ThreadEntry(json: card) else { return }
    #expect(held.outcome == .held(handle: "amigo", version: "1.1.0") && held.previous == "1.0.0")
    card["outcome"] = [
      "kind": "published", "listingId": "abcdefghij", "handle": "amigo", "version": "1.1.0", "held": false,
    ]
    guard case .marketPublish(let listed) = ThreadEntry(json: card) else { return }
    #expect(listed.outcome == .published(handle: "amigo", version: "1.1.0"))

    card["id"] = "p:4"
    card["outcome"] = ["kind": "vanished"]
    guard case .marketPublish(let unknownPublish) = ThreadEntry(json: card) else {
      Issue.record("Expected forward-compatible .marketPublish fallback")
      return
    }
    #expect(unknownPublish.outcome == .other("vanished"))
  }

  @Test func readsDeadlinesRevokesAndSetupSteps() {
    guard
      case .deviceAccess(let access) = ThreadEntry(json: [
        "kind": "device_access", "id": "d:1", "deviceId": "ios-sim:1", "deviceName": "Pixel 9", "decision": "session",
        "expiresAt": 1_763_200_000_000, "revoked": true, "after": nil,
      ]),
      case .hostRequest(let setup) = ThreadEntry(json: [
        "kind": "computer_setup", "id": "s:1", "requestId": 3,
        "steps": ["enable", "accessibility", "screen-recording"],
        "done": ["enable", "later-step"], "outcome": nil, "after": nil,
      ])
    else {
      Issue.record("not read")
      return
    }
    #expect(access.expiresAt == 1_763_200_000_000 && access.revoked == true)
    #expect(setup.subject == .computerSetup && setup.answer == nil)
    #expect(setup.steps == [.enable, .accessibility, .screenRecording] && setup.done == [.enable])
  }

  @Test func readsAnMcpServersFormItsLinkAndWhatWasSent() throws {
    let form: JSONObject = [
      "kind": "tool", "id": "t:1", "title": "linear", "toolKind": "other", "status": "pending", "content": [],
      "locations": [], "permissionResult": nil,
      "permission": [
        "requestId": "r1",
        "options": [
          ["id": "accept", "name": "Submit", "kind": "allow_once"],
          ["id": "decline", "name": "Decline", "kind": "reject_once"],
        ],
        "elicitation": [
          "kind": "form", "server": "linear", "message": "Create an issue?",
          "fields": [
            ["key": "title", "title": "Title", "required": true, "type": "text", "maxLength": 80],
            [
              "key": "estimate", "title": "Estimate", "required": false, "type": "number", "integer": true,
              "minimum": 0,
            ],
            ["key": "notify", "title": "Notify", "required": false, "type": "boolean", "default": true],
            [
              "key": "team", "title": "Team", "required": true, "type": "choice", "default": "web",
              "choices": [["value": "web", "label": "Web"], ["value": "ios", "label": "iOS"]],
            ],
            ["key": "where", "title": "Where", "required": false, "type": "location"],
          ],
        ],
      ],
    ]
    guard case .tool(let tool) = ThreadEntry(json: form),
      case .form(let server, let message, let fields) = tool.permission?.elicitation
    else {
      Issue.record("not a form")
      return
    }
    #expect(server == "linear" && message == "Create an issue?")
    #expect(fields.map(\.key) == ["title", "estimate", "notify", "team", "where"])
    #expect(fields[0].kind == .text(format: nil, minLength: nil, maxLength: 80, default: nil) && fields[0].required)
    #expect(fields[1].kind == .number(integer: true, minimum: 0, maximum: nil, default: nil))
    #expect(fields[2].kind == .boolean(default: true))
    #expect(
      fields[3].kind == .choice([.init(value: "web", label: "Web"), .init(value: "ios", label: "iOS")], default: "web"))
    #expect(fields[4].kind == .unsupported("location"))

    var link = form
    link["id"] = "t:2"
    link["permission"] = [
      "requestId": "r2", "options": [],
      "elicitation": ["kind": "url", "server": "github", "message": "Authorize", "url": "https://github.com/login"],
    ]
    guard case .tool(let opened) = ThreadEntry(json: link) else { return }
    #expect(
      opened.permission?.elicitation == .url(server: "github", message: "Authorize", url: "https://github.com/login"))

    var later = form
    later["id"] = "t:3"
    later["permission"] = ["requestId": "r3", "options": [], "elicitation": ["kind": "oauth", "server": "x"]]
    guard case .tool(let other) = ThreadEntry(json: later) else {
      Issue.record("a kind it does not know took the whole request")
      return
    }
    #expect(other.permission?.elicitation == .other)

    var answered = form
    answered["id"] = "t:4"
    answered["status"] = "completed"
    answered["permission"] = nil
    answered["elicitation"] = ["server": "linear", "kind": "form"]
    answered["permissionResult"] = [
      "optionId": "accept", "kind": "allow_once", "fields": [["title": "Title", "value": "Flaky report test"]],
    ]
    guard case .tool(let done) = ThreadEntry(json: answered),
      case .answered(_, _, let details) = done.permissionResult
    else {
      Issue.record("not an answered form")
      return
    }
    #expect(done.elicitation?.server == "linear" && done.elicitation?.kind == "form")
    #expect(details?.fields == [AnsweredField(title: "Title", value: "Flaky report test")])
  }
}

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

@Suite struct AnswersThreadRequests {
  @Test func answersByEntryWithTheHostsWords() async throws {
    let channel = RecordingChannel()
    let client = HostClient(channel: channel)
    try await client.answerMemory("s", entryId: "w:2", remember: false)
    try await client.undoMemory("s", entryId: "w:1")
    try await client.answerControlAsk("s", entryId: "c:1", outcome: .done)
    try await client.answerProjectHooks("s", entryId: "h:1", choice: .all)
    try await client.answerComputerApp("s", entryId: "a:1", choice: .always)
    try await client.answerBrowserOrigin("s", entryId: "b:1", choice: .project)
    try await client.declineComputerSetup("s", entryId: "x:1")
    try await client.revokeDeviceAccess("s", deviceId: "ios-sim:1")
    let asked = channel.requests
    #expect(
      asked.map(\.method) == [
        "sessions.answerMemory", "sessions.undoMemory", "control.answerAsk", "sessions.answerProjectHooks",
        "computer.answerApp", "browser.answerOrigin", "computer.declineSetup", "devices.revokeAccess",
      ])
    #expect(asked[0].params == ["sessionId": "s", "entryId": "w:2", "decision": "skip"])
    #expect(asked[1].params == ["sessionId": "s", "entryId": "w:1"])
    #expect(asked[2].params == ["sessionId": "s", "entryId": "c:1", "outcome": "done"])
    #expect(asked[3].params == ["sessionId": "s", "entryId": "h:1", "decision": "all"])
    #expect(asked[4].params == ["sessionId": "s", "entryId": "a:1", "decision": "always"])
    #expect(asked[5].params == ["sessionId": "s", "entryId": "b:1", "decision": "project"])
    #expect(asked[6].params == ["sessionId": "s", "entryId": "x:1"])
    #expect(asked[7].params == ["sessionId": "s", "deviceId": "ios-sim:1"])
  }

  @Test func saysWhatBecameOfAReport() async throws {
    let channel = RecordingChannel()
    let client = HostClient(channel: channel)
    try await client.answerReport("s", entryId: "r:1", outcome: .sent(reportId: "KR-7F3A"))
    try await client.answerReport("s", entryId: "r:1", outcome: .saved)
    try await client.answerReport("s", entryId: "r:1", outcome: .skipped)
    #expect(
      channel.requests.map(\.params["outcome"]) == [
        ["kind": "sent", "reportId": "KR-7F3A"], ["kind": "saved"], ["kind": "skipped"],
      ])
  }

  @Test func packsADraftedReportWithWhereItCameFrom() async throws {
    let channel = RecordingChannel(["host.report": ["ok": false, "reason": "failed"]])
    let client = HostClient(channel: channel)
    _ = try? await client.buildReport(
      description: "Preview blank\n\nAfter update", range: .hour, extras: [],
      context: ReportContext(sessionId: "s", agentId: "claude-code", error: nil))
    #expect(
      channel.requests.first?.params == [
        "request": [
          "description": "Preview blank\n\nAfter update", "range": ["kind": "hour"], "extras": [],
          "context": ["sessionId": "s", "agentId": "claude-code", "error": nil],
        ]
      ])
  }

  @Test func sendsOnlyWhatAPublishTakes() async throws {
    let channel = RecordingChannel()
    let client = HostClient(channel: channel)
    try await client.answerPublish(
      "s", entryId: "p:1", decision: .confirm, visibility: .onlyMe, notes: nil, handle: "amigo")
    try await client.answerPublish("s", entryId: "p:1", decision: .later, visibility: .everyone, notes: "x")
    #expect(
      channel.requests[0].params == [
        "sessionId": "s", "entryId": "p:1", "decision": "confirm", "visibility": "private", "handle": "amigo",
      ])
    #expect(channel.requests[1].params == ["sessionId": "s", "entryId": "p:1", "decision": "later"])
  }

  @Test func submitsAFormsValuesAsTheirTypes() async throws {
    let channel = RecordingChannel()
    let client = HostClient(channel: channel)
    try await client.respondWithValues(
      "s", requestId: "r1",
      values: [
        "title": .text("Flaky"), "estimate": .number(3), "ratio": .number(2.5), "notify": .bool(true),
        "labels": .list(["bug", "ci"]),
      ])
    #expect(channel.requests.first?.method == "permissions.respond")
    #expect(
      channel.requests.first?.params == [
        "sessionId": "s", "requestId": "r1",
        "values": ["title": "Flaky", "estimate": 3, "ratio": 2.5, "notify": true, "labels": ["bug", "ci"]],
      ])
  }

  @Test func readsWhetherTheHostsCloudIsOn() async throws {
    let off = HostClient(channel: RecordingChannel(["settings.get": ["cloud": ["enabled": false]]]))
    let on = HostClient(channel: RecordingChannel(["settings.get": ["cloud": ["enabled": true]]]))
    let older = HostClient(channel: RecordingChannel(["settings.get": ["general": [:]]]))
    #expect(try await off.cloudEnabled() == false)
    #expect(try await on.cloudEnabled())
    #expect(try await older.cloudEnabled())
  }
}
