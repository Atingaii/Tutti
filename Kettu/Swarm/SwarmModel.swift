import KettuKit
import Observation
import SwiftUI

/// Non-persisted Swarm UI coordination state shared across session header, thread approval rows,
/// session list member rows, and the Swarm panel.
@Observable
@MainActor
final class SwarmUiState {
  struct ApprovalOpenRequest: Equatable {
    let swarmKey: String
    let sessionId: String
    let entryId: String?
    let nonce: Int
  }

  static let shared = SwarmUiState()

  /// Shared focused member id per Swarm (`"\(hostId)\n\(swarmId)"`), nil for Everyone.
  private(set) var focusBySwarm: [String: String] = [:]
  /// One-shot request from the thread-end approval row to pop open a specific waiting approval block.
  private(set) var approvalOpenRequest: ApprovalOpenRequest?

  private var nextNonce = 0

  private init() {}

  func focus(for swarmKey: String) -> String? {
    focusBySwarm[swarmKey]
  }

  func setFocus(_ memberId: String?, for swarmKey: String) {
    if let memberId, !memberId.isEmpty {
      if focusBySwarm[swarmKey] != memberId {
        focusBySwarm[swarmKey] = memberId
      }
    } else if focusBySwarm[swarmKey] != nil {
      focusBySwarm.removeValue(forKey: swarmKey)
    }
  }

  func requestApprovalOpen(swarmKey: String, sessionId: String, entryId: String?) {
    nextNonce += 1
    approvalOpenRequest = ApprovalOpenRequest(
      swarmKey: swarmKey, sessionId: sessionId, entryId: entryId, nonce: nextNonce)
  }

  func clearApprovalOpen(nonce: Int) {
    if approvalOpenRequest?.nonce == nonce {
      approvalOpenRequest = nil
    }
  }
}

/// Live Swarm state for a session (either as Coordinator or as a Worker member following its
/// Coordinator's snapshot), shared across the session header, thread-end approval rows,
/// Workbench tile, and Swarm panel.
@Observable
@MainActor
final class SwarmSessionModel {
  private struct RequestBucket {
    let signature: String
    let entries: [ThreadEntry]
    let askedAt: [String: Double]
  }

  private struct MemberBinding {
    let memberName: String
    let sessionId: String
    let summary: SessionSummary
  }

  let host: HostModel
  let sessionId: String
  private(set) var snapshot: SwarmSnapshot?
  private(set) var memberInfo: SwarmMemberInfo?
  private(set) var coordinatorSessionId: String?
  private(set) var loaded = false
  private(set) var error: String?
  var actionToast: MarketToast?

  private var requestBuckets: [String: RequestBucket] = [:]
  private var optimisticallyAnswered: Set<String> = []
  private var requestsGeneration = 0

  @ObservationIgnored private var followers = 0
  @ObservationIgnored private var followTask: Task<Void, Never>?
  @ObservationIgnored private var inFlightRequests: [String: String] = [:]
  private static var cache: [String: SwarmSessionModel] = [:]

  static func of(_ session: SessionModel) -> SwarmSessionModel {
    of(host: session.host, sessionId: session.id)
  }

  static func of(host: HostModel, sessionId: String) -> SwarmSessionModel {
    let key = "\(host.id)\n\(sessionId)"
    if let existing = cache[key], existing.host === host {
      return existing
    }
    let model = SwarmSessionModel(host: host, sessionId: sessionId)
    cache[key] = model
    return model
  }

  static func cached(hostId: String, sessionId: String) -> SwarmSessionModel? {
    cache["\(hostId)\n\(sessionId)"]
  }

  private init(host: HostModel, sessionId: String) {
    self.host = host
    self.sessionId = sessionId
  }

  /// Root Coordinator session id resolved from metadata, snapshot, or parent chain.
  var resolvedCoordinatorId: String? {
    if let coordinatorSessionId { return coordinatorSessionId }
    if snapshot != nil || host.loadedThread(sessionId)?.swarm != nil || host.summary(sessionId)?.swarm != nil {
      return sessionId
    }
    var visited: Set<String> = [sessionId]
    var cursor = host.summary(sessionId)?.parentId ?? host.loadedThread(sessionId)?.session.parentId
    for _ in 0..<12 {
      guard let id = cursor, visited.insert(id).inserted else { break }
      if host.loadedThread(id)?.swarm != nil || host.summary(id)?.swarm != nil {
        return id
      }
      cursor = host.summary(id)?.parentId ?? host.loadedThread(id)?.session.parentId
    }
    return nil
  }

  /// Stable key for Swarm-scoped UI state (`focusBySwarm` and approval open requests).
  var swarmKey: String {
    let id = effectiveSnapshot?.swarmId ?? resolvedCoordinatorId ?? sessionId
    return "\(host.id)\n\(id)"
  }

  /// Live snapshot from `SwarmSessionModel`, falling back to the loaded Coordinator `ThreadState`.
  var effectiveSnapshot: SwarmSnapshot? {
    if let snapshot { return snapshot }
    if let coordId = resolvedCoordinatorId, let threadSwarm = host.loadedThread(coordId)?.swarm {
      return threadSwarm
    }
    return host.loadedThread(sessionId)?.swarm
  }

  var effectiveBadge: SwarmBadgeSummary? {
    if let snap = effectiveSnapshot {
      return snap.badgeSummary(waitingApprovalCount: pendingApprovals.count)
    }
    if let coordId = resolvedCoordinatorId, let summaryBadge = host.summary(coordId)?.swarm {
      return summaryBadge
    }
    return host.summary(sessionId)?.swarm
  }

  var hasSwarm: Bool {
    effectiveSnapshot != nil || memberInfo != nil || effectiveBadge != nil
  }

  /// Activity counts shared by the session header entry and the lanes card header.
  var activityCounts: SwarmActivityCounts {
    countSwarmActivity(snapshot: effectiveSnapshot, pendingApprovals: pendingApprovals, badge: effectiveBadge)
  }

  /// Turn start timestamps keyed by lowercased member name, for running block anchoring.
  var memberTurnStartedAt: [String: Double] {
    var map: [String: Double] = [:]
    for binding in memberBindings {
      if let started = binding.summary.turnStartedAt {
        map[binding.memberName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] = started
      }
    }
    return map
  }

  /// Pending approval requests across all members of this Swarm.
  var pendingApprovals: [SwarmPendingApproval] {
    let _ = requestsGeneration
    let fallbackTitle = String(localized: "Approval requested")
    var out: [SwarmPendingApproval] = []
    for binding in memberBindings where binding.summary.permissionCount > 0 || binding.summary.attention == .permission
    {
      let sid = binding.sessionId
      let bucket = requestBuckets[sid]
      let threadEntries = waitingEntries(in: host.loadedThread(sid))
      let entries = !threadEntries.isEmpty ? threadEntries : (bucket?.entries ?? [])
      let askedAt = bucket?.askedAt ?? [:]

      var added = 0
      for entry in entries {
        if optimisticallyAnswered.contains("\(sid):\(entry.id)") { continue }
        if let approval = Self.extractApproval(
          entry: entry, binding: binding, askedAtMs: askedAt[entry.id], fallbackTitle: fallbackTitle)
        {
          out.append(approval)
          added += 1
        }
      }
      if added == 0 && !optimisticallyAnswered.contains("\(sid):pending") {
        let activityText = binding.summary.activity?.title.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        out.append(
          SwarmPendingApproval(
            memberName: binding.memberName,
            sessionId: sid,
            entryId: "pending",
            requestId: nil,
            title: activityText ?? fallbackTitle,
            requestedAt: binding.summary.updatedAt,
            approveOptionId: nil,
            rejectOptionId: nil))
      }
    }
    return out
  }

  /// Dependency token for SwiftUI `.task(id:)` to refresh pending member requests whenever waiting sessions change.
  var waitingRequestsKey: String {
    let connected = host.state.isConnected ? "1" : "0"
    let waiting =
      memberBindings
      .filter { $0.summary.permissionCount > 0 || $0.summary.attention == .permission }
      .map { "\($0.sessionId):\($0.summary.permissionCount):\(Int($0.summary.updatedAt))" }
      .joined(separator: ",")
    return "\(connected)|\(requestsGeneration)|\(waiting)"
  }

  func reload() async {
    guard host.state.isConnected else { return }
    do {
      let state = try await host.client.sessionSwarmState(sessionId)
      apply(state)
      error = nil
    } catch {
      if !loaded { self.error = host.words(for: error) }
    }
    loaded = true
    await refreshPendingApprovals()
  }

  /// Fetches `sessions.requests` for waiting member sessions not yet cached at the current signature.
  func refreshPendingApprovals() async {
    guard host.state.isConnected else { return }
    let waiting = memberBindings.filter { $0.summary.permissionCount > 0 || $0.summary.attention == .permission }
    let waitingIds = Set(waiting.map(\.sessionId))
    for id in requestBuckets.keys where !waitingIds.contains(id) {
      requestBuckets.removeValue(forKey: id)
    }
    optimisticallyAnswered = optimisticallyAnswered.filter { key in
      guard let sid = key.split(separator: ":", maxSplits: 1).first.map(String.init) else { return false }
      return waitingIds.contains(sid)
    }

    for binding in waiting {
      let sid = binding.sessionId
      let signature = "swarm:\(binding.summary.permissionCount):\(Int(binding.summary.updatedAt)):\(requestsGeneration)"
      if requestBuckets[sid]?.signature == signature { continue }
      if inFlightRequests[sid] == signature { continue }
      inFlightRequests[sid] = signature
      defer {
        if inFlightRequests[sid] == signature { inFlightRequests.removeValue(forKey: sid) }
      }
      do {
        let result = try await host.client.requests(sid)
        guard inFlightRequests[sid] == signature else { continue }
        let entries = result.entries.map { ThreadEntry(json: $0) }.filter(Self.isWaitingEntry)
        requestBuckets[sid] = RequestBucket(
          signature: signature, entries: entries, askedAt: result.askedAt ?? [:])
      } catch {
        guard inFlightRequests[sid] == signature else { continue }
        requestBuckets[sid] = RequestBucket(signature: signature, entries: [], askedAt: [:])
      }
    }
  }

  /// Answers a pending Swarm member approval inline via `HostClient.respondToPermission`.
  /// Falls back to opening the member session when the request has no simple allow/reject option.
  func answerApproval(
    _ approval: SwarmPendingApproval,
    approve: Bool,
    onFallbackOpenSession: ((String) -> Void)? = nil
  ) async {
    let optionId = approve ? approval.approveOptionId : approval.rejectOptionId
    guard let requestId = approval.requestId, let optionId, !optionId.isEmpty else {
      onFallbackOpenSession?(approval.sessionId)
      return
    }
    if approve, !(await AppLock.mayAllow()) { return }
    let answerKey = "\(approval.sessionId):\(approval.entryId)"
    optimisticallyAnswered.insert(answerKey)
    do {
      try await host.client.respondToPermission(approval.sessionId, requestId: requestId, optionId: optionId)
      requestBuckets.removeValue(forKey: approval.sessionId)
      requestsGeneration += 1
      await refreshPendingApprovals()
    } catch let err as HostRequestError where err.answeredAlready || err.code == "not_found" {
      requestBuckets.removeValue(forKey: approval.sessionId)
      requestsGeneration += 1
      await refreshPendingApprovals()
    } catch {
      optimisticallyAnswered.remove(answerKey)
      if let words = host.words(for: error) {
        actionToast = MarketToast(text: words, ok: false)
      }
    }
  }

  /// Subscribes to live `session.patch` and `sessions.updated` events while any Swarm view is shown.
  func follow() async {
    followers += 1
    if followTask == nil {
      followTask = Task { [weak self] in await self?.runFollow() }
    }
    while !Task.isCancelled {
      try? await Task.sleep(for: .seconds(3600))
    }
    followers -= 1
    if followers == 0 {
      followTask?.cancel()
      followTask = nil
    }
  }

  private func apply(_ state: SessionSwarmState) {
    if let next = state.snapshot {
      snapshot = next
    }
    memberInfo = state.memberInfo
    coordinatorSessionId = state.coordinatorSessionId
  }

  private func runFollow() async {
    let updates = host.updates()
    await reload()
    for await update in updates {
      switch update {
      case .connected, .foreground:
        await reload()
      case .event(let json):
        let watchId = resolvedCoordinatorId ?? sessionId
        if let updated = SwarmSnapshot.fromEvent(json, sessionId: watchId) {
          snapshot = updated
          loaded = true
          await refreshPendingApprovals()
        } else if watchId != sessionId, let updated = SwarmSnapshot.fromEvent(json, sessionId: sessionId) {
          snapshot = updated
          loaded = true
          await refreshPendingApprovals()
        } else if let type = json["type"]?.stringValue,
          type == "sessions.updated" || type == "session.patch" || type == "sessions.list"
        {
          await refreshPendingApprovals()
        }
      default:
        break
      }
    }
  }

  // MARK: Member bindings & approval extraction

  private var memberBindings: [MemberBinding] {
    guard let coordId = resolvedCoordinatorId else { return [] }
    var out: [MemberBinding] = []
    var seenSessionIds: Set<String> = []

    func addBinding(memberName: String, sid: String) {
      guard seenSessionIds.insert(sid).inserted,
        let summary = host.summary(sid),
        summary.archivedAt == nil
      else { return }
      out.append(MemberBinding(memberName: memberName, sessionId: sid, summary: summary))
    }

    if let snap = effectiveSnapshot {
      for member in snap.members {
        if let sid = resolveMemberSessionId(member, coordinatorSessionId: coordId) {
          addBinding(memberName: member.name, sid: sid)
        }
      }
    } else {
      addBinding(memberName: "coordinator", sid: coordId)
      for summary in host.subagents(of: coordId) {
        var rawName = summary.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        while rawName.hasPrefix("@") { rawName.removeFirst() }
        addBinding(memberName: rawName.isEmpty ? summary.id : rawName, sid: summary.id)
      }
    }
    return out
  }

  private func resolveMemberSessionId(_ member: SwarmMember, coordinatorSessionId: String) -> String? {
    if member.role == .coordinator { return coordinatorSessionId }
    if let sid = member.sessionId, host.summary(sid) != nil { return sid }
    if !member.conversationId.isEmpty {
      for summary in host.summaries.values where summary.acpSessionId == member.conversationId {
        return summary.id
      }
    }
    let normalized = member.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    for summary in host.subagents(of: coordinatorSessionId) {
      let title = summary.title?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
      if title == normalized || title == "@\(normalized)" {
        return summary.id
      }
    }
    return nil
  }

  private func waitingEntries(in state: ThreadState?) -> [ThreadEntry] {
    guard let state else { return [] }
    return state.entries.filter(Self.isWaitingEntry)
  }

  private static func isWaitingEntry(_ entry: ThreadEntry) -> Bool {
    guard let req = OpenRequest(entry) else { return false }
    return !req.calm
  }

  private static func pickAllowOption(_ options: [PendingPermission.Option]) -> PendingPermission.Option? {
    options.first { $0.kind == .allowOnce } ?? options.first { $0.kind == .allowAlways }
  }

  private static func pickRejectOption(_ options: [PendingPermission.Option]) -> PendingPermission.Option? {
    options.first { $0.kind == .rejectOnce } ?? options.first { $0.kind == .rejectAlways }
  }

  private static func extractApproval(
    entry: ThreadEntry,
    binding: MemberBinding,
    askedAtMs: Double?,
    fallbackTitle: String
  ) -> SwarmPendingApproval? {
    guard isWaitingEntry(entry) else { return nil }
    let requestedAt = askedAtMs ?? binding.summary.updatedAt

    if case .tool(let tool) = entry,
      let permission = tool.permission,
      permission.plan == nil,
      permission.elicitation == nil,
      permission.questions == nil,
      tool.question == nil
    {
      let trimmedTitle = tool.title.trimmingCharacters(in: .whitespacesAndNewlines)
      let title = trimmedTitle.isEmpty ? fallbackTitle : trimmedTitle
      let rawDetail =
        permission.reason?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        ?? (tool.toolKind == .execute ? tool.rawInput?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty : nil)
      let ask = (rawDetail != nil && rawDetail != title) ? rawDetail : nil
      return SwarmPendingApproval(
        memberName: binding.memberName,
        sessionId: binding.sessionId,
        entryId: tool.id,
        requestId: permission.requestId,
        title: title,
        ask: ask,
        requestedAt: requestedAt,
        approveOptionId: pickAllowOption(permission.options)?.id,
        rejectOptionId: pickRejectOption(permission.options)?.id)
    }

    if case .botWorkRequest(let work) = entry,
      work.waits,
      let permission = work.permission,
      permission.plan == nil,
      permission.elicitation == nil,
      permission.questions == nil
    {
      let trimmedTitle = work.toolTitle.trimmingCharacters(in: .whitespacesAndNewlines)
      let title = trimmedTitle.isEmpty ? fallbackTitle : trimmedTitle
      let rawDetail =
        permission.reason?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        ?? work.reason?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        ?? work.rawInput?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
      let ask = (rawDetail != nil && rawDetail != title) ? rawDetail : nil
      return SwarmPendingApproval(
        memberName: binding.memberName,
        sessionId: binding.sessionId,
        entryId: work.id,
        requestId: permission.requestId,
        title: title,
        ask: ask,
        requestedAt: requestedAt,
        approveOptionId: pickAllowOption(permission.options)?.id,
        rejectOptionId: pickRejectOption(permission.options)?.id)
    }

    let genericTitle: String
    switch entry {
    case .tool(let tool):
      genericTitle =
        tool.question?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        ?? tool.permission?.questions?.first?.question.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        ?? tool.title.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        ?? fallbackTitle
    case .deviceAccess(let e): genericTitle = e.deviceName
    case .surfaceAccess(let e): genericTitle = e.targetName
    case .fileAccess(let e):
      genericTitle =
        e.reason.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? e.paths.first ?? fallbackTitle
    case .genui(let e): genericTitle = e.title.nilIfEmpty ?? fallbackTitle
    case .decision(let e): genericTitle = e.title.nilIfEmpty ?? fallbackTitle
    default: genericTitle = fallbackTitle
    }
    return SwarmPendingApproval(
      memberName: binding.memberName,
      sessionId: binding.sessionId,
      entryId: entry.id,
      requestId: nil,
      title: genericTitle,
      requestedAt: requestedAt,
      approveOptionId: nil,
      rejectOptionId: nil)
  }
}

private extension String {
  var nilIfEmpty: String? {
    isEmpty ? nil : self
  }
}

extension HostModel {
  /// Returns Swarm sidebar members (excluding the Coordinator) for a session list row.
  @MainActor
  func swarmSidebarMembers(for summary: SessionSummary) -> [SwarmSidebarMember] {
    let snapshot =
      loadedThread(summary.id)?.swarm ?? SwarmSessionModel.cached(hostId: id, sessionId: summary.id)?.snapshot
    let hasSwarm = summary.swarm != nil || snapshot != nil
    guard hasSwarm else { return [] }
    return deriveSwarmSidebarMembers(
      hasSwarm: hasSwarm,
      snapshot: snapshot,
      subagents: subagents(of: summary.id)
    )
  }

  /// Stable Swarm state key for a coordinator session summary.
  @MainActor
  func swarmKey(for coordinator: SessionSummary) -> String {
    let snapshot =
      loadedThread(coordinator.id)?.swarm
      ?? SwarmSessionModel.cached(hostId: id, sessionId: coordinator.id)?.snapshot
    let swarmId = snapshot?.swarmId ?? coordinator.id
    return "\(id)\n\(swarmId)"
  }

  /// Direct sub-agents of `summary` that are NOT already rendered as Swarm member rows.
  @MainActor
  func nonSwarmSubagents(of summary: SessionSummary, from subagents: [SessionSummary]) -> [SessionSummary] {
    let members = swarmSidebarMembers(for: summary)
    guard !members.isEmpty else { return subagents }
    let memberSessionIds = Set(members.compactMap(\.sessionId))
    let memberNames = Set(members.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
    return subagents.filter { sub in
      if memberSessionIds.contains(sub.id) { return false }
      var title = sub.title?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
      while title.hasPrefix("@") { title.removeFirst() }
      return !memberNames.contains(title)
    }
  }
}

extension AppModel {
  /// Opens a Swarm sidebar member row: navigates to its member session when available, or focuses
  /// that member in the Coordinator's Swarm panel otherwise.
  @MainActor
  func openSwarmSidebarMember(
    host: HostModel,
    coordinator: SessionSummary,
    member: SwarmSidebarMember
  ) {
    if let sid = member.sessionId, host.summary(sid) != nil {
      open(.session(SessionRef(hostId: host.id, sessionId: sid)))
      return
    }
    SwarmUiState.shared.setFocus(member.name, for: host.swarmKey(for: coordinator))
    open(.workbenchPanel(SessionRef(hostId: host.id, sessionId: coordinator.id), .swarm))
  }
}
