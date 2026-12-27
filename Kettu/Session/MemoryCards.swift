import KettuKit
import SwiftUI

/// A proposed write to global memory, as the permission card: what the agent wants to remember
/// about the user, change or forget, the entry's title and text, and that it would be global.
/// Nothing is written before the answer; the turn goes on meanwhile and the session does not wait.
struct MemoryProposalCard: View {
  let entry: MemoryWriteEntry
  let model: SessionModel
  @Environment(\.openInPlace) private var openInPlace
  @State private var answered = 0
  @Environment(\.answersInDock) private var answersInDock
  @State private var open = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 7) {
        RequestHeading(
          agentId: model.agentId ?? "",
          text: Text("\(Text(verbatim: model.agentName).fontWeight(.semibold)) wants to \(action)"))
        if entry.layer == .global {
          Text("Global memory always asks")
            .font(Typography.scaled(11, .medium, relativeTo: .caption2))
            .foregroundStyle(Palette.ink3)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Palette.subtle, in: Capsule())
            .padding(.leading, 26)
        }
        RequestSubject(icon: .brain, text: entry.draft?.title ?? entry.title)
        if let body = entry.draft?.body, !body.isEmpty { text(body) }
        RequestNote(
          text: entry.layer == .bot
            ? Text("Bot memory · proposed from an outside chat")
            : Text("Global memory · used in every project on \(model.host.displayName)"))
      }
      .padding(12)
      if !answersInDock {
        CardRule()
        AnswerButtons(
          answers: [
            .init(id: "skip", title: entry.action.deny, look: .deny),
            .init(id: "remember", title: entry.action.allow, look: .allow),
          ]
        ) { item in
          answered += 1
          model.answerMemory(entry.id, remember: item.id == "remember")
        }
        .disabled(!model.host.state.isConnected)
        .padding(10)
      }
    }
    .requestCard()
    .waitingCard(answersInDock)
    .sensoryFeedback(.success, trigger: answered)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Memory request")
  }

  private var action: Text {
    let words: LocalizedStringKey =
      if entry.layer == .bot {
        switch entry.action {
        case .remember: "remember something in Bot memory"
        case .update: "change something in Bot memory"
        case .forget: "forget something from Bot memory"
        }
      } else {
        switch entry.action {
        case .remember: "remember something about you"
        case .update: "change something it remembers about you"
        case .forget: "forget something it remembers about you"
        }
      }
    return Text(words).fontWeight(.semibold)
  }

  /// The entry's text as it will read, folded after about six lines.
  private func text(_ body: String) -> some View {
    let long = body.count > 360 || body.split(separator: "\n").count > 6
    return VStack(alignment: .leading, spacing: 6) {
      MarkdownText(markdown: body, font: .footnote)
        .foregroundStyle(Palette.prose)
        .frame(maxWidth: .infinity, maxHeight: long && !open ? 112 : nil, alignment: .topLeading)
        .clipped()
      if long {
        Button(open ? "Show less" : "Show more") {
          openInPlace { open.toggle() }
        }
        .threadFont(12.5, .medium, relativeTo: .caption)
        .foregroundStyle(.secondary)
        .buttonStyle(.plain)
      }
    }
    .padding(10)
    .background(Palette.codeBlock, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .padding(.leading, 26)
    .padding(.top, 2)
  }
}

/// A proposed write to global memory once answered, as one line.
struct MemoryProposalLine: View {
  let entry: MemoryWriteEntry
  let model: SessionModel

  var body: some View {
    AnsweredRequestLine(
      accepted ? .ok : .no,
      accepted ? entry.action.accepted(layer: entry.layer) : entry.action.declined,
      subject: entry.draft?.title ?? entry.title, device: model.otherDevice(entry.device))
  }

  private var accepted: Bool { entry.status == .accepted }
}

/// A project memory write on its step's row: what it did and the entry's title, which opens the
/// entry in the computer's memory, and Undo at the end while the write stands. An undone write
/// says so where the time would be.
struct MemoryStepLine: View {
  let entry: MemoryWriteEntry
  let model: SessionModel
  @State private var undoing = false

  var body: some View {
    HStack(spacing: WorkMetrics.gap) {
      ToolTile(icon: .brain)
      Text(entry.action.verb)
        .threadFont(14, .medium, relativeTo: .subheadline)
        .foregroundStyle(Palette.ink)
        .layoutPriority(1)
      title
      Spacer(minLength: 4)
      if entry.status == .written, entry.undo != nil {
        LineButton(title: Text("Undo"), icon: .undo, busy: undoing) {
          undoing = true
          Task {
            await model.undoMemory(entry.id)
            undoing = false
          }
        }
        .disabled(!model.host.state.isConnected)
        .accessibilityLabel(Text("Undo “\(entry.title)”"))
      } else if entry.status == .undone {
        Text("Undone").threadFont(12, .medium, relativeTo: .caption).foregroundStyle(.tertiary).fixedSize()
      }
    }
  }

  @ViewBuilder private var title: some View {
    let text = Text(verbatim: entry.title).threadFont(14, relativeTo: .subheadline).foregroundStyle(.secondary)
      .lineLimit(1)
    // The entry's page says so when the write was undone or the entry is gone since.
    if let memoryId = entry.memoryId, let scope = memoryScope {
      NavigationLink {
        MemoryEntryPage(host: model.host, scope: scope, id: memoryId, fromSession: model.id)
      } label: {
        text
      }
      .buttonStyle(.plain)
    } else {
      text
    }
  }

  private var memoryScope: MemoryScope? {
    switch entry.layer {
    case .bot:
      let botId = model.host.summary(model.id)?.bot?.botId ?? model.session?.bot?.botId
      return botId.map { .bot($0) }
    case .project:
      return project.map { .project($0) }
    case .global:
      return .global
    }
  }

  private var project: String? {
    let path = model.host.summary(model.id)?.projectPath ?? model.projectPath
    return path?.isEmpty == false ? path : nil
  }
}

extension MemoryWriteEntry.Action {
  /// A project write's verb on its step's row.
  var verb: String {
    switch self {
    case .remember: String(localized: "Remembered")
    case .update: String(localized: "Updated memory")
    case .forget: String(localized: "Forgot")
    }
  }

  var allow: String {
    switch self {
    case .remember: String(localized: "Remember")
    case .update: String(localized: "Change")
    case .forget: String(localized: "Forget")
    }
  }

  var deny: String {
    switch self {
    case .remember: String(localized: "Don't remember")
    case .update: String(localized: "Don't change")
    case .forget: String(localized: "Keep it")
    }
  }

  var accepted: String {
    accepted(layer: .global)
  }

  func accepted(layer: MemoryWriteEntry.Layer) -> String {
    if layer == .bot {
      switch self {
      case .remember: return String(localized: "Saved to Bot memory")
      case .update: return String(localized: "Bot memory updated")
      case .forget: return String(localized: "Forgotten from Bot memory")
      }
    }
    switch self {
    case .remember: return String(localized: "Saved to global memory")
    case .update: return String(localized: "Global memory updated")
    case .forget: return String(localized: "Forgotten from global memory")
    }
  }

  var declined: String {
    switch self {
    case .remember: String(localized: "Not remembered")
    case .update: String(localized: "Not changed")
    case .forget: String(localized: "Kept")
    }
  }
}
