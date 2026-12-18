import KettuKit
import SwiftUI

/// Where a task this conversation started came back: a block on the success tint with how it ended
/// and Open task, then what it delivered; for a workflow the agent wrote that worked, its steps
/// with Save as my workflow and Publish to the Marketplace.
struct TaskDeliveryBlock: View {
  let entry: TaskDeliveryEntry
  let model: SessionModel
  @Environment(AppModel.self) private var app

  private var host: HostModel { model.host }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
    VStack(alignment: .leading, spacing: 0) {
      head
      TaskDeliverableRows(
        deliverables: entry.deliverables, branch: host.tasks[entry.taskId]?.branch, host: host, block: true
      ) { artifactId, _ in
        app.open(.artifact(hostId: host.id, id: artifactId, sheet: nil))
      }
      .padding(.top, 8)
      if let written = entry.written {
        TaskDeliveryWritten(entry: entry, written: written, model: model)
      }
    }
    .padding(.horizontal, 13)
    .padding(.top, 12)
    .padding(.bottom, 13)
    .background(entry.status == .done ? Palette.successTint : Palette.subtle, in: shape)
    .overlay(shape.strokeBorder(entry.status == .done ? Palette.successEdge : Palette.line, lineWidth: 0.5))
    .padding(.vertical, 4)
  }

  private var head: some View {
    HStack(spacing: 8) {
      Image(icon: entry.status == .done ? .checkCircle : entry.status == .dropped ? .minusCircle : .xCircle)
        .font(Typography.icon(18))
        .foregroundStyle(entry.status == .done ? Palette.success : Palette.ink3)
      Text("\(Text(ended).fontWeight(.semibold).foregroundStyle(Palette.threadInk)) · \(facts)")
        .threadFont(15, relativeTo: .callout)
        .foregroundStyle(Palette.threadText)
        .lineLimit(1)
        .minimumScaleFactor(0.85)
      Spacer(minLength: 8)
      Button {
        app.open(TaskRef(hostId: host.id, taskId: entry.taskId))
      } label: {
        HStack(spacing: 1) {
          Text("Open task")
          Image(icon: .chevronRight).font(Typography.icon(14))
        }
        .threadFont(14, .medium, relativeTo: .callout)
        .foregroundStyle(Palette.primaryInk)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .fixedSize()
      .padding(.vertical, -6)
    }
  }

  private var ended: LocalizedStringKey {
    switch entry.status {
    case .done: "Task done"
    case .dropped: "Task ended as not worth doing"
    case .cancelled: "Task cancelled"
    }
  }

  /// "6 steps · 48 min".
  private var facts: Text {
    let seconds = entry.durationMs / 1000
    let time =
      seconds < 60
      ? Duration.seconds(seconds.rounded(.down)).formatted(.units(width: .abbreviated))
      : Duration.seconds(seconds).formatted(
        .units(allowed: [.hours, .minutes], width: .abbreviated, maximumUnitCount: 2))
    return Text("^[\(entry.steps) step](inflect: true) · \(time)")
  }
}

/// The workflow the agent wrote for the task, which worked: its steps, Save as my workflow until
/// the library has it, and Publish to the Marketplace, which the agent prepares in a card of its
/// own.
private struct TaskDeliveryWritten: View {
  let entry: TaskDeliveryEntry
  let written: TaskDeliveryEntry.Written
  let model: SessionModel
  @State private var task: TaskPageModel?
  @State private var saved = false
  @State private var busy = false
  @State private var failure: String?

  private var host: HostModel { model.host }
  private var agent: String { host.agentName(written.agentId) }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("\(agent) wrote this workflow for this task, and it worked:")
        .threadFont(14, relativeTo: .callout)
        .foregroundStyle(Palette.threadText)
        .lineSpacing(2)
      if let view = task?.view {
        WorkflowTiles(workflow: view.workflow, agentId: written.agentId, height: 36, lines: false)
          .padding(.leading, -2)
          .padding(.trailing, -13)
      } else {
        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.successEdge.opacity(0.4)).frame(height: 44)
      }
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 8) { buttons }
        VStack(alignment: .leading, spacing: 8) { buttons }
      }
      .buttonStyle(.secondary(.small))
      .padding(.top, 1)
      if publishWaits {
        Text("\(agent) is making it general first; publishing waits for you in its card.")
          .threadFont(13, relativeTo: .footnote)
          .foregroundStyle(Palette.threadFaint)
      }
      if let failure {
        Text(failure).threadFont(13, relativeTo: .footnote).foregroundStyle(Palette.danger)
      }
    }
    .padding(.top, 11)
    .overlay(alignment: .top) { Rectangle().fill(Palette.successEdge).frame(height: 0.5) }
    .padding(.top, 4)
    .task(id: entry.taskId) {
      let model = TaskPageModel(host: host, taskId: entry.taskId)
      task = model
      await model.start()
    }
    .task(id: task?.view?.workflowHash) {
      // Saved already when the library holds the same workflow.
      guard let hash = task?.view?.workflowHash, let library = try? await host.client.workflows() else { return }
      saved = library.contains { $0.hash == hash }
    }
  }

  @ViewBuilder private var buttons: some View {
    Button {
      run(save: true)
    } label: {
      Label {
        Text(saved ? "In my workflows" : "Save as my workflow")
      } icon: {
        Image(icon: saved ? .check : .bookmark)
      }
    }
    .disabled(saved || busy)
    Button {
      run(save: false)
    } label: {
      Label {
        Text("Publish to the Marketplace")
      } icon: {
        Image(icon: .marketplace)
      }
    }
    .disabled(busy)
  }

  private func run(save: Bool) {
    busy = true
    failure = nil
    Task {
      do {
        if save {
          _ = try await host.client.saveTaskWorkflow(entry.taskId)
          saved = true
        } else {
          try await host.client.publishTaskWorkflow(entry.taskId)
        }
      } catch {
        failure = error.localizedDescription
      }
      busy = false
    }
  }

  /// The publish the user last asked for still waits: no publishing card came after the block,
  /// or the latest one is unanswered.
  private var publishWaits: Bool {
    guard entry.publishAsked != nil, case let entries = model.entries,
      let at = entries.firstIndex(where: { $0.id == entry.id })
    else { return false }
    for case .marketPublish(let card) in entries[(at + 1)...].reversed() { return card.outcome == nil }
    return true
  }
}
