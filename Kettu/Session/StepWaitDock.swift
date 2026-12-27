import KettuKit
import SwiftUI

/// Over a step session's composer, what its task waits for the person to do, answered where the
/// session was opened: a notification about a task opens a step's session. Folded, it leaves the
/// composer with a pill that brings it back.
struct StepWaitDock<Composer: View>: View {
  let session: SessionModel
  let step: StepSessionModel?
  @ViewBuilder let composer: Composer
  @Environment(AppModel.self) private var app
  var body: some View {
    if let waits = Waits(session: session, step: step) {
      let needs = waits.needs
      let view = waits.view
      let model = waits.model
      VStack(spacing: 8) {
        TaskLeftNotes(view: view, host: session.host)
        if needs.isEmpty {
          composer
        } else if session.stepDock.isFolded(replying: session.replyingInstead) {
          TaskWaitPill(title: TaskDockWords.title(needs[0], view: view, host: session.host)) {
            withAnimation(.snappy(duration: 0.3)) { session.stepDock.open() }
          }
          composer
        } else {
          TaskDock(view: view, model: model, actions: actions(view), shown: selection(waits)) {
            withAnimation(.snappy(duration: 0.3)) { session.stepDock.fold() }
          }
          .padding(.bottom, 4)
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
    } else {
      composer
    }
  }

  private func selection(_ waits: Waits) -> Binding<String?> {
    Binding(get: { waits.shownKey }, set: { session.stepDock.turn(to: $0) })
  }

  private func actions(_ view: TaskView) -> TaskActions {
    let task = TaskRef(hostId: session.host.id, taskId: step?.ref?.taskId ?? "")
    return TaskActions(
      openSession: { id in
        if id == session.id {
          session.stepDock.fold()
        } else {
          app.open(SessionRef(hostId: session.host.id, sessionId: id), regular: app.usesSplitSelection)
        }
      },
      openDocument: { app.openDocument(of: task, roundId: $0, toReview: view.waitsForReview($0)) },
      openReview: { app.openDocument(of: task, roundId: $0, toReview: true) },
      pick: { _ in app.open(task) },
      removeWorktree: { _ in })
  }
}

/// What a step session's task waits for the person to do, as the dock over its composer has it.
private struct Waits {
  let view: TaskView
  let model: TaskPageModel
  let needs: [TaskNeed]
  /// The need the dock shows, or would when opened.
  let shownKey: String?

  @MainActor init?(session: SessionModel, step: StepSessionModel?) {
    guard let step, var view = step.view, let model = step.task else { return nil }
    // What this session itself asks is answered here, on its card or from the composer.
    view.needs.removeAll { if case .asking(_, _, session.id, _) = $0 { true } else { false } }
    self.view = view
    self.model = model
    needs = TaskDock.needs(view)
    let own = needs.first { $0.stepId == step.ref?.stepId }.map(TaskDockWords.key)
    shownKey = session.stepDock.shown(of: needs.map(TaskDockWords.key), own: own)
  }
}

/// The answers the dock over the composer shows, for the page to hold as it holds a request's.
struct StepWaitAnswers {
  let id: String
  /// Read out once they work.
  let title: String

  /// Nil while the composer is there: nothing waits, or the dock is folded to its pill.
  @MainActor init?(session: SessionModel, step: StepSessionModel?) {
    guard let waits = Waits(session: session, step: step), let key = waits.shownKey,
      !session.stepDock.isFolded(replying: session.replyingInstead),
      let need = waits.needs.first(where: { TaskDockWords.key($0) == key })
    else { return nil }
    id = key
    title = TaskDockWords.title(need, view: waits.view, host: session.host)
  }
}
