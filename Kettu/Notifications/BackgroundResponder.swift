import Foundation
import KettuKit
import UIKit

/// Executes a host RPC for interactive Live Activity and notification actions without waiting for
/// SwiftUI's `WindowGroup` scene or `AppModel` to mount.
///
/// When iOS wakes a terminated app in the background to perform a `LiveActivityIntent` or
/// `UNNotificationResponse`, no SwiftUI scene is created, so awaiting `attachedApp()` would hang
/// indefinitely. This responder reuses an already-connected live `HostModel` when available and
/// otherwise dials a lightweight standalone `RemoteChannel` from persisted `KnownHostStore`,
/// `DeviceKeyStore`, and `KettuAccount`.
enum BackgroundResponder {
  enum ConnectionError: Error {
    case unknownHost
  }

  /// Runs `operation` against the host identified by `signingHostId`, preferring an already
  /// connected live host and falling back to an ephemeral standalone `RemoteChannel` on cold wake.
  @MainActor
  static func withHostClient<T: Sendable>(
    signingHostId: String,
    app: AppModel?,
    timeout: Duration,
    operation: @escaping @Sendable (HostClient, RemoteChannel?) async throws -> T
  ) async throws -> T {
    if let app,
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
      channel = app.channel(to: known)
    } else {
      let store = KnownHostStore()
      guard let known = store.hosts.first(where: { $0.signingId == signingHostId }) else {
        throw ConnectionError.unknownHost
      }
      channel = makeStandaloneChannel(to: known)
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

  /// Builds a lightweight standalone `RemoteChannel` for cold background intent execution.
  @MainActor
  private static func makeStandaloneChannel(to host: KnownHost) -> RemoteChannel {
    let services = CloudServices.current
    let device = UIDevice.current
    #if arch(arm64)
      let arch = "arm64"
    #else
      let arch = "x86_64"
    #endif
    let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
    let platform = device.canonicalPlatform
    let accountClient = AccountClientInfo(
      name: device.model, os: platform, arch: arch, version: version)
    let language: @Sendable () -> String = {
      (ShownLanguage.code ?? Bundle.main.preferredLocalizations.first)?.hasPrefix("zh") == true ? "zh-CN" : "en"
    }
    let core = KettuAccount(
      service: AccountService(base: services.account), client: accountClient, language: language)
    let accountId = core.launchStatus.account?.profile.id
    let preference = RelayPreference(rawValue: UserDefaults.standard.string(forKey: AccountModel.preferredRelayKey))
    let regions = RelayRegionService(
      main: services.relay, keys: services.regionKeys,
      file: (AppGroup.container ?? URL.applicationSupportDirectory).appending(path: "relay-regions.json"),
      accessToken: { await core.accessToken(refused: $0) },
      exchange: { try await core.relayToken() },
      preference: preference)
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
