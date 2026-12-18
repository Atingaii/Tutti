import CryptoKit
import Foundation

/// The Kettu relay as a device speaks it, as the hosts' `relay.ts` defines it. A device opens a
/// WebSocket to `/v1/hosts/<id>/connect` on one of a host's relays and sends `connect` with its
/// Kettu access token; once the host accepts, the relay answers `joined` and from then on passes
/// binary messages unchanged, which are the channel's Noise messages. The relay joins only devices
/// signed in to the host's account, and refuses by closing the socket with a code of its own.
public enum Relay {
  /// The project's main relay, which lists the other regions.
  public static let main = "https://relay.kettu.sh"
  /// How long a relay has to join before the next one is asked too.
  public static let stagger: Duration = .seconds(2)
  /// The longest message the relay passes.
  public static let maxMessage = 64 * 1024
  /// The most relays kept from one list.
  public static let maxRegions = 8
  /// Maximum saved self-hosted own relays per host.
  public static let maxSavedOwnRelays = 8
  /// Maximum concurrently enabled self-hosted own relays per host.
  public static let maxEnabledOwnRelays = 5
  /// Stagger before trying the next priority tier on silence in priority mode.
  public static let priorityTierStagger: Duration = .milliseconds(1800)
  /// Prefix and payload size limit for signed `kr1.` relay tokens.
  static let relayTokenPrefix = "kr1."
  static let maxRelayTokenPayload = 1024

  /// The main relay answers `GET /v1/regions` with the signed region list.
  public static let regionsFeature = "regions"
  /// The relays take relay tokens from the account service in place of the access token.
  public static let relayTokensFeature = "relay-tokens"
  /// A region being emptied says so on the sockets of devices that ask.
  public static let drainFeature = "drain"
  /// The main relay takes the daily round trip reports on `POST /v1/reports`.
  public static let reportsFeature = "reports"
  /// A relay the host's owner runs: hosts sign in with its access key, and devices connect with
  /// no token, since the host alone decides inside the channel who may connect.
  public static let accessKeyFeature = "access-key"
  /// The relay serves the web client on its own origin.
  public static let webFeature = "web"

  /// The signed region list for the request's location, on the main relay.
  public static let regionsPath = "/v1/regions"
  /// Answers 204 on every region, for timing a round trip.
  public static let pingPath = "/v1/ping"
  /// Takes the daily round trip report, on the main relay.
  public static let reportsPath = "/v1/reports"

  /// The longest Kettu access token a message carries.
  static let maxAccessToken = 4096

  /// Whether `text` is a host's id on the relay: 26 characters of lowercase base32.
  public static func isHostId(_ text: String) -> Bool {
    text.utf8.count == 26 && text.utf8.allSatisfy { base32Alphabet.contains($0) }
  }

  /// The relay id of a host's Ed25519 public key: the first 16 bytes of its SHA-256, in base32.
  public static func hostId(publicKey: Data) -> String {
    base32(Data(SHA256.hash(data: publicKey).prefix(16)))
  }

  private static let base32Alphabet = Array("abcdefghijklmnopqrstuvwxyz234567".utf8)

  /// RFC 4648 base32 in lowercase, without padding.
  public static func base32(_ bytes: Data) -> String {
    var text: [UInt8] = []
    var bits = 0
    var value = 0
    for byte in bytes {
      value = (value << 8 | Int(byte)) & 0xffff
      bits += 8
      while bits >= 5 {
        text.append(base32Alphabet[(value >> (bits - 5)) & 31])
        bits -= 5
      }
    }
    if bits > 0 { text.append(base32Alphabet[(value << (5 - bits)) & 31]) }
    return String(decoding: text, as: UTF8.self)
  }

  /// The 16 bytes behind a relay id, as a pairing code carries them; nil for no id.
  public static func idBytes(_ id: String) -> Data? {
    guard isHostId(id) else { return nil }
    var bytes = Data()
    var bits = 0
    var value = 0
    for char in id.utf8 {
      value = (value << 5 | base32Alphabet.firstIndex(of: char)!) & 0xffff
      bits += 5
      if bits >= 8 {
        bytes.append(UInt8((value >> (bits - 8)) & 0xff))
        bits -= 8
      }
    }
    // The last character's spare bits are zero in an id the hosts made.
    return value & ((1 << bits) - 1) == 0 ? bytes : nil
  }

  /// A relay's origin, the https or http origin of its URL, as the hosts' `relayOrigin` gives it;
  /// nil for any other URL.
  public static func origin(of url: String) -> String? {
    guard let parts = URLComponents(string: url), let scheme = parts.scheme?.lowercased(),
      scheme == "https" || scheme == "http", parts.user == nil, parts.password == nil,
      let host = parts.host?.lowercased(), !host.isEmpty
    else { return nil }
    let port = parts.port.flatMap { $0 == (scheme == "https" ? 443 : 80) ? nil : $0 }
    let named = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
    return "\(scheme)://\(named)\(port.map { ":\($0)" } ?? "")"
  }

  /// Whether a relay named by a pairing code or a welcome is one the account's token may go to:
  /// the main relay's host, or another host under the same parent domain, over the same scheme.
  /// Anything else could take the token.
  public static func isTrusted(_ origin: String, main: String) -> Bool {
    if main == TuttiWorkspace.origin { return origin == main }
    guard let relay = URLComponents(string: origin), let ours = URLComponents(string: main),
      let relayHost = relay.host?.lowercased(), let ourHost = ours.host?.lowercased(),
      relay.scheme?.lowercased() == ours.scheme?.lowercased()
    else { return false }
    if relayHost == ourHost && relay.port == ours.port { return true }
    let labels = ourHost.split(separator: ".", omittingEmptySubsequences: false)
    // A main relay on a name of its own, as localhost or an address, vouches for no other.
    if labels.count < 3 || ourHost.allSatisfy({ $0.isNumber || $0 == "." }) { return false }
    return relayHost.hasSuffix("." + labels.dropFirst().joined(separator: "."))
  }

  /// The region a relay other than the main one stands for, by the first label of its host, as
  /// `hk` for `https://hk.relay.kettu.sh`; nil for the main relay or bare IP hosts.
  public static func region(of origin: String, main: String) -> String? {
    guard let host = URLComponents(string: origin)?.host?.lowercased(),
      host != URLComponents(string: main)?.host?.lowercased(),
      !RelayRegions.isIPHost(host)
    else { return nil }
    return host.split(separator: ".").first.map(String.init)
  }

  /// The relays to ask for a host, in order: the last one that joined it, then the host's own,
  /// then the main relay, each once and only those `isTrusted` takes.
  public static func relays(for host: HostRelay, main: String, last: String?) -> [String] {
    var list: [String] = []
    for url in host.urls + [main] where !list.contains(url) && isTrusted(url, main: main) { list.append(url) }
    if let last, let index = list.firstIndex(of: last) { list.insert(list.remove(at: index), at: 0) }
    return list
  }

  public static func connectPath(_ id: String) -> String { "/v1/hosts/\(id)/connect" }

  /// The WebSocket URL of a path on a relay, given by its origin.
  public static func socketURL(_ origin: String, path: String) -> URL? {
    guard origin.hasPrefix("http") else { return nil }
    let prefix = origin == TuttiWorkspace.origin ? "/workspace/relay" : ""
    return URL(string: "ws" + String(origin.dropFirst(4)) + prefix + path)
  }

  /// Whether a relay is one the host's owner runs rather than the Kettu relay: not one the
  /// account's token may go to under `main`. Such a relay is dialed with no token.
  public static func isOwn(_ origin: String, main: String) -> Bool { !isTrusted(origin, main: main) }

  /// A device's first message: `connect` with its token, asking the relay to say when its region
  /// drains; with no token for a relay the host's owner runs, which must never get the account's.
  public static func connectMessage(token: String?) -> String {
    guard let token else { return "{\"type\":\"connect\",\"features\":[\"\(drainFeature)\"]}" }
    let quoted =
      (try? JSONSerialization.data(withJSONObject: token, options: [.fragmentsAllowed]))
      .map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
    return "{\"type\":\"connect\",\"token\":\(quoted),\"features\":[\"\(drainFeature)\"]}"
  }

  /// Whether a text message from the relay on a device's socket is `joined`.
  public static func isJoined(_ text: String) -> Bool { messageType(text) == "joined" }

  /// Whether a text message from the relay on a joined device's socket is `drain`.
  public static func isDrain(_ text: String) -> Bool { messageType(text) == "drain" }

  private static func messageType(_ text: String) -> String? {
    guard text.utf8.count <= maxMessage, let data = text.data(using: .utf8),
      let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    else { return nil }
    return object["type"] as? String
  }

  /// Whether `text` is a valid self-hosted relay identifier (`^[a-z0-9][a-z0-9_-]{0,31}$`).
  public static func isOwnRelayId(_ text: String) -> Bool {
    text.wholeMatch(of: /[a-z0-9][a-z0-9_-]{0,31}/) != nil
  }

  /// Trims and validates an optional self-hosted relay display name (1...64 characters, no control chars).
  public static func normalizedOwnRelayName(_ raw: String?) -> String? {
    guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
      (1...64).contains(trimmed.utf16.count),
      !trimmed.unicodeScalars.contains(where: { $0.value < 0x20 || (0x7f...0x9f).contains($0.value) })
    else { return nil }
    return trimmed
  }

  /// Whether `text` is a valid host routing policy slot (`"official"`, `"community"`, or `"own:<origin>"`).
  public static func isPolicySlot(_ text: String) -> Bool {
    if text == "official" || text == "community" { return true }
    guard text.hasPrefix("own:") else { return false }
    let origin = String(text.dropFirst(4))
    return Self.origin(of: origin) == origin
  }

  /// Parses an array of cloud relay groups (`"official"` | `"community"`), deduplicated in order.
  public static func parseRelayGroups(_ value: JSONValue?) -> [RelayGroup]? {
    guard case .array(let items)? = value else { return nil }
    var groups: [RelayGroup] = []
    for item in items {
      guard let raw = item.stringValue, let group = RelayGroup(rawValue: raw) else { continue }
      if !groups.contains(group) { groups.append(group) }
    }
    return groups
  }

  /// Parses a host routing policy object (`{ mode: "priority" | "auto", order: [...] }`).
  public static func parseRelayPolicy(_ value: JSONValue?) -> RelayPolicy? {
    guard case .object(let obj)? = value,
      let rawMode = obj["mode"]?.stringValue,
      let mode = RelayRoutingMode(rawValue: rawMode),
      case .array(let rawOrder)? = obj["order"]
    else { return nil }
    var order: [String] = []
    let maxOrder = maxSavedOwnRelays + 2
    for item in rawOrder {
      guard let slot = item.stringValue, isPolicySlot(slot), !order.contains(slot) else { continue }
      order.append(slot)
      if order.count >= maxOrder { break }
    }
    return RelayPolicy(mode: mode, order: order)
  }

  /// Extracts the cloud relay group scopes (`g` array) from an unverified `kr1.<payload>.<sig>`
  /// relay token. Returns `nil` if the token is not a well-formed `kr1.` token or omits `g`.
  public static func relayTokenGroups(_ token: String?) -> [RelayGroup]? {
    guard let token, token.hasPrefix(relayTokenPrefix) else { return nil }
    let body = token.dropFirst(relayTokenPrefix.count)
    let parts = body.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 2 else { return nil }
    let payload = String(parts[0])
    let signature = parts[1]
    guard (1...maxRelayTokenPayload).contains(payload.utf8.count), !signature.isEmpty,
      let data = Data(base64URL: payload),
      String(data: data, encoding: .utf8) != nil,
      let json = try? JSONDecoder().decode(JSONValue.self, from: data),
      case .object(let obj) = json
    else { return nil }
    guard let groups = parseRelayGroups(obj["g"]), !groups.isEmpty else { return nil }
    return groups
  }

  /// Effective cloud relay groups for a `kr1.` token, defaulting to `[.community]` when `g` is omitted.
  public static func effectiveRelayTokenGroups(_ token: String?) -> [RelayGroup] {
    relayTokenGroups(token) ?? [.community]
  }
}

/// Cloud relay service tier carried in signed region lists, `kr1.` tokens, and host policies.
public enum RelayGroup: String, Codable, Hashable, Sendable, CaseIterable {
  /// Paid Pro official relay tier (eligible for Remote Desktop traffic).
  case official
  /// Community-sponsored free relay pool (not eligible for Remote Desktop video).
  case community
}

/// Effective tier of a cloud relay endpoint, distinguishing the fallback main relay from regional pools.
public enum RelayPoolTier: String, Codable, Hashable, Sendable, CaseIterable {
  case official
  case community
  case main
}

/// Host-side multi-relay routing mode.
public enum RelayRoutingMode: String, Codable, Hashable, Sendable, CaseIterable {
  /// Follow the configured tier priority order, failing over only on refusal/timeout and failing back.
  case priority
  /// Automatically select the fastest healthy relay across all enabled tiers.
  case auto
}

/// Host routing policy pushed in welcomes, `relay.own` updates, and Pairing v5 codes.
public struct RelayPolicy: Codable, Hashable, Sendable {
  public var mode: RelayRoutingMode
  /// Ordered priority slots (`"official"`, `"community"`, or `"own:<origin>"`).
  public var order: [String]

  public init(mode: RelayRoutingMode = .priority, order: [String] = []) {
    self.mode = mode
    self.order = order
  }
}

/// Why a relay closed a socket, by the code it closed it with.
public enum RelayRefusal: String, Hashable, Sendable, CaseIterable {
  /// A message that is malformed or out of turn.
  case malformed
  /// A host's key, signature or token the relay does not take.
  case unauthorized
  /// A device without a valid token, or signed in to another account than the host's.
  case forbidden
  /// The host is not signed in, did not accept in time, or its control socket went.
  case offline
  /// No sign-in or connect in time.
  case timeout
  /// Another sign-in for the same host took this one's place.
  case replaced
  /// A message over 64 KiB.
  case tooBig = "too_big"
  /// Too many connections, at once or in a minute.
  case tooMany = "too_many"

  public var closeCode: Int {
    switch self {
    case .malformed: 4400
    case .unauthorized: 4401
    case .forbidden: 4403
    case .offline: 4404
    case .timeout: 4408
    case .replaced: 4409
    case .tooBig: 1009
    case .tooMany: 4429
    }
  }

  /// The reason behind a close code, or nil for a close that is not the relay's refusal.
  public init?(closeCode: Int) {
    guard let reason = Self.allCases.first(where: { $0.closeCode == closeCode }) else { return nil }
    self = reason
  }
}

/// What a relay says of itself on `GET /v1`.
public struct RelayInfo: Hashable, Sendable {
  /// What it offers, as `regions` and `relay-tokens`.
  public var features: Set<String>
  /// The relay program's version, which a relay the owner runs says; nil when it says none.
  public var version: String?

  public init(features: Set<String>, version: String? = nil) {
    self.features = features
    self.version = version
  }

  /// A relay's answer to `GET /v1`, `{ relay: "kettu", protocol, regions, features, version }`;
  /// nil for an answer that is no Kettu relay's.
  public init?(json data: Data) {
    guard let info = try? JSONDecoder().decode(JSONValue.self, from: data), info["relay"]?.stringValue == "kettu"
    else { return nil }
    var features = Set<String>()
    if case .array(let list)? = info["features"] { features = Set(list.compactMap(\.stringValue)) }
    let version = info["version"]?.stringValue.flatMap { text in
      text.utf8.count <= 32 && !text.isEmpty
        && text.unicodeScalars.allSatisfy {
          CharacterSet.alphanumerics.contains($0) && $0.isASCII || ".+-".unicodeScalars.contains($0)
        }
        ? text : nil
    }
    self.init(features: features, version: version)
  }
}

extension Relay {
  /// The path the main relay answers what it offers on.
  public static let infoPath = "/v1"
}

/// An owner-hosted relay endpoint advertised by a host alongside or instead of Kettu relays.
public struct OwnRelayEndpoint: Codable, Hashable, Sendable {
  public var id: String?
  public var name: String?
  public var url: String
  public var pin: String?

  public init(url: String, pin: String? = nil, id: String? = nil, name: String? = nil) {
    self.id = id
    self.name = name
    self.url = url
    self.pin = pin
  }

  static func parse(json: JSONValue?) -> OwnRelayEndpoint? {
    guard let json, let rawUrl = json["url"]?.stringValue,
      let origin = Relay.origin(of: rawUrl), origin == rawUrl
    else { return nil }
    let pin = json["pin"]?.stringValue.flatMap {
      origin.hasPrefix("https:") && HostRelay.isPin($0) ? $0 : nil
    }
    let id = json["id"]?.stringValue.flatMap { Relay.isOwnRelayId($0) ? $0 : nil }
    let name = Relay.normalizedOwnRelayName(json["name"]?.stringValue)
    return OwnRelayEndpoint(url: origin, pin: pin, id: id, name: name)
  }
}

/// Where a host is on the relay: its id and its relays' origins, the main one first, as its
/// pairing code or its last welcome said, plus optional self-hosted endpoints, cloud relay groups,
/// and routing policy for dual- and multi-relay hosts.
public struct HostRelay: Codable, Hashable, Sendable {
  public var id: String
  public var urls: [String]
  /// The pin of the first relay's certificate, which alone vouches for it.
  public var pin: String?
  /// The owner's primary own relay endpoint when enabled alongside or instead of Kettu relays.
  public var own: OwnRelayEndpoint?
  /// Multi-relay: enabled self-hosted relay endpoints in host priority order (up to `Relay.maxEnabledOwnRelays`).
  public var owns: [OwnRelayEndpoint]?
  /// Multi-relay: cloud relay groups actively served by the host (`official` / `community`).
  public var groups: [RelayGroup]?
  /// Multi-relay: host routing policy (`mode` and `order` slots).
  public var policy: RelayPolicy?

  public init(
    id: String,
    urls: [String],
    pin: String? = nil,
    own: OwnRelayEndpoint? = nil,
    owns: [OwnRelayEndpoint]? = nil,
    groups: [RelayGroup]? = nil,
    policy: RelayPolicy? = nil
  ) {
    self.id = id
    self.urls = urls
    self.pin = pin
    self.own = own
    self.owns = owns
    self.groups = groups
    self.policy = policy
  }

  /// A welcome's relay, or nil when it is none; the URLs that are not origins are dropped, and a
  /// pin kept only when it is 32 bytes and its origin is https.
  init?(json: JSONValue?) {
    guard let id = json?["id"]?.stringValue, Relay.isHostId(id), case .array(let urls)? = json?["urls"] else {
      return nil
    }
    self.id = id
    self.urls = urls.prefix(Relay.maxRegions * 2).compactMap(\.stringValue).filter { Relay.origin(of: $0) == $0 }
    if let pin = json?["pin"]?.stringValue, Self.isPin(pin), self.urls.first?.hasPrefix("https:") == true {
      self.pin = pin
    }
    var parsedOwns: [OwnRelayEndpoint] = []
    if case .array(let rawOwns)? = json?["owns"] {
      for item in rawOwns {
        guard parsedOwns.count < Relay.maxEnabledOwnRelays,
          let endpoint = OwnRelayEndpoint.parse(json: item),
          !parsedOwns.contains(where: { $0.url == endpoint.url })
        else { continue }
        parsedOwns.append(endpoint)
      }
    }
    let parsedOwn = OwnRelayEndpoint.parse(json: json?["own"])
    self.owns = parsedOwns.isEmpty ? nil : parsedOwns
    self.own = parsedOwn ?? parsedOwns.first
    self.groups = Relay.parseRelayGroups(json?["groups"])
    self.policy = Relay.parseRelayPolicy(json?["policy"])
  }

  private static func isOfficialURL(_ url: String, main: String, officialOrigins: Set<String>) -> Bool {
    if Relay.isTrusted(url, main: main) { return true }
    let normalized = Relay.origin(of: url) ?? url
    return officialOrigins.contains(normalized)
  }

  /// Whether this host advertises any multi-relay metadata (`owns`, `groups`, or `policy`).
  public var hasMultiRelayMetadata: Bool {
    (owns?.count ?? 0) >= 2 || groups != nil || policy != nil
  }

  /// Whether this is solely an owner-hosted relay (no trusted or verified official Kettu relay URL).
  public func isOwn(main: String, officialOrigins: Set<String> = []) -> Bool {
    if urls.isEmpty { return own != nil || !(owns?.isEmpty ?? true) }
    return !urls.contains { Self.isOfficialURL($0, main: main, officialOrigins: officialOrigins) }
  }

  /// Returns all distinct owner-hosted relay endpoints in host priority order from `owns`, `own`,
  /// or legacy own-only `urls`, ignoring any endpoint whose origin is a known official Kettu relay.
  public func ownEndpoints(main: String, officialOrigins: Set<String> = []) -> [OwnRelayEndpoint] {
    var result: [OwnRelayEndpoint] = []
    func appendUnique(_ endpoint: OwnRelayEndpoint?) {
      guard let endpoint, !Self.isOfficialURL(endpoint.url, main: main, officialOrigins: officialOrigins),
        !result.contains(where: { $0.url == endpoint.url })
      else { return }
      result.append(endpoint)
    }
    if let owns {
      for endpoint in owns { appendUnique(endpoint) }
    }
    appendUnique(own)
    if result.isEmpty, isOwn(main: main, officialOrigins: officialOrigins), let first = urls.first {
      appendUnique(OwnRelayEndpoint(url: first, pin: pin))
    }
    return result
  }

  /// Returns the owner's primary own relay endpoint from `owns`, `own`, or legacy own-only `urls`,
  /// ignoring any endpoint whose origin is a known official Kettu relay.
  public func ownEndpoint(main: String, officialOrigins: Set<String> = []) -> OwnRelayEndpoint? {
    ownEndpoints(main: main, officialOrigins: officialOrigins).first
  }

  /// Trusted or verified official Kettu relay origins advertised by the host.
  public func officialURLs(main: String, officialOrigins: Set<String> = []) -> [String] {
    urls.filter { Self.isOfficialURL($0, main: main, officialOrigins: officialOrigins) }
  }

  /// Whether this host advertises at least one trusted or verified official Kettu relay.
  public func usesOfficialRelay(main: String, officialOrigins: Set<String> = []) -> Bool {
    !officialURLs(main: main, officialOrigins: officialOrigins).isEmpty
  }

  /// Whether `text` is a certificate pin: 32 bytes in base64url without padding.
  static func isPin(_ text: String) -> Bool {
    Data(base64URL: text)?.count == 32
  }
}

/// Why the relay did not reach a host that has one.
public enum RelayProblem: String, Hashable, Sendable {
  /// Every relay that answered said the host is not signed in to it.
  case hostOffline = "host_offline"
  /// No relay answered, or one refused for a reason of its own, as too many connections.
  case unreachable
  /// This device is signed in to another account than the host's, or its sign-in is not valid.
  case wrongAccount = "wrong_account"
  /// This device is signed in to no Kettu account, which the relay needs.
  case signedOut = "signed_out"
}
