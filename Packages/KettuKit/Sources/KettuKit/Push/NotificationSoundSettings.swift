import Foundation

/// Selectable notification sound presets on iOS: desktop's 5 subtle synthesized tones plus iOS
/// system default and silent (muted).
public enum KettuNotificationSoundPreset: String, Codable, Hashable, Sendable, CaseIterable, Identifiable {
  case glass
  case pop
  case tink
  case chime
  case basso
  case system
  case muted = "none"

  public var id: String { rawValue }

  /// The 5 built-in synthesized presets shared with desktop Kettu.
  public static let builtInTones: [Self] = [.glass, .pop, .tink, .chime, .basso]

  /// Whether this preset maps to a bundled `.caf` tone resource.
  public var isBuiltInTone: Bool {
    switch self {
    case .glass, .pop, .tink, .chime, .basso: true
    case .system, .muted: false
    }
  }

  /// Resource filename in the main app bundle (`kettu-sound-<preset>.caf`), or nil for `.system`/`.muted`.
  public var bundleFilename: String? {
    isBuiltInTone ? "kettu-sound-\(rawValue).caf" : nil
  }

  /// Resource stem without extension, used with `Bundle.url(forResource:withExtension:)`.
  public var bundleResourceName: String? {
    isBuiltInTone ? "kettu-sound-\(rawValue)" : nil
  }

  /// Approximate playback duration in milliseconds for preview highlight timing.
  public var durationMs: Int {
    switch self {
    case .glass: 320
    case .pop: 155
    case .tink: 215
    case .chime: 340
    case .basso: 295
    case .system: 400
    case .muted: 0
    }
  }

  /// Canonical sound token synced to hosts and APNs (`"kettu-sound-glass.caf"`, `"default"`, `"none"`).
  public var apnsSoundToken: String {
    switch self {
    case .glass, .pop, .tink, .chime, .basso:
      "kettu-sound-\(rawValue).caf"
    case .system:
      "default"
    case .muted:
      "none"
    }
  }
}

extension KettuNotificationSoundScenario {
  /// Ordered list of the 5 status sound categories shown in Settings › Notifications › Sounds.
  public static let displayOrder: [Self] = [.approval, .turnEnded, .error, .bot, .subtask]

  /// Default built-in preset matching desktop `DEFAULT_NOTIFICATION_SOUNDS`.
  public var defaultPreset: KettuNotificationSoundPreset {
    switch self {
    case .approval: .glass
    case .turnEnded: .pop
    case .error: .basso
    case .bot: .tink
    case .subtask: .muted
    }
  }
}

/// Concrete notification or Live Activity alert sound after applying user overrides, active theme
/// sounds, and scenario defaults.
public enum ResolvedNotificationSound: Equatable, Hashable, Sendable {
  /// No sound should play (muted or silent background event).
  case silent
  /// Play the iOS system default notification sound.
  case systemDefault
  /// Play a bundled `.caf` preset or staged theme sound file by filename.
  case named(String)

  public var isSilent: Bool {
    self == .silent
  }

  /// Canonical APNs / AlertConfiguration sound token (`"none"`, `"default"`, or filename).
  public var apnsSoundToken: String {
    switch self {
    case .silent: "none"
    case .systemDefault: "default"
    case .named(let filename): filename
    }
  }

  /// Converts a user or default preset into its concrete `ResolvedNotificationSound`.
  public static func from(preset: KettuNotificationSoundPreset) -> Self {
    switch preset {
    case .muted:
      .silent
    case .system:
      .systemDefault
    case .glass, .pop, .tink, .chime, .basso:
      .named(preset.bundleFilename!)
    }
  }
}

/// Device-local notification sound preferences shared with `KettuNotifications` via the App Group
/// container and synced to paired hosts for remote Live Activity alerts.
public struct NotificationSoundPreferences: Codable, Hashable, Sendable {
  /// Whether key Live Activity state transitions play an alert sound (default on).
  public var liveActivitySoundEnabled: Bool
  /// Explicit per-scenario user overrides keyed by `KettuNotificationSoundScenario.rawValue`.
  /// Omitted entries follow the active theme's sound (when available) or the scenario's built-in default.
  public var overrides: [String: KettuNotificationSoundPreset]

  private enum CodingKeys: String, CodingKey {
    case liveActivitySoundEnabled
    case overrides
  }

  public init(
    liveActivitySoundEnabled: Bool = true,
    overrides: [String: KettuNotificationSoundPreset] = [:]
  ) {
    self.liveActivitySoundEnabled = liveActivitySoundEnabled
    self.overrides = Self.sanitized(overrides)
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    liveActivitySoundEnabled =
      try container.decodeIfPresent(Bool.self, forKey: .liveActivitySoundEnabled) ?? true
    if let raw = try? container.decodeIfPresent([String: String].self, forKey: .overrides) {
      var parsed: [String: KettuNotificationSoundPreset] = [:]
      for (key, value) in raw {
        guard KettuNotificationSoundScenario(rawValue: key) != nil,
          let preset = KettuNotificationSoundPreset(rawValue: value)
        else { continue }
        parsed[key] = preset
      }
      overrides = parsed
    } else {
      overrides = [:]
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(liveActivitySoundEnabled, forKey: .liveActivitySoundEnabled)
    let clean = Self.sanitized(overrides)
    if !clean.isEmpty {
      try container.encode(clean, forKey: .overrides)
    }
  }

  /// Returns the explicit user override for `scenario`, or nil when following theme/default.
  public func override(for scenario: KettuNotificationSoundScenario) -> KettuNotificationSoundPreset? {
    overrides[scenario.rawValue]
  }

  /// True when the user explicitly overrode `scenario`.
  public func hasOverride(for scenario: KettuNotificationSoundScenario) -> Bool {
    overrides[scenario.rawValue] != nil
  }

  /// True when at least one scenario has an explicit user override.
  public var hasAnyOverride: Bool {
    !overrides.isEmpty
  }

  /// Sets or clears (`nil`) a per-scenario user override.
  public mutating func setOverride(
    _ preset: KettuNotificationSoundPreset?,
    for scenario: KettuNotificationSoundScenario
  ) {
    if let preset {
      overrides[scenario.rawValue] = preset
    } else {
      overrides.removeValue(forKey: scenario.rawValue)
    }
  }

  /// Clears all per-scenario overrides so every category returns to theme/built-in defaults.
  public mutating func resetOverrides() {
    overrides.removeAll()
  }

  /// Resolves the concrete sound for `scenario` following the precedence:
  /// 1. Explicit per-scenario user override (always wins, including `.system` and `.muted`)
  /// 2. Active theme's safe staged notification sound filename (when available)
  /// 3. Built-in scenario default preset
  public func resolvedSound(
    for scenario: KettuNotificationSoundScenario,
    themeFilename: String?
  ) -> ResolvedNotificationSound {
    if let userPreset = override(for: scenario) {
      return .from(preset: userPreset)
    }
    if let themeFilename, Self.isSafeSoundFilename(themeFilename) {
      return .named(themeFilename)
    }
    return .from(preset: scenario.defaultPreset)
  }

  /// Convenience overload reading `themeFilename` from `ThemeNotificationSoundsSnapshot`.
  public func resolvedSound(
    for scenario: KettuNotificationSoundScenario,
    themeSounds: ThemeNotificationSoundsSnapshot
  ) -> ResolvedNotificationSound {
    resolvedSound(for: scenario, themeFilename: themeSounds.soundFilename(for: scenario))
  }

  /// Produces the 5-scenario APNs sound identifier map synced to paired hosts.
  public func apnsSoundMap(themeSounds: ThemeNotificationSoundsSnapshot) -> [String: String] {
    var map: [String: String] = [:]
    map.reserveCapacity(KettuNotificationSoundScenario.displayOrder.count)
    for scenario in KettuNotificationSoundScenario.displayOrder {
      map[scenario.rawValue] = resolvedSound(for: scenario, themeSounds: themeSounds).apnsSoundToken
    }
    return map
  }

  /// True when every scenario resolves to silent under the current preferences and theme snapshot.
  public func allMuted(themeSounds: ThemeNotificationSoundsSnapshot) -> Bool {
    KettuNotificationSoundScenario.displayOrder.allSatisfy {
      resolvedSound(for: $0, themeSounds: themeSounds).isSilent
    }
  }

  private static func sanitized(
    _ raw: [String: KettuNotificationSoundPreset]
  ) -> [String: KettuNotificationSoundPreset] {
    raw.filter { KettuNotificationSoundScenario(rawValue: $0.key) != nil }
  }

  public static func isSafeSoundFilename(_ filename: String) -> Bool {
    !filename.isEmpty && !filename.contains("/") && !filename.contains("\\") && !filename.contains("..")
  }
}

extension AppGroupFile where Value == NotificationSoundPreferences {
  /// Device-local notification sound preferences readable by `KettuNotifications` on lock screen.
  public static func notificationSounds(in folder: URL) -> AppGroupFile<NotificationSoundPreferences> {
    AppGroupFile(
      url: folder.appendingPathComponent("notification-sounds.json"),
      protection: .completeFileProtectionUntilFirstUserAuthentication)
  }
}

// MARK: - Push Notification Sound Resolution

/// Resolved sound and interruption level for an incoming remote push notification.
public struct PushSoundDecision: Equatable, Hashable, Sendable {
  public var sound: ResolvedNotificationSound
  public var interruptionLevel: PushInterruptionLevel
  public var scenario: KettuNotificationSoundScenario?

  public init(
    sound: ResolvedNotificationSound,
    interruptionLevel: PushInterruptionLevel,
    scenario: KettuNotificationSoundScenario?
  ) {
    self.sound = sound
    self.interruptionLevel = interruptionLevel
    self.scenario = scenario
  }
}

/// Pure resolver mapping push notices, user sound overrides, and active theme sounds to concrete
/// sound and interruption-level decisions.
public enum NotificationSoundResolver {
  public static func resolvePushNotification(
    notice: PushNotice,
    baseInterruptionLevel: PushInterruptionLevel,
    isStale: Bool,
    preferences: NotificationSoundPreferences,
    themeSounds: ThemeNotificationSoundsSnapshot,
    sessionOrigin: SessionOrigin? = nil,
    hasParentSession: Bool = false
  ) -> PushSoundDecision {
    if isStale {
      return PushSoundDecision(sound: .silent, interruptionLevel: .passive, scenario: nil)
    }

    guard
      let scenario = KettuNotificationSoundScenario.scenario(
        for: notice,
        sessionOrigin: sessionOrigin,
        hasParentSession: hasParentSession)
    else {
      // Security/pairing notices (deviceRequest, deviceJoined) and non-reached quota notices
      // always preserve the iOS system default sound.
      return PushSoundDecision(
        sound: .systemDefault,
        interruptionLevel: baseInterruptionLevel,
        scenario: nil)
    }

    let resolved = preferences.resolvedSound(for: scenario, themeSounds: themeSounds)
    var level = baseInterruptionLevel
    if !resolved.isSilent && level == .passive {
      // iOS suppresses sound on `.passive` notifications; promote fresh routine completions to
      // `.active` only when the user or active theme explicitly configured an audible tone.
      level = .active
    }
    return PushSoundDecision(sound: resolved, interruptionLevel: level, scenario: scenario)
  }
}

// MARK: - Cross-Channel Sound Deduplication Ledger

/// Canonical event identity shared between push notifications (`PushNotice`) and Live Activity
/// state transitions (`LiveActivitySoundState`) to prevent double-ringing for the same event.
public struct NotificationSoundDedupeKey: Codable, Hashable, Sendable {
  /// Exact request-scoped key when both sides know `requestId` (prevents suppressing a second
  /// distinct request in the same session right after the first).
  public var specific: String?
  /// Session- or agent-scoped key used for non-request events and redacted Lock Screen matching.
  public var broad: String

  public init(specific: String? = nil, broad: String) {
    self.specific = specific
    self.broad = broad
  }

  /// Derives a deduplication key for a push notification; nil for notices that have no Live Activity
  /// counterpart (`deviceRequest`, `deviceJoined`, `routineEnded`, `routinePaused`, warning/reset limits).
  public init?(notice: PushNotice) {
    switch notice.kind {
    case .permission:
      let session = notice.sessionId ?? ""
      let specific = notice.requestId.map { "perm:\(notice.host):\(session):\($0)" }
      self.init(specific: specific, broad: "perm-session:\(notice.host):\(session)")
    case .error:
      self.init(specific: nil, broad: "error:\(notice.host):\(notice.sessionId ?? "")")
    case .turnEnded:
      self.init(specific: nil, broad: "ended:\(notice.host):\(notice.sessionId ?? "")")
    case .planLimit where notice.limitLevel == "reached":
      self.init(specific: nil, broad: "limit:\(notice.host):\(notice.agentId ?? "")")
    case .planLimit, .routineEnded, .routinePaused, .deviceRequest, .deviceJoined:
      return nil
    }
  }

  /// Derives a deduplication key for an alertable Live Activity state.
  public init?(liveActivity state: LiveActivitySoundState) {
    switch state.kind {
    case .waiting:
      let session = state.sessionId ?? ""
      let specific = state.requestId.map { "perm:\(state.host):\(session):\($0)" }
      self.init(specific: specific, broad: "perm-session:\(state.host):\(session)")
    case .error:
      self.init(specific: nil, broad: "error:\(state.host):\(state.sessionId ?? "")")
    case .ended:
      self.init(specific: nil, broad: "ended:\(state.host):\(state.sessionId ?? "")")
    case .limit:
      self.init(specific: nil, broad: "limit:\(state.host):\(state.agentId ?? "")")
    case .running, .feedback:
      return nil
    }
  }

  /// True when two keys represent the same underlying alert event.
  public func matches(_ other: NotificationSoundDedupeKey) -> Bool {
    if let lhsSpecific = specific, let rhsSpecific = other.specific {
      return lhsSpecific == rhsSpecific
    }
    return broad == other.broad
  }
}

/// Bounded recent-alert ledger shared between the main app and `KettuNotifications` extension via
/// App Group so an event alerted by one channel does not ring again on the other within `window`.
public struct NotificationSoundLedger: Codable, Hashable, Sendable {
  /// Which delivery channel produced the alert sound, preventing a Notification Service Extension
  /// write from falsely suppressing the same notification's foreground `willPresent` sound.
  public enum Source: String, Codable, Hashable, Sendable {
    case push
    case liveActivity
  }

  public struct Entry: Codable, Hashable, Sendable {
    public var key: NotificationSoundDedupeKey
    public var source: Source
    public var at: Date

    public init(key: NotificationSoundDedupeKey, source: Source = .push, at: Date) {
      self.key = key
      self.source = source
      self.at = at
    }

    private enum CodingKeys: String, CodingKey {
      case key, source, at
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      key = try container.decode(NotificationSoundDedupeKey.self, forKey: .key)
      source = try container.decodeIfPresent(Source.self, forKey: .source) ?? .push
      at = try container.decode(Date.self, forKey: .at)
    }
  }

  public static let defaultWindow: TimeInterval = 30
  public static let maxEntries = 32

  public var entries: [Entry]

  public init(entries: [Entry] = []) {
    self.entries = entries
  }

  /// True when a matching sound event was recorded within `window` seconds of `now`, optionally
  /// restricted to a specific `source` channel (e.g., `.push` vs `.liveActivity`).
  public func containsMatch(
    for key: NotificationSoundDedupeKey,
    from source: Source? = nil,
    now: Date = .now,
    window: TimeInterval = defaultWindow
  ) -> Bool {
    entries.contains { entry in
      if let source, entry.source != source { return false }
      let age = now.timeIntervalSince(entry.at)
      guard age >= -5, age <= window else { return false }
      return entry.key.matches(key)
    }
  }

  /// Records a sounded event for `source`, pruning stale entries and bounding total size.
  public mutating func record(
    _ key: NotificationSoundDedupeKey,
    source: Source = .push,
    now: Date = .now,
    window: TimeInterval = defaultWindow
  ) {
    prune(now: now, window: window)
    entries.removeAll { $0.key == key && $0.source == source }
    entries.append(Entry(key: key, source: source, at: now))
    if entries.count > Self.maxEntries {
      entries.removeFirst(entries.count - Self.maxEntries)
    }
  }

  /// Merges entries from another ledger (e.g., App Group snapshot written by `KettuNotifications`).
  public mutating func merge(
    _ other: NotificationSoundLedger,
    now: Date = .now,
    window: TimeInterval = defaultWindow
  ) {
    for entry in other.entries {
      let age = now.timeIntervalSince(entry.at)
      guard age >= -5, age <= window else { continue }
      if let idx = entries.firstIndex(where: { $0.key == entry.key && $0.source == entry.source }) {
        if entry.at > entries[idx].at {
          entries[idx].at = entry.at
        }
      } else {
        entries.append(entry)
      }
    }
    prune(now: now, window: window)
    if entries.count > Self.maxEntries {
      entries.sort { $0.at < $1.at }
      entries.removeFirst(entries.count - Self.maxEntries)
    }
  }

  /// Drops entries older than `window`.
  public mutating func prune(now: Date = .now, window: TimeInterval = defaultWindow) {
    entries.removeAll { entry in
      let age = now.timeIntervalSince(entry.at)
      return age < -5 || age > window
    }
  }
}

extension AppGroupFile where Value == NotificationSoundLedger {
  /// Short-lived deduplication ledger shared by the main app and `KettuNotifications`.
  public static func notificationSoundLedger(in folder: URL) -> AppGroupFile<NotificationSoundLedger> {
    AppGroupFile(
      url: folder.appendingPathComponent("notification-sound-ledger.json"),
      protection: .completeFileProtectionUntilFirstUserAuthentication)
  }
}

// MARK: - Live Activity State-Transition Sound Gating

/// Normalized representation of a Live Activity state used by `LiveActivitySoundGate`.
public struct LiveActivitySoundState: Equatable, Hashable, Sendable {
  public enum Kind: String, Codable, Hashable, Sendable {
    case waiting
    case error
    case running
    case ended
    case limit
    case feedback
  }

  public var kind: Kind
  /// Signing host id (matches `PushNotice.host`) for cross-channel deduplication.
  public var host: String
  public var sessionId: String?
  public var agentId: String?
  public var requestId: String?
  public var waitingCount: Int
  /// Stable terminal event key (`error:...`, `ended:...`, `limit:...`) when present.
  public var dismissKey: String?
  /// Resolved 5-scenario category, or nil for non-alertable states (`running`, `feedback`).
  public var scenario: KettuNotificationSoundScenario?

  public init(
    kind: Kind,
    host: String,
    sessionId: String? = nil,
    agentId: String? = nil,
    requestId: String? = nil,
    waitingCount: Int = 0,
    dismissKey: String? = nil,
    scenario: KettuNotificationSoundScenario? = nil
  ) {
    self.kind = kind
    self.host = host
    self.sessionId = sessionId
    self.agentId = agentId
    self.requestId = requestId
    self.waitingCount = waitingCount
    self.dismissKey = dismissKey
    self.scenario = scenario ?? Self.defaultScenario(for: kind)
  }

  /// Extracts a sound state snapshot from an already-displayed `LiveActivityShown` (for seeding).
  public init?(shown: LiveActivityShown) {
    guard let host = shown.host, !host.isEmpty else { return nil }
    switch shown.kind {
    case .requests:
      self.init(
        kind: .waiting,
        host: host,
        sessionId: shown.sessionId,
        agentId: shown.facts.agentId,
        requestId: shown.facts.requestId,
        waitingCount: shown.count ?? 0,
        dismissKey: nil,
        scenario: shown.facts.soundScenario ?? .approval)
    case .error:
      self.init(
        kind: .error,
        host: host,
        sessionId: shown.sessionId,
        agentId: shown.facts.agentId,
        requestId: nil,
        waitingCount: 0,
        dismissKey: shown.facts.dismissKey,
        scenario: shown.facts.soundScenario ?? .error)
    case .running:
      self.init(
        kind: .running,
        host: host,
        sessionId: shown.sessionId,
        agentId: shown.facts.agentId,
        requestId: nil,
        waitingCount: 0,
        dismissKey: nil,
        scenario: nil)
    case .background where shown.facts.dismissKey == nil:
      // The turn is still open, so nothing has ended yet.
      self.init(kind: .running, host: host, sessionId: shown.sessionId, agentId: shown.facts.agentId)
    case .background, .ended:
      // One reply sounds once: it keeps its key while its tasks run and when the last one ends.
      self.init(
        kind: .ended,
        host: host,
        sessionId: shown.sessionId,
        agentId: shown.facts.agentId,
        requestId: nil,
        waitingCount: 0,
        dismissKey: shown.facts.dismissKey,
        scenario: shown.facts.soundScenario ?? .turnEnded)
    case .limit:
      self.init(
        kind: .limit,
        host: host,
        sessionId: nil,
        agentId: shown.facts.agentId,
        requestId: nil,
        waitingCount: 0,
        dismissKey: shown.facts.dismissKey,
        scenario: .error)
    case .feedback:
      self.init(
        kind: .feedback,
        host: host,
        sessionId: shown.sessionId,
        agentId: shown.facts.agentId,
        requestId: nil,
        waitingCount: 0,
        dismissKey: nil,
        scenario: nil)
    case .paused, .unavailable:
      return nil
    }
  }

  /// Unique event key identifying this alertable transition, or nil for always-silent states.
  public var eventKey: String? {
    switch kind {
    case .running, .feedback:
      return nil
    case .waiting:
      if let requestId, !requestId.isEmpty {
        return "waiting:\(host):\(sessionId ?? ""):\(requestId)"
      }
      return "waiting:\(host):\(sessionId ?? ""):\(waitingCount)"
    case .error:
      if let dismissKey, !dismissKey.isEmpty { return dismissKey }
      return "error:\(host):\(sessionId ?? "")"
    case .ended:
      if let dismissKey, !dismissKey.isEmpty { return dismissKey }
      return "ended:\(host):\(sessionId ?? "")"
    case .limit:
      if let dismissKey, !dismissKey.isEmpty { return dismissKey }
      return "limit:\(host):\(agentId ?? "")"
    }
  }

  private static func defaultScenario(for kind: Kind) -> KettuNotificationSoundScenario? {
    switch kind {
    case .waiting: .approval
    case .error, .limit: .error
    case .ended: .turnEnded
    case .running, .feedback: nil
    }
  }
}

/// Output of `LiveActivitySoundGate.evaluate(...)`.
public enum LiveActivitySoundDecision: Equatable, Hashable, Sendable {
  case silent
  case alert(
    scenario: KettuNotificationSoundScenario,
    sound: ResolvedNotificationSound,
    dedupeKey: NotificationSoundDedupeKey?
  )
}

/// Stateful transition gate ensuring Live Activity updates stay strictly silent during `running`
/// progress refreshes, alert once on key state transitions (`waiting`, `ended`, `error`, `limit`),
/// respect user sound preferences and theme overrides, and never double-ring with regular pushes.
public struct LiveActivitySoundGate: Equatable, Sendable {
  public static let eventRetention: TimeInterval = 60 * 60

  private var previousState: LiveActivitySoundState?
  private var alertedEventKeys: [String: Date] = [:]
  private var hasSeeded = false

  public init() {}

  /// Resets the active baseline on foreground return so an activity already updated by APNs while
  /// backgrounded is seeded without re-playing its alert sound.
  public mutating func resetForForegroundHandover() {
    hasSeeded = false
    previousState = nil
  }

  /// Clears all state (for example when Live Activities are disabled or all activities are ended).
  public mutating func resetAll() {
    hasSeeded = false
    previousState = nil
    alertedEventKeys.removeAll()
  }

  /// Evaluates whether applying `next` should play a Live Activity transition sound.
  public mutating func evaluate(
    next: LiveActivitySoundState?,
    existingDisplayed: LiveActivitySoundState?,
    preferences: NotificationSoundPreferences,
    themeSounds: ThemeNotificationSoundsSnapshot,
    ledger: NotificationSoundLedger,
    isAppActive: Bool,
    isFocusedSession: Bool,
    now: Date = .now
  ) -> LiveActivitySoundDecision {
    pruneAlertedKeys(now: now)

    if !hasSeeded {
      hasSeeded = true
      if let existingDisplayed {
        previousState = existingDisplayed
        if let key = existingDisplayed.eventKey {
          alertedEventKeys[key] = now
        }
      } else {
        previousState = next
        if let key = next?.eventKey {
          alertedEventKeys[key] = now
        }
        return .silent
      }
    }

    guard let next else {
      previousState = nil
      return .silent
    }

    // Running progress refreshes and local optimistic feedback are always strictly silent.
    guard next.kind != .running, next.kind != .feedback,
      let scenario = next.scenario,
      let eventKey = next.eventKey
    else {
      previousState = next
      return .silent
    }

    defer {
      previousState = next
    }

    // Already alerted or seeded for this exact event key.
    if alertedEventKeys[eventKey] != nil {
      return .silent
    }

    // While already in `waiting`, only alert when a genuinely new request arrives (count increased
    // or requestId changed without count decreasing); answering a request never re-rings.
    if next.kind == .waiting, let prev = previousState, prev.kind == .waiting {
      let countIncreased = next.waitingCount > prev.waitingCount
      let sameCountNewRequest =
        next.waitingCount == prev.waitingCount
        && next.requestId != nil && prev.requestId != nil && next.requestId != prev.requestId
      guard countIncreased || sameCountNewRequest else {
        alertedEventKeys[eventKey] = now
        return .silent
      }
    }

    // Record the event key as observed even if gated off so re-enabling or re-syncing does not
    // replay an older transition retroactively.
    alertedEventKeys[eventKey] = now

    // Respect the Live Activity sound toggle.
    guard preferences.liveActivitySoundEnabled else {
      return .silent
    }

    // Do not alert when the user is actively viewing this exact session in the foreground.
    if isAppActive && isFocusedSession {
      return .silent
    }

    // Cross-channel deduplication: if a regular push notification already sounded for this event,
    // keep the Live Activity update silent to avoid double-ringing.
    let dedupeKey = NotificationSoundDedupeKey(liveActivity: next)
    if let dedupeKey, ledger.containsMatch(for: dedupeKey, from: .push, now: now) {
      return .silent
    }

    let sound = preferences.resolvedSound(for: scenario, themeSounds: themeSounds)
    guard !sound.isSilent else {
      return .silent
    }

    return .alert(scenario: scenario, sound: sound, dedupeKey: dedupeKey)
  }

  private mutating func pruneAlertedKeys(now: Date) {
    alertedEventKeys = alertedEventKeys.filter { now.timeIntervalSince($0.value) <= Self.eventRetention }
  }
}
