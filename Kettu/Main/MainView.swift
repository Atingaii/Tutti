import KettuKit
import SwiftUI

/// The iPhone's tabs and the iPad sidebar's sections. You is pushed from the account's picture,
/// with the computers under it; Bots are reached from Home's row.
enum AppSection: Hashable, CaseIterable {
  case sessions, artifacts, routines, usage

  /// 与 KettuKit 纯逻辑导航规划器对应的 Tab 枚举。
  var externalTab: ExternalNavTab {
    switch self {
    case .sessions: .sessions
    case .artifacts: .artifacts
    case .routines: .routines
    case .usage: .usage
    }
  }

  init(_ externalTab: ExternalNavTab) {
    switch externalTab {
    case .sessions: self = .sessions
    case .artifacts: self = .artifacts
    case .routines: self = .routines
    case .usage: self = .usage
    }
  }
}

/// A page any section's stack can push.
enum AppRoute: Hashable {
  case session(SessionRef)
  /// A session's side-panel page (files, changes, sub-sessions, board, etc.) pushed on the root stack.
  case sessionPanel(SessionRef, SessionPanel)
  /// Any Workbench panel (including Browser, Computer, Swarm, Plugin panels, focused Terminal/Devices).
  case workbenchPanel(SessionRef, WorkbenchPanel)
  /// A workflow task's page.
  case task(TaskRef)
  /// A Bot's home page (Plan C: metric strip + multi-chat list).
  case bot(BotRef)
  /// A specific chat (main, parallel, or channel) of a Bot.
  case botChat(BotChatRoute)
  /// A Bot's three-tab work panel (Tasks / Memory / Space).
  case botPanel(BotPanelRoute)
  /// A Bot's five-tab settings page.
  case botSettings(BotSettingsRoute)
  /// Push-style full-page New Bot flow (with optional proposal prefill).
  case newBot(NewBotRoute)
  /// All Bots across connected computers (pushed from `You → Bots` or a host page).
  case bots(hostId: String?)
  /// The document a task's round handed in, to read and review over the task's page.
  case taskDocument(TaskRef, roundId: String)
  case search
  /// Unified Inbox (blocking requests + non-blocking Agent messages + Running now).
  case overview
  /// Pushed reading & answering detail page for an Inbox item.
  case inboxDetail(InboxDetailRoute)
  case newSession(NewSessionTarget)
  /// Reporting a problem from this iPhone; ticks its crash report when opened from the notice.
  case phoneReport(crash: Bool)
  /// New sub-session, under that session.
  case newSubSession(SessionRef)
  case hosts
  /// Adding a computer: the account's, by a code or a link, or over SSH.
  case addComputer
  /// 自建中继免账号发现与配对页面。
  case ownRelayDiscovery
  case host(String)
  /// The computers kept for another account than the one signed in now.
  case otherAccountHosts
  /// Every project on a computer.
  case hostProjects(String)
  case hostSessions(String, filter: HostSessionFilter)
  case hostSettings(String)
  /// A host's archived sessions.
  case archivedSessions(String)
  /// A page under a host's Manage.
  case manage(String, HostPage)
  /// What a host notifies this device about.
  case hostNotifications(String)
  /// A host's load, live while the page shows.
  case hostLoad(String)
  /// A project on a host, with what the desktop's project menu does.
  case project(hostId: String, path: String)
  /// A project's worktree settings pushed directly from Home's project menu.
  case projectWorktreeSettings(hostId: String, path: String)
  /// A project's terminal pushed directly from Home's project menu.
  case projectTerminal(hostId: String, path: String, repo: Bool)
  /// A project's (or No project's) archived sessions pushed directly from Home's project menu.
  case projectArchived(hostId: String, path: String?, repo: Bool)
  /// A computer's sessions outside any project.
  case noProject(hostId: String)
  case routines(hostId: String?)
  /// A routine's run, its session under the run's banner.
  case routineRun(RoutineRunRef)
  /// A single routine's page pushed directly from a session entry.
  case routine(hostId: String, routineId: String)
  case usage(hostId: String?)
  /// One account's plan limits: an agent, or an OpenCode provider as `agentId:providerId`.
  case planLimits(hostId: String, card: String)
  /// A host's Marketplace, open on a tab.
  case marketplace(hostId: String, tab: MarketTab)
  /// A plugin's single home page in a host's Marketplace.
  case plugin(hostId: String, pluginId: String)
  /// A library MCP server's page in a host's Marketplace.
  case mcpServer(hostId: String, serverId: String)
  /// A workflow's page in a host's Marketplace.
  case workflow(hostId: String, workflowId: String)
  /// An artifact, opening one of its sheets when it says.
  case artifact(hostId: String, id: String, sheet: ViewerSheet?)
  /// You, from the account's picture.
  case settings
  /// A page under You.
  case you(YouPage)
  case language

  /// 转换为供 KettuKit 导航规划器检查的抽象路由节点。
  var externalRoute: ExternalNavRoute {
    switch self {
    case .project(let hostId, let path): .project(hostId: hostId, path: path)
    case .noProject(let hostId): .noProject(hostId: hostId)
    case .session(let ref): .session(hostId: ref.hostId, sessionId: ref.sessionId)
    case .task(let ref): .task(hostId: ref.hostId, taskId: ref.taskId)
    case .bot(let ref): .bot(hostId: ref.hostId, botId: ref.botId)
    case .botChat(let route): .botChat(hostId: route.hostId, botId: route.botId, chatId: route.chatId)
    case .routine(let hostId, let routineId): .routine(hostId: hostId, routineId: routineId)
    case .routineRun(let ref): .routineRun(hostId: ref.hostId, sessionId: ref.sessionId)
    default: .other
    }
  }
}

/// The tabs on iPhone, each with its own stack; on iPad the sections and the session list in a
/// sidebar beside the page, with New session as a sheet.
struct MainView: View {
  @Environment(AppModel.self) private var app
  @Environment(\.horizontalSizeClass) private var sizeClass
  @State private var hasSyncedSizeClass = false

  var body: some View {
    @Bindable var app = app
    @Bindable var requests = app.requests
    Group {
      if sizeClass == .regular {
        TabletWorkbenchHost(gridBuilder: { session, onSelect in
          AnyView(TabletSessionWorkbenchGrid(session: session, onSelectPanel: onSelect))
        }) {
          SplitMain()
        }
        .environment(\.inSplitLayout, true)
      } else {
        TabsMain()
      }
    }
    .overlay(alignment: .bottom) {
      if CrashReports.shared.notice && app.toast == nil
        && (app.paths[.sessions]?.isEmpty ?? true)
      {
        CrashNotice()
          .padding(.horizontal, 16)
          .padding(.bottom, sizeClass == .regular ? 24 : 64)
          .aboveRequestBar()
          .transition(.move(edge: .bottom).combined(with: .opacity))
      }
    }
    .animation(.snappy, value: CrashReports.shared.notice)
    .overlay(alignment: .bottom) {
      if let toast = app.toast {
        ToastView(toast: toast) { app.toast = nil }
          .padding(.bottom, 96)
          .aboveRequestBar()
          .transition(.move(edge: .bottom).combined(with: .opacity))
          .id(toast.id)
      }
    }
    .animation(.snappy, value: app.toast?.id)
    .sheet(item: $app.newSession) { target in
      NewSessionView(target: target)
    }
    .sheet(isPresented: $requests.sheet) { RequestSheet() }
    .modifier(RequestReads())
    .pairingRequestSheet(app.pairingRequests)
    .fullScreenCover(item: $app.pairing) { request in
      PairingView(app: app, link: request.link) { app.pairing = nil }
    }
    .fullScreenCover(item: $app.remoteDesktop) { target in
      if let host = app.host(target.hostId) {
        RemoteDesktopView(host: host) { app.remoteDesktop = nil }
      }
    }
    .onOpenURL { app.handle($0, regular: sizeClass == .regular) }
    .onChange(of: app.openedPairing?.id, initial: true) { showOpenedPairing() }
    .onChange(of: app.lock.locked) { showOpenedPairing() }
    .onChange(of: sizeClass, initial: true) {
      let isRegular = sizeClass == .regular
      if hasSyncedSizeClass {
        app.adaptNavigation(toRegular: isRegular)
        OrientationLock.refreshSupportedOrientations()
      } else {
        hasSyncedSizeClass = true
        if app.regular != isRegular { app.regular = isRegular }
      }
    }
    .onChange(of: sharedKey, initial: true) { openShared() }
    .alert(
      "Something went wrong",
      isPresented: Binding(
        get: { app.hosts.contains { $0.actionError != nil } }, set: { _ in app.hosts.forEach { $0.actionError = nil } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(app.hosts.compactMap(\.actionError).first ?? "")
    }
  }
}

extension MainView {
  /// Changes with each share the inbox hands over.
  private var sharedKey: String? {
    switch app.shared {
    case .session(let ref): "session:\(ref.hostId)/\(ref.sessionId)"
    case .newSession(let share): "new:\(share.id)"
    case nil: nil
    }
  }

  /// Opens the pairing page for a link another app opened, in place of one already open, and
  /// not before Kettu is unlocked.
  private func showOpenedPairing() {
    guard let request = app.openedPairing, !app.lock.locked else { return }
    app.openedPairing = nil
    app.pairing = request
  }

  /// Opens where something shared from another app went: its session, or New session filled in.
  private func openShared() {
    guard let shared = app.shared else { return }
    app.shared = nil
    switch shared {
    case .session(let ref):
      app.openExternalSession(hostId: ref.hostId, sessionId: ref.sessionId, regular: sizeClass == .regular)
    case .newSession(let share):
      app.startNewSession(
        NewSessionTarget(
          hostId: share.hostId, projectPath: share.projectPath, agentId: share.agentId, draft: share.draft,
          files: share.files))
    }
  }
}

/// The note after Kettu quit unexpectedly, once: Report a problem, or close it.
private struct CrashNotice: View {
  @Environment(AppModel.self) private var app

  var body: some View {
    HStack(alignment: .top, spacing: 11) {
      Tile(icon: .alert, tone: .warn, size: .small)
      VStack(alignment: .leading, spacing: 2) {
        Text("Tutti quit unexpectedly last time")
          .font(.system(size: 15, weight: .semibold))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        Text("Send the diagnostic log to help fix it.")
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
          .fixedSize(horizontal: false, vertical: true)
        Button("Report a problem") { app.open(.phoneReport(crash: true)) }
          .font(.system(size: 14.5, weight: .medium))
          .foregroundStyle(Palette.primaryInk)
          .buttonStyle(.plain)
          .padding(.top, 2)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      Button {
        CrashReports.shared.closeNotice()
      } label: {
        Image(icon: .close)
          .font(.system(size: 16))
          .foregroundStyle(Palette.ink3)
          .frame(width: 28, height: 28)
          .contentShape(Circle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Close")
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .kettuGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), fallback: .tray)
  }
}

/// The iPhone's tabs: Sessions, Artifacts, Routines and Usage as line icons, wrapped in a single
/// outer `NavigationStack` so pushed pages cover the tab bar natively and popping back slides the
/// Tab Dock back in sync from frame 0, with New session as the separate round button. No tab
/// carries a count: the request bar over the tab bar says what waits, on every tab's root.
private struct TabsMain: View {
  private enum Choice: Hashable {
    case section(AppSection)
    case newSession
  }

  @Environment(AppModel.self) private var app
  @State private var tab = Choice.section(.sessions)
  @State private var startingNewSession = false
  @State private var showingShortcuts = false

  var body: some View {
    NavigationStack(
      path: Binding(
        get: { app.paths[.sessions] ?? [] },
        set: { app.paths[.sessions] = $0 }
      )
    ) {
      TabView(selection: $tab) {
        Tab(value: Choice.section(.sessions)) {
          tabRoot { HomeView() }
        } label: {
          Self.icon(.sessions, "Sessions")
        }
        Tab(value: Choice.section(.artifacts)) {
          tabRoot { ArtifactsView() }
        } label: {
          Self.icon(.artifacts, "Artifacts")
        }
        Tab(value: Choice.section(.routines)) {
          tabRoot { RoutinesView(root: true) }
        } label: {
          Self.icon(.routines, "Routines")
        }
        Tab(value: Choice.section(.usage)) {
          tabRoot { UsageView() }
        } label: {
          Self.icon(.usage, "Usage")
        }
        // New session is the separate round button and never stays chosen.
        Tab(value: Choice.newSession, role: Self.separate) {
          Color.clear
        } label: {
          Self.icon(.newSession, "New session")
        }
      }
      // The chosen tab is ink on the selected gray, as in the frames; the pages keep the blue tint.
      .tint(Palette.ink)
      .toolbar(.hidden, for: .navigationBar)
      .kettuTabBarMinimizeOnScrollDown()
      .requestBarAccessory()
      .navigationDestination(for: AppRoute.self) { route in
        RouteView(route: route)
      }
    }
    .tint(Palette.control)
    .onChange(of: tab) { old, new in
      switch new {
      case .section(let section):
        app.section = section
        if startingNewSession {
          startingNewSession = false
          app.startNewSession()
        }
      case .newSession:
        // Switching back inside the change itself left the section's stack with the tab bar over
        // its pushed pages and without their top inset, so the tabs go back on the next turn and
        // New session is pushed once they are there.
        startingNewSession = true
        DispatchQueue.main.async { tab = old }
      }
    }
    .onChange(of: app.section, initial: true) { tab = .section(app.section) }
    .kettuKeyboardShortcuts(
      handlers: KeyboardShortcutHandlers(
        newSession: { app.startNewSession() },
        search: { app.open(.search) },
        openYou: { app.open(.settings) },
        toggleSidebar: {},
        goBack: {
          var path = app.paths[.sessions] ?? []
          if !path.isEmpty {
            path.removeLast()
            app.paths[.sessions] = path
          }
        },
        toggleHelp: { showingShortcuts.toggle() },
        closeOrLeave: {
          var path = app.paths[.sessions] ?? []
          if !path.isEmpty {
            path.removeLast()
            app.paths[.sessions] = path
          }
        },
        previousSession: {},
        nextSession: {},
        toggleTerminal: { NotificationCenter.default.post(name: .kettuToggleTerminal, object: nil) },
        newTerminal: { NotificationCenter.default.post(name: .kettuNewTerminal, object: nil) },
        answerRequest: { _ in }
      ),
      showingHelp: $showingShortcuts
    )
  }

  /// Wraps a tab root with the page blue tint (since `TabView` uses `Palette.ink` for the selected
  /// tab item) and the fallback bottom request bar inset only when the system tab bar cannot host
  /// the request bar accessory directly, avoiding an unused bottom `safeAreaInset` wrapper on
  /// iOS 26.1+ tab root lists.
  @ViewBuilder
  private func tabRoot<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    if RequestBarPlace.inTabBar {
      content().tint(Palette.control)
    } else {
      content().tint(Palette.control).requestBarInset(true)
    }
  }

  /// iOS 27+ 用 `.prominent`、iOS 26 用 `.search` 将新建会话拆成独立悬浮圆钮；
  /// iOS 18 底栏不支持分离角色，返回 `nil` 作为常规第 5 个标签触发新建会话。
  private static var separate: TabRole? {
    #if compiler(>=6.4)
      if #available(iOS 27.0, *) {
        return .prominent
      }
    #endif
    if #available(iOS 26.0, *) {
      return .search
    } else {
      return nil
    }
  }

  /// 缓存 5 个 Tab 的模板图标，避免根视图重建时重复构造 UIImage。
  private static var tabIcons: [ImageResource: UIImage] = [:]

  /// A kit icon at the tab bar's size, as a template image so the bar tints it.
  private static func icon(_ icon: ImageResource, _ label: LocalizedStringKey) -> some View {
    let image: UIImage
    if let cached = tabIcons[icon] {
      image = cached
    } else {
      let config = UIImage.SymbolConfiguration(pointSize: 21)
      let built = (UIImage(resource: icon).applyingSymbolConfiguration(config) ?? UIImage(resource: icon))
        .withRenderingMode(.alwaysTemplate)
      tabIcons[icon] = built
      image = built
    }
    return Image(uiImage: image).accessibilityLabel(label)
  }
}

/// A section's navigation stack, with the pages every section can push; a pushed page covers the
/// tab bar.
struct SectionStack<Root: View>: View {
  let section: AppSection
  @ViewBuilder let root: () -> Root
  @Environment(AppModel.self) private var app

  var body: some View {
    NavigationStack(path: Binding(get: { app.paths[section] ?? [] }, set: { app.paths[section] = $0 })) {
      root().navigationDestination(for: AppRoute.self) { route in
        RouteView(route: route).toolbarVisibility(.hidden, for: .tabBar)
      }
    }
    .tint(Palette.control)
  }
}

/// The page a route names.
struct RouteView: View {
  let route: AppRoute
  @Environment(AppModel.self) private var app

  var body: some View {
    switch route {
    case .session(let ref):
      if let host = app.host(ref.hostId) { SessionScreen(model: host.session(ref.sessionId)) }
    case .sessionPanel(let ref, let panel):
      if let host = app.host(ref.hostId) { SessionPanelPage(panel: panel, session: host.session(ref.sessionId)) }
    case .workbenchPanel(let ref, let panel):
      if let host = app.host(ref.hostId) {
        SessionPanelPage(
          workbench: panel,
          session: host.session(ref.sessionId),
          onOpenMemberSession: { memberSessionId in
            app.open(.session(SessionRef(hostId: host.id, sessionId: memberSessionId)))
          }
        )
      }
    case .task(let ref):
      if let host = app.host(ref.hostId) { TaskScreen(host: host, taskId: ref.taskId) }
    case .bot(let ref):
      if let host = app.host(ref.hostId) { BotPage(host: host, botId: ref.botId) }
    case .botChat(let route):
      if let host = app.host(route.hostId) {
        BotChatView(host: host, botId: route.botId, chatId: route.chatId, draftQuote: route.draftQuote)
      }
    case .botPanel(let route):
      if let host = app.host(route.hostId) {
        BotPanelView(host: host, botId: route.botId, initialTab: route.tab)
      }
    case .botSettings(let route):
      if let host = app.host(route.hostId) {
        BotSettingsView(host: host, botId: route.botId, initialTab: route.tab)
      }
    case .newBot(let route):
      NewBotPage(hostId: route.hostId, prefill: route.prefill)
    case .bots(let hostId):
      BotsListView(hostId: hostId)
    case .taskDocument(let ref, let roundId):
      if let host = app.host(ref.hostId) { TaskDocumentScreen(host: host, taskId: ref.taskId, roundId: roundId) }
    case .search: SearchView()
    case .overview: OverviewPage()
    case .inboxDetail(let route): InboxDetailPage(initialRoute: route)
    case .newSession(let target): NewSessionView(target: target, pushed: true)
    case .phoneReport(let crash): PhoneReportPage(crash: crash)
    case .newSubSession(let parent):
      if let host = app.host(parent.hostId) { NewSubSessionPage(host: host, parentId: parent.sessionId) }
    case .hosts: HostsView()
    case .addComputer: AddComputerPage()
    case .ownRelayDiscovery: OwnRelayDiscoveryView()
    case .host(let id):
      // A host of another account opens too, to say so.
      if let host = app.host(id) ?? app.otherAccountHosts.first(where: { $0.id == id }) { HostView(host: host) }
    case .otherAccountHosts: OtherAccountHostsPage()
    case .hostProjects(let id):
      if let host = app.host(id) { HostProjectsPage(host: host) }
    case .hostSessions(let id, let filter): SessionListView(hostId: id, filter: filter)
    case .hostSettings(let id):
      if let host = app.host(id) { HostSettingsPage(host: host) }
    case .archivedSessions(let id):
      if let host = app.host(id) { ArchivedSessionsView(host: host) }
    case .manage(let id, let page):
      if let host = app.host(id) { HostManagePage(host: host, page: page) }
    case .hostNotifications(let id):
      if let host = app.host(id) { HostNotificationsPage(host: host) }
    case .hostLoad(let id):
      if let host = app.host(id) { HostLoadPage(host: host) }
    case .project(let hostId, let path):
      if let host = app.host(hostId) { ProjectPage(host: host, path: path) }
    case .projectWorktreeSettings(let hostId, let path):
      if let host = app.host(hostId), let project = host.project(path) {
        WorktreeSettingsPage(host: host, project: project)
      }
    case .projectTerminal(let hostId, let path, let repo):
      if let host = app.host(hostId) { TerminalPage(host: host, cwd: path, repo: repo) }
    case .projectArchived(let hostId, let path, let repo):
      if let host = app.host(hostId) {
        ArchivedSessionsView(host: host, project: path, repo: repo, noProject: path == nil)
      }
    case .noProject(let hostId):
      if let host = app.host(hostId) { NoProjectPage(host: host) }
    case .routines(let hostId): RoutinesView(hostId: hostId)
    case .routineRun(let ref):
      if let host = app.host(ref.hostId) { RoutineRunScreen(ref: ref, host: host) }
    case .routine(let hostId, let routineId):
      if let host = app.host(hostId) { RoutineRouteView(host: host, routineId: routineId) }
    case .usage(let hostId): UsageView(hostId: hostId, pushed: true)
    case .planLimits(let hostId, let card):
      if let host = app.host(hostId) { UsageAccountPage(host: host, cardId: card) }
    case .marketplace(let hostId, let tab): MarketplaceView(hostId: hostId, tab: tab)
    case .plugin(let hostId, let pluginId):
      if let host = app.host(hostId) { PluginRouteView(host: host, pluginId: pluginId) }
    case .mcpServer(let hostId, let serverId):
      if let host = app.host(hostId) { McpServerRoute(host: host, serverId: serverId) }
    case .workflow(let hostId, let workflowId):
      if let host = app.host(hostId) { WorkflowPage(host: host, workflowId: workflowId) }
    case .artifact(let hostId, let id, let sheet):
      if let host = app.host(hostId) { ArtifactViewer(host: host, id: id, opening: sheet) }
    case .settings: YouView()
    case .you(let page): page.view
    case .language: LanguageView()
    }
  }
}

/// What the iPad's sidebar selects: a section, or a session in its list.
enum SidebarItem: Hashable {
  case section(AppSection)
  case session(SessionRef)
}

/// Adaptive 2- and 3-column shell (`g14-tablet`) for iPad and unfolded iPhone Duo:
/// - Wide landscape (`>= 1100pt`): Sidebar (320pt Home / 360pt You) + Detail + Workbench (402pt) all docked.
/// - Medium regular (`820..<1100pt`, e.g. unfolded iPhone Duo landscape 951pt / iPad 11" portrait 834pt):
///   2-column docked layout — Sidebar (304pt / 320pt) + Detail, automatically yielding the sidebar when
///   Workbench (360pt) docks beside Detail so the center pane stays spacious.
/// - Compact regular (`< 820pt`, e.g. unfolded iPhone Duo portrait 669pt / iPad half split):
///   Collapsible slide-over drawer sidebar + floating trailing Workbench card.
/// - Artifact viewer: automatically expands full-screen, restoring sidebar and Workbench on exit.
private struct SplitMain: View {
  @Environment(AppModel.self) private var app
  @State private var workbench = TabletWorkbenchState()
  @State private var sidebarToggle = SplitSidebarToggle()
  @State private var showingYou = false
  @State private var sidebarOpenWide = true
  @State private var sidebarOpenCompact = false
  @State private var showingShortcuts = false
  @State private var splitFrame: CGRect = .zero

  /// Two docked columns (Sidebar + Detail, or Detail + Workbench) fit comfortably from 820pt up.
  private var canDockTwoColumns: Bool { splitFrame.width == 0 || splitFrame.width >= 820 }
  /// All three columns (Sidebar + Detail + Workbench) fit simultaneously from 1100pt up.
  private var canDockThreeColumns: Bool { splitFrame.width == 0 || splitFrame.width >= 1100 }
  private var topRoute: AppRoute? { app.paths[.sessions]?.last }
  private var isArtifactFullScreen: Bool {
    if case .artifact = topRoute { return true }
    return false
  }

  private var column3Context: TabletColumn3Context {
    if let topRoute {
      switch topRoute {
      case .session(let ref): return .session(ref)
      case .bot(let ref): return .bot(hostId: ref.hostId, botId: ref.botId)
      case .botChat(let route): return .bot(hostId: route.hostId, botId: route.botId)
      case .overview: return .overview
      default: return .none
      }
    }
    if let ref = app.selection {
      return .session(ref)
    }
    return .none
  }

  private var canOpenColumn3: Bool { column3Context != .none && !isArtifactFullScreen }
  private var wantsColumn3: Bool {
    canOpenColumn3 && (workbench.isOpen || (column3Context == .overview && workbench.overviewDetail != nil))
  }
  private var showsDockedColumn3: Bool { canDockTwoColumns && wantsColumn3 }
  private var showsFloatingColumn3: Bool { !canDockTwoColumns && canOpenColumn3 && workbench.isOpen }
  private var showsDockedSidebar: Bool {
    guard canDockTwoColumns && sidebarOpenWide && !isArtifactFullScreen else { return false }
    if !canDockThreeColumns && showsDockedColumn3 { return false }
    return true
  }
  private var showsDrawerSidebar: Bool { !canDockTwoColumns && sidebarOpenCompact && !isArtifactFullScreen }
  private var sidebarVisible: Bool { showsDockedSidebar || showsDrawerSidebar }

  private var sidebarWidth: CGFloat {
    if splitFrame.width > 0 && splitFrame.width < 1060 {
      return showingYou ? 320 : 304
    }
    return showingYou ? 360 : 320
  }

  private var workbenchWidth: CGFloat {
    splitFrame.width > 0 && splitFrame.width < 1100 ? 360 : 402
  }

  private var detailColumnWidth: CGFloat {
    guard splitFrame.width > 0 else { return 0 }
    let sidebarRoom = showsDockedSidebar ? sidebarWidth + 0.5 : 0
    let workbenchRoom = showsDockedColumn3 ? workbenchWidth + 0.5 : 0
    return max(0, splitFrame.width - sidebarRoom - workbenchRoom)
  }

  /// Propagate `.compact` horizontal size class when the center column is squeezed narrow (e.g.
  /// 3 columns open on an 11" iPad) while keeping `inSplitLayout == true`.
  private var detailSizeClass: UserInterfaceSizeClass {
    detailColumnWidth > 0 && detailColumnWidth < 520 ? .compact : .regular
  }

  private var isShortWindow: Bool {
    splitFrame.height > 0 && splitFrame.height < 720
  }

  private var column3HasAttention: Bool {
    guard case .session(let ref) = column3Context else { return false }
    return (app.host(ref.hostId)?.summary(ref.sessionId)?.permissionCount ?? 0) > 0
  }

  private func toggleSidebar() {
    withAnimation(.snappy(duration: 0.24)) {
      if canDockTwoColumns {
        if !canDockThreeColumns && showsDockedColumn3 {
          workbench.isOpen = false
          workbench.overviewDetail = nil
          sidebarOpenWide = true
        } else {
          sidebarOpenWide.toggle()
        }
      } else {
        sidebarOpenCompact.toggle()
      }
    }
  }

  var body: some View {
    ZStack(alignment: .leading) {
      HStack(spacing: 0) {
        if showsDockedSidebar {
          sidebarView
            .frame(width: sidebarWidth)
            .clipped()
            .environment(\.horizontalSizeClass, .compact)
            .transition(.move(edge: .leading))
          Rectangle().fill(Palette.line).frame(width: 0.5).ignoresSafeArea()
        }

        detailPane
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .clipped()
          .environment(\.horizontalSizeClass, detailSizeClass)

        if showsDockedColumn3 {
          Rectangle().fill(Palette.line).frame(width: 0.5).ignoresSafeArea()
          TabletWorkbenchColumn(context: column3Context, state: workbench, floating: false)
            .frame(width: workbenchWidth)
            .clipped()
            .environment(\.horizontalSizeClass, .compact)
            .transition(.move(edge: .trailing))
        }
      }

      // Narrow regular (e.g. unfolded iPhone Duo portrait 669pt / iPad half split) slide-over sidebar
      if showsDrawerSidebar {
        Palette.scrim
          .ignoresSafeArea()
          .onTapGesture {
            withAnimation(.snappy(duration: 0.22)) { sidebarOpenCompact = false }
          }
          .transition(.opacity)
        sidebarView
          .frame(width: min(sidebarWidth, max(280, splitFrame.width - 64)))
          .clipped()
          .environment(\.horizontalSizeClass, .compact)
          .background(Palette.app)
          .shadow(color: .black.opacity(0.22), radius: 24, x: 6, y: 0)
          .transition(.move(edge: .leading))
      }

      // Narrow regular floating Workbench card anchored on trailing edge
      if showsFloatingColumn3 {
        HStack(spacing: 0) {
          Spacer(minLength: 0)
          TabletWorkbenchColumn(context: column3Context, state: workbench, floating: true)
            .frame(width: min(workbenchWidth, max(300, splitFrame.width - 32)))
            .environment(\.horizontalSizeClass, .compact)
            .padding(.top, isShortWindow ? 52 : 56)
            .padding(.bottom, isShortWindow ? 16 : 108)
            .padding(.trailing, 12)
            .transition(.move(edge: .trailing).combined(with: .opacity))
        }
      }
    }
    .environment(\.splitSidebarVisible, sidebarVisible)
    .environment(\.splitSidebarDocked, showsDockedSidebar)
    .environment(\.splitSidebarToggle, isArtifactFullScreen ? nil : sidebarToggle)
    .environment(\.tabletWorkbench, workbench)
    .environment(
      \.tabletInboxSelect,
      canDockTwoColumns
        ? TabletInboxSelectAction { route in
          withAnimation(.snappy(duration: 0.22)) {
            workbench.overviewDetail = route
            workbench.isOpen = true
          }
        }
        : nil
    )
    .onAppear { sidebarToggle.action = toggleSidebar }
    .onChange(of: canDockTwoColumns) { sidebarToggle.action = toggleSidebar }
    .onChange(of: canDockThreeColumns) { sidebarToggle.action = toggleSidebar }
    .onChange(of: showsDockedColumn3) { sidebarToggle.action = toggleSidebar }
    .animation(.snappy(duration: 0.24), value: showsDockedSidebar)
    .animation(.snappy(duration: 0.24), value: showsDrawerSidebar)
    .animation(.snappy(duration: 0.24), value: showsDockedColumn3)
    .animation(.snappy(duration: 0.24), value: showsFloatingColumn3)
    .animation(.snappy(duration: 0.22), value: showingYou)
    .onChange(of: showsDockedColumn3, initial: true) { _, docked in
      workbench.isDocked = docked
    }
    .onChange(of: column3Context) { old, next in
      if old != next {
        workbench.selectedPanel = nil
        if next != .overview { workbench.overviewDetail = nil }
      }
    }
    .onChange(of: app.selection) { _, next in
      if next != nil && !canDockTwoColumns && sidebarOpenCompact {
        withAnimation(.snappy(duration: 0.22)) { sidebarOpenCompact = false }
      }
    }
    .onGeometryChange(for: CGRect.self) {
      $0.frame(in: .global)
    } action: { frame in
      if GeometrySafety.rectChangedMeaningfully(from: splitFrame, to: frame) {
        splitFrame = frame
      }
    }
    .kettuKeyboardShortcuts(handlers: shortcutHandlers, showingHelp: $showingShortcuts)
  }

  private var sidebarView: some View {
    TabletSidebar(
      showingYou: $showingYou,
      onSelectSection: { section in
        app.paths[.sessions] = []
        app.selection = nil
        app.section = section
        if !canDockTwoColumns { sidebarOpenCompact = false }
      },
      onOpenRouteInDetail: { route in
        app.selection = nil
        app.paths[.sessions] = [route]
        if !canDockTwoColumns { sidebarOpenCompact = false }
      },
      onSelectSession: { ref in
        app.paths[.sessions] = []
        app.section = .sessions
        app.prefetch(ref)
        app.selection = ref
        if !canDockTwoColumns { sidebarOpenCompact = false }
      }
    )
  }

  private var detailPane: some View {
    SectionStack(section: .sessions) { detail }
      .id(app.selection.map { "\($0.hostId)/\($0.sessionId)" } ?? "\(app.section)")
  }

  @ViewBuilder private var detail: some View {
    if let ref = app.selection, let host = app.host(ref.hostId) {
      SessionScreen(model: host.session(ref.sessionId))
    } else {
      Group {
        switch app.section {
        case .sessions:
          if showsDockedSidebar {
            SplitSessionsEmptyView()
          } else {
            HomeView()
          }
        case .artifacts: ArtifactsView()
        case .routines: RoutinesView(root: true)
        case .usage: UsageView()
        }
      }
      .requestBarInset(!showsDockedSidebar)
    }
  }

  // MARK: Hardware Keyboard Shortcuts

  private var shortcutHandlers: KeyboardShortcutHandlers {
    KeyboardShortcutHandlers(
      newSession: { app.startNewSession() },
      search: {
        app.selection = nil
        app.paths[.sessions] = [.search]
      },
      openYou: {
        withAnimation(.snappy(duration: 0.22)) {
          showingYou = true
          if canDockTwoColumns {
            if !canDockThreeColumns && showsDockedColumn3 {
              workbench.isOpen = false
              workbench.overviewDetail = nil
            }
            sidebarOpenWide = true
          } else {
            sidebarOpenCompact = true
          }
        }
      },
      toggleSidebar: {
        toggleSidebar()
      },
      goBack: {
        if workbench.isOpen && workbench.selectedPanel != nil {
          workbench.backToGrid()
          return
        }
        var path = app.paths[.sessions] ?? []
        if !path.isEmpty {
          path.removeLast()
          app.paths[.sessions] = path
        }
      },
      toggleHelp: { showingShortcuts.toggle() },
      closeOrLeave: {
        if workbench.isOpen {
          workbench.close()
        } else if !(app.paths[.sessions]?.isEmpty ?? true) {
          var path = app.paths[.sessions] ?? []
          path.removeLast()
          app.paths[.sessions] = path
        } else if app.selection != nil {
          app.selection = nil
        }
      },
      previousSession: { stepSession(delta: -1) },
      nextSession: { stepSession(delta: 1) },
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
      },
      answerRequest: { _ in }
    )
  }

  /// Cycles through visible top-level user sessions across paired hosts (`⇧⌘[` / `⇧⌘]`).
  private func stepSession(delta: Int) {
    let all: [SessionRef] = app.hosts
      .flatMap { host in
        host.visibleSessions
          .filter { $0.origin == .user && $0.parentId == nil && !host.isArchived($0.id) }
          .map { (ref: SessionRef(hostId: host.id, sessionId: $0.id), updated: $0.updatedAt) }
      }
      .sorted { $0.updated > $1.updated }
      .map(\.ref)
    guard !all.isEmpty else { return }
    let currentIndex = app.selection.flatMap { all.firstIndex(of: $0) } ?? -1
    let nextIndex = (currentIndex + delta + all.count) % all.count
    let next = all[nextIndex]
    app.paths[.sessions] = []
    app.section = .sessions
    app.prefetch(next)
    app.selection = next
  }
}

/// Desktop-grade empty detail pane shown beside the docked `TabletSidebar` when `Sessions` is
/// active with no session selected, eliminating duplicate Home chrome while offering a quick
/// `New session` CTA and a single-line Overview shortcut when requests wait.
private struct SplitSessionsEmptyView: View {
  @Environment(AppModel.self) private var app

  var body: some View {
    let waitingCount = app.requests.items(in: app).count
    VStack(spacing: 0) {
      Spacer(minLength: 24)

      VStack(spacing: 14) {
        FoxMark(size: 46, relativeTo: .largeTitle)
          .padding(.bottom, 2)

        VStack(spacing: 6) {
          Text("Select a session")
            .font(Typography.scaled(20, .semibold, relativeTo: .title3))
            .foregroundStyle(Palette.ink)
            .multilineTextAlignment(.center)

          Text("Pick a conversation from the sidebar, or start a new one.")
            .font(Typography.scaled(14.5, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink3)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 320)
        }

        Button {
          app.startNewSession()
        } label: {
          HStack(spacing: 7) {
            Image(icon: .plus)
              .font(Typography.icon(15, .semibold))
            Text("New session")
              .font(Typography.scaled(15, .semibold, relativeTo: .callout))
          }
          .foregroundStyle(.white)
          .padding(.horizontal, 20)
          .frame(height: 44)
          .background(Palette.switchOn, in: Capsule())
          .contentShape(Capsule())
        }
        .buttonStyle(PressScale(scale: 0.96))
        .padding(.top, 6)

        if waitingCount > 0 {
          Button {
            app.open(.overview)
          } label: {
            HStack(spacing: 6) {
              Circle()
                .fill(Palette.attDot)
                .frame(width: 7, height: 7)
              Text("\(waitingCount) waiting in Overview")
                .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
                .foregroundStyle(Palette.ink2)
                .monospacedDigit()
              Image(icon: .chevronRight)
                .font(Typography.icon(12, .semibold))
                .foregroundStyle(Palette.faint)
            }
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(Palette.subtle, in: Capsule())
            .contentShape(Capsule())
          }
          .buttonStyle(PressScale(scale: 0.97))
          .padding(.top, 2)
        }
      }
      .padding(.horizontal, 32)
      .offset(y: -14)

      Spacer(minLength: 24)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Palette.app)
    .navigationTitle("")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .principal) { Text(verbatim: "") }
      AccountToolbarItem()
    }
  }
}

/// Reference-backed sidebar toggle trigger passed through the environment to native detail-pane
/// toolbars without causing SwiftUI closure-invalidation warnings.
@MainActor
final class SplitSidebarToggle {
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

  /// True while `SplitMain`'s sidebar column is visible alongside or over the detail column.
  /// Detail-column root views hide their `AccountToolbarItem` when this is true so two settings
  /// avatars never appear side by side, and restore it when the sidebar collapses.
  @Entry var splitSidebarVisible = false

  /// True while `SplitMain`'s sidebar column is persistently docked beside the detail pane (as
  /// opposed to collapsed or presented as a transient drawer). Detail panes use this to avoid
  /// duplicating sidebar chrome such as Home, ComputerScope chips, Overview badges, or Search.
  @Entry var splitSidebarDocked = false

  /// Trigger injected by `SplitMain` so detail-pane root views place the sidebar toggle directly
  /// in the native `.topBarLeading` navigation toolbar rather than floating an overlay over it.
  @Entry var splitSidebarToggle: SplitSidebarToggle? = nil
}

/// Leading toolbar item in regular-width split layout (`SplitMain`): shows the native sidebar
/// toggle button on detail-column root pages (matching native Liquid Glass chrome and avoiding
/// collisions with selection buttons) or the account avatar in standalone split fallbacks.
struct AccountToolbarItem: ToolbarContent {
  /// Which split column owns this toolbar entry.
  enum Column {
    /// Sidebar column in `SplitMain`: always shown in split layout.
    case sidebar
    /// Detail-column root view in `SplitMain`: shows the sidebar toggle or collapsed-sidebar avatar.
    case detail
  }

  var column: Column = .detail
  @Environment(\.inSplitLayout) private var inSplitLayout
  @Environment(\.splitSidebarVisible) private var splitSidebarVisible
  @Environment(\.splitSidebarToggle) private var splitSidebarToggle
  @Environment(\.tabletWorkbench) private var tabletWorkbench

  var body: some ToolbarContent {
    if inSplitLayout {
      switch column {
      case .sidebar:
        ToolbarItem(placement: .topBarLeading) { SettingsButton() }
          .kettuSharedBackgroundHidden()
      case .detail:
        if let splitSidebarToggle {
          ToolbarItem(placement: .topBarLeading) {
            Button {
              splitSidebarToggle.trigger()
            } label: {
              Image(icon: .sidebar)
            }
            .accessibilityLabel("Toggle sidebar")
          }
        } else if !splitSidebarVisible && tabletWorkbench == nil {
          ToolbarItem(placement: .topBarLeading) { SettingsButton() }
            .kettuSharedBackgroundHidden()
        }
      }
    }
  }
}

struct SettingsButton: View {
  @Environment(AppModel.self) private var app

  var body: some View {
    Button {
      app.open(.settings)
    } label: {
      let profile = app.account.account?.profile
      AccountAvatar(name: profile?.name ?? profile?.email, url: profile?.avatarURL, size: 38)
        .padding(3)
        .kettuGlass(in: Circle(), interactive: true)
    }
    .buttonStyle(.plain)
    .accessibilityLabel("You")
  }
}

/// New session, for the pages that offer it in their bar.
struct NewSessionButton: View {
  @Environment(AppModel.self) private var app

  var body: some View {
    Button {
      app.startNewSession()
    } label: {
      Image(icon: .plus)
    }
    .accessibilityLabel("New session")
  }
}

/// Search, top-right on the sessions' lists.
struct SearchButton: View {
  @Environment(AppModel.self) private var app

  var body: some View {
    Button {
      app.open(.search)
    } label: {
      Image(icon: .search)
    }
    .accessibilityLabel("Search")
  }
}

/// Hosts Workstream 3's live `SessionWorkbenchView` inside iPad Column 3, maintaining its own
/// `PanelSummary` subscription and forwarding session actions to the active `SessionScreen`.
private struct TabletSessionWorkbenchGrid: View {
  let session: SessionModel
  let onSelectPanel: (WorkbenchPanel) -> Void
  @Environment(AppModel.self) private var app
  @State private var summary = PanelSummary()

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
      onFind: {
        NotificationCenter.default.post(name: .kettuToggleFind, object: nil)
      },
      onInfo: {
        NotificationCenter.default.post(name: .kettuShowSessionInfo, object: nil)
      },
      onOpenMarketplace: {
        app.open(.marketplace(hostId: session.host.id, tab: .plugins))
      }
    )
    .task(id: "\(session.id):\(session.folder ?? "")") {
      guard let folder = session.folder, let projectPath else { return }
      await summary.follow(session.host, folder: folder, projectPath: projectPath, sessionId: session.id)
    }
  }
}
