import KettuKit
import SwiftUI

/// One computer's page: its head with how it is reached and its sessions, what this device is on
/// it, its agents with a switch each, its projects, what the owner manages there, and unpairing.
/// An offline computer's page draws from what this device saved, with what waits for it.
struct HostView: View {
  let host: HostModel
  @Environment(AppModel.self) private var app

  var body: some View {
    if host.wasRemoved {
      HostRemovedView(host: host)
    } else if host.belongsElsewhere(signedIn: app.account.account?.profile.id) {
      HostOtherAccountView(host: host)
    } else {
      HostPageContent(host: host)
    }
  }
}

private struct HostPageContent: View {
  let host: HostModel
  @Environment(AppModel.self) private var app
  @State private var confirmRemove = false
  @State private var renaming = false
  @State private var today: UsageTotal?
  @State private var routines: [Routine]?
  @State private var failure: String?
  @State private var openingFolder = false
  @State private var iconPickerProject: Project?
  /// Each project folder's repository as read once, for its row's branch.
  @State private var folders: [String: GitStatus] = [:]

  private var online: Bool { host.state.isConnected }
  /// Offline, as against still connecting: the page is drawn from this device's copy.
  private var away: Bool {
    switch host.state {
    case .hostOffline, .unreachable: true
    default: false
    }
  }
  private var isOwner: Bool { host.info.sharedBy == nil }
  private var admin: HostAdminModel { host.admin }
  private var model: String { UIDevice.current.model }

  var body: some View {
    Form {
      hero
      if away { offline } else { live }
      Section {
        DestructiveRow(title: Text("Remove from this \(model)")) { confirmRemove = true }
      } footer: {
        FormFootnoteMark {
          Group {
            if away {
              Text("\(host.displayName) turns this \(model) away the next time it connects.")
            } else {
              Text("Its saved copy here goes too. Sessions and settings on \(host.displayName) stay.")
            }
          }
          .frame(maxWidth: .infinity)
          .multilineTextAlignment(.center)
        }
      }
    }
    .heroPage(density: .compact, wideIcons: true)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) { moreMenu }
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
    .sheet(item: $iconPickerProject) { project in
      ProjectIconPickerSheet(host: host, project: project)
    }
    .alert(Text("Remove \(host.displayName) from this \(model)?"), isPresented: $confirmRemove) {
      Button("Cancel", role: .cancel) {}
      Button("Remove", role: .destructive) { remove() }
    } message: {
      Text(
        "Its sessions and copies leave this \(model), and \(host.displayName) turns it away the next time it connects. Sessions keep running there; you can pair again any time."
      )
    }
    .failureAlert($failure)
    .task(id: online) {
      if isOwner { admin.start() }
      guard online else { return }
      async let rdRefresh: Void = host.refreshRemoteDesktopStatus()
      await readSummaries()
      await rdRefresh
    }
    .task(id: online ? host.projects.filter { !$0.missing }.map(\.path) : []) { await readFolders() }
  }

  // MARK: The head

  @ViewBuilder private var hero: some View {
    Section {
      PageHero(title: Text(verbatim: host.displayName), line: stateLine, quiet: quietLine, dim: away) {
        HostIcon(host.info, size: 30).foregroundStyle(Palette.ink)
      }
      if !away {
        let counts = host.homeCounts
        FigureStrip(figures: [
          .init(
            value: counts.running, label: Text("Running"),
            mark: counts.running > 0 ? AnyView(DotMatrix(size: 10).foregroundStyle(Palette.fox)) : nil
          ) { app.open(.hostSessions(host.id, filter: .running)) },
          .init(
            value: counts.needs, label: Text("Needs you"), attention: true, mark: AnyView(WaitDot(size: 7, still: true))
          ) { app.open(.hostSessions(host.id, filter: .waiting)) },
          .init(value: host.visibleSessions.count, label: Text("All")) {
            app.open(.hostSessions(host.id, filter: .all))
          },
        ])
        .padding(.top, 12)
      }
    }
  }

  /// "● Online · Local network", "● Online · Official relay · Shanghai", or "○ Offline · last seen yesterday, 18:20".
  private var stateLine: Text {
    let signal = host.signal
    let main = app.account.services.relay
    let mark = Text(Image(systemName: signal == .offline ? "circle" : "circle.fill"))
      .font(.system(size: 8))
      .foregroundStyle(signal.color)
    let words: String =
      switch signal {
      case .online:
        switch host.activeRouteInfo.kind {
        case .direct:
          String(localized: "Online · Local network")
        case .ownRelay(_, let label, _):
          String(localized: "Online · Own relay · \(label)")
        case .officialRelay(let origin, let region, let regionNames):
          if let label = app.account.regionStatus.regionLabel(
            origin, main: main, fallbackRegion: region, fallbackNames: regionNames)
          {
            String(localized: "Online · Official relay · \(label)")
          } else {
            String(localized: "Online · Official relay")
          }
        case .communityRelay(let origin, let region, let regionNames):
          if let label = app.account.regionStatus.regionLabel(
            origin, main: main, fallbackRegion: region, fallbackNames: regionNames)
          {
            String(localized: "Online · Community pool · \(label)")
          } else {
            String(localized: "Online · Community pool")
          }
        case .mainRelay:
          String(localized: "Online · Main relay")
        case .disconnected:
          String(localized: "Online")
        }
      case .offline:
        host.signalDetail().map { String(localized: "Offline · \($0)") } ?? String(localized: "Offline")
      default:
        [signal.name, host.signalDetail()].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
      }
    return Text("\(mark)  \(Text(verbatim: words))")
  }

  /// "macOS 27.1 · Tutti 0.1.15", led by when this device saved it while offline.
  private var quietLine: Text? {
    var parts: [String] = []
    if away, let saved = host.cachedAt {
      parts.append(String(localized: "Cached \(saved.formatted(date: .omitted, time: .shortened))"))
    }
    if let system { parts.append(system) }
    if let version = admin.details?.version ?? host.info.version { parts.append("Kettu \(version)") }
    return parts.isEmpty ? nil : Text(verbatim: parts.joined(separator: " · "))
  }

  /// The system and its version as the host reports it, without the architecture.
  private var system: String? {
    admin.details.map { SystemText.split($0.system).system } ?? host.info.system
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
    if online && isOwner {
      HostDiagnosticsBanners(host: host) { failure = $0 }
    }
    load
    agents
    projects
    if isOwner { onThisComputer }
    manage
    relayPreferenceSection
    connectionSection
    if host.remote != nil { thisDevice(enabled: true) }
  }

  private enum RouteOverrideBucket: Hashable, CaseIterable {
    case follow, auto, prefer
  }

  private var routeOverrideBucket: RouteOverrideBucket {
    switch host.relayRoutePreference {
    case .follow: .follow
    case .auto: .auto
    case .preferOfficial, .preferCommunity, .preferOwn, .own, .official: .prefer
    }
  }

  private var preferOptions: [(preference: RelayRoutePreference, title: String, badge: String?, tone: Tone)] {
    var options: [(RelayRoutePreference, String, String?, Tone)] = []
    let slots = host.relayChain.slots
    for slot in slots {
      switch slot.kind {
      case .official:
        options.append((.preferOfficial, String(localized: "Official Relay"), String(localized: "Pro"), .fox))
      case .community:
        options.append(
          (.preferCommunity, String(localized: "Community Sponsored Pool"), String(localized: "Free"), .ok))
      case .own:
        if let origin = slot.origin {
          let label = slot.ownLabel ?? OwnRelay.name(origin)
          options.append((.preferOwn(origin: origin), label, String(localized: "Self-hosted"), .blue))
        }
      }
    }
    if options.isEmpty {
      if host.usesKettuRelay {
        options.append((.preferOfficial, String(localized: "Official Relay"), String(localized: "Pro"), .fox))
        options.append(
          (.preferCommunity, String(localized: "Community Sponsored Pool"), String(localized: "Free"), .ok))
      }
      for ep in host.ownRelayEndpoints {
        options.append(
          (.preferOwn(origin: ep.url), ep.name ?? OwnRelay.name(ep.url), String(localized: "Self-hosted"), .blue))
      }
    }
    return options
  }

  private var normalizedSelectedPrefer: RelayRoutePreference? {
    switch host.relayRoutePreference {
    case .preferOfficial, .preferCommunity, .preferOwn:
      return host.relayRoutePreference
    case .own:
      return host.ownRelayEndpoints.first.map { .preferOwn(origin: $0.url) }
    case .official:
      return preferOptions.first(where: { $0.preference == .preferOfficial || $0.preference == .preferCommunity })?
        .preference
    case .follow, .auto:
      return nil
    }
  }

  /// Per-host relay route override (`Follow host`, `Auto`, or `Prefer <tier/relay>`).
  @ViewBuilder private var relayPreferenceSection: some View {
    if host.hasMultipleRelays {
      Section {
        VStack(alignment: .leading, spacing: 10) {
          Segmented(
            selection: Binding(
              get: { routeOverrideBucket },
              set: { bucket in
                switch bucket {
                case .follow:
                  host.setRelayRoutePreference(.follow)
                case .auto:
                  host.setRelayRoutePreference(.auto)
                case .prefer:
                  if let first = normalizedSelectedPrefer ?? preferOptions.first?.preference {
                    host.setRelayRoutePreference(first)
                  }
                }
              }
            ),
            options: RouteOverrideBucket.allCases,
            large: true
          ) { option in
            switch option {
            case .follow: Text("Follow host")
            case .auto: Text("Auto")
            case .prefer: Text("Prefer")
            }
          }
          .accessibilityLabel(Text("Relay route override"))

          relayPreferenceDescription
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)

        if routeOverrideBucket == .prefer {
          let current = normalizedSelectedPrefer
          ForEach(Array(preferOptions.enumerated()), id: \.offset) { _, option in
            let selected = current == option.preference
            Button {
              host.setRelayRoutePreference(option.preference)
            } label: {
              HStack(spacing: 10) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                  .font(Typography.icon(17, selected ? .semibold : .regular))
                  .foregroundStyle(selected ? Palette.control : Palette.ink3)
                Text(verbatim: option.title)
                  .foregroundStyle(Palette.ink)
                  .lineLimit(1)
                Spacer(minLength: 6)
                if let badge = option.badge {
                  Pill(Text(verbatim: badge), tone: option.tone)
                }
              }
              .contentShape(Rectangle())
            }
            .accessibilityAddTraits(selected ? .isSelected : [])
          }
        }
      } header: {
        Text("Relay route override")
      }
    }
  }

  private var relayPreferenceDescription: Text {
    switch host.relayRoutePreference {
    case .follow:
      return Text(
        "Follows \(host.displayName)'s configured routing mode and failover order. Local network always comes first.")
    case .auto:
      return Text(
        "Local network comes first; otherwise picks the fastest healthy relay across all enabled tiers on this \(model)."
      )
    case .preferOfficial:
      return Text("Prefers Official Relay (Pro) on this \(model) and falls back automatically if unavailable.")
    case .preferCommunity:
      return Text("Prefers Community Sponsored Pool on this \(model) and falls back automatically if unavailable.")
    case .preferOwn(let origin):
      let label =
        host.ownRelayEndpoints.first(where: { $0.url == origin })?.name ?? OwnRelay.name(origin)
      return Text("Prefers \(label) on this \(model) and falls back automatically if unavailable.")
    case .own:
      return Text("Prefers \(host.displayName)'s own relay and falls back automatically if unavailable.")
    case .official:
      return Text("Prefers Kettu cloud relays on this \(model) and follows your global region selection.")
    }
  }

  /// Connection details for a remote host: active route + tier badge, failover indicator,
  /// routing chain preview, Remote Desktop data path, direct address, and account note.
  @ViewBuilder private var connectionSection: some View {
    if host.remote != nil || host.ownRelayName != nil {
      let active = host.activeRouteInfo
      Section {
        LabeledContent {
          HStack(spacing: 6) {
            Text(verbatim: currentRouteDetail)
              .lineLimit(1)
              .truncationMode(.middle)
            if let badge = activeRouteTierBadge(active) {
              Pill(Text(verbatim: badge.text), tone: badge.tone)
            }
          }
        } label: {
          Text("Current route")
        }

        if active.isFailover, let primary = active.primarySlot {
          Banner(tone: .warn, icon: .alert) {
            Text(
              "Running on backup route because #1 \(slotDisplayName(primary)) is unavailable. Automatically returns after 60s once recovered."
            )
          }
          .formBareRow()
        }

        let chain = host.relayChain
        if !chain.slots.isEmpty {
          LabeledContent {
            Text(verbatim: formattedRelayChain(mode: chain.mode, slots: chain.slots))
              .font(Typography.facts)
              .foregroundStyle(Palette.ink2)
              .multilineTextAlignment(.trailing)
              .lineLimit(2)
          } label: {
            Text(chain.mode == .priority ? "Failover chain" : "Enabled relays")
          }
        }

        LabeledContent {
          Text(verbatim: remoteDesktopPathSummary)
            .font(Typography.facts)
            .foregroundStyle(Palette.ink2)
            .multilineTextAlignment(.trailing)
            .lineLimit(2)
        } label: {
          Text("Remote Desktop path")
        }

        if let directAddress = shownDirectAddress {
          LabeledContent {
            Text(verbatim: "\(directAddress.host):\(directAddress.port)")
              .font(Typography.mono(13.5, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink2)
              .lineLimit(1)
              .textSelection(.enabled)
          } label: {
            Text("Direct address")
          }
        }
        if host.ownRelayName != nil && !host.usesKettuRelay {
          LabeledContent {
            Text("Not needed")
          } label: {
            Text("Tutti account")
          }
        }
      } header: {
        Text("Connection")
      } footer: {
        FormFootnoteMark {
          Text("On the local network this \(model) switches to a direct connection by itself.")
        }
      }
    }
  }

  private func activeRouteTierBadge(_ info: RelayUIModel.HostActiveRoute) -> (text: String, tone: Tone)? {
    guard host.state.isConnected else { return nil }
    switch info.kind {
    case .direct: return (String(localized: "Direct"), .ok)
    case .ownRelay: return (String(localized: "Self-hosted"), .blue)
    case .officialRelay: return (String(localized: "Pro"), .fox)
    case .communityRelay: return (String(localized: "Community"), .ok)
    case .mainRelay: return (String(localized: "Fallback"), .neutral)
    case .disconnected: return nil
    }
  }

  private func slotDisplayName(_ slot: RelayUIModel.HostChainSlot) -> String {
    switch slot.kind {
    case .official: String(localized: "Official Relay")
    case .community: String(localized: "Community Pool")
    case .own: slot.ownLabel ?? slot.origin.map(OwnRelay.name) ?? String(localized: "Self-hosted")
    }
  }

  private func formattedRelayChain(mode: RelayRoutingMode, slots: [RelayUIModel.HostChainSlot]) -> String {
    if mode == .priority {
      return slots.map { slot in
        let prefix = slot.rank.map { "#\($0) " } ?? ""
        return "\(prefix)\(slotDisplayName(slot))"
      }.joined(separator: " → ")
    }
    return slots.map(slotDisplayName).joined(separator: " · ")
  }

  private var remoteDesktopPathSummary: String {
    let rdRelays = host.remoteDesktopRelayChain
    if rdRelays.isEmpty {
      return String(localized: "Direct / LAN → P2P only")
    }
    let steps =
      [String(localized: "Direct / LAN"), String(localized: "P2P")] + rdRelays.map(slotDisplayName)
    return steps.joined(separator: " → ")
  }

  private var currentRouteDetail: String {
    let main = app.account.services.relay
    let regions = app.account.regionStatus
    guard host.state.isConnected else { return host.statusLabel }
    switch host.activeRouteInfo.kind {
    case .direct:
      return String(localized: "Local network")
    case .ownRelay(let origin, let label, _):
      if let rtt = regions.ownRoundTrip(origin) {
        return "\(label) (\(rtt))"
      }
      return label
    case .officialRelay(let origin, let region, let regionNames):
      let label = regions.regionLabel(origin, main: main, fallbackRegion: region, fallbackNames: regionNames)
      if let rtt = regions.roundTrip(origin) {
        return label.map { "\($0) (\(rtt))" } ?? String(localized: "Official Relay (\(rtt))")
      }
      return label ?? String(localized: "Official Relay")
    case .communityRelay(let origin, let region, let regionNames):
      let label = regions.regionLabel(origin, main: main, fallbackRegion: region, fallbackNames: regionNames)
      if let rtt = regions.roundTrip(origin) {
        return label.map { "\($0) (\(rtt))" } ?? String(localized: "Community Pool (\(rtt))")
      }
      return label ?? String(localized: "Community Pool")
    case .mainRelay(let origin):
      if let rtt = regions.roundTrip(origin) {
        return String(localized: "Main relay (\(rtt))")
      }
      return String(localized: "Main relay")
    case .disconnected:
      return String(localized: "Online")
    }
  }

  private var shownDirectAddress: DirectAddress? {
    if case .direct(let address)? = host.reach { return address }
    return host.directAddresses.first
  }

  @ViewBuilder private func thisDevice(enabled: Bool) -> some View {
    Section {
      NavigationLink {
        DeviceNameView(host: host)
      } label: {
        LabeledContent {
          if let name = host.deviceName { Text(verbatim: name) }
        } label: {
          Label("Name", image: UIDevice.current.userInterfaceIdiom == .pad ? .tablet : .phone)
        }
      }
      NavigationLink(value: AppRoute.manage(host.id, .notifications)) {
        LabeledContent {
          if let notificationsValue { notificationsValue }
        } label: {
          Label("Notifications", image: .bell)
        }
      }
    } header: {
      Text("This \(model) on \(host.displayName)")
    } footer: {
      FormFootnoteMark {
        if !enabled { Text("Both are kept on \(host.displayName), so they come back when it does.") }
      }
    }
    .disabled(!enabled)
  }

  /// "All on" when every kind the host sends is on, else how many.
  private var notificationsValue: Text? {
    NotificationsModel.shared.states[host.id].map { state in
      let kinds = NotificationKind.offered(state.choices)
      let all = kinds.count
      let on = kinds.count { $0.isOn(in: state.choices) }
      return on == all ? Text("All on") : on == 0 ? Text("Off") : Text("\(on) of \(all)")
    }
  }

  /// The four tiles of its load, with the battery and Details opening the Load page; nothing from
  /// a host too old to report it.
  @ViewBuilder private var load: some View {
    if host.load.offered {
      HostLoadSection(host: host) { app.open(.hostLoad(host.id)) }
    }
  }

  @ViewBuilder private var agents: some View {
    let list = host.setUpAgents
    if !list.isEmpty {
      Section {
        ForEach(list) { agent in
          Button {
            app.open(.manage(host.id, .agent(agent.id)))
          } label: {
            AgentListRow(host: host, agent: agent)
          }
          .buttonStyle(.plain)
          .disabled(!isOwner)
        }
      } header: {
        if isOwner {
          LinkHeader(title: Text("Agents"), count: list.count, link: Text("Manage")) {
            app.open(.manage(host.id, .agents))
          }
        } else {
          CountedHeader(title: Text("Agents"), count: list.count)
        }
      }
    }
  }

  /// The projects most recently used, each opening its page; All lists every one.
  @ViewBuilder private var projects: some View {
    let list = host.projects.filter { !$0.missing }
    let shown = Array(recent(list).prefix(Self.projectsShown))
    Section {
      ForEach(shown) { project in
        Button {
          app.open(.project(hostId: host.id, path: project.path))
        } label: {
          ProjectListRow(
            host: host, project: project,
            branch: folders[project.path].map { $0.repo != nil ? $0.head.branch : nil } ?? latestBranch(project.path))
        }
        .buttonStyle(.plain)
        .contextMenu {
          Button {
            iconPickerProject = project
          } label: {
            Label("Customize icon…", image: .paint)
          }
          .disabled(!online)
        }
      }
      Button {
        openingFolder = true
      } label: {
        Label("Open a project…", image: .folderAdd).foregroundStyle(Palette.primaryInk).fontWeight(.medium)
      }
      .labelStyle(TintedLabelStyle())
      .disabled(!online)
    } header: {
      if !list.isEmpty {
        LinkHeader(title: Text("Projects"), count: list.count, link: Text("All")) {
          app.open(.hostProjects(host.id))
        }
      } else {
        CountedHeader(title: Text("Projects"), count: list.count)
      }
    }
    .sheet(isPresented: $openingFolder) {
      HostFolderBrowser(host: host, note: folderNote) { path in
        _ = try await host.client.addProject(path)
      }
    }
  }

  private static let projectsShown = 5

  /// The latest opened first.
  private func recent(_ list: [Project]) -> [Project] {
    list.sorted { $0.lastOpenedAt > $1.lastOpenedAt }
  }

  private var folderNote: Text {
    Text(
      "The project stays on \(host.displayName) and is not copied to this \(model); the agent reads and writes it there."
    )
  }

  /// 仅探测展示区前 5 个未读取项目并一次性合并写回状态，避免全项目并发风暴与 N 次整页重建。
  private func readFolders() async {
    guard online else { return }
    let client = host.client
    let paths = host.projects.filter { !$0.missing && folders[$0.path] == nil }.prefix(5).map(\.path)
    guard !paths.isEmpty else { return }
    var batch: [String: GitStatus] = [:]
    await withTaskGroup(of: (String, GitStatus?).self) { group in
      for path in paths {
        group.addTask {
          let watch = GitWatch(client: client, projectPath: path)
          let status = try? await watch.status()
          try? await watch.stop()
          return (path, status)
        }
      }
      for await (path, status) in group {
        if let status { batch[path] = status }
      }
    }
    if !batch.isEmpty { folders.merge(batch) { _, new in new } }
  }

  /// Until the folder is read, the branch the project's latest session in it named.
  private func latestBranch(_ path: String) -> String? {
    // Only sessions in the project folder itself; a worktree's branch is not the folder's.
    host.visibleSessions.filter { $0.projectPath == path && !$0.scratch && $0.worktree == nil }
      .max { $0.updatedAt < $1.updatedAt }?.branch
  }

  @ViewBuilder private var onThisComputer: some View {
    Section {
      RemoteDesktopEntryRow(host: host)

      manageLink(.manage(host.id, .providers), "Model providers", .plug) {
        if let count = admin.providers?.count {
          Text(count, format: .number).monospacedDigit()
        }
      }
      .disabled(!online)

      manageLink(.manage(host.id, .sshServers), "SSH servers", .server) {
        if let vault = admin.sshVault {
          let count = vault.activeServers.count
          if !vault.enabled {
            Text("Off")
          } else if !admin.sshLeases.isEmpty {
            HStack(spacing: 6) {
              Pill(Text("\(admin.sshLeases.count) leased"), tone: .blue)
              Text(count, format: .number).monospacedDigit()
            }
          } else {
            Text(count, format: .number).monospacedDigit()
          }
        }
      }
      .disabled(!online)

      if admin.supportsConfigSync || admin.syncState != nil {
        manageLink(.manage(host.id, .cloudSync), "Cloud sync", .cloud) {
          cloudSyncValue
        }
        .disabled(!online)
      }

      manageLink(.manage(host.id, .memory), "Memory", .memory) {
        if let on = admin.memoryOn {
          if !on {
            Text("Off")
          } else if let count = admin.memoryEntryCount {
            Text("^[\(count) entry](inflect: true)")
          } else {
            Text("On")
          }
        }
      }
      .disabled(!online)

      manageLink(.manage(host.id, .remote), "Remote access", .devices) {
        if let devices = admin.remote?.devices.count {
          Text("^[\(devices) device](inflect: true)")
        }
      }
      .disabled(!online)
    } header: {
      Text("On this computer")
    }
  }

  @ViewBuilder private var cloudSyncValue: some View {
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
        HStack(spacing: 5) {
          Circle().fill(Palette.online).frame(width: 6, height: 6)
          Text(sync.status == "syncing" ? "Syncing" : "Synced")
        }
      }
    }
  }

  @ViewBuilder private var manage: some View {
    Section {
      if isOwner {
        NavigationLink(value: AppRoute.marketplace(hostId: host.id, tab: .all)) {
          TwoLineLabel(
            title: Text("Marketplace"),
            note: Text("Skills, MCP, plugins"),
            icon: .marketplace)
        }
        .disabled(!online)
      }
      NavigationLink(value: AppRoute.routines(hostId: host.id)) {
        LabeledContent {
          if let routinesValue { Text(verbatim: routinesValue) }
        } label: {
          Label("Routines", image: .routines)
        }
      }
      .disabled(!online)
      NavigationLink(value: AppRoute.usage(hostId: host.id)) {
        LabeledContent {
          if let today { Text("\(UsageText.tokens(today.total)) today").monospacedDigit() }
        } label: {
          Label("Usage", image: .usage)
        }
      }
      .disabled(!online)
      if isOwner {
        NavigationLink {
          HostFileBrowserPage(host: host)
        } label: {
          Label("Browse files", image: .folderOpen)
        }
        .disabled(!online)
        // A daemon updates itself from its terminal, but its harnesses' updates are here too.
        manageLink(.manage(host.id, .updates), "Updates", .download) {
          if let badge = host.updateBadge {
            Pill(badge.title, tone: badge.tone)
          } else {
            let count = host.pendingUpdates
            if count > 0 { Pill(Text("\(count) updates"), tone: .blue) }
          }
        }
        .disabled(!online && !host.isRestartingForUpdate)
        NavigationLink(value: AppRoute.hostSettings(host.id)) {
          TwoLineLabel(
            title: Text("Settings"),
            note: Text("Git, terminal, archived…"),
            icon: .settings)
        }
        .disabled(!online)
        manageLink(.manage(host.id, .report), "Report a problem", .bug) { EmptyView() }
          .disabled(!online)
      }
    } header: {
      Text("Manage")
    }
  }

  private func manageLink<Value: View>(
    _ route: AppRoute, _ title: LocalizedStringKey, _ icon: ImageResource, @ViewBuilder value: () -> Value
  ) -> some View {
    NavigationLink(value: route) {
      LabeledContent {
        value()
      } label: {
        Label(title, image: icon).lineLimit(1)
      }
    }
  }

  private var routinesValue: String? {
    guard let routines else { return nil }
    let on = routines.count { $0.state == .on }
    return on == 0 ? String(localized: "None") : String(localized: "\(on) on")
  }

  // MARK: Offline

  @ViewBuilder private var offline: some View {
    Section {
      if host.isRestartingForUpdate {
        Banner(tone: .blue, icon: .refresh) {
          Text(
            "\(Text("\(host.displayName) is restarting to install an update.").fontWeight(.medium).foregroundStyle(Palette.ink)) This \(model) will reconnect automatically once it finishes."
          )
        }
        .formBareRow()
      } else {
        Banner(icon: .wifiOff) {
          Text(
            "\(Text("You can still read its saved sessions.").fontWeight(.medium).foregroundStyle(Palette.ink)) Sending a message, its settings and everything under Manage wait until \(host.displayName) is back."
          )
        }
        .formBareRow()
      }
    }
    Section {
      NavigationLink(value: AppRoute.hostSessions(host.id, filter: .all)) {
        LabeledContent {
          Text("\(host.visibleSessions.count) · read only")
        } label: {
          Label("Saved sessions", image: .sessions)
        }
      }
    }
    if isOwner {
      Section {
        Group {
          LabeledContent {
            Text(host.setUpAgents.count, format: .number)
          } label: {
            Label("Agents", image: .bot)
          }
          Label("Marketplace", image: .marketplace)
          Label("Routines", image: .routines)
          Label("Usage", image: .usage)
          Label("Remote access and devices", image: .devices)
          Label("Settings", image: .settings)
        }
        .opacity(0.45)
        .disabled(true)
        if host.isRestartingForUpdate {
          manageLink(.manage(host.id, .updates), "Updates", .download) {
            Pill("Restarting…", tone: .blue)
          }
        } else {
          Label("Updates", image: .download)
            .opacity(0.45)
            .disabled(true)
        }
        Label("Report a problem", image: .bug)
          .opacity(0.45)
          .disabled(true)
      } header: {
        Text("Manage")
      }
    }
    relayPreferenceSection
    connectionSection
    if host.remote != nil { thisDevice(enabled: false) }
  }

  // MARK: More

  private var moreMenu: some View {
    Menu {
      Button {
        app.startNewSession(NewSessionTarget(hostId: host.id))
      } label: {
        Label("New session here", image: .newSession)
      }
      .disabled(!online)
      if isOwner, online, host.remoteDesktopStatus?.isReadyToConnect == true {
        Button {
          app.remoteDesktop = RemoteDesktopTarget(hostId: host.id)
        } label: {
          Label("Remote Desktop", image: .computer)
        }
      }
      if isOwner {
        Button {
          renaming = true
        } label: {
          Label("Rename…", image: .rename)
        }
        .disabled(!online || admin.settings == nil)
      }
      Button {
        host.retry()
      } label: {
        Label("Reconnect", image: .refresh)
      }
      .disabled(online || host.remote == nil)
      Divider()
      Button(role: .destructive) {
        confirmRemove = true
      } label: {
        Label("Remove from this \(model)…", image: .unlink)
      }
      .destructiveMenuIcon()
    } label: {
      Image(icon: .more)
    }
    .tint(Palette.ink)
    .accessibilityLabel("More")
  }

  /// Each shows once it comes; the host may take a while to total a day of usage.
  private func readSummaries() async {
    let start = Calendar.current.startOfDay(for: .now).timeIntervalSince1970 * 1000
    let client = host.client
    // The host takes whole milliseconds only.
    let now = (Date.now.timeIntervalSince1970 * 1000).rounded()
    let usage = Task { try? await client.usageTotal(from: start, to: now) }
    routines = (try? await client.routines())?.routines
    today = await usage.value
  }

  private func remove() {
    app.popToRoot()
    app.remove(host)
  }
}

/// A project in a computer's list: its folder, its name with the branch, and how many sessions.
struct ProjectListRow: View {
  let host: HostModel
  let project: Project
  let branch: String?

  var body: some View {
    HStack(spacing: 12) {
      ProjectIconMark(
        icon: project.icon,
        size: 20,
        fallback: .line(Palette.iconInk),
        defaultIconTint: Palette.iconInk
      )
      .frame(width: 30)
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: project.name).font(Typography.scaled(16, .medium, relativeTo: .callout)).lineLimit(1)
        Group {
          if let branch {
            Text("\(Text(Image(icon: .branch))) \(Text(verbatim: branch))")
          } else {
            Text(verbatim: NewSessionView.shortPath(project.path)).truncationMode(.middle)
          }
        }
        .font(Typography.scaled(13, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
        .lineLimit(1)
      }
      Spacer(minLength: 8)
      HStack(spacing: 6) {
        Image(icon: .sessions).font(Typography.icon(14)).foregroundStyle(Palette.faint)
        Text(host.visibleSessions.count { $0.projectPath == project.path }, format: .number)
      }
      .font(Typography.scaled(13.5, relativeTo: .footnote))
      .foregroundStyle(Palette.ink2)
      .monospacedDigit()
    }
    .padding(.vertical, 2.5)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }
}

/// Every project on a computer, searchable with full path and recent activity.
struct HostProjectsPage: View {
  let host: HostModel
  @State private var query = ""
  @State private var iconPickerProject: Project?
  @State private var openingFolder = false

  private var allProjects: [Project] {
    host.projects.filter { !$0.missing }.sorted { $0.lastOpenedAt > $1.lastOpenedAt }
  }

  private var filteredProjects: [Project] {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return allProjects }
    return allProjects.filter {
      $0.name.localizedCaseInsensitiveContains(trimmed) || $0.path.localizedCaseInsensitiveContains(trimmed)
    }
  }

  var body: some View {
    let model = UIDevice.current.model
    Form {
      Section {
        SearchField(prompt: Text("Filter projects"), text: $query)
      }
      .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))

      Section {
        if filteredProjects.isEmpty {
          Text(query.isEmpty ? "No projects yet." : "No matching projects.")
            .font(Typography.scaled(14.5, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink3)
        } else {
          ForEach(filteredProjects) { project in
            NavigationLink(value: AppRoute.project(hostId: host.id, path: project.path)) {
              projectDetailRow(project)
            }
            .contextMenu {
              Button {
                iconPickerProject = project
              } label: {
                Label("Customize icon…", image: .paint)
              }
              .disabled(!host.state.isConnected)
            }
          }
        }
        Button {
          openingFolder = true
        } label: {
          Label("Open a project…", image: .folderAdd)
            .foregroundStyle(Palette.primaryInk)
            .fontWeight(.medium)
        }
        .labelStyle(TintedLabelStyle())
        .disabled(!host.state.isConnected)
      } header: {
        CountedHeader(title: Text("Projects"), count: filteredProjects.count)
      }
    }
    .formPage(Text("Projects"), computer: host, density: .compact)
    .sheet(item: $iconPickerProject) { project in
      ProjectIconPickerSheet(host: host, project: project)
    }
    .sheet(isPresented: $openingFolder) {
      HostFolderBrowser(
        host: host,
        note: Text(
          "The project stays on \(host.displayName) and is not copied to this \(model); the agent reads and writes it there."
        )
      ) { path in
        _ = try await host.client.addProject(path)
      }
    }
  }

  private func projectDetailRow(_ project: Project) -> some View {
    let sessionsCount = host.visibleSessions.count { $0.projectPath == project.path }
    let lastActive: String? =
      project.lastOpenedAt > 0
      ? Date(timeIntervalSince1970: project.lastOpenedAt / 1000).formatted(
        .relative(presentation: .named, unitsStyle: .abbreviated))
      : nil
    return HStack(alignment: .top, spacing: 12) {
      ProjectIconMark(
        icon: project.icon,
        size: 20,
        fallback: .line(Palette.iconInk),
        defaultIconTint: Palette.iconInk
      )
      .frame(width: 30)
      .padding(.top, 2)
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: project.name)
          .font(Typography.scaled(16, .medium, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        Text(verbatim: NewSessionView.shortPath(project.path))
          .font(Typography.mono(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
          .truncationMode(.middle)
        HStack(spacing: 5) {
          Text("^[\(sessionsCount) session](inflect: true)")
          if let lastActive {
            Text(verbatim: "·")
            Text(verbatim: lastActive)
          }
        }
        .font(Typography.scaled(12.5, relativeTo: .caption))
        .foregroundStyle(Palette.faint)
        .lineLimit(1)
      }
    }
    .padding(.vertical, 2.5)
  }
}

extension HostModel {
  /// Kettu's own update and the harnesses' updates on offer.
  var pendingUpdates: Int {
    let kettu: Int =
      if let updates = adminIfCreated?.updates {
        switch updates.effectivePhase {
        case .awaitingConfirmation, .awaitingHostConfirmation, .waitingForIdle: 1
        default:
          switch updates.state {
          case .ready(let version, _) where updates.dismissed != version: 1
          case .available(let version, _, _) where updates.dismissed != version: 1
          default: 0
          }
        }
      } else {
        0
      }
    return kettu + harnessStatuses.count { HarnessOffer($0) != nil }
  }
}

/// A name to type and save on the host, as for the computer or a device.
struct NameEditPage: View {
  let title: String
  let initial: String
  let note: String
  /// 可选严格字符上限；设置后按智能体名称规则校验（超长禁用保存并给出提示），缺省沿用设备名截断规则。
  var maxLength: Int? = nil
  let save: (String) async throws -> Void
  @State private var name = ""
  @State private var saving = false
  @State private var failure: String?
  @FocusState private var focused: Bool
  @Environment(\.dismiss) private var dismiss

  private var cleaned: String? {
    if let maxLength {
      return normalizedAgentName(name, maxLength: maxLength)
    }
    return normalizedDeviceName(name)
  }

  private var tooLong: Bool {
    guard let maxLength else { return false }
    return isAgentNameTooLong(name, maxLength: maxLength)
  }

  var body: some View {
    Form {
      Section {
        TextField("Name", text: $name)
          .focused($focused)
          .submitLabel(.done)
          .onSubmit(commit)
      } footer: {
        FormFootnoteMark {
          if let maxLength, tooLong {
            Group {
              if maxLength == maxAgentName {
                Text("At most 40 characters.")
              } else {
                Text("At most \(maxLength) characters.")
              }
            }
            .foregroundStyle(Palette.danger)
          }
          Text(note)
        }
      }
    }
    .formPage(Text(verbatim: title))
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        Button("Cancel") { dismiss() }
      }
      ToolbarItem(placement: .confirmationAction) {
        Button("Save", action: commit).disabled(cleaned == nil || cleaned == initial || saving)
      }
    }
    .onAppear {
      name = initial
      focused = true
    }
    .failureAlert($failure)
  }

  private func commit() {
    guard let cleaned, cleaned != initial, !saving else { return }
    saving = true
    Task {
      defer { saving = false }
      do {
        try await save(cleaned)
        dismiss()
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}

/// What is left of a host that removed this device: what happened, and pairing again or forgetting it.
struct HostRemovedView: View {
  let host: HostModel
  @Environment(AppModel.self) private var app

  var body: some View {
    let model = UIDevice.current.model
    VStack(spacing: 0) {
      StartCenterHead(
        title: Text("\(host.displayName) removed this \(model)"),
        detail: Text(
          "Its sessions were deleted from this \(model). To use \(host.info.name) again, add it again from its code.")
      ) {
        ComputerMark(info: host.info, online: false, size: 64)
          .overlay(alignment: .bottomTrailing) {
            Image(icon: .xCircle)
              .font(Typography.icon(22))
              .foregroundStyle(Palette.dangerStrong)
              .background(Palette.app, in: Circle())
              .offset(x: 4, y: 4)
          }
      }
      VStack(spacing: 4) {
        Button {
          app.pairing = PairingStart()
        } label: {
          Label("Scan again", image: .scan)
        }
        .buttonStyle(.primary(.large, fill: true))
        Button("Remove from list") {
          app.popToRoot()
          app.remove(host)
        }
        .buttonStyle(.startText)
      }
      .frame(maxWidth: 280)
      .padding(.top, 28)
    }
    .padding(.horizontal, 8)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .formPage(Text(verbatim: host.displayName))
  }
}

/// 独立承载主机实时负载区块并局部挂载 `.followsLoad(host)`，避免每 2 秒负载采样触发整张电脑详情页重建。
private struct HostLoadSection: View {
  let host: HostModel
  let openDetails: () -> Void
  @State private var loadSince: Date?

  var body: some View {
    let reading = host.load.shownLive
    Section {
      Group {
        if let reading {
          LoadTiles(live: reading, since: loadSince ?? Date())
        } else {
          DotMatrix(phase: .fetch, size: 18, tint: Palette.ink3).frame(maxWidth: .infinity, minHeight: 222)
        }
      }
      .formBareRow()
      .onAppear {
        if loadSince == nil { loadSince = host.load.shownLive?.readings.last?.received ?? Date() }
      }
    } header: {
      LinkHeader(title: Text("Load"), link: Text("Details"), action: openDetails) {
        HStack(spacing: 8) {
          headerMarks(load: reading?.load)
          if reading != nil {
            HStack(spacing: 5) {
              Circle().fill(Palette.online).frame(width: 6, height: 6)
                .background(Circle().fill(Palette.online.opacity(0.18)).padding(-3))
              Text("Live").fontWeight(.regular)
            }
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
            .padding(.trailing, 4)
            .fixedSize()
          }
        }
      }
    }
    .followsLoad(host)
  }

  /// Power and battery marks shown ahead of Details in the Load section header,
  /// shortening battery text on narrow widths so neither mark crowds the link.
  @ViewBuilder private func headerMarks(load: HostLoad?) -> some View {
    let power = load?.power?.primaryReading != nil ? load?.power : nil
    let battery = load?.battery
    if power != nil || battery != nil {
      ViewThatFits(in: .horizontal) {
        marksRow(power: power, battery: battery, compactBattery: false)
        if battery != nil {
          marksRow(power: power, battery: battery, compactBattery: true)
        }
      }
      .font(Typography.scaled(13.5, relativeTo: .footnote))
      .padding(.trailing, 8)
    }
  }

  private func marksRow(power: HostPowerLoad?, battery: HostBattery?, compactBattery: Bool) -> some View {
    HStack(spacing: 8) {
      if let power {
        PowerMark(power: power)
      }
      if let battery {
        let text =
          compactBattery
          ? (LoadText.charge(battery) ?? LoadText.battery(battery))
          : LoadText.battery(battery, power: power)
        BatteryMark(battery: battery, text: text, power: power)
      }
    }
    .fixedSize()
  }
}
