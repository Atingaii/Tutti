import Foundation

/// 首页项目区域的展示样式偏好（两层项目列表 ↔ 桌面同款展开树）。
public enum HomeProjectStyle: String, Codable, CaseIterable, Hashable, Sendable {
  /// 两层项目列表：首页展示项目摘要，点击进入项目会话页（默认）。
  case drilldown
  /// 桌面同款展开树：首页直接展开查看各项目下的最近会话。
  case tree
}

/// 首页项目区域的展示布局偏好（多台电脑且范围为「全部」时生效）。
public enum HomeProjectLayout: String, Codable, CaseIterable, Hashable, Sendable {
  /// 先按电脑分组、再列各自项目（对齐桌面端侧边栏，默认）。
  case computer
  /// 所有电脑的项目平铺展示，每行附带电脑标识。
  case flat
}

/// 首页项目区域的排序方式偏好。
public enum HomeProjectSort: String, Codable, CaseIterable, Hashable, Sendable {
  /// 自定义拖拽顺序（按电脑分组时同步桌面端 project.order；平铺时存本机跨机顺序，默认）。
  case custom
  /// 按最近活跃时间倒序。
  case recent
  /// 按名称本地化字母顺序升序。
  case name
}

/// 首页展示偏好在本地 UserDefaults 中的持久化键，语义与 Android / HarmonyOS 三端保持一致。
public enum HomeDisplayStorageKeys {
  public static let hostOrder = "homeHostOrder"
  public static let projectStyle = "homeProjectStyle"
  public static let projectLayout = "homeProjectLayout"
  public static let projectSort = "homeProjectSort"
  public static let showEmptyProjects = "homeShowEmptyProjects"
  public static let showBots = "homeShowBots"
  public static let flatProjectOrder = "homeFlatProjectOrder"
}

/// 首页顶部 Bots 区块显隐判定器（方案 A1，三端严格对齐）：
/// - 若用户显式设置过 `preference`（`true` / `false`），始终以用户选择为准；
/// - 若尚未手动设置（`nil`），当前作用域下有 Bot 时默认显示，0 个 Bot 时默认隐藏（0 占位）。
public enum HomeBotsVisibility {
  /// 解析菜单开关当前应呈现的勾选状态。
  public static func resolve(preference: Bool?, hasBots: Bool) -> Bool {
    preference ?? hasBots
  }

  /// 判定首页是否实际渲染 Bots 区块（显式开启但既无 Bot 又无在线主机时不渲染空壳）。
  public static func shouldShowSection(
    preference: Bool?,
    hasBots: Bool,
    hasOnlineHost: Bool
  ) -> Bool {
    resolve(preference: preference, hasBots: hasBots) && (hasBots || hasOnlineHost)
  }
}

/// 生成展开树模式下单个项目在 `HomeFolds` 中的本机折叠键，语义与 Android / HarmonyOS 三端保持一致。
public func homeProjectFoldKey(hostId: String, projectPath: String?) -> String {
  "project:\(hostId)/\(projectPath ?? ":none")"
}

/// 展开树默认展开判定所需的单个可见项目元数据，解耦视图层与判定算法便于单元测试。
public struct HomeTreeProjectMeta: Equatable, Sendable {
  /// 项目折叠键（通常由 `homeProjectFoldKey(hostId:projectPath:)` 生成）。
  public let id: String
  /// 是否为空项目（无任何会话）。
  public let isEmpty: Bool
  /// 是否存在等待审批（waiting）或运行中（running）的活跃会话或任务。
  public let hasActiveAttention: Bool

  public init(id: String, isEmpty: Bool, hasActiveAttention: Bool) {
    self.id = id
    self.isEmpty = isEmpty
    self.hasActiveAttention = hasActiveAttention
  }
}

/// 展开树模式下各可见项目的默认展开判定器：
/// - 空项目恒为 `false`；
/// - 若 `savedFolds` 中存在显式值，则严格遵循用户选择；
/// - 否则若全局存在任意非空项目处于活跃态（waiting 或 running），仅默认展开这些活跃项目；
/// - 若全局均无活跃项目，则默认展开前 `defaultOpenLimit`（默认 2）个非空项目，其余折叠。
public enum HomeTreeExpansion {
  public static let defaultOpenLimit = 2

  public static func resolve(
    projects: [HomeTreeProjectMeta],
    savedFolds: [String: Bool],
    defaultOpenLimit: Int = defaultOpenLimit
  ) -> [String: Bool] {
    let nonEmpty = projects.filter { !$0.isEmpty }
    let hasAnyActive = nonEmpty.contains { $0.hasActiveAttention }
    let fallbackOpenIds: Set<String> =
      if hasAnyActive {
        Set(nonEmpty.filter(\.hasActiveAttention).map(\.id))
      } else {
        Set(nonEmpty.prefix(max(0, defaultOpenLimit)).map(\.id))
      }
    var resolved: [String: Bool] = [:]
    resolved.reserveCapacity(projects.count)
    for project in projects {
      if project.isEmpty {
        resolved[project.id] = false
      } else if let explicit = savedFolds[project.id] {
        resolved[project.id] = explicit
      } else {
        resolved[project.id] = fallbackOpenIds.contains(project.id)
      }
    }
    return resolved
  }
}

/// 展开树模式下子会话列表的截断保活工具，复用桌面端 `ROWS_SHOWN = 5` 规则。
public enum HomeTreeSessionLimiter {
  public static let defaultMaxShown = 5

  /// 若总数不超过 `maxShown` 返回全部；否则保留索引 `< maxShown` 以及任何满足 `keepInSight`
  /// （等待审批或运行中）的项，严格保持原有顺序。
  public static func limit<T>(
    _ items: [T],
    maxShown: Int = defaultMaxShown,
    keepInSight: (T) -> Bool
  ) -> [T] {
    let cap = max(0, maxShown)
    guard items.count > cap else { return items }
    return items.enumerated().compactMap { index, item in
      (index < cap || keepInSight(item)) ? item : nil
    }
  }
}

/// 通用的本机顺序编排工具，供主机顺序与平铺跨机项目顺序复用。
/// 已保存的 ID 按既定顺序排在前面，未记录过的新项保持原有相对顺序接在末尾；
/// 移动操作只改写当前可见项所占槽位，其他账号或当前被过滤隐藏的项维持原位不丢失。
public enum HomeSequenceOrder {
  /// 按 `savedOrder` 对 `items` 进行稳定重排。
  public static func ordered<T>(_ items: [T], savedOrder: [String], id: (T) -> String) -> [T] {
    guard !savedOrder.isEmpty, items.count > 1 else { return items }
    var rank: [String: Int] = [:]
    rank.reserveCapacity(savedOrder.count)
    for (index, key) in savedOrder.enumerated() where rank[key] == nil {
      rank[key] = index
    }
    return items.enumerated()
      .sorted { lhs, rhs in
        let lr = rank[id(lhs.element)]
        let rr = rank[id(rhs.element)]
        switch (lr, rr) {
        case (let a?, let b?): return a != b ? a < b : lhs.offset < rhs.offset
        case (_?, nil): return true
        case (nil, _?): return false
        case (nil, nil): return lhs.offset < rhs.offset
        }
      }
      .map(\.element)
  }

  /// 执行一次 SwiftUI `onMove(fromOffsets:toOffset:)` 风格的重排，返回更新后的全量保存序列。
  public static func move(
    from source: IndexSet,
    to destination: Int,
    shownIds: [String],
    savedOrder: [String]
  ) -> [String] {
    guard !shownIds.isEmpty else { return savedOrder }
    var reordered = shownIds
    let validSource = IndexSet(source.filter { $0 >= 0 && $0 < reordered.count })
    guard !validSource.isEmpty else { return savedOrder }
    let clampedDestination = max(0, min(destination, reordered.count))
    let moving = validSource.map { reordered[$0] }
    let removedBeforeDestination = validSource.count { $0 < clampedDestination }
    for index in validSource.sorted(by: >) {
      reordered.remove(at: index)
    }
    let insertAt = max(0, min(clampedDestination - removedBeforeDestination, reordered.count))
    reordered.insert(contentsOf: moving, at: insertAt)
    return merge(shownReordered: reordered, savedOrder: savedOrder)
  }

  /// 将当前可见顺序作为自定义顺序种子写入全量序列（例如从 Recent / Name 切入平铺拖拽时避免视觉跳变）。
  public static func seed(shownIds: [String], savedOrder: [String]) -> [String] {
    merge(shownReordered: shownIds, savedOrder: savedOrder)
  }

  /// 从保存序列中移除不再需要的 ID（如删除主机时清理）。
  public static func removing(_ removedId: String, from savedOrder: [String]) -> [String] {
    savedOrder.filter { $0 != removedId }
  }

  /// 将重排后的可见 ID 列表回填进原有全量序列的对应槽位，保留隐藏项原本的相对位置。
  private static func merge(shownReordered: [String], savedOrder: [String]) -> [String] {
    var all: [String] = []
    var seen: Set<String> = []
    for id in savedOrder where seen.insert(id).inserted {
      all.append(id)
    }
    for id in shownReordered where seen.insert(id).inserted {
      all.append(id)
    }
    let shownSet = Set(shownReordered)
    var iterator = shownReordered.makeIterator()
    for index in all.indices where shownSet.contains(all[index]) {
      if let next = iterator.next() {
        all[index] = next
      }
    }
    return all
  }
}

/// 首页项目排序用的轻量元数据描述符，解耦 UI 层与排序算法便于单元测试。
public struct HomeSortableProject: Equatable, Sendable {
  public let id: String
  public let isNoProject: Bool
  public let name: String
  public let updatedAt: Double

  public init(id: String, isNoProject: Bool, name: String, updatedAt: Double) {
    self.id = id
    self.isNoProject = isNoProject
    self.name = name
    self.updatedAt = updatedAt
  }
}

/// 首页项目与主机排序算法集合。
public enum HomeProjectSorter {
  /// 按指定排序策略重排单个项目集合（可用于单主机分组内或平铺全列表）。
  /// - Parameters:
  ///   - items: 待排序项目。
  ///   - sort: 排序策略。
  ///   - keepNoProjectFirstInCustom: 自定义顺序下是否将 `No project` 固定置于首位（按电脑分组时为 `true`，多机平铺时为 `false`）。
  ///   - descriptor: 提取排序所需字段。
  public static func sortProjects<T>(
    _ items: [T],
    by sort: HomeProjectSort,
    keepNoProjectFirstInCustom: Bool,
    descriptor: (T) -> HomeSortableProject
  ) -> [T] {
    guard items.count > 1 else { return items }
    let indexed = items.enumerated().map { ($0.offset, $0.element, descriptor($0.element)) }
    switch sort {
    case .custom:
      guard keepNoProjectFirstInCustom else { return items }
      return indexed.sorted { lhs, rhs in
        if lhs.2.isNoProject != rhs.2.isNoProject { return lhs.2.isNoProject }
        return lhs.0 < rhs.0
      }.map(\.1)
    case .recent:
      return indexed.sorted { lhs, rhs in
        if lhs.2.updatedAt != rhs.2.updatedAt { return lhs.2.updatedAt > rhs.2.updatedAt }
        return lhs.0 < rhs.0
      }.map(\.1)
    case .name:
      return indexed.sorted { lhs, rhs in
        if lhs.2.isNoProject != rhs.2.isNoProject { return lhs.2.isNoProject }
        let cmp = lhs.2.name.localizedStandardCompare(rhs.2.name)
        if cmp != .orderedSame { return cmp == .orderedAscending }
        return lhs.0 < rhs.0
      }.map(\.1)
    }
  }

  /// 按指定排序策略重排主机分组顺序。
  /// `.custom` 保持本机自定义主机顺序；`.recent` 按主机下最近活跃时间降序；`.name` 按主机名升序。
  public static func sortHosts<T>(
    _ hosts: [T],
    by sort: HomeProjectSort,
    name: (T) -> String,
    latestActivity: (T) -> Double
  ) -> [T] {
    guard hosts.count > 1 else { return hosts }
    let indexed = hosts.enumerated().map { ($0.offset, $0.element) }
    switch sort {
    case .custom:
      return hosts
    case .recent:
      return indexed.sorted { lhs, rhs in
        let la = latestActivity(lhs.1)
        let ra = latestActivity(rhs.1)
        if la != ra { return la > ra }
        return lhs.0 < rhs.0
      }.map(\.1)
    case .name:
      return indexed.sorted { lhs, rhs in
        let cmp = name(lhs.1).localizedStandardCompare(name(rhs.1))
        if cmp != .orderedSame { return cmp == .orderedAscending }
        return lhs.0 < rhs.0
      }.map(\.1)
    }
  }
}
