import KettuKit
import SwiftUI

/// One computer's page, pushed from anywhere outside the Computers tab: the same page the tab
/// shows under its chips.
struct HostView: View {
  let host: HostModel
  @Environment(AppModel.self) private var app
  @State private var asking: ComputerAsk?

  var body: some View {
    if host.belongsElsewhere(signedIn: app.account.account?.profile.id) {
      HostOtherAccountView(host: host)
    } else {
      Form {
        Section { ComputerStatusRows(host: host, asking: $asking) }
        ComputerSections(host: host, asking: $asking)
      }
      .formPage(Text(verbatim: host.displayName))
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          PopButton {
            host.wholeActions(app: app, ask: { asking = $0 }).map { action in
              .row(action.name, icon: action.icon, danger: action.danger, action: action.run)
            }
          } label: {
            Image(icon: .more)
          }
          .accessibilityLabel("More")
        }
      }
      .refreshable {
        host.admin.read()
        await host.refreshRemoteDesktopStatus()
      }
      .computerAsks($asking)
    }
  }
}

/// The top of a computer's page: how it is reached and how loaded it is, with the big buttons of
/// what this device does on it; or why it cannot be reached, and what to do about that.
struct ComputerStatusRows: View {
  let host: HostModel
  @Binding var asking: ComputerAsk?

  var body: some View {
    if host.wasRemoved {
      ComputerRemovedCard(host: host)
    } else if host.isAway {
      ComputerAwayCard(host: host)
    } else {
      ComputerStatusCard(host: host)
    }
  }
}

extension HostModel {
  /// Offline, as against still connecting: its pages draw what this device saved.
  var isAway: Bool {
    switch state {
    case .hostOffline, .unreachable: !isRestartingForUpdate
    default: false
    }
  }
}

// MARK: - The card at the top

private struct ComputerStatusCard: View {
  let host: HostModel
  @Environment(AppModel.self) private var app

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button {
        app.open(.network)
      } label: {
        line
      }
      .buttonStyle(.plain)
      .accessibilityHint("Opens Network")
      if host.load.offered {
        Button {
          app.open(.hostLoad(host.id))
        } label: {
          ComputerMeters(load: host.load.shownLive?.load)
        }
        .buttonStyle(.plain)
        .padding(.top, 13)
      }
      if host.isMine { ComputerQuickButtons(host: host).padding(.top, 14) }
    }
    .padding(14)
    .hairlineCard(radius: 20)
    .formBareRow()
    .followsLoad(host)
  }

  /// "● Online · Local network ›" and at the end "macOS 27.1 · 86%", which gives way first.
  private var line: some View {
    let battery = host.load.shownLive?.load.battery.flatMap(LoadText.charge)
    let system = host.adminIfCreated?.details.map { SystemText.split($0.system).system } ?? host.info.system
    return ViewThatFits(in: .horizontal) {
      state(end: [system, battery].compactMap(\.self).joined(separator: " · "))
      state(end: battery ?? "")
      state(end: "", wraps: true)
    }
    .font(Typography.scaled(14, relativeTo: .footnote))
    .foregroundStyle(Palette.ink2)
    .contentShape(Rectangle())
  }

  private func state(end: String, wraps: Bool = false) -> some View {
    HStack(spacing: 7) {
      ConnectionMark(signal: host.signal, size: 7)
      Text(verbatim: host.reachSentence(app)).lineLimit(wraps ? 2 : 1)
      Image(icon: .chevronRight).font(Typography.icon(12, .semibold)).foregroundStyle(Palette.faint)
      Spacer(minLength: 8)
      if !end.isEmpty { Text(verbatim: end).foregroundStyle(Palette.ink3).lineLimit(1).monospacedDigit() }
    }
  }
}

extension HostModel {
  /// "Online · Local network", "Online · Official relay · Tokyo", or what the connection is doing.
  func reachSentence(_ app: AppModel) -> String {
    guard signal == .online else {
      if isRestartingForUpdate { return String(localized: "Restarting to install update…") }
      return [signal.name, signalDetail()].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
    return [String(localized: "Online"), reachName(app)].compactMap(\.self).joined(separator: " · ")
  }

  /// "Local network", "Official relay · Tokyo", "relay.example.com"; nil while not connected.
  func reachName(_ app: AppModel) -> String? {
    let main = app.account.services.relay
    let regions = app.account.regionStatus
    func at(_ name: String, _ region: String?) -> String { region.map { "\(name) · \($0)" } ?? name }
    return switch activeRouteInfo.kind {
    case .direct: String(localized: "Local network")
    case .ownRelay(_, let label, _): at(String(localized: "Own relay"), label)
    case .officialRelay(let origin, let region, let names):
      at(
        String(localized: "Official relay"),
        regions.regionLabel(origin, main: main, fallbackRegion: region, fallbackNames: names))
    case .communityRelay(let origin, let region, let names):
      at(
        String(localized: "Community pool"),
        regions.regionLabel(origin, main: main, fallbackRegion: region, fallbackNames: names))
    case .mainRelay: String(localized: "Main relay")
    case .disconnected: nil
    }
  }

  /// "3 ms" to the relay it is reached through, once measured; nil on the local network.
  func reachRoundTrip(_ app: AppModel) -> String? {
    let regions = app.account.regionStatus
    return switch activeRouteInfo.kind {
    case .ownRelay(let origin, _, _): regions.ownRoundTrip(origin)
    case .officialRelay(let origin, _, _), .communityRelay(let origin, _, _), .mainRelay(let origin):
      regions.roundTrip(origin)
    case .direct, .disconnected: nil
    }
  }

  /// The computer's share of its last answer to a ping, "yesterday, 6:12 PM" and so on.
  var lastSeen: String? {
    let since: Date? = if case .hostOffline(let date?) = state { date } else { cachedAt }
    return since.map(Self.seen)
  }
}

/// Processor, memory and free disk side by side, each a figure over its bar.
struct ComputerMeters: View {
  let load: HostLoad?

  var body: some View {
    // In a narrow list the names go over the figures, all three of them together.
    ViewThatFits(in: .horizontal) {
      meters(stacked: false)
      meters(stacked: true)
    }
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isButton)
    .accessibilityHint("Opens Load")
  }

  private func meters(stacked: Bool) -> some View {
    HStack(spacing: 14) {
      meter(
        Text("CPU"), value: load.map { LoadText.percent($0.cpu.percent) }, share: load.map { $0.cpu.percent / 100 },
        level: .ok, stacked: stacked)
      meter(
        Text(LocalizedStringResource("Computer memory", defaultValue: "Memory")),
        value: load.map { LoadText.percent($0.memory.percent) },
        share: load.map { $0.memory.percent / 100 }, level: load?.memory.level ?? .ok, stacked: stacked)
      if load == nil || load?.disk != nil {
        meter(
          Text("Free"), value: load?.disk.map { LoadText.diskBytes($0.free) },
          share: load?.disk.map(\.usedShare), level: load?.disk?.level ?? .ok, stacked: stacked)
      }
    }
  }

  private func meter(_ name: Text, value: String?, share: Double?, level: LoadLevel, stacked: Bool) -> some View {
    VStack(spacing: 5) {
      let figure = Text(verbatim: value ?? "–").fontWeight(.semibold).foregroundStyle(level.ink ?? Palette.ink)
        .monospacedDigit()
      Group {
        if stacked {
          VStack(alignment: .leading, spacing: 1) {
            name.foregroundStyle(Palette.ink3)
            figure
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        } else {
          HStack(spacing: 4) {
            name.foregroundStyle(Palette.ink3).fixedSize()
            Spacer(minLength: 0)
            figure.fixedSize()
          }
        }
      }
      .font(Typography.scaled(12.5, relativeTo: .caption))
      .lineLimit(1)
      LimitBar(share: share ?? 0, fill: level.fill(Palette.limitOk), height: 5)
    }
    .frame(maxWidth: .infinity)
  }
}

/// What this device does on a computer, as big buttons. Screen comes with its plugin and is not
/// there without it; it opens the setup steps until the computer allows it.
private struct ComputerQuickButtons: View {
  let host: HostModel
  @Environment(AppModel.self) private var app
  @Environment(\.dynamicTypeSize) private var type
  @State private var settingUpScreen = false

  private struct Item: Identifiable {
    let id: String
    let name: Text
    let icon: ImageResource
    let open: () -> Void
  }

  var body: some View {
    let items = items
    let across = type.isAccessibilitySize ? 2 : items.count > 4 ? 3 : items.count
    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: across), spacing: 8) {
      ForEach(items) { item in
        Button(action: item.open) {
          VStack(spacing: 5) {
            Image(icon: item.icon).font(Typography.icon(21))
            item.name.font(Typography.scaled(12.5, .medium, relativeTo: .caption)).lineLimit(1).minimumScaleFactor(0.8)
          }
          .foregroundStyle(Palette.ink)
          .padding(.vertical, 6)
          .frame(maxWidth: .infinity, minHeight: 62)
          .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressScale(scale: 0.96))
      }
    }
    .disabled(!host.state.isConnected)
    .opacity(host.state.isConnected ? 1 : 0.42)
    .drawer(isPresented: $settingUpScreen) { ScreenSetupDrawer(host: host) }
  }

  private var items: [Item] {
    var items = [
      Item(id: "terminal", name: Text("Terminal"), icon: .terminal) { app.open(.hostTerminal(host.id)) },
      Item(id: "files", name: Text("Files"), icon: .folder) { app.open(.hostFiles(host.id, path: nil)) },
    ]
    if MobileDevicesModel.of(host).offered != false {
      items.append(Item(id: "devices", name: Text("Devices"), icon: .phone) { app.open(.hostDevices(host.id)) })
    }
    if host.offersScreen {
      items.append(
        Item(id: "screen", name: Text("Screen"), icon: .cursor) {
          if host.remoteDesktopStatus?.isReadyToConnect == true {
            app.remoteDesktop = RemoteDesktopTarget(hostId: host.id)
          } else {
            settingUpScreen = true
          }
        })
    }
    return items
  }
}

/// In place of the status of a computer that is off: since when, why it may be, and trying again.
private struct ComputerAwayCard: View {
  let host: HostModel

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 7) {
        ConnectionMark(signal: host.signal, size: 7)
        Text(verbatim: host.offlineWords)
      }
      .font(Typography.scaled(14, relativeTo: .footnote))
      .foregroundStyle(Palette.ink2)
      Text("It may be asleep, or Tutti is not running there. It comes back here by itself.")
        .font(Typography.scaled(14, relativeTo: .footnote))
        .lineSpacing(3)
        .foregroundStyle(Palette.ink3)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 8)
      Button {
        host.retry()
      } label: {
        Label("Try again", image: .refresh)
      }
      .buttonStyle(.secondary(fill: true))
      .padding(.top, 12)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(14)
    .hairlineCard(radius: 20)
    .formBareRow()
  }
}

extension HostModel {
  /// "Offline since yesterday, 6:12 PM", or only that it is offline.
  var offlineWords: String {
    lastSeen.map { String(localized: "Offline since \($0)") } ?? String(localized: "Offline")
  }
}

/// In place of the status of a computer that turned this device away: pairing again or forgetting it.
private struct ComputerRemovedCard: View {
  let host: HostModel
  @Environment(AppModel.self) private var app

  var body: some View {
    let model = UIDevice.current.model
    VStack(alignment: .leading, spacing: 0) {
      Text("\(host.displayName) removed this \(model)")
        .font(Typography.scaled(17, .semibold, relativeTo: .headline))
        .foregroundStyle(Palette.ink)
      Text("Its sessions were deleted from this \(model). To use \(host.info.name) again, add it again from its code.")
        .font(Typography.scaled(14, relativeTo: .footnote))
        .lineSpacing(3)
        .foregroundStyle(Palette.ink3)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 5)
      HStack(spacing: 8) {
        Button("Remove from list") {
          app.popToRoot()
          app.remove(host)
        }
        .buttonStyle(.secondary(fill: true))
        Button {
          app.pairing = PairingStart()
        } label: {
          Label("Scan again", image: .scan)
        }
        .buttonStyle(.primary(fill: true))
      }
      .padding(.top, 12)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(14)
    .hairlineCard(radius: 20)
    .formBareRow()
  }
}

// MARK: - The groups

/// Everything a computer's page leads to: its agents and models, what agents can use there, and
/// the computer itself. Offline, what this device still holds and what waits for it.
struct ComputerSections: View {
  let host: HostModel
  @Binding var asking: ComputerAsk?
  @Environment(AppModel.self) private var app
  @State private var facts = Facts()
  @State private var showAllBots = false
  @State private var failure: String?

  /// Counts the rows end with that nothing else keeps, for the computer they were read from.
  private struct Facts {
    var hostId: String?
    var workflows: Int?
    var allowed: Int?
    var roles: Int?
  }

  private var online: Bool { host.state.isConnected }
  private var admin: HostAdminModel { host.admin }
  private var model: String { UIDevice.current.model }

  var body: some View {
    Group {
      if host.wasRemoved {
        EmptyView()
      } else if host.isAway {
        away
      } else {
        live
      }
    }
    .task(id: "\(host.id):\(online)") {
      if host.isMine { admin.start() }
      guard online, host.isMine else { return }
      async let screen: Void = host.refreshRemoteDesktopStatus()
      async let devices: Void = MobileDevicesModel.of(host).load()
      await readFacts()
      _ = await (screen, devices)
    }
    .task(id: "\(host.id):\(online):\(admin.details?.storage == true)") {
      if online, host.isMine, admin.storage == nil { await admin.refreshStorage() }
    }
    .failureAlert($failure)
  }

  private func readFacts() async {
    if facts.hostId != host.id { facts = Facts(hostId: host.id) }
    let client = host.client
    async let workflows = try? client.workflows().count
    async let roles = try? client.kettuRoles().count
    async let pages = try? client.artifactConsents().count
    async let devices = try? MobileDevicesModel.of(host).client.allowed().count
    let read = await (workflows, pages, devices, roles)
    guard !Task.isCancelled else { return }
    facts.workflows = read.0
    facts.roles = read.3
    facts.allowed = read.1 == nil && read.2 == nil ? nil : (read.1 ?? 0) + (read.2 ?? 0)
  }

  // MARK: Online

  @ViewBuilder private var live: some View {
    if !online && host.isRestartingForUpdate {
      Section {
        Banner(tone: .blue, icon: .refresh) {
          Text(
            "\(Text("\(host.displayName) is restarting to install an update.").fontWeight(.medium).foregroundStyle(Palette.ink)) This \(model) will reconnect automatically once it finishes."
          )
        }
        .formBareRow()
      }
    }
    if online && host.isMine { HostDiagnosticsBanners(host: host) { failure = $0 } }
    agents
    if host.isMine {
      Group {
        bots
        tools
        computer
      }
      .disabled(!online && !host.isRestartingForUpdate)
    } else {
      Section {
        row("Sessions", .sessions, to: .hostSessions(host.id, filter: .all)) { count(host.visibleSessions.count) }
      }
    }
  }

  @ViewBuilder private var agents: some View {
    let list = host.setUpAgents
    Section {
      ForEach(list.prefix(3)) { ComputerAgentRow(host: host, agent: $0) }
        .disabled(!host.isMine)
      if host.isMine {
        row("All agents", .layers, to: .manage(host.id, .agents)) { count(list.count) }
        row("Model providers", .plug, to: .manage(host.id, .providers)) { count(admin.providers?.count) }
        row("Harnesses", .command, to: .manage(host.id, .harnesses)) {
          let installed = host.harnessStatuses.count { $0.uninstalled != true && $0.canStart }
          if installed > 0 { Text("\(installed) installed") }
        }
        row("New sessions", .newSession, to: .hostSettings(host.id)) {
          if let agent = admin.settings?.general.defaultAgent { Text(verbatim: host.agentName(agent)) }
        }
      }
    } header: {
      Text("Agents and models")
    }
  }

  private var bots: some View {
    Section {
      row("New Bot", .plus, to: .newBot(NewBotRoute(hostId: host.id))) { EmptyView() }
      row("Role templates", .users, to: .manage(host.id, .roles)) { count(facts.roles, zero: false) }
      ForEach(host.bots.prefix(showAllBots ? host.bots.count : 3)) { bot in
        SetLink(.botSettings(BotSettingsRoute(hostId: host.id, botId: bot.id))) {
          SetRow(
            Text(verbatim: bot.name), note: Text(verbatim: "@" + bot.handle),
            lead: .view(
              BotAvatarView(avatar: bot.avatar, size: 24, host: host, botId: bot.id, fallbackName: bot.name))
          ) {}
        }
      }
      if host.bots.count > 3 {
        Button(showAllBots ? "Show fewer" : "Show all Bots") { showAllBots.toggle() }
      }
    } header: {
      SetHead(Text("Bots"), count: host.bots.count)
    }
  }

  private var tools: some View {
    Section {
      row("Memory", .memory, to: .manage(host.id, .memory)) {
        if admin.memoryOn == false { Text("Off") } else { count(admin.memoryEntryCount) }
      }
      row("SSH servers", .server, to: .manage(host.id, .sshServers)) {
        if let vault = admin.sshVault {
          if !vault.enabled {
            Text("Off")
          } else {
            HStack(spacing: 6) {
              if !admin.sshLeases.isEmpty { Pill(Text("\(admin.sshLeases.count) in use"), tone: .blue) }
              count(vault.activeServers.count)
            }
          }
        }
      }
      row("Commands", .command, to: .manage(host.id, .commands)) {}
      row("Workflows", .workflow, to: .marketplace(hostId: host.id, tab: .workflows)) { count(facts.workflows) }
      row("Permissions", .shield, to: .manage(host.id, .permissions)) {
        if let allowed = facts.allowed, allowed > 0 { Text("\(allowed) always allowed") }
      }
      row("Developer tools", .branch, to: .manage(host.id, .developerTools)) { Text("Git, shell") }
    } header: {
      Text("What agents can use")
    }
  }

  private var computer: some View {
    Section {
      row("Remote control", .devices, to: .manage(host.id, .remote)) {
        if let devices = admin.remote?.devices.count { Text("^[\(devices) device](inflect: true)") }
      }
      row("Storage", .database, to: .manage(host.id, .storage)) {
        if let bytes = admin.storage?.totalBytes { Text(verbatim: LoadText.diskBytes(bytes)) }
      }
      if admin.supportsConfigSync || admin.syncState != nil {
        row("Cloud sync", .cloud, to: .manage(host.id, .cloudSync)) { syncValue }
      }
      row("Updates", .download, to: .updates) {
        if let badge = host.updateBadge, !host.updateReady {
          Pill(badge.title, tone: badge.tone)
        } else if host.pendingUpdates > 0 {
          Pill(Text(host.pendingUpdates, format: .number), tone: .blue)
        }
      }
      row("Advanced", .wrench, to: .manage(host.id, .advanced)) { Text("Proxy, logs") }
    } header: {
      Text("This computer")
    }
  }

  @ViewBuilder private var syncValue: some View {
    if let sync = admin.syncState {
      let pending = sync.pendingAttentionCount
      if pending > 0 {
        Pill(Text("\(pending) pending"), tone: .fox)
      } else if !sync.keyInitialized {
        Text("Not set up")
      } else if !sync.enabled {
        Text("Off")
      } else if sync.status == "error" {
        Pill("Error", tone: .bad)
      } else {
        HStack(spacing: 6) {
          Circle().fill(Palette.online).frame(width: 7, height: 7)
          Text(sync.status == "syncing" ? "Syncing" : "Up to date")
        }
      }
    }
  }

  // MARK: Offline

  @ViewBuilder private var away: some View {
    Section {
      RouteRow(route: .hostSessions(host.id, filter: .all)) {
        LabeledContent {
          count(host.visibleSessions.count)
        } label: {
          TwoLineLabel(
            title: Text("Saved sessions"), note: Text("Read them; new messages wait until it is back"), icon: .sessions)
        }
      }
    } header: {
      Text("Still here on this \(model)")
    }
    if host.isMine {
      Section {
        Group {
          LabeledContent {
            count(host.setUpAgents.count)
          } label: {
            Label("Agents", image: .layers)
          }
          Label("SSH servers", image: .server)
          Label("Remote control", image: .devices)
        }
        .opacity(0.5)
        .accessibilityHint("Waits for the computer")
      } header: {
        Text("When it is back")
      }
    }
    Section {
      Button(role: .destructive) {
        asking = ComputerAsk(host: host, kind: .remove)
      } label: {
        Label("Remove from this \(model)…", image: .unlink)
      }
      .labelStyle(DangerLabelStyle())
    }
  }

  // MARK: Rows

  private func row<Value: View>(
    _ title: LocalizedStringKey, _ icon: ImageResource, to route: AppRoute, @ViewBuilder value: () -> Value
  ) -> some View {
    RouteRow(route: route) {
      LabeledContent {
        value().monospacedDigit()
      } label: {
        Label(title, image: icon).lineLimit(1)
      }
    }
  }

  @ViewBuilder private func count(_ value: Int?, zero: Bool = true) -> some View {
    if let value, zero || value > 0 { Text(value, format: .number).monospacedDigit() }
  }
}

/// An agent on its computer's page: its plan, whether it is the one new sessions start with, and
/// how much of its tightest limit is used; Sign in while it has no account.
private struct ComputerAgentRow: View {
  let host: HostModel
  let agent: AgentStatus
  @Environment(AppModel.self) private var app
  @AppStorage(PlanLimitDisplayMode.storageKey) private var displayMode = PlanLimitDisplayMode.used

  var body: some View {
    let signIn = host.requiresOfficialSignIn(agent)
    let route = AppRoute.manage(host.id, .agent(agent.id))
    RouteRow(route: route, chevron: !signIn) { row(signIn: signIn) }
  }

  private func row(signIn: Bool) -> some View {
    HStack(spacing: 12) {
      AgentMark(agent.id, size: 22).frame(width: 22)
        .agentDot(host.agentColor(agent), size: 9)
        .opacity(agent.isOff ? 0.45 : 1)
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: agent.name).foregroundStyle(agent.isOff ? Palette.faint : Palette.ink).lineLimit(1)
        if let second = second(signIn: signIn) {
          Text(verbatim: second).font(Typography.facts).foregroundStyle(Palette.ink3).lineLimit(1)
        }
      }
      .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] - 2 }
      Spacer(minLength: 8)
      if signIn {
        Button("Sign in") { app.open(.manage(host.id, .agent(agent.id))) }.buttonStyle(.primary(.small))
      } else if !agent.isOff {
        usage
      }
    }
  }

  private func second(signIn: Bool) -> String? {
    if signIn { return String(localized: "Not signed in") }
    if agent.isOff { return String(localized: "Turned off") }
    let bound = host.boundProviders(for: agent.id)
    let plan =
      agent.account?.plan ?? agent.account?.email ?? agent.accountLines.first
      ?? (bound.isEmpty ? agent.providerLine : bound.map(\.provider.name).joined(separator: " · "))
    let isDefault = host.adminIfCreated?.settings?.general.defaultAgent == agent.id
    let parts = [plan, isDefault ? String(localized: "Default") : nil].compactMap(\.self)
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }

  private var usage: some View {
    TimelineView(.periodic(from: .now, by: 60)) { context in
      if let window = host.planLimits(of: agent).tightest(now: context.date.timeIntervalSince1970 * 1000) {
        ComputerLimitFigure(window: window, mode: displayMode)
      } else if let balance = agent.balances?.first ?? agent.balance {
        Text(balance.amount, format: .currency(code: balance.currency))
          .font(Typography.scaled(15, relativeTo: .subheadline)).foregroundStyle(Palette.ink2).monospacedDigit()
      }
    }
  }
}

/// A limit at a row's end: its short bar and how much of it is used.
struct ComputerLimitFigure: View {
  let window: CardWindow
  let mode: PlanLimitDisplayMode

  var body: some View {
    HStack(spacing: 6) {
      LimitBar(share: window.shownShare(in: mode), level: window.level, height: 5).frame(width: 40)
      Text(verbatim: window.formattedPercent(in: mode))
        .font(Typography.scaled(15, relativeTo: .subheadline)).foregroundStyle(Palette.ink2).monospacedDigit()
    }
    .fixedSize()
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(
      Text(
        verbatim: mode.accessibilityLabel(
          windowName: window.limit.windowName, percent: window.shownPercent(in: mode))))
  }
}
