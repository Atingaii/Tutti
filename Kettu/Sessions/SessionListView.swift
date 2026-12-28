import KettuKit
import SwiftUI

/// A computer's sessions by state and then by day.
struct SessionListView: View {
  let hostId: String
  var filter = HostSessionFilter.all
  @Environment(AppModel.self) private var app
  @State private var projectFilter: String?

  private struct Entry: Identifiable {
    let host: HostModel
    let summary: SessionSummary
    let node: HomeNode

    var id: String { node.id }
    var children: [HomeChild] { node.children }

    var needsYou: Bool {
      node.needsYou || summary.attention == .error
    }

    var isRunning: Bool {
      node.running
    }
  }

  private typealias Group = (id: String, title: LocalizedStringResource, rows: [Entry])

  private var hosts: [HostModel] { app.host(hostId).map { [$0] } ?? [] }

  private var rows: [Entry] {
    hosts.flatMap { host in
      let byId = Dictionary(
        host.homeTree.compactMap { node in node.session.map { ($0.id, node) } },
        uniquingKeysWith: { first, _ in first }
      )
      return host.visibleSessions.map { summary in
        let node =
          byId[summary.id]
          ?? HomeNode(
            host: host,
            core: HomeTreeBuilder.sessionNode(summary, summaries: host.summaries, index: host.homeIndex)
          )
        return Entry(host: host, summary: summary, node: node)
      }
    }
    .filter { projectFilter == nil || $0.summary.projectPath == projectFilter }
    .filter { entry in
      switch filter {
      case .all: true
      case .running: entry.isRunning
      case .waiting: entry.node.needsYou
      }
    }
    .sorted { $0.summary.updatedAt > $1.summary.updatedAt }
  }

  var body: some View {
    List {
      SwiftUI.Group {
        if projects.count > 1 {
          projectMenu.padding(.horizontal, 24).padding(.top, 14)
        }
        let groups = groups
        if let notice = app.host(hostId).flatMap({ ListGapNotice($0, of: [.sessions]) }) {
          notice
        } else if groups.isEmpty {
          empty.font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 24).padding(.top, 22)
        }
        ForEach(groups, id: \.id) { group in
          SectionTitle(text: Text(group.title.shown), count: group.rows.count) { EmptyView() }
          ForEach(group.rows) { row in
            let children = row.children
            let hasChildren = !children.isEmpty
            let expanded = hasChildren && app.folds.isOpen(row.node)
            let swarmMembers = row.host.swarmSidebarMembers(for: row.summary)
            SessionLinkRow(
              host: row.host,
              summary: row.summary,
              subagents: row.node.allSubagents,
              childrenCount: children.count,
              childrenOpen: expanded,
              rolledUpWaits: hasChildren && !expanded && children.contains(where: \.waits),
              rolledUpRuns: hasChildren && !expanded && children.contains(where: \.running),
              rolledUpUnread: hasChildren && !expanded && row.node.core.hasUnread,
              showTreeStub: expanded && swarmMembers.isEmpty,
              toggleChildren: hasChildren
                ? {
                  withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .snappy(duration: 0.22)) {
                    app.folds.set(row.node, open: !expanded)
                  }
                }
                : nil
            )
            if !swarmMembers.isEmpty {
              ForEach(swarmMembers) { member in
                SwarmSessionMemberRow(
                  member: member,
                  leadingIndent: 52,
                  trailingPadding: 20,
                  offline: row.host.isOffline
                ) {
                  app.openSwarmSidebarMember(host: row.host, coordinator: row.summary, member: member)
                }
              }
            }
            if expanded {
              ForEach(Array(children.enumerated()), id: \.element.id) { index, child in
                HomeChildRow(
                  node: row.node,
                  child: child,
                  place: SessionTreePlace(children, index),
                  metrics: .sessionList,
                  run: nil
                )
              }
            }
          }
        }
      }
      .plainRow()
    }
    .plainList()
    .contentMargins(.bottom, 24, for: .scrollContent)
    .kettuNavigationTitle(Text(verbatim: title))
    .navigationBarTitleDisplayMode(.inline)
  }

  private var title: String {
    let name = app.host(hostId)?.displayName ?? ""
    switch filter {
    case .all: return name
    case .running: return String(localized: "Running on \(name)")
    case .waiting: return String(localized: "Waiting on \(name)")
    }
  }

  private var empty: Text {
    if filter == .all, let host = app.host(hostId) { return Text("No sessions on \(host.displayName) yet.") }
    return Text("No sessions yet")
  }

  // MARK: Project filter

  private var projectMenu: some View {
    let selected = projects.first { $0.path == projectFilter }
    return Menu {
      Picker("Project", selection: $projectFilter) {
        Text("All projects").tag(String?.none)
        ForEach(projects, id: \.path) { project in
          switch project.icon {
          case nil:
            Text(verbatim: project.name).tag(Optional(project.path))
          case .icon(let builtIn, _):
            Label {
              Text(verbatim: project.name)
            } icon: {
              Image(icon: builtIn.imageResource)
            }
            .tag(Optional(project.path))
          case .emoji(let emoji):
            Text(verbatim: "\(emoji) \(project.name)").tag(Optional(project.path))
          case .image(let value, let dataUrl):
            if let dataUrl,
              let rendered = ProjectIconImageCache.menuImage(value: value, dataUrl: dataUrl, size: 18)
            {
              Label {
                Text(verbatim: project.name)
              } icon: {
                Image(uiImage: rendered)
              }
              .tag(Optional(project.path))
            } else {
              Text(verbatim: project.name).tag(Optional(project.path))
            }
          }
        }
      }
    } label: {
      HStack(spacing: 4) {
        if let icon = selected?.icon {
          ProjectIconMark(
            icon: icon,
            size: 13.5,
            fallback: .line(Palette.ink3),
            defaultIconTint: Palette.ink3,
            relativeTo: .subheadline
          )
          .fixedSize()
        }
        Text(selected?.name ?? String(localized: "All projects")).lineLimit(1)
        Image(icon: .chevronDown).font(.caption2.weight(.semibold))
      }
      .font(.subheadline)
      .foregroundStyle(.secondary)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  /// The projects that have sessions on the computers shown.
  private var projects: [(path: String, name: String, icon: ProjectIcon?)] {
    var seen: Set<String> = []
    var list: [(path: String, name: String, icon: ProjectIcon?)] = []
    for host in hosts {
      for summary in host.visibleSessions where seen.insert(summary.projectPath).inserted {
        let icon = summary.scratch ? nil : host.projectIcon(summary.projectPath)
        list.append((summary.projectPath, host.projectName(summary.projectPath), icon))
      }
    }
    return list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }

  // MARK: Groups

  private var groups: [Group] {
    let rows = rows
    let needsYou = rows.filter(\.needsYou)
    let rest1 = rows.filter { !$0.needsYou }
    let pinned = rest1.filter { $0.summary.pinnedAt != nil }
      .sorted { ($0.summary.pinnedAt ?? 0) < ($1.summary.pinnedAt ?? 0) }
    let rest2 = rest1.filter { $0.summary.pinnedAt == nil }
    let running = rest2.filter(\.isRunning)
    let rest3 = rest2.filter { !$0.isRunning }
    let unread = rest3.filter { $0.node.core.hasUnread }
    let rest4 = rest3.filter { !$0.node.core.hasUnread }
    let calendar = Calendar.current
    let today = rest4.filter { calendar.isDateInToday(Self.date($0.summary)) }
    let yesterday = rest4.filter { calendar.isDateInYesterday(Self.date($0.summary)) }
    let earlier = rest4.filter {
      !calendar.isDateInToday(Self.date($0.summary)) && !calendar.isDateInYesterday(Self.date($0.summary))
    }
    let all: [Group] = [
      ("needsYou", "Needs you", needsYou), ("pinned", "Pinned", pinned), ("running", "Running", running),
      ("unread", "Unread", unread), ("today", "Today", today), ("yesterday", "Yesterday", yesterday),
      ("earlier", "Earlier", earlier),
    ]
    return all.filter { !$0.rows.isEmpty }
  }

  private static func date(_ summary: SessionSummary) -> Date { Date(timeIntervalSince1970: summary.updatedAt / 1000) }
}
