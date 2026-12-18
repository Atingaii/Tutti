import Foundation

// The host's device host, as its `devices.*` requests and `device.*` events carry it. A mobile
// device here is a simulator, emulator or phone that sessions see and drive on the host, not this
// device, which the host knows as a paired device.

/// A step the host or the device still needs before the device can be shown or driven.
public enum MobileDeviceProblem: String, Codable, Hashable, Sendable, CaseIterable {
  case xcodeMissing = "xcode-missing"
  case appleSiliconRequired = "apple-silicon-required"
  case androidSDKMissing = "android-sdk-missing"
  case developerModeOff = "developer-mode-off"
  case notPaired = "not-paired"
  case ddiNotMounted = "ddi-not-mounted"
  case usbRequired = "usb-required"
  case ios27ForInput = "ios-27-for-input"
  case runnerUnsigned = "runner-unsigned"
  case runnerUntrusted = "runner-untrusted"
  case uiAutomationOff = "ui-automation-off"
  case usbDebuggingUnauthorized = "usb-debugging-unauthorized"
  case offline

  /// The problems this version knows, from a list that may hold newer ones.
  static func known(_ raw: [String]?) -> [MobileDeviceProblem] { (raw ?? []).compactMap(Self.init(rawValue:)) }
}

/// Who acts on a device right now.
public struct MobileDeviceOperator: Codable, Hashable, Sendable {
  /// The session whose agent acts on the device, or nil when the user took over.
  public var sessionId: String?
  public var agentName: String?
  /// The user's input took over; agents' calls fail until the user hands back.
  public var user: Bool

  public init(sessionId: String?, agentName: String?, user: Bool) {
    self.sessionId = sessionId
    self.agentName = agentName
    self.user = user
  }
}

/// A mobile device on the host, as the device host lists it (its `DeviceInfo`).
public struct MobileDevice: Codable, Hashable, Sendable, Identifiable {
  public enum Platform: String, Codable, Hashable, Sendable { case ios, android }
  public enum Kind: String, Codable, Hashable, Sendable { case simulator, emulator, physical }
  public enum State: String, Codable, Hashable, Sendable { case booted, booting, shutdown, connected, unavailable }
  public enum Connection: String, Codable, Hashable, Sendable { case usb, network }

  /// `ios-sim:<udid>`, `ios:<udid>`, `android:<serial>`, or `avd:<name>` for an emulator that is
  /// not running.
  public var id: String
  public var platform: Platform
  public var kind: Kind
  public var name: String
  public var osVersion: String?
  public var model: String?
  public var state: State
  public var connection: Connection?
  /// The session that holds the device.
  public var sessionId: String?
  public var operatedBy: MobileDeviceOperator?
  public var problems: [MobileDeviceProblem]
  /// Whether the user can tap and type on its stream now.
  public var input: Bool
  /// The host booted it for a session, so closing it there shuts it down.
  public var bootedByHost: Bool

  enum CodingKeys: String, CodingKey {
    case id, platform, kind, name, osVersion, model, state, connection, sessionId, problems, input, bootedByHost
    case operatedBy = "operator"
  }

  public init(
    id: String, platform: Platform, kind: Kind, name: String, osVersion: String? = nil, model: String? = nil,
    state: State, connection: Connection? = nil, sessionId: String? = nil, operatedBy: MobileDeviceOperator? = nil,
    problems: [MobileDeviceProblem] = [], input: Bool = true, bootedByHost: Bool = false
  ) {
    self.id = id
    self.platform = platform
    self.kind = kind
    self.name = name
    self.osVersion = osVersion
    self.model = model
    self.state = state
    self.connection = connection
    self.sessionId = sessionId
    self.operatedBy = operatedBy
    self.problems = problems
    self.input = input
    self.bootedByHost = bootedByHost
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(String.self, forKey: .id)
    platform = try container.decode(Platform.self, forKey: .platform)
    kind = try container.decode(Kind.self, forKey: .kind)
    name = try container.decode(String.self, forKey: .name)
    osVersion = try container.decodeIfPresent(String.self, forKey: .osVersion)
    model = try container.decodeIfPresent(String.self, forKey: .model)
    state = try container.decode(State.self, forKey: .state)
    // A connection this version does not know is shown as none.
    connection = (try? container.decodeIfPresent(String.self, forKey: .connection)).flatMap(Connection.init(rawValue:))
    sessionId = try container.decodeIfPresent(String.self, forKey: .sessionId)
    operatedBy = try container.decodeIfPresent(MobileDeviceOperator.self, forKey: .operatedBy)
    problems = MobileDeviceProblem.known(try container.decodeIfPresent([String].self, forKey: .problems))
    input = try container.decodeIfPresent(Bool.self, forKey: .input) ?? false
    bootedByHost = try container.decodeIfPresent(Bool.self, forKey: .bootedByHost) ?? false
  }

  /// A simulator or emulator, which the host boots when it is opened and can shut down.
  public var isVirtual: Bool { kind != .physical }

  /// Whether a second finger reaches the device: an iOS simulator takes one.
  public var takesTwoFingers: Bool { platform == .android || kind == .physical }

  /// The devices of a list the host sent; one this version cannot read is left out rather than
  /// failing the list.
  static func list(_ json: JSONValue?) -> [MobileDevice] {
    guard case .array(let items) = json else { return [] }
    return items.compactMap { try? $0.decode(as: MobileDevice.self) }
  }
}

/// What the host can run.
public struct MobileDeviceEnvironment: Codable, Hashable, Sendable {
  /// The host's system, as `darwin`, `linux` or `win32`.
  public var platform: String
  /// iOS simulators and phones can be used: macOS with Xcode.
  public var ios: Bool
  /// iOS simulators can stream: Apple silicon as well.
  public var iosStream: Bool
  public var android: Bool
  public var problems: [MobileDeviceProblem]

  enum CodingKeys: String, CodingKey { case platform, ios, iosStream, android, problems }

  public init(platform: String, ios: Bool, iosStream: Bool, android: Bool, problems: [MobileDeviceProblem] = []) {
    self.platform = platform
    self.ios = ios
    self.iosStream = iosStream
    self.android = android
    self.problems = problems
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    platform = try container.decodeIfPresent(String.self, forKey: .platform) ?? ""
    ios = try container.decodeIfPresent(Bool.self, forKey: .ios) ?? false
    iosStream = try container.decodeIfPresent(Bool.self, forKey: .iosStream) ?? false
    android = try container.decodeIfPresent(Bool.self, forKey: .android) ?? false
    problems = MobileDeviceProblem.known(try container.decodeIfPresent([String].self, forKey: .problems))
  }

  /// The host can run some mobile device.
  public var runsDevices: Bool { ios || android }
}

/// The picture a device streams.
public struct MobileDeviceScreen: Codable, Hashable, Sendable {
  public var width: Int
  public var height: Int
  /// `portrait`, `portrait_upside_down`, `landscape_left` or `landscape_right`.
  public var orientation: String
  /// WebCodecs' codec string, such as `avc1.640033` or `hvc1.1.6.L153.B0`.
  public var codec: String

  public init(width: Int, height: Int, orientation: String, codec: String) {
    self.width = width
    self.height = height
    self.orientation = orientation
    self.codec = codec
  }
}

/// The device's own frame, as Xcode draws its simulator, in portrait and in the frame's points:
/// pictures placed back to front, with the screen over them (the host's `DeviceFrame`).
public struct MobileDeviceChrome: Hashable, Sendable {
  public struct Rect: Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
      self.x = x
      self.y = y
      self.width = width
      self.height = height
    }

    init?(json: JSONValue?) {
      guard let x = json?["x"]?.numberValue, let y = json?["y"]?.numberValue,
        let width = json?["width"]?.numberValue, let height = json?["height"]?.numberValue, width >= 0, height >= 0
      else { return nil }
      self.init(x: x, y: y, width: width, height: height)
    }
  }

  public struct Picture: Hashable, Sendable {
    public var rect: Rect
    /// PNG bytes.
    public var png: Data
  }

  public var width: Double
  public var height: Double
  public var screen: Rect
  /// The screen's corner radii: top left, top right, bottom right, bottom left.
  public var radii: [Double]
  /// Back to front.
  public var pictures: [Picture]

  public struct Malformed: Error, Hashable, Sendable {}

  /// The frame in a `devices.frame` result; nil when the host has none, and the client draws a
  /// plain one. The channel carries each picture as base64.
  public static func read(_ result: JSONValue) throws -> MobileDeviceChrome? {
    guard let frame = result["frame"] else { throw Malformed() }
    if frame == .null { return nil }
    guard let width = frame["width"]?.numberValue, let height = frame["height"]?.numberValue, width > 0, height > 0,
      let screen = Rect(json: frame["screen"]), case .array(let radii)? = frame["radii"], radii.count == 4,
      case .array(let images)? = frame["images"]
    else { throw Malformed() }
    let corners = radii.compactMap(\.numberValue)
    guard corners.count == 4 else { throw Malformed() }
    let pictures = try images.map { image -> Picture in
      guard let rect = Rect(json: image),
        let png = image["png"]?.bytesValue ?? image["png"]?.stringValue.flatMap({ Data(base64Encoded: $0) })
      else { throw Malformed() }
      return Picture(rect: rect, png: png)
    }
    return MobileDeviceChrome(width: width, height: height, screen: screen, radii: corners, pictures: pictures)
  }
}

public enum MobileDeviceButton: String, Codable, Hashable, Sendable, CaseIterable {
  case back, home, recents, lock, volumeDown, volumeUp, rotate

  /// The buttons a device of `platform` has, in the order a pane shows them: back only on Android.
  public static func of(_ platform: MobileDevice.Platform) -> [MobileDeviceButton] {
    platform == .android ? allCases : allCases.filter { $0 != .back }
  }
}

/// What the user does on a device's stream.
public enum MobileDeviceInput: Hashable, Sendable {
  public enum TouchPhase: String, Sendable { case begin, move, end }
  public enum KeyPhase: String, Sendable { case down, up }

  /// `x` and `y` are 0 to 1 within the frame as it is shown.
  case touch(TouchPhase, x: Double, y: Double, finger: Int)
  /// A key that is not text, by its `KeyboardEvent.code`, such as `Enter` or `ArrowLeft`.
  case key(KeyPhase, code: String)
  /// Text the device's keyboard cannot take a key at a time, such as Chinese.
  case text(String)
  case button(MobileDeviceButton)

  public var json: JSONValue {
    switch self {
    case .touch(let phase, let x, let y, let finger):
      let clamp = { (value: Double) in value.isFinite ? min(1, max(0, value)) : 0 }
      return [
        "type": "touch", "phase": .string(phase.rawValue), "x": .double(clamp(x)), "y": .double(clamp(y)),
        "finger": .int(finger),
      ]
    case .key(let phase, let code): return ["type": "key", "phase": .string(phase.rawValue), "code": .string(code)]
    case .text(let text): return ["type": "text", "text": .string(text)]
    case .button(let button): return ["type": "button", "button": .string(button.rawValue)]
    }
  }

  /// The finger of a touch's move.
  var movingFinger: Int? {
    if case .touch(.move, _, _, let finger) = self { finger } else { nil }
  }
}

/// The inputs waiting to go to a device, in the order they happened. One goes at a time so they
/// arrive in order; a move still waiting is replaced by the same finger's next one, so a slow
/// connection sends fewer moves rather than falling behind. Touches begin and end exactly.
public struct MobileDeviceInputQueue: Sendable {
  private var waiting: [MobileDeviceInput] = []

  public init() {}

  public var isEmpty: Bool { waiting.isEmpty }

  public mutating func add(_ input: MobileDeviceInput) {
    if let finger = input.movingFinger,
      let index = waiting.lastIndex(where: { $0.movingFinger == finger }),
      waiting[index...].allSatisfy({ $0.movingFinger != nil })
    {
      waiting[index] = input
      return
    }
    waiting.append(input)
  }

  /// The input to send next.
  public mutating func next() -> MobileDeviceInput? { waiting.isEmpty ? nil : waiting.removeFirst() }
}

/// One frame of a device's stream.
public struct MobileDeviceFrame: Hashable, Sendable {
  public enum Kind: String, Hashable, Sendable {
    /// An avcC (H.264) or hvcC (HEVC) decoder configuration record.
    case description
    /// An access unit that starts a group of pictures.
    case key
    case delta
    /// A JPEG to show before the first decoded frame.
    case seed
  }

  public var deviceId: String
  public var seq: Int
  public var kind: Kind
  public var data: Data

  public init(deviceId: String, seq: Int, kind: Kind, data: Data) {
    self.deviceId = deviceId
    self.seq = seq
    self.kind = kind
    self.data = data
  }
}

public enum MobileDeviceStreamState: String, Hashable, Sendable { case starting, live, stopped, error }

/// An event from the device host.
public enum MobileDeviceEvent: Hashable, Sendable {
  /// Every device on the host, after any change.
  case changed([MobileDevice])
  case screen(deviceId: String, screen: MobileDeviceScreen)
  case frame(MobileDeviceFrame)
  case stream(deviceId: String, state: MobileDeviceStreamState, error: String?)
  /// A session's agent opened a device.
  case opened(deviceId: String, sessionId: String)
  /// This device's port to the device host was lost, and its watches with it.
  case restarted
  case other(type: String)

  public struct Malformed: Error, Hashable, Sendable {
    public var type: String
  }

  /// Whether an event of `type` is the device host's.
  public static func isDeviceEvent(_ type: String) -> Bool { type.hasPrefix("device.") || type.hasPrefix("devices.") }

  /// The channel carries a frame's data as base64.
  public init(json: JSONValue) throws {
    let type = json["type"]?.stringValue ?? ""
    let deviceId = json["deviceId"]?.stringValue
    switch type {
    case "devices.changed":
      guard case .array = json["devices"] else { throw Malformed(type: type) }
      self = .changed(MobileDevice.list(json["devices"]))
    case "device.screen":
      guard let deviceId, let screen = try? (json["screen"] ?? .null).decode(as: MobileDeviceScreen.self) else {
        throw Malformed(type: type)
      }
      self = .screen(deviceId: deviceId, screen: screen)
    case "device.frame":
      guard let deviceId, let seq = json["seq"]?.intValue,
        let kind = json["kind"]?.stringValue.flatMap(MobileDeviceFrame.Kind.init(rawValue:)),
        let encoded = json["data"]?.stringValue, let data = Data(base64Encoded: encoded)
      else { throw Malformed(type: type) }
      self = .frame(MobileDeviceFrame(deviceId: deviceId, seq: seq, kind: kind, data: data))
    case "device.stream":
      guard let deviceId, let state = json["state"]?.stringValue.flatMap(MobileDeviceStreamState.init(rawValue:))
      else { throw Malformed(type: type) }
      self = .stream(deviceId: deviceId, state: state, error: json["error"]?.stringValue)
    case "device.opened":
      guard let deviceId, let sessionId = json["sessionId"]?.stringValue else { throw Malformed(type: type) }
      self = .opened(deviceId: deviceId, sessionId: sessionId)
    case "devices.restarted": self = .restarted
    default: self = .other(type: type)
    }
  }
}

/// The device host's flow control and limits, as its contract sets them.
public enum MobileDeviceFlow {
  /// Frames the host sends before it waits for an acknowledgement; behind that it skips to the
  /// next keyframe.
  public static let window = 8
  /// The longest text input, in UTF-16 units as the host counts them.
  public static let maxText = 4096

  /// Text as the host takes it: in pieces of at most `maxText` UTF-16 units that never split a
  /// character, without the control characters it refuses (all but tab and newline).
  public static func textPieces(_ text: String) -> [String] {
    var pieces: [String] = []
    var piece = ""
    var length = 0
    for character in text {
      let kept = String(String.UnicodeScalarView(character.unicodeScalars.filter(isAllowed)))
      let units = kept.utf16.count
      guard units > 0 else { continue }
      if length + units > maxText, !piece.isEmpty {
        pieces.append(piece)
        piece = ""
        length = 0
      }
      piece += kept
      length += units
    }
    if !piece.isEmpty { pieces.append(piece) }
    return pieces
  }

  private static func isAllowed(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.value {
    case 0x09, 0x0a: true
    case 0x00...0x1f, 0x7f: false
    default: true
    }
  }
}

/// The acknowledgements of one device's frames. The host needs only the latest decoded frame, so
/// at most one acknowledgement waits, and it carries the frame decoded last.
public struct MobileDeviceAcks: Sendable {
  private var waiting: Int?

  public init() {}

  /// A frame was decoded or skipped; true when no acknowledgement waits yet, for the caller to
  /// schedule one.
  public mutating func done(_ seq: Int) -> Bool {
    defer { waiting = seq }
    return waiting == nil
  }

  /// The frame to acknowledge now, once.
  public mutating func take() -> Int? {
    defer { waiting = nil }
    return waiting
  }

  /// Forgets what waits, as when the stream starts again.
  public mutating func reset() { waiting = nil }
}

/// Which frames reach the decoder: after a description, a lost frame or a new watch, only from
/// the next keyframe, since a delta needs the frames before it.
public struct MobileDeviceFrameGate: Sendable {
  public enum Step: Hashable, Sendable {
    /// A new decoder configuration: the decoder is made again from it.
    case configure
    case decode
    case seed
    /// Not decodable yet; acknowledged all the same.
    case skip
  }

  public private(set) var waitingForKey = true

  public init() {}

  public mutating func admit(_ kind: MobileDeviceFrame.Kind) -> Step {
    switch kind {
    case .description:
      waitingForKey = true
      return .configure
    case .seed: return .seed
    case .key:
      waitingForKey = false
      return .decode
    case .delta: return waitingForKey ? .skip : .decode
    }
  }

  /// A frame was lost, as when it failed to decode or the host was asked to start again.
  public mutating func lost() { waitingForKey = true }
}
