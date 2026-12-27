import KettuKit
import SwiftUI

/// What Library shows: everything, one computer's, or one project's on a computer.
struct LibraryScope: Hashable {
  var hostId: String?
  var project: String?
}

/// The Library tab: what the agents made, the workflow tasks under way and what the Marketplace
/// keeps, over every computer.
struct LibraryView: View {
  @Environment(AppModel.self) private var app
  @Environment(\.scenePhase) private var phase
  @State private var scope = LibraryScope()
  @State private var artifacts = ArtifactsModel()
  @State private var open: MarketOpen?

  var body: some View {
    let hosts = hosts
    let connected = hosts.filter { $0.state.isConnected }
    ScrollView {
      LazyVStack(spacing: 0) {
        TabTitle(Text("Library")) {
          if !app.hosts.isEmpty {
            PopButton {
              filterItems
            } label: {
              TitlePill(filterName, icon: filterIcon, menu: true, tint: Palette.ink2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Show")
            .accessibilityValue(filterName)
          }
        }
        if app.hosts.isEmpty {
          DeskBlank(
            icon: .library, title: Text("Add a computer"),
            text: Text("What your agents make on it, its workflow tasks and its Marketplace show here.")
          ) {
            Button("Add a computer") { app.open(.addComputer) }.buttonStyle(.primary)
          }
        } else {
          LibraryArtifacts(model: artifacts, hosts: hosts, project: scope.project)
          LibraryTasks(hosts: hosts, project: scope.project)
          LibraryRoutines(hosts: hosts, project: scope.project)
          if scope.project == nil {
            LibraryMarket(hosts: hosts, open: $open)
          }
        }
      }
      .padding(.bottom, 24)
      .frame(maxWidth: 760)
      .frame(maxWidth: .infinity)
    }
    .deskGround()
    .tabTopBar(ground: Palette.desk)
    .modifier(MarketSheets(models: connected.map(MarketplaceModel.of), open: $open))
    // Read while the tab is on screen only, so it takes nothing while a page covers it.
    .task(id: reads(connected)) {
      guard phase == .active, app.tabRootShows else { return }
      artifacts.seedFromCache(for: connected)
      await artifacts.readCopiesAsync(hosts.filter { !$0.state.isConnected })
      await withTaskGroup(of: Void.self) { group in
        group.addTask { await artifacts.follow(connected, includeDeleted: false) }
        group.addTask { await MarketFleet(connected).follow() }
      }
    }
    .sensoryFeedback(.selection, trigger: scope)
  }

  private func reads(_ connected: [HostModel]) -> String {
    "\(phase == .active && app.tabRootShows)|\(connected.map(\.id).joined(separator: ","))"
  }

  // MARK: The filter

  private var hosts: [HostModel] {
    guard let id = scope.hostId, let host = app.host(id) else { return app.hosts }
    return [host]
  }

  private var filterName: Text {
    if let project = scope.project, let host = scope.hostId.flatMap(app.host) {
      return Text(verbatim: host.projectName(project))
    }
    if let host = scope.hostId.flatMap(app.host) { return Text(verbatim: host.displayName) }
    return Text("All projects")
  }

  private var filterIcon: ImageResource? {
    scope.project != nil ? .folder : scope.hostId.flatMap(app.host) == nil ? .layers : .laptop
  }

  private var filterItems: [PopItem] {
    var items: [PopItem] = [
      .row(String(localized: "All projects"), icon: .layers, on: scope == LibraryScope()) { scope = LibraryScope() }
    ]
    let several = app.hosts.count > 1
    if several {
      items.append(.line)
      items += app.hosts.map { host in
        .row(
          host.displayName, art: HostIcon(host.info, size: 17), on: scope == LibraryScope(hostId: host.id),
          action: { scope = LibraryScope(hostId: host.id) })
      }
    }
    for host in app.hosts where !host.projects.isEmpty {
      items.append(.line)
      if several { items.append(.head(host.displayName)) }
      items += host.projects.prefix(12).map { project in
        let next = LibraryScope(hostId: host.id, project: project.path)
        return .row(
          host.projectName(project.path),
          art: ProjectIconMark(icon: host.projectIcon(project.path), size: 17), on: scope == next,
          action: { scope = next })
      }
    }
    return items
  }
}

// MARK: Artifacts

/// The newest artifacts in a row that scrolls sideways.
private struct LibraryArtifacts: View {
  let model: ArtifactsModel
  let hosts: [HostModel]
  let project: String?
  @Environment(AppModel.self) private var app

  private struct Entry: Identifiable {
    let host: HostModel
    let artifact: ArtifactSummary
    var id: String { "\(host.id)/\(artifact.id)" }
  }

  private static let few = 8

  var body: some View {
    let all = entries
    DeskHeader(Text("Artifacts"), count: all.isEmpty ? nil : all.count) {
      if !all.isEmpty { DeskLink(Text("See all")) { app.open(.artifacts) } }
    }
    .padding(.top, -8)
    if !all.isEmpty {
      ScrollView(.horizontal) {
        LazyHStack(spacing: 12) {
          ForEach(all.prefix(Self.few)) { entry in
            Button {
              app.open(.artifact(hostId: entry.host.id, id: entry.artifact.id, sheet: nil))
            } label: {
              ArtifactCard(
                host: entry.host, artifact: entry.artifact,
                access: model.access(entry.host.id, entry.artifact.id)
              )
              .frame(width: 164)
            }
            .buttonStyle(CardPressStyle())
            .opacity(entry.host.isOffline ? 0.55 : 1)
          }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 2)
      }
      .scrollIndicators(.hidden)
      .scrollClipDisabled()
    } else {
      DeskCard {
        if reading {
          DeskLoadingRow()
        } else if hosts.allSatisfy(\.isOffline) {
          DeskEmpty(text: Text("Shown once a computer is back online."))
        } else {
          DeskEmpty(
            text: Text("Pages, documents and slides your agents make for you."), action: Text("Ask for one"),
            start: { app.startNewSession() })
        }
      }
    }
  }

  private var reading: Bool {
    hosts.contains { $0.state.isConnected && !model.loaded.contains($0.id) }
      || hosts.contains { $0.state == .connecting }
  }

  private var entries: [Entry] {
    hosts.flatMap { host in
      let list = host.state.isConnected ? model.live[host.id] ?? [] : model.copies[host.id]?.artifacts ?? []
      return list.filter { project == nil || $0.project == project && !$0.scratch }.map {
        Entry(host: host, artifact: $0)
      }
    }
    .sorted { $0.artifact.updatedAt > $1.artifact.updatedAt }
  }
}

/// A card gives a little under the finger.
struct CardPressStyle: ButtonStyle {
  @Environment(\.accessibilityReduceMotion) private var still

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed && !still ? 0.975 : 1)
      .opacity(configuration.isPressed && still ? 0.8 : 1)
      .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
  }
}

// MARK: Workflow tasks

/// The tasks that go on: those that need the user first, then what runs and what stopped.
private struct LibraryTasks: View {
  let hosts: [HostModel]
  let project: String?
  @Environment(AppModel.self) private var app

  var body: some View {
    let all = TaskLine.all(app, on: hosts, project: project)
    let live = TaskStand.allCases.filter { $0 != .finished }.flatMap { stand in all.filter { $0.stand == stand } }
    // With nothing under way, the last ones that finished.
    let shown = live.isEmpty ? Array(all.prefix(2)) : Array(live.prefix(4))
    DeskHeader(Text("Workflow tasks"), count: live.isEmpty ? nil : live.count) {
      if !all.isEmpty { DeskLink(Text("See all")) { app.open(.workflowTasks) } }
    }
    DeskCard {
      if shown.isEmpty {
        DeskEmpty(
          text: Text("Work carried through steps, from a plan to a pull request."), action: Text("Start one"),
          start: { app.startNewSession() })
      } else {
        ForEach(shown) { TaskListRow(line: $0) }
      }
    }
  }
}

// MARK: Routines

/// Routines across the scoped computers: failed first, then by next run, up to three rows.
/// See all pushes the full Routines page with New at the top right.
private struct LibraryRoutines: View {
  let hosts: [HostModel]
  let project: String?
  @Environment(AppModel.self) private var app

  private struct Entry: Identifiable {
    let host: HostModel
    let routine: Routine
    var id: String { "\(host.id)/\(routine.id)" }
  }

  private var store: RoutinesStore { app.requests.routines }

  private var all: [Entry] {
    hosts.flatMap { host in
      (store.lists[host.id]?.routines ?? [])
        .filter { project == nil || $0.projectPath == project }
        .map { Entry(host: host, routine: $0) }
    }
    .sorted { a, b in
      let (x, y) = (rank(a), rank(b))
      if x != y { return x < y }
      let (s, t) = (a.routine.nextRunAt ?? .infinity, b.routine.nextRunAt ?? .infinity)
      return s != t ? s < t : a.routine.name.localizedStandardCompare(b.routine.name) == .orderedAscending
    }
  }

  /// Failed first, then enabled routines by next run, then off/done routines last.
  private func rank(_ entry: Entry) -> Int {
    let r = entry.routine
    let isOff = !r.enabled || r.state == .off || r.state == .done
    if !isOff, r.lastRun?.status.isFailed == true { return 0 }
    if isOff { return 2 }
    return 1
  }

  var body: some View {
    let list = all
    let shown = Array(list.prefix(3))
    let only = hosts.count == 1 && app.hosts.count > 1 ? hosts[0].id : nil
    DeskHeader(Text("Routines"), count: list.isEmpty ? nil : list.count) {
      if !list.isEmpty {
        DeskLink(Text("See all")) { app.open(.routines(hostId: only)) }
      }
    }
    DeskCard {
      if shown.isEmpty {
        if hosts.contains(where: { $0.state.isConnected && store.lists[$0.id]?.routines == nil }) {
          DeskLoadingRow()
        } else if hosts.allSatisfy(\.isOffline) {
          DeskEmpty(text: Text("Shown once a computer is back online."))
        } else {
          DeskEmpty(
            text: Text("Prompts sent to an agent on a schedule."),
            action: Text(LocalizedStringResource("New routine button", defaultValue: "New")),
            start: { app.open(.newRoutine(hostId: only, example: nil)) }
          )
        }
      } else {
        ForEach(shown) { entry in
          let row = subtitle(for: entry)
          Button {
            app.open(.routine(hostId: entry.host.id, routineId: entry.routine.id))
          } label: {
            DeskRow(Text(verbatim: entry.routine.name), note: row.text, noteTint: row.tint) {
              RoutineMark(host: entry.host, routine: entry.routine, size: 20)
            } trail: {
              DeskChevron(value: nextLabel(for: entry.routine))
            }
          }
          .buttonStyle(DeskPressStyle())
          .opacity(entry.host.isOffline ? 0.55 : 1)
          .task(id: "\(entry.id):\(entry.host.state.isConnected)") {
            if entry.host.state.isConnected {
              await store.loadRuns(entry.host, entry.routine.id)
            }
          }
        }
      }
    }
  }

  private func subtitle(for entry: Entry) -> (text: Text, tint: Color) {
    let routine = entry.routine
    let isOff = !routine.enabled || routine.state == .off || routine.state == .done
    if !isOff, routine.lastRun?.status.isFailed == true {
      let runs = store.history(entry.host.id, routine)
      let failures = max(1, max(routine.unseen.failed, runs.prefix { $0.status.isFailed }.count))
      if failures > 1 {
        return (Text("\(failures) failures in a row"), Palette.danger)
      }
      return (Text("Last run failed"), Palette.danger)
    }
    if case .waiting = routine.activity {
      return (Text("Waiting for you"), Palette.att)
    }
    if isOff {
      return (Text("Off"), Palette.ink3)
    }
    return (Text(verbatim: RoutineFormat.words(routine.schedule, short: true)), Palette.ink3)
  }

  private func nextLabel(for routine: Routine) -> Text? {
    let isOff = !routine.enabled || routine.state == .off || routine.state == .done
    if routine.state == .done { return Text("Done") }
    if isOff { return Text("Off") }
    guard let at = routine.nextRunAt else { return nil }
    let days = RoutineFormat.dayDelta(at)
    switch days {
    case 0:
      return Text(verbatim: RoutineFormat.clock(at))
    case 1:
      return Text("Tomorrow")
    case 2...6:
      return Text(verbatim: RoutineFormat.date(at).formatted(.dateTime.weekday(.abbreviated)))
    default:
      return Text(verbatim: RoutineFormat.date(at).formatted(.dateTime.month(.abbreviated).day()))
    }
  }
}

// MARK: Marketplace

/// What the Marketplace needs the user for, what has an update, and how much is installed.
private struct LibraryMarket: View {
  let hosts: [HostModel]
  @Binding var open: MarketOpen?
  @Environment(AppModel.self) private var app

  var body: some View {
    let fleet = MarketFleet(hosts)
    let needs = fleet.needs
    let updates = fleet.updates
    let count = fleet.count
    let only = hosts.count == 1 && app.hosts.count > 1 ? hosts[0].id : nil
    DeskHeader(Text("Marketplace"), count: count == 0 ? nil : count) {
      DeskLink(Text("Browse")) { app.open(.marketplace(hostId: only, tab: .all)) }
    }
    DeskCard {
      ForEach(needs.prefix(3)) { need in
        DeskRow(
          Text(verbatim: need.title),
          note: Text(
            verbatim: app.hosts.count > 1 && only == nil ? "\(need.line) · \(need.host.displayName)" : need.line),
          noteLines: 2
        ) {
          MarketMark(art: need.art, size: 20)
        } trail: {
          Button(need.button) {
            need.answer(app) { open = MarketOpen(model: need.model, sheet: $0) }
          }
          .buttonStyle(.primary(.small)).fixedSize()
        }
        .onTapGesture { need.open(app) }
        .accessibilityAction(named: Text("Open")) { need.open(app) }
      }
      if !updates.isEmpty {
        DeskRow(
          updates.count == 1 ? Text("1 update") : Text("\(updates.count) updates"), icon: .download,
          note: Text(verbatim: updates.formatted(.list(type: .and, width: .narrow))), noteLines: 2
        ) {
          Button(updates.count == 1 ? "Update" : "Update all") { fleet.updateAll() }
            .buttonStyle(.secondary(.small)).fixedSize()
            .disabled(fleet.updating)
        }
      }
      if count == 0 && !hosts.contains(where: { $0.state.isConnected }) {
        DeskEmpty(text: Text("Shown once a computer is back online."))
      } else if count == 0 && fleet.read {
        DeskEmpty(
          text: Text("Plugins, MCP servers and skills your agents can use."), action: Text("Browse"),
          start: { app.open(.marketplace(hostId: only, tab: .all)) })
      } else if count == 0 {
        DeskLoadingRow()
      } else {
        Button {
          app.open(.marketplace(hostId: only, tab: .installed))
        } label: {
          DeskRow(Text("Installed"), icon: .marketplace) { DeskChevron(value: Text(count, format: .number)) }
        }
        .buttonStyle(DeskPressStyle())
      }
    }
  }
}
