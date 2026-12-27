import Foundation

/// How a composer permission denial ("Deny and send") delivers the user's draft to the host.
public enum PermissionDenyDelivery: Equatable, Sendable {
  /// Sends `permissions.respond` with a plain-text `note` only (no follow-up steer).
  /// Non-mention tray attachments cannot be carried by `permissions.respond` and stay in the
  /// composer; text-bound mention items and surfaces are taken alongside the draft so they restore
  /// cleanly on failure instead of being pruned while in flight.
  case respondWithNote(String)

  /// Sends `permissions.respond` without a note and follows up by queueing and steering the full
  /// draft (text, passage comments, and all attachments) into the turn.
  case respondAndSteer
}

/// Which composer attachments a permission denial takes out of the draft versus keeps in place.
public enum PermissionDenyAttachmentDisposition: Equatable, Sendable {
  /// Takes every attachment and surface reference (delivered via follow-up steer).
  case takeAll

  /// Preserves non-mention tray attachments (images, files, pasted text) in the composer while
  /// taking text-bound mention items and surfaces alongside the cleared draft text.
  case preserveTrayAttachments
}

/// Resolved execution plan for denying a waiting permission request from the composer.
public struct PermissionDenyPlan: Equatable, Sendable {
  /// The host permission request id.
  public var requestId: String
  /// The chosen reject option (`reject_once` preferred, falling back to `reject_always`).
  public var option: PendingPermission.Option
  /// Whether the denial carries a plain-text `note` alone or denies and steers the full draft.
  public var delivery: PermissionDenyDelivery
  /// Which draft attachments are taken versus preserved in the composer.
  public var attachmentDisposition: PermissionDenyAttachmentDisposition

  public init(
    requestId: String,
    option: PendingPermission.Option,
    delivery: PermissionDenyDelivery,
    attachmentDisposition: PermissionDenyAttachmentDisposition
  ) {
    self.requestId = requestId
    self.option = option
    self.delivery = delivery
    self.attachmentDisposition = attachmentDisposition
  }

  /// Plain-text note passed to `HostClient.respondToPermission`, or `nil` when steering instead.
  public var note: String? {
    if case .respondWithNote(let text) = delivery { text } else { nil }
  }

  /// True when the full draft should be queued and steered after responding to the permission.
  public var steersDraft: Bool {
    delivery == .respondAndSteer
  }

  /// Resolves the reject option for `permission` (`reject_once`, falling back to `reject_always`).
  public static func rejectOption(in permission: PendingPermission) -> PendingPermission.Option? {
    permission.options.first { $0.kind == .rejectOnce }
      ?? permission.options.first { $0.kind == .rejectAlways }
  }

  /// Builds the denial plan for `permission` and the current composer draft.
  ///
  /// When the reject option accepts a `note` and the draft has non-empty text or passage comments,
  /// the text is sent directly as `note` and any tray attachments remain preserved in the composer.
  /// When the reject option does not accept a `note`, or when the draft contains only attachments
  /// with no text/comments, the denial falls back to responding without a note and steering the
  /// full draft so attachments are delivered instead of dropped.
  public static func resolve(
    permission: PendingPermission,
    draftText: String,
    comments: [PassageComment],
    hasAttachments: Bool
  ) -> PermissionDenyPlan? {
    guard let option = rejectOption(in: permission) else { return nil }
    let trimmedText = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
    let message = PassageComment.formatMessage(comments, text: trimmedText)
    guard !message.isEmpty || hasAttachments else { return nil }

    if option.note == true, !message.isEmpty {
      return PermissionDenyPlan(
        requestId: permission.requestId,
        option: option,
        delivery: .respondWithNote(message),
        attachmentDisposition: .preserveTrayAttachments
      )
    }

    return PermissionDenyPlan(
      requestId: permission.requestId,
      option: option,
      delivery: .respondAndSteer,
      attachmentDisposition: .takeAll
    )
  }

  /// Partitions draft attachment items according to `disposition`, returning the items to keep in
  /// the composer and the items taken with the denial (restored on failure).
  public static func partitionAttachments<Item>(
    _ items: [Item],
    disposition: PermissionDenyAttachmentDisposition,
    isMention: (Item) -> Bool
  ) -> (kept: [Item], taken: [Item]) {
    switch disposition {
    case .takeAll:
      return (kept: [], taken: items)
    case .preserveTrayAttachments:
      var kept: [Item] = []
      var taken: [Item] = []
      for item in items {
        if isMention(item) {
          taken.append(item)
        } else {
          kept.append(item)
        }
      }
      return (kept: kept, taken: taken)
    }
  }

  /// Returns host record IDs from taken mention-bound attachments that were never sent and should
  /// be cleaned up after a note-only permission denial succeeds. Already-sent records (`sent != nil`)
  /// are excluded so rewound or edited message attachments are never removed from the host.
  public static func unsentMentionRecordIdsToCleanUp(
    disposition: PermissionDenyAttachmentDisposition,
    takenRecords: [Attachment]
  ) -> [String] {
    guard disposition == .preserveTrayAttachments else { return [] }
    return takenRecords.compactMap { record in
      record.sent == nil ? record.id : nil
    }
  }

  /// Executes the permission denial RPC and optional follow-up steer according to this plan.
  public func execute(
    sessionId: String,
    using client: HostClient,
    isolation: isolated (any Actor)? = #isolation,
    steer: () async throws -> Void
  ) async throws {
    try await client.respondToPermission(
      sessionId,
      requestId: requestId,
      optionId: option.id,
      note: note
    )
    if steersDraft {
      try await steer()
    }
  }
}
