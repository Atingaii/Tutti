import Foundation
import Security
import Synchronization

/// Where a secret of the device is kept.
public protocol SecretStore: Sendable {
  func read(account: String) throws -> Data?
  /// Keeps `secret` unless one is there already, and returns the one kept.
  func add(_ secret: Data, account: String) throws -> Data
  /// Keeps `secret` in place of the one there, if any.
  func write(_ secret: Data, account: String) throws
  /// Forgets the secret, if there is one.
  func delete(account: String) throws
}

public struct KeychainError: Error, Hashable, Sendable {
  public var status: OSStatus
}

/// Generic passwords in the Keychain, readable only on this device and only after it was first
/// unlocked, so they never leave it in a backup.
public struct KeychainStore: SecretStore {
  private static let discoveredGroups = Mutex<[String: String]>([:])
  /// Serializes one-time shared access-group discovery so concurrent extension renders never
  /// race on the transient Keychain probe item.
  private static let discoveryLock = Mutex<Void>(())

  public var service: String
  /// Explicit Keychain access group override (for example `<TeamID>.sh.kettu.ios`), when known.
  public var accessGroup: String?
  /// Optional shared access group suffix (for example `sh.kettu.ios`) resolved at runtime from the
  /// process's signed Keychain access group so the app and its extensions share the same item.
  public var sharedAccessGroupSuffix: String?

  public init(service: String, accessGroup: String? = nil, sharedAccessGroupSuffix: String? = nil) {
    self.service = service
    self.accessGroup = accessGroup
    self.sharedAccessGroupSuffix = sharedAccessGroupSuffix
  }

  /// Whether a Keychain item's accessibility attribute needs upgrading to
  /// `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` so extensions can read it on a locked phone.
  static func needsAccessibilityUpgrade(_ currentAccessible: String?) -> Bool {
    currentAccessible != (kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
  }

  /// Extracts `<TeamID>.<suffix>` from a Keychain access group belonging to the app or one of its
  /// extensions (`<TeamID>.<suffix>` or `<TeamID>.<suffix>.<extension>`).
  static func accessGroup(fromDiscoveredGroup group: String?, suffix: String = "sh.kettu.ios") -> String? {
    guard let group, !group.isEmpty, !suffix.isEmpty else { return nil }
    let exactEnding = ".\(suffix)"
    let prefix: Substring
    if group.hasSuffix(exactEnding) {
      prefix = group.dropLast(exactEnding.count)
    } else if let range = group.range(of: ".\(suffix).") {
      prefix = group[..<range.lowerBound]
    } else {
      return nil
    }
    guard !prefix.isEmpty, !prefix.contains("."), !prefix.contains("$(") else { return nil }
    return "\(prefix).\(suffix)"
  }

  private func resolvedAccessGroup(account: String) -> String? {
    if let accessGroup { return accessGroup }
    guard let suffix = sharedAccessGroupSuffix else { return nil }
    if let cached = Self.discoveredGroups.withLock({ $0[suffix] }) {
      return cached
    }
    return Self.discoveryLock.withLock { _ in
      if let cached = Self.discoveredGroups.withLock({ $0[suffix] }) {
        return cached
      }
      guard let discovered = discoverSharedAccessGroup(account: account, suffix: suffix) else { return nil }
      Self.discoveredGroups.withLock { $0[suffix] = discovered }
      return discovered
    }
  }

  /// Discovers the signed process's shared `<TeamID>.<suffix>` Keychain access group at runtime
  /// without relying on Info.plist placeholder expansion (Xcode only substitutes
  /// `$(AppIdentifierPrefix)` in entitlements, not Info.plist).
  private func discoverSharedAccessGroup(account: String, suffix: String) -> String? {
    let existingQuery: [CFString: Any] = [
      kSecClass: kSecClassGenericPassword,
      kSecAttrService: service,
      kSecAttrAccount: account,
      kSecUseDataProtectionKeychain: true,
      kSecReturnAttributes: true,
      kSecMatchLimit: kSecMatchLimitAll,
    ]
    var existingResult: CFTypeRef?
    if SecItemCopyMatching(existingQuery as CFDictionary, &existingResult) == errSecSuccess,
      let rows = existingResult as? [[CFString: Any]]
    {
      for row in rows {
        if let rawGroup = row[kSecAttrAccessGroup] as? String,
          let resolved = Self.accessGroup(fromDiscoveredGroup: rawGroup, suffix: suffix)
        {
          return resolved
        }
      }
    }

    // Fall back to a transient probe item to inspect the default access group granted by the
    // target's signed entitlements, then immediately remove the probe item.
    let probeService = "\(service).access-group-probe"
    let probeAccount = "probe"
    let baseProbe: [CFString: Any] = [
      kSecClass: kSecClassGenericPassword,
      kSecAttrService: probeService,
      kSecAttrAccount: probeAccount,
      kSecUseDataProtectionKeychain: true,
    ]
    defer { _ = SecItemDelete(baseProbe as CFDictionary) }

    var addProbe = baseProbe
    addProbe[kSecValueData] = Data([0])
    addProbe[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    addProbe[kSecAttrSynchronizable] = false
    addProbe[kSecReturnAttributes] = true
    var addResult: CFTypeRef?
    let addStatus = SecItemAdd(addProbe as CFDictionary, &addResult)
    if addStatus == errSecSuccess,
      let attrs = addResult as? [CFString: Any],
      let rawGroup = attrs[kSecAttrAccessGroup] as? String
    {
      return Self.accessGroup(fromDiscoveredGroup: rawGroup, suffix: suffix)
    }
    if addStatus == errSecDuplicateItem {
      var readProbe = baseProbe
      readProbe[kSecReturnAttributes] = true
      readProbe[kSecMatchLimit] = kSecMatchLimitOne
      var readResult: CFTypeRef?
      if SecItemCopyMatching(readProbe as CFDictionary, &readResult) == errSecSuccess,
        let attrs = readResult as? [CFString: Any],
        let rawGroup = attrs[kSecAttrAccessGroup] as? String
      {
        return Self.accessGroup(fromDiscoveredGroup: rawGroup, suffix: suffix)
      }
    }
    return nil
  }

  private func query(_ account: String, group: String?) -> [CFString: Any] {
    var dict: [CFString: Any] = [
      kSecClass: kSecClassGenericPassword,
      kSecAttrService: service,
      kSecAttrAccount: account,
      kSecUseDataProtectionKeychain: true,
    ]
    if let group {
      dict[kSecAttrAccessGroup] = group
    }
    return dict
  }

  private func copyMatching(account: String, group: String?) -> (OSStatus, Data?) {
    var q = query(account, group: group)
    q[kSecReturnData] = true
    q[kSecMatchLimit] = kSecMatchLimitOne
    var result: CFTypeRef?
    let status = SecItemCopyMatching(q as CFDictionary, &result)
    return (status, result as? Data)
  }

  public func read(account: String) throws -> Data? {
    let group = resolvedAccessGroup(account: account)
    let (status, data) = copyMatching(account: account, group: group)
    if status == errSecSuccess, let data { return data }
    if group != nil && (status == errSecItemNotFound || status == errSecMissingEntitlement) {
      let (fallbackStatus, fallbackData) = copyMatching(account: account, group: nil)
      if fallbackStatus == errSecItemNotFound { return nil }
      guard fallbackStatus == errSecSuccess, let fallbackData else { throw KeychainError(status: fallbackStatus) }
      return fallbackData
    }
    if status == errSecItemNotFound { return nil }
    throw KeychainError(status: status)
  }

  private func addItem(_ secret: Data, account: String, group: String?) -> OSStatus {
    var q = query(account, group: group)
    q[kSecValueData] = secret
    q[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    q[kSecAttrSynchronizable] = false
    return SecItemAdd(q as CFDictionary, nil)
  }

  public func add(_ secret: Data, account: String) throws -> Data {
    let group = resolvedAccessGroup(account: account)
    var status = addItem(secret, account: account, group: group)
    if group != nil && status == errSecMissingEntitlement {
      status = addItem(secret, account: account, group: nil)
    }
    if status == errSecDuplicateItem, let kept = try read(account: account) { return kept }
    guard status == errSecSuccess else { throw KeychainError(status: status) }
    return secret
  }

  public func write(_ secret: Data, account: String) throws {
    let group = resolvedAccessGroup(account: account)
    let updates: [CFString: Any] = [
      kSecValueData: secret,
      kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]
    var status = SecItemUpdate(query(account, group: group) as CFDictionary, updates as CFDictionary)
    if group != nil && status == errSecMissingEntitlement {
      status = SecItemUpdate(query(account, group: nil) as CFDictionary, updates as CFDictionary)
    }
    if status == errSecItemNotFound {
      _ = try add(secret, account: account)
      return
    }
    guard status == errSecSuccess else { throw KeychainError(status: status) }
  }

  public func delete(account: String) throws {
    let group = resolvedAccessGroup(account: account)
    let status = SecItemDelete(query(account, group: group) as CFDictionary)
    if group != nil {
      let fallbackStatus = SecItemDelete(query(account, group: nil) as CFDictionary)
      guard fallbackStatus == errSecSuccess || fallbackStatus == errSecItemNotFound || status == errSecSuccess else {
        throw KeychainError(status: fallbackStatus)
      }
      return
    }
    guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
  }

  /// Ensures an existing item is stored in the shared access group with
  /// `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` so extensions can read it on a locked
  /// screen without regenerating the secret.
  public func ensureInAccessGroup(account: String) {
    guard let group = resolvedAccessGroup(account: account) else { return }
    var attrQuery = query(account, group: group)
    attrQuery[kSecReturnAttributes] = true
    attrQuery[kSecMatchLimit] = kSecMatchLimitOne
    var attrResult: CFTypeRef?
    let groupStatus = SecItemCopyMatching(attrQuery as CFDictionary, &attrResult)
    if groupStatus == errSecSuccess {
      let attrs = attrResult as? [CFString: Any]
      let currentAccessible = attrs?[kSecAttrAccessible] as? String
      guard Self.needsAccessibilityUpgrade(currentAccessible) else { return }
      let updateStatus = SecItemUpdate(
        query(account, group: group) as CFDictionary,
        [kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly] as CFDictionary)
      if updateStatus != errSecSuccess {
        // Only recreate the item when the existing secret bytes were safely read into memory first.
        let (readStatus, existingData) = copyMatching(account: account, group: group)
        if readStatus == errSecSuccess, let existingData {
          _ = SecItemDelete(query(account, group: group) as CFDictionary)
          _ = addItem(existingData, account: account, group: group)
        }
      }
      return
    }
    guard groupStatus == errSecItemNotFound else { return }
    let (legacyStatus, legacyData) = copyMatching(account: account, group: nil)
    guard legacyStatus == errSecSuccess, let legacyData else { return }
    _ = addItem(legacyData, account: account, group: group)
  }
}

/// The device's X25519 key, which every host knows it by. It is made on first use and kept in
/// `store`; the private key never leaves the device.
public final class DeviceKeyStore: Sendable {
  /// Process-wide shared key store so extensions and the app reuse the in-memory cached key
  /// across repeated widget/activity renders instead of hitting the Keychain on every redraw.
  public static let shared = DeviceKeyStore()

  private static let account = "device-key"

  private let store: any SecretStore
  private let cached = Mutex<NoiseKeyPair?>(nil)

  public init(
    store: any SecretStore = KeychainStore(service: "cn.sparkon.tutti.ios")
  ) {
    self.store = store
  }

  /// Ensures an existing device key (if already created) is migrated into the shared Keychain
  /// access group with after-first-unlock accessibility. Never generates a new key.
  public func ensureSharedKeychain() {
    if let keychain = store as? KeychainStore {
      keychain.ensureInAccessGroup(account: Self.account)
    }
  }

  public func key() throws -> NoiseKeyPair {
    try cached.withLock { cached in
      if let cached { return cached }
      let raw = try store.read(account: Self.account) ?? store.add(NoiseKeyPair().rawPrivateKey, account: Self.account)
      if let keychain = store as? KeychainStore {
        keychain.ensureInAccessGroup(account: Self.account)
      }
      let key = try NoiseKeyPair(rawPrivateKey: raw)
      cached = key
      return key
    }
  }

  /// The key once the app made it, for an extension, which never makes one; nil before that.
  public func existingKey() throws -> NoiseKeyPair? {
    try cached.withLock { cached in
      if let cached { return cached }
      guard let raw = try store.read(account: Self.account) else { return nil }
      let key = try NoiseKeyPair(rawPrivateKey: raw)
      cached = key
      return key
    }
  }
}
