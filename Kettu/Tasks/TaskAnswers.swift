import KettuKit
import SwiftUI

/// What became of an answer to a step that waits.
enum StepSend {
  case sent(TaskView)
  /// One for the same step is on its way already.
  case ignored
  /// The step no longer waits: it was answered elsewhere, or the task moved on or ended.
  case handled(TaskView)
  case failed(String?)
}

extension HostModel {
  /// A step that waits, as every page that answers it names it in `taskDrafts` and `taskSends`.
  func stepKey(_ taskId: String, _ need: TaskNeed) -> String { "\(taskId)/\(TaskDockWords.key(need))" }

  /// The note written for a step that waits, kept until it is sent or put away.
  func stepDraft(_ key: String) -> Binding<String> {
    Binding(get: { self.taskDrafts[key] ?? "" }, set: { self.taskDrafts[key] = $0.isEmpty ? nil : $0 })
  }

  /// Sends one answer for a step that waits. A second one while it is on its way is dropped, the
  /// note stays until the answer went, and a refusal reads the task again to tell a step already
  /// handled from a request that failed.
  func send(_ taskId: String, _ key: String, _ request: (HostClient) async throws -> TaskView) async -> StepSend {
    guard taskSends.insert(key).inserted else { return .ignored }
    defer { taskSends.remove(key) }
    do {
      let view = try await request(client)
      taskDrafts[key] = nil
      return .sent(view)
    } catch {
      let now = try? await client.task(taskId)
      if let now, !TaskDock.needs(now).contains(where: { stepKey(taskId, $0) == key }) { return .handled(now) }
      return .failed(words(for: error))
    }
  }

  static var stepHandled: String {
    String(localized: "This step was already handled. The task has moved on.")
  }
}

/// Notes written for steps of this task that no longer wait, so an answer given elsewhere does not
/// throw away what was typed here.
struct TaskLeftNotes: View {
  let view: TaskView
  let host: HostModel

  private var keys: [String] {
    let waiting = Set(TaskDock.needs(view).map { host.stepKey(view.id, $0) })
    return host.taskDrafts.keys.filter {
      $0.hasPrefix("\(view.id)/") && !waiting.contains($0) && !host.taskSends.contains($0)
    }.sorted()
  }

  var body: some View {
    ForEach(keys, id: \.self) { key in
      Banner(tone: .bad, icon: .alert) {
        VStack(alignment: .leading, spacing: 6) {
          Text("This step no longer waits. Your note is still here:")
          Text(verbatim: host.taskDrafts[key] ?? "").textSelection(.enabled).lineLimit(6)
          Button("Discard note") { host.taskDrafts[key] = nil }.fontWeight(.medium)
        }
        .fixedSize(horizontal: false, vertical: true)
      }
      .padding(.horizontal, 16)
      .padding(.bottom, 8)
    }
  }
}

/// The files and links a round handed in, beside its document and note.
struct TaskHandedFiles: View {
  let round: RoundView
  let host: HostModel

  var body: some View {
    let files = round.handedFiles
    if !files.isEmpty {
      TaskDeliverableRows(deliverables: files, host: host) { _, _ in }
        .padding(.horizontal, 11)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
  }
}
