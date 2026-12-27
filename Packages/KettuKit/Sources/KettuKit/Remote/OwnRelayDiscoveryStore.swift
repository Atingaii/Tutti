import CryptoKit
import Foundation

/// Non-sensitive summary of a saved self-hosted relay discovery entry (safe for UI display; never
/// holds the full access key).
public struct OwnRelayDiscoverySummary: Codable, Hashable, Sendable, Identifiable {
  /// Stable identifier derived from the normalized relay origin.
  public var id: String
  /// Normalized self-hosted relay origin (e.g. `https://relay.example.com`).
  public var url: String
  /// Optional certificate SPKI pin.
  public var pin: String?
  /// Last 4 characters of the saved access key for identification.
  public var keyEnd: String
  /// Masked display text (e.g. `krk_••••1234` or `••••1234`).
  public var maskedKey: String
  /// Optional user-assigned friendly alias for this relay.
  public var alias: String?

  public init(
    id: String? = nil,
    url: String,
    pin: String?,
    keyEnd: String,
    maskedKey: String? = nil,
    alias: String? = nil
  ) {
    let normalized = Relay.origin(of: url) ?? url
    self.id = id ?? Self.stableId(for: normalized)
    self.url = normalized
    self.pin = pin
    self.keyEnd = keyEnd
    self.maskedKey = maskedKey ?? "krk_••••\(keyEnd)"
    self.alias = alias
  }

  /// Deterministic ASCII identifier derived from a normalized relay origin (matches `Relay.isOwnRelayId`).
  public static func stableId(for url: String) -> String {
    let normalized = Relay.origin(of: url) ?? url
    let digest = SHA256.hash(data: Data(normalized.utf8))
    return "r" + digest.prefix(8).map { String(format: "%02x", $0) }.joined()
  }

  /// Whether certificate SPKI pinning is active for this relay.
  public var isPinned: Bool { pin != nil }

  /// Hostname (and non-default port) derived from `url`.
  public var name: String { OwnRelay.name(url) }

  /// Preferred user-facing title: explicit alias when set, otherwise `name`.
  public var displayName: String {
    if let alias, !alias.isEmpty { return alias }
    return name
  }
}

/// Secure Keychain storage for 0...N self-hosted relay discovery links.
///
/// Strict credential isolation:
/// - The index item (`kettu-own-relay-discovery-index`) stores ONLY non-sensitive metadata (`id`,
///   `url`, `pin`, `keyEnd`, `maskedKey`, `alias`) — NEVER any access key.
/// - Each relay's `accessKey` is stored in its own dedicated Keychain item
///   (`kettu-own-relay-discovery-key.<id>`), readable only after first unlock and never backed up.
/// - Legacy single-entry items (`kettu-own-relay-discovery`) are migrated seamlessly on first access.
public final class OwnRelayDiscoveryStore: Sendable {
  private struct LegacyStored: Codable, Hashable, Sendable {
    var url: String
    var key: String
    var pin: String?
  }

  /// Validation errors thrown before writing to the Keychain.
  public enum SaveError: Error, Hashable, Sendable {
    /// Invalid URL format, Kettu official domain, or cleartext HTTP on a non-local host.
    case invalidAddress(OwnRelay.AddressProblem)
    /// Access key is missing or fails format validation.
    case invalidKey
    /// Certificate pin is malformed or paired with a non-HTTPS origin.
    case invalidPin
    /// A discovery entry for this normalized origin already exists.
    case duplicate
    /// Maximum number of saved discovery relays (`maxEntries`) has been reached.
    case limitReached
    /// Referenced discovery relay ID does not exist.
    case notFound
    /// Optional alias exceeds bounds or contains control characters.
    case invalidName
  }

  public static let maxEntries = Relay.maxSavedOwnRelays

  private static let legacyItem = "kettu-own-relay-discovery"
  private static let indexItem = "kettu-own-relay-discovery-index"
  private static let keyItemPrefix = "kettu-own-relay-discovery-key."
  private let store: any SecretStore

  public init(store: any SecretStore = KeychainStore(service: "sh.kettu.ios")) {
    self.store = store
  }

  private static func keyAccount(for id: String) -> String {
    "\(keyItemPrefix)\(id)"
  }

  // MARK: Multi-relay API (0...N entries)

  /// Lists non-sensitive summaries of all saved self-hosted discovery relays in order, migrating
  /// any legacy single-link Keychain item automatically.
  public func list() throws -> [OwnRelayDiscoverySummary] {
    try loadIndexMigratingIfNeeded()
  }

  /// Reads all saved discovery relays paired with their full `OwnRelay.Link` (each access key read
  /// from its own isolated Keychain item). Call ONLY when actively initiating discovery requests.
  public func links() throws -> [(summary: OwnRelayDiscoverySummary, link: OwnRelay.Link)] {
    let entries = try loadIndexMigratingIfNeeded()
    var result: [(summary: OwnRelayDiscoverySummary, link: OwnRelay.Link)] = []
    for entry in entries {
      guard OwnRelay.problem(entry.url) == nil else { continue }
      if let pin = entry.pin, (!entry.url.hasPrefix("https:") || !HostRelay.isPin(pin)) { continue }
      guard let keyData = try store.read(account: Self.keyAccount(for: entry.id)),
        let key = String(data: keyData, encoding: .utf8),
        OwnRelay.isAccessKey(key)
      else { continue }
      let link = OwnRelay.Link(url: entry.url, key: key, pin: entry.pin)
      result.append((entry, link))
    }
    return result
  }

  /// Validates and saves a new self-hosted discovery relay entry to the Keychain.
  @discardableResult
  public func add(_ link: OwnRelay.Link, alias: String? = nil) throws -> OwnRelayDiscoverySummary {
    let normalizedAlias = try validateAlias(alias)
    let (origin, validatedKey, pin) = try validate(link, requireKey: true)
    guard let key = validatedKey else { throw SaveError.invalidKey }
    var entries = try loadIndexMigratingIfNeeded()
    if entries.contains(where: { $0.url == origin }) {
      throw SaveError.duplicate
    }
    guard entries.count < Self.maxEntries else {
      throw SaveError.limitReached
    }
    let summary = Self.summary(url: origin, key: key, pin: pin, alias: normalizedAlias)
    try store.write(Data(key.utf8), account: Self.keyAccount(for: summary.id))
    entries.append(summary)
    try writeIndex(entries)
    return summary
  }

  /// Updates an existing saved discovery relay entry by `id`, preserving its existing isolated
  /// Keychain access key when `link?.key` is nil.
  @discardableResult
  public func update(
    id: String,
    link: OwnRelay.Link? = nil,
    alias: String?? = nil
  ) throws -> OwnRelayDiscoverySummary {
    var entries = try loadIndexMigratingIfNeeded()
    guard let index = entries.firstIndex(where: { $0.id == id }) else {
      throw SaveError.notFound
    }
    let existing = entries[index]
    let nextAlias: String?
    if let alias {
      nextAlias = try validateAlias(alias)
    } else {
      nextAlias = existing.alias
    }

    let nextOrigin: String
    let nextPin: String?
    let nextKey: String
    if let link {
      let (origin, maybeKey, pin) = try validate(link, requireKey: false)
      if entries.enumerated().contains(where: { $0.offset != index && $0.element.url == origin }) {
        throw SaveError.duplicate
      }
      nextOrigin = origin
      nextPin = pin
      if let maybeKey {
        nextKey = maybeKey
      } else {
        guard let existingKeyData = try store.read(account: Self.keyAccount(for: existing.id)),
          let existingKey = String(data: existingKeyData, encoding: .utf8),
          OwnRelay.isAccessKey(existingKey)
        else { throw SaveError.invalidKey }
        nextKey = existingKey
      }
    } else {
      nextOrigin = existing.url
      nextPin = existing.pin
      guard let existingKeyData = try store.read(account: Self.keyAccount(for: existing.id)),
        let existingKey = String(data: existingKeyData, encoding: .utf8),
        OwnRelay.isAccessKey(existingKey)
      else { throw SaveError.invalidKey }
      nextKey = existingKey
    }

    let updated = Self.summary(url: nextOrigin, key: nextKey, pin: nextPin, alias: nextAlias)
    try store.write(Data(nextKey.utf8), account: Self.keyAccount(for: updated.id))
    if updated.id != existing.id {
      try? store.delete(account: Self.keyAccount(for: existing.id))
    }
    entries[index] = updated
    try writeIndex(entries)
    return updated
  }

  /// Removes a single saved discovery relay entry and deletes its isolated Keychain access key.
  public func remove(id: String) throws {
    var entries = try loadIndexMigratingIfNeeded()
    let removed = entries.filter { $0.id == id }
    entries.removeAll { $0.id == id }
    for entry in removed {
      try store.delete(account: Self.keyAccount(for: entry.id))
    }
    try store.delete(account: Self.keyAccount(for: id))
    if entries.isEmpty {
      try store.delete(account: Self.indexItem)
    } else {
      try writeIndex(entries)
    }
  }

  /// Removes every saved discovery relay entry, all isolated access keys, and any legacy item.
  public func clearAll() throws {
    let entries = (try? loadIndexRaw()) ?? []
    for entry in entries {
      try store.delete(account: Self.keyAccount(for: entry.id))
    }
    try store.delete(account: Self.indexItem)
    try store.delete(account: Self.legacyItem)
  }

  // MARK: Backward-compatible single-entry API

  /// Reads the primary saved discovery link from the Keychain (migrating legacy storage if present).
  public func read() throws -> OwnRelay.Link? {
    try links().first?.link
  }

  /// Reads the primary non-sensitive summary for UI display.
  public func summary() throws -> OwnRelayDiscoverySummary? {
    try list().first
  }

  /// Validates and saves a single discovery link, replacing the primary entry (legacy single-link flow).
  @discardableResult
  public func save(_ link: OwnRelay.Link) throws -> OwnRelayDiscoverySummary {
    let (origin, validatedKey, pin) = try validate(link, requireKey: true)
    guard let key = validatedKey else { throw SaveError.invalidKey }
    var entries = try loadIndexMigratingIfNeeded()
    let summary = Self.summary(url: origin, key: key, pin: pin, alias: nil)
    if let existingIdx = entries.firstIndex(where: { $0.url == origin }) {
      let existing = entries[existingIdx]
      let kept = Self.summary(url: origin, key: key, pin: pin, alias: existing.alias)
      try store.write(Data(key.utf8), account: Self.keyAccount(for: kept.id))
      entries[existingIdx] = kept
      try writeIndex(entries)
      return kept
    }
    if entries.count == 1 {
      let old = entries[0]
      try store.write(Data(key.utf8), account: Self.keyAccount(for: summary.id))
      if old.id != summary.id {
        try? store.delete(account: Self.keyAccount(for: old.id))
      }
      entries = [summary]
      try writeIndex(entries)
      return summary
    }
    guard entries.count < Self.maxEntries else { throw SaveError.limitReached }
    try store.write(Data(key.utf8), account: Self.keyAccount(for: summary.id))
    entries.insert(summary, at: 0)
    try writeIndex(entries)
    return summary
  }

  /// Clears all saved self-hosted discovery links from the Keychain.
  public func clear() throws {
    try clearAll()
  }

  /// Builds a non-sensitive summary from a valid `OwnRelay.Link`.
  public static func summary(for link: OwnRelay.Link, alias: String? = nil) -> OwnRelayDiscoverySummary? {
    guard let key = link.key, OwnRelay.isAccessKey(key) else { return nil }
    let origin = Relay.origin(of: link.url) ?? link.url
    return summary(url: origin, key: key, pin: link.pin, alias: alias)
  }

  // MARK: Internal helpers & migration

  private func validateAlias(_ raw: String?) throws -> String? {
    guard let raw else { return nil }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return nil }
    guard let valid = Relay.normalizedOwnRelayName(trimmed) else {
      throw SaveError.invalidName
    }
    return valid
  }

  private func validate(_ link: OwnRelay.Link, requireKey: Bool) throws -> (origin: String, key: String?, pin: String?)
  {
    guard let origin = Relay.origin(of: link.url), origin == link.url else {
      throw SaveError.invalidAddress(.address)
    }
    if let problem = OwnRelay.problem(origin) {
      throw SaveError.invalidAddress(problem)
    }
    let validatedKey: String?
    if let key = link.key {
      guard OwnRelay.isAccessKey(key) else { throw SaveError.invalidKey }
      validatedKey = key
    } else if requireKey {
      throw SaveError.invalidKey
    } else {
      validatedKey = nil
    }
    if let pin = link.pin, (!origin.hasPrefix("https:") || !HostRelay.isPin(pin)) {
      throw SaveError.invalidPin
    }
    return (origin, validatedKey, link.pin)
  }

  private func loadIndexRaw() throws -> [OwnRelayDiscoverySummary]? {
    guard let data = try store.read(account: Self.indexItem) else { return nil }
    return try JSONDecoder().decode([OwnRelayDiscoverySummary].self, from: data)
  }

  private func writeIndex(_ entries: [OwnRelayDiscoverySummary]) throws {
    try store.write(try JSONEncoder().encode(entries), account: Self.indexItem)
  }

  private func loadIndexMigratingIfNeeded() throws -> [OwnRelayDiscoverySummary] {
    if let existing = try loadIndexRaw() {
      return existing
    }
    guard let legacyData = try store.read(account: Self.legacyItem) else {
      return []
    }
    let legacy = try JSONDecoder().decode(LegacyStored.self, from: legacyData)
    guard OwnRelay.problem(legacy.url) == nil, OwnRelay.isAccessKey(legacy.key) else {
      return []
    }
    if let pin = legacy.pin, (!legacy.url.hasPrefix("https:") || !HostRelay.isPin(pin)) {
      return []
    }
    let origin = Relay.origin(of: legacy.url) ?? legacy.url
    let migrated = Self.summary(url: origin, key: legacy.key, pin: legacy.pin, alias: nil)
    try store.write(Data(legacy.key.utf8), account: Self.keyAccount(for: migrated.id))
    try writeIndex([migrated])
    try? store.delete(account: Self.legacyItem)
    return [migrated]
  }

  private static func summary(
    url: String, key: String, pin: String?, alias: String? = nil
  ) -> OwnRelayDiscoverySummary {
    let keyEnd = String(key.suffix(4))
    let masked = key.hasPrefix("krk_") ? "krk_••••\(keyEnd)" : "••••\(keyEnd)"
    return OwnRelayDiscoverySummary(url: url, pin: pin, keyEnd: keyEnd, maskedKey: masked, alias: alias)
  }
}
