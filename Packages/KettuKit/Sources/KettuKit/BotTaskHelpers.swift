import Foundation

/// Coarse failure reason bucket used to summarize not-done jobs in the bottom dock bar.
public enum BotNotDoneCategory: String, Hashable, Sendable, CaseIterable {
  case usageLimit
  case worktree
  case auth
  case api
  case timeout
  case expired
  case failed
}

/// Aggregated count for one not-done failure reason bucket.
public struct BotNotDoneBucket: Equatable, Hashable, Sendable {
  public var category: BotNotDoneCategory
  public var count: Int

  public init(category: BotNotDoneCategory, count: Int) {
    self.category = category
    self.count = count
  }
}

/// Live sections computed for the Bot Tasks view, aligned with desktop `botTaskLists`.
public struct BotTaskSections: Equatable, Sendable {
  public var needsYou: [BotRequest]
  public var running: [BotRequest]
  public var queued: [BotRequest]
  public var waitingHost: [BotRequest]
  public var notDone: [BotRequest]
  public var todayDone: [BotRequest]
  /// Count of requests that ended in the last 7 days (including archived ones).
  public var weekCount: Int

  public init(
    needsYou: [BotRequest] = [],
    running: [BotRequest] = [],
    queued: [BotRequest] = [],
    waitingHost: [BotRequest] = [],
    notDone: [BotRequest] = [],
    todayDone: [BotRequest] = [],
    weekCount: Int = 0
  ) {
    self.needsYou = needsYou
    self.running = running
    self.queued = queued
    self.waitingHost = waitingHost
    self.notDone = notDone
    self.todayDone = todayDone
    self.weekCount = weekCount
  }

  /// Groups requests into live Tasks view sections after collapsing earlier retry attempts.
  public static func build(
    from requests: [BotRequest],
    now: Date = Date(),
    calendar: Calendar = .current
  ) -> BotTaskSections {
    let rows = BotRequest.groupedAttempts(requests).rows
    let startOfTodayMs = calendar.startOfDay(for: now).timeIntervalSince1970 * 1000
    let weekStartMs = now.timeIntervalSince1970 * 1000 - 7 * 24 * 60 * 60 * 1000

    var sections = BotTaskSections()
    for req in rows {
      let ended = req.status.isTerminal || req.status == .approvalTimeout
      if ended && req.endTimestampMs >= weekStartMs {
        sections.weekCount += 1
      }
      guard req.archivedAt == nil else { continue }

      if req.status == .delivered && req.awaitsDeliveryAction {
        sections.needsYou.append(req)
        continue
      }

      switch req.status {
      case .waitingUser:
        sections.needsYou.append(req)
      case .running:
        sections.running.append(req)
      case .queued, .received:
        sections.queued.append(req)
      case .waitingHost:
        sections.waitingHost.append(req)
      case .approvalTimeout:
        sections.notDone.append(req)
      case .failed, .expired:
        if req.endTimestampMs >= startOfTodayMs {
          sections.notDone.append(req)
        }
      case .delivered:
        if req.endTimestampMs >= startOfTodayMs {
          sections.todayDone.append(req)
        }
      case .cancelled, .other:
        break
      }
    }

    sections.needsYou.sort { $0.createdAt < $1.createdAt }
    sections.running.sort { ($0.startedAt ?? $0.createdAt) > ($1.startedAt ?? $1.createdAt) }
    sections.queued.sort { $0.queueOrderKey < $1.queueOrderKey }
    sections.waitingHost.sort { $0.createdAt < $1.createdAt }
    sections.notDone.sort { ($0.releasedAt ?? $0.endTimestampMs) > ($1.releasedAt ?? $1.endTimestampMs) }
    sections.todayDone.sort { $0.endTimestampMs > $1.endTimestampMs }
    return sections
  }
}

/// One grouped day section for the Last 7 days screen.
public struct BotDoneDaySection: Equatable, Sendable, Identifiable {
  public var id: Double { dayStartMs }
  public var dayStartMs: Double
  public var requests: [BotRequest]

  public init(dayStartMs: Double, requests: [BotRequest]) {
    self.dayStartMs = dayStartMs
    self.requests = requests
  }
}

/// One grouped chat section for the Last 7 days screen.
public struct BotDoneChatSection: Equatable, Sendable, Identifiable {
  public var id: String
  public var title: String
  public var requests: [BotRequest]

  public init(id: String, title: String, requests: [BotRequest]) {
    self.id = id
    self.title = title
    self.requests = requests
  }
}

private enum BotNotDonePatterns {
  // swiftlint:disable force_try
  static let usageLimit = try! NSRegularExpression(
    pattern:
      "usage limit|rate limit|quota|too many requests|\\b429\\b|billing|credit balance|limit has been reached|hit your .*limit",
    options: [.caseInsensitive]
  )
  static let worktree = try! NSRegularExpression(
    pattern: "git worktree|worktree|branch .* already|already checked out|preparing worktree",
    options: [.caseInsensitive]
  )
  static let auth = try! NSRegularExpression(
    pattern:
      "unauthorized|invalid api key|authentication|not logged in|sign in|login required|\\b401\\b|\\b403\\b|permission denied",
    options: [.caseInsensitive]
  )
  static let api = try! NSRegularExpression(
    pattern:
      "badrequesterror|openaiexception|anthropicerror|apierror|econnrefused|etimedout|enotfound|network error|fetch failed|status code 5\\d\\d|\\b50[0234]\\b|bad request|invalid_request_error",
    options: [.caseInsensitive]
  )
  static let timeout = try! NSRegularExpression(
    pattern: "timed?\\s*out|timeout|deadline exceeded",
    options: [.caseInsensitive]
  )
  // swiftlint:enable force_try

  static func matches(_ regex: NSRegularExpression, in text: String) -> Bool {
    let range = NSRange(text.startIndex..<text.endIndex, in: text)
    return regex.firstMatch(in: text, options: [], range: range) != nil
  }
}

extension BotRequest {
  /// Effective completion timestamp in milliseconds.
  public var endTimestampMs: Double {
    endedAt ?? updatedAt
  }

  /// True when a delivered change still waits for the user to pick an action or finish steps.
  public var awaitsDeliveryAction: Bool {
    delivery?.awaitsChoice == true || delivery?.isUnfinished == true
  }

  /// Whether this request can be dismissed from the live Tasks list without affecting active or
  /// awaiting-delivery jobs.
  public var canArchive: Bool {
    guard archivedAt == nil else { return false }
    if status == .delivered && awaitsDeliveryAction { return false }
    return status.isTerminal || status == .approvalTimeout
  }

  /// Collapses a raw error string into a single compact line suitable for list rows.
  public var oneLineError: String? {
    guard let raw = error else { return nil }
    let flat =
      raw
      .components(separatedBy: .whitespacesAndNewlines)
      .filter { !$0.isEmpty }
      .joined(separator: " ")
    return flat.isEmpty ? nil : flat
  }

  /// Classifies a not-done request into a short failure reason bucket for dock summaries.
  public var notDoneCategory: BotNotDoneCategory {
    if status == .approvalTimeout { return .timeout }
    if status == .expired { return .expired }
    if let text = oneLineError {
      if BotNotDonePatterns.matches(BotNotDonePatterns.usageLimit, in: text) { return .usageLimit }
      if BotNotDonePatterns.matches(BotNotDonePatterns.worktree, in: text) { return .worktree }
      if BotNotDonePatterns.matches(BotNotDonePatterns.auth, in: text) { return .auth }
      if BotNotDonePatterns.matches(BotNotDonePatterns.api, in: text) { return .api }
      if BotNotDonePatterns.matches(BotNotDonePatterns.timeout, in: text) { return .timeout }
    }
    return .failed
  }

  /// Counts not-done requests per category, ordered by count descending (ties preserve first seen).
  public static func notDoneBuckets(
    _ requests: [BotRequest],
    maxBuckets: Int = 3
  ) -> [BotNotDoneBucket] {
    var order: [BotNotDoneCategory] = []
    var counts: [BotNotDoneCategory: Int] = [:]
    for req in requests {
      let category = req.notDoneCategory
      if counts[category] == nil {
        order.append(category)
      }
      counts[category, default: 0] += 1
    }
    let ranked =
      order
      .map { BotNotDoneBucket(category: $0, count: counts[$0] ?? 0) }
      .sorted { lhs, rhs in
        if lhs.count != rhs.count { return lhs.count > rhs.count }
        return (order.firstIndex(of: lhs.category) ?? 0) < (order.firstIndex(of: rhs.category) ?? 0)
      }
    return Array(ranked.prefix(max(0, maxBuckets)))
  }

  /// Groups requests into descending day sections using their effective completion timestamp.
  public static func groupDoneByDay(
    _ requests: [BotRequest],
    calendar: Calendar = .current
  ) -> [BotDoneDaySection] {
    var byDay: [Double: [BotRequest]] = [:]
    for req in requests {
      let date = Date(timeIntervalSince1970: req.endTimestampMs / 1000)
      let dayStartMs = calendar.startOfDay(for: date).timeIntervalSince1970 * 1000
      byDay[dayStartMs, default: []].append(req)
    }
    return byDay.keys
      .sorted(by: >)
      .map { day in
        BotDoneDaySection(
          dayStartMs: day,
          requests: (byDay[day] ?? []).sorted { $0.endTimestampMs > $1.endTimestampMs }
        )
      }
  }

  /// Groups requests by originating chat, ordered by each chat's most recent completion timestamp.
  public static func groupDoneByChat(
    _ requests: [BotRequest],
    resolveChat: (BotRequest) -> (id: String, title: String)
  ) -> [BotDoneChatSection] {
    var byId: [String: (title: String, requests: [BotRequest])] = [:]
    for req in requests {
      let info = resolveChat(req)
      if var existing = byId[info.id] {
        existing.requests.append(req)
        byId[info.id] = existing
      } else {
        byId[info.id] = (info.title, [req])
      }
    }
    return byId.map { id, entry in
      BotDoneChatSection(
        id: id,
        title: entry.title,
        requests: entry.requests.sorted { $0.endTimestampMs > $1.endTimestampMs }
      )
    }
    .sorted { lhs, rhs in
      let lTop = lhs.requests.first?.endTimestampMs ?? 0
      let rTop = rhs.requests.first?.endTimestampMs ?? 0
      if lTop != rTop { return lTop > rTop }
      return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
    }
  }
}
