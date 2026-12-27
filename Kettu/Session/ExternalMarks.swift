import KettuKit
import SwiftUI

// What the thread of an external Bot says besides the messages themselves: which were written in
// the service's own app, which are jobs handed over, what the assistant sent while nobody asked,
// the work it does on the side, and what only the service's app takes an answer to.

/// A small line over a message: its mark, whose it is and when.
private struct ExternalLine<Mark: View>: View {
  let words: String
  let at: Double?
  @ViewBuilder let mark: Mark

  var body: some View {
    HStack(spacing: 6) {
      mark.accessibilityHidden(true)
      Text(verbatim: words).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
      if let at { Text(verbatim: ExternalTime.words(at)).monospacedDigit().fixedSize() }
    }
    .threadFont(13, relativeTo: .footnote)
    .foregroundStyle(Palette.threadMuted)
    .accessibilityElement(children: .combine)
  }
}

private enum ExternalTime {
  /// The time alone today, with the day before.
  static func words(_ ms: Double) -> String {
    let date = Date(timeIntervalSince1970: ms / 1000)
    if Calendar.current.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
    return date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
  }
}

/// Over a bubble that was not written here: the user wrote it in the service's own app, or another
/// Bot or session handed the job over.
struct ExternalSaid: View {
  let entry: UserEntry
  let host: HostModel

  var body: some View {
    // The user's own words, sent with an `@handle` from another chat, are only theirs.
    if let job = entry.from?.job, job.own != true {
      let giver = job.botId.flatMap { host.bot($0) }
      let name = giver?.name ?? job.name
      ExternalLine(
        words: job.botId == nil
          ? String(localized: "Handed over by “\(name)”") : String(localized: "Handed over by \(name)"),
        at: entry.at
      ) {
        if let avatar = giver?.avatar ?? job.avatar {
          BotAvatarView(
            avatar: avatar, size: 16, host: host, botId: job.botId, fallbackName: name, ground: Palette.app,
            showStatusDot: false, quiet: true)
        } else if let agentId = job.agentId {
          AgentMark(agentId, size: 14)
        }
      }
    } else if let app = entry.external {
      ExternalLine(words: String(localized: "You wrote this in the \(app.provider.name) app"), at: entry.at) {
        Image(icon: .phone).font(Typography.icon(13))
      }
    }
  }
}

/// Over what the assistant sent while nobody asked, once for several in a row.
struct ExternalProactive: View {
  let at: Double?
  let model: SessionModel

  var body: some View {
    if let provider = ExternalProvider(agentId: model.agentId) {
      ExternalLine(words: String(localized: "\(provider.name) wrote on its own"), at: at) {
        Image(icon: .bell).font(Typography.icon(13))
      }
      .padding(.top, 8)
      .padding(.bottom, -6)
    }
  }
}

/// Work the assistant set going beside the conversation, as one row that opens on what it said on
/// the way.
struct ExternalSubtaskRow: View {
  let tool: ToolEntry
  let subtask: ExternalSubtask
  let model: SessionModel

  private var running: Bool { tool.status == .pending || tool.status == .inProgress }
  private var open: Bool { model.isToolExpanded(tool.id, defaultOpen: false) }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if subtask.steps.isEmpty {
        head.accessibilityElement(children: .combine)
      } else {
        Button {
          withAnimation(.easeOut(duration: 0.18)) { model.toggleToolExpanded(tool.id, defaultOpen: false) }
        } label: {
          head.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(open ? Text("Expanded") : Text("Collapsed"))
      }
      if open {
        VStack(alignment: .leading, spacing: 9) {
          ForEach(Array(subtask.steps.enumerated()), id: \.offset) { _, step in
            HStack(alignment: .firstTextBaseline, spacing: 9) {
              if let at = step.at {
                Text(verbatim: ExternalTime.words(at)).monospacedDigit().foregroundStyle(Palette.threadFaint)
                  .fixedSize()
              }
              Text(verbatim: step.text).foregroundStyle(Palette.threadMuted)
                .fixedSize(horizontal: false, vertical: true)
            }
          }
        }
        .threadFont(14, relativeTo: .subheadline)
        .padding(.leading, 17)
        .padding(.vertical, 5)
        .overlay(alignment: .leading) { Rectangle().fill(Palette.line).frame(width: 2).padding(.leading, 8) }
        .padding(.bottom, 4)
      }
    }
  }

  private var head: some View {
    HStack(spacing: 8) {
      mark.frame(width: 18)
      Text(name).fontWeight(.medium).foregroundStyle(Palette.threadInk).fixedSize()
      Text(verbatim: facts).foregroundStyle(Palette.threadMuted).lineLimit(1)
      if !subtask.steps.isEmpty {
        Image(icon: .chevronDown).font(Typography.icon(12)).foregroundStyle(Palette.threadFaint)
          .rotationEffect(.degrees(open ? 180 : 0))
      }
    }
    .threadFont(15, relativeTo: .callout)
    .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
  }

  @ViewBuilder private var mark: some View {
    switch tool.status {
    case .completed: Image(icon: .checkCircle).font(Typography.icon(17)).foregroundStyle(Palette.success)
    case .failed, .cancelled: Image(icon: .xCircle).font(Typography.icon(17)).foregroundStyle(Palette.dangerStrong)
    case .pending, .inProgress: DotMatrix(phase: .chase, size: 15, tint: Palette.fox)
    }
  }

  private var name: LocalizedStringKey {
    switch tool.status {
    case .completed: "Subtask finished"
    case .failed, .cancelled: "Subtask failed"
    case .pending, .inProgress: "Subtask running"
    }
  }

  private var facts: String {
    guard !running, let at = subtask.at else { return subtask.title }
    return "\(subtask.title) · \(ExternalTime.words(at))"
  }
}

/// What the assistant asks for that only the service's own app takes an answer to.
struct ExternalAnswerThere: View {
  let entry: NoticeEntry
  let provider: ExternalProvider
  /// Nothing followed it yet, so it still waits.
  let waits: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(
        verbatim: entry.title.isEmpty ? String(localized: "\(provider.name) needs your approval") : entry.title
      )
      .threadFont(16, .semibold, relativeTo: .callout)
      .foregroundStyle(Palette.threadInk)
      Group {
        if let description = entry.description, !description.isEmpty {
          Text(verbatim: description).padding(.top, 3)
        }
        Text("\(provider.name) only takes an approval in \(provider.appName), so it cannot be answered here.")
          .padding(.top, 3)
      }
      .threadFont(14, relativeTo: .subheadline)
      .foregroundStyle(Palette.threadMuted)
      .lineSpacing(2)
      Link(destination: provider.link) {
        Label {
          Text("Answer in \(provider.appName)")
        } icon: {
          Image(icon: .external)
        }
        .labelStyle(TrailingIconLabel())
        .font(Typography.scaled(15.5, .medium, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink)
        .frame(maxWidth: .infinity, minHeight: 42)
        .background { Color.clear.raised(.control, in: RoundedRectangle(cornerRadius: 13, style: .continuous)) }
      }
      .buttonStyle(.plain)
      .padding(.top, 13)
    }
    .fixedSize(horizontal: false, vertical: true)
    .kitCard(padding: 15, attention: waits, radius: 20)
  }
}

private struct TrailingIconLabel: LabelStyle {
  func makeBody(configuration: Configuration) -> some View {
    HStack(spacing: 7) {
      configuration.title
      configuration.icon.font(Typography.icon(14))
    }
  }
}
