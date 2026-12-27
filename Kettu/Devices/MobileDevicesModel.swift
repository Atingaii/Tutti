import KettuKit
import Observation
import SwiftUI

/// A host's mobile devices while the host is on the device: what the host can run, its devices
/// and which session holds each, and the stream of the one on screen. It outlives the device
/// view, so the channel's one stream of device events is read once.
@Observable
final class MobileDevicesModel {
  private struct Entry {
    weak var host: HostModel?
    let model: MobileDevicesModel
  }

  @ObservationIgnored private static var models: [ObjectIdentifier: Entry] = [:]

  /// The host's model, made the first time; it asks the host what it can run once connected.
  static func of(_ host: HostModel) -> MobileDevicesModel {
    models = models.filter { $0.value.host != nil }
    if let entry = models[ObjectIdentifier(host)] { return entry.model }
    let model = MobileDevicesModel(
      channel: host.client.channel, messages: host.deviceMessages(), listWatcher: host.deviceListWatcher)
    models[ObjectIdentifier(host)] = Entry(host: host, model: model)
    return model
  }

  let client: MobileDeviceClient
  let listWatcher: MobileDeviceListWatcher
  private(set) var environment: MobileDeviceEnvironment?
  /// Every device on the host, as it last listed them.
  private(set) var devices: [MobileDevice] = []
  /// Whether the host lets this device use its mobile devices: nil until it answers, false for a
  /// host without a device host or one that does not let devices use it.
  private(set) var offered: Bool?
  private(set) var connection: ConnectionState = .connecting
  /// The device each session is opening, booting it first when it is off.
  private(set) var opening: [String: String] = [:]
  var error: String?
  /// The device the user chose or its page showed last, by session.
  private var selection: [String: String] = [:]
  /// The stream on screen, at most one.
  private(set) var stream: DeviceStream?

  @ObservationIgnored private var task: Task<Void, Never>?
  @ObservationIgnored private var resuming = false
  @ObservationIgnored private var loading = false

  private init(
    channel: any HostChannel, messages: AsyncStream<ChannelMessage>, listWatcher: MobileDeviceListWatcher
  ) {
    client = MobileDeviceClient(channel: channel)
    self.listWatcher = listWatcher
    task = Task { [weak self] in
      for await message in messages {
        guard let self else { return }
        await self.handle(message)
      }
    }
  }

  isolated deinit {
    task?.cancel()
  }

  private func handle(_ message: ChannelMessage) async {
    switch message {
    case .state(let state):
      connection = state
      guard state == .connected else { return }
      if resuming {
        resuming = false
        return
      }
      // A new session on the host has no watch and may be a different version of Kettu.
      await load()
      if let stream, stream.watching { stream.start() }
    case .resumed: resuming = true
    case .event(let json):
      // 在后台解码设备事件 JSON（含高频视频帧 Base64），在 for-await 中串行等待以严格保持事件顺序。
      let event = await Task.detached(priority: .userInitiated) {
        try? MobileDeviceEvent(json: json)
      }.value
      guard let event else { return }
      switch event {
      case .changed(let list): devices = list
      case .restarted:
        // The device host lost this device's watch. A new one knows its devices only once it has
        // listed them, so the list comes first, then the stream again from a keyframe.
        await load()
        if let stream, stream.watching { stream.restart() }
      case .screen(let deviceId, _), .stream(let deviceId, _, _):
        if stream?.deviceId == deviceId { stream?.receive(event) }
      case .frame(let frame):
        if stream?.deviceId == frame.deviceId { stream?.receive(event) }
      // An agent opening a device leaves the user's choice alone.
      case .opened, .other: break
      }
    case .closing, .deviceName, .host, .features, .terminal, .terminalsRestarted, .answered, .resync, .reach, .waiting:
      break
    }
  }

  /// Reads what the host can run and its devices.
  func load() async {
    guard connection == .connected, !loading else { return }
    loading = true
    defer { loading = false }
    do {
      async let environment = client.environment()
      async let devices = client.list()
      let read = try await (environment, devices)
      self.environment = read.0
      self.devices = read.1
      offered = true
    } catch {
      // An older host knows no device methods, and one that does not let devices use them refuses.
      let code = (error as? HostRequestError)?.code
      if ["unknown_method", "forbidden", "unavailable"].contains(code) { offered = false }
    }
  }

  /// Whether the session screen shows the devices button: the host can run devices, or the
  /// session holds one.
  func shows(for sessionId: String) -> Bool {
    guard offered == true else { return false }
    return environment?.runsDevices == true || devices.contains { $0.sessionId == sessionId }
  }

  func devices(of sessionId: String) -> [MobileDevice] { devices.filter { $0.sessionId == sessionId } }

  /// The devices the session can open: those no other session holds.
  func available(to sessionId: String, on platform: MobileDevice.Platform) -> [MobileDevice] {
    devices.filter { $0.platform == platform && ($0.sessionId == nil || $0.sessionId == sessionId) }
  }

  func selected(in sessionId: String) -> MobileDevice? {
    let held = devices(of: sessionId)
    return held.first { $0.id == selection[sessionId] } ?? held.first
  }

  func select(_ deviceId: String, in sessionId: String) { selection[sessionId] = deviceId }

  /// Gives the device to the session and shows it, booting it first when it is shut down.
  func open(_ deviceId: String, in sessionId: String) async {
    opening[sessionId] = deviceId
    defer { opening[sessionId] = nil }
    do {
      let opened = try await client.open(deviceId, sessionId: sessionId)
      selection[sessionId] = opened.id
      if let index = devices.firstIndex(where: { $0.id == deviceId || $0.id == opened.id }) {
        devices[index] = opened
      } else {
        devices.append(opened)
      }
      error = nil
    } catch {
      self.error = error.localizedDescription
    }
  }

  /// Takes the device from the session; `shutdown` also shuts a simulator or emulator down.
  func close(_ device: MobileDevice, in sessionId: String, shutdown: Bool) async {
    if stream?.deviceId == device.id { endStream() }
    do {
      try await client.close(device.id, sessionId: sessionId, shutdown: shutdown)
      if selection[sessionId] == device.id { selection[sessionId] = nil }
    } catch {
      self.error = error.localizedDescription
    }
  }

  /// Takes the device from its agent, cancelling what the agent is doing on it.
  func takeOver(_ device: MobileDevice, in sessionId: String) async {
    do { try await client.stopAgent(device.id, sessionId: sessionId) } catch { self.error = error.localizedDescription }
  }

  func handBack(_ device: MobileDevice, in sessionId: String) async {
    do { try await client.handBack(device.id, sessionId: sessionId) } catch { self.error = error.localizedDescription }
  }

  // MARK: The stream on screen

  /// The device's stream, started; the stream of any other device ends.
  func startStream(_ deviceId: String, in sessionId: String) -> DeviceStream {
    if let stream, stream.deviceId == deviceId, stream.sessionId == sessionId {
      if !stream.watching { stream.start() }
      return stream
    }
    endStream()
    let stream = DeviceStream(deviceId: deviceId, sessionId: sessionId, client: client)
    self.stream = stream
    stream.start()
    return stream
  }

  func endStream() {
    stream?.stop()
    stream = nil
  }
}
