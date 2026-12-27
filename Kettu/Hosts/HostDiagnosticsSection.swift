import KettuKit
import SwiftUI
import UIKit

/// Finding out what went wrong on a host: reporting it, recording the steps, its logs, detailed
/// records and debug mode, which only the host itself can turn on.
struct HostDiagnosticsSections: View {
  let host: HostModel
  let settings: HostSettings
  let onNotice: (String) -> Void
  let onFailure: (String) -> Void

  @Environment(AppModel.self) private var app
  @State private var recordingBusy = false
  @State private var verboseBusy = false
  @State private var clearingVerbose = false
  @State private var restarting = false
  @State private var copiedKey: String?
  @State private var copyResetTask: Task<Void, Never>?

  private var admin: HostAdminModel { host.admin }
  private var diagnostics: HostDiagnosticsStatus? { admin.diagnostics }

  var body: some View {
    Section {
      NavigationLink(value: AppRoute.manage(host.id, .report)) {
        Label("Report a problem", image: .bug)
      }
      .disabled(!host.state.isConnected)
      if admin.supportsDiagnostics {
        if let diagnostics, diagnostics.canRecord { recordRow(diagnostics.recording) }
        if let path = admin.details?.logsPath, !path.isEmpty {
          NavigationLink(value: AppRoute.hostFiles(host.id, path: path)) {
            TwoLineLabel(title: Text("Logs"), note: Text(verbatim: NewSessionView.shortPath(path)), icon: .file)
              .lineLimit(1)
              .truncationMode(.middle)
          }
          .contextMenu {
            Button {
              UIPasteboard.general.string = path
            } label: {
              Label("Copy path", image: .copy)
            }
          }
        }
        detailedRecords
        if let diagnostics { debugMode(diagnostics) }
      }
    } header: {
      Text("When something goes wrong")
    }
    if let diagnostics, admin.supportsDiagnostics, diagnostics.debug.on { debugPorts(diagnostics) }
  }

  // MARK: Recording the steps

  private func recordRow(_ recording: ReportRecording?) -> some View {
    Button {
      if recording == nil { startRecording() } else { stopRecording() }
    } label: {
      HStack(spacing: 12) {
        if let recording {
          Label {
            VStack(alignment: .leading, spacing: 1) {
              Text("Stop and report").foregroundStyle(Palette.dangerStrong)
              TimelineView(.periodic(from: .now, by: 1)) { context in
                let nowMs = host.clock.hostMs(max(context.date, .now))
                Text("Recording · \(recording.elapsedText(at: nowMs))").monospacedDigit()
              }
              .font(Typography.facts)
              .foregroundStyle(Palette.ink3)
            }
          } icon: {
            Image(icon: .record).foregroundStyle(Palette.dangerStrong)
          }
        } else {
          TwoLineLabel(
            title: Text("Record the steps").foregroundStyle(Palette.ink),
            note: Text("Keeps detailed logs for 30 minutes, then opens a report"), icon: .record)
        }
        Spacer(minLength: 0)
        if recordingBusy {
          DotMatrix(phase: .think, size: 14, tint: Palette.ink3)
        } else if recording == nil {
          Image(icon: .chevronRight).font(Typography.icon(14, .semibold)).foregroundStyle(Palette.faint)
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(recordingBusy || !host.state.isConnected)
  }

  // MARK: Detailed records

  private var detailedRecords: some View {
    TimelineView(.periodic(from: .now, by: 60)) { context in
      let nowMs = host.clock.hostMs(max(context.date, .now))
      let kept = settings.diagnostics ?? HostSettings.Diagnostics()
      let on = kept.isVerboseActive(at: nowMs)
      VStack(alignment: .leading, spacing: 8) {
        Toggle(isOn: Binding(get: { on }, set: { setVerbose($0) })) {
          TwoLineLabel(
            title: Text("Detailed records"), note: recordsNote(on, kept.verboseHoursLeft(at: nowMs)), icon: .database)
        }
        .disabled(!host.state.isConnected || verboseBusy)
        if !on, diagnostics?.canClearVerbose == true {
          Button {
            clearVerbose()
          } label: {
            HStack(spacing: 6) {
              if clearingVerbose { DotMatrix(phase: .think, size: 12, tint: Palette.ink2) }
              Text("Delete records")
            }
          }
          .buttonStyle(.secondary(.small))
          .disabled(!host.state.isConnected || clearingVerbose || verboseBusy)
        }
      }
    }
  }

  private func recordsNote(_ on: Bool, _ hours: Int?) -> Text {
    if on, let hours { return Text("With every message and key an agent read. ^[\(hours) hour](inflect: true) left") }
    return Text("Also keeps the full messages with agents, with any keys they read, for 24 hours")
  }

  // MARK: Debug mode

  /// Turning it on opens ports, so only the computer itself can; from here it can only go off.
  private func debugMode(_ status: HostDiagnosticsStatus) -> some View {
    HStack(spacing: 12) {
      TwoLineLabel(
        title: Text("Debug mode"),
        note: status.debug.on ? Text("On until Tutti restarts") : Text("Can only be turned on at the computer"),
        icon: .code)
      Spacer(minLength: 8)
      if status.debug.on, status.canRestartNormally {
        Button {
          restartNormally()
        } label: {
          HStack(spacing: 6) {
            if restarting { DotMatrix(phase: .think, size: 12, tint: Palette.ink2) }
            Text(restarting ? LocalizedStringKey("Restarting…") : LocalizedStringKey("Restart normally"))
          }
        }
        .buttonStyle(.secondary(.small))
        .disabled(restarting || !host.state.isConnected)
      } else {
        Text(status.debug.on ? "On" : "Off").foregroundStyle(status.debug.on ? Palette.warning : Palette.ink3)
      }
    }
  }

  @ViewBuilder private func debugPorts(_ status: HostDiagnosticsStatus) -> some View {
    if status.showsDebugPorts {
      Section {
        if status.showsCDP {
          portRow(
            key: "cdp", name: String(localized: "DevTools Protocol"), value: status.debug.cdpAddress,
            note: cdpNote(status.debug.cdp), isWarning: status.debug.cdp == .failed)
        }
        ForEach(status.debug.inspectors) { inspector in
          portRow(
            key: "inspector:\(inspector.name)", name: inspector.name, value: inspector.url, note: nil,
            isWarning: false)
        }
      } header: {
        Text("Debug ports")
      }
    }
  }

  private func portRow(key: String, name: String, value: String?, note: String?, isWarning: Bool) -> some View {
    HStack(spacing: 10) {
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: name)
        if let value {
          Text(verbatim: value)
            .font(Typography.mono(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink2)
            .lineLimit(1)
            .truncationMode(.middle)
            .textSelection(.enabled)
        } else {
          Text(verbatim: note ?? String(localized: "Waiting for the port…"))
            .font(Typography.facts)
            .foregroundStyle(isWarning ? Palette.warning : Palette.ink3)
        }
      }
      Spacer(minLength: 4)
      if let value {
        let isCopied = copiedKey == key
        Button {
          copyText(value, key: key)
        } label: {
          Image(icon: isCopied ? .check : .copy)
            .font(Typography.icon(15))
            .foregroundStyle(isCopied ? Palette.ok : Palette.ink2)
            .frame(width: 30, height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Copy \(name)"))
      }
    }
  }

  private func cdpNote(_ cdp: HostDebugStatus.CDP?) -> String? {
    switch cdp {
    case .pipe: String(localized: "Over a pipe")
    case .failed: String(localized: "Not open; the port may be taken")
    case .port, nil: nil
    }
  }

  // MARK: Actions

  private func startRecording() {
    guard !recordingBusy else { return }
    recordingBusy = true
    Task {
      defer { recordingBusy = false }
      do {
        _ = try await admin.startDiagnosticsRecording()
      } catch {
        onFailure(error.localizedDescription)
      }
    }
  }

  private func stopRecording() {
    guard !recordingBusy else { return }
    recordingBusy = true
    Task {
      defer { recordingBusy = false }
      do {
        if let span = try await admin.stopDiagnosticsRecording()?.span {
          app.open(.manage(host.id, .reportRecording(span)))
        }
      } catch {
        onFailure(error.localizedDescription)
      }
    }
  }

  private func setVerbose(_ on: Bool) {
    guard !verboseBusy else { return }
    verboseBusy = true
    let until: Double? =
      on ? floor(host.clock.hostMs()) + HostSettings.Diagnostics.verboseDurationMs : nil
    Task {
      defer { verboseBusy = false }
      do {
        try await admin.update(HostSettingsPatch().verboseUntil(until))
      } catch {
        onFailure(error.localizedDescription)
      }
    }
  }

  private func clearVerbose() {
    guard !clearingVerbose else { return }
    clearingVerbose = true
    Task {
      defer { clearingVerbose = false }
      do {
        try await admin.clearVerboseRecords()
        onNotice(String(localized: "Detailed records deleted"))
      } catch {
        onFailure(error.localizedDescription)
      }
    }
  }

  private func restartNormally() {
    guard !restarting else { return }
    restarting = true
    Task {
      defer { restarting = false }
      do {
        try await admin.restartNormally()
        onNotice(String(localized: "Restarting \(host.displayName) normally…"))
      } catch {
        onFailure(error.localizedDescription)
      }
    }
  }

  private func copyText(_ value: String, key: String) {
    UIPasteboard.general.string = value
    copiedKey = key
    copyResetTask?.cancel()
    copyResetTask = Task {
      try? await Task.sleep(for: .seconds(1.5))
      if !Task.isCancelled, copiedKey == key { copiedKey = nil }
    }
  }
}

/// Active recording and debug mode banners shown at the top of a host's detail page while
/// either diagnostic state is live on the computer.
struct HostDiagnosticsBanners: View {
  let host: HostModel
  let onFailure: (String) -> Void

  @Environment(AppModel.self) private var app
  @State private var stopping = false

  private var admin: HostAdminModel { host.admin }

  var body: some View {
    if admin.supportsDiagnostics, let diagnostics = admin.diagnostics,
      diagnostics.recording != nil || diagnostics.debug.on
    {
      Section {
        VStack(spacing: 8) {
          if let recording = diagnostics.recording {
            Banner(tone: .bad, icon: .record) {
              VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                  Text("Recording steps to reproduce")
                    .fontWeight(.medium)
                    .foregroundStyle(Palette.ink)
                  Spacer(minLength: 4)
                  TimelineView(.periodic(from: .now, by: 1)) { context in
                    let nowMs = host.clock.hostMs(max(context.date, .now))
                    Text(verbatim: recording.elapsedText(at: nowMs))
                      .font(Typography.facts)
                      .foregroundStyle(Palette.danger)
                      .monospacedDigit()
                  }
                }
                if diagnostics.canRecord {
                  Button {
                    stopRecording()
                  } label: {
                    HStack(spacing: 6) {
                      if stopping { DotMatrix(phase: .think, size: 12, tint: Palette.danger) }
                      Text("Stop and report")
                    }
                  }
                  .buttonStyle(.danger(.small))
                  .disabled(stopping || !host.state.isConnected)
                }
              }
            }
          }

          if diagnostics.debug.on {
            Banner(tone: .warn, icon: .bug) {
              HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                  Text("\(host.displayName) is running in debug mode.")
                    .fontWeight(.medium)
                    .foregroundStyle(Palette.ink)
                  Text(
                    diagnostics.canRestartNormally
                      ? LocalizedStringKey("View open debugging ports or restart normally.")
                      : LocalizedStringKey("View open debugging ports.")
                  )
                  .font(Typography.facts)
                  .foregroundStyle(Palette.ink2)
                }
                Spacer(minLength: 4)
                Button("Details") {
                  app.open(.manage(host.id, .advanced))
                }
                .buttonStyle(.secondary(.small))
              }
            }
          }
        }
        .formBareRow()
      }
    }
  }

  private func stopRecording() {
    guard !stopping else { return }
    stopping = true
    Task {
      defer { stopping = false }
      do {
        if let span = try await admin.stopDiagnosticsRecording()?.span {
          app.open(.manage(host.id, .reportRecording(span)))
        }
      } catch {
        onFailure(error.localizedDescription)
      }
    }
  }
}
