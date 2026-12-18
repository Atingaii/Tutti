import KettuKit
import Observation
import SwiftUI
import UIKit

/// One host as the device sees it: its connection, its lists and the sessions open on screen.
@Observable
final class HostModel: Identifiable {
  /// The host as the lists show it, its name, system and version as it last said.
  private(set) var info: HostInfo
  let client: HostClient
  /// The connection to a real host, which follows the app into the background and back.
  let remote: RemoteChannel?
  private(set) var state: ConnectionState = .connecting
  /// How the host is reached now, directly or through the relay and which, or why the last try
  /// reached it by no route; nil until the channel first says.
  private(set) var reach: HostReach?
  /// The next round after one that reached the host by no route, until it connects.
  private(set) var nextTry: (attempt: Int, until: Date)?
  /// What the host offers beyond the base protocol, from its latest welcome.
  private(set) var features: Set<String> = []
  /// Whether the host lets this device use its terminal, as its owner set it.
  private(set) var terminalAllowed = false
  /// Whether Kettu's cloud services are turned on for this host, read from `settings.get` and kept
  /// current by `settings.changed`; defaults to `true` until a host reports otherwise.
  private(set) var cloudEnabled = true
  /// Why the host last ended the connection, until it connects again.
  private(set) var closing: ClosingReason?
  /// What the host calls this device.
  private(set) var deviceName: String?
  /// The Kettu account the host is signed in to, and the one it closed this device as not its
  /// own, as the channel last said; both nil for a host of no account.
  private(set) var account: String?
  private(set) var refusedAccount: String?
  /// The host's lists as this device keeps them. Views read the copies of each list below, so a
  /// change to one session's summary redraws only what reads the summaries.
  @ObservationIgnored private var cache = HostCache() {
    didSet { publish() }
  }
  private(set) var summaries: [String: SessionSummary] = [:]
  /// The same summaries, each observed on its own, for the rows that show one session's.
  @ObservationIgnored private let summaryById = ObservedByKey<String, SessionSummary>()
  /// The host's workflow tasks; empty on a host from before them.
  private(set) var tasks: [String: TaskSummary] = [:]
  /// The host's Bots, dispatch requests, and installed plugin Bot channels; empty on older hosts.
  private(set) var bots: [BotView] = []
  /// Each Bot observed on its own so views reading `bot(_:)` redraw only when that Bot changes.
  @ObservationIgnored private let botById = ObservedByKey<String, BotView>()
  /// Last published Bot snapshot by id, used to diff changed Bots into `botById`.
  @ObservationIgnored private var publishedBotsById: [String: BotView] = [:]
  private(set) var botRequests: [BotRequest] = []
  private(set) var botChannels: [BotChannelView] = []
  /// 按 Bot ID 索引的外部会话待确认记忆提议缓存。
  private(set) var botMemoryProposals: [String: [BotMemoryProposal]] = [:]
  /// 跨机目标主机与托管项目快照缓存（来自 `bots.listTargets`）。
  private(set) var botTargets: [BotHostTarget] = []
  /// 宿主机上托管的 SSH 服务器列表缓存（来自 `sshVault.get`）。
  private(set) var sshServers: [ManagedSshServer] = []
  /// 宿主机当前活跃的托管 SSH 会话租约列表与 ID 集合（来自 `ssh.leases` 事件与 `ssh.listLeases` 按需拉取）。
  private(set) var sshLeases: [SshAccessLease] = []
  private(set) var activeSshLeaseIds: Set<String> = []
  @ObservationIgnored private var hasLoadedHostSshLeases = false
  @ObservationIgnored private var loadedSshLeaseSessions: Set<String> = []
  @ObservationIgnored private var botAvatarImages: [String: UIImage] = [:]
  /// Home's tree, built whole when a session moves in it or the tasks change, and otherwise only
  /// the parents whose sessions changed are built again.
  private(set) var cachedHomeTree: [HomeNode] = []
  /// The same parents by Home's groups, in the order each shows.
  private(set) var homeGroups = HomeGroups()
  @ObservationIgnored var homeIndex = HomeTreeIndex()
  @ObservationIgnored private var homeTotals = HomeTotals()
  /// The cache's revision of the summaries last published.
  @ObservationIgnored private var summaryRevision = 0
  /// The requests Home's parents hold, as a scalar the notifications' tidying follows without
  /// reading every summary.
  private(set) var cachedNeedsYouCount = 0
  /// 等待权限审批的可见会话数，供会话返回键徽标读取而不订阅整个 summaries 字典。
  private(set) var cachedPermissionCount = 0
  /// 按项目维度统计的等待权限审批可见会话数（nil 表示无项目），供项目页返回键角标扣减本页计数。
  private(set) var cachedPermissionCountByProject: [String?: Int] = [:]
  private(set) var cachedOverviewBadge = 0
  private(set) var cachedReadyCount = 0
  private(set) var projects: [Project] = []
  /// The No project group's orders; nil until a host that keeps them has said.
  private(set) var noProject: NoProject?
  private(set) var agents: [AgentStatus] = []
  private(set) var agentOptions: [AgentOptions] = []
  /// Host model providers (`providers.list`), kept fresh on connect and `providers.changed`.
  private(set) var providers: [HostModelProvider] = []
  /// Per-agent model provider bindings and defaults (`agentProviders.listAll`).
  private(set) var agentProviders: [String: AgentProvidersConfig] = [:]
  /// This connection's prepared session, which New session shows the options of.
  private(set) var prepared: SessionSummary?
  /// The lists have been read at least once, from the host or from what this device saved of it.
  private(set) var loaded = false
  /// When the lists shown were last current, while they are not live: the time they were saved,
  /// for lists drawn from this device's cache, or when the connection dropped. Nil once the host
  /// has sent them on this connection.
  private(set) var cachedAt: Date?
  /// The last request from the list that failed, for an alert.
  var actionError: String?
  /// Whether its GitHub CLI can star Kettu's repository and whether it is starred; nil until asked.
  var star: GitHubStarState?
  /// Latest remote desktop capability and runtime status reported by this host; nil until probed.
  private(set) var remoteDesktopStatus: RemoteDesktopHostStatus?
  /// True when the host responded that remote desktop is unsupported (older host or headless daemon).
  private(set) var remoteDesktopUnsupported = false
  /// The other clients that have a session this device watches in front, by session, as the host
  /// last said; the host's own window and other devices, never this one.
  private(set) var viewers: [String: [SessionViewer]] = [:]
  /// Open desktop browser tabs reported to the host for watched sessions.
  @ObservationIgnored let browserTabs = SessionBrowserTabs()
  @ObservationIgnored let screens: SessionScreens
  /// 按页面 token 管理前台 Bot 可见性声明与 `bots.show` 串行上报。
  @ObservationIgnored let botScreens: BotScreens
  /// Ref-counts active device list views and syncs `devices.watchList` / `devices.unwatchList`.
  @ObservationIgnored let deviceListWatcher: MobileDeviceListWatcher
  /// The app it belongs to, for what the other computers know, such as an account's newest limits.
  @ObservationIgnored weak var app: AppModel?
  /// 已创建的管理模型缓存，用于在不触发懒初始化的前提下同步连接状态变更。
  @ObservationIgnored private var createdAdmin: HostAdminModel?
  /// What the owner manages on the host, read once a page first asks.
  var admin: HostAdminModel {
    if let createdAdmin { return createdAdmin }
    let model = HostAdminModel(host: self)
    createdAdmin = model
    return model
  }
  /// 仅在管理模型已初始化时返回，供高频状态查询（如列表与连接信号）避免无谓创建。
  var adminIfCreated: HostAdminModel? { createdAdmin }
  /// 主机当前是否处于更新重启安装流程中（超时后自动恢复常规连接判定）。
  var isRestartingForUpdate: Bool {
    guard let admin = createdAdmin, admin.isRestartingForUpdate else { return false }
    return !admin.updateTracker.isRestartTimedOut()
  }
  /// The pull requests and issues its replies name.
  @ObservationIgnored private(set) lazy var references = GitHubReferences(host: self)
  /// Its load, while something on screen follows it.
  @ObservationIgnored private(set) lazy var load = HostLoadModel(host: self)

  @ObservationIgnored private var sessionModels: [String: SessionModel] = [:]
  /// The sessions whose screens were in front last, the latest last: their threads stay when no
  /// screen shows them, so going back to one draws it at once.
  @ObservationIgnored private var recentSessions: [String] = []
  /// How many sessions keep their threads once left, besides those a screen holds.
  static let keptThreads = 5
  /// The host's summaries say when a running turn started and how far its plan got, so Home reads
  /// no session's thread for them.
  private(set) var reportsRunState = false
  @ObservationIgnored private var task: Task<Void, Never>?
  /// Active full reload triggered by a non-resumed connection; cancelled when a newer connect or disconnect occurs.
  @ObservationIgnored private var reloadTask: Task<Void, Never>?
  /// Monotonic counter invalidating stale reload tasks across rapid relay hops and reconnects.
  @ObservationIgnored private var reloadGeneration = 0
  /// Coalesces deferred off-screen thread release onto the next main-actor turn.
  @ObservationIgnored private var pendingReleaseThreads = false
  /// 存量未登录 daemon 后台静默补登任务与退避状态。
  @ObservationIgnored private var daemonBackfillTask: Task<Void, Never>?
  @ObservationIgnored private var daemonBackfillLimitHit = false
  @ObservationIgnored private var listeners: [UUID: AsyncStream<JSONValue>.Continuation] = [:]
  @ObservationIgnored private var followers: [UUID: AsyncStream<HostUpdate>.Continuation] = [:]
  @ObservationIgnored private var terminalFeed: AsyncStream<ChannelMessage>.Continuation?
  @ObservationIgnored private var deviceFeed: AsyncStream<ChannelMessage>.Continuation?
  @ObservationIgnored private var remoteDesktopFeeds: [UUID: AsyncStream<ChannelMessage>.Continuation] = [:]
  /// Where the lists and threads are saved; nil once the host is removed, so nothing is saved again.
  @ObservationIgnored private(set) var deviceCache: DeviceCache?
  /// Where its sessions' drafts are kept; nil once the host is removed, like the cache.
  @ObservationIgnored private var drafts: DraftStore?
  /// The lists went stale only because the connection dropped, so a resumed session makes them
  /// live again.
  @ObservationIgnored private var listsDropped = false
  /// 本次运行周期是否已与主机完成至少一次在线会话列表同步（冷启动仅从磁盘恢复时为 false，确保首次传 since=0 拉全量基线）。
  @ObservationIgnored private var hasLiveSessionSync = false
  /// The host kept the session through the drop: the next connection reads nothing again.
  @ObservationIgnored private var resuming = false
  /// Attachment records of messages dropped while the host was away, removed once it is back.
  @ObservationIgnored private var unusedAttachments: [String] = []

  var id: String { info.id }

  /// Binary values cross the connection, so the composer can upload pictures and files.
  var carriesBytes: Bool { features.contains(ByteStreams.feature) }

  /// Where terminal requests go: the host's own channel.
  var terminalChannel: any HostChannel { client.channel }

  /// The connection states and terminal events, for the host's one terminal model.
  func terminalMessages() -> AsyncStream<ChannelMessage> {
    let (stream, continuation) = AsyncStream<ChannelMessage>.makeStream()
    terminalFeed?.finish()
    terminalFeed = continuation
    continuation.yield(.state(state))
    return stream
  }

  /// The connection states and the device host's events, for the host's one mobile devices model.
  func deviceMessages() -> AsyncStream<ChannelMessage> {
    let (stream, continuation) = AsyncStream<ChannelMessage>.makeStream()
    deviceFeed?.finish()
    deviceFeed = continuation
    continuation.yield(.state(state))
    return stream
  }

  /// Connection states and `remoteDesktop.*` events for an active remote desktop viewer.
  func remoteDesktopMessages() -> AsyncStream<ChannelMessage> {
    let (stream, continuation) = AsyncStream<ChannelMessage>.makeStream()
    let token = UUID()
    remoteDesktopFeeds[token] = continuation
    continuation.onTermination = { [weak self] _ in
      Task { @MainActor in self?.remoteDesktopFeeds[token] = nil }
    }
    continuation.yield(.state(state))
    return stream
  }

  /// Refreshes remote desktop capability and permission status from the host when connected.
  func refreshRemoteDesktopStatus() async {
    guard state.isConnected else { return }
    do {
      let status = try await RemoteDesktopClient(channel: client.channel).status()
      remoteDesktopStatus = status
      remoteDesktopUnsupported = !status.supported
    } catch let error as HostRequestError where error.isUnsupportedMethod || error.code == "forbidden" {
      remoteDesktopStatus = nil
      remoteDesktopUnsupported = true
    } catch {
      // Preserve last known status on transient network errors.
    }
  }

  /// Copies each list that changed out of the cache, and hands each open session its own summary.
  private func publish() {
    var moved = false
    var touched: Set<String> = []
    if cache.summaryRevision != summaryRevision {
      // Only the sessions the cache says changed are compared, unless any may have.
      let changed = cache.changedSessions(since: summaryRevision)
      summaryRevision = cache.summaryRevision
      let before = summaries
      summaries = cache.summaries
      for id in changed ?? Set(before.keys).union(summaries.keys) where before[id] != summaries[id] {
        summaryById[id] = summaries[id]
        touched.insert(id)
        if HomeTreeIndex.moves(before[id], summaries[id]) { moved = true }
      }
      if !touched.isEmpty {
        for model in sessionModels.values { model.summaryChanged(summaries[model.id]) }
        countPermissions(touched, before: before, whole: moved)
      }
    }
    if tasks != cache.tasks {
      tasks = cache.tasks
      moved = true
    }
    if publishedBotsById != cache.bots {
      let before = publishedBotsById
      publishedBotsById = cache.bots
      for id in Set(before.keys).union(publishedBotsById.keys)
      where before[id] != publishedBotsById[id] {
        botById[id] = publishedBotsById[id]
      }
      let nextBots = BotView.homeOrdered(Array(publishedBotsById.values))
      if bots != nextBots { bots = nextBots }
    }
    let nextBotRequests = cache.botRequests.values.sorted { $0.updatedAt > $1.updatedAt }
    if botRequests != nextBotRequests { botRequests = nextBotRequests }
    if botChannels != cache.botChannels { botChannels = cache.botChannels }
    if botMemoryProposals != cache.botMemoryProposals { botMemoryProposals = cache.botMemoryProposals }
    if projects != cache.projects {
      projects = cache.projects
      if !tasks.isEmpty { moved = true }
    }
    if moved {
      buildHomeTreeWhole()
    } else if !touched.isEmpty {
      buildHomeParents(of: touched)
    }
    if noProject != cache.noProject { noProject = cache.noProject }
    if agents != cache.agents { agents = cache.agents }
    if agentOptions != cache.agentOptions { agentOptions = cache.agentOptions }
    if prepared != cache.prepared { prepared = cache.prepared }
    if loaded != cache.loaded { loaded = cache.loaded }
  }

  /// The visible sessions that wait for a permission: counted again whole when a session moved,
  /// else only the sessions that changed are counted again, which keep their place.
  private func countPermissions(_ ids: Set<String>, before: [String: SessionSummary], whole: Bool) {
    var count = cachedPermissionCount
    var byProject = cachedPermissionCountByProject
    if whole {
      count = 0
      byProject = [:]
      for summary in visibleSessions where summary.attention == .permission {
        count += 1
        let key: String? = summary.scratch ? nil : summary.projectPath
        byProject[key, default: 0] += 1
      }
    } else {
      for id in ids {
        if let old = before[id], Self.isVisible(old), old.attention == .permission {
          count -= 1
          let key: String? = old.scratch ? nil : old.projectPath
          let next = (byProject[key] ?? 0) - 1
          if next > 0 { byProject[key] = next } else { byProject.removeValue(forKey: key) }
        }
        if let new = summaries[id], Self.isVisible(new), new.attention == .permission {
          count += 1
          let key: String? = new.scratch ? nil : new.projectPath
          byProject[key, default: 0] += 1
        }
      }
      count = max(0, count)
    }
    if cachedPermissionCount != count { cachedPermissionCount = count }
    if cachedPermissionCountByProject != byProject { cachedPermissionCountByProject = byProject }
  }

  /// 指定项目（nil 表示无项目）中当前等待权限审批的可见会话数。
  func cachedPermissionCount(inProject path: String?) -> Int {
    cachedPermissionCountByProject[path] ?? 0
  }

  private static func isVisible(_ summary: SessionSummary) -> Bool {
    summary.archivedAt == nil && summary.parentId == nil && (summary.origin == .user || summary.origin == .subagent)
  }

  private func buildHomeTreeWhole() {
    let (nodes, index) = buildHomeTree()
    homeIndex = index
    cachedHomeTree = nodes
    homeGroups = HomeGroups(nodes)
    setHomeTotals(HomeTotals(nodes))
  }

  /// Builds again only the parents the sessions `ids` show under, each moved within its group.
  private func buildHomeParents(of ids: Set<String>) {
    let parents = Set(ids.compactMap { homeIndex.parents[$0] })
    guard !parents.isEmpty else { return }
    var nodes = cachedHomeTree
    var groups = homeGroups
    var totals = homeTotals
    var changed = false
    for parentId in parents {
      guard let place = homeIndex.places[parentId], place < nodes.count else { continue }
      let old = nodes[place]
      guard let new = rebuilt(old, homeIndex) else { return buildHomeTreeWhole() }
      guard new != old else { continue }
      nodes[place] = new
      groups.replace(old, with: new)
      totals.replace(old, with: new)
      changed = true
    }
    guard changed else { return }
    cachedHomeTree = nodes
    homeGroups = groups
    setHomeTotals(totals)
  }

  private func setHomeTotals(_ totals: HomeTotals) {
    homeTotals = totals
    refreshHomeTotals()
  }

  /// Publishes the totals only when they change, so what follows them is not drawn again for
  /// nothing.
  private func refreshHomeTotals() {
    if cachedNeedsYouCount != homeTotals.needsYou { cachedNeedsYouCount = homeTotals.needsYou }
    if cachedOverviewBadge != homeTotals.overview { cachedOverviewBadge = homeTotals.overview }
    if cachedReadyCount != homeTotals.ready { cachedReadyCount = homeTotals.ready }
  }

  /// Returns the latest non-empty agent message from an already-loaded session thread, if any.
  func lastAgentMessage(in sessionId: String) -> String? {
    guard let entries = sessionModels[sessionId]?.thread?.entries else { return nil }
    for entry in entries.reversed() {
      if case .agent(let message) = entry {
        let trimmed = message.markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
      }
    }
    return nil
  }

  /// The prepared session as the host answered with it, should its event not have come yet, for
  /// the start `key` names: the computer, agent and folder.
  func hold(prepared summary: SessionSummary, for key: String) {
    cache.apply(.sessionSummary(summary))
    preparedKey = key
  }

  /// The start the prepared session held is for.
  @ObservationIgnored private var preparedKey: String?
  /// How many New session pages want a prepared session for each start. The host answers every
  /// request for the same start with the same session, so it goes only once no page wants it.
  @ObservationIgnored private var preparedClaims: [String: Int] = [:]

  func claimPrepared(_ key: String) { preparedClaims[key, default: 0] += 1 }

  /// Whether a page besides the asking one wants a prepared session for `key`.
  func preparedClaimedByOthers(_ key: String) -> Bool { preparedClaims[key, default: 0] > 1 }

  /// A page no longer wants a prepared session for `key`; the one held for it goes once none does.
  func releasePrepared(_ key: String) {
    let left = preparedClaims[key, default: 1] - 1
    preparedClaims[key] = left > 0 ? left : nil
    guard left <= 0, preparedKey == key, let held = prepared else { return }
    preparedKey = nil
    Task { try? await client.discardSession(held.id) }
  }
  /// The host removed this device; it can be paired again or removed here too.
  var wasRemoved: Bool { closing == .removed }

  /// One session's summary, which a view that reads it here is drawn again for only when that
  /// summary changes, where reading `summaries` draws it again on any session's change.
  func summary(_ id: String) -> SessionSummary? { summaryById[id] }

  /// An agent by the name the host gives it, or "the agent" when the host lists none by its id.
  func agentName(_ agentId: String?) -> String {
    agents.first { $0.id == agentId }?.name ?? cache.agentName(nil)
  }

  /// The harness an agent runs, as the host names it: Claude Code for `claude-code~work` too.
  func harnessName(_ agentId: String?) -> String {
    guard let agentId else { return agentName(nil) }
    let harness = AgentMark.harness(agentId)
    return agents.contains { $0.id == harness } ? agentName(harness) : agentName(agentId)
  }

  /// "Lin's Mac mini" for a teammate's host.
  var displayName: String {
    info.sharedBy.map { String(localized: "\($0)'s \(info.name)") } ?? info.name
  }

  init(
    info: HostInfo, channel: any HostChannel, deviceName: String? = nil, deviceCache: DeviceCache? = nil,
    drafts: DraftStore? = nil
  ) {
    self.info = info
    let artifactCache = ArtifactCache(diskFolder: deviceCache != nil ? ArtifactCache.diskFolder(for: info.id) : nil)
    client = HostClient(channel: channel, artifactCache: artifactCache)
    screens = SessionScreens(client: client)
    botScreens = BotScreens(client: client)
    deviceListWatcher = MobileDeviceListWatcher(devices: MobileDeviceClient(channel: channel))
    remote = channel as? RemoteChannel
    self.deviceName = deviceName
    self.deviceCache = deviceCache
    self.drafts = drafts
    if let saved = deviceCache?.lists(info.id) {
      cache.load(saved)
      cachedAt = saved.savedAt
    }
    // An initializer's own assignments run no observers.
    publish()
    screens.onUnwatch = { [weak self] sessionId in
      self?.sessionModels[sessionId]?.unwatched()
      self?.scheduleReleaseThreads()
    }
  }

  /// The thread this device saved of a session, to draw while the host is not connected.
  func cachedThread(_ sessionId: String) -> CachedThread? {
    #if DEBUG
      let started = ContinuousClock.now
      defer { SessionBench.savedReadMs = (ContinuousClock.now - started) / .milliseconds(1) }
    #endif
    return deviceCache?.thread(sessionId, on: id)
  }

  /// Saves the session's thread as it is when the cache writes, so a thread that changes with every
  /// batch of patches is not copied for each.
  func saveThread(of session: SessionModel) {
    deviceCache?.save(threadOf: session.id, on: id) { [weak session] in session?.thread }
  }

  /// The session is about to let its thread go: a save still waiting is written as it is now.
  func settleThread(of session: SessionModel) {
    deviceCache?.settle(threadOf: session.id, on: id)
  }

  /// Deletes what this device saved of the host, its sessions' drafts included, and saves nothing
  /// of it from now on.
  func deleteCache() {
    cache.resetSessionsRevision()
    hasLiveSessionSync = false
    deviceCache?.remove(id)
    deviceCache = nil
    drafts?.remove(host: id)
    drafts = nil
    client.artifactCache.clearAll()
  }

  /// The session's draft as this device kept it.
  func savedDraft(_ sessionId: String) -> SessionDraft? {
    drafts?.draft(sessionId, on: id)
  }

  func keepDraft(_ draft: SessionDraft, for sessionId: String) {
    drafts?.save(draft, for: sessionId, on: id)
  }

  /// Removes the records of a message that will not go, now or once the host is back.
  func removeAttachments(_ ids: [String]) {
    unusedAttachments += ids
    if state.isConnected { removeUnusedAttachments() }
  }

  private func removeUnusedAttachments() {
    guard !unusedAttachments.isEmpty else { return }
    let ids = unusedAttachments
    unusedAttachments = []
    let client = client
    Task {
      for id in ids {
        do {
          try await client.removeAttachment(id)
        } catch let error as HostRequestError where ["offline", "host_restarted", "timeout"].contains(error.code) {
          // Tried again on the next connection.
          unusedAttachments.append(id)
        } catch {
          // Gone already, or kept until the host drops unsent records with age.
        }
      }
    }
  }

  /// Only lists the host sent are saved, not saved ones with events on top.
  private func saveLists() {
    guard loaded, cachedAt == nil else { return }
    deviceCache?.save(cache.cached(), for: id)
  }

  /// What is shown stops being live, and carries the time it was last current until the host sends
  /// it again.
  private func dropped() {
    let now = Date.now
    if loaded && cachedAt == nil {
      cachedAt = now
      listsDropped = true
    }
    sessionModels.values.forEach { $0.dropped(at: now) }
  }

  /// The host kept the session through the drop and sends what it missed: what was live is live
  /// again, with nothing read or watched again.
  private func resumed() {
    resuming = true
    if listsDropped {
      cachedAt = nil
      listsDropped = false
    }
    sessionModels.values.forEach { $0.resumed() }
  }

  /// The host's id on the relay, which a group's requests name it by.
  private(set) var relayId: String?
  /// Last `HostRelay` remembered from `KnownHost`, classified dynamically against verified official origins.
  private(set) var knownRelay: HostRelay?
  /// Per-host relay route override (`follow`, `auto`, `prefer:*`, or legacy `own`/`official`).
  private(set) var relayRoutePreference: RelayRoutePreference = .follow
  /// Direct LAN/VPN addresses last reported by this host.
  private(set) var directAddresses: [DirectAddress] = []

  /// All owner-hosted relay endpoints configured by this host in priority order.
  var ownRelayEndpoints: [OwnRelayEndpoint] {
    let main = app?.account.services.relay ?? CloudServices.current.relay
    let officialOrigins = app?.account.regionStatus.snapshot.officialOrigins ?? []
    return knownRelay?.ownEndpoints(main: main, officialOrigins: officialOrigins) ?? []
  }

  /// Primary owner-hosted relay endpoint configured by this host, if any.
  var ownRelayEndpoint: OwnRelayEndpoint? {
    ownRelayEndpoints.first
  }

  /// Normalized owner-hosted relay origin for this host, never matching a verified official relay.
  var ownRelayOrigin: String? {
    if knownRelay != nil { return ownRelayEndpoint?.url }
    guard let raw = info.ownRelay else { return nil }
    let normalized = Relay.origin(of: raw) ?? raw
    let officialOrigins = app?.account.regionStatus.snapshot.officialOrigins ?? []
    return officialOrigins.contains(normalized) ? nil : raw
  }

  /// Whether this host can also be reached over cloud Kettu relays (Official Pro or Community Pool).
  var usesKettuRelay: Bool {
    let main = app?.account.services.relay ?? CloudServices.current.relay
    let officialOrigins = app?.account.regionStatus.snapshot.officialOrigins ?? []
    if let groups = knownRelay?.groups {
      return !groups.isEmpty
    }
    return knownRelay?.usesOfficialRelay(main: main, officialOrigins: officialOrigins) ?? false
  }

  /// Whether both a cloud Kettu relay and an owner-hosted relay are available for this host.
  var isDualRelay: Bool { !ownRelayEndpoints.isEmpty && usesKettuRelay }

  /// Effective client-side relay chain and routing mode for this host.
  var relayChain: (mode: RelayRoutingMode, slots: [RelayUIModel.HostChainSlot]) {
    let main = app?.account.services.relay ?? CloudServices.current.relay
    let snapshot = app?.account.regionStatus.snapshot ?? RelayRegionService.Snapshot()
    return RelayUIModel.buildHostRelayChain(
      hostRelay: knownRelay, regions: snapshot, routePreference: relayRoutePreference, main: main)
  }

  /// Whether this host offers multiple relay tiers/endpoints to choose or fail over between.
  var hasMultipleRelays: Bool {
    relayChain.slots.count >= 2 || isDualRelay || (knownRelay?.hasMultiRelayMetadata == true)
  }

  /// Classification of this host's active connection route, including failover status and RD gate.
  var activeRouteInfo: RelayUIModel.HostActiveRoute {
    let main = app?.account.services.relay ?? CloudServices.current.relay
    let snapshot = app?.account.regionStatus.snapshot ?? RelayRegionService.Snapshot()
    return RelayUIModel.classifyHostActiveRoute(
      reach: reach, hostRelay: knownRelay, regions: snapshot, routePreference: relayRoutePreference, main: main)
  }

  /// Permitted Remote Desktop relay fallback chain (self-hosted & Official Pro ONLY).
  var remoteDesktopRelayChain: [RelayUIModel.HostChainSlot] {
    let main = app?.account.services.relay ?? CloudServices.current.relay
    let snapshot = app?.account.regionStatus.snapshot ?? RelayRegionService.Snapshot()
    return RelayUIModel.hostRemoteDesktopPath(
      hostRelay: knownRelay, regions: snapshot, routePreference: relayRoutePreference, main: main)
  }

  /// Whether the active control lane is on a relay tier blocked for Remote Desktop
  /// (Community Sponsored Pool or primary fallback main relay).
  var isOnBlockedRdRelay: Bool {
    activeRouteInfo.isBlockedForRd
  }

  /// Keeps which account the host belongs to, its relay id, and dual-relay endpoints from KnownHost.
  func remember(_ known: KnownHost) {
    if account != known.account {
      // Reset delta sync cursor when the host switches accounts so cursors are never reused across accounts.
      if account != nil || known.account != nil {
        cache.resetSessionsRevision()
        hasLiveSessionSync = false
      }
      account = known.account
    }
    if refusedAccount != known.refusedAccount { refusedAccount = known.refusedAccount }
    if relayId != known.relay?.id { relayId = known.relay?.id }
    if knownRelay != known.relay { knownRelay = known.relay }
    let endpoint = ownRelayEndpoint
    if relayRoutePreference != known.relayRoutePreference { relayRoutePreference = known.relayRoutePreference }
    if directAddresses != known.addresses { directAddresses = known.addresses }
    if info.ownRelay != endpoint?.url { info.ownRelay = endpoint?.url }
  }

  /// Updates this host's per-host relay route preference (`auto`, `own`, or `official`).
  func setRelayRoutePreference(_ preference: RelayRoutePreference) {
    guard let remote, relayRoutePreference != preference else { return }
    relayRoutePreference = preference
    Task { await remote.setRelayRoutePreference(preference) }
  }

  /// Localized display label for an official relay origin (`"Main relay"`, region name, or `nil`
  /// when a non-main official node has no name yet), never exposing raw hostnames or IPs.
  func officialRelayRegionLabel(
    for origin: String,
    region: String? = nil,
    regionNames: [String: String] = [:]
  ) -> String? {
    let main = app?.account.services.relay ?? CloudServices.current.relay
    if let status = app?.account.regionStatus {
      return status.regionLabel(origin, main: main, fallbackRegion: region, fallbackNames: regionNames)
    }
    let normalized = Relay.origin(of: origin) ?? origin
    let normalizedMain = Relay.origin(of: main) ?? main
    if normalized == normalizedMain { return String(localized: "Main relay") }
    if let region, RelayRegionStatus.isSafeRegionLabel(region) {
      let safeNames = regionNames.filter { RelayRegionStatus.isSafeRegionLabel($0.value) }
      let lang = ShownLanguage.code ?? Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first
      return RelayRegions.localizedName(fallback: region, names: safeNames, language: lang)
    }
    if let code = Relay.region(of: normalized, main: normalizedMain) {
      return String(localized: "Region \(code.uppercased())")
    }
    return nil
  }

  /// Localized display name for an official relay origin, falling back to safe reach metadata or a
  /// generic official label (never `"Main relay"` for non-main nodes, never raw hostnames or IPs).
  func officialRelayRegionName(
    for origin: String,
    region: String? = nil,
    regionNames: [String: String] = [:]
  ) -> String {
    officialRelayRegionLabel(for: origin, region: region, regionNames: regionNames)
      ?? String(localized: "Official relay")
  }

  /// Privacy-safe localized description of how this device currently reaches the host.
  var reachLabel: String? {
    switch activeRouteInfo.kind {
    case .direct(let address):
      return String(localized: "Direct · \(address.host)")
    case .ownRelay(_, let label, _):
      return String(localized: "Own relay · \(label)")
    case .officialRelay(let origin, let region, let regionNames):
      if let label = officialRelayRegionLabel(for: origin, region: region, regionNames: regionNames) {
        return String(localized: "Official relay · \(label)")
      }
      return String(localized: "Official relay")
    case .communityRelay(let origin, let region, let regionNames):
      if let label = officialRelayRegionLabel(for: origin, region: region, regionNames: regionNames) {
        return String(localized: "Community pool · \(label)")
      }
      return String(localized: "Community pool")
    case .mainRelay:
      return String(localized: "Main relay")
    case .disconnected:
      return nil
    }
  }

  /// Whether the host belongs to another account than `signedIn`, so it is folded away.
  func belongsElsewhere(signedIn: String?) -> Bool {
    var known = KnownHost(name: info.name, publicKey: Data(), addresses: [])
    known.account = account
    known.refusedAccount = refusedAccount
    return known.belongsElsewhere(signedIn: signedIn)
  }

  /// Asks the host to call this device `name`; `deviceName` changes once the host says so.
  func rename(_ name: String) async throws {
    guard let remote else { return }
    try await remote.rename(name)
  }

  /// What the host's status line says instead of the connection state: why the host closed, why
  /// the relay did not reach it, or that a host reached only directly cannot be reached.
  var notice: String? {
    if let closing, state != .connected { return closing.notice }
    if state == .unreachable && remote != nil {
      if case .missed(let relay?) = reach {
        let usesOfficial = usesKettuRelay && (app?.account.isSignedIn ?? true) && (app?.account.relayOn ?? true)
        return relay.notice(ownRelay: ownRelayOrigin, usesKettu: usesOfficial)
      }
      return String(localized: "Can't reach this computer")
    }
    return nil
  }

  /// The name of the relay its owner runs, as "relay.example.com", when the host is on one.
  var ownRelayName: String? { ownRelayOrigin.map(OwnRelay.name) }

  /// The connection state, or the notice in its place.
  var statusLabel: String { notice ?? state.label }

  /// Tries to connect at once instead of at the end of the wait.
  func retry() {
    guard let remote else { return }
    nextTry = nil
    Task { await remote.retry() }
  }

  func setForeground(_ foreground: Bool) {
    if foreground { followers.values.forEach { $0.yield(.foreground) } }
    references.setForeground(foreground)
    guard let remote else { return }
    Task { await remote.setForeground(foreground) }
  }

  /// Starts following the connection; once only, so starting a host already started does nothing.
  func start() {
    guard task == nil else { return }
    // In batches, so the backlog of a suspended or busy app costs the screens one update.
    let messages = client.channel.messages().batched()
    task = Task { [weak self] in
      for await arrived in messages {
        guard let self else { return }
        self.handle(arrived)
        // The host sends a session's patches every 16 ms; those that come meanwhile, of any
        // session, are applied together, so the screen redraws at most once a frame for them.
        if arrived.contains(where: Self.carriesPatches) { try? await Task.sleep(for: .milliseconds(16)) }
      }
    }
  }

  func stop() {
    task?.cancel()
    task = nil
    reloadGeneration += 1
    reloadTask?.cancel()
    reloadTask = nil
    sessionModels.values.forEach { $0.cancelOpening() }
    daemonBackfillTask?.cancel()
    daemonBackfillTask = nil
    browserTabs.clear()
    terminalFeed?.finish()
    deviceFeed?.finish()
    remoteDesktopFeeds.values.forEach { $0.finish() }
    remoteDesktopFeeds.removeAll()
    if let remote { Task { await remote.stop() } }
  }

  /// 存量已配对但未登录账号的 daemon 在线后，后台静默以 existing 模式补登入账（超额不踢人、不断连）。
  func maybeBackfillDaemonAccount() {
    guard let remote, let app, state == .connected, !daemonBackfillLimitHit else { return }
    guard daemonBackfillTask == nil else { return }
    daemonBackfillTask = Task { [weak self] in
      defer { self?.daemonBackfillTask = nil }
      let backoffs: [Duration] = [.seconds(30), .seconds(120), .seconds(600), .seconds(3600)]
      var attempt = 0
      while !Task.isCancelled {
        guard let self, let app = self.app, self.state == .connected, !self.daemonBackfillLimitHit else { return }
        guard let snapshot = await remote.latestAttachSnapshot, app.needsDaemonAccountAttach(snapshot) else { return }
        if attempt > 0 {
          let wait = backoffs[min(attempt - 1, backoffs.count - 1)]
          try? await Task.sleep(for: wait)
          if Task.isCancelled { return }
          guard self.state == .connected, !self.daemonBackfillLimitHit else { return }
        }
        guard let latest = await remote.latestAttachSnapshot, app.needsDaemonAccountAttach(latest) else { return }
        switch await app.attachDaemonAccount(on: remote, snapshot: latest, mode: .existing) {
        case .attached, .notNeeded, .otherAccount:
          return
        case .deviceLimit:
          // 存量主机超额时本连接周期停止重试，保持连接不踢人
          self.daemonBackfillLimitHit = true
          return
        case .failed:
          attempt += 1
        }
      }
    }
  }

  /// Top-level sessions that are not archived; sub-agents open from their parent's card, a
  /// routine's runs from its page and a task's steps from the task.
  var visibleSessions: [SessionSummary] {
    summaries.values.filter {
      $0.archivedAt == nil && $0.parentId == nil && ($0.origin == .user || $0.origin == .subagent)
    }
  }

  /// Every session the user started that is not archived, sub-sessions they forked included; the
  /// agents' own sub-agent sessions and routine runs are listed under their parents and routines.
  /// A session whose parent is archived left with it, though only the parent carries `archivedAt`.
  var userSessions: [SessionSummary] {
    summaries.values.filter { $0.origin == .user && !isArchived($0.id) }
  }

  /// Reads a task's step sessions into the lists, which leave them out.
  func loadTaskSessions(_ taskId: String) async {
    guard let sessions = try? await client.taskSessions(taskId) else { return }
    cache.add(sessions: sessions)
    saveLists()
  }

  func project(_ path: String) -> Project? {
    if let exact = projects.first(where: { $0.path == path }) {
      return exact
    }
    let normalized = SessionLocationInfo.normalizePath(path)
    guard !normalized.isEmpty else { return nil }
    return projects.first { SessionLocationInfo.normalizePath($0.path) == normalized }
  }

  func projectIcon(_ path: String) -> ProjectIcon? {
    project(path)?.icon
  }

  func projectName(_ path: String) -> String {
    if let named = project(path)?.name, !named.isEmpty {
      return named
    }
    return SessionLocationInfo.lastPathComponent(path)
  }

  /// Puts a project just before `before`, or last with nil, at once here and then on the host,
  /// which lists them again in that order; a refusal puts back the host's order.
  func moveProject(_ path: String, before: String?) {
    guard cache.moveProject(path, before: before) else { return }
    Task {
      do {
        try await client.moveProject(path, before: before)
      } catch {
        actionError = words(for: error)
        if let projects = try? await client.projects() { cache.load(projects: projects) }
      }
      saveLists()
    }
  }

  /// Updates a project's custom icon (or resets it to the default folder when `icon` is `nil`) on
  /// the host and refreshes the local cache immediately.
  @discardableResult
  func updateProjectIcon(_ path: String, icon: ProjectIcon?) async throws -> Project {
    let updated = try await client.updateProject(path, icon: .set(icon))
    cache.upsert(project: updated)
    publish()
    saveLists()
    return updated
  }

  /// Syncs `sessionId`'s reported desktop browser tabs once per connection if not already known.
  func ensureBrowserTabs(for sessionId: String) async {
    guard state.isConnected else { return }
    await browserTabs.ensureLoaded(sessionId, using: client)
  }

  /// Fetches `sessionId`'s latest reported desktop browser tabs from the host.
  @discardableResult
  func refreshBrowserTabs(for sessionId: String) async -> [SessionBrowserTab] {
    guard state.isConnected else { return [] }
    return await browserTabs.load(sessionId, using: client)
  }

  /// A session's thread when this device already holds it, without reading it.
  func loadedThread(_ id: String) -> ThreadState? { sessionModels[id]?.thread }

  func session(_ id: String) -> SessionModel {
    if let model = sessionModels[id] { return model }
    let model = SessionModel(host: self, id: id)
    sessionModels[id] = model
    return model
  }

  /// A screen showed the session or left it, which makes it the latest; the threads of sessions
  /// left before the last few go on the next main-actor turn.
  func screenChanged(_ sessionId: String) {
    recentSessions.removeAll { $0 == sessionId }
    recentSessions.append(sessionId)
    if recentSessions.count > Self.keptThreads { recentSessions.removeFirst(recentSessions.count - Self.keptThreads) }
    scheduleReleaseThreads()
  }

  /// Coalesces off-screen thread releases onto the next main-actor turn so UI transitions never
  /// synchronously mutate unrelated `@Observable` session models inside SwiftUI/UIKit layout passes.
  func scheduleReleaseThreads() {
    guard !pendingReleaseThreads else { return }
    pendingReleaseThreads = true
    Task { [weak self] in
      guard let self else { return }
      self.pendingReleaseThreads = false
      self.releaseThreads()
    }
  }

  /// Lets go of the threads of the sessions no screen holds and the host does not send, but those
  /// of the last few left unless `all`, as under memory pressure. Going back to one draws the copy
  /// saved on this device, then reads the host's.
  func releaseThreads(all: Bool = false) {
    let kept = all ? [] : Set(recentSessions)
    for (id, model) in sessionModels where !kept.contains(id) && !screens.isOnScreen(id) && !screens.isWatched(id) {
      model.releaseThread()
    }
  }

  // MARK: Session actions the list and the session menu share

  private func run(_ action: @escaping () async throws -> Void) {
    Task {
      do { try await action() } catch { actionError = words(for: error) }
    }
  }

  func pin(_ id: String, _ pinned: Bool) { run { try await self.client.pin(id, pinned: pinned) } }
  /// Archives a session, its row leaving the lists at once; a failure brings it back and calls `failed`.
  func archive(_ id: String, subSessions: Bool = true, failed: @escaping () -> Void = {}) {
    let at = Date.now.timeIntervalSince1970 * 1000
    cache.archiveNow(id, subSessions: subSessions, at: at)
    Task {
      do {
        try await client.archive(id, subSessions: subSessions)
        cache.archiveSettled(id, at: at, archived: true)
      } catch {
        cache.archiveSettled(id, at: at, archived: false)
        actionError = words(for: error)
        failed()
      }
    }
  }
  func unarchive(_ id: String) { run { try await self.client.unarchive(id) } }
  /// 立即乐观删除会话及其后代会话（详情页等非列表场景使用）；若主机删除失败则自动恢复。
  func delete(_ id: String) {
    let at = Date.now.timeIntervalSince1970 * 1000
    let removed = cache.deleteNow(id, at: at)
    Task {
      do {
        try await self.client.delete(id)
        self.settleDeleteSession(id, at: at, deleted: true, removedIds: removed)
      } catch {
        self.settleDeleteSession(id, at: at, deleted: false, removedIds: removed)
        self.actionError = self.words(for: error)
      }
    }
  }

  // MARK: - 粒子消散三阶段删除事务（供 DustCoordinator 编排）

  func holdDeleteSession(_ id: String, at token: Double) -> Set<String> {
    cache.holdDelete(id, at: token)
  }

  func commitDeleteSession(_ id: String, at token: Double) -> Set<String> {
    cache.commitDelete(id, at: token)
  }

  func deleteSessionNow(_ id: String, at token: Double) -> Set<String> {
    cache.deleteNow(id, at: token)
  }

  func settleDeleteSession(_ id: String, at token: Double, deleted: Bool, removedIds: Set<String>) {
    cache.deleteSettled(id, at: token, deleted: deleted)
    if deleted {
      for sessionId in removedIds.union([id]) {
        drafts?.remove(sessionId, on: self.id)
      }
    }
  }

  func holdDeleteTask(_ id: String, at token: Double) -> Set<String> {
    cache.holdDeleteTask(id, at: token)
  }

  func commitDeleteTask(_ id: String, at token: Double) -> Set<String> {
    cache.commitDeleteTask(id, at: token)
  }

  func deleteTaskNow(_ id: String, at token: Double) -> Set<String> {
    cache.deleteTaskNow(id, at: token)
  }

  func settleDeleteTask(_ id: String, at token: Double, deleted: Bool) {
    cache.deleteTaskSettled(id, at: token, deleted: deleted)
  }

  /// Archived itself or below a parent that is, as the host decides: a sub-session leaves with its tree.
  func isArchived(_ id: String) -> Bool {
    var seen: Set<String> = []
    var current = summary(id)
    while let summary = current, seen.insert(summary.id).inserted {
      if summary.archivedAt != nil { return true }
      current = summary.parentId.flatMap { self.summary($0) }
    }
    return false
  }

  /// Archived sessions, latest first: top-level user sessions and archived `bot_work` sessions
  /// (shown with a Bot badge), excluding `bot_main` and sub-agents.
  var archivedSessions: [SessionSummary] {
    summaries.values.filter {
      $0.isVisibleInArchive && !($0.parentId.map(isArchived) ?? false)
    }
    .sorted { ($0.archivedAt ?? 0) > ($1.archivedAt ?? 0) }
  }

  // MARK: Bots

  /// Active Bot work sessions on this computer currently waiting for user approval.
  var waitingBotWorkSessions: [SessionSummary] {
    summaries.values.filter {
      $0.archivedAt == nil && $0.origin == .botWork && $0.waits
    }
    .sorted { $0.updatedAt > $1.updatedAt }
  }

  /// 当前宿主机上处于等待用户审批的 Bot 对话会话（`bot_main`，含已上报的 `bot_work_request` 与授权请求）。
  var waitingBotMainSessions: [SessionSummary] {
    summaries.values.filter {
      $0.archivedAt == nil && $0.origin == .botMain && $0.waits
    }
    .sorted { $0.updatedAt > $1.updatedAt }
  }

  func bot(_ id: String) -> BotView? {
    botById[id]
  }

  func requests(forBot botId: String) -> [BotRequest] {
    botRequests.filter { $0.botId == botId }
  }

  /// Installed plugin channels explicitly bound and enabled on `botId`.
  func boundChannels(forBot botId: String) -> [BotChannelView] {
    guard let bot = bot(botId) else { return [] }
    return botChannels.filter { bot.binding(for: $0.channelKey)?.enabled == true }
  }

  /// Resolves the dynamic channel badge label (`channelShortLabel ?? channelTitle`) for a Bot work
  /// session by looking up its matching request record.
  func botSourceLabel(for summary: SessionSummary) -> String? {
    guard let ref = summary.bot else { return nil }
    let matched = botRequests.first {
      (ref.requestId != nil && $0.id == ref.requestId) || $0.sessionId == summary.id
    }
    return matched?.source.badgeLabel
  }

  /// 统计指定 Bot 当前真正需要用户审批的数量（仅统计已升级的 `waiting_user` 请求与等待中的 `bot_main` 对话，
  /// 不再把 Bot 自己正在处理的未升级 `bot_work` 误计入）。
  func waitingBotWorkCount(for botId: String) -> Int {
    let escalatedRequests = botRequests.count {
      $0.botId == botId && $0.archivedAt == nil && $0.status == .waitingUser
    }
    let waitingMain = summaries.values.reduce(0) { total, summary in
      guard summary.archivedAt == nil, summary.origin == .botMain, summary.bot?.botId == botId, summary.waits else {
        return total
      }
      return total + max(1, summary.permissionCount)
    }
    return max(escalatedRequests, waitingMain)
  }

  /// Refreshes cached start options for every agent on this host.
  func refreshAgentOptions() async {
    guard state.isConnected, let options = try? await client.agentOptions() else { return }
    for item in options { cache.apply(.agentOptions(item)) }
    saveLists()
  }

  /// 主动拉取主机最新智能体列表并写入缓存，作为重命名等管理操作后事件广播的兜底同步。
  func refreshAgents() async {
    guard state.isConnected, let latest = try? await client.agents() else { return }
    for item in latest { cache.apply(.agentStatus(item)) }
    saveLists()
  }

  func refreshBots() async {
    async let listTask = try? client.bots()
    async let targetsTask = try? client.botTargets()
    if let list = await listTask {
      cache.load(bots: list)
      saveLists()
    }
    if let targets = await targetsTask, !targets.isEmpty || botTargets.isEmpty {
      botTargets = targets
    }
  }

  /// 刷新当前宿主机可见的本地及配对电脑项目目标缓存。
  func refreshBotTargets() async {
    guard let targets = try? await client.botTargets() else { return }
    botTargets = targets
  }

  /// 刷新当前宿主机的 Kettu 托管 SSH 服务器列表缓存。
  func refreshSshServers() async {
    guard state.isConnected, let vault = try? await client.sshVault() else { return }
    sshServers = vault.activeServers
  }

  /// 判断指定租约 ID 当前是否仍处于活跃状态（供 `SshAccessLine` 控制「撤销」按钮显示）。
  func isSshLeaseActive(_ leaseId: String) -> Bool {
    activeSshLeaseIds.contains(leaseId)
  }

  /// 查看包含已授予 SSH 访问租约的会话时，按需向宿主机拉取一次该会话的活跃租约列表。
  func ensureSshLeasesLoaded(for sessionId: String) async {
    guard state.isConnected, !hasLoadedHostSshLeases, !loadedSshLeaseSessions.contains(sessionId) else { return }
    loadedSshLeaseSessions.insert(sessionId)
    do {
      let fetched = try await client.listSshLeases(sessionId: sessionId)
      guard !hasLoadedHostSshLeases else { return }
      // 按会话合并租约，保留其他会话已拉取到的活跃租约，同时替换本会话的快照。
      var merged = sshLeases.filter { $0.sessionId != sessionId }
      merged.append(contentsOf: fetched)
      sshLeases = merged
      activeSshLeaseIds = Set(merged.map(\.id))
    } catch {
      loadedSshLeaseSessions.remove(sessionId)
    }
  }

  /// 撤销指定的托管 SSH 会话租约，并立即在本地乐观移除活跃标记。
  @discardableResult
  func revokeSshLease(_ leaseId: String) async throws -> Int {
    let revoked = try await client.revokeSshLease(leaseId: leaseId)
    if activeSshLeaseIds.contains(leaseId) {
      activeSshLeaseIds.remove(leaseId)
      sshLeases.removeAll { $0.id == leaseId }
    }
    return revoked
  }

  /// 应用主机实时广播的活跃 SSH 租约全量列表（`ssh.leases` 事件）。
  private func applySshLeases(_ leases: [SshAccessLease]) {
    sshLeases = leases
    activeSshLeaseIds = Set(leases.map(\.id))
    hasLoadedHostSshLeases = true
  }

  /// 断线或非恢复态重连时重置本地 SSH 租约缓存，避免展示过期的撤销按钮。
  private func clearSshLeases() {
    if !sshLeases.isEmpty { sshLeases = [] }
    if !activeSshLeaseIds.isEmpty { activeSshLeaseIds = [] }
    hasLoadedHostSshLeases = false
    loadedSshLeaseSessions.removeAll()
  }

  /// 可用于驱动 Bot 协调器对话的 Agent 列表（已注册、可启动、未隐藏且支持 HTTP MCP）。
  var botAgentChoices: [AgentStatus] {
    agents.menuAgents.filter { $0.capabilities?.mcpHttp != false }
  }

  /// 登记或更新某个页面正在查看的 Bot 与对话会话；已连接时同步本地乐观清除未读并有序上报 `bots.show`。
  func botAppear(_ screen: UUID, botId: String, chatSessionId: String? = nil) {
    if state.isConnected {
      clearBotUnreadOptimistically(botId)
    }
    botScreens.appear(screen, botId: botId, chatSessionId: chatSessionId)
  }

  /// 撤销某个页面的 Bot 可见性声明；仅当不再有任何页面查看该 Bot 时才向主机上报切换或 `nil`。
  func botDisappear(_ screen: UUID) {
    botScreens.disappear(screen)
  }

  /// 对当前位于前台的全部 Bot 乐观清除本地未读态（避免在 `bots.show` 回推前或 `bots.list` 旧快照覆盖时闪烁）。
  private func clearUnreadForVisibleBots() {
    guard state.isConnected else { return }
    for botId in botScreens.shownBotIds {
      clearBotUnreadOptimistically(botId)
    }
  }

  /// 仅当本地缓存中指定 Bot 确实处于未读态时才写入清除，避免触发多余的列表发布。
  private func clearBotUnreadOptimistically(_ botId: String) {
    guard cache.bots[botId]?.unread == true else { return }
    cache.clearBotUnread(botId)
  }

  /// 刷新单个 Bot 最新视图。
  func refreshBot(_ botId: String) async {
    guard state.isConnected, var fresh = try? await client.bot(botId) else { return }
    if botScreens.isShowing(botId), fresh.unread { fresh.unread = false }
    cache.apply(.botChanged(fresh))
    saveLists()
  }

  /// 导出 Bot 完整归档压缩包（.zip）。
  func exportBot(_ botId: String) async throws -> BotExportResult {
    try await client.exportBot(botId)
  }

  /// 迁移 Bot 到另一台已配对的主电脑。
  func moveBotHome(_ botId: String, toHostId hostId: String) async throws {
    try await client.moveBotHome(botId, hostId: hostId)
    cache.apply(.botRemoved(botId: botId))
    saveLists()
  }

  /// 忽略一批 30 天闲置 Bot 的提醒。
  func dismissIdleBots(_ botIds: [String]) async {
    do {
      _ = try await client.dismissIdleBots(botIds)
      await refreshBots()
    } catch {
      actionError = words(for: error)
    }
  }

  /// 上传自定义头像图片，并刷新头像缓存。
  func uploadBotAvatar(
    _ botId: String, mimeType: String, dataBase64: String, crop: BotAvatar.Crop? = nil
  ) async throws -> BotView {
    let updated = try await client.uploadBotAvatar(
      botId: botId, mimeType: mimeType, dataBase64: dataBase64, crop: crop)
    botAvatarImages[botId] = nil
    cache.apply(.botChanged(updated))
    saveLists()
    return updated
  }

  /// 校验本地或远端普通文件夹路径是否安全有效。
  func checkBotFolder(hostId: String?, path: String) async throws -> BotCheckFolderResult {
    try await client.checkBotFolder(hostId: hostId, path: path)
  }

  // MARK: Bot 多对话

  /// 在主对话之外开启一条并行对话（或复用已有的空对话）。
  func newBotChat(_ botId: String) async throws -> BotNewChatResult {
    let result = try await client.newBotChat(botId)
    cache.apply(.botChanged(result.bot))
    saveLists()
    return result
  }

  /// 向指定 Bot 对话发送消息；首条消息可选携带启动 Agent/模型/推理强度。
  func sendBotChat(
    botId: String, chatId: String, text: String, content: [UserContent]? = nil, start: BotChatStart? = nil
  ) async throws -> BotSendMainResult {
    let result = try await client.sendBotChat(
      botId: botId, chatId: chatId, text: text, content: content, start: start)
    cache.apply(.botChanged(result.bot))
    saveLists()
    return result
  }

  /// Archives a Bot chat optimistically, reconciling with the host snapshot or rolling back on failure.
  func archiveBotChat(botId: String, chatId: String) async throws -> BotView {
    let previous = cache.bots[botId]
    let optimistic = previous.flatMap { Self.optimisticBotChat($0, chatId: chatId, archived: true) }
    if let optimistic {
      cache.apply(.botChanged(optimistic))
    }
    do {
      let updated = try await client.archiveBotChat(botId: botId, chatId: chatId)
      cache.apply(.botChanged(updated))
      saveLists()
      return updated
    } catch {
      if let previous, let optimistic, cache.bots[botId] == optimistic {
        cache.apply(.botChanged(previous))
      }
      throw error
    }
  }

  /// Restores an archived Bot chat optimistically, reconciling with the host snapshot or rolling back on failure.
  func restoreBotChat(botId: String, chatId: String) async throws -> BotView {
    let previous = cache.bots[botId]
    let optimistic = previous.flatMap { Self.optimisticBotChat($0, chatId: chatId, archived: false) }
    if let optimistic {
      cache.apply(.botChanged(optimistic))
    }
    do {
      let updated = try await client.restoreBotChat(botId: botId, chatId: chatId)
      cache.apply(.botChanged(updated))
      saveLists()
      return updated
    } catch {
      if let previous, let optimistic, cache.bots[botId] == optimistic {
        cache.apply(.botChanged(previous))
      }
      throw error
    }
  }

  /// Applies a local archive/restore transition to a cached BotView before the host replies.
  private static func optimisticBotChat(_ bot: BotView, chatId: String, archived: Bool) -> BotView? {
    guard var chats = bot.chats, let index = chats.firstIndex(where: { $0.id == chatId }) else {
      return nil
    }
    var next = bot
    let target = chats[index]
    if archived {
      if target.sessionId == nil {
        chats.remove(at: index)
      } else {
        chats[index].archived = true
      }
      next.chats = chats
      if next.defaultChatId == chatId || (target.sessionId != nil && next.mainSessionId == target.sessionId) {
        let nextDefault = chats.filter(\.isDefaultCandidate).max(by: { $0.updatedAt < $1.updatedAt })
        next.defaultChatId = nextDefault?.id
        next.mainSessionId = nextDefault?.sessionId
      }
    } else {
      chats[index].archived = false
      next.chats = chats
      if next.defaultChatId == nil && chats[index].isDefaultCandidate {
        next.defaultChatId = chatId
        next.mainSessionId = chats[index].sessionId
      }
    }
    return next == bot ? nil : next
  }

  /// 永久删除一条 Bot 对话及其底层会话。
  func deleteBotChat(botId: String, chatId: String) async throws -> BotView {
    let updated = try await client.deleteBotChat(botId: botId, chatId: chatId)
    cache.apply(.botChanged(updated))
    saveLists()
    return updated
  }

  /// 重命名指定 Bot 对话。
  func renameBotChat(botId: String, chatId: String, title: String) async throws -> BotView {
    let updated = try await client.renameBotChat(botId: botId, chatId: chatId, title: title)
    cache.apply(.botChanged(updated))
    saveLists()
    return updated
  }

  /// 将指定个人对话设为当前默认对话。
  func setBotDefaultChat(botId: String, chatId: String) async throws -> BotView {
    let updated = try await client.setBotDefaultChat(botId: botId, chatId: chatId)
    cache.apply(.botChanged(updated))
    saveLists()
    return updated
  }

  /// 单独设置某条对话的权限级别。
  func setBotChatLevel(botId: String, chatId: String, level: BotGrantLevel) async throws -> BotView {
    let updated = try await client.setBotChatLevel(botId: botId, chatId: chatId, level: level)
    cache.apply(.botChanged(updated))
    saveLists()
    return updated
  }

  // MARK: Bot 空间与外部记忆提议

  /// 获取 Bot 空间三分区清单（Notes / From you / Temp）。
  func botSpaceList(_ botId: String) async throws -> BotSpaceList {
    try await client.botSpaceList(botId)
  }

  /// 上传文件到 Bot 空间的 From you 分区。
  func botSpaceAdd(botId: String, name: String, bytes: Data) async throws -> BotWorkspaceEntry {
    try await client.botSpaceAdd(botId: botId, name: name, bytes: bytes)
  }

  /// 拉取某只 Bot 待主人确认的外部记忆提议。
  func refreshBotMemoryProposals(_ botId: String) async {
    guard state.isConnected, let list = try? await client.botMemoryProposals(botId) else { return }
    cache.load(botMemoryProposals: list, for: botId)
  }

  /// 同意或忽略一条外部记忆提议。
  func answerBotMemoryProposal(botId: String, proposal: BotMemoryProposal, remember: Bool) async throws {
    try await client.answerBotMemoryProposal(
      botId: botId, sessionId: proposal.sessionId, entryId: proposal.entryId, remember: remember)
    let remaining = (botMemoryProposals[botId] ?? []).filter { $0.id != proposal.id }
    cache.load(botMemoryProposals: remaining, for: botId)
  }

  // MARK: Bot 交付、队列与只读工作会话操作

  /// 对代码交付卡片执行用户动作（推分支开 PR / 合并 / 丢弃 / 暂停交付 / 继续交付）。
  func botDeliveryAction(requestId: String, action: BotDeliveryAction) async throws -> BotRequest {
    let updated = try await client.botDeliveryAction(requestId: requestId, action: action)
    cache.apply(.botRequest(updated))
    saveLists()
    return updated
  }

  /// 将等待离线电脑的任务改派到另一台电脑。
  func moveBotRequest(requestId: String, hostId: String?) async throws -> BotRequest {
    let updated = try await client.moveBotRequest(requestId: requestId, hostId: hostId)
    cache.apply(.botRequest(updated))
    saveLists()
    return updated
  }

  /// 将排队中的任务提到队列最前。
  func moveBotRequestToFront(requestId: String) async throws -> BotRequest {
    let updated = try await client.moveBotRequestToFront(requestId: requestId)
    cache.apply(.botRequest(updated))
    saveLists()
    return updated
  }

  /// 停止只读工作会话并将其完整复制为我的普通项目会话。
  func copyBotWorkAsMySession(_ sessionId: String) async throws -> BotCopiedSessionResult {
    let result = try await client.copyBotWorkAsMySession(sessionId)
    await refreshBots()
    return result
  }

  // MARK: 一对一渠道与 Webhook

  /// 为单个 Bot 连接独立的一对一外部渠道凭据。
  func connectBotChannel(
    botId: String, channelKey: String, credentials: [String: String]
  ) async throws -> BotView {
    let updated = try await client.connectBotChannel(
      botId: botId, channelKey: channelKey, credentials: credentials)
    cache.apply(.botChanged(updated))
    await refreshBotChannels()
    return updated
  }

  /// 断开并忘掉单个 Bot 在一对一外部渠道的凭据。
  func disconnectBotChannel(botId: String, channelKey: String) async throws -> BotView {
    let updated = try await client.disconnectBotChannel(botId: botId, channelKey: channelKey)
    cache.apply(.botChanged(updated))
    await refreshBotChannels()
    return updated
  }

  /// 解绑某个已配对的主人账号。
  func unbindBotChannelOwner(botId: String, channelKey: String, ownerId: String) async throws {
    try await client.unbindBotChannelOwner(botId: botId, channelKey: channelKey, ownerId: ownerId)
    await refreshBotChannels()
  }

  /// 同意或拒绝群聊加入申请。
  func answerBotChannelGroup(botId: String, channelKey: String, chatId: String, join: Bool) async throws {
    try await client.answerBotChannelGroup(botId: botId, channelKey: channelKey, chatId: chatId, join: join)
    await refreshBotChannels()
  }

  /// 从已接群聊名单中移除群聊。
  func removeBotChannelGroup(botId: String, channelKey: String, chatId: String) async throws {
    try await client.removeBotChannelGroup(botId: botId, channelKey: channelKey, chatId: chatId)
    await refreshBotChannels()
  }

  /// 审核发送或留在 Kettu 内的待确认群回帖。
  func answerBotChannelReply(
    botId: String, replyId: String, sendToChannel: Bool, text: String? = nil
  ) async throws -> BotView {
    let updated = try await client.answerBotChannelReply(
      botId: botId, replyId: replyId, sendToChannel: sendToChannel, text: text)
    cache.apply(.botChanged(updated))
    saveLists()
    return updated
  }

  /// 新建 Webhook 入口并返回一次性签名密钥。
  func createBotWebhook(botId: String, webhook: BotWebhookInput) async throws -> BotWebhookSecretResult {
    let result = try await client.createBotWebhook(botId: botId, webhook: webhook)
    cache.apply(.botChanged(result.bot))
    saveLists()
    return result
  }

  /// 更新已有 Webhook 入口。
  func updateBotWebhook(botId: String, webhookId: String, changes: BotWebhookInput) async throws -> BotView {
    let updated = try await client.updateBotWebhook(botId: botId, webhookId: webhookId, changes: changes)
    cache.apply(.botChanged(updated))
    saveLists()
    return updated
  }

  /// 轮换 Webhook 签名密钥并返回新的一次性密钥。
  func rotateBotWebhook(botId: String, webhookId: String) async throws -> BotWebhookSecretResult {
    let result = try await client.rotateBotWebhook(botId: botId, webhookId: webhookId)
    cache.apply(.botChanged(result.bot))
    saveLists()
    return result
  }

  /// 删除指定 Webhook 入口。
  func removeBotWebhook(botId: String, webhookId: String) async throws -> BotView {
    let updated = try await client.removeBotWebhook(botId: botId, webhookId: webhookId)
    cache.apply(.botChanged(updated))
    saveLists()
    return updated
  }

  /// 在宿主机上创建新 Bot，并立即同步到本地缓存。
  func createBot(_ draft: BotDraft) async throws -> BotView {
    let created = try await client.createBot(draft)
    cache.apply(.botChanged(created))
    saveLists()
    return created
  }

  /// 增量更新 Bot 配置、受管项目、权限上限或 ROLE.md，并刷新本地状态。
  func updateBot(_ botId: String, changes: BotChanges) async throws -> BotView {
    let updated = try await client.updateBot(botId, changes: changes)
    cache.apply(.botChanged(updated))
    saveLists()
    return updated
  }

  /// 删除指定 Bot，并从本地缓存与请求台账中移除。
  func deleteBot(_ botId: String, keepSessions: Bool = true) async throws {
    try await client.deleteBot(botId, keepSessions: keepSessions)
    cache.apply(.botRemoved(botId: botId))
    botAvatarImages[botId] = nil
    saveLists()
  }

  /// 重置 Bot 的主对话线程并同步新状态。
  func resetBotMain(_ botId: String) async throws -> BotView {
    let updated = try await client.resetBotMain(botId)
    cache.apply(.botChanged(updated))
    saveLists()
    return updated
  }

  /// 列出 Bot 专属隔离工作域中的目录与文件。
  func botWorkspaceList(_ botId: String, path: String? = nil) async throws -> BotWorkspaceList {
    try await client.botWorkspaceList(botId, path: path)
  }

  /// 读取 Bot 工作域中的文本文件内容。
  func botWorkspaceRead(_ botId: String, path: String) async throws -> BotWorkspaceFileContent {
    try await client.botWorkspaceRead(botId, path: path)
  }

  /// 清理 Bot 工作域中的临时文件或指定子路径，返回已移除数量。
  func botWorkspaceClean(_ botId: String, path: String? = nil) async throws -> Int {
    try await client.botWorkspaceClean(botId, path: path)
  }

  /// 请求宿主机在本地文件管理器中展示 Bot 工作域路径。
  func botWorkspaceReveal(_ botId: String, path: String? = nil) async throws -> Bool {
    try await client.botWorkspaceReveal(botId, path: path)
  }

  func refreshBotChannels() async {
    guard let channels = try? await client.botChannels() else { return }
    cache.load(botChannels: channels)
    saveLists()
  }

  func configureBotChannel(_ channelKey: String, config: BotChannelConfigPatch) async throws -> BotChannelView {
    let updated = try await client.configureBotChannel(channelKey, config: config)
    cache.upsert(botChannel: updated)
    saveLists()
    return updated
  }

  func bindBotChannel(botId: String, channelKey: String, binding: BotChannelBindingPatch) async throws -> BotView {
    let updated = try await client.bindBotChannel(botId: botId, channelKey: channelKey, binding: binding)
    cache.apply(.botChanged(updated))
    saveLists()
    return updated
  }

  func testBotChannel(_ channelKey: String, botId: String? = nil) async throws -> BotChannelTestResult {
    try await client.testBotChannel(channelKey, botId: botId)
  }

  func startBotChannelPairing(_ channelKey: String, botId: String? = nil) async throws -> BotPairingCode {
    let code = try await client.startBotChannelPairing(channelKey, botId: botId)
    if botId == nil, var existing = cache.botChannels.first(where: { $0.channelKey == channelKey }) {
      existing.pairingCode = code
      cache.upsert(botChannel: existing)
    } else if botId != nil {
      await refreshBotChannels()
    }
    return code
  }

  func setBotPaused(_ botId: String, paused: Bool) {
    run {
      let updated = try await self.client.setBotPaused(botId, paused: paused)
      self.cache.apply(.botChanged(updated))
      self.saveLists()
    }
  }

  func sendBotMain(
    botId: String, text: String, content: [UserContent]? = nil,
    sourceSessionId: String? = nil, sourceHostId: String? = nil, start: BotChatStart? = nil
  ) async throws -> BotSendMainResult {
    let result = try await client.sendBotMain(
      botId: botId, text: text, content: content,
      sourceSessionId: sourceSessionId, sourceHostId: sourceHostId, start: start)
    cache.apply(.botChanged(result.bot))
    saveLists()
    return result
  }

  /// Answers a Bot just-in-time target authorization request (`sessions.answerBotTargetAccess`).
  func answerBotTargetAccess(
    _ sessionId: String, entryId: String, decision: BotTargetAccessDecision,
    projectMode: BotHostProjectMode? = nil, projectPaths: [String]? = nil, level: BotGrantLevel? = nil,
    registerProject: Bool? = nil
  ) async throws {
    try await client.answerBotTargetAccess(
      sessionId, entryId: entryId, decision: decision,
      projectMode: projectMode, projectPaths: projectPaths, level: level,
      registerProject: registerProject)
  }

  /// Dispatches a Bot work session to the Home Host or an authorized paired remote computer.
  func dispatchBot(_ params: BotDispatchParams) async throws -> BotRequest {
    let request = try await client.dispatchBot(params)
    cache.apply(.botRequest(request))
    saveLists()
    return request
  }

  /// Detaches a Bot work session on this host and throws on failure so callers can show inline errors.
  func detachBotSessionThrowing(_ sessionId: String) async throws -> Bool {
    let ok = try await client.detachBotSession(sessionId)
    if ok { await refreshBots() }
    return ok
  }

  func detachBotSession(_ sessionId: String) async -> Bool {
    do {
      return try await detachBotSessionThrowing(sessionId)
    } catch {
      actionError = words(for: error)
      return false
    }
  }

  /// Retries an offline-queued or failed Bot dispatch request and returns the updated request.
  func retryBotRequest(_ requestId: String) async throws -> BotRequest {
    let updated = try await client.retryPendingBotRequest(requestId)
    cache.apply(.botRequest(updated))
    saveLists()
    return updated
  }

  func retryPendingBotRequest(_ requestId: String) async {
    do {
      _ = try await retryBotRequest(requestId)
    } catch {
      actionError = words(for: error)
    }
  }

  func cancelBotRequest(_ requestId: String) async {
    do {
      let updated = try await client.cancelBotRequest(requestId)
      cache.apply(.botRequest(updated))
    } catch {
      actionError = words(for: error)
    }
  }

  func archiveDoneBotRequests(_ botId: String) async {
    do {
      _ = try await client.archiveDoneBotRequests(botId)
      await refreshBots()
    } catch {
      actionError = words(for: error)
    }
  }

  /// Dismisses specific finished or approval-timed-out requests from the Tasks panel and updates cache in place.
  @discardableResult
  func archiveBotRequests(_ requestIds: [String]) async throws -> [BotRequest] {
    guard !requestIds.isEmpty else { return [] }
    let updated = try await client.archiveBotRequests(requestIds)
    for request in updated {
      cache.apply(.botRequest(request))
    }
    if !updated.isEmpty { saveLists() }
    return updated
  }

  /// Restores previously dismissed requests back to the Tasks panel (e.g. via Undo toast).
  @discardableResult
  func unarchiveBotRequests(_ requestIds: [String]) async throws -> [BotRequest] {
    guard !requestIds.isEmpty else { return [] }
    let updated = try await client.unarchiveBotRequests(requestIds)
    for request in updated {
      cache.apply(.botRequest(request))
    }
    if !updated.isEmpty { saveLists() }
    return updated
  }

  /// Loads and caches a custom uploaded Bot avatar image via `bots.readAvatar`.
  func botAvatarImage(_ botId: String) async -> UIImage? {
    if let cached = botAvatarImages[botId] { return cached }
    guard state.isConnected, let dataUrl = try? await client.readBotAvatar(botId) else { return nil }
    guard let comma = dataUrl.firstIndex(of: ",") else { return nil }
    let base64 = String(dataUrl[dataUrl.index(after: comma)...])
    guard let data = Data(base64Encoded: base64), let image = UIImage(data: data) else { return nil }
    botAvatarImages[botId] = image
    return image
  }
  func markUnread(_ id: String, _ unread: Bool) { run { try await self.client.markUnread(id, unread: unread) } }

  /// Forks a session and returns the new one's id; from `entryId`, a reply's last agent message, up
  /// to the end of that reply's turn.
  func fork(_ id: String, entryId: String? = nil) async -> String? {
    do { return try await client.fork(id, entryId: entryId).id } catch {
      actionError = words(for: error)
      return nil
    }
  }

  /// Handles what arrived in order, each session's consecutive patch batches applied together.
  private func handle(_ messages: [ChannelMessage]) {
    var run: [PatchBatch] = []
    for message in messages {
      if let batch = Self.patches(in: message) {
        if let sessionId = run.first?.sessionId, sessionId != batch.sessionId {
          receive(run)
          run = []
        }
        run.append(batch)
        continue
      }
      receive(run)
      run = []
      handle(message)
    }
    receive(run)
  }

  private func receive(_ run: [PatchBatch]) {
    guard let sessionId = run.first?.sessionId else { return }
    sessionModels[sessionId]?.receive(run)
  }

  private static func carriesPatches(_ message: ChannelMessage) -> Bool {
    if case .event(let json) = message { json["type"]?.stringValue == "session.patches" } else { false }
  }

  private static func patches(in message: ChannelMessage) -> PatchBatch? {
    guard case .event(let json) = message, json["type"]?.stringValue == "session.patches",
      case .sessionPatches(let batch)? = try? HostEvent(json: json)
    else { return nil }
    return batch
  }

  private func handle(_ message: ChannelMessage) {
    switch message {
    case .state(let state):
      if self.state == .connected && state != .connected {
        dropped()
        app?.pairingRequests.dropped(id)
      }
      if state != .connected {
        reloadGeneration += 1
        reloadTask?.cancel()
        reloadTask = nil
        viewers = [:]
        browserTabs.clear()
        clearSshLeases()
        botScreens.disconnected()
        deviceListWatcher.disconnected()
        daemonBackfillTask?.cancel()
        daemonBackfillTask = nil
      }
      self.state = state
      createdAdmin?.connectionChanged(connected: state == .connected)
      terminalFeed?.yield(.state(state))
      deviceFeed?.yield(.state(state))
      remoteDesktopFeeds.values.forEach { $0.yield(.state(state)) }
      if state == .connected {
        closing = nil
        nextTry = nil
        daemonBackfillLimitHit = false
        followers.values.forEach { $0.yield(resuming ? .resumed : .connected) }
        references.connected()
        load.connected()
        removeUnusedAttachments()
        app?.pairingRequests.connected(self)
        if !resuming {
          browserTabs.clear()
          clearSshLeases()
          client.invalidateArtifactLists()
          botScreens.reconnected()
          deviceListWatcher.reconnected()
          clearUnreadForVisibleBots()
          startReload()
        } else {
          botScreens.resumed()
          deviceListWatcher.resumed()
          clearUnreadForVisibleBots()
          let visible = screens.sessionIds
          if !visible.isEmpty {
            Task { [weak self] in
              guard let self else { return }
              for sessionId in visible {
                await self.ensureBrowserTabs(for: sessionId)
              }
            }
          }
        }
        maybeBackfillDaemonAccount()
        resuming = false
      }
    case .reach(let reach):
      self.reach = reach
    case .waiting(let attempt, let until):
      nextTry = (attempt, until)
    case .resumed:
      resumed()
      terminalFeed?.yield(.resumed)
      deviceFeed?.yield(.resumed)
      remoteDesktopFeeds.values.forEach { $0.yield(.resumed) }
    case .resync:
      // The host dropped patches for this device, which fell behind; the lists were kept.
      screens.releaseKept()
      Task {
        for id in screens.sessionIds { await sessionModels[id]?.resync() }
      }
    case .features(let features):
      self.features = features
    case .terminal(let allowed):
      terminalAllowed = allowed
      terminalFeed?.yield(.terminal(allowed: allowed))
    case .terminalsRestarted(let ids):
      terminalFeed?.yield(.terminalsRestarted(ids))
    case .closing(let reason):
      closing = reason
      cache.closed(reason)
      if reason == .otherAccount {
        cache.resetSessionsRevision()
        hasLiveSessionSync = false
      }
      if reason.forgetsDevice {
        browserTabs.clear()
        remoteDesktopStatus = nil
        remoteDesktopUnsupported = false
        sessionModels.values.forEach { $0.forget(because: reason) }
        sessionModels = [:]
        cachedAt = nil
        deleteCache()
      }
    case .deviceName(let name):
      deviceName = name
    case .host(let known):
      var updated = known.info
      updated.sharedBy = info.sharedBy
      info = updated
      remember(known)
      app?.syncOwnRelays()
    case .event(let json):
      let type = json["type"]?.stringValue ?? ""
      if type.hasPrefix("terminal.") {
        terminalFeed?.yield(.event(json))
        return
      }
      if MobileDeviceEvent.isDeviceEvent(type) {
        if type == "devices.restarted" {
          deviceListWatcher.onDevicesRestarted()
        }
        deviceFeed?.yield(.event(json))
        return
      }
      if RemoteDesktopEvent.isRemoteDesktopEvent(type) {
        if type == "remoteDesktop.status",
          case .status(let status)? = try? RemoteDesktopEvent(json: json)
        {
          remoteDesktopStatus = status
          remoteDesktopUnsupported = !status.supported
        }
        remoteDesktopFeeds.values.forEach { $0.yield(.event(json)) }
        return
      }
      // A host with no sessions at its last reload says so with its first summary.
      if !reportsRunState, json["summary"]?["turnStartedAt"] != nil { reportsRunState = true }
      guard let event = try? HostEvent(json: json) else { return }
      switch event {
      case .sessionPatches(let batch): receive([batch])
      case .sshLeases(let leases): applySshLeases(leases)
      case .agentInboxChanged(let change): app?.agentInbox.applyEvent(hostId: id, event: change)
      case .providersChanged:
        Task { await self.refreshProviders() }
        listeners.values.forEach { $0.yield(json) }
        followers.values.forEach { $0.yield(.event(json)) }
      case .agentProvidersChanged:
        Task { await self.refreshAgentProviders() }
        listeners.values.forEach { $0.yield(json) }
        followers.values.forEach { $0.yield(.event(json)) }
      case .other(_, let json):
        if let artifactEvent = ArtifactEvent(json: json) {
          switch artifactEvent {
          case .changed, .version: client.invalidateArtifactLists()
          case .activity, .comments: break
          }
        }
        if let event = HostAdminEvent(json: json) {
          if case .settingsChanged(let settings) = event { setCloudEnabled(settings.cloudEnabled) }
          app?.pairingRequests.receive(event, from: self)
        }
        if let (sessionId, list) = SessionViewer.event(json) { viewers[sessionId] = list.isEmpty ? nil : list }
        browserTabs.handleEvent(json)
        if type == "sshVault.changed",
          let snap = try? (json["snapshot"] ?? .null).decode(as: SshVaultSnapshot.self)
        {
          sshServers = snap.activeServers
        }
        if let state = GitHubStarState(event: json) { star = state }
        references.receive(json)
        load.receive(json)
        listeners.values.forEach { $0.yield(json) }
        followers.values.forEach { $0.yield(.event(json)) }
      default:
        let normalizedEvent: HostEvent
        if case .botChanged(var bot) = event, state.isConnected, botScreens.isShowing(bot.id), bot.unread {
          // 当前前台正在查看该 Bot 时，过滤在 `bots.show` 落盘前到达的过期 `unread == true` 事件，避免蓝点闪烁。
          bot.unread = false
          normalizedEvent = .botChanged(bot)
        } else {
          normalizedEvent = event
        }
        cache.apply(normalizedEvent)
        saveLists()
        // A task's page reads its whole view from the event, of which the list keeps the summary.
        switch event {
        case .taskChanged, .taskRemoved: listeners.values.forEach { $0.yield(json) }
        case .sessionRemoved(let sessionId, _):
          viewers[sessionId] = nil
          browserTabs.forget(sessionId)
        case .botTargetsChanged:
          Task { await self.refreshBotTargets() }
        default: break
        }
      }
    }
  }

  /// The host's events that the lists above do not read, for a screen to follow while it is open.
  func events() -> AsyncStream<JSONValue> {
    let (stream, continuation) = AsyncStream<JSONValue>.makeStream()
    let id = UUID()
    listeners[id] = continuation
    continuation.onTermination = { [weak self] _ in
      Task { @MainActor in self?.listeners[id] = nil }
    }
    return stream
  }

  /// The events `events()` gives, with each connection and each return to the foreground, when a
  /// screen asks the host again for what it forgot or never reports.
  func updates() -> AsyncStream<HostUpdate> {
    let (stream, continuation) = AsyncStream<HostUpdate>.makeStream()
    let id = UUID()
    followers[id] = continuation
    continuation.onTermination = { [weak self] _ in
      Task { @MainActor in self?.followers[id] = nil }
    }
    return stream
  }

  /// Updates cached host cloud availability from a settings read or live `settings.changed` event.
  func setCloudEnabled(_ enabled: Bool) {
    if cloudEnabled != enabled { cloudEnabled = enabled }
  }

  /// Refreshes the host's read-only `cloud.enabled` flag when connected.
  func refreshCloudEnabled() async {
    guard state.isConnected, let enabled = try? await client.cloudEnabled() else { return }
    setCloudEnabled(enabled)
  }

  /// Refreshes cached model providers from `providers.list`.
  func refreshProviders() async {
    guard state.isConnected, let loaded = try? await client.listProviders() else { return }
    providers = loaded
  }

  /// Refreshes cached agent-provider bindings from `agentProviders.listAll`.
  func refreshAgentProviders() async {
    guard state.isConnected, let loaded = try? await client.listAllAgentProviders() else { return }
    agentProviders = loaded
  }

  /// Returns a cached model provider by ID.
  func provider(id providerId: String) -> HostModelProvider? {
    providers.first { $0.id == providerId }
  }

  /// Returns the cached provider bindings and default selection for one agent.
  func agentProviderConfig(for agentId: String) -> AgentProvidersConfig {
    agentProviders[agentId] ?? AgentProvidersConfig()
  }

  /// Whether official/native models are disabled for this provider-capable agent.
  func isOfficialDisabled(for agentId: String) -> Bool {
    AgentProviderRouting.supportsModelProviders(agentId)
      && agentProviderConfig(for: agentId).isOfficialDisabled
  }

  /// Whether this agent has at least one usable bound custom model provider.
  func hasUsableBoundProvider(for agentId: String) -> Bool {
    AgentProviderRouting.hasUsableBoundProvider(
      agentId: agentId,
      config: agentProviderConfig(for: agentId),
      providers: providers
    )
  }

  /// Whether starting a session with `status` is blocked by official sign-in.
  /// Provider-only agents (with official disabled or a usable bound provider) bypass official sign-in blocks.
  func requiresOfficialSignIn(_ status: AgentStatus) -> Bool {
    guard status.signIn == "required", !status.isOff else { return false }
    if isOfficialDisabled(for: status.id) { return false }
    if hasUsableBoundProvider(for: status.id) { return false }
    return true
  }

  /// Resolves the bound custom providers for an agent, preserving binding order and skipping unavailable routes.
  func boundProviders(for agentId: String) -> [(
    provider: HostModelProvider, protocol: ProviderProtocol, mainModel: String
  )] {
    guard AgentProviderRouting.supportsModelProviders(agentId) else { return [] }
    let byId = Dictionary(providers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    var out: [(provider: HostModelProvider, protocol: ProviderProtocol, mainModel: String)] = []
    for binding in agentProviderConfig(for: agentId).bindings {
      guard let provider = byId[binding.providerId] else { continue }
      let route = AgentProviderRouting.resolveRoute(agentId: agentId, provider: provider, binding: binding)
      guard let proto = route.upstreamProtocol else { continue }
      out.append((provider, proto, binding.mainModel))
    }
    return out
  }

  /// Resolves the agent's default provider selection for new sessions, or nil when official is default.
  /// When official models are disabled, falls back to the first usable bound provider and never returns official.
  func defaultProviderView(for agentId: String) -> SessionProviderView? {
    AgentProviderRouting.resolveDefaultProvider(
      agentId: agentId,
      config: agentProviderConfig(for: agentId),
      providers: providers
    )
  }

  /// Persists the agent's default model/provider selection on the host (best-effort).
  func rememberAgentModelSelection(agentId: String, choice: AgentDefaultProviderChoice) {
    if choice.kind == .official, isOfficialDisabled(for: agentId) { return }
    Task {
      if let updated = try? await client.setAgentDefaultProvider(agentId, choice: choice) {
        agentProviders[agentId] = updated
      }
    }
  }

  /// Starts a full reload for the latest connection, cancelling any superseded reload first.
  private func startReload() {
    reloadGeneration += 1
    let generation = reloadGeneration
    reloadTask?.cancel()
    reloadTask = Task { [weak self] in
      guard let self else { return }
      await self.reload(generation: generation)
      if self.reloadGeneration == generation { self.reloadTask = nil }
    }
  }

  private func reload(generation: Int) async {
    // The sessions on screen are read beside the lists, not after them.
    async let screensBack: Void = reopenScreens(generation: generation)
    do {
      // When the host supports `session-list-delta`, send the last revision when we already have a
      // live baseline; otherwise pass since=0 to obtain the initial full list and revision.
      let supportsDelta = features.contains(sessionListDeltaFeature)
      let since: Int? =
        supportsDelta ? (hasLiveSessionSync && cache.loaded ? (cache.sessionsRevision ?? 0) : 0) : nil
      async let sessions = client.sessionsSync(since: since)
      async let projects = client.projects()
      async let agents = client.agents()
      async let options = client.agentOptions()
      let lists = try await (sessions, projects, agents, options)
      guard !Task.isCancelled, reloadGeneration == generation, state == .connected else {
        await screensBack
        return
      }
      if let delta = lists.0.delta {
        cache.load(sessions: delta, projects: lists.1, agents: lists.2, agentOptions: lists.3)
      } else {
        cache.resetSessionsRevision()
        cache.load(sessions: lists.0.sessions, projects: lists.1, agents: lists.2, agentOptions: lists.3)
      }
      hasLiveSessionSync = true
      if lists.0.runState {
        reportsRunState = true
      } else if lists.0.delta?.full != false {
        reportsRunState = false
      }
      // Apart, since older hosts have no tasks, Bots, or cloud setting fields.
      async let tasksList = try? client.tasks()
      async let botsList = try? client.bots()
      async let targetsList = try? client.botTargets()
      async let hostCloud = try? client.cloudEnabled()
      async let noProjectRead = try? client.noProject()
      async let inboxList = try? client.agentInboxList(status: .all)
      async let providersList = try? client.listProviders()
      async let agentProvidersMap = try? client.listAllAgentProviders()
      async let rdStatusTask: Void = refreshRemoteDesktopStatus()
      let (tasks, bots, targets, cloud, noProject, inbox, loadedProviders, loadedAgentProviders, _) = await (
        tasksList, botsList, targetsList, hostCloud, noProjectRead, inboxList, providersList, agentProvidersMap,
        rdStatusTask
      )
      guard !Task.isCancelled, reloadGeneration == generation, state == .connected else {
        await screensBack
        return
      }
      if let tasks { cache.load(tasks: tasks) }
      if let bots {
        cache.load(bots: bots)
        clearUnreadForVisibleBots()
      }
      if let targets { botTargets = targets }
      if let cloud { setCloudEnabled(cloud) }
      if let noProject { cache.load(noProject: noProject) }
      if let inbox { app?.agentInbox.applyList(hostId: id, items: inbox) }
      if let loadedProviders { providers = loadedProviders }
      if let loadedAgentProviders { agentProviders = loadedAgentProviders }
      cachedAt = nil
      listsDropped = false
      saveLists()
    } catch {
      guard !Task.isCancelled, reloadGeneration == generation, state == .connected else {
        await screensBack
        return
      }
      state = .unreachable
    }
    await screensBack
  }

  /// Each session on screen is watched and read again, all in one round trip, the host hears which
  /// are in front, and each catches up on what it missed meanwhile.
  private func reopenScreens(generation: Int) async {
    guard !Task.isCancelled, reloadGeneration == generation, state == .connected else { return }
    let visible = screens.sessionIds
    for (id, model) in sessionModels where !visible.contains(id) {
      model.unwatched()
    }
    let reopening = visible.compactMap { sessionModels[$0] }
    for model in reopening { model.reconnecting() }
    let snapshots = await screens.reconnected()
    guard !Task.isCancelled, reloadGeneration == generation, state == .connected else { return }
    let tasks = reopening.map { model in
      let snapshot = snapshots[model.id]
      return Task { await model.reopened(snapshot) }
    }
    for task in tasks { await task.value }
  }
}

extension ClosingReason {
  /// What the device shows for the reason, with what to do next.
  var notice: String {
    switch self {
    case .updateClient: String(localized: "Update this app to connect")
    case .updateHost: String(localized: "Update Tutti on this computer to connect")
    case .invalid: String(localized: "This computer ended the connection")
    case .removed: String(localized: "This device was removed from this computer")
    case .rejected: String(localized: "This computer didn't add this device")
    case .remoteOff: String(localized: "Remote access is off on this computer")
    case .stopping: String(localized: "Tutti is quitting or restarting on this computer")
    case .unavailable: String(localized: "This computer can't run sessions right now")
    case .otherAccount:
      String(localized: "This computer belongs to another Tutti account. Sign in with that account to use it.")
    }
  }
}
