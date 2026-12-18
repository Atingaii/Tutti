import KettuKit
import SwiftUI

// Terminal and apps: each agent's CLI and each app on the computer, using Kettu's MCP servers or
// its own. Turning one on or off, settling entries changed outside Kettu and restoring a backup
// are requests the computer carries out; these sheets show its plan and what came of it.

/// The group in the MCP servers tab: one row per agent and app on the computer.
struct McpTerminalGroup: View {
  let model: MarketplaceModel
  @Binding var sheet: MarketSheet?

  private var library: McpLibrary { McpLibrary.of(model.host) }

  var body: some View {
    let rows = library.terminal ?? []
    Section {
      if library.terminalFailed {
        McpLine(icon: .alertCircle, text: Text("Couldn’t read the agents’ and apps’ files.")) {
          Button("Try again") { Task { await library.loadTerminal() } }.buttonStyle(.secondary(.small))
        }
      } else if library.terminal == nil {
        FormLoadingRow().padding(.vertical, 12)
      }
      ForEach(rows) { row in
        McpTerminalRowView(model: model, row: row, sheet: $sheet)
      }
    } header: {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 6) {
          Text("Terminal and apps")
          if library.terminal != nil {
            Text("\(rows.filter(\.on).count) of \(rows.count) use Kettu’s servers")
              .fontWeight(.regular).foregroundStyle(Palette.faint)
          }
        }
        Text(
          "Let the agents you run in a terminal, and the apps on this computer, use Tutti’s MCP servers. Tutti backs up each file first."
        )
        .font(Typography.scaled(13, relativeTo: .footnote)).fontWeight(.regular).foregroundStyle(Palette.ink3)
      }
    }
    .id("mcp-terminal")
  }
}

/// One agent's or app's row (`.srv`, three lines): what it uses, its file and its last backup,
/// with its switch and •••.
struct McpTerminalRowView: View {
  let model: MarketplaceModel
  let row: McpTerminalRow
  @Binding var sheet: MarketSheet?

  private var host: HostModel { model.host }
  private var name: String { McpWords.target(row.target, host: host) }

  var body: some View {
    McpRow(tile: McpTiles.target(row.target), name: Text(verbatim: name)) {
      state
      McpPath(path: row.file)
      if let shared = row.shared, !shared.isEmpty {
        Text("\(shared.compactMap { McpTerminalApps.names[$0] }.formatted(.list(type: .and))) reads this file too")
      }
      if row.on, row.error == nil, let at = row.backedUpAt {
        Text("Backed up \(McpTime.when(at))")
      }
    } actions: {
      if row.changed > 0, row.on {
        Button("Review") { sheet = .terminalDrift(row) }.buttonStyle(.secondary(.small))
        McpTag(text: Text("\(row.changed) entries changed outside Kettu"))
      }
    } trailing: {
      Toggle(
        isOn: Binding(
          get: { row.on },
          set: { on in sheet = on ? .terminalOn(row.target) : .terminalOff(row) })
      ) {
        Text(
          McpTerminalApps.app(of: row.target) == nil
            ? "Use Kettu’s servers in \(name)’s terminal" : "Use Kettu’s servers in \(name)")
      }
      .labelsHidden()
      .disabled(row.switchDisabled)
      Menu {
        Button {
          UIPasteboard.general.string = row.file
          model.show(String(localized: "Copied the path"))
        } label: {
          Label("Copy path", image: .copy)
        }
        Button {
          sheet = .terminalRestore(row)
        } label: {
          Label("Restore a backup…", image: .history)
        }
        .disabled(row.backedUpAt == nil)
        if row.on {
          Button {
            sheet = .terminalOff(row)
          } label: {
            Label("Turn off", image: .power)
          }
        }
      } label: {
        Image(icon: .more).font(Typography.icon(18)).foregroundStyle(Palette.ink3)
          .frame(width: 24, height: 30).contentShape(Rectangle())
      }
      .padding(.trailing, -4)
      .accessibilityLabel(Text("More for \(name)"))
    }
    .mcpRowInsets()
  }

  @ViewBuilder private var state: some View {
    if let error = row.error {
      Text(error == "invalid-json" ? String(localized: "Invalid JSON") : McpWords.fileReason(error, line: nil))
        .foregroundStyle(Palette.warning)
    } else if row.unsupported == "format" {
      Text("Tutti can’t write this agent’s file yet")
    } else if row.unsupported != nil {
      Text("This copy of Tutti has no bridge program")
    } else if row.changed > 0, !row.on {
      // While on, the buttons line under the facts says it beside Review.
      Text("\(row.changed) entries changed outside Kettu").foregroundStyle(Palette.warning)
    } else if row.on {
      Text("Uses Tutti’s servers").foregroundStyle(Palette.success)
    } else if row.own == 0 {
      Text("No servers of its own")
    } else {
      Text("Its own \(row.own) servers")
    }
  }
}

/// Times as the desktop's medium form puts them: "today 10:42", "yesterday 18:06", "Nov 24".
enum McpTime {
  static func when(_ ms: Double) -> String {
    let date = Date(timeIntervalSince1970: ms / 1000)
    let calendar = Calendar.current
    let time = date.formatted(date: .omitted, time: .shortened)
    if calendar.isDateInToday(date) { return String(localized: "today \(time)") }
    if calendar.isDateInYesterday(date) { return String(localized: "yesterday \(time)") }
    return date.formatted(.dateTime.month(.abbreviated).day())
  }

  static func clock(_ ms: Double) -> String {
    Date(timeIntervalSince1970: ms / 1000).formatted(date: .omitted, time: .shortened)
  }

  /// "4 min ago" within today, in Home's words; earlier ones as `when`.
  static func ago(_ ms: Double, now: Date = .now) -> String {
    let date = Date(timeIntervalSince1970: ms / 1000)
    if now.timeIntervalSince(date) < 60 { return String(localized: "just now") }
    guard Calendar.current.isDateInToday(date) else { return when(ms) }
    return String(localized: "\(RelativeTime.short(ms, now: now)) ago")
  }
}

// MARK: Sheets

/// The head of a terminal sheet: the agent's or app's tile, the title and what it says.
private struct TerminalHead: View {
  let target: String
  let title: Text
  var note: Text?

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      McpTiles.target(target, size: .small).padding(.top, 2)
      VStack(alignment: .leading, spacing: 3) {
        title.font(Typography.navTitle).foregroundStyle(Palette.ink)
        if let note {
          note.font(Typography.scaled(14, relativeTo: .subheadline)).foregroundStyle(Palette.ink2)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .fixedSize(horizontal: false, vertical: true)
      SheetCloseButton()
    }
    .padding(.horizontal, 20)
    .padding(.top, 20)
    .padding(.bottom, 12)
  }
}

/// A group's title in a sheet (`.sh-sec`): what it holds and how many.
private struct SheetGroupTitle: View {
  let title: Text
  let count: Int

  var body: some View {
    // The frame's -0.01em keeps a long title on one line.
    CountedHeader(title: title, count: count)
      .font(Typography.scaled(13.5, .medium, relativeTo: .footnote)).kerning(-0.135)
      .foregroundStyle(Palette.ink3)
      .padding(.horizontal, 32)
      .padding(.top, 18)
      .padding(.bottom, 8)
      .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// A server line in a sheet (`.chg`): its tile, its name in mono with a line under it, its tag.
struct McpPlanLine: View {
  let name: String
  let line: Text?
  var lineTone: Color = Palette.ink3
  var tag: Text?
  var tagTone: Tone?
  var tile: AnyView?

  var body: some View {
    HStack(spacing: 11) {
      if let tile { tile }
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: name).font(Typography.mono(14, relativeTo: .subheadline, weight: .medium)).foregroundStyle(
          Palette.ink
        )
        .lineLimit(1)
        if let line {
          line.font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(lineTone).lineLimit(2)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if let tag { McpTag(text: tag, tone: tagTone) }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
  }
}

/// A card of lines in a sheet, a hairline between them.
struct McpSheetGroup<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    VStack(spacing: 0) {
      Group(subviews: content) { rows in
        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
          if index > 0 { Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 14) }
          row
        }
      }
    }
    .kitCard(padding: nil)
    .padding(.horizontal, 16)
  }
}

/// The glass footer of a tall sheet: a note, then its two buttons.
struct McpSheetFoot: View {
  var note: Text?
  let cancel: Text
  let confirm: Text
  var busy = false
  var disabled = false
  let onCancel: () -> Void
  let onConfirm: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if let note {
        note.font(Typography.scaled(13.5, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
          .padding(.horizontal, 4)
          .fixedSize(horizontal: false, vertical: true)
      }
      HStack(spacing: 10) {
        Button(action: onCancel) { cancel.frame(maxWidth: .infinity) }
          .buttonStyle(.secondary(.large, fill: true))
        Button(action: onConfirm) {
          ZStack {
            confirm.opacity(busy ? 0 : 1)
            if busy { DotMatrix(phase: .chase, size: 16, tint: Palette.primaryInk) }
          }
          .frame(maxWidth: .infinity)
        }
        .buttonStyle(.primary(.large, fill: true))
        .disabled(disabled || busy)
      }
    }
    .padding(.horizontal, 16)
    .padding(.top, 12)
    .padding(.bottom, 8)
    .background {
      Rectangle().fill(.bar).overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
        .ignoresSafeArea()
    }
  }
}

/// A sheet's error from the computer, in red.
private struct SheetError: View {
  let text: String

  var body: some View {
    Text(verbatim: text).font(Typography.scaled(14, relativeTo: .subheadline)).foregroundStyle(Palette.dangerStrong)
      .padding(.horizontal, 20).padding(.vertical, 8)
      .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// Turning it on: the files that change and what in them, the servers imported first, what it then
/// gets through Kettu, and the exact change on demand.
struct McpTerminalOnSheet: View {
  let model: MarketplaceModel
  let target: String
  @Environment(\.dismiss) private var dismiss
  @State private var plan: McpTerminalPlan?
  @State private var error: String?
  @State private var working = false
  @State private var allEntries = false
  @State private var exact = false

  private var host: HostModel { model.host }
  private var name: String { McpWords.target(target, host: host) }
  private var app: String? { McpTerminalApps.app(of: target) }

  var body: some View {
    VStack(spacing: 0) {
      TerminalHead(
        target: target,
        title: Text(
          app == nil ? "Use Kettu’s MCP servers in \(name)’s terminal" : "Use Kettu’s MCP servers in \(name)"),
        note: plan.map { Text("Kettu changes \($0.files.count) files:") })
      ScrollView {
        VStack(spacing: 0) {
          if let error { SheetError(text: error) }
          if plan == nil && error == nil {
            DotMatrix(phase: .chase, size: 20, tint: Palette.ink3).padding(.vertical, 40)
          }
          if let plan { content(plan) }
        }
        .padding(.bottom, 24)
      }
      .scrollBounceBehavior(.basedOnSize)
      McpSheetFoot(
        note: Text(restartNote), cancel: Text("Cancel"), confirm: Text("Turn on"), busy: working,
        disabled: plan == nil, onCancel: { dismiss() }, onConfirm: { Task { await turnOn() } })
    }
    .task { await read() }
  }

  private var restartNote: String {
    switch app {
    case nil: String(localized: "\(name) sessions already open in a terminal pick this up when they restart.")
    case "claude-desktop": String(localized: "Quit and reopen Claude Desktop to pick this up.")
    case "cursor": String(localized: "Restart Cursor to pick this up.")
    case "vscode":
      String(localized: "VS Code picks this up by itself and asks you to trust each new server before it starts it.")
    case "windsurf": String(localized: "Refresh the MCP servers in Windsurf to pick this up.")
    case "devin": String(localized: "Refresh the MCP servers in Devin Desktop to pick this up.")
    default: String(localized: "Zed picks this up by itself.")
    }
  }

  @ViewBuilder private func content(_ plan: McpTerminalPlan) -> some View {
    VStack(spacing: 8) {
      ForEach(plan.files, id: \.path) { file in
        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: 8) {
            Image(icon: .file).font(Typography.icon(15)).foregroundStyle(Palette.ink3)
            McpPath(path: file.path, size: 14).foregroundStyle(Palette.ink)
            Spacer(minLength: 6)
            McpCopyPath(path: file.path) { model.show($0) }
          }
          Group {
            if file.kind == "servers" {
              Text(
                "Only \(McpInlineCode.text(file.keys.joined(separator: ", "))) changes"
              )
            } else {
              Text(
                "\(file.tools ?? 0) tools turned off, in \(McpInlineCode.text(file.keys.joined(separator: ", ")))"
              )
            }
          }
          .font(Typography.scaled(13.5, relativeTo: .footnote)).foregroundStyle(Palette.ink2)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .kitCard(padding: nil)
        .padding(.horizontal, 16)
      }
    }
    if app != nil {
      Text("\(name) gets the servers Kettu gives every agent.")
        .font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
        .padding(.horizontal, 32).padding(.top, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    if !plan.imports.isEmpty {
      SheetGroupTitle(
        title: Text(
          app == nil
            ? "First, \(name)’s own servers move into Kettu"
            : "First, \(name)’s own servers move into Kettu, for every agent"),
        count: plan.imports.count)
      McpSheetGroup {
        ForEach(plan.imports, id: \.name) { item in
          McpPlanLine(
            name: item.name,
            line: item.keys ? Text("Its key moves into the keychain") : Text(verbatim: item.command),
            lineTone: item.keys ? Palette.warning : Palette.ink3, tag: Text("Imported"), tagTone: nil,
            tile: tile(item.name))
        }
      }
    }
    SheetGroupTitle(title: Text("Then \(name) gets these through Kettu"), count: plan.entries.count)
    if plan.entries.isEmpty {
      Text(app == nil ? "None of Tutti’s servers go to this agent yet." : "Tutti has no servers for every agent yet.")
        .font(Typography.scaled(13.5, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
        .padding(.horizontal, 32).frame(maxWidth: .infinity, alignment: .leading)
    } else {
      McpSheetGroup {
        ForEach(allEntries ? plan.entries : Array(plan.entries.prefix(4)), id: \.name) { entry in
          McpPlanLine(
            name: entry.name, line: transport(entry.name),
            tag: entry.replaces ? Text("Replaces its own") : Text("Added"), tagTone: entry.replaces ? nil : .blue,
            tile: tile(entry.name))
        }
        if !allEntries, plan.entries.count > 4 {
          MarketFold(
            tiles: plan.entries.dropFirst(4).prefix(4).map { tileArt($0.name) },
            texts: [Text("Show all \(plan.entries.count)")]
          ) {
            withAnimation(.snappy) { allEntries = true }
          }
          .padding(.horizontal, 14)
        }
      }
    }
    Text("Each entry only starts Tutti’s bridge program. No keys, ports or tokens are written into the file.")
      .font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
      .padding(.horizontal, 32).padding(.top, 8)
      .frame(maxWidth: .infinity, alignment: .leading)
    McpSheetGroup {
      Button {
        withAnimation(.snappy) { exact.toggle() }
      } label: {
        HStack(spacing: 12) {
          Image(icon: .code).font(Typography.icon(18)).foregroundStyle(Palette.ink3)
          Text("Show the exact change").font(Typography.body).foregroundStyle(Palette.ink)
          Spacer()
          Image(icon: exact ? .chevronUp : .chevronDown).font(Typography.icon(16)).foregroundStyle(Palette.faint)
        }
        .padding(.horizontal, 14).frame(minHeight: 48).contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      if exact {
        ForEach(plan.files, id: \.path) { file in
          McpFileDiff(file: file).padding(14)
        }
      }
    }
    .padding(.top, 18)
  }

  /// The library server an entry is, for its tile and transport.
  private func kept(_ name: String) -> MarketServer? { model.kept?.mcp.first { $0.name == name } }

  private func transport(_ name: String) -> Text? { kept(name).map { Text(McpWords.transport($0.spec)) } }

  private func tile(_ name: String) -> AnyView {
    AnyView(MarketTile(art: tileArt(name), size: .small))
  }

  private func tileArt(_ name: String) -> MarketTileArt {
    if let server = kept(name) { return model.art(.kept(server)) }
    return .tinted(MarketTileArt.server, MarketHue.of(name))
  }

  private func read() async {
    do {
      plan = try await host.client.mcpTerminalPlan(target)
    } catch {
      self.error = error.localizedDescription
    }
  }

  private func turnOn() async {
    guard let plan else { return }
    working = true
    do {
      try await host.client.mcpTerminalOn(target, planId: plan.id)
      model.show(
        app == nil
          ? String(localized: "\(name) in a terminal now uses Kettu’s servers")
          : String(localized: "\(name) now uses Kettu’s servers"))
      await McpLibrary.of(host).loadTerminal()
      dismiss()
    } catch {
      self.error = error.localizedDescription
      working = false
    }
  }
}

/// A file's change as lines taken out and put in, keys masked by the computer.
struct McpFileDiff: View {
  let file: McpTerminalFileChange

  var body: some View {
    let lines = LineDiff(old: file.before, new: file.after, context: 2).lines
    VStack(alignment: .leading, spacing: 0) {
      McpPath(path: file.path).foregroundStyle(Palette.ink3).padding(.bottom, 6)
      ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
        HStack(alignment: .top, spacing: 6) {
          Text(verbatim: mark(line.kind)).foregroundStyle(tone(line.kind) ?? Palette.faint).frame(width: 9)
          Text(verbatim: line.text).foregroundStyle(line.kind == .context ? Palette.ink2 : Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
        }
        .font(Typography.mono(11.5, relativeTo: .caption))
        .padding(.vertical, 1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ground(line.kind))
      }
    }
  }

  private func mark(_ kind: DiffLine.Kind) -> String {
    switch kind {
    case .added: "+"
    case .removed: "-"
    case .context: " "
    }
  }

  private func tone(_ kind: DiffLine.Kind) -> Color? {
    switch kind {
    case .added: Palette.success
    case .removed: Palette.danger
    case .context: nil
    }
  }

  private func ground(_ kind: DiffLine.Kind) -> Color {
    switch kind {
    case .added: Palette.successTint
    case .removed: Palette.dangerTint
    case .context: .clear
    }
  }
}

/// Turning it off: what comes back, what goes, and that Kettu's sessions keep their servers.
struct McpTerminalOffSheet: View {
  let model: MarketplaceModel
  let row: McpTerminalRow
  @Environment(\.dismiss) private var dismiss
  @State private var plan: McpTerminalOffPlan?
  @State private var error: String?
  @State private var working = false

  private var host: HostModel { model.host }
  private var name: String { McpWords.target(row.target, host: host) }
  private var app: String? { McpTerminalApps.app(of: row.target) }

  var body: some View {
    VStack(spacing: 0) {
      TerminalHead(
        target: row.target,
        title: Text(
          app == nil ? "Stop using Kettu’s servers in \(name)’s terminal?" : "Stop using Kettu’s servers in \(name)?"),
        note: Text("Kettu puts \(McpWords.short(row.file)) back as \(name) had it."))
      ScrollView {
        VStack(spacing: 0) {
          if let error { SheetError(text: error) }
          if plan == nil && error == nil {
            DotMatrix(phase: .chase, size: 20, tint: Palette.ink3).padding(.vertical, 40)
          }
          if let plan {
            if !plan.back.isEmpty {
              SheetGroupTitle(title: Text("\(name)’s own entries come back"), count: plan.back.count)
              McpSheetGroup {
                ForEach(plan.back, id: \.name) { item in
                  McpPlanLine(
                    name: item.name, line: item.keys ? Text("With its key, as before") : Text(verbatim: item.command),
                    tag: Text("Back"), tagTone: .ok)
                }
              }
            }
            if !plan.removed.isEmpty {
              SheetGroupTitle(title: Text("Entries Tutti added are removed"), count: plan.removed.count)
              McpSheetGroup {
                ForEach(plan.removed, id: \.self) { entry in
                  McpPlanLine(
                    name: entry,
                    line: Text(app == nil ? "\(name) goes without it in a terminal" : "\(name) goes without it"),
                    tag: Text("Removed"), tagTone: .bad)
                }
              }
            }
            Text(
              plan.tools > 0
                ? "Tutti sessions keep every server as they are. The tools Tutti turned off in the file are turned on again."
                : "Tutti sessions keep every server as they are."
            )
            .font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
            .padding(.horizontal, 32).padding(.top, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
          }
        }
        .padding(.bottom, 24)
      }
      .scrollBounceBehavior(.basedOnSize)
      McpSheetFoot(
        cancel: Text("Cancel"), confirm: Text("Turn off"), busy: working, disabled: plan == nil,
        onCancel: { dismiss() }, onConfirm: { Task { await turnOff() } })
    }
    .task {
      do {
        plan = try await host.client.mcpTerminalOffPlan(row.target)
      } catch {
        self.error = error.localizedDescription
      }
    }
  }

  private func turnOff() async {
    working = true
    do {
      try await host.client.mcpTerminalOff(row.target)
      model.show(
        app == nil
          ? String(localized: "\(name) in a terminal uses its own servers again")
          : String(localized: "\(name) uses its own servers again"))
      await McpLibrary.of(host).loadTerminal()
      dismiss()
    } catch {
      self.error = error.localizedDescription
      working = false
    }
  }
}

/// Entries Kettu wrote that changed outside Kettu: for each, keep the file's version or put
/// Kettu's back. Kettu never changes them back on its own.
struct McpTerminalDriftSheet: View {
  let model: MarketplaceModel
  let row: McpTerminalRow
  @Environment(\.dismiss) private var dismiss
  @State private var drifts: [McpTerminalDrift]?
  @State private var choices: [String: String] = [:]
  @State private var error: String?
  @State private var working = false
  @State private var fit = McpFit()

  private var host: HostModel { model.host }
  private var name: String { McpWords.target(row.target, host: host) }
  private var app: String? { McpTerminalApps.app(of: row.target) }
  private var file: String { (row.file as NSString).lastPathComponent }

  var body: some View {
    VStack(spacing: 0) {
      TerminalHead(
        target: row.target, title: Text("\(name)’s file changed"),
        note: Text(
          "In \(file), \(row.changed) entries Kettu wrote were changed outside Kettu. Kettu won’t change them back on its own."
        )
      )
      .onGeometryChange(for: CGFloat.self) {
        GeometrySafety.nonNegativeFinite($0.size.height)
      } action: { measured in
        if GeometrySafety.valueChangedMeaningfully(from: fit.head, to: measured) { fit.head = measured }
      }
      ScrollView {
        VStack(spacing: 10) {
          if let error { SheetError(text: error) }
          if drifts == nil && error == nil {
            DotMatrix(phase: .chase, size: 20, tint: Palette.ink3).padding(.vertical, 40)
          }
          ForEach(drifts ?? []) { drift in entry(drift) }
        }
        .padding(.bottom, 24)
        .onGeometryChange(for: CGFloat.self) {
          GeometrySafety.nonNegativeFinite($0.size.height)
        } action: { measured in
          if GeometrySafety.valueChangedMeaningfully(from: fit.content, to: measured) { fit.content = measured }
        }
      }
      .scrollBounceBehavior(.basedOnSize)
      McpSheetFoot(
        note: Text("Tutti backs up the file again before it writes."), cancel: Text("Decide later"),
        confirm: Text("Apply"), busy: working, disabled: drifts == nil, onCancel: { dismiss() },
        onConfirm: { Task { await apply() } }
      )
      .onGeometryChange(for: CGFloat.self) {
        GeometrySafety.nonNegativeFinite($0.size.height)
      } action: { measured in
        if GeometrySafety.valueChangedMeaningfully(from: fit.foot, to: measured) { fit.foot = measured }
      }
    }
    .modifier(McpFitted(fit: fit))
    .task {
      do {
        let read = try await host.client.mcpTerminalDrift(row.target)
        drifts = read
        choices = Dictionary(read.map { ($0.name, "file") }, uniquingKeysWith: { first, _ in first })
      } catch {
        self.error = error.localizedDescription
      }
    }
  }

  private func entry(_ drift: McpTerminalDrift) -> some View {
    let changed = drift.kind == "changed"
    let choice = Binding(get: { choices[drift.name] ?? "file" }, set: { choices[drift.name] = $0 })
    return VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 9) {
        if let server = model.kept?.mcp.first(where: { $0.name == drift.name }) {
          MarketTile(art: model.art(.kept(server)), size: .tiny)
        }
        Text(verbatim: drift.name).font(Typography.mono(15, relativeTo: .callout, weight: .semibold))
        Spacer()
        McpTag(text: changed ? Text("Changed") : Text("Removed"), tone: changed ? .warn : nil)
      }
      .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 4)
      RadioRow(
        title: Text(changed ? "Keep the file’s version" : "Leave it out"),
        note: changed
          ? Text(
            "\(Text(verbatim: [drift.command, drift.keys == true ? String(localized: "has a key") : nil].compactMap(\.self).joined(separator: " · ")).font(Typography.mono(12, relativeTo: .caption)))\n\(app == nil ? String(localized: "\(name) runs it itself, and Kettu lists it under Found elsewhere") : String(localized: "\(name) runs it itself, and Kettu lists it under Found elsewhere"))"
          )
          : Text(app == nil ? "\(name) goes without this server in a terminal" : "\(name) goes without this server"),
        on: choice.wrappedValue == "file"
      ) { choice.wrappedValue = "file" }
      .padding(.horizontal, 14).padding(.vertical, 9)
      Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 46)
      RadioRow(
        title: Text("Put Tutti’s back"), note: Text("\(name) gets it through Kettu again"),
        on: choice.wrappedValue == "kettu"
      ) { choice.wrappedValue = "kettu" }
      .padding(.horizontal, 14).padding(.vertical, 9)
    }
    .kitCard(padding: nil)
    .padding(.horizontal, 16)
  }

  private func apply() async {
    working = true
    do {
      try await host.client.mcpTerminalResolve(row.target, choices: choices)
      let library = McpLibrary.of(host)
      async let a: Void = library.loadTerminal()
      async let b: Void = library.loadDiscovery()
      _ = await (a, b)
      dismiss()
    } catch {
      self.error = error.localizedDescription
      working = false
    }
  }
}

/// The backups Kettu made before each change; restoring the first turns the takeover off.
struct McpTerminalRestoreSheet: View {
  let model: MarketplaceModel
  let row: McpTerminalRow
  @Environment(\.dismiss) private var dismiss
  @State private var backups: [McpTerminalBackup]?
  @State private var error: String?
  @State private var working: String?
  @State private var fit = McpFit()

  private var host: HostModel { model.host }

  var body: some View {
    VStack(spacing: 0) {
      TerminalHead(
        target: row.target,
        title: Text(
          "Restore \(Text(verbatim: McpWords.short(row.file)).font(Typography.mono(16, relativeTo: .headline, weight: .semibold)))"
        ),
        note: Text("Tutti backed up the file before each change it made.")
      )
      .onGeometryChange(for: CGFloat.self) {
        GeometrySafety.nonNegativeFinite($0.size.height)
      } action: { measured in
        if GeometrySafety.valueChangedMeaningfully(from: fit.head, to: measured) { fit.head = measured }
      }
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          if let error { SheetError(text: error) }
          if backups == nil && error == nil {
            DotMatrix(phase: .chase, size: 20, tint: Palette.ink3).frame(maxWidth: .infinity).padding(.vertical, 40)
          }
          if let backups {
            McpSheetGroup {
              ForEach(backups) { backup in
                HStack(spacing: 12) {
                  VStack(alignment: .leading, spacing: 2) {
                    Text(title(backup)).font(Typography.scaled(15.5, .medium, relativeTo: .callout))
                      .foregroundStyle(Palette.ink)
                    Text(
                      backup.first
                        ? String(localized: "Its own servers, as you had them. Restoring this turns it off.")
                        : String(localized: "\(backup.servers) servers through Kettu")
                    )
                    .font(Typography.scaled(12.5, relativeTo: .caption))
                    .foregroundStyle(backup.first ? Palette.warning : Palette.ink3)
                  }
                  .frame(maxWidth: .infinity, alignment: .leading)
                  Button {
                    Task { await restore(backup) }
                  } label: {
                    if working == backup.id {
                      DotMatrix(phase: .chase, size: 14, tint: Palette.ink3)
                    } else {
                      Text("Restore")
                    }
                  }
                  .buttonStyle(.secondary(.small))
                  .disabled(working != nil)
                }
                .padding(.horizontal, 14).padding(.vertical, 11)
              }
            }
            Text("Changes made to the file since then are lost.")
              .font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.warning)
              .padding(.horizontal, 32).padding(.top, 8)
            HStack(spacing: 6) {
              Image(icon: .lock).font(Typography.icon(13))
              Text("Every backup is encrypted, its key kept in the keychain.")
            }
            .font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
            .padding(.horizontal, 32).padding(.top, 6)
          }
        }
        .padding(.bottom, 24)
        .onGeometryChange(for: CGFloat.self) {
          GeometrySafety.nonNegativeFinite($0.size.height)
        } action: { measured in
          if GeometrySafety.valueChangedMeaningfully(from: fit.content, to: measured) { fit.content = measured }
        }
      }
      .scrollBounceBehavior(.basedOnSize)
    }
    .modifier(McpFitted(fit: fit))
    .task {
      do {
        backups = try await host.client.mcpTerminalBackups(row.target)
      } catch {
        self.error = error.localizedDescription
      }
    }
  }

  private func title(_ backup: McpTerminalBackup) -> String {
    let when = McpTime.when(backup.at)
    if backup.first { return String(localized: "Before Kettu, \(when)") }
    return switch backup.reason {
    case "takeover": String(localized: "Before turning on, \(when)")
    case "update": String(localized: "Before an update, \(when)")
    case "apply": String(localized: "Before a review, \(when)")
    case "restore": String(localized: "Before a restore, \(when)")
    default: String(localized: "Before turning off, \(when)")
    }
  }

  private func restore(_ backup: McpTerminalBackup) async {
    working = backup.id
    do {
      try await host.client.mcpTerminalRestore(row.target, backupId: backup.id)
      model.show(String(localized: "\(McpWords.short(row.file)) restored"))
      await McpLibrary.of(host).loadTerminal()
      dismiss()
    } catch {
      self.error = error.localizedDescription
      working = nil
    }
  }
}

/// The heights a sheet measures so it opens as tall as what it holds.
struct McpFit: Equatable {
  var head: CGFloat = 0
  var content: CGFloat = 0
  var foot: CGFloat = 0
}

/// Opens a sheet as tall as its head, content and foot, up to the whole height, as `FittedSheet`.
private struct McpFitted: ViewModifier {
  let fit: McpFit
  @State private var detent = PresentationDetent.medium

  private var height: PresentationDetent {
    if let total = GeometrySafety.fittedDetentHeight(
      content: fit.content, extras: [fit.head, fit.foot], padding: 8
    ) {
      return .height(total)
    }
    return .medium
  }

  func body(content: Content) -> some View {
    content
      .presentationDetents([height, .large], selection: $detent)
      .onChange(of: height) { if detent != .large { detent = height } }
  }
}
