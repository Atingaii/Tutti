import KettuKit
import SwiftUI

/// The Routines tab: every routine on every computer as a card with its past runs, what waits or
/// failed first and those that are off last. Pushed from a computer's page it shows that one's.
struct RoutinesView: View {
  /// One computer's routines, from its page; nil for every computer.
  var hostId: String?
  /// The tab's root, under the tabs' own top bar.
  var root = false
  @Environment(AppModel.self) private var app
  /// The computer the chips narrow the tab to.
  @State private var only: String?
  @State private var deleting: (host: HostModel, routine: Routine)?

  private struct Entry: Identifiable {
    let host: HostModel
    let routine: Routine
    var id: String { "\(host.id)/\(routine.id)" }
  }

  private var store: RoutinesStore { app.requests.routines }

  private var hosts: [HostModel] {
    guard let id = hostId ?? only, app.host(id) != nil else { return app.hosts }
    return app.hosts.filter { $0.id == id }
  }

  private var canAdd: Bool { hosts.contains { $0.state.isConnected } }

  private func entries(on hosts: [HostModel]) -> [Entry] {
    hosts.flatMap { host in (store.lists[host.id]?.routines ?? []).map { Entry(host: host, routine: $0) } }
      .sorted { a, b in
        let (x, y) = (rank(a), rank(b))
        if x != y { return x < y }
        let (s, t) = (a.routine.nextRunAt ?? .infinity, b.routine.nextRunAt ?? .infinity)
        return s != t ? s < t : a.routine.name.localizedStandardCompare(b.routine.name) == .orderedAscending
      }
  }

  /// What waits, what failed, what is at work, the rest by their next run, then those that are off.
  private func rank(_ entry: Entry) -> Int {
    switch entry.routine.activity {
    case .waiting: return 0
    case .off, .done: return 4
    case .running, .starting, .queued: return 2
    default: return entry.routine.lastRun?.status.isFailed == true ? 1 : 3
    }
  }

  var body: some View {
    let list = entries(on: hosts)
    ScrollView {
      LazyVStack(spacing: 0) {
        if root {
          TabTitle(Text("Routines")) {
            if canAdd {
              Button(action: { add(nil) }) {
                TitlePill(Text(LocalizedStringResource("New routine button", defaultValue: "New")), icon: .plus)
              }
              .buttonStyle(.plain)
              .accessibilityLabel("New routine")
            }
          }
        }
        if hostId == nil {
          chips
        }
        if app.hosts.isEmpty {
          DeskBlank(
            icon: .routines, title: Text("Add a computer"),
            text: Text("A routine runs on a computer: a prompt sent to an agent on a schedule.")
          ) {
            Button("Add a computer") { app.open(.addComputer) }.buttonStyle(.primary)
          }
        } else if list.isEmpty, hosts.contains(where: { store.lists[$0.id]?.routines != nil }) {
          RoutinesEmpty(start: add)
        } else {
          ForEach(list) { card($0) }
        }
        notes(list)
      }
      .padding(.top, root ? 0 : 8)
      .padding(.bottom, 24)
      .frame(maxWidth: 760)
      .frame(maxWidth: .infinity)
    }
    .deskGround()
    .modifier(RoutinesBar(root: root, host: hostId.flatMap(app.host), add: canAdd ? { add(nil) } : nil))
    .refreshable {
      for host in hosts where host.state.isConnected { await store.load(host) }
    }
    .deleteRoutineAlert($deleting, store: store)
    .routineFailure(store)
  }

  private func add(_ example: RoutineExample?) {
    app.open(.newRoutine(hostId: hostId ?? only, example: example))
  }

  // MARK: The computers

  /// All, then each computer that has routines, where there is more than one.
  @ViewBuilder private var chips: some View {
    let having = app.hosts.filter { store.lists[$0.id]?.routines?.isEmpty == false }
    if having.count > 1 {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          let all = having.reduce(0) { $0 + (store.lists[$1.id]?.routines?.count ?? 0) }
          FilterChip(title: Text("All \(all)"), on: only == nil) { only = nil }
          ForEach(having) { host in
            RoutineHostChip(host: host, on: only == host.id) { only = only == host.id ? nil : host.id }
          }
        }
        .padding(.horizontal, 16)
      }
      .padding(.top, 4)
      .padding(.bottom, 12)
      .sensoryFeedback(.selection, trigger: only)
    }
  }

  // MARK: A routine

  private func card(_ entry: Entry) -> some View {
    let (host, routine) = (entry.host, entry.routine)
    let live = host.state.isConnected
    return Button {
      app.open(.routine(hostId: host.id, routineId: routine.id))
    } label: {
      RoutineCard(
        host: host, routine: routine, runs: store.history(host.id, routine),
        ask: routine.activeRun?.status == .waiting
          ? routine.activeRun?.sessionId.flatMap { app.requests.asks.ask(host, $0) } : nil)
    }
    .buttonStyle(CardPressStyle())
    .opacity(live ? 1 : 0.55)
    .padding(.horizontal, 16)
    .padding(.bottom, 12)
    .contextMenu { menu(host, routine, live: live) }
    .task(id: live) {
      if live { await store.loadRuns(host, routine.id) }
    }
  }

  @ViewBuilder private func menu(_ host: HostModel, _ routine: Routine, live: Bool) -> some View {
    Button {
      store.runNow(host, routine)
    } label: {
      Label("Run now", image: .play)
    }
    .disabled(!live || routine.activeRun != nil)
    Button {
      store.update(host, routine.id, [.enabled(!routine.enabled)])
    } label: {
      Label {
        routine.enabled ? Text("Turn off") : Text("Turn on")
      } icon: {
        Image(icon: .power)
      }
    }
    .disabled(!live)
    Button {
      store.duplicate(host, routine)
    } label: {
      Label("Duplicate", image: .copy)
    }
    .disabled(!live)
    Divider()
    Button(role: .destructive) {
      deleting = (host, routine)
    } label: {
      Label("Delete…", image: .trash)
    }
    .destructiveMenuIcon()
    .disabled(!live)
  }

  // MARK: Under the cards

  @ViewBuilder private func notes(_ list: [Entry]) -> some View {
    if !list.isEmpty {
      DeskNote(Text("Green finished, red failed, gray skipped, orange waits for you. The empty one is next."))
        .padding(.top, -6)
    }
    ForEach(hosts.filter { store.lists[$0.id]?.routines == nil }) { host in
      if !host.state.isConnected {
        DeskNote(Text("\(host.displayName) is offline. Its routines show once it is back."))
      } else if let error = store.lists[host.id]?.error {
        DeskNote(Text("Couldn’t read the routines on \(host.displayName): \(error)"))
      } else {
        DeskCard { DeskLoadingRow() }.padding(.top, 8)
      }
    }
  }
}

/// The tab's own top bar, or a pushed page's title with New routine at the right.
private struct RoutinesBar: ViewModifier {
  let root: Bool
  let host: HostModel?
  let add: (() -> Void)?

  func body(content: Content) -> some View {
    if root {
      content.tabTopBar(ground: Palette.desk)
    } else {
      content
        .kettuNavigationTitle(
          Text("Routines"), subtitle: host.map { Text(verbatim: $0.displayName) }, ground: Palette.desk
        )
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
          if let add {
            ToolbarItem(placement: .topBarTrailing) {
              Button(action: add) { Image(icon: .plus) }.accessibilityLabel("New routine")
            }
          }
        }
    }
  }
}

/// A computer's chip, with its system's mark.
private struct RoutineHostChip: View {
  let host: HostModel
  let on: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 6) {
        HostIcon(host.info, size: 14, relativeTo: .subheadline)
        Text(verbatim: host.displayName).lineLimit(1)
      }
      .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
      .foregroundStyle(on ? Palette.onFill : Palette.ink2)
      .padding(.horizontal, 12)
      .frame(minHeight: 32)
      .background(on ? Palette.inkFill : Palette.subtle, in: Capsule())
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(on ? .isSelected : [])
  }
}

extension View {
  /// Says why a change to a routine did not go through.
  func routineFailure(_ store: RoutinesStore) -> some View {
    alert(
      "Something went wrong",
      isPresented: Binding(get: { store.actionError != nil }, set: { _ in store.actionError = nil })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(store.actionError ?? "")
    }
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
  /// Each routine's latest runs as read, newest first, by host and routine.
  private(set) var runs: [String: RunPage] = [:]

  /// A routine's runs, newest first: what its list says until they are read.
  func history(_ hostId: String, _ routine: Routine) -> [RoutineRun] {
    runs["\(hostId)/\(routine.id)"]?.runs ?? [routine.activeRun, routine.lastRun].compactMap(\.self)
  }

  func older(_ hostId: String, _ routineId: String) -> Double? { runs["\(hostId)/\(routineId)"]?.older }

  /// Reads a routine's latest runs, keeping the earlier ones already read.
  func loadRuns(_ host: HostModel, _ routineId: String) async {
    guard let page = try? await host.client.runs(routineId) else { return }
    let key = "\(host.id)/\(routineId)"
    let fresh = Set(page.runs.map(\.id))
    let tail = runs[key]?.runs.filter { !fresh.contains($0.id) } ?? []
    let reaches = tail.isEmpty || page.older == nil
    runs[key] = RunPage(runs: page.runs + (reaches ? [] : tail), older: reaches ? page.older : runs[key]?.older)
  }

  func loadEarlierRuns(_ host: HostModel, _ routineId: String) async {
    let key = "\(host.id)/\(routineId)"
    guard let known = runs[key], let cursor = known.older else { return }
    do {
      let page = try await host.client.runs(routineId, before: cursor)
      let seen = Set(known.runs.map(\.id))
      let more = page.runs.filter { !seen.contains($0.id) }
      runs[key] = RunPage(runs: known.runs + more, older: more.isEmpty ? nil : page.older)
    } catch {
      actionError = host.words(for: error)
    }
  }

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
    let key = "\(hostId)/\(run.routineId)"
    if var known = runs[key] {
      if let at = known.runs.firstIndex(where: { $0.id == run.id }) {
        known.runs[at] = run
      } else {
        known.runs.insert(run, at: 0)
      }
      runs[key] = known
    }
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
