import Foundation

/// Typed requests to a host's device host, over the host's channel, named and shaped as its
/// `devices.*` methods.
public struct MobileDeviceClient: Sendable {
  public let channel: any HostChannel

  public init(channel: any HostChannel) {
    self.channel = channel
  }

  private func send(_ method: String, _ params: JSONObject) async throws -> JSONValue {
    try await channel.request(method, .object(params))
  }

  /// The host serves a device only to the session holding it, so each call on it names that session.
  private func held(_ deviceId: String, _ sessionId: String) -> JSONObject {
    ["deviceId": .string(deviceId), "sessionId": .string(sessionId)]
  }

  public func environment() async throws -> MobileDeviceEnvironment {
    try await send("devices.environment", [:]).decode()
  }

  /// Every device on the host; one this version cannot read is left out.
  public func list() async throws -> [MobileDevice] {
    let result = try await send("devices.list", [:])
    guard case .array = result else {
      throw HostRequestError(code: "internal", message: t("The host sent a malformed device list."))
    }
    return MobileDevice.list(result)
  }

  /// Asks the host to poll simulators and phones while the device list is on screen.
  /// Silently ignores `unknown_method` / `method_not_found` from older hosts.
  public func watchList() async throws {
    do {
      _ = try await send("devices.watchList", [:])
    } catch let error as HostRequestError
      where error.code == "unknown_method" || error.code == "method_not_found"
    {
      return
    }
  }

  /// Asks the host to stop polling simulators and phones once the device list leaves the screen.
  /// Silently ignores `unknown_method` / `method_not_found` from older hosts.
  public func unwatchList() async throws {
    do {
      _ = try await send("devices.unwatchList", [:])
    } catch let error as HostRequestError
      where error.code == "unknown_method" || error.code == "method_not_found"
    {
      return
    }
  }

  /// The devices agents on the host use without asking first, by id.
  public func allowed() async throws -> [String] {
    let result = try await send("devices.allowed", [:])
    guard case .array(let ids) = result["deviceIds"] else {
      throw HostRequestError(code: "internal", message: t("The host sent a malformed device list."))
    }
    return ids.compactMap(\.stringValue)
  }

  /// The device's next agent asks again.
  public func forget(_ deviceId: String) async throws {
    _ = try await send("devices.forget", ["deviceId": .string(deviceId)])
  }

  /// Gives the device to the session, booting a simulator or emulator that is shut down. An
  /// emulator that boots comes back under its running id.
  public func open(_ deviceId: String, sessionId: String) async throws -> MobileDevice {
    try await send("devices.open", ["deviceId": .string(deviceId), "sessionId": .string(sessionId)]).decode()
  }

  /// Takes the device from the session; `shutdown` also shuts a simulator or emulator down.
  public func close(_ deviceId: String, sessionId: String, shutdown: Bool = false) async throws {
    _ = try await send(
      "devices.close", ["deviceId": .string(deviceId), "sessionId": .string(sessionId), "shutdown": .bool(shutdown)])
  }

  /// Starts the device's frames to this device, from a keyframe; the screen when the host knows it.
  public func watch(_ deviceId: String, sessionId: String) async throws -> MobileDeviceScreen? {
    let result = try await send("devices.watch", held(deviceId, sessionId))
    return try? (result["screen"] ?? .null).decode(as: MobileDeviceScreen.self)
  }

  /// The device's own frame, which the host reads only while its stream runs; nil for a device
  /// it has none for, which the client draws a plain frame around.
  public func chrome(_ deviceId: String, sessionId: String) async throws -> MobileDeviceChrome? {
    try MobileDeviceChrome.read(try await send("devices.frame", held(deviceId, sessionId)))
  }

  public func unwatch(_ deviceId: String, sessionId: String) async throws {
    _ = try await send("devices.unwatch", held(deviceId, sessionId))
  }

  /// The frames up to `seq` are decoded; the host sends more only as these arrive.
  public func ack(_ deviceId: String, sessionId: String, seq: Int) async throws {
    _ = try await send(
      "devices.ack", ["deviceId": .string(deviceId), "sessionId": .string(sessionId), "seq": .int(seq)])
  }

  public func input(_ deviceId: String, sessionId: String, _ input: MobileDeviceInput) async throws {
    _ = try await send(
      "devices.input", ["deviceId": .string(deviceId), "sessionId": .string(sessionId), "input": input.json])
  }

  /// The device's screen as a PNG, which the channel carries as base64.
  public func screenshot(_ deviceId: String, sessionId: String) async throws -> Data {
    let field = try await send("devices.screenshot", held(deviceId, sessionId))["png"]
    guard let png = field?.bytesValue ?? field?.stringValue.flatMap({ Data(base64Encoded: $0) }) else {
      throw HostRequestError(code: "internal", message: t("The host sent a malformed screenshot."))
    }
    return png
  }

  /// Hands the device back to the agent after the user took over.
  public func handBack(_ deviceId: String, sessionId: String) async throws {
    _ = try await send("devices.handBack", held(deviceId, sessionId))
  }

  /// Cancels the agent's current call on the device and gives the user control.
  public func stopAgent(_ deviceId: String, sessionId: String) async throws {
    _ = try await send("devices.stopAgent", held(deviceId, sessionId))
  }
}
