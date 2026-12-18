import CryptoKit
import Foundation

// The signed region list, as the hosts' `relay-regions.ts` defines it: the relays a device may use
// beside the main one, which the main relay orders for the device's location and a host forwards
// over the channel. A region at an IP address is taken only from a list that verifies against a
// built-in key, and its certificate only by the pin the list gives.

/// The list as the main relay answers it and the channel carries it.
public struct SignedRegionList: Codable, Hashable, Sendable {
  /// The id of the key that signed it.
  public var key: String
  /// The list itself: base64url of its UTF-8 JSON.
  public var payload: String
  /// Ed25519 over `RelayRegions.context` followed by `payload` as sent, base64url.
  public var signature: String

  public init(key: String, payload: String, signature: String) {
    self.key = key
    self.payload = payload
    self.signature = signature
  }

  /// The list's three fields, or nil when it is not one; nothing is verified yet.
  public init?(json: JSONValue?) {
    guard let key = json?["key"]?.stringValue, RelayRegions.isKeyId(key),
      let payload = json?["payload"]?.stringValue, payload.utf8.count <= RelayRegions.maxPayload,
      RelayRegions.isBase64URL(payload), let signature = json?["signature"]?.stringValue,
      RelayRegions.isBase64URL(signature)
    else { return nil }
    self.init(key: key, payload: payload, signature: signature)
  }

  var json: JSONValue {
    ["key": .string(key), "payload": .string(payload), "signature": .string(signature)]
  }
}

/// A region of a list that verified.
public struct ListedRegion: Hashable, Sendable {
  public enum State: String, Hashable, Sendable {
    case active
    /// Only measured, never connected through.
    case probe
  }

  public var id: String
  public var name: String
  /// 可选的多语言区域显示名称映射（键为 BCP 47 语言标签，例如 `en`、`zh-CN`）。
  public var names: [String: String]
  /// The region's origin.
  public var origin: String
  /// The base64url SHA-256 of its certificate's SubjectPublicKeyInfo, for a region at an IP
  /// address; nil for one under the main relay's domain.
  public var pin: String?
  public var state: State
  /// Server-reported load penalty in milliseconds (0...60_000, default 0 when omitted).
  public var penaltyMs: Int
  /// Whether this region permits bulk transfer traffic.
  public var bulk: Bool
  /// Optional cloud relay tier group (`"official"` or `"community"`). Omitted on legacy lists.
  public var group: RelayGroup?

  public init(
    id: String,
    name: String,
    names: [String: String] = [:],
    origin: String,
    pin: String? = nil,
    state: State = .active,
    penaltyMs: Int = 0,
    bulk: Bool = false,
    group: RelayGroup? = nil
  ) {
    self.id = id
    self.name = name
    self.names = names
    self.origin = origin
    self.pin = pin
    self.state = state
    self.penaltyMs = penaltyMs
    self.bulk = bulk
    self.group = group
  }

  /// Effective relay pool tier: `"main"` for the primary fallback relay, explicit `.official` for
  /// paid Pro official nodes, and `.community` otherwise (including legacy lists that omit `group`).
  public var effectiveGroup: RelayPoolTier {
    if id == "main" { return .main }
    return group == .official ? .official : .community
  }

  /// 按指定语言返回最匹配的区域展示名，未命中时回退默认名称。
  public func localizedName(for language: String? = nil) -> String {
    RelayRegions.localizedName(fallback: name, names: names, language: language)
  }

  public var endpoint: RelayEndpoint {
    RelayEndpoint(origin: origin, pin: pin, penaltyMs: penaltyMs, group: effectiveGroup)
  }
}

/// A list that verified.
public struct RegionList: Hashable, Sendable {
  /// Only grows across every place's list.
  public var serial: Int
  public var regions: [ListedRegion]
  /// Signed official UDP STUN servers (`host:port` or `[ipv6]:port`; ZERO TURN).
  public var stun: [String]

  public init(serial: Int, regions: [ListedRegion], stun: [String] = []) {
    self.serial = serial
    self.regions = regions
    self.stun = stun
  }

  public func region(id: String) -> ListedRegion? { regions.first { $0.id == id } }
  public func region(origin: String) -> ListedRegion? { regions.first { $0.origin == origin } }
}

/// A relay to try: its origin, optional certificate SPKI pin, whether `Relay.dial` should
/// pass the caller's token (`false` for owner-run relays), optional server load penalty,
/// priority tier, cooldown marker, and cloud pool group.
public struct RelayEndpoint: Hashable, Sendable {
  // Never derive an edge credential from a URL advertised by a host.
  var workspaceGrant: WorkspaceGrant?
  func credential(_ primary: String?) -> String? {
    guard sendsToken else { return nil }
    if let grant = workspaceGrant { return origin == grant.url ? grant.token : nil }
    return primary
  }
  public var origin: String
  public var pin: String?
  public var sendsToken: Bool
  public var penaltyMs: Int
  /// Priority tier index (`0` = highest priority) used by tiered staggered dialing.
  public var tier: Int?
  /// Whether this endpoint is currently in failure cooldown or draining.
  public var coolingDown: Bool
  /// Cloud relay pool tier for tokened endpoints (`nil` for self-hosted own relays).
  public var group: RelayPoolTier?

  public init(
    origin: String,
    pin: String? = nil,
    sendsToken: Bool = true,
    penaltyMs: Int = 0,
    tier: Int? = nil,
    coolingDown: Bool = false,
    group: RelayPoolTier? = nil
  ) {
    self.origin = origin
    self.pin = pin
    self.sendsToken = sendsToken
    self.penaltyMs = penaltyMs
    self.tier = tier
    self.coolingDown = coolingDown
    self.group = group
  }
}

/// A region a host is signed in to, with the host's leg in milliseconds, nil before it timed one.
public struct HostLegRegion: Hashable, Sendable {
  public var region: ListedRegion
  public var hostRtt: Int?
  public var penaltyMs: Int { region.penaltyMs }

  public init(region: ListedRegion, hostRtt: Int?) {
    self.region = region
    self.hostRtt = hostRtt
  }
}

/// What a host says of its regions on the channel: `relay.regions`.
public struct RelayRegionsMessage: Hashable, Sendable {
  public var list: SignedRegionList
  /// The regions the host is signed in to, in its order, with its leg to each.
  public var regions: [(id: String, rtt: Int?)]

  public init?(json: JSONValue) {
    guard json["type"]?.stringValue == "relay.regions", case .array(let entries)? = json["regions"],
      let list = SignedRegionList(json: json["list"]), entries.count <= Relay.maxRegions
    else { return nil }
    var regions: [(id: String, rtt: Int?)] = []
    for entry in entries {
      guard let id = entry["id"]?.stringValue, RelayRegions.isRegionId(id), let rtt = entry["rtt"] else { return nil }
      let leg: Int?
      if case .null = rtt {
        leg = nil
      } else {
        guard let value = rtt.intValue, (0...RelayRegions.maxRtt).contains(value) else { return nil }
        leg = value
      }
      if !regions.contains(where: { $0.id == id }) { regions.append((id, leg)) }
    }
    self.list = list
    self.regions = regions
  }

  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.list == rhs.list && lhs.regions.map(\.id) == rhs.regions.map(\.id)
      && lhs.regions.map(\.rtt) == rhs.regions.map(\.rtt)
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(list)
    hasher.combine(regions.map(\.id))
  }
}

/// One self-hosted own relay entry reported by a host in a `relay.own` push message.
public struct RelayOwnEntry: Hashable, Sendable {
  public var id: String?
  public var name: String?
  public var url: String
  public var pin: String?
  public var hostRtt: Int?
  /// Whether the host currently has an active control registration on this own relay (`nil` if omitted).
  public var connected: Bool?

  public init(
    url: String,
    pin: String? = nil,
    id: String? = nil,
    name: String? = nil,
    hostRtt: Int? = nil,
    connected: Bool? = nil
  ) {
    self.id = id
    self.name = name
    self.url = url
    self.pin = pin
    self.hostRtt = hostRtt
    self.connected = connected
  }

  public var endpoint: OwnRelayEndpoint {
    OwnRelayEndpoint(url: url, pin: pin, id: id, name: name)
  }
}

/// What a host pushes on the channel when its enabled own relays, cloud groups, or routing policy
/// change or refresh RTT: `relay.own`.
public struct RelayOwnMessage: Hashable, Sendable {
  public var own: OwnRelayEndpoint?
  public var hostRtt: Int?
  /// Multi-relay entries in host priority order (`nil` for legacy single-own messages).
  public var owns: [RelayOwnEntry]?
  /// Cloud relay groups currently enabled on the host (`nil` when omitted).
  public var groups: [RelayGroup]?
  /// Host routing policy (`nil` when omitted).
  public var policy: RelayPolicy?

  public init(
    own: OwnRelayEndpoint?,
    hostRtt: Int? = nil,
    owns: [RelayOwnEntry]? = nil,
    groups: [RelayGroup]? = nil,
    policy: RelayPolicy? = nil
  ) {
    self.own = own
    self.hostRtt = hostRtt
    self.owns = owns
    self.groups = groups
    self.policy = policy
  }

  private static func parseEntry(
    _ entry: JSONValue,
    main: String,
    officialOrigins: Set<String>
  ) -> RelayOwnEntry? {
    guard let rawUrl = entry["url"]?.stringValue, let origin = Relay.origin(of: rawUrl), origin == rawUrl,
      Relay.isOwn(origin, main: main), !officialOrigins.contains(origin)
    else { return nil }
    let pin = entry["pin"]?.stringValue.flatMap {
      origin.hasPrefix("https:") && HostRelay.isPin($0) ? $0 : nil
    }
    let leg: Int?
    if let rttValue = entry["rtt"], rttValue != .null {
      guard let value = rttValue.intValue, (0...RelayRegions.maxRtt).contains(value) else { return nil }
      leg = value
    } else {
      leg = nil
    }
    let id = entry["id"]?.stringValue.flatMap { Relay.isOwnRelayId($0) ? $0 : nil }
    let name = Relay.normalizedOwnRelayName(entry["name"]?.stringValue)
    let connected = entry["connected"]?.boolValue
    return RelayOwnEntry(url: origin, pin: pin, id: id, name: name, hostRtt: leg, connected: connected)
  }

  public init?(json: JSONValue, main: String = Relay.main, officialOrigins: Set<String> = []) {
    guard json["type"]?.stringValue == "relay.own" else { return nil }
    let hasOwnField = json["own"] != nil
    let hasOwnsField = json["owns"] != nil
    guard hasOwnField || hasOwnsField else { return nil }

    var parsedOwns: [RelayOwnEntry]?
    if let rawOwns = json["owns"] {
      guard case .array(let items) = rawOwns, items.count <= Relay.maxEnabledOwnRelays else { return nil }
      var entries: [RelayOwnEntry] = []
      for item in items {
        guard let parsed = Self.parseEntry(item, main: main, officialOrigins: officialOrigins) else { return nil }
        if !entries.contains(where: { $0.url == parsed.url }) {
          entries.append(parsed)
        }
      }
      parsedOwns = entries
    }

    var parsedPrimary: RelayOwnEntry?
    if let entry = json["own"] {
      if case .null = entry {
        parsedPrimary = nil
      } else {
        guard let parsed = Self.parseEntry(entry, main: main, officialOrigins: officialOrigins) else { return nil }
        parsedPrimary = parsed
      }
    }

    let groups: [RelayGroup]?
    if let rawGroups = json["groups"] {
      guard let parsed = Relay.parseRelayGroups(rawGroups) else { return nil }
      groups = parsed
    } else {
      groups = nil
    }

    let policy: RelayPolicy?
    if let rawPolicy = json["policy"] {
      guard let parsed = Relay.parseRelayPolicy(rawPolicy) else { return nil }
      policy = parsed
    } else {
      policy = nil
    }

    let primary = parsedPrimary ?? parsedOwns?.first
    self.own = primary?.endpoint
    self.hostRtt = primary?.hostRtt
    self.owns = parsedOwns
    self.groups = groups
    self.policy = policy
  }

  /// All own relay entries carried by this message (from `owns`, or `[primary]` for legacy messages).
  public var entries: [RelayOwnEntry] {
    if let owns { return owns }
    if let own {
      return [
        RelayOwnEntry(url: own.url, pin: own.pin, id: own.id, name: own.name, hostRtt: hostRtt, connected: nil)
      ]
    }
    return []
  }
}

/// User-selected relay preference on this device across official regions and paired own relays.
public enum RelayPreference: Hashable, Sendable {
  case automatic
  /// A specific official Kettu region id (or `"main"` for the main relay).
  case official(id: String)
  /// A specific owner-hosted relay identified by its normalized origin.
  case own(origin: String)

  public init(rawValue: String?) {
    guard let raw = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty, raw != "auto" else {
      self = .automatic
      return
    }
    if raw.hasPrefix("own:") {
      let rest = String(raw.dropFirst(4))
      if let origin = Relay.origin(of: rest) {
        self = .own(origin: origin)
        return
      }
    } else if raw.hasPrefix("official:") {
      let rest = String(raw.dropFirst(9))
      if !rest.isEmpty {
        self = .official(id: rest)
        return
      }
    } else {
      self = .official(id: raw)
      return
    }
    self = .automatic
  }

  public var rawValue: String {
    switch self {
    case .automatic: "auto"
    case .official(let id): "official:\(id)"
    case .own(let origin): "own:\(origin)"
    }
  }
}

public enum RelayRegions {
  /// The text the list's signature covers starts with this line, followed by the payload.
  public static let context = "kettu-regions/1\n"
  /// The keys a list may be signed with, the current and the next: raw Ed25519, base64url.
  public static let keys: [String: String] = [
    "r1": "KzQciiotgrhYBuE9ORd809wCrytrmi_fp-zqZkpjS90",
    "r2": "IhKnOcq-e_NDb-mUBQywPg89-eHA5YXBAjwo4M06kIA",
  ]
  /// The channel feature of hosts that send `relay.regions` and devices that read it.
  public static let channelFeature = "relay-regions"
  /// The most regions taken from one list.
  public static let maxListed = 48
  /// The most STUN servers taken from one list.
  public static let maxStun = 8
  /// A device tells its host this many of its fastest regions.
  public static let preferred = 2
  /// The longest host leg a `relay.regions` may give, in milliseconds.
  static let maxRtt = 60_000
  static let maxPayload = 64 * 1024
  static let maxName = 64
  static let maxLocalizedNames = 16

  static func isKeyId(_ text: String) -> Bool { text.wholeMatch(of: /[a-z0-9][a-z0-9-]{0,15}/) != nil }
  static func isRegionId(_ text: String) -> Bool { text.wholeMatch(of: /[a-z0-9][a-z0-9-]{0,31}/) != nil }
  static func isLocaleKey(_ text: String) -> Bool {
    text.wholeMatch(of: /[a-z]{2,3}(?:-[A-Za-z0-9]{2,8}){0,2}/) != nil
  }
  static func isValidName(_ text: String) -> Bool {
    (1...maxName).contains(text.utf16.count)
      && !text.unicodeScalars.contains(where: { $0.value < 0x20 || (0x7f...0x9f).contains($0.value) })
  }
  static func isBase64URL(_ text: String) -> Bool { !text.isEmpty && text.wholeMatch(of: /[A-Za-z0-9_-]+/) != nil }

  /// 按指定语言标签从多语言名称映射中选择最匹配的区域展示名，未命中时回退 `fallback`。
  public static func localizedName(fallback: String, names: [String: String], language: String?) -> String {
    guard !names.isEmpty else { return fallback }
    var lookup: [String: String] = [:]
    for (locale, label) in names {
      lookup[locale.lowercased()] = label
    }
    let normalized = (language ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      .replacingOccurrences(of: "_", with: "-")
      .lowercased()
    var candidates: [String] = []
    if !normalized.isEmpty {
      candidates.append(normalized)
      if normalized == "zh-tw" || normalized == "zh-hk" || normalized == "zh-mo"
        || normalized.hasPrefix("zh-hant")
      {
        candidates.append(contentsOf: ["zh-tw", "zh-hk", "zh-hant", "zh-cn", "zh-hans", "zh"])
      } else if normalized == "zh" || normalized.hasPrefix("zh-") {
        candidates.append(contentsOf: ["zh-cn", "zh-hans", "zh"])
      } else if let base = normalized.split(separator: "-").first.map(String.init), base != normalized {
        candidates.append(base)
      }
    }
    for candidate in candidates {
      if let matched = lookup[candidate], !matched.isEmpty { return matched }
    }
    return fallback
  }

  /// The keys a list from `main` may be signed with: the built-in ones, with those `extra` adds or
  /// replaces for a development relay, as `id=key` pairs, comma separated; never for the
  /// project's relay, however it is written.
  public static func keys(main: String, extra: String?) -> [String: String] {
    var keys = keys
    guard let host = URLComponents(string: main)?.host?.lowercased(), !host.isEmpty,
      host.trimmingSuffix(".") != URLComponents(string: Relay.main)?.host
    else { return keys }
    for pair in (extra ?? "").split(separator: ",") {
      let parts = pair.trimmingCharacters(in: .whitespaces).split(separator: "=", omittingEmptySubsequences: false)
      guard parts.count == 2, isKeyId(String(parts[0])), Data(base64URL: String(parts[1]))?.count == 32 else {
        continue
      }
      keys[String(parts[0])] = String(parts[1])
    }
    return keys
  }

  /// The list a signed answer holds, when its key is one of `keys` and its signature verifies; nil
  /// for anything else. The serial is the caller's to compare.
  public static func verify(_ signed: SignedRegionList, main: String, keys: [String: String] = keys)
    -> RegionList?
  {
    guard let key = keys[signed.key].flatMap({ Data(base64URL: $0) }),
      let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: key),
      let signature = Data(base64URL: signed.signature), let payload = Data(base64URL: signed.payload),
      publicKey.isValidSignature(signature, for: Data((context + signed.payload).utf8)),
      String(data: payload, encoding: .utf8) != nil,
      let json = try? JSONDecoder().decode(JSONValue.self, from: payload)
    else { return nil }
    return list(json, main: main)
  }

  /// The list a verified payload holds, or nil when it is not one; bad regions are dropped.
  static func list(_ json: JSONValue, main: String) -> RegionList? {
    guard json["v"]?.intValue == 1, let serial = json["serial"].flatMap(count),
      json["issuedAt"].flatMap(count) != nil, case .array(let entries)? = json["regions"]
    else { return nil }
    var kept: [ListedRegion] = []
    for entry in entries.prefix(maxListed) {
      guard let region = region(entry, main: main),
        !kept.contains(where: { $0.id == region.id || $0.origin == region.origin })
      else { continue }
      kept.append(region)
    }
    var keptStun: [String] = []
    if case .array(let stunEntries)? = json["stun"] {
      for entry in stunEntries.prefix(maxStun) {
        if let raw = entry.stringValue, P2PValidation.isBareStunHostPort(raw), !keptStun.contains(raw) {
          keptStun.append(raw)
        }
      }
    }
    return RegionList(serial: serial, regions: kept, stun: keptStun)
  }

  private static func region(_ json: JSONValue, main: String) -> ListedRegion? {
    guard let id = json["id"]?.stringValue, isRegionId(id), let name = json["name"]?.stringValue,
      isValidName(name),
      let state = json["state"]?.stringValue.flatMap(ListedRegion.State.init(rawValue:)),
      let url = json["url"]?.stringValue
    else { return nil }
    var localized: [String: String] = [:]
    if let rawNames = json["names"] {
      guard case .object(let map) = rawNames, map.count <= maxLocalizedNames else { return nil }
      for (locale, value) in map {
        guard isLocaleKey(locale), let label = value.stringValue, isValidName(label) else { return nil }
        localized[locale] = label
      }
    }
    if let country = json["country"] {
      guard country.stringValue?.wholeMatch(of: /[A-Z]{2}/) != nil else { return nil }
    }
    var pin: String?
    if let given = json["pin"] {
      guard let text = given.stringValue, isPin(text) else { return nil }
      pin = text
    }
    var penaltyMs = 0
    if let rawPenalty = json["penaltyMs"] {
      guard let value = rttInt(rawPenalty) else { return nil }
      penaltyMs = value
    }
    var bulk = false
    if let rawBulk = json["bulk"] {
      guard let value = rawBulk.boolValue else { return nil }
      bulk = value
    }
    var group: RelayGroup?
    if let rawGroup = json["group"] {
      guard let text = rawGroup.stringValue else { return nil }
      group = RelayGroup(rawValue: text)
    }
    guard let origin = origin(url, pin: pin, main: main) else { return nil }
    return ListedRegion(
      id: id, name: name, names: localized, origin: origin, pin: pin, state: state,
      penaltyMs: penaltyMs, bulk: bulk, group: group)
  }

  /// Whether a pin is one: the base64url of a SHA-256.
  static func isPin(_ text: String) -> Bool { Data(base64URL: text)?.count == 32 }

  /// A region's origin, or nil when it may not be used: with a pin, an https URL at an IP address
  /// with its port given; without one, a relay under the main relay's parent domain, as before.
  static func origin(_ url: String, pin: String?, main: String) -> String? {
    guard let origin = Relay.origin(of: url) else { return nil }
    guard pin != nil else { return Relay.isTrusted(origin, main: main) ? origin : nil }
    guard let parts = URLComponents(string: origin), parts.scheme == "https", parts.port != nil,
      let host = parts.host, isIPHost(host)
    else { return nil }
    return origin
  }

  /// Whether a URL's host is an IPv4 or a bracketed IPv6 address.
  static func isIPHost(_ host: String) -> Bool {
    host.wholeMatch(of: /(25[0-5]|2[0-4]\d|1?\d?\d)(\.(25[0-5]|2[0-4]\d|1?\d?\d)){3}/) != nil
      || (host.hasPrefix("[") && host.hasSuffix("]"))
  }

  private static func count(_ value: JSONValue) -> Int? {
    guard let number = value.intValue, number >= 0 else { return nil }
    return number
  }

  private static func rttInt(_ value: JSONValue) -> Int? {
    switch value {
    case .int(let number) where (0...maxRtt).contains(number):
      return number
    case .double(let number)
    where number.isFinite && number.rounded() == number && number >= 0
      && number <= Double(maxRtt):
      return Int(number)
    default:
      return nil
    }
  }

  /// The host's regions in the order to try them: by composite stability score (sweet-spot
  /// compressed whole-path RTT + load penalty + failure penalty), falling back to device-leg
  /// composite score when the host leg is unknown, then penalty, then the host's order.
  public static func rank(
    _ regions: [HostLegRegion],
    deviceRtt: (ListedRegion) -> Int?,
    failures: (ListedRegion) -> Int = { _ in 0 }
  ) -> [ListedRegion] {
    let whole: [(region: ListedRegion, fullScore: Double?, deviceScore: Double?, unknownPenalty: Double, order: Int)] =
      regions.enumerated().map { order, leg in
        let device = deviceRtt(leg.region)
        let rtt = device.flatMap { device in leg.hostRtt.map { device + $0 } }
        let penalty = Double(max(0, leg.region.penaltyMs))
        let failPenalty = PathTimes.failurePenalty(for: failures(leg.region))
        let fullScore = rtt.map { PathTimes.effectiveRtt(Double($0)) + penalty + failPenalty }
        let deviceScore = device.map { PathTimes.effectiveRtt(Double($0)) + penalty + failPenalty }
        return (leg.region, fullScore, deviceScore, penalty + failPenalty, order)
      }
    return whole.sorted { a, b in
      switch (a.fullScore, b.fullScore) {
      case (let x?, let y?) where x != y: return x < y
      case (nil, _?): return false
      case (_?, nil): return true
      default: break
      }
      switch (a.deviceScore, b.deviceScore) {
      case (let x?, let y?) where x != y: return x < y
      case (nil, _?): return false
      case (_?, nil): return true
      default: break
      }
      if a.unknownPenalty != b.unknownPenalty { return a.unknownPenalty < b.unknownPenalty }
      return a.order < b.order
    }.map(\.region)
  }

  /// This device's best active regions by `effectiveRtt(deviceRtt) + penaltyMs`, excluding regions
  /// in repeated-failure cooldown unless all measured active regions are cooling down.
  public static func fastest(
    _ list: RegionList,
    deviceRtt: (ListedRegion) -> Int?,
    isCoolingDown: (ListedRegion) -> Bool = { _ in false }
  ) -> [String] {
    let measured = list.regions.enumerated()
      .filter { $0.element.state == .active }
      .compactMap { order, region -> (id: String, score: Double, coolingDown: Bool, order: Int)? in
        guard let rtt = deviceRtt(region) else { return nil }
        let score = PathTimes.effectiveRtt(Double(rtt)) + Double(max(0, region.penaltyMs))
        return (region.id, score, isCoolingDown(region), order)
      }
    let healthy = measured.filter { !$0.coolingDown }
    let pool = healthy.isEmpty ? measured : healthy
    return
      pool
      .sorted { lhs, rhs in
        lhs.score != rhs.score ? lhs.score < rhs.score : lhs.order < rhs.order
      }
      .prefix(preferred)
      .map(\.id)
  }

  /// A `relay.prefer`: this device's fastest regions and the list they are from.
  public static func preferMessage(_ regions: [String], list: SignedRegionList) -> JSONValue {
    ["type": "relay.prefer", "regions": .array(regions.map(JSONValue.string)), "list": list.json]
  }

  /// The median and the 90th percentile of round trips, by nearest rank; nil for none.
  public static func percentiles(_ samples: [Int]) -> (median: Int, p90: Int)? {
    guard !samples.isEmpty else { return nil }
    let sorted = samples.sorted()
    func rank(_ p: Double) -> Int { sorted[max(0, Int((p * Double(sorted.count)).rounded(.up)) - 1)] }
    return (rank(0.5), rank(0.9))
  }
}

extension String {
  fileprivate func trimmingSuffix(_ suffix: String) -> String {
    hasSuffix(suffix) ? String(dropLast(suffix.count)) : self
  }
}
