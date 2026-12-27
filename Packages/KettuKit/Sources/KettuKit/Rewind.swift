import Foundation

// Edit from here: which sent messages an edit can start from, what an edit from one removes or
// stops, and how host-returned message/draft content maps back to the composer. Mirrors desktop
// `src/shared/rewind.ts` and `edit-from-here.tsx`.

/// Facts describing what an Edit from here operation removes, stops, and keeps, used to decide
/// whether confirmation is needed and to populate the confirmation sheet.
public struct EditFromFacts: Hashable, Sendable, Identifiable {
  public var entryId: String
  /// User turns from the chosen message onward that leave the conversation.
  public var turns: Int
  /// Distinct files changed by completed edit/delete/move tools from this turn onward.
  public var files: Int
  /// True when the agent also reverts disk file changes (for example OpenCode `rewindFiles`).
  public var filesBack: Bool
  /// True when any execute tool ran from this turn onward.
  public var commands: Bool
  /// True when a turn is currently running or awaiting permission.
  public var running: Bool
  /// Running background tasks that will be stopped.
  public var tasks: Int
  /// Context tokens up to the chosen message that an expired prompt cache resends; nil when unknown.
  public var keptTokens: Int?

  public var id: String { entryId }

  public init(
    entryId: String,
    turns: Int,
    files: Int,
    filesBack: Bool,
    commands: Bool,
    running: Bool,
    tasks: Int,
    keptTokens: Int?
  ) {
    self.entryId = entryId
    self.turns = turns
    self.files = files
    self.filesBack = filesBack
    self.commands = commands
    self.running = running
    self.tasks = tasks
    self.keptTokens = keptTokens
  }

  /// Only the latest message whose turn changed no files, ran no commands, and stops nothing
  /// rewinds without asking for confirmation.
  public var needsConfirmation: Bool {
    turns > 1 || files > 0 || commands || running || tasks > 0
  }
}

/// Composer fields extracted from host-returned `UserContent` (a rewound message or Put back draft).
public struct RewoundDraftPayload: Hashable, Sendable {
  public var text: String
  public var attachments: [Attachment]
  public var surfaces: [ContentRef]

  public init(text: String, attachments: [Attachment] = [], surfaces: [ContentRef] = []) {
    self.text = text
    self.attachments = attachments
    self.surfaces = surfaces
  }
}

/// Snapshot of local composer state taken when Put back starts, used to preserve any text,
/// comments, attachments, or surface mentions added while `sessions.putBack` is in flight.
public struct PutBackDraftSnapshot: Hashable, Sendable {
  public var text: String
  public var commentIds: Set<UUID>
  public var attachmentIds: Set<UUID>
  public var surfaceTokens: Set<String>

  public init(
    text: String,
    commentIds: Set<UUID> = [],
    attachmentIds: Set<UUID> = [],
    surfaceTokens: Set<String> = []
  ) {
    self.text = text
    self.commentIds = commentIds
    self.attachmentIds = attachmentIds
    self.surfaceTokens = surfaceTokens
  }
}

/// Result of reconciling composer attachments when `sessions.putBack` completes.
public struct PutBackAttachmentMerge<Item> {
  public var items: [Item]
  public var droppedUnsentRecordIds: [String]

  public init(items: [Item], droppedUnsentRecordIds: [String]) {
    self.items = items
    self.droppedUnsentRecordIds = droppedUnsentRecordIds
  }
}

extension PutBackAttachmentMerge: Equatable where Item: Equatable {}
extension PutBackAttachmentMerge: Sendable where Item: Sendable {}

public enum Rewind {
  /// Optimistic entry id emitted for a newly started session before the host snapshot replaces it.
  public static let startedOptimisticEntryId = "started:prompt"

  private static let fileEditKinds: Set<ToolEntry.Kind> = [.edit, .delete, .move]

  /// Returns true when `entry` is a real user prompt sent as its own turn: not steered into a
  /// running turn, not from another session, not an approval or Kettu system prompt, and not a
  /// local optimistic placeholder waiting for host confirmation.
  public static func isOwnPrompt(_ entry: ThreadEntry?) -> Bool {
    guard case .user(let user)? = entry else { return false }
    if PendingOptimisticSend.isOptimistic(id: user.id) || user.id == startedOptimisticEntryId {
      return false
    }
    return user.steered != true && user.from == nil && user.approval != true && user.kettu != true
  }

  /// Index of the latest agent switch (`takeover`) in `entries`, or `-1` when there is none.
  public static func lastSwitchAt(in entries: [ThreadEntry]) -> Int {
    for index in stride(from: entries.count - 1, through: 0, by: -1) {
      if case .takeover = entries[index] { return index }
    }
    return -1
  }

  /// Returns true when Edit from here can start at `index`, given the latest switch at `switchAt`.
  public static func canEditAt(_ entries: [ThreadEntry], index: Int, switchAt: Int? = nil) -> Bool {
    let boundary = switchAt ?? lastSwitchAt(in: entries)
    return index > boundary && entries.indices.contains(index) && isOwnPrompt(entries[index])
  }

  /// Whether a session supports Edit from here, matching desktop `useEditable`: requires a
  /// non-subagent, non-archived, non-starting session whose agent advertises native
  /// `capabilities.rewind == true` and whose thread has not been flagged `noRewind`.
  public static func canEditSession(
    _ session: SessionView?,
    agent: AgentStatus?,
    archived: Bool
  ) -> Bool {
    guard let session, !archived else { return false }
    if session.origin == .subagent { return false }
    if session.noRewind == true { return false }
    if session.status == .starting { return false }
    return agent?.capabilities?.rewind == true
  }

  /// User entry IDs after the latest agent switch that are eligible own prompts, independent of
  /// session-level capability and online state.
  public static func editableOwnPromptIds(in entries: [ThreadEntry]) -> Set<String> {
    guard !entries.isEmpty else { return [] }
    let start = max(0, lastSwitchAt(in: entries) + 1)
    var ids: Set<String> = []
    for index in start..<entries.count {
      let entry = entries[index]
      if isOwnPrompt(entry) { ids.insert(entry.id) }
    }
    return ids
  }

  /// Returns the set of user entry IDs eligible for Edit from here in `entries`.
  public static func editableEntryIds(
    in entries: [ThreadEntry],
    session: SessionView?,
    agent: AgentStatus?,
    archived: Bool
  ) -> Set<String> {
    guard canEditSession(session, agent: agent, archived: archived) else { return [] }
    return editableOwnPromptIds(in: entries)
  }

  /// ID of the latest non-steered user entry in `entries`, or nil when none exists.
  public static func lastUserEntryId(in entries: [ThreadEntry]) -> String? {
    for entry in entries.reversed() {
      if case .user(let user) = entry, user.steered != true {
        return user.id
      }
    }
    return nil
  }

  /// ID of the latest `turn_end` entry in `entries`, or nil when none exists.
  public static func lastTurnEndId(in entries: [ThreadEntry]) -> String? {
    for entry in entries.reversed() {
      if case .turnEnd(let end) = entry {
        return end.id
      }
    }
    return nil
  }

  /// Number of user turns removed when rewinding from `index` onward (steered prompts excluded).
  public static func turnsFrom(_ entries: [ThreadEntry], index: Int) -> Int {
    guard index < entries.count else { return 0 }
    var turns = 0
    for cursor in max(0, index)..<entries.count {
      if case .user(let user) = entries[cursor], user.steered != true {
        turns += 1
      }
    }
    return turns
  }

  /// Context tokens at the end of the last turn before `upToExclusive`: returns `turn_end.used`
  /// when reported, nil when the preceding `turn_end` omitted `used`, and 0 when no prior turn
  /// ended.
  public static func usedAtEnd(_ entries: [ThreadEntry], upToExclusive: Int? = nil) -> Int? {
    let end = min(max(0, upToExclusive ?? entries.count), entries.count)
    guard end > 0 else { return 0 }
    for index in stride(from: end - 1, through: 0, by: -1) {
      if case .turnEnd(let turnEnd) = entries[index] {
        return turnEnd.used
      }
    }
    return 0
  }

  /// Computes `EditFromFacts` for rewinding `entries` from `entryId`, matching desktop `editFacts`.
  /// Returns nil when `entryId` is not present in `entries`.
  public static func facts(
    in entries: [ThreadEntry],
    session: SessionView,
    agent: AgentStatus?,
    entryId: String
  ) -> EditFromFacts? {
    guard let at = entries.firstIndex(where: { $0.id == entryId }) else { return nil }
    var files: Set<String> = []
    var commands = false
    for index in at..<entries.count {
      guard case .tool(let tool) = entries[index] else { continue }
      if tool.toolKind == .execute { commands = true }
      guard fileEditKinds.contains(tool.toolKind), tool.status == .completed else { continue }
      for location in tool.locations where !location.path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        files.insert(location.path)
      }
      for item in tool.content {
        switch item {
        case .diff(let diff) where !diff.path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty:
          files.insert(diff.path)
        case .digest(let digest)
        where digest.of == .diff
          && digest.path.map({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) == true:
          if let path = digest.path { files.insert(path) }
        default:
          continue
        }
      }
    }
    let tasks = session.background?.count { $0.status == .running } ?? 0
    return EditFromFacts(
      entryId: entryId,
      turns: turnsFrom(entries, index: at),
      files: files.count,
      filesBack: agent?.capabilities?.rewindFiles == true,
      commands: commands,
      running: session.status.isRunning,
      tasks: tasks,
      keptTokens: usedAtEnd(entries, upToExclusive: at)
    )
  }

  /// Extracts text, attachment records, and surface/plugin references from host-returned
  /// `UserContent`, stripping any leading legacy Bot context preamble.
  public static func extractDraftPayload(from content: [UserContent]) -> RewoundDraftPayload {
    let display = content.displayContent
    let text = display.compactMap { part -> String? in
      switch part {
      case .text(let value), .command(let value, _): value
      case .ref: nil
      }
    }.joined(separator: "\n\n")
    var attachments: [Attachment] = []
    var surfaces: [ContentRef] = []
    for part in display {
      guard case .ref(let ref) = part else { continue }
      switch ref {
      case .attachment(let attachment):
        attachments.append(attachment)
      case .terminal, .page, .device, .plugin:
        surfaces.append(ref)
      default:
        continue
      }
    }
    return RewoundDraftPayload(text: text, attachments: attachments, surfaces: surfaces)
  }

  /// Prepends a rewound message above what the composer already held, separated by a blank line,
  /// matching desktop `editFromMessage`.
  public static func prependMessage(_ message: String, to existingDraft: String) -> String {
    guard !message.isEmpty else { return existingDraft }
    if existingDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return message
    }
    return "\(message)\n\n\(existingDraft)"
  }

  /// Resolves the composer draft when `sessions.putBack` succeeds so text typed while the RPC was
  /// in flight is preserved and merged cleanly with the host's restored pre-rewind draft instead of
  /// being overwritten.
  ///
  /// - Parameters:
  ///   - restored: Draft text extracted from the host's `sessions.putBack` response.
  ///   - draftAtStart: Composer draft text at the moment the user tapped Put back.
  ///   - currentDraft: Composer draft text when the `sessions.putBack` response arrives.
  public static func reconcilePutBackDraft(
    restored: String,
    draftAtStart: String,
    currentDraft: String
  ) -> String {
    if currentDraft == draftAtStart {
      return restored
    }

    let hasRestored = !restored.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

    if currentDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      if hasRestored { return restored }
      return draftAtStart.isEmpty ? currentDraft : restored
    }

    let inFlightText: String
    if draftAtStart.isEmpty {
      inFlightText = currentDraft
    } else if currentDraft.count > draftAtStart.count && currentDraft.hasPrefix(draftAtStart) {
      let appended = String(currentDraft.dropFirst(draftAtStart.count))
      let trimmedLeading = String(appended.drop { $0.isWhitespace || $0.isNewline })
      guard !trimmedLeading.isEmpty else { return restored }
      inFlightText = trimmedLeading
    } else if currentDraft.count > draftAtStart.count && currentDraft.hasSuffix(draftAtStart) {
      let prepended = String(currentDraft.dropLast(draftAtStart.count))
      let trimmedTrailing = trimTrailingWhitespaceAndNewlines(prepended)
      guard !trimmedTrailing.isEmpty else { return restored }
      inFlightText = trimmedTrailing
    } else {
      inFlightText = currentDraft
    }

    guard hasRestored else { return inFlightText }

    let trimmedInFlight = inFlightText.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedRestored = restored.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmedInFlight == trimmedRestored {
      return inFlightText
    }
    if !draftAtStart.isEmpty,
      draftAtStart.hasSuffix("\n\n\(restored)"),
      containsAtWhitespaceBoundary(inFlightText, segment: restored)
    {
      return inFlightText
    }

    return prependMessage(restored, to: inFlightText)
  }

  /// Drops only passage comments present before Put back started, preserving any comments added
  /// while `sessions.putBack` was in flight.
  public static func reconcilePutBackComments<Comment, ID: Hashable>(
    current: [Comment],
    commentIdsAtStart: Set<ID>,
    id: (Comment) -> ID
  ) -> [Comment] {
    current.filter { !commentIdsAtStart.contains(id($0)) }
  }

  /// Merges attachments restored by `sessions.putBack` ahead of any attachments added while the
  /// RPC was in flight, reusing matching existing items and reporting dropped unsent record IDs.
  public static func reconcilePutBackAttachments<Item>(
    restored: [Attachment],
    current: [Item],
    attachmentIdsAtStart: Set<UUID>,
    limit: Int = AttachmentLimits.count,
    itemId: (Item) -> UUID,
    recordOf: (Item) -> Attachment?,
    makeItem: (Attachment) -> Item
  ) -> PutBackAttachmentMerge<Item> {
    let existingByRecordId = Dictionary(
      current.compactMap { item in recordOf(item).map { ($0.id, item) } },
      uniquingKeysWith: { first, _ in first }
    )
    var seenRecordIds: Set<String> = []
    var merged: [Item] = []

    for record in restored where seenRecordIds.insert(record.id).inserted {
      merged.append(existingByRecordId[record.id] ?? makeItem(record))
    }

    for item in current where !attachmentIdsAtStart.contains(itemId(item)) {
      if let record = recordOf(item) {
        guard seenRecordIds.insert(record.id).inserted else { continue }
      }
      merged.append(item)
    }

    let kept = Array(merged.prefix(max(0, limit)))
    let keptItemIds = Set(kept.map(itemId))
    let keptRecordIds = Set(kept.compactMap { recordOf($0)?.id })

    var seenDropped: Set<String> = []
    var droppedUnsentRecordIds: [String] = []
    for item in current {
      guard !keptItemIds.contains(itemId(item)),
        let record = recordOf(item),
        !keptRecordIds.contains(record.id),
        record.sent == nil,
        seenDropped.insert(record.id).inserted
      else { continue }
      droppedUnsentRecordIds.append(record.id)
    }

    return PutBackAttachmentMerge(items: kept, droppedUnsentRecordIds: droppedUnsentRecordIds)
  }

  /// Merges surface mentions restored by `sessions.putBack` ahead of any surface mentions added
  /// while the RPC was in flight, deduplicating by mention token.
  public static func reconcilePutBackSurfaces(
    restored: [ContentRef],
    current: [(token: String, ref: ContentRef)],
    surfaceTokensAtStart: Set<String>,
    tokenForRef: (ContentRef) -> String?
  ) -> [(token: String, ref: ContentRef)] {
    var existingTokens: [ContentRef: String] = [:]
    for entry in current where existingTokens[entry.ref] == nil {
      existingTokens[entry.ref] = entry.token
    }
    var seenTokens: Set<String> = []
    var nextSurfaces: [(token: String, ref: ContentRef)] = []
    for ref in restored {
      guard let token = existingTokens[ref] ?? tokenForRef(ref),
        seenTokens.insert(token).inserted
      else { continue }
      nextSurfaces.append((token, ref))
    }
    for entry in current where !surfaceTokensAtStart.contains(entry.token) {
      guard seenTokens.insert(entry.token).inserted else { continue }
      nextSurfaces.append(entry)
    }
    return nextSurfaces
  }

  private static func trimTrailingWhitespaceAndNewlines(_ value: String) -> String {
    var end = value.endIndex
    while end > value.startIndex {
      let prev = value.index(before: end)
      let char = value[prev]
      if char.isWhitespace || char.isNewline {
        end = prev
      } else {
        break
      }
    }
    return String(value[..<end])
  }

  private static func containsAtWhitespaceBoundary(_ text: String, segment: String) -> Bool {
    guard !segment.isEmpty, text.count > segment.count else { return false }
    if text.hasPrefix(segment) {
      let nextIndex = text.index(text.startIndex, offsetBy: segment.count)
      let next = text[nextIndex]
      if next.isWhitespace || next.isNewline { return true }
    }
    if text.hasSuffix(segment) {
      let startIndex = text.index(text.endIndex, offsetBy: -segment.count)
      let prev = text[text.index(before: startIndex)]
      if prev.isWhitespace || prev.isNewline { return true }
    }
    return false
  }
}
