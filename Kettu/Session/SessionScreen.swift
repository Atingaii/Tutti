import KettuKit
import SwiftUI
import UIKit

/// Where the thread is scrolled to. `SessionScreen`'s own body reads none of it, only the small views
/// that show it do, so the first move of a finger never draws the whole screen again.
@Observable
private final class ScrollTracking {
  /// Whether the thread keeps its end in view.
  var following = true
  /// The user scrolled well up, which offers the way back to the end.
  var farFromEnd = false
  /// The thread has grown since the user scrolled up.
  var newBelow = false
  /// Content lies under the top bar.
  var underBar = false
  @ObservationIgnored var dragging = false
  /// How far the end is below, as last read.
  @ObservationIgnored var toEnd: CGFloat = 0
  @ObservationIgnored var phase: ScrollPhase = .idle
  /// The thread that opened has landed at its end. Its list is laid out from the top first, which
  /// is no one scrolling there: earlier items drawn then held up the push for rows no one sees.
  @ObservationIgnored var landed = false

  /// When the host's earlier page could not be read, which is asked for again a little later.
  @ObservationIgnored var failedAt: ContinuousClock.Instant?
  /// Earlier items are being put above.
  @ObservationIgnored var reaching = false
  /// A jump to an earlier message waits for the page being read, which then comes in at once.
  @ObservationIgnored var hurried = false
  /// Counts the sessions shown on this screen, so what was started for one leaves the next alone.
  @ObservationIgnored var visit = 0

  /// Starts over for another session.
  func reset() {
    visit += 1
    landed = false
    reaching = false
    hurried = false
    failedAt = nil
    follow(true)
  }

  var canAsk: Bool { failedAt.map { ContinuousClock.now - $0 > .seconds(3) } ?? true }

  /// Follows the end, where nothing new is below, or lets go of it.
  func follow(_ now: Bool) {
    if following != now { following = now }
    if now, newBelow { newBelow = false }
  }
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
  @Environment(\.isSplitRoot) private var isSplitRoot
  @Environment(\.tabletWorkbench) private var tabletWorkbench
  @Namespace private var mediaZoom
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// What is open over the page from the bar, a reference in a reply or the title's menu.
  @State private var drawer: SessionDrawer?
  /// A project file tapped from a link or file chip in the thread, with the root it resolved against.
  @State private var openedFile: OpenedSessionFile?
  /// A non-image blob or host-side attachment tapped from the thread.
  @State private var openedAttachment: OpenedSessionAttachment?
  /// What a copy or a removal just did, for a moment over the composer.
  @State private var toast: MarketToast?
  /// Shared per-session panel summary reused by `SessionScreen`, its tools drawer, and
  /// `TabletSessionWorkbenchGrid` so opening Column 3 starts warm without duplicate `GitWatch` RPCs.
  private var panelSummary: PanelSummary { PanelSummary.of(model) }
  /// The host's mobile devices, once the screen has asked what the host can run.
  @State private var devices: MobileDevicesModel?
  @State private var renaming = false
  @State private var deleting = false
  @State private var archiving: ArchiveAsk?
  @State private var newTitle = ""
  @FocusState private var titleFocused: Bool
  @State private var followPace = FollowPace()
  @State private var listScroller = ThreadListScroller()
  /// The bottom area's height: the composer, the dock, the reply box or the queue.
  @State private var bottomHeight: CGFloat = 0
  /// Tracks docked keyboard overlap explicitly so dismissed keyboards never leave a stale bottom gap.
  @State private var keyboard = KeyboardInsetObserver()
  /// Where the thread is scrolled to, and whether it follows its end: read in callbacks and by the
  /// small views that show it, never in this screen's body.
  @State private var scrollState = ScrollTracking()
  @State private var planOpen = false
  /// Whether the blocks first drawn have risen into place.
  @State private var entered = false
  /// Safe content width and surrounding horizontal safe-area insets for responsive outer-display layout.
  @State private var viewportMeasurement = SessionViewportMeasurement.unmeasured
  /// Measured height of the session viewport so compact-height displays (folded/unfolded iPhone Duo)
  /// keep the composer comfortably bounded alongside the software keyboard.
  @State private var viewportHeight: CGFloat = 0
  /// Top safe-area inset of the session viewport so vertical-bar layouts without a top navigation
  /// bar keep comfortable breathing room below the display edge without double-padding.
  @State private var viewportTopSafeArea: CGFloat = 0
  /// System vertical bar edge reported by iOS 27.1+ inside this navigation hierarchy.
  @State private var systemVerticalBarEdge: SessionVerticalBarEdge?
  /// This screen's own claim on the session, apart from any other screen showing it.
  @State private var screen = UUID()
  /// The session whose live thread this screen has drawn. The panel and the devices are read only
  /// then, so they do not hold up the thread.
  @State private var drawnLive: String?
  /// How many of the thread's first items are not in the list, which goes through all it has on
  /// every change. A thread shows its latest few, and more above them while it is read upwards;
  /// nil until something is put above them or after them.
  @State private var hiddenAbove: Int?
  /// The thread `hiddenAbove` counts in, as the model numbers it.
  @State private var windowGeneration = 0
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
  @State private var isActiveScreen = false
  @State private var nativeBranchCount: Int?
  @Environment(\.taskBelow) private var taskBelow

  private var summary: SessionSummary? { model.summary }

  /// The session, while its thread on screen is the host's live one.
  private var liveSession: String? { model.session != nil && model.cachedAt == nil ? model.id : nil }

  private var isStep: Bool { (summary?.origin ?? model.session?.origin) == .task }

  /// Back to a step's task: back down the stack when its page is right under this one.
  private func openTask(_ taskId: String) {
    let route = AppRoute.task(TaskRef(hostId: model.host.id, taskId: taskId))
    if taskBelow == taskId || (hasBackButton && app.isDirectlyBelowCurrent(route)) {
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
    if hasBackButton, app.isDirectlyBelowCurrent(route) {
      dismiss()
    } else {
      app.open(route)
    }
  }

  /// Candidate project/worktree roots for resolving file links and attachments in this session.
  private var sessionRoots: [String] {
    var roots: [String] = []
    for candidate in [model.folder, model.projectPath, model.session?.projectPath] {
      if let candidate, !candidate.isEmpty, !roots.contains(candidate) {
        roots.append(candidate)
      }
    }
    return roots
  }

  /// Routes a tapped local file-path link to the media viewer, audio sheet, or project file preview.
  private func openFileLink(_ url: URL) -> Bool {
    guard let rawTarget = LocalFileLink.unwrap(url) else { return false }
    let roots = sessionRoots
    guard let resolved = LocalFileLink.classify(rawTarget, roots: roots) else { return false }
    switch resolved.action {
    case .media(let path, _):
      if let root = resolved.matchedRoot ?? roots.first,
        let item = MediaItem(path: path, projectPath: root, sessionId: model.id)
      {
        model.view(item)
      } else {
        toast = MarketToast(text: String(localized: "Can't open this file link."), ok: false)
      }
    case .audio(let path):
      if let root = resolved.matchedRoot ?? roots.first {
        drawer = .audio(AudioSource(path: path, projectPath: root, sessionId: model.id))
      } else {
        toast = MarketToast(text: String(localized: "Can't open this file link."), ok: false)
      }
    case .projectFile(let relativePath, let line):
      guard let root = resolved.matchedRoot ?? roots.first else {
        toast = MarketToast(text: String(localized: "Can't open this file link."), ok: false)
        return true
      }
      openedFile = OpenedSessionFile(projectPath: root, target: FileTarget(path: relativePath, line: line))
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

  /// Routes a tapped sent or carried attachment to the media viewer, blob preview, project preview,
  /// or host file preview (`file.read`).
  private func openAttachment(_ attachment: Attachment) {
    switch AttachmentOpenPlan.resolve(attachment, sessionId: model.id, roots: sessionRoots) {
    case .imageBlob:
      if let item = MediaItem(attachment: attachment, sessionId: model.id) {
        model.view(item)
      } else {
        toast = MarketToast(text: String(localized: "Can't open this attachment."), ok: false)
      }
    case .documentBlob(let sessionId, let hash, let name, let mimeType):
      openedAttachment = .blob(sessionId: sessionId, hash: hash, name: name, mimeType: mimeType)
    case .mediaURI(let projectPath, let path, _):
      if let item = MediaItem(path: path, projectPath: projectPath, sessionId: model.id) {
        model.view(item)
      } else {
        toast = MarketToast(text: String(localized: "Can't open this attachment."), ok: false)
      }
    case .audioURI(let projectPath, let path):
      drawer = .audio(AudioSource(path: path, projectPath: projectPath, sessionId: model.id))
    case .projectFile(let projectPath, let relativePath, let line):
      openedFile = OpenedSessionFile(projectPath: projectPath, target: FileTarget(path: relativePath, line: line))
    case .hostFile(let path, _):
      openedAttachment = .hostFile(path: path)
    case .unavailable:
      toast = MarketToast(text: String(localized: "Can't open this attachment."), ok: false)
    }
  }

  private var ref: SessionRef { SessionRef(hostId: model.host.id, sessionId: model.id) }

  /// The page beside the list has nothing to go back to.
  private var hasBackButton: Bool { !isSplitRoot }

  private func goBack() {
    if app.selection == ref { app.selection = nil }
    if isSplitRoot { app.goBack() } else { dismiss() }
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

  /// The latest plan while it has steps to go or the turn that made it runs; no plan, no chip.
  private var plan: PlanEntry? {
    guard let latest = model.latestPlan, let session = model.session else { return nil }
    let plan = latest.plan
    let open = plan.items.contains { $0.status != .completed }
    return !plan.items.isEmpty && (open || (latest.isLatestTurns && session.isActivelyRunning)) ? plan : nil
  }

  /// The other clients that have the session open, while the computer is connected.
  private var viewers: [SessionViewer]? {
    guard model.host.state.isConnected, let list = model.host.viewers[model.id], !list.isEmpty else { return nil }
    return list
  }

  /// First waiting blocking visual decision request in this thread, rendered in `DecisionDock`.
  private var waitingDecision: DecisionEntry? { model.waitingDecision }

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
    model.hasSwarm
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
        if hasBackButton, app.isDirectlyBelowCurrent(.bot(target)) {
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
      AlsoOpenOnCapsule(host: model.host, viewers: viewers) { open(.viewers) }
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

  /// Where the plan's turn is. An earlier turn's plan stays as that turn left it, whatever the
  /// turn after it does.
  private var phase: PlanPhase {
    guard let session = model.session, model.latestPlan?.isLatestTurns == true else { return .ended }
    if session.status == .awaitingPermission { return .waiting }
    return session.isActivelyRunning ? .running : .ended
  }

  var body: some View {
    Group {
      if let session = model.session {
        conversation(session)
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
        viewportTopSafeArea: $viewportTopSafeArea,
        systemVerticalBarEdge: $systemVerticalBarEdge,
        keyboard: keyboard,
        showsBadgedBackButton: showsBadgedBackButton,
        allowInteractivePop: !planOpen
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
      }
      if !showsVerticalRail {
        ToolbarItem(placement: .principal) {
          if let botHeader {
            BotNavTitleView(context: botHeader)
              .frame(maxWidth: titleWidth)
          } else {
            titleItem
          }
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
      if let botHeader {
        BotNavTrailingActions(context: botHeader)
      } else {
        ToolbarItem(placement: .topBarTrailing) {
          SessionToolsButton(panelSummary: panelSummary, open: toggleTools, openLast: openLastPart)
        }
      }
    }
    .modifier(RailTitle(title: showsVerticalRail ? AnyView(titleItem) : nil))
    .navigationTitle(showsVerticalRail ? "" : (botHeader?.bot.name ?? displayTitle))
    .navigationBarTitleDisplayMode(.inline)
    .toolbarBackgroundVisibility(showsVerticalRail || drawsTopGround ? .hidden : .automatic, for: .navigationBar)
    .provideMenuSafeTop()
    .modifier(FlashedPill(model: model, topInset: topBaseInset, reduceMotion: reduceMotion))
    .modifier(
      SessionFeedbackAndKeyboardModifier(
        model: model,
        app: app,
        externalBackfillKey: externalBackfillKey,
        bottomHeight: bottomHeight,
        keyboard: keyboard,
        toast: $toast,
        onSessionIdChange: {
          drawer = nil
          planOpen = false
          hiddenAbove = nil
          scrollState.reset()
          settleLanding()
          followPace.cancel()
          listScroller.cancel()
          revealTask?.cancel()
          track.reset()
          outlineOpen = false
          outlineHeld = false
          nativeBranchCount = nil
          keyboard.reconcileNow()
        }
      )
    )
    .background(alignment: .top) {
      SessionDrawers(
        model: model,
        app: app,
        outline: outline,
        track: track,
        panelSummary: panelSummary,
        viewers: viewers,
        drawer: $drawer,
        nativeBranchCount: $nativeBranchCount,
        toast: $toast,
        messageTime: messageTime,
        reveal: reveal,
        openWorkbench: openWorkbench
      )
    }
    .modifier(
      SessionSheetsModifier(model: model, openedFile: $openedFile, openedAttachment: $openedAttachment)
    )
    .modifier(
      SessionLinksModifier(
        model: model,
        drawnLive: drawnLive,
        supportsNativeBranches: supportsNativeBranches,
        drawer: $drawer,
        nativeBranchCount: $nativeBranchCount,
        openFileLink: openFileLink,
        openAttachment: openAttachment
      )
    )
    .modifier(
      SessionKeyboardShortcutsModifier(
        model: model,
        app: app,
        suggestions: suggestions,
        botWorkDockRequest: botWorkDockRequest,
        isActiveScreen: isActiveScreen,
        hasTabletWorkbench: tabletWorkbench != nil,
        drawer: $drawer,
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
        archiving: $archiving,
        onWindowPresence: { inWindow in
          isActiveScreen = inWindow
          if inWindow {
            app.sessionFocused(screen, ref: ref)
            keyboard.scheduleReconcile()
            Task { await model.appear(screen) }
          } else {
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
        onDeleted: goBack,
        onArchived: goBack
      )
    )
  }

  private func conversation(_ session: SessionView) -> some View {
    let offline = !model.host.state.isConnected && model.cachedAt != nil && !reconnecting
    return conversationList(session)
      .modifier(
        SessionConversationOverlaysModifier(
          model: model,
          offline: offline,
          scroll: scrollState,
          docksSession: docks(session),
          jumpState: jumpState(session),
          outline: outline,
          finder: finder,
          track: track,
          outlineTrailingClearance: outlineTrailingClearance,
          outlineTopClearance: outlineTopClearance,
          topBaseInset: topBaseInset,
          outlineAnchor: outlineAnchor,
          drawnLive: drawnLive,
          isStep: isStep,
          hasTaskCrumb: hasTaskCrumb,
          taskCrumbView: hasTaskCrumb ? AnyView(taskCrumb) : nil,
          botWorkPillView: botWorkHeaderPillView,
          alsoOpenPillView: alsoOpenPillView,
          swarmPillView: swarmHeaderPillView,
          hasWaitingDecision: waitingDecision != nil,
          plan: floatingPlan,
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
      .modifier(KeyboardDismissUnanimated(observer: keyboard))
      .safeAreaInset(edge: .bottom, spacing: 0) { threadBottomInset(session) }
  }

  private func conversationList(_ session: SessionView) -> some View {
    let start = drawnStart(model.rowCount)
    // The first message is held until the worktree is ready.
    let waiting = WorktreeStateCard.waits(summary?.worktree)
    let shown = entered || reduceMotion
    let showsFloatingFind = model.finding
    let showsFloatingTaskCrumb = !model.finding && !showsConnectionCapsule && hasTaskCrumb
    let showsFloatingPlan = !model.finding && floatingPlan != nil
    let swarmApprovals: [SwarmPendingApproval] =
      if session.origin != .subagent, swarm.hasSwarm, !isSwarmPanelOpen {
        swarm.pendingApprovals.filter { $0.sessionId != model.id }
      } else {
        []
      }
    // 为顶部悬浮胶囊（重连、页内查找、工作流面包屑、Bot/多端/Swarm 胶囊、计划条）预留滚动内容起始边距，避免遮挡首条消息或搜索命中项。
    let topMargin: CGFloat =
      topBaseInset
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
        if start > 0 || model.hasWaitingRows || model.older != nil {
          // A hair high, so the item held in place moves no more than that.
          Color.clear.frame(height: 1)
            .background {
              ThreadListProbe(scroller: listScroller)
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .listRowInsets(EdgeInsets())
        }
        if let step, hasStepSentBack {
          StepSentBackNote(step: step).listRowInsets(rowInsets)
        }
        ThreadRows(
          model: model, track: track, scroller: listScroller, start: start, running: session.isActivelyRunning,
          waiting: waiting, shown: shown, marks: marks, insets: insets)
        Group {
          if waiting, model.items.last?.isUser == true { WorktreeWaitNote() }
          if let worktree = summary?.worktree {
            WorktreeStateCard(model: model, worktree: worktree)
          }
          if session.status == .authRequired {
            SignedOutLine(model: model, agentId: session.agentId)
          }
        }
        .listRowInsets(rowInsets)
        Group {
          if session.isActivelyRunning {
            RunStatusLine(session: session, run: model.runActivity, host: model.host)
            if session.computer?.app != nil {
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
        .modifier(EntranceRise(entered: shown, delay: 0.02 * Double(min(model.rowCount, ThreadRows.rising))))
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
        hasSideChat: session.sideChat != nil,
        replyRuns: replyRuns,
        answersInDock: docks(session),
        dockedAsks: dockedAsks(session),
        userBubbleLeadingInset: userBubbleLeadingInset,
        userBubbleAvailableWidth: userBubbleAvailableWidth,
        topMargin: topMargin,
        hideTopScrollEdgeEffect: showsVerticalRail,
        listScroller: listScroller
      )
    )
    .environment(
      \.requestAnswerer,
      session.origin == .botWork ? BotWorkApprovalContext.resolve(model: model, app: app).answerer : nil
    )
    .environment(
      \.forkFromReply,
      ForkFromReply(sessionId: model.id) { replyId in open(.fork(ForkChoiceTarget(entryId: replyId))) }
    )
    .modifier(
      SessionListScrollModifier(
        model: model,
        scrollState: scrollState,
        track: track,
        followPace: followPace,
        listScroller: listScroller,
        keyboard: keyboard,
        scrollToEnd: scrollToEnd,
        reachUp: reachUp,
        rested: trimAbove
      )
    )
    .modifier(
      SessionListSyncModifier(
        model: model,
        finder: finder,
        track: track,
        keyboard: keyboard,
        scrollState: scrollState,
        firstDrawn: start,
        revealOnOpenId: drawnLive == model.id ? model.revealOnOpen?.entryId : nil,
        sessionStatus: session.status,
        bottomHeight: bottomHeight,
        scrollToEnd: scrollToEnd,
        landAtEnd: landAtEnd,
        scrollToEntry: scrollToEntry,
        reveal: reveal,
        settleLanding: settleLanding,
        onMarkChange: { old, new in
          keepWindow(old, new)
          if scrollState.following || Self.sentByUser(old, new) {
            scrollState.follow(true)
            follow()
          } else if new.count >= old.count && !scrollState.newBelow && !Self.olderOnly(old, new) {
            scrollState.newBelow = true
          }
        },
        onSessionStatusChange: {
          if scrollState.following { follow() }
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

  /// Top inset above floating top capsules and conversation content: adds comfortable breathing
  /// room below the top display edge when vertical-bar mode collapses the top navigation bar.
  private var topBaseInset: CGFloat {
    showsVerticalRail && viewportTopSafeArea < 4 ? 14 : 8
  }

  /// 页内查找开启时为右侧大纲条预留的顶部避让高度，防止大纲刻度与触控热区压住 FindBar 右侧关闭按钮。
  private var outlineTopClearance: CGFloat {
    guard model.finding else { return 0 }
    return topBaseInset + (showsConnectionCapsule ? 40 : 0) + 48
  }

  /// 关闭页内查找：先释放输入框焦点并调度键盘对账，避免第三方输入法（如微信输入法）残留底部空白。
  private func closeFind() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    withAnimation(.easeOut(duration: 0.18)) { model.finding = false }
    finder.query = ""
    keyboard.scheduleReconcile(delayMilliseconds: 120)
  }

  @ViewBuilder
  private func threadBottomInset(_ session: SessionView) -> some View {
    KeyboardSafeBottomBar(observer: keyboard) {
      let held = heldAnswers(session)
      Group {
        // A sub-agent takes no messages; its requests are answered on their cards.
        if session.origin == .subagent {
          SubagentBar(model: model, session: session)
        } else if model.host.isArchived(model.id) {
          ArchivedBar(model: model) { deleting = true }
        } else if let summary, summary.worktree?.state == "gone" {
          WorktreeGoneBar(model: model, summary: summary) { archive(summary) }
        } else if session.status == .authRequired {
          SignInNeededCard(model: model, agentId: session.agentId)
        } else if !model.host.state.isConnected && model.host.signal == .offline {
          VStack(alignment: .leading, spacing: 8) {
            if AttachmentTray.shows(model.attachments) {
              AttachmentTray(attachments: model.attachments)
                .padding(.horizontal, 16)
            }
            AwayBar(
              host: model.host,
              since: model.host.cachedAt ?? model.cachedAt,
              continueOnAnother: hasOtherOnlineHost ? { open(.delegate) } : nil
            )
          }
        } else if session.heldOutside == true {
          HeldOutsideBar()
        } else if session.origin == .botWork {
          let approval = BotWorkApprovalContext.resolve(model: model, app: app)
          if case .direct = approval.route, let request = botWorkDockRequest {
            dock(request, answerer: approval.answerer, allowReplyInstead: false)
              .environment(\.requestAnswerer, approval.answerer)
              .transition(.move(edge: .bottom).combined(with: .opacity))
          } else {
            BotWorkReadOnlyBar(model: model, session: session)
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
          StepWaitDock(session: model, step: step) {
            ComposerArea(
              model: model, session: session, botContext: botHeader, keyboard: keyboard,
              isActiveScreen: isActiveScreen, compactHeight: viewportHeight > 0 && viewportHeight < 720)
          }
        }
      }
      .frame(maxWidth: viewportMeasurement.width > 760 ? 760 : .infinity)
      .frame(maxWidth: .infinity)
      .holdsAnswers(
        held?.id, chosen: held?.isStep == true ? model.stepDock.chosen : model.dockChosen,
        place: answersPlace,
        // Answering one here only opens the way to the next of the session's own requests. What a step,
        // a decision or a Bot's work asks was not in sight, and its Approve stands where that one did.
        answeredHere: { held?.id == model.dockRequest?.id && model.answeredHere($0) }
      ) {
        held?.isStep == true ? held?.words : model.dockRequest?.spoken(folder: model.folder)
      }
      .animation(.easeOut(duration: 0.22), value: model.dockRequest?.id)
      .animation(.easeOut(duration: 0.22), value: waitingDecision?.id)
      .animation(.easeOut(duration: 0.22), value: model.botWorkDirectRestricted)
      .animation(.easeOut(duration: 0.22), value: model.replyingInstead)
      .onChange(of: model.dockRequests.map(\.id)) { old, new in
        // A new request brings the dock back over a reply being written.
        if new.contains(where: { !old.contains($0) }) { model.replyingInstead = false }
      }
      .onChange(of: model.dockRequest?.id) { _, id in model.dockShows(id) }
      .onChange(of: held?.isStep == true ? held?.id : nil) { _, id in model.stepDock.shows(id) }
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

  private var answersPlace: AnswersPlace {
    AnswersPlace(
      page: "\(model.host.id)/\(model.id)", onScreen: isActiveScreen,
      live: model.cachedAt == nil && model.host.state.isConnected, writing: model.composing, keyboard: keyboard)
  }

  /// The answers that stand at the bottom: a request's, or those of a step that waits.
  private struct HeldAnswers {
    let id: String
    var isStep = false
    /// Read out for a step once its answers work.
    var words: String?
  }

  /// Nil while the composer or a bar without answers stands there.
  private func heldAnswers(_ session: SessionView) -> HeldAnswers? {
    guard docks(session), session.heldOutside != true,
      model.host.state.isConnected || model.host.signal != .offline
    else { return nil }
    if session.origin == .botWork { return botWorkDockRequest.map { HeldAnswers(id: $0.id) } }
    if !model.replyingInstead,
      let id = model.dockRequest?.id ?? waitingDecision?.id ?? (botApprovalDock == nil ? nil : "work")
    {
      return HeldAnswers(id: id)
    }
    return StepWaitAnswers(session: model, step: step).map {
      HeldAnswers(id: $0.id, isStep: true, words: $0.title)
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

  /// What the dock of a Bot's chat asks at the moment, by entry. Its cards come back when the dock
  /// gives way to the composer or to the bar of a computer that is away.
  private func dockedAsks(_ session: SessionView) -> [String: OpenRequest] {
    guard session.origin == .botMain, docks(session), !model.replyingInstead, session.heldOutside != true,
      model.host.state.isConnected || model.host.signal != .offline
    else { return [:] }
    let open = model.dockRequests
    if open.isEmpty {
      return waitingDecision.map { [$0.id: .decision($0)] } ?? [:]
    }
    var asks: [String: OpenRequest] = [:]
    asks.reserveCapacity(open.count)
    var suggestionIds: Set<String> = []
    for request in open {
      if let entryId = request.entryId {
        asks[entryId] = request
      } else if case .suggestion(let card) = request {
        suggestionIds.insert(card.id)
      }
    }
    if !suggestionIds.isEmpty {
      let entries = model.entries
      let start = (entries.lastIndex { if case .user = $0 { true } else { false } }).map { $0 + 1 } ?? 0
      let tail = Array(entries[start...])
      for (tool, card) in suggestions.waiting(in: tail) where suggestionIds.contains(card.id) {
        asks[tool.id] = .suggestion(card)
      }
    }
    return asks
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
      onAnswered: { model.answeredInDock(request.id) },
      replyInstead: (allowReplyInstead && replyAnswers(request))
        ? { withAnimation(.easeOut(duration: 0.22)) { model.replyingInstead = true } } : nil,
      connected: (answerer ?? model.answerer).host.state.isConnected,
      whole: model.origin == .botMain,
      own: { ownDock($0, answerer: answerer) }
    )
    .environment(\.askingProvider, ExternalProvider(agentId: model.agentId))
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
    // The user's own bubble gets more room above and below, so a turn reads apart from the last reply
    // and the bubble does not touch the answer under it.
    case .user(let entry) where isOwnBubble(entry):
      return EdgeInsets(top: 14, leading: side, bottom: 12, trailing: side)
    // The parts of a reply read as one: the space between them is the text's own.
    case .replyPart(let part):
      return EdgeInsets(
        top: part.isFirst ? rowInsets.top : 0, leading: side, bottom: part.reply != nil ? rowInsets.bottom : 0,
        trailing: side)
    default: return rowInsets
    }
  }

  /// A message drawn as the user's own bubble, not a sender's card, an event line or a sub-agent's brief.
  private func isOwnBubble(_ entry: UserEntry) -> Bool {
    entry.kettuEvent == nil && entry.from == nil && entry.kettu != true && model.origin != .subagent
  }

  private var hasStepSentBack: Bool {
    step?.view != nil && step?.sentBack != nil
  }

  private func bottomScrollTarget() -> ThreadListScrollPlan.Target? {
    guard model.thread != nil else { return nil }
    let items = model.items
    let start = drawnStart(items.count)
    return .bottom(
      expectedMinimumRows: ThreadListScrollPlan.expectedMinimumRows(
        itemCount: items.count,
        drawnStart: start,
        hasEarlierSentinel: start > 0 || model.hasWaitingRows || model.older != nil,
        hasStepSentBack: hasStepSentBack
      )
    )
  }

  private func entryScrollTarget(_ entryId: String) -> ThreadListScrollPlan.Target? {
    guard model.thread != nil else { return nil }
    let items = model.items
    let start = drawnStart(items.count)
    let hasEarlier = start > 0 || model.hasWaitingRows || model.older != nil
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
        scrollState.following && !scrollState.dragging && (!requireIdle || scrollState.phase == .idle)
      },
      resolveTarget: { bottomScrollTarget() }
    )
  }

  /// Lands a thread that just opened on its end, and checks again while its rows are measured: the
  /// first height is an estimate, and one far too tall would leave the thread at its top.
  private func landAtEnd() {
    listScroller.scrollToBottom(
      animated: false,
      stopIfUserDragging: true,
      settle: true,
      onlyIf: { scrollState.following && !scrollState.dragging },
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
      guard scrollState.following, !scrollState.dragging else { return }
      scrollToEnd(animated: true)
    }
  }

  private func jump() {
    scrollState.follow(true)
    revealTask?.cancel()
    // 暂缓流式自动跟随，避免运行态输出在跳底动画刚起步时抢占打断滚动收敛。
    followPace.pause(for: .milliseconds(450))
    listScroller.scrollToBottom(
      animated: !reduceMotion,
      stopIfUserDragging: false,
      settle: true,
      onlyIf: { scrollState.following },
      resolveTarget: { bottomScrollTarget() }
    )
  }

  /// What the jump button shows, apart from new content below, which it reads itself.
  private func jumpState(_ session: SessionView) -> JumpState {
    let status = session.status
    if status == .failed || model.endsInError { return .failed }
    if status == .awaitingPermission { return .waiting }
    if session.isActivelyRunning { return .running }
    return .idle
  }

  /// The connection just came back, which the capsule says for a moment.
  @State private var backOnline = false

  private var reconnecting: Bool { model.host.state == .reconnecting || model.host.state == .connecting }

  /// Only earlier entries came, put before the ones there.
  private static func olderOnly(_ old: EntriesMark, _ new: EntriesMark) -> Bool {
    new.count > old.count && new.edits == old.edits
  }

  static let firstDrawn = 20
  /// How many items are put above those in the list at a time.
  private static let moreDrawn = 60
  /// How many screens of the thread are kept ready above the one on screen while it is read
  /// upwards, and how few are left when a page comes in without waiting for the finger to rest.
  private static let screensAhead = 5.0
  private static let screensLeft = 2.0
  /// The entries asked of the host at a time, several of its own pages: most are steps, which take
  /// a row between them.
  private static let entriesAhead = 240

  private func drawnStart(_ count: Int) -> Int {
    let latest = max(0, count - Self.firstDrawn)
    guard windowGeneration == model.threadGeneration, let hiddenAbove else { return latest }
    return min(hiddenAbove, count)
  }

  /// A thread that changed keeps the items drawn, plus those after them; one replaced or started
  /// over shows its latest few again.
  private func keepWindow(_ old: EntriesMark, _ new: EntriesMark) {
    if windowGeneration != model.threadGeneration || new.count < old.count {
      windowGeneration = model.threadGeneration
      hiddenAbove = nil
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
    guard putInList(entryId) else { return }
    scrollState.follow(false)
    track.setFollowing(false)
    track.anchor(on: entryId)
    scrollToEntry(entryId, animated: false)
  }

  /// Reveals a message, reading back to its turn in one page first when its position is known.
  private func reveal(_ entryId: String, at pos: Int? = nil) {
    followPace.cancel()
    revealTask?.cancel()
    // Stop following before loading earlier pages so prepended items never snap the list back to the end.
    scrollState.follow(false)
    track.setFollowing(false)
    track.anchor(on: entryId)
    revealTask = Task {
      // An earlier page on its way comes in first, so loadThrough/loadOlder can run.
      scrollState.hurried = true
      defer { scrollState.hurried = false }
      var waited = 0
      while model.loadingOlder, waited < 200 {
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
      guard putInList(entryId) else { return }
      scrollState.follow(false)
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

  /// Puts the items from `start` on in the list. What is on screen stays where it is.
  private func draw(from start: Int) {
    insertingAbove {
      windowGeneration = model.threadGeneration
      hiddenAbove = max(0, start)
    }
  }

  /// Puts a message in the list with some of what is above it; false when it has not been read.
  private func putInList(_ entryId: String) -> Bool {
    let oldStart = drawnStart(model.rowCount)
    let added = model.makeWaitingRows()
    let shiftedStart = oldStart + added
    guard let index = model.items.firstIndex(where: { $0.id == entryId }) else {
      if added > 0 {
        insertingAbove {
          windowGeneration = model.threadGeneration
          hiddenAbove = shiftedStart
        }
      }
      return false
    }
    if index < shiftedStart {
      draw(from: index - Self.firstDrawn)
    } else if added > 0 {
      insertingAbove {
        windowGeneration = model.threadGeneration
        hiddenAbove = shiftedStart
      }
    }
    return true
  }

  /// Keeps earlier items ready above the screen while the user reads upwards, so the thread never
  /// ends under a fling: first those already materialized, then bounded waiting turns, then the
  /// host's earlier pages.
  private func reachUp() {
    guard scrollState.landed, !scrollState.reaching, wantsMoreAbove else { return }
    scrollState.reaching = true
    let visit = scrollState.visit
    Task {
      defer { if scrollState.visit == visit { scrollState.reaching = false } }
      while scrollState.visit == visit, wantsMoreAbove {
        let start = drawnStart(model.rowCount)
        if start > 0 {
          await restOrNearTop()
          guard scrollState.visit == visit, !listScroller.isOpening else { return }
          draw(from: min(start, drawnStart(model.rowCount)) - Self.moreDrawn)
        } else if model.hasWaitingRows {
          await restOrNearTop()
          guard scrollState.visit == visit, !listScroller.isOpening else { return }
          let currentStart = drawnStart(model.rowCount)
          if currentStart > 0 {
            draw(from: currentStart - Self.moreDrawn)
          } else if model.hasWaitingRows {
            insertingAbove {
              _ = model.makeWaitingRows(atLeastRows: Self.moreDrawn)
              windowGeneration = model.threadGeneration
              hiddenAbove = 0
            }
          }
        } else if !(await model.loadOlder(entries: Self.entriesAhead, ready: restOrNearTop)) {
          if scrollState.visit == visit { scrollState.failedAt = .now }
          return
        }
        // A thread shorter than the screen now has more to show below its new top.
        if scrollState.visit == visit, scrollState.following { scrollToEnd(animated: false) }
        // Once the list has laid them out: a page of steps alone takes little room.
        try? await Task.sleep(for: .milliseconds(100))
      }
    }
  }

  /// The user reads upwards, or sees the top, and few screens are left above. A row that opens has the
  /// list to itself meanwhile: rows put above it would take it along.
  private var wantsMoreAbove: Bool {
    guard model.session != nil, !listScroller.isOpening, !scrollState.following || !scrollState.underBar,
      listScroller.isNearTop(Self.screensAhead)
    else { return false }
    return drawnStart(model.rowCount) > 0
      || model.hasWaitingRows
      || model.older != nil && !model.loadingOlder && model.cachedAt == nil && scrollState.canAsk
  }

  /// Lets earlier items in once the thread that opened has landed, past the push and the rows'
  /// entrance. Not a view's task: SwiftUI may end that at once from the second session opened on.
  private func settleLanding() {
    guard !scrollState.landed else { return }
    let visit = scrollState.visit
    Task {
      try? await Task.sleep(for: .milliseconds(600))
      guard scrollState.visit == visit else { return }
      scrollState.landed = true
      // One short enough to show its top has what is above it put there.
      reachUp()
    }
  }

  /// Takes the items far above out of the list again once the user is back at the end.
  private func trimAbove() {
    let visit = scrollState.visit
    Task {
      try? await Task.sleep(for: .seconds(1))
      let start = model.rowCount - 2 * Self.firstDrawn
      guard scrollState.visit == visit, scrollState.following, scrollState.phase == .idle, scrollState.underBar,
        !scrollState.reaching,
        !model.finding, !outlineOpen, !outlineHeld, start - drawnStart(model.rowCount) > Self.firstDrawn
      else { return }
      draw(from: start)
      scrollToEnd(animated: false)
    }
  }

  /// Waits for the thread to rest, for a page comes in unnoticed then, unless its top is about to
  /// be reached.
  private func restOrNearTop() async {
    for _ in 0..<60
    where scrollState.phase != .idle && !scrollState.hurried && !listScroller.isNearTop(Self.screensLeft) {
      try? await Task.sleep(for: .milliseconds(50))
    }
  }

  /// Whether the user's own message just arrived at the end of the thread.
  private static func sentByUser(_ old: EntriesMark, _ new: EntriesMark) -> Bool {
    new.count > old.count && new.lastIsUser
  }

  private var projectPath: String? { summary?.projectPath ?? model.session?.projectPath }

  // MARK: The tools

  /// Opens a drawer over the page, with the keyboard away from under it.
  private func open(_ next: SessionDrawer) {
    planOpen = false
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    drawer = next
  }

  /// The tools around the session: the column beside a split layout, or a drawer.
  private func toggleTools() {
    planOpen = false
    if let tabletWorkbench { tabletWorkbench.toggle() } else { open(.tools) }
  }

  private func openLastPart() {
    guard let last = SessionPanel.lastUsed(on: model.host.id), panels.contains(last) else { return }
    openWorkbench(last.workbenchPanel)
  }

  private func openWorkbench(_ panel: WorkbenchPanel) {
    panelSummary.opened(panel)
    if let legacy = panel.legacyPanel { legacy.remember(on: model.host.id) }
    if let tabletWorkbench {
      tabletWorkbench.open(panel)
      return
    }
    switch panel {
    case .board: drawer = .board
    case .subSessions: drawer = .subSessions
    default: app.open(.workbenchPanel(ref, panel))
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

  /// Before iOS 26 the thread draws the ground under the bar itself. The bar's own material ends in a
  /// line across the page, and would lie over a Bot's picture.
  private var drawsTopGround: Bool {
    if #available(iOS 26.0, *) { return false }
    return true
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

  /// Available horizontal width for right-aligned user bubbles and sent-attachment grids inside
  /// a thread row, excluding both row margins and the bubble's leading inset.
  private var userBubbleAvailableWidth: CGFloat {
    CGFloat(
      SessionViewportLayout.userBubbleAvailableWidth(
        containerWidth: viewportMeasurement.width,
        horizontalInset: Double(threadHorizontalInset)
      )
    )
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

  /// The title says that its computer is being reached, or is just back, in the line under it.
  private var titleConnects: Bool {
    !isStep && summary != nil && model.session?.origin != .subagent && (model.host.signal.isBusy || backOnline)
  }

  /// The plan in a capsule over the thread: a Bot's chat has its picture where a title is.
  private var floatingPlan: PlanEntry? { botHeader == nil ? nil : plan }

  /// The plan in the line under the title, unless that says something about the connection.
  private var titlePlan: PlanEntry? { botHeader == nil && !titleConnects ? plan : nil }

  @ViewBuilder private var titleItem: some View {
    if renaming {
      TextField("Title", text: $newTitle)
        .font(.headline)
        .multilineTextAlignment(showsVerticalRail ? .leading : .center)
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
        .modifier(TitleGround())
    } else {
      // The plan lies over the title's lower line, so all around it still opens the session's menu.
      ZStack(alignment: showsVerticalRail ? .bottomLeading : .bottom) {
        titleLabel(planBelow: titlePlan != nil)
        if let titlePlan {
          PlanTitleLine(plan: titlePlan, phase: phase, popoverWidth: planPopoverWidth, open: $planOpen)
            .transition(.opacity)
        }
      }
      .modifier(TitleGround())
      .frame(maxWidth: titleWidth, alignment: showsVerticalRail ? .leading : .center)
      // A thread that opens with a plan shows it at once.
      .animation(entered ? .easeOut(duration: 0.2) : nil, value: titlePlan == nil)
    }
  }

  @ViewBuilder private func titleLabel(planBelow: Bool) -> some View {
    let project = titleProject
    let hostName = model.host.displayName.isEmpty ? nil : model.host.displayName
    let reach = planBelow ? PlanTitleLine.reach : 0
    if isStep {
      let stepTitle =
        summary?.task?.resolvedStepTitle(
          stepName: step?.stepName,
          sessionTitle: sessionTitle(summary: summary, session: model.session)
        ) ?? step?.stepName ?? displayTitle
      PopButton(items: titleMenu) {
        StepTitleLabel(
          title: stepTitle,
          branch: step?.summary?.branch ?? summary?.branch,
          projectName: project?.name,
          projectIcon: project?.icon,
          hostName: hostName,
          hostInfo: model.host.info,
          planBelow: planBelow
        )
        .padding(.vertical, reach)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityHint("Opens the session menu")
    } else if model.session?.origin == .subagent || summary == nil {
      SessionTitleLabel(
        title: displayTitle, branch: nil, pr: nil,
        subagentOf: model.session?.origin == .subagent
          ? model.session?.parentId.flatMap { model.host.summary($0)?.title } ?? String(localized: "its session") : nil,
        opens: false, leading: showsVerticalRail, planBelow: planBelow
      )
      .padding(.vertical, reach)
    } else {
      PopButton(items: titleMenu) {
        SessionTitleLabel(
          title: displayTitle, branch: summary?.branch, pr: summary?.pr,
          projectName: project?.name, projectIcon: project?.icon,
          hostName: hostName, hostInfo: model.host.info,
          subSessionOf: parent?.shownTitle,
          connecting: titleConnects ? model.host : nil, back: backOnline,
          openOn: (viewers?.count ?? 0) + 1,
          hideViewersInSubtitle: showsAlsoOpenPill,
          showViewers: { open(.viewers) },
          leading: showsVerticalRail, planBelow: planBelow
        )
        .padding(.vertical, reach)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityHint("Opens the session menu")
    }
  }

  private func startRename() {
    newTitle = summary?.title ?? model.session?.title ?? ""
    renaming = true
  }

  /// Saves the title typed in the bar; an empty one goes back to the agent's own.
  private func finishRename() {
    guard renaming else { return }
    renaming = false
    titleFocused = false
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
    return session.status == .failed || session.error != nil || model.endsInError
  }

  /// The menu at the title: where the session belongs and what its turn needs, its name and place in
  /// the lists, the ways into it, the rest behind More, and last what puts it away.
  private func titleMenu() -> [PopItem] {
    guard let summary else { return [] }
    let groups = [
      belongs(summary), namesAndPins(summary),
      waysIn(summary) + [.more(String(localized: "More"), icon: .more, more(summary))],
      endings(summary),
    ].filter { !$0.isEmpty }
    return Array(groups.joined(separator: [.line]))
  }

  private func belongs(_ summary: SessionSummary) -> [PopItem] {
    var items: [PopItem] = []
    if let task = step?.summary {
      items.append(.row(String(localized: "Open task"), icon: .flowchart) { openTask(task.id) })
    } else if summary.isBotWork {
      if let botId = summary.bot?.botId, case let home = summary.bot?.homeHostId ?? model.host.id,
        app.host(home)?.bot(botId) != nil
      {
        items.append(
          .row(String(localized: "Open Bot chat"), icon: .bot) { goTo(.bot(BotRef(hostId: home, botId: botId))) })
      }
      items.append(
        .row(String(localized: "Move to regular session"), icon: .unlink) {
          Task {
            guard await model.host.detachBotSession(summary.id) else { return }
            toast = MarketToast(text: String(localized: "Moved to regular sessions"), ok: true)
          }
        })
    } else {
      if let parent {
        items.append(
          .row(String(localized: "Open parent session"), icon: .back) {
            goTo(.session(SessionRef(hostId: model.host.id, sessionId: parent.id)))
          })
      }
      if summary.origin != .botMain, summary.origin != .routine, let project = menuProjectTarget(for: summary) {
        items.append(
          .row(String(localized: "Open project"), icon: .folder) { openProject(path: project.path) })
      }
    }
    if canRetry { items.append(.row(String(localized: "Retry"), icon: .refresh) { model.retry() }) }
    if model.session?.status.isRunning == true {
      items.append(.row(String(localized: "Stop"), icon: .stop) { model.stop() })
    }
    return items
  }

  private func namesAndPins(_ summary: SessionSummary) -> [PopItem] {
    var items = [PopItem.row(String(localized: "Rename…"), icon: .edit, action: startRename)]
    // Only top-level user sessions can be pinned; sub-sessions, task steps, routines, and Bot work cannot.
    if !isStep, summary.parentId == nil, summary.origin == .user {
      let host = model.host
      let pinModel = PinMenuModel.build(
        PinMenuInput(
          kind: .session(scratch: summary.scratch),
          current: summary.effectivePinScope,
          showsComputerLevel: app.showsComputerLevel,
          supportsSidebarPins: host.supportsSidebarPins,
          computerName: host.displayName
        )
      )
      items.append(
        PinPopMenuItems.item(
          model: pinModel,
          disabled: !host.state.isConnected,
          onPick: { app.pinSession(host, summary, to: $0) },
          onUnpin: { app.pinSession(host, summary, to: nil) }
        )
      )
    }
    if let muted = NotificationsModel.shared.states[model.host.id]?.choices.muted.contains(summary.id) {
      items.append(
        .row(muted ? String(localized: "Unmute") : String(localized: "Mute"), icon: muted ? .bell : .bellOff) {
          Task { try? await NotificationsModel.shared.setMuted(!muted, session: summary.id, on: model.host) }
        })
    }
    return items
  }

  private func waysIn(_ summary: SessionSummary) -> [PopItem] {
    var items: [PopItem] = [
      .row(String(localized: "Find in session"), icon: .search) { model.finding = true },
      .row(String(localized: "Session info"), icon: .info) { open(.info) },
      .row(String(localized: "Export conversation…"), icon: .share) { open(.export) },
    ]
    let prs = summary.menuPullRequests
    if prs.count > 1 {
      items.append(
        .more(
          String(localized: "Pull requests"), icon: .pr, value: prs.count.formatted(),
          prs.map { pr in
            let state = pr.state ?? "open"
            return .row(
              "\(pr.repo) #\(pr.number)",
              art: Image(icon: PullRequestLook.icon(state)).font(Typography.icon(17))
                .foregroundStyle(PullRequestLook.color(state)),
              value: pr.failing ? String(localized: "Checks failed") : PullRequestLook.stateName(state).capitalized,
              warm: pr.failing
            ) { open(.pullRequest(PullRequestTarget(url: pr.url))) }
          }))
    } else if let pr = prs.first {
      items.append(
        .row(String(localized: "Pull request"), icon: .pr, value: "#\(pr.number)") {
          open(.pullRequest(PullRequestTarget(url: pr.url)))
        })
    }
    return items
  }

  private func more(_ summary: SessionSummary) -> [PopItem] {
    var items: [PopItem] = [
      .row(
        String(localized: "Outline"), icon: .outline,
        value: outline.rows.isEmpty ? nil : outline.rows.count.formatted()
      ) { open(.outline) }
    ]
    if supportsNativeBranches {
      items.append(
        .row(
          String(localized: "Branches"), icon: .branch,
          value: nativeBranchCount.flatMap { $0 > 0 ? $0.formatted() : nil }
        ) { open(.branches) })
    }
    items.append(.row(String(localized: "New sub-session"), icon: .subsession) { app.open(.newSubSession(ref)) })
    if canFork(summary) {
      items.append(
        .row(String(localized: "Fork…"), icon: .gitFork) { open(.fork(ForkChoiceTarget(entryId: nil))) })
    }
    items.append(
      .row(String(localized: "Continue on another computer…"), icon: .swap) { open(.delegate) })
    let unread = summary.attention == .unread
    items.append(
      .row(unread ? String(localized: "Mark as read") : String(localized: "Mark as unread"), icon: .circle) {
        model.host.markUnread(summary.id, !unread)
      })
    items.append(.line)
    if let resume = ResumeCommand.of(summary) {
      items.append(
        .row(String(localized: "Copy resume command"), icon: .copy) {
          UIPasteboard.general.string = resume
          toast = MarketToast(text: String(localized: "Copied the resume command"), ok: true)
        })
    }
    items.append(
      .row(String(localized: "Copy session ID"), icon: .copy) {
        UIPasteboard.general.string = summary.id
        toast = MarketToast(text: String(localized: "Copied the session ID"), ok: true)
      })
    if !isStep, summary.parentId == nil, summary.worktree?.canRemove == true {
      items.append(
        .row(String(localized: "Remove worktree…"), icon: .folderRemove) { open(.removeWorktree(summary)) })
    }
    return items
  }

  /// A step's session goes with its task: no archive or delete of its own.
  private func endings(_ summary: SessionSummary) -> [PopItem] {
    guard !isStep else { return [] }
    var items: [PopItem] = []
    if summary.parentId == nil {
      items.append(
        .row(String(localized: "Archive"), icon: .archive) { archive(summary) })
    }
    items.append(.row(String(localized: "Delete…"), icon: .trash, danger: true) { deleting = true })
    return items
  }

  /// Archives from this page, asking first while that would stop something. The page is left once
  /// the session is archived.
  private func archive(_ summary: SessionSummary) {
    if let ask = ArchiveAsk(host: model.host, stopping: summary) {
      archiving = ask
    } else {
      app.archive(model.host, summary)
      goBack()
    }
  }

  /// Opens a page, or goes back to it when it is the one right under this.
  private func goTo(_ route: AppRoute) {
    if hasBackButton, app.isDirectlyBelowCurrent(route) { dismiss() } else { app.open(route) }
  }

  /// Whether the agent forks a whole session; a host that does not say keeps Fork, as before.
  private func canFork(_ summary: SessionSummary) -> Bool {
    model.host.agents.first { $0.id == summary.agentId }?.capabilities?.forkSession != false
  }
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
  @Binding var viewportTopSafeArea: CGFloat
  @Binding var systemVerticalBarEdge: SessionVerticalBarEdge?
  let keyboard: KeyboardInsetObserver
  let showsBadgedBackButton: Bool
  let allowInteractivePop: Bool

  func body(content: Content) -> some View {
    content
      .background {
        Palette.app.ignoresSafeArea()
        ThemeBackgroundLayer(region: .thread, fallbackRegion: .window)
          .ignoresSafeArea()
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
      .onGeometryChange(for: CGFloat.self) { proxy in
        GeometrySafety.nonNegativeFinite(proxy.safeAreaInsets.top)
      } action: { top in
        if GeometrySafety.valueChangedMeaningfully(from: viewportTopSafeArea, to: top) {
          viewportTopSafeArea = top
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
      .toolbarVisibility(.hidden, for: .bottomBar)
      .navigationBarBackButtonHidden(showsBadgedBackButton)
      .background {
        InteractivePopEnabler(enabled: showsBadgedBackButton, allowPop: allowInteractivePop)
          .frame(width: 0, height: 0)
          .accessibilityHidden(true)
      }
  }
}

/// What an action in the thread just did, for a moment under the bar.
private struct FlashedPill: ViewModifier {
  let model: SessionModel
  let topInset: CGFloat
  let reduceMotion: Bool

  func body(content: Content) -> some View {
    content
      .overlay(alignment: .top) {
        if let flashed = model.flashed {
          HStack(spacing: 7) {
            Image(icon: .check).font(Typography.icon(13)).foregroundStyle(Palette.ok)
            Text(verbatim: flashed.text).font(.system(size: 14, weight: .medium)).foregroundStyle(Palette.ink)
          }
          .padding(.horizontal, 14)
          .frame(height: 38)
          .kettuGlass(in: Capsule())
          .padding(.top, topInset)
          .underBotHeader()
          .id(flashed.id)
          .transition(.move(edge: .top).combined(with: .opacity))
          .accessibilityAddTraits(.isStaticText)
          .onAppear { AccessibilityNotification.Announcement(flashed.text).post() }
        }
      }
      .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: model.flashed)
  }
}

/// The title at the top of the page itself, where the bar is a column at the side and holds only
/// buttons. The thread fades out under it.
private struct RailTitle: ViewModifier {
  let title: AnyView?

  func body(content: Content) -> some View {
    content.safeAreaInset(edge: .top, spacing: 0) {
      if let title {
        title
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 20)
          .padding(.top, 10)
          .padding(.bottom, 6)
          .background {
            LinearGradient(
              stops: [.init(color: Palette.app, location: 0.7), .init(color: Palette.app.opacity(0), location: 1)],
              startPoint: .top, endPoint: .bottom
            )
            .padding(.bottom, -14)
            .ignoresSafeArea(.container, edges: [.top, .horizontal])
            .allowsHitTesting(false)
          }
      }
    }
  }
}

/// Session identity reset, bottom toast/failure feedback overlays, and keyboard inset anchoring.
private struct SessionFeedbackAndKeyboardModifier: ViewModifier {
  let model: SessionModel
  let app: AppModel
  let externalBackfillKey: String?
  let bottomHeight: CGFloat
  let keyboard: KeyboardInsetObserver
  @Binding var toast: MarketToast?
  let onSessionIdChange: () -> Void

  func body(content: Content) -> some View {
    content
      .onChange(of: model.id) { onSessionIdChange() }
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

/// A project file opened from a link or attachment in the session, remembering the matched root.
private struct OpenedSessionFile: Identifiable, Hashable {
  let projectPath: String
  let target: FileTarget
  var id: String { "\(projectPath)::\(target.id)" }
}

/// A non-image blob or host-side attachment opened from the session thread.
private enum OpenedSessionAttachment: Identifiable, Hashable {
  case blob(sessionId: String, hash: String, name: String, mimeType: String?)
  case hostFile(path: String)

  var id: String {
    switch self {
    case .blob(let sessionId, let hash, _, _): "blob:\(sessionId):\(hash)"
    case .hostFile(let path): "host:\(path)"
    }
  }
}

/// The pages a session opens over itself at full height.
private struct SessionSheetsModifier: ViewModifier {
  let model: SessionModel
  @Binding var openedFile: OpenedSessionFile?
  @Binding var openedAttachment: OpenedSessionAttachment?

  func body(content: Content) -> some View {
    content
      .sheet(item: $openedFile) { opened in
        NavigationStack {
          FilePreview(host: model.host, projectPath: opened.projectPath, target: opened.target, change: nil)
            .toolbar {
              ToolbarItem(placement: .cancellationAction) {
                Button("Close", image: .close) { openedFile = nil }
              }
            }
        }
        .popHost()
      }
      .sheet(item: $openedAttachment) { opened in
        switch opened {
        case .blob(let sessionId, let hash, let name, let mimeType):
          SentAttachmentSheet(host: model.host, sessionId: sessionId, hash: hash, name: name, mimeType: mimeType)
        case .hostFile(let path):
          DeliveredFileSheet(host: model.host, path: path)
        }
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
        .popHost()
      }
  }
}

/// What a link in a reply opens, and how many branches the agent keeps.
private struct SessionLinksModifier: ViewModifier {
  let model: SessionModel
  let drawnLive: String?
  let supportsNativeBranches: Bool
  @Binding var drawer: SessionDrawer?
  @Binding var nativeBranchCount: Int?
  let openFileLink: (URL) -> Bool
  let openAttachment: (Attachment) -> Void

  func body(content: Content) -> some View {
    content
      .environment(
        \.openPullRequest,
        OpenPullRequestAction { url in
          guard let found = GitHubReference(link: url) else { return false }
          drawer = .pullRequest(PullRequestTarget(url: found.url, issue: found.kind == .issue))
          return true
        }
      )
      .environment(
        \.openPluginLink,
        OpenPluginLinkAction { url in
          guard let found = HostPlugins.of(model.host).link(for: url) else { return false }
          drawer = .plugin(PluginLinkTarget(url: url.absoluteString, plugin: found.plugin, link: found.link))
          return true
        }
      )
      .environment(
        \.openFileLink,
        OpenFileLinkAction { url in openFileLink(url) }
      )
      .environment(
        \.openAttachment,
        OpenAttachmentAction { attachment in openAttachment(attachment) }
      )
      .environment(\.githubReferences, model.host.references)
      .environment(\.threadRefs, model.host.threadRefs)
      .task(id: "\(drawnLive ?? ""):\(supportsNativeBranches)") {
        guard drawnLive == model.id, supportsNativeBranches, model.host.state.isConnected else { return }
        if let result = try? await model.host.client.branches(model.id), !result.nodes.isEmpty {
          nativeBranchCount = result.nodes.count
        }
      }
  }
}

/// Tracks UIKit dimming (for modal sheets/alerts) and the hosting window (for non-dimmed popovers).
private struct DimWatch: UIViewRepresentable {
  @Binding var isDimmed: Bool
  let windowBox: WindowBox

  func makeUIView(context: Context) -> Watch { Watch() }

  func updateUIView(_ view: Watch, context: Context) {
    view.changed = { isDimmed = $0 }
    view.windowBox = windowBox
    windowBox.window = view.window
  }

  final class WindowBox {
    weak var window: UIWindow?
  }

  final class Watch: UIView {
    var changed: (Bool) -> Void = { _ in }
    weak var windowBox: WindowBox?

    override func didMoveToWindow() {
      super.didMoveToWindow()
      windowBox?.window = window
      let dimmed = tintAdjustmentMode == .dimmed
      DispatchQueue.main.async { self.changed(dimmed) }
    }

    override func tintColorDidChange() {
      super.tintColorDidChange()
      let dimmed = tintAdjustmentMode == .dimmed
      // Not while SwiftUI updates the view, where state cannot be set.
      DispatchQueue.main.async { self.changed(dimmed) }
    }
  }
}

/// Wires iPadOS/iOS hardware keyboard shortcut notifications to the active `SessionScreen`.
private struct SessionKeyboardShortcutsModifier: ViewModifier {
  let model: SessionModel
  let app: AppModel
  let suggestions: SuggestionCards
  let botWorkDockRequest: OpenRequest?
  let isActiveScreen: Bool
  let hasTabletWorkbench: Bool
  @Binding var drawer: SessionDrawer?
  let closeFind: () -> Void
  let openWorkbench: (WorkbenchPanel) -> Void
  @Environment(\.popState) private var pop
  /// A sheet or dialog dims the page: `esc` is its to take.
  @State private var isDimmed = false
  @State private var windowBox = DimWatch.WindowBox()

  /// The active blocking request to decline on `esc`, paired with the answerer that owns it.
  private var waitingRequestTarget: (request: OpenRequest, answerer: RequestAnswerer)? {
    guard let session = model.session, session.heldOutside != true else { return nil }
    if session.origin == .botWork {
      let approval = BotWorkApprovalContext.resolve(model: model, app: app)
      guard case .direct = approval.route, let request = botWorkDockRequest else { return nil }
      return (request, approval.answerer)
    }
    let request =
      if let dock = model.dockRequest, !dock.calm {
        dock
      } else {
        model.openRequests.first { !$0.calm }
      }
    guard let request else { return nil }
    return (request, model.answerer)
  }

  /// Whether any blocking request is waiting in this session (including read-only bot work sessions).
  private var hasWaitingRequest: Bool {
    guard let session = model.session else { return false }
    if session.origin == .botWork {
      return botWorkDockRequest != nil || session.status == .awaitingPermission
    }
    return waitingRequestTarget != nil || session.status == .awaitingPermission
  }

  /// Resolves the decline action for a waiting request without stopping the turn, matching desktop.
  private func declineAction(for request: OpenRequest, answerer: RequestAnswerer) -> (() -> Void)? {
    guard answerer.host.state.isConnected else { return nil }
    if let decline = request.answers(answerer, drafts: model.requestDrafts).first(where: { $0.role == .decline }) {
      return decline.action
    }
    switch request {
    case .plan(let tool):
      guard let permission = tool.permission,
        let option = SessionEscapePolicy.declineOption(in: permission.options, preferNote: true)
      else { return nil }
      return { answerer.permission(permission.requestId, option, note: nil) }
    case .mcpAsk(let tool):
      guard let permission = tool.permission,
        let option = SessionEscapePolicy.declineOption(in: permission.options)
      else { return nil }
      return { answerer.permission(permission.requestId, option) }
    case .publish(let entry):
      return {
        Task {
          try? await model.host.client.answerPublish(
            model.id, entryId: entry.id, decision: .later, visibility: nil, notes: nil, handle: nil)
        }
      }
    case .report(let entry):
      return {
        Task { try? await model.host.client.answerReport(model.id, entryId: entry.id, outcome: .skipped) }
      }
    case .suggestion(let card):
      guard !card.answer.isStarting else { return nil }
      let reply: KettuKit.WorkflowSuggestion.Reply = card.purpose == .save ? .notSave : .decline
      return {
        Task { try? await suggestions.answer(card, reply, session: model.session) }
      }
    case .genui(let entry):
      return {
        Task { try? await model.genUiDismiss(entryId: entry.id) }
      }
    case .questions, .decision:
      return nil
    default:
      return nil
    }
  }

  /// Puts away any presented cover or in-session overlay first, declines a waiting request without
  /// stopping the turn, and only stops the running turn when no request is waiting.
  private func escape() {
    let presented = topmostPresentedViewController
    let target = waitingRequestTarget
    let decline = target.flatMap { declineAction(for: $0.request, answerer: $0.answerer) }
    let action = SessionEscapePolicy.resolve(
      SessionEscapePolicy.State(
        status: model.session?.status,
        hasPresentedCover: presented != nil,
        canDismissPresented: presented.map(Self.canDismissPresented) ?? false,
        isPopMenuOpen: pop?.open == true,
        isHistoryOpen: model.historyOpen,
        isFinding: model.finding,
        hasDrawer: drawer != nil,
        hasWaitingRequest: hasWaitingRequest,
        canDenyWaitingRequest: decline != nil,
        hasActiveComposerDraft: model.composing && model.hasDraftContent
      )
    )
    switch action {
    case .dismissPresented:
      presented?.dismiss(animated: true)
    case .closePopMenu:
      pop?.close()
    case .closeHistory:
      model.historyOpen = false
    case .closeFind:
      closeFind()
    case .closeDrawer:
      drawer = nil
    case .denyWaitingRequest:
      if let target, let decline {
        model.answeredInDock(target.request.id)
        decline()
      }
    case .stopTurn:
      model.stop()
    case .ignore:
      break
    }
  }

  /// Topmost presented view controller over this session's window, including non-dimmed popovers
  /// presented from child navigation or split view controllers.
  private var topmostPresentedViewController: UIViewController? {
    let root =
      windowBox.window?.rootViewController
      ?? UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }?
      .keyWindow?.rootViewController
      ?? UIApplication.shared.connectedScenes
      .compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }
      .first
    return root.flatMap(Self.topmostPresented(from:))
  }

  private static func topmostPresented(from controller: UIViewController) -> UIViewController? {
    if let presented = controller.presentedViewController, !presented.isBeingDismissed {
      return topmostPresented(from: presented) ?? presented
    }
    for child in controller.children {
      if let presented = topmostPresented(from: child) {
        return presented
      }
    }
    return nil
  }

  private static func canDismissPresented(_ controller: UIViewController) -> Bool {
    guard !(controller is UIAlertController), !controller.isModalInPresentation else { return false }
    if let presentation = controller.presentationController,
      presentation.delegate?.presentationControllerShouldDismiss?(presentation) == false
    {
      return false
    }
    return true
  }

  func body(content: Content) -> some View {
    let enabled = SessionEscapePolicy.isShortcutEnabled(
      isActiveScreen: isActiveScreen,
      isDimmed: isDimmed,
      status: model.session?.status,
      hasWaitingRequest: hasWaitingRequest
    )
    content
      // Registered only while there is a turn to stop or a waiting request to decline, so `esc` is
      // otherwise left to the system.
      .background {
        Button("Stop active session", action: escape)
          .keyboardShortcut(.escape, modifiers: [])
          .disabled(!enabled)
          .opacity(0.001)
          .frame(width: 0, height: 0)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
      .background {
        DimWatch(isDimmed: $isDimmed, windowBox: windowBox).frame(width: 0, height: 0).accessibilityHidden(true)
      }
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
        if case .outline = drawer { drawer = nil } else { drawer = .outline }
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
            TerminalsModel.of(model.host)?.turn(to: id, of: model.id)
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
      .task(id: model.session == nil) {
        guard model.session != nil, !entered else { return }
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
  @Binding var archiving: ArchiveAsk?
  let onWindowPresence: (Bool) -> Void
  let onDeleted: () -> Void
  let onArchived: () -> Void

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
      .sheet(item: $archiving) { ask in ArchiveSheet(ask: ask, archived: onArchived) }
  }
}

/// 对话级悬浮层（跳底胶囊、顶部悬浮条栈、历史加载指示、大纲进度条与列表）。
private struct SessionConversationOverlaysModifier: ViewModifier {
  // Never the thread itself: SwiftUI compares what a modifier holds on each draw, entry by entry.
  let model: SessionModel
  let offline: Bool
  let scroll: ScrollTracking
  let docksSession: Bool
  let jumpState: JumpState
  let outline: SessionOutline
  let finder: SessionFinder
  let track: OutlineTrack
  let outlineTrailingClearance: CGFloat
  let outlineTopClearance: CGFloat
  let topBaseInset: CGFloat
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
        JumpLayer(
          model: model, scroll: scroll, docksSession: docksSession, hasWaitingDecision: hasWaitingDecision,
          state: jumpState, reduceMotion: reduceMotion, jump: jump)
      }
      .overlay(alignment: .top) {
        topFloatingStack.underBotHeader()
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
          .underBotHeader(grows: true)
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
        .underBotHeader(grows: true)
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
      EarlierPageSpinner(model: model, scroll: scroll)
        .padding(.top, hasTopCapsule ? 2 : 4)
    }
    .padding(.top, topBaseInset)
    .frame(maxWidth: .infinity)
    .animation(.easeOut(duration: 0.2), value: plan == nil)
    .animation(.easeOut(duration: 0.2), value: model.finding)
    .animation(.easeOut(duration: 0.2), value: hasTaskCrumb)
    .animation(.easeOut(duration: 0.2), value: botWorkPillView != nil)
    .animation(.easeOut(duration: 0.2), value: alsoOpenPillView != nil)
    .animation(.easeOut(duration: 0.2), value: swarmPillView != nil)
    .animation(.easeOut(duration: 0.2), value: offline)
    .animation(.easeOut(duration: 0.2), value: model.host.signal)
    .animation(.easeOut(duration: 0.2), value: backOnline)
  }
}

/// The button back to the end of the thread, on its own so scrolling draws only it.
private struct JumpLayer: View {
  let model: SessionModel
  let scroll: ScrollTracking
  let docksSession: Bool
  let hasWaitingDecision: Bool
  let state: JumpState
  let reduceMotion: Bool
  let jump: () -> Void

  var body: some View {
    Group {
      if scroll.farFromEnd {
        Group {
          if docksSession, (model.dockRequest != nil || hasWaitingDecision), !model.replyingInstead {
            WaitingBelowChip(agentName: model.agentName) { jump() }
          } else {
            JumpButton(state: state == .idle && scroll.newBelow ? .newBelow : state) { jump() }
          }
        }
        .padding(.bottom, 12)
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.8)))
      }
    }
    // The animation covers the floating button alone, not the whole thread's list.
    .animation(.easeOut(duration: 0.18), value: scroll.farFromEnd)
  }
}

/// Shown at the very top of the thread while its earlier page is on its way, which is asked for well
/// before the top is reached.
private struct EarlierPageSpinner: View {
  let model: SessionModel
  let scroll: ScrollTracking

  var body: some View {
    let shown = model.loadingOlder && !scroll.underBar
    Group {
      if shown { ProgressView().allowsHitTesting(false).transition(.opacity) }
    }
    .animation(.easeOut(duration: 0.15), value: shown)
  }
}

/// The conversation's rows, on their own so a reply being written draws them again and not the whole
/// screen with its composer.
private struct ThreadRows: View {
  let model: SessionModel
  let track: OutlineTrack
  let scroller: ThreadListScroller
  /// The first item in the list.
  let start: Int
  let running: Bool
  /// The user's message waits for its worktree.
  let waiting: Bool
  let shown: Bool
  let marks: (ConversationItem) -> ThreadMarks
  let insets: (ConversationItem) -> EdgeInsets

  /// Only the blocks that can be on screen at the end rise, top to bottom, 20 ms apart.
  static let rising = 14

  var body: some View {
    let items = model.items
    let last = items.last?.id
    let rises = Dictionary(
      items.suffix(Self.rising).enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { $1 })
    ForEach(items[min(start, items.count)...]) { item in
      // One row whatever the item draws, so the list counts its rows by their items alone and makes
      // only those near the screen. The space around is the content's, so an item that draws nothing
      // takes none.
      VStack(alignment: .leading, spacing: 0) {
        ConversationItemView(item: item, model: model, latest: running && item.id == last)
          // Only a row whose item changed is drawn again, not every row each time one does.
          .equatable()
          .environment(\.threadMarks, marks(item))
          .opacity(waiting && item.isUser ? 0.5 : 1)
          .modifier(EntranceRise(entered: shown, delay: 0.02 * Double(rises[item.id] ?? 0)))
          .modifier(ReadingMark(item: item, track: track))
          .padding(insets(item))
      }
      .opensInPlace(in: scroller)
      .listRowInsets(EdgeInsets())
    }
  }
}

/// Appearance, environment values, and container probe for the conversation `List`.
private struct SessionListStyleModifier: ViewModifier {
  let model: SessionModel
  let hasSideChat: Bool
  let replyRuns: ReplyRuns?
  let answersInDock: Bool
  let dockedAsks: [String: OpenRequest]
  let userBubbleLeadingInset: CGFloat
  let userBubbleAvailableWidth: CGFloat
  let topMargin: CGFloat
  let hideTopScrollEdgeEffect: Bool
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
      .environment(\.dockedAsks, dockedAsks)
      .environment(\.sessionUserBubbleLeadingInset, userBubbleLeadingInset)
      .environment(\.sessionUserBubbleAvailableWidth, userBubbleAvailableWidth)
      .buttonStyle(.borderless)
      // Room for the capsule that floats over the top of the thread; the task's crumb takes its own.
      .contentMargins(.top, topMargin, for: .scrollContent)
      .kettuScrollEdgeSoftTop()
      .kettuScrollEdgeTopHidden(hideTopScrollEdgeEffect)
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
  let model: SessionModel
  let scrollState: ScrollTracking
  let track: OutlineTrack
  let followPace: FollowPace
  let listScroller: ThreadListScroller
  let keyboard: KeyboardInsetObserver
  let scrollToEnd: (Bool, Bool) -> Void
  let reachUp: () -> Void
  let rested: () -> Void

  @Environment(\.botHeader) private var botHeader

  func body(content: Content) -> some View {
    content
      .onChange(of: botHeader.map(ObjectIdentifier.init), initial: true) {
        listScroller.drag.moved = botHeader.map { header in { header.dragged($0, began: $1) } }
      }
      .onAppear {
        listScroller.opening = { [scrollState, followPace, track] now in
          if now { followPace.cancel() }
          scrollState.follow(!now && scrollState.toEnd < 40)
          track.setFollowing(scrollState.following)
          if !now { reachUp() }
        }
      }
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
        scrollState.toEnd = new
        if (new > 120) != scrollState.farFromEnd { scrollState.farFromEnd = new > 120 }
        // Following stops on the user's own drag up, never on new output.
        if scrollState.dragging && new > oldToEnd + 2 && scrollState.following {
          scrollState.follow(false)
        } else if scrollState.following && !scrollState.dragging && scrollState.landed && new > oldToEnd + 2
          && listScroller.isTakenElsewhere && scroll.movedUp(since: old)
        {
          // A tap on the status bar, or VoiceOver, takes the thread up without a drag.
          scrollState.follow(false)
        } else if scrollState.following && !scrollState.dragging && scrollState.phase == .idle
          && (new > oldToEnd + 2 || new > max(oldToEnd, 2) && !scroll.movedUp(since: old))
        {
          // A row that grew once drawn, as a card that reads its state, keeps the end in view. So does
          // one that grows little by little, as while the thread's rows rise when it opens.
          scrollToEnd(false, true)
        }
        if new < 40, !listScroller.isOpening { scrollState.follow(true) }
        track.setFollowing(scrollState.following)
        track.apply(scroll)
        reachUp()
      }
      .onDisappear { model.isScrolling = false }
      .onChange(of: scrollState.following, initial: true) { _, now in
        track.setFollowing(now)
      }
      .onScrollGeometryChange(for: Bool.self) {
        $0.contentOffset.y + $0.contentInsets.top > 4
      } action: { _, now in
        scrollState.underBar = now
        // One too short to scroll shows its top at once.
        if !now { reachUp() }
      }
      .overlay(alignment: .top) {
        // 仅在 iOS 18 绘制顶部白底渐隐层；iOS 26+ 统一依赖液态玻璃导航栏自然承接滚动边缘。
        if #unavailable(iOS 26.0) {
          TopBarGround(shown: scrollState.underBar)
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
        model.isScrolling = phase == .interacting || phase == .decelerating
        if phase == .idle {
          keyboard.reconcileIfNeeded()
          rested()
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
  let firstDrawn: Int
  let revealOnOpenId: String?
  let sessionStatus: SessionStatus
  let bottomHeight: CGFloat
  let scrollToEnd: (Bool, Bool) -> Void
  let landAtEnd: () -> Void
  let scrollToEntry: (String, Bool) -> Void
  let reveal: (String, Int?) -> Void
  let settleLanding: () -> Void
  let onMarkChange: (EntriesMark, EntriesMark) -> Void
  let onSessionStatusChange: () -> Void

  func body(content: Content) -> some View {
    content
      .onChange(of: model.items.dropFirst(firstDrawn).first?.id) {
        // Items came above, or went: the list keeps what is on screen in place.
        track.invalidateOffscreen()
      }
      .onAppear {
        if scrollState.following { landAtEnd() }
        settleLanding()
      }
      .onChange(of: finder.current) { _, target in
        guard model.finding, let target else { return }
        scrollState.follow(false)
        reveal(target, finder.position(of: target))
      }
      .task(id: revealOnOpenId) {
        // A search hit opened the session on one of its messages, once its live thread is drawn.
        guard revealOnOpenId != nil, let target = model.revealOnOpen else { return }
        model.revealOnOpen = nil
        scrollState.follow(false)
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
        guard scrollState.following else { return }
        // On the next turn, once the list has the new inset.
        scrollToEnd(false, false)
      }
      .background {
        KeyboardShowFollow(observer: keyboard) {
          guard scrollState.following, !scrollState.dragging else { return }
          scrollToEnd(false, false)
          // Re-scroll once the keyboard lift finishes so the latest message stays clear of the composer.
          Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(280))
            guard scrollState.following, !scrollState.dragging else { return }
            scrollToEnd(false, false)
          }
        }
      }
  }
}

/// The bar's tools button, on its own so a new change or the split column opening redraws only it.
/// A long press goes straight to the part last used.
private struct SessionToolsButton: View {
  let panelSummary: PanelSummary
  let open: () -> Void
  let openLast: () -> Void
  @Environment(\.tabletWorkbench) private var tabletWorkbench

  var body: some View {
    if !(tabletWorkbench?.isOpen == true && tabletWorkbench?.isDocked == true) {
      Button(action: open) {
        PanelButtonLabel(dot: panelSummary.hasNew, column: tabletWorkbench != nil)
      }
      .simultaneousGesture(
        LongPressGesture(minimumDuration: 0.5).onEnded { _ in openLast() }
      )
      .accessibilityLabel("Tools")
      .accessibilityAction(named: Text("Open the last part used")) { openLast() }
    }
  }
}
