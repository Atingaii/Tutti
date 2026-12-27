import Foundation
import KettuKit
import Synchronization
import UIKit

/// Executes a host RPC for interactive Live Activity and notification actions without waiting for
/// SwiftUI's `WindowGroup` scene or `AppModel` to mount.
///
/// When iOS wakes a terminated app in the background to perform a `LiveActivityIntent` or
/// `UNNotificationResponse`, no SwiftUI scene is created, so awaiting `attachedApp()` would hang
/// indefinitely. This responder reuses the connection of the app in front when there is one and
/// otherwise dials a lightweight standalone `RemoteChannel` from persisted `KnownHostStore`,
/// `DeviceKeyStore`, and `TuttiWorkspace`.
enum BackgroundResponder {
  enum ConnectionError: Error {
    case unknownHost
  }

  /// Runs `operation` against the host identified by `signingHostId`, over the app's connection
  /// while the app is in front, and over one of its own otherwise. In the background the app's may
  /// have gone while iOS had the app suspended: it still says connected, so that no screen shows a
  /// drop, and it is not made again before the app is back.
  @MainActor
  static func withHostClient<T: Sendable>(
    signingHostId: String,
    app: AppModel?,
    timeout: Duration,
    operation: @escaping @Sendable (HostClient, RemoteChannel?) async throws -> T
  ) async throws -> T {
    if let app, app.foreground,
      let liveHost = app.hosts.first(where: { host in
        app.knownHosts.hosts.first(where: { $0.id == host.id })?.signingId == signingHostId
      }), liveHost.state == .connected
    {
      let client = liveHost.client
      let remote = liveHost.remote
      return try await withTimeout(timeout) {
        try await operation(client, remote)
      }
    }

    let channel: RemoteChannel
    if let app {
      guard let known = app.knownHosts.hosts.first(where: { $0.signingId == signingHostId }) else {
        throw ConnectionError.unknownHost
      }
      guard !known.belongsElsewhere(signedIn: app.account.signedInId.value) else {
        throw ConnectionError.unknownHost
      }
      channel = app.channel(to: known)
    } else {
      let store = KnownHostStore()
      guard let known = store.hosts.first(where: { $0.signingId == signingHostId }) else {
        throw ConnectionError.unknownHost
      }
      channel = try await makeStandaloneChannel(to: known)
    }

    let messages = channel.messages()
    let draining = Task { for await _ in messages {} }
    defer {
      draining.cancel()
      Task { await channel.stop() }
    }
    let client = HostClient(channel: channel)
    return try await withTimeout(timeout) {
      try await operation(client, channel)
    }
  }

  /// `withHostClient` for a message, whose `operation` takes the id it goes with. Running out of
  /// time throws `TimedOut` while the host was not reached, so nothing went out, and the host's
  /// `timeout` once the message was on its way, when it may have arrived.
  @MainActor
  static func sendMessage<T: Sendable>(
    signingHostId: String, app: AppModel?, timeout: Duration, to scope: String,
    operation: @escaping @Sendable (HostClient, _ requestId: String) async throws -> T
  ) async throws -> T {
    let requestId = UUID().uuidString.lowercased()
    let went = WentOut()
    do {
      return try await withHostClient(signingHostId: signingHostId, app: app, timeout: timeout) { client, _ in
        // Any answer, a refusal too, says the host is reached.
        _ = try? await client.checkSend(requestId, to: scope)
        try Task.checkCancellation()
        went.mark()
        return try await operation(client, requestId)
      }
    } catch is TimedOut where went.isMarked {
      throw HostRequestError(code: "timeout", message: "")
    }
  }

  private nonisolated final class WentOut: Sendable {
    private let value = Mutex(false)
    var isMarked: Bool { value.withLock { $0 } }
    func mark() { value.withLock { $0 = true } }
  }

  /// Builds a lightweight standalone `RemoteChannel` for cold background intent execution.
  @MainActor
  private static func makeStandaloneChannel(to host: KnownHost) async throws -> RemoteChannel {
    let services = CloudServices.current
    let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
    let platform = UIDevice.current.canonicalPlatform
    let core = TuttiWorkspace()
    let accountId = core.launchStatus.account?.profile.id
    guard !host.belongsElsewhere(signedIn: accountId) else { throw ConnectionError.unknownHost }
    let relayOn = UserDefaults.standard.object(forKey: AccountModel.relayKey) as? Bool ?? true
    let preference = RelayPreference(rawValue: UserDefaults.standard.string(forKey: AccountModel.preferredRelayKey))
    let regions = RelayRegionService(
      main: services.relay, keys: services.regionKeys,
      file: (AppGroup.container ?? URL.applicationSupportDirectory).appending(path: "relay-regions.json"),
      accessToken: { _ in nil },
      exchange: { try await core.relayToken() },
      preference: preference)
    await regions.setForeground(false)
    await regions.setActive(accountId != nil && relayOn)
    let relayAccess = RemoteChannel.RelayAccess(
      main: services.relay,
      token: { await regions.token(refused: $0) },
      regions: regions,
      allowed: { UserDefaults.standard.object(forKey: AccountModel.relayKey) as? Bool ?? true })
    let clientInfo = ClientInfo(version: version ?? "0.0.0", platform: platform)
    let deviceKeys = DeviceKeyStore.shared
    return RemoteChannel(
      host: host, client: clientInfo, deviceKey: { try deviceKeys.key() }, relay: relayAccess,
      account: { accountId })
  }
}
