import Foundation
import os

/// This device's side of the relay regions, as the hosts' `region-source.ts` and the desktop's
/// remote host keep them: the main relay's signed list for here, read again every 10 minutes with
/// its ETag and at once when a region fails; this device's round trip to each region, timed in the
/// foreground on a new list and every 4 hours; each host's regions with the host's leg, ranked by
/// the whole path; the relay token the relays take in place of the access token; and the day's
/// numbers, reported to the main relay once the day is over.
///
/// A region at an IP address is used only with a relay token, which is all such a region ever
/// gets. Without one, the access token goes to the main relay alone once it takes relay tokens.
public actor RelayRegionService {
  /// One request: its data and status, or a throw when nothing answered.
  public typealias Fetch = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)
  /// Endpoint-aware request supporting SPKI-pinned bare-IP regional nodes.
  public typealias PinnedFetch = @Sendable (RelayEndpoint, URLRequest) async throws -> (Data, HTTPURLResponse)
  /// This device's round trip to a region in milliseconds: the second `GET /v1/ping` on a warm
  /// connection, through the region's pin when it has one; nil when either failed.
  public typealias Ping = @Sendable (RelayEndpoint) async -> Int?

  public struct Timing: Sendable {
    /// How often the list and what the main relay offers are read again.
    public var check: TimeInterval = 10 * 60
    /// How soon after the last read a failed region may have the list read again.
    public var retryGap: TimeInterval = 30
    /// How long after the last time a region is timed again.
    public var measureEvery: TimeInterval = 4 * 60 * 60
    /// 测速失败后的最短重试间隔，避免一次短暂抖动让节点被冷落数小时。
    public var retryMeasure: TimeInterval = 5 * 60
    /// How long a region that said it drains is tried last.
    public var drained: TimeInterval = 2 * 60
    /// A relay token is renewed once less than this is left of it.
    public var renew: TimeInterval = 10 * 60
    /// The first look for a report after the service starts.
    public var firstReport: TimeInterval = 60

    public init() {}
  }

  /// What the screens show: the regions of this device's list, own relays, and its round trip to each.
  public struct Snapshot: Hashable, Sendable {
    /// The active regions of this device's list, in its order.
    public var regions: [ListedRegion] = []
    /// Display choices only. A workspace edge always needs its own host-scoped grant.
    public var workspaceOrigins: [String] = []
    /// This device's round trip to each region timed, by origin, in milliseconds.
    public var roundTrips: [String: Int] = [:]
    /// This device's round trip to each owner-hosted relay timed, by origin, in milliseconds.
    public var ownRoundTrips: [String: Int] = [:]
    /// The name of every region this device knows of, by origin, from the lists.
    public var names: [String: String] = [:]
    /// Localized region display names keyed by origin for immediate language switching.
    public var localizedNames: [String: [String: String]] = [:]
    /// Known official region origins keyed by region id, including regions forwarded by hosts.
    public var originsById: [String: String] = [:]
    /// Known official region ids keyed by origin, including regions forwarded by hosts.
    public var idsByOrigin: [String: String] = [:]
    /// All known verified official relay origins, always including `main`.
    public var officialOrigins: Set<String> = []
    /// Effective cloud relay pool tier (`official`, `community`, or `main`) keyed by origin.
    public var groupsByOrigin: [String: RelayPoolTier] = [:]
    /// Cloud relay groups authorized in the active `kr1.` relay token (nil if no token / omitted).
    public var relayTokenGroups: [RelayGroup]?
    /// Friendly display names of known self-hosted relays keyed by normalized origin.
    public var ownNames: [String: String] = [:]
    /// The serial of this device's list, nil before it has one.
    public var serial: Int?
    /// Current user-selected relay node preference.
    public var preference: RelayPreference = .automatic

    public init() {}
  }

  /// Resolved host routing policy combining host-declared policy and per-host client override.
  public struct EffectiveRelayPolicy: Hashable, Sendable {
    public var mode: RelayRoutingMode
    public var order: [String]
    public var hasHostPolicy: Bool

    public init(mode: RelayRoutingMode, order: [String], hasHostPolicy: Bool) {
      self.mode = mode
      self.order = order
      self.hasHostPolicy = hasHostPolicy
    }
  }

  /// Ordered relay candidates and effective dialing strategy for a host dial round.
  public struct RelayDialPlan: Hashable, Sendable {
    public var endpoints: [RelayEndpoint]
    public var mode: RelayRoutingMode
    public var effectivePolicy: EffectiveRelayPolicy

    public init(endpoints: [RelayEndpoint], mode: RelayRoutingMode, effectivePolicy: EffectiveRelayPolicy) {
      self.endpoints = endpoints
      self.mode = mode
      self.effectivePolicy = effectivePolicy
    }
  }

  /// Live multi-relay state pushed by a host over `relay.own`.
  private struct LiveHostRelayState: Equatable {
    var entries: [RelayOwnEntry] = []
    var groups: [RelayGroup]?
    var policy: RelayPolicy?
  }

  /// A verified official region remembered alongside the serial of the signed list it came from.
  private struct KnownRegion: Hashable {
    var region: ListedRegion
    var serial: Int
  }

  /// A host-forwarded signed region list that passed Ed25519 verification.
  private struct VerifiedForwarded {
    var signed: SignedRegionList
    var list: RegionList
  }

  /// Maximum number of verified forwarded region envelopes kept in memory and persisted to disk.
  private static let maxForwardedLists = 8
  private static let failureWindowSeconds: TimeInterval = 10 * 60
  private static let recentDropCooldownSeconds: TimeInterval = 90
  private static let repeatedFailureCooldownSeconds: TimeInterval = 15 * 60

  /// What is kept between launches.
  private struct Saved: Codable {
    var version = 1
    var signed: SignedRegionList?
    var forwarded: [SignedRegionList]?
    var etag: String?
    /// The newest serial seen, of any list.
    var serial = -1
    var stats = RelayStats()

    enum CodingKeys: String, CodingKey {
      case version, signed, forwarded, etag, serial, stats
    }

    init() {}

    init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
      signed = try container.decodeIfPresent(SignedRegionList.self, forKey: .signed)
      forwarded = try container.decodeIfPresent([SignedRegionList].self, forKey: .forwarded)
      etag = try container.decodeIfPresent(String.self, forKey: .etag)
      serial = try container.decodeIfPresent(Int.self, forKey: .serial) ?? -1
      stats = try container.decodeIfPresent(RelayStats.self, forKey: .stats) ?? RelayStats()
    }
  }

  public let main: String
  private let keys: [String: String]
  private let accessToken: @Sendable (_ refused: String?) async -> String?
  private let exchange: @Sendable () async throws -> RelayToken
  private let fetch: Fetch
  private let customFetch: Bool
  private let pinnedFetch: PinnedFetch?
  private let ping: Ping
  private let file: URL?
  private let timing: Timing
  private let now: @Sendable () -> Date

  private var saved = Saved()
  private var list: RegionList?
  /// The main relay's features, nil until read.
  private var features: Set<String>?
  private var featuresAt: Date?
  private var readingFeatures: Task<Void, Never>?
  private var relay: RelayToken?
  private var exchanging: Task<RelayToken?, Never>?
  private var reading: Task<Void, Never>?
  private var lastRead: Date?
  private var times: [String: (rtt: Int?, at: Date)] = [:]
  private var measuring: Set<String> = []
  /// Known owner-hosted relay endpoints registered from paired hosts or pushes, keyed by origin.
  private var ownRelays: [String: OwnRelayEndpoint] = [:]
  /// Measured device RTT to owner-hosted relays, kept separate from official daily stats.
  private var ownTimes: [String: (rtt: Int?, at: Date)] = [:]
  private var measuringOwn: Set<String> = []
  /// Each host's regions with its leg, by the host's id.
  private var hosts: [String: [HostLegRegion]] = [:]
  /// Each host's live own relays, cloud groups, and routing policy reported over `relay.own`.
  private var hostOwn: [String: LiveHostRelayState] = [:]
  private var drainedUntil: [String: Date] = [:]
  /// Per-origin recent connection failure timestamps retained up to 15 minutes.
  private var regionFailures: [String: [Date]] = [:]
  /// Per-origin 15-minute repeated-failure cooldown deadlines (>= 2 failures within 10 minutes).
  private var regionRepeatedCooldownUntil: [String: Date] = [:]
  /// Monotonic sequence number of the latest failure per origin, for round-robin rotation while
  /// every candidate region is in cooldown (independent of wall-clock resolution or frozen clocks).
  private var lastFailureSequence: [String: Int] = [:]
  private var failureSequenceCounter = 0
  /// Every verified region by its origin alongside the newest serial it came from.
  private var known: [String: KnownRegion] = [:]
  /// Bounded list of verified host-forwarded signed lists ordered newest serial first.
  private var verifiedForwarded: [VerifiedForwarded] = []
  private var preference: RelayPreference = .automatic
  private var active = false
  private var foreground = false
  private var ticker: Task<Void, Never>?
  private var watchers: [UUID: AsyncStream<Void>.Continuation] = [:]

  /// - Parameters:
  ///   - keys: the keys a list may be signed with, `RelayRegions.keys(main:extra:)`.
  ///   - accessToken: the account's access token, refreshed when `refused`; nil while signed out.
  ///   - exchange: a relay token for the account; throws when none can be had now.
  ///   - file: where the list and the day's numbers are kept; nil keeps them in memory.
  ///   - preference: initial user relay selection.
  public init(
    main: String, keys: [String: String] = RelayRegions.keys, file: URL?,
    accessToken: @escaping @Sendable (_ refused: String?) async -> String?,
    exchange: @escaping @Sendable () async throws -> RelayToken, fetch: Fetch? = nil,
    pinnedFetch: PinnedFetch? = nil, ping: Ping? = nil,
    timing: Timing = Timing(), now: @escaping @Sendable () -> Date = Date.init,
    preference: RelayPreference = .automatic,
    active: Bool = false
  ) {
    self.main = main
    self.keys = keys
    self.file = file
    self.accessToken = accessToken
    self.exchange = exchange
    self.customFetch = fetch != nil
    self.fetch = fetch ?? Self.urlSession
    self.pinnedFetch = pinnedFetch
    self.ping = ping ?? Self.timePing
    self.timing = timing
    self.now = now
    self.preference = preference
    self.active = active
    if let file, let data = try? Data(contentsOf: file) {
      do {
        let kept = try JSONDecoder().decode(Saved.self, from: data)
        saved = kept
        var maxSerial = kept.serial
        var loadedSignedList: RegionList?
        if let signed = kept.signed, let verified = RelayRegions.verify(signed, main: main, keys: keys) {
          self.list = verified
          loadedSignedList = verified
          maxSerial = max(maxSerial, verified.serial)
          // Keep the verified local list as a fallback even when a forwarded list advanced
          // `kept.serial`; clear the ETag so the next refresh fetches a newer local list promptly.
          if verified.serial < kept.serial {
            saved.etag = nil
          }
        } else {
          saved.signed = nil
          saved.etag = nil
        }

        var loadedForwarded: [VerifiedForwarded] = []
        for envelope in kept.forwarded ?? [] {
          guard let verified = RelayRegions.verify(envelope, main: main, keys: keys) else { continue }
          maxSerial = max(maxSerial, verified.serial)
          loadedForwarded.removeAll { $0.signed == envelope }
          loadedForwarded.append(VerifiedForwarded(signed: envelope, list: verified))
        }
        loadedForwarded.sort { $0.list.serial > $1.list.serial }
        if loadedForwarded.count > Self.maxForwardedLists {
          loadedForwarded = Array(loadedForwarded.prefix(Self.maxForwardedLists))
        }
        verifiedForwarded = loadedForwarded
        saved.forwarded = loadedForwarded.isEmpty ? nil : loadedForwarded.map(\.signed)
        saved.serial = maxSerial

        // Merge verified lists in ascending serial order; within the same serial, newer forwarded
        // envelopes overwrite older ones and the device's own list overrides forwarded lists.
        var ordered: [(list: RegionList, priority: Int, order: Int)] = []
        for (idx, item) in loadedForwarded.reversed().enumerated() {
          ordered.append((item.list, 0, idx))
        }
        if let loadedSignedList {
          ordered.append((loadedSignedList, 1, loadedForwarded.count))
        }
        ordered.sort { lhs, rhs in
          if lhs.list.serial != rhs.list.serial { return lhs.list.serial < rhs.list.serial }
          if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
          return lhs.order < rhs.order
        }
        for entry in ordered {
          for region in entry.list.regions {
            if let existing = known[region.origin], existing.serial > entry.list.serial {
              continue
            }
            known[region.origin] = KnownRegion(region: region, serial: entry.list.serial)
          }
        }
      } catch {
        Logger.remote.error("The relay regions file is invalid: \(error.localizedDescription)")
      }
    }
  }

  /// Every change of the list, the round trips, a host's regions or the relay token, for the
  /// channels to tell their hosts and the screens to show.
  public nonisolated func changes() -> AsyncStream<Void> {
    let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    let id = UUID()
    Task { await self.watch(id, continuation) }
    continuation.onTermination = { _ in Task { await self.unwatch(id) } }
    return stream
  }

  private func watch(_ id: UUID, _ continuation: AsyncStream<Void>.Continuation) { watchers[id] = continuation }
  private func unwatch(_ id: UUID) { watchers[id] = nil }

  private func changed() {
    for watcher in watchers.values { watcher.yield() }
  }

  // MARK: Running

  /// Whether the device may use the relay: signed in, not in Local mode. Off, nothing is read,
  /// timed or reported, and the relay token goes.
  public func setActive(_ active: Bool) {
    guard self.active != active else { return }
    self.active = active
    if !active {
      relay = nil
      exchanging?.cancel()
      exchanging = nil
    }
    reschedule()
    changed()
  }

  /// In the background nothing is read or timed; back in front, what is due is.
  public func setForeground(_ foreground: Bool) {
    guard self.foreground != foreground else { return }
    self.foreground = foreground
    reschedule()
    if foreground && !ownRelays.isEmpty {
      let own = Array(ownRelays.values)
      Task { await self.measureOwn(own) }
    }
  }

  /// Updates the user's preferred relay selection across official regions and own relays.
  public func setPreference(_ preference: RelayPreference) {
    guard self.preference != preference else { return }
    self.preference = preference
    changed()
  }

  /// Returns the current user relay preference.
  public func currentPreference() -> RelayPreference { preference }

  /// Registers owner-hosted relays declared by paired hosts and probes any due endpoints.
  public func registerOwnRelays(_ endpoints: [OwnRelayEndpoint]) async {
    var next: [String: OwnRelayEndpoint] = [:]
    for endpoint in endpoints {
      let origin = Relay.origin(of: endpoint.url) ?? endpoint.url
      guard !isOfficialOrigin(origin) else { continue }
      let prev = next[origin]
      next[origin] = OwnRelayEndpoint(
        url: origin,
        pin: endpoint.pin ?? prev?.pin,
        id: endpoint.id ?? prev?.id,
        name: endpoint.name ?? prev?.name)
    }
    for (_, state) in hostOwn {
      for entry in state.entries {
        guard !isOfficialOrigin(entry.url) else { continue }
        let prev = next[entry.url]
        next[entry.url] = OwnRelayEndpoint(
          url: entry.url,
          pin: prev?.pin ?? entry.pin,
          id: prev?.id ?? entry.id,
          name: prev?.name ?? entry.name)
      }
    }
    let before = ownRelays
    ownRelays = next
    let validOrigins = Set(next.keys)
    let beforeTimes = ownTimes.count
    ownTimes = ownTimes.filter { validOrigins.contains($0.key) }
    if before != next || ownTimes.count != beforeTimes { changed() }
    await measureOwn(Array(next.values))
  }

  /// Clears cached region and owner-hosted relay state for a host removed from this device.
  public func removeHost(_ hostId: String) {
    let removedRegions = hosts.removeValue(forKey: hostId) != nil
    let removedOwn = hostOwn.removeValue(forKey: hostId) != nil
    if removedRegions || removedOwn { changed() }
  }

  /// Forces an immediate round-trip measurement of all official regions (when active) and known
  /// owner-hosted relays in the foreground.
  public func measureAll() async {
    guard foreground else { return }
    if active {
      await readFeatures()
      if features?.contains(Relay.regionsFeature) == true
        || (features == nil && (list != nil || !verifiedForwarded.isEmpty))
      {
        await read()
      }
      await measure(ownRegions, all: true)
    }
    let own = Array(ownRelays.values)
    if !own.isEmpty {
      await measureOwn(own, all: true)
    }
  }

  private func reschedule() {
    ticker?.cancel()
    ticker = nil
    guard active && foreground else { return }
    let (check, first) = (timing.check, timing.firstReport)
    ticker = Task { [weak self] in
      await self?.tick(reporting: false)
      guard (try? await Task.sleep(for: .seconds(first))) != nil else { return }
      await self?.report()
      while (try? await Task.sleep(for: .seconds(check))) != nil {
        await self?.tick(reporting: true)
      }
    }
  }

  /// What is due: the main relay's features, the list, the regions to time and the report.
  private func tick(reporting: Bool) async {
    await readFeatures()
    // Held while in front, so hosts reached directly hear of this device's regions too.
    _ = await relayTokenNow()
    if features?.contains(Relay.regionsFeature) == true
      || (features == nil && (list != nil || !verifiedForwarded.isEmpty))
    {
      await read()
    }
    await measure(ownRegions)
    if reporting { await report() }
  }

  // MARK: Tokens

  /// What the relays get now: the relay token where the main relay takes them, else the access
  /// token; nil while inactive or signed out. `refused` is the token a relay just refused, which
  /// is renewed rather than given again.
  public func token(refused: String?) async -> String? {
    guard active else { return nil }
    if main == TuttiWorkspace.origin {
      if let refused, relay?.token == refused {
        relay = nil
        changed()
      }
      let token = await relayTokenNow()
      return active ? token : nil
    }
    guard let access = await accessToken(relay?.token == refused ? nil : refused) else { return nil }
    guard active else { return nil }
    await readFeatures()
    guard active else { return nil }
    if let refused, refused == relay?.token { relay = nil }
    let relayToken = await relayTokenNow()
    guard active else { return nil }
    return relayToken ?? access
  }

  /// The relay token, renewed once under `renew` is left of it; nil where the main relay takes
  /// none, or when none can be had.
  private func relayTokenNow() async -> String? {
    if main == TuttiWorkspace.origin {
      guard active else { return nil }
      if let relay, relay.expiresAt.timeIntervalSince(now()) > 20 { return relay.token }
      return await renewRelayToken()?.token
    }
    let supportsRelayTokens =
      features?.contains(Relay.relayTokensFeature) ?? (list != nil || !verifiedForwarded.isEmpty)
    guard active, supportsRelayTokens else { return nil }
    if let relay, relay.expiresAt.timeIntervalSince(now()) > timing.renew { return relay.token }
    return await renewRelayToken()?.token
  }

  /// A new relay token; without one, the one held while it lasts.
  private func renewRelayToken() async -> RelayToken? {
    if let exchanging {
      let fresh = await exchanging.value
      return active && !exchanging.isCancelled ? fresh : nil
    }
    let exchange = exchange
    let task = Task { () -> RelayToken? in
      do {
        return try await exchange()
      } catch {
        Logger.remote.warning("Could not get a relay token: \(error.localizedDescription)")
        return nil
      }
    }
    exchanging = task
    let fresh = await task.value
    // Signing out can cancel this exchange and start another before the old call returns.
    guard active, !task.isCancelled else { return nil }
    exchanging = nil
    if fresh != nil { Logger.remote.info("Got a relay token") }
    let had = relay != nil
    let prevGroups = relay?.relayGroups
    let priorGrants = relay?.workspace
    if let fresh {
      relay = fresh
    } else if let held = relay, held.expiresAt.timeIntervalSince(now()) <= timing.retryGap {
      relay = nil
    }
    if had != (relay != nil) || prevGroups != relay?.relayGroups || priorGrants != relay?.workspace { changed() }
    return relay
  }

  private var hasRelayToken: Bool {
    guard let relay else { return false }
    return relay.expiresAt > now()
  }

  /// Of the relays a welcome or a pairing code named, those the token in hand may go to: all with
  /// a relay token or while the main relay takes none, else the main relay alone.
  public func allowed(_ origins: [String]) -> [String] {
    if hasRelayToken { return origins }
    if let features, !features.contains(Relay.relayTokensFeature) { return origins }
    return origins.filter { $0 == main }
  }

  /// Reads what the main relay offers, at most every `check`; after a read that failed, not again
  /// within `retryGap`, so a main relay out of reach holds no connection up for long.
  private func readFeatures() async {
    if main == TuttiWorkspace.origin { return }
    let at = now()
    if let featuresAt, at.timeIntervalSince(featuresAt) < (features == nil ? timing.retryGap : timing.check) {
      return
    }
    if let readingFeatures { return await readingFeatures.value }
    let main = main
    let task = Task {
      guard let url = URL(string: main + Relay.infoPath) else { return }
      var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
      request.setValue("application/json", forHTTPHeaderField: "Accept")
      let read: Set<String>?
      if let (data, response) = try? await self.fetchEndpoint(RelayEndpoint(origin: main), request),
        response.statusCode == 200
      {
        read = RelayInfo(json: data)?.features
      } else {
        read = nil
      }
      if let read { features = read }
      featuresAt = now()
      readingFeatures = nil
    }
    readingFeatures = task
    await task.value
  }

  // MARK: The list

  /// A region could not be reached, or said it drains: the list is read now, unless it just was.
  public func failed() {
    guard active, reading == nil else { return }
    if let lastRead, now().timeIntervalSince(lastRead) < timing.retryGap { return }
    Task { await self.tick(reporting: false) }
  }

  private func read() async {
    if let reading { return await reading.value }
    lastRead = now()
    let task = Task { await self.fetchList() }
    reading = task
    await task.value
    reading = nil
  }

  private func fetchList() async {
    if await fetchList(from: RelayEndpoint(origin: main), useETag: true) {
      return
    }
    // When main is unreachable or rejected, fall back to cached active regional mirrors using
    // their verified SPKI pins and verify the Ed25519 signature + serial before accepting.
    for region in activeRegionsOrdered().filter({ $0.origin != main }) {
      if await fetchList(from: region.endpoint, useETag: false) {
        return
      }
    }
  }

  /// Fetches `/v1/regions` from `endpoint`, verifying Ed25519 signature and monotonic serial.
  /// Returns true when the endpoint answered with a valid 304 or accepted signed list.
  private func fetchList(from endpoint: RelayEndpoint, useETag: Bool) async -> Bool {
    guard let url = URL(string: endpoint.origin + Relay.regionsPath) else { return false }
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    if useETag, let etag = saved.etag, list != nil { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
    do {
      let (data, response) = try await fetchEndpoint(endpoint, request)
      if response.statusCode == 304 { return true }
      guard response.statusCode == 200 else { throw RegionsError("it answered \(response.statusCode)") }
      guard let json = try? JSONDecoder().decode(JSONValue.self, from: data), let signed = SignedRegionList(json: json),
        let verified = RelayRegions.verify(signed, main: main, keys: keys)
      else { throw RegionsError("the list does not verify") }
      guard take(verified.serial) else {
        throw RegionsError("its serial \(verified.serial) is below \(saved.serial)")
      }
      let same = saved.signed == signed
      list = verified
      saved.signed = signed
      saved.etag = useETag ? response.value(forHTTPHeaderField: "ETag") : nil
      let knownChanged = rememberRegions(from: verified)
      save()
      guard !same || knownChanged else { return true }
      Logger.remote.info(
        "Relay regions \(verified.regions.map(\.id).joined(separator: ", "), privacy: .public), serial \(verified.serial)"
      )
      changed()
      Task { await measure(ownRegions, all: true) }
      return true
    } catch {
      // The list kept stays; caller may continue trying remaining regional mirrors.
      Logger.remote.warning(
        "Cannot read the relay regions from \(endpoint.origin, privacy: .public): \(String(describing: error))"
      )
      return false
    }
  }

  /// Sends an HTTP request to `endpoint`, routing SPKI-pinned bare-IP nodes over `RelayPin.get`
  /// in production while allowing custom test fetch closures to intercept all endpoints.
  private func fetchEndpoint(_ endpoint: RelayEndpoint, _ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
    if let pinnedFetch {
      return try await pinnedFetch(endpoint, request)
    }
    if customFetch {
      return try await fetch(request)
    }
    if let pin = endpoint.pin {
      let path = request.url?.path.isEmpty == false ? request.url!.path : Relay.regionsPath
      let headers = request.allHTTPHeaderFields ?? [:]
      let timeout = request.timeoutInterval > 0 ? Duration.seconds(request.timeoutInterval) : .seconds(15)
      let response = try await RelayPin.get(
        origin: endpoint.origin, path: path, pin: pin, headers: headers, timeout: timeout)
      guard let url = request.url,
        let http = HTTPURLResponse(
          url: url, statusCode: response.statusCode, httpVersion: "HTTP/1.1", headerFields: response.headers)
      else {
        throw URLError(.badServerResponse)
      }
      return (response.body, http)
    }
    return try await fetch(request)
  }

  /// Active verified regions from the current list ordered best-first: non-draining &
  /// non-cooling-down first, cooling-down next, draining last, sorted by composite stability score
  /// (`effectiveRtt(deviceRtt) + penaltyMs + failurePenalty`) within each tier.
  private func activeRegionsOrdered(excluding: String? = nil) -> [ListedRegion] {
    guard let regions = list?.regions else { return [] }
    let at = now()
    let entries = regions.enumerated()
      .filter { $0.element.state == .active && $0.element.origin != excluding }
      .map { order, region -> (region: ListedRegion, tier: Int, score: Double?, unknownPenalty: Double, order: Int) in
        let penalty = Double(max(0, region.penaltyMs))
        let failPenalty = PathTimes.failurePenalty(for: recentFailureCount(region.origin, at: at))
        let score = times[region.origin]?.rtt.map { PathTimes.effectiveRtt(Double($0)) + penalty + failPenalty }
        let tier =
          isDrained(region.origin, at: at)
          ? 2
          : isCoolingDown(region.origin, at: at)
            ? 1
            : 0
        return (region, tier, score, penalty + failPenalty, order)
      }
    return entries.sorted { lhs, rhs in
      if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
      switch (lhs.score, rhs.score) {
      case (let x?, let y?) where x != y: return x < y
      case (_?, nil): return true
      case (nil, _?): return false
      default: break
      }
      if lhs.unknownPenalty != rhs.unknownPenalty { return lhs.unknownPenalty < rhs.unknownPenalty }
      return lhs.order < rhs.order
    }.map(\.region)
  }

  /// Whether a list of `serial` may be taken, kept as the newest when it is.
  private func take(_ serial: Int) -> Bool {
    guard serial >= saved.serial else { return false }
    saved.serial = serial
    return true
  }

  /// Merges all regions from a verified list into `known`, keeping the highest serial per origin
  /// (breaking equal-serial ties in favor of the latest list) and purging any verified official
  /// origin that may have been misclassified as an owner-hosted relay before the list arrived.
  @discardableResult
  private func rememberRegions(from verified: RegionList) -> Bool {
    var updated = false
    for region in verified.regions {
      if let existing = known[region.origin], existing.serial > verified.serial {
        continue
      }
      let next = KnownRegion(region: region, serial: verified.serial)
      if known[region.origin] != next {
        known[region.origin] = next
        updated = true
      }
      if ownRelays.removeValue(forKey: region.origin) != nil { updated = true }
      if ownTimes.removeValue(forKey: region.origin) != nil { updated = true }
      for hostId in Array(hostOwn.keys) {
        guard var state = hostOwn[hostId] else { continue }
        let beforeCount = state.entries.count
        state.entries.removeAll { $0.url == region.origin }
        if state.entries.count != beforeCount {
          updated = true
          if state.entries.isEmpty && state.groups == nil && state.policy == nil {
            hostOwn.removeValue(forKey: hostId)
          } else {
            hostOwn[hostId] = state
          }
        }
      }
    }
    return updated
  }

  /// Keeps a bounded cache of verified forwarded signed lists ordered newest serial first.
  private func keepForwarded(_ signed: SignedRegionList, _ verified: RegionList) {
    verifiedForwarded.removeAll { $0.signed == signed }
    verifiedForwarded.insert(VerifiedForwarded(signed: signed, list: verified), at: 0)
    verifiedForwarded.sort { $0.list.serial > $1.list.serial }
    if verifiedForwarded.count > Self.maxForwardedLists {
      verifiedForwarded = Array(verifiedForwarded.prefix(Self.maxForwardedLists))
    }
    saved.forwarded = verifiedForwarded.map(\.signed)
  }

  /// A list a host forwarded, verified, and refused below the newest serial. All regions in a
  /// verified forwarded list are merged into `known` and persisted so cross-region bare-IP nodes
  /// remain recognized across restarts. A missing local list or a newer serial than this device's
  /// own list triggers a local refresh.
  private func verify(_ signed: SignedRegionList) -> (list: RegionList, knownChanged: Bool)? {
    guard let forwarded = RelayRegions.verify(signed, main: main, keys: keys), take(forwarded.serial) else {
      return nil
    }
    let knownChanged = rememberRegions(from: forwarded)
    keepForwarded(signed, forwarded)
    if list == nil || forwarded.serial > list!.serial {
      if list != nil && forwarded.serial > list!.serial {
        saved.etag = nil
      }
      failed()
    }
    save()
    return (forwarded, knownChanged)
  }

  // MARK: Hosts

  /// A host's `relay.regions`: its list verified, each region resolved through that list, any
  /// cached verified forwarded lists (newest serial first), or this device's own list; unusable
  /// regions are skipped and newly discovered ones are timed.
  public func hostRegions(_ hostId: String, message json: JSONValue) async {
    guard active, let message = RelayRegionsMessage(json: json) else { return }
    let verified = verify(message.list)
    let forwarded = verified?.list
    var knownChanged = verified?.knownChanged ?? false
    var lists: [RegionList] = []
    if let forwarded { lists.append(forwarded) }
    for item in verifiedForwarded {
      if lists.first != item.list { lists.append(item.list) }
    }
    if let list { lists.append(list) }
    var resolved: [HostLegRegion] = []
    for (id, rtt) in message.regions {
      var matched: (region: ListedRegion, serial: Int)?
      for candidate in lists {
        if let found = candidate.region(id: id) {
          matched = (found, candidate.serial)
          break
        }
      }
      guard let matched, matched.region.state == .active else { continue }
      resolved.append(HostLegRegion(region: matched.region, hostRtt: rtt))
      if let existing = known[matched.region.origin], existing.serial > matched.serial {
        continue
      }
      let next = KnownRegion(region: matched.region, serial: matched.serial)
      if known[matched.region.origin] != next {
        known[matched.region.origin] = next
        knownChanged = true
      }
    }
    // A list that did not verify leaves what the host said before, unless this one resolved.
    guard !resolved.isEmpty || forwarded != nil else {
      if knownChanged { changed() }
      return
    }
    let before = hosts[hostId]
    hosts[hostId] = resolved
    if before != resolved || knownChanged { changed() }
    await measure(resolved.map(\.region))
  }

  /// Refreshes each host leg's server load penalty from the newest verified signed list.
  private func withLatestPenalty(_ regions: [HostLegRegion]) -> [HostLegRegion] {
    regions.map { leg in
      guard let latest = verifiedRegion(origin: leg.region.origin), latest.penaltyMs != leg.region.penaltyMs else {
        return leg
      }
      var updated = leg.region
      updated.penaltyMs = latest.penaltyMs
      return HostLegRegion(region: updated, hostRtt: leg.hostRtt)
    }
  }

  /// A host's regions in the order to try them: healthy first, cooling-down next, draining last,
  /// sorted by composite stability score within each tier; nil before the host said, or without a
  /// relay token.
  public func ranked(_ hostId: String) -> [ListedRegion]? {
    guard hasRelayToken, let regions = hosts[hostId] else { return nil }
    let at = now()
    let ranked = RelayRegions.rank(
      withLatestPenalty(regions),
      deviceRtt: { times[$0.origin]?.rtt },
      failures: { recentFailureCount($0.origin, at: at) })
    let healthy = ranked.filter { !isDrained($0.origin, at: at) && !isCoolingDown($0.origin, at: at) }
    let coolingDown = ranked.filter { !isDrained($0.origin, at: at) && isCoolingDown($0.origin, at: at) }
      .sorted { lhs, rhs in
        (lastFailureSequence[lhs.origin] ?? 0) < (lastFailureSequence[rhs.origin] ?? 0)
      }
    let draining = ranked.filter { isDrained($0.origin, at: at) }
    return healthy + coolingDown + draining
  }

  /// Updates a host's own relay metadata, cloud groups, routing policy, and host-side leg RTT
  /// pushed via `relay.own`. Defends against verified official relay origins ever being admitted
  /// as owner-hosted relays.
  public func hostOwnRelay(_ hostId: String, message: RelayOwnMessage) async {
    let previous = hostOwn[hostId]
    var filtered: [RelayOwnEntry] = []
    for entry in message.entries {
      let origin = Relay.origin(of: entry.url) ?? entry.url
      if isOfficialOrigin(origin) {
        ownRelays.removeValue(forKey: origin)
        ownTimes.removeValue(forKey: origin)
        continue
      }
      var normalized = entry
      normalized.url = origin
      if !filtered.contains(where: { $0.url == origin }) {
        filtered.append(normalized)
      }
    }
    let nextGroups = message.groups ?? previous?.groups
    let nextPolicy = message.policy ?? previous?.policy
    let nextState = LiveHostRelayState(entries: filtered, groups: nextGroups, policy: nextPolicy)
    if nextState.entries.isEmpty && nextState.groups == nil && nextState.policy == nil {
      if hostOwn.removeValue(forKey: hostId) != nil { changed() }
      return
    }
    hostOwn[hostId] = nextState
    for entry in filtered {
      let prev = ownRelays[entry.url]
      ownRelays[entry.url] = OwnRelayEndpoint(
        url: entry.url,
        pin: entry.pin ?? prev?.pin,
        id: entry.id ?? prev?.id,
        name: entry.name ?? prev?.name)
    }
    if previous != nextState { changed() }
    if !filtered.isEmpty {
      await measureOwn(filtered.map(\.endpoint))
    }
  }

  /// Cloud relay pool tier (`official`, `community`, or `main`) for a cloud relay origin.
  public func cloudRelayGroup(for origin: String) -> RelayPoolTier {
    let normalized = Relay.origin(of: origin) ?? origin
    let normalizedMain = Relay.origin(of: main) ?? main
    if normalized == normalizedMain { return .main }
    if let verified = verifiedRegion(origin: normalized) {
      return verified.effectiveGroup
    }
    return .community
  }

  /// Whether the host last reported an active control connection to the given own relay origin
  /// (`nil` when unreported).
  public func isOwnRelayConnected(hostId: String, origin: String) -> Bool? {
    let normalized = Relay.origin(of: origin) ?? origin
    return hostOwn[hostId]?.entries.first(where: { $0.url == normalized })?.connected
  }

  /// Effective active own relay endpoints for `hostId`, anchored to `hostRelay`'s configured own
  /// endpoints and enriched with any live display metadata reported via `relay.own`.
  public func effectiveOwnEndpoints(for hostId: String, hostRelay: HostRelay) -> [OwnRelayEndpoint] {
    let knownOfficial = officialOrigins()
    let configured = hostRelay.ownEndpoints(main: main, officialOrigins: knownOfficial)
    guard !configured.isEmpty, let live = hostOwn[hostId], !live.entries.isEmpty else {
      return configured
    }
    let liveByUrl = Dictionary(live.entries.map { ($0.url, $0.endpoint) }, uniquingKeysWith: { _, last in last })
    return configured.map { ep in
      guard let liveEp = liveByUrl[ep.url] else { return ep }
      return OwnRelayEndpoint(
        url: ep.url,
        pin: ep.pin ?? liveEp.pin,
        id: ep.id ?? liveEp.id,
        name: ep.name ?? liveEp.name)
    }
  }

  /// Resolves the effective routing policy (`mode` and priority slot `order`) for a host by
  /// combining its host-declared policy with the client's per-host `routePreference` override.
  public func resolveEffectivePolicy(
    for hostId: String,
    hostRelay: HostRelay,
    routePreference: RelayRoutePreference
  ) -> EffectiveRelayPolicy {
    if let plan = workspacePlan(hostRelay, routePreference) {
      return plan.effectivePolicy
    }
    let live = hostOwn[hostId]
    let hostPolicy = live?.policy ?? hostRelay.policy
    let activeGroups = live?.groups ?? hostRelay.groups
    let owns = effectiveOwnEndpoints(for: hostId, hostRelay: hostRelay)
    let knownOfficial = officialOrigins()
    let hasCloud =
      !hostRelay.isOwn(main: main, officialOrigins: knownOfficial)
      || !(activeGroups?.isEmpty ?? true)

    func defaultOrder() -> [String] {
      var slots: [String] = []
      func appendUnique(_ slot: String) {
        if !slots.contains(slot) { slots.append(slot) }
      }
      if let declared = hostPolicy?.order {
        for slot in declared where Relay.isPolicySlot(slot) { appendUnique(slot) }
      }
      if let activeGroups {
        if activeGroups.contains(.official) { appendUnique("official") }
        if activeGroups.contains(.community) { appendUnique("community") }
      } else if hasCloud {
        appendUnique("official")
        appendUnique("community")
      }
      for ep in owns {
        appendUnique("own:\(ep.url)")
      }
      return slots
    }

    let base = defaultOrder()
    switch routePreference {
    case .auto:
      return EffectiveRelayPolicy(mode: .auto, order: base, hasHostPolicy: false)
    case .preferOfficial:
      return EffectiveRelayPolicy(
        mode: .priority,
        order: ["official"] + base.filter { $0 != "official" },
        hasHostPolicy: true)
    case .preferCommunity:
      return EffectiveRelayPolicy(
        mode: .priority,
        order: ["community"] + base.filter { $0 != "community" },
        hasHostPolicy: true)
    case .preferOwn(let origin):
      let normalized = Relay.origin(of: origin) ?? origin
      let slot = "own:\(normalized)"
      return EffectiveRelayPolicy(
        mode: .priority,
        order: [slot] + base.filter { $0 != slot },
        hasHostPolicy: true)
    case .own:
      let ownSlots = base.filter { $0.hasPrefix("own:") }
      let rest = base.filter { !$0.hasPrefix("own:") }
      return EffectiveRelayPolicy(mode: .priority, order: ownSlots + rest, hasHostPolicy: true)
    case .official:
      let cloudSlots = base.filter { $0 == "official" || $0 == "community" }
      let rest = base.filter { $0 != "official" && $0 != "community" }
      return EffectiveRelayPolicy(mode: .priority, order: cloudSlots + rest, hasHostPolicy: true)
    case .follow:
      if let hostPolicy {
        return EffectiveRelayPolicy(mode: hostPolicy.mode, order: base, hasHostPolicy: true)
      }
      return EffectiveRelayPolicy(mode: .auto, order: base, hasHostPolicy: false)
    }
  }

  /// 0-based priority tier index of `origin` under the host's effective policy, or `nil` when in `.auto` mode.
  public func relayTier(
    for origin: String,
    hostId: String,
    hostRelay: HostRelay,
    routePreference: RelayRoutePreference
  ) -> Int? {
    if let plan = workspacePlan(hostRelay, routePreference) {
      return plan.endpoints.first { $0.origin == origin }?.tier
    }
    let effective = resolveEffectivePolicy(for: hostId, hostRelay: hostRelay, routePreference: routePreference)
    guard effective.mode == .priority else { return nil }
    let normalized = Relay.origin(of: origin) ?? origin
    let isOwn = !isOfficialOrigin(normalized)
    return slotTierIndex(origin: normalized, isOwn: isOwn, order: effective.order)
  }

  private func slotTierIndex(origin: String, isOwn: Bool, order: [String]) -> Int {
    if isOwn {
      return order.firstIndex(of: "own:\(origin)") ?? order.count
    }
    let group = cloudRelayGroup(for: origin)
    if group == .official {
      return order.firstIndex(of: "official") ?? order.count
    }
    return order.firstIndex(of: "community") ?? order.count
  }

  /// Official relay endpoints to query for account discovery (`GET /v1/hosts`): active verified
  /// regions (including SPKI-pinned bare-IP nodes when a relay token is held) plus `main`, ordered
  /// fastest-first so `AccountPairing` dials the fastest discovered node first.
  public func discoveryEndpoints() -> [RelayEndpoint] {
    var endpoints: [RelayEndpoint] = []
    let allowRegions = hasRelayToken || (features != nil && !features!.contains(Relay.relayTokensFeature))
    if allowRegions {
      for region in activeRegionsOrdered() {
        // Never send an account access token to a bare-IP pinned node without a relay token.
        if region.pin != nil && !hasRelayToken { continue }
        if !endpoints.contains(where: { $0.origin == region.origin }) {
          endpoints.append(region.endpoint)
        }
      }
    }
    if !endpoints.contains(where: { $0.origin == main }) {
      endpoints.append(RelayEndpoint(origin: main))
    }
    return endpoints
  }

  /// Seeds a host's known active regions from account discovery so an offline host can dial
  /// verified regional endpoints (including pinned bare-IP nodes) immediately on auto-heal wake.
  public func seedDiscoveredHost(_ hostId: String, endpoints: [RelayEndpoint]) {
    guard !endpoints.isEmpty else { return }
    var existing = hosts[hostId] ?? []
    var added = false
    for endpoint in endpoints {
      let origin = Relay.origin(of: endpoint.origin) ?? endpoint.origin
      let verified = verifiedRegion(origin: origin)
      guard let region = verified, region.state == .active else { continue }
      if let pin = endpoint.pin, region.pin != pin { continue }
      if !existing.contains(where: { $0.region.origin == region.origin }) {
        existing.append(HostLegRegion(region: region, hostRtt: nil))
        added = true
      }
    }
    if added {
      hosts[hostId] = existing
      changed()
    }
  }

  // Keep the preference, failback checks and dialing on the same set of authorized endpoints.
  private func workspacePlan(
    _ host: HostRelay, _ route: RelayRoutePreference, includeOfficial: Bool = true, excluding: String? = nil
  ) -> RelayDialPlan? {
    guard main == TuttiWorkspace.origin, host.urls.contains(main) else { return nil }
    let at = now()
    var endpoints: [RelayEndpoint] = []
    var mode: RelayRoutingMode = .auto
    if active, includeOfficial, let relay, relay.expiresAt > at {
      if excluding != main {
        endpoints.append(RelayEndpoint(origin: main, coolingDown: isCoolingDown(main, at: at)))
      }
      for node in relay.workspace where node.hosts[host.id] != nil && node.url != excluding {
        guard !endpoints.contains(where: { $0.origin == node.url }) else { continue }
        var endpoint = RelayEndpoint(
          origin: node.url, penaltyMs: min(500, max(0, node.penaltyMs ?? 0)),
          coolingDown: !node.online || isCoolingDown(node.url, at: at))
        endpoint.workspaceGrant = node
        endpoints.append(endpoint)
      }
      endpoints.sort {
        if $0.coolingDown != $1.coolingDown { return !$0.coolingDown }
        return ($0.workspaceGrant?.priority ?? 50) < ($1.workspaceGrant?.priority ?? 50)
      }
      if route == .follow || route == .official || route == .preferOfficial,
        case .official(let id) = preference,
        let index = endpoints.firstIndex(where: {
          !$0.coolingDown && (id == "main" ? $0.origin == main : $0.workspaceGrant?.regionID == id)
        })
      {
        let preferred = endpoints.remove(at: index)
        endpoints.insert(preferred, at: 0)
        for i in endpoints.indices { endpoints[i].tier = i == 0 ? 0 : 1 }
        mode = .priority
      }
    }
    return RelayDialPlan(
      endpoints: endpoints, mode: mode,
      effectivePolicy: EffectiveRelayPolicy(mode: mode, order: [], hasHostPolicy: false))
  }

  /// Combined relay dial plan (ordered endpoints + effective routing mode) for `hostId`, factoring
  /// in host policy, per-host `routePreference`, global `preference`, cloud relay groups, token
  /// entitlement scopes, composite stability score, failure cooldowns, draining regions, multiple
  /// own relays, and (during pairing) top 3 fastest active verified cloud regions.
  public func rankedPlan(
    for hostId: String,
    hostRelay: HostRelay,
    includeOfficial: Bool,
    excluding: String? = nil,
    routePreference: RelayRoutePreference = .follow,
    forPairing: Bool = false
  ) -> RelayDialPlan {
    if let plan = workspacePlan(hostRelay, routePreference, includeOfficial: includeOfficial, excluding: excluding) {
      return plan
    }
    let at = now()
    let knownOfficial = officialOrigins()
    let live = hostOwn[hostId]
    let activeGroups = live?.groups ?? hostRelay.groups
    let tokenGroups = relay?.relayGroups
    let effective = resolveEffectivePolicy(for: hostId, hostRelay: hostRelay, routePreference: routePreference)

    func cloudGroupPermitted(_ origin: String) -> Bool {
      let pool = cloudRelayGroup(for: origin)
      if let tokenGroups, pool == .official && !tokenGroups.contains(.official) {
        return false
      }
      guard let activeGroups else { return true }
      if activeGroups.isEmpty { return false }
      if pool == .official { return activeGroups.contains(.official) }
      return activeGroups.contains(.community)
    }

    var cloudCandidates: [RelayEndpoint] = []
    let cloudAllowedByGroups = activeGroups == nil || !(activeGroups?.isEmpty ?? true)
    let hostHasCloud =
      !hostRelay.isOwn(main: main, officialOrigins: knownOfficial)
      || (activeGroups != nil && !(activeGroups?.isEmpty ?? true))

    if includeOfficial && cloudAllowedByGroups && hostHasCloud {
      let rankedOfficial = (self.ranked(hostId) ?? []).filter { $0.origin != excluding }
      for region in rankedOfficial where cloudGroupPermitted(region.origin) {
        cloudCandidates.append(region.endpoint)
      }
      if forPairing {
        let allowRegions = hasRelayToken || (features != nil && !features!.contains(Relay.relayTokensFeature))
        if allowRegions {
          let pairingRegions = activeRegionsOrdered(excluding: excluding)
            .filter { ($0.pin == nil || hasRelayToken) && cloudGroupPermitted($0.origin) }
            .prefix(3)
          for region in pairingRegions where !cloudCandidates.contains(where: { $0.origin == region.origin }) {
            cloudCandidates.append(region.endpoint)
          }
        }
      }
      if hasRelayToken {
        for origin in hostRelay.officialURLs(main: main, officialOrigins: knownOfficial)
        where origin != excluding && !Relay.isTrusted(origin, main: main) {
          guard let region = verifiedRegion(origin: origin), region.state == .active, region.pin != nil,
            cloudGroupPermitted(region.origin),
            !cloudCandidates.contains(where: { $0.origin == region.origin })
          else { continue }
          cloudCandidates.append(region.endpoint)
        }
      }
      let named = Relay.relays(for: hostRelay, main: main, last: nil).filter { $0 != excluding }
      for origin in allowed(named)
      where cloudGroupPermitted(origin) && !cloudCandidates.contains(where: { $0.origin == origin }) {
        cloudCandidates.append(
          RelayEndpoint(
            origin: origin,
            penaltyMs: regionPenalty(origin),
            group: cloudRelayGroup(for: origin)))
      }
      // Cold-start safety: if host explicitly advertised only `official` URLs before the local region
      // list was fetched/verified, preserve the host's trusted non-main origins so pairing doesn't strand.
      if cloudCandidates.isEmpty, activeGroups == [.official] {
        let fallbackNamed = hostRelay.urls.filter {
          $0 != excluding && $0 != main && Relay.isTrusted($0, main: main)
        }
        for origin in allowed(fallbackNamed) where !cloudCandidates.contains(where: { $0.origin == origin }) {
          cloudCandidates.append(
            RelayEndpoint(origin: origin, penaltyMs: regionPenalty(origin), group: .official))
        }
      }
    }

    let ownInfos = effectiveOwnEndpoints(for: hostId, hostRelay: hostRelay)
    let ownEndpoints: [RelayEndpoint] = ownInfos.compactMap { info in
      guard info.url != excluding else { return nil }
      return RelayEndpoint(origin: info.url, pin: info.pin, sendsToken: false, group: nil)
    }

    func healthTier(for endpoint: RelayEndpoint) -> Int {
      if endpoint.sendsToken && isDrained(endpoint.origin, at: at) { return 2 }
      if isCoolingDown(endpoint.origin, at: at) { return 1 }
      return 0
    }

    func scores(for endpoint: RelayEndpoint) -> (full: Double?, device: Double?, unknownPenalty: Double) {
      let penalty =
        endpoint.sendsToken
        ? Double(max(0, verifiedRegion(origin: endpoint.origin)?.penaltyMs ?? endpoint.penaltyMs))
        : 0
      let failPenalty = PathTimes.failurePenalty(for: recentFailureCount(endpoint.origin, at: at))
      let device: Int?
      let full: Int?
      if !endpoint.sendsToken {
        device = ownTimes[endpoint.origin]?.rtt
        let pushed = live?.entries.first(where: { $0.url == endpoint.origin })?.hostRtt
        full = device.flatMap { d in pushed.map { d + $0 } }
      } else {
        device = times[endpoint.origin]?.rtt
        let hostLeg = hosts[hostId]?.first(where: { $0.region.origin == endpoint.origin })?.hostRtt
        full = device.flatMap { d in hostLeg.map { d + $0 } }
      }
      let fullScore = full.map { PathTimes.effectiveRtt(Double($0)) + penalty + failPenalty }
      let deviceScore = device.map { PathTimes.effectiveRtt(Double($0)) + penalty + failPenalty }
      return (fullScore, deviceScore, penalty + failPenalty)
    }

    func compareHealthAndScore(
      _ lhs: (endpoint: RelayEndpoint, order: Int),
      _ rhs: (endpoint: RelayEndpoint, order: Int)
    ) -> Bool {
      let leftTier = healthTier(for: lhs.endpoint)
      let rightTier = healthTier(for: rhs.endpoint)
      if leftTier != rightTier { return leftTier < rightTier }
      // While every endpoint in a comparison is cooling down, rotate least-recently-failed first
      // so a region with an unknown host leg (fullScore == nil) is never starved behind failing ones.
      if leftTier == 1 {
        let leftSeq = lastFailureSequence[lhs.endpoint.origin] ?? 0
        let rightSeq = lastFailureSequence[rhs.endpoint.origin] ?? 0
        if leftSeq != rightSeq { return leftSeq < rightSeq }
      }
      let a = scores(for: lhs.endpoint)
      let b = scores(for: rhs.endpoint)
      switch (a.full, b.full) {
      case (let x?, let y?) where x != y: return x < y
      case (nil, _?): return false
      case (_?, nil): return true
      default: break
      }
      switch (a.device, b.device) {
      case (let x?, let y?) where x != y: return x < y
      case (nil, _?): return false
      case (_?, nil): return true
      default: break
      }
      if a.unknownPenalty != b.unknownPenalty { return a.unknownPenalty < b.unknownPenalty }
      return lhs.order < rhs.order
    }

    func promote(_ targetOrigin: String, sendsToken: Bool, in list: [RelayEndpoint]) -> [RelayEndpoint] {
      guard
        let idx = list.firstIndex(where: {
          $0.sendsToken == sendsToken && $0.origin == targetOrigin && healthTier(for: $0) == 0
        })
      else {
        return list
      }
      var prioritized = list
      let chosen = prioritized.remove(at: idx)
      prioritized.insert(chosen, at: 0)
      return prioritized
    }

    // Legacy `routePreference == .official` during background compare (`excluding != nil`) omits own relays.
    let includedOwn: [RelayEndpoint]
    if routePreference == .official && excluding != nil && !cloudCandidates.isEmpty {
      includedOwn = []
    } else {
      includedOwn = ownEndpoints.filter { own in !cloudCandidates.contains(where: { $0.origin == own.origin }) }
    }

    let combined = cloudCandidates + includedOwn
    guard !combined.isEmpty else {
      return RelayDialPlan(endpoints: [], mode: effective.mode, effectivePolicy: effective)
    }

    if effective.mode == .priority {
      let preferredOfficialOrigin: String? =
        if case .official(let targetId) = preference {
          matchingOfficialOrigin(targetId: targetId, in: cloudCandidates)
        } else {
          nil
        }
      let normalizedMain = Relay.origin(of: main) ?? main
      let annotated = combined.enumerated().map {
        idx, endpoint -> (endpoint: RelayEndpoint, slotTier: Int, health: Int, isMain: Bool, order: Int) in
        let slot = slotTierIndex(origin: endpoint.origin, isOwn: !endpoint.sendsToken, order: effective.order)
        let health = healthTier(for: endpoint)
        var tagged = endpoint
        tagged.tier = slot
        tagged.coolingDown = health > 0
        return (tagged, slot, health, endpoint.sendsToken && endpoint.origin == normalizedMain, idx)
      }
      let sorted = annotated.sorted { lhs, rhs in
        if lhs.health != rhs.health { return lhs.health < rhs.health }
        if lhs.slotTier != rhs.slotTier { return lhs.slotTier < rhs.slotTier }
        if let preferredOfficialOrigin, lhs.endpoint.sendsToken, rhs.endpoint.sendsToken {
          if lhs.endpoint.origin == preferredOfficialOrigin && rhs.endpoint.origin != preferredOfficialOrigin {
            return true
          }
          if rhs.endpoint.origin == preferredOfficialOrigin && lhs.endpoint.origin != preferredOfficialOrigin {
            return false
          }
        }
        if lhs.endpoint.sendsToken && rhs.endpoint.sendsToken && lhs.isMain != rhs.isMain {
          return !lhs.isMain
        }
        return compareHealthAndScore((lhs.endpoint, lhs.order), (rhs.endpoint, rhs.order))
      }
      return RelayDialPlan(endpoints: sorted.map(\.endpoint), mode: .priority, effectivePolicy: effective)
    }

    // Auto mode: composite RTT + stability score across all cloud and own relays, honoring global preference.
    let orderedAuto = combined.enumerated()
      .sorted { compareHealthAndScore(($0.element, $0.offset), ($1.element, $1.offset)) }
      .map { entry -> RelayEndpoint in
        var tagged = entry.element
        tagged.coolingDown = healthTier(for: tagged) > 0
        return tagged
      }
    guard orderedAuto.count > 1 else {
      return RelayDialPlan(endpoints: orderedAuto, mode: .auto, effectivePolicy: effective)
    }
    let finalized: [RelayEndpoint]
    switch preference {
    case .automatic:
      finalized = orderedAuto
    case .own(let targetOrigin):
      finalized = promote(targetOrigin, sendsToken: false, in: orderedAuto)
    case .official(let targetId):
      if let matched = matchingOfficialOrigin(targetId: targetId, in: orderedAuto) {
        finalized = promote(matched, sendsToken: true, in: orderedAuto)
      } else {
        finalized = orderedAuto
      }
    }
    return RelayDialPlan(endpoints: finalized, mode: .auto, effectivePolicy: effective)
  }

  /// Combined relay endpoints to try for `hostId` in priority order, factoring in host policy,
  /// per-host `routePreference`, global `preference`, composite stability score, failure cooldowns,
  /// draining regions, own-relay availability, and (during pairing) top 3 fastest active verified
  /// cloud regions.
  public func rankedEndpoints(
    for hostId: String,
    hostRelay: HostRelay,
    includeOfficial: Bool,
    excluding: String? = nil,
    routePreference: RelayRoutePreference = .follow,
    forPairing: Bool = false
  ) -> [RelayEndpoint] {
    rankedPlan(
      for: hostId,
      hostRelay: hostRelay,
      includeOfficial: includeOfficial,
      excluding: excluding,
      routePreference: routePreference,
      forPairing: forPairing
    ).endpoints
  }

  /// Relay endpoints permitted for a binary Data Lane (`policy`), preserving the host's effective
  /// routing order and mode. Under `.noCommunity` (Remote Desktop), ONLY self-hosted own relays
  /// and paid Official Relay (Pro) endpoints are returned; Community Sponsored Pool and main relay
  /// endpoints are strictly excluded.
  public func dataLaneRelayEndpoints(
    for hostId: String,
    hostRelay: HostRelay,
    includeOfficial: Bool,
    policy: DataLaneRelayPolicy,
    routePreference: RelayRoutePreference = .follow
  ) -> (endpoints: [RelayEndpoint], mode: RelayRoutingMode) {
    let plan = rankedPlan(
      for: hostId,
      hostRelay: hostRelay,
      includeOfficial: policy != .noOfficial && includeOfficial,
      excluding: nil,
      routePreference: routePreference,
      forPairing: false)
    let normalizedMain = Relay.origin(of: main) ?? main
    let filtered = plan.endpoints.filter { endpoint in
      if !endpoint.sendsToken { return true }
      switch policy {
      case .any:
        return true
      case .noMain:
        return endpoint.group != .main && endpoint.origin != normalizedMain
      case .noCommunity:
        return endpoint.group == .official && endpoint.origin != normalizedMain
      case .noOfficial:
        return false
      }
    }
    return (filtered, plan.mode)
  }

  /// Resolves the preferred relay origin scoped to a specific host, returning `nil` whenever the
  /// active global or per-host preference does not match a healthy available route on THAT host,
  /// or when following a host's explicit priority policy (which uses tiered priority failover +
  /// 60s failback instead of single-URL locking).
  public func preferredOrigin(
    for hostId: String,
    hostRelay: HostRelay?,
    includeOfficial: Bool,
    routePreference: RelayRoutePreference = .follow
  ) -> String? {
    guard let hostRelay else { return nil }
    if let plan = workspacePlan(hostRelay, routePreference, includeOfficial: includeOfficial) {
      return plan.mode == .priority ? plan.endpoints.first?.origin : nil
    }
    let at = now()
    let effective = resolveEffectivePolicy(for: hostId, hostRelay: hostRelay, routePreference: routePreference)
    if routePreference == .follow && effective.hasHostPolicy && effective.mode == .priority {
      return nil
    }
    let owns = effectiveOwnEndpoints(for: hostId, hostRelay: hostRelay)
    if case .preferOwn(let targetOrigin) = routePreference {
      let normalized = Relay.origin(of: targetOrigin) ?? targetOrigin
      guard owns.contains(where: { $0.url == normalized }) else { return nil }
      return isCoolingDown(normalized, at: at) ? nil : normalized
    }
    if routePreference == .own {
      guard let ownOrigin = owns.first?.url else { return nil }
      return isCoolingDown(ownOrigin, at: at) ? nil : ownOrigin
    }

    let endpoints = rankedEndpoints(
      for: hostId, hostRelay: hostRelay, includeOfficial: includeOfficial, routePreference: routePreference)
    guard !endpoints.isEmpty else { return nil }

    let resolved: (origin: String, sendsToken: Bool)?
    switch routePreference {
    case .preferOfficial:
      resolved = endpoints.first(where: { $0.sendsToken && $0.group == .official }).map { ($0.origin, true) }
    case .preferCommunity:
      resolved = endpoints.first(where: { $0.sendsToken && $0.group != .official }).map { ($0.origin, true) }
    case .official:
      if case .official(let targetId) = preference,
        let matched = matchingOfficialOrigin(targetId: targetId, in: endpoints)
      {
        resolved = (matched, true)
      } else {
        resolved = nil
      }
    case .follow, .auto:
      switch preference {
      case .automatic:
        resolved = nil
      case .own(let targetOrigin):
        resolved = endpoints.first(where: { !$0.sendsToken && $0.origin == targetOrigin }).map { ($0.origin, false) }
      case .official(let targetId):
        resolved = matchingOfficialOrigin(targetId: targetId, in: endpoints).map { ($0, true) }
      }
    case .own, .preferOwn:
      resolved = nil
    }
    guard let resolved else { return nil }
    if resolved.sendsToken && isDrained(resolved.origin, at: at) { return nil }
    if isCoolingDown(resolved.origin, at: at) { return nil }
    return resolved.origin
  }

  private func matchingOfficialOrigin(targetId: String, in endpoints: [RelayEndpoint]) -> String? {
    if targetId == "main" {
      return endpoints.first(where: { $0.sendsToken && $0.origin == main })?.origin
    }
    if let targetOrigin = officialOrigin(forId: targetId),
      let matched = endpoints.first(where: { $0.sendsToken && $0.origin == targetOrigin })
    {
      return matched.origin
    }
    return endpoints.first(where: {
      $0.sendsToken && Relay.region(of: $0.origin, main: main) == targetId
    })?.origin
  }

  /// Resolves a region id (`"main"` or region id) to its official relay origin when known,
  /// preferring the highest verified serial (and this device's own list on ties).
  public func officialOrigin(forId id: String) -> String? {
    if id == "main" { return main }
    let bestKnown = known.values
      .filter { $0.region.id == id }
      .max { lhs, rhs in
        if lhs.serial != rhs.serial { return lhs.serial < rhs.serial }
        return lhs.region.origin < rhs.region.origin
      }
    if let list, let listed = list.region(id: id) {
      if let bestKnown, bestKnown.serial > list.serial {
        return bestKnown.region.origin
      }
      return listed.origin
    }
    return bestKnown?.region.origin
  }

  /// Whether `reach` satisfies the user's explicit node selection (`false` under automatic mode).
  public func matchesPreference(_ reach: HostReach, hostRelay: HostRelay?) -> Bool {
    guard case .relay(let origin, _, _, let isOwn) = reach else { return false }
    if let hostRelay, let plan = workspacePlan(hostRelay, .follow) {
      return plan.mode == .priority && plan.endpoints.first?.origin == origin
    }
    switch preference {
    case .automatic:
      return false
    case .own(let targetOrigin):
      return isOwn && origin == targetOrigin
        && (hostRelay?.ownEndpoints(main: main, officialOrigins: officialOrigins()).contains { $0.url == targetOrigin }
          ?? false)
    case .official(let targetId):
      guard !isOwn else { return false }
      if targetId == "main" { return origin == main }
      if known[origin]?.region.id == targetId || list?.region(id: targetId)?.origin == origin { return true }
      return Relay.region(of: origin, main: main) == targetId
    }
  }

  /// What this device tells a host, `relay.prefer`: its fastest healthy regions by
  /// `effectiveRtt(deviceRtt) + penaltyMs`, excluding regions in 15-minute repeated-failure
  /// cooldown unless all active regions are cooling down; only with a relay token.
  public func preferMessage() -> JSONValue? {
    guard hasRelayToken, let list, let signed = saved.signed else { return nil }
    let at = now()
    let cooling: (ListedRegion) -> Bool = { region in
      self.isRepeatedFailureCoolingDown(region.origin, at: at)
    }
    var selected = RelayRegions.fastest(list, deviceRtt: { times[$0.origin]?.rtt }, isCoolingDown: cooling)
    if case .official(let preferredId) = preference {
      if preferredId == "main" {
        // Hosts are always connected to main, so never waste a regional slot on "main".
        let mainId = list.region(origin: main)?.id ?? "main"
        let nonMain = RegionList(
          serial: list.serial,
          regions: list.regions.filter { $0.id != mainId && $0.origin != main })
        selected = RelayRegions.fastest(nonMain, deviceRtt: { times[$0.origin]?.rtt }, isCoolingDown: cooling)
      } else if let target = list.region(id: preferredId), target.state == .active,
        !isRepeatedFailureCoolingDown(target.origin, at: at)
      {
        selected = [target.id] + selected.filter { $0 != target.id }
        if selected.count > RelayRegions.preferred {
          selected = Array(selected.prefix(RelayRegions.preferred))
        }
      }
    }
    return selected.isEmpty ? nil : RelayRegions.preferMessage(selected, list: signed)
  }

  /// Records an unexpected connection drop or dial/probe failure on `origin`, activating the
  /// 90-second single-drop cooldown and (after >= 2 failures within 10 minutes) the 15-minute
  /// repeated-failure cooldown. Notifies watchers when an official region enters repeated-failure
  /// cooldown or changes `preferMessage()`.
  public func failed(origin: String) {
    let normalized = Relay.origin(of: origin) ?? origin
    let at = now()
    let official = isOfficialOrigin(normalized)
    let wasRepeated = official ? isRepeatedFailureCoolingDown(normalized, at: at) : false
    let preferBefore = official ? preferMessage() : nil
    if let until = regionRepeatedCooldownUntil[normalized], at >= until {
      regionRepeatedCooldownUntil[normalized] = nil
    }
    var kept = retainedFailures(normalized, at: at)
    kept.append(at)
    regionFailures[normalized] = kept
    failureSequenceCounter += 1
    lastFailureSequence[normalized] = failureSequenceCounter
    let inWindow = kept.reduce(0) { count, recorded in
      let age = at.timeIntervalSince(recorded)
      return count + (age >= 0 && age <= Self.failureWindowSeconds ? 1 : 0)
    }
    if inWindow >= 2 {
      let until = at.addingTimeInterval(Self.repeatedFailureCooldownSeconds)
      if let existing = regionRepeatedCooldownUntil[normalized] {
        regionRepeatedCooldownUntil[normalized] = max(existing, until)
      } else {
        regionRepeatedCooldownUntil[normalized] = until
      }
    }
    if official {
      let nowRepeated = isRepeatedFailureCoolingDown(normalized, at: at)
      let preferAfter = preferMessage()
      if (!wasRepeated && nowRepeated) || preferBefore != preferAfter {
        changed()
      }
    }
  }

  /// Number of failures recorded for `origin` within the 10-minute failure window.
  public func recentFailureCount(_ origin: String) -> Int {
    recentFailureCount(origin, at: now())
  }

  /// Whether `origin` is currently in 90-second single-drop or 15-minute repeated-failure cooldown.
  public func isCoolingDown(_ origin: String) -> Bool {
    isCoolingDown(origin, at: now())
  }

  /// Whether `origin` is currently in 15-minute repeated-failure cooldown.
  public func isRepeatedFailureCoolingDown(_ origin: String) -> Bool {
    isRepeatedFailureCoolingDown(origin, at: now())
  }

  /// Whether `origin` is currently marked as draining.
  public func isDrained(_ origin: String) -> Bool {
    isDrained(origin, at: now())
  }

  /// Server-reported load penalty in milliseconds for an official region from the newest verified
  /// signed list, or 0 for own/unknown relays.
  public func regionPenalty(_ origin: String) -> Int {
    let normalized = Relay.origin(of: origin) ?? origin
    guard isOfficialOrigin(normalized) else { return 0 }
    return verifiedRegion(origin: normalized)?.penaltyMs ?? 0
  }

  /// Verified server-reported load penalties in milliseconds keyed by normalized official origin.
  public func regionPenalties() -> [String: Int] {
    var penalties: [String: Int] = [:]
    for origin in officialOrigins() {
      let penalty = verifiedRegion(origin: origin)?.penaltyMs ?? 0
      if penalty > 0 { penalties[origin] = penalty }
    }
    return penalties
  }

  private func retainedFailures(_ origin: String, at: Date) -> [Date] {
    let normalized = Relay.origin(of: origin) ?? origin
    guard let existing = regionFailures[normalized], !existing.isEmpty else { return [] }
    return existing.filter { recorded in
      let age = at.timeIntervalSince(recorded)
      return age >= 0 && age <= Self.repeatedFailureCooldownSeconds
    }
  }

  private func recentFailureCount(_ origin: String, at: Date) -> Int {
    retainedFailures(origin, at: at).reduce(0) { count, recorded in
      let age = at.timeIntervalSince(recorded)
      return count + (age >= 0 && age <= Self.failureWindowSeconds ? 1 : 0)
    }
  }

  private func isRepeatedFailureCoolingDown(_ origin: String, at: Date) -> Bool {
    let normalized = Relay.origin(of: origin) ?? origin
    guard let until = regionRepeatedCooldownUntil[normalized] else { return false }
    return at < until
  }

  private func isCoolingDown(_ origin: String, at: Date) -> Bool {
    if isRepeatedFailureCoolingDown(origin, at: at) { return true }
    guard let last = retainedFailures(origin, at: at).last else { return false }
    let age = at.timeIntervalSince(last)
    return age >= 0 && age < Self.recentDropCooldownSeconds
  }

  private func isDrained(_ origin: String, at: Date) -> Bool {
    let normalized = Relay.origin(of: origin) ?? origin
    return (drainedUntil[normalized] ?? .distantPast) > at
  }

  /// Signed STUN servers from the verified region list (`host:port` / `[ipv6]:port`; ZERO TURN).
  /// Returns empty while official relay use is inactive (local mode or signed out).
  public func stunServers() -> [String] {
    if main == TuttiWorkspace.origin { return active ? ["stun:stun.cloudflare.com:3478"] : [] }
    guard active else { return [] }
    if let list, !list.stun.isEmpty {
      return list.stun
    }
    for item in verifiedForwarded where !item.list.stun.isEmpty {
      return item.list.stun
    }
    return []
  }

  /// Records one anonymous P2P NAT traversal outcome for the daily relay report.
  /// Ignored while official relay use is inactive (local mode or relay disabled).
  public func recordP2pPunch(opened: Bool, reason: P2pFailureReason? = nil) {
    guard active else { return }
    saved.stats.punched(opened: opened, reason: reason, at: now())
    save()
  }

  /// A relay's try ended: counted for the day, and one not reached records failure cooldown and
  /// triggers a region list refresh.
  public func dialed(_ origin: String, _ attempt: RelayAttempt) {
    switch attempt {
    case .answered: return
    case .joined: count(origin) { $0.connected($1, ok: true, at: $2) }
    case .unreachable:
      count(origin) { $0.connected($1, ok: false, at: $2) }
      failed(origin: origin)
      failed()
    }
  }

  /// The relay a connection went through says its region drains: it is tried last for a while.
  public func drained(_ origin: String) {
    let normalized = Relay.origin(of: origin) ?? origin
    drainedUntil[normalized] = now().addingTimeInterval(timing.drained)
    failed()
  }

  /// Verified region entry for `origin` (including `main`), preferring the highest serial.
  private func verifiedRegion(origin: String) -> ListedRegion? {
    let normalized = Relay.origin(of: origin) ?? origin
    if let knownEntry = known[normalized] {
      if let list, let listed = list.region(origin: normalized), list.serial >= knownEntry.serial {
        return listed
      }
      return knownEntry.region
    }
    return list?.region(origin: normalized)
  }

  /// Returns verified metadata for a non-main official region origin, or `nil` for the main relay
  /// or an origin not yet seen in any verified signed list.
  public func regionInfo(_ origin: String) -> ListedRegion? {
    let normalized = Relay.origin(of: origin) ?? origin
    let normalizedMain = Relay.origin(of: main) ?? main
    guard normalized != normalizedMain else { return nil }
    return verifiedRegion(origin: normalized)
  }

  /// Returns all verified official relay origins currently known to this service, including `main`.
  public func officialOrigins() -> Set<String> {
    var origins: Set<String> = [Relay.origin(of: main) ?? main]
    for origin in known.keys {
      origins.insert(origin)
    }
    if let list {
      for region in list.regions {
        origins.insert(region.origin)
      }
    }
    return origins
  }

  /// Whether `origin` is a verified official Kettu relay (under `main`'s trusted domain or listed
  /// in a verified signed region list).
  public func isOfficialOrigin(_ origin: String) -> Bool {
    let normalized = Relay.origin(of: origin) ?? origin
    if Relay.isTrusted(normalized, main: main) { return true }
    return officialOrigins().contains(normalized)
  }

  /// The name of a region by its origin, from the lists; nil for the main relay or one unlisted.
  public func name(_ origin: String) -> String? {
    regionInfo(origin)?.name
  }

  public var snapshot: Snapshot {
    var snapshot = Snapshot()
    snapshot.regions = (list?.regions ?? []).filter { $0.state == .active }
    snapshot.serial = list?.serial
    snapshot.preference = preference
    for (origin, time) in times { if let rtt = time.rtt { snapshot.roundTrips[origin] = rtt } }
    for (origin, time) in ownTimes { if let rtt = time.rtt { snapshot.ownRoundTrips[origin] = rtt } }
    snapshot.officialOrigins = officialOrigins()
    snapshot.relayTokenGroups = relay?.relayGroups
    for (origin, endpoint) in ownRelays {
      if let name = endpoint.name, !name.isEmpty {
        snapshot.ownNames[origin] = name
      }
    }

    let normalizedMain = Relay.origin(of: main) ?? main
    snapshot.groupsByOrigin[normalizedMain] = .main
    var idSerial: [String: Int] = [:]
    var originSerial: [String: Int] = [:]

    func apply(_ region: ListedRegion, serial: Int) {
      let origin = region.origin
      if (idSerial[region.id] ?? Int.min) <= serial {
        snapshot.originsById[region.id] = origin
        idSerial[region.id] = serial
      }
      if (originSerial[origin] ?? Int.min) <= serial {
        snapshot.idsByOrigin[origin] = region.id
        originSerial[origin] = serial
        snapshot.groupsByOrigin[origin] = origin == normalizedMain ? .main : region.effectiveGroup
        if origin != normalizedMain {
          snapshot.names[origin] = region.name
          if !region.names.isEmpty {
            snapshot.localizedNames[origin] = region.names
          } else {
            snapshot.localizedNames.removeValue(forKey: origin)
          }
        }
      }
    }

    let orderedKnown = known.values.sorted { lhs, rhs in
      if lhs.serial != rhs.serial { return lhs.serial < rhs.serial }
      return lhs.region.origin < rhs.region.origin
    }
    for entry in orderedKnown {
      apply(entry.region, serial: entry.serial)
    }
    if let list {
      for region in list.regions {
        apply(region, serial: list.serial)
      }
    }
    if main == TuttiWorkspace.origin, active, let relay, relay.expiresAt > now() {
      for node in relay.workspace where !node.hosts.isEmpty {
        guard let id = node.regionID, snapshot.idsByOrigin[node.url] == nil, snapshot.originsById[id] == nil else {
          continue
        }
        snapshot.workspaceOrigins.append(node.url)
        snapshot.idsByOrigin[node.url] = id
        snapshot.originsById[id] = node.url
        snapshot.groupsByOrigin[node.url] = .official
        snapshot.names[node.url] = node.name
      }
    }
    return snapshot
  }

  /// Probes due owner-hosted relay endpoints in the foreground without touching official stats.
  private func measureOwn(_ endpoints: [OwnRelayEndpoint], all: Bool = false) async {
    guard foreground else { return }
    let at = now()
    let due = endpoints.filter { endpoint in
      let origin = Relay.origin(of: endpoint.url) ?? endpoint.url
      guard !measuringOwn.contains(origin) else { return false }
      guard let last = ownTimes[origin], !all else { return true }
      let cooldown = last.rtt == nil ? timing.retryMeasure : timing.measureEvery
      return at.timeIntervalSince(last.at) >= cooldown
    }
    guard !due.isEmpty else { return }
    for endpoint in due {
      measuringOwn.insert(Relay.origin(of: endpoint.url) ?? endpoint.url)
    }
    let ping = ping
    let results = await withTaskGroup(of: (String, Int?).self) { group in
      for endpoint in due {
        let origin = Relay.origin(of: endpoint.url) ?? endpoint.url
        let target = RelayEndpoint(origin: origin, pin: endpoint.pin, sendsToken: false)
        group.addTask { (origin, await ping(target)) }
      }
      var pairs: [(String, Int?)] = []
      for await result in group { pairs.append(result) }
      return pairs
    }
    var differs = false
    for (origin, rtt) in results {
      measuringOwn.remove(origin)
      if ownTimes[origin]?.rtt != rtt { differs = true }
      ownTimes[origin] = (rtt, now())
    }
    if differs { changed() }
  }

  // MARK: Timing

  /// The regions of this device's list worth timing: active and probe.
  private var ownRegions: [ListedRegion] { list?.regions ?? [] }

  /// Times the regions not timed within the last few hours, or all of them with `all`, as for a
  /// new list, four at a time; only in the foreground.
  private func measure(_ regions: [ListedRegion], all: Bool = false) async {
    guard active, foreground else { return }
    let at = now()
    let due = regions.filter { region in
      guard !measuring.contains(region.origin) else { return false }
      guard let last = times[region.origin], !all else { return true }
      let cooldown = last.rtt == nil ? timing.retryMeasure : timing.measureEvery
      return at.timeIntervalSince(last.at) >= cooldown
    }
    guard !due.isEmpty else { return }
    for region in due { measuring.insert(region.origin) }
    let ping = ping
    let results = await withTaskGroup(of: (ListedRegion, Int?).self) { group in
      var results: [(ListedRegion, Int?)] = []
      var next = 0
      for _ in 0..<min(4, due.count) {
        let region = due[next]
        next += 1
        group.addTask { (region, await ping(region.endpoint)) }
      }
      while let result = await group.next() {
        results.append(result)
        if next < due.count {
          let region = due[next]
          next += 1
          group.addTask { (region, await ping(region.endpoint)) }
        }
      }
      return results
    }
    var differs = false
    for (region, rtt) in results {
      measuring.remove(region.origin)
      if times[region.origin]?.rtt != rtt { differs = true }
      times[region.origin] = (rtt, now())
      if let rtt {
        count(region.origin) { $0.sample($1, rtt: rtt, at: $2) }
      }
    }
    if differs { changed() }
  }

  // MARK: The report

  /// Sends the day before's report, once a day, to a main relay that takes it, with the relay token.
  private func report() async {
    guard active, features?.contains(Relay.reportsFeature) == true, let token = await relayTokenNow(),
      let body = saved.stats.due(at: now()), let day = body["day"]?.stringValue,
      let url = URL(string: main + Relay.reportsPath)
    else { return }
    save()
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
    request.httpMethod = "POST"
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try? JSONEncoder().encode(body)
    do {
      let (_, response) = try await fetchEndpoint(RelayEndpoint(origin: main), request)
      let status = response.statusCode
      // A report the relay will never take is not sent again; it tries again tomorrow.
      if status < 500 && status != 401 && status != 429 {
        saved.stats.sent(day, at: now())
        save()
      }
      if status >= 300 { Logger.remote.warning("The relay took no round trip report: it answered \(status)") }
    } catch {
      Logger.remote.warning("Cannot send the round trip report: \(error.localizedDescription)")
    }
  }

  /// Counts for the day under the region's id; a region this device knows nothing of is not.
  private func count(_ origin: String, _ change: (inout RelayStats, String, Date) -> Void) {
    guard let id = origin == main ? (known[origin]?.region.id ?? "main") : known[origin]?.region.id else { return }
    change(&saved.stats, id, now())
    save()
  }

  private func save() {
    guard let file else { return }
    do {
      try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try JSONEncoder().encode(saved).write(
        to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    } catch {
      Logger.remote.error("Could not keep the relay regions: \(error.localizedDescription)")
    }
  }

  private struct RegionsError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
  }

  // MARK: The network

  private static let session: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.urlCache = nil
    configuration.waitsForConnectivity = false
    return URLSession(configuration: configuration)
  }()

  private static let urlSession: Fetch = { request in
    let (data, response) = try await session.data(for: request)
    guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
    return (data, http)
  }

  /// One connection to the region, through its pin when it has one: the first request opens it,
  /// the second's round trip is the time.
  private static let timePing: Ping = { endpoint in
    // 带 SPKI 指纹的裸 IP 节点通过 Network.framework 直连测速，绕过 iOS ATS 对公网 IP 自签证书的拦截。
    if let pin = endpoint.pin {
      return await RelayPin.ping(origin: endpoint.origin, pin: pin)
    }
    guard let url = URL(string: endpoint.origin + Relay.pingPath) else { return nil }
    let configuration = URLSessionConfiguration.ephemeral
    configuration.urlCache = nil
    configuration.waitsForConnectivity = false
    configuration.httpMaximumConnectionsPerHost = 1
    let session = URLSession(configuration: configuration)
    defer { session.finishTasksAndInvalidate() }
    let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
    func once() async -> Bool {
      guard let (_, response) = try? await session.data(for: request) else { return false }
      return (200..<300).contains((response as? HTTPURLResponse)?.statusCode ?? 0)
    }
    guard await once() else { return nil }
    let clock = ContinuousClock()
    let start = clock.now
    guard await once() else { return nil }
    return Int(((clock.now - start) / .milliseconds(1)).rounded())
  }
}
