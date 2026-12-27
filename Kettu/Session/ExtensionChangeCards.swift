import KettuKit
import SwiftUI

extension ExtensionChangeEntry.Kind {
  var name: Text {
    switch self {
    case .plugin: Text("Plugin")
    case .skill: Text("Skill")
    case .theme: Text("Theme")
    }
  }

  var tab: MarketTab {
    switch self {
    case .plugin: .plugins
    case .skill: .skills
    case .theme: .themes
    }
  }
}

extension ExtensionChangeEntry.Value {
  var text: Text {
    switch self {
    case .on(let on): on ? Text("On") : Text("Off")
    case .word(let word): Text(verbatim: word)
    }
  }
}

extension ExtensionChangeEntry {
  /// The one kind it is about; a plugin's where several are.
  var kind: Kind { install?.kind ?? (Set(items.map(\.kind)).count == 1 ? items[0].kind : .plugin) }

  var icon: ImageResource { kind == .theme ? .appearance : .puzzle }

  var kindName: String {
    switch kind {
    case .plugin: String(localized: "Plugin")
    case .skill: String(localized: "Skill")
    case .theme: String(localized: "Theme")
    }
  }
}

/// An agent's card that installs a plugin, skill or theme, or switches installed ones. It holds the
/// turn, so it is ringed like a permission; see `McpChangeCard`.
struct ExtensionChangeCard: View {
  let entry: ExtensionChangeEntry
  let model: SessionModel
  @Environment(\.answersInDock) private var answersInDock
  @State private var busy: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .top, spacing: 9) {
        Image(icon: entry.icon).font(Typography.icon(19)).foregroundStyle(Palette.ink2).padding(.top, 2)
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
        ExtensionChangeDock(entry: entry, host: model.host).padding(.horizontal, 12).padding(.bottom, 12)
        CardRule()
        AnswerButtons(answers: answers, busy: busy) { item in
          busy = item.id
          Task {
            await model.answerExtensionChange(entry.id, item.id == "confirm" ? .confirm : .decline)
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
    .accessibilityLabel(Text("Extension request"))
  }

  private var answers: [AnswerButtons.Answer] {
    [
      .init(id: "decline", title: String(localized: "Don’t"), look: .deny),
      .init(
        id: "confirm", title: entry.action == .install ? String(localized: "Install") : String(localized: "Change"),
        look: .allow),
    ]
  }

  private var title: Text {
    guard let install = entry.install else { return Text("Change extensions") }
    return switch install.kind {
    case .plugin: Text("Install plugin")
    case .skill: Text("Install skill")
    case .theme: Text("Install theme")
    }
  }

  /// "Claude Code wants to install an extension on build-box".
  private var who: Text {
    let agent = model.agentName
    let computer = model.host.displayName
    return entry.action == .install
      ? Text("\(agent) wants to install an extension on \(computer)")
      : Text("\(agent) wants to change extensions on \(computer)")
  }
}

/// What the agent would install, with what it may do, or each switch from its old to its new state.
struct ExtensionChangeDock: View {
  let entry: ExtensionChangeEntry
  let host: HostModel

  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      if let install = entry.install {
        DockFacts { facts(install) }
        ForEach(Array(notes(install).enumerated()), id: \.offset) { _, note in
          note
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink2)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
        }
      } else {
        DockFacts {
          ForEach(Array(entry.items.enumerated()), id: \.offset) { _, item in
            DockFact(label: Text(verbatim: item.title)) {
              HStack(spacing: 5) {
                (item.field == .agents ? Text("Agents") : item.kind.name).lineLimit(1)
                Spacer(minLength: 4)
                item.from.text.strikethrough(color: Palette.ink3).foregroundStyle(Palette.ink3).lineLimit(1)
                Image(icon: .arrowRight).font(Typography.icon(12)).foregroundStyle(Palette.ink3)
                  .accessibilityLabel(Text("to"))
                item.to.text.fontWeight(.medium).lineLimit(2)
              }
            }
          }
        }
      }
    }
  }

  @ViewBuilder private func facts(_ install: ExtensionChangeEntry.Install) -> some View {
    DockFact(label: install.kind.name, width: 86) { Text(verbatim: install.title).fontWeight(.medium) }
    DockFact(label: Text("Source"), width: 86) {
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: install.sourceLabel)
          .font(
            install.unreviewed
              ? Typography.mono(13, relativeTo: .footnote) : Typography.scaled(13.5, relativeTo: .footnote))
        trust(install.trust).foregroundStyle(install.unreviewed ? Palette.warning : Palette.ink3)
      }
    }
    switch install.kind {
    case .theme:
      DockFact(label: Text("Use it now"), width: 86) { install.activates ? Text("Yes") : Text("No") }
    case .skill:
      DockFact(label: Text("For"), width: 86) {
        if let agents = install.agents {
          Text(verbatim: agents.map(host.agentName).formatted(.list(type: .and, width: .narrow)))
        } else {
          Text("Every agent")
        }
      }
      if !install.allowedTools.isEmpty {
        DockFact(label: Text("Tools"), width: 86) {
          Text(verbatim: install.allowedTools.joined(separator: ", ")).font(Typography.mono(13, relativeTo: .footnote))
        }
      }
    case .plugin:
      if let tier = install.runtimeTier {
        DockFact(label: Text(LocalizedStringResource("What it runs", defaultValue: "Runs")), width: 86) {
          switch tier {
          case 1: Text("Nothing, only content")
          case 2: Text("A script in a sandbox")
          default: Text("Its own program").foregroundStyle(Palette.warning)
          }
        }
      }
      if let brings = brings(install.counts) {
        DockFact(label: Text("Brings"), width: 86) { Text(verbatim: brings) }
      }
      ForEach(install.servers, id: \.name) { server in
        DockFact(label: Text(verbatim: "MCP"), width: 86) {
          VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: server.name)
            Text(verbatim: server.runs).font(Typography.mono(12.5, relativeTo: .footnote)).foregroundStyle(Palette.ink2)
          }
        }
      }
      if !install.permissions.isEmpty {
        DockFact(label: Text("Permissions"), width: 86) {
          VStack(alignment: .leading, spacing: 4) {
            ForEach(PluginPermission.listed(install.permissions)) { permission in
              HStack(alignment: .firstTextBaseline, spacing: 6) {
                if permission.kind == .network, let domain = permission.domain {
                  Text(verbatim: (permission.subdomains ? "*." : "") + domain)
                } else {
                  permission.title
                }
                if permission.risk == .high { Text("High risk").foregroundStyle(Palette.warning) }
              }
            }
          }
        }
      }
    }
  }

  private func trust(_ trust: ExtensionChangeEntry.Trust) -> Text {
    switch trust {
    case .official: Text("Official")
    case .verified: Text("Verified")
    case .community: Text("Community")
    case .private: Text("Only me")
    case .external: Text("Not from the Marketplace")
    }
  }

  private func brings(_ counts: ExtensionChangeEntry.Counts?) -> String? {
    guard let counts else { return nil }
    let parts: [(Int?, (Int) -> String)] = [
      (counts.skills, { String(counted: "^[\($0) skill](inflect: true)") }),
      (counts.servers, { String(counted: "^[\($0) MCP server](inflect: true)") }),
      (counts.commands, { String(counted: "^[\($0) command](inflect: true)") }),
      (counts.roles, { String(counted: "^[\($0) role](inflect: true)") }),
      (counts.workflows, { String(counted: "^[\($0) workflow](inflect: true)") }),
      (counts.themes, { String(counted: "^[\($0) theme](inflect: true)") }),
      (counts.templates, { String(counted: "^[\($0) template](inflect: true)") }),
    ]
    let words = parts.compactMap { count, words in count.flatMap { $0 > 0 ? words($0) : nil } }
    return words.isEmpty ? nil : words.formatted(.list(type: .and, width: .narrow))
  }

  private func notes(_ install: ExtensionChangeEntry.Install) -> [Text] {
    var notes: [Text] = []
    if !install.servers.isEmpty { notes.append(Text("Its MCP servers run with your own permissions.")) }
    if install.runtimeTier == 3 {
      notes.append(Text("Its program runs outside the sandbox, with your own permissions."))
    }
    if install.unreviewed { notes.append(Text("Nobody reviewed it. Look at the source before you install it.")) }
    if install.hasHooks { notes.append(Text("Its hooks do not run in Tutti.")) }
    return notes
  }
}

/// What came of the card, as one muted line, with Undo while it stands and the way to the
/// Marketplace; see `McpChangeLine`.
struct ExtensionChangeLine: View {
  let entry: ExtensionChangeEntry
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
          .accessibilityLabel(Text("Undo the change to \(entry.install?.title ?? entry.items.first?.title ?? "")"))
        }
        if stands {
          Button {
            app.open(.marketplace(hostId: model.host.id, tab: entry.kind.tab))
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

  private var undone: Bool { if case .done(_, true, _)? = entry.outcome { true } else { false } }
  private var stands: Bool { if case .done(_, false, _)? = entry.outcome { true } else { false } }

  private var mark: (icon: ImageResource, color: Color) {
    switch entry.outcome {
    case .done(_, true, _)?: (.undo, Palette.threadMuted)
    case .done?: (.checkCircle, Palette.ok)
    case .failed?: (.xCircle, Palette.dangerStrong)
    default: (.xCircle, Palette.threadFaint)
    }
  }

  /// "Formatter: On → Off", read back the other way once undone.
  private func row(_ item: ExtensionChangeEntry.Switch) -> Text {
    let from = (undone ? item.to : item.from).text
    let to = (undone ? item.from : item.to).text
    return Text(verbatim: "\(item.title): ") + from + Text(verbatim: " → ") + to
  }

  private var words: Text {
    let notes = Text(verbatim: notesText.map { " · \($0)" }.joined())
    if let install = entry.install {
      let name = Text(verbatim: install.title).fontWeight(.medium).foregroundStyle(Palette.threadText)
      if undone { return Text("\(Text("Took \(name) off again"))\(notes)") }
      return stands ? Text("\(Text("Installed \(name)"))\(notes)") : Text("\(Text("Didn’t install \(name)"))\(notes)")
    }
    if entry.items.count == 1, let item = entry.items.first {
      if undone { return Text("\(Text("Undid: \(row(item))"))\(notes)") }
      return stands ? Text("\(switched(item))\(notes)") : Text("\(Text("Didn’t change: \(row(item))"))\(notes)")
    }
    let count = String(counted: "^[\(entry.items.count) extension](inflect: true)")
    if undone { return Text("\(Text("Undid the change to \(count)"))\(notes)") }
    return stands
      ? Text("\(Text("\(count) changed"))\(notes)") : Text("\(Text("Didn’t change \(count)"))\(notes)")
  }

  private func switched(_ item: ExtensionChangeEntry.Switch) -> Text {
    let name = Text(verbatim: item.title).fontWeight(.medium).foregroundStyle(Palette.threadText)
    switch (item.field, item.to) {
    case (.enabled, .on(true)): return Text("Turned on \(name)")
    case (.enabled, .on(false)): return Text("Turned off \(name)")
    case (.theme, _): return Text("Switched to the theme \(name)")
    default: return Text("Changed \(name) to \(item.to.text)")
    }
  }

  private var notesText: [String] {
    switch entry.outcome {
    case .done(true, false, _)?: [String(localized: "Needs setup")]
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
        try await model.host.client.undoExtensionChange(model.id, entryId: entry.id)
      } catch {
        model.fail(error)
      }
      undoing = false
    }
  }
}
