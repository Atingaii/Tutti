import KettuKit
import SwiftUI

/// 首页按电脑分组时，单台电脑下整理完毕的展示数据。
struct HomeHostProjectGroup: Identifiable, Equatable {
  let host: HostModel
  /// 当前展示的项目行（已按排序偏好与空项目开关整理）。
  let items: [HomeProject]
  /// 因关闭「显示无会话项目」而被隐藏的空项目数。
  let hiddenEmptyCount: Int
  /// 该电脑下可见非 `No project` 的项目数量（供组头展示计数）。
  let visibleProjectCount: Int
  /// 该电脑下所有项目累计待审批数量（供折叠态摘要使用）。
  let waitingCount: Int
  /// 该电脑下所有项目累计运行中数量（供折叠态摘要使用）。
  let runningCount: Int
  /// 该电脑下最新活跃时间戳（供按最近活跃排序主机组使用）。
  let latestActivity: Double

  var id: String { host.id }

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.host === rhs.host && lhs.items == rhs.items && lhs.hiddenEmptyCount == rhs.hiddenEmptyCount
      && lhs.visibleProjectCount == rhs.visibleProjectCount && lhs.waitingCount == rhs.waitingCount
      && lhs.runningCount == rhs.runningCount && lhs.latestActivity == rhs.latestActivity
  }
}

/// 首页项目区的完整计算快照，统一支撑按电脑分组、平铺列表、编辑排序与覆盖缓存。
struct HomeProjectsSnapshot: Equatable {
  /// 按电脑分组后的列表（多机 + 按电脑分组时渲染）。
  let groups: [HomeHostProjectGroup]
  /// 平铺或单机视图展示的项目列表（已应用排序与空项目过滤）。
  let flatItems: [HomeProject]
  /// 平铺编辑排序时使用的全量跨机项目列表（包含空项目与 No project，均支持跨机自由拖拽）。
  let allFlatEditableItems: [HomeProject]
  /// 标题行展示的可见项目数（不含 No project）。
  let visibleProjectCount: Int
  /// 因关闭「显示无会话项目」而被隐藏的空项目总数。
  let hiddenEmptyCount: Int
  /// 当前视图内用于跟随运行中计划步进的所有项目。
  let allDisplayedItems: [HomeProject]

  /// 根据当前可见主机与用户展示偏好构建首页项目快照。
  static func build(
    hosts: [HostModel],
    several: Bool,
    layout: HomeProjectLayout,
    sort: HomeProjectSort,
    showEmpty: Bool,
    flatOrder: [String],
    shownBotIds: Set<String> = []
  ) -> HomeProjectsSnapshot {
    let grouped = several && layout == .computer

    // 1. Assemble each host's group model (preserving desktop project.order, then current sort).
    var rawGroups: [HomeHostProjectGroup] = []
    var allRawItems: [HomeProject] = []
    for host in hosts {
      let hostRows = HomeProject.rows(for: host, shownBotIds: shownBotIds)
      allRawItems.append(contentsOf: hostRows)
      let sortedHostRows = HomeProjectSorter.sortProjects(
        hostRows, by: sort, keepNoProjectFirstInCustom: true, descriptor: \.sortable
      )
      let filtered = showEmpty ? sortedHostRows : sortedHostRows.filter { !$0.isEmptyProject || $0.isPinned }
      let hiddenCount = sortedHostRows.count - filtered.count
      let waiting = hostRows.reduce(0) { $0 + $1.waitingCount }
      let running = hostRows.reduce(0) { $0 + $1.runningCount }
      let latest = hostRows.map(\.updatedAt).max() ?? 0
      rawGroups.append(
        HomeHostProjectGroup(
          host: host,
          items: filtered,
          hiddenEmptyCount: hiddenCount,
          visibleProjectCount: filtered.count { $0.project != nil },
          waitingCount: waiting,
          runningCount: running,
          latestActivity: latest
        ))
    }

    let orderedGroups = HomeProjectSorter.sortHosts(
      rawGroups, by: sort, name: { $0.host.displayName }, latestActivity: \.latestActivity
    )

    // 2. Build flat / single-host list:
    // Keep `No project` fixed first, then pinned projects (reordering among pinned), then unpinned projects.
    let baseFlatAll: [HomeProject] =
      if several {
        HomeSequenceOrder.ordered(allRawItems, savedOrder: flatOrder, id: \.id)
      } else {
        allRawItems
      }
    let sortedFlatAll: [HomeProject]
    if sort == .custom {
      let noProjects = baseFlatAll.filter { $0.project == nil }
      let pinned = baseFlatAll.filter { $0.project != nil && $0.isPinned }
      let unpinned = baseFlatAll.filter { $0.project != nil && !$0.isPinned }
      sortedFlatAll = noProjects + pinned + unpinned
    } else {
      sortedFlatAll = HomeProjectSorter.sortProjects(
        baseFlatAll, by: sort, keepNoProjectFirstInCustom: true, descriptor: \.sortable
      )
    }
    let flatVisible = showEmpty ? sortedFlatAll : sortedFlatAll.filter { !$0.isEmptyProject || $0.isPinned }
    let hiddenEmpty = sortedFlatAll.count - flatVisible.count

    let displayed = grouped ? orderedGroups.flatMap(\.items) : flatVisible
    let visibleCount =
      grouped
      ? orderedGroups.reduce(0) { $0 + $1.visibleProjectCount }
      : flatVisible.count { $0.project != nil }

    return HomeProjectsSnapshot(
      groups: orderedGroups,
      flatItems: flatVisible,
      allFlatEditableItems: sortedFlatAll,
      visibleProjectCount: visibleCount,
      hiddenEmptyCount: hiddenEmpty,
      allDisplayedItems: displayed
    )
  }
}

/// 主机在 `HomeFolds` 中的折叠键，避免与会话/任务 ID 冲突。
func homeHostFoldKey(_ hostId: String) -> String {
  "host:\(hostId)"
}

extension HostModel {
  /// Compact connection status text for Home computer section headers.
  func compactHeaderConnection(at now: Date = .now) -> String {
    if needsKettuUpdate { return String(localized: "Update needed") }
    if state != .connected && isRestartingForUpdate { return String(localized: "Updating…") }
    switch signal {
    case .online:
      switch reach {
      case .direct?: return String(localized: "LAN")
      case .relay?: return String(localized: "Relay")
      default: return HostSignal.online.name
      }
    case .connecting:
      return String(localized: "Connecting…")
    case .reconnecting:
      return String(localized: "Reconnecting")
    case .failed:
      return String(localized: "Can't connect")
    case .offline:
      let since: Date? = if case .hostOffline(let date?) = state { date } else { cachedAt }
      guard let since else { return String(localized: "Offline") }
      let ms = since.timeIntervalSince1970 * 1000
      return String(localized: "Offline · \(RelativeTime.short(ms, now: now))")
    }
  }
}
