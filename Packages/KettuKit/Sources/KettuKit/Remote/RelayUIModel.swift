import Foundation

/// Pure view-model helpers for multi-relay combination settings, route previews, host detail
/// failover indicators, and Remote Desktop QoS path summaries.
public enum RelayUIModel {
  /// Default priority order across cloud relay tiers.
  public static let defaultRelayOrder: [String] = ["official", "community"]

  /// Why a cloud relay slot is locked in Host Remote Access settings.
  public enum LockReason: Hashable, Sendable {
    case localMode
    case signedOut
    case proRequired
  }

  /// Visual connection state for one row in the host Relay Combination list.
  public enum EntryState: Hashable, Sendable {
    case connected
    case connecting
    case failed
    case off
    case locked
  }

  /// Kind of relay tier in a combination chain.
  public enum SlotKind: Hashable, Sendable {
    case official
    case community
    case own
  }

  /// One row in the host's unified Relay Combination & Failover list.
  public struct ChainEntry: Hashable, Sendable, Identifiable {
    public var id: String { slot }
    /// Canonical host settings slot (`"official"`, `"community"`, or `"own:<id>"`).
    public var slot: String
    public var kind: SlotKind
    public var enabled: Bool
    public var lockedReason: LockReason?
    public var canToggle: Bool
    /// 1-based priority rank when enabled and `mode == .priority`; nil otherwise.
    public var rank: Int?
    public var state: EntryState
    public var bestRtt: Int?
    public var regionCount: Int
    public var error: String?
    public var ownConfig: HostSettings.OwnRelayConfig?
    public var ownReport: OwnRelayReport?

    public init(
      slot: String,
      kind: SlotKind,
      enabled: Bool,
      lockedReason: LockReason? = nil,
      canToggle: Bool = true,
      rank: Int? = nil,
      state: EntryState = .off,
      bestRtt: Int? = nil,
      regionCount: Int = 0,
      error: String? = nil,
      ownConfig: HostSettings.OwnRelayConfig? = nil,
      ownReport: OwnRelayReport? = nil
    ) {
      self.slot = slot
      self.kind = kind
      self.enabled = enabled
      self.lockedReason = lockedReason
      self.canToggle = canToggle
      self.rank = rank
      self.state = state
      self.bestRtt = bestRtt
      self.regionCount = regionCount
      self.error = error
      self.ownConfig = ownConfig
      self.ownReport = ownReport
    }
  }

  /// One chip in the live Normal / Remote Desktop route preview strip.
  public struct PreviewChip: Hashable, Sendable, Identifiable {
    public var id: String { slot }
    public var slot: String
    public var kind: SlotKind
    /// Optional friendly label for self-hosted relays (nil for official/community slots).
    public var ownLabel: String?

    public init(slot: String, kind: SlotKind, ownLabel: String? = nil) {
      self.slot = slot
      self.kind = kind
      self.ownLabel = ownLabel
    }
  }

  /// Live route preview derived from enabled host relay entries.
  public struct RoutePreview: Hashable, Sendable {
    public var mode: RelayRoutingMode
    public var normalChain: [PreviewChip]
    /// Relays permitted for Remote Desktop after Direct/LAN and P2P (self-hosted & Official Pro ONLY).
    public var rdChain: [PreviewChip]
    /// True when Community Sponsored Pool is enabled for normal traffic but skipped for Remote Desktop.
    public var communitySkippedForRd: Bool

    public var directOnlyRd: Bool { rdChain.isEmpty }

    public init(
      mode: RelayRoutingMode,
      normalChain: [PreviewChip],
      rdChain: [PreviewChip],
      communitySkippedForRd: Bool
    ) {
      self.mode = mode
      self.normalChain = normalChain
      self.rdChain = rdChain
      self.communitySkippedForRd = communitySkippedForRd
    }
  }

  /// One active slot in a remote host's client-side routing chain (used on Host Detail).
  public struct HostChainSlot: Hashable, Sendable, Identifiable {
    public var id: String { slot }
    /// Policy slot (`"official"`, `"community"`, or `"own:<origin>"`).
    public var slot: String
    public var kind: SlotKind
    /// Origin URL for `.own` slots.
    public var origin: String?
    /// Friendly display name for `.own` slots.
    public var ownLabel: String?
    public var pinned: Bool
    /// Client-measured RTT in milliseconds, when known.
    public var rtt: Int?
    /// 1-based rank in priority mode; nil in auto mode.
    public var rank: Int?

    public init(
      slot: String,
      kind: SlotKind,
      origin: String? = nil,
      ownLabel: String? = nil,
      pinned: Bool = false,
      rtt: Int? = nil,
      rank: Int? = nil
    ) {
      self.slot = slot
      self.kind = kind
      self.origin = origin
      self.ownLabel = ownLabel
      self.pinned = pinned
      self.rtt = rtt
      self.rank = rank
    }
  }

  /// Classification of a host's currently active connection route, including failover status.
  public struct HostActiveRoute: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
      case direct(DirectAddress)
      case ownRelay(origin: String, label: String, pinned: Bool)
      case officialRelay(origin: String, region: String?, regionNames: [String: String])
      case communityRelay(origin: String, region: String?, regionNames: [String: String])
      case mainRelay(origin: String)
      case disconnected
    }

    public var kind: Kind
    /// Active policy slot (`"official"`, `"community"`, `"own:<origin>"`), nil when direct or offline.
    public var activeSlot: String?
    /// Whether the connection failed over to a lower-priority tier than `#1` in priority mode.
    public var isFailover: Bool
    /// The `#1` primary slot that is currently bypassed when `isFailover == true`.
    public var primarySlot: HostChainSlot?
    /// Whether this active path is blocked for Remote Desktop (Community Sponsored Pool or main relay).
    public var isBlockedForRd: Bool

    public init(
      kind: Kind,
      activeSlot: String? = nil,
      isFailover: Bool = false,
      primarySlot: HostChainSlot? = nil,
      isBlockedForRd: Bool = false
    ) {
      self.kind = kind
      self.activeSlot = activeSlot
      self.isFailover = isFailover
      self.primarySlot = primarySlot
      self.isBlockedForRd = isBlockedForRd
    }
  }

  // MARK: Host Settings Helpers

  /// Normalizes a host's `relayOrder` so `"official"`, `"community"`, and every `"own:<id>"` for
  /// `ownRelays` appear exactly once in order without duplicates or stale entries.
  public static func normalizeRelayOrder(
    _ order: [String],
    ownRelays: [HostSettings.OwnRelayConfig]
  ) -> [String] {
    let validOwnIds = Set(ownRelays.map(\.id))
    let validSlots = Set(defaultRelayOrder + ownRelays.map { "own:\($0.id)" })
    var out: [String] = []
    for slot in order where validSlots.contains(slot) && !out.contains(slot) {
      out.append(slot)
    }
    for base in defaultRelayOrder where !out.contains(base) {
      out.append(base)
    }
    for own in ownRelays where validOwnIds.contains(own.id) {
      let slot = "own:\(own.id)"
      if !out.contains(slot) { out.append(slot) }
    }
    return out
  }

  /// Builds the ordered list of rows for Host Remote Access Relay Combination settings.
  public static func buildHostChainEntries(
    settings: HostSettings,
    status: RemoteAccessStatus?,
    hasOfficialEntitlement: Bool
  ) -> [ChainEntry] {
    let remote = settings.remote
    let cloudAvailable = settings.cloudEnabled
    let signedOut: Bool = {
      if case .signedOut? = status?.relay { return true }
      if let status, status.account == nil, case .off? = status.relay { return true }
      return false
    }()
    let mode = remote.effectiveRelayMode
    let ownConfigs = remote.effectiveOwnRelays
    let ownById = Dictionary(ownConfigs.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
    let order = normalizeRelayOrder(status?.relayOrder ?? remote.relayOrder ?? [], ownRelays: ownConfigs)

    let reportOwnById: [String: OwnRelayReport] = {
      var map: [String: OwnRelayReport] = [:]
      for report in status?.ownRelays ?? [] {
        if let id = report.id { map[id] = report }
      }
      return map
    }()
    let reportOwnByUrl: [String: OwnRelayReport] = {
      var map: [String: OwnRelayReport] = [:]
      for report in status?.ownRelays ?? [] { map[report.url] = report }
      if let single = status?.ownRelay, map[single.url] == nil { map[single.url] = single }
      return map
    }()

    let allCloudRelays: [RelayRegionStatus] = {
      if case .on(let list)? = status?.relay { return list }
      return []
    }()
    let officialRelays = status?.officialRelays ?? allCloudRelays.filter { $0.effectiveGroup == .official }
    let communityRelays = status?.communityRelays ?? allCloudRelays.filter { $0.effectiveGroup != .official }

    func cloudState(enabled: Bool, locked: LockReason?, relays: [RelayRegionStatus]) -> (EntryState, Int?, String?) {
      if locked != nil { return (.locked, nil, nil) }
      guard enabled else { return (.off, nil, nil) }
      let connected = relays.filter { $0.connection.state == "connected" }
      let bestRtt = connected.compactMap(\.rtt).min() ?? relays.compactMap(\.rtt).min()
      if !connected.isEmpty { return (.connected, bestRtt, nil) }
      if let bad = relays.first(where: {
        $0.connection.state == "refused" || $0.connection.state == "retrying" || $0.connection.state == "conflict"
      }) {
        return (.failed, bestRtt, bad.connection.error)
      }
      if status?.state == "on" { return (.connecting, bestRtt, nil) }
      return (.off, bestRtt, nil)
    }

    var rankCounter = 0
    return order.compactMap { slot -> ChainEntry? in
      if slot == "official" {
        let enabled = status?.officialRelayEnabled ?? remote.isOfficialRelayEnabled
        let locked: LockReason? =
          !cloudAvailable
          ? .localMode : signedOut ? .signedOut : (!hasOfficialEntitlement && !enabled ? .proRequired : nil)
        let effectiveEnabled = locked == nil && enabled
        if mode == .priority && effectiveEnabled { rankCounter += 1 }
        let (state, rtt, err) = cloudState(enabled: effectiveEnabled, locked: locked, relays: officialRelays)
        return ChainEntry(
          slot: slot,
          kind: .official,
          enabled: effectiveEnabled,
          lockedReason: locked,
          canToggle: locked == nil,
          rank: (mode == .priority && effectiveEnabled) ? rankCounter : nil,
          state: state,
          bestRtt: rtt,
          regionCount: officialRelays.count,
          error: err)
      }
      if slot == "community" {
        let enabled = status?.communityRelayEnabled ?? remote.isCommunityRelayEnabled
        let locked: LockReason? = !cloudAvailable ? .localMode : signedOut ? .signedOut : nil
        let effectiveEnabled = locked == nil && enabled
        if mode == .priority && effectiveEnabled { rankCounter += 1 }
        let (state, rtt, err) = cloudState(enabled: effectiveEnabled, locked: locked, relays: communityRelays)
        return ChainEntry(
          slot: slot,
          kind: .community,
          enabled: effectiveEnabled,
          lockedReason: locked,
          canToggle: locked == nil,
          rank: (mode == .priority && effectiveEnabled) ? rankCounter : nil,
          state: state,
          bestRtt: rtt,
          regionCount: communityRelays.count,
          error: err)
      }
      if slot.hasPrefix("own:") {
        let id = String(slot.dropFirst(4))
        guard let cfg = ownById[id] else { return nil }
        let report = reportOwnById[id] ?? reportOwnByUrl[cfg.url]
        let enabled = report?.enabled ?? cfg.enabled
        if mode == .priority && enabled { rankCounter += 1 }
        let state: EntryState
        let err = report?.connection?.error
        if !enabled {
          state = .off
        } else if let conn = report?.connection?.state {
          switch conn {
          case "connected": state = .connected
          case "refused", "retrying", "conflict": state = .failed
          default: state = .connecting
          }
        } else if status?.state == "on" {
          state = report?.rtt != nil ? .connected : .connecting
        } else {
          state = .off
        }
        return ChainEntry(
          slot: slot,
          kind: .own,
          enabled: enabled,
          lockedReason: nil,
          canToggle: true,
          rank: (mode == .priority && enabled) ? rankCounter : nil,
          state: state,
          bestRtt: report?.rtt,
          regionCount: 1,
          error: err,
          ownConfig: cfg,
          ownReport: report)
      }
      return nil
    }
  }

  /// Builds the live Normal and Remote Desktop route preview strips from host combination entries.
  public static func buildRoutePreview(
    entries: [ChainEntry],
    mode: RelayRoutingMode
  ) -> RoutePreview {
    let active = entries.filter(\.enabled)
    let normal = active.map { entry -> PreviewChip in
      let ownLabel: String? =
        if entry.kind == .own {
          entry.ownConfig?.name.flatMap { $0.isEmpty ? nil : $0 }
            ?? entry.ownReport?.name.flatMap { $0.isEmpty ? nil : $0 }
            ?? entry.ownConfig.map { OwnRelay.name($0.url) }
        } else {
          nil
        }
      return PreviewChip(slot: entry.slot, kind: entry.kind, ownLabel: ownLabel)
    }
    let rd = normal.filter { $0.kind == .own || $0.kind == .official }
    let communitySkipped = normal.contains { $0.kind == .community }
    return RoutePreview(
      mode: mode,
      normalChain: normal,
      rdChain: rd,
      communitySkippedForRd: communitySkipped)
  }

  // MARK: Client Host Detail Helpers

  /// Builds the client-side effective relay routing chain for a paired host.
  public static func buildHostRelayChain(
    hostRelay: HostRelay?,
    regions: RelayRegionService.Snapshot,
    routePreference: RelayRoutePreference,
    main: String = Relay.main
  ) -> (mode: RelayRoutingMode, slots: [HostChainSlot]) {
    guard let hostRelay else { return (.auto, []) }
    let knownOfficial = regions.officialOrigins
    let owns = hostRelay.ownEndpoints(main: main, officialOrigins: knownOfficial)
    let activeGroups = hostRelay.groups
    let hasCloud =
      !hostRelay.isOwn(main: main, officialOrigins: knownOfficial)
      || !(activeGroups?.isEmpty ?? true)

    var baseSlots: [String] = []
    func appendUnique(_ slot: String) {
      if !baseSlots.contains(slot) { baseSlots.append(slot) }
    }
    if let declared = hostRelay.policy?.order {
      for slot in declared where Relay.isPolicySlot(slot) { appendUnique(slot) }
    }
    if let activeGroups {
      if activeGroups.contains(.official) { appendUnique("official") }
      if activeGroups.contains(.community) { appendUnique("community") }
    } else if hasCloud {
      let hasOfficialRegions = regions.regions.contains { $0.effectiveGroup == .official }
      if hasOfficialRegions { appendUnique("official") }
      appendUnique("community")
    }
    for ep in owns { appendUnique("own:\(ep.url)") }

    let effectiveMode: RelayRoutingMode
    let orderedSlots: [String]
    switch routePreference {
    case .auto:
      effectiveMode = .auto
      orderedSlots = baseSlots
    case .preferOfficial:
      effectiveMode = .priority
      orderedSlots = ["official"] + baseSlots.filter { $0 != "official" }
    case .preferCommunity:
      effectiveMode = .priority
      orderedSlots = ["community"] + baseSlots.filter { $0 != "community" }
    case .preferOwn(let origin):
      let slot = "own:\(Relay.origin(of: origin) ?? origin)"
      effectiveMode = .priority
      orderedSlots = [slot] + baseSlots.filter { $0 != slot }
    case .own:
      effectiveMode = .priority
      orderedSlots = baseSlots.filter { $0.hasPrefix("own:") } + baseSlots.filter { !$0.hasPrefix("own:") }
    case .official:
      effectiveMode = .priority
      orderedSlots =
        baseSlots.filter { $0 == "official" || $0 == "community" }
        + baseSlots.filter { $0 != "official" && $0 != "community" }
    case .follow:
      effectiveMode = hostRelay.policy?.mode ?? .auto
      orderedSlots = baseSlots
    }

    // Best client-measured RTT per cloud tier.
    let officialRtt = regions.regions
      .filter { $0.effectiveGroup == .official }
      .compactMap { regions.roundTrips[$0.origin] }
      .min()
    let communityRtt = regions.regions
      .filter { $0.effectiveGroup != .official }
      .compactMap { regions.roundTrips[$0.origin] }
      .min()

    var rank = 0
    let result: [HostChainSlot] = orderedSlots.compactMap { slot in
      if slot == "official" {
        guard hasCloud && (activeGroups == nil || activeGroups!.contains(.official)) else { return nil }
        if effectiveMode == .priority { rank += 1 }
        return HostChainSlot(
          slot: slot, kind: .official, origin: nil, ownLabel: nil, pinned: false,
          rtt: officialRtt, rank: effectiveMode == .priority ? rank : nil)
      }
      if slot == "community" {
        guard hasCloud && (activeGroups == nil || activeGroups!.contains(.community)) else { return nil }
        if effectiveMode == .priority { rank += 1 }
        return HostChainSlot(
          slot: slot, kind: .community, origin: nil, ownLabel: nil, pinned: false,
          rtt: communityRtt, rank: effectiveMode == .priority ? rank : nil)
      }
      if slot.hasPrefix("own:") {
        let origin = String(slot.dropFirst(4))
        guard let ep = owns.first(where: { $0.url == origin }) else { return nil }
        if effectiveMode == .priority { rank += 1 }
        let label = ep.name ?? regions.ownNames[origin] ?? OwnRelay.name(origin)
        return HostChainSlot(
          slot: slot, kind: .own, origin: origin, ownLabel: label, pinned: ep.pin != nil,
          rtt: regions.ownRoundTrips[origin], rank: effectiveMode == .priority ? rank : nil)
      }
      return nil
    }
    return (effectiveMode, result)
  }

  /// Classifies the host's currently active route and whether it failed over from `#1` primary.
  public static func classifyHostActiveRoute(
    reach: HostReach?,
    hostRelay: HostRelay?,
    regions: RelayRegionService.Snapshot,
    routePreference: RelayRoutePreference,
    main: String = Relay.main
  ) -> HostActiveRoute {
    guard let reach else {
      return HostActiveRoute(kind: .disconnected)
    }
    let normalizedMain = Relay.origin(of: main) ?? main
    let (mode, slots) = buildHostRelayChain(
      hostRelay: hostRelay, regions: regions, routePreference: routePreference, main: main)

    switch reach {
    case .missed:
      return HostActiveRoute(kind: .disconnected)
    case .direct(let address):
      return HostActiveRoute(kind: .direct(address), activeSlot: nil, isFailover: false, isBlockedForRd: false)
    case .relay(let origin, let region, let regionNames, let isOwn):
      let normalized = Relay.origin(of: origin) ?? origin
      let kind: HostActiveRoute.Kind
      let activeSlot: String
      let blockedForRd: Bool
      if isOwn {
        let own = hostRelay?.ownEndpoints(main: main, officialOrigins: regions.officialOrigins)
          .first(where: { $0.url == normalized })
        let label = own?.name ?? regions.ownNames[normalized] ?? OwnRelay.name(normalized)
        kind = .ownRelay(origin: normalized, label: label, pinned: own?.pin != nil)
        activeSlot = "own:\(normalized)"
        blockedForRd = false
      } else {
        let pool = regions.groupsByOrigin[normalized] ?? (normalized == normalizedMain ? .main : .community)
        switch pool {
        case .official:
          kind = .officialRelay(origin: normalized, region: region, regionNames: regionNames)
          activeSlot = "official"
          blockedForRd = false
        case .community:
          kind = .communityRelay(origin: normalized, region: region, regionNames: regionNames)
          activeSlot = "community"
          blockedForRd = true
        case .main:
          kind = .mainRelay(origin: normalized)
          activeSlot = "community"
          blockedForRd = true
        }
      }
      let primary = slots.first
      let isFailover = mode == .priority && primary != nil && primary?.slot != activeSlot
      return HostActiveRoute(
        kind: kind,
        activeSlot: activeSlot,
        isFailover: isFailover,
        primarySlot: isFailover ? primary : nil,
        isBlockedForRd: blockedForRd)
    }
  }

  /// Returns the permitted Remote Desktop relay fallback chain (self-hosted and paid Official Pro
  /// ONLY; strictly excludes Community Sponsored Pool and main relay).
  public static func hostRemoteDesktopPath(
    hostRelay: HostRelay?,
    regions: RelayRegionService.Snapshot,
    routePreference: RelayRoutePreference,
    main: String = Relay.main
  ) -> [HostChainSlot] {
    let (_, slots) = buildHostRelayChain(
      hostRelay: hostRelay, regions: regions, routePreference: routePreference, main: main)
    return slots.filter { $0.kind == .own || $0.kind == .official }
  }

  /// Splits client-visible cloud relay regions into Official Relay (Pro) and Community Sponsored Pool.
  public static func groupClientCloudRelays(
    _ regions: [ListedRegion]
  ) -> (official: [ListedRegion], community: [ListedRegion]) {
    let official = regions.filter { $0.effectiveGroup == .official }
    let community = regions.filter { $0.effectiveGroup != .official }
    return (official, community)
  }
}
