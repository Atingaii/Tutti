import KettuKit
import SwiftUI

/// Who may reach a computer from elsewhere, how they get there and what they may do. The computer
/// itself decides most of it: a newer one shows those settings here without switches, an older one
/// takes changes from its owner's devices, asking before any that would cut this one off.
struct RemoteControlPage: View {
  let host: HostModel
  @Environment(AppModel.self) private var app
  @State private var failure: String?
  @State private var confirm: Confirmation?

  private var admin: HostAdminModel { host.admin }
  private var isOwner: Bool { host.isMine }
  /// Remote access itself can be changed from here.
  private var editable: Bool { isOwner && !admin.remoteIsLocal }
  private var model: String { UIDevice.current.model }
  private var isUsingDirect: Bool { if case .direct? = host.reach { true } else { false } }

  var body: some View {
    Form {
      if let settings = admin.settings, let status = admin.remote {
        access(settings, status)
        devices(status)
        reach(settings, status)
        rights(settings)
        if editable, admin.details?.remoteReset != false {
          Section {
            Button(role: .destructive) {
              askReset(status)
            } label: {
              Label("Reset remote control…", image: .alert)
            }
            .labelStyle(DangerLabelStyle())
          } footer: {
            FormFootnoteMark { note }
          }
        } else {
          Section {
          } footer: {
            FormFootnoteMark { note }
          }
        }
      } else {
        Section { LoadingRow(host: host) }
      }
    }
    .formPage(Text("Remote control"), computer: host)
    .task {
      async let screen: Void = host.refreshRemoteDesktopStatus()
      await admin.refreshForwardsAndInbox()
      await screen
    }
    .confirmation($confirm)
    .failureAlert($failure)
  }

  private var note: Text {
    if !isOwner { return Text("Only the owner of \(host.displayName) can change these.") }
    if editable { return Text("Changes that would cut this \(model) off ask first.") }
    return Text(
      "What has no switch here is changed at \(host.displayName) itself, in Settings, Remote access. So is resetting it."
    )
  }

  // MARK: Access

  private func access(_ settings: HostSettings, _ status: RemoteAccessStatus) -> some View {
    let line = StatusLine(status: status) {
      app.account.regionStatus.name(for: $0, main: app.account.services.relay)
    }
    return Section {
      SettingRow(
        title: Text("Remote access"),
        note: Text(verbatim: [line.title, line.detail].compactMap(\.self).joined(separator: " · ")),
        on: settings.remote.enabled, editable: editable && admin.details?.remoteSwitch != false
      ) { on in
        if on { change { try await admin.update(HostSettingsPatch().remoteAccess(true)) } } else { askTurnOff(status) }
      }
      if let retry = line.retry {
        Button {
          change {
            switch retry {
            case .relay: try await host.client.retryRelay()
            case .direct: try await host.client.retryDirect()
            }
          }
        } label: {
          Label("Try again", image: .refresh)
        }
        .labelStyle(TintedLabelStyle())
      }
      if host.offersScreen {
        SettingRow(
          title: Text("Screen control"), note: Text("See and use this computer from your devices"),
          on: true, editable: false
        ) { _ in }
      }
      if let mode = settings.remote.preventSleep {
        if editable {
          PopButton {
            ["off", "ac", "always"].map { option in
              .row(Self.sleepName(option), on: mode == option) {
                change { try await admin.update(HostSettingsPatch().preventSleep(option)) }
              }
            }
          } label: {
            LabeledContent {
              MenuValue(text: Text(verbatim: Self.sleepName(mode)))
            } label: {
              Text("Keep awake while idle").foregroundStyle(Palette.ink)
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        } else {
          LabeledContent("Keep awake while idle", value: Self.sleepName(mode))
        }
      }
    }
  }

  static func sleepName(_ mode: String) -> String {
    switch mode {
    case "ac": String(localized: "On power")
    case "always": String(localized: "Always")
    default: String(localized: "Off")
    }
  }

  // MARK: Devices

  private func devices(_ status: RemoteAccessStatus) -> some View {
    Section {
      ForEach(status.devices) { device in
        NavigationLink(value: AppRoute.manage(host.id, .device(device.id))) { row(device, status) }
      }
      if status.devices.isEmpty { Text("No devices yet.").foregroundStyle(Palette.ink3) }
    } header: {
      if isOwner {
        HStack {
          CountedHeader(title: Text("Devices"), count: status.devices.count)
          Spacer(minLength: 8)
          Button("Add device") { app.open(.manage(host.id, .addDevice)) }
            .font(Typography.scaled(14, .medium, relativeTo: .footnote))
            .foregroundStyle(Palette.primaryInk)
            .buttonStyle(.plain)
        }
      } else {
        CountedHeader(title: Text("Devices"), count: status.devices.count)
      }
    }
  }

  private func row(_ device: PairedDevice, _ status: RemoteAccessStatus) -> some View {
    Label {
      VStack(alignment: .leading, spacing: 1) {
        HStack(spacing: 6) {
          Text(verbatim: device.name).lineLimit(1)
          if device.id == app.deviceId { KindTag(Text("This \(model)")) }
          if status.isOtherAccount(device) { KindTag(Text("Another account")) }
        }
        Text(verbatim: seen(device, status)).font(Typography.facts).foregroundStyle(Palette.ink3).lineLimit(1)
      }
    } icon: {
      DeviceIcon(device: device, size: 20)
    }
    .accessibilityElement(children: .combine)
  }

  /// "Local network · now", "now", "yesterday, 6:12 PM"; how it comes in is known for this one only.
  private func seen(_ device: PairedDevice, _ status: RemoteAccessStatus) -> String {
    if status.isOtherAccount(device) { return String(localized: "Can't connect while signed in to another account") }
    if status.online.contains(device.id) {
      let way = device.id == app.deviceId ? host.reachName(app) : nil
      return [way, String(localized: "now")].compactMap(\.self).joined(separator: " · ")
    }
    guard let at = device.lastConnectedAt else { return String(localized: "Never connected") }
    return HostModel.seen(Date(timeIntervalSince1970: at / 1000))
  }

  // MARK: The way there

  private func reach(_ settings: HostSettings, _ status: RemoteAccessStatus) -> some View {
    let direct = settings.remote.direct
    let relayOn = settings.remote.hasRelay
    return Section {
      NavigationLink(value: AppRoute.manage(host.id, .relay)) {
        LabeledContent {
          relayValue(settings, status).lineLimit(1)
        } label: {
          Label("Relay", image: .relay)
        }
      }
      SettingRow(
        title: Text("Direct connections"), note: relayOn ? nil : Text("Always on while there is no relay"),
        icon: .wifi, on: direct.enabled || !relayOn, editable: editable && relayOn
      ) { on in
        if !on && isUsingDirect {
          askTurnOffDirect()
        } else {
          change { try await admin.update(HostSettingsPatch().directEnabled(on)) }
        }
      }
      NavigationLink {
        DirectConnectionsPage(host: host, editable: editable)
      } label: {
        LabeledContent {
          if let port = direct.port { Text(verbatim: String(port)).monospacedDigit() }
        } label: {
          Label("Port and addresses", image: .location)
        }
      }
      if admin.supportsRemoteDataControl {
        NavigationLink(value: AppRoute.manage(host.id, .portTunnels)) {
          LabeledContent {
            if let open = admin.forwards?.activeTunnels.count, open > 0 {
              Text(LocalizedStringResource("Open port tunnels", defaultValue: "\(open) open"))
            } else if settings.remote.allowUserForwards == false {
              Text("Off")
            }
          } label: {
            Label("Port tunnels", image: .swap)
          }
        }
      }
    } header: {
      Text("How devices reach it")
    }
  }

  private func relayValue(_ settings: HostSettings, _ status: RemoteAccessStatus) -> Text {
    guard settings.remote.hasRelay else { return Text("Off") }
    if case .signedOut = status.relay { return Text("Signed out") }
    if let own = status.ownRelay, !settings.remote.kettuRelayEnabled {
      return Text(verbatim: own.name ?? OwnRelay.name(own.url))
    }
    if case .on(let relays) = status.relay,
      let best = relays.filter({ $0.connection.state == "connected" && $0.id != "main" })
        .min(by: { ($0.rtt ?? .max) < ($1.rtt ?? .max) })
    {
      return Text("Official · \(app.account.regionStatus.name(for: best, main: app.account.services.relay))")
    }
    return Text("Official")
  }

  // MARK: What devices may do

  private func rights(_ settings: HostSettings) -> some View {
    Section {
      SettingRow(
        title: Text("Open a terminal"), note: Text("Runs any command there as you"), on: settings.remote.terminal,
        editable: editable
      ) { on in
        change { try await admin.update(HostSettingsPatch().terminal(on)) }
      }
      if let discoverable = settings.remote.discoverable {
        SettingRow(
          title: Text("Ask to connect"), note: Text("Your other devices find this computer, and it asks you each time"),
          on: discoverable && settings.remote.hasRelay, editable: editable && settings.remote.hasRelay
        ) { on in
          change { try await admin.update(HostSettingsPatch().discoverable(on)) }
        }
      }
      if admin.supportsRemoteDataControl {
        // A newer host asks at most whether a file sent to it is kept, which its owner may change here.
        SettingRow(
          title: Text("Save sent files without asking"), on: settings.remote.inbox?.requireConfirm != true,
          editable: isOwner
        ) { on in
          change { try await admin.update(HostSettingsPatch().inboxRequireConfirm(!on)) }
        }
        NavigationLink {
          FileInboxPage(host: host)
        } label: {
          LabeledContent("Sent files") {
            if let recent = admin.inbox?.recent.count, recent > 0 { Text(recent, format: .number) }
          }
        }
      }
    } header: {
      Text("What devices may do")
    }
  }

  // MARK: Asking first

  private func askTurnOff(_ status: RemoteAccessStatus) {
    let others = max(0, status.devices.count - 1)
    confirm = Confirmation(
      title: String(localized: "Turn off remote access?"),
      message: String(
        counted:
          "This \(model) and ^[\(others) other device](inflect: true) will disconnect from \(host.displayName) right away. To reconnect later, turn Remote access back on at \(host.displayName)."
      ),
      action: String(localized: "Turn off")
    ) {
      change { try await admin.update(HostSettingsPatch().remoteAccess(false)) }
    }
  }

  private func askTurnOffDirect() {
    confirm = Confirmation(
      title: String(localized: "Turn off direct connections?"),
      message: String(
        localized:
          "This \(model) is connected over the local network right now. Turning off direct connections will drop this connection immediately and reconnect through a relay if one is reachable."
      ),
      action: String(localized: "Turn off")
    ) {
      change { try await admin.update(HostSettingsPatch().directEnabled(false)) }
    }
  }

  private func askReset(_ status: RemoteAccessStatus) {
    let hint =
      status.service
      ? String(localized: "Run kettu pair on \(host.displayName) or connect over SSH to pair again.")
      : String(localized: "Open Settings › Remote access on \(host.displayName) to pair devices again.")
    confirm = Confirmation(
      title: String(localized: "Reset remote control?"),
      message: String(
        counted:
          "All ^[\(status.devices.count) paired device](inflect: true) — including this \(model) — will be cut off immediately and \(host.displayName) will generate a new identity key. \(hint)"
      ),
      action: String(localized: "Reset")
    ) {
      change { try await host.client.resetRemoteAccess() }
    }
  }

  private func change(_ action: @escaping () async throws -> Void) {
    Task {
      do { try await action() } catch { failure = error.localizedDescription }
    }
  }
}

extension HostSettings.Remote {
  /// Some relay is on, so direct connections may go off without cutting everyone off.
  var hasRelay: Bool { kettuRelayEnabled || isOwnRelayEnabled }
}

/// A setting of a computer: a switch where this device may change it, else what it is set to.
struct SettingRow: View {
  let title: Text
  var note: Text?
  var icon: ImageResource?
  let on: Bool
  let editable: Bool
  let set: (Bool) -> Void

  var body: some View {
    if editable {
      Toggle(isOn: Binding(get: { on }, set: { set($0) })) { label }
    } else {
      LabeledContent {
        Text(on ? "On" : "Off").fixedSize()
      } label: {
        label
      }
    }
  }

  @ViewBuilder private var label: some View {
    if let icon {
      TwoLineLabel(title: title, note: note, icon: icon)
    } else {
      VStack(alignment: .leading, spacing: 1) {
        title
        if let note { note.font(Typography.facts).foregroundStyle(Palette.ink3) }
      }
    }
  }
}

/// Remote access's state in one line: on the relay, listening directly, or why not, with Retry.
struct StatusLine {
  enum Retry { case relay, direct }

  var title: String
  var detail: String?
  var retry: Retry?

  init(status: RemoteAccessStatus, regionName: (KettuKit.RelayRegionStatus) -> String) {
    let online = status.online.count
    let devices = Inflected.text("^[\(online) device](inflect: true) online")
    switch status.state {
    case "off":
      self.init(title: String(localized: "Off"))
      return
    case "starting":
      self.init(title: String(localized: "Starting…"))
      return
    case "failed":
      self.init(
        title: String(localized: "Can't start"), detail: String(localized: "The system can't read its key."))
      return
    default: break
    }
    let activeOwns: [OwnRelayReport] = {
      if let list = status.ownRelays, !list.isEmpty {
        return list.filter(\.enabled)
      }
      if let single = status.ownRelay { return [single] }
      return []
    }()
    if !activeOwns.isEmpty {
      let primaryOwn = activeOwns[0]
      let name = primaryOwn.name.flatMap { $0.isEmpty ? nil : $0 } ?? OwnRelay.name(primaryOwn.url)
      let officialOn: Bool = if case .on = status.relay { true } else { false }
      let connectedOwns = activeOwns.filter {
        let state = $0.connection?.state ?? (!officialOn ? status.relay?.summary : nil)
        return state == "connected" || (state == nil && $0.rtt != nil)
      }
      if !officialOn || status.relay == nil || status.relay == .off || status.relay == .signedOut {
        if !connectedOwns.isEmpty {
          let labels = connectedOwns.map {
            $0.name.flatMap { $0.isEmpty ? nil : $0 } ?? OwnRelay.name($0.url)
          }
          self.init(
            title: String(localized: "On"),
            detail: ([devices] + labels.map { String(localized: "Own relay · \($0)") }).joined(separator: " · "))
        } else if activeOwns.contains(where: { $0.connection?.state == "connecting" }) {
          self.init(title: String(localized: "Connecting to \(name)…"), detail: devices)
        } else {
          self.init(title: String(localized: "Can't reach \(name)"), detail: devices, retry: .relay)
        }
        return
      }
      var targets: [String] = []
      if case .on(let relays) = status.relay {
        targets.append(contentsOf: relays.filter { $0.connection.state == "connected" }.map(regionName))
      }
      for own in connectedOwns {
        targets.append(own.name.flatMap { $0.isEmpty ? nil : $0 } ?? OwnRelay.name(own.url))
      }
      if !targets.isEmpty {
        self.init(
          title: String(localized: "Connected to the relay"),
          detail: ([devices] + targets).joined(separator: " · "))
        return
      }
      if status.relay?.summary == "conflict" {
        self.init(
          title: String(localized: "Can't reach the relay"),
          detail: String(localized: "Another copy of Tutti signs in as this computer."), retry: .relay)
        return
      }
      if status.relay?.summary == "connecting"
        || activeOwns.contains(where: { $0.connection?.state == "connecting" })
      {
        self.init(title: String(localized: "Connecting to the relay…"), detail: devices)
        return
      }
      self.init(title: String(localized: "Can't reach the relay"), detail: devices, retry: .relay)
      return
    }
    switch status.relay?.summary {
    case "connected":
      var regions: [String] = []
      if case .on(let relays) = status.relay {
        regions = relays.filter { $0.connection.state == "connected" }.map(regionName)
      }
      self.init(
        title: String(localized: "Connected to the relay"), detail: ([devices] + regions).joined(separator: " · "))
    case "connecting":
      self.init(title: String(localized: "Connecting to the relay…"), detail: devices)
    case "failed", "conflict":
      self.init(
        title: String(localized: "Can't reach the relay"),
        detail: status.relay?.summary == "conflict"
          ? String(localized: "Another copy of Tutti signs in as this computer.") : devices, retry: .relay)
    default:
      switch status.direct {
      case .listening(let port, _):
        self.init(title: String(localized: "Listening on port \(String(port))"), detail: devices)
      case .failed(let port, let reason):
        let why =
          reason == "port_in_use"
          ? String(localized: "Port \(String(port)) is in use.")
          : String(localized: "Port \(String(port)) can't be opened.")
        self.init(
          title: String(localized: "Can't listen for devices"), detail: why, retry: .direct)
      case .off:
        self.init(title: String(localized: "On"), detail: devices)
      }
    }
  }

  init(title: String, detail: String? = nil, retry: Retry? = nil) {
    self.title = title
    self.detail = detail
    self.retry = retry
  }
}
