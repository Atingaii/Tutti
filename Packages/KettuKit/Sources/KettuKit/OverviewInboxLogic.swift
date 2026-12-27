import Foundation

/// Top-bar badge state for the Home Inbox button: counts ONLY blocking requests (`Needs you`)
/// across all paired computers. Non-blocking agent messages and ready sessions never increment it,
/// and zero blocking items hides the badge completely.
public enum OverviewBadgeState: Equatable, Sendable {
  case waiting(Int)
  case hidden

  public static func resolve(waitingCount: Int) -> OverviewBadgeState {
    waitingCount > 0 ? .waiting(waitingCount) : .hidden
  }

  /// Legacy compatibility overload ignoring `readyCount` so callers always stay blocking-only.
  public static func resolve(waitingCount: Int, readyCount _: Int) -> OverviewBadgeState {
    resolve(waitingCount: waitingCount)
  }

  public static func formattedCount(_ count: Int, cap: Int = 99) -> String {
    count > cap ? "\(cap)+" : "\(count)"
  }

  public var count: Int {
    switch self {
    case .waiting(let n): n
    case .hidden: 0
    }
  }

  public var displayText: String? {
    switch self {
    case .waiting(let n): Self.formattedCount(n)
    case .hidden: nil
    }
  }
}

/// Filter chips retained for RequestSheet scoping compatibility.
public enum InboxRequestCategory: String, CaseIterable, Hashable, Sendable {
  case all, permissions, questions, plans
}

/// Semantic kind of a waiting blocking request row in Inbox (`Needs you`).
public enum InboxRequestRowKind: Equatable, Sendable {
  case permission(PermissionRisk)
  case decision
  case question
  case plan
  case other

  public var category: InboxRequestCategory {
    switch self {
    case .permission: .permissions
    case .question: .questions
    case .plan: .plans
    case .decision, .other: .all
    }
  }

  public func matches(_ filter: InboxRequestCategory) -> Bool {
    switch filter {
    case .all: true
    case .permissions:
      if case .permission = self { true } else { false }
    case .questions: self == .question
    case .plans: self == .plan
    }
  }

  public var isDestructive: Bool {
    self == .permission(.destructive)
  }

  /// Tag tone for a blocking request row.
  public var tone: AgentInboxTone {
    isDestructive ? .danger : .wait
  }
}

/// Pure formatting helpers for single-line Inbox request titles.
public enum InboxRequestFormatter {
  /// Extracts a plan's heading from its Markdown, falling back to the first meaningful line.
  public static func planTitle(markdown: String?) -> String? {
    guard let markdown else { return nil }
    var firstNonEmpty: String?
    for rawLine in markdown.split(whereSeparator: \.isNewline) {
      let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { continue }
      if trimmed.hasPrefix("#") {
        let stripped = trimmed.drop(while: { $0 == "#" || $0 == " " })
          .trimmingCharacters(in: .whitespacesAndNewlines)
        if !stripped.isEmpty { return stripInlineMarkdown(stripped) }
      }
      if firstNonEmpty == nil {
        let plain = stripListPrefix(trimmed)
        if !plain.isEmpty { firstNonEmpty = stripInlineMarkdown(plain) }
      }
    }
    return firstNonEmpty
  }

  private static func stripListPrefix(_ line: String) -> String {
    if let match = line.firstMatch(of: /^(?:\d{1,3}[.)]|[-*+])\s+(?:\[[ xX]\]\s+)?(.+)$/) {
      return String(match.1).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return line
  }

  private static func stripInlineMarkdown(_ text: String) -> String {
    text.replacingOccurrences(of: "**", with: "")
      .replacingOccurrences(of: "__", with: "")
      .replacingOccurrences(of: "`", with: "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

/// Core metadata for one waiting request row produced from a session's `sessions.requests` response.
public struct InboxRequestRow: Equatable, Sendable {
  public var entryId: String
  public var kind: InboxRequestRowKind
  public var askedAt: Double
  public var isBatchEligible: Bool
  public var isSuggestion: Bool
  public var commandTitle: String?
  public var questionText: String?
  public var planTitle: String?
  public var decisionTitle: String?

  public init(
    entryId: String, kind: InboxRequestRowKind, askedAt: Double, isBatchEligible: Bool, isSuggestion: Bool = false,
    commandTitle: String? = nil, questionText: String? = nil, planTitle: String? = nil, decisionTitle: String? = nil
  ) {
    self.entryId = entryId
    self.kind = kind
    self.askedAt = askedAt
    self.isBatchEligible = isBatchEligible
    self.isSuggestion = isSuggestion
    self.commandTitle = commandTitle
    self.questionText = questionText
    self.planTitle = planTitle
    self.decisionTitle = decisionTitle
  }

  /// Expands one session's waiting entries and workflow suggestions into one row per waiting request.
  public static func rows(
    entries: [ThreadEntry],
    askedAt: [String: Double]?,
    suggestions: [WorkflowSuggestion]?,
    hiddenEntryIds: Set<String> = [],
    fallbackAskedAt: Double
  ) -> [InboxRequestRow] {
    var out: [InboxRequestRow] = []
    for entry in entries {
      guard let mapped = map(entry: entry, askedAt: askedAt, fallbackAskedAt: fallbackAskedAt) else { continue }
      guard !hiddenEntryIds.contains(mapped.entryId) else { continue }
      out.append(mapped)
    }
    for suggestion in suggestions ?? [] {
      guard !hiddenEntryIds.contains(suggestion.id) else { continue }
      out.append(
        InboxRequestRow(
          entryId: suggestion.id, kind: .other, askedAt: suggestion.createdAt, isBatchEligible: false,
          isSuggestion: true))
    }
    return out
  }

  /// Computes chip counts across All, Permissions, Questions, and Plans.
  public static func filterCounts(for kinds: [InboxRequestRowKind]) -> [InboxRequestCategory: Int] {
    var counts: [InboxRequestCategory: Int] = [
      .all: kinds.count,
      .permissions: 0,
      .questions: 0,
      .plans: 0,
    ]
    for kind in kinds {
      switch kind {
      case .permission: counts[.permissions, default: 0] += 1
      case .question: counts[.questions, default: 0] += 1
      case .plan: counts[.plans, default: 0] += 1
      case .decision, .other: break
      }
    }
    return counts
  }

  private static func map(
    entry: ThreadEntry, askedAt: [String: Double]?, fallbackAskedAt: Double
  ) -> InboxRequestRow? {
    func mapTool(_ tool: ToolEntry, timestampKey: String) -> InboxRequestRow? {
      guard let permission = tool.permission, tool.permissionResult == nil else { return nil }
      let at = askedAt?[timestampKey] ?? fallbackAskedAt
      if permission.elicitation != nil {
        return InboxRequestRow(entryId: tool.id, kind: .other, askedAt: at, isBatchEligible: false)
      }
      if permission.questions?.isEmpty == false {
        let text = permission.questions?.first?.question ?? tool.question ?? tool.title
        return InboxRequestRow(
          entryId: tool.id, kind: .question, askedAt: at, isBatchEligible: false, questionText: text)
      }
      if let plan = permission.plan {
        return InboxRequestRow(
          entryId: tool.id, kind: .plan, askedAt: at, isBatchEligible: false,
          planTitle: InboxRequestFormatter.planTitle(markdown: plan.markdown))
      }
      let risk = tool.effectivePermissionRisk
      let command =
        tool.toolKind == .execute
        ? AskedSubject(tool).line
        : nil
      return InboxRequestRow(
        entryId: tool.id, kind: .permission(risk), askedAt: at, isBatchEligible: tool.isBatchSafePermission(),
        commandTitle: command)
    }

    switch entry {
    case .tool(let tool):
      return mapTool(tool, timestampKey: tool.id)
    case .botWorkRequest(let work) where work.waits:
      return mapTool(work.syntheticToolEntry, timestampKey: work.id)
    case .decision(let e) where e.isBlockingWaiting:
      return InboxRequestRow(
        entryId: e.id, kind: .decision, askedAt: askedAt?[e.id] ?? e.at ?? fallbackAskedAt, isBatchEligible: false,
        decisionTitle: e.title.isEmpty ? nil : e.title)
    case .fileAccess(let e) where e.isWaitingTool:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .settingsChange(let e) where e.asked && e.outcome == nil:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .surfaceAccess(let e) where e.decision == nil:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .deviceAccess(let e) where e.decision == nil:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .mcpChange(let e) where e.outcome == nil:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .extensionChange(let e) where e.outcome == nil:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .botChange(let e) where e.outcome == nil:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .botTargetAccess(let e) where e.outcome == nil:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .botSshAccess(let e) where e.outcome == nil:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .sshAccess(let e) where e.outcome == nil:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .sshExec(let e) where e.phase == .pendingExec:
      return InboxRequestRow(
        entryId: "\(e.id):exec", kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .sshExec(let e) where e.phase == .pendingRollout:
      return InboxRequestRow(
        entryId: "\(e.id):rollout", kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .routineChange(let e) where e.outcome == nil:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .projectHooks(let e) where e.decision == nil:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .memory(let e) where (e.layer == .global || e.layer == .bot) && e.status == .proposed:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .controlAsk(let e) where e.outcome == nil:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .hostRequest(let e) where e.answer == nil:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .marketPublish(let e) where e.outcome == nil:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .problemReport(let e) where e.outcome == nil:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .genui(let e) where e.status == .waiting:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    default:
      // Non-blocking project MCP cards and answered entries are excluded from Inbox waiting rows.
      return nil
    }
  }
}

// MARK: - Multi-Host Agent Inbox State, Sorting & Day-Bucketing

/// One `AgentInboxItem` tagged with the paired host it lives on.
public struct ScopedAgentInboxItem: Equatable, Hashable, Sendable, Identifiable {
  public var hostId: String
  public var item: AgentInboxItem

  public var id: String { "\(hostId)/\(item.id)" }

  public init(hostId: String, item: AgentInboxItem) {
    self.hostId = hostId
    self.item = item
  }
}

/// Pure multi-host state reducer for non-blocking `agentInbox` items, mirroring `src/shared/home-inbox.ts`.
public struct AgentInboxReducerState: Equatable, Sendable {
  /// Items keyed by `"\(hostId)/\(item.id)"`.
  public var items: [String: ScopedAgentInboxItem]
  /// Host ids that have completed at least one `agentInbox.list` sync.
  public var loadedHosts: Set<String>

  public init(items: [String: ScopedAgentInboxItem] = [:], loadedHosts: Set<String> = []) {
    self.items = items
    self.loadedHosts = loadedHosts
  }

  /// Replaces every item belonging to `hostId` with the fresh list from `agentInbox.list`.
  public mutating func applyList(hostId: String, items newItems: [AgentInboxItem]) {
    items = items.filter { $0.value.hostId != hostId }
    for item in newItems {
      let scoped = ScopedAgentInboxItem(hostId: hostId, item: item)
      items[scoped.id] = scoped
    }
    loadedHosts.insert(hostId)
  }

  /// Applies one live `agentInbox.changed` event from `hostId`.
  public mutating func applyEvent(hostId: String, event: AgentInboxChangedEvent) {
    if event.allRead == true {
      for (key, scoped) in items where scoped.hostId == hostId && scoped.item.unread {
        var copy = scoped
        copy.item.unread = false
        items[key] = copy
      }
      return
    }
    if let removedId = event.removedId, !removedId.isEmpty {
      items.removeValue(forKey: "\(hostId)/\(removedId)")
      return
    }
    if let item = event.item {
      let scoped = ScopedAgentInboxItem(hostId: hostId, item: item)
      items[scoped.id] = scoped
    }
  }

  /// Removes every item belonging to a removed/unpaired host.
  public mutating func removeHost(_ hostId: String) {
    items = items.filter { $0.value.hostId != hostId }
    loadedHosts.remove(hostId)
  }

  /// Optimistically marks all unread open items read across all hosts (or a specific host),
  /// returning the set of host ids that had unread items modified.
  @discardableResult
  public mutating func markAllRead(hostId: String? = nil) -> Set<String> {
    var affected: Set<String> = []
    for (key, scoped) in items {
      if let hostId, scoped.hostId != hostId { continue }
      guard scoped.item.status == .open, scoped.item.unread else { continue }
      var copy = scoped
      copy.item.unread = false
      items[key] = copy
      affected.insert(scoped.hostId)
    }
    return affected
  }

  /// Open non-blocking messages: non-deferred newest first (`createdAt` desc), followed by
  /// `Later`-deferred items ordered by earliest `laterAt` first so newly deferred items land at the end.
  public func openItems(nowMs: Double = Date.now.timeIntervalSince1970 * 1000) -> [ScopedAgentInboxItem] {
    items.values
      .filter { $0.item.status == .open }
      .sorted { lhs, rhs in
        let a = lhs.item
        let b = rhs.item
        let aDef = a.isDeferred(nowMs: nowMs)
        let bDef = b.isDeferred(nowMs: nowMs)
        if aDef != bDef { return !aDef }
        if aDef && bDef {
          let aLater = a.laterAt ?? 0
          let bLater = b.laterAt ?? 0
          if aLater != bLater { return aLater < bLater }
          if a.updatedAt != b.updatedAt { return a.updatedAt < b.updatedAt }
          return lhs.id < rhs.id
        }
        if a.createdAt != b.createdAt { return a.createdAt > b.createdAt }
        if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
        return lhs.id > rhs.id
      }
  }

  /// Completed non-blocking messages sorted by completion time (`doneAt`) descending.
  public func doneItems() -> [ScopedAgentInboxItem] {
    items.values
      .filter { $0.item.status == .done }
      .sorted { lhs, rhs in
        let aAt = lhs.item.doneAt
        let bAt = rhs.item.doneAt
        if aAt != bAt { return aAt > bAt }
        if lhs.item.updatedAt != rhs.item.updatedAt { return lhs.item.updatedAt > rhs.item.updatedAt }
        return lhs.id > rhs.id
      }
  }

  /// Unread count among open non-blocking messages (used for "Mark all read", never for the badge).
  public var unreadOpenCount: Int {
    items.values.count { $0.item.status == .open && $0.item.unread }
  }
}

/// Dock action invoked on an open `.approval` non-blocking Agent Inbox item.
public enum AgentInboxApprovalAction: Equatable, Hashable, Sendable {
  /// Explicit Decline button. Always preserves `.decline` semantics even when a note is present,
  /// matching desktop and Android (`agentInbox.answer` has no note-bearing decline payload).
  case decline
  /// Primary Approve / Send button: sends `.approve` when the note is empty, or `.reply(text:)` when non-empty.
  case primary
}

/// Canonical answer label for a resolved `.approval` action (localized by the UI layer).
public enum AgentInboxApprovalLabel: String, Equatable, Hashable, Sendable {
  case approved = "Approved"
  case declined = "Declined"
}

/// Resolved `agentInbox.answer` payload and optional default label for an `.approval` message action.
public struct AgentInboxApprovalSubmission: Equatable, Hashable, Sendable {
  public var answer: AgentInboxAnswer
  public var label: AgentInboxApprovalLabel?

  public init(answer: AgentInboxAnswer, label: AgentInboxApprovalLabel?) {
    self.answer = answer
    self.label = label
  }

  /// Resolves the protocol-accurate `agentInbox.answer` payload for an `.approval` message action.
  ///
  /// - `decline`: always resolves to `.decline` with `.declined` label regardless of draft note text,
  ///   preventing Decline from degrading into a generic `.reply`.
  /// - `primary`: resolves to `.approve` with `.approved` label when the trimmed note is empty,
  ///   or `.reply(option: nil, text: trimmed)` with `nil` label when a non-empty note is entered.
  public static func resolve(
    action: AgentInboxApprovalAction,
    note: String
  ) -> AgentInboxApprovalSubmission {
    switch action {
    case .decline:
      return AgentInboxApprovalSubmission(answer: .decline, label: .declined)
    case .primary:
      let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmed.isEmpty {
        return AgentInboxApprovalSubmission(answer: .approve, label: .approved)
      }
      return AgentInboxApprovalSubmission(answer: .reply(option: nil, text: trimmed), label: nil)
    }
  }
}

/// Day bucket for grouping completed items on the Done tab.
public enum InboxDoneDayBucket: Hashable, Sendable {
  case today
  case yesterday
  /// Start of calendar day (in the active calendar's timezone) for dates older than yesterday.
  case day(Date)
}

/// One day-grouped section on the Done tab.
public struct InboxDoneDaySection<Item>: Identifiable {
  public let bucket: InboxDoneDayBucket
  public let items: [Item]

  public var id: InboxDoneDayBucket { bucket }

  public init(bucket: InboxDoneDayBucket, items: [Item]) {
    self.bucket = bucket
    self.items = items
  }
}

/// Pure sorting and grouping helpers for blocking items, Done tab day bucketing, and Running now.
public enum InboxOrdering {
  /// Orders blocking items: non-deferred newest `askedAt` first, deferred (`Later`) items appended
  /// at the end sorted by earliest deferral timestamp first.
  public static func orderBlocking<Item>(
    _ items: [Item],
    id: (Item) -> String,
    askedAt: (Item) -> Double,
    deferredAt: [String: Double]
  ) -> [Item] {
    items.sorted { lhs, rhs in
      let lid = id(lhs)
      let rid = id(rhs)
      let lDef = deferredAt[lid]
      let rDef = deferredAt[rid]
      switch (lDef, rDef) {
      case (nil, _?): return true
      case (_?, nil): return false
      case (let a?, let b?):
        if a != b { return a < b }
        return lid < rid
      case (nil, nil):
        let la = askedAt(lhs)
        let ra = askedAt(rhs)
        if la != ra { return la > ra }
        return lid < rid
      }
    }
  }

  /// Sorts Done items newest completion timestamp first and groups them into calendar day buckets
  /// (`Today`, `Yesterday`, then earlier dates descending).
  public static func groupDoneByDay<Item>(
    _ items: [Item],
    doneAt: (Item) -> Double,
    id: (Item) -> String,
    now: Date = .now,
    calendar: Calendar = .current
  ) -> [InboxDoneDaySection<Item>] {
    let sorted = items.sorted { lhs, rhs in
      let la = doneAt(lhs)
      let ra = doneAt(rhs)
      if la != ra { return la > ra }
      return id(lhs) > id(rhs)
    }
    var sections: [InboxDoneDaySection<Item>] = []
    var currentBucket: InboxDoneDayBucket?
    var currentItems: [Item] = []

    for item in sorted {
      let date = Date(timeIntervalSince1970: doneAt(item) / 1000)
      let bucket: InboxDoneDayBucket
      if calendar.isDate(date, inSameDayAs: now) {
        bucket = .today
      } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
        calendar.isDate(date, inSameDayAs: yesterday)
      {
        bucket = .yesterday
      } else {
        bucket = .day(calendar.startOfDay(for: date))
      }

      if bucket == currentBucket {
        currentItems.append(item)
      } else {
        if let existing = currentBucket {
          sections.append(InboxDoneDaySection(bucket: existing, items: currentItems))
        }
        currentBucket = bucket
        currentItems = [item]
      }
    }
    if let existing = currentBucket, !currentItems.isEmpty {
      sections.append(InboxDoneDaySection(bucket: existing, items: currentItems))
    }
    return sections
  }

  /// Running Now sheet grouping priority: `needsYou` first, then `running`.
  public enum RunningNowGroup: Int, CaseIterable, Hashable, Sendable {
    case needsYou = 0
    case running = 1
  }

  /// Sorts Running Now rows: `needsYou` before `running`, then newest `updatedAt` first.
  public static func sortRunningNow<Item>(
    _ items: [Item],
    group: (Item) -> RunningNowGroup,
    updatedAt: (Item) -> Double,
    id: (Item) -> String
  ) -> [Item] {
    items.sorted { lhs, rhs in
      let lg = group(lhs).rawValue
      let rg = group(rhs).rawValue
      if lg != rg { return lg < rg }
      let lu = updatedAt(lhs)
      let ru = updatedAt(rhs)
      if lu != ru { return lu > ru }
      return id(lhs) < id(rhs)
    }
  }
}
