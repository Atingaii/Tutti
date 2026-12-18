import Foundation

/// 归档会话列表的项目筛选条件。
public enum ArchivedProjectFilter: Hashable, Sendable {
  /// 显示所有项目（含无项目会话）。
  case all
  /// 仅显示指定路径的项目归档。
  case project(String)
  /// 仅显示未绑定项目的归档会话。
  case noProject
}

/// 归档会话按日期划分的分组类型。
public enum ArchivedDateBucket: Hashable, Sendable {
  case today
  case yesterday
  case thisWeek
  /// 当月第一天零点，用于更早的按月分组。
  case month(Date)
}

/// 归档会话按日期聚合后的单组数据。
public struct ArchivedDateGroup: Identifiable, Equatable, Sendable {
  public let bucket: ArchivedDateBucket
  public var sessions: [SessionSummary]

  public var id: ArchivedDateBucket { bucket }

  public init(bucket: ArchivedDateBucket, sessions: [SessionSummary]) {
    self.bucket = bucket
    self.sessions = sessions
  }
}

/// 归档筛选菜单中的项目分面统计项。
public struct ArchivedProjectFacet: Identifiable, Equatable, Sendable {
  public let filter: ArchivedProjectFilter
  public let name: String
  public let count: Int

  public var id: ArchivedProjectFilter { filter }

  public init(filter: ArchivedProjectFilter, name: String, count: Int) {
    self.filter = filter
    self.name = name
    self.count = count
  }
}

/// 归档筛选菜单中的 Agent 分面统计项。
public struct ArchivedAgentFacet: Identifiable, Equatable, Sendable {
  public let agentId: String
  public let name: String
  public let count: Int

  public var id: String { agentId }

  public init(agentId: String, name: String, count: Int) {
    self.agentId = agentId
    self.name = name
    self.count = count
  }
}

/// 归档会话的纯逻辑处理：分词搜索、项目/Agent 筛选、分面统计与按日期分组。
public enum ArchivedSessionsModel {
  /// 将搜索输入拆分为非空关键词数组。
  public static func queryWords(_ query: String) -> [String] {
    query
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .split(whereSeparator: \.isWhitespace)
      .map(String.init)
  }

  /// 按项目、Agent 与搜索关键词过滤归档会话，保持原有排序。
  public static func filter(
    _ sessions: [SessionSummary],
    project: ArchivedProjectFilter,
    agentId: String?,
    query: String,
    projectName: (String) -> String,
    agentName: (String?) -> String
  ) -> [SessionSummary] {
    let words = queryWords(query)
    return sessions.filter { summary in
      switch project {
      case .all:
        break
      case .noProject:
        if !summary.scratch { return false }
      case .project(let path):
        if summary.scratch || summary.projectPath != path { return false }
      }
      if let agentId, summary.agentId != agentId {
        return false
      }
      guard !words.isEmpty else { return true }
      let fields: [String] = [
        summary.title ?? "",
        summary.branch ?? "",
        summary.scratch ? "" : projectName(summary.projectPath),
        agentName(summary.agentId),
      ]
      return words.allSatisfy { word in
        fields.contains { field in
          field.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
      }
    }
  }

  /// 按归档时间（缺失时回退更新时间）将有序会话分入 Today / Yesterday / Earlier this week / 按月分组。
  public static func groupByDate(
    _ sessions: [SessionSummary],
    now: Date = .now,
    calendar: Calendar = .current
  ) -> [ArchivedDateGroup] {
    var groups: [ArchivedDateGroup] = []
    for summary in sessions {
      let timestamp = summary.archivedAt ?? summary.updatedAt
      let bucket = dateBucket(timestamp, now: now, calendar: calendar)
      if groups.last?.bucket == bucket {
        groups[groups.count - 1].sessions.append(summary)
      } else {
        groups.append(ArchivedDateGroup(bucket: bucket, sessions: [summary]))
      }
    }
    return groups
  }

  /// 计算单个毫秒时间戳对应的日期分组。
  public static func dateBucket(_ ms: Double, now: Date, calendar: Calendar) -> ArchivedDateBucket {
    let date = Date(timeIntervalSince1970: ms / 1000)
    if calendar.isDate(date, inSameDayAs: now) || date > now { return .today }
    if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
      calendar.isDate(date, inSameDayAs: yesterday)
    {
      return .yesterday
    }
    if let week = calendar.dateInterval(of: .weekOfYear, for: now), date >= week.start {
      return .thisWeek
    }
    let monthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
    return .month(monthStart)
  }

  /// 统计各项目及无项目归档数量，按条数降序、名称升序排列（无项目固定置尾）。
  public static func projectFacets(
    _ sessions: [SessionSummary],
    projectName: (String) -> String,
    noProjectLabel: String = "No project"
  ) -> [ArchivedProjectFacet] {
    var countsByPath: [String: Int] = [:]
    var scratchCount = 0
    for summary in sessions {
      if summary.scratch {
        scratchCount += 1
      } else {
        countsByPath[summary.projectPath, default: 0] += 1
      }
    }
    var facets = countsByPath.map { path, count in
      ArchivedProjectFacet(filter: .project(path), name: projectName(path), count: count)
    }
    facets.sort { lhs, rhs in
      if lhs.count != rhs.count { return lhs.count > rhs.count }
      let compared = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
      if compared != .orderedSame { return compared == .orderedAscending }
      return lhs.filter.sortKey < rhs.filter.sortKey
    }
    if scratchCount > 0 {
      facets.append(ArchivedProjectFacet(filter: .noProject, name: noProjectLabel, count: scratchCount))
    }
    return facets
  }

  /// 统计各 Agent 归档数量，按条数降序、名称升序排列。
  public static func agentFacets(
    _ sessions: [SessionSummary],
    agentName: (String?) -> String
  ) -> [ArchivedAgentFacet] {
    var countsByAgent: [String: Int] = [:]
    for summary in sessions {
      countsByAgent[summary.agentId, default: 0] += 1
    }
    return countsByAgent.map { agentId, count in
      ArchivedAgentFacet(agentId: agentId, name: agentName(agentId), count: count)
    }
    .sorted { lhs, rhs in
      if lhs.count != rhs.count { return lhs.count > rhs.count }
      let compared = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
      if compared != .orderedSame { return compared == .orderedAscending }
      return lhs.agentId < rhs.agentId
    }
  }
}

private extension ArchivedProjectFilter {
  var sortKey: String {
    switch self {
    case .all: ""
    case .project(let path): path
    case .noProject: "\u{FFFF}"
    }
  }
}
