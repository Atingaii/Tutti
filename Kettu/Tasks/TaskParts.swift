import KettuKit
import SwiftUI

// The small parts a task's screens share: Auto's sparkle, a tinted label, and who does a step
// named the way its agent names its models.

/// Auto's violet sparkle.
struct AutoSpark: View {
  var size: CGFloat = 13

  var body: some View {
    Image(icon: .sparkles).font(.system(size: size, weight: .medium)).foregroundStyle(TaskInk.auto)
      .accessibilityHidden(true)
  }
}

/// A small tinted label: an outcome, You review, Pinned, Accepted.
struct TaskChip: View {
  enum Shade { case green, amber, red, gray, blue, auto }
  let text: Text
  var icon: ImageResource?
  var tone: Shade = .gray

  private var kitTone: Tone {
    switch tone {
    case .green: .ok
    case .amber: .warn
    case .red: .bad
    case .gray: .neutral
    case .blue: .blue
    case .auto: .violet
    }
  }

  var body: some View {
    Pill(text, tone: kitTone, icon: icon)
  }
}

/// Only Claude Code and Codex agents do a workflow's steps.
enum StepAgents {
  static let harnesses: Set<String> = ["claude-code", "codex"]

  static func canDoSteps(_ agentId: String) -> Bool { harnesses.contains(AgentMark.harness(agentId)) }
}

extension AgentOptions {
  /// The agent's model choice.
  var modelOption: ConfigOption? {
    config.first { $0.category == .model && !$0.isBoolean && $0.choices?.isEmpty == false }
  }
}

extension HostModel {
  /// A pick's model and effort as its agent names them, else the values themselves.
  func pickNames(_ pick: StepPick) -> (model: String?, effort: String?) {
    let entry = agentOptions.first { $0.agentId == pick.agentId }
    let model = pick.model.map { value in entry?.modelOption?.choices?.first { $0.value == value }?.name ?? value }
    let effort = pick.effort.map { value in
      entry?.effortOption(for: pick.model)?.effortDisplayName(for: value) ?? value
    }
    return (model, effort)
  }

  /// "GPT-5.5 · High", as far as each is known; the agent's name when neither is.
  func pickLine(_ pick: StepPick, withAgent: Bool = false) -> String {
    let names = pickNames(pick)
    let parts =
      [withAgent || (names.model == nil && names.effort == nil) ? agentName(pick.agentId) : nil]
      + [names.model, names.effort]
    return parts.compactMap(\.self).joined(separator: " · ")
  }
}
