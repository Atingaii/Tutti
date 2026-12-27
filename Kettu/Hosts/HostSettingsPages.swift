import KettuKit
import SwiftUI

/// What the Usage page counts on a host: the agents' own logs, read per agent with Re-import, and
/// clearing Kettu's own record. Reading the logs moved here from Advanced, as on the desktop.
struct UsageSettingsPage: View {
  let host: HostModel
  @State private var status: UsageStatus?
  @State private var reimporting: UsageLogStatus?
  @State private var clearing = false
  @State private var failure: String?

  var body: some View {
    Form {
      if let settings = host.admin.settings {
        Section {
          HostSettingSwitch(
            host: host, title: String(localized: "Usage on \(host.displayName)"),
            detail: String(
              localized:
                "Also count Claude Code, Codex and opencode logs on \(host.displayName) from outside Tutti. Token counts, models and times only, never content."
            ),
            value: settings.usage.fromComputer
          ) { HostSettingsPatch().usageFromComputer($0) }
          if settings.usage.fromComputer, let status {
            ForEach(status.logs, id: \.agentId) { log in
              logRow(log, scanning: status.scanning != nil)
            }
          }
        } header: {
          Text("Count from")
        } footer: {
          FormFootnoteMark {
            if settings.usage.fromComputer, let scanning = status?.scanning, scanning.bytes > 0 {
              Text(
                "Reading the agents\u{2019} logs: \(Self.bytes(scanning.doneBytes)) of \(Self.bytes(scanning.bytes))"
              )
              .monospacedDigit()
            }
          }
        }
        Section {
          Button("Clear Tutti\u{2019}s record\u{2026}", role: .destructive) { clearing = true }
            .disabled(status?.recordSince == nil || !host.state.isConnected)
        } header: {
          Text("Danger zone")
        } footer: {
          FormFootnoteMark {
            Text("Deletes what Tutti counted on \(host.displayName). Agents\u{2019} own logs stay.")
          }
        }
      } else {
        Section { LoadingRow(host: host) }
      }
    }
    .formPage(Text("Usage"))
    .alert(reimportTitle, isPresented: Binding(get: { reimporting != nil }, set: { if !$0 { reimporting = nil } })) {
      Button("Cancel", role: .cancel) {}
      Button("Re-import") { if let log = reimporting { reimport(log) } }
    } message: {
      Text(
        "Tutti forgets what it imported from \(reimportName) and reads its logs again. History the agent has since deleted from its logs cannot come back."
      )
    }
    .alert("Clear Tutti\u{2019}s usage record?", isPresented: $clearing) {
      Button("Cancel", role: .cancel) {}
      Button("Clear record", role: .destructive, action: clear)
    } message: {
      Text("Deletes what Tutti counted. Agents\u{2019} own logs stay.")
    }
    .failureAlert($failure)
    .task { await follow() }
  }

  private func logRow(_ log: UsageLogStatus, scanning: Bool) -> some View {
    HStack(alignment: .top, spacing: 12) {
      Bubble(size: 30) { AgentMark(log.agentId, size: 17) }
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: host.agentName(log.agentId))
        if let error = log.error {
          Text(verbatim: error).font(.subheadline).foregroundStyle(Palette.danger)
        } else {
          Text(verbatim: facts(log, scanning: scanning)).font(Typography.facts).foregroundStyle(Palette.ink3)
        }
        if log.found == true {
          Button("Re-import\u{2026}") { reimporting = log }
            .font(.subheadline)
            .buttonStyle(.borderless)
            .disabled(scanning || !host.state.isConnected)
            .padding(.top, 2)
        }
      }
    }
  }

  /// "18,240 requests since Sep 2 · synced 3 min ago", as the desktop's row reads.
  private func facts(_ log: UsageLogStatus, scanning: Bool) -> String {
    var facts: [String] = []
    switch log.found {
    case nil: facts.append(scanning ? String(localized: "Reading the logs\u{2026}") : String(localized: "Not read yet"))
    case false: facts.append(String(localized: "No logs found"))
    case true:
      if let first = log.first {
        let date = Date(timeIntervalSince1970: first / 1000).formatted(.dateTime.month(.abbreviated).day())
        facts.append(
          log.rows == 1
            ? String(localized: "1 request since \(date)")
            : String(localized: "\(log.rows.formatted()) requests since \(date)"))
      } else {
        facts.append(String(localized: "No requests yet"))
      }
    }
    if let synced = log.syncedAt {
      let ago = Date(timeIntervalSince1970: host.clock.local(synced) / 1000).formatted(.relative(presentation: .named))
      facts.append(String(localized: "synced \(ago)"))
    }
    return facts.joined(separator: " · ")
  }

  private var reimportName: String { reimporting.map { host.agentName($0.agentId) } ?? "" }

  private var reimportTitle: String { String(localized: "Re-import \(reimportName)\u{2019}s logs?") }

  private static func bytes(_ count: Int) -> String { Int64(count).formatted(.byteCount(style: .file)) }

  private func follow() async {
    host.admin.start()
    status = try? await host.client.usageStatus()
    for await event in host.events() {
      switch event["type"]?.stringValue {
      case "usage.status":
        if let next = try? (event["status"] ?? .null).decode(as: UsageStatus.self) { status = next }
      case "usage.changed", "settings.changed":
        if let next = try? await host.client.usageStatus() { status = next }
      default: break
      }
    }
  }

  private func reimport(_ log: UsageLogStatus) {
    Task {
      do { try await host.client.reimportUsage(log.agentId) } catch { failure = error.localizedDescription }
    }
  }

  private func clear() {
    Task {
      do {
        try await host.client.clearUsageRecord()
        status = try? await host.client.usageStatus()
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}
