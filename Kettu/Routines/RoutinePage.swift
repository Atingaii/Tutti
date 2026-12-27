import KettuKit
import SwiftUI

/// A page of a routine's set-up, opened from its row.
private enum RoutineSetup: String, Identifiable {
  case when, who, may, told, runs
  var id: String { rawValue }
}

/// A routine: when it runs next and its past runs, the run picked with its result, why it failed
/// or its question, then how it is set up, each change saved as it is made.
struct RoutinePage: View {
  let host: HostModel
  let routineId: String
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  /// The run picked on the strip; the latest when nil.
  @State private var picked: String?
  @State private var setup: RoutineSetup?
  @State private var renaming = false
  @State private var deleting: (host: HostModel, routine: Routine)?
  /// What its runs made, read once.
  @State private var made: [ArtifactSummary] = []

  private var store: RoutinesStore { app.requests.routines }
  private var asks: PendingAsks { app.requests.asks }
  private var routine: Routine? { store.routine(host.id, routineId) }
  private var live: Bool { host.state.isConnected }

  var body: some View {
    let routine = routine
    let waiting = routine.map { RoutineNeeds.waiting([(host, $0)]) } ?? []
    ScrollView {
      VStack(spacing: 0) {
        if let routine {
          let runs = store.history(host.id, routine)
          let run = runs.first { $0.id == picked } ?? runs.first
          head(routine, runs: runs, run: run)
          if let run {
            result(routine, run, waiting: waiting)
            around(routine, run, runs: runs)
          } else {
            DeskNote(Text("It hasn’t run yet. Run now tries it."))
          }
          setUp(routine)
        } else if store.lists[host.id]?.routines != nil {
          DeskBlank(
            icon: .routines, title: Text("This routine isn’t here"), text: Text("It may have been deleted."))
        } else if live {
          DeskCard { DeskLoadingRow() }.padding(.top, 8)
        } else {
          DeskNote(Text("\(host.displayName) is offline. Its routines show once it is back."))
        }
      }
      .padding(.top, 8)
      .padding(.bottom, 24)
      .frame(maxWidth: 760)
      .frame(maxWidth: .infinity)
    }
    .deskGround()
    .kettuNavigationTitle(Text(verbatim: routine?.name ?? ""), ground: Palette.desk) { subtitle(routine) }
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if let routine {
        ToolbarItem(placement: .topBarTrailing) {
          PopButton(items: { menu(routine) }) { Image(icon: .more) }.accessibilityLabel("More")
        }
      }
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if let routine { bar(routine) }
    }
    .ignoresSafeArea(.keyboard, edges: .bottom)
    .navigationDestination(item: $setup) { page in
      if let routine {
        switch page {
        case .when: SchedulePage(store: store, host: host, routine: routine)
        case .who: RoutineWherePage(store: store, host: host, routineId: routineId)
        case .may: RoutineScopePage(store: store, host: host, routineId: routineId)
        case .told: RoutinePromptPage(store: store, host: host, routine: routine)
        case .runs: RoutineRunsPage(store: store, host: host, routineId: routineId)
        }
      }
    }
    .task(id: live) {
      guard live else { return }
      if store.lists[host.id]?.routines == nil { await store.load(host) }
      await store.loadRuns(host, routineId)
      markSeen()
      made = (try? await host.client.artifacts()) ?? []
    }
    .task(id: asks.key(RoutineNeeds.sources(waiting))) {
      await asks.refresh(RoutineNeeds.sources(waiting))
    }
    .onChange(of: routine?.unseen) { markSeen() }
    .onChange(of: routine?.activeRun?.id) { picked = nil }
    .deleteRoutineAlert($deleting, store: store) { dismiss() }
    .routineFailure(store)
    .textAlert(
      "Rename the routine", isPresented: $renaming, text: routine?.name ?? "", placeholder: "Name", confirm: "Rename"
    ) {
      save(.name($0))
    }
  }

  @ViewBuilder private func subtitle(_ routine: Routine?) -> some View {
    HStack(spacing: 5) {
      if let routine, let bot = routine.botId.flatMap(host.bot) {
        RoutineMark(host: host, routine: routine, size: 14)
        Text(verbatim: bot.name).lineLimit(1)
      } else {
        HostIcon(host.info, size: 12, relativeTo: .caption)
        Text(verbatim: host.displayName).lineLimit(1)
      }
    }
    .font(Typography.scaled(12.5, relativeTo: .caption))
    .foregroundStyle(Palette.ink3)
  }

  private func menu(_ routine: Routine) -> [PopItem] {
    [
      .row(String(localized: "Rename…"), icon: .edit, disabled: !live) { renaming = true },
      .row(String(localized: "Duplicate"), icon: .copy, disabled: !live) { store.duplicate(host, routine) },
      .row(String(localized: "All runs"), icon: .history) { setup = .runs },
      .line,
      .row(String(localized: "Delete…"), icon: .trash, danger: true, disabled: !live) { deleting = (host, routine) },
    ]
  }

  // MARK: When it runs, and how it went

  private func head(_ routine: Routine, runs: [RoutineRun], run: RoutineRun?) -> some View {
    TimelineView(.everyMinute) { context in
      VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .top, spacing: 12) {
          VStack(alignment: .leading, spacing: 3) {
            next(routine, now: context.date)
              .font(Typography.scaled(17, .medium, relativeTo: .headline)).foregroundStyle(Palette.ink)
              .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: often(routine, now: context.date))
              .font(Typography.scaled(14, relativeTo: .subheadline)).foregroundStyle(Palette.ink3)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          Toggle(isOn: Binding(get: { routine.enabled }, set: { save(.enabled($0)) })) {
            Text(routine.enabled ? "Turn off \(routine.name)" : "Turn on \(routine.name)")
          }
          .labelsHidden()
          .toggleStyle(.soft)
          .disabled(!live || spent(routine))
        }
        if !runs.isEmpty {
          RoutineStrip(
            runs: runs, next: routine.enabled && routine.nextRunAt != nil, big: true, picked: run?.id
          ) { picked = $0.id }
          .padding(.top, 14)
          let shown = runs.prefix(RoutineStrip.most)
          HStack(spacing: 8) {
            if let at = shown.last?.time {
              Text(RoutineFormat.date(at), format: .dateTime.month(.abbreviated).day())
            }
            Spacer(minLength: 0)
            Text(verbatim: tally(shown))
          }
          .font(Typography.scaled(12, relativeTo: .caption)).foregroundStyle(Palette.faint)
          .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
          .padding(.top, 8)
        }
      }
    }
    .padding(14)
    .hairlineCard(radius: 20)
    .padding(.horizontal, 16)
  }

  /// A one-time routine whose time has gone cannot be turned on again.
  private func spent(_ routine: Routine) -> Bool {
    routine.state == .done && routine.schedule.nextRuns(after: Date.now.timeIntervalSince1970 * 1000).isEmpty
  }

  private func next(_ routine: Routine, now: Date) -> Text {
    if case .owed(let wait, _) = routine.activity { return Text(verbatim: RoutineFormat.waitingTitle(wait)) }
    switch routine.state {
    case .off: return Text("Off")
    case .done: return Text("Done")
    case .paused: return Text("Paused near the plan limit")
    default:
      guard let at = routine.nextRunAt else { return Text("No run coming") }
      return Text("Next: \(RoutineFormat.soonLong(at, now: now))")
    }
  }

  private func often(_ routine: Routine, now: Date) -> String {
    if case .owed(let wait, let pause) = routine.activity {
      return RoutineFormat.waitingNotice(wait, pause: pause, on: host, now: now)
    }
    let cadence = RoutineFormat.cadence(routine.schedule)
    if case .paused = routine.state, let until = routine.pause?.resetsAt {
      return String(localized: "until \(RoutineFormat.resume(until, now: now)) · \(cadence)")
    }
    guard routine.enabled, let at = routine.nextRunAt else { return cadence }
    return "\(RoutineFormat.away(at, now: host.clock.hostTime(now))) · \(cadence)"
  }

  private func tally(_ runs: ArraySlice<RoutineRun>) -> String {
    let tones = runs.map(RunTone.init)
    var parts: [String] = []
    let count = { (tone: RunTone) in tones.count { $0 == tone } }
    if count(.finished) > 0 { parts.append(String(localized: "\(count(.finished)) succeeded")) }
    if count(.failed) > 0 { parts.append(String(localized: "\(count(.failed)) failed")) }
    if count(.skipped) > 0 { parts.append(String(localized: "\(count(.skipped)) skipped")) }
    if count(.waiting) > 0 { parts.append(String(localized: "\(count(.waiting)) waiting")) }
    return parts.joined(separator: " · ")
  }

  // MARK: The run picked

  @ViewBuilder private func result(_ routine: Routine, _ run: RoutineRun, waiting: [RoutineNeeds.Waiting]) -> some View
  {
    TimelineView(.everyMinute) { context in
      switch run.status {
      case .waiting:
        let since = waiting.first?.since ?? run.time
        DeskHeader(
          since.map { Text("Waiting for you since \(RoutineFormat.pastLong($0, now: context.date))") }
            ?? Text("Waiting for you"), tone: .fox)
      case .failed, .timedOut:
        DeskHeader(
          run.time.map { Text("Failed \(RoutineFormat.pastLong($0, now: context.date))") } ?? Text("Failed"), tone: .bad
        ) { took(run) }
      default:
        DeskHeader(Text(verbatim: run.time.map { RoutineFormat.rowWhen($0, now: context.date) } ?? "")) { took(run) }
      }
    }
    VStack(alignment: .leading, spacing: 0) {
      switch run.status {
      case .waiting:
        let items = RoutineNeeds.items(waiting, asks: asks) { open($0) }
        VStack(alignment: .leading, spacing: 0) {
          if items.isEmpty {
            DeskLoadingRow().padding(.horizontal, -16)
          } else {
            ForEach(items) { item in
              NeedBody(item: item, asks: asks, view: nil) { openRun(routine, run) }
                .disabled(!live)
            }
          }
        }
        .holdsAnswers(ofCards: items.map { $0.answersId(nil) }, asks: asks)
      case .failed, .timedOut: failed(routine, run)
      case .queued, .starting, .running: working(run)
      case .succeeded:
        said(run.output ?? "")
      default:
        Text(verbatim: RoutineFormat.outcome(run)).foregroundStyle(Palette.ink2)
      }
    }
    .font(Typography.scaled(15, relativeTo: .subheadline))
    .foregroundStyle(Palette.ink)
    .lineSpacing(4)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 14)
    .padding(.vertical, 13)
    .hairlineCard()
    .padding(.horizontal, 16)
  }

  @ViewBuilder private func took(_ run: RoutineRun) -> some View {
    if run.endedAt != nil, run.workingMs > 0 {
      Text(verbatim: RoutineFormat.took(run.workingMs)).fontWeight(.regular).foregroundStyle(Palette.ink3)
        .monospacedDigit()
    }
  }

  /// Its last message, the first lines of it; the rest is in the run's session.
  private func said(_ text: String) -> some View {
    let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return Group {
      if words.isEmpty {
        Text("Finished with nothing to say.").foregroundStyle(Palette.ink3)
      } else {
        Text(TaskText.inline(words)).lineLimit(10).textSelection(.enabled)
      }
    }
    .fixedSize(horizontal: false, vertical: true)
  }

  @ViewBuilder private func failed(_ routine: Routine, _ run: RoutineRun) -> some View {
    let why = RoutineFormat.outcome(run)
    let first = RoutineFormat.sentence(why)
    let rest = why.dropFirst(first.count).trimmingCharacters(in: .whitespacesAndNewlines)
    Text(verbatim: first).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
    if !rest.isEmpty { Text(verbatim: rest).fixedSize(horizontal: false, vertical: true).padding(.top, 4) }
    if let detail = run.error?.detail ?? run.output, !detail.isEmpty {
      Text(TaskText.inline(detail)).lineLimit(8).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
    }
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 8) { failedActions(routine, run) }
      VStack(spacing: 8) { failedActions(routine, run) }
    }
    .padding(.top, 13)
  }

  @ViewBuilder private func failedActions(_ routine: Routine, _ run: RoutineRun) -> some View {
    if run.sessionId != nil {
      Button("Open this run") { openRun(routine, run) }
        .buttonStyle(KettuButtonStyle(kind: .secondary, fill: true, card: true))
    }
    Button {
      app.startNewSession(
        NewSessionTarget(
          hostId: host.id, projectPath: routine.projectPath, noProject: routine.projectPath == nil,
          agentId: routine.agentId, draft: fix(routine, run)))
    } label: {
      Text("Ask \(host.agentName(routine.agentId)) to fix it")
    }
    .buttonStyle(KettuButtonStyle(kind: .primary, fill: true, card: true))
    .disabled(!live)
  }

  /// The first message of the session that looks into a failed run.
  private func fix(_ routine: Routine, _ run: RoutineRun) -> String {
    let why = [run.error?.message, run.error?.detail].compactMap(\.self).joined(separator: "\n")
    return String(
      localized:
        "The routine “\(routine.name)” failed. Find out why and fix it.\n\nWhat it was told:\n\(routine.prompt)\n\nWhy it stopped:\n\(why)"
    )
  }

  private func working(_ run: RoutineRun) -> some View {
    HStack(spacing: 10) {
      DotMatrix(phase: run.status == .running ? .chase : .think, size: 16, tint: Palette.fox)
      TimelineView(.periodic(from: .now, by: 30)) { context in
        if run.status == .running, let since = run.startedAt {
          Text("Running for \(RoutineFormat.waited(since, now: context.date))")
        } else {
          Text(verbatim: RoutineFormat.outcome(run))
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      Button("Stop") { store.stop(host, run) }
        .buttonStyle(.danger(.small))
        .disabled(!live)
        .accessibilityLabel(Text("Stop the run"))
    }
  }

  // MARK: What goes with it

  /// Its session, what it made, and the run before it.
  @ViewBuilder private func around(_ routine: Routine, _ run: RoutineRun, runs: [RoutineRun]) -> some View {
    let before = runs.firstIndex(of: run).flatMap { at in runs[(at + 1)...].first { $0.status != .skipped } }
    let artifact = artifact(run, runs: runs)
    let opens = run.sessionId != nil && !run.status.isFailed
    if opens || before != nil || artifact != nil {
      DeskCard {
        if opens {
          Button {
            openRun(routine, run)
          } label: {
            DeskRow(Text("Open this run"), icon: .inbox) { DeskChevron() }
          }
        }
        if let artifact {
          Button {
            app.open(.artifact(hostId: host.id, id: artifact.item.id, sheet: nil))
          } label: {
            DeskRow(
              Text(verbatim: artifact.item.title), icon: .artifacts,
              note: artifact.from.map { Text("From the run of \(RoutineFormat.pastLong($0))") }
            ) { DeskChevron() }
          }
        }
        if let before {
          Button {
            withAnimation(.snappy(duration: 0.2)) { picked = before.id }
          } label: {
            DeskRow(
              Text("The one before it"), icon: .clock,
              note: Text(
                verbatim: "\(before.time.map { RoutineFormat.rowWhen($0) } ?? "") · \(RoutineFormat.outcome(before))")
            ) { DeskChevron() }
          }
        }
      }
      .buttonStyle(DeskPressStyle())
      .padding(.top, 12)
    }
  }

  /// What the run made, or, while it has made nothing, what the last one before it did.
  private func artifact(_ run: RoutineRun, runs: [RoutineRun]) -> (item: ArtifactSummary, from: Double?)? {
    guard !made.isEmpty, let at = runs.firstIndex(of: run) else { return nil }
    for earlier in runs[at...] {
      guard let sessionId = earlier.sessionId, let item = made.first(where: { $0.sessionId == sessionId }) else {
        continue
      }
      return (item, earlier.id == run.id ? nil : earlier.time)
    }
    return nil
  }

  // MARK: Set up

  private func setUp(_ routine: Routine) -> some View {
    let bot = routine.botId.flatMap(host.bot)
    return VStack(spacing: 0) {
      DeskHeader(Text("Set up")).padding(.top, 6)
      DeskCard {
        Button {
          setup = .when
        } label: {
          DeskRow(Text("When"), icon: .clock) {
            DeskChevron(value: Text(verbatim: RoutineFormat.words(routine.schedule, short: true)))
          }
        }
        Button {
          if let bot { app.open(.bot(BotRef(hostId: host.id, botId: bot.id))) } else { setup = .who }
        } label: {
          DeskRow(Text("Runs as")) {
            RoutineMark(host: host, routine: routine)
          } trail: {
            DeskChevron(value: Text(verbatim: bot?.name ?? host.agentName(routine.agentId)))
          }
        }
        Button {
          if let bot { app.open(.bot(BotRef(hostId: host.id, botId: bot.id))) } else { setup = .may }
        } label: {
          DeskRow(Text("May do"), icon: .shield) {
            DeskChevron(
              value: bot.map { Text("What \($0.name) may do") }
                ?? Text(verbatim: RoutineFormat.levelName(routine.scope.level)))
          }
        }
        Button {
          setup = .told
        } label: {
          DeskRow(Text("What it is told"), icon: .edit, note: Text(verbatim: routine.prompt), noteLines: 2) {
            DeskChevron()
          }
        }
      }
      .buttonStyle(DeskPressStyle())
    }
  }

  // MARK: Run now

  /// Run now, while no run of it is going.
  @ViewBuilder private func bar(_ routine: Routine) -> some View {
    if routine.activeRun == nil {
      let failed = routine.lastRun?.status.isFailed == true
      MarketBar {
        MarketBarAction(title: Text("Run now"), icon: .play, prominent: !failed) {
          store.runNow(host, routine)
        }
        .disabled(!live)
      }
    }
  }

  // MARK: Actions

  private func openRun(_ routine: Routine, _ run: RoutineRun) {
    guard let sessionId = run.sessionId else { return }
    open(RoutineRunRef(host: host, routine: routine, run: run, sessionId: sessionId))
  }

  private func open(_ ref: RoutineRunRef) { app.open(.routineRun(ref)) }

  /// Showing the page counts its ended runs as seen.
  private func markSeen() {
    guard let routine, routine.unseen.ended > 0 || routine.unseen.failed > 0, live else { return }
    Task { try? await host.client.markSeen(routine.id) }
  }

  private func save(_ change: RoutineChange) { store.update(host, routineId, [change]) }
}

// MARK: - The set-up's pages

/// Where a routine runs and with which agent.
private struct RoutineWherePage: View {
  let store: RoutinesStore
  let host: HostModel
  let routineId: String

  var body: some View {
    Form {
      if let routine = store.routine(host.id, routineId) {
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
          .disabled(!host.state.isConnected)
        } footer: {
          FormFootnoteMark { Text("A routine lives on its computer, so the computer can’t be changed.") }
        }
      }
    }
    .formPage(Text("Runs as"))
    .routineFailure(store)
  }

  private func save(_ change: RoutineChange) { store.update(host, routineId, [change]) }
}

/// What a routine's runs may do without asking, and for how long.
private struct RoutineScopePage: View {
  let store: RoutinesStore
  let host: HostModel
  let routineId: String

  var body: some View {
    Form {
      if let routine = store.routine(host.id, routineId) {
        Section {
          RoutineScopeRows(
            scope: routine.scope, projectName: routine.projectPath.map(host.projectName),
            timeLimitMinutes: routine.timeLimitMinutes,
            set: { store.update(host, routineId, [.scope($0)]) },
            setTimeLimit: { store.update(host, routineId, [.timeLimitMinutes($0)]) }
          )
          .disabled(!host.state.isConnected)
        } footer: {
          FormFootnoteMark {
            Text(
              "A run asks you before anything else. It stops at the time limit, not counting the time it waits for you."
            )
          }
        }
      }
    }
    .formPage(Text("May do"))
    .routineFailure(store)
  }
}

/// What a routine's agent is told, saved as the page is left.
private struct RoutinePromptPage: View {
  let store: RoutinesStore
  let host: HostModel
  let routine: Routine
  @State private var edit: RoutinePromptEdit
  @State private var pendingSaves = 0
  @State private var saveTask: Task<Void, Never>?
  @FocusState private var focused: Bool

  init(store: RoutinesStore, host: HostModel, routine: Routine) {
    self.store = store
    self.host = host
    self.routine = routine
    _edit = State(initialValue: RoutinePromptEdit(prompt: store.routine(host.id, routine.id)?.prompt ?? routine.prompt))
  }

  private var current: String { store.routine(host.id, routine.id)?.prompt ?? routine.prompt }

  var body: some View {
    Form {
      Section {
        TextField("What should the agent do each time?", text: $edit.text, axis: .vertical)
          .font(Typography.scaled(16, relativeTo: .callout))
          .lineSpacing(4)
          .lineLimit(6...)
          .focused($focused)
          .disabled(!host.state.isConnected)
          .formRowInsets(EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14))
      } footer: {
        FormFootnoteMark { Text("Sent as written each time the routine runs.") }
      }
    }
    .scrollDismissesKeyboard(.interactively)
    .formPage(Text("What it is told"))
    .toolbar {
      if focused {
        ToolbarItem(placement: .topBarTrailing) { Button("Done") { focused = false }.fontWeight(.medium) }
      }
    }
    .onChange(of: current) {
      if pendingSaves == 0 { edit.sync(remote: current, focused: focused) }
    }
    .onChange(of: focused) { if !focused { save() } }
    .onDisappear(perform: save)
    .routineFailure(store)
  }

  private func save() {
    let saved = current
    guard let attempt = edit.commit(remote: saved, canSync: pendingSaves == 0) else { return }
    pendingSaves += 1
    let prior = saveTask
    let host = host
    let store = store
    let routineId = routine.id
    saveTask = Task {
      defer {
        pendingSaves -= 1
        if pendingSaves == 0 { saveTask = nil }
      }
      await prior?.value
      do {
        let updated = try await host.client.updateRoutine(routineId, [.prompt(attempt.prompt)])
        if edit.succeeded(id: attempt.id, prompt: updated.prompt) {
          store.put(host.id, updated)
        }
      } catch {
        edit.failed(id: attempt.id)
        store.actionError = host.words(for: error)
      }
    }
  }
}

/// Every run of a routine, newest first; one with a session opens it.
private struct RoutineRunsPage: View {
  let store: RoutinesStore
  let host: HostModel
  let routineId: String
  @Environment(AppModel.self) private var app
  @State private var loading = false

  var body: some View {
    ScrollView {
      LazyVStack(spacing: 0) {
        if let routine = store.routine(host.id, routineId) {
          let runs = store.history(host.id, routine)
          if runs.isEmpty {
            DeskNote(Text("It hasn’t run yet."))
          } else {
            DeskCard {
              ForEach(runs) { run in
                Button {
                  if let sessionId = run.sessionId {
                    app.open(
                      .routineRun(RoutineRunRef(host: host, routine: routine, run: run, sessionId: sessionId)))
                  }
                } label: {
                  row(run, routine: routine)
                }
                .disabled(run.sessionId == nil)
              }
            }
            .buttonStyle(DeskPressStyle())
          }
          if store.older(host.id, routineId) != nil {
            Button {
              loading = true
              Task {
                await store.loadEarlierRuns(host, routineId)
                loading = false
              }
            } label: {
              if loading { DotMatrix(phase: .chase, size: 14, tint: Palette.ink3) } else { Text("Load earlier runs") }
            }
            .buttonStyle(.secondary)
            .disabled(loading || !host.state.isConnected)
            .padding(.top, 14)
          }
        }
      }
      .padding(.top, 8)
      .padding(.bottom, 24)
      .frame(maxWidth: 760)
      .frame(maxWidth: .infinity)
    }
    .deskGround()
    .kettuNavigationTitle(Text("All runs"), ground: Palette.desk)
    .navigationBarTitleDisplayMode(.inline)
  }

  private func row(_ run: RoutineRun, routine: Routine) -> some View {
    let tone = RunTone(run)
    return DeskRow(
      Text(verbatim: when(run, routine)), note: Text(verbatim: outcome(run)),
      noteTint: tone == .failed ? Palette.danger : tone == .waiting ? Palette.att : Palette.ink3, noteLines: 2
    ) {
      RoundedRectangle(cornerRadius: 3, style: .continuous).fill(tone.fill).frame(width: 12, height: 22)
    } trail: {
      HStack(spacing: 8) {
        if run.endedAt != nil, run.workingMs > 0 {
          Text(verbatim: RoutineFormat.took(run.workingMs)).font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3).monospacedDigit().fixedSize()
        }
        if run.sessionId != nil { DeskChevron() }
      }
    }
  }

  /// When it ran; skips in a row say from when to when.
  private func when(_ run: RoutineRun, _ routine: Routine) -> String {
    // A catch-up reads as when it ran; the times it stands for were missed.
    guard let at = run.trigger == .catchUp ? run.startedAt ?? run.time : run.time else { return "" }
    if run.status == .skipped, run.count > 1,
      let last = routine.schedule.nextRuns(after: at - 1, count: run.count).last?.at
    {
      return "\(RoutineFormat.day(at)) – \(RoutineFormat.day(last))"
    }
    return RoutineFormat.runWhen(at)
  }

  private func outcome(_ run: RoutineRun) -> String {
    let words = RoutineFormat.outcome(run)
    if run.count > 1, run.status == .skipped { return String(localized: "\(run.count) times · \(words)") }
    switch run.trigger {
    case .manual: return String(localized: "Run by you · \(words)")
    case .catchUp: return String(localized: "Caught up · \(words)")
    default: return words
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
    .onChange(of: schedule) {
      guard schedule != routine.schedule, schedule.problem(now: Date.now.timeIntervalSince1970 * 1000) == nil else {
        return
      }
      store.update(host, routine.id, [.schedule(schedule)])
    }
  }
}
