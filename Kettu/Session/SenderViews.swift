import KettuKit
import SwiftUI

/// A message another session's agent sent, or one Kettu wrote, as a right-aligned quoted card on
/// the input side of the thread, headed by the sender's mark and title. Sub-agent instructions pass
/// `wide: true` to stay full-width. A tap on the head opens the sender's session.
struct QuotedMessage: View {
  let entry: UserEntry
  let model: SessionModel
  /// Across the column, as a sub-agent's instructions are.
  var wide = false
  /// The head's words in place of the sender's title.
  var heading: String?
  /// The agent whose mark heads it, when no sender names one.
  var markAgent: String?
  @Environment(\.sessionUserBubbleLeadingInset) private var bubbleLeadingInset

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
    let (shown, sent) = SentSessions.read(entry.content.plainText, in: model.summary?.projectPath)
    let card = VStack(alignment: .leading, spacing: 6) {
      QuotedMessageHead(entry: entry, host: model.host, heading: heading, markAgent: markAgent)
      MarkdownText(
        markdown: shown, font: .system(size: 15.5), projectPath: model.folder, selectsText: false, sent: sent
      )
      .foregroundStyle(Palette.prose)
      .fixedSize(horizontal: false, vertical: true)
    }
    .padding(.horizontal, 12)
    .padding(.top, 10)
    .padding(.bottom, 12)
    .frame(maxWidth: wide ? .infinity : nil, alignment: .leading)

    Group {
      if wide {
        card.raised(.card, in: shape)
      } else {
        card.background(Palette.subtle, in: shape)
      }
    }
    .contentShape(.contextMenuPreview, shape)
    .contextMenu {
      Button {
        UIPasteboard.general.string = SessionMentions.visibleText(entry.content.plainText)
      } label: {
        Label {
          Text("Copy")
        } icon: {
          Image(icon: .copy)
        }
      }
    }
    .padding(.leading, wide ? 0 : bubbleLeadingInset)
    .frame(maxWidth: .infinity, alignment: wide ? .leading : .trailing)
  }
}

/// The head of a quoted message, a view of its own so that only it reads the sender's summary,
/// which changes with the sender's every step, and the text under it is not drawn again with it.
private struct QuotedMessageHead: View {
  let entry: UserEntry
  let host: HostModel
  let heading: String?
  let markAgent: String?
  @Environment(AppModel.self) private var app

  private var sender: SessionSummary? { entry.from.flatMap { host.summary($0.sessionId) } }

  var body: some View {
    let bot = entry.from?.bot
    let row = HStack(spacing: 7) {
      if let bot {
        BotAvatarView(
          avatar: bot.avatar ?? .preset(preset: .fox, palette: .fox), size: 18, host: host, botId: bot.id,
          fallbackName: bot.name)
      } else if entry.kettu == true {
        Image(.appIconPreviewKettu).resizable().frame(width: 18, height: 18)
          .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
          .accessibilityHidden(true)
      } else if let agentId = sender?.agentId ?? markAgent {
        AgentMark(agentId, size: 14)
      }
      Text(verbatim: title)
        .threadFont(13, .medium, relativeTo: .footnote)
        .foregroundStyle(Palette.threadInk)
        .lineLimit(1)
      if entry.from != nil && heading == nil {
        Image(icon: .reply).font(Typography.icon(12)).foregroundStyle(Palette.threadFaint).accessibilityHidden(true)
      }
    }
    if let from = entry.from, sender != nil, heading == nil {
      Button {
        app.open(.session(SessionRef(hostId: host.id, sessionId: from.sessionId)))
      } label: {
        row.contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityHint(Text("Opens that session"))
    } else {
      row
    }
  }

  private var title: String {
    if let heading { return heading }
    if let bot = entry.from?.bot, !bot.name.isEmpty {
      if let hostName = entry.from?.hostName, !hostName.isEmpty {
        return "\(hostName) · \(bot.name)"
      }
      return bot.name
    }
    if entry.kettu == true { return "Tutti" }
    let base = sender?.title ?? entry.from?.title ?? String(localized: "Another session")
    if let hostName = entry.from?.hostName, !hostName.isEmpty {
      return "\(hostName) · \(base)"
    }
    return base
  }
}

/// Kettu's report that a turn this session asked another one for has ended, as one muted line:
/// how it ended, the agent and the sender's title, which opens it. Its text is not shown.
struct ReportLine: View {
  let from: FromSession
  let ended: FromSession.Ended
  let host: HostModel
  @Environment(AppModel.self) private var app

  var body: some View {
    let summary = host.summary(from.sessionId)
    let title = summary?.title ?? from.title
    Button {
      app.open(.session(SessionRef(hostId: host.id, sessionId: from.sessionId)))
    } label: {
      HStack(spacing: 7) {
        Image(icon: mark.icon).font(Typography.icon(14)).foregroundStyle(mark.color).accessibilityHidden(true)
        Text(verbatim: words).fixedSize()
        if let title {
          Text(verbatim: "·")
          Text(verbatim: title).fontWeight(.medium).foregroundStyle(Palette.threadText).lineLimit(1)
          Image(icon: .external).font(Typography.icon(12)).foregroundStyle(Palette.threadFaint)
            .padding(.leading, -3)
            .accessibilityHidden(true)
        }
      }
      .threadFont(13.5, relativeTo: .footnote)
      .foregroundStyle(Palette.threadMuted)
      .frame(minHeight: 24)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(summary == nil)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var words: String {
    switch ended.stopReason {
    case .endTurn: String(localized: "\(ended.agent) finished")
    case .cancelled: String(localized: "\(ended.agent) was stopped")
    case nil: String(localized: "\(ended.agent) failed")
    case .maxTokens, .maxTurnRequests, .refusal: String(localized: "\(ended.agent) stopped")
    }
  }

  private var mark: (icon: ImageResource, color: Color) {
    switch ended.stopReason {
    case .endTurn: (.checkCircle, Palette.ok)
    case nil: (.alertCircle, Palette.dangerStrong)
    default: (.stopCircle, Palette.threadFaint)
    }
  }
}

/// Muted inline event line rendered for non-divider `FromKettuEvent` entries (such as decision
/// answers, inbox replies, Bot work-session wakes, and resume prompts), avoiding raw prompt dumps.
struct KettuEventLine: View {
  let entry: UserEntry
  let event: FromKettuEvent
  let model: SessionModel
  @Environment(AppModel.self) private var app

  private var senderSummary: SessionSummary? {
    entry.from.flatMap { model.host.summary($0.sessionId) }
  }

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 7) {
      Image(icon: icon)
        .font(Typography.icon(13))
        .foregroundStyle(iconColor)
        .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: 2) {
        if case .workAsks = event, let from = entry.from, senderSummary != nil {
          let senderTitle = senderSummary?.title ?? from.title ?? String(localized: "Work session")
          Button {
            app.open(.session(SessionRef(hostId: model.host.id, sessionId: from.sessionId)))
          } label: {
            HStack(spacing: 4) {
              Text(verbatim: senderTitle)
                .fontWeight(.medium)
                .foregroundStyle(Palette.threadText)
              Text(verbatim: lineText)
              Image(icon: .external)
                .font(Typography.icon(11))
                .foregroundStyle(Palette.threadFaint)
            }
          }
          .buttonStyle(.plain)
        } else {
          Text(verbatim: lineText)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .threadFont(13, relativeTo: .footnote)
    .foregroundStyle(Palette.threadMuted)
    .padding(.vertical, 2)
    .accessibilityElement(children: .combine)
  }

  private var icon: ImageResource {
    switch event {
    case .workAsks: .alertCircle
    case .resumed: .refresh
    case .decisionAnswer: .checkCircle
    case .decisionUndo: .undo
    case .inboxAnswer: .reply
    default: .info
    }
  }

  private var iconColor: Color {
    switch event {
    case .decisionAnswer: Palette.ok
    case .workAsks: Palette.att
    default: Palette.threadFaint
    }
  }

  private var lineText: String {
    switch event {
    case .workAsks(let ask, let label):
      let clean = label.trimmingCharacters(in: .whitespacesAndNewlines)
      switch ask {
      case "permission":
        return clean.isEmpty ? String(localized: "asks for approval") : String(localized: "asks to approve: \(clean)")
      case "question":
        return clean.isEmpty ? String(localized: "has a question") : String(localized: "asks: \(clean)")
      case "plan":
        return String(localized: "sent its plan for review")
      case "elicitation":
        return clean.isEmpty
          ? String(localized: "waits for an answer") : String(localized: "waits for an answer: \(clean)")
      default:
        return clean.isEmpty ? String(localized: "waits for an answer") : clean
      }
    case .resumed(let reason, _, _):
      switch reason {
      case "background":
        return String(
          localized:
            "The computer was cut off while background work ran; Tutti asked this work to check it and continue"
        )
      case "released":
        return String(localized: "Started again; Tutti asked this work to continue from where it stopped")
      default:
        return String(localized: "The computer was cut off; Tutti asked this work to continue from where it stopped")
      }
    case .decisionAnswer(_, let answer, let optionId, let optionLabel, let note):
      let chosen =
        optionLabel?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        ?? optionId?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        ?? String(localized: "an option")
      let cleanNote = note?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
      switch answer {
      case .pick:
        return cleanNote.map { String(localized: "You picked \(chosen) — \($0)") }
          ?? String(localized: "You picked \(chosen)")
      case .revise:
        return cleanNote.map { String(localized: "Asked for another version: \($0)") }
          ?? String(localized: "Asked for another version")
      case .none:
        return cleanNote.map { String(localized: "None picked: \($0)") }
          ?? String(localized: "None picked")
      }
    case .decisionUndo:
      return String(localized: "Undid the last choice")
    case .inboxAnswer(_, _, _, let label, let note):
      let cleanLabel = label?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
      let cleanNote = note?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
      if let cleanLabel, let cleanNote {
        return String(localized: "Replied from inbox: \(cleanLabel) — \(cleanNote)")
      }
      if let cleanLabel {
        return String(localized: "Replied from inbox: \(cleanLabel)")
      }
      if let cleanNote {
        return String(localized: "Replied from inbox: \(cleanNote)")
      }
      return String(localized: "Replied from inbox")
    case .other(let kind):
      return kind
    case .retried, .fileAccessReopened, .fileAccessAllowed:
      return String(localized: "Continuing where it stopped")
    }
  }
}

/// Structured handoff result card rendered when a Bot returns a completed or failed handoff job
/// (`user.from.handoff`).
struct HandoffResultCard: View {
  let handoff: FromHandoff
  let entry: UserEntry
  let model: SessionModel

  private var failed: Bool { handoff.status == .failed }

  private var resultText: String? {
    handoff.result?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
  }

  private var tookLabel: String? {
    guard handoff.tookMs >= 1000 else { return nil }
    return String(localized: "took \(Elapsed.text(handoff.tookMs / 1000))")
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        BotAvatarView(
          avatar: handoff.avatar ?? .preset(preset: .fox, palette: .fox), size: 22, host: model.host,
          botId: handoff.botId, fallbackName: handoff.name)
        VStack(alignment: .leading, spacing: 1) {
          HStack(spacing: 5) {
            Text(verbatim: handoff.name)
              .threadFont(13.5, .semibold, relativeTo: .footnote)
              .foregroundStyle(Palette.ink)
            Text(failed ? "could not finish" : handoff.later == true ? "later added" : "handed back")
              .threadFont(13, relativeTo: .footnote)
              .foregroundStyle(failed ? Palette.dangerStrong : Palette.ink2)
            if let tookLabel {
              Text(verbatim: "· \(tookLabel)")
                .threadFont(12, relativeTo: .caption)
                .foregroundStyle(Palette.ink3)
            }
          }
          if !handoff.title.isEmpty {
            Text(verbatim: handoff.title)
              .threadFont(13, .medium, relativeTo: .footnote)
              .foregroundStyle(Palette.ink2)
              .lineLimit(2)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }

      if let resultText {
        MarkdownText(markdown: resultText, font: .system(size: 14.5), projectPath: model.folder, selectsText: false)
          .foregroundStyle(Palette.prose)
          .fixedSize(horizontal: false, vertical: true)
      } else {
        Text("It left no result.")
          .threadFont(13, relativeTo: .footnote)
          .foregroundStyle(Palette.ink3)
      }

      if let files = handoff.files, !files.isEmpty {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 6) {
            ForEach(files, id: \.path) { file in
              HStack(spacing: 5) {
                Image(icon: .file).font(Typography.icon(12)).foregroundStyle(Palette.ink3)
                Text(verbatim: file.name)
                  .font(Typography.mono(12, relativeTo: .caption))
                  .foregroundStyle(Palette.ink)
                if file.bytes > 0 {
                  Text(verbatim: ByteCountFormatter.string(fromByteCount: Int64(file.bytes), countStyle: .file))
                    .font(Typography.scaled(11, relativeTo: .caption2))
                    .foregroundStyle(Palette.ink3)
                }
              }
              .padding(.horizontal, 8)
              .padding(.vertical, 5)
              .background(Palette.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
              .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                  .strokeBorder(Palette.lineSubtle, lineWidth: 0.5)
              )
            }
          }
        }
      }

      Group {
        if model.host.bot(handoff.botId)?.isExternal == true {
          Text(
            "This session sees only the answer to this job, none of your other conversations with \(handoff.name)")
        } else {
          Text("This session cannot see \(handoff.name)’s memory or workspace, only what this job handed back")
        }
      }
      .threadFont(11.5, relativeTo: .caption2)
      .foregroundStyle(Palette.ink3)
      .fixedSize(horizontal: false, vertical: true)
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Palette.subtle, in: shape)
    .overlay(shape.strokeBorder(failed ? Palette.dangerStrong.opacity(0.35) : Palette.lineSubtle, lineWidth: 0.5))
    .accessibilityElement(children: .contain)
  }
}

/// Channel attribution badge and optional quoted reply shown above a channel-originated user bubble.
struct ChannelSourceHeader: View {
  let channel: FromChannel
  let at: Double?

  private var timeString: String? {
    guard let at, at > 0 else { return nil }
    return Date(timeIntervalSince1970: at / 1000).formatted(date: .omitted, time: .shortened)
  }

  private var sourceLine: String {
    if let chat = channel.chatTitle, !chat.isEmpty {
      if let time = timeString {
        return String(localized: "From \(channel.title) · \(chat) · \(time)")
      }
      return String(localized: "From \(channel.title) · \(chat)")
    }
    if let time = timeString {
      return String(localized: "From \(channel.title) · \(time)")
    }
    return String(localized: "From \(channel.title)")
  }

  var body: some View {
    VStack(alignment: .trailing, spacing: 3) {
      HStack(spacing: 4) {
        Image(icon: .globe)
          .font(Typography.icon(11))
          .foregroundStyle(Palette.ink3)
          .accessibilityHidden(true)
        Text(verbatim: sourceLine)
          .font(Typography.scaled(11.5, relativeTo: .caption2))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
      }
      if let quoted = channel.quoted, !quoted.text.isEmpty {
        Text("Replying to \(quoted.authorLabel): \(quoted.text)")
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .lineLimit(2)
          .padding(.horizontal, 9)
          .padding(.vertical, 5)
          .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      }
    }
  }
}

private extension String {
  var nilIfEmpty: String? { isEmpty ? nil : self }
}
