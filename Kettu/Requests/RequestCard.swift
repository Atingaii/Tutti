import KettuKit
import SwiftUI

/// A waiting request open to answer, the same wherever it shows: what it asks for on a card with
/// its risk, then what stops it on the left, what lets it happen on the right, and the wider
/// answers under them. A question, a plan and a decision keep forms of their own in its place. It
/// gives the session dock's answers through the same answerer and drafts.
struct RequestCard: View {
  let request: OpenRequest
  let answerer: RequestAnswerer
  /// The computer the session runs on.
  let computer: String
  /// The session's folder, which files are named within.
  var folder: String?
  let drafts: RequestDrafts
  /// A saved copy shown offline can't answer.
  var connected = true
  /// Why the last answer given here failed.
  var failure: String?
  /// The page offers a way into the session itself, so a request answered only there draws no
  /// button for it.
  var openBelow = false
  /// Opens the session, for what is read or answered there: the whole plan, an MCP server's form,
  /// a publish or a problem report.
  let open: () -> Void
  @State private var answered = 0
  @State private var gate = AskGate()

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      card
      if let failure {
        Banner(tone: .bad, icon: .alert) { Text(verbatim: failure).fixedSize(horizontal: false, vertical: true) }
          .transition(.opacity)
      }
    }
    .animation(.easeOut(duration: 0.2), value: failure)
    .holdsNewAnswers()
    .disabled(!connected)
    .sensoryFeedback(.success, trigger: answered)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text("Request"))
  }

  /// Opens a folded command over SSH in place of running it.
  private func showsFirst() -> Bool {
    if case .sshExec = request { return gate.openFirst() }
    return false
  }

  @ViewBuilder private var card: some View {
    switch request {
    case .questions(let tool):
      CardQuestion(tool: tool, draft: drafts.questions(tool), answerer: answerer, answered: $answered)
    case .plan(let tool):
      CardPlan(tool: tool, drafts: drafts, answerer: answerer, open: open, answered: $answered)
    case .decision(let entry):
      CardDecision(entry: entry, drafts: drafts, answerer: answerer, answered: $answered)
    case .mcpAsk, .publish, .report, .suggestion, .genui:
      VStack(spacing: 14) {
        AskCard(icon: request.icon, title: request.headline(computer: computer, folder: folder, mono: 14))
        if !openBelow { OpenCapsule(title: Text("Open session"), action: open) }
      }
    default:
      VStack(spacing: 14) {
        RequestAsk(
          request: request, host: answerer.host, computer: computer, folder: folder, gate: $gate, drafts: drafts)
        RequestAnswers(
          answers: request.answers(answerer, drafts: drafts), askedEveryTime: request.asksEveryTime,
          given: { answered += 1 }, open: request.isMissing ? open : nil, showsFirst: showsFirst)
      }
    }
  }
}

/// The way into a session or a run for what is only answered there.
struct OpenCapsule: View {
  let title: Text
  var icon: ImageResource = .external
  let action: () -> Void

  var body: some View {
    Button(action: action) { AnswerTitle(title: title, icon: icon) }
      .buttonStyle(AnswerCapsule(tone: .plain))
  }
}

extension OpenRequest {
  /// How dangerous it is: a permission as its host says, a command over SSH by its own flag, and
  /// what deletes something for good.
  var risk: PermissionRisk {
    switch self {
    case .permission(let tool): tool.effectivePermissionRisk
    case .sshExec(let e): e.isHighRisk || e.hasProduction ? .risky : .safe
    case .botChange(let e): e.action == .delete ? .destructive : .safe
    case .routineChange(let e): e.action == .delete ? .destructive : .safe
    default: .safe
    }
  }

  /// The computer did not send what it asks for, so it is allowed only on its own card.
  var isMissing: Bool {
    if case .permission(let tool) = self { return AskedSubject(tool).isMissing }
    return false
  }

  /// A permission that offers nothing wider than this one time, because of what it destroys.
  var asksEveryTime: Bool {
    if case .permission(let tool) = self { return tool.effectivePermissionRisk == .destructive }
    return false
  }
}

/// What a request asks for, without its answers: the card alone, as the thread shows it over the
/// dock that answers it.
struct RequestAsk: View {
  let request: OpenRequest
  let host: HostModel
  let computer: String
  var folder: String?
  /// For the command a card's own answers run.
  var gate: Binding<AskGate>?
  let drafts: RequestDrafts
  @State private var wholeDiff: WholeDiff?
  /// The room for a changed file's path, and what it takes uncut.
  @State private var pathRoom: CGFloat = 0
  @State private var pathWidth: CGFloat = .infinity

  private struct WholeDiff: Identifiable {
    let id: String
    let title: Text
    let files: [ToolEntry.FileDiff]
  }

  var body: some View {
    AskCard(icon: icon, title: title, risk: request.risk, service: request.service) { content }
      .drawer(item: $wholeDiff) { diff in
        VStack(spacing: 0) {
          DrawerBar(title: diff.title)
          ScrollView {
            VStack(alignment: .leading, spacing: 14) {
              ForEach(diff.files) { file in
                if diff.files.count > 1 {
                  Text(verbatim: VisibleText.marked(file.name))
                    .font(Typography.mono(13, relativeTo: .footnote)).foregroundStyle(Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .accessibilityAddTraits(.isHeader)
                }
                ForEach(Array(file.segments.enumerated()), id: \.offset) { _, segment in
                  CompactDiff(segments: [segment], inset: 12)
                }
              }
            }
            .padding(.vertical, 8)
          }
        }
        .drawerHeight(.full, fill: Palette.panel)
      }
  }

  private var icon: ImageResource {
    switch request {
    case .permission(let tool): PermissionWords.of(tool, folder: folder).icon
    case .botTargetAccess(let e) where e.handoff == nil:
      e.registerProjectOnly ? .folderAdd : drafts.botTargetLevel(for: e) == .read ? .eye : .edit
    default: request.icon
    }
  }

  private var title: Text {
    switch request {
    case .permission(let tool): return PermissionWords.of(tool, folder: folder).title
    case .botTargetAccess(let e) where !e.registerProjectOnly && e.handoff == nil:
      let place = e.requestedProjectName ?? e.hostName
      return switch drafts.botTargetLevel(for: e) {
      case .read: Text("Read files in \(place)")
      case .write: Text("Change files in \(place)")
      case .commands: Text("Change files and run commands in \(place)")
      case .full: Text("Do anything in \(place)")
      }
    case .sshExec(let e):
      return e.targets.count == 1
        ? Text("Run a command on \(serverName(e.targets[0]))") : Text("Run a command on \(e.targets.count) servers")
    default: return request.headline(computer: computer, folder: folder, mono: 14)
    }
  }

  private func serverName(_ target: SshEntryTarget) -> String {
    target.alias.isEmpty ? target.endpoint : target.alias
  }

  @ViewBuilder private var content: some View {
    switch request {
    case .permission(let tool): permission(tool)
    case .settings(let e):
      AskRows {
        ForEach(Array(e.items.enumerated()), id: \.offset) { _, item in
          HStack(spacing: 8) {
            Text(verbatim: item.name).foregroundStyle(Palette.ink2).lineLimit(1)
            Spacer(minLength: 6)
            Text(verbatim: item.from.text).strikethrough(color: Palette.faint).foregroundStyle(Palette.faint)
              .lineLimit(1)
            Image(icon: .arrowRight).font(Typography.icon(13)).foregroundStyle(Palette.ink3)
            Text(verbatim: item.to.text).fontWeight(.medium).foregroundStyle(Palette.ink).lineLimit(1)
          }
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(Text("\(item.name), from \(item.from.text) to \(item.to.text)"))
        }
      }
    case .surface(let e):
      if let upload = e.browserUpload, !upload.files.isEmpty {
        AskRows {
          ForEach(Array(upload.files.prefix(5).enumerated()), id: \.offset) { _, file in
            HStack(spacing: 8) {
              Text(verbatim: file.name).font(Typography.mono(13, relativeTo: .footnote)).foregroundStyle(Palette.ink)
                .lineLimit(1).truncationMode(.middle)
              Spacer(minLength: 6)
              Text(verbatim: ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file))
                .font(Typography.facts).foregroundStyle(Palette.ink3)
            }
          }
        }
      }
      AskFact(icon: .message, text: e.reason, quiet: true)
    case .device:
      EmptyView()
    case .projectMcp(let e):
      AskRows {
        ForEach(Array(e.servers.enumerated()), id: \.offset) { _, server in
          target(server.name, server.target)
        }
        ForEach(Array((e.items ?? []).enumerated()), id: \.offset) { _, item in
          HStack(spacing: 8) {
            item.kind.label.foregroundStyle(Palette.ink2).lineLimit(1).layoutPriority(1)
            Spacer(minLength: 6)
            Text(verbatim: item.target).font(Typography.mono(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
              .lineLimit(1).truncationMode(.middle)
          }
        }
      }
    case .mcpChange(let e):
      AskRows {
        if let server = e.server { target(server.title, server.target) }
        ForEach(Array(e.items.enumerated()), id: \.offset) { _, item in
          HStack(spacing: 8) {
            Text(verbatim: item.title).fontWeight(.medium).foregroundStyle(Palette.ink).lineLimit(1)
            Spacer(minLength: 6)
            McpTargetWords(target: item.target, host: host).foregroundStyle(Palette.ink3).lineLimit(1)
            Image(icon: .arrowRight).font(Typography.icon(13)).foregroundStyle(Palette.ink3)
            Text(item.to ? "On" : "Off").fontWeight(.medium).foregroundStyle(Palette.ink)
          }
        }
      }
    case .extensionChange(let e):
      AskRows {
        if let install = e.install { target(install.title, install.sourceLabel) }
        ForEach(Array(e.items.enumerated()), id: \.offset) { _, item in
          HStack(spacing: 8) {
            Text(verbatim: item.title).fontWeight(.medium).foregroundStyle(Palette.ink).lineLimit(1)
            Spacer(minLength: 6)
            item.kind.name.foregroundStyle(Palette.ink3).lineLimit(1)
            Image(icon: .arrowRight).font(Typography.icon(13)).foregroundStyle(Palette.ink3)
            item.to.text.fontWeight(.medium).foregroundStyle(Palette.ink).lineLimit(1)
          }
        }
      }
    case .botChange(let e):
      if !e.bot.description.isEmpty { AskFact(icon: .bot, text: Text(verbatim: e.bot.description), lines: 3) }
      if e.action == .delete { AskFact(icon: .alert, text: Text("It can’t be undone")) }
    case .botTargetAccess(let e):
      if let handoff = e.handoff {
        BotHandoffWords(handoff: handoff).padding(.top, 10)
      } else {
        botTarget(e)
      }
    case .botSshAccess(let e):
      AskCode(text: e.endpoint)
      AskFact(icon: .server, text: Text(verbatim: BotV2Labels.sshLevelTitle(e.level)))
      if e.production { AskFact(icon: .alert, text: Text("A production server")) }
      reason(e.reason)
    case .sshAccess(let e):
      AskFact(icon: .server, text: Text(verbatim: SshSessionCopy.levelLabel(e.requestedLevel)))
      if e.hasProduction { AskFact(icon: .alert, text: Text("A production server")) }
      reason(e.reason)
    case .sshExec(let e):
      AskCode(text: e.command, gate: gate)
      if let cwd = e.cwd, !cwd.isEmpty { AskFact(icon: .folder, text: Text(verbatim: cwd), lines: 1, quiet: true) }
      if e.hasProduction { AskFact(icon: .alert, text: Text("A production server")) }
      if e.fullAccessOverride {
        AskFact(icon: .shield, text: Text("Asked even in Full access"), quiet: true)
      }
    case .sshRollout(let e): rollout(e)
    case .routineChange(let e): routine(e)
    case .projectHooks(let e):
      AskRows {
        ForEach(Array(e.hooks.enumerated()), id: \.offset) { _, hook in target(hook.event, hook.target) }
      }
    case .memory(let e):
      if let body = e.draft?.body, !body.isEmpty {
        AskFact(icon: .brain, text: Text(verbatim: body), lines: 4)
      }
      if e.layer == .global { AskFact(icon: .alertCircle, text: Text("Global memory always asks")) }
    case .control(let e):
      reason(e.reason)
    case .hostRequest(let e):
      if case .computerSetup = e.subject {
        AskFact(icon: .laptop, text: Text("It is set up on \(computer) itself."))
      }
    case .fileAccess(let e): fileAccess(e)
    case .questions, .plan, .decision, .mcpAsk, .publish, .report, .suggestion, .genui:
      EmptyView()
    }
  }

  // MARK: Kinds

  @ViewBuilder private func permission(_ tool: ToolEntry) -> some View {
    let words = PermissionWords.of(tool, folder: folder)
    let subject = AskedSubject(tool, folder: folder)
    let risk = request.risk
    if let diff = tool.firstDiff {
      let path = VisibleText.marked(subject.line)
      let counts = tool.diffCounts
      Button {
        let files = tool.fileDiffs(folder: folder)
        wholeDiff = WholeDiff(
          id: tool.id,
          title: files.count > 1 ? Text("\(files.count) files") : Text(verbatim: FilePath.name(path)), files: files)
      } label: {
        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 7) {
            Text(verbatim: path).font(Typography.mono(13, relativeTo: .footnote)).foregroundStyle(Palette.ink2)
              .lineLimit(1).truncationMode(.head)
              .onGeometryChange(for: CGFloat.self, of: \.size.width) { pathRoom = $0 }
              .background(alignment: .leading) {
                Text(verbatim: path).font(Typography.mono(13, relativeTo: .footnote)).fixedSize()
                  .onGeometryChange(for: CGFloat.self, of: \.size.width) { pathWidth = $0 }
                  .hidden()
                  .accessibilityHidden(true)
              }
            LineCounts(added: counts.added, removed: counts.removed, size: 13)
            Spacer(minLength: 0)
            Image(icon: .chevronRight).font(Typography.icon(12)).foregroundStyle(Palette.faint)
          }
          .padding(.leading, 26)
          CompactDiff(diff: diff, inset: 10)
            .frame(maxHeight: 132, alignment: .top)
            .clipped()
            .background(Palette.card)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
        }
        .padding(.top, 7)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text(verbatim: path))
      .accessibilityHint(Text("Show full diff"))
      // The card names the first file alone, and cuts the start of a long path.
      .background(
        AskedSpot(
          requestId: tool.permission?.requestId,
          whole: subject.text.map(VisibleText.marked) == path && pathWidth <= pathRoom + 0.5))
    } else {
      AskSubject(subject: subject, requestId: tool.permission?.requestId)
    }
    if risk != .safe, let truth = words.truth { AskFact(icon: truth.icon, text: truth.text) }
    if let why = subject.reason {
      AskFact(icon: risk == .safe ? .shield : .alert, text: Text("Why it asks: \(why)"), lines: 4)
    }
    AgentWords(words: subject.agentWords)
  }

  /// The agent's own reason, never in the color of the risk.
  @ViewBuilder private func reason(_ text: String) -> some View {
    if !text.isEmpty { AgentWords(words: [text]) }
  }

  @ViewBuilder private func botTarget(_ e: BotTargetAccessEntry) -> some View {
    let levels = BotGrantLevel.upTo(e.requestedLevel)
    AskFact(icon: .server, text: Text("On \(e.hostName)"))
    reason(e.reason)
    if !e.registerProjectOnly, levels.count > 1 {
      PopButton {
        levels.map { level in
          .row(BotV2Labels.grantLevelTitle(level), on: level == drafts.botTargetLevel(for: e)) {
            drafts.botTargetLevels[e.id] = level
          }
        }
      } label: {
        HStack(spacing: 5) {
          Text("Allow up to")
          Text(verbatim: BotV2Labels.grantLevelTitle(drafts.botTargetLevel(for: e))).fontWeight(.medium)
            .foregroundStyle(Palette.ink)
          Image(icon: .chevronDown).font(Typography.icon(11)).foregroundStyle(Palette.faint)
        }
        .font(Typography.facts)
        .foregroundStyle(Palette.ink3)
        .padding(.leading, 26)
        .frame(minHeight: 36)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .padding(.bottom, -8)
    }
  }

  @ViewBuilder private func rollout(_ e: SshExecEntry) -> some View {
    let canary = e.canaryResult
    let code = canary?.exitCode.map(String.init) ?? "?"
    let time = String(Int((canary?.durationMs ?? 0).rounded()))
    AskFact(
      icon: e.canaryFailed ? .alert : .checkCircle,
      text: Text("exit \(code) · \(time) ms · \(e.remainingAfterCanary) remaining"))
    let output = canary?.error.flatMap { $0.isEmpty ? nil : $0 } ?? SshSessionCopy.nodeOutputPreview(canary)
    if !output.isEmpty { AskCode(text: output, marks: false, lines: 4) }
  }

  @ViewBuilder private func routine(_ e: RoutineChangeEntry) -> some View {
    if e.action != .run {
      AskFact(icon: .clock, text: Text(verbatim: RoutineFormat.words(e.routine.schedule, short: true)))
    }
    if e.action == .create || (e.action == .update && e.before?.prompt != e.routine.prompt) {
      if !e.routine.prompt.isEmpty {
        AskFact(icon: .message, text: Text(verbatim: e.routine.prompt), lines: 3)
      }
    }
    if e.action == .delete {
      if let sessions = e.sessions, sessions > 0 {
        AskFact(icon: .sessions, text: Text("Its \(sessions) run sessions are deleted with it."))
      }
      AskFact(icon: .alert, text: Text("It can’t be undone"))
    }
  }

  @ViewBuilder private func fileAccess(_ e: FileAccessEntry) -> some View {
    let home = FileAccessPathClassifier.inferHomeDir(from: e.paths)
    let shown = e.paths.prefix(3).map {
      FileAccessPathClassifier.describeFileAccessPath(
        $0, homeDir: home, isDirectoryHint: e.hasDirectory && e.paths.count == 1 ? true : nil)
    }
    VStack(alignment: .leading, spacing: 6) {
      ForEach(Array(shown.enumerated()), id: \.offset) { _, info in FileAccessPathRow(info: info) }
      if e.paths.count > 3 {
        Text("and \(e.paths.count - 3) more").font(Typography.facts).foregroundStyle(Palette.ink3)
      }
    }
    .padding(.top, 8)
    AskFact(icon: .laptop, text: Text("Finish this on \(computer): macOS asks there."))
  }

  private func target(_ name: String, _ target: String) -> some View {
    HStack(spacing: 8) {
      Text(verbatim: name).fontWeight(.medium).foregroundStyle(Palette.ink).lineLimit(1).layoutPriority(1)
      Spacer(minLength: 6)
      Text(verbatim: target).font(Typography.mono(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
        .lineLimit(1).truncationMode(.middle)
    }
  }
}

/// An ask's question on a card: the question, its choices, a line for an answer in the user's own
/// words, and Skip beside Answer, Next on all but the last of several.
private struct CardQuestion: View {
  let tool: ToolEntry
  @Bindable var draft: QuestionDraft
  let answerer: RequestAnswerer
  @Binding var answered: Int
  @FocusState private var focused: Bool
  @State private var picked = 0

  private var question: PendingQuestion? {
    draft.questions.indices.contains(draft.current) ? draft.questions[draft.current] : nil
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let question {
        AskCard(icon: .chatQuestion, title: Text(verbatim: question.question)) {
          if draft.questions.count > 1 {
            HStack(spacing: 8) {
              Text("Question \(draft.current + 1) of \(draft.questions.count)").font(Typography.facts)
                .foregroundStyle(Palette.ink3).monospacedDigit()
              StepDots(count: draft.questions.count, current: draft.current) { draft.given($0) }
            }
            .padding(.leading, 26)
            .padding(.top, 6)
          }
        }
        .padding(.bottom, 10)
        if draft.writing || question.secret {
          AnswerField(draft: draft, secret: question.secret, focused: $focused).onAppear { focused = true }
          if draft.writing && !question.secret && !question.options.isEmpty {
            AnswerLine(title: Text("Back to the choices"), icon: .chevronLeft) { write(false) }
          }
        } else {
          options(question)
        }
        AnswerRow {
          if draft.current > 0 {
            Button("Back") { go(draft.current - 1) }.buttonStyle(AnswerCapsule(tone: .plain))
          } else {
            Button("Skip") {
              draft.skip()
              if draft.isLast { submit() } else { go(draft.current + 1) }
            }
            .buttonStyle(AnswerCapsule(tone: .plain))
          }
          Button {
            if draft.isLast { submit() } else { go(draft.current + 1) }
          } label: {
            if draft.isLast { Text("Answer") } else { Text("Next") }
          }
          .buttonStyle(AnswerCapsule(tone: .blue))
          .disabled(draft.isLast && draft.givenCount == 0)
        }
        .padding(.top, 14)
      }
    }
    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    .sensoryFeedback(.selection, trigger: picked)
    .onChange(of: draft.writing) { _, writing in focused = writing }
  }

  private func write(_ on: Bool) {
    withAnimation(.easeOut(duration: 0.2)) { draft.writing = on }
  }

  private func options(_ question: PendingQuestion) -> some View {
    VStack(spacing: 6) {
      ForEach(Array(question.options.enumerated()), id: \.offset) { offset, choice in
        let selected = draft.choices[draft.current, default: []].contains(offset)
        let (label, recommended) = QuestionDraft.split(choice.label)
        Button {
          draft.toggle(offset)
          picked += 1
        } label: {
          HStack(alignment: .top, spacing: 10) {
            ChoiceMark(multi: question.multiSelect, on: selected).padding(.top, 1)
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
                  .foregroundStyle(Palette.ink3)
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
      if question.allowsText {
        let typed = draft.texts[draft.current] ?? ""
        Button {
          write(true)
        } label: {
          HStack(spacing: 10) {
            Image(icon: .edit).font(Typography.icon(16)).foregroundStyle(Palette.ink3).frame(width: 20)
            Group {
              if typed.isEmpty { Text("Something else…") } else { Text(verbatim: typed) }
            }
            .font(Typography.scaled(15, relativeTo: .callout))
            .foregroundStyle(typed.isEmpty ? Palette.ink3 : Palette.ink)
            .lineLimit(2)
            Spacer(minLength: 0)
          }
        }
        .buttonStyle(OptionStyle(selected: !typed.isEmpty, compact: true))
      }
    }
  }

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

/// A plan to approve on a card: how many steps, the first three, Send back, which opens the
/// session to say what should change, and Approve, which starts building in the mode picked there,
/// else the agent's preferred one. The whole plan opens from the card.
private struct CardPlan: View {
  let tool: ToolEntry
  let drafts: RequestDrafts
  let answerer: RequestAnswerer
  let open: () -> Void
  @Binding var answered: Int

  var body: some View {
    let steps = PlanSteps.of(tool.permission?.plan?.markdown ?? "")
    VStack(spacing: 0) {
      AskCard(icon: .plan, title: title(steps.count)) {
        if !steps.isEmpty {
          AskRows {
            ForEach(Array(steps.prefix(3).enumerated()), id: \.offset) { index, step in
              HStack(spacing: 9) {
                Text(verbatim: "\(index + 1)").foregroundStyle(Palette.ink3).monospacedDigit().frame(width: 14)
                Text(step).foregroundStyle(Palette.ink).lineLimit(1)
                Spacer(minLength: 0)
              }
            }
          }
          if steps.count > 3 {
            Text("\(steps.count - 3) more").font(Typography.facts).foregroundStyle(Palette.ink3)
              .padding(.leading, 49)
              .padding(.top, 2)
          }
        }
      }
      AnswerRow {
        Button("Send back…", action: open).buttonStyle(AnswerCapsule(tone: .plain))
        Button(action: approve) { AnswerTitle(title: Text("Approve"), icon: .check) }
          .buttonStyle(AnswerCapsule(tone: .allow))
          .disabled(drafts.planMode(tool) == nil)
      }
      .padding(.top, 14)
      AnswerLine(title: Text("Read it first"), icon: .doc, action: open)
        .padding(.top, 2)
    }
  }

  private func title(_ steps: Int) -> Text {
    steps > 0 ? Text("\(Text("Plan ready")) · \(Text("\(steps) steps"))") : Text("Plan ready")
  }

  private func approve() {
    guard let mode = drafts.planMode(tool), let requestId = tool.permission?.requestId else { return }
    answered += 1
    answerer.permission(requestId, mode)
  }
}

/// A decision on a card: its options as pictures or rows, kept in step with the session's own card,
/// then None of these or the one picked.
private struct CardDecision: View {
  let entry: DecisionEntry
  let drafts: RequestDrafts
  let answerer: RequestAnswerer
  @Binding var answered: Int

  private var ordered: [DecisionOption] { entry.orderedOptions }
  private var selectedId: String { drafts.decisionOption(for: entry) }
  private var selectedOption: DecisionOption? { ordered.first { $0.id == selectedId } ?? ordered.first }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      AskCard(
        icon: .layers, title: Text(verbatim: entry.title.isEmpty ? String(localized: "Decision") : entry.title)
      ) {
        if let prompt = entry.prompt, !prompt.isEmpty {
          AskFact(icon: .message, text: Text(verbatim: prompt), lines: 6, quiet: true)
        }
      }
      if entry.hasVisualPreviews {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 8) {
            ForEach(Array(ordered.enumerated()), id: \.element.id) { idx, option in
              let isOn = option.id == selectedId
              let letter = entry.optionLetter(for: option.id)
              let fallback = entry.fallbackImage(for: option, at: idx)
              Button {
                drafts.decisionSelection[entry.id] = option.id
              } label: {
                VStack(alignment: .leading, spacing: 4) {
                  DecisionPreviewView(
                    option: option, letter: letter, sessionId: answerer.sessionId, host: answerer.host,
                    fallbackImage: fallback
                  )
                  .frame(width: 112, height: 74)
                  .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                  .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                      .strokeBorder(isOn ? Palette.control : Palette.line, lineWidth: isOn ? 2 : 0.5)
                  )
                  Text(
                    verbatim: option.isCurrent
                      ? String(localized: "Current") : (letter.map { "\($0) · \(option.label)" } ?? option.label)
                  )
                  .font(Typography.scaled(12, isOn ? .semibold : .regular, relativeTo: .caption))
                  .foregroundStyle(isOn ? Palette.control : Palette.ink2)
                  .lineLimit(1)
                  .frame(width: 112, alignment: .leading)
                }
              }
              .buttonStyle(.plain)
            }
          }
        }
      } else {
        VStack(spacing: 6) {
          ForEach(ordered) { option in
            let isOn = option.id == selectedId
            Button {
              drafts.decisionSelection[entry.id] = option.id
            } label: {
              HStack(spacing: 10) {
                ChoiceMark(multi: false, on: isOn)
                VStack(alignment: .leading, spacing: 2) {
                  HStack(spacing: 6) {
                    Text(verbatim: option.label)
                      .font(Typography.scaled(14.5, .medium, relativeTo: .subheadline))
                      .foregroundStyle(Palette.ink)
                    if option.recommended == true {
                      Text("Recommended")
                        .font(Typography.scaled(11, .medium, relativeTo: .caption2))
                        .foregroundStyle(Palette.primaryInk)
                        .padding(.horizontal, 6)
                        .frame(height: 18)
                        .background(Palette.primaryBg, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                  }
                  if !option.summary.isEmpty {
                    Text(verbatim: option.summary)
                      .font(Typography.scaled(13, relativeTo: .footnote))
                      .foregroundStyle(Palette.ink3)
                      .lineLimit(2)
                  }
                }
                Spacer(minLength: 0)
              }
              .padding(10)
              .background(
                isOn ? Palette.controlTint : Palette.subtle,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
              )
              .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                  .strokeBorder(isOn ? Palette.control : Palette.line, lineWidth: isOn ? 1.5 : 0.5)
              )
            }
            .buttonStyle(.plain)
          }
        }
      }
      AnswerRow {
        Button("None of these") {
          answered += 1
          answerer.decision(entry.id, kind: .none, optionId: nil, note: nil)
        }
        .buttonStyle(AnswerCapsule(tone: .plain))
        Button {
          guard let opt = selectedOption else { return }
          answered += 1
          answerer.decision(entry.id, kind: .pick, optionId: opt.id, note: nil)
        } label: {
          let label = selectedOption.map { entry.shortLabel(for: $0) } ?? ""
          Text("Pick \(label)")
        }
        .buttonStyle(AnswerCapsule(tone: .blue))
        .disabled(selectedOption == nil)
      }
      .padding(.top, 4)
    }
  }
}

extension ToolEntry {
  /// The first diff the call would make (preserving all hunks).
  var firstDiff: ToolDiff? {
    for item in content {
      if case .diff(let diff) = item { return diff }
    }
    return nil
  }
}
