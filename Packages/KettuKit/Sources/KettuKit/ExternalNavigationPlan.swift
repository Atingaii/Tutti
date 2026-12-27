import Foundation

/// 外部入口（通知、灵动岛、小组件）可路由到的顶级 Tab。
public enum ExternalNavTab: Hashable, Sendable {
  case home
  case inbox
  case library
  case computers
}

/// 用于纯逻辑导航规划的抽象路由节点，不依赖 SwiftUI 视图层。
public enum ExternalNavRoute: Hashable, Sendable {
  case project(hostId: String, path: String)
  case noProject(hostId: String)
  case session(hostId: String, sessionId: String)
  case task(hostId: String, taskId: String)
  case bot(hostId: String, botId: String)
  case botChat(hostId: String, botId: String, chatId: String)
  case routines(hostId: String?)
  case routine(hostId: String, routineId: String)
  case routineRun(hostId: String, sessionId: String)
  /// 非归属容器的其余页面（如搜索、总览、设置等）。
  case other
}

/// 外部入口打开某个会话时已知的归属上下文，来源于本地缓存摘要或已拉取的会话详情。
public struct ExternalSessionContext: Hashable, Sendable {
  public var hostId: String
  public var sessionId: String
  public var origin: SessionOrigin
  public var projectPath: String
  public var scratch: Bool
  public var parentId: String?
  public var taskId: String?
  public var botId: String?
  /// Bot 归属主机 ID（跨机派发时与会话所在 `hostId` 不同，默认回退为 `hostId`）。
  public var botHomeHostId: String?
  /// Specific Bot chat ID matching a `.botMain` session, used to deep-link directly to `BotChatRoute`.
  public var botChatId: String?
  public var routineId: String?
  /// 所属项目在主机项目列表中存在且未归档时为 true，避免返回落入已移除项目空页。
  public var projectKnown: Bool
  /// 所属 Bot 在归属主机上仍存在时为 true。
  public var botKnown: Bool

  public init(
    hostId: String,
    sessionId: String,
    origin: SessionOrigin,
    projectPath: String = "",
    scratch: Bool = false,
    parentId: String? = nil,
    taskId: String? = nil,
    botId: String? = nil,
    botHomeHostId: String? = nil,
    botChatId: String? = nil,
    routineId: String? = nil,
    projectKnown: Bool = false,
    botKnown: Bool = false
  ) {
    self.hostId = hostId
    self.sessionId = sessionId
    self.origin = origin
    self.projectPath = projectPath
    self.scratch = scratch
    self.parentId = parentId
    self.taskId = taskId
    self.botId = botId
    self.botHomeHostId = botHomeHostId
    self.botChatId = botChatId
    self.routineId = routineId
    self.projectKnown = projectKnown
    self.botKnown = botKnown
  }
}

/// 外部入口导航规划结果。
public enum ExternalNavigationAction: Hashable, Sendable {
  /// 当前正在浏览的目标与外部入口一致，保持现有导航栈原样不动。
  case keepCurrent
  /// 切至目标 Tab 并设置其导航栈；`needsBackfill` 表示缺少归属信息，拉回详情后需异步补父级。
  case replace(tab: ExternalNavTab, stack: [ExternalNavRoute], needsBackfill: Bool)
}

/// 外部入口（通知、灵动岛、小组件）按归属合成导航栈与热启动保栈的纯逻辑规划器。
public enum ExternalNavigationPlanner {
  /// 规划从外部入口打开一个会话时的目标 Tab 与导航栈。
  /// 当 `projectStyle == .tree` 且为普通项目会话（非 Bot / Workflow / Routine）时，不再插入 `ProjectPage`，直接落在首页下。
  public static func planSession(
    currentTab: ExternalNavTab,
    currentStacks: [ExternalNavTab: [ExternalNavRoute]],
    hostId: String,
    sessionId: String,
    context: ExternalSessionContext?,
    hintRoutine: Bool = false,
    projectStyle: HomeProjectStyle = .drilldown
  ) -> ExternalNavigationAction {
    let target = desiredSessionTarget(
      hostId: hostId, sessionId: sessionId, context: context, hintRoutine: hintRoutine, projectStyle: projectStyle)
    let currentStack = currentStacks[currentTab] ?? []

    // 规则 1：如果当前栈顶正好是目标页面本身，原地保活，不洗掉已有返回链。
    if isViewingSameSession(top: currentStack.last, hostId: hostId, sessionId: sessionId, context: context) {
      return .keepCurrent
    }

    // 规则 2：如果已在目标 Tab 且当前栈里已有合适父级，优先保留现有父级上下文。
    if currentTab == target.tab {
      // 子会话从父会话正上方触发通知时，保留父会话作为上一级。
      if let parentId = context?.parentId,
        currentStack.last == .session(hostId: hostId, sessionId: parentId),
        case .session = target.leaf
      {
        return .replace(tab: target.tab, stack: currentStack + [target.leaf], needsBackfill: target.needsBackfill)
      }

      if let directParent = target.parents.last,
        let parentIndex = currentStack.lastIndex(of: directParent)
      {
        let preserved = Array(currentStack.prefix(through: parentIndex))
        return .replace(tab: target.tab, stack: preserved + [target.leaf], needsBackfill: target.needsBackfill)
      }
    }

    // 规则 3：冷启动或跨上下文切换，按归属合成完整栈（仅改目标 Tab，不动其余 Tab）。
    return .replace(
      tab: target.tab,
      stack: target.parents + [target.leaf],
      needsBackfill: target.needsBackfill)
  }

  /// 规划从外部入口打开一个 Workflow Task 时的目标 Tab 与导航栈。
  public static func planTask(
    currentTab: ExternalNavTab,
    currentStacks: [ExternalNavTab: [ExternalNavRoute]],
    hostId: String,
    taskId: String,
    projectPath: String?,
    projectKnown: Bool
  ) -> ExternalNavigationAction {
    let leaf = ExternalNavRoute.task(hostId: hostId, taskId: taskId)
    let currentStack = currentStacks[currentTab] ?? []
    if currentStack.last == leaf {
      return .keepCurrent
    }

    let parent: ExternalNavRoute? =
      if let projectPath, !projectPath.isEmpty, projectKnown {
        .project(hostId: hostId, path: projectPath)
      } else {
        nil
      }

    if currentTab == .home, let parent, let parentIndex = currentStack.lastIndex(of: parent) {
      let preserved = Array(currentStack.prefix(through: parentIndex))
      return .replace(tab: .home, stack: preserved + [leaf], needsBackfill: false)
    }

    let stack = parent.map { [$0, leaf] } ?? [leaf]
    return .replace(tab: .home, stack: stack, needsBackfill: false)
  }

  /// 冷启动因缺少缓存先直接打开单层会话后，拿到归属上下文时计算需静默补入的导航栈。
  /// 若用户已离开该页、已处于多层级栈，或补栈需要跨 Tab 跳走，则返回 nil 避免打断阅读。
  public static func backfillSession(
    tab: ExternalNavTab,
    currentStack: [ExternalNavRoute],
    context: ExternalSessionContext,
    projectStyle: HomeProjectStyle = .drilldown
  ) -> [ExternalNavRoute]? {
    let isRoutinePlaceholder =
      tab == .library && currentStack.count == 2
      && {
        if case .routines = currentStack[0], case .routineRun(let h, let s) = currentStack[1] {
          return h == context.hostId && s == context.sessionId
        }
        return false
      }()
    guard currentStack.count == 1 || isRoutinePlaceholder, let only = currentStack.last else { return nil }
    let matchesLeaf: Bool =
      switch only {
      case .session(let h, let s): h == context.hostId && s == context.sessionId
      case .routineRun(let h, let s): h == context.hostId && s == context.sessionId
      default: false
      }
    guard matchesLeaf else { return nil }

    let target = desiredSessionTarget(
      hostId: context.hostId, sessionId: context.sessionId, context: context, hintRoutine: tab == .library,
      projectStyle: projectStyle)
    // 不在用户阅读过程中突然切换 Tab，仅在同一 Tab 内补入父级页。
    guard target.tab == tab, !target.parents.isEmpty else { return nil }
    let next = target.parents + [only]
    return next == currentStack ? nil : next
  }

  /// 在展开树模式下从外部入口打开普通项目会话（非 Bot / Workflow / Routine）时，
  /// 返回应在首页自动展开的项目折叠键；两层列表模式、缺少上下文或非普通项目会话均返回 `nil`。
  public static func projectFoldKeyToExpand(
    context: ExternalSessionContext?,
    projectStyle: HomeProjectStyle
  ) -> String? {
    guard projectStyle == .tree, let context else { return nil }
    switch context.origin {
    case .user, .subagent, .unknown:
      if context.scratch {
        return homeProjectFoldKey(hostId: context.hostId, projectPath: nil)
      }
      if !context.projectPath.isEmpty, context.projectKnown {
        return homeProjectFoldKey(hostId: context.hostId, projectPath: context.projectPath)
      }
      return nil
    case .botMain, .botWork, .routine, .task:
      return nil
    }
  }

  /// 外部入口跳转用量、定时任务等按电脑筛选的页面时，判断是否需要压入单主机子页。
  /// 当用户当前未筛选电脑（All）或已筛选到同一台电脑时，直接落回该 Tab 根页即可。
  public static func needsHostScopedPush(targetHostId: String?, currentHostFilter: String?) -> Bool {
    guard let targetHostId, !targetHostId.isEmpty else { return false }
    guard let currentHostFilter, !currentHostFilter.isEmpty else { return false }
    return currentHostFilter != targetHostId
  }

  /// 计算当前会话或当前项目之外仍在等待审批的会话数量（保底非负）。
  public static func waitingPermissionCountElsewhere(totalCount: Int, excludedCount: Int) -> Int {
    max(0, totalCount - max(0, excludedCount))
  }

  // MARK: 内部辅助

  private struct DesiredTarget {
    let tab: ExternalNavTab
    let parents: [ExternalNavRoute]
    let leaf: ExternalNavRoute
    let needsBackfill: Bool
  }

  private static func desiredSessionTarget(
    hostId: String,
    sessionId: String,
    context: ExternalSessionContext?,
    hintRoutine: Bool,
    projectStyle: HomeProjectStyle
  ) -> DesiredTarget {
    guard let context else {
      if hintRoutine {
        return DesiredTarget(
          tab: .library,
          parents: [.routines(hostId: nil)],
          leaf: .routineRun(hostId: hostId, sessionId: sessionId),
          needsBackfill: true)
      }
      return DesiredTarget(
        tab: .home,
        parents: [],
        leaf: .session(hostId: hostId, sessionId: sessionId),
        needsBackfill: true)
    }

    switch context.origin {
    case .botMain:
      if let botId = context.botId, !botId.isEmpty, context.botKnown {
        let homeHostId = context.botHomeHostId ?? hostId
        if let chatId = context.botChatId, !chatId.isEmpty {
          return DesiredTarget(
            tab: .home,
            parents: [.bot(hostId: homeHostId, botId: botId)],
            leaf: .botChat(hostId: homeHostId, botId: botId, chatId: chatId),
            needsBackfill: false)
        }
        return DesiredTarget(
          tab: .home,
          parents: [],
          leaf: .bot(hostId: homeHostId, botId: botId),
          needsBackfill: false)
      }
      return DesiredTarget(
        tab: .home,
        parents: [],
        leaf: .session(hostId: hostId, sessionId: sessionId),
        needsBackfill: false)

    case .botWork:
      let leaf = ExternalNavRoute.session(hostId: hostId, sessionId: sessionId)
      if let botId = context.botId, !botId.isEmpty, context.botKnown {
        let homeHostId = context.botHomeHostId ?? hostId
        return DesiredTarget(
          tab: .home,
          parents: [.bot(hostId: homeHostId, botId: botId)],
          leaf: leaf,
          needsBackfill: false)
      }
      return DesiredTarget(tab: .home, parents: [], leaf: leaf, needsBackfill: false)

    case .routine:
      let leaf = ExternalNavRoute.routineRun(hostId: hostId, sessionId: sessionId)
      if let routineId = context.routineId, !routineId.isEmpty {
        return DesiredTarget(
          tab: .library,
          parents: [.routines(hostId: nil), .routine(hostId: hostId, routineId: routineId)],
          leaf: leaf,
          needsBackfill: false)
      }
      return DesiredTarget(tab: .library, parents: [.routines(hostId: nil)], leaf: leaf, needsBackfill: true)

    case .task:
      let leaf = ExternalNavRoute.session(hostId: hostId, sessionId: sessionId)
      var parents: [ExternalNavRoute] = []
      if !context.scratch, !context.projectPath.isEmpty, context.projectKnown {
        parents.append(.project(hostId: hostId, path: context.projectPath))
      }
      if let taskId = context.taskId, !taskId.isEmpty {
        parents.append(.task(hostId: hostId, taskId: taskId))
      }
      return DesiredTarget(tab: .home, parents: parents, leaf: leaf, needsBackfill: false)

    case .user, .subagent, .unknown:
      let leaf = ExternalNavRoute.session(hostId: hostId, sessionId: sessionId)
      // 展开树模式下普通项目会话直接落在首页下，不额外插入项目会话页，返回时由首页自动展开所属项目。
      if projectStyle == .tree {
        return DesiredTarget(tab: .home, parents: [], leaf: leaf, needsBackfill: false)
      }
      if context.scratch {
        return DesiredTarget(
          tab: .home,
          parents: [.noProject(hostId: hostId)],
          leaf: leaf,
          needsBackfill: false)
      }
      if !context.projectPath.isEmpty, context.projectKnown {
        return DesiredTarget(
          tab: .home,
          parents: [.project(hostId: hostId, path: context.projectPath)],
          leaf: leaf,
          needsBackfill: false)
      }
      return DesiredTarget(tab: .home, parents: [], leaf: leaf, needsBackfill: false)
    }
  }

  private static func isViewingSameSession(
    top: ExternalNavRoute?,
    hostId: String,
    sessionId: String,
    context: ExternalSessionContext?
  ) -> Bool {
    guard let top else { return false }
    switch top {
    case .session(let h, let s), .routineRun(let h, let s):
      return h == hostId && s == sessionId
    case .botChat(let h, let b, let c):
      guard let context, context.origin == .botMain,
        let botId = context.botId, let chatId = context.botChatId, !chatId.isEmpty
      else { return false }
      return h == (context.botHomeHostId ?? hostId) && b == botId && c == chatId
    case .bot(let h, let b):
      guard let context, context.origin == .botMain, let botId = context.botId else { return false }
      if let chatId = context.botChatId, !chatId.isEmpty { return false }
      return h == (context.botHomeHostId ?? hostId) && b == botId
    default:
      return false
    }
  }
}
