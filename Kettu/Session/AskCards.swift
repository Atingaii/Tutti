import KettuKit
import SwiftUI

/// 会话消息流内的统一提问卡片：将题干、多题步骤切换、选项列表、自定义输入框与跳过/下一步/提交
/// 整合在同一张卡片内，避免后续消息把题干顶走后与底部选项分离，并支持长中文与大字号安全换行。
struct QuestionCard: View {
  let tool: ToolEntry
  let model: SessionModel

  var body: some View {
    QuestionCardBody(tool: tool, draft: model.requestDrafts.questions(tool), model: model)
  }

  /// 拆分 `"选项名 (Recommended)"` 的文本与推荐标记。
  static func split(_ label: String) -> (String, Bool) {
    QuestionDraft.split(label)
  }
}

private struct QuestionCardBody: View {
  let tool: ToolEntry
  @Bindable var draft: QuestionDraft
  let model: SessionModel
  @State private var sent = 0
  @State private var picked = 0
  @FocusState private var writing: Int?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.requestAnswerer) private var envAnswerer

  private var questions: [PendingQuestion] { draft.questions }
  private var connected: Bool { model.host.state.isConnected }
  private var current: Int { draft.current }
  private var isLast: Bool { draft.isLast }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      header
      if questions.count > 1 {
        stepStrip
      }
      if let item = draft.currentQuestion {
        questionBody(item, at: current)
        footer
      }
    }
    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    .requestCard()
    .waitingCard(true)
    .disabled(!connected)
    .sensoryFeedback(.success, trigger: sent)
    .sensoryFeedback(.selection, trigger: picked)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Questions")
  }

  /// 卡片头部：左侧展示提问智能体，多题时右侧展示进度点与题号，窄屏/大字号下自动折行。
  private var header: some View {
    AdaptiveHeaderRow(spacing: 8, stackedSpacing: 6, trailingIndent: 26) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        AgentMark(model.agentId ?? "", size: 18)
        Text("\(Text(verbatim: model.agentName).fontWeight(.semibold)) asks")
          .threadFont(15, relativeTo: .callout)
          .foregroundStyle(Palette.ink)
          .multilineTextAlignment(.leading)
          .fixedSize(horizontal: false, vertical: true)
      }
    } trailing: {
      if questions.count > 1 {
        steps
      }
    }
    .padding(.horizontal, 14)
    .padding(.top, 14)
    .padding(.bottom, questions.count > 1 ? 8 : 10)
  }

  /// 多题进度指示：步点 + 当前题号。
  private var steps: some View {
    HStack(spacing: 8) {
      StepDots(count: questions.count, current: current) { draft.given($0) }
      Text("Question \(current + 1) of \(questions.count)")
        .font(.footnote)
        .foregroundStyle(.secondary)
        .monospacedDigit()
    }
  }

  /// 多题横向可滚动切换条：任意切换题目修改答案，并避免多个长标题撑宽卡片本身。
  private var stepStrip: some View {
    ScrollViewReader { proxy in
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 6) {
          ForEach(questions.indices, id: \.self) { step in
            let active = step == current
            let answered = draft.given(step)
            Button {
              go(to: step)
            } label: {
              HStack(spacing: 5) {
                if answered {
                  Image(icon: .checkCircle)
                    .font(Typography.icon(13))
                    .foregroundStyle(active ? Palette.onFill : Palette.ok)
                    .accessibilityHidden(true)
                }
                Text(verbatim: draft.stepTitle(at: step))
                  .font(Typography.scaled(13, .medium, relativeTo: .footnote))
                  .lineLimit(1)
              }
              .foregroundStyle(active ? Palette.onFill : answered ? Palette.ink : Palette.ink2)
              .padding(.horizontal, 10)
              .padding(.vertical, 6)
              .background(active ? Palette.inkFill : Palette.subtle, in: Capsule())
              .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .id(step)
            .accessibilityAddTraits(active ? .isSelected : [])
          }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
      }
      .onChange(of: current) { _, target in
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
          proxy.scrollTo(target, anchor: .center)
        }
      }
    }
  }

  /// 当前题目的完整主体：辅助分组名（单题）、完整题干、作答提示、选项列表与自定义输入框。
  private func questionBody(_ item: PendingQuestion, at step: Int) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      if questions.count == 1, let note = draft.headerNote(at: step) {
        Text(verbatim: note)
          .threadFont(12.5, .medium, relativeTo: .caption)
          .foregroundStyle(Palette.ink3)
          .multilineTextAlignment(.leading)
          .fixedSize(horizontal: false, vertical: true)
          .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
      }
      Text(verbatim: item.question)
        .threadFont(16, .medium, relativeTo: .callout)
        .foregroundStyle(Palette.ink)
        .lineSpacing(3)
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
      hint(for: item)
        .threadFont(13, relativeTo: .footnote)
        .foregroundStyle(Palette.ink3)
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 2)
      if !item.secret && !item.options.isEmpty {
        VStack(alignment: .leading, spacing: 6) {
          ForEach(Array(item.options.enumerated()), id: \.offset) { offset, choice in
            choiceRow(question: step, multi: item.multiSelect, offset: offset, choice: choice)
          }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
      }
      if item.allowsText || item.secret || item.options.isEmpty {
        otherField(question: step, item: item)
      }
    }
    .padding(.horizontal, 14)
    .padding(.bottom, 12)
    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
  }

  private func hint(for item: PendingQuestion) -> Text {
    if item.secret || item.options.isEmpty { return Text("Type your answer") }
    if item.multiSelect { return Text("Pick any that apply") }
    if item.allowsText { return Text("Pick one, or type your own") }
    return Text("Pick one")
  }

  private func choiceRow(question: Int, multi: Bool, offset: Int, choice: PendingQuestion.Choice) -> some View {
    let selected = draft.choices[question, default: []].contains(offset)
    let (label, recommended) = QuestionDraft.split(choice.label)
    return Button {
      writing = nil
      draft.toggle(offset, at: question)
      picked += 1
    } label: {
      HStack(alignment: .top, spacing: 10) {
        ChoiceMark(multi: multi, on: selected).padding(.top, 2)
        VStack(alignment: .leading, spacing: 3) {
          AdaptiveOptionTitle(
            title: label,
            showBadge: recommended,
            font: Typography.scaled(15, selected ? .medium : .regular, relativeTo: .callout),
            color: Palette.ink
          ) {
            Pill(Text("Recommended"), tone: .fox)
          }
          if let description = choice.description, !description.isEmpty {
            Text(verbatim: description)
              .font(Typography.scaled(13, relativeTo: .footnote))
              .foregroundStyle(Palette.ink2)
              .multilineTextAlignment(.leading)
              .fixedSize(horizontal: false, vertical: true)
              .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
          }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
      }
      .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }
    .buttonStyle(OptionStyle(selected: selected, compact: true))
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  /// 自定义回答输入行：与选项共处同一卡片内，长文本自动多行折行，输入即选中自定义答案。
  private func otherField(question: Int, item: PendingQuestion) -> some View {
    let binding = Binding(
      get: { draft.texts[question] ?? "" },
      set: { draft.setText($0, at: question) })
    let filled = !(draft.texts[question] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    let active = filled || writing == question
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    return HStack(alignment: .top, spacing: 10) {
      if !item.secret && !item.options.isEmpty {
        ChoiceMark(multi: item.multiSelect, on: filled).padding(.top, 2)
      }
      Group {
        if item.secret {
          SecureField("Your answer", text: binding)
        } else {
          TextField(item.options.isEmpty ? "Your answer" : "Something else", text: binding, axis: .vertical)
            .lineLimit(1...6)
        }
      }
      .font(Typography.scaled(15, relativeTo: .callout))
      .foregroundStyle(Palette.ink)
      .focused($writing, equals: question)
      .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }
    .padding(.horizontal, 11)
    .padding(.vertical, 10)
    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    .background(active ? Palette.controlTint : item.options.isEmpty ? Palette.card : .clear, in: shape)
    .overlay {
      if active {
        shape.strokeBorder(Palette.control, lineWidth: 1.5)
      } else if item.options.isEmpty || item.secret {
        shape.strokeBorder(Palette.lineStrong, lineWidth: 0.5)
      } else {
        shape.strokeBorder(Palette.lineStrong, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
      }
    }
    .contentShape(shape)
    .onTapGesture { writing = question }
  }

  /// 卡片底部操作栏：宽裕时并排、窄屏或大字号自动切换竖排；仅最后一题显示提交。
  private var footer: some View {
    VStack(spacing: 0) {
      CardRule()
      AdaptiveActionRow(spacing: 8) {
        Button {
          skip(current)
        } label: {
          AnswerLabel(title: Text("Skip"), icon: .redo, color: Palette.ink3)
        }
        .buttonStyle(RequestButtonStyle(fill: true))
      } primary: {
        Button {
          if isLast { submit() } else { go(to: current + 1) }
        } label: {
          AnswerLabel(title: primaryTitle, icon: isLast ? .check : .arrowRight)
        }
        .buttonStyle(RequestButtonStyle(primary: true, fill: true))
        .disabled(isLast && !draft.anyGiven)
        .accessibilityHint(isLast && questions.count > 1 ? Text("Sends every answer together") : Text(verbatim: ""))
      }
      .padding(12)
    }
  }

  private var primaryTitle: Text {
    guard isLast else { return Text("Next") }
    if questions.count > 1 && draft.givenCount > 0 {
      return Text("Submit \(draft.givenCount) answers")
    }
    return Text("Submit")
  }

  private func go(to step: Int) {
    writing = nil
    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
      draft.go(to: step)
    }
  }

  private func skip(_ question: Int) {
    draft.skip(question)
    if isLast { submit() } else { go(to: question + 1) }
  }

  /// 将所有已作答题目一次性提交给主机；若全部跳过则发送空列表。
  private func submit() {
    guard let requestId = tool.permission?.requestId else { return }
    writing = nil
    sent += 1
    if let envAnswerer {
      envAnswerer.questions(requestId, draft.answers)
    } else {
      model.answer(requestId: requestId, answers: draft.answers)
    }
  }
}

/// A plan to approve: the plan as a sheet of paper, the modes to start building in stacked with
/// their lines, Keep planning with what should change, and the button with a line that says what
/// it will do.
struct PlanApprovalCard: View {
  let tool: ToolEntry
  let model: SessionModel
  @State private var picked: String?
  @State private var note = ""
  @State private var full = false
  @State private var sent = 0
  @State private var copied = false
  @State private var paperHeight: CGFloat = 0
  /// A plan that revises one sent back shows what changed first, as on the desktop.
  @State private var showsPlan = false
  @FocusState private var writing: Bool
  @Environment(\.answersInDock) private var answersInDock
  @Environment(\.requestAnswerer) private var envAnswerer

  private static let paperLimit: CGFloat = 274

  /// The plan it revises, when it changed.
  private var previous: String? {
    guard let plan = permission?.plan, let previous = plan.previous, previous != plan.markdown else { return nil }
    return previous
  }

  private var permission: PendingPermission? { tool.permission }
  /// Full access is never offered from a plan.
  private var modes: [PendingPermission.Option] {
    (permission?.options ?? []).filter { option in
      let words = "\(option.id) \(option.name)".lowercased()
      return option.note != true && !words.contains("bypass") && !words.contains("full access")
    }
  }
  private var noteOption: PendingPermission.Option? { permission?.options.first { $0.note == true } }
  private var keepsPlanning: Bool { !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && noteOption != nil }
  private var chosen: PendingPermission.Option? {
    if keepsPlanning { return noteOption }
    return modes.first { $0.id == picked } ?? modes.first { $0.preferred == true } ?? modes.first
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 10) {
        RequestHeading(
          agentId: model.agentId ?? "",
          text: Text(
            "\(Text(verbatim: model.agentName).fontWeight(.semibold)) wants to \(Text("start this plan").fontWeight(.semibold))"
          )
        ) {
          if let version = tool.planVersion, version > 1 {
            Text("Plan \(version)").font(.footnote).foregroundStyle(.secondary).fixedSize()
          }
        }
        if let plan = permission?.plan {
          if previous != nil {
            Segmented(selection: $showsPlan, options: [true, false], small: true) {
              $0 ? Text("Plan") : Text("Changes")
            }
            .accessibilityLabel(Text("Show"))
          }
          if let previous, !showsPlan {
            PlanChanges(lines: PlanDiff.lines(from: previous, to: plan.markdown))
              .padding(.horizontal, 2)
              .padding(.bottom, 2)
          } else {
            paper(plan.markdown).padding(.horizontal, 2).padding(.bottom, 2)
          }
        }
        if !modes.isEmpty && !answersInDock {
          VStack(spacing: 4) {
            ForEach(modes) { option in modeRow(option) }
            if noteOption != nil { feedbackField }
          }
        }
      }
      .padding(12)
      if !answersInDock { footer }
    }
    .requestCard()
    .waitingCard(answersInDock)
    .disabled(!model.host.state.isConnected)
    .sensoryFeedback(.success, trigger: sent)
    .sheet(isPresented: $full) {
      if let plan = permission?.plan {
        FullPlanPage(markdown: plan.markdown, title: heading, subtitle: model.session?.title)
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Plan to approve")
  }

  private var footer: some View {
    VStack(spacing: 0) {
      CardRule()
      HStack(spacing: 10) {
        Text(chosen.map(footnote) ?? "")
          .threadFont(12.5, relativeTo: .footnote)
          .foregroundStyle(.secondary)
          .lineLimit(2)
          .frame(maxWidth: .infinity, alignment: .leading)
        Button(action: send) {
          AnswerLabel(title: keepsPlanning ? Text("Send feedback") : Text("Approve plan"), icon: .check)
        }
        .buttonStyle(RequestButtonStyle(kind: keepsPlanning ? .primary : .allow, fill: false))
        .disabled(chosen == nil)
      }
      .padding(.leading, 12)
      .padding([.trailing, .vertical], 10)
    }
  }

  private var heading: String {
    if let version = tool.planVersion, version > 1 { return String(localized: "Plan, version \(version)") }
    return String(localized: "Plan")
  }

  /// The plan as a sheet of paper lying on the card, over another a little askew; a long one is
  /// cut off where Show full plan goes on.
  private func paper(_ markdown: String) -> some View {
    let long = paperHeight > Self.paperLimit
    let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
    return MarkdownText(markdown: markdown, font: .footnote, serifTitle: true)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 14)
      .padding(.top, 13)
      .padding(.bottom, long ? 0 : 13)
      .onGeometryChange(for: CGFloat.self) {
        $0.size.height
      } action: {
        paperHeight = $0
      }
      .frame(maxWidth: .infinity, maxHeight: long ? Self.paperLimit : nil, alignment: .topLeading)
      .background(Palette.planPaper)
      .overlay(alignment: .bottom) {
        if long {
          LinearGradient(
            colors: [Palette.planPaper.opacity(0), Palette.planPaper, Palette.planPaper], startPoint: .top,
            endPoint: .bottom
          )
          .frame(height: 42)
          .allowsHitTesting(false)
        }
      }
      .clipShape(shape)
      .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.5))
      .shadow(color: .black.opacity(0.1), radius: 5, y: 2)
      .background {
        shape.fill(Palette.planPaper)
          .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.5))
          .rotationEffect(.degrees(-1.1))
          .offset(y: 2)
      }
      .overlay(alignment: .bottom) {
        Button {
          full = true
        } label: {
          HStack(spacing: 4) {
            Text("Show full plan").fontWeight(.medium)
            Image(icon: .chevronRight).font(Typography.icon(13))
          }
          .font(.system(size: 13))
          .foregroundStyle(Palette.control)
          .padding(.horizontal, 12)
          .padding(.bottom, 9)
          .padding(.top, 8)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(long ? 1 : 0)
        .accessibilityHidden(!long)
      }
      .overlay(alignment: .topTrailing) {
        Button {
          UIPasteboard.general.string = markdown
          copied = true
        } label: {
          Image(icon: copied ? .check : .copy)
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(width: 34, height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(copied ? "Copied" : "Copy the plan")
        .sensoryFeedback(.selection, trigger: copied)
      }
      .contentShape(shape)
      .onTapGesture { full = true }
      .accessibilityAction(named: Text("Open the plan")) { full = true }
  }

  /// A mode to start building in: its radio circle, its name and one line on what it does.
  private func modeRow(_ option: PendingPermission.Option) -> some View {
    let selected = !keepsPlanning && chosen?.id == option.id
    return Button {
      picked = option.id
      note = ""
      writing = false
    } label: {
      HStack(spacing: 9) {
        ChoiceMark(on: selected)
        Text(VisibleText.marked(option.name))
          .threadFont(14.5, selected ? .medium : .regular, relativeTo: .subheadline)
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
          .layoutPriority(1)
        if let description = option.description {
          Text(description).threadFont(12.5, relativeTo: .footnote).foregroundStyle(.secondary).lineLimit(1)
        }
        Spacer(minLength: 0)
      }
      .padding(.vertical, -2)
    }
    .buttonStyle(ChoiceStyle(selected: selected))
    .sensoryFeedback(.selection, trigger: selected)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private var feedbackField: some View {
    HStack(spacing: 9) {
      ChoiceMark(on: keepsPlanning)
      TextField("Keep planning: say what to change", text: $note, axis: .vertical)
        .threadFont(14.5, relativeTo: .subheadline)
        .foregroundStyle(Palette.ink)
        .focused($writing)
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 7)
    .choiceGround(selected: keepsPlanning, dashed: true)
    .contentShape(Rectangle())
    .onTapGesture { writing = true }
  }

  /// What the button does: switches to a mode, or keeps planning with the note.
  private func footnote(_ option: PendingPermission.Option) -> String {
    option.note == true
      ? String(localized: "\(model.agentName) stays in plan mode with your feedback.")
      : String(localized: "\(model.agentName) leaves plan mode and starts in \(VisibleText.marked(option.name)).")
  }

  private func send() {
    guard let chosen, let requestId = permission?.requestId else { return }
    writing = false
    sent += 1
    let trimmedNote = chosen.note == true ? note.trimmingCharacters(in: .whitespacesAndNewlines) : nil
    if let envAnswerer {
      envAnswerer.permission(requestId, chosen, note: trimmedNote)
    } else {
      model.answer(requestId: requestId, optionId: chosen.id, allows: chosen.kind.allows, note: trimmedNote)
    }
  }
}

/// What changed since the plan sent back: removed lines struck through on red, added ones on
/// green, and each run of unchanged lines folded into a count.
private struct PlanChanges: View {
  let lines: [PlanLine]

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
    VStack(alignment: .leading, spacing: 3) {
      Text("What changed since the last version.")
        .threadFont(12.5, relativeTo: .caption)
        .foregroundStyle(Palette.ink3)
        .padding(.bottom, 4)
      ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
        switch line {
        case .same(let count):
          Text("\(count) lines unchanged")
            .threadFont(12.5, relativeTo: .caption)
            .foregroundStyle(Palette.ink3)
            .padding(.leading, 22)
            .padding(.vertical, 2)
        case .removed(let text):
          row("−", text: text, ground: Palette.diffDel, mark: Palette.dangerStrong, strike: true)
        case .added(let text):
          row("+", text: text, ground: Palette.diffAdd, mark: Palette.ok, strike: false)
        }
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Palette.card, in: shape)
    .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.5))
    .accessibilityElement(children: .contain)
  }

  private func row(_ sign: String, text: String, ground: Color, mark color: Color, strike: Bool) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Text(verbatim: sign).font(.system(size: 13, weight: .semibold)).foregroundStyle(color).frame(width: 10)
        .accessibilityLabel(strike ? Text("Removed") : Text("Added"))
      Text(verbatim: text)
        .threadFont(14, relativeTo: .subheadline)
        .foregroundStyle(strike ? Palette.ink2 : Palette.ink)
        .strikethrough(strike, color: Palette.ink3)
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 6)
    .padding(.vertical, 4)
    .background(ground, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
  }
}
