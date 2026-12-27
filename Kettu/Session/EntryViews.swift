import KettuKit
import SwiftUI

struct ConversationItemView: View, Equatable {
  let item: ConversationItem
  let model: SessionModel
  /// The last item of a thread whose turn still runs.
  var latest = false
  @Environment(AppModel.self) private var app
  @Environment(\.dockedAsks) private var dockedAsks

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.item == rhs.item && lhs.model === rhs.model && lhs.latest == rhs.latest
  }

  var body: some View {
    if let request = dockedAsks[item.id] {
      DockedAskLine(request: request, model: model) { drawn }
    } else {
      drawn
    }
  }

  @ViewBuilder private var drawn: some View {
    switch item {
    case .user(let entry):
      if let event = entry.kettuEvent, event.isKettuDivider {
        KettuDividerRow(entry: entry, event: event)
      } else if let event = entry.kettuEvent {
        KettuEventLine(entry: entry, event: event, model: model)
      } else if let handoff = entry.from?.handoff {
        HandoffResultCard(handoff: handoff, entry: entry, model: model)
      } else if model.origin == .subagent {
        SubagentInstructions(entry: entry, model: model)
      } else if let from = entry.from, let ended = from.ended {
        ReportLine(from: from, ended: ended, host: model.host)
      } else if (entry.from != nil && entry.from?.job == nil) || entry.kettu == true {
        QuotedMessage(entry: entry, model: model)
      } else {
        UserMessage(entry: entry, model: model)
      }
    case .agent(let entry): AgentMessage(entry: entry, model: model)
    case .replyPart(let part): AgentMessage(part: part, model: model)
    case .work(let id, let steps): WorkLine(id: id, steps: steps, model: model, latest: latest)
    case .permission(let tool):
      if model.origin == .botWork {
        BotWorkPermissionEntryView(tool: tool, model: model)
      } else if case .form(let server, let message, let fields) = tool.permission?.elicitation,
        ElicitationFormCard.draws(fields)
      {
        ElicitationFormCard(tool: tool, server: server, message: message, fields: fields, model: model)
      } else if case .url(let server, let message, let url) = tool.permission?.elicitation {
        ElicitationLinkCard(tool: tool, server: server, message: message, url: url, model: model)
      } else if tool.permission?.questions?.isEmpty == false {
        QuestionCard(tool: tool, model: model)
      } else if tool.permission?.plan != nil {
        PlanApprovalCard(tool: tool, model: model)
      } else {
        PermissionCard(tool: tool, model: model)
      }
    case .answered(let tool):
      if let end = tool.unanswered {
        UnansweredQuestion(end: end, question: tool.askedLine)
      } else {
        AnsweredStep(tool: tool, model: model)
      }
    case .workflowSuggestion(let tool): WorkflowSuggestionCard(tool: tool, model: model)
    case .workflowCreated(let tool): WorkflowCreatedCard(tool: tool, model: model)
    case .subagent(let entry): ThreadSessionCard(entry: entry, host: model.host)
    case .notice(let entry):
      if let there = entry.answerThere {
        ExternalAnswerThere(
          entry: entry, provider: there.provider, waits: model.entries.last?.id == entry.id)
      } else {
        NoticeCard(entry: entry, model: model)
      }
    case .proactive(_, let at): ExternalProactive(at: at, model: model)
    case .subtask(let tool, let subtask): ExternalSubtaskRow(tool: tool, subtask: subtask, model: model)
    case .turnEnd(let entry, let afterUser): TurnEndLine(entry: entry, model: model, trailing: afterUser)
    case .emptyReply(let endId, let promptId, let retryable):
      EmptyReplyNotice(endId: endId, promptId: promptId, retryable: retryable, model: model)
    case .git(let entry): GitLine(entry: entry, model: model)
    case .artifact(let entry): ThreadArtifactCard(entry: entry, model: model)
    case .compaction(let entry): CompactionMarker(entry: entry)
    case .deviceAccess(let entry):
      if entry.decision == nil {
        DeviceAccessCard(entry: entry, agentName: model.agentName, model: model)
      } else {
        DeviceAccessLine(entry: entry, model: model)
      }
    case .projectMcp(let entry):
      if entry.notice == true {
        ProjectMcpNotice(entry: entry, agentName: model.agentName)
      } else if entry.decision == nil {
        ProjectMcpCard(entry: entry, agentName: model.agentName, model: model)
      } else {
        ProjectMcpLine(entry: entry, model: model)
      }
    case .mcpChange(let entry):
      if entry.outcome == nil {
        McpChangeCard(entry: entry, model: model)
      } else {
        McpChangeLine(entry: entry, model: model)
      }
    case .extensionChange(let entry):
      if entry.outcome == nil {
        ExtensionChangeCard(entry: entry, model: model)
      } else {
        ExtensionChangeLine(entry: entry, model: model)
      }
    case .botDispatch(let entry):
      BotDispatchCard(entry: entry, model: model)
    case .botHandoff(let entry):
      BotHandoffRow(entry: entry, model: model)
    case .botChange(let entry):
      if entry.outcome == nil {
        BotChangeCard(entry: entry, model: model)
      } else {
        BotChangeLine(entry: entry, model: model)
      }
    case .botTargetAccess(let entry):
      if entry.outcome == nil {
        BotTargetAccessCard(entry: entry, model: model)
      } else {
        BotTargetAccessLine(entry: entry)
      }
    case .botSshAccess(let entry):
      if entry.outcome == nil {
        BotSshAccessCard(entry: entry, model: model)
      } else {
        BotSshAccessLine(entry: entry)
      }
    case .botWorkRequest(let entry):
      BotWorkRequestCard(entry: entry, model: model)
    case .botChannelReply(let entry):
      if entry.state == .waiting {
        BotChannelReplyCard(entry: entry, model: model)
      } else {
        BotChannelReplyLine(entry: entry)
      }
    case .botReceipt(let entry):
      BotReceiptCard(entry: entry, model: model)
    case .botNotice(let entry):
      BotNoticeCard(entry: entry, model: model)
    case .botEvent(let entry):
      BotEventLine(entry: entry, clock: model.host.clock)
    case .botDelivery(let entry):
      BotDeliveryCard(entry: entry, model: model)
    case .routineChange(let entry):
      if entry.outcome == nil {
        RoutineChangeCard(entry: entry, model: model)
      } else {
        RoutineChangeLine(entry: entry, model: model)
      }
    case .sshAccess(let entry):
      SshAccessEntryView(entry: entry, model: model)
    case .sshExec(let entry):
      SshExecEntryView(entry: entry, model: model)
    case .sshAlert(let entry):
      SshAlertCard(entry: entry, hostName: model.host.displayName)
    case .genui(let entry):
      GenUiCardView(entry: entry, model: model)
    case .decision(let entry):
      if entry.isWaiting {
        DecisionThreadCard(entry: entry, model: model)
      } else {
        DecisionDoneLine(entry: entry, model: model)
      }
    case .remoteDelegation(let entry):
      RemoteDelegationEntryView(entry: entry, model: model)
    case .fileAccess(let entry):
      FileAccessEntryView(entry: entry, model: model)
    case .projectHooks(let entry):
      if entry.decision == nil {
        ProjectHooksCard(entry: entry, agentName: model.agentName, model: model)
      } else {
        ProjectHooksLine(entry: entry, model: model)
      }
    case .takeover(let entry): TakeoverLine(entry: entry, model: model)
    case .hostRequest(let entry):
      if entry.answer == nil {
        HostRequestCard(entry: entry, model: model)
      } else {
        HostRequestLine(entry: entry, model: model)
      }
    case .memory(let entry):
      if entry.status == .written || entry.status == .undone {
        MemoryStepLine(entry: entry, model: model)
      } else if entry.status == .proposed {
        MemoryProposalCard(entry: entry, model: model)
      } else {
        MemoryProposalLine(entry: entry, model: model)
      }
    case .controlAsk(let entry):
      if entry.outcome == nil {
        ControlAskCard(entry: entry, model: model)
      } else {
        ControlAskLine(entry: entry, model: model)
      }
    case .controlNote(let entry): ControlNoteDivider(entry: entry, agentName: model.agentName)
    case .problemReport(let entry):
      if entry.outcome == nil {
        ProblemReportCard(entry: entry, model: model)
      } else {
        ProblemReportLine(entry: entry, model: model)
      }
    case .marketPublish(let entry):
      if entry.outcome == nil {
        PublishCard(entry: entry, model: model)
      } else {
        PublishLine(entry: entry, model: model)
      }
    case .settingsChange(let entry) where entry.outcome != nil:
      SettingsChangeLine(entry: entry, model: model)
    case .surfaceAccess(let entry) where entry.decision != nil:
      SurfaceAccessLine(entry: entry, model: model)
    case .settingsChange(let entry):
      SettingsChangeCard(
        entry: entry, agentName: model.agentName, computer: model.host.displayName,
        viewInSettings: entry.hostPage.map { page in { app.open(.manage(model.host.id, page)) } })
    case .surfaceAccess(let entry):
      SurfaceAccessCard(entry: entry, agentId: model.agentId ?? "", agentName: model.agentName)
    case .elicitation(let tool, let asked): ElicitationLine(tool: tool, asked: asked, model: model)
    case .stepCheck(let tool, let kind): StepCheckCard(tool: tool, kind: kind, model: model)
    case .taskDelivery(let entry): TaskDeliveryBlock(entry: entry, model: model)
    case .pluginDenial(let entry): PluginDenialLine(entry: entry)
    case .changes(_, let files): ChangesCard(files: files, model: model)
    case .turnFooter(_, let reply, let durationMs): TurnFooter(reply: reply, durationMs: durationMs, model: model)
    case .unsupported: UnsupportedCard(computer: model.host.displayName)
    }
  }
}

extension EnvironmentValues {
  /// Leading inset for right-aligned user bubbles, adapting smoothly on narrow outer displays.
  @Entry var sessionUserBubbleLeadingInset: CGFloat = CGFloat(SessionViewportLayout.standardUserBubbleLeadingInset)
  /// Available width for right-aligned user bubbles and sent-attachment grids inside the active
  /// session thread row, or `0` when the enclosing container has not measured it yet.
  @Entry var sessionUserBubbleAvailableWidth: CGFloat = 0
}

/// The user's message: a bubble on the right, its Markdown drawn with each line break kept, any
/// pictures above it. A long one folds at six lines with Show more; a long press offers Copy and
/// the whole message, under when it was sent. Pictures, sounds and links the message carries
/// itself, as another session's or an ACP client's do, draw in the bubble in their order. Under
/// it, always, since a phone has no hover: the routine, device or session that sent it, and
/// Steered for one sent into a running turn.
struct UserMessage: View {
  let entry: UserEntry
  let model: SessionModel
  @Environment(\.openInPlace) private var openInPlace
  @Environment(AppModel.self) private var app
  @Environment(\.sessionUserBubbleLeadingInset) private var bubbleLeadingInset
  @State private var expanded = false
  @State private var whole: CGFloat = 0
  @State private var full = false
  @ScaledMetric(relativeTo: .callout) private var size: CGFloat = 16

  var body: some View {
    let attachments = entry.content.attachments
    let text = entry.content.plainText
    let genUiNotice = (attachments.isEmpty && !carries) ? GenUiActionNotice.parse(text) : nil
    VStack(alignment: .trailing, spacing: 6) {
      if let genUiNotice {
        GenUiActionRow(notice: genUiNotice)
      } else {
        if let channel = entry.channel {
          ChannelSourceHeader(channel: channel, at: entry.at)
            .padding(.leading, bubbleLeadingInset)
        }
        ExternalSaid(entry: entry, host: model.host)
        if !attachments.isEmpty {
          SentAttachments(attachments: attachments, model: model, contextMenu: optionalMenu)
            .padding(.leading, bubbleLeadingInset)
        }
        if carries {
          richBubble.padding(.leading, bubbleLeadingInset)
        } else if !text.isEmpty || attachments.isEmpty {
          bubble(text).padding(.leading, bubbleLeadingInset)
        }
        if entry.content.commandRun != nil || entry.attached?.isEmpty == false {
          SentExpansion(run: entry.content.commandRun, attached: entry.attached ?? [])
        }
      }
      if let device = otherDevice { note(icon: Self.icon(device.name), Text("Sent from \(device.name)")) }
      if isRoutinePrompt, let routine = model.session?.routine { RoutineSentLine(routine: routine, host: model.host) }
      if entry.steered == true { note(icon: .subsession, Text("Steered")) }
    }
    .frame(maxWidth: .infinity, alignment: .trailing)
    .drawer(isPresented: $full) {
      FullMessage(text: text, projectPath: model.folder, sessionProject: model.summary?.projectPath)
    }
  }

  /// The message carries content other than its text and attachments.
  private var carries: Bool {
    entry.content.contains { content in
      guard case .ref(let ref) = content else { return false }
      if case .attachment = ref { return false }
      return true
    }
  }

  /// The paired device that sent it, unless it was this one; the host's own windows name none.
  private var otherDevice: FromDevice? {
    guard let device = entry.device, device.id != app.deviceId, device.name != model.host.deviceName else { return nil }
    return device
  }

  /// A routine's prompt is its run's very first entry, once the thread's first page is here.
  private var isRoutinePrompt: Bool {
    model.older == nil && model.firstEntryId == entry.id
  }

  private static func icon(_ device: String) -> ImageResource {
    let name = device.lowercased()
    if name.contains("ipad") { return .tablet }
    if name.contains("iphone") { return .phone }
    if name.contains("mac") { return .laptop }
    return .computer
  }

  private func note(icon: ImageResource, _ text: Text) -> some View {
    HStack(spacing: 4) {
      Image(icon: icon).font(Typography.icon(12)).accessibilityHidden(true)
      text.lineLimit(1)
    }
    .threadFont(12.5, relativeTo: .caption)
    .foregroundStyle(Palette.ink3)
    .padding(.trailing, 2)
    .frame(minHeight: 18)
    .padding(.top, -3)
  }

  /// What the long press shows first: when it was sent, and that it steered a running turn.
  private var sentLine: Text? {
    let steered = entry.steered == true
    guard let at = entry.at else { return steered ? Text("Steered") : nil }
    let date = Date(timeIntervalSince1970: at / 1000)
    let time = date.formatted(date: .omitted, time: .shortened)
    let sent: Text =
      if Calendar.current.isDateInToday(date) {
        Text("Sent today at \(time)")
      } else if Calendar.current.isDateInYesterday(date) {
        Text("Sent yesterday at \(time)")
      } else {
        Text("Sent \(date.formatted(date: .abbreviated, time: .omitted)) at \(time)")
      }
    return steered ? Text("\(sent) · \(Text("Steered"))") : sent
  }

  /// The message's text and the links it carries, as Copy takes them.
  private var copiedText: String {
    entry.content.displayContent.compactMap { content -> String? in
      switch content {
      case .text(let text), .command(let text, _): SessionMentions.visibleText(text)
      case .ref(.link(let uri, _)): uri
      default: nil
      }
    }
    .joined(separator: "\n")
  }

  /// The message's words as a reply to it quotes them.
  private var quotable: String {
    Self.split(SessionMentions.visibleText(entry.content.plainText)).body.trimmingCharacters(
      in: .whitespacesAndNewlines)
  }

  private var canEdit: Bool { model.canEditFrom(entry.id) }

  private var optionalMenu: (() -> AnyView)? {
    guard canEdit || !copiedText.isEmpty else { return nil }
    return { AnyView(menu) }
  }

  @ViewBuilder private var menu: some View {
    Section {
      if canEdit {
        Button {
          model.requestEditFrom(entry.id)
        } label: {
          Label {
            Text("Edit from here")
          } icon: {
            Image(icon: .edit)
          }
        }
      }
      if !copiedText.isEmpty {
        Button {
          UIPasteboard.general.string = copiedText
        } label: {
          Label {
            Text("Copy")
          } icon: {
            Image(icon: .copy)
          }
        }
        Button {
          full = true
        } label: {
          Label {
            Text("Select text")
          } icon: {
            Image(icon: .text)
          }
        }
        if model.origin != .subagent, !quotable.isEmpty {
          Button {
            model.replyQuote = quotable
          } label: {
            Label {
              Text("Quote")
            } icon: {
              Image(icon: .quote)
            }
          }
        }
      }
    } header: {
      if let sentLine { sentLine }
    }
  }

  /// A bubble of text and what the message carries, in its order.
  private var richBubble: some View {
    let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
    let firstTextIndex = entry.content.firstIndex {
      if case .text = $0 { true } else { false }
    }
    return HStack(spacing: 0) {
      Spacer(minLength: 0)
      VStack(alignment: .leading, spacing: 8) {
        ForEach(Array(entry.content.enumerated()), id: \.offset) { index, content in
          switch content {
          case .text(let raw):
            let text = index == firstTextIndex ? BotContextPreamble.strip(from: raw) : raw
            if !text.isEmpty {
              let (shown, sent) = SentSessions.read(text, in: model.summary?.projectPath)
              MarkdownText(
                markdown: shown, font: .system(size: size), projectPath: model.folder, selectsText: false, chips: true,
                sent: sent
              )
              .fixedSize(horizontal: false, vertical: true)
            }
          case .command(let text, _):
            MarkdownText(
              markdown: text, font: .system(size: size), projectPath: model.folder, selectsText: false, chips: true
            )
            .fixedSize(horizontal: false, vertical: true)
          case .ref(.attachment):
            EmptyView()
          case .ref(let ref):
            CarriedRef(ref: ref, entryId: entry.id, index: index, model: model, pictureHeight: 220)
          }
        }
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 9)
      .background(Palette.subtle, in: shape)
      .contentShape(.contextMenuPreview, BubbleLift())
      .optionalContextMenu(optionalMenu)
    }
  }

  /// Six lines of the bubble's type.
  private var foldHeight: CGFloat {
    (UIFont.systemFont(ofSize: size).lineHeight * 6 + MarkdownText.lineSpacing * 5).rounded()
  }

  private func bubble(_ text: String) -> some View {
    let (shown, sent) = SentSessions.read(text, in: model.summary?.projectPath)
    let (quote, body) = Self.split(shown)
    let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
    let folded = !expanded && whole > foldHeight + 2
    return HStack(spacing: 0) {
      Spacer(minLength: 0)
      VStack(alignment: .leading, spacing: 6) {
        if let quote {
          Text(sent?.mentions.restored(quote) ?? quote)
            .threadFont(14, relativeTo: .subheadline)
            .foregroundStyle(Palette.ink2)
            .lineLimit(3)
            .padding(.leading, 9)
            .overlay(alignment: .leading) { Rectangle().fill(Palette.lineStrong).frame(width: 2) }
        }
        if let notice = ShellBlock.runNotice(text), entry.content.attachments.isEmpty {
          RunNoticeChip(terminalId: notice.terminalId, command: notice.command, host: model.host)
        } else {
          MarkdownText(
            markdown: body, font: .system(size: size),
            projectPath: model.folder, selectsText: false, chips: true, sent: sent
          )
          // Only the agent's replies get the command bar.
          .environment(\.replyRuns, nil)
          .fixedSize(horizontal: false, vertical: true)
          .onGeometryChange(for: CGFloat.self) {
            $0.size.height
          } action: {
            if abs(whole - $0) > 0.5 { whole = $0 }
          }
          .frame(maxHeight: expanded ? nil : foldHeight, alignment: .top)
          .clipped()
          // 仅在长消息折叠截断时叠加底部渐隐，避免所有普通用户气泡常驻离屏 .mask。
          .overlay(alignment: .bottom) {
            if folded {
              LinearGradient(
                stops: [
                  .init(color: Palette.subtle.opacity(0), location: 0),
                  .init(color: Palette.subtle, location: 0.72),
                  .init(color: Palette.subtle, location: 1),
                ], startPoint: .top, endPoint: .bottom
              )
              .frame(height: 54)
              .allowsHitTesting(false)
            }
          }
          if folded {
            Button {
              openInPlace { expanded = true }
            } label: {
              Text("Show more").threadFont(13.5, .semibold, relativeTo: .footnote).foregroundStyle(Palette.control)
            }
            .buttonStyle(.plain)
            .padding(.top, -22)
          }
        }
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 9)
      .background(Palette.subtle, in: shape)
      .contentShape(.contextMenuPreview, BubbleLift())
      .optionalContextMenu(optionalMenu)
    }
  }

  /// A reply to a passage starts with it quoted, as Markdown quotes it: the quote and the rest.
  static func split(_ text: String) -> (quote: String?, body: String) {
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
    let quoted = lines.prefix { $0.hasPrefix(">") }
    guard !quoted.isEmpty, quoted.count < lines.count else { return (nil, text) }
    let quote = quoted.map { $0.dropFirst().trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
    let rest = lines.dropFirst(quoted.count).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    return rest.isEmpty ? (nil, text) : (quote, rest)
  }
}

/// What of a bubble lifts when it is held: its top part, since the system shrinks the whole of a
/// tall one to the screen's height until nobody can read it.
private nonisolated struct BubbleLift: Shape {
  func path(in rect: CGRect) -> Path {
    let top = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: min(rect.height, 360))
    return Path(roundedRect: top, cornerRadius: 20, style: .continuous)
  }
}

/// What a sub-agent was asked, at the top of its read-only page: on a light ground, under the
/// agent that asked.
struct SubagentInstructions: View {
  let entry: UserEntry
  let model: SessionModel

  var body: some View {
    let parentAgentId = model.parentAgentId
    QuotedMessage(
      entry: entry, model: model, wide: true,
      heading: String(localized: "Instructions from \(model.host.agentName(parentAgentId))"), markAgent: parentAgentId)
  }
}

/// A message in full, to read and select from.
private struct FullMessage: View {
  let text: String
  var projectPath: String?
  /// The project its sessions' own are told apart from.
  var sessionProject: String?

  var body: some View {
    VStack(spacing: 0) {
      DrawerBar(title: Text("Your message"))
      let (shown, sent) = SentSessions.read(text, in: sessionProject)
      MarkdownText(markdown: shown, projectPath: projectPath, sent: sent)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .padding(.bottom, 24)
    }
    .drawerHeight(.fit, fill: Palette.card)
  }
}

/// An agent's reply: the media files it names under the passage that names them, as the desktop
/// draws them, then what the agent attached to it.
struct AgentMessage: View {
  private let entryId: String
  private let markdown: String
  private let streaming: Bool
  private let attachments: [ContentRef]
  private var follows: MarkdownBlock.Kind?
  private var formulasBefore = 0
  private var mediaBefore: Set<String> = []
  let model: SessionModel

  init(entry: AgentEntry, model: SessionModel) {
    entryId = entry.id
    markdown = entry.markdown
    streaming = entry.streaming
    attachments = entry.attachments
    self.model = model
  }

  /// A part of a long reply, going on from the part above; the reply's attachments come under its last.
  init(part: ReplyPart, model: SessionModel) {
    entryId = part.entryId
    markdown = part.markdown
    streaming = part.reply?.streaming ?? false
    attachments = part.reply?.attachments ?? []
    follows = part.follows
    formulasBefore = part.formulasBefore
    mediaBefore = part.mediaBefore
    self.model = model
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      MarkdownText(
        markdown: markdown, projectPath: model.folder,
        pr: model.pr,
        // A sub-agent's page is read-only, with no reply box to quote into.
        onReply: model.origin == .subagent ? nil : { model.replyQuote = $0 },
        streaming: streaming,
        mediaUnder: { [model] references in AnyView(BlockMedia(references: references, model: model)) },
        follows: follows, formulasBefore: formulasBefore, mediaBefore: mediaBefore,
        sessionModel: model)
      if !attachments.isEmpty {
        VStack(alignment: .leading, spacing: 10) {
          ForEach(Array(attachments.enumerated()), id: \.offset) { index, ref in
            CarriedRef(ref: ref, entryId: entryId, index: index, model: model)
          }
        }
        .padding(.top, 2)
      }
    }
  }
}

/// The media files a passage of a reply names: pictures and clips, and sounds with the player.
struct BlockMedia: View {
  let references: [MediaReference]
  let model: SessionModel

  var body: some View {
    let audio = references.filter { FilePath.mediaKind($0.path) == .audio }
    VStack(alignment: .leading, spacing: 0) {
      NamedMedia(references: references, model: model, topPadding: 10)
      if !audio.isEmpty {
        NamedAudio(references: audio, model: model, topPadding: 10)
      }
    }
  }
}

/// Under a routine's prompt: which routine sent it, and when it was due or that it ran by hand.
private struct RoutineSentLine: View {
  let routine: RoutineRef
  let host: HostModel
  @State private var name: String?

  private static var names: [String: String] = [:]

  var body: some View {
    // A stack rather than a group, which would give the task to its content: nothing until named.
    VStack(spacing: 0) {
      if let name {
        HStack(spacing: 5) {
          Image(icon: .calendar).font(Typography.icon(13)).accessibilityHidden(true)
          Text(line(name)).lineLimit(1)
        }
        .font(.footnote)
        .foregroundStyle(.tertiary)
        .padding(.trailing, 4)
        .frame(minHeight: 20)
      }
    }
    .task(id: routine.routineId) {
      let key = host.id + "/" + routine.routineId
      if let known = Self.names[key] {
        name = known
        return
      }
      guard let list = try? await host.client.routines() else { return }
      for item in list.routines { Self.names[host.id + "/" + item.id] = item.name }
      name = Self.names[key]
    }
  }

  private func line(_ name: String) -> LocalizedStringKey {
    guard let due = routine.scheduledFor, routine.trigger != .manual else { return "Sent by \(name) · Run now" }
    let date = Date(timeIntervalSince1970: due / 1000)
    let when =
      Calendar.current.isDateInToday(date)
      ? date.formatted(date: .omitted, time: .shortened) : date.formatted(date: .abbreviated, time: .shortened)
    return routine.trigger == .catchUp ? "Sent by \(name) · Catch-up for \(when)" : "Sent by \(name) · due \(when)"
  }
}

/// A finished turn's closing line: Copy and Fork on the left, followed by how long the turn took
/// (matching Desktop order: `[Copy] [Fork] Worked for 1m 04s`). Fork shows only for an agent that
/// forks at a message. The host gives no tokens per turn.
struct TurnFooter: View {
  let reply: AgentEntry
  let durationMs: Double
  let model: SessionModel
  @Environment(\.forkFromReply) private var forkFromReply
  @State private var copied = false

  /// A host that does not say keeps Fork, as before.
  private var forksAtMessage: Bool {
    let agentId = model.agentId ?? model.summary?.agentId
    return model.host.agents.first { $0.id == agentId }?.capabilities?.forkAtMessage != false
  }

  var body: some View {
    HStack(spacing: 8) {
      HStack(spacing: 0) {
        Button {
          UIPasteboard.general.string = ReplyCard.plain(reply.markdown)
          copied = true
        } label: {
          Image(icon: copied ? .check : .copy).font(Typography.icon(16))
            .frame(width: 30, height: 28)
            .contentShape(Rectangle().inset(by: -8))
        }
        .accessibilityLabel(copied ? "Copied" : "Copy")
        .sensoryFeedback(.selection, trigger: copied)
        if model.origin != .subagent && forksAtMessage {
          Button {
            if let forkFromReply {
              forkFromReply(reply.id)
            } else {
              Task {
                if let id = await model.host.fork(model.id, entryId: reply.id) { model.forked = id }
              }
            }
          } label: {
            Image(icon: .gitFork).font(Typography.icon(16))
              .frame(width: 30, height: 28)
              .contentShape(Rectangle().inset(by: -8))
              .opacity(model.host.state.isConnected ? 1 : 0.4)
          }
          .disabled(!model.host.state.isConnected)
          .accessibilityLabel("Fork from this reply")
        }
      }
      .buttonStyle(.plain)
      .foregroundStyle(Palette.threadMuted)
      .padding(.leading, -7)

      Text("Worked for \(Elapsed.text(durationMs / 1000))")
        .threadFont(13, relativeTo: .footnote)
        .foregroundStyle(Palette.threadFaint)
        .lineLimit(1)

      Spacer(minLength: 0)
    }
    .frame(minHeight: 24)
    .padding(.top, -2)
  }
}

/// A sub-agent as one card that opens its own page: the agent that runs it, its title over its
/// model, effort, tools and time, and its state.
struct SubagentCard: View {
  let entry: SubagentEntry
  let host: HostModel
  @Environment(AppModel.self) private var app

  var body: some View {
    let summary = host.summary(entry.sessionId)
    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
    Button {
      app.open(.session(SessionRef(hostId: host.id, sessionId: entry.sessionId)))
    } label: {
      Group {
        if let summary {
          let facts = SubagentFacts(host: host, summary: summary, detail: host.subSessionDetails[summary.id])
          SubagentClock(facts: facts) { now in
            row(title: facts.title, state: facts.state) {
              SubagentMark(host: host, agentId: summary.agentId, size: 17)
            } line: {
              line(facts.line(at: now))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(facts.spoken(at: now))
          }
        } else {
          row(title: String(localized: "Subagent"), state: nil) {
            Image(icon: .subagents).font(Typography.icon(17)).foregroundStyle(Palette.iconInk)
          } line: {
            EmptyView()
          }
        }
      }
      .padding(.leading, 12)
      .padding(.trailing, 10)
      .padding(.vertical, 10)
      .sessionCard(attention: summary?.needsAnswer == true, in: shape)
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .task(id: summary.map { SubSessionDetails.key(host, [$0]) }) {
      if let summary { await host.subSessionDetails.refresh(host, [summary]) }
    }
  }

  private func line(_ line: SubagentLine) -> some View {
    var line = line
    line.ink = Palette.threadInk
    line.quiet = Palette.threadMuted
    return line.threadFont(13, relativeTo: .footnote)
  }

  private func row(
    title: String, state: SubagentState?, @ViewBuilder mark: () -> some View, @ViewBuilder line: () -> some View
  ) -> some View {
    let mark = mark()
    return HStack(spacing: 11) {
      SessionCardMark { mark }
      VStack(alignment: .leading, spacing: 2) {
        SubagentTitle(title)
          .threadFont(15, .medium, relativeTo: .subheadline)
          .foregroundStyle(Palette.threadInk)
        line()
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if let state { SubagentStateMark(state: state, live: host.state.isConnected) }
      Image(icon: .chevronRight).font(Typography.icon(16)).foregroundStyle(Palette.threadFaint)
    }
  }
}

/// A notice from the agent or the host, as plain lines in the thread: what happened, the raw error
/// in small mono with its links tappable, and for the one that ended the last turn, Retry and Copy
/// details. The agent's exit offers Resume instead, as on the desktop.
struct NoticeCard: View {
  let entry: NoticeEntry
  let model: SessionModel
  @Environment(\.openInPlace) private var openInPlace
  @Environment(AppModel.self) private var app
  @State private var opened = false
  @State private var resumed = false

  /// A notice that ended the last turn offers to run it again; one for want of credit also leads
  /// to the usage page.
  private var endsLastTurn: Bool {
    guard entry.cause != nil || entry.severity == .error, model.entries.last?.id == entry.id else {
      return false
    }
    return model.status?.isRunning == false && model.host.state.isConnected
  }

  private var agentStopped: Bool { entry.cause == "agent_stopped" }

  /// The agent's exit can be picked up while it ends the latest turn and the session is free.
  private var resumable: Bool {
    guard agentStopped, !resumed, model.origin == .user, model.status == .ready || model.status == .closed,
      model.host.state.isConnected,
      let at = model.entries.firstIndex(where: { $0.id == entry.id })
    else { return false }
    return !model.entries[(at + 1)...].contains { if case .user = $0 { true } else { false } }
  }

  /// The description with its web links as links, which ask before they open.
  /// Uses a single-pass O(N) URL scanner instead of `NSDataDetector` so large error notices never
  /// stall `NoticeCard.body` on the main thread.
  private func linked(_ text: String) -> AttributedString {
    var out = AttributedString(text)
    let ranges = SentChipScanner.webURLRanges(in: text)
    guard !ranges.isEmpty else { return out }
    var textCursor = text.startIndex
    var attrCursor = out.startIndex
    for range in ranges {
      let skip = text.distance(from: textCursor, to: range.lowerBound)
      let length = text.distance(from: range.lowerBound, to: range.upperBound)
      let start = out.characters.index(attrCursor, offsetBy: skip)
      let end = out.characters.index(start, offsetBy: length)
      textCursor = range.upperBound
      attrCursor = end
      guard let url = URL(string: String(text[range])), url.scheme == "http" || url.scheme == "https" else { continue }
      out[start..<end].link = url
      out[start..<end].foregroundColor = Palette.control
      out[start..<end].underlineStyle = .single
    }
    return out
  }

  /// The host's notice that reports from started sessions stopped waking this one. Hosts that do
  /// not send this cause get the info icon.
  private var paused: Bool { entry.cause == "reports_paused" }

  /// A failure, drawn on the red card; a warning or information is a quiet box.
  private var failure: Bool { entry.severity == .error || entry.cause != nil }

  var body: some View {
    if failure {
      VStack(alignment: .leading, spacing: 0) {
        // One line says why, with what to do about it next to it, or under it where both do not fit.
        ViewThatFits(in: .horizontal) {
          HStack(alignment: .firstTextBaseline, spacing: 10) {
            failureTitle.lineLimit(1)
            Spacer(minLength: 8)
            actions
          }
          VStack(alignment: .leading, spacing: 8) {
            failureTitle.fixedSize(horizontal: false, vertical: true)
            actions
          }
        }
        .contextMenu {
          Button {
            UIPasteboard.general.string = details
          } label: {
            Label("Copy details", image: .copy)
          }
        }
        if let description = entry.description {
          Text(linked(description))
            .threadFont(13.5, relativeTo: .footnote)
            .foregroundStyle(Palette.threadMuted)
            .lineSpacing(1.5)
            .lineLimit(opened ? nil : 2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 26)
            .padding(.top, 3)
            .contentShape(Rectangle())
            .onTapGesture { openInPlace { opened.toggle() } }
            .environment(\.openURL, OpenURLAction { LinkConfirmation.shared.ask($0) ? .handled : .discarded })
        }
      }
    } else {
      HStack(alignment: .top, spacing: 10) {
        Image(icon: entry.severity == .warning ? .alert : paused ? .pause : .info).font(Typography.icon(16))
          .foregroundStyle(entry.severity == .warning ? Palette.warning : Palette.threadMuted)
          .padding(.top, 1)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 1) {
          Text(entry.title)
            .threadFont(15.5, .medium, relativeTo: .callout)
            .foregroundStyle(Palette.threadInk)
            .fixedSize(horizontal: false, vertical: true)
          if let description = entry.description {
            Text(linked(description))
              .threadFont(14, relativeTo: .subheadline)
              .foregroundStyle(Palette.threadMuted)
              .lineSpacing(1.5)
              .fixedSize(horizontal: false, vertical: true)
              .environment(\.openURL, OpenURLAction { LinkConfirmation.shared.ask($0) ? .handled : .discarded })
          }
        }
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 14)
      .padding(.top, 12)
      .padding(.bottom, 13)
      .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
  }

  private var failureTitle: some View {
    HStack(alignment: .firstTextBaseline, spacing: 9) {
      Image(icon: .alertCircle).font(Typography.icon(17)).foregroundStyle(Palette.dangerStrong)
        .accessibilityHidden(true)
      Text(entry.title).threadFont(15.5, .medium, relativeTo: .callout).foregroundStyle(Palette.threadInk)
    }
  }

  private var details: String { [entry.title, entry.description].compactMap(\.self).joined(separator: "\n") }

  @ViewBuilder private var actions: some View {
    if agentStopped ? resumable : endsLastTurn {
      HStack(spacing: 8) {
        if entry.cause == "out_of_credit" {
          Button("View usage") { app.open(.usage(hostId: model.host.id, agent: model.summary?.agentId)) }
            .buttonStyle(.secondary(.small))
        }
        if agentStopped {
          Button("Continue") {
            resumed = true
            model.resume()
          }
          .buttonStyle(.secondary(.small))
        } else {
          Button("Retry") { model.retry() }
            .buttonStyle(.secondary(.small))
        }
      }
      .fixedSize()
    }
  }
}

/// Under a turn that ended normally though the agent gave nothing: a quiet box that says so, and
/// while the turn is the latest, Retry, which sends its message again.
struct EmptyReplyNotice: View {
  let endId: String
  let promptId: String
  /// The turn itself allows Retry.
  let retryable: Bool
  let model: SessionModel

  private var offered: Bool {
    retryable && model.latestTurnStartId == promptId && EmptyReply.allowsRetry(model.origin)
      && !model.host.isArchived(model.id)
  }

  /// Off while a turn runs, and while the session cannot take a message.
  private var free: Bool {
    (model.status == .ready || model.status == .closed) && model.session?.heldOutside != true
  }

  var body: some View {
    if !model.overtakenEndIds.contains(endId) {
      HStack(alignment: .top, spacing: 10) {
        Image(icon: .info).font(Typography.icon(16))
          .foregroundStyle(Palette.threadMuted)
          .padding(.top, 1)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 8) {
          // Retry beside the words, or under them where both do not fit.
          ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
              title.lineLimit(1)
              Spacer(minLength: 8)
              retry
            }
            VStack(alignment: .leading, spacing: 8) {
              title.fixedSize(horizontal: false, vertical: true)
              retry
            }
          }
          if offered, let failure = model.retryFailures[endId] {
            Text(verbatim: failure)
              .threadFont(14, relativeTo: .subheadline)
              .foregroundStyle(Palette.threadMuted)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 12)
      .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
  }

  private var title: some View {
    Text("The agent returned nothing.")
      .threadFont(15.5, .medium, relativeTo: .callout)
      .foregroundStyle(Palette.threadInk)
  }

  @ViewBuilder private var retry: some View {
    if offered {
      Button("Retry") { model.retryEmptyReply(endId) }
        .buttonStyle(.secondary(.small))
        .disabled(!free || model.retryingReplies.contains(endId))
    }
  }
}

/// How a turn ended other than on its own: an icon, the reason and, for a stop or the length
/// limit, how long it ran. The latest one cut short goes on from there with Continue, and a stopped
/// one can go back to its message with Edit.
struct TurnEndLine: View {
  let entry: TurnEndEntry
  let model: SessionModel
  /// Under the user's message, on the right.
  var trailing = false
  @State private var continued = false

  /// The latest turn, cut short with the agent free again.
  private var continues: Bool {
    guard !continued, entry.stopReason != .refusal, model.entries.last?.id == entry.id else { return false }
    return model.origin == .user && model.status?.isRunning == false && model.host.state.isConnected
  }

  var body: some View {
    if let (icon, text) = words {
      let editUserId = entry.stopReason == .cancelled ? model.canEditCancelledTurn(turnEndId: entry.id) : nil
      HStack(spacing: 8) {
        HStack(spacing: 6) {
          Image(icon: icon).font(Typography.icon(14)).accessibilityHidden(true)
          Text(verbatim: text).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .padding(.trailing, 2)
        if continues {
          Button("Continue") {
            continued = true
            model.resume()
          }
          .buttonStyle(.secondary(.small))
        }
        if let editUserId {
          Button {
            model.requestEditFrom(editUserId)
          } label: {
            Text(LocalizedStringResource("Edit from here: confirm", defaultValue: "Edit"))
          }
          .buttonStyle(.ghost(.small))
        }
      }
      .threadFont(13, relativeTo: .footnote)
      .foregroundStyle(Palette.threadMuted)
      .frame(minHeight: 24)
      .frame(maxWidth: .infinity, alignment: trailing ? .trailing : .leading)
      .padding(.top, trailing ? -6 : 0)
    }
  }

  private var time: String? { entry.durationMs >= 1000 ? Elapsed.text(entry.durationMs / 1000) : nil }

  private var words: (ImageResource, String)? {
    switch entry.stopReason {
    case .endTurn: nil
    case .cancelled:
      (.stopCircle, time.map { String(localized: "Stopped · \($0)") } ?? String(localized: "Stopped"))
    case .maxTokens:
      (
        .info,
        time.map { String(localized: "Stopped at the token limit · \($0)") }
          ?? String(localized: "Stopped at the token limit")
      )
    case .maxTurnRequests: (.info, String(localized: "Stopped at the request limit"))
    case .refusal: (.info, String(localized: "Declined"))
    }
  }
}

/// A git event as muted event lines: a line per commit with its short ID on a gray pill, which a
/// tap copies whole, and its subject; the push; the branch switched to; and an opened pull request
/// with the reference a reply draws under it, its state's icon, number and title.
struct GitLine: View {
  let entry: GitEntry
  let model: SessionModel

  static func draws(_ entry: GitEntry) -> Bool {
    ["branch", "commit", "push", "pull_request"].contains(entry.event)
  }

  var body: some View {
    switch entry.event {
    case "branch":
      QuietLine(icon: .branch, text: Text("Switched to \(Self.mono(entry.branch ?? ""))"))
    case "commit":
      VStack(alignment: .leading, spacing: 2) {
        ForEach(entry.commits ?? [], id: \.oid) { commit in
          HStack(spacing: 7) {
            Image(icon: .commit).font(Typography.icon(14)).accessibilityHidden(true)
            Text("Committed").fixedSize()
            Button {
              UIPasteboard.general.string = commit.oid
              model.flash(String(localized: "Commit ID copied"))
            } label: {
              Text(verbatim: String(commit.oid.prefix(7)))
                .font(Typography.mono(12.5, relativeTo: .footnote))
                .tracking(-0.25)
                .foregroundStyle(Palette.threadInk)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .contentShape(Rectangle().inset(by: -6))
            }
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityLabel(Text("Copy commit id"))
            Text(verbatim: commit.subject).lineLimit(1)
          }
          .threadFont(13.5, relativeTo: .footnote)
          .foregroundStyle(Palette.threadMuted)
          .frame(minHeight: 24)
        }
        if let more = entry.more, more > 0 {
          Text("and \(more) more commits")
            .threadFont(13.5, relativeTo: .footnote)
            .foregroundStyle(Palette.threadMuted)
            .padding(.leading, 21)
            .frame(minHeight: 20)
        }
      }
    case "push":
      QuietLine(
        icon: .arrowUp,
        text: Text("Pushed \(entry.count ?? 1) commits to \(Self.mono(entry.upstream ?? ""))"))
    case "pull_request":
      VStack(alignment: .leading, spacing: 2) {
        QuietLine(icon: .github, text: Text("Opened pull request"))
        if let url = entry.url.flatMap(URL.init(string:)) {
          PullRequestRow(url: url).padding(.leading, 21)
        }
      }
    default: EmptyView()
    }
  }

  private static func mono(_ text: String) -> Text {
    Text(verbatim: text).font(Typography.mono(12.5, relativeTo: .footnote)).foregroundStyle(Palette.threadText)
  }
}

/// A pull request or an issue on a line of its own, drawn as a reply's reference: its state's icon,
/// its number underlined and its title once the host's gh has read it. A tap opens its sheet.
private struct PullRequestRow: View {
  let url: URL
  @Environment(\.githubReferences) private var references
  @Environment(\.openPullRequest) private var openPullRequest
  @Environment(\.openURL) private var openURL

  var body: some View {
    let reference = GitHubReference(link: url)
    let found = reference.flatMap { references?.found[$0.url] }
    let look = reference.map { ReferenceLook($0, found: found, session: nil) }
    Button {
      if openPullRequest?(url) != true { openURL(url) }
    } label: {
      HStack(spacing: 4) {
        Image(icon: look?.icon ?? .pr).font(Typography.icon(14))
          .foregroundStyle(look?.color ?? Palette.threadMuted)
        Group {
          if let reference {
            Text(verbatim: "#\(reference.number)").fontWeight(.medium).foregroundStyle(Palette.threadInk)
              .fixedSize()
            if let found {
              Text(verbatim: found.title).foregroundStyle(Palette.threadMuted).lineLimit(1)
            }
          } else {
            Text(verbatim: url.absoluteString).foregroundStyle(Palette.threadInk).lineLimit(1)
          }
        }
        .underline(color: Palette.lineStrong)
      }
      .threadFont(13.5, relativeTo: .footnote)
      .frame(minHeight: 20)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityHint(Text("Opens the pull request"))
    .task(id: url) {
      guard let references, let reference else { return }
      references.show([reference])
      defer { references.hide([reference]) }
      while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
    }
  }
}

/// A muted event line in the thread: an icon and a few gray words.
struct QuietLine: View {
  let icon: ImageResource
  let text: Text

  var body: some View {
    HStack(spacing: 7) {
      Image(icon: icon).font(Typography.icon(14)).accessibilityHidden(true)
      text.lineLimit(2)
    }
    .threadFont(13.5, relativeTo: .footnote)
    .foregroundStyle(Palette.threadMuted)
    .frame(minHeight: 24)
  }
}

/// Where another agent took the session over: a divider naming it and how many earlier turns it
/// was given, which opens on a gray box of what it was given, faded after a few lines, with Show
/// all; automatic quota-limit takeovers (`entry.atLimit`) draw the structured details table and
/// `Pick another` on the latest one.
struct TakeoverLine: View {
  let entry: TakeoverEntry
  let model: SessionModel
  @Environment(\.openInPlace) private var openInPlace
  @Environment(\.dynamicTypeSize) private var typeSize
  /// 默认折叠交接上下文，点击分隔条后再展开（与桌面端保持一致）
  @State private var open = false
  @State private var whole = false
  @State private var showCarried = false

  private var host: HostModel { model.host }

  var body: some View {
    if let details = entry.atLimit {
      atLimitBody(details)
    } else {
      manualBody
    }
  }

  private var manualBody: some View {
    let agent = host.agentName(entry.agentId)
    let carried = entry.carried.flatMap { $0.isEmpty ? nil : $0 }
    return VStack(spacing: 0) {
      Button {
        openInPlace { open.toggle() }
      } label: {
        ThreadDivider {
          AgentMark(entry.agentId, size: 14)
          Text(entry.turns > 0 ? "\(agent) took over · with \(entry.turns) earlier turns" : "\(agent) took over")
          if carried != nil {
            Image(icon: open ? .chevronUp : .chevronDown).font(Typography.icon(12))
              .foregroundStyle(Palette.threadFaint)
              .padding(.trailing, -3)
              .accessibilityHidden(true)
          }
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(carried == nil)
      .accessibilityAddTraits(carried == nil ? [] : .isButton)
      .accessibilityValue(carried == nil ? Text(verbatim: "") : open ? Text("Expanded") : Text("Collapsed"))
      if open, let carried {
        given(carried).padding(.top, 10).transition(.opacity.combined(with: .move(edge: .top)))
      }
    }
  }

  // MARK: Automatic quota-limit takeover

  private var isLatestTakeover: Bool {
    for item in model.entries.reversed() {
      if case .takeover(let other) = item { return other.id == entry.id }
    }
    return false
  }

  private var canPickOther: Bool {
    guard isLatestTakeover, let session = model.session else { return false }
    let idle =
      session.status == .ready || session.status == .closed
      || (session.status == .running && session.waitingBackground == true)
    return idle && session.heldOutside != true && host.state.isConnected
  }

  private func atLimitBody(_ details: AtLimitTakeoverDetails) -> some View {
    let toName = host.agentName(entry.agentId)
    let fromName = host.agents.first { $0.id == details.fromAgentId }?.name ?? details.fromAgentName
    let fromModel = details.fromModelName ?? details.fromModel
    let toModel = details.toModelName ?? details.toModel
    let fromEffort = details.fromEffort.map {
      AtLimitUI.effortName(host: host, agentId: details.fromAgentId, model: details.fromModel, effort: $0)
    }
    let toEffort = details.toEffort.map {
      AtLimitUI.effortName(host: host, agentId: entry.agentId, model: details.toModel, effort: $0)
    }
    let fromMode = details.fromMode.map { resolveModeName($0, agentId: details.fromAgentId) }
    let toMode = details.toMode.map { resolveModeName($0, agentId: entry.agentId) }
    let sameModel = fromModel == toModel
    let sameEffort = fromEffort == toEffort
    let sameMode = fromMode == toMode

    let why = atLimitWhy(details.reason, fromName: fromName)
    let change = atLimitChange(sameModel: sameModel, sameEffort: sameEffort, toModel: toModel, toEffort: toEffort)
    let subline1 = [why, change].compactMap { $0 }.joined(separator: " · ")
    let turnsLine: String? =
      entry.turns > 0
      ? String(
        localized: LocalizedStringResource(
          "atLimit.takeover.turns", defaultValue: "with \(entry.turns) earlier turns"))
      : nil

    return VStack(spacing: 0) {
      Button {
        openInPlace { open.toggle() }
      } label: {
        HStack(spacing: 10) {
          fadingRule(leading: true)
          HStack(spacing: 6) {
            AgentMark(details.fromAgentId, size: 16).accessibilityHidden(true)
            Image(icon: .arrowRight).font(Typography.icon(13)).foregroundStyle(Palette.threadMuted)
              .accessibilityHidden(true)
            AgentMark(entry.agentId, size: 16).accessibilityHidden(true)
            Text(
              LocalizedStringResource(
                "atLimit.takeover.headline", defaultValue: "\(AtLimitUI.spaceAfterLatin(toName)) took over")
            )
            .fontWeight(.medium)
            .foregroundStyle(Palette.threadInk)
            Image(icon: open ? .chevronUp : .chevronDown)
              .font(Typography.icon(13))
              .foregroundStyle(Palette.threadMuted)
              .accessibilityHidden(true)
          }
          .threadFont(14, relativeTo: .subheadline)
          .lineLimit(1)
          .layoutPriority(1)
          fadingRule(leading: false)
        }
        .frame(minHeight: 28)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(
        Text(
          LocalizedStringResource(
            "atLimit.takeover.a11y",
            defaultValue: "\(fromName) to \(toName), \(AtLimitUI.spaceAfterLatin(toName)) took over"))
      )
      .accessibilityValue(open ? Text("Expanded") : Text("Collapsed"))
      .accessibilityAddTraits(.isButton)

      VStack(spacing: 1) {
        if !subline1.isEmpty {
          Text(verbatim: subline1)
        }
        if let turnsLine {
          Text(verbatim: turnsLine)
        }
      }
      .threadFont(13, relativeTo: .caption)
      .foregroundStyle(Palette.threadMuted)
      .multilineTextAlignment(.center)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.top, 1)

      if open {
        atLimitDetailsBox(
          details: details,
          fromModel: fromModel, toModel: toModel, sameModel: sameModel,
          fromEffort: fromEffort, toEffort: toEffort, sameEffort: sameEffort,
          fromMode: fromMode, toMode: toMode, sameMode: sameMode
        )
        .padding(.top, 11)
        .transition(.opacity.combined(with: .move(edge: .top)))
      }
    }
    #if DEBUG
      .task {
        if UserDefaults.standard.bool(forKey: "KettuAtLimitExpandTakeover") {
          open = true
        }
      }
    #endif
  }

  private func fadingRule(leading: Bool) -> some View {
    LinearGradient(
      colors: [Palette.lineStrong.opacity(0), Palette.lineStrong],
      startPoint: leading ? .leading : .trailing,
      endPoint: leading ? .trailing : .leading
    )
    .frame(height: 0.5)
  }

  private func atLimitDetailsBox(
    details: AtLimitTakeoverDetails,
    fromModel: String?, toModel: String?, sameModel: Bool,
    fromEffort: String?, toEffort: String?, sameEffort: Bool,
    fromMode: String?, toMode: String?, sameMode: Bool
  ) -> some View {
    let carried = entry.carried.flatMap { $0.isEmpty ? nil : $0 }
    let now = Date.now.timeIntervalSince1970 * 1000
    let pickMarks = AtLimitUI.switchableMarks(
      host: host,
      currentAgentId: model.session?.agentId ?? entry.agentId,
      skipped: details.skipped,
      now: now)

    var rows: [(id: String, label: Text, content: AnyView)] = []

    let localAt = host.clock.local(details.at)
    let timeText: String =
      Calendar.current.isDateInToday(UsageFormat.date(localAt))
      ? UsageFormat.clock(localAt) : UsageFormat.monthDayTime(localAt)
    rows.append(("time", Text("Time"), AnyView(Text(verbatim: timeText).monospacedDigit())))

    if fromModel != nil || toModel != nil {
      let text = changedValue(from: fromModel, to: toModel, same: sameModel)
      rows.append(("model", Text("Model"), AnyView(Text(verbatim: text))))
    }
    if fromEffort != nil || toEffort != nil {
      let text = changedValue(from: fromEffort, to: toEffort, same: sameEffort)
      rows.append(("effort", Text("Reasoning effort"), AnyView(Text(verbatim: text))))
    }
    if fromMode != nil || toMode != nil {
      let text = changedValue(from: fromMode, to: toMode, same: sameMode)
      rows.append(("permissions", Text("Permissions"), AnyView(Text(verbatim: text))))
    }
    if !details.skipped.isEmpty {
      rows.append(
        (
          "skipped", Text(LocalizedStringResource("atLimit.takeover.skipped", defaultValue: "Skipped")),
          AnyView(
            VStack(alignment: .leading, spacing: 5) {
              ForEach(Array(details.skipped.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                  AgentMark(item.agentId, size: 15)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2.5 }
                    .accessibilityHidden(true)
                  Text(verbatim: skippedItemText(item, at: details.at))
                }
              }
            })
        ))
    }

    let carriedSummary =
      (entry.omitted ?? 0) > 0
      ? String(localized: "Original request and recent turns; it can read earlier ones itself")
      : String(localized: "The full earlier conversation")
    rows.append(
      (
        "carried", Text("Carried over"),
        AnyView(
          VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: carriedSummary)
            if carried != nil {
              Button {
                openInPlace { showCarried.toggle() }
              } label: {
                Text(showCarried ? "Hide what it was given" : "Read what it was given")
                  .foregroundStyle(Palette.control)
              }
              .buttonStyle(.plain)
            }
          })
      ))

    if details.crossHarness, let dropped = details.droppedSubagents, dropped > 0 {
      let text = String(
        localized: LocalizedStringResource(
          "atLimit.takeover.droppedSubagents",
          defaultValue: "\(dropped) running subagents; it will continue from existing changes"))
      rows.append(("notCarried", Text("Not carried"), AnyView(Text(verbatim: text))))
    }

    return VStack(alignment: .leading, spacing: 0) {
      ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
        if index > 0 {
          Rectangle().fill(Palette.line).frame(height: 0.5)
        }
        detailRow(label: row.label) { row.content }
      }

      if showCarried, let carried {
        given(carried)
          .padding(.top, 6)
          .padding(.bottom, 8)
      }

      if canPickOther {
        Button {
          model.choosingAgent = true
        } label: {
          HStack(spacing: 6) {
            SwitchAgentMarks(agentIds: pickMarks)
            Text("Pick another")
          }
        }
        .buttonStyle(KettuButtonStyle(kind: .secondary, size: .small))
        .padding(.top, 8)
      }
    }
    .padding(.horizontal, 14)
    .padding(.top, 3)
    .padding(.bottom, 14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
  }

  @ViewBuilder
  private func detailRow<Content: View>(label: Text, @ViewBuilder content: () -> Content) -> some View {
    if typeSize.isAccessibilitySize {
      VStack(alignment: .leading, spacing: 3) {
        label.foregroundStyle(Palette.ink3)
        content().foregroundStyle(Palette.threadInk)
      }
      .threadFont(14, relativeTo: .footnote)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.vertical, 9)
    } else {
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        label
          .foregroundStyle(Palette.ink3)
          .frame(width: 74, alignment: .leading)
        content()
          .foregroundStyle(Palette.threadInk)
          .frame(maxWidth: .infinity, alignment: .leading)
          .fixedSize(horizontal: false, vertical: true)
      }
      .threadFont(14, relativeTo: .footnote)
      .padding(.vertical, 9)
    }
  }

  private func changedValue(from: String?, to: String?, same: Bool) -> String {
    if same {
      let value = to ?? from ?? ""
      return String(localized: "\(value), unchanged")
    }
    if let from, let to {
      return String(
        localized: LocalizedStringResource("atLimit.takeover.changed", defaultValue: "\(from) → \(to)"))
    }
    return to ?? from ?? ""
  }

  private func atLimitWhy(_ reason: String, fromName: String) -> String {
    let spaced = AtLimitUI.spaceAfterLatin(fromName)
    switch reason {
    case "disabled": return String(localized: "\(spaced) is turned off")
    case "revoked": return String(localized: "\(spaced) needs sign-in")
    default: return String(localized: "\(spaced) ran out of quota")
    }
  }

  private func atLimitChange(sameModel: Bool, sameEffort: Bool, toModel: String?, toEffort: String?) -> String? {
    if sameModel && sameEffort {
      return String(localized: "same model and effort")
    }
    if sameModel, let toEffort {
      return String(localized: "effort set to \(toEffort)")
    }
    if let toModel, let toEffort {
      return String(localized: "model switched to \(toModel) · \(toEffort)")
    }
    if let toModel {
      return String(localized: "model switched to \(toModel)")
    }
    return nil
  }

  private func skippedItemText(_ item: AtLimitSkippedStep, at: Double) -> String {
    let name = item.agentName ?? host.agentName(item.agentId)
    let reason: String =
      switch item.reason {
      case "exhausted":
        if let resetsAt = item.resetsAt {
          String(localized: "quota used up, resets \(UsageFormat.reset(resetsAt))")
        } else {
          String(localized: "quota used up")
        }
      case "signed_out": String(localized: "signed out")
      case "disabled": String(localized: "turned off")
      case "missing": String(localized: LocalizedStringResource("atLimit.skip.missing", defaultValue: "removed"))
      case "unavailable": String(localized: "unavailable")
      case "model_unavailable":
        String(localized: LocalizedStringResource("atLimit.skip.modelUnavailable", defaultValue: "model unavailable"))
      case "tried": String(localized: "already tried")
      default: item.reason
      }
    return String(localized: "\(name) (\(reason))")
  }

  private func resolveModeName(_ value: String, agentId: String) -> String {
    let opts = host.agentOptions.first { $0.agentId == agentId }?.config
    let modeOpt = opts?.first { $0.category == .mode && $0.type == "select" }
    return modeOpt?.choices?.first { $0.value == value }?.name ?? value
  }

  private func given(_ carried: String) -> some View {
    let turns = CarriedTurn.parse(carried)
    return VStack(alignment: .leading, spacing: 0) {
      if let how {
        HStack(spacing: 6) { how }
          .threadFont(13, relativeTo: .footnote)
          .foregroundStyle(Palette.threadText)
          .lineLimit(2)
          .padding(.bottom, 8)
          .frame(maxWidth: .infinity, alignment: .leading)
          .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 0.5) }
          .padding(.bottom, 8)
      }
      VStack(alignment: .leading, spacing: 5) {
        if turns.isEmpty {
          Text(verbatim: carried)
        } else {
          ForEach(Array(turns.enumerated()), id: \.offset) { _, turn in
            Text(
              "\(Text(verbatim: turn.speaker ?? String(localized: "You")).fontWeight(.medium).foregroundStyle(Palette.threadInk))  \(Text(verbatim: turn.text))"
            )
          }
        }
      }
      .threadFont(13.5, relativeTo: .footnote)
      .foregroundStyle(Palette.threadMuted)
      .lineSpacing(2)
      .textSelection(.enabled)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, maxHeight: whole ? nil : 66, alignment: .topLeading)
      .clipped()
      .overlay(alignment: .bottom) {
        if !whole {
          LinearGradient(colors: [Palette.subtle.opacity(0), Palette.subtle], startPoint: .top, endPoint: .bottom)
            .frame(height: 34)
            .allowsHitTesting(false)
        }
      }
      Button {
        openInPlace { whole.toggle() }
      } label: {
        HStack(spacing: 4) {
          Image(icon: whole ? .chevronUp : .chevronDown).font(Typography.icon(13))
          if whole { Text("Show less") } else { Text("Show all it was given") }
        }
        .threadFont(13, .medium, relativeTo: .footnote)
        .foregroundStyle(Palette.threadText)
        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    }
    .padding(.horizontal, 12)
    .padding(.top, 10)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
  }

  private var how: Text? {
    if entry.summarize == true { return Text("Asked to summarize the conversation before carrying on") }
    if let omitted = entry.omitted, omitted > 0 {
      return Text("\(omitted) earlier turns were left out; it can read them with the history tool.")
    }
    return nil
  }
}

/// A turn of the conversation an agent was given when it took over, as Kettu writes it: a
/// "[Turn N, who]" line, then what was said.
struct CarriedTurn {
  /// Who spoke, nil for the user.
  let speaker: String?
  let text: String

  static func parse(_ carried: String) -> [CarriedTurn] {
    var turns: [(speaker: String?, lines: [String])] = []
    for line in carried.split(separator: "\n", omittingEmptySubsequences: false) {
      if line.hasPrefix("<earlier_conversation") || line.hasPrefix("</earlier_conversation") { continue }
      if line.hasPrefix("[Turn "), line.hasSuffix("]"), let comma = line.firstIndex(of: ",") {
        let who = line[line.index(after: comma)..<line.index(before: line.endIndex)]
          .trimmingCharacters(in: .whitespaces)
        turns.append((who == "the user" ? nil : who, []))
      } else if !turns.isEmpty {
        turns[turns.count - 1].lines.append(String(line))
      }
    }
    return turns.map {
      CarriedTurn(
        speaker: $0.speaker,
        text: $0.lines.joined(separator: " ").split(separator: " ", omittingEmptySubsequences: true)
          .joined(separator: " "))
    }
  }
}

/// Where the conversation was compacted, a divider; when the agent kept a summary, the pill opens it.
struct CompactionMarker: View {
  let entry: CompactionEntry
  @State private var showing = false

  private var labelText: LocalizedStringKey {
    switch entry.trigger {
    case "idle":
      switch entry.status {
      case "in_progress": "Compacting context automatically while idle…"
      case "failed": "Couldn't compact the context automatically while idle"
      case "cancelled": "Automatic compaction while idle cancelled"
      default: "Context compacted automatically while idle"
      }
    case "threshold":
      switch entry.status {
      case "in_progress": "Context reached threshold, compacting automatically…"
      case "failed": "Couldn't compact the context automatically at threshold"
      case "cancelled": "Automatic compaction at threshold cancelled"
      default: "Context compacted automatically at threshold"
      }
    case "user":
      switch entry.status {
      case "in_progress": "Compacting context…"
      case "failed": "Couldn't compact the context"
      case "cancelled": "Compaction cancelled"
      default: "Context compacted at your request"
      }
    default:
      switch entry.status {
      case "in_progress": "Compacting context…"
      case "failed": "Couldn't compact the context"
      case "cancelled": "Compaction cancelled"
      default: "Context compacted"
      }
    }
  }

  var body: some View {
    let summary = !entry.summary.isEmpty && entry.status == "completed"
    Button {
      showing = true
    } label: {
      ThreadDivider {
        DividerIcon(icon: .compact)
        if entry.status == "in_progress" {
          Text(labelText).shimmering()
        } else {
          Text(labelText)
        }
        if summary {
          Image(icon: .chevronDown).font(Typography.icon(12)).foregroundStyle(Palette.threadFaint)
            .padding(.trailing, -3)
            .accessibilityHidden(true)
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(!summary)
    .accessibilityHint(summary ? Text("Shows the summary it kept") : Text(verbatim: ""))
    .drawer(isPresented: $showing) { CompactionSummary(summary: entry.summary) }
  }
}

private struct CompactionSummary: View {
  let summary: String

  var body: some View {
    VStack(spacing: 0) {
      DrawerHead(title: Text("Summary"))
      DrawerScroll {
        MarkdownText(markdown: summary).padding(.horizontal, 20).padding(.bottom, 20)
      }
    }
    .drawerHeight(.half(440, tall: 760), fill: Palette.card)
  }
}

/// An artifact the agent wrote, as a small card: its page over a soft glow in its kind's colors,
/// its title, what the write did with its versions, and Open. An update lays its page over the one
/// before and says what changed; an artifact since deleted dims, says how long Recently deleted
/// keeps it and offers Restore, and one deleted for good offers nothing. A long press offers Open,
/// Version history and Share.
struct ThreadArtifactCard: View {
  let entry: ArtifactEntry
  let model: SessionModel
  @Environment(AppModel.self) private var app
  @State private var artifact: ArtifactSummary?
  @State private var standing: Standing = .live
  @State private var versions: [VersionSummary]?
  @State private var restoring = false

  /// Where the artifact stands now.
  enum Standing { case live, deleted, erased }

  private var host: HostModel { model.host }
  private var live: Bool { standing == .live }
  private var isWriting: Bool { live && artifact?.editing.contains(model.id) == true }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    Group {
      if live {
        // A button rather than a link, which a list row would give a disclosure chevron.
        Button {
          app.open(.artifact(hostId: host.id, id: entry.artifactId, sheet: nil))
        } label: {
          card
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the artifact")
        .contentShape(.contextMenuPreview, shape)
        .contextMenu { menu }
      } else {
        card
      }
    }
    .task(id: "\(entry.artifactId):\(entry.version ?? 0):\(entry.writes):\(model.session?.isActivelyRunning == true)") {
      await read()
    }
  }

  private var card: some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    return HStack(spacing: 12) {
      thumbnail
      VStack(alignment: .leading, spacing: 2) {
        Text(artifact?.title ?? entry.title)
          .threadFont(15, .semibold, relativeTo: .subheadline)
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        detailRow
        if let note, live {
          Text(verbatim: note).threadFont(12.5, relativeTo: .caption).foregroundStyle(Palette.ink2).lineLimit(1)
        }
      }
      Spacer(minLength: 4)
      switch standing {
      case .live: button(Text("Open"))
      case .deleted:
        Button {
          Task { await restore() }
        } label: {
          button(Text("Restore"))
        }
        .buttonStyle(.plain)
        .disabled(restoring || !host.state.isConnected)
      case .erased: EmptyView()
      }
    }
    .padding(.leading, 12)
    .padding(.trailing, 10)
    .padding(.vertical, 10)
    .raised(.card, in: shape)
    .overlay {
      if isWriting {
        shape.strokeBorder(Palette.control.opacity(0.45), lineWidth: 1)
      }
    }
    .opacity(live ? 1 : 0.55)
    .contentShape(shape)
  }

  @ViewBuilder
  private var detailRow: some View {
    if isWriting {
      HStack(spacing: 5) {
        if let artifact {
          Text(verbatim: artifact.kind.shortName)
            .foregroundStyle(Palette.ink3)
          Text(verbatim: "·")
            .foregroundStyle(Palette.ink3)
        }
        DotMatrix(phase: .write, size: 10, tint: Palette.control)
        Text("Writing…")
          .fontWeight(.medium)
          .foregroundStyle(Palette.control)
        if let v = entry.version ?? artifact?.version {
          Text(verbatim: "· v\(v)")
            .foregroundStyle(Palette.ink3)
        }
      }
      .threadFont(12.5, relativeTo: .caption)
      .lineLimit(1)
    } else {
      Text(verbatim: detail)
        .threadFont(12.5, relativeTo: .caption)
        .foregroundStyle(Palette.ink3)
        .lineLimit(1)
    }
  }

  private func button(_ title: Text) -> some View {
    title
      .threadFont(14, .semibold, relativeTo: .subheadline)
      .foregroundStyle(Palette.ink)
      .padding(.horizontal, 12)
      .frame(minHeight: 32)
      .raised(.control, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
  }

  @ViewBuilder private var menu: some View {
    Button {
      app.open(.artifact(hostId: host.id, id: entry.artifactId, sheet: nil))
    } label: {
      Label {
        Text("Open")
      } icon: {
        Image(icon: .openLink)
      }
    }
    Button {
      app.open(.artifact(hostId: host.id, id: entry.artifactId, sheet: .versions))
    } label: {
      Label {
        Text("Version history")
      } icon: {
        Image(icon: .history)
      }
    }
    Button {
      app.open(.artifact(hostId: host.id, id: entry.artifactId, sheet: .share))
    } label: {
      Label {
        Text("Share…")
      } icon: {
        Image(icon: .share)
      }
    }
  }

  /// The page lying over its kind's glow, with distinct geometry per kind (Page, Canvas, Document,
  /// Slides), stacked over the previous card on update; keeps the previous preview during `Writing…`.
  private var thumbnail: some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    let page = RoundedRectangle(cornerRadius: 4, style: .continuous)
    let kind = artifact?.kind ?? .web
    let frameInsets: EdgeInsets =
      switch kind {
      case .slides: EdgeInsets(top: 10, leading: 7, bottom: 10, trailing: 7)
      case .sheet: EdgeInsets(top: 10, leading: 7, bottom: 10, trailing: 7)
      case .document: EdgeInsets(top: 8, leading: 18, bottom: -6, trailing: 18)
      case .canvas: EdgeInsets(top: 8, leading: 10, bottom: 8, trailing: 10)
      case .web: EdgeInsets(top: 9, leading: 14, bottom: -6, trailing: 14)
      }
    return ZStack(alignment: kind == .slides || kind == .canvas ? .center : .top) {
      Palette.codeBlock
      if let artifact, live {
        ArtifactGlow(kind: artifact.kind, blur: 10)
        if kind == .canvas {
          canvasDotBackdrop
        }
        if stacked {
          Color.clear.raised(.card, in: page).padding(frameInsets)
            .rotationEffect(.degrees(-5)).offset(x: -4, y: 2)
        }
        ArtifactThumbnail(host: host, artifact: artifact)
          .clipShape(page)
          .overlay(page.strokeBorder(Palette.line, lineWidth: 0.5))
          .padding(frameInsets)
      } else {
        if live {
          RadialGradient(
            colors: [Palette.fox.opacity(0.26), .clear], center: UnitPoint(x: 0.3, y: 1), startRadius: 0, endRadius: 46)
        }
        Color.clear
          .raised(.card, in: page)
          .padding(frameInsets)
      }
    }
    .frame(width: 74, height: 54)
    .clipShape(shape)
    .overlay(alignment: .bottomTrailing) {
      if let artifact, live {
        Image(icon: artifact.kind.tileIcon)
          .font(Typography.icon(9.5, .semibold))
          .foregroundStyle(artifact.kind.color)
          .frame(width: 18, height: 18)
          .background(Palette.card.opacity(0.92), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
          .padding(3)
      }
    }
    .saturation(live ? 1 : 0)
    .accessibilityHidden(true)
  }

  /// Subtle dotted grid behind Canvas thumbnails distinguishing them visually from Page/Document/Slides.
  private var canvasDotBackdrop: some View {
    Canvas { context, size in
      let step: CGFloat = 7
      var y: CGFloat = 4
      while y < size.height {
        var x: CGFloat = 4
        while x < size.width {
          context.fill(
            Path(ellipseIn: CGRect(x: x, y: y, width: 1.2, height: 1.2)), with: .color(Palette.ink3.opacity(0.22)))
          x += step
        }
        y += step
      }
    }
    .allowsHitTesting(false)
  }

  /// An update lays its page over the one before.
  private var stacked: Bool { entry.action == "update" || entry.action == "restore" }

  /// The version this write recorded, as the host keeps it.
  private var version: VersionSummary? { versions?.first { $0.version == entry.version } }

  /// What the update says it changed.
  private var note: String? {
    guard entry.action == "update", let note = version?.note, !note.isEmpty else { return nil }
    return note
  }

  /// "Web page · Created · v1 · 9:20 AM", "Updated · v2 → v4 · 9:20 AM", "Deleted · 29 days left".
  private var detail: String {
    if entry.action == "delete" || !live {
      if standing == .erased { return String(localized: "Deleted permanently") }
      var parts = [String(localized: "Deleted")]
      if let deletedAt = artifact?.deletedAt {
        let days = Artifacts.daysLeft(deletedAt: deletedAt, now: Date.now.timeIntervalSince1970 * 1000)
        parts.append(String(localized: "\(days) days left"))
      }
      return parts.joined(separator: " · ")
    }
    var parts: [String] = []
    if entry.action == "create", let artifact { parts.append(artifact.kind.name) }
    switch entry.action {
    case "create": parts.append(String(localized: "Created"))
    case "restore": parts.append(String(localized: "Restored"))
    default: parts.append(String(localized: "Updated"))
    }
    if let to = entry.version {
      if entry.action == "update", let from = versionBefore(to) {
        parts.append("v\(from) → v\(to)")
      } else {
        parts.append("v\(to)")
      }
    }
    let at = version?.createdAt ?? (artifact?.version == entry.version ? artifact?.updatedAt : nil)
    if let at { parts.append(Date(timeIntervalSince1970: at / 1000).formatted(date: .omitted, time: .shortened)) }
    return parts.joined(separator: " · ")
  }

  /// The version before the turn's first write: past the session's own writes of the turn,
  /// skipping any other's between them; until the versions are read, as if each write made one.
  private func versionBefore(_ to: Int) -> Int? {
    guard let versions else { return to - entry.writes >= 1 ? to - entry.writes : nil }
    var left = entry.writes
    for item in versions.filter({ $0.version <= to }).sorted(by: { $0.version > $1.version }) {
      if left == 0 { return item.version }
      if item.author == model.id { left -= 1 }
    }
    return nil
  }

  private func read() async {
    // Gone for good only once both lists say so.
    guard let list = try? await host.client.artifacts() else { return }
    if let found = list.first(where: { $0.id == entry.artifactId }) {
      artifact = found
      standing = .live
    } else {
      guard let deleted = try? await host.client.artifacts(deleted: true) else { return }
      artifact = deleted.first { $0.id == entry.artifactId }
      standing = artifact == nil ? .erased : .deleted
    }
    if live, entry.action == "update" || entry.action == "restore", entry.version != nil, versions == nil {
      versions = try? await host.client.artifactVersions(entry.artifactId)
    }
  }

  private func restore() async {
    restoring = true
    defer { restoring = false }
    do {
      try await host.client.undeleteArtifact(entry.artifactId)
      await read()
    } catch {
      model.fail(error)
    }
  }
}

/// An item of a kind this app can't show, such as one from a newer host: where it can be seen, in a
/// dashed box.
struct UnsupportedCard: View {
  let computer: String

  var body: some View {
    HStack(alignment: .top, spacing: 11) {
      Image(icon: .unavailable).font(Typography.icon(16)).foregroundStyle(Palette.threadFaint)
        .padding(.top, 1)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 0) {
        Text("Shown only on \(computer)").fontWeight(.medium).foregroundStyle(Palette.threadText)
        Text("This app can't show this entry. Open the session on \(computer) to see it.")
          .foregroundStyle(Palette.threadMuted)
      }
      .fixedSize(horizontal: false, vertical: true)
    }
    .threadFont(14, relativeTo: .subheadline)
    .lineSpacing(1.5)
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .overlay {
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .strokeBorder(Palette.lineStrong, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
    }
    .accessibilityElement(children: .combine)
  }
}

/// Where the reply will appear while a turn runs: the nine dots acting out what it does, then
/// what that is, how long the turn has run and the tokens it has used. A turn waiting for the user
/// shows the solid orange dot and what it waits for.
struct RunStatusLine: View {
  let session: SessionView
  let run: RunActivity
  let host: HostModel

  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { context in
      HStack(spacing: 8) {
        let tokens = tokens
        if session.status == .awaitingPermission {
          WaitDot()
          line([elapsed(at: context.date), waiting, tokens]).monospacedDigit().lineLimit(1)
        } else {
          let (phase, text) = activity
          DotMatrix(phase: phase, size: 14)
          line([text, elapsed(at: context.date), tokens]).monospacedDigit().lineLimit(1)
        }
        Spacer(minLength: 0)
      }
      .threadFont(14, relativeTo: .subheadline)
      .foregroundStyle(Palette.threadMuted)
      .frame(minHeight: 24)
    }
    .accessibilityElement(children: .combine)
  }

  /// What the turn waits for: an answer to its questions or a request's card, an approval, or a
  /// step only the user can do.
  private var waiting: String {
    switch run.waiting {
    case .answer: String(localized: "Waiting for your answer")
    case .you: String(localized: "Waiting for you")
    case .control(let step): ControlSurface.waiting(step)
    case .approval, nil: String(localized: "Waiting for your approval")
    }
  }

  /// What the turn is doing: its sub-agents while one of them runs, when the card of one came
  /// after its latest step still going; else that step.
  private var activity: (DotMatrix.Phase, String) {
    if let sessions = run.subagents {
      let running = sessions.count { host.summary($0)?.status.isRunning == true }
      if running > 0 {
        return (.think, String(localized: "Waiting for \(running) sub-agents"))
      }
    }
    switch run.step {
    case .tool(let kind, let file, let same):
      switch kind {
      case .edit, .delete, .move:
        return (.edit, file.map { String(localized: "Editing \($0)") } ?? String(localized: "Editing files"))
      case .read:
        return (.read, file.map { String(localized: "Reading \($0)") } ?? String(localized: "Reading files"))
      case .search: return (.search, String(localized: "Searching"))
      case .fetch: return (.fetch, String(localized: "Fetching a page"))
      case .think: return (.think, String(localized: "Thinking"))
      default: return (.chase, WorkSummary.capitalized(WorkSummary.running(kind, count: same)))
      }
    case .compacting: return (.compact, String(localized: "Compacting context"))
    case .thinking: return (.think, String(localized: "Thinking"))
    case .writing: return (.write, String(localized: "Writing"))
    case .working: return (.think, String(localized: "Working"))
    }
  }

  /// "Editing · 42s · 6.1k tokens", the dots between them half as strong.
  private func line(_ parts: [String?]) -> Text {
    let parts = parts.compactMap(\.self)
    return parts.dropFirst().reduce(Text(verbatim: parts.first ?? "")) { line, part in
      Text("\(line)\(Text(verbatim: "  ·  ").foregroundStyle(Palette.threadMuted.opacity(0.5)))\(Text(verbatim: part))")
    }
  }

  private func elapsed(at date: Date) -> String? {
    session.turnStartedAt.map { Elapsed.text(date.timeIntervalSince1970 - host.clock.local($0) / 1000) }
  }

  /// The context the turn has added.
  private var tokens: String? {
    guard let used = session.usage?.used, let start = session.turnStartUsed, used > start else { return nil }
    return TokenCount.text(used - start)
  }
}

/// What a running turn does, read from the thread when its entries or its session change, so the
/// status line is not drawn again for each batch of a reply being written.
struct RunActivity: Equatable {
  enum Step: Equatable {
    /// The latest step still going: its kind, the file it works on and how many of its kind go on
    /// in the thread.
    case tool(ToolEntry.Kind, file: String?, same: Int)
    case compacting, thinking, writing, working
  }

  enum Waiting: Equatable {
    case answer, approval, you
    case control(ControlAskEntry.Step)
  }

  var step = Step.working
  /// The thread's sub-agents, by session, when the card of one came after that step: the line
  /// waits for those still running first.
  var subagents: [String]?
  /// What a session waiting for the user waits for.
  var waiting: Waiting?

  init() {}

  /// `active` counts the thread's steps still going of a kind and `subagents` gives its
  /// sub-agents' sessions; `waits` is whether the session waits for the user.
  init(_ entries: [ThreadEntry], active: (ToolEntry.Kind) -> Int, subagents: () -> [String], waits: Bool) {
    var sawSubagent = false
    search: for entry in entries.reversed() {
      switch entry {
      case .tool(let tool) where tool.isActive:
        step = .tool(tool.kind, file: tool.path.map { ($0 as NSString).lastPathComponent }, same: active(tool.kind))
        break search
      case .compaction(let compaction) where compaction.status == "in_progress":
        step = .compacting
        break search
      case .thought(let thought) where thought.streaming:
        step = .thinking
        break search
      case .agent(let agent) where agent.streaming:
        step = .writing
        break search
      case .subagent:
        sawSubagent = true
      case .user:
        step = .thinking
        break search
      default:
        continue
      }
    }
    self.subagents = sawSubagent ? subagents() : nil
    if waits { waiting = Self.waiting(entries) }
  }

  private static func waiting(_ entries: [ThreadEntry]) -> Waiting {
    for entry in entries.reversed() {
      switch entry {
      case .tool(let tool):
        guard let permission = tool.permission else { continue }
        return permission.questions?.isEmpty == false || permission.elicitation != nil ? .answer : .approval
      case .controlAsk(let ask) where ask.outcome == nil:
        return .control(ask.step)
      case .hostRequest(let request) where request.answer == nil:
        if case .computerSetup = request.subject { return .you }
        return .answer
      case .deviceAccess(let access) where access.decision == nil: return .answer
      case .mcpChange(let change) where change.outcome == nil: return .approval
      case .extensionChange(let change) where change.outcome == nil: return .approval
      case .botChange(let change) where change.outcome == nil: return .approval
      case .botTargetAccess(let ask) where ask.outcome == nil: return .approval
      case .botSshAccess(let ask) where ask.outcome == nil: return .approval
      case .sshAccess(let ask) where ask.outcome == nil: return .approval
      case .sshExec(let exec) where exec.phase == .pendingExec || exec.phase == .pendingRollout: return .approval
      case .botChannelReply(let reply) where reply.state == .waiting: return .approval
      case .botWorkRequest(let req) where req.waits: return .approval
      case .routineChange(let change) where change.outcome == nil: return .approval
      case .projectHooks(let hooks) where hooks.decision == nil: return .answer
      case .marketPublish(let publish) where publish.outcome == nil: return .answer
      case .settingsChange(let change) where change.asked && change.outcome == nil: return .approval
      case .surfaceAccess(let access) where access.decision == nil: return .approval
      case .genui(let card) where card.status == .waiting: return .answer
      case .decision(let decision) where decision.isBlockingWaiting: return .answer
      case .fileAccess(let access) where access.isWaitingTool: return .you
      default: continue
      }
    }
    return .approval
  }
}

extension ToolEntry {
  var kindIcon: ImageResource {
    if let mcp = ToolName.of(self, projectPath: nil, session: { _ in nil }) { return mcp.icon }
    return switch toolKind {
    case .read: .fileView
    case .edit, .move: .fileEdit
    case .delete: .trash
    case .search: .search
    case .execute: .terminal
    case .fetch: .web
    case .think: .brain
    case .switchMode: .plan
    case .other: .sparkles
    }
  }

  /// The step's verb on the timeline.
  var verb: String {
    switch toolKind {
    case .read: String(localized: "Read")
    case .edit: String(localized: "Edit")
    case .delete: String(localized: "Delete")
    case .move: String(localized: "Move")
    case .search: String(localized: "Search")
    case .execute: String(localized: "Run")
    case .fetch: String(localized: "Fetch")
    case .think: String(localized: "Think")
    case .switchMode, .other: label ?? title
    }
  }

  /// What the step acted on: a file's name alone, a command as typed, a parsed search/fetch target,
  /// or the tool's own title.
  var target: String {
    stepTarget(verb: verb)
  }
}

/// An answered request as its tool row with the answer's tag; a request that ran a tool opens into
/// its Tool Call Card, by itself when it failed.
struct AnsweredStep: View {
  let tool: ToolEntry
  let model: SessionModel

  @Environment(\.openInPlace) private var openInPlace
  /// 仅失败且非用户拒绝的工具默认展开；运行中默认折叠为精炼摘要。
  private var defaultOpen: Bool {
    tool.status == .failed && !Self.denied(tool) && ToolCallCard.hasDetails(tool)
  }

  /// 按 `entryId` 持久化记住展开状态，后续增量流式输出不丢失展开/收起状态。
  private var open: Bool {
    model.isToolExpanded(tool.id, defaultOpen: defaultOpen)
  }

  /// The user said no: the agent's tool then ends as failed, which is not a failure to show.
  static func denied(_ tool: ToolEntry) -> Bool {
    if case .answered(_, let kind, _) = tool.permissionResult { return !kind.allows }
    return false
  }

  var body: some View {
    let preview = (!open && tool.isActive) ? toolOutputTailPreview(from: tool.content, maxLines: 2) : []
    VStack(alignment: .leading, spacing: 4) {
      AnsweredLine(
        tool: tool, thisDevice: model.host.deviceName, details: ranTool ? { toggle() } : nil, detailsOpen: open)
      // 授权后正在运行中的长工具调用：默认折叠，展示实时运行耗时与最新 1–2 行输出预览，点击展开看实时尾窗
      if !open && tool.isActive && (!preview.isEmpty || model.toolTimes.start(of: tool.id) != nil) {
        Button {
          if ranTool { toggle() }
        } label: {
          VStack(alignment: .leading, spacing: 3) {
            if let started = model.toolTimes.start(of: tool.id) {
              TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(verbatim: StepTime.text(context.date.timeIntervalSince(started).rounded(.down)))
                  .threadFont(12, relativeTo: .caption)
                  .monospacedDigit()
                  .foregroundStyle(Palette.control)
              }
            }
            if !preview.isEmpty {
              ToolOutputTailPreview(lines: preview)
            }
          }
          .padding(.leading, WorkMetrics.tile + WorkMetrics.gap)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!ranTool)
      }
      if open && ranTool {
        ToolCallCard(tool: tool, model: model) { toggle() }
      }
    }
  }

  /// A tool that ran and gave something back, or an approved plan; questions open their own answers.
  private var ranTool: Bool {
    var asked = false
    if case .answered(_, _, let details) = tool.permissionResult { asked = details?.questions != nil }
    return !asked && !Self.denied(tool) && ToolCallCard.hasDetails(tool)
  }

  private func toggle() {
    openInPlace { model.toggleToolExpanded(tool.id, defaultOpen: defaultOpen) }
  }
}
