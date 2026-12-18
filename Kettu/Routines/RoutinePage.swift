import KettuKit
import SwiftUI

/// A routine's page, edited in place with no Save: Home's card for a run waiting for the user,
/// then the head with its switch, next run and Run now; its prompt, where it runs, its schedule
/// read as a sentence with the next three runs, its permissions, and its runs with the next one on
/// top. The computer is fixed, since the routine lives on it.
struct RoutinePage: View {
  let store: RoutinesStore
  let host: HostModel
  let routineId: String
  /// Goes back to the Routines list.
  let close: () -> Void
  @State private var prompt = ""
  @FocusState private var promptFocused: Bool
  @State private var runs: [RoutineRun] = []
  @State private var olderRuns: Double?
  @State private var loadingEarlierRuns = false
  @State private var asks = PendingAsks()
  @State private var views = TaskViews()
  @State private var openNeed: String?
  @State private var renaming = false
  @State private var deleting: (host: HostModel, routine: Routine)?
  @State private var openSession: RoutineRunRef?
  @State private var editingSchedule = false

  private var routine: Routine? { store.routine(host.id, routineId) }
  private var readOnly: Bool { !host.state.isConnected }

  private var waiting: [RoutineNeeds.Waiting] {
    routine.map { RoutineNeeds.waiting([(host, $0)]) } ?? []
  }

  var body: some View {
    let waiting = waiting
    Form {
      if let routine {
        Section {
          let needs = RoutineNeeds.items(waiting, asks: asks) { openSession = $0 }
          if !needs.isEmpty {
            // The card keeps Home's 8 points above it; here it sits where the head would.
            NeedsYouCard(items: needs, openId: $openNeed, asks: asks, views: views)
              .padding(.top, -8)
              .padding(.bottom, 12)
              .listRowInsets(EdgeInsets())
              .listRowBackground(Color.clear)
              .listRowSeparator(.hidden)
              .containerValue(\.formBare, true)
          }
          head(routine)
            .formRowInsets(EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14))
        }
        Section {
          TextField(
            "What should the agent do each time?", text: $prompt, axis: .vertical
          )
          .font(Typography.scaled(15.5, relativeTo: .callout))
          .lineSpacing(4)
          .lineLimit(1...14)
          .focused($promptFocused)
          .disabled(readOnly)
          .formRowInsets(EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14))
        } header: {
          Text("Prompt")
        } footer: {
          FormFootnoteMark { Text("Sent as written each time the routine runs.") }
        }
        Section {
          RoutineWhereRows(
            hosts: [host], host: host, projectPath: routine.projectPath, agentId: routine.agentId,
            options: routine.options,
            setProject: { save(.projectPath($0)) },
            setAgent: { save(.agent($0, options: RoutineDefaults.options(host, agentId: $0))) },
            setOption: { id, value in
              var next = routine.options.filter { $0.id != id }
              next.append(RoutineOption(id: id, value: .string(value)))
              save(.options(next))
            }
          )
          .disabled(readOnly)
        } header: {
          Text("Where")
        } footer: {
          FormFootnoteMark {
            Text("A routine lives on its computer, so the computer can’t be changed.")
          }
        }
        schedule(routine)
        Section {
          RoutineScopeRows(
            scope: routine.scope, projectName: routine.projectPath.map(host.projectName),
            timeLimitMinutes: routine.timeLimitMinutes,
            set: { save(.scope($0)) }, setTimeLimit: { save(.timeLimitMinutes($0)) }
          )
          .disabled(readOnly)
        } header: {
          Text("Permissions")
        } footer: {
          FormFootnoteMark {
            Text(
              "What its runs may do without asking. A run stops at the time limit, not counting the time it waits for you."
            )
          }
        }
        runsSection(routine)
      } else {
        FormLoadingRow()
      }
    }
    .scrollDismissesKeyboard(.interactively)
    .formPage(Text("Routine"))
    .toolbarVisibility(.hidden, for: .tabBar)
    .toolbar { toolbar }
    .navigationDestination(item: $openSession) { ref in
      RoutineRunScreen(ref: ref, host: host)
    }
    .navigationDestination(isPresented: $editingSchedule) {
      if let routine { SchedulePage(store: store, host: host, routine: routine) }
    }
    .task(id: routineId) { await open() }
    .task(id: asks.key(RoutineNeeds.sources(waiting))) {
      await asks.refresh(RoutineNeeds.sources(waiting))
    }
    .onChange(of: routine?.unseen) { markSeen() }
    .onChange(of: routine?.prompt) { if !promptFocused, let saved = routine?.prompt { prompt = saved } }
    .onChange(of: promptFocused) { if !promptFocused { savePrompt() } }
    .deleteRoutineAlert($deleting, store: store) { close() }
    .alert(
      "Something went wrong",
      isPresented: Binding(get: { store.actionError != nil }, set: { _ in store.actionError = nil })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(store.actionError ?? "")
    }
    .textAlert(
      "Rename the routine", isPresented: $renaming, text: routine?.name ?? "", placeholder: "Name", confirm: "Rename"
    ) {
      save(.name($0))
    }
  }

  @ToolbarContentBuilder private var toolbar: some ToolbarContent {
    if let routine {
      ToolbarItem(placement: .topBarTrailing) {
        Menu {
          Button {
            renaming = true
          } label: {
            Label("Rename…", image: .edit)
          }
          Button {
            store.duplicate(host, routine)
          } label: {
            Label("Duplicate", image: .copy)
          }
          Divider()
          Button(role: .destructive) {
            deleting = (host, routine)
          } label: {
            Label("Delete…", image: .trash)
          }
          .destructiveMenuIcon()
        } label: {
          Image(icon: .more)
        }
        .menuOrder(.fixed)
        .disabled(readOnly)
        .accessibilityLabel("More")
      }
    }
  }

  // MARK: Parts

  /// The head (`.rhead`): the agent's mark, the name with whether it is on and what comes next,
  /// the switch; then Run now, and under it why it cannot run now.
  private func head(_ routine: Routine) -> some View {
    let blocked = runNowReason(routine)
    return VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 12) {
        Bubble(size: 40) { AgentMark(routine.agentId, size: 21) }
        VStack(alignment: .leading, spacing: 1) {
          Text(verbatim: routine.name)
            .font(Typography.scaled(17, .semibold, relativeTo: .headline))
            .tracking(-0.34)
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          TimelineView(.periodic(from: .now, by: 30)) { context in
            HStack(spacing: 5) {
              stateWord(routine)
              Text(verbatim: "·")
              Text(stateLine(routine, now: context.date)).lineLimit(1)
            }
            .font(Typography.scaled(13.5, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .accessibilityElement(children: .combine)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        Toggle(isOn: Binding(get: { routine.enabled }, set: { save(.enabled($0)) })) {
          Text(routine.enabled ? "Turn off \(routine.name)" : "Turn on \(routine.name)")
        }
        .labelsHidden()
        .disabled(readOnly)
      }
      Group {
        if blocked == nil {
          Button(action: runNow) {
            Label("Run now", image: .play)
          }
          .buttonStyle(.primary(fill: true))
        } else {
          Button(action: runNow) {
            Label("Run now", image: .play)
          }
          .buttonStyle(.secondary(fill: true))
          .disabled(true)
        }
      }
      .padding(.top, 14)
      if let blocked {
        Text(blocked)
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .lineSpacing(2)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.top, 8)
      }
    }
  }

  /// On in green, or what else it is.
  private func stateWord(_ routine: Routine) -> Text {
    switch routine.state {
    case .off: Text("Off").fontWeight(.medium)
    case .done: Text("Done").fontWeight(.medium)
    case .paused: Text("Paused").fontWeight(.medium).foregroundStyle(Palette.warning)
    default: Text("On").fontWeight(.medium).foregroundStyle(Palette.success)
    }
  }

  private func stateLine(_ routine: Routine, now: Date) -> String {
    switch routine.activity {
    case .waiting: return String(localized: "A run is waiting for you")
    case .running, .starting, .queued: return String(localized: "A run is going")
    case .paused(let pause):
      return pause?.resetsAt.map { String(localized: "Near the plan limit until \(RoutineFormat.resume($0))") }
        ?? String(localized: "Near the plan limit")
    case .done: return String(localized: "It ran once and won’t run again")
    case .off: return String(localized: "Nothing runs while it is off")
    case .next(let at):
      let when: String =
        switch RoutineFormat.dayDelta(at, now: now) {
        case 0: String(localized: "today, \(RoutineFormat.clock(at))")
        case 1: String(localized: "tomorrow, \(RoutineFormat.clock(at))")
        default: RoutineFormat.rowWhen(at, now: now)
        }
      return String(localized: "Next run \(when) · \(RoutineFormat.away(at, now: now))")
    case .on: return String(localized: "No run coming")
    }
  }

  private func runNowReason(_ routine: Routine) -> String? {
    if readOnly { return String(localized: "\(host.displayName) is offline.") }
    switch routine.activeRun?.status {
    case .waiting:
      return String(
        localized:
          "A run is already going. Runs due meanwhile are skipped, and the time it waits doesn’t count toward its time limit."
      )
    case .running, .starting, .queued:
      return String(localized: "A run is already going. Runs due meanwhile are skipped.")
    default: return nil
    }
  }

  /// The schedule in words, which opens its editor, and the next three runs while it is on.
  private func schedule(_ routine: Routine) -> some View {
    Section {
      Button {
        editingSchedule = true
      } label: {
        ChevronRow {
          Label {
            Text(RoutineFormat.words(routine.schedule)).foregroundStyle(Palette.ink).lineLimit(1)
          } icon: {
            Image(icon: .calendar)
          }
        }
      }
      .disabled(readOnly)
      let next =
        routine.enabled ? routine.schedule.nextRuns(after: Date.now.timeIntervalSince1970 * 1000, count: 3) : []
      if !next.isEmpty {
        NextRunsRow(title: Text("Next three runs"), icon: .clock, runs: next.map(\.at), now: .now)
          .formRowInsets(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14))
      }
    } header: {
      Text("Schedule")
    } footer: {
      FormFootnoteMark {
        ScheduleNote(
          schedule: routine.schedule, hostName: host.displayName,
          more: String(localized: "A run missed while the computer sleeps starts when it wakes."))
      }
    }
  }

  /// The run to come, then each run with its result's first lines or why it failed; a run with a
  /// session opens it, and one queued or at work can be stopped.
  private func runsSection(_ routine: Routine) -> some View {
    Section {
      if routine.enabled, let at = routine.nextRunAt {
        Button {
          editingSchedule = true
        } label: {
          RunHistoryLine(icon: .clock, color: Palette.iconInk, title: RoutineFormat.runWhen(at), tag: nil, took: nil) {
            Text("Next · Scheduled")
          } trail: {
            RunChevron()
          }
        }
        .disabled(readOnly)
      }
      if runs.isEmpty {
        Text("No runs yet. Run now tries it.")
          .font(Typography.scaled(15, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink3)
      }
      ForEach(runs) { run in
        let row = TimelineView(.periodic(from: .now, by: 30)) { context in
          RunRow(
            run: run, routine: routine, agentName: host.harnessName(routine.agentId),
            ask: run.id == routine.activeRun?.id ? run.sessionId.flatMap { asks.ask(host, $0) } : nil,
            computer: host.displayName, now: context.date,
            stop: run.status.isActive && !readOnly ? { store.stop(host, run) } : nil,
            opens: run.sessionId != nil)
        }
        if let sessionId = run.sessionId {
          Button {
            openSession = RoutineRunRef(host: host, routine: routine, run: run, sessionId: sessionId)
          } label: {
            row
          }
          .buttonStyle(.plain)
          .accessibilityHint(Text("Opens the run’s session"))
        } else {
          row
        }
      }
      if olderRuns != nil {
        Button {
          Task { await loadEarlierRuns() }
        } label: {
          HStack(spacing: 8) {
            Spacer()
            if loadingEarlierRuns {
              ProgressView().controlSize(.small)
            }
            Text(loadingEarlierRuns ? "Loading earlier runs…" : "Load earlier runs")
              .font(Typography.scaled(14.5, .medium, relativeTo: .subheadline))
              .foregroundStyle(Palette.primaryInk)
            Spacer()
          }
          .padding(.vertical, 4)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(readOnly || loadingEarlierRuns)
      }
    } header: {
      Text("Runs")
    }
  }

  // MARK: Actions

  private func open() async {
    if routine == nil { await store.load(host) }
    prompt = routine?.prompt ?? ""
    markSeen()
    await loadRuns()
    for await event in host.events() {
      if event["type"]?.stringValue == "routine.run", event["run"]?["routineId"]?.stringValue == routineId {
        await loadRuns()
      }
    }
  }

  private func loadRuns() async {
    guard let page = try? await host.client.runs(routineId) else { return }
    if runs.isEmpty {
      runs = page.runs
      olderRuns = page.older
    } else {
      let freshIds = Set(page.runs.map(\.id))
      let tail = runs.filter { !freshIds.contains($0.id) }
      runs = page.runs + tail
      if tail.isEmpty {
        olderRuns = page.older
      }
    }
  }

  private func loadEarlierRuns() async {
    guard let cursor = olderRuns, !loadingEarlierRuns else { return }
    loadingEarlierRuns = true
    defer { loadingEarlierRuns = false }
    do {
      let page = try await host.client.runs(routineId, before: cursor)
      let seen = Set(runs.map(\.id))
      let more = page.runs.filter { !seen.contains($0.id) }
      runs.append(contentsOf: more)
      olderRuns = more.isEmpty ? nil : page.older
    } catch {
      store.actionError = host.words(for: error)
    }
  }

  /// Showing the page counts its ended runs as seen.
  private func markSeen() {
    guard let routine, routine.unseen.ended > 0 || routine.unseen.failed > 0, !readOnly else { return }
    Task { try? await host.client.markSeen(routine.id) }
  }

  private func save(_ change: RoutineChange) {
    store.update(host, routineId, [change])
  }

  private func savePrompt() {
    guard let routine, prompt != routine.prompt else { return }
    if prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      prompt = routine.prompt
    } else {
      save(.prompt(prompt))
    }
  }

  private func runNow() {
    guard let routine else { return }
    store.runNow(host, routine)
    Task {
      try? await Task.sleep(for: .milliseconds(400))
      await loadRuns()
    }
  }
}

/// A routine's schedule on a page of its own, from the routine's page: each valid change saves.
struct SchedulePage: View {
  let store: RoutinesStore
  let host: HostModel
  let routine: Routine
  @State private var schedule: Schedule

  init(store: RoutinesStore, host: HostModel, routine: Routine) {
    self.store = store
    self.host = host
    self.routine = routine
    _schedule = State(initialValue: routine.schedule)
  }

  var body: some View {
    Form {
      Section {
        ScheduleEditor(schedule: $schedule)
          .disabled(!host.state.isConnected)
          .formRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 0, trailing: 12))
      } footer: {
        FormFootnoteMark {
          ScheduleNote(
            schedule: schedule, hostName: host.displayName,
            more: routine.enabled ? nil : String(localized: "It is off, so nothing runs."))
          if let saved = store.routine(host.id, routine.id)?.schedule, saved != schedule,
            schedule.problem(now: Date.now.timeIntervalSince1970 * 1000) != nil
          {
            Text("Not saved. The routine still runs on its last valid schedule: \(RoutineFormat.words(saved))")
          }
        }
      }
    }
    .formPage(Text("Schedule"))
    .toolbarVisibility(.hidden, for: .tabBar)
    .onChange(of: schedule) {
      guard schedule != routine.schedule, schedule.problem(now: Date.now.timeIntervalSince1970 * 1000) == nil else {
        return
      }
      store.update(host, routine.id, [.schedule(schedule)])
    }
  }
}

/// A line of the runs (`.frow.top`): its icon at the top, when it was with a tag, a line or two
/// under it, how long it worked and what ends the row.
private struct RunHistoryLine<Note: View, Trail: View>: View {
  let icon: ImageResource?
  var mark: AnyView?
  let color: Color
  let title: String
  let tag: Text?
  let took: String?
  @ViewBuilder var note: Note
  @ViewBuilder var trail: Trail

  init(
    icon: ImageResource?, mark: AnyView? = nil, color: Color, title: String, tag: Text?, took: String?,
    @ViewBuilder note: () -> Note, @ViewBuilder trail: () -> Trail
  ) {
    self.icon = icon
    self.mark = mark
    self.color = color
    self.title = title
    self.tag = tag
    self.took = took
    self.note = note()
    self.trail = trail()
  }

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      Group {
        if let mark {
          mark
        } else if let icon {
          Image(icon: icon).font(Typography.icon(19)).foregroundStyle(color)
        }
      }
      .frame(width: 20, height: 20)
      .padding(.horizontal, 1)
      .padding(.top, 2)
      VStack(alignment: .leading, spacing: 1) {
        HStack(spacing: 6) {
          Text(verbatim: title).foregroundStyle(Palette.ink).lineLimit(1)
          if let tag { KindTag(tag) }
        }
        note
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .lineLimit(2)
          .lineSpacing(1)
          .fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if let took {
        Text(verbatim: took)
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .monospacedDigit()
          .padding(.top, 3)
      }
      trail
    }
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }
}

/// The chevron at a run's end (`.frow.top .chev`).
private struct RunChevron: View {
  var body: some View {
    Image(icon: .chevronRight).font(Typography.icon(16)).foregroundStyle(Palette.faint).padding(.top, 4)
      .padding(.leading, -4)
  }
}

/// A run in the history: what became of it and when, how long it worked, and its result's first
/// lines or why it failed. One queued or at work has Stop.
private struct RunRow: View {
  let run: RoutineRun
  let routine: Routine
  let agentName: String
  /// What a waiting run asks for.
  let ask: OpenRequest?
  let computer: String
  let now: Date
  let stop: (() -> Void)?
  let opens: Bool

  var body: some View {
    RunHistoryLine(
      icon: icon, mark: mark, color: color, title: title, tag: tag, took: stop == nil ? duration : nil
    ) {
      line
    } trail: {
      HStack(spacing: 8) {
        if let stop {
          Button("Stop", action: stop)
            .buttonStyle(.danger(.small))
            .accessibilityLabel(Text("Stop the run"))
        }
        if opens { RunChevron() }
      }
    }
  }

  private var active: Bool { [.queued, .starting, .running].contains(run.status) }

  /// The nine dots while it is queued or at work.
  private var mark: AnyView? {
    guard active else { return nil }
    return AnyView(DotMatrix(phase: run.status == .running ? .chase : .think, size: 16).foregroundStyle(Palette.fox))
  }

  private var icon: ImageResource {
    switch run.status {
    case .waiting: .chatQuestion
    case .failed, .timedOut: .alertCircle
    case .skipped, .cancelled, .interrupted: .minusCircle
    default: .checkCircle
    }
  }

  private var color: Color {
    switch run.status {
    case .waiting: Palette.attDot
    case .failed, .timedOut: Palette.dangerStrong
    case .succeeded: Palette.ok
    default: Palette.iconInk
    }
  }

  private var title: String {
    // A catch-up reads as when it ran; the times it stands for were missed.
    guard let at = run.trigger == .catchUp ? run.startedAt ?? run.time : run.time else { return "" }
    if run.status == .skipped, run.count > 1,
      let last = routine.schedule.nextRuns(after: at - 1, count: run.count).last?.at
    {
      return "\(RoutineFormat.day(at)) – \(RoutineFormat.day(last))"
    }
    return RoutineFormat.runWhen(at, now: now)
  }

  private var tag: Text? {
    switch run.trigger {
    case .catchUp: Text("Catch-up")
    case .manual: Text("Run now")
    default: nil
    }
  }

  private var duration: String? {
    guard let started = run.startedAt else { return nil }
    if run.endedAt != nil { return RoutineFormat.spent(run.workingMs) }
    if run.status == .waiting { return RoutineFormat.waited(started + run.workingMs, now: now) }
    return RoutineFormat.spent(now.timeIntervalSince1970 * 1000 - started)
  }

  @ViewBuilder private var line: some View {
    switch run.status {
    case .waiting:
      if let ask {
        Text("Waiting for you · \(ask.headline(computer: computer, folder: routine.projectPath, mono: 13))")
          .foregroundStyle(Palette.att)
      } else {
        Text("Waiting for you").foregroundStyle(Palette.att)
      }
    case .failed, .timedOut:
      Text(failed).foregroundStyle(Palette.danger)
    default:
      if let summary { Text(summary) }
    }
  }

  private var failed: String {
    let why = run.error?.message ?? (run.status == .timedOut ? String(localized: "it reached its time limit") : nil)
    return why.map { String(localized: "Failed · \($0)") } ?? String(localized: "Failed")
  }

  private var summary: String? {
    switch run.status {
    case .queued: return String(localized: "Queued")
    case .starting: return String(localized: "Starting")
    case .running:
      return run.startedAt.map {
        String(localized: "Running · \(RoutineFormat.spent(now.timeIntervalSince1970 * 1000 - $0))")
      } ?? String(localized: "Running")
    case .skipped:
      if run.reason == "plan_limit" {
        return run.count > 1
          ? String(localized: "Skipped \(run.count) times · Paused near plan limit")
          : String(localized: "Paused near plan limit")
      }
      return run.count > 1
        ? String(localized: "Skipped \(run.count) times · The last run was still working")
        : String(localized: "Skipped · The last run was still working")
    case .cancelled: return String(localized: "Cancelled")
    case .interrupted: return String(localized: "Interrupted")
    default:
      return run.output.flatMap { $0.split(whereSeparator: \.isNewline).first.map(String.init) }
        ?? String(localized: "Finished with no answer.")
    }
  }
}
