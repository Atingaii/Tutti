import KettuKit
import SwiftUI

// Importing servers found in the agents' and apps' files, and adding one from a pasted URL,
// command, mcpServers block or MCP add line. The computer writes the library and moves the keys
// into its keychain; the phone only says which, under what name and for whom.

/// One server of the sheet (`.item`): its checkbox when importing, tile, name and line, which
/// agents get it, the files it was found in, whose values it takes, and the name it goes under.
private struct McpPickRow: View {
  let model: MarketplaceModel
  let row: McpDiscoveryRow
  @Binding var pick: McpImportPick
  let picks: [McpImportPick]
  let add: Bool
  var addCopy: (() -> Void)?

  private var host: HostModel { model.host }

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      if !add {
        Button {
          pick.checked.toggle()
        } label: {
          MarketCheckbox(on: pick.checked).frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: pick.name.isEmpty ? row.name : pick.name))
        .accessibilityAddTraits(pick.checked ? .isSelected : [])
        .padding(.top, 1)
      }
      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 10) {
          McpTiles.found(name: row.name, spec: row.spec, size: .small)
          VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: MarketText.title(row.name)).font(Typography.scaled(15.5, .medium, relativeTo: .callout))
              .foregroundStyle(Palette.ink).lineLimit(1)
            Text(verbatim: McpImportWords.line(row.spec)).font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink3).lineLimit(1)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          McpAgentsMenu(model: model, agents: $pick.agents)
        }
        if row.differentKeys.isEmpty {
          VStack(alignment: .leading, spacing: 3) {
            ForEach(row.sources) { source in sourceLine(source) }
          }
        }
        if row.differentKeys.isEmpty, row.sources.contains(where: { !$0.keys.isEmpty }), !add {
          note(icon: .key, Text("Hard-coded keys move to the keychain"), warn: true)
        }
        if !row.differentKeys.isEmpty {
          note(icon: .key, Text("Keys differ in \(row.sources.count) places"), warn: true)
          Text("Choose which source to use").font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
          pickbox
          if let addCopy {
            Button("Import another copy…", action: addCopy)
              .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
              .foregroundStyle(Palette.primaryInk)
              .buttonStyle(.plain)
          }
        }
        if row.nameConflict, !add, !pick.copy {
          note(icon: .info, Text("This name is already used or needs to be changed."), warn: false)
        }
        if add || row.nameConflict || pick.copy || chosenRenamed {
          HStack(spacing: 10) {
            Text(add ? "Name" : "Import as").font(Typography.scaled(13, relativeTo: .footnote))
              .foregroundStyle(Palette.ink3)
            TextField(text: $pick.name) { Text(add ? "Name" : "Import as") }
              .font(Typography.mono(15, relativeTo: .callout))
              .autocorrectionDisabled()
              .textInputAutocapitalization(.never)
          }
          .padding(.horizontal, 12)
          .frame(minHeight: 40)
          .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
      }
    }
    .formRowInsets(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14))
  }

  private var chosenRenamed: Bool {
    guard let id = pick.sourceId, let chosen = row.sources.first(where: { $0.id == id }) else { return false }
    return chosen.name != row.name
  }

  private func sourceLine(_ source: McpDiscoverySource) -> some View {
    HStack(spacing: 5) {
      McpSourceMark(source: source, size: 13)
      Text(verbatim: McpWords.owner(agentId: source.agentId, app: source.app, host: host)).foregroundStyle(Palette.ink2)
        .fixedSize()
      McpPath(path: source.path).foregroundStyle(Palette.ink3)
    }
    .font(Typography.scaled(13, relativeTo: .footnote))
  }

  private func note(icon: ImageResource, _ text: Text, warn: Bool) -> some View {
    HStack(spacing: 5) {
      Image(icon: icon).font(Typography.icon(13))
      text
    }
    .font(Typography.scaled(13, relativeTo: .footnote))
    .foregroundStyle(warn ? Palette.warning : Palette.ink3)
  }

  /// Whose values it takes (`.pickbox`), a file Kettu has already or the other copy took disabled.
  private var pickbox: some View {
    VStack(spacing: 0) {
      ForEach(Array(row.sources.enumerated()), id: \.element.id) { index, source in
        if index > 0 { Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 40) }
        let blocked = McpImportPlan.blocked(source, for: pick, among: picks)
        let on = pick.sourceId == source.id
        Button {
          pick = McpImportPlan.choose(source.id, in: row, pick: pick)
        } label: {
          HStack(alignment: .top, spacing: 10) {
            Circle()
              .fill(on ? Palette.control : .clear)
              .overlay {
                if on {
                  Circle().fill(.white).frame(width: 8, height: 8)
                } else {
                  Circle().strokeBorder(Palette.lineStrong, lineWidth: 1.5)
                }
              }
              .frame(width: 20, height: 20)
              .padding(.top, 1)
            McpSourceMark(source: source, size: 14).padding(.top, 3)
            VStack(alignment: .leading, spacing: 1) {
              HStack(spacing: 5) {
                Text(verbatim: McpWords.owner(agentId: source.agentId, app: source.app, host: host))
                  .foregroundStyle(Palette.ink).fixedSize()
                McpPath(path: source.path, size: 12.5).foregroundStyle(Palette.ink3)
              }
              .font(Typography.scaled(14.5, relativeTo: .subheadline))
              if !source.keys.isEmpty {
                Text(verbatim: "\(source.keys.joined(separator: ", ")) · \(String(localized: "masked"))")
                  .font(Typography.mono(12, relativeTo: .caption)).foregroundStyle(Palette.faint).lineLimit(1)
              }
            }
            Spacer(minLength: 0)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .disabled(blocked)
        .opacity(blocked ? 0.45 : 1)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
      }
    }
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
  }
}

/// The mark of where a file belongs: its agent's, or an app's maker's, or a folder for a project.
struct McpSourceMark: View {
  let source: McpDiscoverySource
  var size: CGFloat = 13

  var body: some View {
    if let agentId = source.agentId {
      AgentMark(agentId, size: size)
    } else if source.app == "Claude Desktop" {
      AgentMark("claude-code", size: size)
    } else if source.app == "Cursor" {
      AgentMark("cursor", size: size)
    } else {
      Image(icon: source.app == nil ? .folder : .apps).font(Typography.icon(size)).foregroundStyle(Palette.faint)
    }
  }
}

/// Which agents get a server (`.agents-btn`): Every agent, one agent's name or how many.
struct McpAgentsMenu: View {
  let model: MarketplaceModel
  @Binding var agents: MarketAgents
  /// Only a chevron, where the row already says who gets it.
  var bare = false

  var body: some View {
    Menu {
      ForEach(model.agents, id: \.id) { agent in
        Toggle(
          isOn: Binding(
            get: { agents.includes(agent.id) },
            set: { agents = agents.setting(agent.id, $0, in: model) })
        ) {
          Text(verbatim: model.host.agentName(agent.id))
        }
      }
      // 恢复系统菜单原生的勾选样式，避免继承根视图 `.toggleStyle(.soft)` 导致拆分与禁用。
      .toggleStyle(.automatic)
    } label: {
      if bare {
        Image(icon: .chevronRight).font(Typography.icon(14)).foregroundStyle(Palette.faint)
          .frame(minWidth: 28, minHeight: 28)
      } else {
        HStack(spacing: 4) {
          Text(verbatim: words).lineLimit(1)
          Image(icon: .chevronDown).font(Typography.icon(13))
        }
        .font(Typography.scaled(13, .medium, relativeTo: .footnote))
        .foregroundStyle(Palette.ink2)
        .padding(.horizontal, 9)
        .frame(minHeight: 28)
        .background { Color.clear.raised(.card, in: RoundedRectangle(cornerRadius: 9, style: .continuous)) }
      }
    }
    .menuActionDismissBehavior(.disabled)
    .accessibilityLabel(Text("Use in"))
  }

  private var words: String {
    let ids = agents.ids(in: model)
    if case .all = agents { return String(localized: "Every agent") }
    if ids.count == 1, let id = ids.first { return model.host.agentName(id) }
    return String(localized: "\(ids.count) agents")
  }
}

enum McpImportWords {
  /// A found server's line: the transport and address of a remote one, or its command.
  static func line(_ spec: McpSpec) -> String {
    if let url = spec.url {
      let short = url.replacingOccurrences(of: #"^https?://"#, with: "", options: .regularExpression)
      return "\(McpWords.transport(spec)) · \(short)"
    }
    return spec.commandLine
  }
}

/// Import (`import`): the servers not in Kettu yet, each checked unless it needs a choice; the ones
/// it keeps already; the files it could not read.
struct McpImportSheet: View {
  let model: MarketplaceModel
  /// The row the sheet opened for, or nil for every row.
  let given: String?
  @Environment(\.dismiss) private var dismiss
  @State private var picks: [McpImportPick] = []
  @State private var busy = false
  @State private var failed = false
  @State private var started = false

  private var library: McpLibrary { McpLibrary.of(model.host) }
  private var rows: [McpDiscoveryRow] {
    let all = library.discovery?.servers ?? []
    return given.map { id in all.filter { $0.id == id } } ?? all
  }

  var body: some View {
    let keptNames = model.kept?.mcp.map(\.name) ?? []
    let choices = McpImportPlan.choices(picks, add: false, keptNames: keptNames)
    let selected = picks.filter(\.checked).count
    VStack(spacing: 0) {
      SheetHeader(
        title: Text("Import MCP servers"), note: Text("Tutti keeps one copy of each and signs in once."))
      Form {
        if !picks.isEmpty {
          Section {
            ForEach($picks) { $pick in
              if let row = rows.first(where: { $0.id == pick.rowId }) {
                McpPickRow(
                  model: model, row: row, pick: $pick, picks: picks, add: false,
                  addCopy: copyAction(row, pick))
              }
            }
          } header: {
            HStack {
              CountedHeader(title: Text("Not in Tutti yet"), count: picks.count)
              Spacer(minLength: 8)
              Button(picks.allSatisfy(\.checked) ? "Select none" : "Select all") {
                let on = !picks.allSatisfy(\.checked)
                for index in picks.indices { picks[index].checked = on }
              }
              .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
              .foregroundStyle(Palette.primaryInk)
              .textCase(nil)
            }
          }
        } else if library.discovery != nil {
          Section { Text("No new MCP servers to import.").foregroundStyle(Palette.ink3) }
        } else {
          Section { FormLoadingRow() }
        }
        if given == nil { kept }
        if given == nil { unreadable }
        if failed {
          Section {
            Text("Could not save the selected servers. Review their sources and names, then try again.")
              .foregroundStyle(Palette.dangerStrong)
          }
        }
      }
      .deskForm()
      .contentMargins(.top, 0, for: .scrollContent)
      .safeAreaInset(edge: .bottom, spacing: 0) {
        McpSheetFoot(
          note: Text("The agents’ own entries stay in place and keep working in the terminal."),
          cancel: Text("Not now"), confirm: Text("Import \(selected)"), busy: busy, disabled: choices == nil,
          onCancel: { dismiss() }, onConfirm: { Task { await submit(choices) } })
      }
    }
    .task {
      if library.discovery == nil { await library.loadDiscovery() }
      if !started {
        started = true
        picks = McpImportPlan.picks(rows: rows, add: false, given: given)
      }
    }
  }

  private func copyAction(_ row: McpDiscoveryRow, _ pick: McpImportPick) -> (() -> Void)? {
    let copies = picks.filter { $0.rowId == row.id }
    guard !row.differentKeys.isEmpty, !pick.copy, copies.count == 1 else { return nil }
    return {
      guard let index = picks.firstIndex(where: { $0.id == pick.id }) else { return }
      withAnimation(.snappy) { picks.insert(McpImportPick(row: row, checked: false, copy: true), at: index + 1) }
    }
  }

  @ViewBuilder private var kept: some View {
    let rows = (library.discovery?.servers ?? []).filter { !$0.existing.isEmpty && !picks.map(\.rowId).contains($0.id) }
    if !rows.isEmpty {
      Section {
        ForEach(rows) { row in
          HStack(spacing: 11) {
            McpTiles.found(name: row.name, spec: row.spec, size: .small)
            VStack(alignment: .leading, spacing: 1) {
              Text(verbatim: MarketText.title(row.name)).font(Typography.scaled(15, relativeTo: .callout))
                .foregroundStyle(Palette.ink)
              if let source = row.sources.first {
                Text(
                  verbatim:
                    "\(McpWords.owner(agentId: source.agentId, app: source.app, host: model.host)) · \(McpWords.short(source.path))"
                )
                .font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3).lineLimit(1)
                .truncationMode(.middle)
              }
            }
          }
        }
      } header: {
        CountedHeader(title: Text("Already in Tutti"), count: rows.count)
      }
    }
  }

  @ViewBuilder private var unreadable: some View {
    let errors = library.discovery?.errors ?? []
    if !errors.isEmpty {
      Section {
        ForEach(Array(errors.enumerated()), id: \.offset) { _, error in
          let owner = McpWords.owner(agentId: error.source.agentId, app: error.source.app, host: model.host)
          McpLine(
            icon: .alertCircle,
            text: Text(verbatim: "\(owner) · \(McpWords.fileReason(error.reason, line: error.line))"),
            path: error.source.path
          ) {
            McpCopyPath(path: error.source.path) { model.show($0) }
          }
        }
      } header: {
        CountedHeader(title: Text("Couldn’t read"), count: errors.count)
      }
    }
  }

  private func submit(_ choices: [McpImportChoice]?) async {
    guard let choices else { return }
    busy = true
    failed = false
    do {
      _ = try await model.host.client.importMcp(choices)
      model.show(McpImportWords.added(choices.count))
      await model.loadKept()
      await library.loadDiscovery()
      dismiss()
    } catch {
      failed = true
      busy = false
    }
  }
}

extension McpImportWords {
  static func added(_ count: Int) -> String {
    count == 1
      ? String(localized: "Added 1 server. Checking its connection…")
      : String(localized: "Added \(count) servers. Checking their connections…")
  }
}

/// Add (`add`): one field that takes a URL, a command, an mcpServers block or an MCP add line, and
/// under it what the computer will add from it.
struct McpAddSheet: View {
  let model: MarketplaceModel
  @Environment(\.dismiss) private var dismiss
  @State private var text: String = {
    #if DEBUG
      McpLaunch.addText ?? ""
    #else
      ""
    #endif
  }()
  @State private var rows: [McpDiscoveryRow] = []
  @State private var read = ""
  @State private var bad = false
  @State private var picks: [McpImportPick] = []
  @State private var busy = false
  @State private var failed = false

  private var host: HostModel { model.host }

  var body: some View {
    let keptNames = model.kept?.mcp.map(\.name) ?? []
    let choices = text == read && !bad ? McpImportPlan.choices(picks, add: true, keptNames: keptNames) : nil
    NavigationStack {
      Form {
        Section {
          TextField(text: $text, axis: .vertical) {
            Text(verbatim: "https://mcp.example.com/mcp")
          }
          .font(Typography.mono(14, relativeTo: .subheadline))
          .lineLimit(3...8)
          .autocorrectionDisabled()
          .textInputAutocapitalization(.never)
        } header: {
          Text("Paste a URL, command, or MCP configuration")
        } footer: {
          FormFootnoteMark {
            if bad, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
              Text("Enter a URL, a command, an mcpServers JSON block, or an MCP add command.")
                .foregroundStyle(Palette.dangerStrong)
            } else {
              Text(
                "A URL, a command, an \(Text(verbatim: "mcpServers").font(Typography.mono(12, relativeTo: .caption))) block, or a \(Text(verbatim: "claude mcp add").font(Typography.mono(12, relativeTo: .caption))) or \(Text(verbatim: "codex mcp add").font(Typography.mono(12, relativeTo: .caption))) line."
              )
            }
          }
        }
        ForEach($picks) { $pick in
          if let row = rows.first(where: { $0.id == pick.rowId }) {
            willAdd(row, pick: $pick)
          }
        }
        if failed {
          Section {
            Text("Could not save the selected servers. Review their sources and names, then try again.")
              .foregroundStyle(Palette.dangerStrong)
          }
        }
      }
      .scrollDismissesKeyboard(.interactively)
      .formPage(Text("Add MCP server"), computer: host)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
      }
      .safeAreaInset(edge: .bottom, spacing: 0) {
        Button {
          Task { await submit(choices) }
        } label: {
          ZStack {
            Text("Add and check").opacity(busy ? 0 : 1)
            if busy { DotMatrix(phase: .chase, size: 16, tint: Palette.primaryInk) }
          }
          .frame(maxWidth: .infinity)
        }
        .buttonStyle(.primary(.large, fill: true))
        .disabled(choices == nil || busy)
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background { Rectangle().fill(.bar).ignoresSafeArea() }
      }
    }
    .task(id: text) {
      let line = text
      guard !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        rows = []
        picks = []
        bad = false
        read = line
        return
      }
      try? await Task.sleep(for: .milliseconds(200))
      guard !Task.isCancelled else { return }
      do {
        let found = try await host.client.previewMcp(line)
        guard line == text else { return }
        rows = found
        picks = McpImportPlan.picks(rows: found, add: true)
        bad = found.isEmpty
      } catch {
        guard line == text else { return }
        rows = []
        picks = []
        bad = true
      }
      read = line
    }
  }

  /// What Kettu will add of one server: its name, what it runs, where, its values masked and who
  /// gets it.
  private func willAdd(_ row: McpDiscoveryRow, pick: Binding<McpImportPick>) -> some View {
    let remote = row.spec.isRemote
    let values: [String] = {
      if case .array(let items)? = row.spec.json[remote ? "headers" : "env"] {
        return items.compactMap { $0["name"]?.stringValue }
      }
      return []
    }()
    return Section {
      field(Text("Name")) {
        HStack(spacing: 12) {
          TextField(text: pick.name) { Text("Name") }
            .font(Typography.mono(14, relativeTo: .subheadline, weight: .medium)).kerning(-0.28)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
          Image(icon: .edit).font(Typography.icon(16)).foregroundStyle(Palette.faint)
        }
      }
      field(Text(remote ? "Address" : "Command")) {
        McpMonoValue(text: row.spec.commandLine).foregroundStyle(Palette.ink)
      }
      if remote {
        field(Text("Transport")) { Text(McpWords.transport(row.spec)) }
      } else {
        field(Text("Runs")) { Text("Tutti starts it on this computer, in each session’s folder") }
      }
      if !values.isEmpty {
        field(Text(remote ? "HTTP headers" : "Environment variables")) {
          VStack(alignment: .leading, spacing: 2) {
            ForEach(values, id: \.self) { name in
              HStack {
                Text(verbatim: name).font(Typography.mono(14, relativeTo: .subheadline, weight: .medium))
                  .kerning(-0.28).lineLimit(1)
                Spacer(minLength: 8)
                Text(verbatim: "•••••• · keychain").font(Typography.mono(12.5, relativeTo: .caption))
                  .foregroundStyle(Palette.ink3)
              }
            }
          }
        }
      }
      field(Text("For")) {
        HStack {
          Text(verbatim: forWords(pick.wrappedValue.agents))
          Spacer(minLength: 8)
          McpAgentMarks(ids: pick.wrappedValue.agents.ids(in: model), size: 14)
          McpAgentsMenu(model: model, agents: pick.agents, bare: true)
        }
      }
    } header: {
      Text("What Tutti will add")
    } footer: {
      FormFootnoteMark {
        Text(
          remote
            ? "Its keys go to \(host.displayName) over the encrypted channel and stay in its keychain, never on this iPhone."
            : "This command runs with your permissions. Its keys go to \(host.displayName) over the encrypted channel and stay in its keychain, never on this iPhone."
        )
      }
    }
  }

  private func field<Content: View>(_ label: Text, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      label.font(Typography.facts).foregroundStyle(Palette.ink3)
      content().font(Typography.body).foregroundStyle(Palette.ink)
    }
    .padding(.vertical, 2)
  }

  private func forWords(_ agents: MarketAgents) -> String {
    if case .all = agents { return String(localized: "Every agent") }
    let ids = agents.ids(in: model)
    if ids.count == 1, let id = ids.first { return host.agentName(id) }
    return String(localized: "\(ids.count) agents")
  }

  private func submit(_ choices: [McpImportChoice]?) async {
    guard let choices else { return }
    busy = true
    failed = false
    do {
      _ = try await host.client.addMcp(choices)
      model.show(McpImportWords.added(choices.count))
      await model.loadKept()
      dismiss()
    } catch {
      failed = true
      busy = false
    }
  }
}
