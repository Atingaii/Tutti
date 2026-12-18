import KettuKit
import SwiftUI

/// New session's Workflow sheet, from + or the Workflow chip: Chat first, then each workflow with
/// its steps, the ones that wait for the person in amber, a workflow that cannot start a task
/// dimmed with why, opening its page to approve it; the pace, and the way to the Marketplace.
struct WorkflowSheet: View {
  let library: WorkflowLibrary
  let chosen: String?
  @Binding var pace: Pace
  let choose: (String?) -> Void
  /// A workflow's own page, where one that waits for approval is approved.
  let open: (String) -> Void
  let findMore: () -> Void
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    FittedSheet {
      SheetHeader(title: Text("Workflow"))
    } content: {
      VStack(alignment: .leading, spacing: 0) {
        row(id: nil, icon: .chat, name: Text("Chat"), sub: Text("Talk with one agent, as a session does"))
        if !library.loaded {
          note(Text("Reading the workflows…"))
        } else if let error = library.error, library.entries.isEmpty {
          note(Text("Couldn't read the workflows: \(error)"))
        }
        ForEach(library.entries) { entry in
          let block = entry.block
          row(
            id: entry.id, icon: .flow, name: Text(verbatim: entry.shownName),
            sub: entry.workflow.map(Self.chain) ?? Text(block?.label ?? ""), block: block)
        }
        HStack(spacing: 14) {
          Text("Pace").font(Typography.body)
          PaceControl(pace: $pace)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 4)
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
        Button {
          dismiss()
          findMore()
        } label: {
          HStack(spacing: 12) {
            Image(icon: .marketplace).font(Typography.icon(20)).foregroundStyle(Palette.iconInk)
            Text("Find more workflows in the Marketplace…").font(Typography.body).foregroundStyle(Palette.ink)
              .multilineTextAlignment(.leading)
            Spacer(minLength: 4)
            Image(icon: .chevronRight).font(Typography.icon(16)).foregroundStyle(Palette.faint)
          }
          .padding(.horizontal, 4)
          .frame(minHeight: 48)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
      }
      .padding(.horizontal, 16)
      .padding(.bottom, 12)
    }
  }

  private func note(_ text: Text) -> some View {
    text.font(Typography.facts).foregroundStyle(Palette.ink3).padding(.horizontal, 4).padding(.vertical, 10)
  }

  private func row(id: String?, icon: ImageResource, name: Text, sub: Text, block: WorkflowBlock? = nil)
    -> some View
  {
    let on = chosen == id
    return Button {
      dismiss()
      if let id, block != nil { open(id) } else { choose(id) }
    } label: {
      HStack(alignment: .top, spacing: 12) {
        Image(icon: icon).font(Typography.icon(20)).foregroundStyle(Palette.iconInk).padding(.top, 2)
          .opacity(block == nil ? 1 : 0.45)
        VStack(alignment: .leading, spacing: 1) {
          HStack(spacing: 7) {
            name.font(Typography.body).foregroundStyle(Palette.ink).lineLimit(1)
              .opacity(block == nil ? 1 : 0.45)
            if let block { Pill(block.label, tone: .warn) }
          }
          sub.font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3).lineSpacing(2)
            .opacity(block == nil ? 1 : 0.45)
        }
        Spacer(minLength: 6)
        if on {
          Image(icon: .check).font(Typography.icon(19)).foregroundStyle(Palette.control).frame(maxHeight: .infinity)
        }
      }
      .padding(.vertical, 10)
      .padding(.horizontal, 4)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .overlay(alignment: .top) {
      if id != nil { Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 36) }
    }
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityHint(block?.waits == true ? Text("Approve it in the Marketplace to use it") : Text(verbatim: ""))
  }

  /// The steps in order as one line, as `stepChain` joins them, the steps the person answers or
  /// reviews in amber.
  static func chain(_ workflow: Workflow) -> Text {
    var together: [String: [String]] = [:]
    for step in workflow.steps {
      for outcome in step.outcomes where outcome.to.count > 1 {
        for id in outcome.to { together[id] = outcome.to }
      }
    }
    var placed: Set<String> = []
    var groups: [[WorkflowStep]] = []
    for step in workflow.steps where !placed.contains(step.id) {
      let ids = together[step.id] ?? [step.id]
      let group = workflow.steps.filter { ids.contains($0.id) && !placed.contains($0.id) }
      group.forEach { placed.insert($0.id) }
      groups.append(group)
    }
    let arrow = Text(verbatim: " \u{2192} ").foregroundStyle(Palette.faint)
    var line = Text(verbatim: "")
    for (at, group) in groups.enumerated() {
      if at > 0 { line = Text("\(line)\(arrow)") }
      for (index, step) in group.enumerated() {
        if index > 0 { line = Text("\(line)\(Text(verbatim: ", "))") }
        let name = Text(verbatim: workflow.shownName(step.id))
        line = Text("\(line)\(step.by == .you || step.youReview ? name.foregroundStyle(Palette.warning) : name)")
      }
    }
    return line
  }
}
