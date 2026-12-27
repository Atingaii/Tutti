import KettuKit
import SwiftUI

/// An agent's card that adds a server to Kettu's MCP library or turns library servers on or off.
/// It holds the turn, so it is ringed like a permission. In a session that answers in the dock the
/// card says only what is asked; a sub-agent's card shows what it would do and answers on the card.
struct McpChangeCard: View {
  let entry: McpChangeEntry
  let model: SessionModel
  @Environment(\.answersInDock) private var answersInDock
  @State private var busy: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .top, spacing: 9) {
        Image(icon: .mcp).font(Typography.icon(19)).foregroundStyle(Palette.ink2).padding(.top, 2)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 1) {
          title.threadFont(16, .semibold, relativeTo: .callout).foregroundStyle(Palette.ink)
          who.threadFont(14, relativeTo: .subheadline).foregroundStyle(Palette.threadMuted)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(.horizontal, 14)
      .padding(.top, 13)
      .padding(.bottom, answersInDock ? 14 : 10)
      if !answersInDock {
        McpChangeDock(entry: entry, host: model.host).padding(.horizontal, 12).padding(.bottom, 12)
        CardRule()
        AnswerButtons(answers: answers, busy: busy) { item in
          busy = item.id
          Task {
            await model.answerMcpChange(entry.id, item.id == "confirm" ? .confirm : .decline)
            busy = nil
          }
        }
        .disabled(!model.host.state.isConnected)
        .padding(10)
      }
    }
    .requestCard()
    .waitingCard(true)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text("MCP server request"))
  }

  private var answers: [AnswerButtons.Answer] {
    let act =
      entry.action == .add
      ? String(localized: "Add") : entry.turnsOn ? String(localized: "Turn on") : String(localized: "Turn off")
    return [
      .init(id: "decline", title: String(localized: "Don’t"), look: .deny),
      .init(id: "confirm", title: act, look: .allow),
    ]
  }

  private var title: Text {
    entry.action == .add
      ? Text("Add MCP server") : entry.turnsOn ? Text("Turn on MCP server") : Text("Turn off MCP server")
  }

  /// "Claude Code wants to add an MCP server on build-box".
  private var who: Text {
    let agent = model.agentName
    let computer = model.host.displayName
    return entry.action == .add
      ? Text("\(agent) wants to add an MCP server on \(computer)")
      : Text("\(agent) wants to change MCP servers on \(computer)")
  }
}

/// What came of an agent's MCP card, as one muted line: an addition with what its check found and
/// Open, or switches made, undone or not made, with Undo while they stand.
struct McpChangeLine: View {
  let entry: McpChangeEntry
  let model: SessionModel
  @Environment(\.openInPlace) private var openInPlace
  @Environment(AppModel.self) private var app
  @State private var open = false
  @State private var undoing = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 7) {
        Image(icon: mark.icon).font(Typography.icon(14)).foregroundStyle(mark.color)
          .frame(width: Typography.iconSpace(14))
          .accessibilityHidden(true)
        if entry.items.count > 1 {
          Button {
            openInPlace { open.toggle() }
          } label: {
            HStack(spacing: 7) {
              words.lineLimit(1)
              Image(icon: open ? .chevronUp : .chevronDown).font(Typography.icon(12))
                .foregroundStyle(Palette.threadFaint)
                .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityValue(open ? Text("Expanded") : Text("Collapsed"))
        } else {
          words.lineLimit(1).truncationMode(.tail)
        }
        Spacer(minLength: 8)
        if let device = model.otherDevice(entry.device) {
          Text(verbatim: device).threadFont(13, relativeTo: .footnote).lineLimit(1).fixedSize()
        }
        if entry.canUndo {
          Button {
            undo()
          } label: {
            if undoing { ProgressView().controlSize(.mini) } else { Text("Undo").fontWeight(.medium) }
          }
          .buttonStyle(.plain)
          .foregroundStyle(Palette.control)
          .disabled(undoing || !model.host.state.isConnected)
          .fixedSize()
          .accessibilityLabel(Text("Undo the change to \(entry.items.first?.title ?? "")"))
        } else if entry.action == .add, case .done? = outcomeKind {
          Button {
            app.open(.marketplace(hostId: model.host.id, tab: .mcp))
          } label: {
            HStack(spacing: 3) {
              Text("Open").fontWeight(.medium)
              Image(icon: .chevronRight).font(Typography.icon(12))
            }
          }
          .buttonStyle(.plain)
          .foregroundStyle(Palette.control)
          .fixedSize()
        }
      }
      .threadFont(13.5, relativeTo: .footnote)
      .foregroundStyle(Palette.threadMuted)
      .frame(minHeight: 24)
      if open {
        VStack(alignment: .leading, spacing: 5) {
          ForEach(Array(entry.items.enumerated()), id: \.offset) { _, item in
            row(item).threadFont(13.5, relativeTo: .footnote).foregroundStyle(Palette.threadText)
          }
        }
        .padding(.horizontal, 12)
        .padding(.top, 9)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.leading, 21)
        .padding(.top, 2)
        .transition(.opacity)
      }
    }
  }

  private enum Kind { case done, undone, not }

  private var outcomeKind: Kind? {
    switch entry.outcome {
    case .done(_, let undone, _)?: undone ? .undone : .done
    case nil: nil
    default: .not
    }
  }

  private var mark: (icon: ImageResource, color: Color) {
    switch entry.outcome {
    case .done(_, true, _)?: (.undo, Palette.threadMuted)
    case .done?: (.checkCircle, Palette.ok)
    case .failed?: (.xCircle, Palette.dangerStrong)
    default: (.xCircle, Palette.threadFaint)
    }
  }

  /// "Playwright · For Codex: On → Off", read back the other way once undone.
  private func row(_ item: McpChangeEntry.Switch) -> Text {
    let undone = outcomeKind == .undone
    let from = (undone ? item.to : item.from) ? String(localized: "On") : String(localized: "Off")
    let to = (undone ? item.from : item.to) ? String(localized: "On") : String(localized: "Off")
    return Text("\(item.title) · \(McpTargetWords.text(item.target, host: model.host)): \(from) → \(to)")
  }

  /// What came of it, with its notes: the check's finding, or why it was not done.
  private var words: Text {
    let notes = Text(verbatim: notesText.map { " · \($0)" }.joined())
    if let server = entry.server {
      let name = Text(verbatim: server.title).fontWeight(.medium).foregroundStyle(Palette.threadText)
      if outcomeKind == .done {
        return Text(
          "\(Text("Added the MCP server \(name)"))\(checkWords.map { Text(verbatim: " · \($0)") } ?? Text(verbatim: ""))\(notes)"
        )
      }
      return Text("\(Text("Didn’t add the MCP server \(name)"))\(notes)")
    }
    if entry.items.count == 1, let item = entry.items.first {
      switch outcomeKind {
      case .done?: return Text("\(switched(item))\(notes)")
      case .undone?: return Text("\(Text("Undid: \(row(item))"))\(notes)")
      default: return Text("\(Text("Didn’t change: \(row(item))"))\(notes)")
      }
    }
    let count = entry.items.count
    switch outcomeKind {
    case .done?: return Text("\(Text("Changed \(count) MCP server switches"))\(notes)")
    case .undone?: return Text("\(Text("Undid \(count) MCP server switches"))\(notes)")
    default: return Text("\(Text("Didn’t change \(count) MCP server switches"))\(notes)")
    }
  }

  /// "Turned off Playwright for Codex", the server's name in medium ink.
  private func switched(_ item: McpChangeEntry.Switch) -> Text {
    let name = Text(verbatim: item.title).fontWeight(.medium).foregroundStyle(Palette.threadText)
    let agent: (String) -> String = { model.host.agentName($0) }
    switch (item.target, item.to) {
    case (.server, true): return Text("Turned on \(name)")
    case (.server, false): return Text("Turned off \(name)")
    case (.agent(let id), true): return Text("Turned on \(name) for \(agent(id))")
    case (.agent(let id), false): return Text("Turned off \(name) for \(agent(id))")
    case (.project(let path), true):
      return Text("Turned on \(name) in \(SessionLocationInfo.lastPathComponent(path))")
    case (.project(let path), false):
      return Text("Turned off \(name) in \(SessionLocationInfo.lastPathComponent(path))")
    case (.tool(let tool), true): return Text("Turned on the tool \(tool) of \(name)")
    case (.tool(let tool), false): return Text("Turned off the tool \(tool) of \(name)")
    }
  }

  /// What the check after an addition found; checking until it ends.
  private var checkWords: String? {
    guard case .done(let check, _, _)? = entry.outcome, entry.action == .add else { return nil }
    switch check {
    case nil: return String(localized: "Checking…")
    case .connected(let tools)?: return String(localized: "Connected, \(tools) tools")
    case .needsSignIn?: return String(localized: "Needs sign-in")
    case .projectOnly?: return String(localized: "Only works in a project folder")
    case .error(let reason)?: return String(localized: "Error: \(reason)")
    }
  }

  private var notesText: [String] {
    switch entry.outcome {
    case .expired?: [String(localized: "no answer in time")]
    case .ended?: [String(localized: "the turn ended first")]
    case .failed(let message)? where !message.isEmpty: [message]
    default: []
    }
  }

  private func undo() {
    undoing = true
    Task {
      do {
        try await model.host.client.undoMcpChange(model.id, entryId: entry.id)
      } catch {
        model.fail(error)
      }
      undoing = false
    }
  }
}
