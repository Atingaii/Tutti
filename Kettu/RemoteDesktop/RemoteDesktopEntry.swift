import KettuKit
import SwiftUI

/// Entry row for launching Remote Desktop on a paired desktop host.
/// - Hidden automatically when the host reports `supported == false` (e.g. headless Linux daemon).
/// - Shows an inline `Enable on computer` badge when local setup or OS permissions are incomplete.
/// - Opens the full-screen viewer in one tap when the host is ready.
struct RemoteDesktopEntryRow: View {
  let host: HostModel
  @Environment(AppModel.self) private var app
  @State private var showingSetup = false

  private var status: RemoteDesktopHostStatus? { host.remoteDesktopStatus }
  private var isOwner: Bool { host.info.sharedBy == nil }

  var body: some View {
    if isOwner, !host.remoteDesktopUnsupported, let status, status.supported {
      Button {
        if status.isReadyToConnect {
          app.remoteDesktop = RemoteDesktopTarget(hostId: host.id)
        } else {
          showingSetup = true
        }
      } label: {
        HStack(spacing: 12) {
          Label {
            VStack(alignment: .leading, spacing: 1) {
              Text("Remote Desktop")
                .foregroundStyle(Palette.ink)
              Text(verbatim: subtitle(for: status))
                .font(Typography.facts)
                .foregroundStyle(Palette.ink3)
                .lineLimit(2)
            }
          } icon: {
            Image(icon: .computer)
              .foregroundStyle(status.isReadyToConnect ? Palette.iconInk : Palette.faint)
          }
          .frame(maxWidth: .infinity, alignment: .leading)

          trailingBadge(for: status)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(!host.state.isConnected)
      .sheet(isPresented: $showingSetup) {
        NavigationStack {
          RemoteDesktopSetupSheet(host: host) {
            showingSetup = false
            app.remoteDesktop = RemoteDesktopTarget(hostId: host.id)
          }
        }
        .presentationDetents([.medium, .large])
        .kettuSheet(desk: true)
      }
    }
  }

  @ViewBuilder private func trailingBadge(for status: RemoteDesktopHostStatus) -> some View {
    if status.isReadyToConnect {
      if status.activeController != nil {
        Pill("In use", tone: .blue)
      } else {
        HStack(spacing: 6) {
          Circle()
            .fill(Palette.online)
            .frame(width: 6.5, height: 6.5)
          Image(icon: .chevronRight)
            .font(Typography.icon(13, .semibold))
            .foregroundStyle(Palette.faint)
        }
      }
    } else {
      Pill("Enable on computer", tone: .warn)
    }
  }

  private func subtitle(for status: RemoteDesktopHostStatus) -> String {
    if status.isReadyToConnect {
      if let controller = status.activeController {
        let name = controller.deviceName.isEmpty ? String(localized: "Another device") : controller.deviceName
        return String(localized: "\(name) is controlling · Tap to view or take over")
      }
      if status.displays.count > 1 {
        return String(localized: "\(status.displays.count) displays ready")
      }
      if let primary = status.displays.first(where: \.primary) ?? status.displays.first,
        primary.width > 0, primary.height > 0
      {
        return String(localized: "\(primary.width)×\(primary.height) · Tap to view and control")
      }
      return String(localized: "View and control \(host.displayName)’s screen")
    }

    if !status.installed {
      return String(localized: "Install and turn on Remote Desktop locally on \(host.displayName).")
    }
    if !status.enabled {
      return String(localized: "Local authorization is required on \(host.displayName).")
    }
    return String(localized: "Grant screen and input permissions locally on \(host.displayName).")
  }
}

/// Explains why local authorization on the host computer is required and shows live readiness checks.
private struct RemoteDesktopSetupSheet: View {
  let host: HostModel
  let onOpenViewer: () -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var refreshing = false

  private var status: RemoteDesktopHostStatus? { host.remoteDesktopStatus }
  private var hostIsMacOS: Bool {
    let raw = host.adminIfCreated?.details?.system ?? host.info.system ?? ""
    return DevicePlatform.hostOS(raw) == .macOS
  }

  var body: some View {
    Form {
      Section {
        Banner(tone: .warn, icon: .shield) {
          Text(
            "For security, Remote Desktop can only be installed, enabled, and granted OS permissions directly on \(host.displayName)."
          )
        }
        .formBareRow()
      }

      if let status {
        Section {
          readinessRow(
            title: Text("Remote Desktop plugin"),
            detail: Text("Install the official Remote Desktop plugin in Kettu on \(host.displayName)."),
            ready: status.installed,
            readyLabel: "Installed",
            pendingLabel: "Not installed"
          )

          readinessRow(
            title: Text("Allow remote desktop"),
            detail: Text("Turn on Remote Desktop in Settings › Remote access on \(host.displayName)."),
            ready: status.enabled,
            readyLabel: "On",
            pendingLabel: "Off"
          )

          if hostIsMacOS {
            readinessRow(
              title: Text("Screen Recording"),
              detail: Text("Allow Kettu Remote Desktop to capture the screen on \(host.displayName)."),
              ready: status.permissions.screenRecording,
              readyLabel: "Allowed",
              pendingLabel: "Not allowed"
            )

            readinessRow(
              title: Text("Accessibility"),
              detail: Text("Allow Kettu Remote Desktop to move the pointer and type on \(host.displayName)."),
              ready: status.permissions.accessibility,
              readyLabel: "Allowed",
              pendingLabel: "Not allowed"
            )
          } else {
            readinessRow(
              title: Text("System permissions"),
              detail: Text("Screen capture and input permissions on \(host.displayName)."),
              ready: status.permissionsReady,
              readyLabel: "Ready",
              pendingLabel: "Action needed"
            )
          }
        } header: {
          Text("Checklist on \(host.displayName)")
        } footer: {
          FormFootnoteMark {
            Text("Once enabled on \(host.displayName), this page updates automatically.")
          }
        }

        if status.isReadyToConnect {
          Section {
            Button {
              onOpenViewer()
            } label: {
              HStack {
                Spacer()
                Label("Open Remote Desktop", image: .computer)
                  .font(Typography.button)
                Spacer()
              }
            }
            .foregroundStyle(Palette.primaryInk)
          }
        }
      }
    }
    .formPage(Text("Remote Desktop"))
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        if #available(iOS 26.0, *) {
          Button(role: .close) { dismiss() }
        } else {
          SheetCloseButton()
        }
      }
      ToolbarItem(placement: .primaryAction) {
        Button {
          Task {
            refreshing = true
            defer { refreshing = false }
            await host.refreshRemoteDesktopStatus()
          }
        } label: {
          if refreshing {
            ProgressView().controlSize(.small)
          } else {
            Image(icon: .refresh)
          }
        }
        .disabled(refreshing || !host.state.isConnected)
        .accessibilityLabel("Refresh")
      }
    }
    .task {
      await host.refreshRemoteDesktopStatus()
    }
  }

  private func readinessRow(
    title: Text,
    detail: Text,
    ready: Bool,
    readyLabel: LocalizedStringKey,
    pendingLabel: LocalizedStringKey
  ) -> some View {
    HStack(alignment: .center, spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        title
        detail
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
          .fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      Pill(ready ? readyLabel : pendingLabel, tone: ready ? .ok : .warn)
    }
    .accessibilityElement(children: .combine)
  }
}
