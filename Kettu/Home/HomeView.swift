import KettuKit
import SwiftUI

/// Home: the Bots and the projects of every computer in one list, grouped by computer when there
/// are several. A Bot opens its main chat, a project unfolds its sessions, and the bar over the
/// list picks the computer and leads to usage and search.
struct HomeView: View {
  @Environment(AppModel.self) private var app
  @Environment(\.inSplitLayout) private var inSplitLayout
  @AppStorage(HomeBotOrder.key) private var botOrder = ""
  @AppStorage("homePinnedBotOrder") private var pinnedBotOrder = ""
  @State private var runs = RunLines()
  /// Home's reads of running sessions stop while another page covers it, so they do not hold up
  /// the session opened from it.
  @State private var onScreen = false
  /// The list, made apart from the summaries that change under it. It holds still while another
  /// page covers Home, so a session streaming in front does not draw Home again behind it.
  @State private var board = HomeBoard()
  /// The row held and moved while the list is in the order the user gave it.
  @State private var dragging: String?
  /// The computer heading currently in the air.
  @State private var movingComputer: String?
  /// The project list scope currently in the air, so its expanded projects temporarily fold close
  /// enough to reach each other.
  @State private var movingProjectScope: String?

  /// The computer the list is narrowed to, while it is still paired.
  private var filtered: HostModel? { app.hostFilter.flatMap(app.host) }
  private var hosts: [HostModel] { filtered.map { [$0] } ?? app.hosts }

  var body: some View {
    let (app, hosts, botOrder, pinnedBotOrder) = (app, hosts, botOrder, pinnedBotOrder)
    let content = board.content(HomeBoard.Key(app, hosts: hosts, botOrder: botOrder, pinnedBotOrder: pinnedBotOrder)) {
      HomeContent.build(app, hosts: hosts, botOrder: botOrder, pinnedBotOrder: pinnedBotOrder)
    }
    let open = HomeTreeExpansion.resolve(
      projects: content.allProjects.map(\.treeMeta), savedFolds: app.folds.savedStates)
    let followed = onScreen ? followed(content, open: open) : []
    Group {
      if app.hosts.isEmpty {
        HomeNoComputer()
      } else {
        list(content, open: open)
      }
    }
    .tabTopBar(home: !app.hosts.isEmpty)
    .onChange(of: app.hostFilter) {
      dragging = nil
      movingComputer = nil
      movingProjectScope = nil
    }
    .onAppear {
      onScreen = true
      app.homeOnScreen = true
      board.setCovered(false)
    }
    .onDisappear {
      // Beside a page in a split layout the list stays in view and follows on.
      guard !inSplitLayout else { return }
      onScreen = false
      app.homeOnScreen = false
      app.homeVisibleAnchors.removeAll()
      dragging = nil
      movingComputer = nil
      movingProjectScope = nil
      board.setCovered(true)
    }
    .task(id: onScreen ? runs.key(followed) : nil) {
      if onScreen { await runs.follow(followed) }
    }
    .sheet(isPresented: Binding(get: { app.cleaningBots }, set: { app.cleaningBots = $0 })) {
      IdleBotsSheet(hosts: hosts)
    }
    .fullScreenCover(isPresented: Binding(get: { app.selectingSessions }, set: { app.selectingSessions = $0 })) {
      SelectSessionsPage(hosts: hosts)
    }
    .sheet(
      item: Binding(get: { app.addingProject }, set: { app.addingProject = $0 })
    ) { target in
      if let host = app.host(target.hostId) {
        HostFolderBrowser(
          host: host,
          note: Text(
            "The project stays on \(host.displayName) and is not copied to this \(UIDevice.current.model); the agent reads and writes it there."
          )
        ) { path in
          _ = try await host.client.addProject(path)
        }
      }
    }
  }

  private func list(_ content: HomeContent, open: [String: Bool]) -> some View {
    // Until the sessions came or failed to; what came of the other lists then shows without them.
    let opening = opening
    let grouped = opening == .lists && !content.parts && !(content.isEmpty && app.homeOnly == .all)
    return List {
      notices
      // Under its own heading where the computer has one.
      ForEach(hosts.filter { host in !grouped || !content.groups.contains { $0.host === host } }) { host in
        ListGapNotice(host, named: hosts.count > 1)?.plainRow()
      }
      if opening == .loading {
        HomeLoading()
      } else if opening == .missed {
        ForEach(hosts) { HomeMissedComputer(host: $0, first: $0.id == hosts.first?.id) }
      } else if opening == .deviceOffline {
        EmptyView()
      } else if content.isEmpty && app.homeOnly == .all {
        fresh
      } else {
        if content.isEmpty {
          Text("Nothing here right now").font(Typography.body).foregroundStyle(Palette.ink3)
            .homeRow().plainRow()
        }
        pinned(content, open: open)
        if content.parts {
          parts(content, open: open)
        } else {
          ForEach(content.groups) { group in
            computer(
              group, first: group.id == content.groups.first?.id && !content.hasPinned,
              canReorder: content.groups.count > 1 && app.homeProjectSort == .custom, open: open)
          }
        }
      }
    }
    .environment(\.defaultMinListHeaderHeight, 0)
    .plainList()
    .listSectionSpacing(0)
    .contentMargins(.top, 0, for: .scrollContent)
    .contentMargins(.bottom, 24, for: .scrollContent)
    .onScrollPhaseChange { _, phase in board.setMoving(phase != .idle) }
  }

  private var opening: HomeOpening {
    .of(hosts.map { ($0.loaded || $0.gaps[.sessions] != nil, $0.arrival) }, deviceOnline: app.online)
  }

  // MARK: What stands above the list

  @ViewBuilder private var notices: some View {
    if let issue = app.knownHostsIssue {
      KnownHostsNotice(issue: issue).padding(.horizontal, 16).padding(.vertical, 6).plainRow()
    }
    if !app.pairingRequests.dismissedCards.isEmpty {
      PendingPairingBanner().padding(.horizontal, 16).padding(.vertical, 6).plainRow()
    }
    if !app.online {
      HomeNotice(icon: .wifiOff, text: Text("Your \(UIDevice.current.model) is offline"), note: asOf).plainRow()
    } else if let filtered, filtered.isOffline, opening != .missed {
      HomeNotice(
        icon: .wifiOff, text: Text(verbatim: filtered.pickerConnection()),
        button: (Text("Retry"), { filtered.retry() })
      )
      .plainRow()
    }
    if app.homeOnly != .all {
      HomeNotice(
        icon: .filter, text: Text("Filter: \(app.homeOnly.name)"),
        button: (Text("Clear"), { withAnimation(.snappy) { app.homeOnly = .all } })
      )
      .plainRow()
    }
  }

  /// When the lists shown were last current.
  private var asOf: Text? {
    hosts.compactMap(\.cachedAt).max().map {
      Text("As of \(RelativeTime.clock($0.timeIntervalSince1970 * 1000))")
    }
  }

  // MARK: The list

  @ViewBuilder private func pinned(_ content: HomeContent, open: [String: Bool]) -> some View {
    if content.hasPinned {
      // Collapse Pinned too while moving a computer heading so computer rows stay within reach.
      let unfolded = movingComputer == nil && app.folds.isOpen(key: homePinnedFoldKey, defaultOpen: true)
      let several = app.hosts.count > 1 && filtered == nil
      Section {
        if unfolded {
          bots(
            content.pinnedGlobalBots, among: content.pinnedGlobalBots, scope: "pinned.global",
            showComputer: several, order: $pinnedBotOrder)
          bots(
            content.pinnedComputerBots, among: content.pinnedComputerBots, scope: "pinned.computer",
            showComputer: several, order: $pinnedBotOrder)
          projects(
            content.pinnedGlobalProjects, open: open, across: several, scope: "pinned.global", inPinned: true)
          projects(
            content.pinnedComputerProjects, open: open, across: several, scope: "pinned.computer", inPinned: true)
          ForEach(content.pinnedNodes) { node in
            HomeNodeRow(
              node: node, run: node.session.flatMap { runs.line(node.host, $0) }, runs: runs, place: .top,
              computer: several ? node.host.displayName : nil, selected: isOpen(node),
              isChildSelected: { isOpen($0, on: node.host) })
          }
        }
      } header: {
        header {
          HomePinnedHeader(
            count: content.pinnedCount, folded: !unfolded, byComputer: !content.parts,
            waiting: content.pinnedWaiting, running: content.pinnedRunning
          ) {
            let reduceMotion = UIAccessibility.isReduceMotionEnabled
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
              app.folds.set(key: homePinnedFoldKey, open: !unfolded)
            }
          }
          .trackHomeAnchor(homePinnedFoldKey, in: app)
          .trackHomeAnchor("home:top", in: app)
        }
      }
      .listSectionSeparator(.hidden)
    }
  }

  @ViewBuilder private func computer(
    _ group: HomeContent.Group, first: Bool, canReorder: Bool, open: [String: Bool]
  ) -> some View {
    let key = homeHostFoldKey(group.host.id)
    // While a computer is moved only the headings stand, close enough to reach.
    let unfolded = movingComputer == nil && app.folds.isOpen(key: key, defaultOpen: true)
    Section {
      ListGapNotice(group.host)?.plainRow()
      if unfolded {
        bots(
          group.pinnedBots, among: group.pinnedBots, scope: "computer.\(group.host.id).pinned",
          showComputer: false, order: $pinnedBotOrder)
        bots(
          group.unpinnedBots, among: group.unpinnedBots, scope: "computer.\(group.host.id).regular",
          showComputer: false, order: $botOrder)
        projects(
          group.pinnedProjects, open: open, across: false, scope: "computer.\(group.host.id).pinned",
          inPinned: false)
        ForEach(group.pinnedNodes) { node in
          HomeNodeRow(
            node: node, run: node.session.flatMap { runs.line(node.host, $0) }, runs: runs, place: .top, computer: nil,
            selected: isOpen(node), isChildSelected: { isOpen($0, on: node.host) })
        }
        projects(
          group.projects, open: open, across: false, scope: "computer.\(group.host.id).regular",
          inPinned: false)
        if group.bots.isEmpty && group.pinnedProjects.isEmpty && group.pinnedNodes.isEmpty && group.projects.isEmpty {
          if group.hasTopPinned {
            Text("Everything here is in Pinned above.")
              .font(Typography.scaled(15, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink3)
              .homeRow()
              .plainRow()
          } else if group.host.state.isConnected {
            start(on: group.host)
          }
        }
      }
    } header: {
      header {
        HomeComputerHeader(
          host: group.host, folded: !unfolded, first: first, waiting: group.waiting, running: group.running,
          hasHeaderContextMenu: true
        ) {
          withAnimation(.snappy(duration: 0.22)) { app.folds.set(key: key, open: !unfolded) }
        }
        .opacity(movingComputer == group.host.id ? 0.5 : 1)
        .background {
          ListDragReorder(
            scope: "home.computer",
            id: group.host.id,
            enabled: canReorder,
            onDragging: { active in
              withAnimation(.snappy(duration: 0.22)) {
                if active {
                  movingComputer = group.host.id
                } else if movingComputer == group.host.id {
                  movingComputer = nil
                }
              }
            },
            contextMenu: { computerMenu(group.host, canReorder: canReorder) }
          ) { moveComputer($0, to: group.host.id) }
        }
        .trackHomeAnchor(key, in: app)
        .trackHomeAnchor(first ? "home:top" : nil, in: app)
      }
    }
    .listSectionSeparator(.hidden)
  }

  @ViewBuilder private func parts(_ content: HomeContent, open: [String: Bool]) -> some View {
    let online = hosts.filter(\.state.isConnected)
    let several = app.hosts.count > 1 && filtered == nil
    let shownBots = content.bots
    // A computer whose list did not come may well have some.
    let botless = online.first { $0.gaps[.bots] == nil }
    let projectless = online.first { $0.gaps[.projects] == nil }
    let showBotsSection = !shownBots.isEmpty || (!content.hasAnyBots && app.homeOnly == .all && botless != nil)
    let showProjectsSection =
      !content.projects.isEmpty
      || (!content.hasAnyProjects && app.homeOnly == .all && (projectless != nil || online.isEmpty))
    if showBotsSection {
      Section {
        if shownBots.isEmpty, let botless { HomeFirstBotRow(host: botless).plainRow() }
        bots(shownBots, among: shownBots, scope: "flat.regular", showComputer: several, order: $botOrder)
      } header: {
        header {
          HomePartHeader(title: Text("Bots"), count: shownBots.count, hosts: online) { host in
            app.open(.newBot(NewBotRoute(hostId: host.id)))
          }
          .trackHomeAnchor("home:bots", in: app)
          .trackHomeAnchor(!content.hasPinned ? "home:top" : nil, in: app)
        }
      }
      .listSectionSeparator(.hidden)
    }
    if showProjectsSection {
      Section {
        projects(content.projects, open: open, across: several, scope: "flat.regular", inPinned: false)
        if content.projects.isEmpty, let projectless { HomeFirstProjectRow(host: projectless).plainRow() }
      } header: {
        header {
          HomePartHeader(
            title: Text("Projects"), count: content.projects.count { $0.project != nil }, hosts: online
          ) { host in
            app.addingProject = AddProjectTarget(hostId: host.id)
          }
          .trackHomeAnchor("home:projects", in: app)
          .trackHomeAnchor(!content.hasPinned && !showBotsSection ? "home:top" : nil, in: app)
        }
      }
      .listSectionSeparator(.hidden)
    }
  }

  private func header<C: View>(@ViewBuilder _ content: () -> C) -> some View {
    content()
      .background(Palette.app)
      .textCase(nil)
      .listRowInsets(EdgeInsets())
  }

  @ViewBuilder private func bots(
    _ items: [HostBot], among shown: [HostBot], scope: String, showComputer: Bool, order: Binding<String>
  ) -> some View {
    let canDrag = shown.count > 1
    ForEach(items) { item in
      let place = item.host.id
      HomeBotRow(
        item: item, place: showComputer ? item.host.displayName : nil,
        selected: isOpen(item)
      )
      .opacity(dragging == item.id ? 0.55 : 1)
      .background {
        ListDragReorder(
          scope: "home.bot.\(scope)",
          id: item.id,
          enabled: canDrag,
          onDragging: { active in
            withAnimation(.snappy(duration: 0.2)) {
              if active {
                dragging = item.id
              } else if dragging == item.id {
                dragging = nil
              }
            }
          }
        ) { source in
          guard shown.contains(where: { $0.id == source }),
            let next = HomeBotOrder.move(source, to: item.id, shown: shown, saved: order.wrappedValue)
          else { return }
          withAnimation(.snappy(duration: 0.2)) { order.wrappedValue = next }
        }
      }
      .plainRow()
      if app.folds.isOpen(key: item.bot.chatsFoldKey(on: place), defaultOpen: false), item.bot.openChats.count > 1 {
        ForEach(Array(item.bot.openChats.enumerated()), id: \.element.id) { index, chat in
          HomeBotChatRow(item: item, chat: chat, main: index == 0, selected: isOpen(chat, of: item)).plainRow()
        }
      }
    }
  }

  @ViewBuilder private func projects(
    _ items: [HomeProject], open: [String: Bool], across: Bool, scope: String, inPinned: Bool
  ) -> some View {
    ForEach(items) { item in
      let unfolded = movingProjectScope != scope && (open[item.foldKey] ?? false)
      let peerCount = items.count { peer in
        peer.project != nil && peer.effectivePinScope == item.effectivePinScope && (across || peer.host === item.host)
          && movable(peer, across: across)
      }
      let canDrag = peerCount > 1 && movable(item, across: across)
      let dragScope = "home.project.\(scope)"
      HomeProjectRow(
        item: item, open: unfolded, place: across ? item.host.displayName : nil, dragging: dragging == item.id
      ) {
        withAnimation(.snappy(duration: 0.22)) { app.folds.set(key: item.foldKey, open: !unfolded) }
      }
      .background {
        ListDragReorder(
          scope: dragScope,
          id: item.id,
          enabled: canDrag,
          onDragging: { active in
            withAnimation(.snappy(duration: 0.22)) {
              if active {
                dragging = item.id
                movingProjectScope = scope
              } else {
                if dragging == item.id { dragging = nil }
                if movingProjectScope == scope { movingProjectScope = nil }
              }
            }
          }
        ) { source in
          reorder(source, to: item, among: items, across: across, inPinned: inPinned)
        }
      }
      .trackHomeAnchor(item.foldKey, in: app)
      .plainRow()
      if unfolded {
        let shown = item.visibleRows
        ForEach(shown) { row in
          if row.botId == nil {
            ForEach(row.nodes) { node in
              HomeNodeRow(
                node: node, run: node.session.flatMap { runs.line(item.host, $0) }, runs: runs,
                selected: isOpen(node), isChildSelected: { isOpen($0, on: item.host) })
            }
          } else {
            botWork(row)
          }
        }
        if item.nodes.count > shown.reduce(0, { $0 + $1.nodes.count }) {
          HomeMoreRow(count: item.nodes.count, dim: item.host.isOffline) { item.openProjectPage(in: app) }.plainRow()
        }
      }
    }
  }

  /// A Bot's work sessions in a project, folded until the user opens them.
  @ViewBuilder private func botWork(_ row: HomeRow) -> some View {
    let unfolded = app.folds.isOpen(key: row.id, defaultOpen: false)
    HomeBotWorkRow(
      row: row, open: unfolded,
      selected: !unfolded
        && row.nodes.contains(where: { node in
          isOpen(node) || node.children.contains { isOpen($0, on: node.host) }
        })
    ) {
      withAnimation(.snappy(duration: 0.22)) { app.folds.set(key: row.id, open: !unfolded) }
    }
    .plainRow()
    if unfolded {
      ForEach(row.nodes) { node in
        HomeNodeRow(
          node: node, run: node.session.flatMap { runs.line(node.host, $0) }, runs: runs, place: .underBot,
          selected: isOpen(node), isChildSelected: { isOpen($0, on: node.host) })
      }
    }
  }

  /// A computer with nothing on it yet, among others that have something.
  @ViewBuilder private func start(on host: HostModel) -> some View {
    if host.gaps[.projects] == nil { HomeFirstProjectRow(host: host).plainRow() }
  }

  /// Nothing on any computer shown yet.
  @ViewBuilder private var fresh: some View {
    let online = hosts.filter(\.state.isConnected)
    if !online.isEmpty {
      if let host = online.first(where: { $0.gaps[.bots] == nil }) {
        Section {
          HomeFirstBotRow(host: host).plainRow()
        } header: {
          header { HomePartHeader(title: Text("Bots")) }
        }
        .listSectionSeparator(.hidden)
      }
      if let host = online.first(where: { $0.gaps[.projects] == nil }) {
        Section {
          HomeFirstProjectRow(host: host).plainRow()
        } header: {
          header { HomePartHeader(title: Text("Projects")) }
        }
        .listSectionSeparator(.hidden)
      }
    } else {
      ForEach(hosts) { host in
        HomeComputerHeader(host: host, folded: false, first: host.id == hosts.first?.id, waiting: 0, running: 0) {}
          .plainRow()
      }
    }
  }

  // MARK: What is open beside the list

  private func isOpen(_ node: HomeNode) -> Bool {
    guard inSplitLayout else { return false }
    if let session = node.session {
      let ref = SessionRef(hostId: node.host.id, sessionId: session.id)
      return app.selection == ref || app.paths[.home]?.first == .session(ref)
    }
    if let task = node.task {
      return app.selection == nil && app.paths[.home]?.first == .task(TaskRef(hostId: node.host.id, taskId: task.id))
    }
    return false
  }

  private func isOpen(_ child: HomeChild, on host: HostModel) -> Bool {
    guard inSplitLayout, let sessionId = child.sessionId else { return false }
    let ref = SessionRef(hostId: host.id, sessionId: sessionId)
    return app.selection == ref || app.paths[.home]?.first == .session(ref)
  }

  private func isOpen(_ item: HostBot) -> Bool {
    guard inSplitLayout, app.selection == nil else { return false }
    let ref = BotRef(hostId: item.host.id, botId: item.bot.id)
    return app.paths[.home]?.first == .bot(ref)
  }

  private func isOpen(_ chat: BotChat, of item: HostBot) -> Bool {
    guard inSplitLayout, app.selection == nil, case .botChat(let route)? = app.paths[.home]?.first else { return false }
    return route.hostId == item.host.id && route.botId == item.bot.id && route.chatId == chat.id
  }

  // MARK: The user's own order

  private func movable(_ item: HomeProject, across: Bool) -> Bool {
    guard app.homeProjectSort == .custom, app.homeOnly == .all, let project = item.project else { return false }
    return across || (item.host.state.isConnected && project.movable)
  }

  /// Moves a computer to another's place in the order kept on this device.
  private func moveComputer(_ source: String, to target: String) {
    withAnimation(.snappy(duration: 0.2)) {
      app.moveHost(source, to: target)
    }
  }

  /// Native context menu for a computer's section header on Home, attached directly on the header
  /// reusable view because `List` drops SwiftUI `.contextMenu` on section headers.
  private func computerMenu(_ host: HostModel, canReorder: Bool) -> UIMenu {
    var actions: [UIMenuElement] = [
      UIAction(title: String(localized: "Show only \(host.displayName)"), image: UIImage(resource: .filter)) { _ in
        app.pickComputer(host.id)
      },
      UIAction(title: String(localized: "Open \(host.displayName)"), image: UIImage(resource: .laptop)) { _ in
        app.open(.host(host.id))
      },
    ]
    if canReorder, let index = app.hosts.firstIndex(where: { $0.id == host.id }) {
      var orderActions: [UIAction] = []
      if index > 0 {
        orderActions.append(
          UIAction(title: String(localized: "Move up"), image: UIImage(resource: .arrowUp)) { _ in
            withAnimation(.snappy) { app.moveHosts(from: IndexSet(integer: index), to: index - 1) }
          })
      }
      if index < app.hosts.count - 1 {
        orderActions.append(
          UIAction(title: String(localized: "Move down"), image: UIImage(resource: .arrowDown)) { _ in
            withAnimation(.snappy) { app.moveHosts(from: IndexSet(integer: index), to: index + 2) }
          })
      }
      if !orderActions.isEmpty {
        actions.append(UIMenu(options: .displayInline, children: orderActions))
      }
    }
    return UIMenu(children: actions)
  }

  /// Moves a project to another's place within the same pin scope: global pinned among global
  /// pinned, computer-pinned among computer-pinned, and unpinned among unpinned. Dragging never
  /// crosses places and never pins or unpins.
  private func reorder(
    _ sourceId: String,
    to target: HomeProject,
    among items: [HomeProject],
    across: Bool,
    inPinned: Bool
  ) {
    guard let from = items.firstIndex(where: { $0.id == sourceId }),
      let to = items.firstIndex(where: { $0.id == target.id }), from != to
    else { return }
    let source = items[from]
    guard source.project != nil, target.project != nil, source.effectivePinScope == target.effectivePinScope else {
      return
    }
    let peers = items.filter { $0.project != nil && $0.effectivePinScope == source.effectivePinScope }
    guard let peerFrom = peers.firstIndex(where: { $0.id == sourceId }),
      let peerTo = peers.firstIndex(where: { $0.id == target.id })
    else { return }
    if across {
      withAnimation(.snappy(duration: 0.2)) {
        let dest = peerTo > peerFrom ? peerTo + 1 : peerTo
        if inPinned {
          app.movePinnedProjects(peers.map(\.id), from: IndexSet(integer: peerFrom), to: dest)
        } else {
          app.moveFlatProjects(peers.map(\.id), from: IndexSet(integer: peerFrom), to: dest)
        }
      }
      return
    }
    guard source.host === target.host, let path = source.project?.path else { return }
    let host = source.host
    if source.isPinned {
      var paths = peers.compactMap { $0.project?.path }
      paths.insert(paths.remove(at: peerFrom), at: peerTo)
      let preserved = (host.noProject?.pinnedProjectOrder ?? []).filter { !paths.contains($0) }
      withAnimation(.snappy(duration: 0.2)) {
        host.setPinnedProjectOrder(paths + preserved)
        HomeBoard.refreshNow()
      }
    } else {
      let next = peerTo < peerFrom ? peerTo : peerTo + 1
      withAnimation(.snappy(duration: 0.2)) {
        host.moveProject(path, before: next < peers.count ? peers[next].project?.path : nil)
        HomeBoard.refreshNow()
      }
    }
  }

  // MARK: What the rows read

  /// The running sessions in view, whose plans their rows show.
  private func followed(_ content: HomeContent, open: [String: Bool]) -> [HomeSession] {
    let rows = content.allProjects.filter { open[$0.foldKey] == true }.flatMap(\.visibleRows)
      .filter { $0.botId == nil || app.folds.isOpen(key: $0.id, defaultOpen: false) }
    let nodes = content.allPinnedNodes + rows.flatMap(\.nodes)
    var out: [HomeSession] = []
    for node in nodes {
      if let summary = node.session, summary.status.isRunning {
        out.append((node.host, summary))
      }
      if !node.children.isEmpty && app.folds.isOpen(node) {
        for child in node.children {
          if let summary = child.session, summary.status.isRunning {
            out.append((node.host, summary))
          }
        }
      }
    }
    return out
  }
}

extension View {
  /// Tracks whether a Home section heading or project row is currently on screen, so pin actions
  /// know when the row's new place is out of view and show a toast with Undo.
  fileprivate func trackHomeAnchor(_ key: String?, in app: AppModel) -> some View {
    onAppear {
      if let key { app.homeVisibleAnchors.insert(key) }
    }
    .onDisappear {
      if let key { app.homeVisibleAnchors.remove(key) }
    }
  }
}
