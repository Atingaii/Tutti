import KettuKit
import KettuP2P
import Network
import Observation
import SwiftUI
import UIKit
import os

/// A session on one of the hosts, as the list and the navigation name it.
struct SessionRef: Hashable, Codable {
  var hostId: String
  var sessionId: String
}

/// A paired desktop host opened in the full-screen Remote Desktop viewer.
struct RemoteDesktopTarget: Identifiable, Hashable {
  var hostId: String
  var id: String { hostId }
}

/// A workflow task on one of the hosts, as the navigation names it.
struct TaskRef: Hashable, Codable {
  var hostId: String
  var taskId: String
}

@Observable
final class AppModel {
  enum Phase { case welcome, main }

  private(set) var phase: Phase = .welcome
  /// Every host this device knows, those of another account than the one signed in now included.
  private(set) var allHosts: [HostModel] = []
  /// 当前账号可见的主机列表，按本机自定义主机顺序排列（联动首页、顶栏电脑选择器与电脑列表）。
  var hosts: [HostModel] {
    let signedIn = account.account?.profile.id
    let visible = allHosts.filter { !$0.belongsElsewhere(signedIn: signedIn) }
    return HomeSequenceOrder.ordered(visible, savedOrder: hostOrder, id: \.id)
  }
  /// The hosts kept for another account, folded into one line of Computers.
  var otherAccountHosts: [HostModel] {
    let signedIn = account.account?.profile.id
    return allHosts.filter { $0.belongsElsewhere(signedIn: signedIn) }
  }
  /// The session open beside the list on iPad.
  var selection: SessionRef?
  /// The section in front: the iPhone's tab, the iPad sidebar's choice.
  var section: AppSection = .sessions
  /// 每个 Tab 导航栈当前压入的路由序列（iPhone 按 Tab 分栈，iPad 详情列统一使用 `.sessions`）。
  var paths: [AppSection: [AppRoute]] = [:]
  /// 冷启动外部入口因缺少本地缓存而暂以单层打开的会话标记，待拉回归属信息后静默补入父级页。
  private var pendingExternalBackfill: PendingExternalBackfill?

  /// 判断指定会话当前是否正等待冷启动异步补栈，避免常规会话订阅无关列表状态。
  func hasPendingExternalBackfill(hostId: String, sessionId: String) -> Bool {
    pendingExternalBackfill?.hostId == hostId && pendingExternalBackfill?.sessionId == sessionId
  }
  /// The language chosen for Kettu, which the whole interface is drawn again in when it changes.
  var language = AppLanguage.stored(in: .standard, domain: Bundle.main.bundleIdentifier ?? "") {
    didSet { language.store(in: .standard) }
  }
  /// The computer the tabs' lists are filtered to; nil, the default, shows every computer. Kept
  /// on this device across launches.
  var hostFilter: String? {
    didSet { defaults.set(hostFilter, forKey: "computerFilter") }
  }
  /// 本机保存的主机自定义顺序（仅影响当前设备上的展示顺序，不回写远端主机）。
  var hostOrder: [String] =
    UserDefaults.standard.stringArray(forKey: HomeDisplayStorageKeys.hostOrder) ?? []
  {
    didSet { defaults.set(hostOrder, forKey: HomeDisplayStorageKeys.hostOrder) }
  }
  /// 首页项目展示样式偏好：两层项目列表（默认）或桌面同款展开树。
  var homeProjectStyle: HomeProjectStyle =
    UserDefaults.standard.string(forKey: HomeDisplayStorageKeys.projectStyle)
    .flatMap(HomeProjectStyle.init(rawValue:)) ?? .drilldown
  {
    didSet { defaults.set(homeProjectStyle.rawValue, forKey: HomeDisplayStorageKeys.projectStyle) }
  }
  /// 首页项目布局偏好：按电脑分组（默认）或平铺列表。
  var homeProjectLayout: HomeProjectLayout =
    UserDefaults.standard.string(forKey: HomeDisplayStorageKeys.projectLayout)
    .flatMap(HomeProjectLayout.init(rawValue:)) ?? .computer
  {
    didSet { defaults.set(homeProjectLayout.rawValue, forKey: HomeDisplayStorageKeys.projectLayout) }
  }
  /// 首页项目排序偏好：自定义拖拽（默认）、最近活跃或按名称。
  var homeProjectSort: HomeProjectSort =
    UserDefaults.standard.string(forKey: HomeDisplayStorageKeys.projectSort)
    .flatMap(HomeProjectSort.init(rawValue:)) ?? .custom
  {
    didSet { defaults.set(homeProjectSort.rawValue, forKey: HomeDisplayStorageKeys.projectSort) }
  }
  /// 首页是否显示尚无任何会话的空项目（默认开启）。
  var homeShowEmptyProjects: Bool =
    UserDefaults.standard.object(forKey: HomeDisplayStorageKeys.showEmptyProjects) as? Bool ?? true
  {
    didSet { defaults.set(homeShowEmptyProjects, forKey: HomeDisplayStorageKeys.showEmptyProjects) }
  }
  /// 首页是否显示顶部 Bots 区块的显式偏好：`nil` 为默认自动态（有 Bot 显示、0 个 Bot 不占位），
  /// 手动切换后持久化为 `true` 或 `false`。
  var homeShowBots: Bool? =
    UserDefaults.standard.object(forKey: HomeDisplayStorageKeys.showBots) as? Bool
  {
    didSet {
      if let homeShowBots {
        defaults.set(homeShowBots, forKey: HomeDisplayStorageKeys.showBots)
      } else {
        defaults.removeObject(forKey: HomeDisplayStorageKeys.showBots)
      }
    }
  }
  /// 平铺模式下本机保存的跨主机项目自定义拖拽顺序（key 为 `hostId/projectPath` 或 `hostId/:none`）。
  var homeFlatProjectOrder: [String] =
    UserDefaults.standard.stringArray(forKey: HomeDisplayStorageKeys.flatProjectOrder) ?? []
  {
    didSet { defaults.set(homeFlatProjectOrder, forKey: HomeDisplayStorageKeys.flatProjectOrder) }
  }
  /// Which parents on Home are folded, as the user left them.
  let folds = HomeFolds()
  /// New session while it is open as the iPad's sheet; the iPhone pushes it as a page.
  var newSession: NewSessionTarget?
  /// The iPad's layout, where every page is pushed on the detail column.
  var regular = false
  /// The pairing page over the tabs, when it is open.
  var pairing: PairingStart?
  /// The full-screen Remote Desktop viewer over the tabs, when it is open.
  var remoteDesktop: RemoteDesktopTarget?
  /// A pairing link another app opened Kettu with, until the welcome page or the tabs open it.
  var openedPairing: PairingStart?
  /// Face ID before Kettu shows, when the user turned it on.
  let lock = AppLock()
  /// The Kettu account, which reaches hosts through the relay while signed in.
  let account = AccountModel()
  /// What the Overview read of its sessions and tasks, kept while it is closed.
  let overview = OverviewReads()
  /// Non-blocking Agent Inbox messages across all paired computers (`agentInbox.*`).
  let agentInbox = AgentInboxStore()
  /// The requests waiting on every computer, which the request bar shows on each tab root.
  let requests = RequestStore()
  /// Starring Kettu on GitHub, and when to ask.
  let star = StarPrompt()
  /// Requests of the account to join one of these computers, which this iPhone answers too.
  let pairingRequests = PairingRequests()
  /// Coordinates one-click updates across all paired computers from this device.
  let fleetUpdates = FleetUpdateModel()
  /// The note at the bottom of the screen, such as an archive the user can still undo.
  var toast: Toast?
  /// Where something shared from another app went, for the navigation to open and then clear.
  var shared: SharedDestination?

  /// The explanation before the first direct connection, which comes before the system's own
  /// local network prompt.
  private(set) var needsLocalNetworkNote = false
  /// The name chosen in Settings for this device on the hosts it pairs with from now on; nil for
  /// the suggested one.
  var chosenDeviceName = UserDefaults.standard.string(forKey: "deviceName") {
    didSet { defaults.set(chosenDeviceName, forKey: "deviceName") }
  }
  /// Non-sensitive summaries of saved self-hosted relay discovery entries (keys stay isolated in Keychain).
  private(set) var ownRelayDiscoveries: [OwnRelayDiscoverySummary] = []
  /// Primary saved self-hosted discovery summary for compatibility.
  var ownRelayDiscovery: OwnRelayDiscoverySummary? { ownRelayDiscoveries.first }
  /// Revision counter incremented whenever saved self-hosted discovery entries change.
  private(set) var ownRelayDiscoveryRevision = 0
  /// Local, chosen in the onboarding: this device goes through none of Kettu's servers, so it
  /// signs in to no account and gives its hosts no push target. Signing in ends it.
  var localMode = UserDefaults.standard.bool(forKey: "localMode") {
    didSet {
      defaults.set(localMode, forKey: "localMode")
      NotificationsModel.shared.syncAll()
    }
  }

  @ObservationIgnored private let defaults = UserDefaults.standard
  @ObservationIgnored let knownHosts = KnownHostStore()
  @ObservationIgnored let ownRelayDiscoveryStore = OwnRelayDiscoveryStore()
  @ObservationIgnored private let deviceKeys = DeviceKeyStore.shared
  @ObservationIgnored private var peerSystem: LibDataChannelPeerSystem?
  @ObservationIgnored let deviceCache = DeviceCache()
  @ObservationIgnored let draftStore = DraftStore()
  @ObservationIgnored private let network = NWPathMonitor()
  /// The interfaces and gateways of the last network path, empty while there is none.
  @ObservationIgnored private var lastNetwork: [String]?
  /// 当前是否仅处于蜂窝移动网络（无 Wi-Fi/有线且无 VPN），用于跳过局域网私有直连地址。
  @ObservationIgnored private var cellularOnly = false
  /// Off until the scene first says the app is in front, so a launch in the background, as for a
  /// push or a notification's action, reaches no host of its own accord.
  @ObservationIgnored private var foreground = false
  /// The time iOS gives the app after it leaves the foreground, held until it runs out or the app is back.
  @ObservationIgnored private var backgroundTask = UIBackgroundTaskIdentifier.invalid
  /// Visible `SessionScreen` instances ordered by most recent appearance so Live Activities follow
  /// the session the user is viewing when moving to the background.
  @ObservationIgnored private var sessionFocusStack: [(screen: UUID, ref: SessionRef)] = []

  /// The session currently on screen, if any.
  var focusedSession: SessionRef? { sessionFocusStack.last?.ref }

  /// Records that `screen` is showing `ref` in the window and refreshes the Live Activity immediately.
  func sessionFocused(_ screen: UUID, ref: SessionRef) {
    let before = focusedSession
    sessionFocusStack.removeAll { $0.screen == screen }
    sessionFocusStack.append((screen: screen, ref: ref))
    if focusedSession != before, foreground {
      NotificationsModel.shared.syncLiveActivitiesNow(force: true)
    }
  }

  /// Updates an already-visible `screen` when its session identity changes in place.
  func sessionRefChanged(_ screen: UUID, ref: SessionRef) {
    guard let index = sessionFocusStack.firstIndex(where: { $0.screen == screen }) else { return }
    let before = focusedSession
    sessionFocusStack[index].ref = ref
    if focusedSession != before, foreground {
      NotificationsModel.shared.syncLiveActivitiesNow(force: true)
    }
  }

  /// Removes `screen` from the visible focus stack when it leaves the window.
  func sessionUnfocused(_ screen: UUID) {
    let before = focusedSession
    sessionFocusStack.removeAll { $0.screen == screen }
    if focusedSession != before, foreground {
      NotificationsModel.shared.syncLiveActivitiesNow(force: true)
    }
  }

  /// What this device says it is in each hello.
  private var client: ClientInfo {
    ClientInfo(
      version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0",
      platform: UIDevice.current.canonicalPlatform)
  }

  init() {
    pairingRequests.app = self
    let regions = account.regions
    peerSystem = LibDataChannelPeerSystem {
      await regions.stunServers()
    }
    LegacyDefaults.remove(from: defaults)
    ShownLanguage.show(language.localization)
    ownRelayDiscoveries = (try? ownRelayDiscoveryStore.list()) ?? []
    if defaults.bool(forKey: "welcomeFinished") { phase = .main }
    startKnownHosts()
    followAccount()
    followNetwork()
    Task { await syncAppGroup() }
    NotificationsModel.shared.attach(self)
    CrashReports.shared.start()
    MetricReports.shared.start()
    NotificationCenter.default.addObserver(
      forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.allHosts.forEach { $0.client.artifactCache.clearMemory() }
        ArtifactThumbnails.shared.trimMemory()
        self?.allHosts.forEach { $0.releaseThreads(all: true) }
        ConversationItem.trimMemory()
        MarkdownText.trimMemory()
        BlockRenderer.shared.trimMemory()
        MediaLoading.trimMemory()
      }
    }
  }

  /// A connection of its own to a known host that saves nothing, as to answer a notification in
  /// the background.
  func channel(to host: KnownHost) -> RemoteChannel {
    let deviceKeys = deviceKeys
    return RemoteChannel(
      host: host, client: client, deviceKey: { try deviceKeys.key() }, relay: account.relayAccess,
      account: account.signedInId.read, cellularOnly: cellularOnly)
  }

  /// Reads the account at launch once the app is in front, and once signed in tries every host
  /// again at once, the relay now within reach.
  private func updateWorkspace(_ status: AccountStatus) async {
    let owner = status.account?.profile.id
    account.signedInId.set(owner)
    let directory: [KnownHost]
    if let owner {
      guard let current = await account.core.machines(owner:owner) else { return }
      directory = current
    } else {
      directory = []
    }
    let saved = knownHosts.hosts.filter { $0.relay?.urls.contains(TuttiWorkspace.origin) == true }
    for old in saved where !directory.contains(where: { $0.id == old.id && $0.account == old.account && $0.relay?.id == old.relay?.id }) {
      if let model = allHosts.first(where: { $0.id == old.id }) { remove(model) }
      else { try? knownHosts.remove(old.id) }
    }
    for machine in directory {
      if let model = allHosts.first(where: { $0.id == machine.id }) {
        model.remember(machine)
      } else {
        do { try knownHosts.save(machine) } catch { continue }
        _ = added(machine)
      }
    }
  }

  private func followAccount() {
    Task { [weak self] in
      while (try? await Task.sleep(for: .seconds(30))) != nil {
        guard let self else { break }
        if foreground && account.isSignedIn { await account.refresh() }
      }
    }
    let statuses = account.statuses()
    Task { [weak self] in
      var signedIn: Bool?
      var accountId = self?.account.signedInId.value
      for await status in statuses {
        guard let self else { return }
        let now = status.account != nil
        if now && localMode { localMode = false }
        await account.regions.setActive(now && account.relayOn)
        await updateWorkspace(status)
        if signedIn == false && now { allHosts.forEach { host in Task { await host.remote?.retry() } } }
        // Hosts of another account than this one end their connections; the others are tried again.
        let id = status.account?.profile.id
        if status != .signingIn && id != accountId {
          accountId = id
          allHosts.forEach { host in Task { await host.remote?.accountChanged() } }
        }
        if now {
          allHosts.forEach { $0.maybeBackfillDaemonAccount() }
        }
        // In the background the first return to the foreground reads it.
        if signedIn == nil && now && foreground { await account.refresh() }
        signedIn = now
      }
    }
  }

  /// Turns the Kettu relay on or off on this iPhone: the regions stop being timed while off, and
  /// each host leaves the official relay or tries it again.
  func setRelay(_ on: Bool) {
    guard account.relayOn != on else { return }
    account.relayOn = on
    let active = account.isSignedIn && on
    Task { await account.regions.setActive(active) }
    allHosts.forEach { host in Task { await host.remote?.relayChanged() } }
  }

  /// Updates the user's preferred relay selection across official regions and owner-hosted relays.
  func setPreferredRelay(_ preference: RelayPreference) {
    guard account.preferredRelay != preference else { return }
    account.preferredRelay = preference
  }

  /// Registers all paired host own-relay endpoints with the region service for latency probing.
  func syncOwnRelays() {
    let endpoints = allHosts.flatMap(\.ownRelayEndpoints)
    Task { await account.regions.registerOwnRelays(endpoints) }
  }

  /// Refreshes latency measurements across all official regions and known owner-hosted relays.
  func refreshRelaySpeeds() async {
    let endpoints = allHosts.flatMap(\.ownRelayEndpoints)
    await account.regions.registerOwnRelays(endpoints)
    await account.regions.measureAll()
  }

  /// Once this iPhone's network changes, as when it joins or leaves a Wi-Fi, its cellular network
  /// changes or a VPN goes on or off, each host compares its paths again.
  private func followNetwork() {
    network.pathUpdateHandler = { [weak self] path in
      MainActor.assumeIsolated { self?.networkChanged(path) }
    }
    network.start(queue: .main)
  }

  private func networkChanged(_ path: NWPath) {
    let cellular = Self.isCellularOnly(path)
    cellularOnly = cellular
    let now =
      path.status == .satisfied ? path.availableInterfaces.map(\.name) + path.gateways.map(\.debugDescription) : []
    defer { lastNetwork = now }
    // 首次拿到网络路径仅同步“仅蜂窝”标志，不额外触发重连；后续路径改变才通知各主机切网验证与并行重拨。
    guard let lastNetwork else {
      allHosts.forEach { host in Task { await host.remote?.setCellularOnly(cellular) } }
      return
    }
    guard now != lastNetwork else { return }
    allHosts.forEach { host in Task { await host.remote?.networkChanged(cellularOnly: cellular) } }
  }

  /// 判断当前系统网络路径是否仅为蜂窝移动网络（无 Wi-Fi、无有线网且无 VPN 隧道接口）。
  private static func isCellularOnly(_ path: NWPath) -> Bool {
    guard path.status == .satisfied else { return false }
    guard path.usesInterfaceType(.cellular) || path.isExpensive else { return false }
    if path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet) { return false }
    // iOS 上 Tailscale / WireGuard / OpenVPN / IPSec 等 VPN 隧道通常使用 `.other` 或 `utun`/`ipsec`/`ppp` 接口。
    if path.usesInterfaceType(.other) { return false }
    let hasVPN = path.availableInterfaces.contains { interface in
      interface.type == .other || interface.name.hasPrefix("utun") || interface.name.hasPrefix("ipsec")
        || interface.name.hasPrefix("ppp")
    }
    return !hasVPN
  }

  /// Makes the hosts this device knows, which connect once the app is in front, after the local
  /// network note the first time.
  private func startKnownHosts() {
    #if DEBUG
      if WelcomeGallery.isOn {
        allHosts = WelcomeGallery.hosts()
        allHosts.forEach { $0.app = self }
        WelcomeGallery.stage(self)
        return
      }
      if PairingGallery.isOn {
        allHosts = PairingGallery.hosts()
        allHosts.forEach { $0.app = self }
        phase = .main
        PairingGallery.stage(self)
        return
      }
      if MarketplaceGallery.isOn {
        allHosts = MarketplaceGallery.hosts()
        allHosts.forEach { $0.app = self }
        phase = .main
        MarketplaceGallery.open(in: self)
        return
      }
      if BotsGallery.isOn {
        allHosts = BotsGallery.hosts()
        allHosts.forEach { $0.app = self }
        phase = .main
        return
      }
      if SwarmGallery.isOn {
        allHosts = SwarmGallery.hosts()
        allHosts.forEach { $0.app = self }
        phase = .main
        SwarmGallery.stage(self)
        return
      }
      if ComputersGallery.isOn || HomeGallery.isOn || UsageGallery.isOn || FlowGallery.isOn || ArtifactsGallery.isOn
        || RoutinesGallery.isOn || PanelGallery.isOn || YouGallery.isOn
      {
        allHosts =
          YouGallery.isOn
          ? YouGallery.hosts()
          : PanelGallery.isOn
            ? PanelGallery.hosts()
            : RoutinesGallery.isOn
              ? RoutinesGallery.hosts()
              : ArtifactsGallery.isOn
                ? ArtifactsGallery.hosts()
                : UsageGallery.isOn
                  ? UsageGallery.hosts()
                  : FlowGallery.isOn
                    ? FlowGallery.hosts() : HomeGallery.isOn ? HomeGallery.hosts() : ComputersGallery.hosts()
        if UsageGallery.isOn { section = .usage }
        if ArtifactsGallery.isOn { section = .artifacts }
        allHosts.forEach { $0.app = self }
        phase = .main
        if RoutinesGallery.isOn { section = .routines }
        if HomeGallery.isOn { HomeGallery.stage(self) }
        if YouGallery.isOn { YouGallery.stage(self) }
        if SessionBench.isOn { SessionBench.shared.start(in: self) }
        return
      }
    #endif
    let known = knownHosts.hosts.filter { $0.relay?.urls.contains(TuttiWorkspace.origin) != true || ($0.account != nil && $0.account == account.signedInId.value) }
    guard !known.isEmpty else { return }
    let deviceKeys = deviceKeys
    allHosts = known.map { host in
      let channel = RemoteChannel(
        host: host, client: client, deviceKey: { try deviceKeys.key() }, store: knownHosts,
        relay: account.relayAccess, account: account.signedInId.read, cellularOnly: cellularOnly, peers: peerSystem)
      let model = HostModel(
        info: host.info, channel: channel, deviceName: host.deviceName, deviceCache: deviceCache,
        drafts: draftStore)
      model.app = self
      model.remember(host)
      return model
    }
    // The computer chosen last time, while this device still knows it.
    if let id = defaults.string(forKey: "computerFilter"), allHosts.contains(where: { $0.id == id }) { hostFilter = id }
    syncOwnRelays()
    phase = .main
    if !localNetworkNoteShown { needsLocalNetworkNote = true }
    #if DEBUG
      MarketplaceGallery.open(in: self)
    #endif
  }

  func continueAfterLocalNetworkNote() {
    defaults.set(true, forKey: "localNetworkNoteShown")
    needsLocalNetworkNote = false
    startHosts()
  }

  /// Whether the local network note was shown, which it is once, before the first direct connection.
  var localNetworkNoteShown: Bool { defaults.bool(forKey: "localNetworkNoteShown") }

  func markLocalNetworkNoteShown() {
    defaults.set(true, forKey: "localNetworkNoteShown")
  }

  /// The name this device gives a host it pairs with: the one chosen in Settings, else the
  /// suggested one.
  var deviceName: String { chosenDeviceName ?? suggestedDeviceName }

  /// The account's name with the model, as "Amigoer's iPhone", or the model alone: iOS gives apps
  /// the user's own name for the device only with an entitlement.
  var suggestedDeviceName: String {
    let model = UIDevice.current.model
    guard let name = account.account?.profile.name else { return model }
    return String(localized: "\(name)'s \(model)")
  }

  /// A channel that pairs with the host of `code`, as this device; the host is kept once it adds
  /// the device.
  func pairingChannel(_ code: PairingCode) -> RemoteChannel {
    let deviceKeys = deviceKeys
    return RemoteChannel(
      pairing: code, device: PairingDevice(name: deviceName, model: UIDevice.current.model), client: client,
      deviceKey: { try deviceKeys.key() }, store: knownHosts, relay: account.relayAccess,
      account: account.signedInId.read, cellularOnly: cellularOnly, peers: peerSystem)
  }

  /// 为未登录 daemon 代签发并挂载账号凭证的执行结果。
  enum DaemonAttachOutcome {
    case notNeeded
    case attached(accountId: String)
    case deviceLimit(devices: Int?, maxDevices: Int?)
    case otherAccount
    case failed
  }

  /// 判断当前客户端是否需要为目标未登录 daemon 代签发账号并纳入设备额度（纯自建中继豁免）。
  func needsDaemonAccountAttach(_ snapshot: DaemonAttachSnapshot?) -> Bool {
    guard !localMode, account.isSignedIn, let snapshot else { return false }
    guard snapshot.account == nil else { return false }
    guard snapshot.features.contains(accountAttachFeature) else { return false }
    guard let daemon = snapshot.daemon, !daemon.ownRelayOnly else { return false }
    return true
  }

  /// 为目标未登录 daemon 申请独立凭证并通过加密通道挂载；任一失败、并发撞车或取消场景均立即吊销 refresh token。
  func attachDaemonAccount(
    on channel: RemoteChannel,
    snapshot: DaemonAttachSnapshot,
    mode: DaemonDelegationMode
  ) async -> DaemonAttachOutcome {
    guard needsDaemonAccountAttach(snapshot), let daemon = snapshot.daemon else { return .notNeeded }
    let delegated: DelegatedDaemon
    do {
      delegated = try await account.delegateDaemon(clientInfo: daemon.clientInfo, mode: mode)
    } catch let error as AccountServiceError where error.code == "device_limit" {
      return .deviceLimit(devices: error.devices, maxDevices: error.maxDevices)
    } catch {
      return .failed
    }

    var keepToken = false
    defer {
      if !keepToken {
        account.revokeDaemonInBackground(delegated.refreshToken)
      }
    }

    do {
      let result = try await HostClient(channel: channel).accountAttach(delegated)
      switch result.status {
      case .attached:
        keepToken = true
        await channel.markDaemonAccountAttached(delegated.account.id)
        Task { await account.refresh() }
        return .attached(accountId: delegated.account.id)
      case .alreadySignedIn:
        if let existingAccount = result.accountId {
          await channel.markDaemonAccountAttached(existingAccount)
        }
        return .notNeeded
      case .otherAccount:
        return .otherAccount
      case .unsupported:
        return .notNeeded
      }
    } catch {
      return .failed
    }
  }

  /// Adds the host a pairing channel was welcomed by, in place of the one with its key, and goes on
  /// on that channel.
  func added(_ host: KnownHost, on channel: RemoteChannel) -> HostModel {
    if let old = allHosts.first(where: { $0.id == host.id }) {
      old.stop()
      allHosts.removeAll { $0.id == old.id }
    }
    let model = HostModel(
      info: host.info, channel: channel, deviceName: host.deviceName, deviceCache: deviceCache,
      drafts: draftStore)
    model.app = self
    model.remember(host)
    allHosts.append(model)
    syncOwnRelays()
    model.start()
    model.setForeground(foreground)
    return model
  }

  /// The account's computers the relay lists, the ones this device has among them.
  /// Queries `main` plus active verified regional nodes (including SPKI-pinned bare-IP nodes)
  /// and automatically heals offline already-paired hosts whose public key matches.
  func accountHosts() async -> AccountHosts {
    #if DEBUG
      if PairingGallery.isOn { return .listed(PairingGallery.listed) }
    #endif
    if account.services.relay == TuttiWorkspace.origin {
      guard let id = account.signedInId.value else { return .signedOut }
      await account.refresh()
      guard let hosts = await account.core.machines(owner:id) else { return .unavailable }
      return .listed(hosts.compactMap { host in
        guard let relay = host.relay else { return nil }
        return AccountHost(relayId:relay.id,publicKey:host.publicKey,name:host.name,platform:"linux",relays:relay.urls)
      })
    }
    let access = account.relayAccess
    guard account.relayOn else { return .unavailable }
    guard let token = await access.token(nil) else { return .signedOut }
    var endpoints = await account.regions.discoveryEndpoints()
    var result = await Discovery.accountHosts(endpoints: endpoints, token: token, paired: [])
    if result == .signedOut, let fresh = await access.token(token), fresh != token {
      endpoints = await account.regions.discoveryEndpoints()
      result = await Discovery.accountHosts(endpoints: endpoints, token: fresh, paired: [])
    }
    if case .listed(let discovered) = result {
      await healOfflineHosts(from: discovered)
    }
    return result
  }

  /// Auto-heals already-paired offline hosts discovered under the current account by updating
  /// their stored official relay metadata, seeding verified regional endpoints, and waking them.
  private func healOfflineHosts(from discovered: [AccountHost]) async {
    guard !discovered.isEmpty else { return }
    let main = account.services.relay
    let byHostId = Dictionary(
      discovered.map { (KnownHost.deviceId($0.publicKey), $0) },
      uniquingKeysWith: { first, _ in first })
    for host in allHosts where host.state != .connected {
      guard let match = byHostId[host.id], let remote = host.remote else { continue }
      await remote.healDiscoveredRelay(from: match, main: main)
    }
  }

  /// Every computer of the account with its state: the relay's list and the account's clients
  /// read at once; nil when the account's clients could not be read.
  func accountComputers() async -> (rows: [AccountComputer], relay: AccountHosts)? {
    async let listing = accountHosts()
    async let reading = account.clients()
    let relay = await listing
    guard let clients = try? await reading else { return nil }
    let listed: [AccountHost]? = if case .listed(let hosts) = relay { hosts } else { nil }
    var known = knownHosts.hosts
    #if DEBUG
      // A gallery's hosts are drawn from fixtures, not kept.
      if PairingGallery.isOn {
        known = PairingGallery.known
      } else if known.isEmpty {
        known = allHosts.map { KnownHost(name: $0.info.name, publicKey: Data($0.id.utf8), addresses: []) }
      }
    #endif
    return (
      AccountComputer.merge(listed: listed, clients: clients, known: known, account: account.signedInId.value), relay
    )
  }

  /// Saves or updates the primary self-hosted relay discovery link (keys stay isolated in Keychain).
  func saveOwnRelayDiscovery(_ link: OwnRelay.Link) throws {
    _ = try ownRelayDiscoveryStore.save(link)
    ownRelayDiscoveries = (try? ownRelayDiscoveryStore.list()) ?? []
    ownRelayDiscoveryRevision += 1
  }

  /// Adds a new self-hosted relay discovery entry to Keychain (up to 8 entries, isolated per-relay keys).
  @discardableResult
  func addOwnRelayDiscovery(_ link: OwnRelay.Link, alias: String? = nil) throws -> OwnRelayDiscoverySummary {
    let added = try ownRelayDiscoveryStore.add(link, alias: alias)
    ownRelayDiscoveries = (try? ownRelayDiscoveryStore.list()) ?? []
    ownRelayDiscoveryRevision += 1
    return added
  }

  /// Updates an existing self-hosted relay discovery entry by `id`.
  @discardableResult
  func updateOwnRelayDiscovery(
    id: String,
    link: OwnRelay.Link? = nil,
    alias: String?? = nil
  ) throws -> OwnRelayDiscoverySummary {
    let updated = try ownRelayDiscoveryStore.update(id: id, link: link, alias: alias)
    ownRelayDiscoveries = (try? ownRelayDiscoveryStore.list()) ?? []
    ownRelayDiscoveryRevision += 1
    return updated
  }

  /// Removes a single saved self-hosted relay discovery entry and deletes its isolated Keychain key.
  func removeOwnRelayDiscovery(id: String) {
    try? ownRelayDiscoveryStore.remove(id: id)
    ownRelayDiscoveries = (try? ownRelayDiscoveryStore.list()) ?? []
    ownRelayDiscoveryRevision += 1
  }

  /// Clears all saved self-hosted relay discovery entries from Keychain.
  func clearOwnRelayDiscovery() {
    try? ownRelayDiscoveryStore.clearAll()
    ownRelayDiscoveries = []
    ownRelayDiscoveryRevision += 1
  }

  /// Queries all saved self-hosted discovery relays independently (sending each relay ONLY its own
  /// access key) and deduplicates discovered hosts by `relayId`.
  func multiOwnRelayHosts(includePaired: Bool = false) async -> MultiOwnRelayHosts {
    let saved = (try? ownRelayDiscoveryStore.links()) ?? []
    guard !saved.isEmpty else { return MultiOwnRelayHosts() }
    let paired: Set<Data> =
      includePaired ? [] : Set(knownHosts.hosts.filter { !$0.wasRemoved }.map(\.publicKey))
    return await Discovery.ownRelayHosts(links: saved.map(\.link), paired: paired)
  }

  /// Queries saved self-hosted discovery relays and returns the aggregated `OwnRelayHosts` summary.
  func ownRelayHosts(includePaired: Bool = false) async -> OwnRelayHosts {
    let multi = await multiOwnRelayHosts(includePaired: includePaired)
    return multi.summary
  }

  /// Pairs with one of the account's computers through the relay, comparing a code; the computer
  /// is kept once its owner adds this device. With `group`, its code is one of several shown as one.
  /// 同样支持自建中继免账号发现来源（未登录时 `client.account == nil`）。
  func accountPairing(_ host: AccountHost, group: PairGroup? = nil) -> AccountPairing {
    let deviceKeys = deviceKeys
    var client = client
    client.account = account.signedInId.value
    return AccountPairing(
      host: host, group: group, device: PairingDevice(name: deviceName, model: UIDevice.current.model),
      client: client, deviceKey: { try deviceKeys.key() }, store: knownHosts, relay: account.relayAccess)
  }

  /// Connects to a computer an account pairing added, in place of one with its key.
  @discardableResult
  func added(_ host: KnownHost) -> HostModel {
    let deviceKeys = deviceKeys
    let channel = RemoteChannel(
      host: host, client: client, deviceKey: { try deviceKeys.key() }, store: knownHosts, relay: account.relayAccess,
      account: account.signedInId.read, cellularOnly: cellularOnly, peers: peerSystem)
    return added(host, on: channel)
  }

  /// Shows the hosts once a pairing that started on the welcome page is done.
  func showHosts() {
    if !hosts.isEmpty { finishWelcome() }
  }

  /// Leaves the welcome pages for the tabs, with or without a host, where the next launch opens too.
  func finishWelcome() {
    defaults.set(true, forKey: "welcomeFinished")
    phase = .main
  }

  /// Connects to every host not yet connecting, once the app is in front and the local network
  /// note was shown.
  private func startHosts() {
    guard foreground, localNetworkNoteShown else { return }
    allHosts.forEach { $0.start() }
  }

  /// In the background a dropped connection waits for the foreground before it is made again.
  func setForeground(_ foreground: Bool) {
    guard self.foreground != foreground else { return }
    self.foreground = foreground
    // While iOS still runs the app after it leaves, the hosts hear the background pace and their
    // pings are answered, so a quick switch keeps the connections.
    if foreground { endBackgroundTask() } else { holdBackgroundTask() }
    // Written before the app is suspended; back in front, what a locked phone refused is tried again.
    deviceCache.flush()
    draftStore.flush()
    if !foreground {
      // Flush host signing keys, ensure dedicated Live Activity key, write the final local Live
      // Activity snapshot, and lock local writes BEFORE informing hosts that the app entered the
      // background so incoming APNs handover updates never race local writes.
      NotificationsModel.shared.prepareForBackground()
    }
    allHosts.forEach { $0.setForeground(foreground) }
    Task { [regions = account.regions] in await regions.setForeground(foreground) }
    if foreground {
      startHosts()
      receiveShares()
      if account.isSignedIn { Task { await account.refresh() } }
      Task.detached(priority: .utility) { DeviceKeyStore.shared.ensureSharedKeychain() }
      Task { await NotificationsModel.shared.cameForward() }
      NotificationsModel.shared.syncLiveActivitiesNow(force: false)
    }
  }

  private func holdBackgroundTask() {
    guard backgroundTask == .invalid else { return }
    backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Keep connections") { [weak self] in
      self?.endBackgroundTask()
    }
  }

  private func endBackgroundTask() {
    guard backgroundTask != .invalid else { return }
    UIApplication.shared.endBackgroundTask(backgroundTask)
    backgroundTask = .invalid
  }

  func host(_ id: String) -> HostModel? { hosts.first { $0.info.id == id } }

  /// Bot IDs across all paired hosts whose project work sessions are hidden from project lists.
  var hiddenProjectBotIds: Set<String> {
    var ids: Set<String> = []
    for host in hosts {
      for bot in host.bots where !bot.showsWorkInProjects {
        ids.insert(bot.id)
      }
    }
    return ids
  }

  /// Resolves the owning Bot and its home host for a session's Bot metadata, checking `homeHostId`
  /// first and falling back to `fallbackHost` or any paired host.
  func resolveBot(for ref: BotSessionRef, fallbackHost: HostModel) -> (bot: BotView, host: HostModel)? {
    if let homeId = ref.homeHostId, let home = host(homeId), let bot = home.bot(ref.botId) {
      return (bot, home)
    }
    if let bot = fallbackHost.bot(ref.botId) {
      return (bot, fallbackHost)
    }
    for candidate in hosts {
      if let bot = candidate.bot(ref.botId) {
        return (bot, candidate)
      }
    }
    return nil
  }

  /// 在首页编辑电脑顺序时重排当前可见主机，同时保留其他账号主机的原槽位。
  func moveHosts(from source: IndexSet, to destination: Int) {
    let shownIds = hosts.map(\.id)
    hostOrder = HomeSequenceOrder.move(from: source, to: destination, shownIds: shownIds, savedOrder: hostOrder)
  }

  /// 在首页平铺模式编辑顺序时跨主机重排项目并写入本机持久化顺序。
  func moveFlatProjects(_ shownIds: [String], from source: IndexSet, to destination: Int) {
    homeFlatProjectOrder = HomeSequenceOrder.move(
      from: source, to: destination, shownIds: shownIds, savedOrder: homeFlatProjectOrder
    )
  }

  /// 将当前可见的平铺顺序写入本机自定义序列，避免从最近活跃或名称排序切入拖拽时列表跳变。
  func seedFlatProjectOrder(_ shownIds: [String]) {
    homeFlatProjectOrder = HomeSequenceOrder.seed(shownIds: shownIds, savedOrder: homeFlatProjectOrder)
  }

  /// This device's id on every host, which the hosts derive from its key.
  var deviceId: String? { (try? deviceKeys.key()).map { KnownHost.deviceId($0.publicKey) } }

  /// The stack that pages are pushed on: shared by `TabsMain`'s outer `NavigationStack` on iPhone
  /// and `SplitMain`'s detail column on iPad.
  private var stack: AppSection { .sessions }

  /// Pushes a page on the stack in front.
  func open(_ route: AppRoute) {
    pendingExternalBackfill = nil
    // Dismiss any active keyboard before pushing so it does not linger over the pushed screen
    // or collide with SwiftUI keyboard safe-area layout when popping back.
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    paths[stack, default: []].append(route)
  }

  /// Pops the stack in front to its root.
  func popToRoot() {
    pendingExternalBackfill = nil
    paths[stack] = []
  }

  /// 判断当前前端导航栈中紧邻栈顶之下的上一级页面是否为指定路由，用于避免重复压栈。
  func isDirectlyBelowCurrent(_ route: AppRoute) -> Bool {
    guard let path = paths[stack], path.count >= 2 else { return false }
    return path[path.count - 2] == route
  }

  /// Opens New session: a pushed page on iPhone, a sheet over the page in front on iPad.
  func startNewSession(_ target: NewSessionTarget = NewSessionTarget()) {
    if regular { newSession = target } else { open(.newSession(target)) }
  }

  /// Opens the session New session started, in place of New session itself.
  func openStarted(_ ref: SessionRef) {
    pendingExternalBackfill = nil
    prefetch(ref)
    if regular {
      newSession = nil
      open(ref, regular: true)
    } else {
      var path = paths[stack] ?? []
      if !path.isEmpty { path.removeLast() }
      path.append(.session(ref))
      paths[stack] = path
    }
  }

  /// Opens a session: beside the list on iPad, pushed on the section in front on iPhone.
  func open(_ ref: SessionRef, regular: Bool) {
    prefetch(ref)
    if regular {
      pendingExternalBackfill = nil
      section = .sessions
      paths[.sessions] = []
      selection = ref
    } else {
      open(.session(ref))
    }
  }

  /// Preserves the active screen across live compact <-> regular transitions (such as folding or
  /// unfolding iPhone Duo or resizing an iPad split window) so open sessions and pushed routes
  /// never drop back to root.
  func adaptNavigation(toRegular nextRegular: Bool) {
    guard regular != nextRegular else { return }
    regular = nextRegular
    if nextRegular {
      // Compact -> Regular (unfolding): promote a single root-level pushed session into
      // SplitMain's selection; pushed routes on non-Sessions tabs already live in `paths[.sessions]`.
      if section == .sessions {
        if let stack = paths[.sessions], stack.count == 1, case .session(let ref) = stack[0] {
          selection = ref
          paths[.sessions] = []
        }
      } else if !(paths[.sessions]?.isEmpty ?? true) {
        selection = nil
      }
    } else {
      // Regular -> Compact (folding): move the selected session onto the shared compact
      // NavigationStack so TabsMain opens on the exact same screen.
      if let ref = selection {
        selection = nil
        let existing = paths[.sessions] ?? []
        paths[.sessions] = [.session(ref)] + existing
        section = .sessions
      }
    }
  }

  /// Asks the host for a session as soon as it is tapped, before its screen is laid out.
  func prefetch(_ ref: SessionRef) {
    star.countOpen()
    host(ref.hostId)?.session(ref.sessionId).prefetch()
  }

  /// Opens a task's page on the stack in front.
  func open(_ task: TaskRef) {
    open(.task(task))
  }

  /// Opens a Bot's main coordinator chat on the stack in front.
  func open(_ bot: BotRef) {
    open(.bot(bot))
  }

  /// Total number of Bots across all visible paired computers.
  var totalBotCount: Int {
    hosts.reduce(0) { $0 + $1.bots.count }
  }

  /// Opens the document a round of a task handed in, for review, over the page in front.
  func openDocument(of task: TaskRef, roundId: String) {
    open(.taskDocument(task, roundId: roundId))
  }

  /// 处理来自小组件、灵动岛或推送通知的深链：`kettu://usage?host=<id>`、
  /// `kettu://session?host=<id>&id=<id>`、`kettu://task?host=<id>&id=<id>`、`kettu://routines?host=<id>` 或配对链接。
  func handle(_ url: URL, regular: Bool) {
    if openPairing(url) { return }
    guard url.scheme == "kettu", let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
    let query = Dictionary(
      (parts.queryItems ?? []).compactMap { item in item.value.map { (item.name, $0) } },
      uniquingKeysWith: { a, _ in a })
    switch url.host() {
    case "home":
      section = .sessions
      popToRoot()
    case "overview":
      section = .sessions
      open(.overview)
    case "pairing":
      openedPairing = PairingStart()
    case "usage":
      openExternalUsage(hostId: query["host"])
    case "routines":
      openExternalRoutines(hostId: query["host"])
    case "session":
      guard let hostId = query["host"], let id = query["id"], host(hostId) != nil else { return }
      openExternalSession(hostId: hostId, sessionId: id, regular: regular, hintRoutine: query["kind"] == "routine")
    case "task":
      guard let hostId = query["host"], let id = query["id"], host(hostId) != nil else { return }
      openExternalTask(hostId: hostId, taskId: id, regular: regular)
    case "new-session":
      section = .sessions
      startNewSession()
    default: break
    }
  }

  /// 外部入口（通知、灵动岛、小组件、分享）打开会话：按归属合成容器返回栈并保留热启动上下文。
  func openExternalSession(hostId: String, sessionId: String, regular: Bool, hintRoutine: Bool = false) {
    guard let host = host(hostId) else { return }
    let ref = SessionRef(hostId: hostId, sessionId: sessionId)
    prefetch(ref)
    let context = externalSessionContext(host: host, sessionId: sessionId)

    if regular {
      pendingExternalBackfill = nil
      if let context, context.origin == .botMain, let botId = context.botId, context.botKnown {
        let homeId = context.botHomeHostId ?? hostId
        section = .sessions
        selection = nil
        let botRoute = AppRoute.bot(BotRef(hostId: homeId, botId: botId))
        if let chatId = context.botChatId, !chatId.isEmpty {
          paths[.sessions] = [botRoute, .botChat(BotChatRoute(hostId: homeId, botId: botId, chatId: chatId))]
        } else {
          paths[.sessions] = [botRoute]
        }
        return
      }
      section = .sessions
      paths[.sessions] = []
      selection = ref
      return
    }

    if let foldKey = ExternalNavigationPlanner.projectFoldKeyToExpand(
      context: context, projectStyle: homeProjectStyle)
    {
      folds.set(key: foldKey, open: true)
    }

    let action = ExternalNavigationPlanner.planSession(
      currentTab: section.externalTab,
      currentStacks: externalStacks(),
      hostId: hostId,
      sessionId: sessionId,
      context: context,
      hintRoutine: hintRoutine,
      projectStyle: homeProjectStyle)
    applyExternalNavigation(action, backfillSession: (hostId: hostId, sessionId: sessionId))
  }

  /// 外部入口打开 Workflow 任务页：已知所属项目时将项目页合成在返回栈下方。
  func openExternalTask(hostId: String, taskId: String, regular: Bool) {
    guard let host = host(hostId) else { return }
    if regular {
      pendingExternalBackfill = nil
      section = .sessions
      selection = nil
      paths[.sessions] = [.task(TaskRef(hostId: hostId, taskId: taskId))]
      return
    }

    let projectPath = host.tasks[taskId]?.projectPath
    let projectKnown = projectPath.map { isActiveProject(host: host, path: $0) } ?? false
    let action = ExternalNavigationPlanner.planTask(
      currentTab: section.externalTab,
      currentStacks: externalStacks(),
      hostId: hostId,
      taskId: taskId,
      projectPath: projectPath,
      projectKnown: projectKnown)
    applyExternalNavigation(action, backfillSession: nil)
  }

  /// 外部入口打开用量页：优先切到 Usage Tab 根页，仅在当前筛选为其他电脑时压入单主机页。
  func openExternalUsage(hostId: String?) {
    pendingExternalBackfill = nil
    let needsScopedPush = ExternalNavigationPlanner.needsHostScopedPush(
      targetHostId: hostId, currentHostFilter: hostFilter)
    section = .usage
    if regular { selection = nil }
    paths[.sessions] = needsScopedPush ? [.usage(hostId: hostId)] : []
  }

  /// 外部入口打开例行任务页：优先切到 Routines Tab 根页，仅在当前筛选为其他电脑时压入单主机页。
  func openExternalRoutines(hostId: String?) {
    pendingExternalBackfill = nil
    let needsScopedPush = ExternalNavigationPlanner.needsHostScopedPush(
      targetHostId: hostId, currentHostFilter: hostFilter)
    section = .routines
    if regular { selection = nil }
    paths[.sessions] = needsScopedPush ? [.routines(hostId: hostId)] : []
  }

  /// 冷启动时因缺少本地缓存而先以单层打开的外部会话，在拉取到摘要或详情后静默补齐所属父级页。
  func backfillExternalSessionIfNeeded(hostId: String, sessionId: String, sessionView: SessionView? = nil) {
    guard !regular,
      let pending = pendingExternalBackfill,
      pending.hostId == hostId,
      pending.sessionId == sessionId
    else { return }
    guard section == pending.section, let host = host(hostId) else {
      pendingExternalBackfill = nil
      return
    }
    let currentStack = paths[.sessions] ?? []
    guard currentStack.count == 1 else {
      pendingExternalBackfill = nil
      return
    }
    guard let context = externalSessionContext(host: host, sessionId: sessionId, sessionView: sessionView) else {
      return
    }
    if let foldKey = ExternalNavigationPlanner.projectFoldKeyToExpand(
      context: context, projectStyle: homeProjectStyle)
    {
      folds.set(key: foldKey, open: true)
    }
    guard
      let planned = ExternalNavigationPlanner.backfillSession(
        tab: pending.section.externalTab,
        currentStack: currentStack.map(\.externalRoute),
        context: context,
        projectStyle: homeProjectStyle)
    else {
      // 若已拿到完整摘要仍无需补栈（如项目已删除或跨 Tab 属于 Routine），停止等待避免重复计算。
      if host.summaries[sessionId] != nil,
        context.origin != .routine || context.routineId != nil
      {
        pendingExternalBackfill = nil
      }
      return
    }

    let parentRoutes = planned.dropLast().compactMap(appRoute(for:))
    guard !parentRoutes.isEmpty else {
      pendingExternalBackfill = nil
      return
    }
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction) {
      paths[.sessions] = parentRoutes + currentStack
    }
    pendingExternalBackfill = nil
  }

  private struct PendingExternalBackfill: Equatable {
    var section: AppSection
    var hostId: String
    var sessionId: String
  }

  private func applyExternalNavigation(
    _ action: ExternalNavigationAction,
    backfillSession: (hostId: String, sessionId: String)?
  ) {
    switch action {
    case .keepCurrent:
      return
    case .replace(let tab, let plannedStack, let needsBackfill):
      UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
      let targetSection = AppSection(tab)
      let existingStack = section == targetSection ? (paths[.sessions] ?? []) : []
      let resolved = resolveAppRoutes(plannedStack, preservingFrom: existingStack)
      section = targetSection
      paths[.sessions] = resolved
      if needsBackfill, let backfillSession {
        pendingExternalBackfill = PendingExternalBackfill(
          section: targetSection, hostId: backfillSession.hostId, sessionId: backfillSession.sessionId)
      } else {
        pendingExternalBackfill = nil
      }
    }
  }

  private func externalStacks() -> [ExternalNavTab: [ExternalNavRoute]] {
    [section.externalTab: (paths[.sessions] ?? []).map(\.externalRoute)]
  }

  /// 将纯逻辑规划结果还原为真实 `AppRoute` 数组，并无损保留与现有栈重合的前缀节点。
  private func resolveAppRoutes(_ planned: [ExternalNavRoute], preservingFrom existing: [AppRoute]) -> [AppRoute] {
    var prefixCount = 0
    let limit = min(planned.count, existing.count)
    while prefixCount < limit, existing[prefixCount].externalRoute == planned[prefixCount] {
      prefixCount += 1
    }
    let preserved = Array(existing.prefix(prefixCount))
    let appended = planned.dropFirst(prefixCount).compactMap(appRoute(for:))
    return preserved + appended
  }

  private func appRoute(for route: ExternalNavRoute) -> AppRoute? {
    switch route {
    case .project(let hostId, let path):
      .project(hostId: hostId, path: path)
    case .noProject(let hostId):
      .noProject(hostId: hostId)
    case .session(let hostId, let sessionId):
      .session(SessionRef(hostId: hostId, sessionId: sessionId))
    case .task(let hostId, let taskId):
      .task(TaskRef(hostId: hostId, taskId: taskId))
    case .bot(let hostId, let botId):
      .bot(BotRef(hostId: hostId, botId: botId))
    case .botChat(let hostId, let botId, let chatId):
      .botChat(BotChatRoute(hostId: hostId, botId: botId, chatId: chatId))
    case .routine(let hostId, let routineId):
      .routine(hostId: hostId, routineId: routineId)
    case .routineRun(let hostId, let sessionId):
      routineRunRef(hostId: hostId, sessionId: sessionId).map(AppRoute.routineRun)
        ?? .session(SessionRef(hostId: hostId, sessionId: sessionId))
    case .other:
      nil
    }
  }

  private func isActiveProject(host: HostModel, path: String) -> Bool {
    guard !path.isEmpty else { return false }
    return host.projects.contains { $0.path == path && $0.archivedAt == nil }
  }

  /// 从主机缓存摘要或会话详情提取外部路由所需的归属上下文。
  private func externalSessionContext(
    host: HostModel,
    sessionId: String,
    sessionView: SessionView? = nil
  ) -> ExternalSessionContext? {
    let summary = host.summaries[sessionId]
    guard summary != nil || sessionView != nil else { return nil }
    let origin = summary?.origin ?? sessionView?.origin ?? .user
    let projectPath = summary?.projectPath ?? sessionView?.projectPath ?? ""
    let projectKnown = isActiveProject(host: host, path: projectPath)
    // 仅有 SessionView 且未命中项目列表时，无法判断是否为 scratch 无项目会话，暂等摘要同步后再补栈。
    if summary == nil, (origin == .user || origin == .subagent), !projectKnown {
      return nil
    }
    let botRef = summary?.bot ?? sessionView?.bot
    let botId = botRef?.botId
    let botHomeHostId = botRef?.homeHostId
    let resolvedBotHomeId = botHomeHostId ?? host.id
    let resolvedBot = botId.flatMap { self.host(resolvedBotHomeId)?.bot($0) }
    let botKnown = resolvedBot != nil
    let botChatId = origin == .botMain ? resolvedBot?.chat(forSessionId: sessionId)?.id : nil
    let routineId = sessionView?.routine?.routineId ?? routineMatch(hostId: host.id, sessionId: sessionId)?.routine.id
    return ExternalSessionContext(
      hostId: host.id,
      sessionId: sessionId,
      origin: origin,
      projectPath: projectPath,
      scratch: summary?.scratch ?? false,
      parentId: summary?.parentId ?? sessionView?.parentId,
      taskId: summary?.task?.taskId,
      botId: botId,
      botHomeHostId: botHomeHostId,
      botChatId: botChatId,
      routineId: routineId,
      projectKnown: projectKnown,
      botKnown: botKnown)
  }

  /// 在已拉取的例行任务列表中反查与某运行会话匹配的 Routine 与 RoutineRun。
  private func routineMatch(hostId: String, sessionId: String) -> (routine: Routine, run: RoutineRun)? {
    guard let routines = requests.routines.lists[hostId]?.routines else { return nil }
    for routine in routines {
      if let active = routine.activeRun, active.sessionId == sessionId {
        return (routine, active)
      }
      if let last = routine.lastRun, last.sessionId == sessionId {
        return (routine, last)
      }
    }
    return nil
  }

  private func routineRunRef(hostId: String, sessionId: String) -> RoutineRunRef? {
    guard let host = host(hostId), let match = routineMatch(hostId: hostId, sessionId: sessionId) else { return nil }
    return RoutineRunRef(host: host, routine: match.routine, run: match.run, sessionId: sessionId)
  }

  /// Takes a pairing link, `https://kettu.sh/pair#<code>`, which iOS opens Kettu with in place of
  /// Safari; false for any other URL. The pairing page reads the code from the fragment, or opens
  /// the scanner when there is none.
  @discardableResult
  func openPairing(_ url: URL) -> Bool {
    if url.scheme == "kettu", url.host() == "pairing" {
      openedPairing = PairingStart()
      return true
    }
    guard url.scheme == "https", url.host() == "kettu.sh", url.path() == "/pair" || url.path().hasPrefix("/pair/")
    else { return false }
    openedPairing = PairingStart(link: url.fragment().flatMap { $0.isEmpty ? nil : $0 })
    return true
  }

  /// Stops reaching a host and forgets it on this device; on the host only the notifications to
  /// this device stop. With no host left and no account, the app starts over at the welcome page,
  /// as on first launch.
  func remove(_ host: HostModel) {
    // The host stops notifying this device first, while it can still be told.
    Task {
      await NotificationsModel.shared.forget(host)
      host.stop()
    }
    host.deleteCache()
    agentInbox.removeHost(host.id)
    allHosts.removeAll { $0.id == host.id }
    let removedId = host.id
    let remainingOwnRelays = allHosts.flatMap(\.ownRelayEndpoints)
    Task {
      await account.regions.removeHost(removedId)
      await account.regions.registerOwnRelays(remainingOwnRelays)
    }
    if selection?.hostId == host.id { selection = nil }
    if hostFilter == host.id { hostFilter = nil }
    hostOrder = HomeSequenceOrder.removing(host.id, from: hostOrder)
    let prefix = "\(host.id)/"
    if homeFlatProjectOrder.contains(where: { $0.hasPrefix(prefix) }) {
      homeFlatProjectOrder.removeAll { $0.hasPrefix(prefix) }
    }
    let beforeFocus = focusedSession
    sessionFocusStack.removeAll { $0.ref.hostId == host.id }
    if focusedSession != beforeFocus, foreground {
      NotificationsModel.shared.syncLiveActivitiesNow(force: true)
    }
    if allHosts.isEmpty && !account.isSignedIn {
      defaults.set(false, forKey: "welcomeFinished")
      phase = .welcome
    }
    if host.remote != nil {
      do {
        try knownHosts.remove(host.id)
      } catch {
        // It comes back on the next launch; there is nothing on screen to retry from.
        Logger(subsystem: "cn.sparkon.tutti.ios", category: "hosts").error(
          "Could not forget a host: \(error.localizedDescription)")
      }
    }
  }

  /// Archives a session, closes it if it is open, and offers to undo for a few seconds; with
  /// `subSessions` false what hangs under it stays in the list.
  func archive(_ host: HostModel, _ summary: SessionSummary, subSessions: Bool = true) {
    let note = Toast(message: String(localized: "Archived \u{201C}\(summary.shownTitle)\u{201D}")) {
      host.unarchive(summary.id)
    }
    host.archive(summary.id, subSessions: subSessions) { [weak self] in
      if self?.toast?.id == note.id { self?.toast = nil }
    }
    if selection == SessionRef(hostId: host.id, sessionId: summary.id) { selection = nil }
    toast = note
  }
}

extension UIDevice {
  /// Canonical OS platform string reported in remote hellos, account client registration, and
  /// problem reports (e.g. `"iOS 27.3"` or `"iPadOS 27.3"`).
  var canonicalPlatform: String {
    DevicePlatform.appleClient(
      systemName: systemName, systemVersion: systemVersion, isPad: userInterfaceIdiom == .pad)
  }
}

extension KnownHost {
  /// The host as the lists show it; the protocol does not say whether a Mac is a laptop.
  var info: HostInfo {
    let system = platform.map(DevicePlatform.name).flatMap { $0.isEmpty ? nil : $0 }
    let isLinux = platform.flatMap(DevicePlatform.family) == .linux
    let main = CloudServices.current.relay
    return HostInfo(
      id: id, name: name, kind: isLinux ? .server : .desktop, system: system, version: version,
      ownRelay: relay?.ownEndpoint(main: main)?.url)
  }
}

/// A short note at the bottom of the screen, with an action that undoes what it reports.
struct Toast: Identifiable {
  let id = UUID()
  let message: String
  /// The action's name; Undo unless it says.
  var action: String?
  /// How long it stays.
  var seconds: Double = 5
  let undo: () -> Void
}
