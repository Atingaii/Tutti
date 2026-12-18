import KettuKit
import SwiftUI

/// A permission request in the thread: who asks for what, the command or the file, the agent's
/// reason beside a bar, then the answers: Deny, Always allow and the ink Allow once.
struct PermissionCard: View {
  let tool: ToolEntry
  let model: SessionModel
  @State private var answered = 0
  @State private var fullDiff = false
  @Environment(\.answersInDock) private var answersInDock
  @Environment(\.requestAnswerer) private var envAnswerer

  private var connected: Bool { model.host.state.isConnected }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 9) {
        RequestHeading(
          agentId: model.agentId ?? "",
          text: Text(
            "\(Text(verbatim: model.agentName).fontWeight(.semibold)) wants to \(Text(tool.wantsWhat).fontWeight(.semibold))"
          )
        ) {
          switch risk {
          case .destructive:
            Pill("Destructive", tone: .bad)
          case .risky:
            Text("Risky").font(.caption.weight(.semibold)).foregroundStyle(Palette.dangerStrong)
          case .safe:
            EmptyView()
          }
        }
        if let diff = firstDiff {
          HStack(spacing: 7) {
            Image(icon: tool.kindIcon).font(Typography.icon(15)).foregroundStyle(.secondary)
            Text(verbatim: subject)
              .font(Typography.mono(13.5, relativeTo: .footnote).weight(.medium))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
              .truncationMode(.head)
            let counts = tool.diffCounts
            LineCounts(added: counts.added, removed: counts.removed, size: 13)
          }
          CompactDiff(diff: diff, inset: 10)
            .frame(maxHeight: 190, alignment: .top)
            .clipped()
            .background(Palette.card)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
          Button("Show full diff") { fullDiff = true }
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(Palette.control)
            .buttonStyle(.plain)
        } else {
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(icon: tool.kindIcon).font(Typography.icon(15)).accessibilityHidden(true)
              .foregroundStyle(.secondary)
            Text(verbatim: subject)
              .font(Typography.mono(14, relativeTo: .footnote))
              .foregroundStyle(Palette.ink)
              .lineLimit(4)
            Spacer(minLength: 0)
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 10)
          .background(Palette.codeBlock, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
        }
        if let reason = tool.description, !reason.isEmpty {
          Text(reason)
            .threadFont(13.5, relativeTo: .footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 10)
            .overlay(alignment: .leading) { Rectangle().fill(Palette.line).frame(width: 2) }
        }
      }
      .padding(12)
      if !answersInDock {
        CardRule()
        AnswerButtons(answers: answers) { item in
          guard let requestId = tool.permission?.requestId,
            let option = tool.permission?.options.first(where: { $0.id == item.id })
          else { return }
          answered += 1
          if let envAnswerer {
            envAnswerer.permission(requestId, option)
          } else {
            model.answer(requestId: requestId, optionId: option.id, allows: option.kind.allows)
          }
        }
        // A saved copy shown offline can't answer; the request may be gone by now.
        .disabled(!connected)
        .padding(10)
      }
    }
    .requestCard()
    .waitingCard(answersInDock)
    .sensoryFeedback(.success, trigger: answered)
    .sheet(isPresented: $fullDiff) {
      VStack(spacing: 0) {
        SheetHeader(title: Text(verbatim: FilePath.name(subject)), note: Text(verbatim: subject))
        ScrollView {
          VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(edits.enumerated()), id: \.offset) { _, edit in
              CompactDiff(
                oldText: edit.oldText, newText: edit.newText,
                oldStart: edit.oldStart, newStart: edit.newStart, inset: 12)
            }
          }
          .padding(.vertical, 8)
        }
      }
      .kettuSheet()
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Permission request")
  }

  private var edits: [FileChange.Edit] {
    tool.content.flatMap { content -> [FileChange.Edit] in
      guard case .diff(let diff) = content else { return [] }
      return diff.segments.map {
        FileChange.Edit(oldText: $0.oldText, newText: $0.newText, oldStart: $0.oldStart, newStart: $0.newStart)
      }
    }
  }

  private var firstDiff: ToolDiff? {
    for item in tool.content {
      if case .diff(let diff) = item { return diff }
    }
    return nil
  }

  private var risk: PermissionRisk { tool.effectivePermissionRisk }

  /// The agent's options as the three answers; options of other kinds each get their own.
  /// Destructive permissions drop Always allow and style Allow once as an outlined danger action.
  private var answers: [AnswerButtons.Answer] {
    let destructive = risk == .destructive
    let options = tool.permission?.options ?? []
    let deny = options.first { !$0.kind.allows }
    let once = options.first { $0.kind == .allowOnce }
    let always = destructive ? nil : options.first { $0.kind == .allowAlways }
    func localizedAllowLabel(_ option: PendingPermission.Option, fallback: String) -> String {
      if option.id == kettuAllowBotMcpOptionId { return String(localized: "Always allow for this Bot") }
      if option.id == kettuAllowSessionOptionId { return String(localized: "Always allow in this session") }
      return fallback
    }
    var answers: [AnswerButtons.Answer] = []
    if let deny { answers.append(.init(id: deny.id, title: String(localized: "Deny"), look: .deny)) }
    let shown = Set([deny?.id, once?.id, always?.id].compactMap(\.self))
    for option in options where !shown.contains(option.id) {
      if destructive && option.kind == .allowAlways { continue }
      let title = localizedAllowLabel(option, fallback: option.name)
      answers.append(.init(id: option.id, title: title, look: option.kind.allows ? .always : .deny))
    }
    if let always {
      answers.append(
        .init(
          id: always.id, title: localizedAllowLabel(always, fallback: String(localized: "Always allow")), look: .always
        ))
    }
    if let once {
      answers.append(
        .init(id: once.id, title: String(localized: "Allow once"), look: destructive ? .destructiveAllow : .allow))
    }
    return answers
  }

  /// What the request is about: the command as typed, or the file, named within the project.
  private var subject: String { PermissionSubject.of(tool, folder: model.folder) }

}

extension View {
  /// Waiting request cards share the unified clean neutral surface without colored border rings or
  /// side stripes; attention is signaled quietly inside card headers and the dock.
  func waitingCard(_ waiting: Bool) -> some View {
    self
  }
}

extension ToolEntry {
  /// What a permission request asks to do, after "wants to".
  var wantsWhat: LocalizedStringKey {
    switch toolKind {
    case .execute: "run a command"
    case .edit: "edit a file"
    case .delete: "delete a file"
    case .move: "move a file"
    case .read: "read a file"
    case .fetch: "fetch a page"
    case .search: "search"
    default: "use a tool"
    }
  }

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
          withAnimation(.snappy(duration: 0.25)) { open.toggle() }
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
      && answer?.details?.note == nil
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
      words = name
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

  private var subject: String? {
    let details = answer?.details
    if details?.questions != nil || tool.planVersion != nil { return nil }
    if let note = details?.note { return note }
    return tool.toolKind == .execute ? tool.rawInput ?? tool.target : tool.target
  }
}
