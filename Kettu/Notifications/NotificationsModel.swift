import ActivityKit
import KettuKit
import Observation
import UIKit
import UserNotifications
import WidgetKit
import os

/// This device's notifications from its hosts: the APNs token and the Live Activity's, sent with
/// each host's choices to every host whose welcome offers `Push.feature`, the keys that check what
/// the hosts send, kept where the extensions read them, and the notifications on screen that no
/// longer apply, cleared.
@Observable
final class NotificationsModel {
  static let shared = NotificationsModel()

  static let liveActivityKey = "notificationsLiveActivity"
  static let liveActivityProgressKey = "notificationsLiveActivityProgress"
  static let detailsKey = "notificationsDetails"
  static let soundPreferencesKey = "notificationsSoundPreferences"

  /// iOS's permission for Kettu's notifications.
  private(set) var authorization: UNAuthorizationStatus = .notDetermined
  /// Each host's notifications as it last said them, by host id.
  private(set) var states: [String: NotificationsState] = [:]
  /// The hosts that cannot tell whether the user is at them, as the daemon, which has no screen.
  private(set) var screenless: Set<String> = []
  /// Device-local notification sound preferences shared with `KettuNotifications` and hosts.
  private(set) var soundPreferences: NotificationSoundPreferences = NotificationsModel.loadSoundPreferences()

  /// The Live Activity while requests wait or sessions run, on every host; this device's, not a host's.
  var liveActivity: Bool {
    get {
      access(keyPath: \.liveActivity)
      return UserDefaults.standard.object(forKey: Self.liveActivityKey) as? Bool ?? true
    }
    set {
      withMutation(keyPath: \.liveActivity) { UserDefaults.standard.set(newValue, forKey: Self.liveActivityKey) }
      if !newValue { activities.endAll() } else { syncLiveActivitiesNow(force: true) }
      syncAll()
    }
  }

  /// Whether running work, finished turns and reached limits show by themselves, as they do unless
  /// the user turns it off: without it only requests and errors do, from the app and from the hosts,
  /// which get it as `liveActivityProgress`. Agents that ask for nothing would then never show.
  var liveActivityProgress: Bool {
    get {
      access(keyPath: \.liveActivityProgress)
      return UserDefaults.standard.object(forKey: Self.liveActivityProgressKey) as? Bool ?? true
    }
    set {
      withMutation(keyPath: \.liveActivityProgress) {
        UserDefaults.standard.set(newValue, forKey: Self.liveActivityProgressKey)
      }
      syncLiveActivitiesNow(force: true)
      syncAll()
    }
  }

  /// How smoothly what works moves in the closed Dynamic Island. The widgets draw it, so it is kept
  /// where they read it.
  var islandMotion: IslandMotion {
    get {
      access(keyPath: \.islandMotion)
      return AppGroup.container.flatMap { AppGroupFile.islandMotion(in: $0).read() } ?? .standard
    }
    set {
      guard let container = AppGroup.container else { return }
      do {
        try withMutation(keyPath: \.islandMotion) { try AppGroupFile.islandMotion(in: container).write(newValue) }
      } catch {
        Logger.notifications.error("Could not keep the island's motion: \(error.localizedDescription)")
        return
      }
      Following.shared.redraw()
      activities.redraw()
      syncLiveActivitiesNow(force: true)
    }
  }

  /// Whether key Live Activity state transitions (waiting, finished, error, limit) play a sound.
  var liveActivitySound: Bool {
    get { soundPreferences.liveActivitySoundEnabled }
    set {
      guard soundPreferences.liveActivitySoundEnabled != newValue else { return }
      soundPreferences.liveActivitySoundEnabled = newValue
      persistSoundPreferences()
      syncAll()
    }
  }

  /// Explicit user override for `scenario`, or nil when following the active theme / built-in default.
  func soundOverride(for scenario: KettuNotificationSoundScenario) -> KettuNotificationSoundPreset? {
    soundPreferences.override(for: scenario)
  }

  /// Sets or clears (`nil`) the per-scenario sound override and syncs to App Group and hosts.
  func setSoundOverride(
    _ preset: KettuNotificationSoundPreset?,
    for scenario: KettuNotificationSoundScenario
  ) {
    guard soundPreferences.override(for: scenario) != preset else { return }
    soundPreferences.setOverride(preset, for: scenario)
    persistSoundPreferences()
    syncAll()
  }

  /// Clears all per-scenario manual overrides, restoring built-in defaults or active theme sounds.
  func resetSoundOverrides() {
    guard soundPreferences.hasAnyOverride else { return }
    soundPreferences.resetOverrides()
    persistSoundPreferences()
    syncAll()
  }

  var hasCustomSoundOverrides: Bool {
    soundPreferences.hasAnyOverride
  }

  /// Concrete resolved sound for `scenario` considering user overrides, active theme, and defaults.
  func resolvedSound(for scenario: KettuNotificationSoundScenario) -> ResolvedNotificationSound {
    soundPreferences.resolvedSound(for: scenario, themeSounds: ThemeSoundManager.shared.currentSnapshot)
  }

  /// Concise trailing value for the Settings › Notifications › Sounds navigation row.
  func soundsSummary(themeName: String?, hasThemeSounds: Bool) -> String {
    let snapshot = ThemeSoundManager.shared.currentSnapshot
    if soundPreferences.allMuted(themeSounds: snapshot) {
      return String(localized: "Muted")
    }
    if soundPreferences.hasAnyOverride {
      return String(localized: "Custom")
    }
    if hasThemeSounds {
      if let themeName, !themeName.isEmpty {
        return themeName
      }
      return String(localized: "Theme")
    }
    return String(localized: "Default")
  }

  /// Titles and text in notifications and the Live Activity, from every host.
  var showDetails: Bool {
    get {
      access(keyPath: \.showDetails)
      return UserDefaults.standard.object(forKey: Self.detailsKey) as? Bool ?? true
    }
    set {
      withMutation(keyPath: \.showDetails) { UserDefaults.standard.set(newValue, forKey: Self.detailsKey) }
      syncLiveActivitiesNow(force: true)
      syncAll()
    }
  }

  @ObservationIgnored private(set) weak var app: AppModel?
  @ObservationIgnored private var waiting: [CheckedContinuation<AppModel, Never>] = []
  @ObservationIgnored private var deviceToken: String?
  @ObservationIgnored let activities = LiveActivities()
  @ObservationIgnored private var lastAsks: PendingAsks?
  @ObservationIgnored private var backgroundWaits = BackgroundWaits()
  @ObservationIgnored private var lastControlNeedsCount: Int?
  /// The target last sent to each host since launch, so a connection sends it only when it changed.
  @ObservationIgnored private var sent: [String: NotificationsUpdate.Target] = [:]
  @ObservationIgnored private var sentLiveActivitySound: [String: Bool] = [:]
  @ObservationIgnored private var sentLiveActivitySounds: [String: [String: String]] = [:]
  @ObservationIgnored private var inMemorySoundLedger = NotificationSoundLedger()
  @ObservationIgnored private var followed: [String: Task<Void, Never>] = [:]
  @ObservationIgnored private var syncing: Task<Void, Never>?
  /// Serializes `push-hosts.json` writes and supports synchronous flushing before backgrounding.
  @ObservationIgnored private let pushHostsQueue = DispatchQueue(
    label: "cn.sparkon.tutti.ios.push-hosts", qos: .utility)

  private init() {}

  private static func loadSoundPreferences() -> NotificationSoundPreferences {
    if let container = AppGroup.container,
      let stored = AppGroupFile.notificationSounds(in: container).read()
    {
      return stored
    }
    if let data = UserDefaults.standard.data(forKey: soundPreferencesKey),
      let decoded = try? JSONDecoder().decode(NotificationSoundPreferences.self, from: data)
    {
      return decoded
    }
    return NotificationSoundPreferences()
  }

  private func persistSoundPreferences() {
    if let data = try? JSONEncoder().encode(soundPreferences) {
      UserDefaults.standard.set(data, forKey: Self.soundPreferencesKey)
    }
    if let container = AppGroup.container {
      try? AppGroupFile.notificationSounds(in: container).write(soundPreferences)
    }
  }

  /// Merges the in-memory and App Group recent-alert sound ledgers for cross-channel deduplication.
  func mergedSoundLedger(now: Date = .now) -> NotificationSoundLedger {
    var merged = inMemorySoundLedger
    if let container = AppGroup.container,
      let shared = AppGroupFile.notificationSoundLedger(in: container).read()
    {
      merged.merge(shared, now: now)
    } else {
      merged.prune(now: now)
    }
    inMemorySoundLedger = merged
    return merged
  }

  /// True when a Live Activity alert sound for `notice` was already played recently, so foreground
  /// push presentation suppresses `.sound` and avoids double-ringing.
  func hasRecentLiveActivitySound(for notice: PushNotice, now: Date = .now) -> Bool {
    guard let key = NotificationSoundDedupeKey(notice: notice) else { return false }
    return mergedSoundLedger(now: now).containsMatch(for: key, from: .liveActivity, now: now)
  }

  /// Records a sounded event in both memory and App Group so the counterpart channel does not double-ring.
  func recordSounded(
    _ key: NotificationSoundDedupeKey?,
    source: NotificationSoundLedger.Source,
    now: Date = .now
  ) {
    guard let key else { return }
    var ledger = mergedSoundLedger(now: now)
    ledger.record(key, source: source, now: now)
    inMemorySoundLedger = ledger
    if let container = AppGroup.container {
      try? AppGroupFile.notificationSoundLedger(in: container).write(ledger)
    }
  }

  /// Records that a push notification played a sound so local Live Activity updates stay deduplicated.
  func recordPushSounded(for notice: PushNotice, now: Date = .now) {
    recordSounded(NotificationSoundDedupeKey(notice: notice), source: .push, now: now)
  }

  /// Follows the app's hosts from launch: each connection of one with notifications reads its state
  /// and sends this device's target.
  func attach(_ app: AppModel) {
    guard self.app == nil else { return }
    self.app = app
    waiting.forEach { $0.resume(returning: app) }
    waiting = []
    persistSoundPreferences()
    ThemeSoundManager.shared.onSoundsChanged = { [weak self] in
      self?.syncAll()
    }
    UNUserNotificationCenter.current().setNotificationCategories(Self.categories())
    UIApplication.shared.registerForRemoteNotifications()
    // Ensure the dedicated Live Activity decryption key exists in the App Group container early.
    _ = try? LiveActivityKeyStore.shared.key()
    activities.start(
      changed: { [weak self] in self?.syncAll() },
      onActivityUpdate: { [weak self] in self?.syncLiveActivitiesNow() })
    Task { await refreshAuthorization() }
    Task { await followHosts() }
    Task { await keepTidy() }
    // A change of Face ID before allowing changes what notifications and Live Activities offer.
    Task {
      var allowing = UserDefaults.standard.bool(forKey: AppLock.allowKey)
      for await _ in NotificationCenter.default.notifications(named: UserDefaults.didChangeNotification) {
        let now = UserDefaults.standard.bool(forKey: AppLock.allowKey)
        guard now != allowing else { continue }
        allowing = now
        UNUserNotificationCenter.current().setNotificationCategories(Self.categories())
        syncLiveActivitiesNow(force: true)
      }
    }
  }

  /// Prepares Live Activity state and App Group files synchronously BEFORE hosts are told the app
  /// entered the background, eliminating foreground/background dual-write races.
  func prepareForBackground() {
    _ = try? LiveActivityKeyStore.shared.key()
    persistSoundPreferences()
    flushPushHosts()
    syncLiveActivitiesNow(force: true)
    activities.markBackgroundHandover()
  }

  /// The app's model, once its scene made it: an answer that launched the app arrives first.
  func attachedApp() async -> AppModel {
    if let app { return app }
    return await withCheckedContinuation { waiting.append($0) }
  }

  /// Asks iOS for permission the first time; afterwards iOS answers without asking.
  func requestAuthorization() async {
    _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
    await refreshAuthorization()
  }

  /// Back in front: iOS's permission may have changed in Settings, and what was delivered meanwhile
  /// may no longer apply. Immediately resume local ownership and sweep any stale/empty activities.
  func cameForward() async {
    activities.enterForeground()
    await refreshAuthorization()
    await tidy()
  }

  func refreshAuthorization() async {
    #if DEBUG
      if let galleryAuthorization {
        authorization = galleryAuthorization
        return
      }
    #endif
    let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    guard status != authorization else { return }
    authorization = status
    syncAll()
  }

  #if DEBUG
    /// A gallery's permission from iOS and its computers' choices, in place of what iOS and the
    /// computers say.
    @ObservationIgnored private var galleryAuthorization: UNAuthorizationStatus?

    func showGallery(authorization: UNAuthorizationStatus, states: [String: NotificationsState]) {
      galleryAuthorization = authorization
      self.authorization = authorization
      self.states = states
    }
  #endif

  func registered(deviceToken token: Data) {
    let hex = PushTarget.hex(token)
    guard hex != deviceToken else { return }
    deviceToken = hex
    syncAll()
  }

  /// Changes this device's choices on a host, as its notifications page sets them.
  func setChoices(_ update: NotificationsUpdate, on host: HostModel) async throws {
    guard let remote = host.remote else { return }
    states[host.id] = try await remote.setNotifications(update)
    keepPushHosts()
  }

  /// Mutes a session on its host, or unmutes it.
  func setMuted(_ muted: Bool, session sessionId: String, on host: HostModel) async throws {
    guard let state = states[host.id] else { return }
    var list = state.choices.muted.filter { $0 != sessionId }
    if muted { list.append(sessionId) }
    try await setChoices(NotificationsUpdate(muted: list), on: host)
  }

  /// The host stops notifying this device, while it can still be told, as before it is removed.
  func forget(_ host: HostModel) async {
    followed.removeValue(forKey: host.id)?.cancel()
    states[host.id] = nil
    sent[host.id] = nil
    sentLiveActivitySound[host.id] = nil
    sentLiveActivitySounds[host.id] = nil
    activities.end(host: host.id)
    if let remote = host.remote, host.state == .connected, host.features.contains(Push.feature) {
      _ = try? await withTimeout(.seconds(3)) { try await remote.setNotifications(NotificationsUpdate(target: .clear)) }
    }
  }

  // MARK: Hosts

  private func followHosts() async {
    while !Task.isCancelled, let app {
      for host in app.hosts where followed[host.id] == nil {
        let updates = host.updates()
        followed[host.id] = Task { [weak self, weak host] in
          if host?.state == .connected { await self?.sync(host) }
          for await update in updates {
            if case .connected = update { await self?.sync(host) }
          }
        }
      }
      let ids = Set(app.hosts.map(\.id))
      for (id, task) in followed where !ids.contains(id) {
        task.cancel()
        followed[id] = nil
        states[id] = nil
      }
      keepPushHosts()
      await app.nextChange {
        for host in app.hosts { _ = host.clock.measured }
      }
    }
  }

  /// Sends every connected host what changed; a burst of changes, as at launch, sends once.
  func syncAll() {
    guard syncing == nil else { return }
    syncing = Task {
      try? await Task.sleep(for: .milliseconds(300))
      syncing = nil
      guard let app else { return }
      for host in app.hosts where host.state == .connected {
        sent[host.id] = nil
        sentLiveActivitySound[host.id] = nil
        sentLiveActivitySounds[host.id] = nil
        await sync(host)
      }
    }
  }

  /// Reads the host's state, which brings its signing key, and sends the target and the choices
  /// that belong to this device when they differ from what the host has.
  private func sync(_ host: HostModel?) async {
    guard let host, let remote = host.remote, host.features.contains(Push.feature) else { return }
    do {
      var state = try await remote.notifications()
      states[host.id] = state
      keepPushHosts()
      // The desktop app can turn remote access off; the daemon, which has no screen, cannot.
      if let info = try? await host.client.channel.request("host.info", .null),
        case .bool(let app) = info["remoteSwitch"]
      {
        if app { screenless.remove(host.id) } else { screenless.insert(host.id) }
      }
      let target = target(for: host.id)
      let soundMap = soundPreferences.apnsSoundMap(themeSounds: ThemeSoundManager.shared.currentSnapshot)
      var update = NotificationsUpdate()
      if sent[host.id] != target || !state.matches(target) { update.target = target }
      if state.choices.details != showDetails { update.details = showDetails }
      if (state.choices.liveActivityProgress ?? true) != liveActivityProgress {
        update.liveActivityProgress = liveActivityProgress
      }
      if state.choices.liveActivitySound != liveActivitySound && sentLiveActivitySound[host.id] != liveActivitySound {
        update.liveActivitySound = liveActivitySound
      }
      if state.choices.liveActivitySounds != soundMap && sentLiveActivitySounds[host.id] != soundMap {
        update.liveActivitySounds = soundMap
      }
      guard update != NotificationsUpdate() else { return }
      state = try await remote.setNotifications(update)
      states[host.id] = state
      sent[host.id] = target
      sentLiveActivitySound[host.id] = liveActivitySound
      sentLiveActivitySounds[host.id] = soundMap
      keepPushHosts()
    } catch PushError.unsupported {
      states[host.id] = nil
    } catch {
      Logger.notifications.error("Could not set notifications on a host: \(error.localizedDescription)")
    }
  }

  /// What a host should send to: nothing in Local, which reaches no push service, or while iOS
  /// refuses Kettu's notifications, and the same while the APNs token is still to come.
  private func target(for hostId: String) -> NotificationsUpdate.Target {
    if app?.localMode == true { return .clear }
    switch authorization {
    case .denied: return .clear
    case .notDetermined: return .keep
    default: break
    }
    guard let deviceToken else { return .keep }
    let enabled = liveActivity && ActivityAuthorizationInfo().areActivitiesEnabled
    let liveKey = enabled ? LiveActivityKeyStore.shared.publicKeyBase64URL : nil
    return .set(
      PushTarget(
        token: deviceToken, environment: .current, activityStart: enabled ? activities.startToken : nil,
        activityUpdate: enabled ? activities.updateToken(host: hostId) : nil,
        activityVersion: enabled ? PushTarget.liveActivityVersion : nil,
        activityKey: liveKey))
  }

  /// Keeps the keys of the hosts this device knows where the extensions read them.
  /// Serializes writes on a dedicated queue; when `sync` is true (background transition), flushes
  /// synchronously so `push-hosts.json` is atomically readable before APNs updates arrive.
  private func keepPushHosts(sync: Bool = false) {
    #if DEBUG
      if SystemGallery.isOn { return }
    #endif
    guard let app, let folder = AppGroup.container else { return }
    // Nothing is known of the hosts while their file is unread; the keys kept before stay.
    if case .file = app.knownHosts.issue { return }
    let visibleHosts = app.hosts
    let known = app.knownHosts.hosts
    let ids = Set(visibleHosts.map(\.id))
    let preserveNonEmpty = visibleHosts.isEmpty && !app.allHosts.isEmpty
    let filtered =
      preserveNonEmpty
      ? known.filter { !$0.wasRemoved }
      : known.filter { ids.contains($0.id) }
    let liveKeys = Dictionary(states.map { ($0.key, $0.value.hostKey) }, uniquingKeysWith: { _, last in last })
    let clockOffsets = Dictionary(
      visibleHosts.map { ($0.id, $0.clock.measured) }, uniquingKeysWith: { first, _ in first }
    ).compactMapValues(\.self)
    let read = PushHosts(known: filtered, liveKeys: liveKeys, clockOffsets: clockOffsets)
    let file = AppGroupFile.pushHosts(in: folder)
    let work: @Sendable () -> Void = {
      let existing = file.read()
      let hosts = read.keepingClockOffsets(of: existing)
      if preserveNonEmpty, hosts.hosts.isEmpty, let existing, !existing.hosts.isEmpty {
        return
      }
      guard existing != hosts else { return }
      do {
        try file.write(hosts)
      } catch {
        Logger.notifications.error("Could not keep the hosts' keys: \(error.localizedDescription)")
      }
    }
    if sync {
      pushHostsQueue.sync(execute: work)
    } else {
      pushHostsQueue.async(execute: work)
    }
  }

  /// Synchronously flushes `push-hosts.json` with all known host signing keys before backgrounding.
  func flushPushHosts() {
    keepPushHosts(sync: true)
  }

  /// The host in the app that a notification's host id names.
  func host(signedAs id: String) -> HostModel? {
    guard let app, let known = app.knownHosts.hosts.first(where: { $0.signingId == id }) else { return nil }
    return app.host(known.id)
  }

  // MARK: What is on screen

  /// Clears the notifications that no longer apply and ends Live Activities with nothing waiting,
  /// whenever a host's live lists change.
  private func keepTidy() async {
    var previousNeedsYou = app?.hosts.reduce(0) { $0 + $1.cachedNeedsYouCount } ?? 0
    while !Task.isCancelled, let app {
      await tidy()
      previousNeedsYou = app.hosts.reduce(0) { $0 + $1.cachedNeedsYouCount }
      await app.nextChange {
        for host in app.hosts {
          _ = host.cachedNeedsYouCount
          _ = host.cachedOverviewBadge
          _ = host.state
        }
      }
      let currentNeedsYou = app.hosts.reduce(0) { $0 + $1.cachedNeedsYouCount }
      // 待审批请求减少（如桌面端刚选完卡片）时立刻整理通知与灵动岛，不再多等 2 秒；
      // 其余常规状态变化保留 2 秒防抖合并，避免流式输出期高频触发主线程 IPC。
      if currentNeedsYou < previousNeedsYou { continue }
      try? await Task.sleep(for: .seconds(2))
    }
  }

  /// Resolves the local session origin and parent-session hint for a push notice so foreground
  /// notification sounds distinguish Bot (`bot_main`) and subtask/subagent turns cleanly.
  func sessionSoundContext(for notice: PushNotice) -> (origin: SessionOrigin?, hasParent: Bool) {
    guard let sessionId = notice.sessionId,
      let host = host(signedAs: notice.host),
      let summary = host.summaries[sessionId]
    else { return (nil, false) }
    return (summary.origin, summary.parentId != nil)
  }

  private func tidy() async {
    guard app != nil else { return }
    let center = UNUserNotificationCenter.current()
    let delivered = await center.deliveredNotifications()
    if !delivered.isEmpty {
      var stale: [String] = []
      let opener = PushOpener.shared()
      for item in delivered {
        let request = item.request
        guard let notice = Self.notice(of: request.content, opener: opener) else { continue }
        guard let host = host(signedAs: notice.host) else {
          // Its host was removed from this device.
          stale.append(request.identifier)
          continue
        }
        guard host.isLive, let sessionId = notice.sessionId, notice.typed == nil else { continue }
        let summary = host.summaries[sessionId]
        let applies =
          switch notice.kind {
          case .permission: (summary?.permissionCount ?? 0) > 0
          case .turnEnded: summary?.attention == .unread
          case .error: summary?.attention == .error
          case .routineEnded, .routinePaused, .planLimit, .deviceRequest, .deviceJoined: true
          }
        if !applies { stale.append(request.identifier) }
      }
      if !stale.isEmpty { center.removeDeliveredNotifications(withIdentifiers: stale) }
    }
    if activities.hasActive {
      activities.followAgain()
      syncLiveActivitiesNow()
    }
  }

  /// Reconciles the single global authoritative Live Activity from current live host states.
  func syncLiveActivities(asks: PendingAsks, force: Bool = false) {
    lastAsks = asks
    guard let app else { return }
    let activeHosts = app.hosts.filter { !$0.wasRemoved }
    let activeIds = Set(activeHosts.map(\.id))
    let liveIds = Set(activeHosts.filter(\.isLive).map(\.id))
    let requireFaceID = UserDefaults.standard.bool(forKey: AppLock.allowKey)
    let knownById = Dictionary(app.knownHosts.hosts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    let dismissed = AppGroup.container.flatMap { AppGroupFile.liveActivity(in: $0).read() } ?? LocalActivitySnapshot()
    for host in activeHosts where host.isLive { backgroundWaits.note(host.summaries.values, host: host.id) }
    let draft: LocalActivityDraft? =
      liveActivity
      ? LiveActivityPicker.pickGlobal(
        hosts: activeHosts,
        knownById: knownById,
        states: states,
        asks: asks,
        focusedSession: app.focusedSession,
        showDetails: showDetails,
        includeProgress: liveActivityProgress,
        carded: Following.shared.carded,
        requireFaceIDToAllow: requireFaceID,
        dismissed: dismissed,
        waits: backgroundWaits)
      : nil
    activities.syncGlobal(
      draft: draft, liveHostIds: liveIds, activeHostIds: activeIds, enabled: liveActivity, force: force)
    let needsCount = activeHosts.reduce(0) { sum, host in
      sum + host.cachedNeedsYouCount
    }
    if lastControlNeedsCount != needsCount {
      lastControlNeedsCount = needsCount
      ControlCenter.shared.reloadControls(ofKind: "cn.sparkon.tutti.ios.control.requests")
    }
  }

  /// Reuses the latest fetched PendingAsks to sync Live Activities immediately.
  func syncLiveActivitiesNow(force: Bool = false) {
    syncLiveActivities(asks: lastAsks ?? PendingAsks(), force: force)
  }

  /// A background push: a notification that no longer applies is withdrawn.
  func receivedBackground(_ userInfo: [AnyHashable: Any]) async -> Bool {
    guard let sealed = userInfo["sealed"] as? String, let push = PushOpener.shared()?.open(sealed) else { return false }
    guard case .withdraw(let sessionId) = push.kind else { return false }
    let removedNotice = await removeDelivered(tag: push.tag)
    var clearedActivity = false
    if let host = host(signedAs: push.host) {
      if app?.foreground == true, host.isLive {
        syncLiveActivitiesNow(force: true)
      } else {
        // In the background the app's own lists may still have the request, though the host counts as
        // live. End any active waiting Live Activity matching this withdrawal.
        clearedActivity = await activities.endWaitingActivityIfWithdrawn(hostId: host.id, sessionId: sessionId)
      }
    }
    activities.cleanupInvalidNow()
    return removedNotice || clearedActivity
  }

  /// Removes the notification of a tag: APNs gives it the tag as its identifier, and the extension
  /// leaves the tag in the notice too. One that keeps what was typed stays.
  @discardableResult
  func removeDelivered(tag: String) async -> Bool {
    let center = UNUserNotificationCenter.current()
    let opener = PushOpener.shared()
    let ids = await center.deliveredNotifications().map(\.request)
      .filter { request in
        let notice = Self.notice(of: request.content, opener: opener)
        return notice?.typed == nil && (request.identifier == tag || notice?.tag == tag)
      }
      .map(\.identifier)
    center.removeDeliveredNotifications(withIdentifiers: ids)
    return !ids.isEmpty
  }

  /// Removes delivered non-request message notifications for a computer (and optionally a specific
  /// session) once read on any device. Permission/request notifications stay untouched.
  func clearMessageNotifications(hostId: String, sessionId: String?) async {
    guard let signingId = app?.knownHosts.hosts.first(where: { $0.id == hostId })?.signingId else { return }
    let center = UNUserNotificationCenter.current()
    let opener = PushOpener.shared()
    let ids = await center.deliveredNotifications().map(\.request)
      .filter { request in
        guard let notice = Self.notice(of: request.content, opener: opener) else { return false }
        guard notice.host == signingId, notice.typed == nil else { return false }
        if let sessionId, notice.sessionId != sessionId { return false }
        switch notice.kind {
        case .turnEnded, .error, .routineEnded:
          return true
        case .permission, .routinePaused, .planLimit, .deviceRequest, .deviceJoined:
          return false
        }
      }
      .map(\.identifier)
    if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
  }

  /// 清理同一主机、同一会话下已处理的锁屏通知（例如从灵动岛或桌面小组件审批后同步清除旧锁屏推送）。
  func removeDelivered(host signingHostId: String, sessionId: String, kind: PushNotice.Kind? = nil) async {
    let center = UNUserNotificationCenter.current()
    let opener = PushOpener.shared()
    let ids = await center.deliveredNotifications().map(\.request)
      .filter { request in
        guard let notice = Self.notice(of: request.content, opener: opener) else { return false }
        guard notice.host == signingHostId, notice.sessionId == sessionId, notice.typed == nil else { return false }
        return kind == nil || notice.kind == kind
      }
      .map(\.identifier)
    if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
  }

  /// What a notification is about: the notice the extension left, or for one it could not open,
  /// as before the phone was first unlocked, its envelope opened here.
  static func notice(of content: UNNotificationContent, opener: PushOpener? = .shared()) -> PushNotice? {
    if let notice = PushNotice(userInfo: content.userInfo) { return notice }
    guard let sealed = content.userInfo["sealed"] as? String, let push = opener?.open(sealed) else { return nil }
    return PushNotice(push)
  }

  // MARK: Categories

  /// 注册全套锁屏通知长按动作分类：
  /// - 权限审批：允许一次（需解锁）/ 打开 / 拒绝（开启审批锁时隐藏允许一次）
  /// - 单选提问（2–3 项）：选第 1/2/3 项（需解锁）/ 打字回答（免解锁）/ 打开
  /// - 自由输入单题提问：打字回答（免解锁）/ 打开
  /// - 会话事件（完成/报错/Routine）：打开 / 静音此会话（后台静默执行）
  /// - Bot 的消息：回复（免解锁）/ 打开 / 静音一小时
  /// - 套餐限额：打开用量页
  static func categories() -> Set<UNNotificationCategory> {
    let allow = UNNotificationAction(
      identifier: PushNotice.allowAction, title: String(localized: "Allow once"), options: [.authenticationRequired],
      icon: UNNotificationActionIcon(templateImageName: "check"))
    let open = UNNotificationAction(
      identifier: PushNotice.openAction, title: String(localized: "Open"), options: [.foreground],
      icon: UNNotificationActionIcon(templateImageName: "external"))
    let deny = UNNotificationAction(
      identifier: PushNotice.denyAction, title: String(localized: "Deny"), options: [.destructive],
      icon: UNNotificationActionIcon(templateImageName: "close"))
    let mute = UNNotificationAction(
      identifier: PushNotice.muteAction, title: String(localized: "Mute session"), options: [],
      icon: UNNotificationActionIcon(templateImageName: "bell-off"))
    let openUsage = UNNotificationAction(
      identifier: PushNotice.openAction, title: String(localized: "Open Usage"), options: [.foreground],
      icon: UNNotificationActionIcon(templateImageName: "usage"))

    let choice1 = UNNotificationAction(
      identifier: "\(PushNotice.questionOptionPrefix)0", title: String(localized: "Choose 1"),
      options: [.authenticationRequired], icon: UNNotificationActionIcon(templateImageName: "check"))
    let choice2 = UNNotificationAction(
      identifier: "\(PushNotice.questionOptionPrefix)1", title: String(localized: "Choose 2"),
      options: [.authenticationRequired], icon: UNNotificationActionIcon(templateImageName: "check"))
    let choice3 = UNNotificationAction(
      identifier: "\(PushNotice.questionOptionPrefix)2", title: String(localized: "Choose 3"),
      options: [.authenticationRequired], icon: UNNotificationActionIcon(templateImageName: "check"))
    // Inline text reply does not grant new permissions, so it does not require unlock (same as Deny).
    let replyText = UNTextInputNotificationAction(
      identifier: PushNotice.questionReplyAction,
      title: String(localized: "Reply with text…"),
      options: [],
      icon: UNNotificationActionIcon(templateImageName: "reply"),
      textInputButtonTitle: String(localized: "Send"),
      textInputPlaceholder: String(localized: "Type an answer…"))

    // A message to a Bot allows nothing, so it is sent without unlocking too.
    let replyToBot = UNTextInputNotificationAction(
      identifier: PushNotice.botReplyAction, title: String(localized: "Reply"), options: [],
      icon: UNNotificationActionIcon(templateImageName: "reply"), textInputButtonTitle: String(localized: "Send"),
      textInputPlaceholder: String(localized: "Message"))
    let quiet = UNNotificationAction(
      identifier: PushNotice.quietAction, title: String(localized: "Mute for 1 hour"), options: [],
      icon: UNNotificationActionIcon(templateImageName: "bell-off"))

    let allows = UserDefaults.standard.bool(forKey: AppLock.allowKey) ? [open] : [allow, open]
    return [
      UNNotificationCategory(
        identifier: PushNotice.permissionCategory, actions: allows + [deny], intentIdentifiers: [], options: []),
      UNNotificationCategory(
        identifier: PushNotice.allowOnlyCategory, actions: allows, intentIdentifiers: [], options: []),
      UNNotificationCategory(
        identifier: PushNotice.denyOnlyCategory, actions: [open, deny], intentIdentifiers: [], options: []),
      UNNotificationCategory(
        identifier: PushNotice.question2Category, actions: [choice1, choice2, replyText, open], intentIdentifiers: [],
        options: []),
      UNNotificationCategory(
        identifier: PushNotice.question3Category, actions: [choice1, choice2, choice3, replyText, open],
        intentIdentifiers: [], options: []),
      UNNotificationCategory(
        identifier: PushNotice.questionReplyCategory, actions: [replyText, open], intentIdentifiers: [], options: []),
      UNNotificationCategory(
        identifier: PushNotice.sessionCategory, actions: [open, mute], intentIdentifiers: [], options: []),
      UNNotificationCategory(
        identifier: PushNotice.botCategory, actions: [replyToBot, open, quiet], intentIdentifiers: [], options: []),
      UNNotificationCategory(
        identifier: PushNotice.planLimitCategory, actions: [openUsage], intentIdentifiers: [], options: []),
    ]
  }
}

extension HostModel {
  /// The host's lists are what it sent on this connection, not what this device saved.
  var isLive: Bool { state == .connected && cachedAt == nil && loaded }
}

struct TimedOut: Error {}

/// The work's result, or `TimedOut` once `limit` passes first. The work is cancelled then and not
/// waited for, since a request to a host may go on for as long as it has no answer.
func withTimeout<T: Sendable>(_ limit: Duration, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
  let (results, first) = AsyncThrowingStream<T, any Error>.makeStream()
  let working = Task {
    do {
      first.yield(try await work())
      first.finish()
    } catch {
      first.finish(throwing: error)
    }
  }
  let timer = Task {
    try await Task.sleep(for: limit)
    first.finish(throwing: TimedOut())
  }
  defer {
    working.cancel()
    timer.cancel()
  }
  for try await result in results { return result }
  throw CancellationError()
}

extension Logger {
  nonisolated static let notifications = Logger(subsystem: "cn.sparkon.tutti.ios", category: "notifications")
}
