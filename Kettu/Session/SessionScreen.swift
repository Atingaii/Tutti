import KettuKit
import SwiftUI
import UIKit

/// One session: the title, its plan and the panel in the bar, the conversation, and the composer
/// at the keyboard.
/// Scroll state nothing observes, read and written only in the gesture and end-of-thread callbacks,
/// so a change of scroll phase does not redraw the whole screen.
private final class ScrollTracking {
  var dragging = false
  var phase: ScrollPhase = .idle
}

struct SessionScreen: View {
  let model: SessionModel
  /// Optional Bot header configuration when presenting a Bot's main coordinator conversation.
  var botHeader: BotChatHeaderContext? = nil
  /// Optional thumb-zone approval dock for waiting `bot_work` requests of this Bot.
  var botApprovalDock: AnyView? = nil
  /// Optional integration callback for opening the Swarm panel directly.
  var onOpenSwarmPanel: (() -> Void)? = nil
  /// Optional integration callback for opening Workstream 3's Computer panel directly.
  var onOpenComputerPanel: (() -> Void)? = nil
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @Environment(\.inSplitLayout) private var inSplitLayout
  @Environment(\.tabletWorkbench) private var tabletWorkbench
  @Namespace private var mediaZoom
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// The bar's menu that is open over the page: the session's, under the title, or the panel's.
  @State private var menu: BarMenu?
  /// The pull request a reference, the bar or the session menu opened.
  @State private var pullRequest: PullRequestTarget?
  @State private var pluginLink: PluginLinkTarget?
  /// A project file tapped from a link in a reply.
  @State private var openedFile: FileTarget?
  /// An audio file tapped from a link in a reply.
  @State private var openedAudio: AudioSource?
  /// The session menu shows its pull requests in place of its rows.
  @State private var menuPullRequests = false
  /// The session whose worktree Remove worktree asks about.
  @State private var removingWorktree: SessionSummary?
  /// What a copy or a removal just did, for a moment over the composer.
  @State private var toast: MarketToast?
  @State private var panelSummary = PanelSummary()
  /// The host's mobile devices, once the screen has asked what the host can run.
  @State private var devices: MobileDevicesModel?
  @State private var renaming = false
  @State private var renameAlertOpen = false
  @State private var deleting = false
  @State private var newTitle = ""
  @FocusState private var titleFocused: Bool
  /// The thread follows new output until the user drags it up, and again once back at the end.
  @State private var following = true
  @State private var followPace = FollowPace()
  @State private var listScroller = ThreadListScroller()
  /// The bottom area's height: the composer, the dock, the reply box or the queue.
  @State private var bottomHeight: CGFloat = 0
  /// Tracks docked keyboard overlap explicitly so dismissed keyboards never leave a stale bottom gap.
  @State private var keyboard = KeyboardInsetObserver()
  /// The latest entry is more than 120 pt below the screen, where the jump button shows. Kept as a
  /// flag so scrolling redraws the screen only when it flips.
  @State private var farFromEnd = false
  /// The scroll phase, in a box nothing observes, so touching, lifting and settling do not redraw the
  /// whole thread each time.
  @State private var scrollState = ScrollTracking()
  /// New content arrived below while the user read further up.
  @State private var newBelow = false
  /// The thread runs under the bar, which then takes a solid ground.
  @State private var underBar = false
  @State private var planOpen = false
  /// Whether the blocks first drawn have risen into place.
  @State private var entered = false
  /// Safe content width and surrounding horizontal safe-area insets for responsive outer-display layout.
  @State private var viewportMeasurement = SessionViewportMeasurement.unmeasured
  /// Measured height of the session viewport so compact-height displays (folded/unfolded iPhone Duo)
  /// keep the composer comfortably bounded alongside the software keyboard.
  @State private var viewportHeight: CGFloat = 0
  /// System vertical bar edge reported by iOS 27.1+ inside this navigation hierarchy.
  @State private var systemVerticalBarEdge: SessionVerticalBarEdge?
  /// This screen's own claim on the session, apart from any other screen showing it.
  @State private var screen = UUID()
  /// The session whose live thread this screen has drawn. The panel and the devices are read only
  /// then, so they do not hold up the thread.
  @State private var drawnLive: String?
  /// How many of the thread's first items are not drawn. A thread shows its latest few at first,
  /// so a long one shows at once, then more each time the top of what is drawn comes into view;
  /// nil until something is drawn above them or after them.
  @State private var hiddenAbove: Int?
  /// The thread `hiddenAbove` counts in, as the model numbers it.
  @State private var windowGeneration = 0
  /// Earlier items are asked for and wait for the scroll to settle, so a fling is not cut short.
  @State private var wantsEarlier = false
  /// The item to hold in place once earlier ones are drawn above it.
  @State private var keptTop: String?
  /// A workflow step's session: its task, read however the session was opened.
  @State private var step: StepSessionModel?
  @State private var outline = SessionOutline()
  @State private var finder = SessionFinder()
  @State private var replyRuns: ReplyRuns?
  @State private var outlineOpen = false
  /// Where the thread is and where the user's messages are in it, for the outline's bar.
  @State private var track = OutlineTrack()
  @State private var outlineHeld = false
  /// The height the outline's list opens at, level with the bar's thumb.
  @State private var outlineAnchor: CGFloat = 0
  /// Active outline/find jump task, cancelled whenever a newer selection arrives.
  @State private var revealTask: Task<Void, Never>?
  @State private var outlineSheetOpen = false
  @State private var branchesSheetOpen = false
  @State private var exportSheetOpen = false
  @State private var delegateSheetOpen = false
  @State private var workbenchSheetOpen = false
  @State private var isActiveScreen = false
  @State private var forkChoice: ForkChoiceTarget?
  @State private var nativeBranchCount: Int?
  @Environment(\.taskBelow) private var taskBelow

  private var summary: SessionSummary? { model.summary }

  /// The session, while its thread on screen is the host's live one.
  private var liveSession: String? { model.thread != nil && model.cachedAt == nil ? model.id : nil }

  private var isStep: Bool { (summary?.origin ?? model.session?.origin) == .task }

  /// Back to a step's task: back down the stack when its page is right under this one.
  private func openTask(_ taskId: String) {
    let route = AppRoute.task(TaskRef(hostId: model.host.id, taskId: taskId))
    if taskBelow == taskId || (!inSplitLayout && app.isDirectlyBelowCurrent(route)) {
      dismiss()
    } else {
      app.open(TaskRef(hostId: model.host.id, taskId: taskId))
    }
  }

  /// 打开会话所属项目页（或无项目页）；若上一级正好是该项目页则直接返回避免重复压栈。
  private func openProject(path: String?) {
    let route: AppRoute =
      if let path {
        .project(hostId: model.host.id, path: path)
      } else {
        .noProject(hostId: model.host.id)
      }
    if !inSplitLayout, app.isDirectlyBelowCurrent(route) {
      dismiss()
    } else {
      app.open(route)
    }
  }

  /// Routes a tapped local file-path link to the media viewer, audio sheet, or project file preview.
  private func openFileLink(_ url: URL) -> Bool {
    guard let rawTarget = LocalFileLink.unwrap(url) else { return false }
    guard let folder = model.folder ?? model.projectPath else {
      toast = MarketToast(text: String(localized: "Can't open this file link."), ok: false)
      return true
    }
    guard let action = LocalFileLink.classify(rawTarget, projectPath: folder) else { return false }
    switch action {
    case .media(let path, _):
      if let item = MediaItem(path: path, projectPath: folder, sessionId: model.id) {
        model.view(item)
      } else {
        toast = MarketToast(text: String(localized: "Can't open this file link."), ok: false)
      }
    case .audio(let path):
      openedAudio = AudioSource(path: path, projectPath: folder, sessionId: model.id)
    case .projectFile(let relativePath, let line):
      openedFile = FileTarget(path: relativePath, line: line)
    case .unreadable(_, let reason):
      let message: String =
        switch reason {
        case .outsideProject: String(localized: "This file is outside the project.")
        case .traversal, .invalid: String(localized: "Can't open this file link.")
        }
      toast = MarketToast(text: message, ok: false)
    }
    return true
  }

  private var ref: SessionRef { SessionRef(hostId: model.host.id, sessionId: model.id) }

  /// In split layout the selected session sits beside the sidebar, with nothing to go back to.
  private var hasBackButton: Bool { !inSplitLayout || app.selection != ref }

  private func goBack() {
    if inSplitLayout, app.selection == ref {
      app.selection = nil
    } else {
      if app.selection == ref { app.selection = nil }
      dismiss()
    }
  }

  /// How many other sessions wait for a permission, from the host's cached count, so the screen does
  /// not observe every summary and redraw with each.
  private var waitingElsewhere: Int {
    let selfWaiting =
      (model.summary?.attention == .permission && model.summary?.archivedAt == nil) ? 1 : 0
    let total = app.hosts.reduce(0) { $0 + $1.cachedPermissionCount }
    return ExternalNavigationPlanner.waitingPermissionCountElsewhere(totalCount: total, excludedCount: selfWaiting)
  }

  /// 冷启动缺缓存时用于监听归属信息到达的轻量状态键；平时为 nil，不订阅项目或例行任务列表。
  private var externalBackfillKey: String? {
    guard app.hasPendingExternalBackfill(hostId: model.host.id, sessionId: model.id) else { return nil }
    let routineAt = app.requests.routines.lists[model.host.id]?.readAt?.timeIntervalSinceReferenceDate ?? 0
    return [
      model.summary?.projectPath ?? "",
      model.summary?.scratch == true ? "1" : "0",
      model.summary?.origin.rawValue ?? "",
      model.summary?.task?.taskId ?? "",
      model.summary?.bot?.botId ?? "",
      model.session?.projectPath ?? "",
      model.session?.routine?.routineId ?? "",
      String(model.host.projects.count),
      String(routineAt),
    ].joined(separator: "|")
  }

  /// 存在返回入口且外部有其他会话待处理时，使用带右上角角标的 44pt 液态玻璃返回按钮替代系统返回钮。
  private var showsBadgedBackButton: Bool { hasBackButton && waitingElsewhere > 0 }

  /// The latest plan while it has steps to go or its turn runs; no plan, no chip.
  private var plan: PlanEntry? {
    guard let plan = model.latestPlan, let session = model.session else { return nil }
    let open = plan.items.contains { $0.status != .completed }
    return !plan.items.isEmpty && (open || session.isActivelyRunning) ? plan : nil
  }

  /// The other clients that have the session open, while the computer is connected.
  private var viewers: [SessionViewer]? {
    guard model.host.state.isConnected, let list = model.host.viewers[model.id], !list.isEmpty else { return nil }
    return list
  }

  /// First waiting blocking visual decision request in this thread, rendered in `DecisionDock`.
  private var waitingDecision: DecisionEntry? {
    for entry in model.entries {
      if case .decision(let decision) = entry, decision.isBlockingWaiting {
        return decision
      }
    }
    return nil
  }

  private var hasOtherOnlineHost: Bool {
    app.hosts.contains { $0.id != model.host.id && $0.state.isConnected }
  }

  private var showsBotWorkPill: Bool {
    !model.finding && (summary?.isBotWork == true || model.session?.origin == .botWork)
  }

  /// Shown below the title when another client has the session open and no Plan/Task/Bot pill occupies that space.
  private var showsAlsoOpenPill: Bool {
    !model.finding && plan == nil && !hasTaskCrumb && !showsBotWorkPill && (viewers?.isEmpty == false)
  }

  private var supportsNativeBranches: Bool {
    if let nativeBranchCount, nativeBranchCount > 0 { return true }
    let agentId = (model.session?.agentId ?? summary?.agentId ?? "").lowercased()
    return agentId == "pi" || agentId.hasPrefix("pi-") || agentId.hasPrefix("pi_")
  }

  private var swarm: SwarmSessionModel { SwarmSessionModel.of(model) }

  private var shouldFollowSwarm: Bool {
    model.thread?.swarm != nil
      || summary?.swarm != nil
      || model.session?.origin == .subagent
      || summary?.origin == .subagent
      || swarm.hasSwarm
  }

  private var isSwarmPanelOpen: Bool {
    tabletWorkbench?.isOpen == true && tabletWorkbench?.selectedPanel == .swarm
  }

  private var isCompactHeaderWidth: Bool {
    viewportMeasurement.width == 0 ? !inSplitLayout : viewportMeasurement.width < 640
  }

  private var showsSwarmHeaderPill: Bool {
    !model.finding && botHeader == nil && isCompactHeaderWidth && swarm.hasSwarm
  }

  private func openSwarmPanel() {
    if let onOpenSwarmPanel {
      onOpenSwarmPanel()
    } else {
      openWorkbench(.swarm)
    }
  }

  private func toggleSwarmPanel() {
    if let onOpenSwarmPanel {
      onOpenSwarmPanel()
    } else if let tabletWorkbench, isSwarmPanelOpen {
      tabletWorkbench.close()
    } else {
      openWorkbench(.swarm)
    }
  }

  private func openComputerPanel() {
    if let onOpenComputerPanel {
      onOpenComputerPanel()
    } else {
      openWorkbench(.computer)
    }
  }

  private var botWorkHeaderPillView: AnyView? {
    guard showsBotWorkPill else { return nil }
    let botRef = summary?.bot
    let homeHost = botRef?.homeHostId.flatMap { app.host($0) } ?? model.host
    let bot = botRef.flatMap { homeHost.bot($0.botId) }
    let botName = bot?.name ?? botRef?.botName ?? String(localized: "Bot")
    let openChat: (() -> Void)? = botRef.map { ref in
      let target = BotRef(hostId: homeHost.id, botId: ref.botId)
      return {
        if !inSplitLayout, app.isDirectlyBelowCurrent(.bot(target)) {
          dismiss()
        } else {
          app.open(target)
        }
      }
    }
    return AnyView(
      BotWorkHeaderPill(bot: bot, botName: botName, homeHost: homeHost, openBotChat: openChat)
        .transition(.opacity)
    )
  }

  private var alsoOpenPillView: AnyView? {
    guard showsAlsoOpenPill, let viewers else { return nil }
    return AnyView(
      AlsoOpenOnCapsule(host: model.host, viewers: viewers) { toggle(.viewers) }
        .transition(.opacity)
    )
  }

  private var swarmHeaderPillView: AnyView? {
    guard showsSwarmHeaderPill else { return nil }
    return AnyView(
      SwarmHeaderChip(
        counts: swarm.activityCounts,
        isOpen: isSwarmPanelOpen,
        glass: true,
        action: toggleSwarmPanel
      )
      .transition(.opacity)
    )
  }

  private var phase: PlanPhase {
    guard let session = model.session else { return .ended }
    if session.status == .awaitingPermission { return .waiting }
    return session.isActivelyRunning ? .running : .ended
  }

  var body: some View {
    Group {
      if let thread = model.thread {
        conversation(thread)
      } else if let failure = model.failure {
        ContentUnavailableView {
          Label("Can't open this session", image: .alert)
        } description: {
          Text(failure)
        } actions: {
          Button("Try again") { Task { await model.load() } }
            .buttonStyle(.primary)
        }
      } else {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    // Split long modifier chains across concrete ViewModifier boundaries so Swift's runtime
    // TypeDecoder never overflows the main-thread stack when instantiating SessionScreen.body.
    .modifier(
      SessionViewportChromeModifier(
        viewportMeasurement: $viewportMeasurement,
        viewportHeight: $viewportHeight,
        systemVerticalBarEdge: $systemVerticalBarEdge,
        keyboard: keyboard,
        showsBadgedBackButton: showsBadgedBackButton,
        showsVerticalBottomBar: showsVerticalRail,
        allowInteractivePop: menu == nil && !planOpen
      )
    )
    .toolbar {
      // Attach the waiting badge to the 44 pt glass back button and hide the shared glass capsule
      // so the overhanging badge is never clipped.
      if showsBadgedBackButton {
        ToolbarItem(placement: .topBarLeading) {
          SessionBackButton(count: waitingElsewhere, action: goBack)
        }
        .kettuSharedBackgroundHidden()
      } else if !hasBackButton {
        // Show the native sidebar toggle (or standalone settings avatar) in split detail root.
        AccountToolbarItem()
      }
      ToolbarItem(placement: .principal) {
        if let botHeader {
          BotNavTitleView(context: botHeader)
            .frame(maxWidth: titleWidth)
        } else {
          titleItem
        }
      }
      if botHeader == nil, !isCompactHeaderWidth, swarm.hasSwarm {
        ToolbarItem(placement: .topBarTrailing) {
          SwarmHeaderChip(
            counts: swarm.activityCounts,
            isOpen: isSwarmPanelOpen,
            glass: false,
            action: toggleSwarmPanel
          )
        }
      }
      ToolbarItem(placement: .topBarTrailing) {
        if let botHeader {
          BotNavTrailingActions(context: botHeader)
        } else if !(tabletWorkbench?.isOpen == true && tabletWorkbench?.isDocked == true) {
          panelButton
        }
      }
      if showsVerticalRail {
        verticalRailToolbarContent
      }
    }
    .navigationBarTitleDisplayMode(.inline)
    .provideMenuSafeTop()
    .modifier(
      SessionMenusOverlayModifier(
        menu: $menu,
        menuPullRequests: $menuPullRequests,
        pullRequest: $pullRequest,
        model: model,
        summary: summary,
        viewers: viewers,
        panelSummary: panelSummary,
        reduceMotion: reduceMotion,
        closeMenu: closeMenu,
        openChanges: { open(.changes) },
        makeSessionMenu: { summary, maxHeight, width in
          AnyView(sessionMenu(summary, maxHeight: maxHeight, width: width))
        },
        makePanelMenu: { maxHeight in
          AnyView(panelMenu(maxHeight: maxHeight))
        }
      )
    )
    .modifier(
      SessionFeedbackAndKeyboardModifier(
        model: model,
        app: app,
        externalBackfillKey: externalBackfillKey,
        menu: menu,
        bottomHeight: bottomHeight,
        keyboard: keyboard,
        toast: $toast,
        onSessionIdChange: {
          menu = nil
          planOpen = false
          hiddenAbove = nil
          keptTop = nil
          following = true
          followPace.cancel()
          listScroller.cancel()
          revealTask?.cancel()
          track.reset()
          outlineOpen = false
          outlineHeld = false
          nativeBranchCount = nil
          keyboard.reconcileNow()
        },
        onMenuClosed: { menuPullRequests = false }
      )
    )
    .modifier(
      SessionPrimarySheetsModifier(
        model: model,
        removingWorktree: $removingWorktree,
        pullRequest: $pullRequest,
        pluginLink: $pluginLink,
        openedFile: $openedFile,
        openedAudio: $openedAudio,
        toast: $toast
      )
    )
    .modifier(
      SessionSecondarySheetsModifier(
        model: model,
        pullRequest: $pullRequest,
        pluginLink: $pluginLink,
        openFileLink: openFileLink
      )
    )
    .modifier(
      SessionExtendedSheetsModifier(
        model: model,
        app: app,
        outline: outline,
        track: track,
        drawnLive: drawnLive,
        supportsNativeBranches: supportsNativeBranches,
        panelSummary: panelSummary,
        outlineSheetOpen: $outlineSheetOpen,
        branchesSheetOpen: $branchesSheetOpen,
        exportSheetOpen: $exportSheetOpen,
        delegateSheetOpen: $delegateSheetOpen,
        workbenchSheetOpen: $workbenchSheetOpen,
        forkChoice: $forkChoice,
        nativeBranchCount: $nativeBranchCount,
        toast: $toast,
        messageTime: messageTime,
        reveal: reveal,
        openWorkbench: openWorkbench
      )
    )
    .modifier(
      SessionKeyboardShortcutsModifier(
        model: model,
        isActiveScreen: isActiveScreen,
        hasTabletWorkbench: tabletWorkbench != nil,
        outlineSheetOpen: $outlineSheetOpen,
        closeFind: closeFind,
        openWorkbench: openWorkbench
      )
    )
    .modifier(
      SessionTasksModifier(
        model: model,
        app: app,
        liveSession: liveSession,
        isStep: isStep,
        projectPath: projectPath,
        suggestions: suggestions,
        panelSummary: panelSummary,
        swarm: swarm,
        shouldFollowSwarm: shouldFollowSwarm,
        planIsNil: plan == nil,
        reduceMotion: reduceMotion,
        drawnLive: $drawnLive,
        devices: $devices,
        replyRuns: $replyRuns,
        step: $step,
        entered: $entered,
        planOpen: $planOpen
      )
    )
    .modifier(
      SessionPresentationAndPresenceModifier(
        model: model,
        app: app,
        screen: screen,
        ref: ref,
        summary: summary,
        mediaZoom: mediaZoom,
        deleting: $deleting,
        renameAlertOpen: $renameAlertOpen,
        newTitle: $newTitle,
        onCommitRename: commitRename,
        onWindowPresence: { inWindow in
          isActiveScreen = inWindow
          if inWindow {
            app.sessionFocused(screen, ref: ref)
            keyboard.scheduleReconcile()
            Task { await model.appear(screen) }
          } else {
            menu = nil
            planOpen = false
            followPace.cancel()
            listScroller.cancel()
            revealTask?.cancel()
            app.sessionUnfocused(screen)
            model.disappear(screen)
            // A sound stops when its session leaves the screen, as on the desktop.
            AudioPlayback.shared.stop()
          }
        },
        onDeleted: goBack
      )
    )
  }

  private func conversation(_ thread: ThreadState) -> some View {
    let offline = !model.host.state.isConnected && model.cachedAt != nil && !reconnecting
    return conversationList(thread)
      .modifier(
        SessionConversationOverlaysModifier(
          thread: thread,
          model: model,
          offline: offline,
          farFromEnd: farFromEnd,
          docksSession: docks(thread.session),
          suppressFloatingJumpButton: showsVerticalRail,
          jumpState: jumpState(thread),
          outline: outline,
          finder: finder,
          track: track,
          outlineTrailingClearance: outlineTrailingClearance,
          outlineTopClearance: outlineTopClearance,
          outlineAnchor: outlineAnchor,
          drawnLive: drawnLive,
          isStep: isStep,
          hasTaskCrumb: hasTaskCrumb,
          taskCrumbView: hasTaskCrumb ? AnyView(taskCrumb) : nil,
          botWorkPillView: botWorkHeaderPillView,
          alsoOpenPillView: alsoOpenPillView,
          swarmPillView: swarmHeaderPillView,
          hasWaitingDecision: waitingDecision != nil,
          plan: plan,
          phase: phase,
          planPopoverWidth: planPopoverWidth,
          reduceMotion: reduceMotion,
          outlineHeld: $outlineHeld,
          outlineOpen: $outlineOpen,
          backOnline: $backOnline,
          planOpen: $planOpen,
          jump: jump,
          closeFind: closeFind,
          messageTime: messageTime,
          scrub: scrub,
          reveal: reveal,
          openOutlineList: { y in
            outlineAnchor = y
            outlineOpen = true
          }
        )
      )
      .task(id: model.finding ? finder.query : nil) {
        guard model.finding else { return }
        await finder.search(model)
      }
      .safeAreaInset(edge: .bottom, spacing: 0) { threadBottomInset(thread) }
  }

  private func conversationList(_ thread: ThreadState) -> some View {
    let items = model.items
    let start = drawnStart(items)
    // The first message is held until the worktree is ready.
    let waiting = WorktreeStateCard.waits(summary?.worktree)
    // Only the blocks that can be on screen at the end rise, top to bottom, 20 ms apart.
    let firstRising = max(0, items.count - 14)
    let shown = entered || reduceMotion
    let showsFloatingFind = model.finding
    let showsFloatingTaskCrumb = !model.finding && !showsConnectionCapsule && hasTaskCrumb
    let showsFloatingPlan = !model.finding && plan != nil
    let swarmApprovals: [SwarmPendingApproval] =
      if thread.session.origin != .subagent, swarm.hasSwarm, !isSwarmPanelOpen {
        swarm.pendingApprovals.filter { $0.sessionId != model.id }
      } else {
        []
      }
    // 为顶部悬浮胶囊（重连、页内查找、工作流面包屑、Bot/多端/Swarm 胶囊、计划条）预留滚动内容起始边距，避免遮挡首条消息或搜索命中项。
    let topMargin: CGFloat =
      8
      + (showsConnectionCapsule ? 40 : 0)
      + (showsFloatingFind ? 48 : 0)
      + (showsFloatingTaskCrumb ? 42 : 0)
      + (showsBotWorkPill ? 38 : 0)
      + (showsAlsoOpenPill ? 38 : 0)
      + (showsSwarmHeaderPill ? 38 : 0)
      + (showsFloatingPlan ? 42 : 0)
    // A List, whose cells size themselves: a LazyVStack in a ScrollView livelocked its layout at
    // full CPU when scrolled, its estimates for rows taller than the screen never settling.
    // Scrolling is driven through `ThreadListScroller` rather than `ScrollViewReader` so every
    // UIKit `scrollToItem` call runs outside SwiftUI's update cycle with live bounds checks.
    return List {
      Group {
        if start > 0 || model.older != nil {
          // A hair high, so the item held in place moves no more than that.
          Color.clear.frame(height: 1)
            .background {
              ThreadListProbe(scroller: listScroller)
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .listRowInsets(EdgeInsets())
            .onAppear { askEarlier() }
        }
        if let step, hasStepSentBack {
          StepSentBackNote(step: step).listRowInsets(rowInsets)
        }
        ForEach(Array(items.enumerated().dropFirst(start)), id: \.element.id) { index, item in
          ConversationItemView(
            item: item, model: model, latest: index == items.count - 1 && thread.session.isActivelyRunning
          )
          // Only a row whose item changed is drawn again, not every row each time the screen is.
          .equatable()
          .environment(\.threadMarks, marks(item))
          .opacity(waiting && item.isUser ? 0.5 : 1)
          .modifier(EntranceRise(entered: shown, delay: 0.02 * Double(max(0, index - firstRising))))
          .modifier(ReadingMark(item: item, track: track))
          .listRowInsets(insets(item))
        }
        Group {
          if waiting, items.last?.isUser == true { WorktreeWaitNote() }
          if let worktree = summary?.worktree {
            WorktreeStateCard(model: model, worktree: worktree)
          }
          if thread.session.status == .authRequired {
            SignedOutLine(model: model, agentId: thread.session.agentId)
          }
        }
        .listRowInsets(rowInsets)
        Group {
          if thread.session.isActivelyRunning {
            RunStatusLine(session: thread.session, run: model.runActivity, host: model.host)
            if thread.session.computer?.app != nil {
              Button {
                openComputerPanel()
              } label: {
                HStack(spacing: 7) {
                  Image(icon: .computer)
                    .font(Typography.icon(15))
                    .foregroundStyle(Palette.primaryInk)
                    .accessibilityHidden(true)
                  Text("Watch it live and take over")
                    .threadFont(13.5, .medium, relativeTo: .footnote)
                    .foregroundStyle(Palette.threadText)
                    .lineLimit(1)
                  Spacer(minLength: 4)
                  HStack(spacing: 3) {
                    Text("Open")
                    Image(icon: .chevronRight).font(Typography.icon(11.5, .semibold))
                  }
                  .threadFont(13, .semibold, relativeTo: .footnote)
                  .foregroundStyle(Palette.primaryInk)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Palette.primaryBg.opacity(0.65), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                  RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Palette.primaryInk.opacity(0.2), lineWidth: 0.5)
                )
              }
              .buttonStyle(.plain)
              .padding(.top, -2)
            }
          }
          if !swarmApprovals.isEmpty {
            SwarmThreadApprovalRows(approvals: swarmApprovals) { approval in
              SwarmUiState.shared.requestApprovalOpen(
                swarmKey: swarm.swarmKey,
                sessionId: approval.sessionId,
                entryId: approval.entryId
              )
              openSwarmPanel()
            }
          }
        }
        .modifier(EntranceRise(entered: shown, delay: 0.02 * Double(max(0, items.count - firstRising))))
        .listRowInsets(rowInsets)
        // Keep a 1 pt non-zero sentinel row height (6 pt total bottom margin) so the probe always mounts.
        Color.clear.frame(height: 1)
          .background {
            ThreadListProbe(scroller: listScroller)
              .frame(width: 1, height: 1)
              .allowsHitTesting(false)
              .accessibilityHidden(true)
          }
          .listRowInsets(EdgeInsets(top: 0, leading: threadHorizontalInset, bottom: 5, trailing: threadHorizontalInset))
      }
      .listRowSeparator(.hidden)
      .listRowBackground(Color.clear)
    }
    .modifier(
      SessionListStyleModifier(
        model: model,
        hasSideChat: thread.session.sideChat != nil,
        replyRuns: replyRuns,
        answersInDock: docks(thread.session),
        userBubbleLeadingInset: userBubbleLeadingInset,
        topMargin: topMargin,
        listScroller: listScroller
      )
    )
    .environment(
      \.requestAnswerer,
      thread.session.origin == .botWork ? BotWorkApprovalContext.resolve(model: model, app: app).answerer : nil
    )
    .environment(\.forkFromReply) { replyId in
      forkChoice = ForkChoiceTarget(entryId: replyId)
    }
    .modifier(
      SessionListScrollModifier(
        scrollState: scrollState,
        track: track,
        followPace: followPace,
        listScroller: listScroller,
        keyboard: keyboard,
        farFromEnd: $farFromEnd,
        following: $following,
        newBelow: $newBelow,
        underBar: $underBar,
        wantsEarlier: wantsEarlier,
        scrollToEnd: scrollToEnd,
        drawEarlier: drawEarlier
      )
    )
    .modifier(
      SessionListSyncModifier(
        model: model,
        finder: finder,
        track: track,
        keyboard: keyboard,
        scrollState: scrollState,
        firstDrawnItemId: items.dropFirst(start).first?.id,
        revealOnOpenId: drawnLive == model.id ? model.revealOnOpen?.entryId : nil,
        sessionStatus: thread.session.status,
        bottomHeight: bottomHeight,
        following: $following,
        keptTop: $keptTop,
        scrollToEnd: scrollToEnd,
        scrollToEntry: scrollToEntry,
        reveal: reveal,
        onMarkChange: { old, new in
          keepWindow(old, new)
          if following || Self.sentByUser(old, new) {
            following = true
            follow()
          } else if new.count >= old.count && !newBelow && !Self.olderOnly(old, new) {
            newBelow = true
          }
        },
        onSessionStatusChange: {
          if following { follow() }
        }
      )
    )
  }

  private var hasTaskCrumb: Bool {
    step?.summary != nil || suggestions.startedTask != nil
  }

  private var showsConnectionCapsule: Bool {
    (!model.host.state.isConnected && (model.host.signal == .failed || (isStep && model.host.signal != .offline)))
      || (backOnline && isStep)
  }

  /// 页内查找开启时为右侧大纲条预留的顶部避让高度，防止大纲刻度与触控热区压住 FindBar 右侧关闭按钮。
  private var outlineTopClearance: CGFloat {
    guard model.finding else { return 0 }
    return 8 + (showsConnectionCapsule ? 40 : 0) + 48
  }

  /// 关闭页内查找：先释放输入框焦点并调度键盘对账，避免第三方输入法（如微信输入法）残留底部空白。
  private func closeFind() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    withAnimation(.easeOut(duration: 0.18)) { model.finding = false }
    finder.query = ""
    keyboard.scheduleReconcile(delayMilliseconds: 120)
  }

  @ViewBuilder
  private func threadBottomInset(_ thread: ThreadState) -> some View {
    KeyboardSafeBottomBar(observer: keyboard) {
      Group {
        // A sub-agent takes no messages; its requests are answered on their cards.
        if thread.session.origin == .subagent {
          SubagentBar(model: model, session: thread.session)
        } else if model.host.isArchived(model.id) {
          ArchivedBar(model: model) { deleting = true }
        } else if let summary, summary.worktree?.state == "gone" {
          WorktreeGoneBar(model: model, summary: summary)
        } else if thread.session.status == .authRequired {
          SignInNeededCard(model: model, agentId: thread.session.agentId)
        } else if !model.host.state.isConnected && model.host.signal == .offline {
          AwayBar(
            host: model.host,
            since: model.host.cachedAt ?? model.cachedAt,
            continueOnAnother: hasOtherOnlineHost ? { delegateSheetOpen = true } : nil
          )
        } else if thread.session.heldOutside == true {
          HeldOutsideBar()
        } else if thread.session.origin == .botWork {
          let approval = BotWorkApprovalContext.resolve(model: model, app: app)
          if case .direct = approval.route, let request = botWorkDockRequest {
            dock(request, answerer: approval.answerer, allowReplyInstead: false)
              .environment(\.requestAnswerer, approval.answerer)
              .transition(.move(edge: .bottom).combined(with: .opacity))
          } else {
            BotWorkReadOnlyBar(model: model, session: thread.session)
          }
        } else if let request = model.dockRequest, !model.replyingInstead {
          dock(request)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if let decision = waitingDecision, !model.replyingInstead {
          DecisionDock(entry: decision, model: model) {
            withAnimation(.easeOut(duration: 0.22)) { model.replyingInstead = true }
          }
          .id(decision.id)
          .padding(.bottom, 4)
          .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if let botApprovalDock, !model.replyingInstead {
          botApprovalDock
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else {
          ComposerArea(
            model: model, session: thread.session, botContext: botHeader, keyboard: keyboard,
            isActiveScreen: isActiveScreen, compactHeight: viewportHeight > 0 && viewportHeight < 720)
        }
      }
      .frame(maxWidth: viewportMeasurement.width > 760 ? 760 : .infinity)
      .frame(maxWidth: .infinity)
      .animation(.easeOut(duration: 0.22), value: model.dockRequest?.id)
      .animation(.easeOut(duration: 0.22), value: waitingDecision?.id)
      .animation(.easeOut(duration: 0.22), value: model.botWorkDirectRestricted)
      .animation(.easeOut(duration: 0.22), value: model.replyingInstead)
      .onChange(of: model.dockRequests.map(\.id)) { old, new in
        // A new request brings the dock back over a reply being written.
        if new.contains(where: { !old.contains($0) }) { model.replyingInstead = false }
      }
      .onChange(of: waitingDecision?.id) { old, new in
        if new != nil, new != old { model.replyingInstead = false }
      }
      .onGeometryChange(for: CGFloat.self) {
        GeometrySafety.nonNegativeFinite($0.size.height)
      } action: {
        if GeometrySafety.valueChangedMeaningfully(from: bottomHeight, to: $0) { bottomHeight = $0 }
      }
    }
    .frame(maxWidth: .infinity)
  }

  /// Pending approval request eligible for direct in-place approval in a `bot_work` session.
  private var botWorkDockRequest: OpenRequest? {
    guard let request = model.dockRequest else { return nil }
    switch request {
    case .permission, .questions, .plan, .mcpAsk: return request
    default: return nil
    }
  }

  /// Whether the session's requests are answered in the dock: not for a sub-agent, whose requests
  /// are answered on their cards, nor where the bottom holds no composer. In `bot_work`, docks only
  /// when an escalated approval is actively being answered directly in place.
  private func docks(_ session: SessionView) -> Bool {
    guard session.origin != .subagent, !model.host.isArchived(model.id),
      summary?.worktree?.state != "gone", session.status != .authRequired
    else { return false }
    if session.origin == .botWork {
      guard botWorkDockRequest != nil else { return false }
      if case .direct = BotWorkApprovalContext.resolve(model: model, app: app).route {
        return true
      }
      return false
    }
    return true
  }

  private func dock(
    _ request: OpenRequest, answerer: RequestAnswerer? = nil, allowReplyInstead: Bool = true
  ) -> some View {
    let open = model.dockRequests
    let index = open.firstIndex { $0.id == request.id } ?? 0
    return RequestDock(
      request: request, answerer: answerer ?? model.answerer, agentName: model.agentName,
      computer: model.host.displayName, folder: model.folder, drafts: model.requestDrafts,
      page: (index, open.count),
      turnPage: { by in withAnimation(.easeOut(duration: 0.2)) { model.turnDock(by) } },
      replyInstead: (allowReplyInstead && replyAnswers(request))
        ? { withAnimation(.easeOut(duration: 0.22)) { model.replyingInstead = true } } : nil,
      connected: (answerer ?? model.answerer).host.state.isConnected,
      own: { ownDock($0, answerer: answerer) }
    )
    .id(request.id)
    .padding(.bottom, 4)
  }

  /// The docks of the requests whose cards hold fields of their own.
  private func ownDock(_ request: OpenRequest, answerer: RequestAnswerer? = nil) -> AnyView? {
    switch request {
    case .mcpAsk(let tool):
      switch tool.permission?.elicitation {
      case .form(let server, let message, let fields):
        AnyView(
          ElicitationFormCard(tool: tool, server: server, message: message, fields: fields, model: model, dock: true)
            .environment(\.requestAnswerer, answerer))
      case .url(let server, let message, let url):
        AnyView(
          ElicitationLinkCard(tool: tool, server: server, message: message, url: url, model: model, dock: true)
            .environment(\.requestAnswerer, answerer))
      default: nil
      }
    case .publish(let entry): AnyView(PublishCard(entry: entry, model: model, dock: true))
    case .report(let entry): AnyView(ProblemReportCard(entry: entry, model: model, dock: true))
    case .suggestion(let card):
      AnyView(
        SuggestionDock(card: card, model: model, cards: suggestions) {
          withAnimation(.easeOut(duration: 0.22)) { model.replyingInstead = true }
        })
    default: nil
    }
  }

  /// 顶部工作流任务面包屑胶囊：展示所属任务及当前步骤进度，连接状态胶囊显示时由顶栈自动避让。
  @ViewBuilder private var taskCrumb: some View {
    Group {
      if let step, let task = step.summary {
        StepTaskCapsule(
          task: task,
          step: .init(
            agentId: step.round?.by?.agentId ?? model.session?.agentId, name: step.stepName ?? displayTitle,
            round: step.round?.n)
        ) { openTask(task.id) }
      } else if let task = suggestions.startedTask {
        StepTaskCapsule(task: task) { openTask(task.id) }
      }
    }
    .transition(.opacity)
  }

  /// The workflow cards this session's agent left, which the thread and the dock draw.
  private var suggestions: SuggestionCards { SuggestionCards.of(model.host, session: model.id) }

  /// A plain permission can be answered with words instead, which deny it and tell the agent what
  /// to do; the other kinds can still be put aside to write a message.
  private func replyAnswers(_ request: OpenRequest) -> Bool {
    switch request {
    case .questions, .plan, .mcpAsk, .publish, .report, .suggestion, .genui, .decision: false
    default: true
    }
  }

  /// Side margins center the reading column at 740 pt on wide viewports (such as unfolded iPhone Duo
  /// or an iPad with its sidebar collapsed) while preserving 16 pt margins on compact widths.
  private var threadHorizontalInset: CGFloat {
    viewportMeasurement.width > 760
      ? max(16, ((viewportMeasurement.width - 740) / 2).rounded())
      : 16
  }

  /// 12 pt between entries and centered side margins.
  private var rowInsets: EdgeInsets {
    EdgeInsets(top: 6, leading: threadHorizontalInset, bottom: 6, trailing: threadHorizontalInset)
  }

  /// What an item's text marks: the find's words while finding, and the passages commented on
  /// in the agent's replies.
  private func marks(_ item: ConversationItem) -> ThreadMarks {
    let words =
      model.finding ? finder.query.split(whereSeparator: \.isWhitespace).map(String.init).filter { $0.count >= 2 } : []
    let reply =
      switch item {
      case .agent, .replyPart: true
      default: false
      }
    return ThreadMarks(
      words: words, current: finder.current == item.entryId, comments: reply ? model.comments.map(\.passage) : [])
  }

  private func insets(_ item: ConversationItem) -> EdgeInsets {
    let side = threadHorizontalInset
    switch item {
    case .work: return EdgeInsets(top: 3, leading: side, bottom: 3, trailing: side)
    // The parts of a reply read as one: the space between them is the text's own.
    case .replyPart(let part):
      return EdgeInsets(
        top: part.isFirst ? rowInsets.top : 0, leading: side, bottom: part.reply != nil ? rowInsets.bottom : 0,
        trailing: side)
    default: return rowInsets
    }
  }

  private var hasStepSentBack: Bool {
    step?.view != nil && step?.sentBack != nil
  }

  private func bottomScrollTarget() -> ThreadListScrollPlan.Target? {
    guard model.thread != nil else { return nil }
    let items = model.items
    let start = drawnStart(items)
    return .bottom(
      expectedMinimumRows: ThreadListScrollPlan.expectedMinimumRows(
        itemCount: items.count,
        drawnStart: start,
        hasEarlierSentinel: start > 0 || model.older != nil,
        hasStepSentBack: hasStepSentBack
      )
    )
  }

  private func entryScrollTarget(_ entryId: String) -> ThreadListScrollPlan.Target? {
    guard model.thread != nil else { return nil }
    let items = model.items
    let start = drawnStart(items)
    let hasEarlier = start > 0 || model.older != nil
    guard let index = items.firstIndex(where: { $0.id == entryId }),
      let rowIndex = ThreadListScrollPlan.rowIndex(
        itemIndex: index,
        itemCount: items.count,
        drawnStart: start,
        hasEarlierSentinel: hasEarlier,
        hasStepSentBack: hasStepSentBack
      )
    else {
      return nil
    }
    return .item(
      rowIndex: rowIndex,
      expectedMinimumRows: ThreadListScrollPlan.expectedMinimumRows(
        itemCount: items.count,
        drawnStart: start,
        hasEarlierSentinel: hasEarlier,
        hasStepSentBack: hasStepSentBack
      )
    )
  }

  private func scrollToEnd(animated: Bool, requireIdle: Bool = false) {
    listScroller.scrollToBottom(
      animated: animated,
      stopIfUserDragging: true,
      onlyIf: {
        following && !scrollState.dragging && (!requireIdle || scrollState.phase == .idle)
      },
      resolveTarget: { bottomScrollTarget() }
    )
  }

  private func scrollToEntry(_ entryId: String, animated: Bool) {
    listScroller.scrollToRow(
      position: .top,
      animated: animated,
      stopIfUserDragging: false,
      resolveTarget: { entryScrollTarget(entryId) }
    )
  }

  /// Keeps the end in view, paced so streaming updates do not restart the scroll on every chunk.
  private func follow() {
    if reduceMotion {
      scrollToEnd(animated: false)
      return
    }
    followPace.run {
      guard following, !scrollState.dragging else { return }
      scrollToEnd(animated: true)
    }
  }

  private func jump() {
    following = true
    newBelow = false
    revealTask?.cancel()
    // 暂缓流式自动跟随，避免运行态输出在跳底动画刚起步时抢占打断滚动收敛。
    followPace.pause(for: .milliseconds(450))
    listScroller.scrollToBottom(
      animated: !reduceMotion,
      stopIfUserDragging: false,
      settle: true,
      onlyIf: { following },
      resolveTarget: { bottomScrollTarget() }
    )
  }

  private func jumpState(_ thread: ThreadState) -> JumpState {
    let status = thread.session.status
    if status == .failed || Self.endsInError(model.entries) { return .failed }
    if status == .awaitingPermission { return .waiting }
    if thread.session.isActivelyRunning { return .running }
    return newBelow ? .newBelow : .idle
  }

  private static func endsInError(_ entries: [ThreadEntry]) -> Bool {
    guard case .notice(let notice) = entries.last else { return false }
    return notice.severity == .error
  }

  /// The connection just came back, which the capsule says for a moment.
  @State private var backOnline = false

  private var reconnecting: Bool { model.host.state == .reconnecting || model.host.state == .connecting }

  /// Only earlier entries came, put before the ones there.
  private static func olderOnly(_ old: EntriesMark, _ new: EntriesMark) -> Bool {
    new.count > old.count && new.edits == old.edits
  }

  static let firstDrawn = 20
  static let moreDrawn = 30

  private func drawnStart(_ items: [ConversationItem]) -> Int {
    let latest = max(0, items.count - Self.firstDrawn)
    guard windowGeneration == model.threadGeneration, let hiddenAbove else { return latest }
    return min(hiddenAbove, items.count)
  }

  /// A thread that changed keeps the items drawn, plus those after them; one replaced or started
  /// over shows its latest few again.
  private func keepWindow(_ old: EntriesMark, _ new: EntriesMark) {
    if windowGeneration != model.threadGeneration || new.count < old.count {
      windowGeneration = model.threadGeneration
      hiddenAbove = nil
      keptTop = nil
    } else if hiddenAbove == nil {
      hiddenAbove = max(0, old.rows - Self.firstDrawn)
    }
  }

  /// When a message of the user's was sent, once it has been read.
  private func messageTime(_ entryId: String) -> Double? {
    if case .user(let user) = model.thread?.byId[entryId] { user.at } else { nil }
  }

  /// Shows a message the outline's thumb passes, at once and only from what has been read; the one
  /// it is let go on is revealed in full.
  private func scrub(to entryId: String) {
    followPace.cancel()
    revealTask?.cancel()
    model.makeWaitingRows()
    let items = model.items
    guard let index = items.firstIndex(where: { $0.id == entryId }) else { return }
    following = false
    track.setFollowing(false)
    track.anchor(on: entryId)
    if index < drawnStart(items) {
      windowGeneration = model.threadGeneration
      hiddenAbove = index
    }
    scrollToEntry(entryId, animated: false)
  }

  /// Reveals a message, reading back to its turn in one page first when its position is known.
  private func reveal(_ entryId: String, at pos: Int? = nil) {
    followPace.cancel()
    revealTask?.cancel()
    // Stop following before loading earlier pages so prepended items never snap the list back to the end.
    following = false
    track.setFollowing(false)
    track.anchor(on: entryId)
    revealTask = Task {
      // Wait briefly if a top-of-list earlier-page load is already in flight so loadThrough/loadOlder can run.
      var waited = 0
      while model.loadingOlder, waited < 20 {
        try? await Task.sleep(for: .milliseconds(50))
        guard !Task.isCancelled else { return }
        waited += 1
      }
      if let pos, model.thread?.byId[entryId] == nil { _ = await model.loadThrough(pos) }
      while model.thread?.byId[entryId] == nil, model.older != nil {
        guard !Task.isCancelled else { return }
        guard await model.loadOlder() else { break }
      }
      guard !Task.isCancelled, model.thread != nil else { return }
      model.makeWaitingRows()
      let items = model.items
      guard let index = items.firstIndex(where: { $0.id == entryId }) else { return }
      windowGeneration = model.threadGeneration
      if index < drawnStart(items) { hiddenAbove = index }
      following = false
      track.setFollowing(false)
      track.anchor(on: entryId)
      try? await Task.sleep(for: .milliseconds(60))
      guard !Task.isCancelled else { return }
      scrollToEntry(entryId, animated: !reduceMotion)
      // The rows above it size themselves as they come in, which can move it; once more after.
      try? await Task.sleep(for: .milliseconds(350))
      guard !Task.isCancelled else { return }
      scrollToEntry(entryId, animated: false)
      track.anchor(on: entryId)
    }
  }

  private func askEarlier() {
    wantsEarlier = true
    if scrollState.phase == .idle { drawEarlier() }
  }

  /// Draws earlier items above those drawn, after reading the host's earlier page once none is
  /// left here, and keeps the item that was on top where it was.
  private func drawEarlier() {
    wantsEarlier = false
    guard model.thread != nil, keptTop == nil, !model.loadingOlder else { return }
    model.makeWaitingRows()
    let items = model.items
    let start = drawnStart(items)
    windowGeneration = model.threadGeneration
    if start > 0 {
      if items.indices.contains(start) {
        keptTop = items[start].id
      }
      hiddenAbove = max(0, min(start, items.count) - Self.moreDrawn)
      return
    }
    guard model.older != nil else { return }
    // The first item may take in the page's last steps and change its id; the next one keeps it.
    keptTop = items.first { if case .work = $0 { false } else { true } }?.id
    let generation = model.threadGeneration
    Task {
      guard await model.loadOlder(), model.threadGeneration == generation, model.thread != nil else {
        keptTop = nil
        return
      }
      let added = model.items.count - items.count
      hiddenAbove = max(0, added - Self.moreDrawn)
      if added <= 0 { keptTop = nil }
    }
  }

  /// Whether the user's own message just arrived at the end of the thread.
  private static func sentByUser(_ old: EntriesMark, _ new: EntriesMark) -> Bool {
    new.count > old.count && new.lastIsUser
  }

  private var projectPath: String? { summary?.projectPath ?? model.session?.projectPath }

  // MARK: The panel

  private func toggle(_ next: BarMenu) {
    planOpen = false
    // The keyboard would cover the menu's lower rows.
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.3, dampingFraction: 0.82)) {
      menu = menu == next ? nil : next
    }
  }

  private func closeMenu() {
    withAnimation(.easeOut(duration: 0.15)) { menu = nil }
  }

  /// The panel button; on iPad toggles Column 3 Workbench, on iPhone opens `SessionWorkbenchSheet`.
  /// A long press opens the part last used.
  private var panelButton: some View {
    Button {
      if let tabletWorkbench {
        planOpen = false
        menu = nil
        tabletWorkbench.toggle()
      } else {
        planOpen = false
        menu = nil
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        workbenchSheetOpen = true
      }
    } label: {
      PanelButtonLabel(dot: panelSummary.hasNew, sidebar: tabletWorkbench != nil)
    }
    .simultaneousGesture(
      LongPressGesture(minimumDuration: 0.5).onEnded { _ in openLastPart() }
    )
    .accessibilityLabel("Workbench")
    .accessibilityAction(named: Text("Open the last part used")) { openLastPart() }
  }

  /// The panel's parts, each with what it holds now at the end of its row, then the session's own
  /// views. Terminals and devices only where the owner allows terminals on devices or the host runs
  /// devices. A row pushes its page.
  private func panelMenu(maxHeight: CGFloat?) -> some View {
    MenuCard(maxHeight: maxHeight) {
      ForEach(panels) { item in
        if item == .board || (item == .subSessions && !panels.contains(.board)) { MenuRule() }
        MenuButton(title: Text(item.title)) {
          menu = nil
          open(item)
        } lead: {
          Image(icon: item.icon).font(Typography.icon(19))
        } trail: {
          panelValue(item)
        }
        .accessibilityValue(Text(verbatim: panelDetail(item) ?? ""))
      }
      MenuRule()
      if model.session?.sideChat != nil {
        sessionView(Text("Side chat"), .sideChat) { model.sideChatOpen = true }
      }
      sessionView(Text("Find in session"), .search) { model.finding = true }
      sessionView(Text("Session info"), .info) { model.infoOpen = true }
    }
    .task {
      // The surfaces row names what runs, so terminals and browser tabs are read before opening.
      if let terminals = TerminalsModel.of(model.host), !terminals.loaded { await terminals.reload() }
      _ = await model.host.refreshBrowserTabs(for: model.id)
    }
  }

  private func sessionView(_ title: Text, _ icon: ImageResource, action: @escaping () -> Void) -> some View {
    MenuButton(title: title) {
      menu = nil
      action()
    } lead: {
      Image(icon: icon).font(Typography.icon(19))
    }
  }

  private func openLastPart() {
    guard let last = SessionPanel.lastUsed(on: model.host.id), panels.contains(last) else { return }
    open(last)
  }

  private func open(_ item: SessionPanel) {
    openWorkbench(item.workbenchPanel)
  }

  private func openWorkbench(_ panel: WorkbenchPanel) {
    panelSummary.opened(panel)
    if let legacy = panel.legacyPanel { legacy.remember(on: model.host.id) }
    if let tabletWorkbench {
      tabletWorkbench.open(panel)
    } else {
      app.open(.workbenchPanel(ref, panel))
    }
  }

  private var panels: [SessionPanel] {
    SessionPanel.allCases.filter { item in
      switch item {
      case .surfaces:
        model.host.terminalAllowed
          || devices?.shows(for: model.id) == true
          || !model.host.browserTabs.tabs(for: model.id).isEmpty
      case .subSessions: model.session?.origin != .subagent
      default: true
      }
    }
  }

  /// What a part holds, at the end of its row.
  @ViewBuilder private func panelValue(_ item: SessionPanel) -> some View {
    if item == .subSessions {
      SubSessionsPanelValue(host: model.host, sessionId: model.id)
    } else if item == .changes, panelSummary.insertions + panelSummary.deletions > 0 {
      HStack(spacing: 6) {
        Text(verbatim: "+\(panelSummary.insertions)").foregroundStyle(Palette.ok)
        Text(verbatim: "\u{2212}\(panelSummary.deletions)").foregroundStyle(Palette.dangerStrong)
      }
      .font(Typography.scaled(13, relativeTo: .footnote).monospacedDigit())
    } else if let detail = panelDetail(item) {
      Text(verbatim: detail).font(Typography.scaled(13.5, relativeTo: .footnote)).lineLimit(1)
    }
  }

  /// The session's terminals by what they run, the busy one first, its devices, and its active browser tab.
  private var surfaceNames: [String] {
    let terminals = TerminalsModel.of(model.host)?.terminals(of: model.id) ?? []
    let running = terminals.filter(\.busy) + terminals.filter { !$0.busy }
    var names = running.prefix(1).map { TerminalsModel.of(model.host)?.name($0) ?? $0.name }
    names += devices?.devices(of: model.id).prefix(1).map(\.name) ?? []
    let tabs = model.host.browserTabs.tabs(for: model.id)
    if let tab = tabs.first(where: \.active) ?? tabs.first {
      names.append(tab.displayName)
    }
    return names
  }

  private func panelDetail(_ item: SessionPanel) -> String? {
    switch item {
    case .files, .requests:
      return nil
    case .changes:
      guard let count = panelSummary.changedFiles else { return nil }
      if count == 0 { return String(localized: "No changes") }
      // Git counts no lines for an untracked file, so those show as the number of files.
      if panelSummary.insertions + panelSummary.deletions == 0 { return count.formatted() }
      return "+\(panelSummary.insertions) \u{2212}\(panelSummary.deletions)"
    case .artifacts:
      let count = [panelSummary.sessionArtifacts, panelSummary.artifacts].compactMap(\.self).first { $0 > 0 }
      return count?.formatted()
    case .surfaces:
      let names = surfaceNames
      return names.isEmpty ? nil : names.joined(separator: " \u{00B7} ")
    case .board:
      let running = BoardPage.running(model.host, session: model)
      return running > 0 ? String(localized: "\(running) running") : nil
    case .subSessions:
      return SubSessionsPanelValue.detail(model.host, sessionId: model.id)
    }
  }

  // MARK: The title and the session menu

  /// Active side vertical bar edge on compact outer displays, resolved from iOS 27.1+ environment
  /// traits when available or strongly asymmetric horizontal safe-area insets otherwise.
  private var verticalBarEdge: SessionVerticalBarEdge? {
    SessionViewportLayout.resolveVerticalBarEdge(
      systemEdge: systemVerticalBarEdge,
      leadingSafeArea: viewportMeasurement.leadingSafeArea,
      trailingSafeArea: viewportMeasurement.trailingSafeArea,
      inSplitLayout: inSplitLayout
    )
  }

  /// True when the compact outer-display side vertical bar is active on a regular session screen.
  private var showsVerticalRail: Bool {
    verticalBarEdge != nil && botHeader == nil
  }

  /// True when the session menu can be presented (excludes sub-agent threads without session actions).
  private var canShowSessionMenu: Bool {
    summary != nil && model.session?.origin != .subagent
  }

  /// Opens a Workbench panel directly from the vertical rail, clearing open menus and keyboard focus.
  private func openVerticalBarPanel(_ panel: WorkbenchPanel) {
    planOpen = false
    menu = nil
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    openWorkbench(panel)
  }

  /// Vertical-bar-only toolbar controls filling the outer-display side rail with individual circular
  /// buttons: a session menu trigger (replacing the hidden `.principal` title), direct Changes and
  /// Artifacts shortcuts, and a thumb-reach jump-to-latest control at the bottom.
  @ToolbarContentBuilder
  private var verticalRailToolbarContent: some ToolbarContent {
    if canShowSessionMenu {
      KettuToolbarSpacer(placement: .topBarTrailing)
      ToolbarItem(placement: .topBarTrailing) {
        Button {
          toggle(.session)
        } label: {
          Image(icon: .info)
        }
        .accessibilityLabel("Session menu")
      }
    }
    ToolbarItem(placement: .bottomBar) {
      Button {
        openVerticalBarPanel(.changes)
      } label: {
        VerticalBarPanelIcon(icon: .gitCompare, dot: panelSummary.hasNewChanges)
      }
      .accessibilityLabel("Changes")
    }
    KettuToolbarSpacer(placement: .bottomBar)
    ToolbarItem(placement: .bottomBar) {
      Button {
        openVerticalBarPanel(.artifacts)
      } label: {
        VerticalBarPanelIcon(icon: .artifacts, dot: panelSummary.hasNewArtifacts)
      }
      .accessibilityLabel("Artifacts")
    }
    if let thread = model.thread {
      KettuToolbarSpacer(placement: .bottomBar)
      ToolbarItem(placement: .bottomBar) {
        Button(action: jump) {
          VerticalBarJumpIcon(state: jumpState(thread), highlighted: farFromEnd || newBelow)
        }
        .accessibilityLabel("Jump to the latest")
      }
    }
  }

  /// Extra trailing clearance keeping the outline scrubber clear of a right-edge vertical bar.
  private var outlineTrailingClearance: CGFloat {
    CGFloat(SessionViewportLayout.outlineTrailingInset(verticalBarEdge: verticalBarEdge))
  }

  /// Leading inset for right-aligned user bubbles, preserving 59 pt on standard screens and
  /// scaling smoothly on narrower outer displays.
  private var userBubbleLeadingInset: CGFloat {
    CGFloat(SessionViewportLayout.userBubbleLeadingInset(containerWidth: viewportMeasurement.width))
  }

  /// 计划气泡宽度：常规屏保持 326 pt，窄外屏按安全边距自动收窄避免越界。
  private var planPopoverWidth: CGFloat {
    CGFloat(
      SessionViewportLayout.floatingCardWidth(
        preferred: 326,
        containerWidth: viewportMeasurement.width,
        horizontalMargin: 20
      )
    )
  }

  /// The title's room: bounded to the measured safe width and adapted for horizontal vs vertical bars.
  private var titleWidth: CGFloat {
    CGFloat(
      SessionViewportLayout.titleWidth(
        containerWidth: viewportMeasurement.width,
        hasBackButton: hasBackButton,
        hasWaitingBadge: waitingElsewhere > 0,
        verticalBarEdge: verticalBarEdge
      )
    )
  }

  /// The session a sub-session is under; a sub-agent's page names its own.
  private var parent: SessionSummary? {
    (summary?.parentId ?? model.session?.parentId).flatMap { model.host.summary($0) }
  }

  private var displayTitle: String {
    sessionTitle(summary: summary, session: model.session) ?? String(localized: "New session")
  }

  /// 无分支/PR 时用于双行标题副行的项目名与图标（过滤 scratch 临时目录）。
  private var titleProject: (name: String, icon: ProjectIcon?)? {
    guard summary?.scratch != true, let path = projectPath, !path.isEmpty else { return nil }
    let name = model.host.projectName(path)
    guard !name.isEmpty else { return nil }
    return (name: name, icon: model.host.projectIcon(path))
  }

  @ViewBuilder private var titleItem: some View {
    let project = titleProject
    let hostName = model.host.displayName.isEmpty ? nil : model.host.displayName
    if renaming {
      TextField("Title", text: $newTitle)
        .font(.headline)
        .multilineTextAlignment(.center)
        .foregroundStyle(Palette.ink)
        .focused($titleFocused)
        .submitLabel(.done)
        .onSubmit(finishRename)
        .onChange(of: titleFocused) { _, focused in
          if !focused { finishRename() }
        }
        .frame(maxWidth: titleWidth)
        .task {
          // Focus waits for the menu to finish closing, or the keyboard does not come up.
          try? await Task.sleep(for: .milliseconds(400))
          titleFocused = true
        }
    } else if isStep {
      Button {
        toggle(.session)
      } label: {
        StepTitleLabel(
          title: step?.stepName ?? displayTitle,
          branch: step?.summary?.branch ?? summary?.branch,
          projectName: project?.name,
          projectIcon: project?.icon,
          hostName: hostName,
          hostInfo: model.host.info
        )
        .frame(maxWidth: titleWidth)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityHint("Opens the session menu")
    } else if model.session?.origin == .subagent {
      SessionTitleLabel(
        title: displayTitle, branch: nil, pr: nil,
        subagentOf: model.session?.parentId.flatMap { model.host.summary($0)?.title }
          ?? String(localized: "its session")
      )
      .frame(maxWidth: titleWidth)
    } else {
      Button {
        toggle(.session)
      } label: {
        SessionTitleLabel(
          title: displayTitle, branch: summary?.branch, pr: summary?.pr,
          projectName: project?.name, projectIcon: project?.icon,
          hostName: hostName, hostInfo: model.host.info,
          subSessionOf: parent?.shownTitle,
          connecting: model.host.signal.isBusy || backOnline ? model.host : nil, back: backOnline,
          openOn: (viewers?.count ?? 0) + 1,
          hideViewersInSubtitle: showsAlsoOpenPill,
          showViewers: { toggle(.viewers) }
        )
        .frame(maxWidth: titleWidth)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityHint("Opens the session menu")
    }
  }

  private func startRename() {
    newTitle = summary?.title ?? model.session?.title ?? ""
    if verticalBarEdge != nil {
      // The `.principal` title field is hidden in vertical-bar mode, so rename through a modal alert.
      renameAlertOpen = true
    } else {
      renaming = true
    }
  }

  /// Saves the title typed in the bar; an empty one goes back to the agent's own.
  private func finishRename() {
    guard renaming else { return }
    renaming = false
    titleFocused = false
    commitRename()
  }

  /// Applies `newTitle` to the session when it changed; an empty string restores the agent's own title.
  private func commitRename() {
    let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed != (summary?.title ?? "") { model.rename(trimmed) }
  }

  /// 解析会话菜单顶部直达的所属项目（或无项目页）；已归档或已移除项目不展示入口。
  private func menuProjectTarget(for summary: SessionSummary) -> (name: String, path: String?)? {
    if summary.scratch {
      return (name: String(localized: "No project"), path: nil)
    }
    guard
      let active = model.host.projects.first(where: { $0.path == summary.projectPath && $0.archivedAt == nil })
    else { return nil }
    return (name: active.name, path: active.path)
  }

  /// What a turn needs now: Retry once it failed.
  private var canRetry: Bool {
    guard let session = model.session, !session.status.isRunning, model.host.state.isConnected else { return false }
    return session.status == .failed || session.error != nil || Self.endsInError(model.entries)
  }

  /// The session's menu, right under its title: what is needed now in its own group, Delete last
  /// in red.
  private func sessionMenu(_ summary: SessionSummary, maxHeight: CGFloat?, width: CGFloat = 286) -> some View {
    let muted = NotificationsModel.shared.states[model.host.id]?.choices.muted.contains(summary.id)
    func row(_ title: Text, _ icon: ImageResource, tint: Color? = nil, action: @escaping () -> Void) -> some View {
      MenuButton(title: title, tint: tint) {
        menu = nil
        action()
      } lead: {
        Image(icon: icon).font(Typography.icon(18))
          .foregroundStyle(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
      }
    }
    // A step's session goes with its task: no pin, archive or delete of its own.
    let task = step?.summary
    let botTarget: BotRef? = {
      guard summary.isBotWork, let botId = summary.bot?.botId else { return nil }
      let homeId = summary.bot?.homeHostId ?? model.host.id
      guard app.host(homeId)?.bot(botId) != nil else { return nil }
      return BotRef(hostId: homeId, botId: botId)
    }()
    let projectTarget =
      (task == nil && !summary.isBotWork && summary.origin != .botMain && summary.origin != .routine)
      ? menuProjectTarget(for: summary) : nil
    let parentRef = parent.map { SessionRef(hostId: model.host.id, sessionId: $0.id) }
    return MenuCard(maxHeight: maxHeight) {
      if let session = model.session {
        menuHeader(session)
        MenuRule()
      }
      if let task {
        row(Text("Open \(task.title)"), .flowchart) { openTask(task.id) }
        MenuRule()
      } else if summary.isBotWork {
        if let botTarget {
          row(Text("Open Bot chat"), .bot) {
            if !inSplitLayout, app.isDirectlyBelowCurrent(.bot(botTarget)) {
              dismiss()
            } else {
              app.open(botTarget)
            }
          }
        }
        row(Text("Move to regular session"), .unlink) {
          Task {
            let ok = await model.host.detachBotSession(summary.id)
            if ok {
              toast = MarketToast(text: String(localized: "Moved to regular sessions"), ok: true)
            }
          }
        }
        MenuRule()
      } else if parent != nil || projectTarget != nil {
        if let parent, let parentRef {
          row(Text("Back to \(parent.shownTitle)"), .back) {
            if !inSplitLayout, app.isDirectlyBelowCurrent(.session(parentRef)) {
              dismiss()
            } else {
              app.open(.session(parentRef))
            }
          }
        }
        if let projectTarget {
          row(Text("Open \(projectTarget.name)"), .folder) {
            openProject(path: projectTarget.path)
          }
        }
        MenuRule()
      }
      row(Text("Find in session"), .search) { model.finding = true }
      MenuButton(title: Text("Outline")) {
        menu = nil
        outlineSheetOpen = true
      } lead: {
        Image(icon: .outline).font(Typography.icon(18)).foregroundStyle(.secondary)
      } trail: {
        if !outline.rows.isEmpty {
          Text(outline.rows.count, format: .number)
        }
      }
      if supportsNativeBranches {
        MenuButton(title: Text("Branches")) {
          menu = nil
          branchesSheetOpen = true
        } lead: {
          Image(icon: .branch).font(Typography.icon(18)).foregroundStyle(.secondary)
        } trail: {
          if let nativeBranchCount, nativeBranchCount > 0 {
            Text(nativeBranchCount, format: .number)
          }
        }
      }
      if model.session?.sideChat != nil {
        row(Text("Side chat"), .sideChat) { model.sideChatOpen = true }
      }
      row(Text("Session info"), .info) { model.infoOpen = true }
      MenuRule()
      row(Text("Rename…"), .edit, action: startRename)
      // The computer pins and archives only top-level sessions; a sub-session goes with its parent.
      if !isStep, summary.parentId == nil {
        row(summary.pinnedAt == nil ? Text("Pin") : Text("Unpin"), summary.pinnedAt == nil ? .pin : .unpin) {
          model.host.pin(summary.id, summary.pinnedAt == nil)
        }
      }
      if canFork(summary) {
        row(Text("Fork"), .gitFork) {
          forkChoice = ForkChoiceTarget(entryId: nil)
        }
      }
      row(Text("New sub-session"), .subsession) { app.open(.newSubSession(ref)) }
      row(Text("Continue on another computer…"), .swap) {
        delegateSheetOpen = true
      }
      row(Text("Export conversation…"), .share) {
        exportSheetOpen = true
      }
      row(summary.attention == .unread ? Text("Mark as read") : Text("Mark as unread"), .circle) {
        model.host.markUnread(summary.id, summary.attention != .unread)
      }
      if let muted {
        row(muted ? Text("Unmute") : Text("Mute"), muted ? .bell : .bellOff) {
          Task { try? await NotificationsModel.shared.setMuted(!muted, session: summary.id, on: model.host) }
        }
      }
      let prs = summary.menuPullRequests
      if prs.count > 1 {
        MenuButton(title: Text("Pull requests")) {
          withAnimation(.easeOut(duration: 0.15)) { menuPullRequests = true }
        } lead: {
          MenuIcon(.pr)
        } trail: {
          Text(prs.count, format: .number)
          Image(icon: .chevronRight).font(Typography.icon(15)).foregroundStyle(.tertiary)
        }
      } else if let pr = prs.first {
        row(Text("Open pull request #\(pr.number)"), .pr) {
          pullRequest = PullRequestTarget(url: pr.url)
        }
      }
      if model.session?.status.isRunning == true {
        row(Text("Stop"), .stop, action: model.stop)
      }
      if canRetry {
        row(Text("Retry"), .refresh, action: model.retry)
      }
      MenuRule()
      if let resume = ResumeCommand.of(summary) {
        row(Text("Copy resume command"), .copy) {
          UIPasteboard.general.string = resume
          toast = MarketToast(text: String(localized: "Copied the resume command"), ok: true)
        }
      }
      row(Text("Copy session ID"), .copy) {
        UIPasteboard.general.string = summary.id
        toast = MarketToast(text: String(localized: "Copied the session ID"), ok: true)
      }
      if !isStep {
        if summary.parentId == nil, summary.worktree?.canRemove == true {
          row(Text("Remove worktree…"), .folderRemove) { removingWorktree = summary }
        }
        if summary.parentId == nil {
          row(Text("Archive"), .archive) {
            app.archive(model.host, summary)
            goBack()
          }
        }
        row(Text("Delete…"), .trash, tint: Palette.dangerStrong) { deleting = true }
      }
    }
    .frame(width: width)
  }

  /// The session's agent, its model and how much of the context it holds, over the menu.
  private func menuHeader(_ session: SessionView) -> some View {
    let model = session.config.first { $0.category == .model }?.valueName
    let used = session.usage.map { UsageText.tokens($0.used) }
    return HStack(spacing: 11) {
      AgentMark(session.agentId, size: 18)
        .frame(width: 28, height: 28)
        .background { Color.clear.raised(.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous)) }
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: self.model.host.agentName(session.agentId))
          .font(.system(size: 15, weight: .medium)).foregroundStyle(Palette.ink)
        let line = [model, used.map { String(localized: "\($0) tokens") }].compactMap(\.self)
        if !line.isEmpty {
          Text(verbatim: line.joined(separator: " · ")).font(.system(size: 12)).foregroundStyle(Palette.ink3)
        }
      }
      .lineLimit(1)
    }
    .padding(.horizontal, 10)
    .padding(.top, 6)
    .padding(.bottom, 8)
    .accessibilityElement(children: .combine)
  }

  /// Whether the agent forks a whole session; a host that does not say keeps Fork, as before.
  private func canFork(_ summary: SessionSummary) -> Bool {
    model.host.agents.first { $0.id == summary.agentId }?.capabilities?.forkSession != false
  }
}

/// A menu that opens from the session's bar.
private enum BarMenu {
  case session, panel, viewers
}

/// Runs one eased scroll to the end at a time: output that comes while one runs is caught up when
/// it ends, so a reply being written does not restart the ease with every update.
private final class FollowPace {
  static let ease = 0.16
  private var until = ContinuousClock.now
  private var waiting = false
  private var pendingStep: (() -> Void)?
  private var task: Task<Void, Never>?

  isolated deinit {
    task?.cancel()
    task = nil
  }

  func run(_ step: @escaping () -> Void) {
    let now = ContinuousClock.now
    guard now >= until else {
      pendingStep = step
      guard !waiting else { return }
      waiting = true
      let at = until
      task?.cancel()
      task = Task { @MainActor [weak self] in
        try? await Task.sleep(until: at, clock: .continuous)
        guard let self, !Task.isCancelled else { return }
        self.waiting = false
        self.task = nil
        guard let next = self.pendingStep else { return }
        self.pendingStep = nil
        self.run(next)
      }
      return
    }
    until = now + .seconds(Self.ease)
    step()
  }

  func cancel() {
    waiting = false
    pendingStep = nil
    task?.cancel()
    task = nil
  }

  /// 取消当前待发跟随并将下一次允许触发的时间推迟指定时长，避免流式输出打断主动跳底动画。
  func pause(for duration: Duration) {
    cancel()
    until = ContinuousClock.now + duration
  }
}

/// The session menu's Delete, which asks first and closes the session once it is gone.
private struct DeleteFromTitle: ViewModifier {
  @Binding var isPresented: Bool
  let host: HostModel
  let summary: SessionSummary?
  let deleted: () -> Void

  func body(content: Content) -> some View {
    if let summary {
      content.deleteSessionAlert(isPresented: $isPresented, host: host, summary: summary, deleted: deleted)
    } else {
      content
    }
  }
}

/// Whether the view is in a window, which on iPhone is whether it is on screen. SwiftUI's
/// `onDisappear` is not that: from the second session pushed from the list on, it runs for the new
/// screen right after its `onAppear`, while the screen stays in front. While the view lives, in
/// front or under a screen pushed over it, it holds the session's thread, so going back finds the
/// thread where it was left.
private struct WindowPresence: UIViewRepresentable {
  let app: AppModel
  let screen: UUID
  let model: SessionModel
  let changed: (Bool) -> Void

  func makeUIView(context: Context) -> PresenceView {
    let view = PresenceView()
    view.isUserInteractionEnabled = false
    view.app = app
    view.screen = screen
    view.changed = changed
    view.hold(model)
    return view
  }

  func updateUIView(_ view: PresenceView, context: Context) {
    view.app = app
    view.screen = screen
    view.changed = changed
    view.hold(model)
  }

  final class PresenceView: UIView {
    weak var app: AppModel?
    var screen: UUID?
    var changed: ((Bool) -> Void)?
    private var inWindow = false
    private var reportedInWindow = false
    private var pendingVisibility: Task<Void, Never>?
    private var held: SessionModel?

    func hold(_ model: SessionModel) {
      guard held !== model else { return }
      let previous = held
      held = model
      model.screenMade()
      if let previous {
        Task { @MainActor in previous.screenGone() }
      }
    }

    isolated deinit {
      pendingVisibility?.cancel()
      pendingVisibility = nil
      // Perform teardown asynchronously with Sendable references so deallocation never touches
      // SwiftUI `@State` or triggers re-entrant AttributeGraph updates.
      if reportedInWindow {
        reportedInWindow = false
        let app = app
        let screen = screen
        let model = held
        Task { @MainActor in
          if let screen {
            app?.sessionUnfocused(screen)
            model?.disappear(screen)
          }
          AudioPlayback.shared.stop()
        }
      }
      if let previous = held {
        held = nil
        Task { @MainActor in previous.screenGone() }
      }
    }

    override func didMoveToWindow() {
      super.didMoveToWindow()
      let next = window != nil
      guard next != inWindow else { return }
      inWindow = next
      pendingVisibility?.cancel()
      // Defer state mutations out of UIKit's window-transition and SwiftUI's UpdateCycle pass
      // to avoid re-entrant AttributeGraph updates during rapid session switches.
      pendingVisibility = Task { @MainActor [weak self] in
        guard let self, !Task.isCancelled else { return }
        guard self.inWindow == next, self.reportedInWindow != next else { return }
        self.reportedInWindow = next
        self.changed?(next)
      }
    }
  }
}

/// The outline's list over the thread. A view of its own, so the message being read, which changes
/// as the thread scrolls, redraws the list only while it is open and never the session screen.
private struct OutlineListLayer: View {
  let rows: [OutlineRow]
  let track: OutlineTrack
  /// The height the list opens at, level with the bar's thumb.
  let anchorY: CGFloat
  /// Extra trailing clearance when a vertical bar occupies the trailing display edge.
  var trailingClearance: CGFloat = 0
  @Binding var open: Bool
  let time: (String) -> Double?
  let pick: (String) -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    GeometryReader { geometry in
      let containerWidth = GeometrySafety.nonNegativeFinite(geometry.size.width)
      let containerHeight = GeometrySafety.nonNegativeFinite(geometry.size.height)
      let safeAnchorY = GeometrySafety.finite(anchorY)
      ZStack(alignment: .topTrailing) {
        if open {
          // A session opens at its latest message, until scrolling says otherwise.
          let current = track.position()?.entryId ?? rows.last?.entryId
          let index = rows.firstIndex { $0.entryId == current } ?? max(0, rows.count - 1)
          let maxHeight = min(
            OutlineList.tallest,
            max(OutlineList.rowHeight + OutlineList.inset * 2, containerHeight - 16)
          )
          let listTrailing = 22 + GeometrySafety.nonNegativeFinite(trailingClearance)
          let listWidth = CGFloat(
            SessionViewportLayout.outlineListWidth(
              containerWidth: Double(containerWidth),
              trailingInset: Double(listTrailing)
            )
          )
          let height = OutlineList.height(rows.count, maxHeight: maxHeight)
          // A list that scrolls puts its current row in the middle.
          let row =
            height >= maxHeight
            ? height / 2 : OutlineList.inset + (CGFloat(index) + 0.5) * OutlineList.rowHeight
          let top = GeometrySafety.clamped(safeAnchorY - row, min: 8, max: max(8, containerHeight - height - 8))
          let anchor = UnitPoint(x: 1, y: GeometrySafety.clamped((safeAnchorY - top) / max(1, height), min: 0, max: 1))
          Color.clear.contentShape(Rectangle()).onTapGesture { open = false }
            .accessibilityHidden(true)
          OutlineList(rows: rows, reading: current, time: time, pick: pick, maxHeight: maxHeight, width: listWidth)
            .padding(.trailing, listTrailing)
            .padding(.top, top)
            .transition(reduceMotion ? .opacity : .scale(scale: 0.12, anchor: anchor).combined(with: .opacity))
        }
      }
      .frame(width: containerWidth, height: containerHeight, alignment: .topTrailing)
    }
  }
}

// MARK: - SessionScreen modifier groups
// Concrete, non-generic ViewModifiers keep Swift's mangled generic depth bounded so instantiating
// `SessionScreen.body` never overflows the main-thread stack in `TypeDecoder::decodeMangledType`.

/// Viewport measurements, system bar visibility, and edge-pop support for `SessionScreen`.
private struct SessionViewportChromeModifier: ViewModifier {
  @Binding var viewportMeasurement: SessionViewportMeasurement
  @Binding var viewportHeight: CGFloat
  @Binding var systemVerticalBarEdge: SessionVerticalBarEdge?
  let keyboard: KeyboardInsetObserver
  let showsBadgedBackButton: Bool
  let showsVerticalBottomBar: Bool
  let allowInteractivePop: Bool

  func body(content: Content) -> some View {
    content
      .background {
        Palette.app
        ThemeBackgroundLayer(region: .thread, fallbackRegion: .window)
      }
      .onGeometryChange(for: SessionViewportMeasurement.self) { proxy in
        SessionViewportMeasurement(
          width: Double(proxy.size.width),
          leadingSafeArea: Double(proxy.safeAreaInsets.leading),
          trailingSafeArea: Double(proxy.safeAreaInsets.trailing)
        )
      } action: { next in
        if viewportMeasurement.differsMeaningfully(from: next) {
          viewportMeasurement = next
          keyboard.scheduleReconcile(delayMilliseconds: 60)
        }
      }
      .onGeometryChange(for: CGFloat.self) { proxy in
        GeometrySafety.nonNegativeFinite(proxy.size.height)
      } action: { height in
        if GeometrySafety.valueChangedMeaningfully(from: viewportHeight, to: height) {
          viewportHeight = height
        }
      }
      .kettuOnVerticalBarEdgeChange { edge in
        if systemVerticalBarEdge != edge {
          systemVerticalBarEdge = edge
          keyboard.scheduleReconcile(delayMilliseconds: 60)
        }
      }
      .toolbarVisibility(.hidden, for: .tabBar)
      .toolbarVisibility(.visible, for: .navigationBar)
      .toolbarVisibility(showsVerticalBottomBar ? .visible : .hidden, for: .bottomBar)
      .navigationBarBackButtonHidden(showsBadgedBackButton)
      .background {
        InteractivePopEnabler(enabled: showsBadgedBackButton, allowPop: allowInteractivePop)
          .frame(width: 0, height: 0)
          .accessibilityHidden(true)
      }
  }
}

/// Floating bar menus (session, viewers, panel) and flashed status pill overlays.
private struct SessionMenusOverlayModifier: ViewModifier {
  @Binding var menu: BarMenu?
  @Binding var menuPullRequests: Bool
  @Binding var pullRequest: PullRequestTarget?
  let model: SessionModel
  let summary: SessionSummary?
  let viewers: [SessionViewer]?
  let panelSummary: PanelSummary
  let reduceMotion: Bool
  let closeMenu: () -> Void
  let openChanges: () -> Void
  let makeSessionMenu: (SessionSummary, CGFloat?, CGFloat) -> AnyView
  let makePanelMenu: (CGFloat?) -> AnyView

  func body(content: Content) -> some View {
    content
      .allowsHitTesting(menu == nil)
      .overlay {
        // A tap or drag outside an open menu closes it and does not reach what is under it.
        if menu != nil {
          Color.black.opacity(0.001).ignoresSafeArea()
            .onTapGesture(perform: closeMenu)
            .simultaneousGesture(DragGesture(minimumDistance: 6).onChanged { _ in closeMenu() })
            .accessibilityHidden(true)
        }
      }
      .overlay(alignment: .top) {
        if menu == .session, let summary {
          GeometryReader { geometry in
            let maxHeight = FloatingMenuLayout.maxHeightBelow(
              containerHeight: geometry.size.height,
              topOffset: 2
            )
            let prWidth = CGFloat(
              SessionViewportLayout.floatingCardWidth(
                preferred: 260,
                containerWidth: Double(geometry.size.width)
              )
            )
            let menuWidth = CGFloat(
              SessionViewportLayout.floatingCardWidth(
                preferred: 286,
                containerWidth: Double(geometry.size.width)
              )
            )
            Group {
              if menuPullRequests {
                PullRequestsMenu(prs: summary.menuPullRequests, maxHeight: maxHeight) {
                  withAnimation(.easeOut(duration: 0.15)) { menuPullRequests = false }
                } open: { pr in
                  menu = nil
                  pullRequest = PullRequestTarget(url: pr.url)
                }
                .frame(width: prWidth)
              } else {
                makeSessionMenu(summary, maxHeight, menuWidth)
              }
            }
            .padding(.top, 2)
            .frame(maxWidth: .infinity, alignment: .top)
          }
          .transition(reduceMotion ? .opacity : .scale(scale: 0.9, anchor: .top).combined(with: .opacity))
        }
      }
      .overlay(alignment: .top) {
        if let flashed = model.flashed {
          HStack(spacing: 7) {
            Image(icon: .check).font(Typography.icon(13)).foregroundStyle(Palette.ok)
            Text(verbatim: flashed.text).font(.system(size: 14, weight: .medium)).foregroundStyle(Palette.ink)
          }
          .padding(.horizontal, 14)
          .frame(height: 38)
          .kettuGlass(in: Capsule())
          .padding(.top, 8)
          .id(flashed.id)
          .transition(.move(edge: .top).combined(with: .opacity))
          .accessibilityAddTraits(.isStaticText)
          .onAppear { AccessibilityNotification.Announcement(flashed.text).post() }
        }
      }
      .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: model.flashed)
      .overlay(alignment: .top) {
        if menu == .viewers, let viewers {
          GeometryReader { geometry in
            let maxHeight = FloatingMenuLayout.maxHeightBelow(
              containerHeight: geometry.size.height,
              topOffset: 2
            )
            let viewersWidth = CGFloat(
              SessionViewportLayout.floatingCardWidth(
                preferred: 276,
                containerWidth: Double(geometry.size.width)
              )
            )
            ViewersMenu(
              host: model.host, viewers: viewers,
              worktree: summary.flatMap { s in
                s.worktree.flatMap { _ in s.branch }.map { ($0, panelSummary.changedFiles) }
              },
              pr: summary?.pr,
              maxHeight: maxHeight,
              width: viewersWidth,
              openChanges: {
                menu = nil
                openChanges()
              },
              openPR: { pr in
                menu = nil
                pullRequest = PullRequestTarget(url: pr.url)
              }
            )
            .padding(.top, 2)
            .frame(maxWidth: .infinity, alignment: .top)
          }
          .transition(reduceMotion ? .opacity : .scale(scale: 0.9, anchor: .top).combined(with: .opacity))
        }
      }
      .overlay(alignment: .topTrailing) {
        if menu == .panel {
          GeometryReader { geometry in
            let maxHeight = FloatingMenuLayout.maxHeightBelow(
              containerHeight: geometry.size.height,
              topOffset: 2
            )
            let panelMaxWidth = CGFloat(
              SessionViewportLayout.floatingCardWidth(
                preferred: 320,
                containerWidth: Double(geometry.size.width)
              )
            )
            makePanelMenu(maxHeight)
              .frame(maxWidth: panelMaxWidth)
              .padding(.horizontal, 16)
              .padding(.top, 2)
              .frame(maxWidth: .infinity, alignment: .topTrailing)
          }
          .transition(reduceMotion ? .opacity : .scale(scale: 0.9, anchor: .topTrailing).combined(with: .opacity))
        }
      }
  }
}

/// Session identity reset, bottom toast/failure feedback overlays, and keyboard inset anchoring.
private struct SessionFeedbackAndKeyboardModifier: ViewModifier {
  let model: SessionModel
  let app: AppModel
  let externalBackfillKey: String?
  let menu: BarMenu?
  let bottomHeight: CGFloat
  let keyboard: KeyboardInsetObserver
  @Binding var toast: MarketToast?
  let onSessionIdChange: () -> Void
  let onMenuClosed: () -> Void

  func body(content: Content) -> some View {
    content
      .onChange(of: model.id) { onSessionIdChange() }
      .onChange(of: menu) { if menu == nil { onMenuClosed() } }
      .onChange(of: externalBackfillKey, initial: true) {
        app.backfillExternalSessionIfNeeded(hostId: model.host.id, sessionId: model.id, sessionView: model.session)
      }
      .overlay(alignment: .bottom) {
        if let toast {
          MarketToastView(toast: toast) { self.toast = nil }
            .modifier(KeyboardBottomPadding(observer: keyboard, base: bottomHeight + 8))
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
      }
      .animation(.easeOut(duration: 0.2), value: toast)
      // Over the composer or the dock, where the request that failed was made.
      .overlay(alignment: .bottom) {
        if let failure = model.actionFailure {
          FailurePop(failure: failure) { model.actionFailure = nil }
            .modifier(KeyboardBottomPadding(observer: keyboard, base: bottomHeight + 8))
            .transition(.opacity.combined(with: .move(edge: .bottom)))
        }
      }
      .animation(.easeOut(duration: 0.2), value: model.actionFailure)
      .ignoresSafeArea(.keyboard, edges: .bottom)
      .background { KeyboardInsetAnchor(observer: keyboard).ignoresSafeArea() }
  }
}

/// Primary item-driven sheets presented from session links and menu actions.
private struct SessionPrimarySheetsModifier: ViewModifier {
  let model: SessionModel
  @Binding var removingWorktree: SessionSummary?
  @Binding var pullRequest: PullRequestTarget?
  @Binding var pluginLink: PluginLinkTarget?
  @Binding var openedFile: FileTarget?
  @Binding var openedAudio: AudioSource?
  @Binding var toast: MarketToast?

  func body(content: Content) -> some View {
    content
      .sheet(item: $removingWorktree) { summary in
        RemoveWorktreeSheet(host: model.host, summary: summary) { toast = MarketToast(text: $0, ok: true) }
      }
      .sheet(item: $pullRequest) { PullRequestSheet(host: model.host, target: $0) }
      .sheet(item: $pluginLink) { PluginLinkSheet(host: model.host, target: $0) }
      .sheet(item: $openedFile) { target in
        if let folder = model.folder ?? model.projectPath {
          NavigationStack {
            FilePreview(host: model.host, projectPath: folder, target: target, change: nil)
              .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                  Button("Close", image: .close) { openedFile = nil }
                }
              }
          }
        }
      }
      .sheet(item: $openedAudio) { source in
        NavigationStack {
          AudioClipView(source: source, host: model.host)
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Palette.app)
            .navigationTitle(Text(verbatim: source.name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
              ToolbarItem(placement: .cancellationAction) {
                Button("Close", image: .close) { openedAudio = nil }
              }
            }
        }
        .presentationDetents([.height(220)])
        .presentationDragIndicator(.visible)
      }
  }
}

/// Secondary session sheets and reply link-handling environments.
private struct SessionSecondarySheetsModifier: ViewModifier {
  let model: SessionModel
  @Binding var pullRequest: PullRequestTarget?
  @Binding var pluginLink: PluginLinkTarget?
  let openFileLink: (URL) -> Bool

  func body(content: Content) -> some View {
    content
      .sheet(isPresented: Binding(get: { model.infoOpen }, set: { model.infoOpen = $0 })) {
        ContextSheet(session: model)
      }
      .sheet(isPresented: Binding(get: { model.sideChatOpen }, set: { model.sideChatOpen = $0 })) {
        SideChatSheet(model: model)
      }
      .sheet(item: Binding(get: { model.reportDraft }, set: { model.reportDraft = $0 })) { draft in
        NavigationStack {
          ReportPage(host: model.host, draft: draft)
            .toolbar {
              ToolbarItem(placement: .cancellationAction) {
                Button("Close", image: .close) { model.reportDraft = nil }
              }
            }
        }
      }
      .sheet(item: Binding(get: { model.pendingEditFacts }, set: { model.pendingEditFacts = $0 })) { facts in
        EditFromHereSheet(model: model, facts: facts)
      }
      .environment(
        \.openPullRequest,
        OpenPullRequestAction { url in
          guard let found = GitHubReference(link: url) else { return false }
          pullRequest = PullRequestTarget(url: found.url, issue: found.kind == .issue)
          return true
        }
      )
      .environment(
        \.openPluginLink,
        OpenPluginLinkAction { url in
          guard let found = HostPlugins.of(model.host).link(for: url) else { return false }
          pluginLink = PluginLinkTarget(url: url.absoluteString, plugin: found.plugin, link: found.link)
          return true
        }
      )
      .environment(
        \.openFileLink,
        OpenFileLinkAction { url in openFileLink(url) }
      )
      .environment(\.githubReferences, model.host.references)
  }
}

/// Extended session sheets (Workbench, Outline, Native Branches, Export, Delegate, Fork Choice).
private struct SessionExtendedSheetsModifier: ViewModifier {
  let model: SessionModel
  let app: AppModel
  let outline: SessionOutline
  let track: OutlineTrack
  let drawnLive: String?
  let supportsNativeBranches: Bool
  let panelSummary: PanelSummary
  @Binding var outlineSheetOpen: Bool
  @Binding var branchesSheetOpen: Bool
  @Binding var exportSheetOpen: Bool
  @Binding var delegateSheetOpen: Bool
  @Binding var workbenchSheetOpen: Bool
  @Binding var forkChoice: ForkChoiceTarget?
  @Binding var nativeBranchCount: Int?
  @Binding var toast: MarketToast?
  let messageTime: (String) -> Double?
  let reveal: (String, Int?) -> Void
  let openWorkbench: (WorkbenchPanel) -> Void

  func body(content: Content) -> some View {
    content
      .sheet(isPresented: $workbenchSheetOpen) {
        SessionWorkbenchSheet(
          session: model,
          summary: panelSummary,
          onOpenPanel: { panel in
            openWorkbench(panel)
          },
          onSideChat: {
            model.sideChatOpen = true
          },
          onOutline: {
            outlineSheetOpen = true
          },
          onFind: {
            withAnimation(.easeOut(duration: 0.18)) { model.finding = true }
          },
          onInfo: {
            model.infoOpen = true
          },
          onOpenMarketplace: {
            app.open(.marketplace(hostId: model.host.id, tab: .plugins))
          },
          onOpenMemberSession: { memberSessionId in
            app.open(.session(SessionRef(hostId: model.host.id, sessionId: memberSessionId)))
          }
        )
      }
      .sheet(isPresented: $outlineSheetOpen) {
        SessionOutlineSheet(
          rows: outline.rows,
          currentEntryId: track.position()?.entryId ?? outline.rows.last?.entryId,
          messageTime: messageTime,
          jump: { row in
            reveal(row.entryId, outline.pos(of: row.entryId))
          },
          copiedPrompt: {
            toast = MarketToast(text: String(localized: "Copied prompt"), ok: true)
          }
        )
      }
      .sheet(isPresented: $branchesSheetOpen) {
        SessionBranchesSheet(model: model) { result in
          nativeBranchCount = result.nodes.count
          toast = MarketToast(text: String(localized: "Switched branch"), ok: true)
          Task { await model.load() }
        }
      }
      .sheet(isPresented: $exportSheetOpen) {
        SessionExportSheet(model: model)
      }
      .sheet(isPresented: $delegateSheetOpen) {
        SessionDelegateSheet(model: model) { targetRef in
          app.open(.session(targetRef))
        }
      }
      .sheet(item: $forkChoice) { target in
        ForkChoiceSheet(model: model, target: target) { forkedId in
          model.forked = forkedId
        }
      }
      .task(id: "\(drawnLive ?? ""):\(supportsNativeBranches)") {
        guard drawnLive == model.id, supportsNativeBranches, model.host.state.isConnected else { return }
        if let result = try? await model.host.client.branches(model.id), !result.nodes.isEmpty {
          nativeBranchCount = result.nodes.count
        }
      }
  }
}

/// Wires iPadOS/iOS hardware keyboard shortcut notifications to the active `SessionScreen`.
private struct SessionKeyboardShortcutsModifier: ViewModifier {
  let model: SessionModel
  let isActiveScreen: Bool
  let hasTabletWorkbench: Bool
  @Binding var outlineSheetOpen: Bool
  let closeFind: () -> Void
  let openWorkbench: (WorkbenchPanel) -> Void

  func body(content: Content) -> some View {
    content
      .onReceive(NotificationCenter.default.publisher(for: .kettuFocusComposer)) { _ in
        guard isActiveScreen else { return }
        model.focusComposer = true
      }
      .onReceive(NotificationCenter.default.publisher(for: .kettuToggleFind)) { _ in
        guard isActiveScreen else { return }
        if model.finding {
          closeFind()
        } else {
          withAnimation(.easeOut(duration: 0.18)) { model.finding = true }
        }
      }
      .onReceive(NotificationCenter.default.publisher(for: .kettuStopSession)) { _ in
        guard isActiveScreen, model.session?.status.isRunning == true else { return }
        model.stop()
      }
      .onReceive(NotificationCenter.default.publisher(for: .kettuToggleSideChat)) { _ in
        guard isActiveScreen, model.session?.sideChat != nil else { return }
        model.sideChatOpen.toggle()
      }
      .onReceive(NotificationCenter.default.publisher(for: .kettuToggleTerminal)) { _ in
        guard isActiveScreen, !hasTabletWorkbench else { return }
        openWorkbench(.terminal)
      }
      .onReceive(NotificationCenter.default.publisher(for: .kettuNewTerminal)) { _ in
        guard isActiveScreen, !hasTabletWorkbench else { return }
        openWorkbench(.terminal)
      }
      .onReceive(NotificationCenter.default.publisher(for: .kettuJumpToMessage)) { _ in
        guard isActiveScreen else { return }
        outlineSheetOpen.toggle()
      }
      .onReceive(NotificationCenter.default.publisher(for: .kettuShowSessionInfo)) { _ in
        guard isActiveScreen else { return }
        model.infoOpen = true
      }
  }
}

/// Async session subscriptions (devices, reply runs, step info, workflow suggestions, panel summary).
private struct SessionTasksModifier: ViewModifier {
  let model: SessionModel
  let app: AppModel
  let liveSession: String?
  let isStep: Bool
  let projectPath: String?
  let suggestions: SuggestionCards
  let panelSummary: PanelSummary
  let swarm: SwarmSessionModel
  let shouldFollowSwarm: Bool
  let planIsNil: Bool
  let reduceMotion: Bool
  @Binding var drawnLive: String?
  @Binding var devices: MobileDevicesModel?
  @Binding var replyRuns: ReplyRuns?
  @Binding var step: StepSessionModel?
  @Binding var entered: Bool
  @Binding var planOpen: Bool

  func body(content: Content) -> some View {
    content
      .onChange(of: liveSession, initial: true) { _, live in
        guard let live else { return }
        drawnLive = live
        // Once the frame that draws it is laid out.
        DispatchQueue.main.async { model.drewLive() }
      }
      .task(id: drawnLive) {
        guard drawnLive != nil else { return }
        devices = MobileDevicesModel.of(model.host)
        if replyRuns == nil {
          let runs = ReplyRuns(model: model)
          // Not the screen itself, whose state holds the runs: that would keep the screen for good.
          let (model, app) = (model, app)
          let ref = SessionRef(hostId: model.host.id, sessionId: model.id)
          runs.openTerminal = { id in
            TerminalsModel.of(model.host)?.show(id, in: model.id)
            app.open(.sessionPanel(ref, .surfaces))
          }
          replyRuns = runs
        }
        await model.host.ensureBrowserTabs(for: model.id)
      }
      .task(id: isStep ? model.id : nil) {
        guard isStep else {
          step = nil
          return
        }
        let found = StepSessionModel(session: model)
        step = found
        await found.start()
      }
      .task(id: drawnLive == model.id && model.callsWorkflow) {
        // Only a thread with a workflow tool's call has cards to read.
        guard drawnLive == model.id, model.callsWorkflow else { return }
        await suggestions.follow()
      }
      .task(id: drawnLive == model.id ? model.folder : nil) {
        guard drawnLive == model.id, let folder = model.folder, let projectPath else { return }
        await panelSummary.follow(model.host, folder: folder, projectPath: projectPath, sessionId: model.id)
      }
      .task(id: shouldFollowSwarm ? "\(model.host.id)/\(model.id)" : nil) {
        guard shouldFollowSwarm else { return }
        await swarm.follow()
      }
      .task(id: shouldFollowSwarm ? swarm.waitingRequestsKey : nil) {
        guard shouldFollowSwarm else { return }
        await swarm.refreshPendingApprovals()
      }
      .task(id: model.thread == nil) {
        guard model.thread != nil, !entered else { return }
        // One frame for the thread to settle at its end before the blocks rise.
        if !reduceMotion { try? await Task.sleep(for: .milliseconds(40)) }
        entered = true
      }
      .onChange(of: planIsNil) { _, gone in
        if gone { planOpen = false }
      }
      .onChange(of: model.finding) { _, finding in
        if finding { planOpen = false }
      }
  }
}

/// Full-screen media viewer, fork routing, window visibility tracking, and delete alert.
private struct SessionPresentationAndPresenceModifier: ViewModifier {
  let model: SessionModel
  let app: AppModel
  let screen: UUID
  let ref: SessionRef
  let summary: SessionSummary?
  let mediaZoom: Namespace.ID
  @Binding var deleting: Bool
  @Binding var renameAlertOpen: Bool
  @Binding var newTitle: String
  let onCommitRename: () -> Void
  let onWindowPresence: (Bool) -> Void
  let onDeleted: () -> Void

  func body(content: Content) -> some View {
    content
      .fullScreenCover(item: Binding(get: { model.viewing }, set: { model.viewing = $0 })) { target in
        MediaViewer(host: model.host, items: target.items, start: target.index)
          .mediaZoomTransition(target, in: mediaZoom)
      }
      .environment(\.mediaZoom, mediaZoom)
      // Route forked sessions through the single root NavigationStack path instead of registering
      // recursive navigationDestination modifiers inside pushed SessionScreen instances.
      .onChange(of: model.forked) { _, forkedId in
        guard let forkedId else { return }
        model.forked = nil
        app.open(.session(SessionRef(hostId: model.host.id, sessionId: forkedId)))
      }
      .background {
        WindowPresence(app: app, screen: screen, model: model, changed: onWindowPresence)
      }
      .onChange(of: ref) { _, next in
        app.sessionRefChanged(screen, ref: next)
      }
      .modifier(DeleteFromTitle(isPresented: $deleting, host: model.host, summary: summary, deleted: onDeleted))
      .alert("Rename session", isPresented: $renameAlertOpen) {
        TextField("Title", text: $newTitle)
        Button("Save", action: onCommitRename)
        Button("Cancel", role: .cancel) {}
      }
  }
}

/// 对话级悬浮层（跳底胶囊、顶部悬浮条栈、历史加载指示、大纲进度条与列表）。
private struct SessionConversationOverlaysModifier: ViewModifier {
  let thread: ThreadState
  let model: SessionModel
  let offline: Bool
  let farFromEnd: Bool
  let docksSession: Bool
  let suppressFloatingJumpButton: Bool
  let jumpState: JumpState
  let outline: SessionOutline
  let finder: SessionFinder
  let track: OutlineTrack
  let outlineTrailingClearance: CGFloat
  let outlineTopClearance: CGFloat
  let outlineAnchor: CGFloat
  let drawnLive: String?
  let isStep: Bool
  let hasTaskCrumb: Bool
  let taskCrumbView: AnyView?
  let botWorkPillView: AnyView?
  let alsoOpenPillView: AnyView?
  let swarmPillView: AnyView?
  let hasWaitingDecision: Bool
  let plan: PlanEntry?
  let phase: PlanPhase
  let planPopoverWidth: CGFloat
  let reduceMotion: Bool
  @Binding var outlineHeld: Bool
  @Binding var outlineOpen: Bool
  @Binding var backOnline: Bool
  @Binding var planOpen: Bool
  let jump: () -> Void
  let closeFind: () -> Void
  let messageTime: (String) -> Double?
  let scrub: (String) -> Void
  let reveal: (String, Int?) -> Void
  let openOutlineList: (CGFloat) -> Void

  private var showsConnectionCapsule: Bool {
    (!model.host.state.isConnected && (model.host.signal == .failed || (isStep && model.host.signal != .offline)))
      || (backOnline && isStep)
  }

  private var showsFloatingPlan: Bool {
    !model.finding && plan != nil
  }

  private var showsFloatingTaskCrumb: Bool {
    !model.finding && !showsConnectionCapsule && hasTaskCrumb && taskCrumbView != nil
  }

  func body(content: Content) -> some View {
    content
      .overlay(alignment: .bottom) {
        Group {
          if farFromEnd {
            Group {
              if docksSession, (model.dockRequest != nil || hasWaitingDecision), !model.replyingInstead {
                WaitingBelowChip(agentName: model.agentName) { jump() }
              } else if !suppressFloatingJumpButton {
                JumpButton(state: jumpState) { jump() }
              }
            }
            .padding(.bottom, 12)
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.8)))
          }
        }
        // The animation covers the floating button alone, not the whole thread's list.
        .animation(.easeOut(duration: 0.18), value: farFromEnd)
      }
      .overlay(alignment: .top) {
        topFloatingStack
      }
      .overlay {
        // The thread fades behind the outline's card, so the card never mixes with its text.
        Palette.app.opacity(0.66)
          .opacity(outlineHeld || outlineOpen ? 1 : 0)
          .animation(.easeOut(duration: 0.25), value: outlineHeld || outlineOpen)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
      .overlay {
        if outline.rows.count > 1 {
          OutlineScrubber(
            rows: outline.rows, track: track,
            hits: model.finding ? Set(finder.matches) : [], pinned: model.finding || outlineOpen,
            trailingClearance: outlineTrailingClearance,
            topClearance: outlineTopClearance,
            time: messageTime, held: $outlineHeld,
            pass: { scrub($0) },
            land: { reveal($0, outline.pos(of: $0)) },
            openList: openOutlineList
          )
        }
      }
      .overlay {
        OutlineListLayer(
          rows: outline.rows, track: track, anchorY: outlineAnchor,
          trailingClearance: outlineTrailingClearance, open: $outlineOpen, time: messageTime,
          pick: { id in
            outlineOpen = false
            reveal(id, outline.pos(of: id))
          }
        )
        .animation(
          reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.36, dampingFraction: 0.86),
          value: outlineOpen
        )
      }
      .task(id: "\(model.id):\(model.userMessages):\(drawnLive ?? "")") {
        await outline.refresh(model)
        track.setRows(outline.rows)
      }
      .onChange(of: model.host.state.isConnected) { was, now in
        guard now, !was else { return }
        backOnline = true
        Task {
          // Once the session is live again, what was written meanwhile goes in order.
          try? await Task.sleep(for: .seconds(1))
          model.sendHeld()
        }
        Task {
          try? await Task.sleep(for: .seconds(2.5))
          backOnline = false
        }
      }
  }

  /// 统一悬浮在对话列表安全区顶部的胶囊栈（重连、页内查找、工作流面包屑、计划条与历史加载），
  /// 规避 iOS 26/27 原生 safeAreaBar 与液态玻璃导航栏融合叠压及扩展滚动遮罩的问题。
  private var topFloatingStack: some View {
    let hasTopCapsule =
      showsConnectionCapsule || model.finding || showsFloatingTaskCrumb || botWorkPillView != nil
      || alsoOpenPillView != nil || swarmPillView != nil || showsFloatingPlan
    return VStack(spacing: 6) {
      if !model.host.state.isConnected,
        model.host.signal == .failed || (isStep && model.host.signal != .offline)
      {
        ConnectionCapsule(host: model.host).transition(.opacity)
      } else if backOnline, isStep {
        ConnectionCapsule(host: model.host, back: true).transition(.opacity)
      }
      if model.finding {
        FindBar(finder: finder, move: {}, close: closeFind)
          .transition(.opacity)
      } else {
        if showsFloatingTaskCrumb, let taskCrumbView {
          taskCrumbView
        }
        if let botWorkPillView {
          botWorkPillView
        }
        if let alsoOpenPillView {
          alsoOpenPillView
        }
        if let swarmPillView {
          swarmPillView
        }
        if let plan {
          PlanStrip(plan: plan, phase: phase, popoverWidth: planPopoverWidth, open: $planOpen)
            .transition(.opacity)
        }
      }
      if model.loadingOlder {
        ProgressView()
          .padding(.top, hasTopCapsule ? 2 : 4)
          .allowsHitTesting(false)
          .transition(.opacity)
      }
    }
    .padding(.top, 8)
    .animation(.easeOut(duration: 0.2), value: plan == nil)
    .animation(.easeOut(duration: 0.2), value: model.finding)
    .animation(.easeOut(duration: 0.2), value: hasTaskCrumb)
    .animation(.easeOut(duration: 0.2), value: botWorkPillView != nil)
    .animation(.easeOut(duration: 0.2), value: alsoOpenPillView != nil)
    .animation(.easeOut(duration: 0.2), value: swarmPillView != nil)
    .animation(.easeOut(duration: 0.2), value: offline)
    .animation(.easeOut(duration: 0.2), value: model.host.signal)
    .animation(.easeOut(duration: 0.2), value: backOnline)
    .animation(.easeOut(duration: 0.15), value: model.loadingOlder)
  }
}

/// Appearance, environment values, and container probe for the conversation `List`.
private struct SessionListStyleModifier: ViewModifier {
  let model: SessionModel
  let hasSideChat: Bool
  let replyRuns: ReplyRuns?
  let answersInDock: Bool
  let userBubbleLeadingInset: CGFloat
  let topMargin: CGFloat
  let listScroller: ThreadListScroller

  func body(content: Content) -> some View {
    content
      .listStyle(.plain)
      .scrollContentBackground(.hidden)
      // The outline is the thread's scroll bar, drawn in its place.
      .scrollIndicators(.hidden)
      .environment(\.defaultMinListRowHeight, 0)
      .environment(\.replyRuns, replyRuns)
      .environment(
        \.sideChatPassage,
        hasSideChat
          ? SideChatPassage(sessionId: model.id) { passage in
            model.sideQuote = passage
            model.sideChatOpen = true
          }
          : nil
      )
      .environment(\.answersInDock, answersInDock)
      .environment(\.sessionUserBubbleLeadingInset, userBubbleLeadingInset)
      .buttonStyle(.borderless)
      // Room for the capsule that floats over the top of the thread; the task's crumb takes its own.
      .contentMargins(.top, topMargin, for: .scrollContent)
      .defaultScrollAnchor(.bottom)
      // 底部使用自管键盘垫高底栏，需滚动即收起键盘，避免 .interactively 在上下拖动时无响应。
      .scrollDismissesKeyboard(.immediately)
      // Persistent container-level probe so the session's UICollectionView stays reachable when sentinels scroll off.
      .background {
        ThreadListContainerProbe(scroller: listScroller)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
  }
}

/// Scroll geometry, phase tracking, and iOS 18 top-bar ground fallback for the conversation `List`.
private struct SessionListScrollModifier: ViewModifier {
  let scrollState: ScrollTracking
  let track: OutlineTrack
  let followPace: FollowPace
  let listScroller: ThreadListScroller
  let keyboard: KeyboardInsetObserver
  @Binding var farFromEnd: Bool
  @Binding var following: Bool
  @Binding var newBelow: Bool
  @Binding var underBar: Bool
  let wantsEarlier: Bool
  let scrollToEnd: (Bool, Bool) -> Void
  let drawEarlier: () -> Void

  func body(content: Content) -> some View {
    content
      // One rounded reading for both the distance to the end and the outline: to 2 pt within 160 pt of
      // the end, to 12 pt further up, so most scrolling changes nothing.
      .onScrollGeometryChange(for: ThreadOutlineScroll.self) { geometry in
        ThreadOutlineScroll.quantized(
          contentOffsetY: Double(geometry.contentOffset.y),
          contentHeight: Double(geometry.contentSize.height),
          containerHeight: Double(geometry.containerSize.height),
          topInset: Double(geometry.contentInsets.top),
          bottomInset: Double(geometry.contentInsets.bottom)
        )
      } action: { old, scroll in
        let new = CGFloat(scroll.toEnd)
        let oldToEnd = CGFloat(old.toEnd)
        if (new > 120) != farFromEnd { farFromEnd = new > 120 }
        // Following stops on the user's own drag up, never on new output.
        if scrollState.dragging && new > oldToEnd + 2 && following {
          following = false
        } else if following && !scrollState.dragging && scrollState.phase == .idle && new > oldToEnd + 2 {
          // A row that grew once drawn, as a card that reads its state, keeps the end in view.
          scrollToEnd(false, true)
        }
        if new < 40 && (!following || newBelow) {
          following = true
          newBelow = false
        }
        track.setFollowing(following)
        track.apply(scroll)
      }
      .onChange(of: following, initial: true) { _, now in
        track.setFollowing(now)
      }
      .onScrollGeometryChange(for: Bool.self) {
        $0.contentOffset.y + $0.contentInsets.top > 4
      } action: { _, now in
        underBar = now
      }
      .overlay(alignment: .top) {
        // 仅在 iOS 18 绘制顶部白底渐隐层；iOS 26+ 统一依赖液态玻璃导航栏自然承接滚动边缘。
        if #unavailable(iOS 26.0) {
          TopBarGround(shown: underBar)
        }
      }
      .onScrollPhaseChange { oldPhase, phase in
        scrollState.dragging = phase == .interacting
        track.setScrolling(phase == .interacting || phase == .decelerating)
        if phase == .interacting {
          followPace.cancel()
          listScroller.cancel()
          // 用户主动开始拖拽正文时立即释放可编辑输入焦点，确保 iOS 26/27 底栏布局下上下滑动均收起键盘。
          if oldPhase != .interacting {
            keyboard.dismissKeyboard()
          }
        }
        scrollState.phase = phase
        if phase == .idle {
          keyboard.reconcileIfNeeded()
          if wantsEarlier { drawEarlier() }
        }
      }
      #if DEBUG
        // The scroll bench moves the list as a finger would, so following lets go of the end.
        .onChange(of: SessionBench.shared.driving) { _, driving in
          scrollState.dragging = driving
          track.setScrolling(driving)
        }
      #endif
  }
}

/// Thread pagination, search reveal, live update auto-follow, and keyboard reveal sync for the `List`.
private struct SessionListSyncModifier: ViewModifier {
  let model: SessionModel
  let finder: SessionFinder
  let track: OutlineTrack
  let keyboard: KeyboardInsetObserver
  let scrollState: ScrollTracking
  let firstDrawnItemId: String?
  let revealOnOpenId: String?
  let sessionStatus: SessionStatus
  let bottomHeight: CGFloat
  @Binding var following: Bool
  @Binding var keptTop: String?
  let scrollToEnd: (Bool, Bool) -> Void
  let scrollToEntry: (String, Bool) -> Void
  let reveal: (String, Int?) -> Void
  let onMarkChange: (EntriesMark, EntriesMark) -> Void
  let onSessionStatusChange: () -> Void

  func body(content: Content) -> some View {
    content
      .onChange(of: firstDrawnItemId) {
        // Drawn above the item that was on top, which stays where it was, or below the end
        // while the thread follows it.
        track.invalidateOffscreen()
        guard let top = keptTop else { return }
        keptTop = nil
        if following {
          scrollToEnd(false, false)
        } else {
          scrollToEntry(top, false)
        }
      }
      .onAppear {
        if following { scrollToEnd(false, false) }
      }
      .onChange(of: finder.current) { _, target in
        guard model.finding, let target else { return }
        following = false
        reveal(target, finder.position(of: target))
      }
      .task(id: revealOnOpenId) {
        // A search hit opened the session on one of its messages, once its live thread is drawn.
        guard revealOnOpenId != nil, let target = model.revealOnOpen else { return }
        model.revealOnOpen = nil
        following = false
        try? await Task.sleep(for: .milliseconds(120))
        reveal(target.entryId, target.pos)
      }
      .onChange(of: model.mark) { old, new in
        onMarkChange(old, new)
      }
      .onChange(of: sessionStatus) {
        onSessionStatusChange()
      }
      // The dock, the reply box or the queue can take the composer's place after the thread first
      // lands at its end, and the end has to stay above whatever is there.
      .onChange(of: bottomHeight) {
        guard following else { return }
        // On the next turn, once the list has the new inset.
        scrollToEnd(false, false)
      }
      .background {
        KeyboardShowFollow(observer: keyboard) {
          guard following, !scrollState.dragging else { return }
          scrollToEnd(false, false)
          // Re-scroll once the keyboard lift finishes so the latest message stays clear of the composer.
          Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(280))
            guard following, !scrollState.dragging else { return }
            scrollToEnd(false, false)
          }
        }
      }
  }
}
