import KettuKit
import SwiftUI

/// What agents may do on a computer: how strictly they ask, what was always allowed and can be
/// taken back, and what macOS itself lets Kettu do.
struct PermissionsPage: View {
  let host: HostModel
  @Environment(AppModel.self) private var app
  @State private var devices: Int?
  @State private var pages: Int?
  @State private var failure: String?

  private var admin: HostAdminModel { host.admin }
  private var hostOS: DevicePlatform.HostOS? {
    DevicePlatform.hostOS(admin.details?.system ?? host.info.system ?? "")
  }

  var body: some View {
    Form {
      if let settings = admin.settings {
        agents(settings)
        always(settings)
        system
      } else {
        Section { LoadingRow(host: host) }
      }
    }
    .disabled(admin.settings != nil && !host.state.isConnected)
    .formPage(Text("Permissions"), computer: host)
    .failureAlert($failure)
    .refreshable {
      await admin.refreshComputerUse()
      await count()
    }
    .task(id: host.state.isConnected) {
      admin.start()
      guard host.state.isConnected else { return }
      await admin.refreshComputerStatus()
      await count()
    }
  }

  private var isMac: Bool { hostOS == .macOS }

  // MARK: Agents

  private func agents(_ settings: HostSettings) -> some View {
    Section {
      if let strict = settings.general.strictPermissions {
        SetSwitch(
          Text("Strict permissions"), note: Text("Ask before anything that isn't only reading"),
          on: bind(strict) { .init().strictPermissions($0) })
      }
      SetSwitch(
        Text("Computer use"), note: computerUse,
        on: bind(settings.effectiveComputerUse.enabled) { .init().computerUse($0) }
      )
      .disabled(admin.computerUseSupport != .supported)
      if let passwords = settings.general.agentPasswords {
        SetSwitch(
          Text("Let agents type passwords"), note: Text("Each time still asks you"),
          on: bind(passwords) { .init().agentPasswords($0) })
      }
    } header: {
      Text("Agents")
    }
  }

  private var computerUse: Text {
    switch admin.computerUseSupport {
    case .unsupported: Text("Needs Tutti's desktop app on \(host.displayName)")
    case .older: Text("Needs a newer Tutti on \(host.displayName)")
    case .loading, .supported:
      isMac
        ? Text("Agents see and use the apps on this Mac") : Text("Agents see and use the apps on this computer")
    }
  }

  private func bind(_ value: Bool, _ patch: @escaping (Bool) -> HostSettingsPatch) -> Binding<Bool> {
    Binding(
      get: { value },
      set: { on in
        Task {
          do { try await admin.update(patch(on)) } catch { failure = error.localizedDescription }
        }
      })
  }

  // MARK: Always allowed

  private func always(_ settings: HostSettings) -> some View {
    Section {
      if admin.computerUseSupport == .supported {
        link(.apps, count: settings.effectiveComputerUse.allowedApps.count) { AllowedAppsPage(host: host) }
      }
      link(.phone, count: devices) { AllowedDevicesPage(host: host) }
      link(.artifacts, count: pages) { PagePermissionsPage(host: host) }
      link(.bot, count: host.bots.reduce(0) { $0 + $1.effectiveGrants.count(where: \.isMcpToolGrant) }) {
        AllowedBotToolsPage(host: host)
      }
    } header: {
      Text("Always allow")
    } footer: {
      FormFootnoteMark {
        Text("Things you answered “Always allow” to. Take one back and the agent asks again.")
      }
    }
  }

  private enum Kind {
    case apps, phone, artifacts, bot

    var title: Text {
      switch self {
      case .apps: Text("Apps")
      case .phone: Text("Simulators and devices")
      case .artifacts: Text("Artifact pages")
      case .bot: Text("MCP tools for Bots")
      }
    }

    var icon: ImageResource {
      switch self {
      case .apps: .apps
      case .phone: .phone
      case .artifacts: .artifacts
      case .bot: .bot
      }
    }
  }

  private func link<Page: View>(_ kind: Kind, count: Int?, @ViewBuilder page: @escaping () -> Page) -> some View {
    SetPush(page) {
      SetRow(
        kind.title, lead: .icon(kind.icon),
        value: count.map { $0 == 0 ? Text("None") : Text($0, format: .number) })
    }
  }

  private func count() async {
    async let allowed = try? MobileDevicesModel.of(host).client.allowed()
    async let consents = try? host.client.artifactConsents()
    devices = await allowed?.count
    pages = await consents?.count
  }

  // MARK: The system's own

  @ViewBuilder private var system: some View {
    if isMac, let status = admin.computerStatus {
      Section {
        if let full = status.fullDiskAccess {
          grant(Text("Full Disk Access"), icon: .database, on: full)
        }
        if let accessibility = status.accessibility, accessibility != .unknown {
          grant(Text("Accessibility"), icon: .cursor, on: accessibility == .granted)
        }
        if let recording = status.screenRecording, recording != .unknown {
          grant(Text("Screen Recording"), icon: .eye, on: recording == .granted)
        }
      } header: {
        Text("macOS itself")
      } footer: {
        FormFootnoteMark {
          screen
            ? Text("Only the Mac can change these. Tap one to open its screen.")
            : Text("Only the Mac can change these.")
        }
      }
    }
  }

  /// The Mac's screen can be used from here, where System Settings changes them.
  private var screen: Bool {
    host.state.isConnected && host.info.sharedBy == nil && host.remoteDesktopStatus?.isReadyToConnect == true
  }

  @ViewBuilder private func grant(_ title: Text, icon: ImageResource, on: Bool) -> some View {
    let row = SetRow(title, lead: .icon(icon)) {
      if on { SetValue(text: Text("On")) } else { Pill("Off", tone: .warn) }
    }
    if screen {
      SetAction {
        app.remoteDesktop = RemoteDesktopTarget(hostId: host.id)
      } row: {
        row
      }
    } else {
      row
    }
  }
}

// MARK: Always allowed

/// A list of what was always allowed, each with Take back, under one plain line.
private struct AllowedList<Item: Identifiable, Extra: View>: View {
  let title: Text
  let host: HostModel
  let lead: Text
  let none: Text
  /// Nil until the computer has answered.
  let items: [Item]?
  let row: (Item) -> SetRow<EmptyView>
  let takeBack: (Item) async throws -> Void
  @ViewBuilder let extra: Extra
  @State private var taking: Set<Item.ID> = []
  @State private var failure: String?

  var body: some View {
    Form {
      Section { SetLeadText(text: lead) }
      Section {
        if let items {
          if items.isEmpty { SetRow(none).foregroundStyle(Palette.ink3) }
          ForEach(items) { item in
            HStack(spacing: 12) {
              row(item)
              Button("Take back") { take(item) }
                .buttonStyle(.secondary(.small))
                .fixedSize()
                .disabled(taking.contains(item.id) || !host.state.isConnected)
            }
          }
        } else {
          LoadingRow(host: host)
        }
      }
      extra
    }
    .formPage(title, subtitle: Text("Always allowed on \(host.displayName)"))
    .failureAlert($failure)
  }

  private func take(_ item: Item) {
    taking.insert(item.id)
    Task {
      defer { taking.remove(item.id) }
      do { try await takeBack(item) } catch { failure = error.localizedDescription }
    }
  }
}

/// The desktop apps agents use without asking, and how using them stops.
struct AllowedAppsPage: View {
  let host: HostModel
  @State private var failure: String?

  private var admin: HostAdminModel { host.admin }

  var body: some View {
    let use = admin.settings?.effectiveComputerUse
    AllowedList(
      title: Text("Apps"), host: host, lead: Text("Apps agents see and use without asking."),
      none: Text("No app is always allowed"), items: use?.allowedApps,
      row: { app in
        SetRow(
          Text(verbatim: app.name.isEmpty ? app.id : app.name), note: Text(verbatim: app.id), lead: .icon(.browser)
        ) {}
      },
      takeBack: { app in
        let left = (admin.settings?.effectiveComputerUse.allowedApps ?? []).filter { $0.id != app.id }
        try await admin.update(HostSettingsPatch().computerApps(left))
      }
    ) {
      if let use {
        let system = DevicePlatform.hostOS(admin.details?.system ?? host.info.system ?? "")
        Section {
          SetSwitch(
            Text("Pause when you use the same app"), note: Text("Your click takes it over; Hand back lets it go on"),
            on: Binding(
              get: { use.pauseOnUse },
              set: { on in
                Task {
                  do { try await admin.update(HostSettingsPatch().computerPauseOnUse(on)) } catch {
                    failure = error.localizedDescription
                  }
                }
              }))
          SetRow(
            Text("Stop from anywhere"), note: Text("Pressed on \(host.displayName)"),
            value: Text(verbatim: ComputerUseShortcut.displayText(for: use.stopShortcut, os: system)))
        } header: {
          Text("While an agent uses one")
        } footer: {
          FormFootnoteMark {
            if let line { Text(verbatim: line) }
            Text("Password managers, terminals, system settings, browsers and Tutti itself are never used.")
          }
        }
        .failureAlert($failure)
      }
    }
    .task(id: host.state.isConnected) {
      admin.start()
      guard host.state.isConnected else { return }
      await admin.refreshComputerStatus()
    }
  }

  /// What this computer's system allows; nil on a Mac, whose permissions have their own rows.
  private var line: String? {
    guard let status = admin.computerStatus else { return nil }
    if !status.driver { return String(localized: "This build of Tutti can't use the computer.") }
    let system = DevicePlatform.hostOS(admin.details?.system ?? host.info.system ?? "")
    switch ComputerUsePlatformDisplay.resolve(hostOS: system, status: status) {
    case .windows: return String(localized: "Apps run as administrator can't be used.")
    case .linux(.x11): return nil
    case .linux(.waylandGNOME):
      return String(localized: "On Wayland, screenshots ask first, and typing needs the GNOME helper.")
    case .linux(.waylandKDE): return String(localized: "On this desktop, apps can be read but not used yet.")
    case .linux(.waylandOther): return String(localized: "On Wayland, screenshots ask first, and some input may fail.")
    case .linux(.none): return String(localized: "No desktop was found for Tutti.")
    case .macOSPermissions, .none: return nil
    }
  }
}

/// The phones and simulators agents use without asking.
struct AllowedDevicesPage: View {
  let host: HostModel
  @State private var ids: [String]?
  @State private var failure: String?
  @State private var watch = UUID()

  private struct Item: Identifiable { let id: String }

  private var devices: MobileDevicesModel { .of(host) }

  var body: some View {
    AllowedList(
      title: Text("Simulators and devices"), host: host, lead: Text("Phones and simulators agents use without asking."),
      none: Text("No device is always allowed"), items: ids.map { $0.map(Item.init) },
      row: { item in
        let device = devices.devices.first { $0.id == item.id }
        return SetRow(
          Text(verbatim: device?.name ?? item.id),
          note: device.map { Text(verbatim: $0.detail) } ?? Text("Not on this computer now"),
          lead: .icon(device?.icon ?? .phone)
        ) {}
      },
      takeBack: { item in
        try await devices.client.forget(item.id)
        withAnimation(.snappy) { ids?.removeAll { $0 == item.id } }
      }
    ) {}
    .failureAlert($failure, title: "Couldn't read the devices")
    .onAppear { host.deviceListWatcher.retain(watch) }
    .onDisappear { host.deviceListWatcher.release(watch) }
    .task(id: host.state.isConnected) {
      guard host.state.isConnected else { return }
      async let list: Void = devices.load()
      do {
        ids = try await devices.client.allowed()
      } catch is CancellationError {
        return
      } catch {
        ids = ids ?? []
        failure = error.localizedDescription
      }
      await list
    }
  }
}

/// The artifacts whose pages read project files or ask an agent without asking.
struct PagePermissionsPage: View {
  let host: HostModel
  @State private var consents: [ArtifactConsent]?
  @State private var kinds: [String: ArtifactKind] = [:]
  @State private var failure: String?

  private struct Item: Identifiable {
    let consent: ArtifactConsent
    var id: String { consent.artifactId }
  }

  var body: some View {
    AllowedList(
      title: Text("Artifact pages"), host: host,
      lead: Text("Pages that read project files or ask your agent without asking."),
      none: Text("No page is always allowed"), items: consents.map { $0.map(Item.init) },
      row: { item in
        SetRow(
          Text(verbatim: item.consent.title), note: Text(verbatim: facts(item.consent)),
          lead: .icon(kinds[item.id]?.symbol ?? .artifacts)
        ) {}
      },
      takeBack: { item in
        try await host.client.revokeConsent(item.id)
        withAnimation(.snappy) { consents?.removeAll { $0.artifactId == item.id } }
      }
    ) {}
    .failureAlert($failure, title: "Couldn't read the permissions")
    .task(id: host.state.isConnected) { await follow() }
  }

  /// "Read files · Ask Claude Code · kettu".
  private func facts(_ consent: ArtifactConsent) -> String {
    let allowed = consent.capabilities.compactMap { capability in
      switch capability {
      case .files: String(localized: "Read files")
      case .sample: String(localized: "Ask \(consent.agent ?? String(localized: "your agent"))")
      case .other: nil
      }
    }
    return (allowed + (consent.project.isEmpty ? [] : [host.projectName(consent.project)])).joined(separator: " · ")
  }

  private func follow() async {
    guard host.state.isConnected else { return }
    await read()
    if let list = try? await host.client.artifacts() {
      kinds = Dictionary(list.map { ($0.id, $0.kind) }, uniquingKeysWith: { first, _ in first })
    }
    for await event in host.events() where event["type"]?.stringValue == "artifacts.consentsChanged" { await read() }
  }

  private func read() async {
    do {
      consents = try await host.client.artifactConsents()
    } catch is CancellationError {
      return
    } catch {
      if consents == nil {
        consents = []
        failure = error.localizedDescription
      }
    }
  }
}

/// The MCP tools each Bot runs without asking.
struct AllowedBotToolsPage: View {
  let host: HostModel

  private struct Item: Identifiable {
    let bot: BotView
    let grant: BotGrant
    let server: String
    let tool: String
    let since: Int64?
    var id: String { "\(bot.id) \(grant.id)" }
  }

  private var items: [Item] {
    host.bots.flatMap { bot in
      bot.effectiveGrants.compactMap { grant in
        guard case .mcpTool(let server, let tool, let since) = grant else { return nil }
        return Item(bot: bot, grant: grant, server: server, tool: tool, since: since)
      }
    }
  }

  var body: some View {
    AllowedList(
      title: Text("MCP tools for Bots"), host: host, lead: Text("MCP tools a Bot runs without asking."),
      none: Text("No tool is always allowed"), items: items,
      row: { item in
        let day = item.since.map {
          Date(timeIntervalSince1970: Double($0) / 1000).formatted(.dateTime.month(.abbreviated).day())
        }
        return SetRow(
          Text(verbatim: item.tool),
          note: day.map { Text("\(item.bot.name) · \(item.server) · since \($0)") }
            ?? Text(verbatim: "\(item.bot.name) · \(item.server)"),
          lead: .view(
            BotAvatarView(
              avatar: item.bot.avatar, size: 24, host: host, botId: item.bot.id, fallbackName: item.bot.name))
        ) {}
      },
      takeBack: { item in
        try await host.editBotInTurn(item.bot.id) {
          BotChanges(grants: $0.effectiveGrants.filter { $0.id != item.grant.id })
        }
      }
    ) {}
  }
}
