import KettuKit
import SwiftUI

/// A workflow step's `report_step` or `pick_step_agents` call once Kettu answered it, which the
/// thread draws as a card of what Kettu checked instead of a tool line.
enum StepCheck {
  case report, pick

  /// The call is one of the two, by the tool's name: Claude Code names it `mcp__kettu__<tool>`,
  /// Codex `kettu: <tool>`, other agents their way.
  static func of(_ tool: ToolEntry) -> StepCheck? {
    guard tool.permission == nil, tool.status == .completed || tool.status == .failed else { return nil }
    switch name(tool.title) {
    case "report_step": return .report
    case "pick_step_agents": return .pick
    default: return nil
    }
  }

  static func name(_ title: String) -> String {
    var name = Substring(title.trimmingCharacters(in: .whitespaces))
    if name.hasPrefix("mcp__kettu__") {
      name = name.dropFirst("mcp__kettu__".count)
    } else if name.hasPrefix("kettu") {
      let rest = name.dropFirst("kettu".count)
      let trimmed = rest.drop { $0 == " " }
      if let first = trimmed.first, ":：".contains(first) {
        name = trimmed.dropFirst().drop { $0 == " " }
      } else if let first = rest.first, "_./".contains(first) {
        name = rest.dropFirst()
      }
    }
    return String(name)
  }
}

/// What a report or pick call asked and what Kettu answered.
private struct StepCall {
  let input: JSONObject
  let accepted: Bool
  let next: CheckNext?
  /// What Kettu answered in words, as the agent read it.
  let answer: String
  let result: JSONObject

  init(_ tool: ToolEntry) {
    input = tool.rawInput.flatMap { try? JSONValue(parsing: Data($0.utf8)).objectValue } ?? [:]
    result = tool.structured?.objectValue ?? [:]
    if case .bool(let accepted) = result["accepted"] {
      self.accepted = accepted
    } else {
      accepted = tool.status != .failed
    }
    next = result["next"].flatMap { try? $0.decode(as: CheckNext.self) }
    answer = tool.content.compactMap { if case .markdown(let text, _) = $0 { text } else { nil } }
      .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
  }

  func text(_ key: String) -> String? {
    guard let value = input[key]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty
    else { return nil }
    return value
  }

  static func lines(_ value: JSONValue?) -> [CheckLine]? {
    guard case .array(let items) = value else { return nil }
    let lines = items.compactMap { try? $0.decode(as: CheckLine.self) }
    return lines.count == items.count ? lines : nil
  }

  /// Without the checks, as a harness may pass on only Kettu's words: the lines they list as not
  /// holding.
  var listed: [(Bool, String)] {
    answer.split(separator: "\n").filter { $0.hasPrefix("- ") }.map {
      (false, String($0.dropFirst(2)).trimmingCharacters(in: .whitespaces))
    }
  }
}

/// The call's row, as a step of work draws it, over its card, which the row folds.
struct StepCheckCard: View {
  let tool: ToolEntry
  let kind: StepCheck
  let model: SessionModel
  @Environment(\.openInPlace) private var openInPlace
  @State private var open = true

  private var host: HostModel { model.host }

  private var ref: SessionTaskRef? { host.summary(model.id)?.task }

  private func stepName(_ id: String) -> String {
    ref.flatMap { host.tasks[$0.taskId]?.steps.first { $0.id == id }?.name } ?? id
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      row
      if open {
        card.padding(.top, 2).padding(.bottom, 4)
      }
    }
    .padding(.vertical, -4)
  }

  @ViewBuilder private var card: some View {
    let call = StepCall(tool)
    switch kind {
    case .report: report(call)
    case .pick: pick(call)
    }
  }

  private var row: some View {
    let name = ToolName.of(tool, projectPath: model.folder, session: host.sessionTitle)
    let time = model.duration(of: .tool(tool)).map(StepTime.text)
    return Button {
      openInPlace { open.toggle() }
    } label: {
      HStack(spacing: WorkMetrics.gap) {
        Image(icon: .chevronRight)
          .font(Typography.icon(14))
          .foregroundStyle(open ? Palette.threadMuted : Palette.threadFaint)
          .rotationEffect(.degrees(open ? 90 : 0))
          .frame(width: WorkMetrics.chevron)
        ToolTile(icon: name?.icon ?? (kind == .report ? .workflow : .users))
        Text(verbatim: name?.name ?? (kind == .report ? "report_step" : "pick_step_agents"))
          .lineLimit(1)
          .threadFont(15, relativeTo: .callout)
          .foregroundStyle(Palette.threadText)
        Spacer(minLength: 0)
        if let time {
          Text(verbatim: time)
            .threadFont(13, relativeTo: .footnote)
            .monospacedDigit()
            .foregroundStyle(Palette.threadFaint)
            .fixedSize()
        }
      }
      .frame(minHeight: WorkMetrics.row)
      .contentShape(Rectangle())
    }
    .buttonStyle(PressedGroundStyle())
    .accessibilityHint(open ? Text("Hides what Tutti checked") : Text("Shows what Tutti checked"))
  }

  private func report(_ call: StepCall) -> some View {
    let outcome = call.text("outcome")
    // A call that asks the person hands in no outcome: the card is the question.
    let question = call.text("waiting_for_user")
    let lines =
      StepCall.lines(call.result["checks"])?.filter { !($0.ok && $0.check == "step_open") }
      .map { ($0.ok, reportText($0, outcome: outcome)) } ?? call.listed
    let title =
      question != nil
      ? String(localized: "Step waiting for a reply", defaultValue: "Waiting for you")
      : outcome.map { String(localized: "Report · \($0)") } ?? String(localized: "Report")
    return StepCheckShell(
      title: title, accepted: call.accepted, pill: question == nil || !call.accepted,
      next: nextLine(call, retry: .report), answer: call.answer
    ) {
      if let question {
        MarkdownText(markdown: question, font: Typography.scaled(14, relativeTo: .callout))
      }
      StepCheckList(lines: lines)
    }
  }

  private func reportText(_ line: CheckLine, outcome: String?) -> String {
    if !line.ok, let detail = line.detail { return detail }
    switch line.check {
    case "step_open": return String(localized: "The step was open for its report")
    case "outcome":
      return outcome.map { String(localized: "\u{201C}\($0)\u{201D} is one of this step's outcomes") }
        ?? String(localized: "It reported one of this step's outcomes")
    case "note": return String(localized: "The note it hands in is there")
    case "document": return String(localized: "It wrote the document it hands in during this step")
    case "committed": return String(localized: "Its changes are committed")
    case "merged": return String(localized: "The merge is committed")
    case "picks": return String(localized: "Its picks hold")
    default: return line.check
    }
  }

  private struct Pick: Identifiable {
    let id: Int
    let step: String
    let pick: StepPick
    let reason: String?
  }

  private func pick(_ call: StepCall) -> some View {
    let picks: [Pick] =
      if case .array(let items) = call.input["picks"] {
        items.enumerated().compactMap { index, item in
          guard let fields = item.objectValue, let step = fields["step"]?.stringValue,
            let agent = fields["agent"]?.stringValue
          else { return nil }
          let pick = StepPick(
            agentId: agent, model: fields["model"]?.stringValue, effort: fields["effort"]?.stringValue)
          return Pick(id: index, step: step, pick: pick, reason: fields["reason"]?.stringValue)
        }
      } else { [] }
    var checks: [String: [CheckLine]]?
    if case .array(let items) = call.result["checks"] {
      checks = [:]
      for item in items {
        if let step = item["step"]?.stringValue, let lines = StepCall.lines(item["lines"]) { checks?[step] = lines }
      }
    }
    let steps = picks.map(\.step).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    return StepCheckShell(
      title: String(localized: "Pick · \(TaskWords.list(steps.map(stepName)))"),
      accepted: call.accepted, next: nextLine(call, retry: .pick), answer: call.answer
    ) {
      ForEach(picks) { item in
        VStack(alignment: .leading, spacing: 6) {
          pickHead(item, several: steps.count > 1)
          if let reason = item.reason {
            Text("Why: \u{201C}\(reason)\u{201D}")
              .threadFont(13.5, relativeTo: .footnote)
              .foregroundStyle(Palette.threadMuted)
              .lineSpacing(2)
              .padding(.leading, 10)
              .overlay(alignment: .leading) { Rectangle().fill(Palette.line).frame(width: 2) }
          }
          if let lines = checks?[item.step] {
            StepCheckList(
              lines: lines.filter { !($0.ok && $0.check == "step") }.map { ($0.ok, pickText($0, item)) })
          }
        }
      }
      if checks == nil { StepCheckList(lines: call.listed) }
    }
  }

  private func pickHead(_ item: Pick, several: Bool) -> some View {
    let names = host.pickNames(item.pick)
    let rest = [names.model?.words, names.effort].compactMap(\.self).joined(separator: " · ")
    return HStack(alignment: .firstTextBaseline, spacing: 7) {
      AgentMark(item.pick.agentId, size: 16).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
      Text(host.agentName(item.pick.agentId))
        .threadFont(14.5, .medium, relativeTo: .subheadline)
        .foregroundStyle(Palette.threadInk)
        .layoutPriority(1)
      if !rest.isEmpty {
        Text(verbatim: "· \(rest)").threadFont(13.5, relativeTo: .footnote).foregroundStyle(Palette.threadText)
      }
      if several {
        Text(verbatim: "· \(stepName(item.step))")
          .threadFont(13.5, relativeTo: .footnote)
          .foregroundStyle(Palette.threadMuted)
      }
    }
    .lineLimit(1)
    .padding(.top, 2)
  }

  private func pickText(_ line: CheckLine, _ item: Pick) -> String {
    if !line.ok, let detail = line.detail { return detail }
    let who = host.agentName(item.pick.agentId)
    let names = host.pickNames(item.pick)
    switch line.check {
    case "step": return String(localized: "\(stepName(item.step)) waits for this pick")
    case "agent": return String(localized: "\(who) is there and on")
    case "allowed": return String(localized: "Auto can pick \(who)")
    case "model":
      return names.model.map { String(localized: "\(who) lists \($0.words)") }
        ?? String(localized: "\(who) lists the model")
    case "effort":
      return names.effort.map { String(localized: "\($0) is one of its efforts") }
        ?? String(localized: "It takes the effort")
    case "tools": return String(localized: "The step's tools can be handed to it")
    case "limit": return String(localized: "Its plan limit isn't used up")
    case "review": return String(localized: "It doesn't review its own work")
    default: return line.check
    }
  }

  /// What happens next, as Kettu decided it; without that, a refusal's retry and nothing else.
  private func nextLine(_ call: StepCall, retry: StepCheck) -> String? {
    let agent = model.agentName
    let list = { (ids: [String]) in TaskWords.list(ids.map(stepName)) }
    let again =
      retry == .report
      ? String(localized: "\(agent) fixes this and reports again.") : String(localized: "\(agent) picks again.")
    guard let next = call.next else { return call.accepted ? nil : again }
    switch next {
    case .review:
      return String(localized: "\(ref.map { stepName($0.stepId) } ?? "") now waits for your review.")
    case .pick(let steps): return String(localized: "Next, \(agent) picks who does \(list(steps)).")
    case .start(let steps):
      return steps.count == 1
        ? String(localized: "\(list(steps)) starts next.") : String(localized: "\(list(steps)) start next.")
    case .wait(let steps):
      return steps.count == 1
        ? String(localized: "\(list(steps)) waits for the other branches.")
        : String(localized: "\(list(steps)) wait for the other branches.")
    case .person(let steps):
      return steps.count == 1
        ? String(localized: "\(list(steps)) waits for you.") : String(localized: "\(list(steps)) wait for you.")
    case .end(let end):
      return end == .dropped
        ? String(localized: "The task ends as not worth doing.") : String(localized: "The task is done.")
    case .retry: return again
    case .stuck: return String(localized: "Refused too often: the task waits for you.")
    case .user: return String(localized: "Reply here and the step goes on.")
    case .unknown: return nil
    }
  }
}

/// The card's frame: title with Accepted or Refused pill, what was checked, what happens next, and
/// Kettu's answer in words behind What Kettu said. Refused cards use a red border without a left stripe.
private struct StepCheckShell<Content: View>: View {
  let title: String
  let accepted: Bool
  /// False where neither word fits, as on a question the step waits with.
  var pill = true
  let next: String?
  let answer: String
  @ViewBuilder var content: Content
  @State private var showing = false
  private let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        Text(title)
          .threadFont(14.5, .semibold, relativeTo: .subheadline)
          .foregroundStyle(Palette.threadInk)
          .lineLimit(2)
        Spacer(minLength: 4)
        if pill { Pill(accepted ? Text("Accepted") : Text("Refused"), tone: accepted ? .ok : .bad) }
      }
      content
      if let next {
        Text(next)
          .threadFont(14, relativeTo: .callout)
          .foregroundStyle(Palette.threadInk)
          .lineSpacing(2)
          .padding(.top, 3)
      }
      if !answer.isEmpty { said }
    }
    .padding(.horizontal, 14)
    .padding(.top, 10)
    .padding(.bottom, 11)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Palette.card)
    .clipShape(shape)
    .overlay(shape.strokeBorder(accepted ? Palette.line : Palette.dangerBorder, lineWidth: accepted ? 0.5 : 1))
    .shadow(color: .black.opacity(0.04), radius: 1.5, y: 1)
  }

  private var said: some View {
    VStack(alignment: .leading, spacing: 6) {
      Button {
        showing.toggle()
      } label: {
        HStack(spacing: 3) {
          Text(showing ? "Hide" : "What Tutti said")
          Image(icon: .chevronDown)
            .font(Typography.icon(13))
            .rotationEffect(.degrees(showing ? 180 : 0))
        }
        .threadFont(12.5, relativeTo: .caption)
        .foregroundStyle(Palette.threadMuted)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .padding(.vertical, -5)
      .padding(.top, 1)
      if showing {
        Text(verbatim: answer)
          .font(Typography.mono(12, relativeTo: .caption))
          .foregroundStyle(Palette.threadText)
          .lineSpacing(2)
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(10)
          .background(Palette.codeBlock, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      }
    }
  }
}

private struct StepCheckList: View {
  let lines: [(Bool, String)]

  var body: some View {
    if !lines.isEmpty {
      VStack(alignment: .leading, spacing: 4) {
        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(icon: line.0 ? .check : .close)
              .font(Typography.icon(14))
              .foregroundStyle(line.0 ? Palette.ok : Palette.dangerStrong)
              .frame(width: Typography.iconSpace(14))
              .accessibilityLabel(line.0 ? Text("Holds") : Text("Doesn't hold"))
            Text(TaskText.inline(line.1))
              .foregroundStyle(line.0 ? Palette.threadText : Palette.threadInk)
              .lineSpacing(2)
          }
        }
      }
      .threadFont(14, relativeTo: .callout)
      .padding(.top, 2)
    }
  }
}
