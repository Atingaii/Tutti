import KettuKit
import SwiftUI

/// A workflow task on Home, built as a session's row with the progress ring for the agent's mark:
/// the title with the step it is at and, while it runs, how long, then its facts. What it waits
/// for is answered on Needs you's card.
struct TaskNodeRow: View {
  let node: HomeNode
  let task: TaskSummary
  let group: HomeGroup
  /// Whether its started steps hang open.
  let open: Bool
  /// The task's whole view, once read: what it waits for and its rounds.
  let view: TaskView?
  /// On its project's page, which names the project and the computer already.
  var inProject = false
  let toggle: () -> Void
  private var host: HostModel { node.host }
  private var live: Bool { host.state.isConnected }
  private var parent: Bool { !node.children.isEmpty }
  /// It has steps to go and is not waiting for the user.
  private var runs: Bool { task.status == .running && group != .needsYou }
  /// A row under it carries the orange mark, which the task's own gives up while open.
  private var childAsks: Bool {
    node.children.contains { child in
      if case .step(let step, _) = child.kind, step.state == .needsYou { return true }
      return child.waits
    }
  }

  var body: some View {
    HomeTaskRow(host: host, task: task) {
      Row(
        title: Text(verbatim: task.title),
        // Whether there is a time does not change with the clock, only what it says.
        clock: time(at: .now) == nil
          ? nil : RowClock(every: task.status == .running && live ? 1 : 30) { time(at: $0) ?? Text(verbatim: "") },
        unread: task.unread, pinned: task.pinnedAt != nil
      ) {
        TaskMark(task: task)
          .overlay(alignment: .topTrailing) {
            if node.needsYou && !(open && childAsks) { AskDot(ground: Palette.app).offset(x: 3, y: -3) }
          }
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(Text("Step \(task.at ?? 0) of \(task.steps.count)"))
      } extra: {
        facts
      }
    }
    .foldChevron(open: parent ? open : nil, toggle: toggle)
    .treeStub(parent && open)
    .opacity(host.isOffline ? 0.45 : 1)
    .dustAnchor(key: DustKey.task(hostId: host.id, taskId: task.id), background: Palette.app)
  }

  // MARK: Title line

  /// Step 3/6 and how long it has run while it has steps to go, or waited while it waits as its
  /// card above says; the time once it ended.
  private func time(at now: Date) -> Text? {
    let step = task.at.map { Text(verbatim: "\($0)/\(task.steps.count)").monospacedDigit() }
    if task.status != .running { return Text(verbatim: RelativeTime.clock(task.updatedAt)) }
    guard live, let step else { return step }
    if group == .needsYou {
      return Text("\(step) · \(Text(verbatim: RelativeTime.short(task.updatedAt, now: now)).monospacedDigit())")
    }
    let seconds = max(0, Int(now.timeIntervalSince1970 - task.createdAt / 1000))
    let elapsed = seconds < 60 ? Text("\(seconds)s") : Text("\(seconds / 60) min")
    return Text("\(step) · \(elapsed.monospacedDigit())")
  }

  // MARK: Facts

  /// The project, the step it is at, or its pull request once it ended and else its workflow,
  /// and the computer; the branch is left to the task's page.
  private var facts: some View {
    let gap: CGFloat = 8
    let lead = inProject ? 0 : gap
    return HStack(spacing: 0) {
      if !inProject {
        ProjectHomeFact(icon: host.projectIcon(task.projectPath), name: host.projectName(task.projectPath))
          .layoutPriority(1)
      }
      if task.status == .running {
        if let at = atSteps {
          HomeFact(icon: .flowchart, text: at)
            .padding(.leading, lead)
            .layoutPriority(0)
        }
      } else if let pr = pullRequest {
        HomeFact(pr: pr)
          .padding(.leading, lead)
          .layoutPriority(1)
      } else {
        HomeFact(icon: .flowchart, text: Text(verbatim: workflowName))
          .padding(.leading, lead)
          .layoutPriority(-1)
      }
      Spacer(minLength: 0)
        .layoutPriority(-2)
      if !inProject {
        HomeHostFact(host: host, leadingSpacing: gap)
          .layoutPriority(0)
      }
    }
    .font(.footnote)
    .padding(.top, 1)
  }

  /// The step being worked on or waited on, "Frontend +1" while several are.
  private var atSteps: Text? {
    var current = task.steps.filter { $0.state == .running || $0.state == .needsYou || $0.state == .error }
    if current.isEmpty { current = task.steps.filter { $0.state == .waiting } }
    guard let first = current.first else { return nil }
    let name = view?.workflow.stepName(first.id, locale: TaskWords.locale) ?? first.name
    return current.count > 1 ? Text(verbatim: "\(name) +\(current.count - 1)") : Text(verbatim: name)
  }

  private var workflowName: String {
    TaskWords.workflow(view, task)
  }

  /// The pull request its steps' sessions opened or found on its branch, the latest step's first.
  private var pullRequest: PullRequestRef? {
    task.startedSteps.reversed().lazy.compactMap { $0.sessionId.flatMap { host.summaries[$0]?.pr } }.first
  }
}

/// A task row on Home: a tap opens the task's page, a long press its menu, and the swipes archive
/// or delete an ended task from the right, pin it or mark it unread from the left.
struct HomeTaskRow<Label: View>: View {
  let host: HostModel
  let task: TaskSummary
  var swipes = true
  /// The row holds buttons of its own, so it is tapped as a whole instead of being one button.
  var holdsButtons = false
  @ViewBuilder let label: () -> Label
  @Environment(AppModel.self) private var app
  @State private var deleting = false

  private var ended: Bool { task.status != .running }

  var body: some View {
    Group {
      if holdsButtons {
        label()
          .onTapGesture(perform: open)
          .accessibilityAction(named: "Open the task", open)
      } else {
        Button(action: open, label: label)
          .buttonStyle(RowPressStyle())
          .accessibilityElement(children: .combine)
      }
    }
    .contextMenu { menu }
    .alert(Text("Delete “\(task.title)”?"), isPresented: $deleting) {
      Button("Delete", role: .destructive) {
        DustCoordinator.shared.deleteTask(host: host, taskId: task.id)
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("The task and its steps' sessions can't be restored. Archive keeps them.")
    }
    .swipeActions(edge: .trailing) {
      if swipes && ended {
        // Not the destructive role, which takes the row away before the user has confirmed.
        SwipeButton(title: Text("Delete"), icon: .trash, color: Palette.dangerStrong) { deleting = true }
        SwipeButton(title: Text("Archive"), icon: .archive, color: Palette.violet) {
          update { _ = try await host.client.updateTask(task.id, archived: true) }
        }
      }
    }
    .swipeActions(edge: .leading) {
      if swipes {
        let pinned = task.pinnedAt != nil
        SwipeButton(
          title: pinned ? Text("Unpin") : Text("Pin"), icon: pinned ? .unpin : .pin, color: Palette.usageOrange
        ) {
          update { _ = try await host.client.updateTask(task.id, pinned: !pinned) }
        }
        SwipeButton(
          title: task.unread ? Text("Mark as read") : Text("Mark as unread"), icon: task.unread ? .circle : .inbox,
          color: Palette.control
        ) {
          update { _ = try await host.client.updateTask(task.id, unread: !task.unread) }
        }
      }
    }
  }

  @ViewBuilder private var menu: some View {
    Section {
      pinButton
      unreadButton
    }
    if ended {
      Section {
        Button {
          update { _ = try await host.client.updateTask(task.id, archived: true) }
        } label: {
          SwiftUI.Label("Archive", image: .archive)
        }
        Button(role: .destructive) {
          deleting = true
        } label: {
          SwiftUI.Label("Delete…", image: .trash)
        }
        .destructiveMenuIcon()
      }
    }
  }

  private var pinButton: some View {
    Button {
      update { _ = try await host.client.updateTask(task.id, pinned: task.pinnedAt == nil) }
    } label: {
      SwiftUI.Label {
        task.pinnedAt == nil ? Text("Pin") : Text("Unpin")
      } icon: {
        Image(icon: task.pinnedAt == nil ? .pin : .unpin)
      }
    }
  }

  private var unreadButton: some View {
    Button {
      update { _ = try await host.client.updateTask(task.id, unread: !task.unread) }
    } label: {
      SwiftUI.Label {
        task.unread ? Text("Mark as read") : Text("Mark as unread")
      } icon: {
        Image(icon: task.unread ? .circle : .dot)
      }
    }
  }

  private func update(_ action: @escaping () async throws -> Void) {
    Task {
      do { try await action() } catch { host.actionError = host.words(for: error) }
    }
  }

  private func open() {
    app.open(TaskRef(hostId: host.id, taskId: task.id))
  }
}
