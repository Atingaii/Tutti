import KettuKit
import SwiftUI

/// One waiting request in the dock at the bottom of a session: what is asked on one line, the
/// question's choices or the plan's modes when it has them, and its answers, the main one a bar
/// across and the others under it. It knows nothing of the session's screen, so Home's cards can
/// show the same request with the same answers.
struct RequestDock: View {
  let request: OpenRequest
  let answerer: RequestAnswerer
  /// The agent that asks, by its name.
  let agentName: String
  /// The computer the session runs on.
  let computer: String
  /// The session's folder, which files are named within.
  var folder: String?
  let drafts: RequestDrafts
  /// Which request this is of how many wait, for the pager.
  var page: (index: Int, count: Int)?
  /// Moves to the request before or after.
  var turnPage: ((Int) -> Void)?
  /// Swaps the dock for the composer, so the answer is a message instead.
  var replyInstead: (() -> Void)?
  /// A saved copy shown offline can't answer; the request may be gone by now.
  var connected = true
  /// The dock of a request that brings its own, such as an MCP server's form; the screen draws it.
  var own: ((OpenRequest) -> AnyView?)?
  @State private var answered = 0

  var body: some View {
    Group {
      switch request {
      case .questions(let tool):
        QuestionDock(
          tool: tool, draft: drafts.questions(tool), answerer: answerer, pager: { pager }, answered: $answered)
      case .plan(let tool):
        PlanDock(
          tool: tool, drafts: drafts, answerer: answerer, agentName: agentName, pager: { pager }, answered: $answered)
      case .sshAccess(let entry):
        SshAccessDock(
          entry: entry, drafts: drafts, answerer: answerer, agentName: agentName, computer: computer,
          trail: { trail }, answered: $answered)
      case .sshExec(let entry):
        SshExecDock(
          entry: entry, drafts: drafts, answerer: answerer, trail: { trail }, answered: $answered)
      case .sshRollout(let entry):
        SshRolloutDock(
          entry: entry, answerer: answerer, trail: { trail }, answered: $answered)
      case .mcpAsk, .publish, .report, .suggestion, .genui, .decision:
        own?(request) ?? AnyView(EmptyView())
      default:
        AnswerDock(waiting: !request.calm) {
          DockHead(icon: icon) {
            headline
          } trail: {
            trail
          }
        } content: {
          content
        } actions: {
          actions
        }
      }
    }
    .disabled(!connected)
    .sensoryFeedback(.success, trigger: answered)
    .gesture(swipe, including: (page?.count ?? 0) > 1 ? .all : .subviews)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text("Request"))
  }

  /// A sideways swipe moves between the requests that wait.
  private var swipe: some Gesture {
    DragGesture(minimumDistance: 24).onEnded { value in
      guard abs(value.translation.width) > abs(value.translation.height) * 1.5 else { return }
      turnPage?(value.translation.width < 0 ? 1 : -1)
    }
  }

  @ViewBuilder private var pager: some View {
    if let page, page.count > 1 {
      DockPager(index: page.index, count: page.count, turn: turnPage)
    }
  }

  private var isDestructivePermission: Bool {
    if case .permission(let tool) = request { return tool.effectivePermissionRisk == .destructive }
    return false
  }

  @ViewBuilder private var trail: some View {
    HStack(spacing: 8) {
      if isDestructivePermission {
        Pill("Destructive", tone: .bad)
      }
      if let page, page.count > 1 {
        pager
      } else if let expiresAt = request.expiresAt {
        DockCountdown(expiresAt: expiresAt, closes: isSettings)
      } else if let replyInstead {
        Button(action: replyInstead) {
          HStack(spacing: 6) {
            Image(icon: .keyboard).font(Typography.icon(16))
            Text("Reply instead")
          }
          .foregroundStyle(Palette.ink2)
          .frame(minHeight: 32)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }
    }
  }

  /// A card that closes on its own when nobody answers, rather than denying.
  private var isSettings: Bool {
    switch request {
    case .settings, .mcpChange, .botChange, .botTargetAccess, .botSshAccess, .routineChange: true
    default: false
    }
  }

  /// What the MCP requests show above their answers; the others need only their head.
  @ViewBuilder private var content: some View {
    switch request {
    case .projectMcp(let entry):
      DockScroll { ProjectSettingsDock(entry: entry, agentName: agentName) }
    case .mcpChange(let entry):
      DockScroll { McpChangeDock(entry: entry, host: answerer.host) }
    case .botChange(let entry):
      DockScroll { BotChangeDock(entry: entry, host: answerer.host) }
    case .botTargetAccess(let entry):
      DockScroll {
        let allowedLevels = BotGrantLevel.upTo(entry.requestedLevel)
        let chosenLevel = drafts.botTargetLevel(for: entry)
        VStack(alignment: .leading, spacing: 6) {
          HStack {
            Text(verbatim: entry.requestedProjectName ?? entry.hostName)
              .font(Typography.scaled(14, .semibold, relativeTo: .callout))
            Spacer()
            if entry.registerProjectOnly {
              BotMiniTag("Register project")
            } else if allowedLevels.count > 1 {
              Menu {
                ForEach(allowedLevels, id: \.self) { lvl in
                  Button {
                    drafts.botTargetLevels[entry.id] = lvl
                  } label: {
                    if chosenLevel == lvl {
                      Label(BotV2Labels.grantLevelTitle(lvl), image: .check)
                    } else {
                      Text(verbatim: BotV2Labels.grantLevelTitle(lvl))
                    }
                  }
                }
              } label: {
                HStack(spacing: 4) {
                  Text(verbatim: BotV2Labels.grantLevelTitle(chosenLevel))
                    .font(Typography.scaled(12, .medium, relativeTo: .caption))
                    .foregroundStyle(Palette.ink)
                  Image(icon: .chevronDown).font(Typography.icon(10, .semibold)).foregroundStyle(Palette.ink3)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Palette.subtle, in: Capsule())
              }
              .menuOrder(.fixed)
            } else {
              BotGrantLevelPill(level: entry.requestedLevel, compact: true)
            }
          }
          if !entry.reason.isEmpty {
            Text(verbatim: entry.reason)
              .font(Typography.scaled(13, relativeTo: .footnote))
              .foregroundStyle(Palette.ink2)
          }
        }
        .padding(.vertical, 4)
      }
    case .botSshAccess(let entry):
      DockScroll {
        VStack(alignment: .leading, spacing: 6) {
          HStack {
            Text(verbatim: entry.alias.isEmpty ? entry.endpoint : entry.alias)
              .font(Typography.scaled(14, .semibold, relativeTo: .callout))
            if entry.production {
              Text("Production")
                .font(Typography.scaled(10.5, .bold, relativeTo: .caption2))
                .foregroundStyle(Palette.danger)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Palette.dangerTint, in: Capsule())
            }
            Spacer()
            BotSshLevelPill(level: entry.level)
          }
          Text(verbatim: entry.endpoint)
            .font(Typography.mono(12, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
          if !entry.reason.isEmpty {
            Text(verbatim: entry.reason)
              .font(Typography.scaled(13, relativeTo: .footnote))
              .foregroundStyle(Palette.ink2)
          }
        }
        .padding(.vertical, 4)
      }
    case .routineChange(let entry):
      DockScroll { RoutineChangeDock(entry: entry, host: answerer.host) }
    case .memory(let entry) where entry.layer == .global:
      HStack {
        Text("Global memory always asks")
          .font(Typography.scaled(11, .medium, relativeTo: .caption2))
          .foregroundStyle(Palette.ink3)
          .padding(.horizontal, 7)
          .padding(.vertical, 2.5)
          .background(Palette.subtle, in: Capsule())
        Spacer(minLength: 0)
      }
      .padding(.top, 2)
    default:
      EmptyView()
    }
  }

  private var icon: ImageResource { request.icon }

  /// What is asked, short enough for one line.
  private var headline: Text { request.headline(computer: computer, folder: folder, mono: 14.5) }

  /// The main answer across, the others under it, and any option of another kind on a row of its
  /// own, so no name is cut.
  @ViewBuilder private var actions: some View {
    let answers = resolvedAnswers
    let main = answers.first { $0.role == .main }
    let others = answers.filter { $0.role == .decline || $0.role == .more }
    let extras = answers.filter { $0.role == .extra }
    VStack(spacing: 8) {
      DockActions {
        if let main { answer(main, kind: .primary) }
      } others: {
        ForEach(others) { answer($0) }
      }
      if !extras.isEmpty {
        HStack(spacing: 8) {
          ForEach(extras) { answer($0) }
        }
      }
    }
  }

  /// Resolves dock answers, honoring any downgraded Bot target access level picked in `drafts`.
  private var resolvedAnswers: [RequestAnswer] {
    if case .botTargetAccess(let e) = request, !e.registerProjectOnly {
      let chosenLevel = drafts.botTargetLevel(for: e)
      let mode: BotHostProjectMode = e.requestedProjectPath == nil ? .allProjects : .selectedProjects
      let paths: [String]? = e.requestedProjectPath.map { [$0] }
      var items: [RequestAnswer] = [
        RequestAnswer(id: "once", title: Text("Just this once"), icon: .check, role: .main) {
          answerer.botTargetAccess(
            e.id, decision: .allowOnce, projectMode: mode, projectPaths: paths, level: chosenLevel)
        },
        RequestAnswer(id: "decline", title: Text("Deny"), icon: .close, role: .decline, tint: Palette.dangerStrong) {
          answerer.botTargetAccess(e.id, decision: .decline)
        },
        RequestAnswer(
          id: "perm",
          title: e.requestedFolder == true ? Text("Add folder to grants") : Text("Add to grants"),
          icon: .checkDouble, role: .more, tint: Palette.ok
        ) {
          answerer.botTargetAccess(
            e.id, decision: .allowPermanent, projectMode: mode, projectPaths: paths, level: chosenLevel)
        },
      ]
      if e.canPromoteLocalFolderToProject {
        items.append(
          RequestAnswer(
            id: "promote", title: Text("Add as project & allow"), icon: .folderAdd, role: .extra,
            tint: Palette.primaryInk
          ) {
            answerer.botTargetAccess(
              e.id, decision: .allowPermanent, projectMode: mode, projectPaths: paths, level: chosenLevel,
              registerProject: true)
          })
      }
      return items
    }
    return request.answers(answerer)
  }

  private func answer(_ item: RequestAnswer, kind: KettuButtonStyle.Kind = .secondary) -> some View {
    let resolvedKind: KettuButtonStyle.Kind =
      item.outlineDanger ? .destructiveOutline : item.destructive ? .danger : kind
    return Button {
      answered += 1
      item.action()
    } label: {
      Label {
        item.title
      } icon: {
        Image(icon: item.icon).foregroundStyle(item.tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.tint))
      }
    }
    .buttonStyle(.dock(resolvedKind))
    .tint(
      resolvedKind == .primary
        ? Palette.primaryInk
        : (resolvedKind == .danger || resolvedKind == .destructiveOutline) ? Palette.danger : Palette.ink)
  }
}

/// What a permission asks about: the command as typed, or the file named within the project.
enum PermissionSubject {
  static func of(_ tool: ToolEntry, folder: String?) -> String {
    switch tool.toolKind {
    case .read, .edit, .delete, .move:
      guard let path = tool.locations.first?.path else { return tool.title }
      // macOS reports /tmp as /private/tmp on one side or the other.
      let unprivate = { (p: String) in p.hasPrefix("/private/") ? String(p.dropFirst(8)) : p }
      let root = unprivate(folder ?? "")
      let file = unprivate(path)
      return !root.isEmpty && file.hasPrefix(root + "/") ? String(file.dropFirst(root.count + 1)) : path
    default:
      return tool.rawInput ?? tool.title
    }
  }
}

/// The dock's first line: an icon, what is asked, and at its end the pager, a countdown or Reply
/// instead.
struct DockHead<Lead: View, Trail: View>: View {
  var icon: ImageResource?
  @ViewBuilder var lead: Lead
  @ViewBuilder var trail: Trail

  var body: some View {
    HStack(spacing: 8) {
      if let icon { Image(icon: icon).font(Typography.icon(16)).foregroundStyle(Palette.ink2) }
      // The lead takes the whole width up to the trail, 8 points from it, before it truncates.
      lead.lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading)
      trail.fixedSize()
    }
    .frame(minHeight: 22)
  }
}

/// "1 of 2" with a dot per request, the current one a short bar; a tap goes to the next.
struct DockPager: View {
  let index: Int
  let count: Int
  var turn: ((Int) -> Void)?

  var body: some View {
    Button {
      turn?(index + 1 < count ? 1 : -(count - 1))
    } label: {
      HStack(spacing: 8) {
        StepDots(count: count, current: index)
        Text("\(index + 1) of \(count)").monospacedDigit()
      }
      .foregroundStyle(Palette.ink3)
      .frame(minHeight: 32)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text("Request \(index + 1) of \(count)"))
    .accessibilityHint(Text("Shows the next request"))
  }
}

/// A dot per step, the current one a short ink bar.
struct StepDots: View {
  let count: Int
  let current: Int
  var given: (Int) -> Bool = { _ in false }

  var body: some View {
    HStack(spacing: 4) {
      ForEach(0..<count, id: \.self) { step in
        Capsule()
          .fill(step == current ? Palette.ink : given(step) ? Palette.ok : Palette.lineStrong)
          .frame(width: step == current ? 14 : 5, height: 5)
      }
    }
    .accessibilityHidden(true)
  }
}

/// The field for a question's answer in the user's own words: white on the control tint, ringed in
/// the control blue; dots for a secret.
struct AnswerField: View {
  @Bindable var draft: QuestionDraft
  var secret = false
  var focused: FocusState<Bool>.Binding

  var body: some View {
    let text = Binding(get: { draft.texts[draft.current] ?? "" }, set: { draft.setText($0) })
    Group {
      if secret {
        SecureField("Your answer", text: text)
      } else {
        TextField("Your answer", text: text, axis: .vertical).lineLimit(1...5)
      }
    }
    .font(Typography.scaled(16, relativeTo: .callout))
    .foregroundStyle(Palette.ink)
    .focused(focused)
    .padding(.horizontal, 12)
    .padding(.vertical, 11)
    .background(Palette.card, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Palette.control, lineWidth: 1.5))
    .padding(3)
    .background(Palette.controlTint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
  }
}

/// "Auto-deny in 1:52" or, for a settings change, "Closes in 9:54", counted down each second.
struct DockCountdown: View {
  /// The host's milliseconds since 1970.
  let expiresAt: Double
  var closes = false

  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { context in
      let left = max(0, Int((expiresAt / 1000 - context.date.timeIntervalSince1970).rounded(.up)))
      let time = Text(verbatim: String(format: "%d:%02d", left / 60, left % 60)).monospacedDigit()
      Group {
        if closes { Text("Closes in \(time)") } else { Text("Auto-deny in \(time)") }
      }
      .foregroundStyle(Palette.ink3)
    }
  }
}

/// An ask's questions in the dock: the current one's choices, Something else… that turns the dock
/// into a field over the keyboard, and Skip or Back beside Next, or Submit on the last.
private struct QuestionDock<Pager: View>: View {
  let tool: ToolEntry
  @Bindable var draft: QuestionDraft
  let answerer: RequestAnswerer
  @ViewBuilder let pager: Pager
  @Binding var answered: Int
  @FocusState private var focused: Bool
  @State private var picked = 0

  private var question: PendingQuestion? {
    draft.questions.indices.contains(draft.current) ? draft.questions[draft.current] : nil
  }

  var body: some View {
    AnswerDock {
      DockHead {
        if draft.writing && question?.secret != true {
          Button {
            withAnimation(.easeOut(duration: 0.2)) { draft.writing = false }
          } label: {
            HStack(spacing: 6) {
              Image(icon: .chevronLeft).font(Typography.icon(14))
              Text("Options")
            }
            .frame(minHeight: 30)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        } else {
          HStack(spacing: 6) {
            // A middle question goes back from here, so its actions keep Skip.
            if draft.current > 0 && !draft.isLast {
              Button {
                go(draft.current - 1)
              } label: {
                Image(icon: .chevronLeft).font(Typography.icon(15))
                  .frame(width: 26, height: 30)
                  .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .accessibilityLabel("Previous question")
            }
            hint
          }
        }
      } trail: {
        HStack(spacing: 10) {
          pager
          if draft.questions.count > 1 {
            StepDots(count: draft.questions.count, current: draft.current) { draft.given($0) }
          }
        }
      }
    } content: {
      if let question {
        VStack(alignment: .leading, spacing: 8) {
          Text(verbatim: question.question)
            .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
            .lineSpacing(2)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
          if draft.writing || question.secret {
            field(question)
          } else {
            options(question)
          }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
      }
    } actions: {
      DockActions(steps: true) {
        Button {
          if draft.isLast { submit() } else { next() }
        } label: {
          if draft.isLast {
            let count = draft.givenCount
            if count == 0 {
              Text("Submit")
            } else {
              Text("Submit \(count) answers")
            }
          } else {
            HStack(spacing: 6) {
              Text("Next")
              Image(icon: .arrowRight)
            }
          }
        }
        .buttonStyle(.dock(.primary))
        .disabled(draft.isLast && draft.givenCount == 0)
      } others: {
        if draft.isLast && draft.current > 0 {
          Button {
            go(draft.current - 1)
          } label: {
            HStack(spacing: 6) {
              Image(icon: .arrowLeft)
              Text("Back")
            }
          }
          .buttonStyle(.dock(.ghost))
        } else {
          Button {
            draft.skip()
            if draft.isLast { submit() } else { next() }
          } label: {
            Text("Skip")
          }
          .buttonStyle(.dock(.ghost))
        }
      }
    }
    .sensoryFeedback(.selection, trigger: picked)
    .onChange(of: draft.writing) { _, writing in focused = writing }
  }

  private var hint: Text {
    if question?.multiSelect == true { return Text("Pick any that apply") }
    if question?.secret == true { return Text("Type your answer") }
    if question?.allowsText == true { return Text("Pick one, or type your own") }
    return Text("Pick one")
  }

  private func options(_ question: PendingQuestion) -> some View {
    ScrollView {
      VStack(spacing: 6) {
        ForEach(Array(question.options.enumerated()), id: \.offset) { offset, choice in
          let selected = draft.choices[draft.current, default: []].contains(offset)
          let (label, recommended) = QuestionDraft.split(choice.label)
          Button {
            draft.toggle(offset)
            picked += 1
          } label: {
            HStack(alignment: .top, spacing: 11) {
              ChoiceMark(multi: question.multiSelect, on: selected).padding(.top, 2)
              VStack(alignment: .leading, spacing: 2) {
                AdaptiveOptionTitle(
                  title: label,
                  showBadge: recommended,
                  font: Typography.scaled(15, relativeTo: .callout),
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
          .buttonStyle(OptionStyle(selected: selected))
          .accessibilityAddTraits(selected ? .isSelected : [])
        }
        if question.allowsText {
          let typed = draft.texts[draft.current] ?? ""
          Button {
            withAnimation(.easeOut(duration: 0.2)) { draft.writing = true }
          } label: {
            HStack(spacing: 11) {
              Image(icon: .edit).font(Typography.icon(17)).foregroundStyle(Palette.ink3)
              Text(typed.isEmpty ? String(localized: "Something else…") : typed)
                .font(Typography.scaled(15, relativeTo: .callout))
                .foregroundStyle(typed.isEmpty ? Palette.faint : Palette.ink)
                .lineLimit(2)
              Spacer(minLength: 0)
            }
          }
          .buttonStyle(OptionStyle(selected: !typed.isEmpty, dashed: typed.isEmpty))
        }
      }
    }
    .scrollBounceBehavior(.basedOnSize)
    .frame(maxHeight: 330)
    .fixedSize(horizontal: false, vertical: true)
  }

  private func field(_ question: PendingQuestion) -> some View {
    AnswerField(draft: draft, secret: question.secret, focused: $focused).onAppear { focused = true }
  }

  private func next() { go(draft.current + 1) }

  private func go(_ step: Int) {
    withAnimation(.easeOut(duration: 0.2)) {
      draft.writing = false
      draft.index = max(0, min(step, draft.questions.count - 1))
    }
  }

  private func submit() {
    guard let requestId = tool.permission?.requestId else { return }
    focused = false
    answered += 1
    answerer.questions(requestId, draft.answers)
  }
}

/// A plan to approve in the dock: the mode to start building in, a line on what it does, Start
/// building, and Keep planning…, which turns the dock into a field for what should change.
private struct PlanDock<Pager: View>: View {
  let tool: ToolEntry
  @Bindable var drafts: RequestDrafts
  let answerer: RequestAnswerer
  let agentName: String
  @ViewBuilder let pager: Pager
  @Binding var answered: Int
  @State private var writing = false
  @FocusState private var focused: Bool

  private var permission: PendingPermission? { tool.permission }
  private var modes: [PendingPermission.Option] { RequestDrafts.buildModes(tool) }
  private var noteOption: PendingPermission.Option? { permission?.options.first { $0.note == true } }
  private var chosen: PendingPermission.Option? { drafts.planMode(tool) }

  private var note: Binding<String> {
    Binding(get: { drafts.planNotes[tool.id] ?? "" }, set: { drafts.planNotes[tool.id] = $0 })
  }

  var body: some View {
    AnswerDock {
      DockHead {
        if writing {
          Button {
            withAnimation(.easeOut(duration: 0.2)) { writing = false }
          } label: {
            HStack(spacing: 6) {
              Image(icon: .chevronLeft).font(Typography.icon(14))
              Text("Start building in")
            }
            .frame(minHeight: 30)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        } else {
          Text("Start building in")
        }
      } trail: {
        pager
      }
    } content: {
      if writing {
        TextField("What should change?", text: note, axis: .vertical)
          .lineLimit(1...5)
          .font(Typography.scaled(16, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
          .focused($focused)
          .padding(.horizontal, 12)
          .padding(.vertical, 11)
          .background(Palette.card, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Palette.control, lineWidth: 1.5)
          )
          .onAppear { focused = true }
      } else if modes.count > 1 {
        VStack(alignment: .leading, spacing: 10) {
          Segmented(
            selection: Binding(get: { chosen?.id ?? "" }, set: { drafts.planModes[tool.id] = $0 }),
            options: modes.map(\.id)
          ) { id in
            let option = modes.first { $0.id == id }
            return Text("\(Image(icon: PlanDock.icon(option))) \(option?.name ?? "")")
          }
          if let description = chosen?.description {
            Text(description).font(Typography.scaled(14, relativeTo: .footnote)).foregroundStyle(Palette.ink2)
              .padding(.horizontal, 6)
          }
        }
      }
    } actions: {
      if writing {
        Button(action: sendFeedback) {
          Label {
            Text("Send feedback")
          } icon: {
            Image(icon: .send)
          }
        }
        .buttonStyle(.dock(.primary))
        .disabled(note.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      } else {
        DockActions {
          Button(action: approve) {
            Label {
              Text("Start building")
            } icon: {
              Image(icon: .check)
            }
          }
          .buttonStyle(.dock(.primary))
          .disabled(chosen == nil)
        } others: {
          if noteOption != nil {
            Button {
              withAnimation(.easeOut(duration: 0.2)) { writing = true }
            } label: {
              Label {
                Text("Keep planning…")
              } icon: {
                Image(icon: .edit)
              }
            }
            .buttonStyle(.dock(.secondary))
          }
        }
      }
    }
  }

  /// The mode's icon, by the host's ids and names.
  static func icon(_ option: PendingPermission.Option?) -> ImageResource {
    let words = "\(option?.id ?? "") \(option?.name ?? "")".lowercased()
    if words.contains("auto") { return .auto }
    if words.contains("accept") || words.contains("edit") { return .fileEdit }
    return .shield
  }

  private func approve() {
    guard let chosen, let requestId = permission?.requestId else { return }
    answered += 1
    answerer.permission(requestId, chosen)
  }

  private func sendFeedback() {
    guard let noteOption, let requestId = permission?.requestId else { return }
    let words = note.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !words.isEmpty else { return }
    focused = false
    answered += 1
    answerer.permission(requestId, noteOption, note: words)
  }
}
