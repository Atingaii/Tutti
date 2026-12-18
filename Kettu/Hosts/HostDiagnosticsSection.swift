import KettuKit
import SwiftUI
import UIKit

/// Diagnostics and debug mode sections inside a host's Settings › Advanced page.
/// Exposes reproduction recording, detailed records (`diagnostics.verboseUntil`), host logs path,
/// and read-only debug mode status with normal restart on desktop hosts. Turning debug mode on
/// stays strictly local to the host computer and is never offered here.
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
    if admin.supportsDiagnostics {
      Section {
        if let diagnostics, diagnostics.canRecord {
          recordStepsRow(recording: diagnostics.recording)
        }
        detailedRecordsRow
        if let logsPath = admin.details?.logsPath, !logsPath.isEmpty {
          logsPathRow(logsPath)
        }
        NavigationLink(value: AppRoute.manage(host.id, .report)) {
          Label("Report a problem", image: .bug)
        }
        .disabled(!host.state.isConnected)
      } header: {
        Text("Diagnostics")
      }

      if let diagnostics {
        debugModeSection(diagnostics)
      }
    }
  }

  // MARK: Record steps to reproduce

  private func recordStepsRow(recording: ReportRecording?) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      VStack(alignment: .leading, spacing: 1) {
        Text("Record steps to reproduce")
        Text(
          "Turns on detailed records while you repeat the problem, for up to 30 minutes, then opens a report of just that time."
        )
        .font(Typography.facts)
        .foregroundStyle(Palette.ink3)
      }
      HStack(spacing: 10) {
        if let recording {
          HStack(spacing: 6) {
            Circle()
              .fill(Palette.dangerStrong)
              .frame(width: 7, height: 7)
              .accessibilityHidden(true)
            TimelineView(.periodic(from: .now, by: 1)) { context in
              let nowMs = max(context.date.timeIntervalSince1970, Date.now.timeIntervalSince1970) * 1000
              Text(verbatim: recording.elapsedText(at: nowMs))
                .font(Typography.facts)
                .foregroundStyle(Palette.ink2)
                .monospacedDigit()
            }
          }
          Spacer(minLength: 4)
          Button {
            stopRecording()
          } label: {
            HStack(spacing: 6) {
              if recordingBusy { DotMatrix(phase: .think, size: 12, tint: Palette.danger) }
              Text("Stop and report")
            }
          }
          .buttonStyle(.danger(.small))
          .disabled(recordingBusy || !host.state.isConnected)
        } else {
          Button {
            startRecording()
          } label: {
            HStack(spacing: 6) {
              if recordingBusy { DotMatrix(phase: .think, size: 12, tint: Palette.ink2) }
              Text("Start recording")
            }
          }
          .buttonStyle(.secondary(.small))
          .disabled(recordingBusy || !host.state.isConnected)
        }
      }
    }
    .padding(.vertical, 2)
  }

  // MARK: Detailed records

  private var detailedRecordsRow: some View {
    TimelineView(.periodic(from: .now, by: 60)) { context in
      let nowMs = max(context.date.timeIntervalSince1970, Date.now.timeIntervalSince1970) * 1000
      let diagSettings = settings.diagnostics ?? HostSettings.Diagnostics()
      let verboseOn = diagSettings.isVerboseActive(at: nowMs)
      let hoursLeft = diagSettings.verboseHoursLeft(at: nowMs)
      let canClearVerbose = diagnostics?.canClearVerbose == true

      VStack(alignment: .leading, spacing: 8) {
        Toggle(
          isOn: Binding(
            get: { verboseOn },
            set: { setVerbose($0) }
          )
        ) {
          VStack(alignment: .leading, spacing: 1) {
            Text("Detailed records")
            Text(
              "Also records the full messages with agents: prompts, code and tool output, with any keys an agent read. Turns off after 24 hours."
            )
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
          }
        }
        .disabled(!host.state.isConnected || verboseBusy)

        if verboseOn, let hoursLeft {
          Text("^[\(hoursLeft) hour](inflect: true) left")
            .font(Typography.facts)
            .foregroundStyle(Palette.ink2)
            .monospacedDigit()
        } else if !verboseOn, canClearVerbose {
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
      .padding(.vertical, 2)
      .onDisappear {
        copyResetTask?.cancel()
        copyResetTask = nil
      }
    }
  }

  // MARK: Logs path

  private func logsPathRow(_ path: String) -> some View {
    let isCopied = copiedKey == "logs"
    return HStack(spacing: 10) {
      VStack(alignment: .leading, spacing: 2) {
        Text("Logs")
        Text(verbatim: path)
          .font(Typography.mono(13, relativeTo: .footnote))
          .foregroundStyle(Palette.ink2)
          .lineLimit(1)
          .truncationMode(.middle)
          .textSelection(.enabled)
      }
      Spacer(minLength: 4)
      Button {
        copyText(path, key: "logs")
      } label: {
        Image(icon: isCopied ? .check : .copy)
          .font(Typography.icon(15))
          .foregroundStyle(isCopied ? Palette.ok : Palette.ink2)
          .frame(width: 30, height: 30)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text("Copy logs path"))
    }
  }

  // MARK: Debug mode

  @ViewBuilder private func debugModeSection(_ status: HostDiagnosticsStatus) -> some View {
    if !status.debug.on {
      Section {
        LabeledContent {
          Pill("Off")
        } label: {
          Text("Debug mode")
        }
      } header: {
        Text("Debug mode")
      } footer: {
        FormFootnoteMark {
          Text(
            "Opens debugging ports on \(host.displayName) for one run, so a developer can look into Kettu while it works."
          )
          Text("Debug mode can only be turned on from \(host.displayName).")
        }
      }
    } else {
      Section {
        VStack(alignment: .leading, spacing: 10) {
          HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
              Text("Debug mode")
              Text("On until Tutti restarts. The ports are also listed in debug-ports.json in the logs folder.")
                .font(Typography.facts)
                .foregroundStyle(Palette.ink3)
            }
            Spacer(minLength: 8)
            Pill("On", tone: .warn)
          }
          if status.canRestartNormally {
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
          }
        }
        .padding(.vertical, 2)

        if status.showsDebugPorts {
          if status.showsCDP {
            portRow(
              key: "cdp",
              name: String(localized: "DevTools Protocol"),
              value: status.debug.cdpAddress,
              note: cdpNote(status.debug.cdp),
              isWarning: status.debug.cdp == .failed
            )
          }
          ForEach(status.debug.inspectors) { inspector in
            portRow(
              key: "inspector:\(inspector.name)",
              name: inspector.name,
              value: inspector.url,
              note: nil,
              isWarning: false
            )
          }
        }
      } header: {
        Text("Debug mode")
      } footer: {
        if !status.canRestartNormally {
          FormFootnoteMark {
            Text("Restart Kettu on \(host.displayName) to turn debug mode off.")
          }
        }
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
      on ? floor(Date.now.timeIntervalSince1970 * 1000) + HostSettings.Diagnostics.verboseDurationMs : nil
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
                    let nowMs = max(context.date.timeIntervalSince1970, Date.now.timeIntervalSince1970) * 1000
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
