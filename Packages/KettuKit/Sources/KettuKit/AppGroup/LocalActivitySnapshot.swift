import Foundation

/// 主 App 写入 App Group 的单台主机本地实时活动快照。
/// `token` 作为随机版本令牌放进 `ContentState.sealed` 标记中，Widget 扩展仅在令牌匹配时渲染，
/// 防止未授权的远程推送伪造本地状态，同时保持与 APNs 密文推送的 `sealed: String` 结构 100% 兼容。
public struct LocalActivityEntry: Codable, Hashable, Sendable {
  public var token: String
  public var appHostId: String
  public var platform: String?
  public var payload: JSONValue

  public init(token: String, appHostId: String, platform: String?, payload: JSONValue) {
    self.token = token
    self.appHostId = appHostId
    self.platform = platform
    self.payload = payload
  }
}

/// Collection of local Live Activity snapshots stored in the App Group container, keyed by app host id.
public struct LocalActivitySnapshot: Codable, Hashable, Sendable {
  public static let attributesPrefix = "local-host:"
  public static let statePrefix = "local:"
  /// Number of recently replaced entries kept per host so in-flight ActivityKit transitions
  /// rendering the prior state token still resolve cleanly.
  public static let maxPreviousEntries = 8
  /// Default retention window for user-dismissed terminal state keys (error/ended/limit).
  public static let dismissRetention: TimeInterval = 45 * 60

  public var entries: [String: LocalActivityEntry]
  /// Recently replaced entries per host, newest first.
  public var previous: [String: [LocalActivityEntry]]
  /// User-dismissed terminal state keys mapped to expiration dates so sync loops do not re-open them.
  public var dismissedKeys: [String: Date]

  private enum CodingKeys: String, CodingKey {
    case entries, previous, dismissedKeys
  }

  public init(
    entries: [String: LocalActivityEntry] = [:],
    previous: [String: [LocalActivityEntry]] = [:],
    dismissedKeys: [String: Date] = [:]
  ) {
    self.entries = entries
    self.previous = previous
    self.dismissedKeys = dismissedKeys
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    entries = try container.decodeIfPresent([String: LocalActivityEntry].self, forKey: .entries) ?? [:]
    previous = try container.decodeIfPresent([String: [LocalActivityEntry]].self, forKey: .previous) ?? [:]
    dismissedKeys = try container.decodeIfPresent([String: Date].self, forKey: .dismissedKeys) ?? [:]
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(entries, forKey: .entries)
    if !previous.isEmpty {
      try container.encode(previous, forKey: .previous)
    }
    if !dismissedKeys.isEmpty {
      try container.encode(dismissedKeys, forKey: .dismissedKeys)
    }
  }

  /// Records a terminal state key as explicitly dismissed by the user until `now + ttl`.
  public mutating func markDismissed(_ key: String, now: Date = .now, ttl: TimeInterval = dismissRetention) {
    guard !key.isEmpty else { return }
    pruneDismissed(now: now)
    dismissedKeys[key] = now.addingTimeInterval(ttl)
  }

  /// Whether `key` is still within its user-dismissed suppression window.
  public func isDismissed(_ key: String, now: Date = .now) -> Bool {
    guard let expiry = dismissedKeys[key] else { return false }
    return expiry > now
  }

  /// Removes expired dismiss markers.
  public mutating func pruneDismissed(now: Date = .now) {
    dismissedKeys = dismissedKeys.filter { $0.value > now }
  }

  /// Replaces the current entry for `hostId` while retaining recent prior tokens for in-flight
  /// renders. When `preservingToken` names a token still referenced by ActivityKit, that entry is
  /// never evicted by the retention cap.
  public mutating func set(_ entry: LocalActivityEntry, for hostId: String, preservingToken: String? = nil) {
    if let existing = entries[hostId], existing.token != entry.token {
      var list = previous[hostId] ?? []
      list.removeAll { $0.token == existing.token || $0.token == entry.token }
      list.insert(existing, at: 0)
      if list.count > Self.maxPreviousEntries {
        let kept =
          if let preservingToken, preservingToken != entry.token,
            let index = list.firstIndex(where: { $0.token == preservingToken }), index >= Self.maxPreviousEntries
          {
            list[index]
          } else {
            nil as LocalActivityEntry?
          }
        list.removeSubrange(Self.maxPreviousEntries...)
        if let kept {
          list[list.count - 1] = kept
        }
      }
      previous[hostId] = list
    }
    entries[hostId] = entry
  }

  /// Removes the current entry and retained history for `hostId`.
  @discardableResult
  public mutating func remove(hostId: String) -> Bool {
    let removedCurrent = entries.removeValue(forKey: hostId) != nil
    let removedPrevious = previous.removeValue(forKey: hostId) != nil
    return removedCurrent || removedPrevious
  }

  /// Resolves a local entry matching both `hostId` and `token`, checking current then retained prior tokens.
  public func entry(hostId: String, token: String) -> LocalActivityEntry? {
    if let current = entries[hostId], current.token == token {
      return current
    }
    return previous[hostId]?.first { $0.token == token }
  }

  /// Generates the attributes marker for a locally started Live Activity.
  public static func attributesMarker(hostId: String) -> String {
    "\(attributesPrefix)\(hostId)"
  }

  /// Parses the app host id from a local attributes marker; returns nil for remote sealed attributes.
  public static func parseAttributesHostId(_ sealed: String) -> String? {
    guard sealed.hasPrefix(attributesPrefix) else { return nil }
    let id = String(sealed.dropFirst(attributesPrefix.count))
    return id.isEmpty ? nil : id
  }

  /// Generates a local state marker binding a host id and a version token.
  public static func stateMarker(hostId: String, token: String) -> String {
    "\(statePrefix)\(hostId):\(token)"
  }

  /// Parses a local state marker using the last colon so host ids containing colons remain valid.
  public static func parseStateMarker(_ sealed: String) -> (hostId: String, token: String)? {
    guard sealed.hasPrefix(statePrefix) else { return nil }
    let body = sealed.dropFirst(statePrefix.count)
    guard let split = body.lastIndex(of: ":") else { return nil }
    let hostId = String(body[..<split])
    let token = String(body[body.index(after: split)...])
    guard !hostId.isEmpty, !token.isEmpty else { return nil }
    return (hostId, token)
  }
}

extension AppGroupFile {
  /// 主 App 本地驱动灵动岛与锁屏卡片的实时活动快照；首次解锁后即可读取，保证锁屏正常展示。
  public static func liveActivity(in folder: URL) -> Self where Value == LocalActivitySnapshot {
    Self(
      url: folder.appending(path: "live-activity.json"),
      protection: .completeFileProtectionUntilFirstUserAuthentication)
  }
}
