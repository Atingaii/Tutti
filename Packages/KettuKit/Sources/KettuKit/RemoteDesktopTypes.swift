import Foundation

// Typed models, events, flow-control gates, sticky modifier state, and trackpad/viewport math for
// a paired desktop host's `remoteDesktop.*` requests and events.

/// Quality tiers for a remote desktop video stream.
public enum RemoteDesktopQuality: String, Codable, Hashable, Sendable, CaseIterable {
  case auto
  case smooth
  case crisp
  case native
}

/// Interactive permission mode of a remote desktop viewer session.
public enum RemoteDesktopMode: String, Codable, Hashable, Sendable {
  case control
  case view
}

/// Wire video codec negotiated for a remote desktop viewer session.
public enum RemoteDesktopCodec: String, Codable, Hashable, Sendable {
  case h264
  case jpeg
}

/// Transport route used by an active remote desktop controller.
public enum RemoteDesktopVia: String, Codable, Hashable, Sendable {
  case direct
  case p2p
  case relay
  case local

  public init(from decoder: any Decoder) throws {
    let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
    self = Self(rawValue: raw) ?? .relay
  }
}

/// Effective viewer transport route classification for telemetry and diagnostics HUD.
public enum RemoteDesktopRouteKind: String, Codable, Hashable, Sendable {
  case lanDirect = "lan-direct"
  case direct
  case p2p
  case ownRelay = "own-relay"
  case officialRelay = "official-relay"
  case ssh
  case local
  case relay

  public init(dataLaneRoute: DataLaneRouteKind) {
    switch dataLaneRoute {
    case .lanDirect: self = .lanDirect
    case .direct: self = .direct
    case .ssh: self = .ssh
    case .p2p: self = .p2p
    case .ownRelay: self = .ownRelay
    case .officialRelay: self = .officialRelay
    case .communityRelay, .mainRelay: self = .relay
    }
  }
}

/// Breakdown of IDR keyframe generation reasons reported in `session.stats`.
public struct RemoteDesktopIdrReasons: Codable, Hashable, Sendable {
  public var initial: Int
  public var reconfigure: Int
  public var viewerRequest: Int
  public var postEncodeDrop: Int

  public init(initial: Int = 0, reconfigure: Int = 0, viewerRequest: Int = 0, postEncodeDrop: Int = 0) {
    self.initial = initial
    self.reconfigure = reconfigure
    self.viewerRequest = viewerRequest
    self.postEncodeDrop = postEncodeDrop
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    initial = try container.decodeIfPresent(Int.self, forKey: .initial) ?? 0
    reconfigure = try container.decodeIfPresent(Int.self, forKey: .reconfigure) ?? 0
    viewerRequest = try container.decodeIfPresent(Int.self, forKey: .viewerRequest) ?? 0
    postEncodeDrop = try container.decodeIfPresent(Int.self, forKey: .postEncodeDrop) ?? 0
  }
}

/// Per-stage frame pipeline timings (milliseconds) reported by the host encoder in `session.stats`.
public struct RemoteDesktopFrameTiming: Codable, Hashable, Sendable {
  public var captureToEncodeMs: Double
  public var encodeMs: Double
  public var encodeToSendMs: Double
  public var sendMs: Double

  public init(
    captureToEncodeMs: Double = 0,
    encodeMs: Double = 0,
    encodeToSendMs: Double = 0,
    sendMs: Double = 0
  ) {
    self.captureToEncodeMs = captureToEncodeMs
    self.encodeMs = encodeMs
    self.encodeToSendMs = encodeToSendMs
    self.sendMs = sendMs
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    captureToEncodeMs = try container.decodeIfPresent(Double.self, forKey: .captureToEncodeMs) ?? 0
    encodeMs = try container.decodeIfPresent(Double.self, forKey: .encodeMs) ?? 0
    encodeToSendMs = try container.decodeIfPresent(Double.self, forKey: .encodeToSendMs) ?? 0
    sendMs = try container.decodeIfPresent(Double.self, forKey: .sendMs) ?? 0
  }
}

/// Periodic (~1 Hz) encoder and transport diagnostics emitted by the Remote Desktop host plugin.
public struct RemoteDesktopSessionStats: Codable, Hashable, Sendable {
  public var fps: Double
  public var bitrateBps: Double
  public var estimatedBandwidthBps: Double
  public var width: Int
  public var height: Int
  public var rttMs: Double
  public var minRttMs: Double
  public var queueDelayMs: Double
  public var decodeMs: Double
  public var inFlightFrames: Int
  public var inFlightBytes: Int
  public var droppedFrames: Int
  public var keyframesLastMinute: Int
  public var idrReasons: RemoteDesktopIdrReasons
  public var timing: RemoteDesktopFrameTiming
  public var hardware: Bool
  public var localCursor: Bool

  public init(
    fps: Double = 0,
    bitrateBps: Double = 0,
    estimatedBandwidthBps: Double = 0,
    width: Int = 0,
    height: Int = 0,
    rttMs: Double = 0,
    minRttMs: Double = 0,
    queueDelayMs: Double = 0,
    decodeMs: Double = 0,
    inFlightFrames: Int = 0,
    inFlightBytes: Int = 0,
    droppedFrames: Int = 0,
    keyframesLastMinute: Int = 0,
    idrReasons: RemoteDesktopIdrReasons = RemoteDesktopIdrReasons(),
    timing: RemoteDesktopFrameTiming = RemoteDesktopFrameTiming(),
    hardware: Bool = false,
    localCursor: Bool = false
  ) {
    self.fps = fps
    self.bitrateBps = bitrateBps
    self.estimatedBandwidthBps = estimatedBandwidthBps
    self.width = width
    self.height = height
    self.rttMs = rttMs
    self.minRttMs = minRttMs
    self.queueDelayMs = queueDelayMs
    self.decodeMs = decodeMs
    self.inFlightFrames = inFlightFrames
    self.inFlightBytes = inFlightBytes
    self.droppedFrames = droppedFrames
    self.keyframesLastMinute = keyframesLastMinute
    self.idrReasons = idrReasons
    self.timing = timing
    self.hardware = hardware
    self.localCursor = localCursor
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    fps = try container.decodeIfPresent(Double.self, forKey: .fps) ?? 0
    bitrateBps = try container.decodeIfPresent(Double.self, forKey: .bitrateBps) ?? 0
    estimatedBandwidthBps = try container.decodeIfPresent(Double.self, forKey: .estimatedBandwidthBps) ?? 0
    width = try container.decodeIfPresent(Int.self, forKey: .width) ?? 0
    height = try container.decodeIfPresent(Int.self, forKey: .height) ?? 0
    rttMs = try container.decodeIfPresent(Double.self, forKey: .rttMs) ?? 0
    minRttMs = try container.decodeIfPresent(Double.self, forKey: .minRttMs) ?? 0
    queueDelayMs = try container.decodeIfPresent(Double.self, forKey: .queueDelayMs) ?? 0
    decodeMs = try container.decodeIfPresent(Double.self, forKey: .decodeMs) ?? 0
    inFlightFrames = try container.decodeIfPresent(Int.self, forKey: .inFlightFrames) ?? 0
    inFlightBytes = try container.decodeIfPresent(Int.self, forKey: .inFlightBytes) ?? 0
    droppedFrames = try container.decodeIfPresent(Int.self, forKey: .droppedFrames) ?? 0
    keyframesLastMinute = try container.decodeIfPresent(Int.self, forKey: .keyframesLastMinute) ?? 0
    idrReasons =
      try container.decodeIfPresent(RemoteDesktopIdrReasons.self, forKey: .idrReasons) ?? RemoteDesktopIdrReasons()
    timing =
      try container.decodeIfPresent(RemoteDesktopFrameTiming.self, forKey: .timing) ?? RemoteDesktopFrameTiming()
    hardware = try container.decodeIfPresent(Bool.self, forKey: .hardware) ?? false
    localCursor = try container.decodeIfPresent(Bool.self, forKey: .localCursor) ?? false
  }
}

/// A physical or virtual monitor attached to the host computer.
public struct RemoteDesktopDisplay: Codable, Hashable, Sendable, Identifiable {
  public var id: Int
  public var index: Int
  public var name: String
  public var width: Int
  public var height: Int
  public var scaleFactor: Double
  public var primary: Bool

  enum CodingKeys: String, CodingKey {
    case id, index, name, width, height, scaleFactor, primary
  }

  public init(
    id: Int, index: Int, name: String, width: Int, height: Int, scaleFactor: Double = 1.0, primary: Bool = false
  ) {
    self.id = id
    self.index = index
    self.name = name
    self.width = width
    self.height = height
    self.scaleFactor = scaleFactor
    self.primary = primary
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(Int.self, forKey: .id)
    index = try container.decodeIfPresent(Int.self, forKey: .index) ?? 0
    name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
    width = try container.decodeIfPresent(Int.self, forKey: .width) ?? 0
    height = try container.decodeIfPresent(Int.self, forKey: .height) ?? 0
    scaleFactor = try container.decodeIfPresent(Double.self, forKey: .scaleFactor) ?? 1.0
    primary = try container.decodeIfPresent(Bool.self, forKey: .primary) ?? false
  }

  /// Logical width in points (`width / scaleFactor`), falling back to pixel width when scale is invalid.
  public var logicalWidth: Double {
    let scale = scaleFactor > 0 && scaleFactor.isFinite ? scaleFactor : 1.0
    return Double(max(1, width)) / scale
  }

  /// Logical height in points (`height / scaleFactor`), falling back to pixel height when scale is invalid.
  public var logicalHeight: Double {
    let scale = scaleFactor > 0 && scaleFactor.isFinite ? scaleFactor : 1.0
    return Double(max(1, height)) / scale
  }
}

/// OS capture and input-injection permissions on the host computer.
public struct RemoteDesktopPermissions: Codable, Hashable, Sendable {
  public var screenRecording: Bool
  public var accessibility: Bool

  public init(screenRecording: Bool = false, accessibility: Bool = false) {
    self.screenRecording = screenRecording
    self.accessibility = accessibility
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    screenRecording = try container.decodeIfPresent(Bool.self, forKey: .screenRecording) ?? false
    accessibility = try container.decodeIfPresent(Bool.self, forKey: .accessibility) ?? false
  }
}

/// The remote client currently holding exclusive interactive control of the host.
public struct RemoteDesktopControllerInfo: Codable, Hashable, Sendable {
  public var viewerId: String
  public var deviceId: String
  public var deviceName: String
  public var via: RemoteDesktopVia

  public init(viewerId: String, deviceId: String, deviceName: String, via: RemoteDesktopVia = .relay) {
    self.viewerId = viewerId
    self.deviceId = deviceId
    self.deviceName = deviceName
    self.via = via
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    viewerId = try container.decode(String.self, forKey: .viewerId)
    deviceId = try container.decodeIfPresent(String.self, forKey: .deviceId) ?? ""
    deviceName = try container.decodeIfPresent(String.self, forKey: .deviceName) ?? ""
    via = try container.decodeIfPresent(RemoteDesktopVia.self, forKey: .via) ?? .relay
  }
}

/// An agent session currently driving the host desktop when present.
public struct RemoteDesktopAgentOperator: Codable, Hashable, Sendable {
  public var sessionId: String
  public var agentName: String

  public init(sessionId: String, agentName: String) {
    self.sessionId = sessionId
    self.agentName = agentName
  }
}

/// Capability and runtime status reported by `remoteDesktop.status` and `remoteDesktop.status` events.
public struct RemoteDesktopHostStatus: Codable, Hashable, Sendable {
  public var supported: Bool
  public var installed: Bool
  public var enabled: Bool
  public var permissions: RemoteDesktopPermissions
  public var permissionsReady: Bool
  public var hardwareEncoder: Bool
  public var displays: [RemoteDesktopDisplay]
  public var activeController: RemoteDesktopControllerInfo?
  public var viewerCount: Int
  public var agentOperator: RemoteDesktopAgentOperator?

  enum CodingKeys: String, CodingKey {
    case supported, installed, enabled, permissions, permissionsReady, hardwareEncoder, displays
    case activeController, viewerCount, agentOperator
  }

  public init(
    supported: Bool,
    installed: Bool,
    enabled: Bool,
    permissions: RemoteDesktopPermissions = RemoteDesktopPermissions(),
    permissionsReady: Bool? = nil,
    hardwareEncoder: Bool = false,
    displays: [RemoteDesktopDisplay] = [],
    activeController: RemoteDesktopControllerInfo? = nil,
    viewerCount: Int = 0,
    agentOperator: RemoteDesktopAgentOperator? = nil
  ) {
    self.supported = supported
    self.installed = installed
    self.enabled = enabled
    self.permissions = permissions
    self.permissionsReady = permissionsReady ?? (permissions.screenRecording && permissions.accessibility)
    self.hardwareEncoder = hardwareEncoder
    self.displays = displays
    self.activeController = activeController
    self.viewerCount = viewerCount
    self.agentOperator = agentOperator
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    supported = try container.decodeIfPresent(Bool.self, forKey: .supported) ?? false
    installed = try container.decodeIfPresent(Bool.self, forKey: .installed) ?? false
    enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
    let decodedPermissions =
      try container.decodeIfPresent(RemoteDesktopPermissions.self, forKey: .permissions)
      ?? RemoteDesktopPermissions()
    permissions = decodedPermissions
    permissionsReady =
      try container.decodeIfPresent(Bool.self, forKey: .permissionsReady)
      ?? (decodedPermissions.screenRecording && decodedPermissions.accessibility)
    hardwareEncoder = try container.decodeIfPresent(Bool.self, forKey: .hardwareEncoder) ?? false
    displays = try container.decodeIfPresent([RemoteDesktopDisplay].self, forKey: .displays) ?? []
    activeController = try container.decodeIfPresent(RemoteDesktopControllerInfo.self, forKey: .activeController)
    viewerCount = try container.decodeIfPresent(Int.self, forKey: .viewerCount) ?? 0
    agentOperator = try container.decodeIfPresent(RemoteDesktopAgentOperator.self, forKey: .agentOperator)
  }

  /// True when the host supports remote desktop, has the plugin installed, is enabled locally,
  /// and holds the required OS permissions.
  public var isReadyToConnect: Bool {
    supported && installed && enabled && permissionsReady
  }

  /// True when the host supports remote desktop but still requires local setup or authorization.
  public var needsHostSetup: Bool {
    supported && !isReadyToConnect
  }
}

/// Result returned by `remoteDesktop.open`.
public struct RemoteDesktopOpenResult: Codable, Hashable, Sendable {
  public var viewerId: String
  public var mode: RemoteDesktopMode
  public var displays: [RemoteDesktopDisplay]
  public var activeDisplayIndex: Int
  public var codec: RemoteDesktopCodec
  public var hardwareEncoder: Bool
  public var width: Int
  public var height: Int
  public var activeController: RemoteDesktopControllerInfo?

  enum CodingKeys: String, CodingKey {
    case viewerId, mode, displays, activeDisplayIndex, codec, hardwareEncoder, width, height, activeController
  }

  public init(
    viewerId: String,
    mode: RemoteDesktopMode,
    displays: [RemoteDesktopDisplay],
    activeDisplayIndex: Int,
    codec: RemoteDesktopCodec,
    hardwareEncoder: Bool,
    width: Int,
    height: Int,
    activeController: RemoteDesktopControllerInfo? = nil
  ) {
    self.viewerId = viewerId
    self.mode = mode
    self.displays = displays
    self.activeDisplayIndex = activeDisplayIndex
    self.codec = codec
    self.hardwareEncoder = hardwareEncoder
    self.width = width
    self.height = height
    self.activeController = activeController
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    viewerId = try container.decode(String.self, forKey: .viewerId)
    mode = try container.decodeIfPresent(RemoteDesktopMode.self, forKey: .mode) ?? .view
    displays = try container.decodeIfPresent([RemoteDesktopDisplay].self, forKey: .displays) ?? []
    activeDisplayIndex = try container.decodeIfPresent(Int.self, forKey: .activeDisplayIndex) ?? 0
    codec = try container.decodeIfPresent(RemoteDesktopCodec.self, forKey: .codec) ?? .h264
    hardwareEncoder = try container.decodeIfPresent(Bool.self, forKey: .hardwareEncoder) ?? false
    width = try container.decodeIfPresent(Int.self, forKey: .width) ?? 0
    height = try container.decodeIfPresent(Int.self, forKey: .height) ?? 0
    activeController = try container.decodeIfPresent(RemoteDesktopControllerInfo.self, forKey: .activeController)
  }
}

/// Result returned by `remoteDesktop.takeOver` and `remoteDesktop.setMode`.
public struct RemoteDesktopModeResult: Codable, Hashable, Sendable {
  public var mode: RemoteDesktopMode
  public var activeController: RemoteDesktopControllerInfo?

  public init(mode: RemoteDesktopMode, activeController: RemoteDesktopControllerInfo? = nil) {
    self.mode = mode
    self.activeController = activeController
  }
}

/// Result returned by `remoteDesktop.selectDisplay`.
public struct RemoteDesktopSelectDisplayResult: Codable, Hashable, Sendable {
  public var activeDisplayIndex: Int
  public var display: RemoteDesktopDisplay

  public init(activeDisplayIndex: Int, display: RemoteDesktopDisplay) {
    self.activeDisplayIndex = activeDisplayIndex
    self.display = display
  }
}

/// Live host cursor position, visibility, and visual shape on the active display.
public struct RemoteDesktopCursorState: Codable, Hashable, Sendable {
  public enum Shape: String, Codable, Hashable, Sendable {
    case arrow
    case ibeam
    case pointingHand
    case crosshair
    case resizeHorizontal
    case resizeVertical

    public init(from decoder: any Decoder) throws {
      let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
      self = Self(rawValue: raw) ?? .arrow
    }
  }

  public var x: Double
  public var y: Double
  public var visible: Bool
  public var shape: Shape

  public init(x: Double, y: Double, visible: Bool = true, shape: Shape = .arrow) {
    self.x = Self.clampUnit(x)
    self.y = Self.clampUnit(y)
    self.visible = visible
    self.shape = shape
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    x = Self.clampUnit(try container.decodeIfPresent(Double.self, forKey: .x) ?? 0.5)
    y = Self.clampUnit(try container.decodeIfPresent(Double.self, forKey: .y) ?? 0.5)
    visible = try container.decodeIfPresent(Bool.self, forKey: .visible) ?? true
    shape = try container.decodeIfPresent(Shape.self, forKey: .shape) ?? .arrow
  }

  private static func clampUnit(_ value: Double) -> Double {
    value.isFinite ? min(1, max(0, value)) : 0.5
  }
}

/// Keyboard modifier flags attached to key presses or mouse clicks.
public enum RemoteDesktopModifier: String, Codable, Hashable, Sendable, CaseIterable {
  case meta
  case ctrl
  case alt
  case shift
}

/// Input event sent via `remoteDesktop.input`.
public enum RemoteDesktopInputEvent: Hashable, Sendable {
  public enum MouseButton: String, Codable, Hashable, Sendable {
    case left
    case right
    case middle
  }

  public enum MouseAction: String, Codable, Hashable, Sendable {
    case down
    case up
    case click
    case doubleClick
  }

  public enum KeyAction: String, Codable, Hashable, Sendable {
    case down
    case up
    case press
  }

  /// Normalized `[0.0, 1.0]` pointer position on the active display.
  case mouseMove(x: Double, y: Double)
  /// Relative logical-point delta for mobile trackpad mode.
  case mouseMoveRel(dx: Double, dy: Double)
  /// Mouse button transition at an optional normalized position with optional modifiers.
  case mouseButton(
    button: MouseButton,
    action: MouseAction,
    x: Double? = nil,
    y: Double? = nil,
    modifiers: [RemoteDesktopModifier] = []
  )
  /// Scroll wheel delta in logical pixels at an optional normalized position.
  case wheel(deltaX: Double, deltaY: Double, x: Double? = nil, y: Double? = nil)
  /// Standard W3C `KeyboardEvent.code` transition with optional modifiers.
  case key(code: String, action: KeyAction, modifiers: [RemoteDesktopModifier] = [])
  /// Atomic Unicode text injection (e.g. IME sentences or dictation).
  case text(String)

  public var json: JSONValue {
    switch self {
    case .mouseMove(let x, let y):
      return [
        "kind": "mouseMove",
        "x": .double(Self.clampUnit(x)),
        "y": .double(Self.clampUnit(y)),
      ]
    case .mouseMoveRel(let dx, let dy):
      return [
        "kind": "mouseMoveRel",
        "dx": .double(Self.finite(dx)),
        "dy": .double(Self.finite(dy)),
      ]
    case .mouseButton(let button, let action, let x, let y, let modifiers):
      var object: JSONObject = [
        "kind": "mouseButton",
        "button": .string(button.rawValue),
        "action": .string(action.rawValue),
      ]
      if let x, let y {
        object["x"] = .double(Self.clampUnit(x))
        object["y"] = .double(Self.clampUnit(y))
      }
      if !modifiers.isEmpty {
        object["modifiers"] = .array(modifiers.map { .string($0.rawValue) })
      }
      return .object(object)
    case .wheel(let deltaX, let deltaY, let x, let y):
      var object: JSONObject = [
        "kind": "wheel",
        "deltaX": .double(Self.finite(deltaX)),
        "deltaY": .double(Self.finite(deltaY)),
      ]
      if let x, let y {
        object["x"] = .double(Self.clampUnit(x))
        object["y"] = .double(Self.clampUnit(y))
      }
      return .object(object)
    case .key(let code, let action, let modifiers):
      var object: JSONObject = [
        "kind": "key",
        "code": .string(code),
        "action": .string(action.rawValue),
      ]
      if !modifiers.isEmpty {
        object["modifiers"] = .array(modifiers.map { .string($0.rawValue) })
      }
      return .object(object)
    case .text(let value):
      return [
        "kind": "text",
        "text": .string(value),
      ]
    }
  }

  private static func clampUnit(_ value: Double) -> Double {
    value.isFinite ? min(1, max(0, value)) : 0
  }

  private static func finite(_ value: Double) -> Double {
    value.isFinite ? value : 0
  }
}

/// One decoded frame message from a `remoteDesktop.frame` event.
public struct RemoteDesktopFrame: Hashable, Sendable {
  public enum Kind: String, Hashable, Sendable {
    /// ISO/IEC 14496-15 AVCDecoderConfigurationRecord (`avcC`).
    case config
    /// 4-byte big-endian length-prefixed AVCC IDR access unit.
    case key
    /// 4-byte big-endian length-prefixed AVCC non-IDR access unit.
    case delta
    /// Complete baseline JPEG image payload.
    case jpeg
  }

  public var viewerId: String
  public var kind: Kind
  public var displayIndex: Int
  public var seq: Int
  public var timestampUs: Int64
  public var width: Int
  public var height: Int
  public var cursorIncluded: Bool
  public var hardwareEncoded: Bool
  public var data: Data

  public init(
    viewerId: String,
    kind: Kind,
    displayIndex: Int,
    seq: Int,
    timestampUs: Int64,
    width: Int,
    height: Int,
    cursorIncluded: Bool = true,
    hardwareEncoded: Bool = false,
    data: Data
  ) {
    self.viewerId = viewerId
    self.kind = kind
    self.displayIndex = displayIndex
    self.seq = seq
    self.timestampUs = timestampUs
    self.width = width
    self.height = height
    self.cursorIncluded = cursorIncluded
    self.hardwareEncoded = hardwareEncoded
    self.data = data
  }
}

/// Non-blocking host notice codes emitted during a remote desktop session.
public enum RemoteDesktopNoticeCode: String, Codable, Hashable, Sendable {
  case uipiBlocked = "uipi_blocked"
  case permissionLost = "permission_lost"
  case encoderFallback = "encoder_fallback"
  case unknown
}

/// Reasons a host closed an active remote desktop viewer session.
public enum RemoteDesktopCloseReason: String, Codable, Hashable, Sendable {
  case hostDisconnected = "host_disconnected"
  case kickedByOwner = "kicked_by_owner"
  case pluginStopped = "plugin_stopped"
  case disabled
  case unknown
}

/// Server-pushed `remoteDesktop.*` events on the host channel.
public enum RemoteDesktopEvent: Hashable, Sendable {
  case status(RemoteDesktopHostStatus)
  case frame(RemoteDesktopFrame)
  case cursor(viewerId: String, cursor: RemoteDesktopCursorState)
  case displays(viewerId: String, displays: [RemoteDesktopDisplay], activeDisplayIndex: Int)
  case modeChanged(viewerId: String, mode: RemoteDesktopMode, activeController: RemoteDesktopControllerInfo?)
  case notice(viewerId: String, code: RemoteDesktopNoticeCode, rawCode: String, message: String)
  case stats(viewerId: String, stats: RemoteDesktopSessionStats)
  case closed(viewerId: String, reason: RemoteDesktopCloseReason, rawReason: String)
  case other(type: String)

  public struct Malformed: Error, Hashable, Sendable {
    public var type: String
  }

  /// Whether an event type belongs to the remote desktop domain.
  public static func isRemoteDesktopEvent(_ type: String) -> Bool {
    type.hasPrefix("remoteDesktop.")
  }

  /// Viewer identifier for viewer-scoped events, or `nil` for host-wide status/unknown events.
  public var viewerId: String? {
    switch self {
    case .frame(let frame):
      frame.viewerId
    case .cursor(let viewerId, _),
      .displays(let viewerId, _, _),
      .modeChanged(let viewerId, _, _),
      .notice(let viewerId, _, _, _),
      .stats(let viewerId, _),
      .closed(let viewerId, _, _):
      viewerId
    case .status, .other:
      nil
    }
  }

  /// Decodes a `remoteDesktop.*` JSON event. Frame payloads accept both binary `$bytes` channel
  /// values and standard base64 strings seamlessly.
  public init(json: JSONValue) throws {
    let type = json["type"]?.stringValue ?? ""
    switch type {
    case "remoteDesktop.status":
      guard let status = try? (json["status"] ?? .null).decode(as: RemoteDesktopHostStatus.self) else {
        throw Malformed(type: type)
      }
      self = .status(status)

    case "remoteDesktop.frame":
      let field = json["data"]
      guard
        let viewerId = json["viewerId"]?.stringValue,
        let kind = json["kind"]?.stringValue.flatMap(RemoteDesktopFrame.Kind.init(rawValue:)),
        let seq = json["seq"]?.intValue,
        let data = field?.bytesValue ?? field?.stringValue.flatMap({ Data(base64Encoded: $0) })
      else {
        throw Malformed(type: type)
      }
      let displayIndex = json["displayIndex"]?.intValue ?? 0
      let timestampUs: Int64 =
        if let int = json["timestampUs"]?.intValue {
          Int64(int)
        } else if let number = json["timestampUs"]?.numberValue, number.isFinite {
          Int64(number)
        } else {
          0
        }
      let width = json["width"]?.intValue ?? 0
      let height = json["height"]?.intValue ?? 0
      let cursorIncluded = json["cursorIncluded"]?.boolValue ?? true
      let hardwareEncoded = json["hardwareEncoded"]?.boolValue ?? false
      self = .frame(
        RemoteDesktopFrame(
          viewerId: viewerId,
          kind: kind,
          displayIndex: displayIndex,
          seq: seq,
          timestampUs: timestampUs,
          width: width,
          height: height,
          cursorIncluded: cursorIncluded,
          hardwareEncoded: hardwareEncoded,
          data: data
        ))

    case "remoteDesktop.cursor":
      guard
        let viewerId = json["viewerId"]?.stringValue,
        let x = json["x"]?.numberValue,
        let y = json["y"]?.numberValue
      else {
        throw Malformed(type: type)
      }
      let visible = json["visible"]?.boolValue ?? true
      let shape = json["shape"]?.stringValue.flatMap(RemoteDesktopCursorState.Shape.init(rawValue:)) ?? .arrow
      self = .cursor(
        viewerId: viewerId,
        cursor: RemoteDesktopCursorState(x: x, y: y, visible: visible, shape: shape)
      )

    case "remoteDesktop.displays":
      guard
        let viewerId = json["viewerId"]?.stringValue,
        case .array(let rawDisplays)? = json["displays"]
      else {
        throw Malformed(type: type)
      }
      let displays = rawDisplays.compactMap { try? $0.decode(as: RemoteDesktopDisplay.self) }
      let activeDisplayIndex = json["activeDisplayIndex"]?.intValue ?? 0
      self = .displays(viewerId: viewerId, displays: displays, activeDisplayIndex: activeDisplayIndex)

    case "remoteDesktop.modeChanged":
      guard
        let viewerId = json["viewerId"]?.stringValue,
        let mode = json["mode"]?.stringValue.flatMap(RemoteDesktopMode.init(rawValue:))
      else {
        throw Malformed(type: type)
      }
      let controller: RemoteDesktopControllerInfo? =
        if let raw = json["activeController"], raw != .null {
          try? raw.decode(as: RemoteDesktopControllerInfo.self)
        } else {
          nil
        }
      self = .modeChanged(viewerId: viewerId, mode: mode, activeController: controller)

    case "remoteDesktop.notice":
      guard let viewerId = json["viewerId"]?.stringValue, let rawCode = json["code"]?.stringValue else {
        throw Malformed(type: type)
      }
      let code = RemoteDesktopNoticeCode(rawValue: rawCode) ?? .unknown
      let message = json["message"]?.stringValue ?? ""
      self = .notice(viewerId: viewerId, code: code, rawCode: rawCode, message: message)

    case "remoteDesktop.stats":
      guard let viewerId = json["viewerId"]?.stringValue,
        let stats = try? (json["stats"] ?? .null).decode(as: RemoteDesktopSessionStats.self)
      else {
        throw Malformed(type: type)
      }
      self = .stats(viewerId: viewerId, stats: stats)

    case "remoteDesktop.closed":
      guard let viewerId = json["viewerId"]?.stringValue else {
        throw Malformed(type: type)
      }
      let rawReason = json["reason"]?.stringValue ?? ""
      let reason = RemoteDesktopCloseReason(rawValue: rawReason) ?? .unknown
      self = .closed(viewerId: viewerId, reason: reason, rawReason: rawReason)

    default:
      self = .other(type: type)
    }
  }
}

// MARK: - Stream Flow Control

/// Gates H.264 frames so delta frames wait for a keyframe after start, reconfigure, or decode error.
public struct RemoteDesktopFrameGate: Sendable {
  public enum Step: Hashable, Sendable {
    /// New `avcC` configuration record: rebuild the VideoToolbox decoder.
    case configure
    /// Decodable H.264 access unit (IDR keyframe or valid delta).
    case decode
    /// Fallback baseline JPEG frame.
    case jpeg
    /// Delta arrived before a keyframe: skip decoding but still acknowledge.
    case skip
  }

  public private(set) var waitingForKey = true

  public init() {}

  public mutating func admit(_ kind: RemoteDesktopFrame.Kind) -> Step {
    switch kind {
    case .config:
      waitingForKey = true
      return .configure
    case .jpeg:
      return .jpeg
    case .key:
      waitingForKey = false
      return .decode
    case .delta:
      return waitingForKey ? .skip : .decode
    }
  }

  /// Marks decoder state lost (e.g. after a decode failure, resume, or display switch).
  public mutating func lost() {
    waitingForKey = true
  }
}

/// Coalesces per-frame acknowledgements so at most one ACK waits in flight with the newest sequence
/// number and decode duration.
public struct RemoteDesktopAcks: Sendable {
  public struct Pending: Hashable, Sendable {
    public var seq: Int
    public var decodeMs: Double?

    public init(seq: Int, decodeMs: Double? = nil) {
      self.seq = seq
      self.decodeMs = decodeMs
    }
  }

  private var waiting: Pending?

  public init() {}

  /// Records a completed or skipped frame; returns `true` when the caller should schedule a flush.
  public mutating func done(seq: Int, decodeMs: Double? = nil) -> Bool {
    let shouldSchedule = waiting == nil
    waiting = Pending(seq: seq, decodeMs: decodeMs)
    return shouldSchedule
  }

  /// Pops the latest pending acknowledgement once.
  public mutating func take() -> Pending? {
    defer { waiting = nil }
    return waiting
  }

  /// Clears any pending acknowledgement (e.g. on reconnect or stream close).
  public mutating func reset() {
    waiting = nil
  }
}

/// Ordered input queue that coalesces back-to-back pointer moves and scroll wheels without dropping
/// button clicks, key events, or Unicode text.
public struct RemoteDesktopInputQueue: Sendable {
  private var waiting: [RemoteDesktopInputEvent] = []

  public init() {}

  public var isEmpty: Bool { waiting.isEmpty }
  public var count: Int { waiting.count }

  public mutating func add(_ event: RemoteDesktopInputEvent) {
    switch event {
    case .mouseMove:
      if case .mouseMove? = waiting.last {
        waiting[waiting.count - 1] = event
        return
      }
    case .mouseMoveRel(let dx, let dy):
      if case .mouseMoveRel(let prevDx, let prevDy)? = waiting.last {
        waiting[waiting.count - 1] = .mouseMoveRel(dx: prevDx + dx, dy: prevDy + dy)
        return
      }
    case .wheel(let dx, let dy, let x, let y):
      if case .wheel(let prevDx, let prevDy, let prevX, let prevY)? = waiting.last, prevX == x, prevY == y {
        waiting[waiting.count - 1] = .wheel(deltaX: prevDx + dx, deltaY: prevDy + dy, x: x, y: y)
        return
      }
    case .mouseButton, .key, .text:
      break
    }
    waiting.append(event)
  }

  public mutating func next() -> RemoteDesktopInputEvent? {
    waiting.isEmpty ? nil : waiting.removeFirst()
  }

  public mutating func clear() {
    waiting.removeAll()
  }
}

// MARK: - Sticky Modifiers State Machine

/// State machine for mobile toolbar modifier keys (`meta`, `ctrl`, `alt`, `shift`):
/// - Single tap arms a modifier for the next key press or click, then auto-releases it.
/// - Double tap (or explicit lock) locks the modifier until tapped again.
public struct RemoteDesktopStickyModifiers: Hashable, Sendable {
  public enum State: Hashable, Sendable {
    case off
    case armed
    case locked
  }

  /// Maximum interval in seconds between two taps on the same modifier to promote armed -> locked.
  public static let doubleTapWindow: TimeInterval = 0.35

  private var states: [RemoteDesktopModifier: State] = [:]
  private var lastTapTimestamps: [RemoteDesktopModifier: TimeInterval] = [:]

  public init() {}

  public func state(for modifier: RemoteDesktopModifier) -> State {
    states[modifier] ?? .off
  }

  /// Active modifiers in canonical order.
  public var activeModifiers: [RemoteDesktopModifier] {
    RemoteDesktopModifier.allCases.filter { state(for: $0) != .off }
  }

  public var hasActiveModifiers: Bool {
    RemoteDesktopModifier.allCases.contains { state(for: $0) != .off }
  }

  /// Handles a tap on `modifier` at monotonic timestamp `now` (seconds).
  /// - `.off` -> `.armed`
  /// - `.armed` within `doubleTapWindow` -> `.locked`
  /// - `.armed` after `doubleTapWindow` -> `.off`
  /// - `.locked` -> `.off`
  public mutating func tap(_ modifier: RemoteDesktopModifier, at now: TimeInterval) {
    let current = state(for: modifier)
    switch current {
    case .off:
      states[modifier] = .armed
      lastTapTimestamps[modifier] = now
    case .armed:
      if let previous = lastTapTimestamps[modifier], now - previous >= 0, now - previous <= Self.doubleTapWindow {
        states[modifier] = .locked
        lastTapTimestamps[modifier] = nil
      } else {
        states[modifier] = .off
        lastTapTimestamps[modifier] = nil
      }
    case .locked:
      states[modifier] = .off
      lastTapTimestamps[modifier] = nil
    }
  }

  /// Explicitly locks `modifier` until tapped again.
  public mutating func lock(_ modifier: RemoteDesktopModifier) {
    states[modifier] = .locked
    lastTapTimestamps[modifier] = nil
  }

  /// Returns currently active modifiers and auto-releases any one-shot `.armed` modifiers while
  /// preserving `.locked` modifiers.
  public mutating func consumeForInput() -> [RemoteDesktopModifier] {
    let active = activeModifiers
    for modifier in RemoteDesktopModifier.allCases where states[modifier] == .armed {
      states[modifier] = .off
      lastTapTimestamps[modifier] = nil
    }
    return active
  }

  /// Resets all modifiers to `.off`.
  public mutating func clear() {
    states.removeAll()
    lastTapTimestamps.removeAll()
  }
}

// MARK: - Trackpad Acceleration & Viewport Math

/// Pure coordinate math for mobile trackpad acceleration and normalized cursor updates.
public enum RemoteDesktopTrackpadMath {
  /// Applies a smooth nonlinear acceleration curve to a finger drag delta `(dx, dy)` in screen
  /// points over elapsed time `dt` (seconds):
  /// - Slow movements stay precise (gain ~0.9x) for small desktop controls.
  /// - Fast flicks accelerate smoothly up to ~3.0x to cross wide monitors comfortably.
  public static func acceleratedDelta(
    dx: Double,
    dy: Double,
    dt: Double,
    sensitivity: Double = 1.0
  ) -> (dx: Double, dy: Double) {
    guard dx.isFinite, dy.isFinite, sensitivity.isFinite, sensitivity > 0 else { return (0, 0) }
    let distance = hypot(dx, dy)
    guard distance > 0 else { return (0, 0) }

    let clampedDt = dt.isFinite ? max(0.004, min(dt, 0.25)) : (1.0 / 60.0)
    let speed = distance / clampedDt  // points per second

    // Smooth S-curve from 0.9x at precision speeds (<= 80 pt/s) up to 3.0x at fast flicks (>= 900 pt/s).
    let lowSpeed = 80.0
    let highSpeed = 900.0
    let t = min(1.0, max(0.0, (speed - lowSpeed) / (highSpeed - lowSpeed)))
    let smoothT = t * t * (3.0 - 2.0 * t)
    let gain = (0.9 + smoothT * 2.1) * sensitivity
    return (dx * gain, dy * gain)
  }

  /// Advances a normalized `[0, 1]` cursor by a logical-point delta on a display of logical size
  /// `(logicalWidth, logicalHeight)` and clamps the result into `[0, 1]`.
  public static func advanceCursor(
    x: Double,
    y: Double,
    dx: Double,
    dy: Double,
    logicalWidth: Double,
    logicalHeight: Double
  ) -> (x: Double, y: Double) {
    let safeW = logicalWidth.isFinite && logicalWidth > 0 ? logicalWidth : 1920.0
    let safeH = logicalHeight.isFinite && logicalHeight > 0 ? logicalHeight : 1080.0
    let nextX = (x.isFinite ? x : 0.5) + (dx.isFinite ? dx : 0) / safeW
    let nextY = (y.isFinite ? y : 0.5) + (dy.isFinite ? dy : 0) / safeH
    return (min(1.0, max(0.0, nextX)), min(1.0, max(0.0, nextY)))
  }
}

/// Pure viewport model for pinch-to-zoom (`1.0x...4.0x`), pan clamping, direct-touch normalized
/// mapping, and automatic edge-follow panning in trackpad mode.
public struct RemoteDesktopViewport: Hashable, Sendable {
  public struct Size: Hashable, Sendable {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
      self.width = width
      self.height = height
    }
  }

  public struct Point: Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
      self.x = x
      self.y = y
    }
  }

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
  }

  public static let minScale: Double = 1.0
  public static let maxScale: Double = 4.0

  public private(set) var scale: Double
  /// Offset in container points relative to the centered scaled video.
  public private(set) var panX: Double
  public private(set) var panY: Double

  public init(scale: Double = 1.0, panX: Double = 0.0, panY: Double = 0.0) {
    self.scale = Self.clampScale(scale)
    self.panX = panX.isFinite ? panX : 0
    self.panY = panY.isFinite ? panY : 0
  }

  public static func clampScale(_ scale: Double) -> Double {
    guard scale.isFinite else { return minScale }
    return min(maxScale, max(minScale, scale))
  }

  /// Unzoomed aspect-fit rectangle of `videoSize` centered inside `containerSize`.
  public static func aspectFitRect(videoSize: Size, containerSize: Size) -> Rect {
    guard videoSize.width > 0, videoSize.height > 0, containerSize.width > 0, containerSize.height > 0 else {
      return Rect(x: 0, y: 0, width: max(0, containerSize.width), height: max(0, containerSize.height))
    }
    let ratio = min(containerSize.width / videoSize.width, containerSize.height / videoSize.height)
    let w = videoSize.width * ratio
    let h = videoSize.height * ratio
    return Rect(x: (containerSize.width - w) / 2.0, y: (containerSize.height - h) / 2.0, width: w, height: h)
  }

  /// Maximum allowed absolute pan offset `(maxPanX, maxPanY)` for the current `scale`.
  public func maxPan(videoSize: Size, containerSize: Size) -> (x: Double, y: Double) {
    let base = Self.aspectFitRect(videoSize: videoSize, containerSize: containerSize)
    let scaledW = base.width * scale
    let scaledH = base.height * scale
    return (max(0, (scaledW - containerSize.width) / 2.0), max(0, (scaledH - containerSize.height) / 2.0))
  }

  /// Clamps `panX` and `panY` so the zoomed video stays within valid viewport bounds.
  public mutating func clampPan(videoSize: Size, containerSize: Size) {
    let limit = maxPan(videoSize: videoSize, containerSize: containerSize)
    panX = min(limit.x, max(-limit.x, panX.isFinite ? panX : 0))
    panY = min(limit.y, max(-limit.y, panY.isFinite ? panY : 0))
  }

  /// Rendered video rectangle in container coordinates for the current zoom and pan.
  public func videoRect(videoSize: Size, containerSize: Size) -> Rect {
    let base = Self.aspectFitRect(videoSize: videoSize, containerSize: containerSize)
    let scaledW = base.width * scale
    let scaledH = base.height * scale
    let limitX = max(0, (scaledW - containerSize.width) / 2.0)
    let limitY = max(0, (scaledH - containerSize.height) / 2.0)
    let clampedPanX = min(limitX, max(-limitX, panX.isFinite ? panX : 0))
    let clampedPanY = min(limitY, max(-limitY, panY.isFinite ? panY : 0))
    return Rect(
      x: (containerSize.width - scaledW) / 2.0 + clampedPanX,
      y: (containerSize.height - scaledH) / 2.0 + clampedPanY,
      width: scaledW,
      height: scaledH
    )
  }

  /// Maps a container point (e.g. a direct finger touch) to normalized `[0, 1]` display coordinates.
  /// Returns `nil` when `clampToBounds == false` and the touch lands on letterbox bars.
  public func normalizedPoint(
    for viewPoint: Point,
    videoSize: Size,
    containerSize: Size,
    clampToBounds: Bool = true
  ) -> Point? {
    let rect = videoRect(videoSize: videoSize, containerSize: containerSize)
    guard rect.width > 0, rect.height > 0 else { return nil }
    let nx = (viewPoint.x - rect.x) / rect.width
    let ny = (viewPoint.y - rect.y) / rect.height
    guard nx.isFinite, ny.isFinite else { return nil }
    if !clampToBounds, (nx < 0 || nx > 1 || ny < 0 || ny > 1) { return nil }
    return Point(x: min(1.0, max(0.0, nx)), y: min(1.0, max(0.0, ny)))
  }

  /// Maps a normalized `[0, 1]` display coordinate to container view coordinates.
  public func viewPoint(forNormalized x: Double, y: Double, videoSize: Size, containerSize: Size) -> Point {
    let rect = videoRect(videoSize: videoSize, containerSize: containerSize)
    let nx = x.isFinite ? min(1.0, max(0.0, x)) : 0.5
    let ny = y.isFinite ? min(1.0, max(0.0, y)) : 0.5
    return Point(x: rect.x + nx * rect.width, y: rect.y + ny * rect.height)
  }

  /// Translates the viewport by `(dx, dy)` container points and clamps within bounds.
  public mutating func pan(dx: Double, dy: Double, videoSize: Size, containerSize: Size) {
    guard dx.isFinite, dy.isFinite else { return }
    panX += dx
    panY += dy
    clampPan(videoSize: videoSize, containerSize: containerSize)
  }

  /// Zooms to `targetScale` (clamped to `1.0...4.0`), keeping `anchor` (in container coordinates)
  /// fixed over the same desktop pixel.
  public mutating func zoom(
    to targetScale: Double,
    anchor: Point,
    videoSize: Size,
    containerSize: Size
  ) {
    let clamped = Self.clampScale(targetScale)
    let before = videoRect(videoSize: videoSize, containerSize: containerSize)
    guard before.width > 0, before.height > 0 else {
      scale = clamped
      panX = 0
      panY = 0
      return
    }
    let nx = (anchor.x - before.x) / before.width
    let ny = (anchor.y - before.y) / before.height
    scale = clamped
    let base = Self.aspectFitRect(videoSize: videoSize, containerSize: containerSize)
    let newW = base.width * scale
    let newH = base.height * scale
    let desiredOriginX = anchor.x - nx * newW
    let desiredOriginY = anchor.y - ny * newH
    panX = desiredOriginX - (containerSize.width - newW) / 2.0
    panY = desiredOriginY - (containerSize.height - newH) / 2.0
    clampPan(videoSize: videoSize, containerSize: containerSize)
  }

  /// Automatically pans the zoomed viewport so a trackpad cursor approaching the screen edges stays
  /// comfortably inside the inner margin box.
  public mutating func autoPanToKeepCursorVisible(
    cursorX: Double,
    cursorY: Double,
    videoSize: Size,
    containerSize: Size,
    edgeMarginFraction: Double = 0.14
  ) {
    guard scale > 1.0, containerSize.width > 0, containerSize.height > 0 else { return }
    let marginFraction = min(0.4, max(0.0, edgeMarginFraction))
    let marginX = containerSize.width * marginFraction
    let marginY = containerSize.height * marginFraction
    let cursorPoint = viewPoint(forNormalized: cursorX, y: cursorY, videoSize: videoSize, containerSize: containerSize)

    var adjustX = 0.0
    if cursorPoint.x < marginX {
      adjustX = marginX - cursorPoint.x
    } else if cursorPoint.x > containerSize.width - marginX {
      adjustX = (containerSize.width - marginX) - cursorPoint.x
    }

    var adjustY = 0.0
    if cursorPoint.y < marginY {
      adjustY = marginY - cursorPoint.y
    } else if cursorPoint.y > containerSize.height - marginY {
      adjustY = (containerSize.height - marginY) - cursorPoint.y
    }

    if adjustX != 0 || adjustY != 0 {
      pan(dx: adjustX, dy: adjustY, videoSize: videoSize, containerSize: containerSize)
    }
  }

  /// Resets zoom and pan back to fit the full screen.
  public mutating func reset() {
    scale = Self.minScale
    panX = 0
    panY = 0
  }
}

/// Buffers viewer-scoped `remoteDesktop.*` events that arrive while `remoteDesktop.open` is still
/// in flight, then replays matching events synchronously once `open` resolves with its `viewerId`.
public struct RemoteDesktopOpenEventBuffer: Sendable {
  public static let defaultMaxBuffered = 64

  public let maxBuffered: Int
  private var settled = false
  private var viewerId: String?
  private var buffered: [RemoteDesktopEvent] = []

  public init(maxBuffered: Int = RemoteDesktopOpenEventBuffer.defaultMaxBuffered) {
    self.maxBuffered = max(0, maxBuffered)
  }

  /// Number of viewer-scoped events currently queued awaiting `resolve(viewerId:dispatch:)`.
  public var pendingCount: Int {
    buffered.count
  }

  /// Accepts an incoming event: forwards host-wide events immediately, queues viewer-scoped events
  /// while opening, or forwards matching viewer events once resolved.
  public mutating func push(
    _ event: RemoteDesktopEvent,
    dispatch: (RemoteDesktopEvent) -> Void
  ) {
    guard let eventViewerId = event.viewerId else {
      dispatch(event)
      return
    }
    if !settled && viewerId == nil {
      if buffered.count < maxBuffered {
        buffered.append(event)
      }
      return
    }
    if let activeViewerId = viewerId, eventViewerId == activeViewerId {
      dispatch(event)
    }
  }

  /// Binds the buffer to `viewerId` and replays buffered events matching that viewer synchronously.
  @discardableResult
  public mutating func resolve(
    viewerId: String,
    dispatch: (RemoteDesktopEvent) -> Void
  ) -> Int {
    settled = true
    self.viewerId = viewerId
    let queued = buffered
    buffered.removeAll(keepingCapacity: false)
    var replayed = 0
    for event in queued {
      guard self.viewerId == viewerId else { break }
      if event.viewerId == viewerId {
        dispatch(event)
        replayed += 1
      }
    }
    return replayed
  }

  /// Drops any pending events and stops forwarding viewer-scoped events until `reset()`.
  public mutating func clear() {
    settled = true
    viewerId = nil
    buffered.removeAll(keepingCapacity: false)
  }

  /// Arms the buffer for a fresh `remoteDesktop.open` attempt.
  public mutating func reset() {
    settled = false
    viewerId = nil
    buffered.removeAll(keepingCapacity: false)
  }
}
