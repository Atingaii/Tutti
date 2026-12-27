import Foundation
import Testing

@testable import KettuKit

private final class FailingChannel: HostChannel, @unchecked Sendable {
  let errorCode: String
  private(set) var methods: [String] = []

  init(errorCode: String) {
    self.errorCode = errorCode
  }

  func messages() -> AsyncStream<ChannelMessage> {
    AsyncStream { $0.finish() }
  }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    methods.append(method)
    throw HostRequestError(code: errorCode, message: "Unsupported method \(method)")
  }
}

private func sampleInboxItemJSON(
  id: String = "msg-1",
  kind: String = "default_chosen",
  renderKind: String = "pick",
  status: String = "open",
  unread: Bool = true,
  createdAt: Double = 100_000,
  updatedAt: Double = 100_000,
  laterAt: Double? = nil,
  done: JSONValue? = nil
) -> JSONValue {
  var obj: JSONObject = [
    "id": .string(id),
    "sessionId": "s-1",
    "taskId": "task-1",
    "projectPath": "/code/kettu-ios",
    "agentId": "codex",
    "agentName": "Codex",
    "harness": "codex",
    "kind": .string(kind),
    "renderKind": .string(renderKind),
    "title": "Folder icons for the project list",
    "context": "I went with B so the list could keep moving.",
    "taskTitle": "Refresh the project icons",
    "createdAt": .double(createdAt),
    "updatedAt": .double(updatedAt),
    "unread": .bool(unread),
    "status": .string(status),
    "options": [
      [
        "id": "a",
        "title": "A",
        "summary": "Outline",
        "preview": [
          "kind": "image", "blob": .string(String(repeating: "a", count: 64)), "mimeType": "image/png", "width": 120,
          "height": 120,
        ],
      ],
      [
        "id": "b",
        "title": "B",
        "summary": "Filled tab",
        "recommended": true,
        "pros": ["Higher contrast"],
        "cons": ["Slightly heavier"],
        "preview": ["kind": "artifact", "artifactId": "art-1", "artifactVersion": 2, "frame": "frame-b"],
      ],
      [
        "id": "c",
        "title": "C",
        "summary": "Two-tone",
        "preview": [
          "kind": "html", "htmlBlob": .string(String(repeating: "c", count: 64)),
          "pngBlob": .string(String(repeating: "d", count: 64)),
        ],
      ],
    ],
    "facts": [
      ["label": "Branch", "value": "feat/project-icons", "mono": true],
      ["label": "Files", "value": "3 icons updated"],
    ],
    "link": [
      "label": "Open App Store Connect",
      "url": "https://appstoreconnect.apple.com",
      "subtitle": "kettu-ios · Build 30",
    ],
    "suggestions": ["Done, it's submitted", "Remind me tonight"],
    "artifacts": [
      ["id": "art-1", "title": "Icon comparison", "kind": "canvas", "version": 2]
    ],
  ]
  if let laterAt { obj["laterAt"] = .double(laterAt) }
  if let done { obj["done"] = done }
  return .object(obj)
}

@Suite struct AgentInboxModelAndRPCTests {
  @Test func decodesAndEncodesFullAgentInboxItemWithAllPreviewKinds() throws {
    let raw = sampleInboxItemJSON()
    let item: AgentInboxItem = try raw.decode()

    #expect(item.id == "msg-1")
    #expect(item.sessionId == "s-1")
    #expect(item.taskId == "task-1")
    #expect(item.kind == .defaultChosen)
    #expect(item.kind.tone == .info)
    #expect(item.renderKind == .pick)
    #expect(item.unread == true)
    #expect(item.status == .open)
    #expect(item.options?.count == 3)
    #expect(item.recommendedOption?.id == "b")
    #expect(item.hasVisualPreviews == true)
    #expect(item.options?[0].preview?.kind == .image)
    #expect(item.options?[0].preview?.preferredImageBlob == String(repeating: "a", count: 64))
    #expect(item.options?[1].preview?.kind == .artifact)
    #expect(item.options?[1].preview?.artifactId == "art-1")
    #expect(item.options?[1].preview?.artifactVersion == 2)
    #expect(item.options?[1].preview?.frame == "frame-b")
    #expect(item.options?[1].pros == ["Higher contrast"])
    #expect(item.options?[1].cons == ["Slightly heavier"])
    #expect(item.options?[2].preview?.kind == .html)
    #expect(item.options?[2].preview?.preferredImageBlob == String(repeating: "d", count: 64))
    #expect(item.facts?.count == 2)
    #expect(item.facts?[0].mono == true)
    #expect(item.link?.label == "Open App Store Connect")
    #expect(item.suggestions == ["Done, it's submitted", "Remind me tonight"])
    #expect(item.artifacts?.first?.version == 2)

    let data = try JSONEncoder().encode(item)
    let roundTripped = try JSONDecoder().decode(AgentInboxItem.self, from: data)
    #expect(roundTripped == item)
  }

  @Test func decodesAgentInboxDoneFromDesktopStringOrArrayShapes() throws {
    // Desktop Kettu#5400 shape: `outcome` is String, `artifacts` is [AgentInboxArtifact]
    let desktopRaw = sampleInboxItemJSON(
      id: "done-desktop",
      kind: "report",
      renderKind: "approval",
      status: "done",
      unread: false,
      done: [
        "answer": "approve",
        "at": 200_000,
        "label": "Merged",
        "outcome": "Sent follow-up to session",
        "artifacts": [["id": "art-9", "title": "Release notes", "kind": "doc", "version": 1]],
      ]
    )
    let desktopItem: AgentInboxItem = try desktopRaw.decode()
    #expect(desktopItem.kind.tone == .ok)
    #expect(desktopItem.done?.answer == .approve)
    #expect(desktopItem.done?.label == "Merged")
    #expect(desktopItem.done?.outcome == ["Sent follow-up to session"])
    #expect(desktopItem.done?.outcomeText == "Sent follow-up to session")
    #expect(desktopItem.done?.artifacts?.first?.id == "art-9")

    // Array shape: `outcome` is [String], `artifacts` is [String], `answer` is object
    let arrayRaw = sampleInboxItemJSON(
      id: "done-array",
      kind: "failed",
      renderKind: "decision",
      status: "done",
      unread: false,
      done: [
        "answer": ["option": "retry", "text": "Use port 8788"],
        "at": 210_000,
        "label": "Retried · passed",
        "outcome": ["Restarted server", "Health check green"],
        "artifacts": ["art-log-1"],
      ]
    )
    let arrayItem: AgentInboxItem = try arrayRaw.decode()
    #expect(arrayItem.kind.tone == .danger)
    #expect(arrayItem.done?.answer == .reply(option: "retry", text: "Use port 8788"))
    #expect(arrayItem.done?.outcome == ["Restarted server", "Health check green"])
    #expect(arrayItem.done?.artifacts?.first?.id == "art-log-1")
  }

  @Test func roundTripsAllAgentInboxAnswerVariants() throws {
    let cases: [AgentInboxAnswer] = [
      .approve,
      .decline,
      .archive,
      .reply(option: "b", text: nil),
      .reply(option: nil, text: "Done, submitted"),
      .reply(option: "a", text: "Use thinner stroke"),
    ]
    for answer in cases {
      let data = try JSONEncoder().encode(answer)
      let decoded = try JSONDecoder().decode(AgentInboxAnswer.self, from: data)
      #expect(decoded == answer)
    }
    #expect(AgentInboxAnswer.approve.json == .string("approve"))
    #expect(AgentInboxAnswer.decline.json == .string("decline"))
    #expect(AgentInboxAnswer.archive.json == .string("archive"))
    #expect(AgentInboxAnswer.reply(option: "b", text: "Switch").json == ["option": "b", "text": "Switch"])
  }

  @Test func callsAllAgentInboxRPCsWithExactWireContract() async throws {
    let openItem = sampleInboxItemJSON(id: "m-1", status: "open", unread: true)
    let readItem = sampleInboxItemJSON(id: "m-1", status: "open", unread: false)
    let laterItem = sampleInboxItemJSON(id: "m-1", status: "open", unread: false, laterAt: 500_000)
    let doneItem = sampleInboxItemJSON(
      id: "m-1", status: "done", unread: false,
      done: ["answer": ["option": "b", "text": "Looks good"], "at": 250_000, "label": "Kept the default"]
    )
    let archivedItem = sampleInboxItemJSON(
      id: "m-1", status: "done", unread: false,
      done: ["answer": "archive", "at": 260_000, "label": "Archived"]
    )

    let recorder = CallRecorder([
      "agentInbox.list": ["items": [openItem]],
      "agentInbox.answer": ["item": doneItem],
      "agentInbox.markRead": ["item": readItem],
      "agentInbox.markAllRead": ["count": 3],
      "agentInbox.later": ["item": laterItem],
      "agentInbox.reopen": ["item": openItem],
      "agentInbox.archive": ["item": archivedItem],
    ])
    let client = HostClient(channel: recorder)

    let listed = try await client.agentInboxList(status: .open, limit: 50)
    #expect(listed.count == 1)
    #expect(recorder.requests[0].method == "agentInbox.list")
    #expect(recorder.requests[0].params["status"]?.stringValue == "open")
    #expect(recorder.requests[0].params["limit"]?.intValue == 50)

    let answered = try await client.agentInboxAnswer(
      id: "m-1", answer: .reply(option: "b", text: "Looks good"), label: "Kept the default")
    #expect(answered.status == .done)
    #expect(recorder.requests[1].method == "agentInbox.answer")
    #expect(recorder.requests[1].params["id"]?.stringValue == "m-1")
    #expect(recorder.requests[1].params["answer"]?["option"]?.stringValue == "b")
    #expect(recorder.requests[1].params["answer"]?["text"]?.stringValue == "Looks good")
    #expect(recorder.requests[1].params["label"]?.stringValue == "Kept the default")

    let marked = try await client.agentInboxMarkRead(id: "m-1", unread: false)
    #expect(marked.unread == false)
    #expect(recorder.requests[2].method == "agentInbox.markRead")
    #expect(recorder.requests[2].params["unread"]?.boolValue == false)

    let count = try await client.agentInboxMarkAllRead()
    #expect(count == 3)
    #expect(recorder.requests[3].method == "agentInbox.markAllRead")

    let deferred = try await client.agentInboxLater(id: "m-1", until: 500_000)
    #expect(deferred.laterAt == 500_000)
    #expect(recorder.requests[4].method == "agentInbox.later")
    #expect(recorder.requests[4].params["until"]?.numberValue == 500_000)

    let reopened = try await client.agentInboxReopen(id: "m-1")
    #expect(reopened.status == .open)
    #expect(recorder.requests[5].method == "agentInbox.reopen")

    let archived = try await client.agentInboxArchive(id: "m-1")
    #expect(archived.done?.answer == .archive)
    #expect(recorder.requests[6].method == "agentInbox.archive")
  }

  @Test func olderHostsDegradeGracefullyWhenAgentInboxUnsupported() async throws {
    let channel = FailingChannel(errorCode: "unknown_method")
    let client = HostClient(channel: channel)

    let items = try await client.agentInboxList(status: .all)
    #expect(items.isEmpty)

    let markedCount = try await client.agentInboxMarkAllRead()
    #expect(markedCount == 0)
    #expect(channel.methods == ["agentInbox.list", "agentInbox.markAllRead"])
  }

  @Test func decodesAgentInboxChangedHostEvents() throws {
    let itemEvent = try HostEvent(json: [
      "type": "agentInbox.changed",
      "item": sampleInboxItemJSON(id: "m-live"),
    ])
    guard case .agentInboxChanged(let payload1) = itemEvent else {
      Issue.record("Expected .agentInboxChanged")
      return
    }
    #expect(payload1.item?.id == "m-live")
    #expect(payload1.removedId == nil)

    let removedEvent = try HostEvent(json: [
      "type": "agentInbox.changed",
      "removedId": "m-old",
    ])
    guard case .agentInboxChanged(let payload2) = removedEvent else {
      Issue.record("Expected .agentInboxChanged")
      return
    }
    #expect(payload2.removedId == "m-old")

    let allReadEvent = try HostEvent(json: [
      "type": "agentInbox.changed",
      "allRead": true,
    ])
    guard case .agentInboxChanged(let payload3) = allReadEvent else {
      Issue.record("Expected .agentInboxChanged")
      return
    }
    #expect(payload3.allRead == true)
  }

  @Test func approvalSubmissionPreservesDeclineSemanticsEvenWhenNoteEntered() {
    let declineEmpty = AgentInboxApprovalSubmission.resolve(action: .decline, note: "")
    #expect(declineEmpty == AgentInboxApprovalSubmission(answer: .decline, label: .declined))
    #expect(declineEmpty.answer.json == .string("decline"))

    let declineWhitespace = AgentInboxApprovalSubmission.resolve(action: .decline, note: "  \n\t ")
    #expect(declineWhitespace == AgentInboxApprovalSubmission(answer: .decline, label: .declined))

    let declineWithNote = AgentInboxApprovalSubmission.resolve(action: .decline, note: "  Hold off on merging  ")
    #expect(declineWithNote == AgentInboxApprovalSubmission(answer: .decline, label: .declined))
    #expect(declineWithNote.answer.json == .string("decline"))

    let approveEmpty = AgentInboxApprovalSubmission.resolve(action: .primary, note: "")
    #expect(approveEmpty == AgentInboxApprovalSubmission(answer: .approve, label: .approved))
    #expect(approveEmpty.answer.json == .string("approve"))

    let approveWhitespace = AgentInboxApprovalSubmission.resolve(action: .primary, note: " \n ")
    #expect(approveWhitespace == AgentInboxApprovalSubmission(answer: .approve, label: .approved))

    let sendWithNote = AgentInboxApprovalSubmission.resolve(action: .primary, note: "  Hold off on merging  ")
    #expect(
      sendWithNote == AgentInboxApprovalSubmission(answer: .reply(option: nil, text: "Hold off on merging"), label: nil)
    )
    #expect(sendWithNote.answer.json == ["text": "Hold off on merging"])
    #expect(declineWithNote != sendWithNote)
  }

  @Test func approvalRPCSubmitsExactWirePayloadForDeclineWithNoteVsApproveAndSend() async throws {
    let declinedDone = sampleInboxItemJSON(
      id: "apr-1",
      kind: "report",
      renderKind: "approval",
      status: "done",
      unread: false,
      done: ["answer": "decline", "at": 300_000, "label": "Declined", "outcome": "Declined"]
    )
    let recorder = CallRecorder([
      "agentInbox.answer": ["item": declinedDone]
    ])
    let client = HostClient(channel: recorder)

    let declineWithNote = AgentInboxApprovalSubmission.resolve(action: .decline, note: "Do not ship yet")
    let declinedItem = try await client.agentInboxAnswer(
      id: "apr-1",
      answer: declineWithNote.answer,
      label: declineWithNote.label?.rawValue
    )
    #expect(declinedItem.done?.answer == .decline)
    #expect(declinedItem.done?.label == "Declined")
    #expect(recorder.requests[0].method == "agentInbox.answer")
    #expect(recorder.requests[0].params["id"]?.stringValue == "apr-1")
    #expect(recorder.requests[0].params["answer"] == .string("decline"))
    #expect(recorder.requests[0].params["label"]?.stringValue == "Declined")

    let approveEmpty = AgentInboxApprovalSubmission.resolve(action: .primary, note: "")
    _ = try await client.agentInboxAnswer(
      id: "apr-1",
      answer: approveEmpty.answer,
      label: approveEmpty.label?.rawValue
    )
    #expect(recorder.requests[1].params["answer"] == .string("approve"))
    #expect(recorder.requests[1].params["label"]?.stringValue == "Approved")

    let sendNote = AgentInboxApprovalSubmission.resolve(action: .primary, note: "  Wait for QA  ")
    _ = try await client.agentInboxAnswer(
      id: "apr-1",
      answer: sendNote.answer,
      label: sendNote.label?.rawValue
    )
    #expect(recorder.requests[2].params["answer"] == ["text": "Wait for QA"])
    #expect(recorder.requests[2].params["label"] == nil)
  }
}

@Suite struct InboxBadgeGroupingAndSortingTests {
  @Test func overviewBadgeCountsOnlyBlockingItemsWithNoReadyFallback() {
    #expect(OverviewBadgeState.resolve(waitingCount: 3) == .waiting(3))
    #expect(OverviewBadgeState.resolve(waitingCount: 0) == .hidden)
    // Legacy overload with readyCount > 0 still stays hidden when waitingCount == 0.
    #expect(OverviewBadgeState.resolve(waitingCount: 0, readyCount: 5) == .hidden)
    #expect(OverviewBadgeState.resolve(waitingCount: 2, readyCount: 5) == .waiting(2))
    #expect(OverviewBadgeState.formattedCount(99) == "99")
    #expect(OverviewBadgeState.formattedCount(100) == "99+")
    #expect(OverviewBadgeState.hidden.displayText == nil)
    #expect(OverviewBadgeState.hidden.count == 0)
  }

  @Test func inboxRequestRowsIncludeVisualDecisionsAsNonBatchable() throws {
    let decisionEntry = ThreadEntry(json: [
      "kind": "decision",
      "id": "dec-1",
      "at": 120_000,
      "title": "Pick header layout",
      "status": "waiting",
      "options": [["id": "a", "label": "A", "summary": "Compact"]],
    ])
    let safePerm = ThreadEntry(json: [
      "kind": "tool",
      "id": "perm-safe",
      "title": "Run tests",
      "toolKind": "execute",
      "status": "pending",
      "content": [],
      "locations": [],
      "permissionResult": nil,
      "rawInput": "swift test",
      "permission": [
        "requestId": "req-1",
        "risk": "safe",
        "options": [["id": "once", "name": "Allow once", "kind": "allow_once"]],
      ],
    ])
    let destructivePerm = ThreadEntry(json: [
      "kind": "tool",
      "id": "perm-dest",
      "title": "Remove worktree",
      "toolKind": "execute",
      "status": "pending",
      "content": [],
      "locations": [],
      "permissionResult": nil,
      "rawInput": "git worktree remove --force ../old",
      "permission": [
        "requestId": "req-2",
        "risk": "destructive",
        "options": [["id": "once", "name": "Allow once", "kind": "allow_once"]],
      ],
    ])

    let rows = InboxRequestRow.rows(
      entries: [decisionEntry, safePerm, destructivePerm],
      askedAt: ["perm-safe": 110_000, "perm-dest": 130_000],
      suggestions: nil,
      fallbackAskedAt: 100_000
    )
    #expect(rows.count == 3)
    #expect(rows[0].entryId == "dec-1")
    #expect(rows[0].kind == .decision)
    #expect(rows[0].isBatchEligible == false)
    #expect(rows[0].decisionTitle == "Pick header layout")
    #expect(rows[1].isBatchEligible == true)
    #expect(rows[2].kind == .permission(.destructive))
    #expect(rows[2].kind.tone == .danger)
    #expect(rows[2].isBatchEligible == false)
  }

  @Test func multiHostReducerAppliesListsEventsMarkAllReadAndDeferredOrdering() throws {
    var state = AgentInboxReducerState()
    let m1: AgentInboxItem = try sampleInboxItemJSON(id: "m1", unread: true, createdAt: 100, updatedAt: 100).decode()
    let m2: AgentInboxItem = try sampleInboxItemJSON(
      id: "m2", unread: true, createdAt: 300, updatedAt: 300, laterAt: 900
    ).decode()
    let m3: AgentInboxItem = try sampleInboxItemJSON(id: "m3", unread: false, createdAt: 200, updatedAt: 200).decode()
    let m4: AgentInboxItem = try sampleInboxItemJSON(
      id: "m4", status: "done", unread: false, createdAt: 50, updatedAt: 400,
      done: ["answer": "archive", "at": 400]
    ).decode()

    state.applyList(hostId: "h1", items: [m1, m2, m4])
    state.applyList(hostId: "h2", items: [m3])

    #expect(state.unreadOpenCount == 2)

    // At nowMs=500: m2 is deferred (laterAt=900 > 500), so non-deferred m3 (200), m1 (100) come before m2.
    let openAt500 = state.openItems(nowMs: 500)
    #expect(openAt500.map(\.item.id) == ["m3", "m1", "m2"])

    // Once snooze expires (nowMs=1000), m2 sorts back to top by createdAt (300).
    let openAt1000 = state.openItems(nowMs: 1_000)
    #expect(openAt1000.map(\.item.id) == ["m2", "m3", "m1"])

    // Live allRead event clears unread only on h1.
    state.applyEvent(hostId: "h1", event: AgentInboxChangedEvent(allRead: true))
    #expect(state.unreadOpenCount == 0)

    // Live removedId event deletes item.
    state.applyEvent(hostId: "h2", event: AgentInboxChangedEvent(removedId: "m3"))
    #expect(state.openItems(nowMs: 500).map(\.item.id) == ["m1", "m2"])

    // removeHost clears all h1 items.
    state.removeHost("h1")
    #expect(state.items.isEmpty)
  }

  @Test func ordersBlockingItemsWithDeferredAtEndAndSortsRunningNow() {
    struct Stub { let id: String; let askedAt: Double }
    let items = [
      Stub(id: "old", askedAt: 100),
      Stub(id: "newest", askedAt: 300),
      Stub(id: "mid", askedAt: 200),
    ]
    let ordered = InboxOrdering.orderBlocking(
      items,
      id: \.id,
      askedAt: \.askedAt,
      deferredAt: ["newest": 500, "old": 400]
    )
    // Non-deferred first ("mid"), then deferred by earliest deferral ("old" at 400, "newest" at 500).
    #expect(ordered.map(\.id) == ["mid", "old", "newest"])

    struct RunStub { let id: String; let group: InboxOrdering.RunningNowGroup; let updatedAt: Double }
    let runs = [
      RunStub(id: "r1", group: .running, updatedAt: 500),
      RunStub(id: "w1", group: .needsYou, updatedAt: 100),
      RunStub(id: "r2", group: .running, updatedAt: 800),
      RunStub(id: "w2", group: .needsYou, updatedAt: 300),
    ]
    let sortedRuns = InboxOrdering.sortRunningNow(runs, group: \.group, updatedAt: \.updatedAt, id: \.id)
    #expect(sortedRuns.map(\.id) == ["w2", "w1", "r2", "r1"])
  }

  @Test func bucketsDoneItemsByCalendarDay() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))

    let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 15, minute: 0)))
    let todayMorning = try #require(
      calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 8, minute: 42)))
    let todayEarlier = try #require(
      calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 7, minute: 55)))
    let yesterdayEvening = try #require(
      calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 18, minute: 20)))
    let threeDaysAgo = try #require(
      calendar.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 11, minute: 0)))

    struct DoneStub { let id: String; let at: Double }
    let list = [
      DoneStub(id: "older", at: threeDaysAgo.timeIntervalSince1970 * 1000),
      DoneStub(id: "t2", at: todayEarlier.timeIntervalSince1970 * 1000),
      DoneStub(id: "y1", at: yesterdayEvening.timeIntervalSince1970 * 1000),
      DoneStub(id: "t1", at: todayMorning.timeIntervalSince1970 * 1000),
    ]

    let sections = InboxOrdering.groupDoneByDay(list, doneAt: \.at, id: \.id, now: now, calendar: calendar)
    #expect(sections.count == 3)
    #expect(sections[0].bucket == .today)
    #expect(sections[0].items.map(\.id) == ["t1", "t2"])
    #expect(sections[1].bucket == .yesterday)
    #expect(sections[1].items.map(\.id) == ["y1"])
    #expect(sections[2].bucket == .day(calendar.startOfDay(for: threeDaysAgo)))
    #expect(sections[2].items.map(\.id) == ["older"])
  }
}
