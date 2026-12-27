import KettuKit
import SwiftUI

/// Where a session works, in one drawer laid out like the agent's: the computers down the left, and
/// beside them the projects of the one looked at. Looking at another computer changes nothing;
/// picking one of its projects picks both, and puts the drawer away. With a single computer there
/// is no column.
struct ProjectDrawer: View {
  /// The paired computers in the user's order.
  let hosts: [HostModel]
  let selectedHost: String?
  /// The project chosen on it, nil for No project.
  let selectedPath: String?
  /// The message has pictures or files, which stay on the computer they were added on.
  var hasAttachments = false
  let pick: (HostModel, String?) -> Void
  let openFolder: (HostModel) -> Void
  /// Imports sessions other apps started in the chosen project; nil without one.
  var importSessions: (() -> Void)?

  /// The computer looked at, by id; the one in use when nil.
  @State private var place: String?
  @State private var searching = false
  @State private var query = ""
  @FocusState private var typing: Bool
  @Environment(AppModel.self) private var app
  @Environment(\.putAway) private var putAway
  /// Cuts the last row in half, which shows that a longer list goes on.
  @ScaledMetric(relativeTo: .callout) private var height: CGFloat = 516

  private var several: Bool { hosts.count > 1 }
  private var colors: [String: Color] { ComputerDots.colors(app.hosts.map(\.info)) }

  private var viewed: HostModel? {
    let id = place ?? selectedHost
    return hosts.first { $0.id == id } ?? hosts.first
  }

  /// What the rows' left edge keeps from the column, or from the screen without one.
  private var inset: CGFloat { several ? 13 : 20 }

  var body: some View {
    HStack(spacing: 0) {
      if several {
        rail
        Rectangle().fill(Palette.line).frame(width: 0.5).ignoresSafeArea(edges: .bottom)
      }
      VStack(spacing: 0) {
        if searching {
          results
        } else if let viewed {
          page(viewed)
        }
      }
      .padding(.top, 15)
      .frame(maxWidth: .infinity)
    }
    .drawerHeight(.half(height), fill: Palette.panel)
    .sensoryFeedback(.selection, trigger: place)
  }

  // MARK: The column

  private var rail: some View {
    ComputerRail(start: selectedHost) {
      ForEach(hosts) { host in
        ComputerSlot(
          info: host.info, name: host.displayName, color: colors[host.id], looked: !searching && host.id == viewed?.id,
          using: host.id == selectedHost, away: host.state.isConnected ? nil : host.pickerConnection(),
          warning: short(host)
        ) {
          withAnimation(.snappy(duration: 0.24)) {
            place = host.id
            endSearch()
          }
        }
        .followsLoad(host)
        .id(host.id)
      }
    }
  }

  /// The color of the dot on a computer that runs short of memory.
  private func short(_ host: HostModel) -> Color? {
    guard let level = host.load.shownLive?.load.memory.level, level != .ok else { return nil }
    return level.fill(.clear)
  }

  // MARK: A computer

  @ViewBuilder private func page(_ host: HostModel) -> some View {
    let online = host.state.isConnected
    let projects = recent(host)
    head(host)
    if !online {
      notice(host)
    } else if projects.isEmpty {
      VStack(spacing: 3) {
        Text("No projects yet").font(Typography.scaled(15, .semibold, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink)
        Button("Open a folder…") { open(on: host) }
          .buttonStyle(.primary(.regular, pill: true))
          .padding(.top, 13)
      }
      .padding(20)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      ScrollViewReader { reader in
        ScrollView {
          LazyVStack(spacing: 0) { rows(projects, on: host) }
            .padding(.bottom, 6)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .onAppear {
          if host.id == selectedHost, let selectedPath { reader.scrollTo(Placed.ID(host: host.id, path: selectedPath)) }
        }
      }
      // Each computer's list starts at its top.
      .id(host.id)
    }
    if online {
      row(Text("No project"), on: host.id == selectedHost && selectedPath == nil) {
        Image(icon: .dashed).font(Typography.icon(19)).foregroundStyle(Palette.ink2)
      } action: {
        pick(host, nil)
      }
      .padding(.vertical, 1.5)
      .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
      if hasAttachments, host.id != selectedHost {
        Text("Another computer drops what you attached here.")
          .font(Typography.facts)
          .foregroundStyle(Palette.warning)
          .lineLimit(2)
          .padding(.horizontal, inset)
          .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
          .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
      }
    }
  }

  private func head(_ host: HostModel) -> some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 1) {
        ComputerTitle(name: host.displayName, color: colors[host.id])
        if let live = host.load.shownLive {
          LoadWords(load: live.load)
        } else {
          TimelineView(.periodic(from: .now, by: 30)) { context in
            Text(verbatim: host.pickerConnection(at: context.date))
              .foregroundStyle(host.needsKettuUpdate ? Palette.warning : Palette.ink3)
          }
          .font(Typography.scaled(12, relativeTo: .caption))
        }
      }
      .lineLimit(1)
      .accessibilityElement(children: .combine)
      .accessibilityAddTraits(.isHeader)
      Spacer(minLength: 4)
      HStack(spacing: 0) {
        if hosts.contains(where: \.state.isConnected) {
          Button {
            withAnimation(.snappy(duration: 0.24)) { searching = true }
            typing = true
          } label: {
            DrawerHeadIcon(.search)
          }
          .accessibilityLabel("Search projects")
        }
        if host.state.isConnected { folderButton(host) }
      }
      .buttonStyle(.plain)
      .padding(.trailing, -9)
    }
    .frame(minHeight: 40)
    .padding(.horizontal, inset)
    .padding(.bottom, 4)
    .followsLoad(host)
  }

  /// Opens a folder on the computer looked at. On the one in use the chosen project can also take
  /// in sessions other apps started.
  @ViewBuilder private func folderButton(_ host: HostModel) -> some View {
    if host.id == selectedHost, let importSessions {
      PopButton {
        [
          .row(String(localized: "Open a folder…"), icon: .folderAdd) { open(on: host) },
          .row(String(localized: "Import sessions…"), icon: .download) {
            importSessions()
            putAway()
          },
        ]
      } label: {
        DrawerHeadIcon(.folderAdd)
      }
      .accessibilityLabel("Open a folder")
    } else {
      Button {
        open(on: host)
      } label: {
        DrawerHeadIcon(.folderAdd)
      }
      .accessibilityLabel("Open a folder")
    }
  }

  private func open(on host: HostModel) {
    openFolder(host)
    putAway()
  }

  /// A computer that is away: since when, or what it needs, and the way to its page.
  private func notice(_ host: HostModel) -> some View {
    VStack(spacing: 0) {
      HostIcon(host.info, size: 34, relativeTo: .title).foregroundStyle(Palette.ink3).padding(.bottom, 12)
      Text("Its projects show here once it is connected.").font(Typography.facts).foregroundStyle(Palette.ink3)
      Button("Open \(host.displayName)") {
        putAway()
        app.open(.host(host.id))
      }
      .buttonStyle(.secondary(.regular, pill: true))
      .padding(.top, 16)
    }
    .multilineTextAlignment(.center)
    .padding(.horizontal, 20)
    .padding(.bottom, 20)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  // MARK: Search

  /// Every computer's projects that match, under each computer's name.
  @ViewBuilder private var results: some View {
    let wanted = query.trimmingCharacters(in: .whitespaces)
    let groups = hosts.filter(\.state.isConnected).map { host in
      (host: host, projects: recent(host).filter { matches($0, wanted) })
    }.filter { !$0.projects.isEmpty }
    HStack(spacing: 0) {
      SearchField(prompt: Text("Search projects"), text: $query).focused($typing)
      Button {
        withAnimation(.snappy(duration: 0.24)) { endSearch() }
      } label: {
        DrawerHeadIcon(.close)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Close search")
    }
    .frame(minHeight: 40)
    .padding(.leading, inset - 1)
    .padding(.trailing, inset - 9)
    .padding(.bottom, 4)
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 0) {
        if groups.isEmpty {
          Text("No projects match").font(Typography.facts).foregroundStyle(Palette.ink3)
            .frame(maxWidth: .infinity).padding(.vertical, 24)
        }
        ForEach(groups, id: \.host.id) { group in
          if several {
            ComputerGroupHead(info: group.host.info, name: group.host.displayName, color: colors[group.host.id])
              .padding(.horizontal, inset)
          }
          rows(group.projects, on: group.host)
        }
      }
      .padding(.bottom, 6)
    }
    .scrollIndicators(.hidden)
    .scrollDismissesKeyboard(.immediately)
  }

  private func endSearch() {
    searching = false
    query = ""
    typing = false
  }

  private func matches(_ project: Project, _ wanted: String) -> Bool {
    wanted.isEmpty || project.name.localizedCaseInsensitiveContains(wanted)
      || project.path.localizedCaseInsensitiveContains(wanted)
  }

  // MARK: Projects

  /// The computer's projects, the latest opened first, without the archived ones.
  private func recent(_ host: HostModel) -> [Project] {
    guard host.state.isConnected else { return [] }
    return host.projects
      .filter { $0.archivedAt == nil || (host.id == selectedHost && $0.path == selectedPath) }
      .sorted { $0.lastOpenedAt > $1.lastOpenedAt }
  }

  private func rows(_ projects: [Project], on host: HostModel) -> some View {
    let names = Dictionary(grouping: recent(host), by: \.name)
    return ForEach(projects.map { Placed(host: host.id, project: $0) }) { placed in
      let project = placed.project
      row(
        Text(verbatim: project.name),
        note: (names[project.name]?.count ?? 0) > 1 ? NewSessionView.shortPath(project.path) : nil,
        on: host.id == selectedHost && project.path == selectedPath
      ) {
        ProjectIconMark(icon: project.icon, size: 22, fallback: .folder(repo: project.isRepository))
      } action: {
        pick(host, project.path)
      }
    }
  }

  private func row<Mark: View>(
    _ title: Text, note: String? = nil, on: Bool, @ViewBuilder mark: () -> Mark, action: @escaping () -> Void
  ) -> some View {
    Button {
      action()
      putAway()
    } label: {
      HStack(spacing: 10) {
        mark().frame(width: 22)
        title.font(Typography.scaled(16, .medium, relativeTo: .callout)).foregroundStyle(Palette.ink).lineLimit(1)
          .layoutPriority(1)
        if let note {
          Text(verbatim: note).font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
            .lineLimit(1).truncationMode(.head)
        }
        Spacer(minLength: 6)
        if on { Image(icon: .check).font(Typography.icon(16, .semibold)).foregroundStyle(Palette.control) }
      }
      .padding(.horizontal, inset)
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
    .buttonStyle(RowPressStyle())
    .accessibilityAddTraits(on ? .isSelected : [])
  }
}

/// A project on its computer. The same path can be a project on several computers, so the path alone
/// does not tell the rows of a search apart.
private struct Placed: Identifiable {
  struct ID: Hashable {
    let host: String
    let path: String
  }

  let host: String
  let project: Project
  var id: ID { ID(host: host, path: project.path) }
}

/// A computer's CPU and memory in words, in amber or red once one runs short.
private struct LoadWords: View {
  let load: HostLoad

  var body: some View {
    // One under the other at the largest text sizes.
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 12) { stats }
      VStack(alignment: .leading, spacing: 0) { stats }
    }
    .font(Typography.scaled(12, relativeTo: .caption))
    .monospacedDigit()
    .lineLimit(1)
    .accessibilityElement(children: .combine)
  }

  @ViewBuilder private var stats: some View {
    stat("CPU", LoadText.percent(load.cpu.percent), ink: nil)
    stat(
      LocalizedStringResource("Computer memory", defaultValue: "Memory"), LoadText.percent(load.memory.percent),
      ink: load.memory.level.ink)
  }

  private func stat(_ name: LocalizedStringResource, _ value: String, ink: Color?) -> some View {
    HStack(spacing: 4) {
      Text(name).foregroundStyle(Palette.ink3)
      Text(verbatim: value).fontWeight(.medium).foregroundStyle(ink ?? Palette.ink2)
    }
  }
}
