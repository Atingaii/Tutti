import Foundation
import Synchronization
import Testing

@testable import KettuKit

private final class PermissionDenyRecordingChannel: HostChannel {
  private let error: (any Error)?
  private let recorded = Mutex<[(String, JSONValue)]>([])

  init(error: (any Error)? = nil) {
    self.error = error
  }

  var requests: [(method: String, params: JSONValue)] {
    recorded.withLock { $0.map { ($0.0, $0.1) } }
  }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    recorded.withLock { $0.append((method, params)) }
    if let error { throw error }
    return .null
  }

  func messages() -> AsyncStream<ChannelMessage> {
    AsyncStream { $0.finish() }
  }
}

private struct DraftItemFixture: Equatable {
  let id: String
  let mention: String?
}

@Suite struct PermissionDenyPlanTests {
  private static func attachment(_ id: String, type: String = "image", sent: String? = nil) -> KettuKit.Attachment {
    KettuKit.Attachment(id: id, type: type, name: "\(id).png", sent: sent)
  }

  private static func permission(
    requestId: String = "req-1",
    options: [PendingPermission.Option]
  ) -> PendingPermission {
    PendingPermission(requestId: requestId, options: options)
  }

  @Test func noteCapableRejectWithTextAndAttachmentsPreservesTrayAttachments() async throws {
    let denyOption = PendingPermission.Option(
      id: "keep-planning",
      name: "Keep planning",
      kind: .rejectOnce,
      note: true
    )
    let permission = Self.permission(options: [
      PendingPermission.Option(id: "allow", name: "Allow", kind: .allowOnce),
      denyOption,
    ])

    let plan = try #require(
      PermissionDenyPlan.resolve(
        permission: permission,
        draftText: "  Keep planning and split step 2  ",
        comments: [],
        hasAttachments: true
      )
    )

    #expect(plan.requestId == "req-1")
    #expect(plan.option == denyOption)
    #expect(plan.delivery == .respondWithNote("Keep planning and split step 2"))
    #expect(plan.note == "Keep planning and split step 2")
    #expect(!plan.steersDraft)
    #expect(plan.attachmentDisposition == .preserveTrayAttachments)

    let items = [
      DraftItemFixture(id: "img-1", mention: nil),
      DraftItemFixture(id: "pdf-1", mention: nil),
    ]
    let split = PermissionDenyPlan.partitionAttachments(
      items,
      disposition: plan.attachmentDisposition,
      isMention: { $0.mention != nil }
    )
    #expect(split.kept == items)
    #expect(split.taken.isEmpty)

    let channel = PermissionDenyRecordingChannel()
    let client = HostClient(channel: channel)
    var steered = false
    try await plan.execute(sessionId: "s-1", using: client) {
      steered = true
    }

    #expect(!steered)
    #expect(channel.requests.count == 1)
    #expect(channel.requests[0].method == "permissions.respond")
    #expect(
      channel.requests[0].params
        == [
          "sessionId": "s-1",
          "requestId": "req-1",
          "optionId": "keep-planning",
          "note": "Keep planning and split step 2",
        ]
    )
  }

  @Test func noteCapableRejectWithCommentsAndAttachmentsSendsFormattedCommentsAndPreservesAttachments() throws {
    let permission = Self.permission(options: [
      PendingPermission.Option(id: "reject", name: "Keep planning", kind: .rejectOnce, note: true)
    ])
    let comments = [
      PassageComment(passage: "Drop the table", note: "Keep existing data"),
      PassageComment(passage: "Skip tests", note: "Add regression tests"),
    ]

    let plan = try #require(
      PermissionDenyPlan.resolve(
        permission: permission,
        draftText: "   ",
        comments: comments,
        hasAttachments: true
      )
    )

    let expectedNote = PassageComment.formatMessage(comments, text: "")
    #expect(plan.delivery == .respondWithNote(expectedNote))
    #expect(plan.note == expectedNote)
    #expect(!plan.steersDraft)
    #expect(plan.attachmentDisposition == .preserveTrayAttachments)

    let planWithDraft = try #require(
      PermissionDenyPlan.resolve(
        permission: permission,
        draftText: "See attached mockup",
        comments: comments,
        hasAttachments: true
      )
    )
    let expectedCombined = PassageComment.formatMessage(comments, text: "See attached mockup")
    #expect(planWithDraft.delivery == .respondWithNote(expectedCombined))
    #expect(planWithDraft.attachmentDisposition == .preserveTrayAttachments)
  }

  @Test func preserveTrayAttachmentsKeepsTrayItemsAndSeparatesMentionItemsForRollbackAndCleanup() {
    let items = [
      DraftItemFixture(id: "img-1", mention: nil),
      DraftItemFixture(id: "file-mention", mention: "@Plan.md"),
      DraftItemFixture(id: "pasted-1", mention: nil),
      DraftItemFixture(id: "folder-mention", mention: "@Tests"),
    ]

    let split = PermissionDenyPlan.partitionAttachments(
      items,
      disposition: .preserveTrayAttachments,
      isMention: { $0.mention != nil }
    )
    #expect(split.kept == [items[0], items[2]])
    #expect(split.taken == [items[1], items[3]])

    let cleanupIds = PermissionDenyPlan.unsentMentionRecordIdsToCleanUp(
      disposition: .preserveTrayAttachments,
      takenRecords: [
        Self.attachment("unsent-1", type: "file", sent: nil),
        Self.attachment("already-sent", type: "file", sent: "2026-12-19T00:00:00Z"),
        Self.attachment("unsent-2", type: "folder", sent: nil),
      ]
    )
    #expect(cleanupIds == ["unsent-1", "unsent-2"])

    let takeAllCleanup = PermissionDenyPlan.unsentMentionRecordIdsToCleanUp(
      disposition: .takeAll,
      takenRecords: [Self.attachment("unsent-1", type: "file", sent: nil)]
    )
    #expect(takeAllCleanup.isEmpty)
  }

  @Test func noteCapableRejectWithAttachmentOnlyDraftFallsBackToRespondAndSteer() async throws {
    let permission = Self.permission(options: [
      PendingPermission.Option(id: "keep-planning", name: "Keep planning", kind: .rejectOnce, note: true)
    ])

    let plan = try #require(
      PermissionDenyPlan.resolve(
        permission: permission,
        draftText: " \n\t ",
        comments: [],
        hasAttachments: true
      )
    )

    #expect(plan.delivery == .respondAndSteer)
    #expect(plan.note == nil)
    #expect(plan.steersDraft)
    #expect(plan.attachmentDisposition == .takeAll)

    let items = [DraftItemFixture(id: "img-1", mention: nil)]
    let split = PermissionDenyPlan.partitionAttachments(
      items,
      disposition: plan.attachmentDisposition,
      isMention: { $0.mention != nil }
    )
    #expect(split.kept.isEmpty)
    #expect(split.taken == items)

    let channel = PermissionDenyRecordingChannel()
    let client = HostClient(channel: channel)
    var steered = false
    try await plan.execute(sessionId: "s-1", using: client) {
      steered = true
    }

    #expect(steered)
    #expect(channel.requests.count == 1)
    #expect(channel.requests[0].method == "permissions.respond")
    #expect(
      channel.requests[0].params
        == [
          "sessionId": "s-1",
          "requestId": "req-1",
          "optionId": "keep-planning",
        ]
    )
  }

  @Test func nonNoteRejectAlwaysTakesAllAttachmentsAndSteersDraft() async throws {
    let permission = Self.permission(options: [
      PendingPermission.Option(id: "allow", name: "Allow", kind: .allowOnce),
      PendingPermission.Option(id: "deny", name: "Deny", kind: .rejectOnce, note: false),
    ])

    let plan = try #require(
      PermissionDenyPlan.resolve(
        permission: permission,
        draftText: "Use this file instead",
        comments: [],
        hasAttachments: true
      )
    )

    #expect(plan.delivery == .respondAndSteer)
    #expect(plan.note == nil)
    #expect(plan.steersDraft)
    #expect(plan.attachmentDisposition == .takeAll)

    let channel = PermissionDenyRecordingChannel()
    let client = HostClient(channel: channel)
    var steered = false
    try await plan.execute(sessionId: "s-1", using: client) {
      steered = true
    }

    #expect(steered)
    #expect(channel.requests.count == 1)
    #expect(
      channel.requests[0].params
        == [
          "sessionId": "s-1",
          "requestId": "req-1",
          "optionId": "deny",
        ]
    )
  }

  @Test func rejectOptionSelectionPrefersRejectOnceAndFallsBackToRejectAlways() throws {
    let rejectOnce = PendingPermission.Option(id: "once", name: "Deny", kind: .rejectOnce, note: true)
    let rejectAlways = PendingPermission.Option(id: "always", name: "Always deny", kind: .rejectAlways, note: true)

    let both = Self.permission(options: [rejectAlways, rejectOnce])
    #expect(PermissionDenyPlan.rejectOption(in: both) == rejectOnce)

    let onlyAlways = Self.permission(options: [rejectAlways])
    let alwaysPlan = try #require(
      PermissionDenyPlan.resolve(
        permission: onlyAlways,
        draftText: "Never run this command",
        comments: [],
        hasAttachments: true
      )
    )
    #expect(alwaysPlan.option == rejectAlways)
    #expect(alwaysPlan.delivery == .respondWithNote("Never run this command"))
    #expect(alwaysPlan.attachmentDisposition == .preserveTrayAttachments)

    let allowOnly = Self.permission(options: [
      PendingPermission.Option(id: "allow", name: "Allow", kind: .allowOnce)
    ])
    #expect(
      PermissionDenyPlan.resolve(
        permission: allowOnly,
        draftText: "Do something else",
        comments: [],
        hasAttachments: false
      ) == nil
    )

    #expect(
      PermissionDenyPlan.resolve(
        permission: both,
        draftText: "   \n ",
        comments: [],
        hasAttachments: false
      ) == nil
    )
  }

  @Test func executeSkipsSteerWhenRespondToPermissionFails() async throws {
    let permission = Self.permission(options: [
      PendingPermission.Option(id: "deny", name: "Deny", kind: .rejectOnce, note: nil)
    ])
    let plan = try #require(
      PermissionDenyPlan.resolve(
        permission: permission,
        draftText: "Try another approach",
        comments: [],
        hasAttachments: true
      )
    )

    let channel = PermissionDenyRecordingChannel(error: HostRequestError(code: "offline", message: "Offline"))
    let client = HostClient(channel: channel)
    var steered = false

    await #expect(throws: HostRequestError.self) {
      try await plan.execute(sessionId: "s-1", using: client) {
        steered = true
      }
    }
    #expect(!steered)
    #expect(channel.requests.count == 1)
  }
}
