import KettuKit
import SwiftUI
import UIKit

/// The fold key of Home's top Pinned section in `HomeFolds`.
let homePinnedFoldKey = "home:pinned"

/// What row a swipe or pin button opened the pin-places picker for.
struct PinPickerTarget: Identifiable {
  enum Subject {
    case session(HostModel, SessionSummary)
    case task(HostModel, TaskSummary)
    case project(HostModel, Project?)
    case bot(HostModel, BotView)
  }

  let id = UUID()
  let subject: Subject

  @MainActor var host: HostModel {
    switch subject {
    case .session(let host, _), .task(let host, _), .project(let host, _), .bot(let host, _):
      host
    }
  }

  @MainActor var title: String {
    switch subject {
    case .session(_, let summary): summary.shownTitle
    case .task(_, let task): task.title
    case .project(_, let project): project?.name ?? String(localized: "No project")
    case .bot(_, let bot): bot.name
    }
  }

  @MainActor func menuInput(showsComputerLevel: Bool) -> PinMenuInput {
    switch subject {
    case .session(let host, let summary):
      return PinMenuInput(
        kind: .session(scratch: summary.scratch),
        current: summary.effectivePinScope,
        showsComputerLevel: showsComputerLevel,
        supportsSidebarPins: host.supportsSidebarPins,
        computerName: host.displayName
      )
    case .task(let host, let task):
      let currentTask = host.tasks[task.id] ?? task
      let node = host.homeTree.first(where: { $0.task?.id == task.id })
      let current = TaskPinTransition.effectiveScope(
        taskScope: currentTask.effectivePinScope,
        originSessionScope: node?.startedHereSession?.effectivePinScope
      )
      return PinMenuInput(
        kind: .task(scratch: node?.scratch ?? false),
        current: current,
        showsComputerLevel: showsComputerLevel,
        supportsSidebarPins: host.supportsSidebarPins,
        computerName: host.displayName
      )
    case .project(let host, let project):
      let current = project != nil ? project?.effectivePinScope : host.noProject?.effectivePinScope
      return PinMenuInput(
        kind: .project,
        current: current,
        showsComputerLevel: showsComputerLevel,
        supportsSidebarPins: host.supportsSidebarPins,
        computerName: host.displayName
      )
    case .bot(let host, let bot):
      return PinMenuInput(
        kind: .bot,
        current: host.botPins[bot.id]?.effectiveScope,
        showsComputerLevel: showsComputerLevel,
        supportsSidebarPins: host.supportsSidebarPins,
        computerName: host.displayName
      )
    }
  }
}

/// Destination section of a pin/unpin move, used to check whether the row landed out of view.
enum PinDestination {
  case topPinned
  case computer(hostId: String)
  case project(hostId: String, path: String?)
  case flatBots
  case flatProjects
}

extension PinScope {
  /// Localized menu label for this pin place.
  var menuTitle: String {
    switch self {
    case .project: String(localized: "Pin in project")
    case .global: String(localized: "Pin on this computer")
    case .sidebar: String(localized: "Pin globally")
    }
  }

  /// Localized toast notice when pinning to this place moves the row out of view.
  var pinnedNotice: String {
    switch self {
    case .project: String(localized: "Pinned in project")
    case .global: String(localized: "Pinned on this computer")
    case .sidebar: String(localized: "Pinned globally")
    }
  }
}

extension AppModel {
  /// True when Home currently draws computer headings (several computers shown, grouped by computer).
  var showsComputerLevel: Bool {
    hosts.count > 1 && pickedComputer == nil && homeProjectLayout == .computer
  }

  /// True when Home's list shows more than one computer (so Pinned rows name their computer).
  var showsSeveralComputers: Bool {
    hosts.count > 1 && pickedComputer == nil
  }

  /// Runs a pin state change with the app's list animation (or without animation under Reduce Motion).
  func animateHomePinChange(_ change: () -> Void) {
    let reduceMotion = UIAccessibility.isReduceMotionEnabled
    withAnimation(reduceMotion ? nil : .snappy(duration: 0.32)) {
      change()
      HomeBoard.refreshNow()
    }
  }

  /// Checks whether the destination section/row is currently on screen in Home.
  func isPinDestinationInView(_ destination: PinDestination) -> Bool {
    guard homeOnScreen else { return false }
    switch destination {
    case .topPinned:
      return homeVisibleAnchors.contains(homePinnedFoldKey) || homeVisibleAnchors.contains("home:top")
    case .computer(let hostId):
      return homeVisibleAnchors.contains(homeHostFoldKey(hostId))
    case .project(let hostId, let path):
      let key = homeProjectFoldKey(hostId: hostId, projectPath: path)
      return homeVisibleAnchors.contains(key) && folds.isOpen(key: key, defaultOpen: false)
    case .flatBots:
      return homeVisibleAnchors.contains("home:bots")
    case .flatProjects:
      return homeVisibleAnchors.contains("home:projects")
    }
  }

  /// Shows a short toast with Undo when the pin/unpin destination is out of view, returning its id
  /// so a failed RPC rollback can clear it.
  @discardableResult
  private func showPinToastIfNeeded(
    scope: PinScope?,
    destination: PinDestination,
    undo: @escaping @MainActor () -> Void
  ) -> UUID? {
    guard !isPinDestinationInView(destination) else { return nil }
    let message = scope?.pinnedNotice ?? String(localized: "Unpinned")
    let note = Toast(message: message, undo: undo)
    toast = note
    return note.id
  }

  private func clearToastIfMatching(_ id: UUID?) {
    guard let id, toast?.id == id else { return }
    toast = nil
  }

  /// Unfolds the top Pinned section when pinning an item into it.
  private func unfoldPinnedIfNeeded(for scope: PinScope?) {
    guard scope == .sidebar || (scope == .global && !showsComputerLevel) else { return }
    if !folds.isOpen(key: homePinnedFoldKey, defaultOpen: true) {
      folds.set(key: homePinnedFoldKey, open: true)
    }
  }

  // MARK: - Unified pin actions

  func pinSession(_ host: HostModel, _ summary: SessionSummary, to scope: PinScope?, showToast: Bool = true) {
    let previous = summary.effectivePinScope
    guard previous != scope else { return }
    let projectPath: String? = summary.scratch ? nil : summary.projectPath
    let destination: PinDestination =
      switch scope {
      case .sidebar: .topPinned
      case .global: showsComputerLevel ? .computer(hostId: host.id) : .topPinned
      case .project, nil: .project(hostId: host.id, path: projectPath)
      }
    let noteId =
      showToast
      ? showPinToastIfNeeded(scope: scope, destination: destination) { [weak self] in
        guard let self, let current = host.summary(summary.id) else { return }
        self.pinSession(host, current, to: previous, showToast: false)
      }
      : nil
    animateHomePinChange {
      unfoldPinnedIfNeeded(for: scope)
      host.pinSession(summary.id, to: scope) { [weak self] in
        self?.clearToastIfMatching(noteId)
      }
    }
  }

  func pinTask(_ host: HostModel, _ task: TaskSummary, to scope: PinScope?, showToast: Bool = true) {
    let currentTask = host.tasks[task.id] ?? task
    let node = host.homeTree.first(where: { $0.task?.id == task.id })
    let origin = node?.startedHereSession
    let transition = TaskPinTransition.plan(
      taskScope: currentTask.effectivePinScope,
      originSessionScope: origin?.effectivePinScope,
      target: scope
    )
    guard !transition.isNoOp else { return }
    let projectPath: String? = (node?.scratch == true) ? nil : currentTask.projectPath
    let destination: PinDestination =
      switch scope {
      case .sidebar: .topPinned
      case .global: showsComputerLevel ? .computer(hostId: host.id) : .topPinned
      case .project, nil: .project(hostId: host.id, path: projectPath)
      }
    let originId = origin?.id
    let noteId =
      showToast
      ? showPinToastIfNeeded(scope: scope, destination: destination) { [weak self] in
        guard let self else { return }
        self.applyTaskPinChanges(
          host,
          taskId: task.id,
          taskChange: transition.undoTaskChange,
          originSessionId: originId,
          originSessionChange: transition.undoOriginSessionChange
        )
      }
      : nil
    applyTaskPinChanges(
      host,
      taskId: task.id,
      taskChange: transition.taskChange,
      originSessionId: originId,
      originSessionChange: transition.originSessionChange
    ) { [weak self] in
      self?.clearToastIfMatching(noteId)
    }
  }

  private func applyTaskPinChanges(
    _ host: HostModel,
    taskId: String,
    taskChange: TaskPinTransition.Change,
    originSessionId: String?,
    originSessionChange: TaskPinTransition.Change,
    failed: @escaping () -> Void = {}
  ) {
    animateHomePinChange {
      if case .set(let scope) = taskChange { unfoldPinnedIfNeeded(for: scope) }
      if case .set(let scope) = originSessionChange { unfoldPinnedIfNeeded(for: scope) }
      switch taskChange {
      case .unchanged: break
      case .set(let scope): host.pinTask(taskId, to: scope, failed: failed)
      case .unpin: host.pinTask(taskId, to: nil, failed: failed)
      }
      if let originSessionId {
        switch originSessionChange {
        case .unchanged: break
        case .set(let scope): host.pinSession(originSessionId, to: scope, failed: failed)
        case .unpin: host.pinSession(originSessionId, to: nil, failed: failed)
        }
      }
    }
  }

  func pinProject(_ host: HostModel, path: String?, to scope: PinScope?, showToast: Bool = true) {
    let previous: PinScope? =
      if let path { host.project(path)?.effectivePinScope } else { host.noProject?.effectivePinScope }
    guard previous != scope else { return }
    let destination: PinDestination =
      switch scope {
      case .sidebar: .topPinned
      case .global: showsComputerLevel ? .computer(hostId: host.id) : .topPinned
      case .project, nil: showsComputerLevel ? .computer(hostId: host.id) : .flatProjects
      }
    let noteId =
      showToast
      ? showPinToastIfNeeded(scope: scope, destination: destination) { [weak self] in
        self?.pinProject(host, path: path, to: previous, showToast: false)
      }
      : nil
    animateHomePinChange {
      unfoldPinnedIfNeeded(for: scope)
      host.pinProject(path, to: scope) { [weak self] in
        self?.clearToastIfMatching(noteId)
      }
    }
  }

  func pinBot(_ host: HostModel, _ bot: BotView, to scope: PinScope?, showToast: Bool = true) {
    guard host.supportsSidebarPins else { return }
    let previous = host.botPins[bot.id]?.effectiveScope
    guard previous != scope else { return }
    let destination: PinDestination =
      switch scope {
      case .sidebar: .topPinned
      case .global: showsComputerLevel ? .computer(hostId: host.id) : .topPinned
      case .project, nil: showsComputerLevel ? .computer(hostId: host.id) : .flatBots
      }
    let noteId =
      showToast
      ? showPinToastIfNeeded(scope: scope, destination: destination) { [weak self] in
        self?.pinBot(host, bot, to: previous, showToast: false)
      }
      : nil
    animateHomePinChange {
      unfoldPinnedIfNeeded(for: scope)
      host.pinBot(bot.id, to: scope) { [weak self] in
        self?.clearToastIfMatching(noteId)
      }
    }
  }

  func applyPinChoice(_ target: PinPickerTarget, scope: PinScope?) {
    switch target.subject {
    case .session(let host, let summary): pinSession(host, summary, to: scope)
    case .task(let host, let task): pinTask(host, task, to: scope)
    case .project(let host, let project): pinProject(host, path: project?.path, to: scope)
    case .bot(let host, let bot): pinBot(host, bot, to: scope)
    }
  }

  /// Archives a workflow task, clearing its pin, and offers Undo restoring the task and its pin place.
  func archiveTask(_ host: HostModel, _ task: TaskSummary) {
    let previousPin = task.effectivePinScope
    let note = Toast(message: String(localized: "Archived \u{201C}\(task.title)\u{201D}")) {
      host.unarchiveTask(task.id, restorePin: previousPin)
    }
    animateHomePinChange {
      host.archiveTask(task.id) { [weak self] in
        if self?.toast?.id == note.id { self?.toast = nil }
      }
    }
    toast = note
  }
}
