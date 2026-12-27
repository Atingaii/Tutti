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

@Suite struct InboxSenderGroupingTabDotAndFallbackTests {
  private func makeItem(
    id: String,
    sessionId: String = "s-1",
    taskId: String? = nil,
    routineId: String? = nil,
    botId: String? = nil,
    sender: AgentInboxSender? = nil,
    kind: AgentInboxKind = .report,
    status: AgentInboxStatus = .open,
    unread: Bool = true,
    createdAt: Double = 1_000,
    updatedAt: Double? = nil,
    done: AgentInboxDone? = nil,
    finished: AgentInboxFinished? = nil
  ) -> AgentInboxItem {
    AgentInboxItem(
      id: id,
      sessionId: sessionId,
      taskId: taskId,
      routineId: routineId,
      botId: botId,
      sender: sender,
      kind: kind,
      renderKind: .question,
      title: "Title \(id)",
      taskTitle: "Sender \(id)",
      createdAt: createdAt,
      updatedAt: updatedAt ?? createdAt,
      unread: unread,
      status: status,
      done: done,
      finished: finished
    )
  }

  @Test func passesFinishedTrueAndCallsSenderMuteRemoveRestoreRPCs() async throws {
    let sender = AgentInboxSender(kind: .routine, id: "r-nightly")
    let itemJSON: JSONValue = [
      "id": "m-fin",
      "sessionId": "s-run-1",
      "routineId": "r-nightly",
      "sender": ["kind": "routine", "id": "r-nightly"],
      "kind": "report",
      "renderKind": "question",
      "title": "All checks passed",
      "taskTitle": "Nightly sweep",
      "createdAt": 100_000,
      "updatedAt": 100_000,
      "unread": true,
      "status": "open",
      "finished": [
        "steps": 41,
        "durationMs": 2_280_000,
        "pullRequests": [
          ["url": "https://github.com/example/repo/pull/208", "repo": "example/repo", "number": 208]
        ],
      ],
    ]

    let recorder = CallRecorder([
      "agentInbox.list": ["items": [itemJSON], "muted": [["kind": "routine", "id": "r-muted"]]],
      "agentInbox.mute": ["muted": [["kind": "routine", "id": "r-muted"], ["kind": "routine", "id": "r-nightly"]]],
      "agentInbox.removeSender": ["removedIds": ["m-fin"], "undoUntil": 200_000],
      "agentInbox.restoreSender": ["items": [itemJSON]],
    ])
    let client = HostClient(channel: recorder)

    let response = try await client.agentInboxListResponse(status: .all, finished: true)
    #expect(recorder.requests[0].method == "agentInbox.list")
    #expect(recorder.requests[0].params["finished"]?.boolValue == true)
    #expect(response.items.count == 1)
    #expect(response.items[0].sender == sender)
    #expect(response.items[0].finished?.steps == 41)
    #expect(response.items[0].finished?.durationMs == 2_280_000)
    #expect(response.items[0].finished?.pullRequests?.first?.number == 208)
    #expect(response.muted == [AgentInboxSender(kind: .routine, id: "r-muted")])

    let muted = try await client.agentInboxMute(sender: sender, muted: true)
    #expect(recorder.requests[1].method == "agentInbox.mute")
    #expect(recorder.requests[1].params["sender"]?["kind"]?.stringValue == "routine")
    #expect(recorder.requests[1].params["sender"]?["id"]?.stringValue == "r-nightly")
    #expect(recorder.requests[1].params["muted"]?.boolValue == true)
    #expect(muted.count == 2)

    let removed = try await client.agentInboxRemoveSender(sender)
    #expect(recorder.requests[2].method == "agentInbox.removeSender")
    #expect(removed.removedIds == ["m-fin"])
    #expect(removed.undoUntil == 200_000)

    let restored = try await client.agentInboxRestoreSender(sender)
    #expect(recorder.requests[3].method == "agentInbox.restoreSender")
    #expect(restored.map(\.id) == ["m-fin"])
  }

  @Test func decodesMutedInAgentInboxChangedEvent() throws {
    let event = try HostEvent(json: [
      "type": "agentInbox.changed",
      "muted": [["kind": "session", "id": "s-quiet"]],
    ])
    guard case .agentInboxChanged(let payload) = event else {
      Issue.record("Expected .agentInboxChanged")
      return
    }
    #expect(payload.muted == [AgentInboxSender(kind: .session, id: "s-quiet")])
  }

  @Test func groupsBySenderAcrossComputersNewestFirstWithEarlierHistory() {
    var state = AgentInboxReducerState()
    let routineSender = AgentInboxSender(kind: .routine, id: "r-1")
    let sessionSender = AgentInboxSender(kind: .session, id: "s-2")
    let botSender = AgentInboxSender(kind: .bot, id: "b-1")
    let taskSender = AgentInboxSender(kind: .task, id: "t-1")

    state.applyList(
      hostId: "h1",
      items: [
        makeItem(id: "r-old", sessionId: "run-1", sender: routineSender, status: .done, unread: false, createdAt: 100),
        makeItem(id: "r-new", sessionId: "run-2", sender: routineSender, kind: .failed, unread: true, createdAt: 500),
        makeItem(id: "s-msg", sessionId: "s-2", sender: sessionSender, unread: false, createdAt: 300),
        makeItem(id: "b-msg", sessionId: "b-chat", sender: botSender, unread: true, createdAt: 600),
      ],
      muted: []
    )
    state.applyList(
      hostId: "h2",
      items: [
        makeItem(id: "t-msg", sessionId: "t-s1", sender: taskSender, kind: .handOff, unread: true, createdAt: 400)
      ],
      muted: []
    )

    let threads = state.senderThreads()
    #expect(threads.count == 4)
    #expect(threads.map(\.latest.id) == ["b-msg", "r-new", "t-msg", "s-msg"])
    #expect(threads[1].earlier.map(\.id) == ["r-old"])
    #expect(threads[1].isUnreadFailure == true)
    #expect(threads[2].hasWaitingHandOff == true)
    #expect(threads[2].hasUnread == false)
    #expect(threads.allSatisfy { $0.supportsSenderActions })
  }

  @Test func tabDotPrioritizesWaitingHandOffOverUnreadAndIgnoresMutedSenders() {
    var state = AgentInboxReducerState()
    let handOffSender = AgentInboxSender(kind: .routine, id: "r-todo")
    let unreadSender = AgentInboxSender(kind: .session, id: "s-new")

    #expect(state.tabDot == .none)

    state.applyList(
      hostId: "h1",
      items: [
        makeItem(id: "m-unread", sessionId: "s-new", sender: unreadSender, kind: .report, unread: true, createdAt: 200)
      ],
      muted: []
    )
    #expect(state.tabDot == .unread)

    // Adding an open hand-off upgrades the dot from blue (.unread) to orange (.waiting).
    state.applyEvent(
      hostId: "h1",
      event: AgentInboxChangedEvent(
        item: makeItem(
          id: "m-todo", sessionId: "s-run", sender: handOffSender, kind: .handOff, status: .open, unread: false,
          createdAt: 300)
      )
    )
    #expect(state.tabDot == .waiting)

    // Muting the hand-off sender drops back to blue (.unread) from the other sender.
    state.applyEvent(hostId: "h1", event: AgentInboxChangedEvent(muted: [handOffSender]))
    #expect(state.tabDot == .unread)

    // Muting both senders clears the dot completely.
    state.applyEvent(hostId: "h1", event: AgentInboxChangedEvent(muted: [handOffSender, unreadSender]))
    #expect(state.tabDot == .none)

    // Unmuting and completing the hand-off + marking unread read leaves .none.
    state.applyEvent(hostId: "h1", event: AgentInboxChangedEvent(muted: []))
    state.applyEvent(
      hostId: "h1",
      event: AgentInboxChangedEvent(
        item: makeItem(
          id: "m-todo", sessionId: "s-run", sender: handOffSender, kind: .handOff, status: .done, unread: false,
          createdAt: 300)
      )
    )
    state.applyEvent(hostId: "h1", event: AgentInboxChangedEvent(allRead: true))
    #expect(state.tabDot == .none)
  }

  @Test func olderHostFallbackGroupsByBotRoutineTaskSessionAndHidesSenderActions() {
    var state = AgentInboxReducerState()
    // Older host returns `muted == nil` and items without `sender`.
    let botItem = makeItem(
      id: "i-bot", sessionId: "s-b", taskId: "t-x", routineId: "r-x", botId: "bot-9", createdAt: 400)
    let routineItem = makeItem(id: "i-r", sessionId: "s-r", taskId: "t-y", routineId: "r-7", createdAt: 300)
    let taskItem = makeItem(id: "i-t", sessionId: "s-t", taskId: "t-5", createdAt: 200)
    let sessionItem = makeItem(id: "i-s", sessionId: "s-only", createdAt: 100)

    state.applyList(hostId: "legacy", items: [botItem, routineItem, taskItem, sessionItem], muted: nil)

    #expect(state.supportsSenderActions(on: "legacy") == false)
    let threads = state.senderThreads()
    #expect(threads.count == 4)
    #expect(threads[0].sender == AgentInboxSender(kind: .bot, id: "bot-9"))
    #expect(threads[1].sender == AgentInboxSender(kind: .routine, id: "r-7"))
    #expect(threads[2].sender == AgentInboxSender(kind: .task, id: "t-5"))
    #expect(threads[3].sender == AgentInboxSender(kind: .session, id: "s-only"))
    #expect(threads.allSatisfy { !$0.supportsSenderActions && !$0.isMuted })
  }

  @Test func routineExternalNavigationRoutesIntoLibraryTabWithBackfill() {
    let context = ExternalSessionContext(
      hostId: "h1",
      sessionId: "s-run",
      origin: .routine,
      routineId: "r-daily")
    let action = ExternalNavigationPlanner.planSession(
      currentTab: .inbox,
      currentStacks: [.inbox: []],
      hostId: "h1",
      sessionId: "s-run",
      context: context,
      hintRoutine: true)
    #expect(
      action
        == .replace(
          tab: .library,
          stack: [
            .routines(hostId: nil),
            .routine(hostId: "h1", routineId: "r-daily"),
            .routineRun(hostId: "h1", sessionId: "s-run"),
          ],
          needsBackfill: false))

    // Cold-start without routineId opens Routines + RoutineRun and later backfills Routine in between.
    let cold = ExternalNavigationPlanner.planSession(
      currentTab: .home,
      currentStacks: [.home: []],
      hostId: "h1",
      sessionId: "s-run",
      context: nil,
      hintRoutine: true)
    #expect(
      cold
        == .replace(
          tab: .library,
          stack: [.routines(hostId: nil), .routineRun(hostId: "h1", sessionId: "s-run")],
          needsBackfill: true))

    let backfilled = ExternalNavigationPlanner.backfillSession(
      tab: .library,
      currentStack: [.routines(hostId: nil), .routineRun(hostId: "h1", sessionId: "s-run")],
      context: context)
    #expect(
      backfilled == [
        .routines(hostId: nil),
        .routine(hostId: "h1", routineId: "r-daily"),
        .routineRun(hostId: "h1", sessionId: "s-run"),
      ])
  }

  @Test func archivedMessagesSessionsAndTasksAreHiddenConsistentlyAcrossThreadsAndTabDot() {
    let archivedByLabel = AgentInboxItem(
      id: "arch-label",
      sessionId: "s-arch-label",
      sender: AgentInboxSender(kind: .session, id: "s-arch-label"),
      kind: .report,
      renderKind: .question,
      title: "Archived by label",
      taskTitle: "Archived label session",
      createdAt: 100,
      updatedAt: 100,
      unread: true,
      status: .done,
      done: AgentInboxDone(answer: .archive, at: 101, label: "Archived")
    )
    let archivedByOutcome = AgentInboxItem(
      id: "arch-outcome",
      sessionId: "s-arch-outcome",
      sender: AgentInboxSender(kind: .session, id: "s-arch-outcome"),
      kind: .handOff,
      renderKind: .question,
      title: "Archived by outcome",
      taskTitle: "Archived outcome session",
      createdAt: 110,
      updatedAt: 110,
      unread: true,
      status: .done,
      done: AgentInboxDone(answer: .archive, at: 111, label: nil, outcome: ["Archived"])
    )
    // Terminal non-archive closures must stay visible in Inbox.
    let terminalLabels = ["Handled in session", "Superseded", "Resolved", "Retried", "Cancelled"]
    let terminalItems = terminalLabels.enumerated().map { idx, label in
      AgentInboxItem(
        id: "term-\(idx)",
        sessionId: "s-term-\(idx)",
        sender: AgentInboxSender(kind: .session, id: "s-term-\(idx)"),
        kind: .report,
        renderKind: .question,
        title: "Terminal \(label)",
        taskTitle: "Terminal \(idx)",
        createdAt: Double(200 + idx),
        updatedAt: Double(200 + idx),
        unread: false,
        status: .done,
        done: AgentInboxDone(answer: .archive, at: Double(200 + idx), label: label, outcome: [label])
      )
    }
    // Sender with newer archived item and older visible item should fall back to older visible item.
    let mixedOlderVisible = AgentInboxItem(
      id: "mixed-old",
      sessionId: "s-mixed",
      sender: AgentInboxSender(kind: .session, id: "s-mixed"),
      kind: .report,
      renderKind: .question,
      title: "Visible older message",
      taskTitle: "Mixed session",
      createdAt: 300,
      updatedAt: 300,
      unread: false,
      status: .open
    )
    let mixedNewerArchived = AgentInboxItem(
      id: "mixed-arch",
      sessionId: "s-mixed",
      sender: AgentInboxSender(kind: .session, id: "s-mixed"),
      kind: .report,
      renderKind: .question,
      title: "Archived newer message",
      taskTitle: "Mixed session",
      createdAt: 350,
      updatedAt: 350,
      unread: true,
      status: .done,
      done: AgentInboxDone(answer: .archive, at: 351, label: "Archived")
    )
    // Open hand-off on an archived session, and unread report on an archived task (direct and via session.task).
    let archivedSessionItem = AgentInboxItem(
      id: "sess-arch",
      sessionId: "s-gone",
      sender: AgentInboxSender(kind: .session, id: "s-gone"),
      kind: .handOff,
      renderKind: .question,
      title: "Waiting in archived session",
      taskTitle: "Gone session",
      createdAt: 400,
      updatedAt: 400,
      unread: true,
      status: .open
    )
    let archivedTaskDirectItem = AgentInboxItem(
      id: "task-arch-direct",
      sessionId: "s-task-1",
      taskId: "t-gone",
      sender: AgentInboxSender(kind: .task, id: "t-gone"),
      kind: .handOff,
      renderKind: .question,
      title: "Waiting in archived task",
      taskTitle: "Gone task",
      createdAt: 410,
      updatedAt: 410,
      unread: true,
      status: .open
    )
    let archivedTaskViaSessionItem = AgentInboxItem(
      id: "task-arch-session",
      sessionId: "s-step-of-archived-task",
      sender: AgentInboxSender(kind: .session, id: "s-step-of-archived-task"),
      kind: .report,
      renderKind: .question,
      title: "Step of archived task",
      taskTitle: "Step session",
      createdAt: 420,
      updatedAt: 420,
      unread: true,
      status: .open
    )

    var state = AgentInboxReducerState()
    state.applyList(
      hostId: "h1",
      items: [
        archivedByLabel, archivedByOutcome, mixedOlderVisible, mixedNewerArchived,
        archivedSessionItem, archivedTaskDirectItem, archivedTaskViaSessionItem,
      ] + terminalItems,
      muted: []
    )

    let isSessionArchived: (String, String) -> Bool = { $0 == "h1" && $1 == "s-gone" }
    let isTaskArchived: (String, String) -> Bool = { $0 == "h1" && $1 == "t-gone" }
    let taskIdForSession: (String, String) -> String? = {
      ($0 == "h1" && $1 == "s-step-of-archived-task") ? "t-gone" : nil
    }

    let threads = state.senderThreads(
      isSessionArchived: isSessionArchived,
      isTaskArchived: isTaskArchived,
      taskIdForSession: taskIdForSession
    )
    let visibleIds = Set(threads.map(\.latest.id))
    #expect(!visibleIds.contains("arch-label"))
    #expect(!visibleIds.contains("arch-outcome"))
    #expect(!visibleIds.contains("mixed-arch"))
    #expect(!visibleIds.contains("sess-arch"))
    #expect(!visibleIds.contains("task-arch-direct"))
    #expect(!visibleIds.contains("task-arch-session"))
    #expect(visibleIds.contains("mixed-old"))
    for idx in terminalLabels.indices {
      #expect(visibleIds.contains("term-\(idx)"))
    }

    // senderThread() uses the exact same predicate.
    #expect(
      state.senderThread(
        hostId: "h1", sender: AgentInboxSender(kind: .session, id: "s-arch-label"),
        isSessionArchived: isSessionArchived, isTaskArchived: isTaskArchived, taskIdForSession: taskIdForSession
      ) == nil)
    #expect(
      state.senderThread(
        hostId: "h1", sender: AgentInboxSender(kind: .session, id: "s-gone"),
        isSessionArchived: isSessionArchived, isTaskArchived: isTaskArchived, taskIdForSession: taskIdForSession
      ) == nil)
    #expect(
      state.senderThread(
        hostId: "h1", sender: AgentInboxSender(kind: .task, id: "t-gone"),
        isSessionArchived: isSessionArchived, isTaskArchived: isTaskArchived, taskIdForSession: taskIdForSession
      ) == nil)
    #expect(
      state.senderThread(
        hostId: "h1", sender: AgentInboxSender(kind: .session, id: "s-mixed"),
        isSessionArchived: isSessionArchived, isTaskArchived: isTaskArchived, taskIdForSession: taskIdForSession
      )?.latest.id == "mixed-old")

    // tabDot uses the exact same predicate: none of the hidden unread/hand-off items light up the dot.
    #expect(
      state.tabDot(
        isSessionArchived: isSessionArchived,
        isTaskArchived: isTaskArchived,
        taskIdForSession: taskIdForSession
      ) == .none)

    // Making a terminal closure unread still turns on the blue dot.
    var unreadTerminal = terminalItems[0]
    unreadTerminal.unread = true
    state.applyEvent(hostId: "h1", event: AgentInboxChangedEvent(item: unreadTerminal))
    #expect(
      state.tabDot(
        isSessionArchived: isSessionArchived,
        isTaskArchived: isTaskArchived,
        taskIdForSession: taskIdForSession
      ) == .unread)
  }

  @Test func detailReadTrackerHandlesForegroundBackgroundNewMessagesAndMarkAsUnread() {
    let senderA = AgentInboxSender(kind: .session, id: "s-a")
    let senderB = AgentInboxSender(kind: .session, id: "s-b")

    let olderUnread = AgentInboxItem(
      id: "m1", sessionId: "s-a", sender: senderA, kind: .report, renderKind: .question,
      title: "Earlier unread", taskTitle: "Session A", createdAt: 100, updatedAt: 100, unread: true
    )
    let newerUnread = AgentInboxItem(
      id: "m2", sessionId: "s-a", sender: senderA, kind: .report, renderKind: .question,
      title: "Newest unread", taskTitle: "Session A", createdAt: 200, updatedAt: 200, unread: true
    )

    var state = AgentInboxReducerState()
    state.applyList(hostId: "h1", items: [olderUnread, newerUnread], muted: [])

    var tracker = InboxDetailReadTracker()
    func check(_ thread: InboxSenderThread?, visible: Bool, foreground: Bool) -> Bool {
      tracker.shouldAutoMarkSenderRead(thread: thread, isPageVisible: visible, isAppForeground: foreground)
    }

    // 1. Entering via either `.sender` or `.message(h1, m2)` resolves full thread with both unread items.
    let initialThread = state.senderThread(hostId: "h1", sender: senderA)
    #expect(initialThread?.allItems.map(\.id) == ["m2", "m1"])
    // Background / invisible must not mark read.
    #expect(!check(initialThread, visible: true, foreground: false))
    #expect(!check(initialThread, visible: false, foreground: true))
    // Foreground + visible marks the whole sender read.
    #expect(check(initialThread, visible: true, foreground: true))
    // If markRead fails and rolls back while staying on page, do not infinite-loop on the same unread ids.
    #expect(!check(initialThread, visible: true, foreground: true))

    // Simulate all items of senderA now read.
    var m1Read = olderUnread
    m1Read.unread = false
    var m2Read = newerUnread
    m2Read.unread = false
    state.applyEvent(hostId: "h1", event: AgentInboxChangedEvent(item: m1Read))
    state.applyEvent(hostId: "h1", event: AgentInboxChangedEvent(item: m2Read))
    #expect(state.tabDot == .none)
    #expect(!check(state.senderThread(hostId: "h1", sender: senderA), visible: true, foreground: true))

    // 2. New message m3 arrives while app is in background -> must NOT be marked read yet.
    let m3 = AgentInboxItem(
      id: "m3", sessionId: "s-a", sender: senderA, kind: .report, renderKind: .question,
      title: "Arrived in background", taskTitle: "Session A", createdAt: 300, updatedAt: 300, unread: true
    )
    state.applyEvent(hostId: "h1", event: AgentInboxChangedEvent(item: m3))
    #expect(!check(state.senderThread(hostId: "h1", sender: senderA), visible: true, foreground: false))
    // Returning to foreground marks m3 read immediately.
    #expect(check(state.senderThread(hostId: "h1", sender: senderA), visible: true, foreground: true))

    var m3Read = m3
    m3Read.unread = false
    state.applyEvent(hostId: "h1", event: AgentInboxChangedEvent(item: m3Read))

    // 3. New message m4 arrives while app is in foreground and page is visible -> marked read immediately.
    let m4 = AgentInboxItem(
      id: "m4", sessionId: "s-a", sender: senderA, kind: .report, renderKind: .question,
      title: "Arrived in foreground", taskTitle: "Session A", createdAt: 400, updatedAt: 400, unread: true
    )
    state.applyEvent(hostId: "h1", event: AgentInboxChangedEvent(item: m4))
    #expect(check(state.senderThread(hostId: "h1", sender: senderA), visible: true, foreground: true))

    var m4Read = m4
    m4Read.unread = false
    state.applyEvent(hostId: "h1", event: AgentInboxChangedEvent(item: m4Read))

    // 4. User taps "Mark as unread" while staying on page (e.g. iPad split view / embedded).
    tracker.didMarkUnread(sender: ScopedInboxSender(hostId: "h1", sender: senderA), latestItemId: "m4")
    state.applyEvent(hostId: "h1", event: AgentInboxChangedEvent(item: m4))
    // Must stay unread on immediate redraw and across background -> foreground transitions.
    #expect(!check(state.senderThread(hostId: "h1", sender: senderA), visible: true, foreground: true))
    #expect(!check(state.senderThread(hostId: "h1", sender: senderA), visible: true, foreground: false))
    #expect(!check(state.senderThread(hostId: "h1", sender: senderA), visible: true, foreground: true))

    // When a brand-new message m5 arrives for senderA, suppression clears once foregrounded.
    let m5 = AgentInboxItem(
      id: "m5", sessionId: "s-a", sender: senderA, kind: .report, renderKind: .question,
      title: "Newer after manual unread", taskTitle: "Session A", createdAt: 500, updatedAt: 500, unread: true
    )
    state.applyEvent(hostId: "h1", event: AgentInboxChangedEvent(item: m5))
    #expect(!check(state.senderThread(hostId: "h1", sender: senderA), visible: true, foreground: false))
    #expect(check(state.senderThread(hostId: "h1", sender: senderA), visible: true, foreground: true))

    // Switching to senderB resets suppression and marks senderB read.
    let b1 = AgentInboxItem(
      id: "b1", sessionId: "s-b", sender: senderB, kind: .report, renderKind: .question,
      title: "Other sender", taskTitle: "Session B", createdAt: 600, updatedAt: 600, unread: true
    )
    state.applyEvent(hostId: "h1", event: AgentInboxChangedEvent(item: b1))
    #expect(check(state.senderThread(hostId: "h1", sender: senderB), visible: true, foreground: true))
  }
}
