import Foundation
import Synchronization
import Testing

@testable import KettuKit

private final class DeviceWatchTestChannel: HostChannel {
  private let handler: @Sendable (String, JSONValue) async throws -> JSONValue
  private let recorded = Mutex<[(method: String, params: JSONValue)]>([])

  init(handler: @escaping @Sendable (String, JSONValue) async throws -> JSONValue = { _, _ in .null }) {
    self.handler = handler
  }

  var requests: [(method: String, params: JSONValue)] {
    recorded.withLock { $0 }
  }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    recorded.withLock { $0.append((method, params)) }
    return try await handler(method, params)
  }

  func messages() -> AsyncStream<ChannelMessage> {
    AsyncStream { $0.finish() }
  }
}

@Suite struct DeviceListWatchProtocolTests {
  private static func features(in message: JSONValue?) -> [String] {
    guard case .array(let list)? = message?["features"] else { return [] }
    return list.compactMap(\.stringValue)
  }

  @Test func helloMessageDeclaresDeviceListWatchOnlyWhenEnabled() {
    let client = ClientInfo(version: "0.1.0", platform: "iOS 27.2")

    let defaultFeatures = Self.features(in: helloMessage(client))
    #expect(!defaultFeatures.contains(deviceListWatchFeature))

    let enabledFeatures = Self.features(in: helloMessage(client, deviceListWatch: true))
    #expect(enabledFeatures.contains(deviceListWatchFeature))

    let withRegions = Self.features(in: helloMessage(client, regions: true, deviceListWatch: true))
    #expect(withRegions.contains(deviceListWatchFeature))
    #expect(withRegions.contains(RelayRegions.channelFeature))
  }

  @Test func remoteChannelAdvertisesDeviceListWatchInHelloFeatures() async throws {
    let host = TestHost()
    let device = NoiseKeyPair()
    await host.pair(device.publicKey)
    let store = KnownHostStore(file: FileManager.default.temporaryDirectory.appending(path: "kettu-\(UUID()).json"))
    let known = KnownHost(
      name: "Studio", publicKey: host.key.publicKey,
      addresses: [DirectAddress(host: "127.0.0.1", port: 47123)])
    let channel = RemoteChannel(
      host: known, client: ClientInfo(version: "1.2.3", platform: "iOS 27.2"),
      deviceKey: { device }, store: store,
      connect: { _ in await host.connect() })
    let stream = channel.messages()
    var iterator = stream.makeAsyncIterator()
    while let message = await iterator.next() {
      if case .state(.connected) = message { break }
    }
    let hello = try #require(await host.hellos.first)
    let features = Self.features(in: hello)
    #expect(features.contains(deviceListWatchFeature))
    await channel.stop()
  }

  @Test func watchListAndUnwatchListSendEmptyParamsAndTolerateLegacyErrors() async throws {
    let okChannel = DeviceWatchTestChannel()
    let okClient = MobileDeviceClient(channel: okChannel)
    try await okClient.watchList()
    try await okClient.unwatchList()
    #expect(okChannel.requests.map(\.method) == ["devices.watchList", "devices.unwatchList"])
    #expect(okChannel.requests.allSatisfy { $0.params == .object([:]) })

    for legacyCode in ["unknown_method", "method_not_found"] {
      let legacyChannel = DeviceWatchTestChannel { method, _ in
        throw HostRequestError(code: legacyCode, message: "Unknown method: \(method)")
      }
      let legacyClient = MobileDeviceClient(channel: legacyChannel)
      try await legacyClient.watchList()
      try await legacyClient.unwatchList()
      #expect(legacyChannel.requests.map(\.method) == ["devices.watchList", "devices.unwatchList"])
    }

    let forbiddenChannel = DeviceWatchTestChannel { _, _ in
      throw HostRequestError(code: "forbidden", message: "Devices are disabled")
    }
    let forbiddenClient = MobileDeviceClient(channel: forbiddenChannel)
    await #expect(throws: HostRequestError(code: "forbidden", message: "Devices are disabled")) {
      try await forbiddenClient.watchList()
    }
    await #expect(throws: HostRequestError(code: "forbidden", message: "Devices are disabled")) {
      try await forbiddenClient.unwatchList()
    }
  }
}

@Suite @MainActor struct MobileDeviceListWatcherTests {
  @Test func refCountsConsumersAndSendsOnlyOnZeroOneEdges() async {
    let channel = DeviceWatchTestChannel()
    let watcher = MobileDeviceListWatcher(devices: MobileDeviceClient(channel: channel))

    watcher.reconnected()
    await watcher.flush()
    #expect(channel.requests.isEmpty)
    #expect(!watcher.isWatching)

    let first = UUID()
    let second = UUID()

    watcher.retain(first)
    watcher.retain(first)
    watcher.retain(second)
    await watcher.flush()
    #expect(watcher.isWatching)
    #expect(watcher.isRetained(first))
    #expect(watcher.isRetained(second))
    #expect(channel.requests.map(\.method) == ["devices.watchList"])

    watcher.release(first)
    await watcher.flush()
    #expect(watcher.isWatching)
    #expect(!watcher.isRetained(first))
    #expect(channel.requests.map(\.method) == ["devices.watchList"])

    watcher.release(second)
    await watcher.flush()
    #expect(!watcher.isWatching)
    #expect(channel.requests.map(\.method) == ["devices.watchList", "devices.unwatchList"])

    // Releasing an unknown or already-released token sends nothing.
    watcher.release(second)
    watcher.release(UUID())
    await watcher.flush()
    #expect(channel.requests.map(\.method) == ["devices.watchList", "devices.unwatchList"])
  }

  @Test func resendsAfterDevicesRestartedAndNonResumeReconnectNotResume() async {
    let channel = DeviceWatchTestChannel()
    let watcher = MobileDeviceListWatcher(devices: MobileDeviceClient(channel: channel))
    watcher.reconnected()

    // Restart while nobody watches sends nothing.
    watcher.onDevicesRestarted()
    await watcher.flush()
    #expect(channel.requests.isEmpty)

    let token = UUID()
    watcher.retain(token)
    await watcher.flush()
    #expect(channel.requests.map(\.method) == ["devices.watchList"])

    // devices.restarted while watching must re-send devices.watchList.
    watcher.onDevicesRestarted()
    await watcher.flush()
    #expect(channel.requests.map(\.method) == ["devices.watchList", "devices.watchList"])

    // Resumed connection preserves host watch state without a redundant RPC.
    watcher.disconnected()
    watcher.resumed()
    await watcher.flush()
    #expect(channel.requests.map(\.method) == ["devices.watchList", "devices.watchList"])

    // Non-resume reconnect resets host state and must re-send devices.watchList.
    watcher.disconnected()
    watcher.reconnected()
    await watcher.flush()
    #expect(channel.requests.map(\.method) == ["devices.watchList", "devices.watchList", "devices.watchList"])

    // devices.restarted while offline causes resume to re-send devices.watchList.
    watcher.disconnected()
    watcher.onDevicesRestarted()
    await watcher.flush()
    #expect(channel.requests.count == 3)
    watcher.resumed()
    await watcher.flush()
    #expect(
      channel.requests.map(\.method) == [
        "devices.watchList", "devices.watchList", "devices.watchList", "devices.watchList",
      ])

    // Leaving while offline and then resuming must send devices.unwatchList.
    watcher.disconnected()
    watcher.release(token)
    await watcher.flush()
    #expect(channel.requests.count == 4)
    watcher.resumed()
    await watcher.flush()
    #expect(
      channel.requests.map(\.method) == [
        "devices.watchList", "devices.watchList", "devices.watchList", "devices.watchList", "devices.unwatchList",
      ])

    // Fresh non-resume connection while unwatched sends nothing.
    watcher.disconnected()
    watcher.reconnected()
    await watcher.flush()
    #expect(channel.requests.count == 5)
  }

  @Test func retainsBeforeFirstConnectThenSendsOnceConnected() async {
    let channel = DeviceWatchTestChannel()
    let watcher = MobileDeviceListWatcher(devices: MobileDeviceClient(channel: channel))
    let token = UUID()

    watcher.retain(token)
    await watcher.flush()
    #expect(channel.requests.isEmpty)

    watcher.reconnected()
    await watcher.flush()
    #expect(channel.requests.map(\.method) == ["devices.watchList"])

    // Leaving before a non-resume reconnect sends nothing once connected.
    watcher.disconnected()
    watcher.release(token)
    watcher.reconnected()
    await watcher.flush()
    #expect(channel.requests.map(\.method) == ["devices.watchList"])
  }

  @Test func retriesTransientErrorsAndSettlesLegacyUnknownMethod() async {
    let attempts = Mutex(0)
    let transientChannel = DeviceWatchTestChannel { method, _ in
      if method == "devices.watchList" {
        let count = attempts.withLock { value -> Int in
          value += 1
          return value
        }
        if count == 1 {
          throw HostRequestError(code: "unavailable", message: "device host starting")
        }
      }
      return .null
    }
    let watcher = MobileDeviceListWatcher(devices: MobileDeviceClient(channel: transientChannel))
    watcher.reconnected()
    let token = UUID()

    watcher.retain(token)
    await watcher.flush()
    #expect(attempts.withLock { $0 } == 1)

    // First watchList failed transiently, so resuming retries it.
    watcher.disconnected()
    watcher.resumed()
    await watcher.flush()
    #expect(attempts.withLock { $0 } == 2)

    // Once settled, another resume does not send redundantly.
    watcher.disconnected()
    watcher.resumed()
    await watcher.flush()
    #expect(attempts.withLock { $0 } == 2)

    // Older hosts replying unknown_method or method_not_found settle cleanly without retry loops.
    for code in ["unknown_method", "method_not_found"] {
      let legacyChannel = DeviceWatchTestChannel { method, _ in
        throw HostRequestError(code: code, message: "Unknown method: \(method)")
      }
      let legacyWatcher = MobileDeviceListWatcher(devices: MobileDeviceClient(channel: legacyChannel))
      legacyWatcher.reconnected()
      legacyWatcher.retain(token)
      await legacyWatcher.flush()
      legacyWatcher.disconnected()
      legacyWatcher.resumed()
      await legacyWatcher.flush()
      #expect(legacyChannel.requests.map(\.method) == ["devices.watchList"])

      legacyWatcher.release(token)
      await legacyWatcher.flush()
      #expect(legacyChannel.requests.map(\.method) == ["devices.watchList", "devices.unwatchList"])
    }
  }

  @Test func skipsStaleQueuedRpcAfterNonResumeReconnect() async {
    let firstStarted = AsyncStream.makeStream(of: Void.self)
    let releaseFirst = AsyncStream.makeStream(of: Void.self)
    let callCount = Mutex(0)
    let channel = DeviceWatchTestChannel { _, _ in
      let index = callCount.withLock { value -> Int in
        value += 1
        return value
      }
      if index == 1 {
        firstStarted.continuation.yield()
        var iterator = releaseFirst.stream.makeAsyncIterator()
        _ = await iterator.next()
        throw HostRequestError(code: "disconnected", message: "connection closed")
      }
      return .null
    }

    let watcher = MobileDeviceListWatcher(devices: MobileDeviceClient(channel: channel))
    watcher.reconnected()
    let token = UUID()

    // Start watchList (blocked in flight), then queue unwatchList behind it.
    watcher.retain(token)
    var startedIterator = firstStarted.stream.makeAsyncIterator()
    _ = await startedIterator.next()
    watcher.release(token)

    // A non-resume reconnect happens while unwatched: the queued stale unwatchList must not fire on
    // the fresh connection, and the failing watchList must not corrupt synced state.
    watcher.disconnected()
    watcher.reconnected()
    releaseFirst.continuation.yield()
    await watcher.flush()
    #expect(channel.requests.map(\.method) == ["devices.watchList"])

    // A subsequent resume while still unwatched sends nothing.
    watcher.disconnected()
    watcher.resumed()
    await watcher.flush()
    #expect(channel.requests.map(\.method) == ["devices.watchList"])
  }
}
