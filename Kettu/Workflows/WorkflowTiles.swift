import KettuKit
import SwiftUI

/// A workflow as a session's cards draw it (`.flowrow`): its steps from the left, each a tile with
/// who does it, its name and a line under it, arrows between them and the end; fading out at the
/// right, and scrolled sideways when it runs past the card.
struct WorkflowTiles: View {
  let workflow: Workflow
  /// The agent that goes on with the first step; nil when every step is picked.
  var agentId: String?
  /// The tools the workflow names, for their titles.
  var tools: [KettuKit.WorkflowSuggestion.Tool] = []
  /// 46 points on a suggestion, 36 on a delivery.
  var height: CGFloat = 46
  /// The line under each step's name; a delivery's tiles have the names alone.
  var lines = true

  var body: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 0) {
        ForEach(Array(workflow.steps.enumerated()), id: \.element.id) { index, step in
          tile(step, index: index)
          WorkflowArrow()
        }
        Image(icon: .check).font(Typography.icon(12)).foregroundStyle(Palette.ink3)
          .frame(width: 20, height: 20)
          .overlay(Circle().strokeBorder(Palette.lineStrong, lineWidth: 1.5))
          .padding(.trailing, 24)
      }
      .padding(.vertical, 4)
      .padding(.horizontal, 2)
    }
    .scrollIndicators(.hidden)
    .mask {
      LinearGradient(
        stops: [.init(color: .black, location: 0.8), .init(color: .clear, location: 1)], startPoint: .leading,
        endPoint: .trailing)
    }
    .accessibilityElement(children: .combine)
  }

  private func tile(_ step: WorkflowStep, index: Int) -> some View {
    let first = !workflow.steps.prefix(index).contains { $0.by == .you || $0.youReview }
    let line = lines ? Self.line(step, firstSeen: first, tools: tools) : nil
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    return HStack(spacing: 8) {
      who(step, index: index)
      VStack(alignment: .leading, spacing: 0) {
        Text(verbatim: workflow.shownName(step.id))
          .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        if let line {
          Text(verbatim: line.text)
            .font(Typography.scaled(11, relativeTo: .caption2))
            .foregroundStyle(line.you ? Palette.warning : Palette.ink3)
            .lineLimit(1)
        }
      }
    }
    .padding(.leading, 8)
    .padding(.trailing, 10)
    .frame(minWidth: 104, maxWidth: 150, minHeight: height, maxHeight: height, alignment: .leading)
    .fixedSize(horizontal: true, vertical: false)
    .raised(.card, in: shape)
    .overlay {
      if line?.you == true { shape.strokeBorder(Palette.limitWarn.opacity(0.55), lineWidth: 1) }
    }
  }

  /// The user's own step, the first step's agent, or the sparkle of a pick to come.
  @ViewBuilder private func who(_ step: WorkflowStep, index: Int) -> some View {
    let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
    Group {
      if step.by == .you {
        Image(icon: .user).font(Typography.icon(14)).foregroundStyle(Palette.warning)
          .frame(width: 24, height: 24).background(Palette.warningTint, in: shape)
      } else if index == 0, let agentId {
        AgentMark(agentId, size: 15).frame(width: 24, height: 24).background(Palette.subtle, in: shape)
      } else {
        Image(icon: .sparkles).font(Typography.icon(14)).foregroundStyle(Palette.violet)
          .frame(width: 24, height: 24).background(Palette.violetTint, in: shape)
      }
    }
    .accessibilityHidden(true)
  }

  /// The line under a step's name: the user's step, one they see (first, when none before it
  /// waits for them), another agent's review, or the tools it uses.
  static func line(_ step: WorkflowStep, firstSeen: Bool, tools: [KettuKit.WorkflowSuggestion.Tool])
    -> (text: String, you: Bool)?
  {
    if step.by == .you { return (String(localized: "Step the user does", defaultValue: "Yours"), true) }
    if step.youReview {
      return (firstSeen ? String(localized: "You see it first") : String(localized: "You see it"), true)
    }
    if !step.reviewOf.isEmpty { return (String(localized: "Another agent"), false) }
    let named = step.tools.skills.map { ("skill", $0) } + step.tools.mcp.map { ("mcp", $0) }
    let titles = named.map { kind, ref in tools.first { $0.kind == kind && $0.ref == ref }?.title ?? ref }
    guard !titles.isEmpty else { return nil }
    return (String(localized: "Uses \(TaskWords.list(titles))"), false)
  }
}

/// A forward arrow between two tiles (`.fa`): a short line with its head.
struct WorkflowArrow: View {
  var body: some View {
    Canvas { context, size in
      let y = size.height / 2
      var line = Path()
      line.move(to: CGPoint(x: 0, y: y))
      line.addLine(to: CGPoint(x: size.width, y: y))
      line.move(to: CGPoint(x: size.width - 4.5, y: y - 4.5))
      line.addLine(to: CGPoint(x: size.width - 0.5, y: y))
      line.addLine(to: CGPoint(x: size.width - 4.5, y: y + 4.5))
      context.stroke(line, with: .color(Palette.lineStrong), lineWidth: 1.5)
    }
    .frame(width: 18, height: 12)
    .accessibilityHidden(true)
  }
}
