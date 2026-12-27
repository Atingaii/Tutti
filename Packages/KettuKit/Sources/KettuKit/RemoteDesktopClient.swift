import Foundation

/// Typed requests to a paired desktop host's `remoteDesktop.*` RPC methods over `HostChannel`.
public struct RemoteDesktopClient: Sendable {
  public let channel: any HostChannel

  public init(channel: any HostChannel) {
    self.channel = channel
  }

  private func send(_ method: String, _ params: JSONObject) async throws -> JSONValue {
    do {
      return try await channel.request(method, .object(params))
    } catch let error as HostRequestError {
      throw error.markingRemoteDesktopRelayRestrictedIfNeeded()
    }
  }

  /// Reads whether the host supports remote desktop, whether local authorization and OS permissions
  /// are ready, available displays, and any active controller.
  public func status() async throws -> RemoteDesktopHostStatus {
    try await send("remoteDesktop.status", [:]).decode()
  }

  /// Opens a remote desktop viewer stream on the host.
  public func open(
    mode: RemoteDesktopMode? = nil,
    takeOver: Bool? = nil,
    quality: RemoteDesktopQuality? = nil,
    codec: RemoteDesktopCodec? = nil,
    displayIndex: Int? = nil,
    mapPrimaryModifier: Bool? = nil,
    localCursor: Bool? = nil
  ) async throws -> RemoteDesktopOpenResult {
    var params: JSONObject = [:]
    if let mode { params["mode"] = .string(mode.rawValue) }
    if let takeOver { params["takeOver"] = .bool(takeOver) }
    if let quality { params["quality"] = .string(quality.rawValue) }
    if let codec { params["codec"] = .string(codec.rawValue) }
    if let displayIndex { params["displayIndex"] = .int(displayIndex) }
    if let mapPrimaryModifier { params["mapPrimaryModifier"] = .bool(mapPrimaryModifier) }
    if let localCursor { params["localCursor"] = .bool(localCursor) }
    return try await send("remoteDesktop.open", params).decode()
  }

  /// Closes an active viewer session and releases capture resources on the host.
  public func close(viewerId: String) async throws {
    _ = try await send("remoteDesktop.close", ["viewerId": .string(viewerId)])
  }

  /// Claims exclusive interactive control for `viewerId`, demoting any existing controller to view-only.
  public func takeOver(viewerId: String) async throws -> RemoteDesktopModeResult {
    try await send("remoteDesktop.takeOver", ["viewerId": .string(viewerId)]).decode()
  }

  /// Switches `viewerId` between `control` and read-only `view` mode.
  public func setMode(viewerId: String, mode: RemoteDesktopMode) async throws -> RemoteDesktopModeResult {
    try await send("remoteDesktop.setMode", ["viewerId": .string(viewerId), "mode": .string(mode.rawValue)]).decode()
  }

  /// Switches the active captured monitor for `viewerId`.
  public func selectDisplay(viewerId: String, displayIndex: Int) async throws -> RemoteDesktopSelectDisplayResult {
    try await send(
      "remoteDesktop.selectDisplay",
      ["viewerId": .string(viewerId), "displayIndex": .int(displayIndex)]
    ).decode()
  }

  /// Updates the stream quality preset (`auto`, `smooth`, `crisp`, `native`).
  @discardableResult
  public func setQuality(viewerId: String, quality: RemoteDesktopQuality) async throws -> RemoteDesktopQuality {
    let result = try await send(
      "remoteDesktop.setQuality",
      ["viewerId": .string(viewerId), "quality": .string(quality.rawValue)]
    )
    if let raw = result["quality"]?.stringValue, let parsed = RemoteDesktopQuality(rawValue: raw) {
      return parsed
    }
    return quality
  }

  /// Pauses or resumes video delivery for `viewerId` (e.g. across app background/foreground transitions).
  @discardableResult
  public func pause(viewerId: String, paused: Bool) async throws -> Bool {
    let result = try await send(
      "remoteDesktop.pause",
      ["viewerId": .string(viewerId), "paused": .bool(paused)]
    )
    return result["paused"]?.boolValue ?? paused
  }

  /// Requests a fresh H.264 configuration record + IDR keyframe for `viewerId` without toggling pause.
  public func requestKeyframe(viewerId: String) async throws {
    _ = try await send("remoteDesktop.requestKeyframe", ["viewerId": .string(viewerId)])
  }

  /// Acknowledges received/decoded frames up to `seq` so the host's congestion & sliding-window control advances.
  public func ack(
    viewerId: String,
    seq: Int,
    recvAtUs: Int64? = nil,
    bytes: Int? = nil,
    decodeMs: Double? = nil
  ) async throws {
    var params: JSONObject = [
      "viewerId": .string(viewerId),
      "seq": .int(seq),
    ]
    if let recvAtUs, recvAtUs >= 0 {
      params["recvAtUs"] = .int(Int(recvAtUs))
    }
    if let bytes, bytes > 0 {
      params["bytes"] = .int(bytes)
    }
    if let decodeMs, decodeMs.isFinite {
      params["decodeMs"] = .double(decodeMs)
    }
    _ = try await send("remoteDesktop.ack", params)
  }

  /// Sends a pointer, wheel, key, or atomic Unicode text input event for `viewerId`.
  public func input(viewerId: String, event: RemoteDesktopInputEvent) async throws {
    _ = try await send(
      "remoteDesktop.input",
      ["viewerId": .string(viewerId), "event": event.json]
    )
  }
}
