import Foundation
import Observation

/// A note on a quoted passage of a reply, held in the composer until the next message is sent.
public struct PassageComment: Identifiable, Hashable, Sendable {
  public let id: UUID
  public var passage: String
  public var note: String

  public init(id: UUID = UUID(), passage: String, note: String) {
    self.id = id
    self.passage = passage
    self.note = note
  }
}

extension PassageComment {
  /// Formats a single quoted passage and its note as sent in a user message.
  public static func formatReply(_ passage: String, _ answer: String) -> String {
    var quoted = passage.replacingOccurrences(of: "\r\n?", with: "\n", options: .regularExpression)
      .replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    if quoted.count > 2000 {
      quoted = String(quoted.prefix(2000)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }
    let lines = quoted.split(separator: "\n", omittingEmptySubsequences: false).map { $0.isEmpty ? ">" : "> \($0)" }
    return lines.joined(separator: "\n") + "\n\n" + answer
  }

  /// Formats passage comments ahead of the composer's message text, matching desktop and host format.
  public static func formatMessage(_ comments: [PassageComment], text: String) -> String {
    let parts = comments.map { formatReply($0.passage, $0.note) } + (text.isEmpty ? [] : [text])
    return parts.joined(separator: "\n\n")
  }

  /// Builds the `QueuedComments` marker carried on `sessions.queue` for a commented message.
  public static func queuedMarker(_ comments: [PassageComment], text: String) -> QueuedComments? {
    guard let first = comments.first else { return nil }
    return QueuedComments(
      count: comments.count,
      text: String((text.isEmpty ? first.note : text).prefix(QueuedComments.maxText))
    )
  }

  /// Parses structured passage comments and optional trailing draft text from a serialized
  /// commented message using its `QueuedComments` metadata. Returns `nil` when the text does not
  /// contain `marker.count` well-formed quoted passage comment blocks.
  public static func parseCommentedMessage(
    _ text: String,
    marker: QueuedComments
  ) -> (comments: [PassageComment], text: String)? {
    guard marker.count > 0, !text.isEmpty else { return nil }
    let normalized = text.replacingOccurrences(of: "\r\n?", with: "\n", options: .regularExpression)
    let blocks = normalized.components(separatedBy: "\n\n")
    guard blocks.count >= marker.count * 2, isQuoteBlock(blocks[0]) else { return nil }

    let quoteIndices = selectQuoteIndices(in: blocks, count: marker.count, markerText: marker.text)
    guard quoteIndices.count == marker.count else { return nil }

    return buildParsedComments(from: blocks, quoteIndices: quoteIndices, markerText: marker.text)
  }

  private static func isQuoteBlock(_ block: String) -> Bool {
    guard !block.isEmpty else { return false }
    return block.split(separator: "\n", omittingEmptySubsequences: false).allSatisfy { line in
      line == ">" || line.hasPrefix("> ")
    }
  }

  private static func unquotePassage(_ block: String) -> String {
    block.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
      if line.hasPrefix("> ") {
        return String(line.dropFirst(2))
      }
      if line == ">" {
        return ""
      }
      return String(line)
    }.joined(separator: "\n")
  }

  private static func selectQuoteIndices(in blocks: [String], count: Int, markerText: String) -> [Int] {
    guard count > 0, !blocks.isEmpty, isQuoteBlock(blocks[0]) else { return [] }
    if count == 1 { return [0] }

    let preferred = collectQuoteIndices(in: blocks, startingAt: 0, count: count, requireNonQuoteFollower: true)
    if preferred.count == count {
      // If `preferred` matches `markerText` via either the trailing draft or the first comment's note,
      // accept it directly; otherwise check whether the first comment's note itself contains an embedded
      // blockquote before the second passage.
      if matchesSelection(blocks: blocks, quoteIndices: preferred, markerText: markerText) {
        return preferred
      }
      if let aligned = selectQuoteIndicesAligningFirstNote(in: blocks, count: count, markerText: markerText) {
        return aligned
      }
      return preferred
    }
    return collectQuoteIndices(in: blocks, startingAt: 0, count: count, requireNonQuoteFollower: false)
  }

  private static func collectQuoteIndices(
    in blocks: [String],
    startingAt firstIndex: Int,
    count: Int,
    requireNonQuoteFollower: Bool
  ) -> [Int] {
    var indices = [firstIndex]
    indices.reserveCapacity(count)
    var index = firstIndex + 2
    while index < blocks.count - 1, indices.count < count {
      if isQuoteBlock(blocks[index]),
        !requireNonQuoteFollower || !isQuoteBlock(blocks[index + 1])
      {
        indices.append(index)
        index += 2
      } else {
        index += 1
      }
    }
    return indices
  }

  private static func selectQuoteIndicesAligningFirstNote(
    in blocks: [String],
    count: Int,
    markerText: String
  ) -> [Int]? {
    guard count >= 2, !markerText.isEmpty else { return nil }
    var index = 2
    while index < blocks.count - 1 {
      if isQuoteBlock(blocks[index]), !isQuoteBlock(blocks[index + 1]) {
        let firstNote = blocks[1..<index].joined(separator: "\n\n")
        if matchesMarker(firstNote, markerText: markerText) {
          let rest = collectQuoteIndices(
            in: blocks,
            startingAt: index,
            count: count - 1,
            requireNonQuoteFollower: true
          )
          if rest.count == count - 1 {
            return [0] + rest
          }
          let relaxed = collectQuoteIndices(
            in: blocks,
            startingAt: index,
            count: count - 1,
            requireNonQuoteFollower: false
          )
          if relaxed.count == count - 1 {
            return [0] + relaxed
          }
        }
      }
      index += 1
    }
    return nil
  }

  private static func matchesSelection(blocks: [String], quoteIndices: [Int], markerText: String) -> Bool {
    guard !markerText.isEmpty, quoteIndices.count >= 2 else { return true }
    let firstNote = blocks[1..<quoteIndices[1]].joined(separator: "\n\n")
    if matchesMarker(firstNote, markerText: markerText) {
      return true
    }
    let lastQuoteIndex = quoteIndices[quoteIndices.count - 1]
    guard lastQuoteIndex + 1 < blocks.count else { return false }
    let tailBlocks = Array(blocks[(lastQuoteIndex + 1)...])
    guard tailBlocks.count > 1 else { return false }
    for split in 1..<tailBlocks.count {
      let candidateDraft = tailBlocks[split...].joined(separator: "\n\n")
      if matchesMarker(candidateDraft, markerText: markerText) {
        return true
      }
    }
    return false
  }

  private static func buildParsedComments(
    from blocks: [String],
    quoteIndices: [Int],
    markerText: String
  ) -> (comments: [PassageComment], text: String)? {
    let count = quoteIndices.count
    var parsed: [PassageComment] = []
    parsed.reserveCapacity(count)

    for i in 0..<(count - 1) {
      let quoteIndex = quoteIndices[i]
      let nextQuoteIndex = quoteIndices[i + 1]
      guard nextQuoteIndex >= quoteIndex + 2 else { return nil }
      let passage = unquotePassage(blocks[quoteIndex])
      let note = blocks[(quoteIndex + 1)..<nextQuoteIndex].joined(separator: "\n\n")
      guard !passage.isEmpty, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
      parsed.append(PassageComment(passage: passage, note: note))
    }

    let lastQuoteIndex = quoteIndices[count - 1]
    guard lastQuoteIndex + 1 < blocks.count else { return nil }
    let lastPassage = unquotePassage(blocks[lastQuoteIndex])
    guard !lastPassage.isEmpty else { return nil }

    let tailBlocks = Array(blocks[(lastQuoteIndex + 1)...])
    let (lastNote, draftText) = splitTail(
      tailBlocks,
      firstCommentNote: parsed.first?.note,
      markerText: markerText
    )
    guard !lastNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    parsed.append(PassageComment(passage: lastPassage, note: lastNote))
    return (parsed, draftText)
  }

  private static func matchesMarker(_ candidate: String, markerText: String) -> Bool {
    guard !markerText.isEmpty else { return false }
    if markerText.count >= QueuedComments.maxText {
      if candidate.hasPrefix(markerText) { return true }
      return candidate.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(markerText)
    }
    if candidate == markerText { return true }
    let trimmedCandidate = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedMarker = markerText.trimmingCharacters(in: .whitespacesAndNewlines)
    return !trimmedMarker.isEmpty && trimmedCandidate == trimmedMarker
  }

  private static func splitTail(
    _ tailBlocks: [String],
    firstCommentNote: String?,
    markerText: String
  ) -> (lastNote: String, draftText: String) {
    guard tailBlocks.count > 1 else {
      return (tailBlocks.first ?? "", "")
    }

    for split in 1..<tailBlocks.count {
      let candidateDraft = tailBlocks[split...].joined(separator: "\n\n")
      if matchesMarker(candidateDraft, markerText: markerText) {
        let note = tailBlocks[0..<split].joined(separator: "\n\n")
        if !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
          return (note, candidateDraft)
        }
      }
    }

    let fullTail = tailBlocks.joined(separator: "\n\n")
    let effectiveFirstNote = firstCommentNote ?? fullTail
    if matchesMarker(effectiveFirstNote, markerText: markerText) {
      return (fullTail, "")
    }

    return (tailBlocks[0], tailBlocks.dropFirst().joined(separator: "\n\n"))
  }
}

extension ContentRef {
  /// The composer mention token for a terminal, browser page, device, or plugin reference, or
  /// `nil` for non-surface references or refs without a valid token identifier.
  public var surfaceMentionToken: String? {
    switch self {
    case .terminal(let id, _):
      let short = SessionBrowserTab.shortId(for: id)
      return short.isEmpty ? nil : "@terminal:\(short)"
    case .page(let tabId, _):
      let short = SessionBrowserTab.shortId(for: tabId)
      return short.isEmpty ? nil : "@page:\(short)"
    case .device(let id, _):
      let short = SessionBrowserTab.shortId(for: id)
      return short.isEmpty ? nil : "@device:\(short)"
    case .plugin(let mention):
      let word = mention.word.trimmingCharacters(in: .whitespacesAndNewlines)
      return word.isEmpty ? nil : "@\(word)"
    default:
      return nil
    }
  }
}

/// Composer fields extracted from a queued prompt so editing it restores text, structured passage
/// comments, attachments, and surface mentions cleanly.
public struct QueuedPromptEditPayload: Hashable, Sendable {
  public var text: String
  public var comments: [PassageComment]
  public var attachments: [Attachment]
  public var surfaces: [ContentRef]

  public init(
    text: String = "",
    comments: [PassageComment] = [],
    attachments: [Attachment] = [],
    surfaces: [ContentRef] = []
  ) {
    self.text = text
    self.comments = comments
    self.attachments = attachments
    self.surfaces = surfaces
  }

  public var isEmpty: Bool {
    text.isEmpty && comments.isEmpty && attachments.isEmpty && surfaces.isEmpty
  }
}

/// Local metadata recorded when this device queues a prompt, allowing lossless restoration of exact
/// passage comments, `@file` mention chips, and pasted-text attachment previews while the item stays
/// in the host queue.
public struct LocalQueuedPromptSnapshot: Hashable, Sendable {
  public var draft: String
  public var comments: [PassageComment]
  /// `@file` mention tokens keyed by host attachment record id.
  public var attachmentMentions: [String: String]
  /// Original pasted-text contents keyed by host attachment record id.
  public var pastedTexts: [String: String]

  public init(
    draft: String = "",
    comments: [PassageComment] = [],
    attachmentMentions: [String: String] = [:],
    pastedTexts: [String: String] = [:]
  ) {
    self.draft = draft
    self.comments = comments
    self.attachmentMentions = attachmentMentions
    self.pastedTexts = pastedTexts
  }
}

/// Reason a queued prompt cannot be safely unqueued into the composer without losing content.
public enum QueuedPromptEditBlockReason: Equatable, Sendable {
  /// The prompt contains non-text references (such as inline media, links, or unsupported refs)
  /// that the composer cannot represent or re-send.
  case unsupportedRefs([ContentRef])
  /// Restoring the prompt's attachments would exceed `AttachmentLimits.count` together with the
  /// composer's current attachments.
  case attachmentLimitExceeded(limit: Int, needed: Int, available: Int)
}

/// Result of validating and extracting a queued prompt before calling `sessions.unqueue`.
public enum QueuedPromptEditResolution: Equatable, Sendable {
  case ready(QueuedPromptEditPayload)
  case blocked(QueuedPromptEditBlockReason)
}

/// Extraction, validation, and merge helpers for editing a `QueuedPrompt` back into the composer.
public enum QueuedPromptEdit {
  /// Validates whether `item` can be edited back into the composer without losing non-text payloads
  /// or exceeding `attachmentLimit`, extracting its text, structured comments, attachments, and
  /// surface mentions.
  public static func resolve(
    _ item: QueuedPrompt,
    localSnapshot: LocalQueuedPromptSnapshot? = nil,
    existingAttachmentCount: Int = 0,
    existingAttachmentIds: Set<String> = [],
    attachmentLimit: Int = AttachmentLimits.count
  ) -> QueuedPromptEditResolution {
    let display = item.content.displayContent

    var textParts: [String] = []
    var attachments: [Attachment] = []
    var seenAttachmentIds: Set<String> = []
    var surfaces: [ContentRef] = []
    var seenSurfaceTokens: Set<String> = []
    var unsupportedRefs: [ContentRef] = []

    for part in display {
      switch part {
      case .text(let value), .command(let value, _):
        textParts.append(value)
      case .ref(let ref):
        switch ref {
        case .attachment(let attachment):
          if seenAttachmentIds.insert(attachment.id).inserted {
            attachments.append(attachment)
          }
        case .terminal, .page, .device, .plugin:
          if let token = ref.surfaceMentionToken {
            if seenSurfaceTokens.insert(token).inserted {
              surfaces.append(ref)
            }
          } else {
            unsupportedRefs.append(ref)
          }
        case .image, .audio, .video, .link, .unsupported:
          unsupportedRefs.append(ref)
        }
      }
    }

    if !unsupportedRefs.isEmpty {
      return .blocked(.unsupportedRefs(unsupportedRefs))
    }

    let newAttachmentCount = attachments.count { !existingAttachmentIds.contains($0.id) }
    let availableSlots = max(0, attachmentLimit - existingAttachmentCount)
    if newAttachmentCount > availableSlots {
      return .blocked(
        .attachmentLimitExceeded(
          limit: attachmentLimit,
          needed: newAttachmentCount,
          available: availableSlots
        ))
    }

    let rawText = textParts.joined(separator: "\n\n")
    let normalizedRawText = rawText.replacingOccurrences(of: "\r\n?", with: "\n", options: .regularExpression)
    let restoredText: String
    let restoredComments: [PassageComment]

    if let marker = item.comments, marker.count > 0 {
      if let localSnapshot,
        !localSnapshot.comments.isEmpty,
        localSnapshot.comments.count == marker.count,
        PassageComment.formatMessage(localSnapshot.comments, text: localSnapshot.draft) == normalizedRawText
      {
        restoredComments = localSnapshot.comments.map { PassageComment(passage: $0.passage, note: $0.note) }
        restoredText = localSnapshot.draft
      } else if let parsed = PassageComment.parseCommentedMessage(rawText, marker: marker) {
        restoredComments = parsed.comments
        restoredText = parsed.text
      } else {
        restoredComments = []
        restoredText = rawText
      }
    } else if let localSnapshot,
      !localSnapshot.comments.isEmpty,
      PassageComment.formatMessage(localSnapshot.comments, text: localSnapshot.draft) == normalizedRawText
    {
      // Older hosts (< 0.1.15) drop `QueuedComments` metadata on the wire; when the exact formatted
      // message matches what this device queued, still restore the structured comments.
      restoredComments = localSnapshot.comments.map { PassageComment(passage: $0.passage, note: $0.note) }
      restoredText = localSnapshot.draft
    } else {
      restoredComments = []
      restoredText = rawText
    }

    let textWithSurfaces = ensureSurfaceTokens(in: restoredText, surfaces: surfaces)

    return .ready(
      QueuedPromptEditPayload(
        text: textWithSurfaces,
        comments: restoredComments,
        attachments: attachments,
        surfaces: surfaces
      ))
  }

  /// Ensures every restored surface reference's mention token appears whole-word in `text` so the
  /// composer's mention pruner does not strip surfaces whose tokens were omitted from the text.
  public static func ensureSurfaceTokens(in text: String, surfaces: [ContentRef]) -> String {
    guard !surfaces.isEmpty else { return text }
    var missing: [String] = []
    var seen: Set<String> = []
    for ref in surfaces {
      guard let token = ref.surfaceMentionToken, seen.insert(token).inserted else { continue }
      if PlainTextStylePlanner.wholeWordRanges(of: [token], in: text).isEmpty {
        missing.append(token)
      }
    }
    guard !missing.isEmpty else { return text }
    let prefix = missing.joined(separator: " ")
    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return prefix
    }
    return "\(prefix) \(text)"
  }

  /// Prepends restored queued text ahead of `existingDraft` without adding stray leading newlines
  /// when `restored` is empty.
  public static func mergeDraft(restored: String, into existingDraft: String) -> String {
    guard !restored.isEmpty else { return existingDraft }
    if existingDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return restored
    }
    return "\(restored)\n\(existingDraft)"
  }

  /// Prepends restored passage comments ahead of any comments already waiting in the composer.
  public static func mergeComments(
    restored: [PassageComment],
    into existing: [PassageComment]
  ) -> [PassageComment] {
    guard !restored.isEmpty else { return existing }
    return restored + existing
  }

  /// Returns `@file` mention tokens from `localSnapshot` that appear whole-word in `draftText`,
  /// preventing restored attachments from being pruned when their mention token is absent.
  public static func resolvedAttachmentMentions(
    for attachments: [Attachment],
    localSnapshot: LocalQueuedPromptSnapshot?,
    draftText: String
  ) -> [String: String] {
    guard let mentions = localSnapshot?.attachmentMentions, !mentions.isEmpty, !draftText.isEmpty else {
      return [:]
    }
    var valid: [String: String] = [:]
    for attachment in attachments {
      guard let token = mentions[attachment.id], !token.isEmpty else { continue }
      if !PlainTextStylePlanner.wholeWordRanges(of: [token], in: draftText).isEmpty {
        valid[attachment.id] = token
      }
    }
    return valid
  }
}

/// Outcome of a coordinated queue-edit request.
public enum QueueEditOutcome: Equatable, Sendable {
  /// The host confirmed `sessions.unqueue`; apply `payload` (and optional `localSnapshot` metadata)
  /// back into the composer.
  case restored(QueuedPromptEditPayload, localSnapshot: LocalQueuedPromptSnapshot?)
  /// Validation prevented calling `sessions.unqueue` so the queued item stays intact on the host.
  case blocked(QueuedPromptEditBlockReason)
  /// Another queue-edit RPC is already in flight.
  case busy
}

/// Coordinates editing queued prompts in a single session:
/// - Tracks local metadata captured when this device queues a prompt and prunes stale entries as
///   the host queue drains.
/// - Validates non-text refs and attachment capacity before calling `sessions.unqueue`, so
///   unrestorable items are never dropped from the host queue.
/// - Serializes concurrent Edit taps so a single item cannot be unqueued or restored twice.
@Observable
@MainActor
public final class QueueEditCoordinator {
  /// Queue item ID currently awaiting `sessions.unqueue`, or `nil` when idle.
  public private(set) var inFlightItemId: String?

  @ObservationIgnored private var localSnapshots: [String: LocalQueuedPromptSnapshot] = [:]
  @ObservationIgnored private var snapshotOrder: [String] = []
  @ObservationIgnored private var seenQueuedIds: Set<String> = []
  private static let maxTrackedSnapshots = 64

  public init() {}

  /// Whether a queued prompt edit (`sessions.unqueue`) is currently in flight.
  public var isEditing: Bool { inFlightItemId != nil }

  /// Number of locally cached queued-prompt snapshots currently tracked.
  public var trackedSnapshotCount: Int { localSnapshots.count }

  /// Records exact composer metadata for an item newly accepted into the host queue.
  public func recordQueued(itemId: String, snapshot: LocalQueuedPromptSnapshot) {
    localSnapshots[itemId] = snapshot
    snapshotOrder.removeAll { $0 == itemId }
    snapshotOrder.append(itemId)
    while localSnapshots.count > Self.maxTrackedSnapshots, let oldest = snapshotOrder.first {
      snapshotOrder.removeFirst()
      localSnapshots.removeValue(forKey: oldest)
      seenQueuedIds.remove(oldest)
    }
  }

  /// Returns the locally cached snapshot for `itemId`, if still tracked.
  public func snapshot(for itemId: String) -> LocalQueuedPromptSnapshot? {
    localSnapshots[itemId]
  }

  /// Drops any locally cached snapshot for `itemId`.
  public func forget(_ itemId: String) {
    localSnapshots.removeValue(forKey: itemId)
    snapshotOrder.removeAll { $0 == itemId }
    seenQueuedIds.remove(itemId)
  }

  /// Reconciles cached snapshots against the latest host queue, pruning items that were previously
  /// observed in the queue and have since been dispatched or removed.
  public func reconcileQueue(_ queue: [QueuedPrompt]) {
    let liveIds = Set(queue.map(\.id))
    for id in liveIds where localSnapshots[id] != nil {
      seenQueuedIds.insert(id)
    }
    let goneIds = seenQueuedIds.subtracting(liveIds)
    for id in goneIds {
      forget(id)
    }
  }

  /// Synchronously validates `item`, acquires the in-flight lock, and runs `sessions.unqueue`.
  /// Blocked outcomes invoke `onOutcome` synchronously without calling `sessions.unqueue` and return `nil`.
  @discardableResult
  public func startEdit(
    sessionId: String,
    item: QueuedPrompt,
    existingAttachmentCount: Int,
    existingAttachmentIds: Set<String>,
    attachmentLimit: Int = AttachmentLimits.count,
    using client: HostClient,
    onOutcome: @escaping @MainActor (QueueEditOutcome) -> Void,
    onError: @escaping @MainActor (any Error) -> Void
  ) -> Task<Void, Never>? {
    guard inFlightItemId == nil else {
      onOutcome(.busy)
      return nil
    }
    let cachedSnapshot = localSnapshots[item.id]
    let resolution = QueuedPromptEdit.resolve(
      item,
      localSnapshot: cachedSnapshot,
      existingAttachmentCount: existingAttachmentCount,
      existingAttachmentIds: existingAttachmentIds,
      attachmentLimit: attachmentLimit
    )
    switch resolution {
    case .blocked(let reason):
      onOutcome(.blocked(reason))
      return nil
    case .ready(let payload):
      inFlightItemId = item.id
      return Task { @MainActor [weak self] in
        defer {
          if self?.inFlightItemId == item.id { self?.inFlightItemId = nil }
        }
        do {
          try await client.unqueue(sessionId, itemId: item.id)
          guard let self else { return }
          self.forget(item.id)
          if self.inFlightItemId == item.id { self.inFlightItemId = nil }
          onOutcome(.restored(payload, localSnapshot: cachedSnapshot))
        } catch is CancellationError {
          return
        } catch {
          onError(error)
        }
      }
    }
  }

  /// Async variant of `startEdit` that validates `item`, calls `sessions.unqueue`, and returns the
  /// outcome once confirmed by the host.
  public func edit(
    sessionId: String,
    item: QueuedPrompt,
    existingAttachmentCount: Int = 0,
    existingAttachmentIds: Set<String> = [],
    attachmentLimit: Int = AttachmentLimits.count,
    using client: HostClient
  ) async throws -> QueueEditOutcome {
    guard inFlightItemId == nil else { return .busy }
    let cachedSnapshot = localSnapshots[item.id]
    let resolution = QueuedPromptEdit.resolve(
      item,
      localSnapshot: cachedSnapshot,
      existingAttachmentCount: existingAttachmentCount,
      existingAttachmentIds: existingAttachmentIds,
      attachmentLimit: attachmentLimit
    )
    switch resolution {
    case .blocked(let reason):
      return .blocked(reason)
    case .ready(let payload):
      inFlightItemId = item.id
      defer {
        if inFlightItemId == item.id { inFlightItemId = nil }
      }
      try await client.unqueue(sessionId, itemId: item.id)
      forget(item.id)
      if inFlightItemId == item.id { inFlightItemId = nil }
      return .restored(payload, localSnapshot: cachedSnapshot)
    }
  }
}
