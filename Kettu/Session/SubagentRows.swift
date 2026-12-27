import KettuKit
import SwiftUI

// How a sub-agent shows wherever it is listed: the mark of the agent that runs it, its model and
// effort with its tools and time, and its state at the end.

/// How a sub-session is doing.
enum SubagentState {
  case running, waiting, finished, failed, stopped

  init(_ summary: SessionSummary, _ detail: SubSessionDetail?) {
    if summary.needsAnswer || summary.status == .awaitingPermission {
      self = .waiting
    } else if summary.working {
      self = .running
    } else if summary.endedInError {
      self = .failed
    } else if detail?.cancelled ?? (summary.lastTurn?.reason == .cancelled) {
      self = .stopped
    } else {
      self = .finished
    }
  }

  var isLive: Bool { self == .running || self == .waiting }

  var word: String {
    switch self {
    case .running: String(localized: "Running")
    case .waiting: String(localized: "Needs approval")
    case .finished: String(localized: "Done")
    case .failed: String(localized: "Failed")
    case .stopped: String(localized: "Stopped")
    }
  }

  /// What the second line says of it, when its mark at the end does not say enough.
  var note: Text? {
    switch self {
    case .running, .finished: nil
    case .waiting: Text(verbatim: word).foregroundStyle(Palette.att)
    case .failed: Text(verbatim: word).foregroundStyle(Palette.dangerStrong)
    case .stopped: Text(verbatim: word)
    }
  }
}

/// A state at a row's end: the running dots, the orange dot while it waits, a green check, a red
/// alert, and nothing once it was stopped.
struct SubagentStateMark: View {
  let state: SubagentState
  var live = true
  var size: CGFloat = 14

  /// Whether the mark is a drawing rather than a symbol, which has a baseline of its own.
  private var drawn: Bool { state == .running || state == .waiting }

  var body: some View {
    Group {
      switch state {
      case .running: DotMatrix(phase: .chase, size: size, live: live)
      case .waiting: WaitDot(size: 8, still: true)
      case .finished: Image(icon: .check).font(Typography.icon(size + 1)).foregroundStyle(Palette.ok)
      case .failed: Image(icon: .alertCircle).font(Typography.icon(size + 1)).foregroundStyle(Palette.dangerStrong)
      case .stopped: EmptyView()
      }
    }
    // Beside text it stands in the middle of the letters, where a drawing's own baseline is its foot.
    .alignmentGuide(.firstTextBaseline) { [drawn] mark in
      drawn ? mark[VerticalAlignment.center] + 4.5 : mark[.firstTextBaseline]
    }
    .accessibilityHidden(true)
  }
}

/// The mark of the agent that runs a session, with its account's dot when it was added again.
struct SubagentMark: View {
  let host: HostModel
  let agentId: String
  var size: CGFloat = 18

  var body: some View {
    AgentMark(agentId, size: size)
      .agentDot(host.agents.first { $0.id == agentId }.flatMap(host.agentColor), size: max(7, size * 0.34))
  }
}

/// The line under a sub-session's title: its model and effort, its state when that needs a word,
/// then its facts. When room is short the last fact goes first and the model is cut last; at the
/// accessibility sizes the facts take a line of their own and nothing is cut.
struct SubagentLine: View {
  var model: ModelTitle?
  var effort: String?
  var note: Text?
  var facts: [String] = []
  var ink = Palette.ink2
  var quiet = Palette.ink3
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    Group {
      if typeSize.isAccessibilitySize {
        VStack(alignment: .leading, spacing: 2) {
          name
          rest(facts.count)
        }
        .fixedSize(horizontal: false, vertical: true)
      } else {
        // Alone, the last thing left is cut rather than gone.
        let least = model == nil && note == nil ? min(1, facts.count) : 0
        ViewThatFits(in: .horizontal) {
          ForEach((least...facts.count).reversed(), id: \.self) { count in
            HStack(spacing: 0) {
              name
              if model != nil, count > 0 || note != nil { Text(verbatim: " \u{00B7} ") }
              rest(count).layoutPriority(model == nil ? 0 : 1)
            }
          }
        }
        .lineLimit(1)
      }
    }
    .foregroundStyle(quiet)
    .monospacedDigit()
    .multilineTextAlignment(.leading)
  }

  @ViewBuilder private var name: some View {
    if let model { ModelName(model: model, effort: effort, ink: ink, quiet: quiet) }
  }

  @ViewBuilder private func rest(_ count: Int) -> some View {
    let words = facts.prefix(count).joined(separator: " \u{00B7} ")
    if let note {
      words.isEmpty ? note : Text("\(note) \u{00B7} \(words)")
    } else if !words.isEmpty {
      Text(verbatim: words)
    }
  }
}

/// What the rows say of one sub-agent, from its summary and what its own thread says.
struct SubagentFacts {
  let host: HostModel
  let summary: SessionSummary
  let detail: SubSessionDetail?

  var state: SubagentState { SubagentState(summary, detail) }
  var title: String { summary.title ?? summary.description ?? String(localized: "Sub-agent") }

  var tools: String? {
    detail?.tools.flatMap { $0 > 0 ? Inflected.text("^[\($0) tool](inflect: true)") : nil }
  }

  /// When its turn began, by this device's clock.
  var began: Date {
    let start = detail?.turnStartedAt ?? summary.turnStartedAt ?? summary.createdAt
    return Date(timeIntervalSince1970: host.clock.local(start) / 1000)
  }

  /// How long it has run while it runs, else how long it took.
  func took(at now: Date) -> String {
    if state.isLive { return Elapsed.text(now.timeIntervalSince(began)) }
    return Elapsed.text((detail?.durationMs ?? summary.updatedAt - summary.createdAt) / 1000)
  }

  func line(at now: Date) -> SubagentLine {
    let state = state
    var line = SubagentLine(model: detail?.model, effort: detail?.effort, note: state.note)
    switch state {
    case .waiting: break
    case .failed, .stopped: line.facts = [took(at: now)]
    case .running, .finished: line.facts = [tools, took(at: now)].compactMap(\.self)
    }
    return line
  }

  /// The whole row for VoiceOver, whatever the line had room for.
  func spoken(at now: Date) -> Text {
    let model = detail?.model.map { [$0.words, detail?.effort].compactMap(\.self).joined(separator: " ") }
    return Text(
      verbatim: [title, host.agentName(summary.agentId), model, state.word, tools, took(at: now)]
        .compactMap(\.self).joined(separator: ", "))
  }
}

/// Draws a row again each second while its sub-agent runs, and leaves it alone once it ended.
struct SubagentClock<Content: View>: View {
  let facts: SubagentFacts
  @ViewBuilder let content: (Date) -> Content

  var body: some View {
    if facts.state.isLive {
      TimelineView(.periodic(from: facts.began, by: 1)) { context in content(context.date) }
    } else {
      content(.now)
    }
  }
}

/// A sub-agent's row in the list behind the count and on the Board: its mark, its title over its
/// line, and its state at the end.
struct SubagentRow: View {
  let facts: SubagentFacts
  var markSize: CGFloat = 20
  /// The room the mark stands in, so titles line up with the other rows of a list.
  var markWidth: CGFloat = 20
  var title = Typography.scaled(15, .medium, relativeTo: .subheadline)

  var body: some View {
    SubagentClock(facts: facts) { now in
      HStack(spacing: 11) {
        SubagentMark(host: facts.host, agentId: facts.summary.agentId, size: markSize).frame(width: markWidth)
        VStack(alignment: .leading, spacing: 1) {
          SubagentTitle(facts.title).font(title).foregroundStyle(Palette.ink)
          facts.line(at: now).font(Typography.facts)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        SubagentStateMark(state: facts.state, live: facts.host.state.isConnected)
      }
      .contentShape(Rectangle())
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(facts.spoken(at: now))
    }
  }
}

/// A sub-agent's title on one line, or on as many as it takes at the accessibility sizes.
struct SubagentTitle: View {
  let title: String
  @Environment(\.dynamicTypeSize) private var typeSize

  init(_ title: String) { self.title = title }

  var body: some View {
    Text(verbatim: title)
      .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
      .multilineTextAlignment(.leading)
  }
}
