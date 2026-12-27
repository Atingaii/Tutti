import KettuKit
import SwiftUI

/// The simulators, emulators and phones of a computer: those a session has open, which show here
/// in that session, and the rest, which open for a session chosen for them.
struct HostDevicesPage: View {
  let host: HostModel
  @State private var watch = UUID()
  /// The device waiting for a session to open in.
  @State private var choosing: MobileDevice?
  @State private var starting: String?
  /// The session whose devices are on screen.
  @State private var shown: String?

  private var model: MobileDevicesModel { .of(host) }

  var body: some View {
    Form {
      if model.offered == false {
        Section {
          Text("This computer doesn't offer its devices to this \(UIDevice.current.model).").foregroundStyle(
            Palette.ink3)
        }
      } else if model.offered == nil {
        Section { LoadingRow(host: host) }
      } else if let environment = model.environment, !environment.runsDevices, model.devices.isEmpty {
        Section {
          Text(verbatim: environment.problems.map(\.text).joined(separator: " ")).foregroundStyle(Palette.ink3)
        } header: {
          Text("No devices yet")
        }
      } else {
        list
      }
    }
    .formPage(Text("Devices"), computer: host)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button {
          Task { await model.load() }
        } label: {
          Image(icon: .refresh)
        }
        .disabled(!host.state.isConnected)
        .accessibilityLabel("Refresh")
      }
    }
    .onAppear { host.deviceListWatcher.retain(watch) }
    .onDisappear { host.deviceListWatcher.release(watch) }
    .task(id: host.state.isConnected) { await model.load() }
    .refreshable { await model.load() }
    .navigationDestination(item: $shown) { SurfacesPage(session: host.session($0), initialFocus: .device) }
    .drawer(item: $choosing) { device in
      SessionForDevice(host: host, device: device) { session in open(device, in: session) }
    }
    .failureAlert(Binding(get: { model.error }, set: { model.error = $0 }))
  }

  @ViewBuilder private var list: some View {
    let held = model.devices.filter { $0.sessionId != nil }
    let free = model.devices.filter { $0.sessionId == nil }
    if !held.isEmpty {
      Section {
        ForEach(held) { device in
          Button {
            guard let id = device.sessionId else { return }
            model.select(device.id, in: id)
            shown = id
          } label: {
            ChevronRow {
              TwoLineLabel(
                title: Text(verbatim: device.name).foregroundStyle(Palette.ink), note: Text(verbatim: used(device)),
                icon: mark(device))
            }
          }
          .buttonStyle(.plain)
        }
      } header: {
        Text("Open now")
      }
    }
    let ios = free.filter { $0.platform == .ios }
    group(ios.contains { $0.kind == .physical } ? Text(verbatim: "iOS") : Text("iOS simulators"), ios)
    group(Text("Android"), free.filter { $0.platform == .android })
    Section {
      if model.devices.isEmpty {
        Text("Install Xcode for iOS simulators, or the Android SDK for emulators, and connect a phone with a cable.")
          .foregroundStyle(Palette.ink3)
      }
    } footer: {
      FormFootnoteMark { Text("You watch and touch them here. The first time an agent wants one, it asks.") }
    }
  }

  @ViewBuilder private func group(_ title: Text, _ devices: [MobileDevice]) -> some View {
    if !devices.isEmpty {
      Section {
        ForEach(devices) { device in
          HStack(spacing: 12) {
            TwoLineLabel(title: Text(verbatim: device.name), note: Text(verbatim: line(device)), icon: mark(device))
            Spacer(minLength: 8)
            if starting == device.id {
              DotMatrix(phase: .chase, size: 15, tint: Palette.ink3)
            } else {
              Button(device.state == .shutdown ? "Start" : "Open") { choosing = device }
                .buttonStyle(.secondary(.small))
                .disabled(starting != nil || !host.state.isConnected)
            }
          }
        }
      } header: {
        title
      }
    }
  }

  /// "Simulator · iOS 27.2 · used by JSON flag for habits report".
  private func used(_ device: MobileDevice) -> String {
    let facts = [device.kindName, system(device)].compactMap(\.self)
    guard let id = device.sessionId else { return facts.joined(separator: " · ") }
    let title = host.summaries[id]?.title ?? String(localized: "New session")
    return (facts + [String(localized: "used by \(title)")]).joined(separator: " · ")
  }

  /// "iOS 27.2", "Emulator · Android 17", "Connected by USB".
  private func line(_ device: MobileDevice) -> String {
    let way: String? =
      switch device.connection {
      case .usb: String(localized: "Connected by USB")
      case .network: String(localized: "On the same Wi-Fi")
      case nil: device.kind == .physical ? String(localized: "Not connected") : nil
      }
    let kind = device.kind == .emulator ? device.kindName : nil
    return [kind, system(device), way].compactMap(\.self).joined(separator: " · ")
  }

  private func system(_ device: MobileDevice) -> String? {
    guard let version = device.osVersion else { return nil }
    return switch device.platform {
    case .ios: "\(isTablet(device) ? "iPadOS" : "iOS") \(version)"
    case .android: "Android \(version)"
    }
  }

  private func isTablet(_ device: MobileDevice) -> Bool {
    device.platform == .ios && (device.model ?? device.name).localizedCaseInsensitiveContains("ipad")
  }

  private func mark(_ device: MobileDevice) -> ImageResource { isTablet(device) ? .tablet : .phone }

  private func open(_ device: MobileDevice, in sessionId: String) {
    starting = device.id
    Task {
      defer { starting = nil }
      await model.open(device.id, in: sessionId)
      if model.error == nil { shown = sessionId }
    }
  }

}

/// Which session a device opens in: the computer keeps every device with the session that uses it.
private struct SessionForDevice: View {
  let host: HostModel
  let device: MobileDevice
  let choose: (String) -> Void
  @Environment(\.putAway) private var putAway

  var body: some View {
    let sessions = host.visibleSessions.sorted { $0.updatedAt > $1.updatedAt }.prefix(12)
    VStack(spacing: 0) {
      DrawerBar(title: Text("Open \(device.name) in"))
      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach(sessions) { session in
            Button {
              putAway()
              choose(session.id)
            } label: {
              HStack(spacing: 12) {
                AgentMark(session.agentId, size: 21)
                VStack(alignment: .leading, spacing: 1) {
                  Text(verbatim: session.title ?? String(localized: "New session"))
                    .font(Typography.scaled(16, relativeTo: .callout)).foregroundStyle(Palette.ink).lineLimit(1)
                  Text(verbatim: host.projectName(session.projectPath)).font(Typography.facts)
                    .foregroundStyle(Palette.ink3).lineLimit(1)
                }
                Spacer(minLength: 0)
              }
              .padding(.horizontal, 20)
              .frame(minHeight: 56)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
          }
          if sessions.isEmpty {
            Text("Start a session on \(host.displayName) first; a device opens in one.")
              .foregroundStyle(Palette.ink3).padding(20)
          }
        }
      }
    }
    .drawerHeight(.half(420))
  }
}
