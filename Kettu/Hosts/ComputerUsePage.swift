import KettuKit
import SwiftUI

/// Read-only view of a host's Computer use state: whether it is enabled, pause-on-use, the stop
/// shortcut, platform permissions or desktop capabilities, and always-allowed apps. Changing these
/// settings and granting OS permissions stays on the computer itself.
struct ComputerUsePage: View {
  let host: HostModel

  private var admin: HostAdminModel { host.admin }
  private var support: ComputerUseSupport { admin.computerUseSupport }
  private var hostOS: DevicePlatform.HostOS? {
    DevicePlatform.hostOS(admin.details?.system ?? host.info.system ?? "")
  }

  var body: some View {
    Form {
      switch support {
      case .loading:
        Section { LoadingRow(host: host) }
      case .unsupported:
        ContentUnavailableView {
          Label("Computer use needs the desktop app", image: .cursor)
        } description: {
          Text("Kettu\u{2019}s desktop app drives desktop apps, and \(host.displayName) runs Kettu without it.")
        }
        .formBareRow()
      case .older:
        ContentUnavailableView {
          Label("Computer use state is not available", image: .cursor)
        } description: {
          Text(
            "Update Kettu on \(host.displayName) to view its Computer use status, permissions and allowed apps here.")
        }
        .formBareRow()
      case .supported:
        if let settings = admin.settings {
          supportedContent(settings.effectiveComputerUse)
        } else {
          Section { LoadingRow(host: host) }
        }
      }
    }
    .formPage(Text("Computer use"), computer: host)
    .refreshable {
      await admin.refreshComputerUse()
    }
    .task(id: host.state.isConnected) {
      admin.start()
      guard host.state.isConnected else { return }
      await admin.refreshComputerStatus()
    }
  }

  @ViewBuilder private func supportedContent(_ computerUse: HostSettings.ComputerUse) -> some View {
    let status = admin.computerStatus
    let platform = ComputerUsePlatformDisplay.resolve(hostOS: hostOS, status: status)

    Section {
      stateRow(
        title: Text("Let agents use \(host.displayName)"),
        detail: Text(
          "Agents read the windows of apps on \(host.displayName) and click and type in them, in the background, for turns sent from \(host.displayName). Each app asks you before its first use in a session."
        ),
        trailing: booleanPill(computerUse.enabled)
      )
      stateRow(
        title: Text("Pause when you use the same app"),
        detail: Text(
          "Your click or key in the app an agent uses takes it over, and the agent waits; Hand back lets it go on."
        ),
        trailing: booleanPill(computerUse.pauseOnUse)
      )
      stateRow(
        title: Text("Stop from anywhere"),
        detail: Text(
          "Stops using the computer from any app, also while Tutti is in the background, where a label shows at the top of the screen."
        ),
        trailing: ShortcutKeysView(
          keys: ComputerUseShortcut.keys(for: computerUse.stopShortcut, os: hostOS),
          label: ComputerUseShortcut.displayText(for: computerUse.stopShortcut, os: hostOS)
        )
      )
    } header: {
      Text("Computer use")
    } footer: {
      FormFootnoteMark {
        Text("Computer use settings and permissions can only be changed on \(host.displayName).")
        if let status, !status.driver {
          Text("This build carries no Cua Driver, so agents cannot use the computer.")
            .foregroundStyle(Palette.warning)
        }
        Text(
          "Password managers, terminals, system settings, browsers and Kettu itself are never used. Web pages open in Kettu\u{2019}s browser."
        )
      }
    }

    platformSection(platform, status: status)
    allowedAppsSection(computerUse.allowedApps)
  }

  @ViewBuilder private func platformSection(
    _ platform: ComputerUsePlatformDisplay, status: ComputerUseStatus?
  ) -> some View {
    Section {
      switch platform {
      case .macOSPermissions(let accessibility, let screenRecording):
        stateRow(
          title: Text("Accessibility"),
          detail: Text("Lets Kettu read apps\u{2019} windows and click and type in them."),
          trailing: permissionPill(accessibility)
        )
        stateRow(
          title: Text("Screen Recording"),
          detail: Text("Lets Kettu take screenshots of apps\u{2019} windows."),
          trailing: permissionPill(screenRecording)
        )
      case .windows:
        stateRow(
          title: Text(verbatim: "Windows"),
          detail: Text(
            "Needs no permission. Windows of apps run as administrator cannot be used, and most actions in Electron apps bring the window to the front."
          ),
          trailing: Pill("Nothing to allow", tone: .ok)
        )
        if status == nil && admin.computerStatusFailed {
          statusFailureRows
        }
      case .linux(let capability):
        VStack(alignment: .leading, spacing: 2) {
          Text("Desktop")
          Text(verbatim: linuxLine(capability))
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      case .none:
        if admin.computerStatusFailed {
          statusFailureRows
        } else {
          HStack(spacing: 10) {
            if host.state.isConnected {
              DotMatrix(phase: .think, size: 14, tint: Palette.ink3)
              Text("Reading from \(host.displayName)\u{2026}")
            } else {
              Image(icon: .unavailable).foregroundStyle(.tertiary)
              Text("Opens once \(host.displayName) is online.")
            }
          }
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    } header: {
      ComputerHeader(info: host.info, name: host.displayName)
    } footer: {
      if case .macOSPermissions = platform {
        FormFootnoteMark {
          Text(
            "macOS asks for these for Tutti. If screenshots still fail after allowing Screen Recording, quit and reopen Tutti."
          )
        }
      }
    }
  }

  @ViewBuilder private var statusFailureRows: some View {
    Label {
      Text("Could not read permissions from \(host.displayName).")
    } icon: {
      Image(icon: .alertCircle).foregroundStyle(Palette.dangerStrong)
    }
    Button("Try again") {
      Task { await admin.refreshComputerStatus() }
    }
    .disabled(!host.state.isConnected)
  }

  @ViewBuilder private func allowedAppsSection(_ apps: [HostSettings.ComputerUse.App]) -> some View {
    Section {
      if apps.isEmpty {
        VStack(alignment: .leading, spacing: 2) {
          Text("No apps yet")
          Text("Apps you always allow from a session\u{2019}s card show here.")
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      } else {
        ForEach(apps) { app in
          HStack(spacing: 12) {
            Image(icon: .browser)
              .font(Typography.icon(17))
              .foregroundStyle(.secondary)
              .frame(width: 26)
              .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
              Text(verbatim: app.name.isEmpty ? app.id : app.name).lineLimit(1)
              Text(verbatim: app.id)
                .font(Typography.facts)
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
                .truncationMode(.middle)
            }
          }
          .accessibilityElement(children: .combine)
        }
      }
    } header: {
      CountedHeader(title: Text("Always allowed"), count: apps.count)
    } footer: {
      if !apps.isEmpty {
        FormFootnoteMark {
          Text("Apps you always allow from a session\u{2019}s card show here.")
        }
      }
    }
  }

  private func stateRow<Trailing: View>(title: Text, detail: Text, trailing: Trailing) -> some View {
    HStack(alignment: .center, spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        title
        detail
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
          .fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      trailing
    }
    .accessibilityElement(children: .combine)
  }

  private func booleanPill(_ value: Bool) -> Pill {
    value ? Pill("On", tone: .ok) : Pill("Off", tone: .neutral)
  }

  private func permissionPill(_ state: ComputerPermission) -> Pill {
    switch state {
    case .granted: Pill("Allowed", tone: .ok)
    case .denied: Pill("Denied", tone: .warn)
    case .notDetermined: Pill("Not allowed", tone: .warn)
    case .unknown: Pill("Unknown", tone: .neutral)
    }
  }

  private func linuxLine(_ capability: ComputerUsePlatformDisplay.LinuxDesktop) -> String {
    switch capability {
    case .x11(let desktop):
      let name = desktop ?? String(localized: "Unknown desktop")
      return String(localized: "\(name) on X11: apps can be read and driven, most actions in the foreground.")
    case .waylandGNOME(let desktop):
      let name = desktop ?? String(localized: "Unknown desktop")
      return String(
        localized: "\(name) on Wayland: screenshots ask you first, and input needs Cua\u{2019}s GNOME helper.")
    case .waylandKDE(let desktop):
      let name = desktop ?? String(localized: "Unknown desktop")
      return String(localized: "\(name) on Wayland: apps can be read but not driven yet.")
    case .waylandOther(let desktop):
      let name = desktop ?? String(localized: "Unknown desktop")
      return String(localized: "\(name) on Wayland: screenshots ask you first, and some input may not work.")
    case .none:
      return String(localized: "No graphical desktop was found for Tutti.")
    }
  }
}

/// Compact read-only keycap group displaying a host's global stop shortcut.
private struct ShortcutKeysView: View {
  let keys: [String]
  let label: String

  var body: some View {
    HStack(spacing: 4) {
      ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
        Text(verbatim: key)
          .font(Typography.mono(12, relativeTo: .caption, weight: .medium))
          .foregroundStyle(Palette.ink2)
          .padding(.horizontal, 6)
          .frame(minWidth: 22, minHeight: 22)
          .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
              .strokeBorder(Palette.lineStrong, lineWidth: 0.5)
          )
      }
    }
    .fixedSize()
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: label))
  }
}
