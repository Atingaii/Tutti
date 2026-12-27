import KettuKit
import SwiftUI

/// The record of a computer's servers, opened from outside its SSH servers page.
struct HostSshAuditPage: View {
  @State private var model: SshServersModel

  init(host: HostModel) {
    _model = State(initialValue: SshServersModel(host: host))
  }

  var body: some View { SshAuditPage(model: model) }
}

/// What agents and Bots did on the servers, by day, kept for 30 days on the computer.
struct SshAuditPage: View {
  let model: SshServersModel
  /// The server it opens on, by its alias; nil for all of them.
  var server: String?
  @State private var chosen: String?
  @State private var query = ""
  @State private var records: [SshAuditRecord]?
  @State private var shown: SshAuditRecord?
  @State private var file: ExportedFile?
  @State private var exporting = false
  @State private var failure: String?

  private struct ExportedFile: Identifiable {
    let url: URL
    var id: URL { url }
  }

  private var host: HostModel { model.host }

  init(model: SshServersModel, server: String? = nil) {
    self.model = model
    self.server = server
    _chosen = State(initialValue: server)
    _records = State(initialValue: model.records.isEmpty ? nil : model.records)
  }

  var body: some View {
    let list = (records ?? []).filter { record in chosen.map(record.servers.contains) ?? true }
    Form {
      Section {
        chips.formBareRow()
      }
      if records == nil {
        Section { LoadingRow(host: host) }
      } else if list.isEmpty {
        Section {
          SetRow(
            query.isEmpty ? Text("Nothing ran here in the last 30 days") : Text("Nothing matches"),
            lead: .icon(.history)
          ) {}
        }
      } else {
        ForEach(Self.days(list), id: \.day) { day in
          Section {
            ForEach(day.records) { record in
              SetAction {
                shown = record
              } row: {
                SshAuditRow.row(record, host: host)
              }
            }
          } header: {
            SetHead(title(day.day), count: day.records.count)
          }
        }
      }
    }
    .formPage(Text("Audit log"), subtitle: Text("SSH · \(host.displayName)"))
    .searchable(text: $query, prompt: Text("Search commands"))
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button {
          Task { await export() }
        } label: {
          if exporting { ProgressView().controlSize(.small) } else { Image(icon: .share) }
        }
        .disabled(exporting || !host.state.isConnected)
        .accessibilityLabel("Export the log")
      }
    }
    .refreshable { await load() }
    .task(id: query) {
      if !query.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
      guard !Task.isCancelled else { return }
      await load()
    }
    .drawer(item: $shown) { SshAuditDrawer(record: $0, host: host) }
    .sheet(item: $file) { ActivityShareSheet(url: $0.url).presentationDetents([.medium, .large]) }
    .failureAlert($failure)
  }

  private var chips: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 8) {
        chip(Text("All servers"), nil)
        ForEach(model.servers) { chip(Text(verbatim: $0.title), $0.alias) }
      }
      .padding(.horizontal, 16)
    }
    .scrollIndicators(.hidden)
    .padding(.horizontal, -16)
  }

  private func chip(_ title: Text, _ alias: String?) -> some View {
    let on = chosen == alias
    return Button {
      withAnimation(.snappy) { chosen = alias }
    } label: {
      title
        .font(Typography.scaled(14.5, on ? .medium : .regular, relativeTo: .subheadline))
        .foregroundStyle(on ? Palette.card : Palette.ink2)
        .padding(.horizontal, 14)
        .frame(minHeight: 34)
        .background {
          if on { Capsule().fill(Palette.ink) } else { Color.clear.raised(.card, in: Capsule()) }
        }
        .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .padding(.vertical, 5)
    .accessibilityAddTraits(on ? .isSelected : [])
  }

  private static func days(_ records: [SshAuditRecord]) -> [(day: Date, records: [SshAuditRecord])] {
    var days: [(day: Date, records: [SshAuditRecord])] = []
    for record in records {
      let day = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: record.timestamp / 1000))
      if days.last?.day == day {
        days[days.count - 1].records.append(record)
      } else {
        days.append((day, [record]))
      }
    }
    return days
  }

  private func title(_ day: Date) -> Text {
    if Calendar.current.isDateInToday(day) { return Text("Today") }
    if Calendar.current.isDateInYesterday(day) { return Text("Yesterday") }
    return Text(day, format: .dateTime.weekday(.wide).month(.abbreviated).day())
  }

  private func load() async {
    guard host.state.isConnected else { return }
    do {
      let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
      records = try await host.client.querySshAudit(SshAuditQuery(query: text.isEmpty ? nil : text, limit: 500))
    } catch is CancellationError {
      return
    } catch {
      if records == nil { records = [] }
      failure = error.localizedDescription
    }
  }

  private func export() async {
    exporting = true
    defer { exporting = false }
    do {
      let text = try await host.client.exportSshAudit()
      let day = Date.now.formatted(.iso8601.year().month().day())
      let url = FileManager.default.temporaryDirectory.appendingPathComponent("ssh-audit-\(day).jsonl")
      try text.write(to: url, atomically: true, encoding: .utf8)
      file = ExportedFile(url: url)
    } catch {
      failure = error.localizedDescription
    }
  }
}

/// A record's words, in the list and in its drawer.
enum SshAuditRow {
  static func row(_ record: SshAuditRecord, host: HostModel) -> SetRow<EmptyView> {
    SetRow(
      Text(verbatim: what(record)), note: facts(record), lead: lead(record, host: host), mono: isCode(record),
      noteTone: record.action == .blocked ? Palette.danger : nil
    ) {}
  }

  /// A command or a path, not a sentence about what was allowed.
  static func isCode(_ record: SshAuditRecord) -> Bool {
    [record.command, record.path].contains { $0?.isEmpty == false }
  }

  static func what(_ record: SshAuditRecord) -> String {
    if let command = record.command, !command.isEmpty { return command }
    if let path = record.path, !path.isEmpty { return path }
    return record.summary.isEmpty ? record.action.label : record.summary
  }

  /// The agent that ran it, else the Bot, else what kind of thing it was.
  private static func lead(_ record: SshAuditRecord, host: HostModel) -> SetLead {
    if let bot = host.bots.first(where: { $0.name == record.agentName }) {
      return .view(BotAvatarView(avatar: bot.avatar, size: 22, host: host, botId: bot.id, fallbackName: bot.name))
    }
    if let session = host.summaries[record.sessionId] { return .agent(session.agentId) }
    if let agent = host.agents.first(where: { $0.name == record.agentName }) { return .agent(agent.id) }
    return .icon(.terminal)
  }

  /// "api-staging · 9:12 · exit 0".
  static func facts(_ record: SshAuditRecord) -> Text {
    let time = Date(timeIntervalSince1970: record.timestamp / 1000).formatted(date: .omitted, time: .shortened)
    let start = record.servers.isEmpty ? time : "\(record.servers.joined(separator: ", ")) · \(time)"
    switch record.action {
    case .exec:
      let codes = Set((record.exitCodes ?? [:]).values.compactMap { $0 })
      if let code = codes.first(where: { $0 != 0 }) ?? codes.first { return Text("\(start) · exit \(code)") }
      return record.ok ? Text(verbatim: start) : Text("\(start) · failed")
    case .blocked: return Text("\(start) · blocked")
    default: return Text(verbatim: "\(start) · \(record.action.label)")
    }
  }
}

/// One record in full: the whole command, where it ran and who said yes.
private struct SshAuditDrawer: View {
  let record: SshAuditRecord
  let host: HostModel
  @Environment(\.putAway) private var putAway

  var body: some View {
    VStack(spacing: 0) {
      DrawerBar(title: Text(verbatim: record.action.label)) {
        GlassButton(.copy, label: "Copy") { UIPasteboard.general.string = SshAuditRow.what(record) }
      }
      ScrollView {
        Text(verbatim: SshAuditRow.what(record))
          .font(
            SshAuditRow.isCode(record)
              ? Typography.mono(13, relativeTo: .footnote) : Typography.scaled(15, relativeTo: .subheadline)
          )
          .foregroundStyle(Palette.ink)
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(14)
          .background { Color.clear.raised(.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous)) }
          .padding(.horizontal, 16)
        SetFieldCard {
          if !record.servers.isEmpty {
            SetRow(Text("Server"), value: Text(verbatim: record.servers.joined(separator: ", ")))
          }
          SetRow(
            Text("When"),
            value: Text(
              Date(timeIntervalSince1970: record.timestamp / 1000), format: .dateTime.month().day().hour().minute()))
          if !record.agentName.isEmpty { SetRow(Text("By"), value: Text(verbatim: record.agentName)) }
          if let device = record.approvedByDevice, !device.isEmpty {
            SetRow(Text("Allowed on"), value: Text(verbatim: device))
          }
          let codes = (record.exitCodes ?? [:]).sorted { $0.key < $1.key }
          ForEach(codes, id: \.key) { name, code in
            SetRow(
              codes.count > 1 ? Text("Exit on \(name)") : Text("Exit"),
              value: code.map { Text(verbatim: String($0)) } ?? Text("Cut off"))
          }
        }
        .padding(.top, 14)
        if host.summaries[record.sessionId] != nil {
          SessionLinkButton(host: host, sessionId: record.sessionId).padding(16)
        }
      }
      .scrollBounceBehavior(.basedOnSize)
    }
    .drawerHeight(.fit)
  }
}

/// Goes to the session something happened in.
private struct SessionLinkButton: View {
  let host: HostModel
  let sessionId: String
  @Environment(AppModel.self) private var app
  @Environment(\.putAway) private var putAway

  var body: some View {
    Button("Open the session") {
      putAway()
      app.open(.session(SessionRef(hostId: host.id, sessionId: sessionId)))
    }
    .buttonStyle(.secondary(.large, fill: true))
  }
}

extension SshAuditAction {
  var label: String {
    switch self {
    case .grant: String(localized: "Access allowed")
    case .revoke: String(localized: "Access ended")
    case .readFile: String(localized: "Read a file")
    case .exec: String(localized: "Command")
    case .listPorts: String(localized: "Listed ports")
    case .portForward: String(localized: "Opened a port")
    case .blocked: String(localized: "Blocked")
    }
  }
}
