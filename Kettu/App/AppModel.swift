import KettuKit
import KettuP2P
import Network
import Observation
import SwiftUI
import UIKit
import os

/// A session on one of the hosts, as the list and the navigation name it.
nonisolated struct SessionRef: Hashable, Codable {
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
  var section: AppSection = .home
  /// 每个 Tab 导航栈当前压入的路由序列（iPhone 按 Tab 分栈，iPad 详情列统一使用 `.sessions`）。
  var paths: [AppSection: [AppRoute]] = [:]
  /// The Bot chat last archived or deleted from its row on Home, for a page that shows it.
  var botChatGone: BotChatGone?
  var botChatAsked: BotChatAsked?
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
  /// Home lists projects as a tree their sessions open in, so a session opened from outside goes
  /// back to Home with its project open rather than to a project's page.
  let homeProjectStyle = HomeProjectStyle.tree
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
  /// The list beside the page was touched last, so what opens next takes the page's place.
  @ObservationIgnored var listActs = false
  /// Home's sessions are being chosen, to act on many at once.
  var selectingSessions = false
  /// The Bots nobody uses are being gone through.
  var cleaningBots = false
  /// This device has a network at all.
  private(set) var online = true
  /// What Home is narrowed to, until Kettu starts again.
  var homeOnly = HomeOnly.all
  /// The computer a project is being opened on, over the page in front.
  var addingProject: AddProjectTarget?
  /// 平铺模式下本机保存的跨主机项目自定义拖拽顺序（key 为 `hostId/projectPath` 或 `hostId/:none`）。
  var homeFlatProjectOrder: [String] =
    UserDefaults.standard.stringArray(forKey: HomeDisplayStorageKeys.flatProjectOrder) ?? []
  {
    didSet { defaults.set(homeFlatProjectOrder, forKey: HomeDisplayStorageKeys.flatProjectOrder) }
  }
  /// Local drag order for cross-computer projects inside Home's Pinned section (keys are `hostId/projectPath`).
  var homePinnedProjectOrder: [String] =
    UserDefaults.standard.stringArray(forKey: "homePinnedProjectOrder") ?? []
  {
    didSet { defaults.set(homePinnedProjectOrder, forKey: "homePinnedProjectOrder") }
  }
  /// Which parents on Home are folded, as the user left them.
  let folds = HomeFolds()
  /// The iPad's layout, where every page is pushed on the detail column.
  private(set) var regular = false
  /// You stands in the list's place beside the page, which its rows open.
  var youInList = false
  /// A tab's root is on screen in the iPad's layout, beside the page or in its place. `SplitMain`
  /// keeps it, since it knows which columns there is room for.
  var splitShowsTabRoot = false
  /// Counts each time You is asked for there, so a list put aside comes back for it.
  private(set) var youAsks = 0
  /// True when `SplitMain` is wide enough (`>= 820pt`) to dock two columns and present sessions
  /// via `selection` beside the sidebar rather than pushing `.session` onto `paths[.home]`.
  var usesSplitSelection = false
  /// The pairing page over the tabs, when it is open.
  var pairing: PairingStart?
  /// Counts the computers added, as Done on the page that says so is tapped, so the page the scanner
  /// was opened from can close too.
  var addedComputers = 0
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
  /// The item whose pin place picker is open from a swipe or button.
  var pinning: PinPickerTarget?
  /// Whether Home's list is currently visible on screen (not covered by a pushed page).
  @ObservationIgnored var homeOnScreen = false
  /// Section headers and project rows currently visible in Home's list, used to decide whether a
  /// pin's new place is out of view and needs a toast with Undo.
  @ObservationIgnored var homeVisibleAnchors: Set<String> = []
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
  /// What of the known hosts' file could not be read, for the notice in the lists.
  private(set) var knownHostsIssue: KnownHostStore.Issue?
  @ObservationIgnored let ownRelayDiscoveryStore = OwnRelayDiscoveryStore()
  @ObservationIgnored private let deviceKeys = DeviceKeyStore.shared
  @ObservationIgnored private var peerSystem: LibDataChannelPeerSystem?
  @ObservationIgnored let deviceCache = DeviceCache()
  /// A read of what was shared is under way, and whether to read once more after it, for a share that
  /// came meanwhile.
  @ObservationIgnored var receivingShares = false
  @ObservationIgnored var receivesSharesAgain = false
  @ObservationIgnored var openedShareIds: Set<UUID> = []
  @ObservationIgnored var hasDeferredBotShares = false
  /// Bumped when shares for an empty Bot chat arrive so an open `BotChatView` applies them at once.
  var sharedInboxRevision = 0

  func retryDeferredBotShares() {
    guard hasDeferredBotShares else { return }
    hasDeferredBotShares = false
    receiveShares()
  }
  @ObservationIgnored let draftStore = DraftStore()
  @ObservationIgnored private let network = NWPathMonitor()
  /// The interfaces and gateways of the last network path, empty while there is none.
  @ObservationIgnored private var lastNetwork: [String]?
  /// 当前是否仅处于蜂窝移动网络（无 Wi-Fi/有线且无 VPN），用于跳过局域网私有直连地址。
  @ObservationIgnored private var cellularOnly = false
  /// Off until the scene first says the app is in front, so a launch in the background, as for a
  /// push or a notification's action, reaches no host of its own accord.
  @ObservationIgnored private(set) var foreground = false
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
    agentInbox.app = self
    ownRelayDiscoveries = (try? ownRelayDiscoveryStore.list()) ?? []
    if defaults.bool(forKey: "welcomeFinished") { phase = .main }
    startKnownHosts()
    // A launch before the first unlock could not read the known hosts.
    // Nor the sign-in and the settings.
    NotificationCenter.default.addObserver(
      forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.readAgain() }
    }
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
        ProjectIconImageCache.trimMemory()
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
    // A protected keychain and an offline account are not empty directories.
    guard let directory = await account.core.directory(for: owner) else { return }
    guard owner == account.signedInId.value else { return }
    let saved = knownHosts.hosts.filter { $0.relay?.urls.contains(TuttiWorkspace.origin) == true }
    for old in saved
    where !directory.contains(where: { $0.id == old.id && $0.account == old.account && $0.relay?.id == old.relay?.id })
    {
      if let model = allHosts.first(where: { $0.id == old.id }) {
        remove(model)
      } else {
        try? knownHosts.remove(old.id)
      }
    }
    for machine in directory {
      if !allHosts.contains(where: { $0.id == machine.id }) {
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
        account.receive(status)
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
    if online != (path.status != .unsatisfied) { online = path.status != .unsatisfied }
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
      if DemoGallery.isOn {
        allHosts = DemoGallery.hosts()
        allHosts.forEach { $0.app = self }
        phase = .main
        DemoGallery.stage(self)
        return
      }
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
      if AgentsGallery.isOn {
        allHosts = AgentsGallery.hosts()
        allHosts.forEach { $0.app = self }
        phase = .main
        AgentsGallery.stage(self)
        return
      }
      if AtLimitGallery.isOn {
        allHosts = AtLimitGallery.hosts()
        allHosts.forEach { $0.app = self }
        phase = .main
        AtLimitGallery.stage(self)
        return
      }
      if BotsGallery.isOn {
        allHosts = BotsGallery.hosts()
        allHosts.forEach { $0.app = self }
        phase = .main
        return
      }
      if ReferenceGallery.isOn {
        allHosts = ReferenceGallery.hosts()
        allHosts.forEach { $0.app = self }
        phase = .main
        ReferenceGallery.stage(self)
        return
      }
      if SubagentGallery.isOn {
        allHosts = SubagentGallery.hosts()
        allHosts.forEach { $0.app = self }
        phase = .main
        SubagentGallery.stage(self)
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
        if UsageGallery.isOn { paths[.home] = [.usage(hostId: nil)] }
        if ArtifactsGallery.isOn { section = .library }
        allHosts.forEach { $0.app = self }
        phase = .main
        if RoutinesGallery.isOn {
          section = .library
          paths[.home] = [.routines(hostId: nil)]
        }
        if HomeGallery.isOn { HomeGallery.stage(self) }
        if YouGallery.isOn { YouGallery.stage(self) }
        if SessionBench.isOn { SessionBench.shared.start(in: self) }
        return
      }
    #endif
    knownHostsIssue = knownHosts.issue
    // Said on the tabs, also when no computer could be read.
    if knownHostsIssue != nil { phase = .main }
    addKnownHosts()
    #if DEBUG
      MarketplaceGallery.open(in: self)
    #endif
  }

  /// Makes a host for each known one that has none yet.
  private func addKnownHosts() {
    var seenIds = Set(allHosts.map(\.id))
    let known = knownHosts.hosts.filter { host in
      (host.relay?.urls.contains(TuttiWorkspace.origin) != true
        || (host.account != nil && host.account == account.signedInId.value))
        && seenIds.insert(host.id).inserted
    }
    guard !known.isEmpty else { return }
    let deviceKeys = deviceKeys
    allHosts += known.map { host in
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
  }

  /// Reads the known hosts again after the whole file could not be read.
  func readKnownHosts() {
    guard case .file = knownHostsIssue else { return }
    knownHosts.reload()
    knownHostsIssue = knownHosts.issue
    if case .file = knownHostsIssue { return }
    addKnownHosts()
    startHosts()
    NotificationsModel.shared.syncAll()
  }

  /// Reads again what a launch before the first unlock could not, once the device is unlocked or
  /// the app is in front, should the notice of the unlock have been missed.
  private func readAgain() {
    readKnownHosts()
    #if DEBUG
      if WelcomeGallery.isOn { return }
    #endif
    if !localMode && defaults.bool(forKey: "localMode") { localMode = true }
    if phase == .welcome && defaults.bool(forKey: "welcomeFinished") { phase = .main }
    Task {
      // A sign-in that was there all along ends the welcome page, whatever the settings say.
      guard await account.readStored() else { return }
      addKnownHosts()
      startHosts()
      NotificationsModel.shared.syncAll()
      phase = .main
      if foreground { await account.refresh() }
    }
  }

  /// Starts a new file of known hosts in place of one that does not decode, or takes the old one
  /// up again if it decodes by now.
  func startOverKnownHosts() throws {
    do {
      try knownHosts.startOver()
    } catch {
      knownHostsIssue = knownHosts.issue
      throw error
    }
    knownHostsIssue = knownHosts.issue
    addKnownHosts()
    startHosts()
    // The extensions keep the keys of the computers known now, and none when starting empty.
    NotificationsModel.shared.flushPushHosts()
    NotificationsModel.shared.syncAll()
    // With nothing left to list, the app starts over at the welcome page, as on first launch.
    if allHosts.isEmpty && !account.isSignedIn && knownHostsIssue == nil {
      defaults.set(false, forKey: "welcomeFinished")
      phase = .welcome
    }
  }

  /// Removes the records of computers that could not be read.
  func removeUnreadableHosts() throws {
    try knownHosts.removeUnreadable()
    knownHostsIssue = knownHosts.issue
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
    // Pairing again replaces a record that could not be read.
    if case .file = knownHostsIssue { readKnownHosts() } else { knownHostsIssue = knownHosts.issue }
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
      guard let hosts = await account.core.machines(owner: id) else { return .unavailable }
      return .listed(
        hosts.compactMap { host in
          guard let relay = host.relay else { return nil }
          return AccountHost(
            relayId: relay.id, publicKey: host.publicKey, name: host.name, platform: "linux", relays: relay.urls)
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
      allHosts.forEach { $0.requestsMayDiffer() }
      readAgain()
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

  /// The Bots of all paired computers whose work sessions show in projects unless a session says
  /// otherwise.
  var shownProjectBotIds: Set<String> {
    var ids: Set<String> = []
    for host in hosts {
      for bot in host.bots where bot.showsWorkInProjects {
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

  /// Moves one computer to another's slot in `hostOrder`.
  func moveHost(_ sourceId: String, to targetId: String) {
    let ids = hosts.map(\.id)
    guard let from = ids.firstIndex(of: sourceId), let to = ids.firstIndex(of: targetId), from != to else { return }
    moveHosts(from: IndexSet(integer: from), to: to > from ? to + 1 : to)
  }

  /// 在首页平铺模式编辑顺序时跨主机重排项目并写入本机持久化顺序。
  func moveFlatProjects(_ shownIds: [String], from source: IndexSet, to destination: Int) {
    homeFlatProjectOrder = HomeSequenceOrder.move(
      from: source, to: destination, shownIds: shownIds, savedOrder: homeFlatProjectOrder
    )
  }

  /// Reorders cross-computer projects within Home's Pinned section and persists the local order.
  func movePinnedProjects(_ shownIds: [String], from source: IndexSet, to destination: Int) {
    homePinnedProjectOrder = HomeSequenceOrder.move(
      from: source, to: destination, shownIds: shownIds, savedOrder: homePinnedProjectOrder
    )
  }

  /// This device's id on every host, which the hosts derive from its key.
  var deviceId: String? { (try? deviceKeys.key()).map { KnownHost.deviceId($0.publicKey) } }

  /// The stack that pages are pushed on: shared by `TabsMain`'s outer `NavigationStack` on iPhone
  /// and `SplitMain`'s detail column on iPad.
  private var stack: AppSection { .home }

  /// Opens a page: over the one in front, or in its place when it is opened from the list beside it.
  func open(_ route: AppRoute) {
    if regular && (listActs || route == .settings) {
      openInPlace(route)
      return
    }
    pendingExternalBackfill = nil
    // Dismiss any active keyboard before pushing so it does not linger over the pushed screen
    // or collide with SwiftUI keyboard safe-area layout when popping back.
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    paths[stack, default: []].append(route)
  }

  /// Takes the page in front away.
  func goBack() {
    guard var path = paths[stack], !path.isEmpty else { return }
    path.removeLast()
    paths[stack] = path
  }

  /// Goes back from a page of a Bot's overview to the chat under the overview.
  func goBackToBotChat() {
    let path = paths[stack] ?? []
    let about = path.lastIndex { if case .botAbout = $0 { true } else { false } }
    guard let about else { return goBack() }
    paths[stack] = Array(path.prefix(about))
  }

  /// Opens a Bot in place of the pages it was made on.
  func openNew(_ bot: BotRef) {
    var path = paths[stack] ?? []
    while let last = path.last {
      switch last {
      case .newBot, .externalConnect: path.removeLast()
      default:
        paths[stack] = path
        return open(bot)
      }
    }
    paths[stack] = path
    open(bot)
  }

  /// Opens a page beside the list in place of the one there. Without a list it goes over the page in
  /// front.
  func openInPlace(_ route: AppRoute) {
    guard regular else { return open(route) }
    if route == .settings {
      youInList = true
      youAsks += 1
      return
    }
    pendingExternalBackfill = nil
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    if usesSplitSelection, case .session(let ref) = route {
      paths[stack] = []
      selection = ref
    } else if case .artifact = route {
      // An artifact fills the window: it goes over the page in front, which going back shows again.
      paths[stack, default: []].append(route)
    } else {
      selection = nil
      paths[stack] = [route]
    }
    if let page = route.botPage {
      let chatId = page.chatId ?? host(page.ref.hostId)?.bot(page.ref.botId)?.defaultChat?.id ?? "main"
      botChatAsked = BotChatAsked(
        chat: BotFirstMessageTarget(hostId: page.ref.hostId, botId: page.ref.botId, chatId: chatId))
    }
  }

  /// Puts a page in the place of the one in front, such as what a form just made.
  func replaceTop(_ route: AppRoute) {
    var path = paths[stack] ?? []
    if !path.isEmpty { path.removeLast() }
    paths[stack] = path + [route]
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

  /// Opens New session as a page of the stack in front, in place of one already on top.
  func startNewSession(_ target: NewSessionTarget = NewSessionTarget()) {
    if case .newSession? = paths[stack]?.last { paths[stack]?.removeLast() }
    open(.newSession(target))
  }

  /// Opens the session New session started, in place of New session itself.
  func openStarted(_ ref: SessionRef) {
    pendingExternalBackfill = nil
    prefetch(ref)
    if regular, (paths[stack] ?? []).count <= 1 {
      openInPlace(.session(ref))
    } else {
      var path = paths[stack] ?? []
      if !path.isEmpty { path.removeLast() }
      path.append(.session(ref))
      paths[stack] = path
    }
  }

  /// Opens a session.
  func open(_ ref: SessionRef, regular: Bool = false) {
    prefetch(ref)
    open(.session(ref))
  }

  /// Navigates from an artifact screen to its session through the single root NavigationStack
  /// path instead of registering nested `.navigationDestination(item:)` modifiers. Pops back when
  /// the target session (or Bot main chat) already sits directly underneath on the stack or as the
  /// split-view selection.
  func openSessionFromArtifact(hostId: String, sessionId: String, hasBackButton: Bool = true) {
    guard let host = host(hostId) else { return }
    let summary = host.summary(sessionId)
    let isBotMain = summary?.isBotMain == true
    let resolvedBot = isBotMain ? summary?.bot.flatMap { resolveBot(for: $0, fallbackHost: host) } : nil
    let matchedChat = resolvedBot?.bot.chat(forSessionId: sessionId)
    let defaultChatId = resolvedBot?.bot.defaultChat?.id
    let isDefaultChat = matchedChat == nil || matchedChat?.id == defaultChatId
    let target = ArtifactSessionNavigation.resolveTarget(
      hostId: hostId,
      sessionId: sessionId,
      isBotMain: isBotMain,
      botHomeHostId: resolvedBot?.host.id ?? summary?.bot?.homeHostId,
      botId: resolvedBot?.bot.id ?? summary?.bot?.botId,
      botChatId: matchedChat?.id,
      isDefaultBotChat: isDefaultChat
    )
    let currentPath = (paths[stack] ?? []).map(\.artifactNavigationRoute)
    let splitSelection = selection.map { ($0.hostId, $0.sessionId) }
    switch ArtifactSessionNavigation.plan(
      target: target,
      currentPath: currentPath,
      splitSelection: splitSelection,
      defaultBotChatId: defaultChatId,
      hasBackButton: hasBackButton
    ) {
    case .popBack:
      goBack()
    case .push(.session(let targetHostId, let targetSessionId)):
      open(SessionRef(hostId: targetHostId, sessionId: targetSessionId))
    case .push(.bot(let homeHostId, let botId)):
      prefetch(SessionRef(hostId: hostId, sessionId: sessionId))
      open(.bot(BotRef(hostId: homeHostId, botId: botId)))
    case .push(.botChat(let homeHostId, let botId, let chatId)):
      prefetch(SessionRef(hostId: hostId, sessionId: sessionId))
      open(.botChat(BotChatRoute(hostId: homeHostId, botId: botId, chatId: chatId)))
    }
  }

  /// Preserves the active screen across live compact <-> regular transitions (such as folding or
  /// unfolding iPhone Duo or resizing an iPad split window) so open sessions and pushed routes
  /// never drop back to root.
  func adaptNavigation(toRegular nextRegular: Bool) {
    guard regular != nextRegular else { return }
    regular = nextRegular
    moveYou()
    if !nextRegular {
      // Regular -> Compact (folding): move the selected session onto the shared compact
      // NavigationStack so TabsMain opens on the exact same screen.
      adaptSplitSelection(enabled: false)
    }
  }

  /// Moves You between the shared stack and the list, with the page it opened: under that page on a
  /// compact width, in the list beside it on a regular one.
  private func moveYou() {
    let path = paths[stack] ?? []
    if regular {
      guard path.first == .settings else { return }
      paths[stack] = Array(path.dropFirst())
      youInList = true
    } else if youInList {
      youInList = false
      if selection == nil, path.first?.isUnderYou ?? true { paths[stack] = [.settings] + path }
    }
  }

  /// Updates whether `SplitMain` can dock two columns, promoting a single root-level
  /// pushed session into `selection` when entering 2-column mode and demoting `selection` onto
  /// `paths[.home]` when narrowing to single-column regular mode.
  func adaptSplitSelection(enabled: Bool) {
    let changed = usesSplitSelection != enabled
    usesSplitSelection = enabled
    if enabled {
      guard changed else { return }
      if section == .home {
        if let stack = paths[.home], stack.count == 1, case .session(let ref) = stack[0] {
          selection = ref
          paths[.home] = []
        }
      } else if !(paths[.home]?.isEmpty ?? true) {
        selection = nil
      }
    } else if let ref = selection {
      selection = nil
      let existing = paths[.home] ?? []
      paths[.home] = [.session(ref)] + existing
      section = .home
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

  /// Opens the document a round of a task handed in, for review, over the page in front.
  func openDocument(of task: TaskRef, roundId: String, toReview: Bool = false) {
    open(.taskDocument(task, roundId: roundId, toReview: toReview))
  }

  /// 处理来自小组件、灵动岛或推送通知的深链：`kettu://usage?host=<id>`、
  /// `kettu://session?host=<id>&id=<id>`、`kettu://task?host=<id>&id=<id>`、`kettu://routines?host=<id>`、
  /// `kettu://bot?host=<id>&id=<id>`、`kettu://project?host=<id>&path=<path>` 或配对链接。
  func handle(_ url: URL, regular: Bool) {
    if openPairing(url) { return }
    guard url.scheme == "kettu", let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
    let query = Dictionary(
      (parts.queryItems ?? []).compactMap { item in item.value.map { (item.name, $0) } },
      uniquingKeysWith: { a, _ in a })
    switch url.host() {
    case "home":
      section = .home
      popToRoot()
    case "inbox", "overview":
      section = .inbox
      popToRoot()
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
    case "bot":
      guard let hostId = query["host"], let id = query["id"], host(hostId) != nil else { return }
      openExternalBot(BotRef(hostId: hostId, botId: id), writes: query["write"] != nil)
    case "project":
      guard let hostId = query["host"], let path = query["path"], host(hostId) != nil else { return }
      section = .home
      selection = nil
      paths[.home] = [.project(hostId: hostId, path: path)]
    case "new-session":
      section = .home
      startNewSession(
        NewSessionTarget(hostId: query["host"].flatMap { host($0)?.id }, projectPath: query["path"]))
    default: break
    }
  }

  /// 外部入口（通知、灵动岛、小组件、分享）打开会话：按归属合成容器返回栈并保留热启动上下文。
  func openExternalSession(hostId: String, sessionId: String, regular: Bool, hintRoutine: Bool = false) {
    guard let host = host(hostId) else { return }
    let ref = SessionRef(hostId: hostId, sessionId: sessionId)
    prefetch(ref)
    let context = externalSessionContext(host: host, sessionId: sessionId)

    if regular && usesSplitSelection {
      pendingExternalBackfill = nil
      if let context, context.origin == .botMain, let botId = context.botId, context.botKnown {
        let homeId = context.botHomeHostId ?? hostId
        section = .home
        selection = nil
        let botRoute = AppRoute.bot(BotRef(hostId: homeId, botId: botId))
        if let chatId = context.botChatId, !chatId.isEmpty {
          paths[.home] = [botRoute, .botChat(BotChatRoute(hostId: homeId, botId: botId, chatId: chatId))]
        } else {
          paths[.home] = [botRoute]
        }
        return
      }
      section = .home
      paths[.home] = []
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

  /// Opens a Bot's chat over Home from outside the app, its composer in focus when `writes`. `text`
  /// goes into the first message of a Bot nobody wrote to yet.
  func openExternalBot(_ ref: BotRef, text: String? = nil, writes: Bool = false) {
    guard let host = host(ref.hostId) else { return }
    section = .home
    selection = nil
    let chat = host.bot(ref.botId)?.defaultChat
    if let text, !text.isEmpty {
      paths[.home] = [
        .botChat(BotChatRoute(hostId: ref.hostId, botId: ref.botId, chatId: chat?.id ?? "main", draftQuote: text))
      ]
    } else {
      paths[.home] = [.bot(ref)]
    }
    if writes, let sessionId = host.bot(ref.botId)?.mainSessionId ?? chat?.sessionId {
      host.session(sessionId).focusComposer = true
    }
  }

  /// 外部入口打开 Workflow 任务页：已知所属项目时将项目页合成在返回栈下方。
  func openExternalTask(hostId: String, taskId: String, regular: Bool) {
    guard let host = host(hostId) else { return }
    if regular && usesSplitSelection {
      pendingExternalBackfill = nil
      section = .home
      selection = nil
      paths[.home] = [.task(TaskRef(hostId: hostId, taskId: taskId))]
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

  /// 外部入口打开用量页：压在首页之上，仅在当前筛选为其他电脑时限定到那一台。
  func openExternalUsage(hostId: String?) {
    pendingExternalBackfill = nil
    let scoped = ExternalNavigationPlanner.needsHostScopedPush(
      targetHostId: hostId, currentHostFilter: hostFilter)
    section = .home
    if selection != nil { selection = nil }
    paths[.home] = [.usage(hostId: scoped ? hostId : nil)]
  }

  /// Opens the pushed Routines page under Library, scoped to one computer only when the current
  /// filter is set to a different computer.
  func openExternalRoutines(hostId: String?) {
    pendingExternalBackfill = nil
    let needsScopedPush = ExternalNavigationPlanner.needsHostScopedPush(
      targetHostId: hostId, currentHostFilter: hostFilter)
    section = .library
    if selection != nil { selection = nil }
    paths[.home] = [.routines(hostId: needsScopedPush ? hostId : nil)]
  }

  /// Cold-launch backfill: once a session's summary arrives, inserts its parent container pages.
  func backfillExternalSessionIfNeeded(hostId: String, sessionId: String, sessionView: SessionView? = nil) {
    guard !usesSplitSelection,
      let pending = pendingExternalBackfill,
      pending.hostId == hostId,
      pending.sessionId == sessionId
    else { return }
    guard section == pending.section, let host = host(hostId) else {
      pendingExternalBackfill = nil
      return
    }
    let currentStack = paths[.home] ?? []
    let canBackfillRoutinePlaceholder = section == .library && currentStack.count == 2
    guard currentStack.count == 1 || canBackfillRoutinePlaceholder else {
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
    guard !parentRoutes.isEmpty, let leaf = currentStack.last else {
      pendingExternalBackfill = nil
      return
    }
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction) {
      paths[.home] = parentRoutes + [leaf]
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
      let existingStack = section == targetSection ? (paths[.home] ?? []) : []
      let resolved = resolveAppRoutes(plannedStack, preservingFrom: existingStack)
      section = targetSection
      paths[.home] = resolved
      if needsBackfill, let backfillSession {
        pendingExternalBackfill = PendingExternalBackfill(
          section: targetSection, hostId: backfillSession.hostId, sessionId: backfillSession.sessionId)
      } else {
        pendingExternalBackfill = nil
      }
    }
  }

  private func externalStacks() -> [ExternalNavTab: [ExternalNavRoute]] {
    [section.externalTab: (paths[.home] ?? []).map(\.externalRoute)]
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
    case .routines(let hostId):
      .routines(hostId: hostId)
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
    // The Bot's own page is its main chat, so only another chat goes on top of it.
    let botChat = origin == .botMain ? resolvedBot?.chat(forSessionId: sessionId) : nil
    let botChatId = botChat?.id == resolvedBot?.defaultChat?.id ? nil : botChat?.id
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
    PendingShareStore.appGroup?.remove(host: host.id)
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
    if homePinnedProjectOrder.contains(where: { $0.hasPrefix(prefix) }) {
      homePinnedProjectOrder.removeAll { $0.hasPrefix(prefix) }
    }
    let beforeFocus = focusedSession
    sessionFocusStack.removeAll { $0.ref.hostId == host.id }
    if focusedSession != beforeFocus, foreground {
      NotificationsModel.shared.syncLiveActivitiesNow(force: true)
    }
    if allHosts.isEmpty && !account.isSignedIn && knownHostsIssue == nil {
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
  /// `subSessions` false what hangs under it stays in the list. Archiving clears any pin and
  /// Undo restores the pin with the place it had.
  func archive(_ host: HostModel, _ summary: SessionSummary, subSessions: Bool = true) {
    let previousPin = summary.effectivePinScope
    let note = Toast(message: String(localized: "Archived \u{201C}\(summary.shownTitle)\u{201D}")) {
      host.unarchive(summary.id, restorePin: previousPin)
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
