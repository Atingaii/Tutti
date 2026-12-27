import KettuKit
import SwiftUI

/// What a task's page can open: a step's session, a handed-in document, the review of a round that
/// handed in no document, the picker for a step.
struct TaskActions {
  let openSession: (String) -> Void
  let openDocument: (String) -> Void
  let openReview: (String) -> Void
  let pick: (String) -> Void
  /// Asks about removing a worktree the ended task left on disk.
  let removeWorktree: (TaskKeptWorktree) -> Void
}

/// A workflow task's page: its ring and name over its workflow and step in the bar, which opens its
/// menu, and its panel at the right; Timeline and Flowchart on a glass switch under the bar,
/// opening on the Flowchart. What waits for the person is answered in the dock at the bottom: on
/// the Flowchart it folds into a pill until opened. On the Timeline the composer adds a note to
/// the task, which moves nothing; an ended task says how it ended there instead.
struct TaskScreen: View {
  @State private var model: TaskPageModel
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var chart = true
  /// The dock is open over the Flowchart, rather than folded into its pill.
  @State private var docked = false
  @State private var met = false
  @State private var onScreen = false
  /// What the dock shows when several wait, by its key; nil for the first.
  @State private var dockNeed: String?
  @State private var menu: TaskBarMenu?
  @State private var renaming = false
  @State private var cancelling = false
  @State private var deleting = false
  @State private var panel: TaskPanel?
  @State private var picking: PickTarget?
  @State private var removal: WorktreeQuestion?
  /// A step's session opened from the page, which goes back to it rather than pushing it again.
  @State private var stepOpened: StepOpened?
  @State private var panelSummary = PanelSummary()
  @State private var markedRead = false
  @State private var keyboard = KeyboardInsetObserver()

  init(host: HostModel, taskId: String) {
    _model = State(initialValue: TaskPageModel(host: host, taskId: taskId))
  }

  private var host: HostModel { model.host }

  var body: some View {
    Group {
      if let view = model.view {
        page(view)
      } else if model.removed {
        ContentUnavailableView {
          Label("This task is gone", image: .flowchart)
        } description: {
          Text("It was deleted, or its computer no longer lists it.")
        }
      } else if let failure = model.failure {
        ContentUnavailableView {
          Label("Couldn't open this task", image: .alert)
        } description: {
          Text(failure)
        } actions: {
          Button("Try again") { Task { await model.read() } }.buttonStyle(.primary)
        }
      } else if !host.state.isConnected && host.loaded {
        ContentUnavailableView {
          Label("Couldn't open this task", image: .wifiOff)
        } description: {
          Text("Its computer isn't connected. It shows again once it is.")
        }
      } else {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .background(Palette.app)
    .toolbarVisibility(.hidden, for: .tabBar)
    .toolbarVisibility(.visible, for: .navigationBar)
    .toolbar {
      if let summary = model.summary {
        ToolbarItem(placement: .principal) { titleButton(summary) }
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            toggle(.panel)
          } label: {
            PanelButtonLabel(dot: panelSummary.hasNew)
          }
          .accessibilityLabel("Task panel")
        }
      }
    }
    .navigationBarTitleDisplayMode(.inline)
    .allowsHitTesting(menu == nil)
    .overlay {
      if menu != nil {
        Color.black.opacity(0.001).ignoresSafeArea()
          .onTapGesture(perform: closeMenu)
          .simultaneousGesture(DragGesture(minimumDistance: 6).onChanged { _ in closeMenu() })
          .accessibilityHidden(true)
      }
    }
    .overlay(alignment: .topTrailing) {
      if menu == .panel {
        GeometryReader { geometry in
          let maxHeight = FloatingMenuLayout.maxHeightBelow(
            containerHeight: geometry.size.height,
            topOffset: 2
          )
          panelMenu(maxHeight: maxHeight)
            .padding(.trailing, 14)
            .padding(.top, 2)
            .frame(maxWidth: .infinity, alignment: .topTrailing)
        }
        .transition(reduceMotion ? .opacity : .scale(scale: 0.9, anchor: .topTrailing).combined(with: .opacity))
      }
    }
    .navigationDestination(item: $panel) { item in
      TaskPanelPage(panel: item, model: model, session: stepSession)
    }
    .navigationDestination(item: $stepOpened) { opened in
      SessionScreen(model: host.session(opened.id)).environment(\.taskBelow, model.taskId)
    }
    .onChange(of: panel) { _, next in if next != nil { menu = nil } }
    .onChange(of: stepOpened) { _, next in if next != nil { menu = nil } }
    .onAppear { onScreen = true }
    .onDisappear { (menu, onScreen) = (nil, false) }
    .drawer(item: $picking) { target in pickSheet(target) }
    .drawer(item: $removal) { WorktreeRemovalSheet(question: $0) }
    .task { await model.start() }
    .task(id: worktree) {
      guard let worktree, let sessionId = stepSession?.id else { return }
      await panelSummary.follow(host, projectPath: worktree, sessionId: sessionId)
    }
    .onChange(of: model.summary?.unread, initial: true) { _, unread in
      // Shown, it counts as read; marked unread here, it stays so.
      guard unread == true, !markedRead else { return }
      markedRead = true
      Task { await model.update(unread: false) }
    }
    .onChange(of: model.removed) { _, removed in
      if removed && model.view != nil { dismiss() }
    }
    .textAlert(
      "Rename task", isPresented: $renaming, text: model.summary?.title ?? "", placeholder: "Title", confirm: "Rename"
    ) { title in
      let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty, trimmed != model.summary?.title else { return }
      Task { await model.update(title: String(trimmed.prefix(120))) }
    }
    .alert(Text("Cancel \u{201C}\(model.summary?.title ?? "")\u{201D}?"), isPresented: $cancelling) {
      Button("Cancel task", role: .destructive) { Task { await model.cancel() } }
      Button("Keep running", role: .cancel) {}
    } message: {
      Text(
        model.summary?.branch == nil
          ? "The steps at work stop. Their sessions stay, so you can read what was done."
          : "The steps at work stop. Their sessions, the task's worktree and its branch stay.")
    }
    .alert(Text("Delete \u{201C}\(model.summary?.title ?? "")\u{201D}?"), isPresented: $deleting) {
      Button("Delete", role: .destructive) {
        Task { if await model.delete() { dismiss() } }
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      if let branch = model.summary?.branch {
        Text("The task and its steps' sessions can't be restored. The branch \(branch) and its worktree stay.")
      } else {
        Text("The task and its steps' sessions can't be restored. Archive keeps them.")
      }
    }
    .alert(
      "Something went wrong",
      isPresented: Binding(get: { model.actionError != nil }, set: { _ in model.actionError = nil })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(model.actionError ?? "")
    }
  }

  private var actions: TaskActions {
    let hostId = host.id
    let taskRef = TaskRef(hostId: hostId, taskId: model.taskId)
    return TaskActions(
      openSession: { stepOpened = StepOpened(id: $0) },
      openDocument: { app.openDocument(of: taskRef, roundId: $0, toReview: model.view?.waitsForReview($0) == true) },
      openReview: { openReview($0) },
      pick: { picking = PickTarget(stepId: $0) },
      removeWorktree: { kept in
        removal = model.removal(of: kept) { app.toast = Toast(message: $0, action: String(localized: "OK")) {} }
      })
  }

  /// Opens the dock on this round's review, not on whatever else waits first.
  private func openReview(_ roundId: String) {
    let need = model.view.map(TaskDock.needs)?.first {
      if case .review(_, let id) = $0 { id == roundId } else { false }
    }
    guard let need else { return }
    withAnimation(.snappy(duration: 0.3)) {
      dockNeed = TaskDockWords.key(need)
      docked = true
    }
  }

  @ViewBuilder private func page(_ view: TaskView) -> some View {
    let needs = TaskDock.needs(view)
    let open = docked && !needs.isEmpty
    let focus = open ? needs[TaskDock.index(of: dockNeed, in: needs)].stepId : nil
    Group {
      if chart {
        TaskFlowchart(
          view: view, host: host, actions: actions, focus: focus, controls: !open
        ) {
          if let need = needs.first {
            TaskWaitPill(title: TaskDockWords.title(need, view: view, host: host)) {
              withAnimation(.snappy(duration: 0.3)) {
                dockNeed = nil
                docked = true
              }
            }
          } else if let kept = view.keptWorktrees, !kept.isEmpty {
            TaskKeptPill(count: kept.count) { chart = false }
          }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
          VStack(spacing: 0) {
            TaskLeftNotes(view: view, host: host)
            VStack(spacing: 0) {
              if open {
                TaskDock(view: view, model: model, actions: actions, shown: $dockNeed) {
                  withAnimation(.snappy(duration: 0.3)) { docked = false }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
              }
            }
            .modifier(holdsAnswers(view, open ? needs : []))
            KeyboardInsetSpacer(observer: keyboard, fill: .clear)
          }
        }
      } else {
        TaskTimeline(view: view, model: model, actions: actions, keyboard: keyboard)
          .safeAreaInset(edge: .bottom, spacing: 0) {
            KeyboardSafeBottomBar(observer: keyboard) {
              VStack(spacing: 0) {
                TaskLeftNotes(view: view, host: host)
                VStack(spacing: 0) {
                  if !needs.isEmpty {
                    TaskDock(view: view, model: model, actions: actions, shown: $dockNeed)
                  } else if view.status == .running {
                    TaskComposer(model: model, view: view)
                  } else {
                    TaskEndedBar(view: view, host: host)
                  }
                }
                .modifier(holdsAnswers(view, needs))
              }
            }
          }
      }
    }
    .ignoresSafeArea(.keyboard, edges: .bottom)
    .background { KeyboardInsetAnchor(observer: keyboard).ignoresSafeArea() }
    .kettuScrollEdgeSoftTop()
    .kettuSafeAreaBar(edge: .top) {
      TaskViewSwitch(chart: $chart)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }
    // What waits is in front from the start; once put away it stays a pill until tapped.
    .onAppear {
      if !met { (met, docked) = (true, !needs.isEmpty) }
    }
    .onChange(of: needs.isEmpty) { _, empty in
      if empty { docked = false }
    }
  }

  /// The dock comes up where the pill or the composer was, and turns to the next need by itself.
  private func holdsAnswers(_ view: TaskView, _ needs: [TaskNeed]) -> HoldsAnswers {
    let need = needs.isEmpty ? nil : needs[TaskDock.index(of: dockNeed, in: needs)]
    return HoldsAnswers(
      id: need.map(TaskDockWords.key), chosen: dockNeed,
      place: AnswersPlace(
        page: "\(host.id)/\(model.taskId)", onScreen: onScreen, live: host.state.isConnected,
        writing: keyboard.isVisible, keyboard: keyboard),
      answeredHere: { _ in false }, says: { need.map { TaskDockWords.title($0, view: view, host: host) } })
  }

  // MARK: The picker

  private struct StepOpened: Identifiable, Hashable {
    let id: String
  }

  private struct PickTarget: Identifiable {
    let stepId: String
    var id: String { stepId }
  }

  @ViewBuilder private func pickSheet(_ target: PickTarget) -> some View {
    if let view = model.view, let step = view.workflow.steps.first(where: { $0.id == target.stepId }) {
      StepPickSheet(
        host: host, step: TaskWords.step(view, step.id), current: view.pins[step.id],
        autoNote: TaskWords.autoNote(view, step.id), reviews: [], taken: taken(view, step),
        title: Text("Pin for this task")
      ) { pick in
        Task { await model.pin(step.id, pick) }
      } footer: {
        PinEveryTaskRow(host: host, workflowId: view.summary.workflowId) {
          picking = nil
          app.open(.workflow(hostId: host.id, workflowId: view.summary.workflowId))
        }
      }
    }
  }

  /// The agents and models that did the steps `step` reviews, which it may not be.
  private func taken(_ view: TaskView, _ step: WorkflowStep) -> [StepPickSheet<PinEveryTaskRow>.Taken] {
    step.reviewOf.compactMap { id in
      guard let by = view.rounds.last(where: { $0.stepId == id && $0.by != nil })?.by else { return nil }
      return StepPickSheet<PinEveryTaskRow>.Taken(agentId: by.agentId, model: by.model, step: TaskWords.step(view, id))
    }
  }

  // MARK: The bar

  /// The task's menu under its title: pin, mark unread and rename, then archive, Cancel task while
  /// it runs and Delete once it ended.
  private func titleButton(_ summary: TaskSummary) -> some View {
    PopButton {
      let node = host.homeTree.first(where: { $0.task?.id == summary.id })
      let currentPin = TaskPinTransition.effectiveScope(
        taskScope: summary.effectivePinScope,
        originSessionScope: node?.startedHereSession?.effectivePinScope
      )
      let pinModel = PinMenuModel.build(
        PinMenuInput(
          kind: .task(scratch: node?.scratch ?? false),
          current: currentPin,
          showsComputerLevel: app.showsComputerLevel,
          supportsSidebarPins: host.supportsSidebarPins,
          computerName: host.displayName
        )
      )
      return [
        PinPopMenuItems.item(
          model: pinModel,
          disabled: !host.state.isConnected,
          onPick: { app.pinTask(host, summary, to: $0) },
          onUnpin: { app.pinTask(host, summary, to: nil) }
        ),
        .row(
          summary.unread ? String(localized: "Mark as read") : String(localized: "Mark as unread"),
          icon: summary.unread ? .circle : .mailOpen
        ) { Task { await model.update(unread: !summary.unread) } },
        .row(String(localized: "Rename…"), icon: .edit) { renaming = true },
        .line,
        .row(String(localized: "Archive"), icon: .archive) { archive(summary) },
        summary.status == .running
          ? .row(String(localized: "Cancel task…"), icon: .stopCircle, danger: true) { cancelling = true }
          : .row(String(localized: "Delete…"), icon: .trash, danger: true) { deleting = true },
      ]
    } label: {
      VStack(spacing: 1) {
        HStack(spacing: 7) {
          TaskRing(task: summary, size: 16, line: 2.4)
          Text(summary.title).font(.headline).foregroundStyle(Palette.ink).lineLimit(1)
          Image(icon: .chevronDown)
            .font(Typography.icon(11))
            .foregroundStyle(.secondary)
            .frame(width: Typography.iconSpace(17), height: Typography.iconSpace(17))
            .background(Palette.selected, in: Circle())
        }
        Text(subtitle(summary)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
      }
      .modifier(TitleGround())
      .frame(maxWidth: 270)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text(summary.title))
    .accessibilityValue(Text(subtitle(summary)))
    .accessibilityHint("Opens the task menu")
  }

  /// "Feature development · 2 of 6", or how it ended.
  private func subtitle(_ summary: TaskSummary) -> String {
    let progress: String? =
      summary.status == .running
      ? summary.at.map { String(localized: "\($0) of \(summary.steps.count)") } : TaskWords.ended(summary.status)
    return [TaskWords.workflow(model.view, summary), progress].compactMap(\.self).joined(separator: " · ")
  }

  private func toggle(_ next: TaskBarMenu) {
    withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.3, dampingFraction: 0.82)) {
      menu = menu == next ? nil : next
    }
  }

  private func closeMenu() {
    withAnimation(.easeOut(duration: 0.15)) { menu = nil }
  }

  private func archive(_ summary: TaskSummary) {
    let model = model
    let host = host
    let previousPin = summary.effectivePinScope
    Task {
      await model.update(archived: true)
      guard model.actionError == nil else { return }
      app.toast = Toast(message: String(localized: "Archived \u{201C}\(summary.title)\u{201D}")) {
        host.unarchiveTask(summary.id, restorePin: previousPin)
      }
      dismiss()
    }
  }

  // MARK: The panel

  /// The steps' session that works now, else the latest one: the panel's pages read the task's
  /// worktree through it.
  private var stepSession: SessionModel? {
    guard let view = model.view else { return nil }
    let live = view.rounds.last { $0.sessionId != nil && $0.state != .done && $0.state != .stopped }
    let id = (live ?? view.rounds.last { $0.sessionId != nil })?.sessionId
    return id.map(host.session)
  }

  /// Where the task's steps work: its worktree, else its project.
  private var worktree: String? { model.summary.map { $0.worktreePath ?? $0.projectPath } }

  private var documents: [RoundView] { TaskPanelPage.documents(model.view) }

  private func panelMenu(maxHeight: CGFloat?) -> some View {
    MenuCard(maxHeight: maxHeight) {
      ForEach(TaskPanel.allCases) { item in
        MenuButton(title: Text(item.title)) {
          menu = nil
          panel = item
          panelSummary.opened(item.sessionPanel)
        } lead: {
          MenuIcon(item.icon)
        } trail: {
          panelValue(item)
        }
        .disabled(item != .documents && stepSession == nil)
      }
    }
    .frame(width: 252)
  }

  @ViewBuilder private func panelValue(_ item: TaskPanel) -> some View {
    switch item {
    case .files:
      if let worktree {
        Text(verbatim: SessionLocationInfo.lastPathComponent(worktree)).font(.system(size: 13)).foregroundStyle(
          .secondary
        )
        .lineLimit(1)
      }
    case .changes:
      if panelSummary.insertions + panelSummary.deletions > 0 {
        HStack(spacing: 5) {
          Text(verbatim: "+\(panelSummary.insertions)").foregroundStyle(Palette.ok)
          Text(verbatim: "\u{2212}\(panelSummary.deletions)").foregroundStyle(Palette.dangerStrong)
        }
        .font(.system(size: 12.5, weight: .medium, design: .monospaced))
      } else if panelSummary.changedFiles == 0 {
        Text("No changes").font(.system(size: 13)).foregroundStyle(.secondary)
      }
    case .documents:
      if !documents.isEmpty {
        Text(documents.count, format: .number).font(.system(size: 13)).foregroundStyle(.secondary)
      }
    }
  }
}

/// A menu that opens from the task's bar.
private enum TaskBarMenu {
  case panel
}

/// Timeline or Flowchart, as a glass switch floating under the bar where a session's plan chip
/// sits; the chosen side slides under the finger's choice.
private struct TaskViewSwitch: View {
  @Binding var chart: Bool

  var body: some View {
    Segmented(selection: $chart, options: [false, true], glass: true) { chart in
      chart
        ? Text("\(Image(icon: .flowchart)) \(Text("Flowchart"))") : Text("\(Image(icon: .list)) \(Text("Timeline"))")
    }
  }
}

/// The task's composer: it adds a note for the step at work and every step after it, so it has
/// no mode or model; the tray names the task's branch and says that adding moves nothing.
private struct TaskComposer: View {
  let model: TaskPageModel
  let view: TaskView
  @State private var draft = ""
  @State private var focused = false
  @State private var sending = false
  @AppStorage(ComposerPreferences.returnToSendKey) private var returnToSend = false

  private var connected: Bool { model.host.state.isConnected }
  private var canSend: Bool { connected && !sending && draft.noteValue != nil }

  var body: some View {
    ComposerTray(dimmed: !connected) {
      VStack(alignment: .leading, spacing: 8) {
        Group {
          if connected {
            PlainTextEditor(
              placeholder: "Add to the task for the running step and every step after it", text: $draft,
              lines: 2...6, isFocused: $focused, style: .callout,
              returnToSend: returnToSend, canSubmit: canSend, onSubmit: send)
          } else {
            Text("You can add when \(model.host.displayName) is back")
              .font(.callout)
              .foregroundStyle(Palette.faint)
              .lineLimit(2, reservesSpace: true)
              .frame(maxWidth: .infinity, alignment: .leading)
          }
        }
        .padding(.horizontal, 8)
        HStack {
          Spacer(minLength: 0)
          Button("Add", action: send)
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(canSend ? Palette.control : Palette.ink2)
            .buttonStyle(.plain)
            .frame(minWidth: 44, minHeight: 34)
            .disabled(!canSend)
            .accessibilityLabel("Add to the task")
        }
        .padding(.trailing, 6)
      }
    } row: {
      if let branch = view.branch {
        Image(icon: .branch)
        Text(verbatim: branch).lineLimit(1).truncationMode(.middle).layoutPriority(1)
      }
      Spacer(minLength: 6)
      Text("Adding doesn't advance the flow").foregroundStyle(.tertiary).lineLimit(1).minimumScaleFactor(0.8)
    }
    .typing(connected ? $focused : nil)
  }

  private func send() {
    guard let note = draft.noteValue, canSend else { return }
    sending = true
    Task {
      if await model.addNote(note) { draft = "" }
      sending = false
    }
  }
}

/// Where the composer was once the task ended: how it ended, and its branch.
private struct TaskEndedBar: View {
  let view: TaskView
  let host: HostModel

  /// A pull request it delivered that merged.
  private var merged: Bool {
    (view.deliverables ?? []).contains { item in
      guard case .pullRequest(let url) = item, let reference = URL(string: url).flatMap(GitHubReference.init(link:)),
        case .pull(let pr) = host.references.found[reference.url]
      else { return false }
      return pr.state == .merged
    }
  }

  var body: some View {
    let done = view.status == .done
    HStack(spacing: 8) {
      Image(icon: done ? .checkCircle : .stopCircle).font(Typography.icon(18))
        .foregroundStyle(done ? Palette.ok : Palette.ink3)
      line.lineLimit(1).minimumScaleFactor(0.8).truncationMode(.middle)
    }
    .font(.system(size: 15))
    .foregroundStyle(Palette.ink2)
    .padding(.horizontal, 18)
    .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
    .kettuGlass(in: RoundedRectangle(cornerRadius: 30, style: .continuous), fallback: .tray)
    .padding(.horizontal, 8)
    .padding(.bottom, 4)
  }

  private var line: Text {
    let title: Text =
      switch view.status {
      case .done: Text("Task done")
      case .cancelled: Text("Task cancelled")
      default: Text("Task ended as \(TaskWords.ended(view.status))")
      }
    let head = title.fontWeight(.medium).foregroundStyle(Palette.ink)
    guard let branch = view.branch else { return head }
    let name = Text(verbatim: branch).font(Typography.mono(15, relativeTo: .callout))
    return merged ? Text("\(head) · \(name) merged") : Text("\(head) · \(name)")
  }
}
