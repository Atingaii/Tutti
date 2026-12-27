import KettuKit
import SwiftUI

/// What is left to do at the computer before its screen opens here. It allows remote control
/// already; its system has to allow the screen and the pointer too.
/// Once the last step is done the screen opens in the drawer's place.
struct ScreenSetupDrawer: View {
  let host: HostModel
  @Environment(AppModel.self) private var app
  @Environment(\.putAway) private var putAway

  private var status: RemoteDesktopHostStatus? { host.remoteDesktopStatus }
  private var isMac: Bool { HostSystem(host.adminIfCreated?.details?.system ?? host.info.system) == .macOS }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      DrawerBar(title: Text("Screen"))
      VStack(alignment: .leading, spacing: 0) {
        Text("Finish on \(host.displayName)")
          .font(Typography.scaled(20, .semibold, relativeTo: .title3))
          .foregroundStyle(Palette.ink)
          .accessibilityAddTraits(.isHeader)
        Text("These can only be turned on at the computer itself. Screen opens here as soon as they are.")
          .font(Typography.scaled(15, relativeTo: .subheadline))
          .lineSpacing(3)
          .foregroundStyle(Palette.ink2)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.top, 5)
      }
      .padding(.horizontal, 20)
      .padding(.top, 8)
      VStack(spacing: 0) {
        step(Text("Allow remote control"), Text("Settings, Remote control"), done: status?.enabled == true)
        if isMac {
          line
          step(
            Text("Screen Recording"), Text("macOS asks once"), done: status?.permissions.screenRecording == true)
          line
          step(
            Text("Accessibility"), Text("To move the pointer and type"),
            done: status?.permissions.accessibility == true)
        } else {
          line
          step(
            Text("System permissions"), Text("To see the screen and use it"), done: status?.permissionsReady == true)
        }
      }
      .padding(.horizontal, 16)
      .hairlineCard(radius: 20)
      .padding(.horizontal, 16)
      .padding(.top, 16)
      .padding(.bottom, 12)
    }
    .drawerHeight(.fit)
    .task { await watch() }
  }

  private var line: some View { Rectangle().fill(Palette.line).frame(height: 0.5) }

  private func step(_ name: Text, _ note: Text, done: Bool) -> some View {
    HStack(spacing: 13) {
      if done {
        Image(icon: .check).font(Typography.icon(18, .medium)).foregroundStyle(Palette.success).frame(width: 18)
      } else {
        Circle().strokeBorder(Palette.lineStrong, lineWidth: 1.75).frame(width: 18, height: 18)
      }
      VStack(alignment: .leading, spacing: 0) {
        name.font(Typography.scaled(16, relativeTo: .callout)).foregroundStyle(Palette.ink)
        note.font(Typography.facts).foregroundStyle(Palette.ink2)
      }
      Spacer(minLength: 0)
    }
    .frame(minHeight: 60)
    .accessibilityElement(children: .combine)
    .accessibilityValue(done ? Text("Done") : Text("To do"))
  }

  /// Asks every few seconds while the drawer shows, as the steps are done away from this device.
  private func watch() async {
    while !Task.isCancelled {
      await host.refreshRemoteDesktopStatus()
      if status?.isReadyToConnect == true {
        putAway()
        app.remoteDesktop = RemoteDesktopTarget(hostId: host.id)
        return
      }
      try? await Task.sleep(for: .seconds(3))
    }
  }
}
