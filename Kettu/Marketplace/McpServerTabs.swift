import KettuKit
import SwiftUI

// A library server's Tools, Calls, Logs and Settings tabs. Calls and logs are read every 5 seconds
// while their tab shows, as the desktop reads them.

// MARK: Tools

private enum ToolFilter: Hashable { case all, on, off, held }

/// The tools the server listed last, each with its switch for every agent.
struct McpToolsTab: View {
  let model: MarketplaceModel
  let server: MarketServer
  let insight: McpServerInsight?
  /// The tools that changed since the user accepted them, if any.
  var changes: McpToolChanges?
  @Binding var sheet: MarketSheet?
  @State private var query = ""
  @State private var filter: ToolFilter = .all

  var body: some View {
    if let changes { banner(changes) }
    if let tools = insight?.tools {
      // A held tool counts as neither on nor off: agents get it once the change is accepted.
      let held = tools.filter(\.isHeld).count
      let off = tools.filter { $0.off && !$0.isHeld }.count
      Section {
        VStack(spacing: 8) {
          SearchField(prompt: Text("Search tools"), text: $query, desk: true)
          Segmented(selection: $filter, options: held > 0 ? [.all, .on, .off, .held] : [.all, .on, .off], small: true) {
            filter in
            switch filter {
            case .all: Text("All \(tools.count)")
            case .on: Text("On \(tools.count - off - held)")
            case .off: Text("Off \(off)")
            case .held: Text("Held \(held)")
            }
          }
          .accessibilityLabel(Text("Which tools"))
        }
        .formBareRow()
      }
      .listSectionSpacing(12)
      let shown = shown(tools)
      Section {
        if shown.isEmpty {
          Text("No tools match.").foregroundStyle(Palette.ink3)
        }
        ForEach(shown) { tool in row(tool) }
      }
    } else {
      Section {
        Text("Its tools show here once a session or a check has listed them.")
          .font(Typography.scaled(14, relativeTo: .subheadline)).foregroundStyle(Palette.ink3)
      }
    }
  }

  private func shown(_ tools: [McpToolInfo]) -> [McpToolInfo] {
    let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
    return tools.filter { tool in
      let picked =
        switch filter {
        case .all: true
        case .on: !tool.off && !tool.isHeld
        case .off: tool.off && !tool.isHeld
        case .held: tool.isHeld
        }
      return picked
        && (needle.isEmpty || tool.name.lowercased().contains(needle) || tool.summary.lowercased().contains(needle))
    }
  }

  /// What changed and what Kettu does about it, with the button that opens the changes.
  private func banner(_ changes: McpToolChanges) -> some View {
    Section {
      HStack(alignment: .top, spacing: 10) {
        Image(icon: changes.guardKind == .hold ? .lock : .info).font(Typography.icon(16))
          .foregroundStyle(Palette.warning).padding(.top, 1)
        VStack(alignment: .leading, spacing: 10) {
          Text(verbatim: McpWords.changedBanner(changes))
            .font(Typography.scaled(14, relativeTo: .subheadline)).foregroundStyle(Palette.warning)
            .fixedSize(horizontal: false, vertical: true)
          Button("Review changes") { review() }.buttonStyle(.secondary(.small))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(EdgeInsets(top: 13, leading: 14, bottom: 13, trailing: 14))
      .background(Palette.warningTint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
      .formBareRow()
    }
    .listSectionSpacing(12)
  }

  private func review() { sheet = .toolReview(serverId: server.id, title: server.title) }

  private func row(_ tool: McpToolInfo) -> some View {
    HStack(alignment: .top, spacing: 12) {
      if tool.isHeld {
        // In the switch's place: the change waits for the user, so the tool can't be turned on here.
        Button(action: review) {
          Image(icon: .lock).font(Typography.icon(15)).foregroundStyle(Palette.warning)
            .frame(width: 51, height: 31)
            .background(Palette.warningTint, in: Capsule())
            .overlay(Capsule().strokeBorder(Palette.warning.opacity(0.3), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .padding(.top, 1)
        .accessibilityLabel(Text("Changed since you accepted it; agents get it once you accept the change"))
      } else {
        Toggle(isOn: Binding(get: { !tool.off }, set: { on in set(tool, on) })) {
          Text("Turn \(tool.name) on for every agent")
        }
        .labelsHidden()
        .padding(.top, 1)
      }
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 8) {
          Text(verbatim: tool.name).font(Typography.mono(14, relativeTo: .subheadline, weight: .medium)).kerning(-0.28)
            .foregroundStyle(Palette.ink).lineLimit(1)
          Spacer(minLength: 6)
          Text(verbatim: McpWords.toolSize(tool.bytes)).monospacedDigit()
            .font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.faint)
        }
        if !tool.summary.isEmpty {
          Text(verbatim: tool.summary).font(Typography.scaled(13.5, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3).lineLimit(1)
        }
        if !tool.tags.isEmpty || tool.change != nil {
          HStack(spacing: 5) {
            if let change = tool.change {
              McpTag(text: change == "added" ? Text("New") : Text("Changed"), tone: change == "added" ? .blue : .warn)
            }
            ForEach(tool.tags, id: \.self) { tag in
              McpToolTag(tag: tag)
            }
          }
          .padding(.top, 3)
        }
      }
      .opacity(tool.off ? 0.55 : 1)
    }
    .formRowInsets(EdgeInsets(top: 11, leading: 14, bottom: 11, trailing: 14))
  }

  private func set(_ tool: McpToolInfo, _ on: Bool) {
    Task {
      await model.changeServer(server.id) { server in
        var off = server.toolsOff
        if on { off.removeAll { $0 == tool.name } } else if !off.contains(tool.name) { off.append(tool.name) }
        server.toolsOff = off
      }
    }
  }
}

// MARK: Calls

private enum CallRange: String, CaseIterable, Hashable {
  case hour, day, week, month

  var seconds: Double {
    switch self {
    case .hour: 3600
    case .day: 86_400
    case .week: 7 * 86_400
    case .month: 30 * 86_400
    }
  }

  var words: String {
    switch self {
    case .hour: String(localized: "Last hour")
    case .day: String(localized: "Last 24 hours")
    case .week: String(localized: "Last 7 days")
    case .month: String(localized: "Last 30 days")
    }
  }
}

/// A server's recent calls, their metadata only, grouped by day.
struct McpCallsTab: View {
  let model: MarketplaceModel
  let server: MarketServer
  @Binding var sheet: MarketSheet?
  let open: (String) -> Void
  @State private var failed = false
  @State private var range: CallRange = .day
  @State private var query = ""
  @State private var calls: [McpCallRecord]?
  @State private var failedCount: Int?
  @State private var opened: Double?

  private var host: HostModel { model.host }

  var body: some View {
    Section {
      VStack(spacing: 8) {
        SearchField(prompt: Text("Search by tool"), text: $query, desk: true)
        HStack(spacing: 8) {
          Segmented(selection: $failed, options: [false, true], small: true) { failed in
            if failed, let failedCount, failedCount > 0 {
              Text("Failed \(Text(failedCount, format: .number).foregroundStyle(Palette.danger))")
            } else {
              failed ? Text("Failed") : Text("All")
            }
          }
          .frame(width: 184)
          .accessibilityLabel(Text("Which calls"))
          Spacer(minLength: 0)
          PopButton {
            CallRange.allCases.map { choice in .row(choice.words, on: choice == range) { range = choice } }
          } label: {
            HStack(spacing: 4) {
              Text(verbatim: range.words).lineLimit(1)
              Image(icon: .chevronDown).font(Typography.icon(13)).foregroundStyle(Palette.faint)
            }
            .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 11).frame(minHeight: 30)
            .background { Color.clear.raised(.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous)) }
          }
          .buttonStyle(.plain)
          .accessibilityLabel(Text("Time range"))
          .accessibilityValue(Text(verbatim: range.words))
        }
      }
      .formBareRow()
    }
    .listSectionSpacing(12)
    if let calls {
      if calls.isEmpty {
        Section {
          Text(failed ? "No failed calls in this time." : "No calls in this time.").foregroundStyle(Palette.ink3)
        }
      }
      ForEach(days(calls), id: \.day) { group in
        Section {
          ForEach(Array(group.calls.enumerated()), id: \.offset) { _, call in row(call) }
        } header: {
          Text(verbatim: group.title)
        }
      }
    } else {
      Section { FormLoadingRow() }
    }
    Section {
    } footer: {
      FormFootnoteMark {
        Text("Calls are kept for 30 days. What was sent and returned stays in the session.")
      }
    }
    .task(id: "\(failed)\(range)\(query)") {
      while !Task.isCancelled {
        await read()
        try? await Task.sleep(for: .seconds(5))
      }
    }
  }

  private func read() async {
    let since = (Date.now.timeIntervalSince1970 - range.seconds) * 1000
    let needle = query.trimmingCharacters(in: .whitespaces)
    let read = try? await host.client.mcpCalls(
      serverId: server.id, failed: failed, since: since, query: needle.isEmpty ? nil : needle)
    calls = read ?? []
    if failed {
      failedCount = calls?.count
    } else {
      failedCount = calls?.filter { $0.result != "ok" }.count
    }
  }

  private func days(_ calls: [McpCallRecord]) -> [(day: Date, title: String, calls: [McpCallRecord])] {
    let calendar = Calendar.current
    let grouped = Dictionary(grouping: calls) { calendar.startOfDay(for: Date(timeIntervalSince1970: $0.at / 1000)) }
    return grouped.keys.sorted(by: >).map { day in
      let title =
        calendar.isDateInToday(day)
        ? String(localized: "Today")
        : calendar.isDateInYesterday(day)
          ? String(localized: "Yesterday") : day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
      return (day, title, (grouped[day] ?? []).sorted { $0.at > $1.at })
    }
  }

  private func row(_ call: McpCallRecord) -> some View {
    let failed = call.result != "ok"
    let open = failed && opened == call.at
    return VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        Text(verbatim: McpTime.clock(call.at)).monospacedDigit()
          .font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
          .lineLimit(1).fixedSize()
          .frame(minWidth: 40, alignment: .leading)
        VStack(alignment: .leading, spacing: 3) {
          HStack(spacing: 8) {
            Text(verbatim: call.tool).font(Typography.mono(14, relativeTo: .subheadline, weight: .medium)).tracking(
              -0.28
            )
            .foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            Text(
              verbatim: call.result == "refused" ? "—" : "\(McpWords.seconds(call.ms)) · \(McpWords.size(call.bytes))"
            )
            .monospacedDigit().font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3)
            .lineLimit(1).fixedSize()
            result(call.result)
          }
          who(call)
          if open { why(call) }
        }
      }
      .contentShape(Rectangle())
      .onTapGesture {
        guard failed else { return }
        withAnimation(.snappy) { opened = open ? nil : call.at }
      }
    }
    .formRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
  }

  private func result(_ result: String) -> some View {
    let (words, tone): (Text, Color) =
      switch result {
      case "ok": (Text("OK"), Palette.success)
      case "refused": (Text("Refused"), Palette.ink3)
      case "cancelled": (Text("Cancelled"), Palette.ink3)
      case "tool-error": (Text("Tool error"), Palette.warning)
      default: (Text("Failed"), Palette.danger)
      }
    return words.font(Typography.scaled(13, .medium, relativeTo: .footnote)).foregroundStyle(tone)
      .lineLimit(1).fixedSize()
  }

  @ViewBuilder private func who(_ call: McpCallRecord) -> some View {
    let line = HStack(spacing: 5) {
      if let agentId = call.agentId {
        AgentMark(agentId, size: 13)
      } else {
        Image(icon: .terminal).font(Typography.icon(13)).foregroundStyle(Palette.faint)
      }
      whoText(call).lineLimit(1)
    }
    .font(Typography.scaled(13, relativeTo: .footnote))
    if let id = call.sessionId, host.summary(id) != nil {
      Button {
        open(id)
      } label: {
        line.foregroundStyle(Palette.ink)
      }
      .buttonStyle(.plain)
    } else {
      line.foregroundStyle(Palette.ink3)
    }
  }

  private func whoText(_ call: McpCallRecord) -> Text {
    if let id = call.sessionId {
      return Text(verbatim: host.summary(id)?.title ?? String(localized: "A session"))
    }
    if let agentId = call.agentId {
      let agent = host.agentName(agentId)
      return call.folder.map { Text("\(agent) in a terminal · \(McpWords.short($0))") }
        ?? Text("\(agent) in a terminal")
    }
    if let app = call.app { return Text("From \(McpTerminalApps.names[app] ?? app)") }
    return Text("Outside a session")
  }

  private func why(_ call: McpCallRecord) -> some View {
    let signIn = call.error?.contains("needs sign-in") == true
    return VStack(alignment: .leading, spacing: 6) {
      Text(verbatim: call.error ?? whyWords(call.result))
        .font(Typography.scaled(13.5, .medium, relativeTo: .footnote)).foregroundStyle(Palette.ink)
      if call.result == "error" {
        Text("Tutti checks the server after a failed call; see Status on Overview, and Logs for a command server.")
      } else if call.result == "refused" {
        Text("Tutti refuses a tool or server turned off in it; turn it back on to allow the call.")
      }
      HStack(spacing: 8) {
        if let id = call.sessionId, host.summary(id) != nil {
          Button("Open in session") { open(id) }.buttonStyle(.secondary(.small))
        }
        if signIn {
          Button("Sign in again") { Task { sheet = await model.mcpSignIn(server) } }.buttonStyle(.primary(.small))
        }
      }
      .padding(.top, 2)
    }
    .font(Typography.scaled(13, relativeTo: .footnote))
    .foregroundStyle(Palette.ink2)
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Palette.dangerTint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .padding(.top, 9)
  }

  private func whyWords(_ result: String) -> String {
    switch result {
    case "tool-error": String(localized: "The tool reported an error. What it said is in the session.")
    case "refused": String(localized: "Tutti refused the call.")
    case "cancelled": String(localized: "The agent cancelled the call.")
    default: String(localized: "The call failed.")
    }
  }
}

// MARK: Logs

/// A command server's error output, per process, the last 1 MB of each, its keys masked.
struct McpLogsTab: View {
  let model: MarketplaceModel
  let server: MarketServer
  @State private var logs: [McpServerLog]?
  @State private var chosen: String?

  private var host: HostModel { model.host }

  var body: some View {
    Group {
      if let logs {
        if let log = logs.first(where: { $0.instance == chosen }) ?? logs.last {
          Section {
            HStack(spacing: 8) {
              picker(logs, log)
              Button {
                UIPasteboard.general.string = log.text
                model.show(String(localized: "Copied the log"))
              } label: {
                Label("Copy", image: .copy)
              }
              .buttonStyle(.secondary(.large))
              .disabled(log.text.isEmpty)
            }
            .formBareRow()
          }
          .listSectionSpacing(10)
          Section {
            if log.text.isEmpty {
              Text("This process has written nothing yet.").foregroundStyle(Palette.ink3)
            } else {
              McpLogBox(text: log.text).formBareRow()
            }
          } footer: {
            FormFootnoteMark {
              Text(
                "What the server wrote to its error output, the last 1 MB of each process. Keys are masked when the log goes into a problem report."
              )
            }
          }
        } else {
          Section {
            Text("No logs yet. Each process keeps its last 1 MB here once it starts.")
              .font(Typography.scaled(14, relativeTo: .subheadline)).foregroundStyle(Palette.ink3)
          }
        }
      } else {
        Section { FormLoadingRow() }
      }
    }
    .task(id: server.id) {
      while !Task.isCancelled {
        logs = (try? await host.client.mcpLogs(server.id)) ?? []
        try? await Task.sleep(for: .seconds(5))
      }
    }
  }

  private func label(_ log: McpServerLog) -> String {
    log.sessionId.flatMap { host.summary($0)?.title } ?? McpWords.short(log.folder)
  }

  private func picker(_ logs: [McpServerLog], _ log: McpServerLog) -> some View {
    PopButton {
      logs.map { item in
        .row(
          label(item), value: item.running ? String(localized: "running") : String(localized: "ended"),
          on: item.instance == log.instance
        ) { chosen = item.instance }
      }
    } label: {
      HStack(spacing: 8) {
        if let agentId = log.sessionId.flatMap({ host.summary($0)?.agentId }) { AgentMark(agentId, size: 16) }
        Text(verbatim: label(log)).foregroundStyle(Palette.ink).lineLimit(1)
        Text(log.running ? "running" : "ended").font(Typography.facts).foregroundStyle(Palette.ink3)
        Spacer(minLength: 4)
        Image(icon: .chevronDown).font(Typography.icon(15)).foregroundStyle(Palette.faint)
      }
      .font(Typography.body)
      .padding(.horizontal, 13)
      .frame(minHeight: 46)
      .background {
        Color.clear.raised(.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
      }
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text("Process"))
  }
}

/// The log's lines in mono, warnings amber and errors red, as the desktop picks them, on a tint
/// across the box, with a leading clock time in the faint gray.
private struct McpLogBox: View {
  let text: String
  @State private var width: CGFloat = 0

  private static let warn = try! NSRegularExpression(pattern: #"\bwarn(ing)?\b"#, options: .caseInsensitive)
  private static let error = try! NSRegularExpression(
    pattern: #"\b(error|fatal|exception|panic|traceback)\b"#, options: .caseInsensitive)
  private static let time = try! NSRegularExpression(pattern: #"^\d{1,2}:\d{2}:\d{2}(\.\d+)?(?= )"#)

  var body: some View {
    let lines = TextLines.split(text).suffix(400)
    ScrollView(.horizontal, showsIndicators: false) {
      VStack(alignment: .leading, spacing: 0) {
        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
          let kind = kind(line)
          words(line, kind: kind).fixedSize()
            .padding(.horizontal, 12)
            // 1.62 of the 11.5 font, as the frame's lines.
            .frame(minHeight: 18.6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ground(kind))
        }
      }
      // At least the box's width, so a tinted line runs to its edge.
      .frame(minWidth: width, alignment: .leading)
      .font(Typography.mono(11.5, relativeTo: .caption)).kerning(-0.23)
      .padding(.vertical, 10)
    }
    .onGeometryChange(for: CGFloat.self) {
      $0.size.width
    } action: {
      width = $0
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .kitCard(padding: nil)
    .textSelection(.enabled)
  }

  private enum Kind { case plain, warn, error }

  private func kind(_ line: String) -> Kind {
    let range = NSRange(line.startIndex..., in: line)
    if Self.error.firstMatch(in: line, range: range) != nil { return .error }
    if Self.warn.firstMatch(in: line, range: range) != nil { return .warn }
    return .plain
  }

  private func words(_ line: String, kind: Kind) -> Text {
    let ink: Color =
      switch kind {
      case .plain: Palette.ink
      case .warn: Palette.warning
      case .error: Palette.danger
      }
    guard !line.isEmpty else { return Text(verbatim: " ") }
    let range = NSRange(line.startIndex..., in: line)
    guard let match = Self.time.firstMatch(in: line, range: range), let end = Range(match.range, in: line) else {
      return Text(verbatim: line).foregroundStyle(ink)
    }
    return Text(verbatim: String(line[end])).foregroundStyle(Palette.faint)
      + Text(verbatim: String(line[end.upperBound...])).foregroundStyle(ink)
  }

  private func ground(_ kind: Kind) -> Color {
    switch kind {
    case .plain: .clear
    case .warn: Palette.warningTint
    case .error: Palette.dangerTint
    }
  }
}

// MARK: Settings

/// Settings: the command or address, its keys and values, its sign-in, how Kettu runs it, and
/// removing it.
struct McpSettingsTab: View {
  let model: MarketplaceModel
  let server: MarketServer
  @Binding var sheet: MarketSheet?
  let remove: () -> Void
  @State private var text = ""
  @State private var saving = false
  @State private var signingIn = false

  private var host: HostModel { model.host }
  private var initial: String { server.spec.commandLine }

  var body: some View {
    let remote = server.spec.isRemote
    Section {
      if remote {
        Text(verbatim: initial).font(Typography.mono(14, relativeTo: .subheadline, weight: .medium)).kerning(-0.28)
          .foregroundStyle(Palette.ink)
          .textSelection(.enabled)
      } else {
        TextField(text: $text, axis: .vertical) { Text("Command") }
          .font(Typography.mono(14, relativeTo: .subheadline, weight: .medium)).kerning(-0.28)
          .autocorrectionDisabled()
          .textInputAutocapitalization(.never)
        if text != initial {
          Button {
            Task { await save() }
          } label: {
            if saving { DotMatrix(phase: .chase, size: 16, tint: Palette.ink3) } else { Text("Save changes") }
          }
          .disabled(server.spec.running(text) == nil || saving)
        }
      }
    } header: {
      Text(remote ? "Address" : "Command")
    } footer: {
      FormFootnoteMark {
        if !remote { Text("Tutti starts it on \(host.displayName) in your login shell, in each session’s folder.") }
      }
    }
    .onAppear { text = initial }
    .onChange(of: initial) { text = initial }
    values
    if remote { signIn }
    run
    Section {
      DestructiveRow(title: Text("Remove from Tutti…"), action: remove)
        .disabled(model.kettuPlugins.plugin(ofItem: server.id) != nil)
    }
  }

  private func save() async {
    guard let spec = server.spec.running(text) else { return }
    saving = true
    await model.changeServer(server.id) { $0.spec = spec }
    saving = false
  }

  /// Environment variables or HTTP headers: a value Kettu keeps in the keychain, or one written in
  /// the spec, read from the login shell when it names a variable.
  @ViewBuilder private var values: some View {
    let entries: [JSONValue] = {
      if case .array(let items)? = server.spec.json[server.spec.isRemote ? "headers" : "env"] { return items }
      return []
    }()
    if !entries.isEmpty {
      let kept = model.keys[server.id] ?? []
      Section {
        ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
          let name = entry["name"]?.stringValue ?? ""
          HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
              Text(verbatim: name).font(Typography.mono(14, relativeTo: .subheadline, weight: .semibold))
                .foregroundStyle(Palette.ink)
              Group {
                if entry["input"] == .bool(true) {
                  if kept.contains(name) {
                    HStack(spacing: 4) {
                      Image(icon: .key).font(Typography.icon(13))
                      Text("Set · in the keychain")
                    }
                  } else {
                    Text("Not set")
                  }
                } else {
                  let value = entry["value"]?.stringValue ?? ""
                  HStack(spacing: 4) {
                    Text(verbatim: value).font(Typography.mono(12.5, relativeTo: .caption)).lineLimit(1)
                    if value.contains("${") { Text("· Read from the login shell") }
                  }
                }
              }
              .font(Typography.facts)
              .foregroundStyle(Palette.ink3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if entry["input"] == .bool(true) {
              Button("Change…") { sheet = .keys(server) }.buttonStyle(.secondary(.small))
            }
          }
        }
      } header: {
        Text(server.spec.isRemote ? "HTTP headers" : "Environment variables")
      }
    }
  }

  @ViewBuilder private var signIn: some View {
    if server.spec.oauthFlow != nil || server.spec.isRemote {
      Section {
        HStack {
          Text("Sign in").frame(maxWidth: .infinity, alignment: .leading)
          if case .connected? = model.connections[server.id] {
            Button("Sign out") { Task { await model.disconnect(server) } }.buttonStyle(.secondary(.small))
          } else {
            Button("Sign in") {
              Task {
                signingIn = true
                sheet = await model.mcpSignIn(server)
                signingIn = false
              }
            }
            .buttonStyle(.secondary(.small)).disabled(signingIn)
          }
        }
      }
    }
  }

  private static let idleChoices = [5, 10, 30, 60, 240]
  private static let startChoices = [15, 30, 60, 120, 300]

  @ViewBuilder private var run: some View {
    let byAgent = server.runMode == "agent"
    if !server.spec.isRemote {
      Section {
        ForEach(McpRun.modes, id: \.self) { mode in
          RadioRow(
            title: Text(verbatim: McpRunWords.title(mode)),
            note: Text(verbatim: McpRunWords.line(mode)).foregroundStyle(
              mode == "agent" ? Palette.warning : Palette.ink3),
            on: server.runMode == mode
          ) {
            change { $0.mode = mode }
          }
        }
      } header: {
        Text("How it runs")
      }
    }
    Section {
      if !server.spec.isRemote {
        Picker(selection: Binding(get: { server.idleMinutes }, set: { value in change { $0.idleMinutes = value } })) {
          ForEach(Self.choices(Self.idleChoices, server.idleMinutes), id: \.self) {
            Text(verbatim: McpRunWords.minutes($0)).tag($0)
          }
        } label: {
          Text("Stop when idle for")
        }
        .disabled(byAgent)
      }
      Picker(selection: Binding(get: { server.startSeconds }, set: { value in change { $0.startSeconds = value } })) {
        ForEach(Self.choices(Self.startChoices, server.startSeconds), id: \.self) {
          Text(verbatim: McpRunWords.seconds($0)).tag($0)
        }
      } label: {
        Text("Wait for it to start")
      }
      .disabled(byAgent)
    } header: {
      if server.spec.isRemote { Text("How it runs") }
    }
  }

  /// The choices with the one in effect among them, so a value set elsewhere still shows.
  private static func choices(_ list: [Int], _ current: Int) -> [Int] {
    Array(Set(list + [current])).sorted()
  }

  private func change(_ edit: @escaping (inout McpRun) -> Void) {
    Task {
      await model.changeServer(server.id) { server in
        var run = server.run ?? McpRun()
        edit(&run)
        server.run = run
      }
    }
  }
}
