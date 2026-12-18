import KettuKit
import SwiftUI

// Pages of a host's settings that read their own lists from the host each time they show:
// artifacts' page permissions, what the Usage page counts, and the devices agents may always use.

/// What the user allowed artifacts' pages on the host, with Revoke, which takes it all back so the
/// page asks again next time.
struct PagePermissionsPage: View {
  let host: HostModel
  @State private var consents: [ArtifactConsent]?
  @State private var kinds: [String: ArtifactKind] = [:]
  @State private var readError: String?
  @State private var revoking: Set<String> = []
  @State private var failure: String?

  var body: some View {
    Form {
      if let consents {
        if consents.isEmpty {
          ContentUnavailableView {
            Label("No page permissions", image: .artifacts)
          } description: {
            Text("When a page asks to read project files or ask your agent and you allow it, it shows here.")
          }
          .formBareRow()
        } else {
          Section {
            ForEach(consents) { row($0) }
          } header: {
            CountedHeader(title: Text("Page permissions"), count: consents.count)
          } footer: {
            FormFootnoteMark {
              Text(
                "When a page asks to read project files or ask your agent and you allow it, it shows here. Revoked, it asks again next time."
              )
            }
          }
        }
      } else if let readError {
        Section {
          Label {
            Text("The permissions could not be read: \(readError)")
          } icon: {
            Image(icon: .alertCircle).foregroundStyle(Palette.dangerStrong)
          }
          Button("Try again") { Task { await read() } }
        }
      } else {
        Section { LoadingRow(host: host) }
      }
    }
    .formPage(Text("Artifacts"))
    .failureAlert($failure)
    .task { await follow() }
  }

  private func row(_ consent: ArtifactConsent) -> some View {
    HStack(spacing: 12) {
      Image(icon: kinds[consent.artifactId]?.symbol ?? .copy)
        .font(Typography.icon(17))
        .foregroundStyle(.secondary)
        .frame(width: 26)
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: consent.title).lineLimit(1)
        Text(verbatim: allowed(consent)).font(.subheadline)
        Text(verbatim: consent.project.isEmpty ? String(localized: "No project") : host.projectName(consent.project))
          .font(Typography.facts).foregroundStyle(Palette.ink3).lineLimit(1)
      }
      Spacer(minLength: 4)
      Button("Revoke", role: .destructive) { revoke(consent) }
        .buttonStyle(.danger(.small))
        .fontWeight(.medium)
        .disabled(revoking.contains(consent.artifactId) || !host.state.isConnected)
    }
  }

  /// "Read files · Ask Claude Code".
  private func allowed(_ consent: ArtifactConsent) -> String {
    consent.capabilities.compactMap { capability in
      switch capability {
      case .files: String(localized: "Read files")
      case .sample: String(localized: "Ask \(consent.agent ?? String(localized: "your agent"))")
      case .other: nil
      }
    }
    .joined(separator: " · ")
  }

  private func follow() async {
    await read()
    if let list = try? await host.client.artifacts() {
      kinds = Dictionary(list.map { ($0.id, $0.kind) }, uniquingKeysWith: { first, _ in first })
    }
    for await event in host.events() {
      if event["type"]?.stringValue == "artifacts.consentsChanged" { await read() }
    }
  }

  private func read() async {
    do {
      consents = try await host.client.artifactConsents()
      readError = nil
    } catch {
      if consents == nil { readError = error.localizedDescription }
    }
  }

  private func revoke(_ consent: ArtifactConsent) {
    revoking.insert(consent.artifactId)
    Task {
      do {
        try await host.client.revokeConsent(consent.artifactId)
        withAnimation { consents?.removeAll { $0.artifactId == consent.artifactId } }
      } catch {
        failure = error.localizedDescription
      }
      revoking.remove(consent.artifactId)
    }
  }
}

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
                "Also count Claude Code, Codex and opencode logs on \(host.displayName) from outside Kettu. Token counts, models and times only, never content."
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
          Button("Clear Kettu\u{2019}s record\u{2026}", role: .destructive) { clearing = true }
            .disabled(status?.recordSince == nil || !host.state.isConnected)
        } header: {
          Text("Danger zone")
        } footer: {
          FormFootnoteMark {
            Text("Deletes what Kettu counted on \(host.displayName). Agents\u{2019} own logs stay.")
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
        "Kettu forgets what it imported from \(reimportName) and reads its logs again. History the agent has since deleted from its logs cannot come back."
      )
    }
    .alert("Clear Kettu\u{2019}s usage record?", isPresented: $clearing) {
      Button("Cancel", role: .cancel) {}
      Button("Clear record", role: .destructive, action: clear)
    } message: {
      Text("Deletes what Kettu counted. Agents\u{2019} own logs stay.")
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
      let ago = Date(timeIntervalSince1970: synced / 1000).formatted(.relative(presentation: .named))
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

/// The phones and simulators agents use on the host without asking first, with Remove, after
/// which the device's next agent asks again.
struct AllowedDevicesPage: View {
  let host: HostModel
  @State private var ids: [String]?
  @State private var readError: String?
  @State private var failure: String?
  @State private var deviceListWatchToken = UUID()

  private var devices: MobileDevicesModel { .of(host) }

  var body: some View {
    Form {
      if let ids {
        if ids.isEmpty {
          ContentUnavailableView {
            Label("No device is always allowed", image: .phone)
          } description: {
            Text("Choose Always allow this device when an agent asks.")
          }
          .formBareRow()
        } else {
          Section {
            ForEach(ids, id: \.self) { row($0) }
          } header: {
            CountedHeader(title: Text("Always allowed"), count: ids.count)
          } footer: {
            FormFootnoteMark {
              Text("Devices agents use without asking first. Remove one and its next agent asks again.")
            }
          }
        }
      } else if let readError {
        Section {
          Label {
            Text(verbatim: readError)
          } icon: {
            Image(icon: .alertCircle).foregroundStyle(Palette.dangerStrong)
          }
        }
      } else {
        Section { LoadingRow(host: host) }
      }
    }
    .formPage(Text("Mobile devices"))
    .failureAlert($failure)
    .onAppear { host.deviceListWatcher.retain(deviceListWatchToken) }
    .onDisappear { host.deviceListWatcher.release(deviceListWatchToken) }
    .task {
      async let list: Void = devices.load()
      do { ids = try await devices.client.allowed() } catch { readError = error.localizedDescription }
      await list
    }
  }

  private func row(_ id: String) -> some View {
    let device = devices.devices.first { $0.id == id }
    return HStack(spacing: 12) {
      Image(icon: device?.icon ?? .phone)
        .font(Typography.icon(19))
        .foregroundStyle(.secondary)
        .frame(width: 26)
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: device?.name ?? id).lineLimit(1)
        Text(verbatim: device?.detail ?? String(localized: "Not on this host now"))
          .font(Typography.facts).foregroundStyle(Palette.ink3).lineLimit(1)
      }
      .opacity(device == nil ? 0.55 : 1)
      Spacer(minLength: 4)
      Button("Remove", role: .destructive) { forget(id) }
        .buttonStyle(.danger(.small))
        .fontWeight(.medium)
        .disabled(!host.state.isConnected)
    }
  }

  private func forget(_ id: String) {
    Task {
      do {
        try await devices.client.forget(id)
        withAnimation { ids?.removeAll { $0 == id } }
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}
