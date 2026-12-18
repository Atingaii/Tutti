import Foundation

// Independent binary Data Lane (`role: "data"`) wire constants, message types, relay policies,
// and strict runtime validators matching Kettu's shared Data Lane protocol.

/// Constants for Kettu's encrypted `role: "data"` multiplexed Data Lane.
public enum DataLaneConstants {
  /// Idle timeout before closing a Data Lane with zero active streams (60 s).
  public static let idleTimeout: Duration = .seconds(60)
  /// Default per-stream receive window (512 KiB).
  public static let defaultStreamWindowBytes = 512 * 1024
  /// Maximum per-stream receive window allowed in `lane.open` / `lane.ack` / `lane.credit` (2 MiB).
  public static let maxStreamWindowBytes = 2 * 1024 * 1024
  /// Maximum concurrent active streams on a single Data Lane connection.
  public static let maxStreams = 128
  /// Maximum UTF-8 byte length of JSON-encoded `lane.open.meta` (16 KiB).
  public static let maxMetaBytes = 16 * 1024
  /// Consumed fraction of receive window that triggers a batched `lane.credit` message (25%).
  public static let creditThreshold = 0.25
  /// Default timeout waiting for `lane.ack` after sending `lane.open` (15 s).
  public static let defaultOpenTimeout: Duration = .seconds(15)
  /// Default timeout waiting for `welcome` after sending `hello { role: "data" }` (15 s).
  public static let welcomeTimeout: Duration = .seconds(15)
  /// Direct LAN head-start window before racing own-relay when both exist (300 ms).
  public static let directHeadStart: Duration = .milliseconds(300)
  /// Short direct probe timeout when Control Lane is on official relay and P2P is ready (1.5 s).
  public static let officialRelayDirectTimeout: Duration = .milliseconds(1500)
  /// Maximum payload bytes per `NoiseChannel.Message.bytes` frame.
  public static let bytesPerFrame = NoiseChannel.maxPayload - 4
  /// Transport send-buffer high water mark before awaiting `drained(below:)`.
  public static let transportHighWater = bytesPerFrame * 4
  /// Maximum error message UTF-8 byte length accepted in `lane.ack` / `stream.cancel`.
  public static let maxErrorMessageLength = 1024
}

/// Built-in core services routable over a Data Lane.
public enum CoreLaneService: String, Codable, Hashable, Sendable, CaseIterable {
  case forward
  case inbox
  case ports
  case sync
  case fileTransfer = "file-transfer"
}

/// Logical routing target for a multiplexed Data Lane stream.
public enum LaneTarget: Hashable, Sendable {
  case plugin(pluginId: String, channel: String)
  case core(service: CoreLaneService)

  public var json: JSONValue {
    switch self {
    case .plugin(let pluginId, let channel):
      return [
        "kind": "plugin",
        "pluginId": .string(pluginId),
        "channel": .string(channel),
      ]
    case .core(let service):
      return [
        "kind": "core",
        "service": .string(service.rawValue),
      ]
    }
  }

  public init?(json value: JSONValue?) {
    guard case .object(let obj)? = value, let kind = obj["kind"]?.stringValue else { return nil }
    switch kind {
    case "plugin":
      guard let pluginId = obj["pluginId"]?.stringValue, DataLaneValidation.isValidPluginId(pluginId),
        let channel = obj["channel"]?.stringValue, DataLaneValidation.isValidChannelName(channel)
      else { return nil }
      self = .plugin(pluginId: pluginId, channel: channel)
    case "core":
      guard let raw = obj["service"]?.stringValue, let service = CoreLaneService(rawValue: raw) else {
        return nil
      }
      self = .core(service: service)
    default:
      return nil
    }
  }
}

/// Relay restriction policy enforced when dialing or reusing a Data Lane connection.
public enum DataLaneRelayPolicy: String, Hashable, Sendable {
  /// Allow any relay (official Pro, community pool, primary, or self-hosted).
  case any
  /// Disallow the primary fallback relay; allow regional and self-hosted relays.
  case noMain = "no-main"
  /// Disallow Community Sponsored Pool and primary fallback relays; allow direct/LAN, P2P,
  /// self-hosted relays, and paid Official Relay (Pro). Used by Remote Desktop.
  case noCommunity = "no-community"
  /// Disallow ALL cloud relays (official Pro, community, and main); only LAN/VPN direct,
  /// self-hosted own relay, or P2P allowed.
  case noOfficial = "no-official"

  /// Returns the stricter of two policies (`noOfficial` > `noCommunity` > `noMain` > `any`).
  public func stricter(with other: DataLaneRelayPolicy) -> DataLaneRelayPolicy {
    if self == .noOfficial || other == .noOfficial { return .noOfficial }
    if self == .noCommunity || other == .noCommunity { return .noCommunity }
    if self == .noMain || other == .noMain { return .noMain }
    return .any
  }
}

/// Effective underlying transport path carrying a Data Lane connection.
public enum DataLaneRouteKind: String, Codable, Hashable, Sendable {
  case lanDirect = "lan-direct"
  case direct
  case ssh
  case p2p
  case ownRelay = "own-relay"
  /// Paid Pro Official Relay tier (eligible for Remote Desktop traffic).
  case officialRelay = "official-relay"
  /// Free Community Sponsored Pool relay (blocked for Remote Desktop video).
  case communityRelay = "community-relay"
  /// Primary fallback main relay (blocked for Remote Desktop video).
  case mainRelay = "main-relay"

  public var isOfficialRelay: Bool {
    self == .officialRelay || self == .communityRelay || self == .mainRelay
  }

  public var isCommunityOrMainRelay: Bool {
    self == .communityRelay || self == .mainRelay
  }

  public var isMainRelay: Bool {
    self == .mainRelay
  }

  public func satisfies(_ policy: DataLaneRelayPolicy) -> Bool {
    switch policy {
    case .any: true
    case .noMain: !isMainRelay
    case .noCommunity: !isCommunityOrMainRelay
    case .noOfficial: !isOfficialRelay
    }
  }
}

/// Strict validators for Data Lane wire fields matching the host's runtime guards.
public enum DataLaneValidation {
  public static func isValidStreamId(_ id: UInt32) -> Bool {
    id >= 1
  }

  public static func isInitiatorStreamId(_ id: UInt32) -> Bool {
    id >= 1 && (id & 1) == 1
  }

  public static func isResponderStreamId(_ id: UInt32) -> Bool {
    id >= 1 && (id & 1) == 0
  }

  public static func isValidWindow(_ value: Int) -> Bool {
    value >= 1 && value <= DataLaneConstants.maxStreamWindowBytes
  }

  public static func isValidPluginId(_ value: String) -> Bool {
    let bytes = Array(value.utf8)
    guard (1...64).contains(bytes.count), !value.contains("..") else { return false }
    guard isLowerAlnum(bytes[0]) else { return false }
    return bytes.allSatisfy { b in
      isLowerAlnum(b) || b == 0x2e || b == 0x5f || b == 0x2d  // . _ -
    }
  }

  public static func isValidChannelName(_ value: String) -> Bool {
    let bytes = Array(value.utf8)
    guard (1...64).contains(bytes.count), !value.contains(".."), !value.hasSuffix("/") else {
      return false
    }
    guard isAlnum(bytes[0]) else { return false }
    return bytes.allSatisfy { b in
      isAlnum(b) || b == 0x2e || b == 0x5f || b == 0x2f || b == 0x2d  // . _ / -
    }
  }

  /// Validates that `meta` serializes to UTF-8 JSON no larger than `maxMetaBytes` (16 KiB).
  public static func isValidMeta(_ meta: JSONObject?) -> Bool {
    guard let meta else { return true }
    guard let encoded = try? JSONEncoder().encode(JSONValue.object(meta)) else { return false }
    return encoded.count <= DataLaneConstants.maxMetaBytes
  }

  private static func isLowerAlnum(_ b: UInt8) -> Bool {
    (0x30...0x39).contains(b) || (0x61...0x7a).contains(b)
  }

  private static func isAlnum(_ b: UInt8) -> Bool {
    isLowerAlnum(b) || (0x41...0x5a).contains(b)
  }
}

/// JSON control messages exchanged over an encrypted Data Lane (`role: "data"`).
public enum DataLaneControlMessage: Equatable, Sendable {
  case open(stream: UInt32, target: LaneTarget, initWindow: Int, meta: JSONObject?)
  case ackOk(stream: UInt32, initWindow: Int)
  case ackReject(stream: UInt32, error: HostRequestError?)
  case credit(stream: UInt32, addBytes: Int)
  case end(stream: UInt32)
  case cancel(stream: UInt32, error: HostRequestError?)

  public var json: JSONValue {
    switch self {
    case .open(let stream, let target, let initWindow, let meta):
      var obj: JSONObject = [
        "type": "lane.open",
        "stream": .int(Int(stream)),
        "target": target.json,
        "initWindow": .int(initWindow),
      ]
      if let meta { obj["meta"] = .object(meta) }
      return .object(obj)

    case .ackOk(let stream, let initWindow):
      return [
        "type": "lane.ack",
        "stream": .int(Int(stream)),
        "ok": .bool(true),
        "initWindow": .int(initWindow),
      ]

    case .ackReject(let stream, let error):
      var obj: JSONObject = [
        "type": "lane.ack",
        "stream": .int(Int(stream)),
        "ok": .bool(false),
      ]
      if let error { obj["error"] = Self.encodeError(error) }
      return .object(obj)

    case .credit(let stream, let addBytes):
      return [
        "type": "lane.credit",
        "stream": .int(Int(stream)),
        "addBytes": .int(addBytes),
      ]

    case .end(let stream):
      return [
        "type": "stream.end",
        "stream": .int(Int(stream)),
      ]

    case .cancel(let stream, let error):
      var obj: JSONObject = [
        "type": "stream.cancel",
        "stream": .int(Int(stream)),
      ]
      if let error { obj["error"] = Self.encodeError(error) }
      return .object(obj)
    }
  }

  /// Parses a Data Lane JSON control message, returning `nil` for unknown or malformed messages.
  public init?(json value: JSONValue) {
    guard case .object(let obj) = value, let type = obj["type"]?.stringValue else { return nil }
    switch type {
    case "lane.open":
      guard let stream = Self.parseStreamId(obj["stream"]),
        let target = LaneTarget(json: obj["target"]),
        let initWindow = obj["initWindow"]?.intValue, DataLaneValidation.isValidWindow(initWindow)
      else { return nil }
      var meta: JSONObject?
      if let rawMeta = obj["meta"] {
        guard case .object(let dict) = rawMeta, DataLaneValidation.isValidMeta(dict) else { return nil }
        meta = dict
      }
      self = .open(stream: stream, target: target, initWindow: initWindow, meta: meta)

    case "lane.ack":
      guard let stream = Self.parseStreamId(obj["stream"]),
        let ok = obj["ok"]?.boolValue
      else { return nil }
      if ok {
        guard let initWindow = obj["initWindow"]?.intValue, DataLaneValidation.isValidWindow(initWindow),
          obj["error"] == nil
        else { return nil }
        self = .ackOk(stream: stream, initWindow: initWindow)
      } else {
        guard obj["initWindow"] == nil else { return nil }
        let err: HostRequestError?
        if let rawError = obj["error"] {
          guard let parsed = Self.parseError(rawError) else { return nil }
          err = parsed
        } else {
          err = nil
        }
        self = .ackReject(stream: stream, error: err)
      }

    case "lane.credit":
      guard let stream = Self.parseStreamId(obj["stream"]),
        let addBytes = obj["addBytes"]?.intValue, DataLaneValidation.isValidWindow(addBytes)
      else { return nil }
      self = .credit(stream: stream, addBytes: addBytes)

    case "stream.end":
      guard let stream = Self.parseStreamId(obj["stream"]) else { return nil }
      self = .end(stream: stream)

    case "stream.cancel":
      guard let stream = Self.parseStreamId(obj["stream"]) else { return nil }
      let err: HostRequestError?
      if let rawError = obj["error"] {
        guard let parsed = Self.parseError(rawError) else { return nil }
        err = parsed
      } else {
        err = nil
      }
      self = .cancel(stream: stream, error: err)

    default:
      return nil
    }
  }

  /// Extracts a valid stream ID from an invalid `lane.open` (e.g., unknown target kind) so a responder
  /// can still reject it cleanly with `lane.ack { ok: false, error: unsupported }`.
  public static func invalidLaneOpenStreamId(_ value: JSONValue) -> UInt32? {
    guard case .object(let obj) = value, obj["type"]?.stringValue == "lane.open" else { return nil }
    return parseStreamId(obj["stream"])
  }

  private static func parseStreamId(_ value: JSONValue?) -> UInt32? {
    guard let intVal = value?.intValue, intVal >= 1, let id = UInt32(exactly: intVal) else { return nil }
    return id
  }

  private static func parseError(_ value: JSONValue) -> HostRequestError? {
    guard case .object(let obj) = value,
      let code = obj["code"]?.stringValue, !code.isEmpty,
      let message = obj["message"]?.stringValue, message.utf8.count <= DataLaneConstants.maxErrorMessageLength
    else { return nil }
    return HostRequestError.from(hostError: value, fallbackMessage: message)
  }

  private static func encodeError(_ error: HostRequestError) -> JSONValue {
    var obj: JSONObject = [
      "code": .string(error.code),
      "message": .string(String(error.message.prefix(DataLaneConstants.maxErrorMessageLength))),
    ]
    var data: JSONObject = [:]
    if let reason = error.reason { data["reason"] = .string(reason) }
    if let key = error.key { data["key"] = .string(key) }
    if error.officialRelayRestricted { data["officialRelayRestricted"] = .bool(true) }
    if let p2pReason = error.p2pReason { data["p2pReason"] = .string(p2pReason.rawValue) }
    if let retryAfterMs = error.retryAfterMs { data["retryAfterMs"] = .int(retryAfterMs) }
    if !data.isEmpty { obj["data"] = .object(data) }
    return .object(obj)
  }
}
