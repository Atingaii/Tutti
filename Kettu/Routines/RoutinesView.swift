import KettuKit
import SwiftUI

/// Where the Routines tab goes: a host's routine, or New routine, filled in from an example.
enum RoutineRoute: Hashable, Identifiable {
  case routine(hostId: String, routineId: String)
  case new(RoutineExample?)

  var id: String {
    switch self {
    case .routine(let hostId, let routineId): "\(hostId)/\(routineId)"
    case .new(let example): "new/\(example?.id ?? "")"
    }
  }
}

/// The tabs' own top bar on the tab's root, with New routine (`+`) and Search on the right; a
/// pushed page has its title and New routine in the navigation bar.
private struct RoutinesBars: ViewModifier {
  let tabRoot: Bool
  /// The tab's root on iPad, which puts the account in its bar.
  let regularRoot: Bool
  let canAdd: Bool
  let add: () -> Void
  @Environment(AppModel.self) private var app
  @Environment(\.splitSidebarDocked) private var splitSidebarDocked

  func body(content: Content) -> some View {
    if tabRoot {
      content.tabTopBar(search: .app) {
        if canAdd {
          GlassButton(.plus, label: "New routine", action: add)
        }
      }
    } else {
      content
        .navigationTitle(Text("Routines"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          if regularRoot { AccountToolbarItem() }
          ToolbarItem(placement: .topBarTrailing) {
            Button(action: add) {
              Image(icon: .plus)
            }
            .accessibilityLabel("New routine")
            .disabled(!canAdd)
          }
          if regularRoot && !splitSidebarDocked {
            ToolbarItem(placement: .topBarTrailing) {
              Button {
                app.open(.search)
              } label: {
                Image(icon: .search)
              }
              .accessibilityLabel("Search")
            }
          }
        }
    }
  }
}

/// Every computer's routines: how many are on and which runs next, Home's card for the runs that
/// wait for the user, then On and Off, each by computer; with none yet, what a routine is and
/// examples to start from. An offline computer's routines are read-only.
struct RoutinesView: View {
  /// One host's routines, from its page; nil for every host.
  var hostId: String?
  /// The Routines tab's root, which follows the tabs' computer filter.
  var root = false
  @Environment(\.inSplitLayout) private var inSplitLayout
  @Environment(\.splitSidebarDocked) private var splitSidebarDocked
  @Environment(AppModel.self) private var app
  @State private var store = RoutinesStore()
  @State private var asks = PendingAsks()
  @State private var views = TaskViews()
  /// The waiting run open on the card; the newest when nil.
  @State private var openNeed: String?
  @State private var route: RoutineRoute?
  @State private var openSession: RoutineRunRef?
  @State private var deleting: (host: HostModel, routine: Routine)?

  private var hosts: [HostModel] {
    let only = root ? app.hostFilter : hostId
    return app.hosts.filter { host in only.map { host.id == $0 } ?? true }
  }

  /// On compact screens the tab's root wears the tabs' own top bar, New routine in the search's place.
  private var tabRoot: Bool { root && !inSplitLayout }

  /// Which hosts are online, so the lists are read again as one connects.
  private var states: String { app.hosts.map { "\($0.id)=\($0.state.isConnected)" }.joined(separator: ",") }

  private var all: [(host: HostModel, routines: [Routine])] {
    hosts.compactMap { host in store.lists[host.id]?.routines.map { (host, $0) } }
  }

  /// Every connected host's list is read and holds nothing.
  private var empty: Bool {
    let connected = hosts.filter { $0.state.isConnected }
    return !connected.isEmpty && connected.allSatisfy { store.lists[$0.id]?.routines?.isEmpty == true }
      && all.allSatisfy(\.routines.isEmpty)
  }

  private var canAdd: Bool { app.hosts.contains { $0.state.isConnected } }

  private var waiting: [RoutineNeeds.Waiting] {
    RoutineNeeds.waiting(all.flatMap { host, routines in routines.map { (host, $0) } })
  }

  var body: some View {
    let waiting = waiting
    let needs = RoutineNeeds.items(waiting, asks: asks) { openSession = $0 }
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        if root && inSplitLayout && !splitSidebarDocked {
          HostFilterChips().padding(.horizontal, 20).padding(.top, 8)
        }
        if empty {
          RoutinesEmpty { route = .new($0) }
        } else {
          hello
          if !needs.isEmpty {
            NeedsYouCard(items: needs, openId: $openNeed, asks: asks, views: views)
          }
          sections
        }
      }
      .padding(.bottom, 28)
    }
    .listGround()
    .modifier(
      RoutinesBars(
        tabRoot: tabRoot, regularRoot: root && inSplitLayout, canAdd: canAdd
      ) { route = .new(nil) }
    )
    .navigationDestination(item: $route) { route in
      switch route {
      case .routine(let hostId, let routineId):
        if let host = app.host(hostId) {
          RoutinePage(store: store, host: host, routineId: routineId) { self.route = nil }
        }
      case .new(let example):
        NewRoutinePage(store: store, example: example, hostId: root ? app.hostFilter : hostId) { hostId, routineId in
          self.route = .routine(hostId: hostId, routineId: routineId)
        }
      }
    }
    .navigationDestination(item: $openSession) { ref in
      if let host = app.host(ref.hostId) { RoutineRunScreen(ref: ref, host: host) }
    }
    .task(id: states) {
      await withTaskGroup(of: Void.self) { group in
        for host in hosts where host.state.isConnected {
          group.addTask { await store.load(host) }
          group.addTask { await store.follow(host) }
        }
      }
    }
    .task(id: asks.key(RoutineNeeds.sources(waiting))) {
      await asks.refresh(RoutineNeeds.sources(waiting))
    }
    .deleteRoutineAlert($deleting, store: store)
    .alert(
      "Something went wrong",
      isPresented: Binding(get: { store.actionError != nil }, set: { _ in store.actionError = nil })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(store.actionError ?? "")
    }
  }

  // MARK: How things stand

  /// How many routines are on, and which one runs next and when.
  private var hello: some View {
    let routines = all.flatMap(\.routines)
    let on = Routine.on(routines)
    let reading = all.isEmpty && hosts.contains { $0.state.isConnected }
    return TabHello(
      title: reading ? Text("Routines") : on.isEmpty ? Text("No routines on") : Text("\(on.count) routines on")
    ) {
      if reading {
        HStack(spacing: 7) {
          ProgressView().controlSize(.small)
          Text("Reading the routines…")
        }
      } else if let next = Routine.next(on), let at = next.nextRunAt {
        TimelineView(.periodic(from: .now, by: 60)) { context in
          HStack(spacing: 5) {
            Text("Next:").layoutPriority(1)
            Text(verbatim: next.name).fontWeight(.medium).foregroundStyle(Palette.ink)
            Text(verbatim: RoutineFormat.at(at, now: context.date)).layoutPriority(1)
          }
          .accessibilityElement(children: .combine)
        }
      }
    }
    .padding(.top, 6)
  }

  // MARK: On and Off

  @ViewBuilder private var sections: some View {
    let on = all.map { ($0.host, Routine.on($0.routines)) }.filter { !$0.1.isEmpty }
    let off = all.map { ($0.host, Routine.off($0.routines)) }.filter { !$0.1.isEmpty }
    ForEach(on, id: \.0.id) { host, routines in
      SectionTitle(text: Text("On"), count: routines.count) { ComputerTitle(host: host) }
      rows(host, routines)
    }
    ForEach(off, id: \.0.id) { host, routines in
      SectionTitle(text: Text("Off"), count: routines.count) { ComputerTitle(host: host) }
      rows(host, routines)
    }
    let unread = hosts.filter { store.lists[$0.id]?.routines == nil }
    if !unread.isEmpty {
      VStack(alignment: .leading, spacing: 8) {
        ForEach(unread) { host in unreadLine(host) }
      }
      .padding(.horizontal, 20)
      .padding(.top, 18)
    }
    Text(
      "Routines run on your computers while Tutti is open there. A routine pauses when its agent is within 10% of a plan limit."
    )
    .font(Typography.scaled(13, relativeTo: .footnote))
    .foregroundStyle(Palette.ink3)
    .lineSpacing(2)
    .fixedSize(horizontal: false, vertical: true)
    .padding(.horizontal, 20)
    .padding(.top, 10)
  }

  private func rows(_ host: HostModel, _ routines: [Routine]) -> some View {
    let readOnly = !host.state.isConnected
    return ForEach(routines) { routine in
      Button {
        route = .routine(hostId: host.id, routineId: routine.id)
      } label: {
        RoutineRow(
          routine: routine, readOnly: readOnly,
          toggle: { store.update(host, routine.id, [.enabled($0)]) },
          openRun: openRun(host, routine)
        )
      }
      .buttonStyle(RowPressStyle())
      .contextMenu { menu(host, routine, readOnly: readOnly) }
      .accessibilityHint(Text("Opens the routine"))
    }
  }

  /// Opens a waiting run's session, from its row.
  private func openRun(_ host: HostModel, _ routine: Routine) -> (() -> Void)? {
    guard case .waiting = routine.rowStatus, let run = routine.activeRun, let sessionId = run.sessionId else {
      return nil
    }
    return { openSession = RoutineRunRef(host: host, routine: routine, run: run, sessionId: sessionId) }
  }

  @ViewBuilder private func menu(_ host: HostModel, _ routine: Routine, readOnly: Bool) -> some View {
    Button {
      store.runNow(host, routine)
    } label: {
      Label("Run now", image: .play)
    }
    .disabled(readOnly || routine.activeRun != nil)
    Button {
      store.update(host, routine.id, [.enabled(!routine.enabled)])
    } label: {
      Label {
        routine.enabled ? Text("Turn off") : Text("Turn on")
      } icon: {
        Image(icon: .power)
      }
    }
    .disabled(readOnly)
    Button {
      store.duplicate(host, routine)
    } label: {
      Label("Duplicate", image: .copy)
    }
    .disabled(readOnly)
    Divider()
    Button(role: .destructive) {
      deleting = (host, routine)
    } label: {
      Label("Delete…", image: .trash)
    }
    .destructiveMenuIcon()
    .disabled(readOnly)
  }

  /// A host whose routines have not been read: reading, failed, or offline with nothing kept.
  private func unreadLine(_ host: HostModel) -> some View {
    HStack(spacing: 6) {
      HostIcon(host.info, size: 13, relativeTo: .footnote).foregroundStyle(Palette.ink3)
      Group {
        if let error = store.lists[host.id]?.error {
          Text("\(host.displayName): the routines could not be read: \(error)")
        } else if host.state.isConnected {
          Text("Reading the routines on \(host.displayName)…")
        } else {
          Text("\(host.displayName) is offline; its routines show when it is back.")
        }
      }
      .fixedSize(horizontal: false, vertical: true)
      if host.state.isConnected && store.lists[host.id]?.error == nil {
        ProgressView().controlSize(.mini)
      }
    }
    .font(Typography.scaled(14, relativeTo: .subheadline))
    .foregroundStyle(Palette.ink3)
  }
}

/// A computer at the end of a section's title (`.sec .end`): its system's logo and name.
private struct ComputerTitle: View {
  let host: HostModel

  var body: some View {
    HStack(spacing: 4) {
      HostIcon(host.info, size: 12, relativeTo: .footnote)
      Text(verbatim: host.displayName).lineLimit(1)
    }
    .fontWeight(.regular)
    .opacity(host.state.isConnected ? 1 : 0.6)
    .accessibilityElement(children: .combine)
  }
}

/// A run's session to open, with what its banner says about the run.
struct RoutineRunRef: Hashable {
  var hostId: String
  var sessionId: String
  var routineName: String
  var runTime: Double?
  var level: PermissionScope.Level

  init(host: HostModel, routine: Routine, run: RoutineRun, sessionId: String) {
    hostId = host.id
    self.sessionId = sessionId
    routineName = routine.name
    runTime = run.time
    level = routine.scope.level
  }
}

/// 例行任务运行会话页：复用 SessionScreen，顶部通过原生 safeAreaBar 挂接居中紧凑的液态玻璃运行来源胶囊。
struct RoutineRunScreen: View {
  let ref: RoutineRunRef
  let host: HostModel

  var body: some View {
    SessionScreen(model: host.session(ref.sessionId))
      .kettuSafeAreaBar(edge: .top) {
        HStack(spacing: 8) {
          Image(icon: .repeat).font(.footnote.weight(.medium)).foregroundStyle(Palette.ink3)
          Group {
            if let at = ref.runTime {
              Text(
                "**\(ref.routineName)** · run of \(RoutineFormat.when(at, midSentence: true)) · \(RoutineFormat.levelName(ref.level).lowercased())"
              )
            } else {
              Text("**\(ref.routineName)** · \(RoutineFormat.levelName(ref.level).lowercased())")
            }
          }
          .lineLimit(1)
        }
        .font(.system(size: 13))
        .foregroundStyle(Palette.ink2)
        .padding(.horizontal, 12)
        .frame(height: 34)
        .kettuGlass(in: Capsule())
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
      }
  }
}

extension View {
  /// Asks before deleting a routine, naming its run sessions, which go with it.
  func deleteRoutineAlert(
    _ deleting: Binding<(host: HostModel, routine: Routine)?>, store: RoutinesStore, deleted: (() -> Void)? = nil
  ) -> some View {
    confirmationDialog(
      Text("Delete \(deleting.wrappedValue?.routine.name ?? "")?"),
      isPresented: Binding(get: { deleting.wrappedValue != nil }, set: { if !$0 { deleting.wrappedValue = nil } }),
      titleVisibility: .visible
    ) {
      Button("Delete", role: .destructive) {
        guard let target = deleting.wrappedValue else { return }
        store.delete(target.host, target.routine, then: deleted)
      }
    } message: {
      let count = deleting.wrappedValue?.routine.sessions ?? 0
      count == 0 ? Text("It has no run sessions.") : Text("Its \(count) run sessions are deleted with it.")
    }
  }
}

/// The routines of each host as last read, kept current by the host's events while the
/// Routines pages show.
@Observable
final class RoutinesStore {
  struct HostRoutines {
    var routines: [Routine]?
    var problem: RoutineList.Problem?
    var readAt: Date?
    var error: String?
  }

  var lists: [String: HostRoutines] = [:]
  var actionError: String?

  func routine(_ hostId: String, _ id: String) -> Routine? {
    lists[hostId]?.routines?.first { $0.id == id }
  }

  func load(_ host: HostModel) async {
    do {
      let list = try await host.client.routines()
      lists[host.id] = HostRoutines(routines: list.routines, problem: list.problem, readAt: .now)
    } catch {
      lists[host.id, default: HostRoutines()].error = error.localizedDescription
    }
  }

  /// Follows the host's routine events until the page goes away.
  func follow(_ host: HostModel) async {
    for await event in host.events() {
      switch event["type"]?.stringValue {
      case "routine.changed":
        if let routine = try? (event["routine"] ?? .null).decode(as: Routine.self) { put(host.id, routine) }
      case "routine.removed":
        if let id = event["routineId"]?.stringValue { lists[host.id]?.routines?.removeAll { $0.id == id } }
      case "routine.run":
        if let run = try? (event["run"] ?? .null).decode(as: RoutineRun.self) { record(host.id, run) }
      default: break
      }
    }
  }

  func put(_ hostId: String, _ routine: Routine) {
    var list = lists[hostId] ?? HostRoutines(routines: [], readAt: .now)
    var routines = list.routines ?? []
    if let index = routines.firstIndex(where: { $0.id == routine.id }) {
      routines[index] = routine
    } else {
      routines.append(routine)
    }
    list.routines = routines
    lists[hostId] = list
  }

  /// A run's change, into its routine's active and last run.
  private func record(_ hostId: String, _ run: RoutineRun) {
    guard var routine = routine(hostId, run.routineId) else { return }
    if run.status.isActive {
      routine.activeRun = run
    } else if routine.activeRun?.id == run.id || routine.activeRun == nil {
      routine.activeRun = nil
      routine.lastRun = run
    }
    put(hostId, routine)
  }

  /// Saves changes; what the host answers replaces the routine, and a failure is shown.
  func update(_ host: HostModel, _ id: String, _ changes: [RoutineChange]) {
    Task {
      do {
        put(host.id, try await host.client.updateRoutine(id, changes))
      } catch {
        actionError = host.words(for: error)
      }
    }
  }

  /// Starts a run now; it fails while one is already going.
  func runNow(_ host: HostModel, _ routine: Routine) {
    Task {
      do {
        // The row shows the run at once, before the host's event comes.
        record(host.id, try await host.client.runNow(routine.id))
        UINotificationFeedbackGenerator().notificationOccurred(.success)
      } catch {
        actionError = host.words(for: error)
      }
    }
  }

  /// Drops a queued run or stops one at work; the host's event then says how it ended.
  func stop(_ host: HostModel, _ run: RoutineRun) {
    Task {
      do {
        try await host.client.cancelRun(run.id)
      } catch let error as HostRequestError where error.code == "not_found" {
        // It ended meanwhile.
      } catch {
        actionError = host.words(for: error)
      }
    }
  }

  /// Makes a copy of a routine, off, so it runs nothing until it is turned on.
  func duplicate(_ host: HostModel, _ routine: Routine) {
    Task {
      do {
        let draft = RoutineDraft(
          name: String(localized: "\(routine.name) copy"), prompt: routine.prompt, agentId: routine.agentId,
          projectPath: routine.projectPath, options: routine.options, schedule: routine.schedule,
          scope: routine.scope, timeLimitMinutes: routine.timeLimitMinutes)
        let copy = try await host.client.createRoutine(draft)
        put(host.id, try await host.client.updateRoutine(copy.id, [.enabled(false)]))
      } catch {
        actionError = host.words(for: error)
      }
    }
  }

  func delete(_ host: HostModel, _ routine: Routine, then: (() -> Void)? = nil) {
    Task {
      do {
        try await host.client.deleteRoutine(routine.id)
        lists[host.id]?.routines?.removeAll { $0.id == routine.id }
        then?()
      } catch {
        actionError = host.words(for: error)
      }
    }
  }
}
