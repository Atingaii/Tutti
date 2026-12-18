import CryptoKit
import Foundation
import Synchronization
import os

/// Per-host relay route override controlling how this device routes to a host across
/// self-hosted relays, paid Official Relay (Pro), and Community Sponsored Pool tiers.
public enum RelayRoutePreference: Hashable, Sendable, Codable {
  /// Follow the host's configured routing mode and priority order (default).
  case follow
  /// Automatically pick the fastest healthy relay on this device regardless of host order.
  case auto
  /// Prefer the paid Official Relay (Pro) cloud tier.
  case preferOfficial
  /// Prefer the Community Sponsored Pool cloud tier.
  case preferCommunity
  /// Prefer a specific self-hosted relay identified by its normalized origin.
  case preferOwn(origin: String)
  /// Legacy value: prefer the host's primary self-hosted relay.
  case own
  /// Legacy value: prefer official/cloud Kettu relays.
  case official

  public init?(rawValue: String) {
    let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
    switch trimmed {
    case "follow": self = .follow
    case "auto": self = .auto
    case "prefer:official": self = .preferOfficial
    case "prefer:community": self = .preferCommunity
    case "own": self = .own
    case "official": self = .official
    default:
      if trimmed.hasPrefix("prefer:own:") {
        let rest = String(trimmed.dropFirst("prefer:own:".count))
        guard let origin = Relay.origin(of: rest) else { return nil }
        self = .preferOwn(origin: origin)
      } else {
        return nil
      }
    }
  }

  public var rawValue: String {
    switch self {
    case .follow: "follow"
    case .auto: "auto"
    case .preferOfficial: "prefer:official"
    case .preferCommunity: "prefer:community"
    case .preferOwn(let origin): "prefer:own:\(origin)"
    case .own: "own"
    case .official: "official"
    }
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    let raw = try container.decode(String.self)
    guard let parsed = Self(rawValue: raw) else {
      throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid RelayRoutePreference: \(raw)")
    }
    self = parsed
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(rawValue)
  }

  /// Whether this override forces a specific preferred tier or relay rather than `follow` or `auto`.
  public var isPrefer: Bool {
    switch self {
    case .follow, .auto: false
    case .preferOfficial, .preferCommunity, .preferOwn, .own, .official: true
    }
  }

  /// Canonical policy slot targeted when preferring an explicit tier (`"official"`, `"community"`, or `"own:<origin>"`).
  public var preferredSlot: String? {
    switch self {
    case .preferOfficial: "official"
    case .preferCommunity: "community"
    case .preferOwn(let origin): "own:\(origin)"
    case .follow, .auto, .own, .official: nil
    }
  }
}

/// A host this device can connect to: its name, the public key the handshake checks, and where it
/// was last reachable.
public struct KnownHost: Codable, Hashable, Sendable, Identifiable {
  public var name: String
  /// The host's X25519 public key, 32 bytes.
  public var publicKey: Data
  /// The host's direct addresses, as its last welcome listed them, tried all at once.
  public var addresses: [DirectAddress]
  /// The host's `process.platform`, such as `darwin`, and its Kettu version, as it last said.
  public var platform: String?
  public var version: String?
  /// What the host calls this device, as its welcome or its last rename said.
  public var deviceName: String?
  /// The host said it removed this device, so it is not dialed again; pairing again replaces it.
  public var wasRemoved = false
  /// The host's id on the Kettu relay and its relays, from its pairing code or its last welcome;
  /// nil for a host reached directly alone.
  public var relay: HostRelay?
  /// The relay that last joined the host, asked first next time.
  public var lastRelay: String?
  /// The host's Ed25519 public key, which signs its notifications, as the host said over the
  /// channel; nil until it first did.
  public var signingKey: Data?
  /// The id of the Kettu account the host is signed in to, as its last welcome said; nil for a
  /// host signed in to none, or not heard from since accounts were named.
  public var account: String?
  /// The account this device was signed in to when the host closed it as another account's; the
  /// next welcome clears it.
  public var refusedAccount: String?
  /// Per-host relay route override (`follow`, `auto`, `prefer:*`, or legacy `own`/`official`); defaults to `follow`.
  public var relayRoutePreference: RelayRoutePreference = .follow

  public init(
    name: String, publicKey: Data, addresses: [DirectAddress], platform: String? = nil, version: String? = nil,
    deviceName: String? = nil, relay: HostRelay? = nil, relayRoutePreference: RelayRoutePreference = .follow
  ) {
    self.name = name
    self.publicKey = publicKey
    self.addresses = addresses
    self.platform = platform
    self.version = version
    self.deviceName = deviceName
    self.relay = relay
    self.relayRoutePreference = relayRoutePreference
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    name = try container.decode(String.self, forKey: .name)
    publicKey = try container.decode(Data.self, forKey: .publicKey)
    addresses = try container.decode([DirectAddress].self, forKey: .addresses)
    platform = try container.decodeIfPresent(String.self, forKey: .platform)
    version = try container.decodeIfPresent(String.self, forKey: .version)
    deviceName = try container.decodeIfPresent(String.self, forKey: .deviceName)
    // Files written before these were kept have none.
    wasRemoved = try container.decodeIfPresent(Bool.self, forKey: .wasRemoved) ?? false
    relay = try container.decodeIfPresent(HostRelay.self, forKey: .relay)
    lastRelay = try container.decodeIfPresent(String.self, forKey: .lastRelay)
    signingKey = try container.decodeIfPresent(Data.self, forKey: .signingKey)
    account = try container.decodeIfPresent(String.self, forKey: .account)
    refusedAccount = try container.decodeIfPresent(String.self, forKey: .refusedAccount)
    relayRoutePreference =
      try container.decodeIfPresent(RelayRoutePreference.self, forKey: .relayRoutePreference) ?? .follow
  }

  /// Whether the host belongs to another Kettu account than `signedIn`, the one this device is
  /// signed in to now, so it is folded away rather than listed or dialed. A device signed in to
  /// none lists every host, since a host takes a device of no account on its own network.
  public func belongsElsewhere(signedIn: String?) -> Bool {
    guard let signedIn else { return false }
    if refusedAccount == signedIn { return true }
    guard let account else { return false }
    return account != signedIn
  }

  /// Whether the host is folded only for turning `signedIn` away, its last welcome naming that
  /// account or none: it may have signed back in to it since.
  public func onlyRefused(signedIn: String?) -> Bool {
    guard let signedIn, refusedAccount == signedIn else { return false }
    return account == nil || account == signedIn
  }

  /// The first 16 bytes of the public key's SHA-256 in hex, as the hosts derive a device's id.
  public var id: String { Self.deviceId(publicKey) }

  /// The id the hosts give a key: a host's, or this device's in a host's device list.
  public static func deviceId(_ publicKey: Data) -> String {
    SHA256.hash(data: publicKey).prefix(16).map { String(format: "%02x", $0) }.joined()
  }

  /// The id the host's notifications name it by, which is its id on the relay.
  public var signingId: String? { signingKey.map(Relay.hostId(publicKey:)) }
}

/// The hosts this device knows, kept in a file in the app's container that the system protects
/// until the device is first unlocked.
public final class KnownHostStore: Sendable {
  private struct File: Codable {
    var version = 1
    var hosts: [KnownHost]
  }

  public let file: URL
  private let state: Mutex<[KnownHost]>

  /// `known-hosts.json` in the app's Application Support folder.
  public static var defaultFile: URL {
    URL.applicationSupportDirectory.appending(path: "known-hosts.json")
  }

  public init(file: URL = KnownHostStore.defaultFile) {
    self.file = file
    var hosts: [KnownHost] = []
    if let data = try? Data(contentsOf: file) {
      do {
        hosts = try JSONDecoder().decode(File.self, from: data).hosts
      } catch {
        Logger.remote.error("known-hosts.json is invalid: \(error.localizedDescription)")
      }
    }
    state = Mutex(hosts)
  }

  public var hosts: [KnownHost] { state.withLock { $0 } }

  /// Adds the host, or replaces the one with its key.
  public func save(_ host: KnownHost) throws {
    try update { hosts in
      if let index = hosts.firstIndex(where: { $0.id == host.id }) {
        hosts[index] = host
      } else {
        hosts.append(host)
      }
    }
  }

  public func remove(_ id: String) throws {
    try update { $0.removeAll { $0.id == id } }
  }

  private func update(_ change: (inout [KnownHost]) -> Void) throws {
    try state.withLock { hosts in
      var changed = hosts
      change(&changed)
      let data = try JSONEncoder().encode(File(hosts: changed))
      try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
      hosts = changed
    }
  }
}

extension Logger {
  static let remote = Logger(subsystem: "sh.kettu.ios", category: "remote")
}
