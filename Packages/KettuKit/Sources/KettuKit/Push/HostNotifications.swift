import Foundation

/// Which of Apple's push services a token belongs to.
public enum ApnsEnvironment: String, Codable, Hashable, Sendable {
  case sandbox, production
}

/// Where a host sends this device's notifications: its APNs token, and the Live Activity's tokens,
/// each its bytes in lowercase hex.
public struct PushTarget: Hashable, Sendable {
  /// The highest Live Activity payload version this client reads: 2 = waiting, error, running, limit
  /// and turn-ended; 3 = a turn-ended that also says its background tasks still run.
  public static let liveActivityVersion = 3

  public var token: String
  public var environment: ApnsEnvironment
  /// Starts a Live Activity by push.
  public var activityStart: String?
  /// Reaches the Live Activity this host started, once it runs.
  public var activityUpdate: String?
  /// Highest Live Activity payload version advertised to the host (nil or 1 = waiting-only, 2 = multi-state,
  /// 3 = multi-state with background tasks).
  public var activityVersion: Int?
  /// Dedicated 32-byte X25519 public key (base64url) used solely for sealing Live Activity envelopes.
  public var activityKey: String?

  public init(
    token: String, environment: ApnsEnvironment, activityStart: String? = nil, activityUpdate: String? = nil,
    activityVersion: Int? = nil, activityKey: String? = nil
  ) {
    self.token = token
    self.environment = environment
    self.activityStart = activityStart
    self.activityUpdate = activityUpdate
    self.activityVersion = activityVersion
    self.activityKey = activityKey
  }

  /// A token's bytes in lowercase hex, as the hosts take it.
  public static func hex(_ token: Data) -> String { token.map { String(format: "%02x", $0) }.joined() }

  var json: JSONValue {
    var target: JSONObject = ["apns": ["token": .string(token), "environment": .string(environment.rawValue)]]
    var activity: JSONObject = [:]
    if let activityStart { activity["start"] = .string(activityStart) }
    if let activityUpdate { activity["update"] = .string(activityUpdate) }
    if let activityVersion { activity["version"] = .int(activityVersion) }
    if let activityKey { activity["key"] = .string(activityKey) }
    if !activity.isEmpty { target["activity"] = .object(activity) }
    return .object(target)
  }
}

/// What this device wants to hear of one host. The host keeps them with the device.
public struct NotificationChoices: Codable, Hashable, Sendable {
  /// A request waits for an answer.
  public var permission = true
  /// A turn ended in a session nobody had in front.
  public var turnEnded = true
  /// A turn failed, a session could not start, or a routine's run failed.
  public var errors = true
  /// A routine's run ended, or the routines paused near a plan limit.
  public var routines = false
  /// Only while the user is not at the host, where the host can tell.
  public var onlyAway = true
  /// Titles and text; without them a notification says only which host needs the user.
  public var details = true
  /// Sessions this device hears nothing of.
  public var muted: [String] = []
  /// A Kettu update is ready on the host. Nil from a host that does not send it.
  public var updates: Bool?
  /// A plan limit window reached 90%, was used up, or reset after it was. Nil from a host that
  /// does not send it.
  public var planLimits: Bool?
  /// Opt-in for running/ended/limit progress updates on v2 Live Activities; false limits the island
  /// to waiting requests and errors.
  public var liveActivityProgress: Bool?
  /// Whether key Live Activity state transitions (waiting, ended, error, limit) play an alert sound.
  public var liveActivitySound: Bool?
  /// Resolved per-scenario sound identifiers (`"kettu-sound-glass.caf"`, `"default"`, `"none"`, or
  /// staged theme filename) synced to the host for remote Live Activity sound alerts.
  public var liveActivitySounds: [String: String]?
  /// A workflow task waits for the user's step, or ended. Nil from a host that does not send it.
  public var tasks: Bool?
  /// A device of the account asks to join the host, or a device joined it. Nil from a host that
  /// does not send it.
  public var device: Bool?

  public init() {}
}

/// `notifications.set`: a new target, none, or the same, and the choices to change.
public struct NotificationsUpdate: Hashable, Sendable {
  public enum Target: Hashable, Sendable {
    case keep, clear
    case set(PushTarget)
  }

  public var target: Target
  public var permission: Bool?
  public var turnEnded: Bool?
  public var errors: Bool?
  public var routines: Bool?
  public var onlyAway: Bool?
  public var details: Bool?
  public var muted: [String]?
  public var updates: Bool?
  public var planLimits: Bool?
  public var liveActivityProgress: Bool?
  public var liveActivitySound: Bool?
  public var liveActivitySounds: [String: String]?
  public var tasks: Bool?
  public var device: Bool?

  public init(
    target: Target = .keep, permission: Bool? = nil, turnEnded: Bool? = nil, errors: Bool? = nil,
    routines: Bool? = nil, onlyAway: Bool? = nil, details: Bool? = nil, muted: [String]? = nil,
    updates: Bool? = nil, planLimits: Bool? = nil, liveActivityProgress: Bool? = nil,
    liveActivitySound: Bool? = nil, liveActivitySounds: [String: String]? = nil, tasks: Bool? = nil,
    device: Bool? = nil
  ) {
    self.target = target
    self.permission = permission
    self.turnEnded = turnEnded
    self.errors = errors
    self.routines = routines
    self.onlyAway = onlyAway
    self.details = details
    self.muted = muted
    self.updates = updates
    self.planLimits = planLimits
    self.liveActivityProgress = liveActivityProgress
    self.liveActivitySound = liveActivitySound
    self.liveActivitySounds = liveActivitySounds
    self.tasks = tasks
    self.device = device
  }

  var json: JSONValue {
    var params: JSONObject = [:]
    switch target {
    case .keep: break
    case .clear: params["target"] = .null
    case .set(let target): params["target"] = target.json
    }
    var choices: JSONObject = [:]
    let switches: [(String, Bool?)] = [
      ("permission", permission), ("turnEnded", turnEnded), ("errors", errors), ("routines", routines),
      ("onlyAway", onlyAway), ("details", details), ("updates", updates), ("planLimits", planLimits),
      ("liveActivityProgress", liveActivityProgress), ("liveActivitySound", liveActivitySound),
      ("tasks", tasks), ("device", device),
    ]
    for (key, value) in switches { if let value { choices[key] = .bool(value) } }
    if let muted { choices["muted"] = .array(muted.map(JSONValue.string)) }
    if let liveActivitySounds {
      choices["liveActivitySounds"] = .object(liveActivitySounds.mapValues(JSONValue.string))
    }
    if !choices.isEmpty { params["choices"] = .object(choices) }
    return .object(params)
  }
}

/// What a host answers `notifications.get` and `notifications.set` with.
public struct NotificationsState: Hashable, Sendable {
  public var choices: NotificationChoices
  /// Whether the host has a target for this device, and which Live Activity tokens.
  public var hasTarget: Bool
  public var hasActivityStart: Bool
  public var hasActivityUpdate: Bool
  /// Highest Live Activity payload version recorded by the host; nil on older hosts.
  public var activityVersion: Int?
  /// Whether the host has a dedicated Live Activity key for this device; nil on older hosts that do not support it.
  public var hasActivityKey: Bool?
  /// Whether the host is signed in to a Kettu account, without which it sends no notifications.
  public var signedIn: Bool
  /// The host's id and its Ed25519 public key, which signs what it sends; the id is checked to be
  /// the key's.
  public var hostId: String
  public var hostKey: Data

  /// The state a host sent, or nil when it is not one or its key does not hash to its id.
  public init?(json: JSONValue) {
    guard let choices = try? (json["choices"] ?? .null).decode(as: NotificationChoices.self),
      case .bool(let apns)? = json["target"]?["apns"], case .bool(let start)? = json["target"]?["activityStart"],
      case .bool(let update)? = json["target"]?["activityUpdate"], case .bool(let signedIn)? = json["signedIn"],
      let id = json["host"]?["id"]?.stringValue, let text = json["host"]?["key"]?.stringValue,
      let key = Data(base64URL: text), key.count == Push.keyBytes, Relay.hostId(publicKey: key) == id
    else { return nil }
    self.choices = choices
    hasTarget = apns
    hasActivityStart = start
    hasActivityUpdate = update
    activityVersion = json["target"]?["activityVersion"]?.intValue
    hasActivityKey =
      if case .bool(let flag) = json["target"]?["activityKey"] { flag } else { nil }
    self.signedIn = signedIn
    hostId = id
    hostKey = key
  }

  /// Whether the host's recorded push target (including Live Activity tokens, version, and key) matches `target`.
  public func matches(_ target: NotificationsUpdate.Target) -> Bool {
    switch target {
    case .keep:
      return true
    case .clear:
      return !hasTarget
    case .set(let target):
      let keyMatches = hasActivityKey.map { $0 == (target.activityKey != nil) } ?? true
      return hasTarget && hasActivityStart == (target.activityStart != nil)
        && hasActivityUpdate == (target.activityUpdate != nil)
        && activityVersion == target.activityVersion
        && keyMatches
    }
  }
}

/// Why a host's notifications could not be read or set.
public enum PushError: Error, Hashable, Sendable {
  /// The host speaks no notifications: it is older than protocol 4, or has no signing key.
  case unsupported
  /// What the host answered is not a state, or names a key that is not its own.
  case invalidState
}
