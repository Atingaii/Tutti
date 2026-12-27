import KettuKit
import SwiftUI

/// The four tabs, on iPhone and at the foot of the list on iPad: Home, Inbox, Library and
/// Computers. You is pushed from the account's picture and Usage from the button on Home's bar.
enum AppSection: Hashable, CaseIterable {
  case home, inbox, library, computers

  /// Maps to KettuKit's pure external navigation tab enum.
  var externalTab: ExternalNavTab {
    switch self {
    case .home: .home
    case .inbox: .inbox
    case .library: .library
    case .computers: .computers
    }
  }

  init(_ externalTab: ExternalNavTab) {
    switch externalTab {
    case .home: self = .home
    case .inbox: self = .inbox
    case .library: self = .library
    case .computers: self = .computers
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
  /// A Bot, open on its main chat.
  case bot(BotRef)
  /// What a Bot is and can do: its tasks, memory, files and settings, from its picture. Opened from
  /// a chat it has that chat's session, whose terminals it leads to.
  case botAbout(BotRef, chatSessionId: String?)
  /// The terminals of a Bot's chat, from the Bot's overview.
  case botTerminals(SessionRef)
  /// A specific chat (main, parallel, or channel) of a Bot.
  case botChat(BotChatRoute)
  /// A Bot's three-tab work panel (Tasks / Memory / Space).
  case botPanel(BotPanelRoute)
  /// One job of a Bot's tasks, pushed from a reference to it.
  case botTask(hostId: String, botId: String, requestId: String)
  /// A Bot's five-tab settings page.
  case botSettings(BotSettingsRoute)
  /// Push-style full-page New Bot flow (with optional proposal prefill).
  case newBot(NewBotRoute)
  /// Connecting an account at a service as a Bot.
  case externalConnect(hostId: String?, ExternalProvider)
  /// The document a task's round handed in, to read and review over the task's page.
  case taskDocument(TaskRef, roundId: String, toReview: Bool = false)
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
  /// A host's terminals, outside any project.
  case hostTerminal(String)
  /// A host's files, from its home folder or the one named.
  case hostFiles(String, path: String?)
  /// The simulators, emulators and phones on a host.
  case hostDevices(String)
  /// How this device reaches every computer.
  case network
  /// Kettu's and the agents' updates on every computer.
  case updates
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
  /// Every artifact, from the Library.
  case artifacts
  /// Recently deleted artifacts, optionally narrowed to a host or project scope.
  case recentlyDeletedArtifacts(hostId: String?, scope: ArtifactsView.Scope?)
  /// Every workflow task, from the Library.
  case workflowTasks
  case routines(hostId: String?)
  /// A routine's run, its session under the run's banner.
  case routineRun(RoutineRunRef)
  /// A single routine's page pushed directly from a session entry.
  case routine(hostId: String, routineId: String)
  /// New routine, on a computer or with an example filled in.
  case newRoutine(hostId: String?, example: RoutineExample?)
  /// Usage of every computer, or of one and an agent's account on it.
  case usage(hostId: String?, agent: String? = nil)
  /// One computer's Marketplace, or every computer's without one.
  case marketplace(hostId: String?, tab: MarketTab)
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

  /// A page a row of You opens.
  var isUnderYou: Bool {
    switch self {
    case .you, .language, .phoneReport: true
    default: false
    }
  }

  /// The Bot's chat page this route opens. No chat id means the main chat.
  var botPage: (ref: BotRef, chatId: String?, draftQuote: String?)? {
    switch self {
    case .bot(let ref): (ref, nil, nil)
    case .botChat(let route):
      (BotRef(hostId: route.hostId, botId: route.botId), route.chatId, route.draftQuote)
    default: nil
    }
  }

  /// What keeps a page beside the list the same page: the chats of one Bot share one, which switches
  /// between them. A quote to write under gets a page of its own.
  var pageIdentity: AppRoute {
    if let page = botPage, page.draftQuote == nil { return .bot(page.ref) }
    return self
  }

  /// 转换为供 KettuKit 导航规划器检查的抽象路由节点。
  var externalRoute: ExternalNavRoute {
    switch self {
    case .project(let hostId, let path): .project(hostId: hostId, path: path)
    case .noProject(let hostId): .noProject(hostId: hostId)
    case .session(let ref): .session(hostId: ref.hostId, sessionId: ref.sessionId)
    case .task(let ref): .task(hostId: ref.hostId, taskId: ref.taskId)
    case .bot(let ref): .bot(hostId: ref.hostId, botId: ref.botId)
    case .botChat(let route): .botChat(hostId: route.hostId, botId: route.botId, chatId: route.chatId)
    case .routines(let hostId): .routines(hostId: hostId)
    case .routine(let hostId, let routineId): .routine(hostId: hostId, routineId: routineId)
    case .routineRun(let ref): .routineRun(hostId: ref.hostId, sessionId: ref.sessionId)
    default: .other
    }
  }

  /// Maps this route to KettuKit's Artifact -> Session navigation planner route.
  var artifactNavigationRoute: ArtifactNavigationRoute {
    switch self {
    case .session(let ref): .session(hostId: ref.hostId, sessionId: ref.sessionId)
    case .bot(let ref): .bot(hostId: ref.hostId, botId: ref.botId)
    case .botChat(let route): .botChat(hostId: route.hostId, botId: route.botId, chatId: route.chatId)
    default: .other
    }
  }
}

/// The whole window: the tabs with pages pushed over them, or, where there is room, the tabs as a
/// list beside the page.
struct MainView: View {
  @Environment(AppModel.self) private var app
  @Environment(\.horizontalSizeClass) private var sizeClass
  @State private var hasSyncedSizeClass = false
  @State private var bars = BottomBars()

  private static let workbenchGridBuilder = TabletWorkbenchGridBuilder { session, onSelect in
    AnyView(TabletSessionWorkbenchGrid(session: session, onSelectPanel: onSelect))
  }

  var body: some View {
    @Bindable var app = app
    @Bindable var requests = app.requests
    Group {
      if sizeClass == .regular {
        TabletWorkbenchHost(gridBuilder: Self.workbenchGridBuilder) {
          SplitMain()
        }
        .environment(\.inSplitLayout, true)
      } else {
        TabsMain()
      }
    }
    .measuresWindowBottom(bars)
    .overlay(alignment: .bottom) {
      if CrashReports.shared.notice && app.toast == nil
        && (app.paths[.home]?.isEmpty ?? true)
      {
        CrashNotice()
          .padding(.horizontal, 16)
          .aboveTabBar(otherwise: 24)
          .transition(.move(edge: .bottom).combined(with: .opacity))
      }
    }
    .animation(.snappy, value: CrashReports.shared.notice)
    .overlay(alignment: .bottom) {
      if let toast = app.toast {
        ToastView(toast: toast) { app.toast = nil }
          .aboveTabBar(otherwise: 96)
          .transition(.move(edge: .bottom).combined(with: .opacity))
          .id(toast.id)
      }
    }
    .animation(.snappy, value: app.toast?.id)
    .environment(bars)
    .popHost()
    .drawer(isPresented: $requests.sheet) { NeedDrawer() }
    .drawer(item: $app.pinning) { PinPlaceDrawer(target: $0) }
    .modifier(RequestReads())
    .pairingRequestSheet(app.pairingRequests)
    .fullScreenCover(item: $app.pairing) { request in
      PairingView(app: app, link: request.link, added: { app.addedComputers += 1 }) { app.pairing = nil }
    }
    .fullScreenCover(item: $app.remoteDesktop) { target in
      if let host = app.host(target.hostId) {
        RemoteDesktopView(host: host) { app.remoteDesktop = nil }
      }
    }
    .onOpenURL { app.handle($0, regular: app.usesSplitSelection) }
    .onChange(of: app.openedPairing?.id, initial: true) { showOpenedPairing() }
    .onChange(of: app.lock.locked) { showOpenedPairing() }
    .onChange(of: sizeClass, initial: true) {
      let isRegular = sizeClass == .regular
      if hasSyncedSizeClass {
        app.adaptNavigation(toRegular: isRegular)
        OrientationLock.refreshSupportedOrientations()
      } else {
        hasSyncedSizeClass = true
        app.adaptNavigation(toRegular: isRegular)
        if !isRegular { app.adaptSplitSelection(enabled: false) }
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
    case .bot(let ref, _): "bot:\(ref.hostId)/\(ref.botId)"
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
      app.openExternalSession(hostId: ref.hostId, sessionId: ref.sessionId, regular: app.usesSplitSelection)
    case .bot(let ref, let text): app.openExternalBot(ref, text: text)
    case .newSession(let share):
      app.startNewSession(
        NewSessionTarget(
          hostId: share.hostId, projectPath: share.projectPath, agentId: share.agentId, draft: share.draft,
          shareId: share.id))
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

/// The page a route names.
struct RouteView: View {
  let route: AppRoute
  @Environment(AppModel.self) private var app

  var body: some View { page.id(ownPage) }

  /// A link can put another session or task where one is on screen. Named by what it shows, such a
  /// page is then a new one that reads it, not the old one with its state.
  private var ownPage: AppRoute? {
    switch route {
    case .session, .task, .routineRun: route
    default: nil
    }
  }

  @ViewBuilder private var page: some View {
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
    // One case for both, so that a page told of another chat of its Bot is still the same page.
    case .bot, .botChat:
      if let page = route.botPage, let host = app.host(page.ref.hostId) {
        BotChatView(
          host: host, botId: page.ref.botId,
          chatId: page.chatId ?? host.bot(page.ref.botId)?.defaultChat?.id ?? "main", draftQuote: page.draftQuote)
      }
    case .botAbout(let ref, let chatSessionId):
      if let host = app.host(ref.hostId) {
        BotAboutView(host: host, botId: ref.botId, chatSessionId: chatSessionId)
      }
    case .botTerminals(let ref):
      if let host = app.host(ref.hostId) {
        SurfacesPage(session: host.session(ref.sessionId), initialFocus: .chatTerminals)
          .toolbarVisibility(.hidden, for: .tabBar)
      }
    case .botPanel(let route):
      if let host = app.host(route.hostId) {
        BotWorkPage(host: host, botId: route.botId, tab: route.tab)
      }
    case .botTask(let hostId, let botId, let requestId):
      if let host = app.host(hostId), let bot = host.bot(botId) {
        BotTaskDetailView(host: host, bot: bot, requestId: requestId)
      }
    case .botSettings(let route):
      if let host = app.host(route.hostId) {
        BotSettingsPage(host: host, botId: route.botId, page: route.tab)
      }
    case .newBot(let route):
      NewBotPage(hostId: route.hostId, prefill: route.prefill)
    case .externalConnect(let hostId, let provider):
      ExternalConnectPage(hostId: hostId, provider: provider)
    case .taskDocument(let ref, let roundId, let toReview):
      if let host = app.host(ref.hostId) {
        TaskDocumentScreen(host: host, taskId: ref.taskId, roundId: roundId, toReview: toReview)
      }
    case .search: SearchView()
    case .overview: NeedPage()
    case .inboxDetail(let route): InboxDetailPage(initialRoute: route)
    case .newSession(let target): NewSessionView(target: target)
    case .phoneReport(let crash): PhoneReportPage(crash: crash)
    case .newSubSession(let parent):
      if let host = app.host(parent.hostId) { NewSubSessionPage(host: host, parentId: parent.sessionId) }
    case .hosts: ComputersTab()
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
      if let host = app.host(id) { GeneralSettingsPage(host: host) }
    case .archivedSessions(let id):
      if let host = app.host(id) { ArchivedSessionsView(host: host) }
    case .manage(let id, let page):
      if let host = app.host(id) { HostManagePage(host: host, page: page) }
    case .hostNotifications(let id):
      if let host = app.host(id) { HostNotificationsPage(host: host) }
    case .hostLoad(let id):
      if let host = app.host(id) { HostLoadPage(host: host) }
    case .hostTerminal(let id):
      if let host = app.host(id) { HostTerminalPage(host: host) }
    case .hostFiles(let id, let path):
      if let host = app.host(id) { HostFileBrowserPage(host: host, start: path) }
    case .hostDevices(let id):
      if let host = app.host(id) { HostDevicesPage(host: host) }
    case .network: NetworkPage()
    case .updates: UpdatesPage()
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
    case .artifacts: ArtifactsView()
    case .recentlyDeletedArtifacts(let hostId, let scope):
      RecentlyDeletedView(hostId: hostId, scope: scope)
    case .workflowTasks: WorkflowTasksPage()
    case .routines(let hostId): RoutinesView(hostId: hostId)
    case .newRoutine(let hostId, let example): NewRoutinePage(hostId: hostId, example: example)
    case .routineRun(let ref):
      if let host = app.host(ref.hostId) { RoutineRunScreen(ref: ref, host: host) }
    case .routine(let hostId, let routineId):
      if let host = app.host(hostId) { RoutinePage(host: host, routineId: routineId) }
    case .usage(let hostId, let agent): UsageView(hostId: hostId, agent: agent)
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
