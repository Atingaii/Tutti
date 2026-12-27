import Foundation

// Pure domain helpers for Bot quick dispatch target filtering, permission ceiling summaries,
// and detach-to-regular-session eligibility matching Desktop host rules.

/// Single selectable `(computer, project)` target option for Bot quick dispatch.
public struct BotDispatchTargetOption: Hashable, Sendable, Identifiable {
  /// Nil refers to the Bot's local Home Host.
  public var hostId: String?
  public var hostName: String
  public var platform: String
  public var online: Bool
  public var isSelf: Bool
  public var projectPath: String
  public var projectName: String
  public var agents: [BotHostAgent]

  public var id: String {
    "\(hostId ?? "__self__")::\(projectPath)"
  }

  public init(
    hostId: String?, hostName: String, platform: String, online: Bool, isSelf: Bool,
    projectPath: String, projectName: String, agents: [BotHostAgent] = []
  ) {
    self.hostId = hostId
    self.hostName = hostName
    self.platform = platform
    self.online = online
    self.isSelf = isSelf
    self.projectPath = projectPath
    self.projectName = projectName
    self.agents = agents
  }
}

/// Target computer and project authorization helpers matching host `bots.ts` semantics.
public enum BotTargetAuthorization {
  /// Normalizes a host identifier so nil, empty strings, and `homeHostId` map to nil (Home Host).
  public static func normalizeHostId(_ hostId: String?, homeHostId: String? = nil) -> String? {
    guard let trimmed = hostId?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
      return nil
    }
    if let homeHostId, trimmed == homeHostId { return nil }
    return trimmed
  }

  /// Normalizes a project path for comparison using the target host's platform rules.
  /// Windows paths use backslashes and case-insensitive matching; POSIX paths are case-sensitive.
  public static func normalizeProjectPath(_ projectPath: String, platform: String) -> String {
    let trimmed = projectPath.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return "" }
    let isWindows = isWindowsPlatform(platform)
    if isWindows {
      let cleaned = stripWindowsExtendedPrefix(trimmed).replacingOccurrences(of: "/", with: "\\")
      if cleaned.hasPrefix("\\\\") {
        let rest = cleaned.dropFirst(2)
        let parts = rest.split(separator: "\\", omittingEmptySubsequences: false).map(String.init)
        if parts.count >= 2, !parts[0].isEmpty, !parts[1].isEmpty {
          let tail = normalizeSegments(Array(parts.dropFirst(2)), allowLeadingParent: false)
          let joined =
            tail.isEmpty
            ? "\\\\\(parts[0])\\\(parts[1])"
            : "\\\\\(parts[0])\\\(parts[1])\\\(tail.joined(separator: "\\"))"
          return joined.lowercased()
        }
      }
      if cleaned.count >= 2 {
        let idx = cleaned.index(cleaned.startIndex, offsetBy: 1)
        if cleaned[cleaned.startIndex].isASCII && cleaned[cleaned.startIndex].isLetter && cleaned[idx] == ":" {
          let drive = String(cleaned.prefix(2))
          let rest = String(cleaned.dropFirst(2))
          let segments = normalizeSegments(rest.split(separator: "\\").map(String.init), allowLeadingParent: false)
          let joined = segments.isEmpty ? "\(drive)\\" : "\(drive)\\\(segments.joined(separator: "\\"))"
          return joined.lowercased()
        }
      }
      let isRooted = cleaned.hasPrefix("\\")
      let segments = normalizeSegments(cleaned.split(separator: "\\").map(String.init), allowLeadingParent: !isRooted)
      let joined = isRooted ? "\\\(segments.joined(separator: "\\"))" : segments.joined(separator: "\\")
      return joined.lowercased()
    }
    let isAbsolute = trimmed.hasPrefix("/")
    let segments = normalizeSegments(trimmed.split(separator: "/").map(String.init), allowLeadingParent: !isAbsolute)
    return isAbsolute ? "/\(segments.joined(separator: "/"))" : segments.joined(separator: "/")
  }

  /// Extracts the folder basename of a project path using the target host's path separator.
  public static func projectBasename(_ projectPath: String, platform: String) -> String {
    let trimmed = projectPath.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return projectPath }
    let isWindows = isWindowsPlatform(platform)
    var cleaned =
      isWindows
      ? stripWindowsExtendedPrefix(trimmed).replacingOccurrences(of: "/", with: "\\")
      : trimmed
    let separator: Character = isWindows ? "\\" : "/"
    while cleaned.count > 1 && cleaned.last == separator {
      cleaned.removeLast()
    }
    guard !cleaned.isEmpty else { return projectPath }
    if let lastIndex = cleaned.lastIndex(of: separator) {
      let tail = String(cleaned[cleaned.index(after: lastIndex)...])
      return tail.isEmpty ? cleaned : tail
    }
    return cleaned
  }

  /// Resolves a Bot's explicit per-host authorization rules.
  /// Returns `nil` only for legacy unrestricted Bots (`authorizedHosts == nil` with `targetMode == .all`
  /// or an older host payload omitting both `authorizedHosts` and `targetMode` while `targets` is empty).
  public static func effectiveAuthorizedHosts(
    for bot: BotView, homeHostId: String? = nil
  ) -> [BotAuthorizedHost]? {
    if let explicit = bot.authorizedHosts {
      return normalizeAuthorizedHosts(explicit, homeHostId: homeHostId)
    }
    switch bot.targetMode {
    case .local:
      return [BotAuthorizedHost(hostId: nil, projectMode: .allProjects, projects: [])]
    case .all:
      return nil
    case .selected:
      return groupLegacyTargets(bot.targets, homeHostId: homeHostId)
    case .none, .other:
      if bot.targets.isEmpty { return nil }
      return groupLegacyTargets(bot.targets, homeHostId: homeHostId)
    }
  }

  /// Filters discovered host targets down to computers and registered projects authorized for `bot`.
  /// Preserves Home Host first, followed by remote computers sorted by display name.
  /// Offline remote hosts without a live project list retain their explicitly authorized projects
  /// so users can still inspect offline status and queue `waiting_host` dispatches.
  public static func authorizedTargets(
    for bot: BotView, from allTargets: [BotHostTarget], homeHostId: String? = nil
  ) -> [BotHostTarget] {
    let normalizedAll = deduplicatedTargets(allTargets, homeHostId: homeHostId)
    let rules = effectiveAuthorizedHosts(for: bot, homeHostId: homeHostId)

    guard let rules else {
      return sortTargets(normalizedAll)
    }
    guard !rules.isEmpty else { return [] }

    let rulesByHost = Dictionary(rules.map { ($0.hostId, $0) }, uniquingKeysWith: { _, last in last })
    var authorized: [BotHostTarget] = []
    var matchedHostIds: Set<String> = []

    for host in normalizedAll {
      let key = host.isSelf ? nil : normalizeHostId(host.hostId, homeHostId: homeHostId)
      guard let rule = rulesByHost[key] else { continue }
      matchedHostIds.insert(key ?? "__self__")

      if rule.projectMode == .allProjects {
        authorized.append(host)
        continue
      }
      guard !rule.projects.isEmpty else { continue }

      let allowedKeys = Set(
        rule.projects.map { normalizeProjectPath($0.path, platform: host.platform) }.filter { !$0.isEmpty }
      )
      if host.isSelf || host.online || !host.projects.isEmpty {
        let projects = host.projects.filter {
          allowedKeys.contains(normalizeProjectPath($0.path, platform: host.platform))
        }
        guard !projects.isEmpty else { continue }
        var copy = host
        copy.projects = projects
        authorized.append(copy)
      } else {
        let projects = offlineAllowedProjects(rule.projects, platform: host.platform)
        guard !projects.isEmpty else { continue }
        var copy = host
        copy.projects = projects
        authorized.append(copy)
      }
    }

    // Keep explicitly authorized offline remote hosts that were not returned in the live snapshot.
    for rule in rules {
      let idKey = rule.hostId ?? "__self__"
      guard !matchedHostIds.contains(idKey), let remoteHostId = rule.hostId else { continue }
      guard rule.projectMode == .selectedProjects else { continue }
      let projects = offlineAllowedProjects(rule.projects, platform: "linux")
      guard !projects.isEmpty else { continue }
      let fallbackName = rule.hostName?.trimmingCharacters(in: .whitespacesAndNewlines)
      authorized.append(
        BotHostTarget(
          hostId: remoteHostId,
          name: (fallbackName?.isEmpty == false ? fallbackName! : remoteHostId),
          platform: "linux",
          online: false,
          isSelf: false,
          projects: projects
        )
      )
    }

    return sortTargets(authorized)
  }

  /// Returns paired remote computers from `allTargets` that are not currently authorized for `bot`.
  public static func unassignedRemoteHosts(
    for bot: BotView, from allTargets: [BotHostTarget], homeHostId: String? = nil
  ) -> [BotHostTarget] {
    let normalizedAll = deduplicatedTargets(allTargets, homeHostId: homeHostId)
    let authorizedIds = Set(
      authorizedTargets(for: bot, from: normalizedAll, homeHostId: homeHostId).map {
        $0.isSelf ? "__self__" : ($0.hostId ?? "__self__")
      }
    )
    return sortTargets(
      normalizedAll.filter { host in
        guard !host.isSelf, let remoteId = host.hostId else { return false }
        return !authorizedIds.contains(remoteId)
      }
    )
  }

  /// Flattens authorized targets into selectable `(computer, project)` options for quick dispatch.
  public static func dispatchOptions(
    for bot: BotView, from allTargets: [BotHostTarget], homeHostId: String? = nil
  ) -> [BotDispatchTargetOption] {
    var options: [BotDispatchTargetOption] = []
    for host in authorizedTargets(for: bot, from: allTargets, homeHostId: homeHostId) {
      let hostId = host.isSelf ? nil : host.hostId
      for project in host.projects {
        options.append(
          BotDispatchTargetOption(
            hostId: hostId,
            hostName: host.name,
            platform: host.platform,
            online: host.online,
            isSelf: host.isSelf,
            projectPath: project.path,
            projectName: project.name.isEmpty ? projectBasename(project.path, platform: host.platform) : project.name,
            agents: host.agents
          )
        )
      }
    }
    return options
  }

  /// Derives a valid non-empty task title (at most 160 characters) for `bots.dispatch`.
  /// Uses the user's explicit title when non-empty; otherwise extracts the first non-empty line of `prompt`.
  public static func derivedTaskTitle(title: String, prompt: String, maxDerivedChars: Int = 72) -> String {
    let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
    if !cleanTitle.isEmpty {
      return String(cleanTitle.prefix(160))
    }
    let firstLine =
      prompt
      .split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .first { !$0.isEmpty } ?? ""
    let collapsed = firstLine.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    guard !collapsed.isEmpty else { return "" }
    let limit = max(16, min(160, maxDerivedChars))
    if collapsed.count <= limit {
      return collapsed
    }
    return String(collapsed.prefix(limit - 3)).trimmingCharacters(in: .whitespaces) + "..."
  }

  // MARK: - Private helpers

  private static func isWindowsPlatform(_ platform: String) -> Bool {
    if DevicePlatform.family(platform) == .windows { return true }
    let lower = platform.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return lower == "win32" || lower == "windows" || lower.hasPrefix("win")
  }

  private static func stripWindowsExtendedPrefix(_ value: String) -> String {
    if value.hasPrefix("\\\\?\\UNC\\") {
      return "\\\\" + value.dropFirst(8)
    }
    if value.hasPrefix("\\\\?\\") {
      return String(value.dropFirst(4))
    }
    return value
  }

  private static func normalizeSegments(_ rawSegments: [String], allowLeadingParent: Bool) -> [String] {
    var out: [String] = []
    for part in rawSegments {
      if part.isEmpty || part == "." { continue }
      if part == ".." {
        if let last = out.last, last != ".." {
          out.removeLast()
        } else if allowLeadingParent {
          out.append("..")
        }
        continue
      }
      out.append(part)
    }
    return out
  }

  private static func normalizeAuthorizedHosts(
    _ hosts: [BotAuthorizedHost], homeHostId: String?
  ) -> [BotAuthorizedHost] {
    var order: [String?] = []
    var byHost: [String?: BotAuthorizedHost] = [:]

    for raw in hosts {
      let hostId = normalizeHostId(raw.hostId, homeHostId: homeHostId)
      let hostName = raw.hostName?.trimmingCharacters(in: .whitespacesAndNewlines)
      let cleanHostName = (hostName?.isEmpty == false) ? hostName : nil
      var cleanProjects: [BotAuthorizedProject] = []
      if raw.projectMode == .selectedProjects {
        var seen: Set<String> = []
        for proj in raw.projects {
          let cleanPath = proj.path.trimmingCharacters(in: .whitespacesAndNewlines)
          guard !cleanPath.isEmpty, seen.insert(cleanPath).inserted else { continue }
          let cleanName = proj.name?.trimmingCharacters(in: .whitespacesAndNewlines)
          cleanProjects.append(
            BotAuthorizedProject(path: cleanPath, name: (cleanName?.isEmpty == false) ? cleanName : nil)
          )
        }
      }

      if let existing = byHost[hostId] {
        if existing.projectMode == .allProjects || raw.projectMode == .allProjects {
          byHost[hostId] = BotAuthorizedHost(
            hostId: hostId,
            hostName: cleanHostName ?? existing.hostName,
            projectMode: .allProjects,
            projects: []
          )
        } else {
          var merged = existing.projects
          var seen = Set(merged.map(\.path))
          for proj in cleanProjects where seen.insert(proj.path).inserted {
            merged.append(proj)
          }
          byHost[hostId] = BotAuthorizedHost(
            hostId: hostId,
            hostName: cleanHostName ?? existing.hostName,
            projectMode: .selectedProjects,
            projects: merged
          )
        }
      } else {
        order.append(hostId)
        byHost[hostId] = BotAuthorizedHost(
          hostId: hostId,
          hostName: cleanHostName,
          projectMode: raw.projectMode,
          projects: raw.projectMode == .allProjects ? [] : cleanProjects
        )
      }
    }

    return order.compactMap { byHost[$0] }
  }

  private static func groupLegacyTargets(_ targets: [BotTargetRef], homeHostId: String?) -> [BotAuthorizedHost] {
    var order: [String?] = []
    var grouped: [String?: [BotAuthorizedProject]] = [:]
    for ref in targets {
      let cleanPath = ref.projectPath.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !cleanPath.isEmpty else { continue }
      let hostId = normalizeHostId(ref.hostId, homeHostId: homeHostId)
      if grouped[hostId] == nil { order.append(hostId) }
      grouped[hostId, default: []].append(BotAuthorizedProject(path: cleanPath, name: ref.projectName))
    }
    return normalizeAuthorizedHosts(
      order.map { hostId in
        BotAuthorizedHost(hostId: hostId, projectMode: .selectedProjects, projects: grouped[hostId] ?? [])
      },
      homeHostId: homeHostId
    )
  }

  private static func deduplicatedTargets(_ targets: [BotHostTarget], homeHostId: String?) -> [BotHostTarget] {
    var seen: Set<String> = []
    var out: [BotHostTarget] = []
    for target in targets {
      let normalizedId = target.isSelf ? nil : normalizeHostId(target.hostId, homeHostId: homeHostId)
      let key = normalizedId ?? "__self__"
      guard seen.insert(key).inserted else { continue }
      var copy = target
      copy.hostId = normalizedId
      copy.isSelf = normalizedId == nil
      out.append(copy)
    }
    return out
  }

  private static func offlineAllowedProjects(
    _ projects: [BotAuthorizedProject], platform: String
  ) -> [BotHostProject] {
    var seen: Set<String> = []
    var out: [BotHostProject] = []
    for proj in projects {
      let key = normalizeProjectPath(proj.path, platform: platform)
      guard !key.isEmpty, seen.insert(key).inserted else { continue }
      let cleanName = proj.name?.trimmingCharacters(in: .whitespacesAndNewlines)
      let name = (cleanName?.isEmpty == false) ? cleanName! : projectBasename(proj.path, platform: platform)
      out.append(BotHostProject(path: proj.path, name: name))
    }
    return out
  }

  private static func sortTargets(_ targets: [BotHostTarget]) -> [BotHostTarget] {
    targets.sorted { lhs, rhs in
      if lhs.isSelf != rhs.isSelf { return lhs.isSelf }
      return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
    }
  }
}

/// 面向派发 UI 的 Bot 权限上限与可选防跑飞限额摘要。
public struct BotPermissionCapInfo: Hashable, Sendable {
  public enum DispatchBlocker: Hashable, Sendable {
    case paused
    case dailyLimitReached(limit: Int)
  }

  public var level: PermissionScope.Level
  public var webAllowed: Bool
  /// 同时在做的并发上限；`nil` 表示无限制。
  public var maxConcurrent: Int?
  /// 每日最多派发的上限；`nil` 表示无限制。
  public var maxDaily: Int?
  public var todayCount: Int
  public var activeCount: Int
  /// 触发会话单次时长上限（分钟）；`nil` 表示无限制。
  public var timeLimitMinutes: Int?
  public var isPaused: Bool

  public init(bot: BotView) {
    self.init(
      scope: bot.scope,
      limits: bot.limits,
      todayCount: bot.todayCount,
      activeCount: bot.activeCount,
      paused: bot.paused
    )
  }

  public init(
    scope: PermissionScope, limits: BotLimits, todayCount: Int = 0, activeCount: Int = 0, paused: Bool = false
  ) {
    self.level = scope.level
    self.webAllowed = scope.web
    self.maxConcurrent = limits.maxConcurrent
    self.maxDaily = limits.maxDaily
    self.todayCount = max(0, todayCount)
    self.activeCount = max(0, activeCount)
    self.timeLimitMinutes = limits.timeLimitMinutes
    self.isPaused = paused
  }

  /// True when dispatched work sessions may edit files within authorized projects.
  public var canEditFiles: Bool { level != .read }

  /// True when dispatched work sessions may run terminal commands within authorized projects.
  public var canRunCommands: Bool { level == .commands }

  /// Every Bot permission ceiling enforces project boundaries and prompts inside Kettu beyond its cap.
  public var requiresApprovalOutsideCap: Bool { true }

  /// 今日在达到每日上限前剩余可派发次数；未设置每日上限时返回 `nil`。
  public var remainingDailyDispatches: Int? {
    guard let maxDaily else { return nil }
    return max(0, maxDaily - todayCount)
  }

  /// 是否已达到每日派发上限；未设置每日上限时恒为 `false`。
  public var isDailyLimitReached: Bool {
    guard let maxDaily else { return false }
    return todayCount >= maxDaily
  }

  /// 阻止立即派发的首要原因（若存在）。
  public var dispatchBlocker: DispatchBlocker? {
    if isPaused { return .paused }
    if let maxDaily, todayCount >= maxDaily { return .dailyLimitReached(limit: maxDaily) }
    return nil
  }

  /// True when neither pause state nor daily dispatch limits block dispatching.
  public var canDispatch: Bool { dispatchBlocker == nil }

  /// Canonical English label for the permission ceiling level.
  public var canonicalLevelTitle: String {
    switch level {
    case .read: "Read only"
    case .edit: "Edit project files"
    case .commands: "Edit & run commands"
    }
  }

  /// Compact English label for badges and chips.
  public var canonicalCompactLabel: String {
    switch level {
    case .read: "Read only"
    case .edit: "Edit files"
    case .commands: "Edit & cmds"
    }
  }
}

/// Eligibility rules for promoting a Bot work session into a regular project session (`bots.detachSession`).
/// Matches Desktop's contract: only created work sessions running on the Bot's own Home Host are eligible.
public enum BotSessionDetachPolicy {
  /// True when `targetHostId` refers to the Bot's own Home Host (`nil` or equal to `homeHostId`).
  public static func isOnBotHost(targetHostId: String?, homeHostId: String) -> Bool {
    guard let trimmed = targetHostId?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
      return true
    }
    return trimmed == homeHostId
  }

  /// Determines whether a Bot work session can be moved to regular project sessions via `bots.detachSession`.
  /// - Requires a non-empty `sessionId` (session already created).
  /// - Requires the work session to run on the Bot's Home Host (`targetHostId == nil || targetHostId == homeHostId`).
  /// - If a cached `SessionSummary` is available, requires `origin == .botWork` (already detached sessions return false).
  /// - Otherwise falls back to checking that the Home Host request was not already archived by a prior detach.
  public static func isEligible(
    sessionId: String?, targetHostId: String?, homeHostId: String,
    sessionSummary: SessionSummary? = nil, requestArchivedAt: Double? = nil
  ) -> Bool {
    guard let sid = sessionId?.trimmingCharacters(in: .whitespacesAndNewlines), !sid.isEmpty else {
      return false
    }
    guard isOnBotHost(targetHostId: targetHostId, homeHostId: homeHostId) else {
      return false
    }
    if let sessionSummary {
      return sessionSummary.isBotWork
    }
    return requestArchivedAt == nil
  }

  /// Convenience check for a Home Host `BotRequest` ledger record.
  public static func isEligible(
    request: BotRequest, homeHostId: String, sessionSummary: SessionSummary? = nil
  ) -> Bool {
    isEligible(
      sessionId: request.sessionId,
      targetHostId: request.targetHostId,
      homeHostId: homeHostId,
      sessionSummary: sessionSummary,
      requestArchivedAt: request.archivedAt
    )
  }

  /// Convenience check for a `BotDispatchEntry` thread card merged with its optional live `BotRequest`.
  public static func isEligible(
    entry: BotDispatchEntry, liveRequest: BotRequest? = nil, homeHostId: String,
    sessionSummary: SessionSummary? = nil
  ) -> Bool {
    let sessionId = liveRequest?.sessionId ?? entry.sessionId
    let targetHostId = liveRequest?.targetHostId ?? entry.targetHostId
    return isEligible(
      sessionId: sessionId,
      targetHostId: targetHostId,
      homeHostId: homeHostId,
      sessionSummary: sessionSummary,
      requestArchivedAt: liveRequest?.archivedAt
    )
  }
}

/// Bot 工作会话上报请求在宿主机上的合法审批目标（必须经由 Home Host 上的 Bot 对话转发，绝不可传 `workSessionId`）。
public struct BotWorkApprovalTarget: Equatable, Hashable, Sendable {
  /// 实际承接 `bot_work_request` 并接收 `permissions.respond` / `sessions.requests` 的 Bot 对话会话 ID。
  public var chatSessionId: String?
  /// 该工作请求在 Bot 对话中对应的 `bot_work_request` 条目 ID（并发多条上报时用于精确匹配）。
  public var entryId: String?
  /// 承接审批的 Bot 对话路由 ID（用于导航回正确的 Bot 对话页）。
  public var chatId: String

  public init(chatSessionId: String?, entryId: String? = nil, chatId: String) {
    self.chatSessionId = chatSessionId
    self.entryId = entryId
    self.chatId = chatId
  }

  /// 解析某个 Bot 请求对应的合法审批目标，与服务端 `escalateTrackedPermission` 路由规则保持一致。
  public static func resolve(bot: BotView, request: BotRequest?) -> BotWorkApprovalTarget {
    func nonEmpty(_ value: String?) -> String? {
      guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
        return nil
      }
      return trimmed
    }

    // 优先使用服务端显式写入的 escalatedSessionId；若为旧端未写入，则回退到未归档的来源对话或主/默认对话。
    let escalatedSid = nonEmpty(request?.escalatedSessionId)
    let sourceSid = nonEmpty(request?.source.sessionId).flatMap { sid -> String? in
      guard let chat = bot.chat(forSessionId: sid), !chat.archived else { return nil }
      return sid
    }
    let fallbackSid = nonEmpty(bot.mainSessionId) ?? nonEmpty(bot.defaultChat?.sessionId)
    let chatSessionId = escalatedSid ?? sourceSid ?? fallbackSid

    let resolvedChatId =
      bot.chat(forSessionId: chatSessionId)?.id
      ?? nonEmpty(request?.source.sessionId).flatMap { sid -> String? in
        guard let chat = bot.chat(forSessionId: sid), !chat.archived else { return nil }
        return chat.id
      }
      ?? bot.defaultChat?.id
      ?? "main"

    return BotWorkApprovalTarget(
      chatSessionId: chatSessionId,
      entryId: nonEmpty(request?.escalatedEntryId),
      chatId: resolvedChatId
    )
  }
}

/// Resolved submission route for an interactive approval inside a `bot_work` session.
public enum BotWorkApprovalRoute: Equatable, Hashable, Sendable {
  /// The Bot is still handling the request internally (not yet escalated to the user).
  case botHandling
  /// Submit directly to `(targetHostId, targetSessionId)` with optional fallback to the Bot's
  /// chat session when an older host rejects direct `bot_work` approvals with `restricted`.
  case direct(
    targetHostId: String,
    targetSessionId: String,
    fallbackHostId: String? = nil,
    fallbackSessionId: String? = nil
  )
  /// Direct approval was rejected with `restricted` and no automatic fallback is available.
  case fallbackBanner
}

/// Pure routing and execution-level helpers for direct in-place approvals in `bot_work` sessions.
public enum BotWorkApprovalRouting {
  /// Finds the `BotRequest` corresponding to a `bot_work` session, preferring an explicit `requestId` match.
  public static func findWorkRequest(
    in requests: [BotRequest], workSessionId: String, requestId: String? = nil
  ) -> BotRequest? {
    if let requestId, !requestId.isEmpty,
      let byId = requests.first(where: { $0.id == requestId })
    {
      return byId
    }
    return requests.first { $0.sessionId == workSessionId }
  }

  /// True when a host RPC error code indicates an older host rejecting direct `bot_work` approvals.
  public static func shouldFallback(errorCode: String?) -> Bool {
    errorCode == "restricted"
  }

  /// True when `error` is a `HostRequestError` with code `restricted`.
  public static func shouldFallback(from error: any Error) -> Bool {
    guard let hostError = error as? HostRequestError else { return false }
    return shouldFallback(errorCode: hostError.code)
  }

  /// Resolves how a waiting permission, question, plan approval, or MCP elicitation inside `bot_work`
  /// should be rendered and submitted:
  /// 1. If a previous direct attempt failed with `restricted` without fallback, show `.fallbackBanner`.
  /// 2. If `workRequest` is present and not waiting for user approval, keep `.botHandling`.
  /// 3. If escalated across hosts and the Bot's Home Host is online, submit directly to `escalatedSessionId`
  ///    on the Home Host so both hosts and concurrency slots stay in sync.
  /// 4. Otherwise submit directly to `workSessionId` with optional fallback to the Bot's main/escalated chat
  ///    session for backward compatibility with older hosts predating direct `bot_work` approval.
  public static func resolveRoute(
    workHostId: String,
    workSessionId: String,
    workRequest: BotRequest?,
    botHomeHostId: String?,
    botHomeHostOnline: Bool,
    botMainSessionId: String?,
    botsLoaded: Bool = true,
    directRestrictedByHost: Bool = false
  ) -> BotWorkApprovalRoute {
    func nonEmpty(_ value: String?) -> String? {
      guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
        return nil
      }
      return trimmed
    }

    if directRestrictedByHost {
      return .fallbackBanner
    }

    if let workRequest {
      let awaitsUser = workRequest.status == .waitingUser || workRequest.status == .approvalTimeout
      if !awaitsUser {
        return .botHandling
      }
    } else if !botsLoaded {
      return .botHandling
    }

    let escalatedSid = nonEmpty(workRequest?.escalatedSessionId)
    let resolvedMainSid = escalatedSid ?? nonEmpty(botMainSessionId)
    let resolvedHomeHostId = nonEmpty(botHomeHostId) ?? workHostId
    let isCrossHostEscalation =
      escalatedSid != nil && resolvedHomeHostId != workHostId && botHomeHostOnline

    if isCrossHostEscalation, let escalatedSid {
      return .direct(targetHostId: resolvedHomeHostId, targetSessionId: escalatedSid)
    }

    let hasUsableFallback =
      resolvedMainSid != nil && (resolvedHomeHostId == workHostId || botHomeHostOnline)
    return .direct(
      targetHostId: workHostId,
      targetSessionId: workSessionId,
      fallbackHostId: hasUsableFallback ? resolvedHomeHostId : nil,
      fallbackSessionId: hasUsableFallback ? resolvedMainSid : nil
    )
  }

  /// Resolves the Bot's own execution permission level for a `bot_work` session (distinct from the
  /// user's watch-only view): prefers `request.level`, then `request.scope.level`, then unambiguous
  /// session mode options.
  public static func executionLevel(
    agentId: String, request: BotRequest?, config: [ConfigOption]? = nil
  ) -> BotGrantLevel? {
    if let level = request?.level {
      return level
    }
    if let scopeLevel = request?.scope.level {
      switch scopeLevel {
      case .read: return .read
      case .edit: return .write
      case .commands: return .commands
      }
    }
    guard
      let modeVal = config?.first(where: { $0.category == .mode })?.stringValue?
        .trimmingCharacters(in: .whitespacesAndNewlines),
      !modeVal.isEmpty
    else {
      return nil
    }
    let lower = modeVal.lowercased()
    if lower == "plan" || lower == "read-only" || lower == "read" {
      return .read
    }
    if BotPermissionMode.isFullAccess(modeVal) {
      return .full
    }
    switch BotPermissionMode.harness(of: agentId) {
    case "claude-code":
      if modeVal == "auto" { return .commands }
      if modeVal == "acceptEdits" { return .write }
      return nil
    case "codex":
      if modeVal == "agent" { return .commands }
      if modeVal == "workspace-write" { return .write }
      return nil
    case "deepseek":
      if modeVal == "workspace-write" { return .write }
      return nil
    case "antigravity":
      if modeVal == "auto" { return .commands }
      if modeVal == "accept-edits" { return .write }
      return nil
    default:
      return nil
    }
  }
}
