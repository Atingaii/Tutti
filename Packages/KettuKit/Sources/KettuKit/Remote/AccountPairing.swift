import CryptoKit
import Foundation
import os

/// Pairing with a computer of the same Kettu account without a code, as the hosts define it: the
/// relay lists the account's computers, the device runs Noise IK with the discovery prologue to the
/// listed key, and both sides show a six-digit code built from a commit-then-reveal exchange. The
/// device's user confirms the code matches, which catches a relay that listed a key of its own; the
/// computer's owner adds the device, which shows they control it and want it.
public enum Discovery {
  /// Binds a discovery handshake apart from a paired device's and a code's.
  public static let prologue = Data("kettu-channel/1 discover".utf8)
  /// The bytes of each side's random nonce.
  public static let nonceBytes = 32
  /// The relay feature that lists the account's hosts on `hostsPath`.
  public static let hostsFeature = "hosts"
  public static let hostsPath = "/v1/hosts"
  /// The most hosts the relay lists.
  public static let maxListed = 64
  static let codeContext = Data("kettu-pair-code/1".utf8)
  static let groupCodeContext = Data("kettu-pair-code-group/1".utf8)
  /// The fewest and most computers one code may join.
  public static let groupHosts = 2...16

  /// A new nonce for the device's side of the exchange.
  public static func nonce() -> Data {
    var generator = SystemRandomNumberGenerator()
    return Data((0..<nonceBytes).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
  }

  /// The device's commit to its nonce: its SHA-256, in base64url.
  public static func commit(_ nonce: Data) -> String {
    base64URL(Data(SHA256.hash(data: nonce)))
  }

  /// The code both screens show: the first four bytes of SHA-256 over the context, the handshake's
  /// hash and both nonces, as a big-endian number, modulo a million, in six digits.
  public static func code(handshakeHash: Data, hostNonce: Data, deviceNonce: Data) -> String {
    let digest = Array(SHA256.hash(data: codeContext + handshakeHash + hostNonce + deviceNonce))
    let number = UInt32(digest[0]) << 24 | UInt32(digest[1]) << 16 | UInt32(digest[2]) << 8 | UInt32(digest[3])
    let text = String(number % 1_000_000)
    return String(repeating: "0", count: 6 - text.count) + text
  }

  /// The code for several computers at once: the first four bytes of SHA-256 over its context and,
  /// for each computer in the group's order, its relay id's ASCII bytes, the handshake's hash and
  /// both nonces, as a big-endian number, modulo a million, in six digits. Nil when a part is not
  /// 32 bytes.
  public static func groupCode(_ parts: [(relayId: String, transcript: DiscoveryTranscript)]) -> String? {
    var input = groupCodeContext
    for (relayId, transcript) in parts {
      guard transcript.isWhole else { return nil }
      input += Data(relayId.utf8) + transcript.handshakeHash + transcript.hostNonce + transcript.deviceNonce
    }
    let digest = Array(SHA256.hash(data: input))
    let number = UInt32(digest[0]) << 24 | UInt32(digest[1]) << 16 | UInt32(digest[2]) << 8 | UInt32(digest[3])
    let text = String(number % 1_000_000)
    return String(repeating: "0", count: 6 - text.count) + text
  }

  /// The device's first message on the channel, with the group when it connects several
  /// computers at once.
  public static func commitMessage(_ nonce: Data, group: PairGroup? = nil) -> JSONValue {
    var message: JSONObject = ["type": "pair-commit", "commit": .string(commit(nonce))]
    if let group { message["group"] = group.json }
    return .object(message)
  }

  /// The device's nonce, after which both sides know the code.
  public static func revealMessage(_ nonce: Data) -> JSONValue {
    ["type": "pair-reveal", "nonce": .string(base64URL(nonce))]
  }

  /// The device's user saw the same code on both screens.
  public static let confirmMessage: JSONValue = ["type": "pair-confirm"]

  /// The host's nonce from its answer to the commit; nil for anything else, which ends the exchange.
  public static func hostNonce(_ value: JSONValue) -> Data? {
    guard case .object(let object) = value, object.count == 2, object["type"]?.stringValue == "pair-nonce",
      let text = object["nonce"]?.stringValue, let nonce = fromBase64URL(text), nonce.count == nonceBytes
    else { return nil }
    return nonce
  }

  /// The hosts of `GET /v1/hosts`, or nil when any of it is not what a relay lists.
  public static func listed(_ data: Data) -> [ListedHost]? {
    guard let value = try? JSONDecoder().decode(JSONValue.self, from: data), case .array(let hosts)? = value["hosts"],
      hosts.count <= maxListed
    else { return nil }
    var listed: [ListedHost] = []
    for entry in hosts {
      guard let id = entry["id"]?.stringValue, Relay.isHostId(id), let keyText = entry["key"]?.stringValue,
        let key = fromBase64URL(keyText), key.count == 32, let name = entry["name"]?.stringValue,
        isProfileName(name), let platform = entry["platform"]?.stringValue, isPlatform(platform)
      else { return nil }
      let clientId: String? = entry["clientId"]?.stringValue.flatMap { isClientId($0) ? $0 : nil }
      listed.append(ListedHost(id: id, publicKey: key, name: name, platform: platform, clientId: clientId))
    }
    return listed
  }

  /// A host as one relay lists it.
  public struct ListedHost: Hashable, Sendable {
    public var id: String
    public var publicKey: Data
    public var name: String
    public var platform: String
    /// The host's signed-in client id at the account service when the relay reported it.
    public var clientId: String?

    public init(id: String, publicKey: Data, name: String, platform: String, clientId: String? = nil) {
      self.id = id
      self.publicKey = publicKey
      self.name = name
      self.platform = platform
      self.clientId = clientId
    }
  }

  private static func isProfileName(_ name: String) -> Bool {
    let count = name.utf16.count
    guard count > 0, count <= 64, name == name.trimmingCharacters(in: .whitespaces) else { return false }
    return !name.unicodeScalars.contains { $0.value < 0x20 || (0x7f...0x9f).contains($0.value) }
  }

  private static func isPlatform(_ text: String) -> Bool {
    !text.isEmpty && text.count <= 32
      && text.unicodeScalars.allSatisfy {
        CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789_-").contains($0)
      }
  }

  /// An account client id (`token_family.id`) as the account service and relay tokens carry it:
  /// 1 to 64 ASCII letters, digits, hyphens or underscores.
  private static func isClientId(_ text: String) -> Bool {
    (1...64).contains(text.utf8.count)
      && text.utf8.allSatisfy {
        $0 == 0x2d || $0 == 0x5f || (0x30...0x39).contains($0) || (0x41...0x5a).contains($0)
          || (0x61...0x7a).contains($0)
      }
  }

  static func fromBase64URL(_ text: String) -> Data? {
    guard !text.contains(where: { !($0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_")) }) else {
      return nil
    }
    var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
    return Data(base64Encoded: base64)
  }
}

/// What one discovery exchange settled: the handshake's hash and both nonces, from which both
/// sides work out its code and, with the others of a group, the group's.
public struct DiscoveryTranscript: Hashable, Sendable {
  public var handshakeHash: Data
  public var hostNonce: Data
  public var deviceNonce: Data

  public init(handshakeHash: Data, hostNonce: Data, deviceNonce: Data) {
    self.handshakeHash = handshakeHash
    self.hostNonce = hostNonce
    self.deviceNonce = deviceNonce
  }

  /// The transcript a host's request carries, each part in base64url; nil when one is not 32 bytes.
  public init?(json: JSONValue?) {
    guard let hash = json?["hash"]?.stringValue.flatMap(Discovery.fromBase64URL),
      let host = json?["hostNonce"]?.stringValue.flatMap(Discovery.fromBase64URL),
      let device = json?["deviceNonce"]?.stringValue.flatMap(Discovery.fromBase64URL)
    else { return nil }
    self.init(handshakeHash: hash, hostNonce: host, deviceNonce: device)
    guard isWhole else { return nil }
  }

  var isWhole: Bool {
    handshakeHash.count == 32 && hostNonce.count == Discovery.nonceBytes && deviceNonce.count == Discovery.nonceBytes
  }

  /// The six digits of this exchange alone.
  public var code: String {
    Discovery.code(handshakeHash: handshakeHash, hostNonce: hostNonce, deviceNonce: deviceNonce)
  }
}

/// Several computers a device connects with one code: a random id, and the relay ids of every
/// computer in the batch, sorted, which each host checks names it.
public struct PairGroup: Hashable, Sendable {
  public var id: String
  public var hosts: [String]

  /// A new group for these computers, with 16 random bytes as its id; nil for fewer than 2 or more
  /// than 16.
  public init?(hosts: [String]) {
    var generator = SystemRandomNumberGenerator()
    let bytes = Data((0..<16).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    self.init(id: base64URL(bytes), hosts: hosts)
  }

  public init?(id: String, hosts: [String]) {
    let sorted = Array(Set(hosts)).sorted()
    guard sorted.count == hosts.count, Discovery.groupHosts.contains(sorted.count),
      sorted.allSatisfy(Relay.isHostId), Discovery.fromBase64URL(id)?.count == 16
    else { return nil }
    self.id = id
    self.hosts = sorted
  }

  /// The group a host's request names, nil when it is not one.
  public init?(json: JSONValue?) {
    guard let id = json?["id"]?.stringValue, case .array(let items)? = json?["hosts"] else { return nil }
    let hosts = items.compactMap(\.stringValue)
    guard hosts.count == items.count else { return nil }
    self.init(id: id, hosts: hosts)
  }

  var json: JSONValue { ["id": .string(id), "hosts": .array(hosts.map(JSONValue.string))] }
}

/// A computer of the account this device may pair with, with the relays that listed it.
public struct AccountHost: Hashable, Sendable, Identifiable {
  /// Its id on the relay.
  public var relayId: String
  /// Its X25519 public key, 32 bytes.
  public var publicKey: Data
  public var name: String
  /// As Node.js names it: `darwin`, `win32` or `linux`.
  public var platform: String
  /// The relays that listed it, in the order to try them.
  public var relays: [String]
  /// The relay endpoints that listed it, preserving SPKI pins for verified bare-IP regional nodes.
  public var relayEndpoints: [RelayEndpoint]
  /// The host's signed-in client id at the account service, as the relay verified it; nil from
  /// older relays or hosts signed in without one.
  public var clientId: String?

  public var id: String { relayId }

  /// 是否仅来自自建中继（所有端点均不发送官方账号令牌）。
  public var isOwnRelayOnly: Bool {
    !relayEndpoints.isEmpty && relayEndpoints.allSatisfy { !$0.sendsToken }
  }

  /// 若该电脑完全通过自建中继发现，返回该自建中继源地址；否则返回 nil。
  public var ownRelayOrigin: String? {
    guard isOwnRelayOnly else { return nil }
    return relayEndpoints.first?.origin
  }

  public init(
    relayId: String, publicKey: Data, name: String, platform: String, relays: [String],
    relayEndpoints: [RelayEndpoint]? = nil, clientId: String? = nil
  ) {
    self.relayId = relayId
    self.publicKey = publicKey
    self.name = name
    self.platform = platform
    self.relays = relays
    self.relayEndpoints = relayEndpoints ?? relays.map { RelayEndpoint(origin: $0) }
    self.clientId = clientId
  }
}

/// What listing the account's computers gives.
public enum AccountHosts: Hashable, Sendable {
  case listed([AccountHost])
  /// No Kettu sign-in, or the relay refused it.
  case signedOut
  /// No relay answered.
  case unavailable
}

/// 查询自建中继 `GET /v1/hosts` 的发现结果。
public enum OwnRelayHosts: Hashable, Sendable {
  /// 成功获取可发现电脑列表（已按传入公钥集合过滤已配对电脑）。
  case listed([AccountHost])
  /// 自建中继拒绝访问密钥（401/403），或链接未提供有效访问密钥。
  case keyRefused
  /// 自建中继不支持发现接口（404/501），通常需要升级 kettu-relay。
  case unsupported
  /// 自建中继不可达、链接非法、证书校验失败或响应无效。
  case unreachable
}

/// Aggregated discovery result across 0...N independently queried self-hosted relays.
public struct MultiOwnRelayHosts: Hashable, Sendable {
  /// Per-relay outcome keyed by normalized relay origin (`url`).
  public var perRelay: [String: OwnRelayHosts]
  /// Deduplicated discoverable hosts merged across all reachable own relays (by `relayId`).
  public var hosts: [AccountHost]

  public init(perRelay: [String: OwnRelayHosts] = [:], hosts: [AccountHost] = []) {
    self.perRelay = perRelay
    self.hosts = hosts
  }

  /// Aggregate status matching `OwnRelayHosts` for convenience when displaying a unified summary.
  public var summary: OwnRelayHosts {
    if !hosts.isEmpty { return .listed(hosts) }
    if perRelay.values.contains(where: {
      if case .listed = $0 { return true }; return false
    }) {
      return .listed([])
    }
    if perRelay.values.contains(.keyRefused) { return .keyRefused }
    if perRelay.values.contains(.unsupported) { return .unsupported }
    return .unreachable
  }
}

/// 禁止 HTTP 自动跟随重定向的代理，防止访问密钥或账号令牌随 3xx 响应泄漏到第三方地址。
private final class DiscoveryNoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
  func urlSession(
    _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest
  ) async -> URLRequest? {
    nil
  }
}

extension Discovery {
  /// Endpoint-aware fetcher for `GET /v1/hosts`, supporting SPKI-pinned bare-IP regional nodes.
  public typealias EndpointFetch = @Sendable (RelayEndpoint, URL, String) async throws -> (Int, Data)

  /// Reads `GET /v1/hosts` with this device's token from each relay it may go to, and keeps the
  /// computers this device has not paired with, each once with every relay that listed it.
  /// - Parameters:
  ///   - relays: the relays to ask, the main relay first.
  ///   - paired: the public keys of the computers this device has paired with.
  ///   - fetch: answers a GET with the token as a bearer token, its status and body.
  public static func accountHosts(
    relays: [String], token: String?, paired: Set<Data>,
    fetch: @escaping @Sendable (URL, String) async throws -> (Int, Data) = Discovery.fetch
  ) async -> AccountHosts {
    await accountHosts(
      endpoints: relays.map { RelayEndpoint(origin: $0) },
      token: token,
      paired: paired,
      fetch: { _, url, token in try await fetch(url, token) })
  }

  /// Reads `GET /v1/hosts` with this device's token across `endpoints` (including SPKI-pinned
  /// verified regional IP nodes), merging and deduplicating by relay id while preserving each
  /// endpoint's origin and optional SPKI pin.
  public static func accountHosts(
    endpoints: [RelayEndpoint], token: String?, paired: Set<Data>,
    fetch: @escaping EndpointFetch = Discovery.fetchEndpoint
  ) async -> AccountHosts {
    guard let token else { return .signedOut }
    var uniqueEndpoints: [RelayEndpoint] = []
    for endpoint in endpoints {
      let origin = Relay.origin(of: endpoint.origin) ?? endpoint.origin
      if let existing = uniqueEndpoints.firstIndex(where: { $0.origin == origin }) {
        if uniqueEndpoints[existing].pin == nil, let pin = endpoint.pin {
          uniqueEndpoints[existing].pin = pin
        }
      } else {
        uniqueEndpoints.append(RelayEndpoint(origin: origin, pin: endpoint.pin, sendsToken: endpoint.sendsToken))
      }
    }
    let answers = await withTaskGroup(of: (Int, [ListedHost]?, Bool).self) { group in
      for (index, endpoint) in uniqueEndpoints.enumerated() {
        group.addTask {
          guard let url = URL(string: endpoint.origin + hostsPath),
            let (status, body) = try? await fetch(endpoint, url, token)
          else {
            return (index, nil, false)
          }
          return (index, status == 200 ? listed(body) : nil, status == 401)
        }
      }
      var answers: [(Int, [ListedHost]?, Bool)] = []
      for await answer in group { answers.append(answer) }
      return answers.sorted { $0.0 < $1.0 }
    }
    guard answers.contains(where: { $0.1 != nil }) else {
      return answers.contains(where: \.2) ? .signedOut : .unavailable
    }
    var byId: [String: AccountHost] = [:]
    var order: [String] = []
    for (index, list, _) in answers {
      let endpoint = uniqueEndpoints[index]
      for host in list ?? [] where !paired.contains(host.publicKey) {
        if byId[host.id] != nil {
          if !byId[host.id]!.relays.contains(endpoint.origin) {
            byId[host.id]!.relays.append(endpoint.origin)
            byId[host.id]!.relayEndpoints.append(endpoint)
          } else if let epIdx = byId[host.id]!.relayEndpoints.firstIndex(where: { $0.origin == endpoint.origin }),
            byId[host.id]!.relayEndpoints[epIdx].pin == nil, let pin = endpoint.pin
          {
            byId[host.id]!.relayEndpoints[epIdx].pin = pin
          }
          if byId[host.id]!.clientId == nil, let clientId = host.clientId {
            byId[host.id]!.clientId = clientId
          }
          continue
        }
        byId[host.id] = AccountHost(
          relayId: host.id, publicKey: host.publicKey, name: host.name, platform: host.platform,
          relays: [endpoint.origin], relayEndpoints: [endpoint], clientId: host.clientId)
        order.append(host.id)
      }
    }
    return .listed(order.compactMap { byId[$0] })
  }

  /// 使用自建中继访问密钥请求 `GET /v1/hosts` 列出可发现电脑（免官方账号）。
  /// 严格校验地址非 Kettu 官方域名且非明文公网 HTTP，禁止重定向并在存在指纹时强制 SPKI 锁定。
  public static func ownRelayHosts(
    link: OwnRelay.Link, paired: Set<Data>,
    fetch: @escaping EndpointFetch = Discovery.fetchEndpoint
  ) async -> OwnRelayHosts {
    guard OwnRelay.problem(link.url) == nil else { return .unreachable }
    guard let key = link.key, OwnRelay.isAccessKey(key) else { return .keyRefused }
    if let pin = link.pin, (!link.url.hasPrefix("https:") || !HostRelay.isPin(pin)) {
      return .unreachable
    }
    let endpoint = RelayEndpoint(origin: link.url, pin: link.pin, sendsToken: false)
    guard let url = URL(string: link.url + hostsPath) else { return .unreachable }
    let status: Int
    let body: Data
    do {
      (status, body) = try await fetch(endpoint, url, key)
    } catch {
      return .unreachable
    }
    switch status {
    case 401, 403:
      return .keyRefused
    case 404, 501:
      return .unsupported
    case 200:
      guard let hosts = listed(body) else { return .unreachable }
      var seenIds = Set<String>()
      var result: [AccountHost] = []
      for host in hosts where !paired.contains(host.publicKey) {
        guard seenIds.insert(host.id).inserted else { continue }
        result.append(
          AccountHost(
            relayId: host.id, publicKey: host.publicKey, name: host.name, platform: host.platform,
            relays: [link.url], relayEndpoints: [endpoint], clientId: host.clientId))
      }
      return .listed(result)
    default:
      return .unreachable
    }
  }

  /// Queries multiple self-hosted relays independently — sending EACH relay ONLY its own access
  /// key — and merges/deduplicates discovered hosts by `relayId` while preserving all own relay
  /// endpoints (and their SPKI pins) that advertised each host.
  public static func ownRelayHosts(
    links: [OwnRelay.Link], paired: Set<Data>,
    fetch: @escaping EndpointFetch = Discovery.fetchEndpoint
  ) async -> MultiOwnRelayHosts {
    guard !links.isEmpty else { return MultiOwnRelayHosts() }
    var uniqueLinks: [OwnRelay.Link] = []
    for link in links {
      let origin = Relay.origin(of: link.url) ?? link.url
      if !uniqueLinks.contains(where: { (Relay.origin(of: $0.url) ?? $0.url) == origin }) {
        uniqueLinks.append(OwnRelay.Link(url: origin, key: link.key, pin: link.pin))
      }
    }
    let answers = await withTaskGroup(of: (Int, String, OwnRelayHosts).self) { group in
      for (index, link) in uniqueLinks.enumerated() {
        group.addTask {
          let outcome = await ownRelayHosts(link: link, paired: paired, fetch: fetch)
          return (index, link.url, outcome)
        }
      }
      var list: [(Int, String, OwnRelayHosts)] = []
      for await item in group { list.append(item) }
      return list.sorted { $0.0 < $1.0 }
    }

    var perRelay: [String: OwnRelayHosts] = [:]
    var byId: [String: AccountHost] = [:]
    var order: [String] = []
    for (_, origin, outcome) in answers {
      perRelay[origin] = outcome
      guard case .listed(let hosts) = outcome else { continue }
      for host in hosts {
        if var existing = byId[host.relayId] {
          for endpoint in host.relayEndpoints where !endpoint.sendsToken {
            if !existing.relays.contains(endpoint.origin) {
              existing.relays.append(endpoint.origin)
              existing.relayEndpoints.append(endpoint)
            } else if let idx = existing.relayEndpoints.firstIndex(where: { $0.origin == endpoint.origin }),
              existing.relayEndpoints[idx].pin == nil, let pin = endpoint.pin
            {
              existing.relayEndpoints[idx].pin = pin
            }
          }
          if existing.clientId == nil, let clientId = host.clientId {
            existing.clientId = clientId
          }
          byId[host.relayId] = existing
        } else {
          byId[host.relayId] = host
          order.append(host.relayId)
        }
      }
    }
    return MultiOwnRelayHosts(perRelay: perRelay, hosts: order.compactMap { byId[$0] })
  }

  public static let fetchEndpoint: EndpointFetch = { endpoint, url, token in
    if let pin = endpoint.pin {
      let path = url.path.isEmpty ? hostsPath : url.path
      let response = try await RelayPin.get(
        origin: endpoint.origin,
        path: path,
        pin: pin,
        headers: ["Authorization": "Bearer \(token)", "Accept": "application/json"],
        timeout: .seconds(10))
      return (response.statusCode, response.body)
    }
    return try await fetch(url, token)
  }

  public static let fetch: @Sendable (URL, String) async throws -> (Int, Data) = { url, token in
    var request = URLRequest(url: url, timeoutInterval: 10)
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    let (data, response) = try await URLSession.shared.data(for: request, delegate: DiscoveryNoRedirects())
    return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
  }
}

/// Why pairing with a computer of the account ended without it.
public enum AccountPairingFailure: String, Hashable, Sendable {
  /// Not signed in, or the relay took the sign-in no longer.
  case signedOut = "signed_out"
  /// The relay joins only devices of the computer's account.
  case wrongAccount = "wrong_account"
  /// The computer is not on the relay, or no longer lets devices find it.
  case hostOffline = "host_offline"
  case unreachable
  /// The computer's owner did not add this device.
  case rejected
  /// Another device is asking the computer now.
  case busy
  /// The computer takes no request for a while after several that ended without one.
  case coolingDown = "cooling_down"
  case updateClient = "update_client"
  case updateHost = "update_host"
  /// The computer is signed in to another Kettu account than this device.
  case otherAccount = "other_account"
  /// The request expired, was closed on the computer, or the codes did not match.
  case void
  /// The computer added this device, but this device could not keep it.
  case notSaved = "not_saved"
}

/// One pairing with a computer of the account: the relay joins this device to it, the discovery
/// handshake and the code's exchange follow, then the hello; the user says whether the codes match
/// and the computer's owner adds the device, after which the computer is kept in `store`. The
/// connection then ends, and the app connects to the computer as to any it knows.
public actor AccountPairing {
  public enum Step: Hashable, Sendable {
    case connecting
    /// The code both screens show; `matched` once this device's user said so.
    case compare(code: String, matched: Bool)
    case added(KnownHost)
    case failed(AccountPairingFailure)
  }

  /// Opens a connection to the computer, and names the relay it went through.
  public typealias Connect = @Sendable () async throws -> (any Transport, String)

  /// The connection failed before the handshake; `failure` says why.
  public struct Unreached: Error {
    public var failure: AccountPairingFailure
    public init(_ failure: AccountPairingFailure) { self.failure = failure }
  }

  private let host: AccountHost
  private let group: PairGroup?
  private let device: PairingDevice
  private let client: ClientInfo
  private let deviceKey: @Sendable () throws -> NoiseKeyPair
  private let store: KnownHostStore?
  private let mainRelay: String
  private let connect: Connect
  private let continuation: AsyncStream<Step>.Continuation
  private let stream: AsyncStream<Step>
  private var task: Task<Void, Never>?
  private var transport: (any Transport)?
  private var channel: NoiseChannel?
  private var code: String?
  /// What the exchange settled, once the code is known.
  public private(set) var transcript: DiscoveryTranscript?
  private var matched = false
  private var done = false

  /// - Parameter group: the computers this one is connected with under one code, its own among them.
  public init(
    host: AccountHost, group: PairGroup? = nil, device: PairingDevice, client: ClientInfo,
    deviceKey: @escaping @Sendable () throws -> NoiseKeyPair, store: KnownHostStore?,
    mainRelay: String = Relay.main, connect: @escaping Connect
  ) {
    self.host = host
    self.group = group
    self.device = device
    self.client = client
    self.deviceKey = deviceKey
    self.store = store
    self.mainRelay = mainRelay
    self.connect = connect
    (stream, continuation) = AsyncStream.makeStream()
  }

  /// Joins through the relays that listed the computer, with this device's relay token; a token
  /// a relay refused gets one more try with a fresh one.
  public init(
    host: AccountHost, group: PairGroup? = nil, device: PairingDevice, client: ClientInfo,
    deviceKey: @escaping @Sendable () throws -> NoiseKeyPair, store: KnownHostStore?,
    relay access: RemoteChannel.RelayAccess,
    timeout: Duration = .seconds(15)
  ) {
    let endpoints = host.relayEndpoints.isEmpty ? host.relays.map { RelayEndpoint(origin: $0) } : host.relayEndpoints
    let ownOnly = !endpoints.isEmpty && endpoints.allSatisfy { !$0.sendsToken }
    let (relays, id) = (endpoints, host.relayId)
    self.init(
      host: host, group: group, device: device, client: client, deviceKey: deviceKey, store: store,
      mainRelay: access.main
    ) {
      if ownOnly {
        // 纯自建中继免账号拨号：不受官方中继开关限制，绝不读取或发送官方令牌，且拒绝码不映射为账号错误。
        let result = try await Relay.dial(
          relays: relays, id: id, token: nil, timeout: timeout, stagger: access.stagger, open: access.open)
        switch result {
        case .joined(let socket, let origin): return (RelayTransport(socket), origin)
        case .offline: throw Unreached(.hostOffline)
        case .forbidden, .unauthorized, .refused, .unreachable: throw Unreached(.unreachable)
        }
      }
      guard access.allowed() else { throw Unreached(.unreachable) }
      guard let token = await access.token(nil) else { throw Unreached(.signedOut) }
      let dial = { (token: String) in
        try await Relay.dial(
          relays: relays, id: id, token: token, timeout: timeout, stagger: access.stagger, open: access.open)
      }
      var result = try await dial(token)
      if result.isOfficialAuthRefusal, let fresh = await access.token(token), fresh != token {
        result = try await dial(fresh)
      }
      switch result {
      case .joined(let socket, let origin): return (RelayTransport(socket), origin)
      case .offline: throw Unreached(.hostOffline)
      case .forbidden: throw Unreached(.wrongAccount)
      case .unauthorized: throw Unreached(.signedOut)
      case .refused, .unreachable: throw Unreached(.unreachable)
      }
    }
  }

  /// The pairing's steps; the first call starts it. Cancelling the task that reads them cancels
  /// the pairing.
  public nonisolated func steps() -> AsyncStream<Step> {
    continuation.onTermination = { [weak self] termination in
      // `.finished` is this actor ending the stream itself, with nothing left to cancel.
      guard case .cancelled = termination else { return }
      Task { await self?.cancel() }
    }
    Task { await start() }
    return stream
  }

  private func start() {
    guard task == nil, !done else { return }
    continuation.yield(.connecting)
    task = Task { await run() }
  }

  /// Whether this device's user saw the same code as the computer; false ends the pairing.
  public func match(_ match: Bool) {
    guard !done else { return }
    guard match else { return fail(.void) }
    guard let code, !matched, var channel, let transport else { return }
    do {
      for frame in try channel.seal(.json(Discovery.confirmMessage)) { try transport.send(frame) }
      self.channel = channel
      matched = true
      continuation.yield(.compare(code: code, matched: true))
    } catch {
      fail(.unreachable)
    }
  }

  /// The sheet or box closed: a pairing the computer has not added ends, and its request with it.
  public func cancel() {
    guard !done else { return }
    done = true
    task?.cancel()
    transport?.close()
    continuation.finish()
  }

  private func run() async {
    let opened: (any Transport, String)
    do {
      opened = try await connect()
    } catch let unreached as Unreached {
      return fail(unreached.failure)
    } catch {
      return fail(.unreachable)
    }
    let (transport, origin) = opened
    guard !done else { return transport.close() }
    self.transport = transport
    do {
      var handshake = try NoiseHandshake(
        pattern: .ik, role: .initiator(remoteStaticKey: host.publicKey), staticKey: try deviceKey(),
        prologue: Discovery.prologue)
      try transport.send(try handshake.writeMessage())
      let reply: Data
      do {
        reply = try await transport.receive()
      } catch {
        // A computer that drops the handshake no longer lets devices find it, or is signed out.
        return fail(.hostOffline)
      }
      _ = try handshake.readMessage(reply)
      let hash = try handshake.handshakeHash
      var channel = NoiseChannel(ciphers: try handshake.split())
      let nonce = Discovery.nonce()
      for frame in try channel.seal(.json(Discovery.commitMessage(nonce, group: group))) { try transport.send(frame) }
      var hostNonce: Data?
      while hostNonce == nil {
        guard case .json(let value)? = try channel.open(try await transport.receive()) else { continue }
        // A computer that ends the request says why first, then closes the connection.
        if value["type"]?.stringValue == "closing" {
          lastClosing = value["reason"]?.stringValue
          continue
        }
        guard let nonce = Discovery.hostNonce(value) else { return fail(.void) }
        hostNonce = nonce
      }
      for frame in try channel.seal(.json(Discovery.revealMessage(nonce))) { try transport.send(frame) }
      let transcript = DiscoveryTranscript(handshakeHash: hash, hostNonce: hostNonce!, deviceNonce: nonce)
      let code = transcript.code
      for frame in try channel.seal(.json(helloMessage(client, pairing: device, deviceListWatch: true))) {
        try transport.send(frame)
      }
      guard !done else { return }
      self.channel = channel
      self.code = code
      self.transcript = transcript
      continuation.yield(.compare(code: code, matched: false))
      try await waitForWelcome(transport, origin: origin)
    } catch {
      guard !done else { return }
      Logger(subsystem: "sh.kettu.ios", category: "remote").debug(
        "Pairing with a computer of the account ended: \(String(describing: error))")
      fail(lastClosing.map(Self.failure) ?? .void)
    }
  }

  /// The closing reason the computer gave last, kept for when its connection ends.
  private var lastClosing: String?

  private func waitForWelcome(_ transport: any Transport, origin: String) async throws {
    while !done {
      let frame = try await transport.receive()
      guard var channel = self.channel else { return }
      let message = try channel.open(frame)
      self.channel = channel
      guard case .json(let value)? = message else { continue }
      if value["type"]?.stringValue == "closing" {
        lastClosing = value["reason"]?.stringValue
        continue
      }
      if value["type"]?.stringValue == "welcome" {
        guard matched else {
          Logger(subsystem: "sh.kettu.ios", category: "remote").warning(
            "Rejected premature welcome before 6-digit code confirmation")
          return fail(.void)
        }
      }
      guard let welcome = Welcome(json: value) else { continue }
      guard matched else {
        Logger(subsystem: "sh.kettu.ios", category: "remote").warning(
          "Rejected premature welcome before 6-digit code confirmation")
        return fail(.void)
      }
      return added(welcome, via: origin)
    }
  }

  private func added(_ welcome: Welcome, via origin: String) {
    guard !done else { return }
    guard matched else { return fail(.void) }
    let fallbackRelay: HostRelay
    if let own = host.relayEndpoints.first(where: { !$0.sendsToken && $0.origin == origin })
      ?? (host.isOwnRelayOnly ? host.relayEndpoints.first : nil)
    {
      // Self-hosted fallback: keep ONLY self-hosted own endpoints with pins, never official mainRelay.
      let ownList = host.relayEndpoints.filter { !$0.sendsToken }.map {
        OwnRelayEndpoint(url: $0.origin, pin: $0.pin)
      }
      let primary = OwnRelayEndpoint(url: own.origin, pin: own.pin)
      let orderedOwns = [primary] + ownList.filter { $0.url != primary.url }
      fallbackRelay = HostRelay(
        id: host.relayId,
        urls: [],
        pin: nil,
        own: primary,
        owns: orderedOwns.count > 1 ? orderedOwns : nil)
    } else {
      let fallbackUrls = host.relayEndpoints.filter { $0.sendsToken && $0.pin == nil }.map(\.origin)
      fallbackRelay = HostRelay(id: host.relayId, urls: fallbackUrls.isEmpty ? [mainRelay] : fallbackUrls)
    }
    var known = KnownHost(
      name: welcome.name, publicKey: host.publicKey, addresses: welcome.addresses, platform: welcome.platform,
      version: welcome.hostVersion, deviceName: welcome.deviceName,
      relay: welcome.relay ?? fallbackRelay)
    known.lastRelay = origin
    known.account = welcome.account
    do {
      try store?.save(known)
    } catch {
      return fail(.notSaved)
    }
    done = true
    transport?.close()
    continuation.yield(.added(known))
    continuation.finish()
  }

  private func fail(_ failure: AccountPairingFailure) {
    guard !done else { return }
    done = true
    task?.cancel()
    transport?.close()
    continuation.yield(.failed(failure))
    continuation.finish()
  }

  /// What the computer's closing reason means for this pairing, as the hosts word it.
  static func failure(_ reason: String) -> AccountPairingFailure {
    switch reason {
    case "rejected": .rejected
    case "busy": .busy
    case "cooling_down": .coolingDown
    case "update_client": .updateClient
    case "update_host": .updateHost
    case "other_account": .otherAccount
    case "remote_off", "stopping", "unavailable": .hostOffline
    default: .void
    }
  }
}
