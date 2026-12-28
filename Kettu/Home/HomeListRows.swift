import KettuKit
import SwiftUI

/// A project on Home: its folder, its name, what goes on in it while it is folded, and the
/// chevron. A tap unfolds its sessions; one without any opens its page.
struct HomeProjectRow: View {
  let item: HomeProject
  let open: Bool
  /// In the flat list, the computer it is on.
  var place: String?
  var dragging = false
  let toggle: () -> Void
  @Environment(AppModel.self) private var app
  @State private var removing = false
  @State private var archiving = false
  @State private var editing = false

  private var host: HostModel { item.host }

  var body: some View {
    let empty = item.nodes.isEmpty
    Button {
      if empty { item.openProjectPage(in: app) } else { toggle() }
    } label: {
      HStack(spacing: 10) {
        icon.frame(width: HomeSize.mark, height: HomeSize.mark)
        item.name.font(Typography.scaled(17, relativeTo: .body)).foregroundStyle(Palette.ink)
        if let place {
          Text(verbatim: place).font(Typography.scaled(15, relativeTo: .subheadline)).foregroundStyle(Palette.faint)
        }
        Spacer(minLength: 8)
        if !open { HomeRowEndView(end) }
        Image(icon: .chevronRight)
          .font(Typography.icon(13)).foregroundStyle(Palette.faint)
          .rotationEffect(.degrees(open ? 90 : 0))
          .frame(width: 18)
      }
      .lineLimit(1)
      .homeRow(dim: host.isOffline)
      .opacity(dragging ? 0.6 : 1)
    }
    .buttonStyle(RowPressStyle())
    .accessibilityElement(children: .combine)
    .accessibilityHint(empty ? Text("") : open ? Text("Double-tap to collapse") : Text("Double-tap to expand"))
    .contextMenu {
      HomeProjectContextMenu(
        item: item, includeOpenProject: true, onEditProject: { editing = true },
        onRequestArchive: { archiving = true }, onRequestRemove: { removing = true })
    }
    .swipeActions(edge: .leading) {
      if item.hasUnread {
        SwipeButton(title: Text("Mark as read"), icon: .checkDouble, color: Palette.control) { item.markAllRead() }
      }
    }
    .removeProjectConfirmation($removing, host: host, project: item.project) { item.removeProject() }
    .alert(Text("Archive \u{201C}\(item.project?.name ?? "")\u{201D}?"), isPresented: $archiving) {
      Button("Archive", role: .destructive) { item.archiveProject() }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Its sessions are archived and hidden from Home. The folder on \(host.displayName) stays.")
    }
    .sheet(isPresented: $editing) {
      if let project = item.project { EditProjectSheet(host: host, project: project) }
    }
  }

  @ViewBuilder private var icon: some View {
    if let project = item.project {
      ProjectIconMark(
        icon: project.icon, size: 23, fallback: .folder(repo: project.isRepository), dynamicType: false)
    } else {
      Image(icon: .folder).font(Typography.icon(20)).foregroundStyle(Palette.ink2)
    }
  }

  /// The most pressing thing under it while it is folded.
  private var end: HomeRowEnd {
    if item.treeWaitingCount > 0 { return .waits }
    if item.treeRunningCount > 0 { return .runs(live: host.state.isConnected, step: nil) }
    if item.hasUnread { return .unread }
    return item.nodes.isEmpty || item.updatedAt == 0
      ? .none : .time(RelativeTime.brief(host.clock.local(item.updatedAt)))
  }
}

/// A session or a workflow task on Home, one line: its mark, its title and where it stands.
struct HomeNodeRow: View {
  let node: HomeNode
  let run: RunLine?
  var runs: RunLines? = nil
  var place = HomeNodePlace.project
  /// In a list of several computers' rows, the one it is on.
  var computer: String?
  var selected = false
  var isChildSelected: (HomeChild) -> Bool = { _ in false }
  @Environment(AppModel.self) private var app
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var host: HostModel { node.host }

  var body: some View {
    let children = node.children
    let hasChildren = !children.isEmpty
    let expanded = hasChildren && app.folds.isOpen(node)
    let swarmMembers = node.session.map { host.swarmSidebarMembers(for: $0) } ?? []
    let hasInteractive = hasChildren || (node.session != nil && !node.allSubagents.isEmpty)
    let rowSelected = selected || (hasChildren && !expanded && children.contains(where: isChildSelected))
    let metrics = SessionTreeMetrics.home(place)
    let toggle: (() -> Void)? =
      hasChildren
      ? {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
          app.folds.set(node, open: !expanded)
        }
      }
      : nil

    Group {
      switch node.kind {
      case .session(let summary):
        HomeSessionRow(host: host, summary: summary, hasKids: hasChildren, holdsButtons: hasInteractive) {
          label(
            childrenCount: children.count,
            childrenOpen: expanded,
            toggleChildren: toggle,
            rolledUp: !expanded,
            selected: rowSelected,
            stub: expanded && swarmMembers.isEmpty,
            metrics: metrics
          )
        }
        .dustAnchor(key: DustKey.session(hostId: host.id, sessionId: summary.id), background: Palette.app)
      case .task(let task):
        HomeTaskRow(host: host, task: task, holdsButtons: hasChildren) {
          label(
            childrenCount: children.count,
            childrenOpen: expanded,
            toggleChildren: toggle,
            rolledUp: !expanded,
            selected: rowSelected,
            stub: expanded,
            metrics: metrics
          )
        }
        .dustAnchor(key: DustKey.task(hostId: host.id, taskId: task.id), background: Palette.app)
      }
    }
    .plainRow()
    if let summary = node.session {
      ForEach(swarmMembers) { member in
        SwarmSessionMemberRow(
          member: member,
          selected: member.sessionId.map { app.selection == SessionRef(hostId: host.id, sessionId: $0) } ?? false,
          offline: host.isOffline
        ) {
          app.openSwarmSidebarMember(host: host, coordinator: summary, member: member)
        }
        .plainRow()
      }
    }
    if expanded {
      ForEach(Array(children.enumerated()), id: \.element.id) { index, child in
        HomeChildRow(
          node: node,
          child: child,
          place: SessionTreePlace(children, index),
          metrics: metrics,
          run: child.session.flatMap { runs?.line(host, $0) },
          selected: isChildSelected(child)
        )
        .plainRow()
      }
    }
  }

  private func label(
    childrenCount: Int,
    childrenOpen: Bool,
    toggleChildren: (() -> Void)?,
    rolledUp: Bool,
    selected: Bool,
    stub: Bool,
    metrics: SessionTreeMetrics
  ) -> some View {
    HomeNodeLabel(
      node: node,
      run: run,
      place: place,
      computer: computer,
      childrenCount: childrenCount,
      childrenOpen: childrenOpen,
      toggleChildren: toggleChildren,
      rolledUp: rolledUp
    )
    .homeRow(leading: place.leading, dim: host.isOffline, selected: selected)
    .sessionTreeStub(stub, metrics: metrics)
  }
}

/// What a session's or a task's row stands under.
enum HomeNodePlace {
  /// Nothing, such as in Pinned, so it starts where a project does.
  case top
  case project
  /// The row of the Bot whose work session it is.
  case underBot

  var leading: CGFloat {
    switch self {
    case .top: HomeSize.edge
    case .project: HomeSize.session
    case .underBot: HomeSize.work
    }
  }
}

/// What a session's or a task's row says.
struct HomeNodeLabel: View {
  let node: HomeNode
  let run: RunLine?
  var place = HomeNodePlace.project
  var computer: String?
  /// How many sub-agents run, which a tap lists; not where the whole row picks the session.
  var counts = true
  var childrenCount = 0
  var childrenOpen = false
  var toggleChildren: (() -> Void)? = nil
  var rolledUp = true

  private var host: HostModel { node.host }
  private var top: Bool { place == .top }

  var body: some View {
    HStack(spacing: top ? 10 : 9) {
      mark.frame(width: top ? HomeSize.mark : 18)
      HStack(spacing: 6) {
        Text(verbatim: node.title).font(Typography.scaled(16, relativeTo: .callout)).foregroundStyle(Palette.ink)
          .lineLimit(1)
        if let computer {
          Text(verbatim: computer).font(Typography.scaled(15, relativeTo: .subheadline)).foregroundStyle(Palette.faint)
            .lineLimit(1)
        }
        if muted {
          Image(icon: .bellOff).font(Typography.icon(13)).foregroundStyle(Palette.faint)
            .accessibilityLabel("Notifications muted")
        }
      }
      Spacer(minLength: 8)
      if place == .project && node.effectivePinScope == .project {
        Image(icon: .pin).font(Typography.icon(12)).foregroundStyle(Palette.faint)
          .accessibilityLabel("Pinned")
      }
      if counts, let session = node.session {
        SubagentBadge(host: host, session: session, subagents: node.allSubagents).fixedSize()
      }
      if counts, childrenCount > 0, let toggleChildren {
        SessionTreeToggle(
          count: childrenCount,
          open: childrenOpen,
          isTask: node.isTask,
          toggle: toggleChildren
        )
      }
      HomeRowEndView(HomeRowEnd.of(node, run: run, rolledUp: rolledUp))
    }
  }

  @ViewBuilder private var mark: some View {
    switch node.kind {
    case .session(let summary):
      // A Bot's work session that stands alone says whose it is; under the Bot's row, its agent.
      if summary.isBotWork, let ref = summary.bot, place != .underBot {
        BotWorkMark(ref: ref, host: host)
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(Text("From \(ref.botName ?? String(localized: "a Bot"))"))
      } else {
        AgentMark(summary.agentId, size: top ? 18 : 17)
      }
    case .task(let task): TaskRing(task: task, size: 17, line: 2.2)
    }
  }

  private var muted: Bool {
    guard let id = node.session?.id else { return false }
    return NotificationsModel.shared.states[host.id]?.choices.muted.contains(id) == true
  }
}

/// The way to the sessions a long project leaves out here.
struct HomeMoreRow: View {
  let count: Int
  let dim: Bool
  let open: () -> Void

  var body: some View {
    Button(action: open) {
      HStack(spacing: 9) {
        Image(icon: .more).font(Typography.icon(17)).foregroundStyle(Palette.ink3).frame(width: 18)
        Text("All \(count)").font(Typography.scaled(16, relativeTo: .callout)).foregroundStyle(Palette.ink3)
          .monospacedDigit()
        Spacer(minLength: 8)
        Image(icon: .chevronRight).font(Typography.icon(13)).foregroundStyle(Palette.faint).frame(width: 18)
      }
      .homeRow(leading: HomeSize.session, dim: dim)
    }
    .buttonStyle(RowPressStyle())
  }
}

// MARK: Nothing there yet

/// Where the first Bot of a computer is made.
struct HomeFirstBotRow: View {
  let host: HostModel
  @Environment(AppModel.self) private var app

  var body: some View {
    Button {
      app.open(.newBot(NewBotRoute(hostId: host.id)))
    } label: {
      HStack(spacing: 12) {
        BotAvatarView(avatar: .preset(preset: .fox, palette: .fox), size: HomeSize.face, showStatusDot: false)
        VStack(alignment: .leading, spacing: 2) {
          Text("Create your first Bot").font(Typography.scaled(17, .semibold, relativeTo: .body))
            .foregroundStyle(Palette.ink)
          Text("A role and a memory of its own").font(Typography.scaled(15, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink2)
        }
        .lineLimit(1)
        Spacer(minLength: 8)
        Image(icon: .plus).font(Typography.icon(17)).foregroundStyle(Palette.control)
      }
      .homeRow(HomeSize.bot)
    }
    .buttonStyle(RowPressStyle())
  }
}

/// The two ways the first project of a computer gets here: opening one, and bringing in what
/// already ran in its terminal.
struct HomeFirstProjectRow: View {
  let host: HostModel
  @Environment(AppModel.self) private var app

  var body: some View {
    Button {
      app.addingProject = AddProjectTarget(hostId: host.id)
    } label: {
      HStack(spacing: 10) {
        Image(icon: .folderAdd).font(Typography.icon(20)).foregroundStyle(Palette.ink2).frame(width: HomeSize.mark)
        Text("Open a project on this computer").font(Typography.scaled(17, relativeTo: .body))
          .foregroundStyle(Palette.ink).lineLimit(1)
        Spacer(minLength: 8)
        Image(icon: .plus).font(Typography.icon(17)).foregroundStyle(Palette.control)
      }
      .homeRow()
    }
    .buttonStyle(RowPressStyle())
  }
}

/// The list's shape while a computer sends it the first time.
struct HomeLoading: View {
  var body: some View {
    Group {
      ForEach(0..<2, id: \.self) { _ in
        HStack(spacing: 12) {
          RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Palette.subtle)
            .frame(width: HomeSize.face, height: HomeSize.face)
          VStack(alignment: .leading, spacing: 8) {
            bar(110)
            bar(210)
          }
        }
        .homeRow(HomeSize.bot)
      }
      ForEach(0..<5, id: \.self) { index in
        HStack(spacing: 10) {
          RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Palette.subtle).frame(width: 20, height: 20)
          bar([150, 230, 200, 120, 170][index])
        }
        .homeRow(leading: index == 1 || index == 2 ? HomeSize.session : HomeSize.edge)
      }
    }
    .plainRow()
    .accessibilityHidden(true)
  }

  private func bar(_ width: CGFloat) -> some View {
    Capsule().fill(Palette.subtle).frame(width: width, height: 11)
  }
}

/// Home before any computer is paired: the one thing to do.
struct HomeNoComputer: View {
  @Environment(AppModel.self) private var app

  var body: some View {
    // At the largest text sizes, under the notice, the page is taller than the screen.
    GeometryReader { proxy in
      ScrollView {
        page.frame(maxWidth: .infinity, minHeight: proxy.size.height)
      }
      .scrollBounceBehavior(.basedOnSize)
    }
    .background(Palette.app)
  }

  private var page: some View {
    VStack(spacing: 0) {
      if let issue = app.knownHostsIssue {
        KnownHostsNotice(issue: issue).padding(.horizontal, -28).padding(.bottom, 24)
      }
      FoxMark(size: 60, relativeTo: .largeTitle)
      Text("Connect your computer").font(Typography.scaled(20, .semibold, relativeTo: .title3))
        .foregroundStyle(Palette.ink).padding(.top, 16)
      Text("Agents run on your computer. Open Tutti there, then scan the code it shows.")
        .font(Typography.scaled(15, relativeTo: .subheadline)).foregroundStyle(Palette.ink3)
        .multilineTextAlignment(.center).padding(.top, 4)
      Button {
        app.pairing = PairingStart()
      } label: {
        Label("Scan the code", image: .scan)
      }
      .buttonStyle(.primary(.large, fill: true))
      .padding(.top, 20)
      Button("Other ways to connect") { app.open(.addComputer) }
        .font(Typography.scaled(16, relativeTo: .callout)).foregroundStyle(Palette.control)
        .buttonStyle(.plain).frame(minHeight: 44).padding(.top, 6)
    }
    .padding(.horizontal, 44)
    .frame(maxWidth: 480)
  }
}
