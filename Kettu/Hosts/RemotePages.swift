import CoreImage.CIFilterBuiltins
import KettuKit
import SwiftUI

/// Remote access on a host: when this device belongs to the computer's owner, every setting
/// (remote switch, host name, paired devices, pairing codes, permissions, relays, direct
/// connections, port tunnels, file inbox, and reset keys) is editable directly with mandatory
/// confirmation alerts before any action that would cut off this device's active connection.
/// Non-owner paired devices view the same page read-only.
struct RemoteAccessPage: View {
  let host: HostModel
  @Environment(AppModel.self) private var app
  @State private var failure: String?
  @State private var confirm: Confirmation?
  @State private var renaming = false
  @State private var ownRelayForm: OwnRelayForm?
  @State private var editingPort = false
  @State private var portDraft = ""
  @State private var measuringRelays = false
  @State private var scannedPorts: [DiscoveredLoopbackPort] = []
  @State private var scanningPorts = false

  private var admin: HostAdminModel { host.admin }
  private var isOwner: Bool { host.info.sharedBy == nil }
  private var model: String { UIDevice.current.model }

  /// Whether this device's current connection is direct over LAN / VPN.
  private var isUsingDirect: Bool {
    if case .direct? = host.reach { return true }
    return false
  }

  /// Whether this device's current connection runs through the official Kettu relay.
  private var isUsingOfficialRelay: Bool {
    if case .relay(_, _, _, false)? = host.reach { return true }
    return false
  }

  /// Whether this device's current connection runs through the owner's own relay.
  private var isUsingOwnRelay: Bool {
    if case .relay(_, _, _, true)? = host.reach { return true }
    return false
  }

  /// Normalized origin of the official relay currently carrying this device's connection.
  private var activeOfficialOrigin: String? {
    guard case .relay(let origin, _, _, false)? = host.reach else { return nil }
    return Relay.origin(of: origin) ?? origin
  }

  var body: some View {
    Form {
      if let settings = admin.settings, let status = admin.remote {
        content(settings, status)
      } else {
        Section { LoadingRow(host: host) }
      }
    }
    .formPage(Text("Remote access"), computer: host)
    .task {
      async let rd: Void = host.refreshRemoteDesktopStatus()
      await admin.refreshForwardsAndInbox()
      await rd
    }
    .sheet(isPresented: $renaming) {
      NavigationStack {
        NameEditPage(
          title: String(localized: "Rename"), initial: admin.remote?.hostName ?? host.info.name,
          note: String(localized: "Every device of yours shows this name for the computer.")
        ) { name in
          try await admin.update(HostSettingsPatch().hostName(name))
        }
      }
    }
    .sheet(item: $ownRelayForm) { form in
      NavigationStack {
        OwnRelayPage(host: host, form: form)
      }
    }
    .alert(String(localized: "Direct port"), isPresented: $editingPort) {
      TextField("1024 – 65535", text: $portDraft).keyboardType(.numberPad)
      Button("Cancel", role: .cancel) {}
      Button("Save") { savePort() }
    } message: {
      Text("Choose a TCP port from 1024 to 65535 for direct connections on \(host.displayName).")
    }
    .confirmation($confirm)
    .failureAlert($failure)
  }

  /// The host lets its owner choose among the Kettu relay, the owner's own relay and none.
  private var choosesRelay: Bool { admin.details?.ownRelay == true }

  @ViewBuilder private func content(_ settings: HostSettings, _ status: RemoteAccessStatus) -> some View {
    let alwaysOn = admin.details?.remoteSwitch == false
    let main = app.account.services.relay
    let line = StatusLine(status: status) { app.account.regionStatus.name(for: $0, main: main) }

    // MARK: Status & Name
    Section {
      if isOwner && !alwaysOn {
        Toggle(
          isOn: Binding(
            get: { settings.remote.enabled },
            set: { next in
              if !next {
                askTurnOffRemoteAccess(status)
              } else {
                change { try await admin.update(HostSettingsPatch().remoteAccess(true)) }
              }
            })
        ) {
          remoteStatusLabel(status: status, line: line)
        }
      } else {
        LabeledContent {
          statusBadge(on: settings.remote.enabled)
        } label: {
          remoteStatusLabel(status: status, line: line)
        }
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
          Label("Retry", image: .refresh)
        }
      }

      if isOwner {
        Button {
          renaming = true
        } label: {
          ChevronRow {
            Text("This computer’s name").foregroundStyle(Palette.ink)
            Spacer()
            Text(verbatim: status.hostName).foregroundStyle(Palette.ink2).lineLimit(1)
          }
        }
      } else {
        LabeledContent("This computer’s name", value: status.hostName)
      }
    } footer: {
      FormFootnoteMark {
        if !isOwner {
          Text("Only the owner of \(host.displayName) can change remote access settings.")
        } else if alwaysOn {
          Text("\(host.displayName) runs as a daemon, which keeps remote access on while it runs.")
        } else {
          Text("Changes apply on \(host.displayName) right away and appear on all your devices.")
        }
      }
    }

    // MARK: Remote Desktop
    if isOwner, !host.remoteDesktopUnsupported, host.remoteDesktopStatus?.supported == true {
      Section {
        RemoteDesktopEntryRow(host: host)
      } header: {
        Text("Remote Desktop")
      } footer: {
        FormFootnoteMark {
          Text("Requires local authorization on \(host.displayName). At most one device can control at a time.")
        }
      }
    }

    // MARK: Paired Devices
    Section {
      ForEach(status.devices) { device in
        NavigationLink(value: AppRoute.manage(host.id, .device(device.id))) {
          deviceRow(device, status)
        }
      }
      if status.devices.isEmpty {
        Text("No devices yet.").foregroundStyle(Palette.ink3)
      }
      if isOwner {
        NavigationLink(value: AppRoute.manage(host.id, .addDevice)) {
          Label("Add a device…", image: .plus)
            .foregroundStyle(Palette.primaryInk)
            .fontWeight(.medium)
        }
        .labelStyle(TintedLabelStyle())
      }
    } header: {
      CountedHeader(title: Text("Devices"), count: status.devices.count)
    } footer: {
      FormFootnoteMark {
        Text("A device that doesn’t connect for 90 days is removed automatically.")
      }
    }

    // MARK: Permissions
    permissionsSection(settings, status)

    // MARK: Relays
    if admin.details?.multiRelay == true {
      HostMultiRelaySections(
        host: host,
        settings: settings,
        status: status,
        isOwner: isOwner,
        measuringRelays: measuringRelays,
        activeOfficialOrigin: activeOfficialOrigin,
        onChange: { action in change(action) },
        onMeasure: { measureHostRelays() },
        onOpenOwnRelayForm: { ownRelayForm = $0 },
        onConfirm: { confirm = $0 })
    } else if admin.details?.dualRelay == true {
      dualRelaySections(settings, status)
    } else if choosesRelay {
      relayChoices(settings, status)
    } else {
      kettuRelayOnly(settings, status)
    }

    // MARK: Direct Connections
    directConnectionsSection(settings, status)

    // MARK: Port Tunnels & File Inbox
    if admin.supportsRemoteDataControl {
      remoteDataSections(settings)
    }

    // MARK: Reset Remote Access
    if isOwner && admin.details?.remoteReset != false {
      Section {
        DestructiveRow(title: Text("Reset remote access…")) {
          askResetRemoteAccess(status)
        }
      } footer: {
        FormFootnoteMark {
          Text(
            "Disconnects every paired device, including this \(model), and gives \(host.displayName) a new identity key."
          )
        }
      }
    }
  }

  private func remoteStatusLabel(status: RemoteAccessStatus, line: StatusLine) -> some View {
    VStack(alignment: .leading, spacing: 1) {
      Text("Remote access")
      HStack(spacing: 5) {
        ConnectionMark(signal: status.state == "on" ? .online : .offline, size: 8)
        Text(verbatim: [line.title, line.detail].compactMap { $0 }.joined(separator: " · ")).lineLimit(2)
      }
      .font(Typography.facts)
      .foregroundStyle(Palette.ink3)
    }
  }

  // MARK: Permissions Section

  @ViewBuilder private func permissionsSection(_ settings: HostSettings, _ status: RemoteAccessStatus) -> some View {
    let officialOn: Bool =
      if admin.details?.multiRelay == true || admin.details?.dualRelay == true {
        settings.remote.kettuRelayEnabled
      } else if choosesRelay {
        settings.remote.choice == .kettu
      } else {
        settings.remote.relay
      }
    let ownOn: Bool =
      if admin.details?.multiRelay == true || admin.details?.dualRelay == true {
        settings.remote.isOwnRelayEnabled
      } else if choosesRelay {
        settings.remote.choice == .own
      } else {
        false
      }
    let anyRelayOn = officialOn || ownOn

    Section {
      if isOwner {
        Toggle(
          isOn: Binding(
            get: { settings.remote.terminal },
            set: { on in change { try await admin.update(HostSettingsPatch().terminal(on)) } })
        ) {
          VStack(alignment: .leading, spacing: 1) {
            Text("Allow terminal")
            Text("Devices can run any command on \(host.displayName) as you.")
              .font(Typography.facts)
              .foregroundStyle(settings.remote.terminal ? Palette.warning : Palette.ink3)
          }
        }
      } else {
        LabeledContent {
          Text(settings.remote.terminal ? "On" : "Off")
            .foregroundStyle(settings.remote.terminal ? Palette.warning : Palette.ink3)
        } label: {
          VStack(alignment: .leading, spacing: 1) {
            Text("Allow terminal")
            Text("Devices can run any command on \(host.displayName) as you.")
              .font(Typography.facts)
              .foregroundStyle(settings.remote.terminal ? Palette.warning : Palette.ink3)
          }
        }
      }

      if let discoverable = settings.remote.discoverable {
        let title: LocalizedStringKey =
          if ownOn && !officialOn {
            "Let devices on your relay find this computer"
          } else if ownOn && officialOn {
            "Let devices find this computer"
          } else {
            "Let devices on your account find this computer"
          }
        let subtitle: Text =
          if !anyRelayOn {
            Text("Turn on a relay to let devices find \(host.displayName).")
          } else if ownOn && !officialOn {
            Text(
              "Devices with your relay's access key can ask to connect. Approve each one on \(host.displayName) or on a paired phone."
            )
          } else if ownOn && officialOn {
            Text(
              "Devices on your account or with your relay's access key can ask to connect. Approve each one on \(host.displayName) or on a paired phone."
            )
          } else {
            Text("They can ask to connect. Approve each one on \(host.displayName) or on a paired phone.")
          }

        if isOwner {
          Toggle(
            isOn: Binding(
              get: { discoverable && anyRelayOn },
              set: { on in change { try await admin.update(HostSettingsPatch().discoverable(on)) } })
          ) {
            VStack(alignment: .leading, spacing: 1) {
              Text(title)
              subtitle.font(Typography.facts).foregroundStyle(Palette.ink3)
            }
          }
          .disabled(!anyRelayOn)
        } else {
          LabeledContent {
            statusBadge(on: discoverable && anyRelayOn)
          } label: {
            VStack(alignment: .leading, spacing: 1) {
              Text(title)
              subtitle.font(Typography.facts).foregroundStyle(Palette.ink3)
            }
          }
        }
      }

      if let preventSleep = settings.remote.preventSleep {
        if isOwner {
          Picker(
            selection: Binding(
              get: { preventSleep },
              set: { mode in change { try await admin.update(HostSettingsPatch().preventSleep(mode)) } })
          ) {
            Text("Off").tag("off")
            Text("On power").tag("ac")
            Text("Always").tag("always")
          } label: {
            VStack(alignment: .leading, spacing: 1) {
              Text("Prevent idle sleep")
              Text("Keep \(host.displayName) awake while remote access is on.")
                .font(Typography.facts)
                .foregroundStyle(Palette.ink3)
            }
          }
        } else {
          LabeledContent("Prevent idle sleep", value: preventSleepLabel(preventSleep))
        }
      }
    } header: {
      Text("Permissions")
    }
  }

  private func preventSleepLabel(_ mode: String) -> String {
    switch mode {
    case "ac": String(localized: "On power")
    case "always": String(localized: "Always")
    default: String(localized: "Off")
    }
  }

  // MARK: Direct Connections Section

  @ViewBuilder private func directConnectionsSection(_ settings: HostSettings, _ status: RemoteAccessStatus)
    -> some View
  {
    let free: Bool =
      if admin.details?.dualRelay == true {
        settings.remote.kettuRelayEnabled || settings.remote.isOwnRelayEnabled
      } else if case .on = status.relay {
        true
      } else {
        false
      }

    Section {
      if isOwner && free {
        Toggle(
          isOn: Binding(
            get: { settings.remote.direct.enabled },
            set: { next in
              if !next && isUsingDirect {
                askTurnOffDirect()
              } else {
                change { try await admin.update(HostSettingsPatch().directEnabled(next)) }
              }
            })
        ) {
          VStack(alignment: .leading, spacing: 1) {
            Text("Direct connections")
            Text("Devices on your local network or VPN connect without the relay.")
              .font(Typography.facts)
              .foregroundStyle(Palette.ink3)
          }
        }
      } else {
        LabeledContent {
          if free {
            statusBadge(on: settings.remote.direct.enabled)
          } else {
            Text("Always on").foregroundStyle(Palette.ink2)
          }
        } label: {
          VStack(alignment: .leading, spacing: 1) {
            Text("Direct connections")
            Text("Devices on your local network or VPN connect without the relay.")
              .font(Typography.facts)
              .foregroundStyle(Palette.ink3)
          }
        }
      }

      if isOwner {
        Toggle(
          isOn: Binding(
            get: { settings.remote.direct.webEnabled },
            set: { next in change { try await admin.update(HostSettingsPatch().directWeb(next)) } })
        ) {
          VStack(alignment: .leading, spacing: 1) {
            Text("LAN web client")
            Text("Serve the web client over HTTP on the direct port.")
              .font(Typography.facts)
              .foregroundStyle(Palette.ink3)
          }
        }
        .disabled(free && !settings.remote.direct.enabled)
      } else {
        LabeledContent {
          statusBadge(on: settings.remote.direct.webEnabled)
        } label: {
          VStack(alignment: .leading, spacing: 1) {
            Text("LAN web client")
            Text("Serve the web client over HTTP on the direct port.")
              .font(Typography.facts)
              .foregroundStyle(Palette.ink3)
          }
        }
      }

      if isOwner {
        Button {
          portDraft = settings.remote.direct.port.map(String.init) ?? ""
          editingPort = true
        } label: {
          ChevronRow {
            Text("Port").foregroundStyle(Palette.ink)
            Spacer()
            Text(verbatim: settings.remote.direct.port.map(String.init) ?? "—")
              .font(Typography.mono(14))
              .foregroundStyle(Palette.ink2)
          }
        }
      } else {
        LabeledContent {
          Text(verbatim: settings.remote.direct.port.map(String.init) ?? "—")
            .font(Typography.mono(14))
            .foregroundStyle(Palette.ink2)
        } label: {
          Text("Port")
        }
      }

      NavigationLink {
        AddressesPage(host: host, own: settings.remote.direct.addresses, editable: isOwner)
      } label: {
        LabeledContent {
          Text(
            found(status, own: settings.remote.direct.addresses).count + settings.remote.direct.addresses.count,
            format: .number)
        } label: {
          Text("Addresses devices try")
        }
      }
    } header: {
      Text("Direct connections")
    } footer: {
      FormFootnoteMark {
        if free {
          Text("Plain TCP, so a tunnel that only forwards HTTPS can't carry them.")
        } else {
          Text(
            "Always on while devices have no relay to use. Plain TCP, so a tunnel that only forwards HTTPS can't carry them."
          )
        }
      }
    }
  }

  private func savePort() {
    guard let value = Int(portDraft.trimmingCharacters(in: .whitespacesAndNewlines)),
      (1024...65535).contains(value)
    else {
      failure = String(localized: "Enter a port between 1024 and 65535.")
      return
    }
    change { try await admin.update(HostSettingsPatch().directPort(value)) }
  }

  // MARK: Mandatory Safety Confirmations

  private func askTurnOffRemoteAccess(_ status: RemoteAccessStatus) {
    let count = status.devices.count
    confirm = Confirmation(
      title: String(localized: "Turn off remote access?"),
      message: String(
        localized:
          "This \(model) and ^[\(max(0, count - 1)) other device](inflect: true) will disconnect from \(host.displayName) right away. To reconnect later, turn Remote access back on at \(host.displayName)."
      ),
      action: String(localized: "Turn off")
    ) {
      change { try await admin.update(HostSettingsPatch().remoteAccess(false)) }
    }
  }

  private func askTurnOffOfficialRelay(ownWillRemainOn: Bool, legacyOff: Bool = false) {
    let title =
      legacyOff
      ? String(localized: "Switch to no relay?")
      : String(localized: "Turn off official Tutti relay?")
    let message: String =
      if ownWillRemainOn {
        String(
          localized:
            "This \(model) is connected through the official Kettu relay right now. Turning it off will disconnect this \(model) immediately while it switches over to your own relay or local network."
        )
      } else {
        String(
          localized:
            "This \(model) is connected through the official Kettu relay right now and will disconnect immediately. To reconnect, join the same local network or VPN as \(host.displayName), or turn the relay back on at \(host.displayName)."
        )
      }
    confirm = Confirmation(
      title: title,
      message: message,
      action: legacyOff ? String(localized: "Switch to no relay") : String(localized: "Turn off")
    ) {
      change {
        if legacyOff {
          try await admin.update(HostSettingsPatch().relay(.off))
        } else {
          try await admin.update(HostSettingsPatch().relay(false))
        }
      }
    }
  }

  private func askTurnOffOwnRelay(officialWillRemainOn: Bool, legacyChoice: HostSettings.RelayChoice? = nil) {
    let message: String =
      if officialWillRemainOn {
        String(
          localized:
            "This \(model) is connected through your own relay right now. Turning it off will disconnect this \(model) immediately while it switches to the official Kettu relay or local network."
        )
      } else {
        String(
          localized:
            "This \(model) is connected through your own relay right now and will disconnect immediately. To reconnect, join the same local network or VPN as \(host.displayName), or turn a relay back on at \(host.displayName)."
        )
      }
    confirm = Confirmation(
      title: String(localized: "Turn off your own relay?"),
      message: message,
      action: String(localized: "Turn off")
    ) {
      change {
        if let legacyChoice {
          try await admin.update(HostSettingsPatch().relay(legacyChoice))
        } else {
          try await admin.update(HostSettingsPatch().ownRelayEnabled(false))
        }
      }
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

  private func askResetRemoteAccess(_ status: RemoteAccessStatus) {
    let count = status.devices.count
    let reconnectHint: String =
      if status.service {
        String(localized: "Run kettu pair on \(host.displayName) or connect over SSH to pair again.")
      } else {
        String(localized: "Open Settings › Remote access on \(host.displayName) to pair devices again.")
      }
    confirm = Confirmation(
      title: String(localized: "Reset remote access?"),
      message: String(
        localized:
          "All ^[\(count) paired device](inflect: true) — including this \(model) — will be cut off immediately and \(host.displayName) will generate a new identity key. \(reconnectHint)"
      ),
      action: String(localized: "Reset")
    ) {
      change { try await host.client.resetRemoteAccess() }
    }
  }

  private func statusBadge(on: Bool) -> some View {
    Text(on ? "On" : "Off").foregroundStyle(on ? Palette.ink2 : Palette.ink3)
  }

  @ViewBuilder private func remoteDataSections(_ settings: HostSettings) -> some View {
    Section {
      NavigationLink {
        HostFileBrowserPage(host: host)
      } label: {
        Label("Browse host files", image: .folderOpen)
      }
    } header: {
      Text("Host files")
    } footer: {
      FormFootnoteMark {
        Text("Browse, preview, edit, zip and download files anywhere on \(host.displayName).")
      }
    }

    Section {
      if isOwner {
        HostSettingSwitch(
          host: host,
          title: String(localized: "Allow loopback port forwarding"),
          detail: String(localized: "Paired devices can tunnel localhost ports on \(host.displayName)."),
          value: settings.remote.allowUserForwards ?? true
        ) { HostSettingsPatch().allowUserForwards($0) }

        HostSettingSwitch(
          host: host,
          title: String(localized: "Allow LAN port forwarding"),
          detail: String(localized: "Also allow forwarding private LAN targets reachable from \(host.displayName)."),
          value: settings.remote.allowLanForwards ?? false
        ) { HostSettingsPatch().allowLanForwards($0) }
        .disabled(settings.remote.allowUserForwards == false)
      } else {
        LabeledContent("Allow loopback port forwarding") {
          statusBadge(on: settings.remote.allowUserForwards ?? true)
        }
        LabeledContent("Allow LAN port forwarding") {
          statusBadge(on: settings.remote.allowLanForwards ?? false)
        }
      }

      if let fw = admin.forwards {
        LabeledContent("Active tunnels", value: "\(fw.activeTunnels.count)")
        if isOwner && !fw.activeTunnels.isEmpty {
          Button(role: .destructive) {
            change { try await admin.disconnectAllForwards() }
          } label: {
            Text("Disconnect all tunnels")
          }
        }
      }

      Button {
        scanningPorts = true
        Task {
          defer { scanningPorts = false }
          do {
            scannedPorts = try await admin.listLoopbackPorts()
          } catch {
            failure = error.localizedDescription
          }
        }
      } label: {
        HStack {
          Label("Scan listening ports", image: .network)
          Spacer()
          if scanningPorts { ProgressView().controlSize(.small) }
        }
      }
      .disabled(scanningPorts || settings.remote.allowUserForwards == false)

      ForEach(scannedPorts) { port in
        LabeledContent {
          Text(verbatim: port.process ?? port.label ?? port.address)
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
        } label: {
          Text(verbatim: "\(port.address):\(port.port)").font(Typography.mono(13.5))
        }
      }
    } header: {
      Text("Port tunnels")
    }

    Section {
      if let inbox = admin.inbox {
        LabeledContent {
          Text(verbatim: inbox.dir)
            .font(Typography.mono(12.5))
            .foregroundStyle(Palette.ink2)
            .lineLimit(1)
            .truncationMode(.head)
        } label: {
          Text("Inbox folder")
        }
        if let free = inbox.availableBytes {
          LabeledContent("Free space", value: FilePreview.bytes(free))
        }
      }
      if isOwner {
        HostSettingSwitch(
          host: host,
          title: String(localized: "Confirm incoming files"),
          detail: String(localized: "Ask before saving files pushed to \(host.displayName)’s inbox."),
          value: settings.remote.inbox?.requireConfirm ?? false
        ) { HostSettingsPatch().inboxRequireConfirm($0) }
      } else {
        LabeledContent("Confirm incoming files") {
          statusBadge(on: settings.remote.inbox?.requireConfirm ?? false)
        }
      }
      if let recent = admin.inbox?.recent, !recent.isEmpty {
        ForEach(recent.prefix(5)) { item in
          LabeledContent {
            Text(verbatim: FilePreview.bytes(item.sizeBytes)).font(Typography.facts).foregroundStyle(Palette.ink3)
          } label: {
            Text(verbatim: item.fileName).lineLimit(1).truncationMode(.middle)
          }
        }
      }
    } header: {
      Text("File inbox")
    }
  }

  /// The device's tile, its name with This iPhone, how it is connected, and what it is.
  private func deviceRow(_ device: PairedDevice, _ status: RemoteAccessStatus) -> some View {
    let me = device.id == app.deviceId
    let online = status.online.contains(device.id)
    return HStack(alignment: .top, spacing: 12) {
      MarkTile(size: .small, white: true) { DeviceIcon(device: device, size: 16) }.padding(.top, 2)
      VStack(alignment: .leading, spacing: 1) {
        HStack(spacing: 6) {
          Text(verbatim: device.name).font(Typography.scaled(16, .medium, relativeTo: .callout)).lineLimit(1)
          if me { KindTag(Text("This \(model)")) }
          if status.isOtherAccount(device) { KindTag(Text("Another account")) }
        }
        HStack(spacing: 6) {
          ConnectionMark(signal: online ? .online : .offline, size: 8)
          Text(verbatim: connectedLine(device, online: online, me: me, otherAccount: status.isOtherAccount(device)))
            .lineLimit(1)
        }
        .font(Typography.facts)
        .foregroundStyle(Palette.ink2)
        Text(verbatim: aboutLine(device)).font(Typography.facts).foregroundStyle(Palette.ink3).lineLimit(1)
      }
    }
    .accessibilityElement(children: .combine)
  }

  /// "Online · Local network", "Connected yesterday at 18:20", or that a device of another
  /// account cannot connect.
  private func connectedLine(_ device: PairedDevice, online: Bool, me: Bool, otherAccount: Bool) -> String {
    if otherAccount { return String(localized: "Can't connect while signed in to another account") }
    if online {
      guard me else { return String(localized: "Online") }
      let main = app.account.services.relay
      switch host.reach {
      case .direct?: return String(localized: "Online · Local network")
      case .relay(let origin, _, _, true)?:
        return String(localized: "Online · Own relay · \(OwnRelay.name(origin))")
      case .relay(let origin, let region, let regionNames, false)?:
        if let label = app.account.regionStatus.regionLabel(
          origin, main: main, fallbackRegion: region, fallbackNames: regionNames)
        {
          return String(localized: "Online · Official relay · \(label)")
        }
        return String(localized: "Online · Official relay")
      default: return String(localized: "Online")
      }
    }
    guard let at = device.lastConnectedAt else { return String(localized: "Never connected") }
    return String(localized: "Connected \(ActivityTime.text(at))")
  }

  /// "iOS app · joined Nov 8".
  private func aboutLine(_ device: PairedDevice) -> String {
    let app: String =
      switch device.kind {
      case "ios": String(localized: "iOS app")
      case "android": String(localized: "Android app")
      case "harmonyos": String(localized: "HarmonyOS app")
      case "web": String(localized: "Web client")
      case "desktop": String(localized: "Desktop app")
      default: device.kind.isEmpty ? String(localized: "Desktop app") : device.kind
      }
    let joined = Date(timeIntervalSince1970: device.addedAt / 1000).formatted(.dateTime.month(.abbreviated).day())
    return [app, device.systemLine, String(localized: "joined \(joined)")].compactMap { $0 }.joined(separator: " · ")
  }

  private func relayNote(_ status: RemoteAccessStatus) -> Text {
    if case .signedOut = status.relay { return Text("\(host.displayName) is signed out of Kettu") }
    return Text("Your devices reach \(host.displayName) from anywhere")
  }

  // MARK: Changes

  private func change(_ action: @escaping () async throws -> Void) {
    Task {
      do { try await action() } catch { failure = error.localizedDescription }
    }
  }

  /// Triggers a host-side probe across official relay regions when supported by the host.
  private func measureHostRelays() {
    guard !measuringRelays else { return }
    measuringRelays = true
    Task {
      defer { measuringRelays = false }
      do {
        try await host.client.measureRelays()
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  // MARK: Relay

  /// The Kettu relay on an older host from before the owner's own relay.
  @ViewBuilder private func kettuRelayOnly(_ settings: HostSettings, _ status: RemoteAccessStatus) -> some View {
    Section {
      if isOwner {
        Toggle(
          isOn: Binding(
            get: { settings.remote.relay },
            set: { next in
              if !next && isUsingOfficialRelay {
                askTurnOffOfficialRelay(ownWillRemainOn: false)
              } else {
                change { try await admin.update(HostSettingsPatch().relay(next)) }
              }
            })
        ) {
          VStack(alignment: .leading, spacing: 1) {
            Text("Use the Tutti relay")
            relayNote(status).font(Typography.facts).foregroundStyle(Palette.ink3)
          }
        }
      } else {
        LabeledContent {
          statusBadge(on: settings.remote.relay)
        } label: {
          VStack(alignment: .leading, spacing: 1) {
            Text("Use the Tutti relay")
            relayNote(status).font(Typography.facts).foregroundStyle(Palette.ink3)
          }
        }
      }
      regionRows(status)
    } header: {
      regionsHeader(showMeasure: settings.remote.relay && admin.details?.relayMeasure != false)
    } footer: {
      FormFootnoteMark {
        if case .on(let relays) = status.relay, !relays.isEmpty, status.ownRelay == nil {
          Text(
            "Automatically connects to the main relay, the fastest regions for \(host.displayName), and regions preferred by your paired devices."
          )
        }
      }
    }
  }

  /// Editable dual-relay controls for the official Kettu relay and the owner's own relay.
  @ViewBuilder private func dualRelaySections(_ settings: HostSettings, _ status: RemoteAccessStatus) -> some View {
    let officialOn = settings.remote.kettuRelayEnabled
    let ownOn = settings.remote.isOwnRelayEnabled
    let keptOwn = settings.remote.ownRelay
    let disableWarning = RelayDisableWarning.evaluate(
      target: .official, officialEnabled: officialOn, ownEnabled: ownOn, status: status, excluding: app.deviceId)

    Section {
      if isOwner {
        Toggle(
          isOn: Binding(
            get: { officialOn },
            set: { next in
              if !next && isUsingOfficialRelay {
                askTurnOffOfficialRelay(ownWillRemainOn: ownOn)
              } else {
                change { try await admin.update(HostSettingsPatch().relay(next)) }
              }
            })
        ) {
          VStack(alignment: .leading, spacing: 1) {
            Text("Official Tutti relay")
            Group {
              if officialOn, case .signedOut = status.relay {
                Text("\(host.displayName) is signed out of Kettu")
              } else {
                Text("Automatically joins the main relay and fastest regions.")
              }
            }
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
          }
        }

        Toggle(
          isOn: Binding(
            get: { ownOn },
            set: { next in
              if next && keptOwn == nil {
                ownRelayForm = OwnRelayForm(url: "", pin: nil, focus: .address)
              } else if !next && isUsingOwnRelay {
                askTurnOffOwnRelay(officialWillRemainOn: officialOn)
              } else {
                change { try await admin.update(HostSettingsPatch().ownRelayEnabled(next)) }
              }
            })
        ) {
          VStack(alignment: .leading, spacing: 1) {
            Text("Your own relay")
            Group {
              if let keptOwn {
                Text(verbatim: OwnRelay.name(keptOwn.url))
              } else {
                Text("Not configured")
              }
            }
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
          }
        }

        if keptOwn == nil || !ownOn {
          Button {
            ownRelayForm = OwnRelayForm(
              url: keptOwn?.url ?? "", pin: keptOwn?.pin, focus: keptOwn == nil ? .address : .key)
          } label: {
            ChevronRow {
              Text(keptOwn == nil ? "Set up your own relay…" : "Configure your own relay…")
                .foregroundStyle(Palette.primaryInk)
                .fontWeight(.medium)
              Spacer()
            }
          }
        }
      } else {
        LabeledContent {
          statusBadge(on: officialOn)
        } label: {
          VStack(alignment: .leading, spacing: 1) {
            Text("Official Tutti relay")
            Group {
              if officialOn, case .signedOut = status.relay {
                Text("\(host.displayName) is signed out of Kettu")
              } else {
                Text("Automatically joins the main relay and fastest regions.")
              }
            }
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
          }
        }

        LabeledContent {
          statusBadge(on: ownOn)
        } label: {
          VStack(alignment: .leading, spacing: 1) {
            Text("Your own relay")
            Group {
              if let keptOwn {
                Text(verbatim: OwnRelay.name(keptOwn.url))
              } else {
                Text("Not configured")
              }
            }
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
          }
        }
      }
    } header: {
      Text("Relays")
    } footer: {
      FormFootnoteMark {
        if officialOn && ownOn {
          Text("Both relays run at once; pairing codes carry both routes.")
        } else if !officialOn && !ownOn {
          Text("Local network, a VPN or SSH only.")
        }
      }
    }

    if let disableWarning {
      let count = disableWarning.offlineDevices.count
      let names = disableWarning.offlineDevices.prefix(3).map(\.name).formatted(.list(type: .and))
      Section {
        Banner(tone: .warn, icon: .alert) {
          Text(
            "^[\(count) paired device](inflect: true) (\(names)) is currently offline. Before turning off either relay, let offline devices reconnect to sync both routes or update their pairing link."
          )
        }
        .formBareRow()
      }
    }

    if officialOn, case .on(let relays) = status.relay, !relays.isEmpty {
      Section {
        ForEach(relays) { relay in
          RegionRow(relay: relay, isActiveForThisDevice: isActiveRegion(relay))
        }
      } header: {
        regionsHeader(showMeasure: admin.details?.relayMeasure != false)
      } footer: {
        FormFootnoteMark {
          Text(
            "Automatically connects to the main relay, the fastest regions for \(host.displayName), and regions preferred by your paired devices."
          )
        }
      }
    }

    if ownOn, let own = status.ownRelay {
      Section {
        OwnRelayRow(
          report: own,
          link: own.connection ?? status.relay.flatMap(Self.ownLink),
          change: isOwner
            ? { ownRelayForm = OwnRelayForm(url: own.url, pin: settings.remote.ownRelay?.pin, focus: .address) }
            : nil)
        if isOwner {
          Button {
            ownRelayForm = OwnRelayForm(url: own.url, pin: settings.remote.ownRelay?.pin, focus: .key)
          } label: {
            ChevronRow {
              Text("Access key").foregroundStyle(Palette.ink)
              Spacer()
              Text(verbatim: "krk_••••\(own.keyEnd ?? "")")
                .font(Typography.mono(12.5, relativeTo: .footnote))
                .foregroundStyle(Palette.ink3)
            }
          }
        } else {
          LabeledContent {
            Text(verbatim: "krk_••••\(own.keyEnd ?? "")")
              .font(Typography.mono(12.5, relativeTo: .footnote))
              .foregroundStyle(Palette.ink3)
          } label: {
            Text("Access key")
          }
        }
      } header: {
        Text("Your own relay")
      }
    }
  }

  /// Legacy single-choice relay selector on hosts before dual-relay support.
  @ViewBuilder private func relayChoices(_ settings: HostSettings, _ status: RemoteAccessStatus) -> some View {
    let chosen = settings.remote.choice
    Section {
      if isOwner {
        ForEach(HostSettings.RelayChoice.allCases, id: \.self) { option in
          RadioRow(
            title: relayChoiceLabel(option),
            note: relayChoiceNote(option),
            on: chosen == option
          ) {
            selectLegacyRelay(option, current: chosen, settings: settings)
          }
        }
      } else {
        LabeledContent {
          relayChoiceLabel(chosen).foregroundStyle(chosen == .off ? Palette.ink3 : Palette.ink2)
        } label: {
          VStack(alignment: .leading, spacing: 1) {
            Text("Relay")
            relayChoiceNote(chosen).font(Typography.facts).foregroundStyle(Palette.ink3)
          }
        }
      }
    } header: {
      Text("Relay")
    } footer: {
      FormFootnoteMark {
        if chosen == .kettu, case .signedOut = status.relay {
          Text("\(host.displayName) is signed out of Kettu.")
        }
      }
    }
    switch chosen {
    case .kettu:
      if case .on(let relays) = status.relay, !relays.isEmpty {
        Section {
          regionRows(status)
        } header: {
          regionsHeader(showMeasure: admin.details?.relayMeasure != false)
        } footer: {
          regionsNote(status)
        }
      }
    case .own:
      if let own = status.ownRelay {
        Section {
          OwnRelayRow(
            report: own,
            link: status.relay.flatMap(Self.ownLink),
            change: isOwner
              ? { ownRelayForm = OwnRelayForm(url: own.url, pin: settings.remote.ownRelay?.pin, focus: .address) }
              : nil)
          LabeledContent {
            Text(verbatim: "krk_••••\(own.keyEnd ?? "")")
              .font(Typography.mono(12.5, relativeTo: .footnote))
              .foregroundStyle(Palette.ink3)
          } label: {
            Text("Access key")
          }
        } header: {
          Text("Your own relay")
        }
      }
    case .off:
      EmptyView()
    }
  }

  private func selectLegacyRelay(
    _ next: HostSettings.RelayChoice, current: HostSettings.RelayChoice, settings: HostSettings
  ) {
    guard next != current else { return }
    if next == .own && settings.remote.ownRelay == nil {
      ownRelayForm = OwnRelayForm(url: "", pin: nil, focus: .address)
      return
    }
    if next == .off && isUsingOfficialRelay {
      askTurnOffOfficialRelay(ownWillRemainOn: false, legacyOff: true)
      return
    }
    if current == .own && isUsingOwnRelay {
      askTurnOffOwnRelay(officialWillRemainOn: next == .kettu, legacyChoice: next)
      return
    }
    change { try await admin.update(HostSettingsPatch().relay(next)) }
  }

  private func isActiveRegion(_ relay: KettuKit.RelayRegionStatus) -> Bool {
    guard let active = activeOfficialOrigin else { return false }
    if let origin = Relay.origin(of: relay.url), origin == active { return true }
    let main = app.account.services.relay
    if let mapped = app.account.regionStatus.origin(forOfficialId: relay.id, main: main), mapped == active {
      return true
    }
    return false
  }

  private func relayChoiceLabel(_ choice: HostSettings.RelayChoice) -> Text {
    switch choice {
    case .kettu: Text("Official Tutti relay")
    case .own: Text("Your own relay")
    case .off: Text("No relay")
    }
  }

  private func relayChoiceNote(_ choice: HostSettings.RelayChoice) -> Text {
    switch choice {
    case .kettu: Text("Run by Tutti, with your Tutti account.")
    case .own: Text("One you run on your own server. No account needed.")
    case .off: Text("Local network, a VPN or SSH only.")
    }
  }

  @ViewBuilder private func regionsHeader(showMeasure: Bool) -> some View {
    HStack {
      Text("Automatic regions")
      Spacer(minLength: 8)
      if showMeasure {
        Button {
          measureHostRelays()
        } label: {
          HStack(spacing: 5) {
            if measuringRelays {
              DotMatrix(phase: .fetch, size: 12, tint: Palette.primaryInk)
              Text("Testing…")
            } else {
              Image(icon: .refresh).font(Typography.icon(13))
              Text("Test")
            }
          }
          .font(Typography.facts)
          .foregroundStyle(Palette.primaryInk)
        }
        .buttonStyle(.plain)
        .disabled(measuringRelays)
      }
    }
  }

  @ViewBuilder private func regionRows(_ status: RemoteAccessStatus) -> some View {
    if case .on(let relays) = status.relay, status.ownRelay == nil {
      ForEach(relays) { relay in
        RegionRow(relay: relay, isActiveForThisDevice: isActiveRegion(relay))
      }
    }
  }

  @ViewBuilder private func regionsNote(_ status: RemoteAccessStatus) -> some View {
    FormFootnoteMark {
      if case .on(let relays) = status.relay, !relays.isEmpty, status.ownRelay == nil {
        Text(
          "Automatically connects to the main relay, the fastest regions for \(host.displayName), and regions preferred by your paired devices."
        )
      }
    }
  }

  /// The owner's relay's one connection, as the host reports it.
  private static func ownLink(_ report: RelayReport) -> RelayLink? {
    if case .on(let relays) = report { return relays.first?.connection }
    return nil
  }
}

/// The addresses the host found itself, after the owner's own, which devices are told first.
private func found(_ status: RemoteAccessStatus, own: [DirectAddress]) -> [DirectAddress] {
  guard case .listening(_, let addresses) = status.direct else { return [] }
  return addresses.filter { !own.contains($0) }
}

/// One official relay region the host automatically connects to, showing only its localized
/// display name, live connection state, host-measured round-trip latency, and whether this device
/// currently routes through it.
private struct RegionRow: View {
  let relay: KettuKit.RelayRegionStatus
  var isActiveForThisDevice = false
  @Environment(AppModel.self) private var app

  var body: some View {
    let (state, color) = look
    let title = app.account.regionStatus.name(for: relay, main: app.account.services.relay)
    HStack(spacing: 10) {
      Circle().fill(color).frame(width: 7, height: 7).frame(width: 20)
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: title).lineLimit(1)
        if isActiveForThisDevice {
          Text("Used by this \(UIDevice.current.model)")
            .font(Typography.facts)
            .foregroundStyle(Palette.primaryInk)
        }
      }
      Spacer(minLength: 8)
      if let rtt = relay.rtt, relay.connection.state == "connected" {
        Pill(Text(verbatim: "\(rtt) ms"), tone: rtt < 80 ? .ok : .neutral)
      }
      state
        .font(Typography.scaled(14, relativeTo: .subheadline))
        .foregroundStyle(color == Palette.ok ? AnyShapeStyle(Palette.ink3) : AnyShapeStyle(color))
    }
    .accessibilityElement(children: .combine)
  }

  private var look: (Text, Color) {
    switch relay.connection.state {
    case "connected": (Text("Connected"), Palette.ok)
    case "connecting": (Text("Connecting"), TaskInk.amberText)
    case "conflict": (Text("Identity in use"), TaskInk.amberText)
    default:
      switch relay.connection.error {
      case "unauthorized", "forbidden": (Text("Refused"), Palette.dangerStrong)
      case "too_many": (Text("Too many connections"), TaskInk.amberText)
      default: (Text("Cannot reach"), Palette.dangerStrong)
      }
    }
  }
}

/// Remote access's state in one line: on the relay, listening directly, or why not, with Retry.
private struct StatusLine {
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

extension PairedDevice {
  /// Its model and its system, as "iPhone 17 Pro · iOS 26.1".
  var platformLine: String {
    [model.isEmpty ? nil : model, systemLine].compactMap { $0 }.joined(separator: " · ")
  }

  /// Its system alone, as "iOS 26.1"; nil when it named none.
  var systemLine: String? {
    let system = DevicePlatform.name(platform)
    return system.isEmpty ? nil : system
  }
}

/// A device's shape, or its system's logo for a computer or a browser.
struct DeviceIcon: View {
  let device: PairedDevice
  var size: CGFloat = 18

  var body: some View {
    if device.kind == "ios" || device.kind == "android" || device.kind == "harmonyos" {
      icon(isTablet ? .tablet : .phone)
    } else if let system {
      HostIcon(HostInfo(id: device.id, name: device.name, kind: .desktop, system: system.name), size: size)
    } else {
      icon(device.kind == "web" ? .globe : .laptop)
    }
  }

  private func icon(_ icon: ImageResource) -> some View {
    Image(icon: icon).font(Typography.icon(size))
  }

  private var isTablet: Bool {
    if DevicePlatform.name(device.platform).lowercased().hasPrefix("ipados") { return true }
    return device.model.localizedCaseInsensitiveContains("ipad")
      || device.model.localizedCaseInsensitiveContains("tablet")
      || device.model.localizedCaseInsensitiveContains("matepad")
  }

  private var system: HostSystem? {
    HostSystem(device.platform) ?? HostSystem(device.model)
  }
}

// MARK: One device

/// A device's page: its name, platform and dates, what it did on the host lately, and removing
/// the device (with a dedicated disconnect warning when removing this device itself).
struct DevicePage: View {
  let host: HostModel
  let deviceId: String
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var activity: [DeviceActivity]?
  @State private var renaming = false
  @State private var confirm: Confirmation?
  @State private var failure: String?

  private var device: PairedDevice? { host.admin.remote?.devices.first { $0.id == deviceId } }
  private var isThis: Bool { deviceId == app.deviceId }
  private var isOwner: Bool { host.info.sharedBy == nil }

  var body: some View {
    Group {
      if let device {
        page(device)
      } else {
        ContentUnavailableView("This device was removed", image: .close)
      }
    }
    .formPage(Text(verbatim: device?.name ?? ""))
    .confirmation($confirm)
    .failureAlert($failure)
    .sheet(isPresented: $renaming) {
      NavigationStack {
        NameEditPage(
          title: String(localized: "Name"), initial: device?.name ?? "",
          note: String(localized: "\(host.displayName) and every device of yours show this name.")
        ) { name in
          try await host.client.renameDevice(deviceId, name: name)
        }
      }
    }
    .task(id: deviceId) { activity = try? await host.client.deviceActivity(deviceId) }
  }

  private func page(_ device: PairedDevice) -> some View {
    let online = host.admin.remote?.online.contains(device.id) == true
    let model = UIDevice.current.model
    return Form {
      Section {
        HStack(spacing: 14) {
          Bubble(size: 56) { DeviceIcon(device: device, size: 26) }
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: device.name).font(.title3.weight(.semibold))
            HStack(spacing: 6) {
              ConnectionMark(signal: online ? .online : .offline, size: 8)
              Text(online ? onlineLine : lastSeen(device))
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
          }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        if isOwner || isThis {
          Button {
            renaming = true
          } label: {
            LabeledContent {
              HStack(spacing: 6) {
                Text(verbatim: device.name).lineLimit(1)
                Image(icon: .chevronRight).font(Typography.icon(16)).foregroundStyle(Palette.faint)
              }
            } label: {
              Label("Name", image: .edit)
            }
          }
          .foregroundStyle(.primary)
        } else {
          fact("Name", .edit, device.name)
        }
        fact("Platform", .info, device.platformLine)
        fact(
          "Added", .calendar,
          Date(timeIntervalSince1970: device.addedAt / 1000).formatted(date: .abbreviated, time: .omitted))
        if let last = device.lastConnectedAt { fact("Last connected", .clock, ActivityTime.text(last)) }
      } header: {
        ComputerHeader(info: host.info, name: host.displayName)
      }
      Section {
        if let activity {
          if activity.isEmpty {
            Text("Nothing in the last 30 days.").font(Typography.facts).foregroundStyle(Palette.ink3)
          }
          ForEach(Array(activity.prefix(4).enumerated()), id: \.offset) { _, event in
            ActivityRow(event: event, host: host)
          }
          if activity.count > 4 {
            NavigationLink(value: AppRoute.manage(host.id, .activity(deviceId))) {
              Text("Last 30 days · ^[\(activity.count) event](inflect: true)")
            }
          }
        } else {
          DotMatrix(phase: .think, size: 15, tint: Palette.ink3).frame(maxWidth: .infinity)
        }
      } header: {
        Text("Activity")
      }
      if isThis {
        Section {
          DestructiveRow(title: Text("Remove this \(model)…")) {
            askRemoveSelf(device)
          }
        } footer: {
          FormFootnoteMark {
            Text("This \(model) is cut off at once and has to pair again.")
          }
        }
      } else if isOwner {
        Section {
          DestructiveRow(title: Text("Remove \(device.name)…")) {
            askRemoveOther(device)
          }
        } footer: {
          FormFootnoteMark {
            Text("\(device.name) is disconnected immediately and must pair again to access \(host.displayName).")
          }
        }
      }
    }
  }

  private var onlineLine: String {
    guard isThis else { return String(localized: "Online") }
    let main = app.account.services.relay
    switch host.reach {
    case .relay(_, _, _, true):
      return String(localized: "Online · Own relay")
    case .relay(let origin, let region, let regionNames, false):
      if let label = app.account.regionStatus.regionLabel(
        origin, main: main, fallbackRegion: region, fallbackNames: regionNames)
      {
        return String(localized: "Online · Official relay · \(label)")
      }
      return String(localized: "Online · Official relay")
    case .direct: return String(localized: "Online · Local network")
    default: return String(localized: "Online")
    }
  }

  private func lastSeen(_ device: PairedDevice) -> String {
    guard let last = device.lastConnectedAt else { return String(localized: "Never connected") }
    return String(localized: "Last connected \(ActivityTime.text(last))")
  }

  private func fact(_ title: LocalizedStringKey, _ icon: ImageResource, _ value: String) -> some View {
    LabeledContent {
      Text(verbatim: value).lineLimit(1)
    } label: {
      Label(title, image: icon)
    }
  }

  private func askRemoveSelf(_ device: PairedDevice) {
    let model = UIDevice.current.model
    confirm = Confirmation(
      title: String(localized: "Remove this \(model)?"),
      message: String(
        localized:
          "This \(model) will disconnect from \(host.displayName) right away and its saved sessions will be cleared. To use \(host.displayName) again, pair it from Settings › Remote access or with kettu pair."
      ),
      action: String(localized: "Remove")
    ) { removeDevice(device) }
  }

  private func askRemoveOther(_ device: PairedDevice) {
    confirm = Confirmation(
      title: String(localized: "Remove \(device.name)?"),
      message: String(
        localized:
          "\(device.name) will be cut off from \(host.displayName) right away and will need a new pairing code to reconnect."
      ),
      action: String(localized: "Remove")
    ) { removeDevice(device) }
  }

  private func removeDevice(_ device: PairedDevice) {
    Task {
      do {
        try await host.client.removeDevice(device.id)
        dismiss()
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}

/// A moment in a device's history: "9:14" today, "Sun" this week, else "Nov 2".
enum ActivityTime {
  static func text(_ ms: Double, now: Date = .now) -> String {
    let date = Date(timeIntervalSince1970: ms / 1000)
    let calendar = Calendar.current
    if calendar.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
    if calendar.isDateInYesterday(date) { return String(localized: "Yesterday") }
    if now.timeIntervalSince(date) < 6 * 86_400 { return date.formatted(.dateTime.weekday(.abbreviated)) }
    return date.formatted(.dateTime.month(.abbreviated).day())
  }
}

/// One thing a device did: what, by session title or project, and when; never content.
private struct ActivityRow: View {
  let event: DeviceActivity
  let host: HostModel

  var body: some View {
    LabeledContent {
      Text(verbatim: ActivityTime.text(event.at))
    } label: {
      Label {
        Text(verbatim: text).lineLimit(1)
      } icon: {
        Image(icon: icon)
      }
    }
    .accessibilityElement(children: .combine)
  }

  private var title: String { event.title ?? String(localized: "New session") }
  private var project: String { event.projectPath.map(host.projectName) ?? "" }

  private var icon: ImageResource {
    switch event.kind {
    case "paired": .link
    case "connected": .plug
    case "renamed": .rename
    case "removed", "session-deleted": .trash
    case "session-created": .newSession
    case "session-archived": .archive
    default: .terminal
    }
  }

  private var text: String {
    switch event.kind {
    case "paired": String(localized: "Paired")
    case "connected": String(localized: "Connected")
    case "renamed": String(localized: "Renamed to \(event.to ?? "")")
    case "removed": String(localized: "Removed")
    case "session-created": String(localized: "Started \(title)")
    case "session-archived": String(localized: "Archived \(title)")
    case "session-deleted": String(localized: "Deleted \(title)")
    case "terminal-opened": String(localized: "Opened a terminal in \(project)")
    case "terminal-closed": String(localized: "Closed a terminal in \(project)")
    default: event.kind
    }
  }
}

/// Everything a device did in the last 30 days, newest first.
struct DeviceActivityPage: View {
  let host: HostModel
  let deviceId: String
  @State private var activity: [DeviceActivity]?

  var body: some View {
    Form {
      Section {
        if let activity {
          ForEach(Array(activity.enumerated()), id: \.offset) { _, event in
            ActivityRow(event: event, host: host)
          }
        } else {
          DotMatrix(phase: .think, size: 15, tint: Palette.ink3).frame(maxWidth: .infinity)
        }
      } header: {
        ComputerHeader(info: host.info, name: host.displayName)
      } footer: {
        FormFootnoteMark {
          Text("Kept for 30 days: connections, terminals, and sessions by their titles, never what was said or run.")
        }
      }
    }
    .formPage(Text("Activity"))
    .task { activity = try? await host.client.deviceActivity(deviceId) }
  }
}

// MARK: Adding a device (QR + 8-character short code + confirmation)

/// Opens a live pairing code on the computer (especially useful for headless daemons), showing a
/// scannable QR code, an optional 8-character short pairing code, a shareable link, and the final
/// 6-digit approval step. Falls back cleanly to host-only guidance if the host restricts pairing
/// to its own screen.
struct AddDevicePage: View {
  let host: HostModel
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var opening = false
  @State private var hostOnly = false
  @State private var failure: String?
  @State private var shortCode: String?
  @State private var copiedLink = false
  @State private var copiedCode = false
  @State private var deviceName = ""
  @State private var answering = false

  private var admin: HostAdminModel { host.admin }

  var body: some View {
    Form {
      if hostOnly {
        hostOnlySection
      } else if let pairing = admin.pairing {
        switch pairing {
        case .waiting(let link, let expiresAt):
          waitingSection(link: link, expiresAt: expiresAt)
        case .confirm(let request, let code):
          confirmSection(request: request, code: code)
        case .added(let device):
          addedSection(device: device)
        case .void(let reason):
          voidSection(reason: reason)
        }
      } else if opening {
        Section {
          HStack(spacing: 10) {
            DotMatrix(phase: .think, size: 15, tint: Palette.ink3)
            Text("Opening a pairing code on \(host.displayName)…")
              .font(Typography.scaled(14.5, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink3)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.vertical, 8)
        } header: {
          ComputerHeader(info: host.info, name: host.displayName)
        }
      } else {
        Section {
          Button("Open a new code") { Task { await openCode() } }
            .buttonStyle(.primary(fill: true))
            .formBareRow()
        } header: {
          ComputerHeader(info: host.info, name: host.displayName)
        }
      }
    }
    .formPage(Text("Add a device"))
    .failureAlert($failure)
    .task { await openCode() }
    .onChange(of: admin.pairing) { _, next in
      if case .waiting(let link, let expiresAt) = next {
        Task { await mintShortCodeIfAllowed(link: link, expiresAt: expiresAt) }
      } else if case .confirm(let request, _) = next {
        if deviceName.isEmpty { deviceName = request.name }
      }
    }
    .onDisappear {
      let codeToRevoke = shortCode
      shortCode = nil
      admin.closePairing()
      if let codeToRevoke {
        let base = app.account.services.account
        Task.detached { await ShortCodeMinter.revoke(code: codeToRevoke, base: base) }
      }
    }
  }

  private var hostOnlySection: some View {
    Section {
      VStack(spacing: 10) {
        Image(icon: .computer).font(Typography.icon(32)).foregroundStyle(Palette.ink2)
        Text("Add devices on \(host.displayName)")
          .font(.subheadline.weight(.semibold))
          .multilineTextAlignment(.center)
        Text(
          "Open Settings › Remote access on \(host.displayName), or run kettu pair on it, to generate a pairing code."
        )
        .font(.footnote)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
      }
      .padding(.vertical, 16)
      .frame(maxWidth: .infinity)
    } header: {
      ComputerHeader(info: host.info, name: host.displayName)
    }
  }

  private func waitingSection(link: String, expiresAt: Double) -> some View {
    Group {
      Section {
        VStack(spacing: 14) {
          QRCodeImage(text: link)
            .frame(width: 200, height: 200)
            .padding(14)
            .background(.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))

          if let shortCode {
            VStack(spacing: 4) {
              Text("8-character code")
                .font(Typography.facts)
                .foregroundStyle(Palette.ink3)
              Button {
                UIPasteboard.general.string = shortCode
                copiedCode = true
              } label: {
                HStack(spacing: 8) {
                  Text(verbatim: shortCode)
                    .font(Typography.mono(22, relativeTo: .title2, weight: .semibold))
                    .tracking(2)
                    .foregroundStyle(Palette.ink)
                  Image(icon: copiedCode ? .check : .copy)
                    .font(Typography.icon(15))
                    .foregroundStyle(copiedCode ? Palette.ok : Palette.ink3)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
              }
              .buttonStyle(.plain)
            }
          }

          TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = max(0, Int((expiresAt / 1000) - context.date.timeIntervalSince1970))
            let mins = remaining / 60
            let secs = remaining % 60
            HStack(spacing: 6) {
              DotMatrix(phase: .think, size: 12, tint: Palette.ink3)
              Text(String(format: String(localized: "Waiting for a device to scan · %d:%02d left"), mins, secs))
                .monospacedDigit()
            }
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
          }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
      } header: {
        ComputerHeader(info: host.info, name: host.displayName)
      } footer: {
        FormFootnoteMark {
          Text("Scan this code from Tutti on the new device, or enter the 8-character code.")
        }
      }

      Section {
        Button {
          UIPasteboard.general.string = link
          copiedLink = true
        } label: {
          Label(copiedLink ? "Pairing link copied" : "Copy pairing link", image: copiedLink ? .check : .copy)
        }
        ShareLink(item: link) {
          Label("Share pairing link", image: .share)
        }
      }
    }
  }

  private func confirmSection(request: PairingRequest, code: String?) -> some View {
    Section {
      VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 12) {
          MarkTile(size: .regular) {
            Image(icon: request.kind == "ios" || request.kind == "android" ? .phone : .computer)
              .font(Typography.icon(20))
          }
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: request.name)
              .font(Typography.scaled(16, .semibold, relativeTo: .headline))
              .foregroundStyle(Palette.ink)
            Text(verbatim: [request.model, request.platform].filter { !$0.isEmpty }.joined(separator: " · "))
              .font(Typography.facts)
              .foregroundStyle(Palette.ink3)
          }
        }

        if let code {
          VStack(spacing: 4) {
            Text("Check that both screens show this code")
              .font(Typography.facts)
              .foregroundStyle(Palette.ink3)
            Text(verbatim: Self.spaced(code))
              .font(Typography.mono(28, relativeTo: .title, weight: .semibold))
              .tracking(3)
              .foregroundStyle(Palette.ink)
          }
          .frame(maxWidth: .infinity)
          .padding(.vertical, 10)
          .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }

        TextField("Device name", text: $deviceName)
          .textFieldStyle(.roundedBorder)

        HStack(spacing: 10) {
          Button("Decline") {
            Task { await answer(add: false) }
          }
          .buttonStyle(.secondary(fill: true))
          .disabled(answering)

          Button("Allow") {
            Task { await answer(add: true) }
          }
          .buttonStyle(.primary(fill: true))
          .disabled(answering || deviceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
      .padding(.vertical, 6)
    } header: {
      Text("Confirm new device")
    } footer: {
      FormFootnoteMark {
        Text("Adding this device lets it access \(host.displayName) until you remove it.")
      }
    }
  }

  private func addedSection(device: PairedDevice) -> some View {
    Section {
      VStack(spacing: 10) {
        Image(icon: .checkCircle).font(Typography.icon(34)).foregroundStyle(Palette.ok)
        Text("\(device.name) added")
          .font(Typography.scaled(17, .semibold, relativeTo: .headline))
          .foregroundStyle(Palette.ink)
        Text("It can now connect to \(host.displayName).")
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
        Button("Done") { dismiss() }
          .buttonStyle(.primary())
          .padding(.top, 6)
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, 16)
    }
  }

  private func voidSection(reason: String) -> some View {
    Section {
      VStack(spacing: 10) {
        Image(icon: .alertCircle).font(Typography.icon(30)).foregroundStyle(Palette.ink3)
        Text(voidMessage(reason))
          .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink)
          .multilineTextAlignment(.center)
        Button("Open a new code") { Task { await openCode() } }
          .buttonStyle(.primary())
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, 14)
    }
  }

  private func voidMessage(_ reason: String) -> String {
    switch reason {
    case "expired": String(localized: "This pairing code expired.")
    case "rejected": String(localized: "Pairing request declined.")
    case "attempts": String(localized: "Too many failed attempts; the code was closed.")
    default: String(localized: "This pairing code is no longer active.")
    }
  }

  private func openCode() async {
    opening = true
    hostOnly = false
    shortCode = nil
    copiedLink = false
    copiedCode = false
    defer { opening = false }
    do {
      let ok = try await admin.openPairing()
      if !ok {
        failure = String(localized: "Turn on Remote access on \(host.displayName) first.")
      }
    } catch let error as HostRequestError where error.code == "forbidden" {
      hostOnly = true
    } catch {
      failure = error.localizedDescription
    }
  }

  private func answer(add: Bool) async {
    answering = true
    defer { answering = false }
    do {
      let trimmed = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
      try await admin.answerPairing(add: add, name: trimmed.isEmpty ? "Device" : trimmed)
    } catch {
      failure = error.localizedDescription
    }
  }

  private func mintShortCodeIfAllowed(link: String, expiresAt: Double) async {
    guard admin.settings?.cloudEnabled != false else { return }
    let base = app.account.services.account
    let minted = await ShortCodeMinter.mint(link: link, expiresAt: expiresAt, base: base)
    if let minted { shortCode = minted }
  }

  private static func spaced(_ code: String) -> String {
    guard code.count == 6 else { return code }
    let mid = code.index(code.startIndex, offsetBy: 3)
    return "\(code[..<mid]) \(code[mid...])"
  }
}

private enum ShortCodeMinter {
  static func mint(link: String, expiresAt: Double, base: URL) async -> String? {
    guard let url = URL(string: "/api/v1/pairing-codes", relativeTo: base) else { return nil }
    var req = URLRequest(url: url, timeoutInterval: 8)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    let payload: [String: Any] = ["link": link, "expiresAt": Int(expiresAt)]
    guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
    req.httpBody = body
    guard let (data, response) = try? await URLSession.shared.data(for: req),
      let http = response as? HTTPURLResponse,
      (200...299).contains(http.statusCode),
      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let raw = json["code"] as? String
    else { return nil }
    return ShortPairingCode.normalize(raw)
  }

  static func revoke(code: String, base: URL) async {
    guard let url = URL(string: "/api/v1/pairing-codes/revoke", relativeTo: base) else { return }
    var req = URLRequest(url: url, timeoutInterval: 5)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.httpBody = try? JSONEncoder().encode(["code": code])
    _ = try? await URLSession.shared.data(for: req)
  }
}

/// A QR code drawn sharp at any size, always dark on white so scanners read it in dark mode too.
struct QRCodeImage: View {
  let text: String

  /// Reuse a single CIContext and cached UIImage per text to avoid re-creating the rendering pipeline.
  private static let context = CIContext()
  private static var cache: [String: UIImage] = [:]

  var body: some View {
    if let image = Self.image(text) {
      Image(uiImage: image).interpolation(.none).resizable().scaledToFit().accessibilityLabel("Pairing code")
    }
  }

  private static func image(_ text: String) -> UIImage? {
    if let cached = cache[text] { return cached }
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(text.utf8)
    filter.correctionLevel = "M"
    guard let output = filter.outputImage,
      let cgImage = context.createCGImage(output, from: output.extent)
    else { return nil }
    let image = UIImage(cgImage: cgImage)
    if cache.count > 16 { cache.removeAll(keepingCapacity: true) }
    cache[text] = image
    return image
  }
}

// MARK: Direct connections

/// List of direct addresses reported by the host and editable custom addresses configured on it.
private struct AddressesPage: View {
  let host: HostModel
  let own: [DirectAddress]
  var editable = false

  @State private var adding = false
  @State private var draftHost = ""
  @State private var draftPort = ""
  @State private var failure: String?

  private var currentOwn: [DirectAddress] {
    host.admin.settings?.remote.direct.addresses ?? own
  }

  var body: some View {
    let status = host.admin.remote
    Form {
      Section {
        if let status, case .listening = status.direct {
          let list = found(status, own: currentOwn)
          if list.isEmpty {
            Text("No private or VPN address found yet.").foregroundStyle(.secondary)
          }
          ForEach(list, id: \.self) { address in
            Text(verbatim: "\(address.host):\(address.port)").font(Typography.mono(14.5, relativeTo: .body))
              .textSelection(.enabled)
          }
        } else {
          Text("Shown once the port is listening.").foregroundStyle(.secondary)
        }
      } header: {
        Text("Found on \(host.displayName)")
      } footer: {
        FormFootnoteMark {
          Text("Private and VPN addresses found on \(host.displayName).")
        }
      }

      Section {
        if currentOwn.isEmpty {
          Text("None configured.").foregroundStyle(.secondary)
        }
        ForEach(currentOwn, id: \.self) { address in
          HStack {
            Text(verbatim: "\(address.host):\(address.port)")
              .font(Typography.mono(14.5, relativeTo: .body))
              .textSelection(.enabled)
            Spacer()
            if editable {
              Button(role: .destructive) {
                remove(address)
              } label: {
                Image(icon: .trash).font(Typography.icon(15)).foregroundStyle(Palette.dangerStrong)
              }
              .buttonStyle(.plain)
              .accessibilityLabel("Remove address")
            }
          }
        }
        if editable {
          Button {
            draftHost = ""
            draftPort = host.admin.settings?.remote.direct.port.map(String.init) ?? ""
            adding = true
          } label: {
            Label("Add an address…", image: .plus)
              .foregroundStyle(Palette.primaryInk)
              .fontWeight(.medium)
          }
          .labelStyle(TintedLabelStyle())
        }
      } header: {
        Text("Your own addresses")
      } footer: {
        FormFootnoteMark {
          Text(
            "Such as a public hostname or IP that forwards to \(host.displayName). Tried before auto-detected addresses."
          )
        }
      }
    }
    .formPage(Text("Addresses devices try"))
    .alert(String(localized: "Add address"), isPresented: $adding) {
      TextField("Host or IP", text: $draftHost)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
      TextField("Port", text: $draftPort).keyboardType(.numberPad)
      Button("Cancel", role: .cancel) {}
      Button("Add") { addAddress() }
    } message: {
      Text("Enter the hostname or IP and TCP port devices should try for \(host.displayName).")
    }
    .failureAlert($failure)
  }

  private func addAddress() {
    let trimmedHost = draftHost.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedHost.isEmpty,
      let port = Int(draftPort.trimmingCharacters(in: .whitespacesAndNewlines)),
      (1...65535).contains(port)
    else {
      failure = String(localized: "Enter a valid host and port (1 – 65535).")
      return
    }
    var next = currentOwn
    let item = DirectAddress(host: trimmedHost, port: port)
    if !next.contains(item) { next.append(item) }
    save(next)
  }

  private func remove(_ item: DirectAddress) {
    let next = currentOwn.filter { $0 != item }
    save(next)
  }

  private func save(_ list: [DirectAddress]) {
    Task {
      do {
        try await host.admin.update(HostSettingsPatch().directAddresses(list))
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}
