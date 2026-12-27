import KettuKit
import SwiftUI

/// The list beside the page, on iPad and on an open iPhone Duo. The list is the iPhone's own tabs;
/// what is opened from it takes the page's place, and what a page opens goes on top of it.
/// - Three columns (from 1100 pt): list, page and Workbench.
/// - Two columns: list and page. The Workbench comes in on the right as the list slides out on the
///   left, so the page keeps its width and a long session is not laid out again.
/// - One column (an open iPhone Duo or an iPad upright): the page, with the list as a card that
///   slides over it and the Workbench as a card on the right. With nothing open, the tabs.
/// - An artifact fills the window.
struct SplitMain: View {
  @Environment(AppModel.self) private var app
  @State private var workbench = TabletWorkbenchState()
  @State private var sidebarToggle = SplitSidebarToggle()
  @State private var inboxSelectAction = TabletInboxSelectAction()
  @State private var listOpen = true
  @State private var listOver = false
  @State private var showingShortcuts = false
  @State private var frame = CGRect.zero
  /// iPhone Duo on its side keeps a column at the right for the time and the system's buttons.
  @State private var hasSideBar = false
  @State private var detailSizeClass = TabletSplitSizeClass.regular

  private var stack: [AppRoute] { app.paths[.home] ?? [] }
  private var isArtifactFullScreen: Bool {
    if case .artifact = stack.last { return true }
    return false
  }
  private var nothingOpen: Bool { app.nothingOpen }
  /// The list fills a window with no room for two columns while nothing is open.
  private var listAlone: Bool { nothingOpen && !plan.canDockTwoColumns }

  private var column3Context: TabletColumn3Context {
    if let route = stack.last {
      switch route {
      case .session(let ref): return .session(ref)
      case .bot(let ref): return .bot(hostId: ref.hostId, botId: ref.botId)
      case .botChat(let route): return .bot(hostId: route.hostId, botId: route.botId)
      case .overview: return .overview
      default: return .none
      }
    }
    return app.selection.map(TabletColumn3Context.session) ?? .none
  }

  private var plan: TabletSplitLayout.Plan {
    TabletSplitLayout.resolve(
      TabletSplitLayout.Input(
        containerWidth: Double(frame.width),
        sidebarOpenWide: listOpen,
        sidebarOpenCompact: listOver && !nothingOpen,
        hasColumn3Context: column3Context != .none,
        workbenchOpen: workbench.isOpen,
        hasOverviewDetail: column3Context == .overview && workbench.overviewDetail != nil,
        isArtifactFullScreen: isArtifactFullScreen,
        previousDetailSizeClass: detailSizeClass
      ))
  }

  var body: some View {
    let plan = plan
    let listWidth = CGFloat(plan.sidebarWidth)
    let docked = plan.showsDockedSidebar || plan.slidesSidebarOut
    ZStack(alignment: .leading) {
      HStack(spacing: 0) {
        if docked && hasSideBar {
          SplitList(barless: true)
            .environment(\.horizontalSizeClass, .compact)
            .frame(width: listWidth)
          Palette.line.frame(width: 0.5).ignoresSafeArea()
        } else if docked {
          list(width: listWidth)
        }
        Group {
          if listAlone { SplitList().environment(\.horizontalSizeClass, .compact) } else { page(plan) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .frame(width: plan.slidesSidebarOut ? CGFloat(plan.detailColumnWidth) : nil)
        .environment(\.horizontalSizeClass, plan.detailSizeClass == .compact ? .compact : .regular)
        .transaction(value: plan.detailLayoutIdentity) { transaction in
          transaction.animation = nil
          transaction.disablesAnimations = true
        }
        if plan.showsDockedColumn3 {
          Palette.line.frame(width: 0.5).ignoresSafeArea()
          // The docked Workbench's room; it is drawn over it below.
          Color.clear.frame(width: CGFloat(plan.workbenchWidth))
        }
      }
      .frame(width: frame.width > 0 ? frame.width : nil, alignment: .leading)
      .offset(x: plan.slidesSidebarOut ? -(listWidth + 0.5) : 0)

      if hasSideBar && plan.showsDockedSidebar && !isArtifactFullScreen {
        SideTabs()
          .padding(24)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
          .ignoresSafeArea()
          .zIndex(1)
          .transition(.opacity)
      }

      if plan.showsDrawerSidebar {
        Palette.scrim.ignoresSafeArea()
          .onTapGesture { hideListOver() }
          .accessibilityLabel("Close")
          .accessibilityAddTraits(.isButton)
          .zIndex(10)
          .transition(.opacity)
        list(width: min(350, frame.width - 64))
          .zIndex(11)
          .transition(.move(edge: .leading))
      }

      if plan.showsDockedColumn3 || plan.showsFloatingColumn3 {
        workbenchColumn(plan)
      }
    }
    // The row of columns can be wider than the window; the window is what is measured.
    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .leading)
    .background(Palette.app.ignoresSafeArea())
    .background {
      SplitTouches(
        // The page keeps the edge while it has something to go back to.
        swipes: !docked && !plan.showsDrawerSidebar && !isArtifactFullScreen && !nothingOpen && depth == 0,
        onSwipe: showList
      ) { x in
        let list = docked && !plan.slidesSidebarOut || plan.showsDrawerSidebar
        app.listActs = nothingOpen || (list && x <= frame.minX + listWidth + 20)
      }
      .frame(width: 0, height: 0)
      .accessibilityHidden(true)
    }
    .environment(\.splitCanDockColumns, plan.canDockTwoColumns)
    .environment(\.splitSidebarVisible, plan.sidebarVisible)
    .environment(\.splitSidebarDocked, plan.showsDockedSidebar)
    .environment(\.tabletWorkbench, workbench)
    .environment(\.tabletInboxSelect, plan.canDockTwoColumns ? inboxSelectAction : nil)
    .onAppear {
      sidebarToggle.action = toggleList
      inboxSelectAction.select = { workbench.openOverviewDetail($0) }
    }
    .onChange(of: plan.canDockTwoColumns, initial: true) { _, can in
      workbench.setCanDock(can)
      sidebarToggle.action = toggleList
    }
    .onChange(of: plan.shouldAnimateColumn3Transition, initial: true) { _, slides in workbench.slides = slides }
    .onChange(of: plan.showsDockedColumn3) { sidebarToggle.action = toggleList }
    .onChange(of: plan.detailSizeClass) { _, next in detailSizeClass = next }
    .onChange(of: column3Context) { _, next in workbench.resetForContextChange(isOverview: next == .overview) }
    .onChange(
      of: TabletSplitLayout.showsTabRoot(in: plan, nothingOpen: nothingOpen, youInList: app.youInList), initial: true
    ) { _, shows in app.splitShowsTabRoot = shows }
    .onChange(of: app.youAsks) {
      if !plan.sidebarVisible && !listAlone { toggleList() }
    }
    .onChange(of: app.selection) { hideListOver() }
    .onChange(of: app.paths[.home]) { hideListOver() }
    .onChange(of: app.botChatAsked) { hideListOver() }
    .onGeometryChange(for: CGRect.self) {
      $0.frame(in: .global)
    } action: { next in
      guard GeometrySafety.rectChangedMeaningfully(from: frame, to: next) else { return }
      frame = next
      if next.width > 0 {
        app.adaptSplitSelection(enabled: next.width >= CGFloat(TabletSplitLayout.twoColumnDockWidth))
      }
    }
    .onGeometryChange(for: Bool.self) {
      max($0.safeAreaInsets.trailing, $0.safeAreaInsets.leading) > 60
    } action: {
      hasSideBar = $0
    }
    .kettuKeyboardShortcuts(handlers: shortcuts(plan), showingHelp: $showingShortcuts)
  }

  // MARK: The Workbench

  /// One view for the docked and the floating Workbench, so turning an iPad or resizing the window
  /// keeps an open editor, what is typed in it and where its pages are scrolled.
  private func workbenchColumn(_ plan: TabletSplitLayout.Plan) -> some View {
    let floating = plan.showsFloatingColumn3
    let width = CGFloat(plan.workbenchWidth)
    // Docked in the list's place it comes in with the row of columns, which moves by the list's width.
    let docking: AnyTransition =
      plan.slidesSidebarOut ? .offset(x: CGFloat(plan.sidebarWidth) + 0.5) : .identity
    return TabletWorkbenchColumn(context: column3Context, state: workbench, floating: floating)
      .frame(width: floating ? min(width, max(300, frame.width - 32)) : width)
      .background { if !floating { Palette.desk.ignoresSafeArea() } }
      .environment(\.horizontalSizeClass, .compact)
      .padding(.top, floating ? 8 : 0)
      .padding(.bottom, floating ? 10 : 0)
      .padding(.trailing, floating ? 10 : 0)
      .frame(maxWidth: .infinity, alignment: .trailing)
      .zIndex(floating ? 12 : 0.5)
      .transition(floating ? .move(edge: .trailing).combined(with: .opacity) : docking)
  }

  // MARK: The list

  /// The iPhone's tabs as a card with a margin around it.
  private func list(width: CGFloat) -> some View {
    let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
    return SplitList()
      .environment(\.horizontalSizeClass, .compact)
      .background(Palette.app)
      .clipShape(shape)
      .overlay { shape.strokeBorder(Palette.line, lineWidth: 0.5).allowsHitTesting(false) }
      .shadow(color: .black.opacity(0.08), radius: 14, y: 3)
      .padding([.leading, .vertical], 10)
      .frame(width: width)
      .ignoresSafeArea(.container, edges: .vertical)
  }

  private func showList() {
    withAnimation(.snappy(duration: 0.26)) { listOver = true }
  }

  private func hideListOver() {
    guard listOver else { return }
    withAnimation(.snappy(duration: 0.26)) { listOver = false }
  }

  private func toggleList() {
    let next = TabletSplitLayout.toggleSidebar(
      containerWidth: Double(frame.width), sidebarOpenWide: listOpen, sidebarOpenCompact: listOver,
      showsDockedColumn3: plan.showsDockedColumn3)
    let change = {
      if next.dismissWorkbench { workbench.dismissForSidebar() }
      listOpen = next.sidebarOpenWide
      listOver = next.sidebarOpenCompact
    }
    if next.animate { withAnimation(.snappy(duration: 0.26), change) } else { change() }
  }

  // MARK: The page

  /// How many pages lie over the one opened from the list.
  private var depth: Int { max(0, stack.count - (app.selection == nil ? 1 : 0)) }

  /// The page opened from the list is the stack's root, so it has nothing to go back to; what it
  /// opens is pushed over it.
  private func page(_ plan: TabletSplitLayout.Plan) -> some View {
    let first = app.selection == nil ? stack.first : nil
    let under = first == nil ? 0 : 1
    return NavigationStack(
      path: Binding(
        get: { Array((app.paths[.home] ?? []).dropFirst(under)) },
        set: { app.paths[.home] = Array((app.paths[.home] ?? []).prefix(under)) + $0 })
    ) {
      Group {
        if let ref = app.selection, let host = app.host(ref.hostId) {
          SessionScreen(model: host.session(ref.sessionId))
        } else if let first {
          RouteView(route: first)
        } else if plan.showsDockedSidebar {
          SplitNothingOpen()
        } else {
          RootTabs().environment(\.horizontalSizeClass, .compact)
        }
      }
      .environment(\.isSplitRoot, true)
      .toolbar {
        // An artifact opened as the root hides the list, and the system gives a root no way back.
        if case .artifact = first {
          ToolbarItem(placement: .topBarLeading) {
            SessionBackButton(count: 0) { app.goBack() }
          }
          .kettuSharedBackgroundHidden()
        } else if !isArtifactFullScreen && !(hasSideBar && plan.showsDockedSidebar)
          && !(nothingOpen && !plan.canDockTwoColumns)
        {
          ToolbarItem(placement: .topBarLeading) {
            Button {
              sidebarToggle.trigger()
            } label: {
              Image(icon: .sidebar)
            }
            .accessibilityLabel(plan.sidebarVisible ? Text("Hide the list") : Text("Show the list"))
          }
        }
      }
      .navigationDestination(for: AppRoute.self) { RouteView(route: $0) }
    }
    .tint(Palette.control)
    .id(app.selection.map(AppRoute.session) ?? first?.pageIdentity)
  }

  // MARK: Hardware keyboard

  private func shortcuts(_ plan: TabletSplitLayout.Plan) -> KeyboardShortcutHandlers {
    KeyboardShortcutHandlers(
      newSession: { app.startNewSession() },
      search: { app.openInPlace(.search) },
      openYou: { app.openInPlace(.settings) },
      toggleSidebar: { toggleList() },
      goBack: {
        if workbench.isOpen && workbench.selectedPanel != nil {
          workbench.backToGrid()
        } else if depth > 0 {
          app.goBack()
        }
      },
      toggleHelp: { showingShortcuts.toggle() },
      closeOrLeave: {
        if workbench.isOpen {
          workbench.close()
        } else if !stack.isEmpty {
          app.goBack()
        } else if app.selection != nil {
          app.selection = nil
        } else {
          app.youInList = false
        }
      },
      previousSession: { step(-1) },
      nextSession: { step(1) },
      toggleTerminal: {
        if case .session = column3Context {
          if workbench.isOpen && (workbench.selectedPanel == .terminal || workbench.selectedPanel == .surfaces) {
            workbench.close()
          } else {
            workbench.open(.terminal)
          }
        }
        NotificationCenter.default.post(name: .kettuToggleTerminal, object: nil)
      },
      newTerminal: {
        if case .session = column3Context { workbench.open(.terminal) }
        NotificationCenter.default.post(name: .kettuNewTerminal, object: nil)
      }
    )
  }

  /// Opens the session before or after the open one, by what was active last.
  private func step(_ delta: Int) {
    let all: [SessionRef] = app.hosts
      .flatMap { host in
        host.visibleSessions
          .filter { $0.origin == .user && $0.parentId == nil && !host.isArchived($0.id) }
          .map { (ref: SessionRef(hostId: host.id, sessionId: $0.id), updated: $0.updatedAt) }
      }
      .sorted { $0.updated > $1.updated }
      .map(\.ref)
    guard !all.isEmpty else { return }
    var open = app.selection
    if open == nil, case .session(let ref) = stack.last { open = ref }
    let at = open.flatMap { all.firstIndex(of: $0) } ?? -1
    let next = all[(at + delta + all.count) % all.count]
    app.prefetch(next)
    app.openInPlace(.session(next))
  }
}

/// Watches where the window is touched, to know whether the list or the page acts next, and opens
/// the list on a swipe from the leading edge.
private struct SplitTouches: UIViewControllerRepresentable {
  let swipes: Bool
  let onSwipe: () -> Void
  let onTouch: (CGFloat) -> Void

  func makeUIViewController(context: Context) -> Watcher { Watcher() }

  func updateUIViewController(_ watcher: Watcher, context: Context) {
    watcher.onSwipe = onSwipe
    watcher.touches.onTouch = onTouch
    watcher.edge.isEnabled = swipes
    watcher.attach()
  }

  static func dismantleUIViewController(_ watcher: Watcher, coordinator: ()) { watcher.detach() }

  final class Watcher: UIViewController, UIGestureRecognizerDelegate {
    var onSwipe: () -> Void = {}
    let touches = TouchWatch()
    let edge = UIScreenEdgePanGestureRecognizer()
    private weak var watched: UIView?

    override func viewDidLoad() {
      super.viewDidLoad()
      view.isUserInteractionEnabled = false
      view.backgroundColor = .clear
      edge.edges = view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? .right : .left
      edge.addTarget(self, action: #selector(swiped))
      edge.delegate = self
      touches.delegate = self
    }

    override func didMove(toParent parent: UIViewController?) {
      super.didMove(toParent: parent)
      attach()
    }

    func attach() {
      guard let next = parent?.view, watched !== next else { return }
      detach()
      next.addGestureRecognizer(touches)
      next.addGestureRecognizer(edge)
      watched = next
    }

    func detach() {
      watched?.removeGestureRecognizer(touches)
      watched?.removeGestureRecognizer(edge)
      watched = nil
    }

    @objc private func swiped() {
      if edge.state == .began { onSwipe() }
    }

    func gestureRecognizer(
      _ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
      gestureRecognizer === touches
    }
  }

  /// Reads where a touch begins and never takes it.
  final class TouchWatch: UIGestureRecognizer {
    var onTouch: (CGFloat) -> Void = { _ in }

    init() {
      super.init(target: nil, action: nil)
      cancelsTouchesInView = false
      delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
      if let x = touches.first?.location(in: nil).x { onTouch(x) }
      state = .failed
    }
  }
}

/// The list: the tabs, with You pushed over them in the list's own column. What You opens goes to
/// the page beside it.
private struct SplitList: View {
  var barless = false
  @Environment(AppModel.self) private var app

  var body: some View {
    NavigationStack(
      path: Binding(
        get: { app.youInList ? [AppRoute.settings] : [] },
        set: { next in
          app.youInList = next.first == .settings
          // A row that is a link opens its page beside the list as well.
          if let route = next.last, route != .settings { app.openInPlace(route) }
        })
    ) {
      RootTabs(barless: barless)
        .environment(\.inSplitList, true)
        .navigationDestination(for: AppRoute.self) { _ in
          YouView { app.openInPlace($0) }
        }
    }
    .tint(Palette.control)
    .onChange(of: app.section) { app.youInList = false }
  }
}

/// Beside the list with nothing open yet.
private struct SplitNothingOpen: View {
  @Environment(AppModel.self) private var app

  var body: some View {
    VStack(spacing: 0) {
      FoxMark(size: 46, relativeTo: .largeTitle)
      Text("What should we work on?")
        .font(Typography.scaled(20, .semibold, relativeTo: .title3))
        .foregroundStyle(Palette.ink)
        .padding(.top, 16)
      Text("Pick something from the list, or start a new session.")
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink3)
        .padding(.top, 4)
      Button {
        app.startNewSession()
      } label: {
        Label("New session", image: .newSession)
      }
      .buttonStyle(.primary(.large))
      .padding(.top, 20)
    }
    .multilineTextAlignment(.center)
    .padding(.horizontal, 32)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Palette.app)
    .navigationTitle("")
    .navigationBarTitleDisplayMode(.inline)
  }
}

/// The sidebar button's action, held by reference so the toolbar is not made again with each draw.
@MainActor
private final class SplitSidebarToggle {
  var action: (() -> Void)?

  func trigger() {
    action?()
  }
}

extension EnvironmentValues {
  /// True inside `SplitMain` (`NavigationSplitView`), even in columns whose local
  /// `horizontalSizeClass` is overridden to `.compact` (such as the sidebar column or narrow
  /// split detail panes on iPhone Duo's inner screen).
  @Entry var inSplitLayout = false

  /// True in the page opened from the list, which stands beside it with nothing to go back to. What
  /// it opens is pushed over it and goes back as usual.
  @Entry var isSplitRoot = false

  /// True in the list beside the page, where a row opens its page there and pushes nothing.
  @Entry var inSplitList = false

  /// True when `SplitMain` is wide enough to dock two columns side by side and
  /// select sessions into `app.selection` rather than pushing them onto `app.paths[.home]`.
  @Entry var splitCanDockColumns = false

  /// True while `SplitMain`'s sidebar column is visible alongside or over the detail column.
  @Entry var splitSidebarVisible = false

  /// True while `SplitMain`'s sidebar column is persistently docked beside the detail pane (as
  /// opposed to collapsed or presented as a transient drawer). Detail panes use this to avoid
  /// duplicating sidebar chrome such as Home, ComputerScope chips, Overview badges, or Search.
  @Entry var splitSidebarDocked = false
}

/// The session's Workbench in the third column, reusing the session's shared `PanelSummary`
/// subscription and forwarding session actions to the active `SessionScreen`.
struct TabletSessionWorkbenchGrid: View {
  let session: SessionModel
  let onSelectPanel: (WorkbenchPanel) -> Void
  @Environment(AppModel.self) private var app

  private var summary: PanelSummary { PanelSummary.of(session) }
  private var projectPath: String? {
    session.summary?.projectPath ?? session.session?.projectPath ?? session.folder
  }

  var body: some View {
    SessionWorkbenchView(
      session: session,
      summary: summary,
      onSelectPanel: { panel in
        summary.opened(panel)
        onSelectPanel(panel)
      },
      onSideChat: {
        NotificationCenter.default.post(name: .kettuToggleSideChat, object: nil)
      },
      onOutline: {
        NotificationCenter.default.post(name: .kettuJumpToMessage, object: nil)
      },
      onInfo: {
        NotificationCenter.default.post(name: .kettuShowSessionInfo, object: nil)
      },
      onOpenMarketplace: {
        app.open(.marketplace(hostId: session.host.id, tab: .plugins))
      }
    )
    .task(id: "\(session.host.id):\(session.id):\(session.folder ?? "")") {
      guard let folder = session.folder, let projectPath else { return }
      await summary.follow(session.host, folder: folder, projectPath: projectPath, sessionId: session.id)
    }
  }
}
