import KettuKit
import SwiftUI

/// A permission request in the thread: who asks, then what it asks for as every request shows it.
/// The dock under the thread answers it; without a dock, its answers are here.
struct PermissionCard: View {
  let tool: ToolEntry
  let model: SessionModel
  @State private var answered = 0
  @State private var drafts = RequestDrafts()
  @Environment(\.answersInDock) private var answersInDock
  @Environment(\.requestAnswerer) private var envAnswerer

  private var connected: Bool { model.host.state.isConnected }

  var body: some View {
    let request = OpenRequest.permission(tool)
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 8) {
        AgentMark(model.agentId ?? "", size: 18)
        Text("\(Text(verbatim: model.agentName).fontWeight(.semibold)) asks to")
          .threadFont(16, relativeTo: .callout)
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
      }
      .accessibilityElement(children: .combine)
      RequestAsk(
        request: request, host: model.host, computer: model.host.displayName, folder: model.folder, drafts: drafts)
      if !answersInDock {
        RequestAnswers(
          answers: request.answers(envAnswerer ?? model.answerer), askedEveryTime: request.asksEveryTime,
          given: { answered += 1 }
        )
        .holdsNewAnswers()
        // A saved copy shown offline can't answer; the request may be gone by now.
        .disabled(!connected)
      }
    }
    .padding(12)
    .requestCard()
    .waitingCard(answersInDock)
    .sensoryFeedback(.success, trigger: answered)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Permission request")
  }
}

/// A request the dock asks right now, kept to one line in the thread: that it waits, and what for.
/// Details opens its card in place.
struct DockedAskLine<Card: View>: View {
  let request: OpenRequest
  let model: SessionModel
  @Environment(\.openInPlace) private var openInPlace
  @ViewBuilder let card: Card
  @State private var open = false

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Button {
        openInPlace { open.toggle() }
      } label: {
        DoneLine(
          mark: .quiet(request.icon), answer: String(localized: "Needs you"),
          subjectText: request.headline(computer: model.host.displayName, folder: model.folder, mono: 12.5)
        ) {
          DoneLineToggle(title: open ? Text("Hide") : Text("Details"), open: open)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityValue(open ? Text("Expanded") : Text("Collapsed"))
      if open { card.transition(.opacity) }
    }
    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
  }
}

extension View {
  /// Waiting request cards share the unified clean neutral surface without colored border rings or
  /// side stripes; attention is signaled quietly inside card headers and the dock.
  func waitingCard(_ waiting: Bool) -> some View {
    self
  }
}

extension ToolEntry {

  /// A waiting card's heading.
  var permissionTitle: LocalizedStringKey {
    switch toolKind {
    case .execute: "Run command"
    case .edit: "Edit file"
    case .delete: "Delete file"
    case .move: "Move file"
    case .read: "Read file"
    case .fetch: "Fetch page"
    case .search: "Search"
    default: "Use tool"
    }
  }
}

/// A question that ended with no answer: why, over the question alone, since its choices are gone.
struct UnansweredQuestion: View {
  let end: QuestionEnd
  let question: String

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      DoneLine(mark: .quiet(.xCircle), answer: reason) { EmptyView() }
      Text(verbatim: question)
        .threadFont(14, relativeTo: .subheadline)
        .foregroundStyle(Palette.threadMuted)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.leading, Typography.iconSpace(16) + 7)
    }
    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }

  private var reason: String {
    switch end {
    case .cancelled, .unknown: String(localized: "You cancelled this question")
    case .interrupted: String(localized: "Interrupted: the agent or Tutti stopped before an answer")
    case .replaced: String(localized: "Replaced by a new message")
    }
  }
}

/// A request once answered, folded to one line: a green check or a red cross, the answer in ink,
/// Allowed once, Denied, the plan's mode, and what it was about; an answer given on another device names it. A question's
/// answers open under it.
struct AnsweredLine: View {
  let tool: ToolEntry
  /// The name the host knows this device by, whose own answers need no device named.
  var thisDevice: String?
  /// Opens what the step gave back, for a request that ran a tool.
  var details: (() -> Void)?
  /// What `details` opens is shown.
  var detailsOpen = false
  @Environment(\.openInPlace) private var openInPlace
  @State private var open = false

  /// The paired device that answered, unless it was this one.
  private var otherDevice: FromDevice? {
    guard let device = answer?.details?.device, device.name != thisDevice else { return nil }
    return device
  }

  private var answer: (optionId: String, kind: PermissionKind, details: PermissionResult.AnswerDetails?)? {
    if case .answered(let id, let kind, let details) = tool.permissionResult { return (id, kind, details) }
    return nil
  }

  private var questionSummary: AnsweredQuestionSummary? {
    guard let questions = answer?.details?.questions else { return nil }
    return AnsweredQuestionSummary(questions: questions)
  }

  var body: some View {
    let summary = questionSummary
    let hasQuestions = summary.map { !$0.rows.isEmpty } ?? false
    VStack(alignment: .leading, spacing: 6) {
      Button {
        if hasQuestions {
          openInPlace { open.toggle() }
        } else {
          details?()
        }
      } label: {
        DoneLine(mark: mark, answer: lead, subject: rest, mono: monoRest, device: otherDevice?.name) {
          if hasQuestions {
            DoneLineToggle(title: open ? Text("Hide answers") : Text("Show answers"), open: open)
          } else if tool.planVersion != nil, details != nil {
            DoneLineToggle(title: detailsOpen ? Text("Hide plan") : Text("Show plan"), open: detailsOpen)
          } else if tool.status == .failed && answer?.kind.allows != false {
            ToolStatusMark(tool: tool)
          }
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityValue(hasQuestions ? (open ? Text("Expanded") : Text("Collapsed")) : Text(verbatim: ""))
      if tool.planVersion != nil, answer?.kind.allows == true, let mode = Self.planMode(answer?.optionId) {
        let plan = Text("Plan").fontWeight(.medium).foregroundStyle(Palette.threadText)
        let to = Text(verbatim: mode).fontWeight(.medium).foregroundStyle(Palette.threadText)
        QuietLine(icon: .shield, text: Text("Mode changed from \(plan) to \(to)")).padding(.top, -4)
      }
      if open, let summary, !summary.rows.isEmpty {
        DoneLineBox {
          PairedQuestionAnswerList(
            rows: summary.rows,
            questionFont: Typography.scaled(12.5, relativeTo: .caption),
            answerFont: Typography.scaled(14, .medium, relativeTo: .subheadline),
            questionColor: Palette.threadMuted,
            answerColor: Palette.threadInk,
            dividerColor: Palette.line
          ) {
            HStack(spacing: 5) {
              Image(icon: .lock).font(Typography.icon(13)).accessibilityHidden(true)
              Text("Answered")
            }
            .font(Typography.scaled(13.5, relativeTo: .footnote))
            .foregroundStyle(Palette.threadMuted)
          } skippedView: {
            Text("Skipped")
              .font(Typography.scaled(13.5, relativeTo: .footnote))
              .foregroundStyle(Palette.threadFaint)
          }
        }
        .transition(.opacity)
      }
    }
    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
  }

  private var mark: AnsweredMark {
    if let summary = questionSummary {
      return summary.allSkipped ? .quiet(.skip) : .ok
    }
    if tool.planVersion != nil, answer?.kind.allows != true { return .quiet(.plan) }
    return answer?.kind.allows != false ? .ok : .no
  }

  /// The answer in ink: what was answered, or how.
  private var lead: String {
    let plain = answer?.details?.questions != nil || tool.planVersion != nil
    return plain ? verb : tag
  }

  /// What it was about, after the dot.
  private var rest: String? {
    if answer?.details?.questions != nil { return nil }
    if tool.planVersion != nil { return answer?.kind.allows == true ? tag : nil }
    return subject?.isEmpty == false ? subject : tool.verb
  }

  private var monoRest: Bool {
    answer?.details?.questions == nil && tool.planVersion == nil && subject?.isEmpty == false
      && answer?.details?.note == nil && unsent == nil
  }

  /// The row's verb: the step's own, or what was answered.
  private var verb: String {
    if let summary = questionSummary {
      if summary.allSkipped { return String(localized: "Skipped") }
      if summary.isSingle { return String(localized: "Answered") }
      return String(localized: "Answered \(summary.answeredCount)/\(summary.totalCount)")
    }
    if tool.planVersion != nil {
      return answer?.kind.allows == true ? String(localized: "Plan approved") : String(localized: "Kept planning")
    }
    return tool.verb
  }

  /// How it was answered, and on which device when not on the computer.
  private var tag: String {
    let words: String
    if tool.planVersion != nil {
      words =
        answer?.kind.allows == true
        ? (Self.planMode(answer?.optionId) ?? String(localized: "Approved"))
        : String(localized: "Sent feedback")
    } else if answer?.optionId == kettuAllowBotMcpOptionId {
      words = String(localized: "Always allowed for this Bot")
    } else if answer?.optionId == kettuAllowSessionOptionId {
      words = String(localized: "Always allowed in this session")
    } else if let name = answer?.details?.name {
      words = VisibleText.marked(name)
    } else {
      switch answer?.kind {
      case .allowOnce: words = String(localized: "Allowed once")
      case .allowAlways: words = String(localized: "Always allowed")
      case .rejectAlways: words = String(localized: "Always denied")
      default: words = String(localized: "Denied")
      }
    }
    return words
  }

  /// The mode a plan was approved into, from the host's option ids.
  static func planMode(_ optionId: String?) -> String? {
    switch optionId {
    case "exit-plan-auto": String(localized: "Auto")
    case "exit-plan-accept-edits": String(localized: "Accept edits")
    case "exit-plan-default": String(localized: "Ask before edits")
    default: nil
    }
  }

  /// Says that the computer did not send what was answered, rather than naming the agent's title.
  private var unsent: String? {
    let asked = AskedSubject(tool)
    return asked.isMissing ? asked.missingWords : nil
  }

  private var subject: String? {
    let details = answer?.details
    if details?.questions != nil || tool.planVersion != nil { return nil }
    if let note = details?.note { return note }
    return unsent ?? tool.target
  }
}
