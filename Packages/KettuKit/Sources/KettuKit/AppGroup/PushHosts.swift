import Foundation
import os

/// The hosts whose notifications the app's extensions open: each host's signing key by the id its
/// notifications name it by, as the app last kept it. A host this device no longer knows is left
/// out, so what it sends is dropped.
public struct PushHosts: Codable, Hashable, Sendable {
  public struct Host: Codable, Hashable, Sendable {
    /// The id the host's notifications name it by.
    public var id: String
    /// Its Ed25519 public key.
    public var key: Data
    /// The host's id in the app, which the app's links name.
    public var appId: String
    public var name: String
    /// Its `process.platform`, whose logo the Live Activity shows; absent in a file written
    /// before it.
    public var platform: String?
    /// What to add to the host's times to have them in this device's, in milliseconds; absent
    /// until the app read the host's clock.
    public var clockOffset: Double?

    public init(
      id: String, key: Data, appId: String, name: String, platform: String? = nil, clockOffset: Double? = nil
    ) {
      self.id = id
      self.key = key
      self.appId = appId
      self.name = name
      self.platform = platform
      self.clockOffset = clockOffset
    }

    /// A time the host sent, on this device's clock.
    public func local(_ hostTime: Date) -> Date { hostTime.addingTimeInterval((clockOffset ?? 0) / 1000) }
  }

  public var hosts: [Host]

  public init(hosts: [Host] = []) {
    self.hosts = hosts
  }

  /// The known hosts that said their signing key, preferring live signing keys received during
  /// the current session over persisted keys in case persistence lagged or the key rotated.
  public init(known: [KnownHost], liveKeys: [String: Data] = [:], clockOffsets: [String: Double] = [:]) {
    hosts = known.compactMap { host in
      guard !host.wasRemoved, let key = liveKeys[host.id] ?? host.signingKey else { return nil }
      return Host(
        id: Relay.hostId(publicKey: key), key: key, appId: host.id, name: host.name, platform: host.platform,
        clockOffset: clockOffsets[host.id])
    }
  }

  /// The same hosts, each whose clock was not read yet with the offset `earlier` had of it.
  public func keepingClockOffsets(of earlier: PushHosts?) -> PushHosts {
    var next = self
    for index in next.hosts.indices where next.hosts[index].clockOffset == nil {
      next.hosts[index].clockOffset = earlier?.host(next.hosts[index].id)?.clockOffset
    }
    return next
  }

  public func host(_ id: String) -> Host? { hosts.first { $0.id == id } }

  /// What opens envelopes with this device's key.
  public func opener(
    deviceKey: NoiseKeyPair,
    additionalKeys: [NoiseKeyPair] = [],
    fallbackKeyProvider: (@Sendable () -> NoiseKeyPair?)? = nil,
    recordDiagnostics: Bool = false
  ) -> PushOpener {
    PushOpener(
      deviceKey: deviceKey,
      additionalKeys: additionalKeys,
      fallbackKeyProvider: fallbackKeyProvider,
      hostKeys: Dictionary(hosts.map { ($0.id, $0.key) }, uniquingKeysWith: { _, last in last }),
      recordDiagnostics: recordDiagnostics)
  }
}

extension AppGroupFile {
  /// Readable once the device is first unlocked, since notifications arrive on a locked phone.
  public static func pushHosts(in folder: URL) -> Self where Value == PushHosts {
    Self(
      url: folder.appending(path: "push-hosts.json"), protection: .completeFileProtectionUntilFirstUserAuthentication)
  }
}

extension PushOpener {
  /// Opener tailored for Live Activities in `KettuWidgets` and main-app activity reconciliation.
  ///
  /// Uses the App Group's dedicated `LiveActivityKeyStore` file first with zero Keychain/securityd
  /// calls, preventing `OSStatus -25291` failures in iOS 27 widget sandboxes. Only falls back lazily
  /// to the Keychain device key if an envelope came from a legacy host without `activity.key`.
  public static func sharedForLiveActivity(
    liveKeys: LiveActivityKeyStore = .shared,
    deviceKeys: DeviceKeyStore = .shared,
    folder: URL? = AppGroup.container
  ) -> PushOpener? {
    guard let folder else {
      Logger.push.error("PushOpener(live) unavailable: missing App Group container")
      return nil
    }
    guard let hosts = AppGroupFile.pushHosts(in: folder).read() else {
      Logger.push.error("PushOpener(live) unavailable: push-hosts.json missing or unreadable")
      return nil
    }
    if let liveKey = liveKeys.existingKey() {
      return hosts.opener(
        deviceKey: liveKey,
        fallbackKeyProvider: { try? deviceKeys.existingKey() },
        recordDiagnostics: false)
    }
    // App has not persisted a dedicated Live Activity key yet: fall back to the shared Keychain key.
    do {
      guard let key = try deviceKeys.existingKey() else {
        Logger.push.error("PushOpener(live) unavailable: no live or device key available")
        return nil
      }
      return hosts.opener(deviceKey: key, recordDiagnostics: false)
    } catch let error as KeychainError {
      Logger.push.error("PushOpener(live) unavailable: keychain error status=\(error.status)")
      return nil
    } catch {
      Logger.push.error("PushOpener(live) unavailable: failed to read device key")
      return nil
    }
  }

  /// What an extension opens envelopes with: the device's key once the app made it, read from the
  /// keychain the app shares with its extensions (reusing the process-wide `DeviceKeyStore.shared`
  /// cache), and the hosts the app kept. Nil without either, as before the phone is first unlocked.
  public static func shared(keys: DeviceKeyStore = .shared) -> PushOpener? {
    guard let folder = AppGroup.container else {
      Logger.push.error("PushOpener unavailable: missing App Group container")
      return nil
    }
    guard let hosts = AppGroupFile.pushHosts(in: folder).read() else {
      Logger.push.error("PushOpener unavailable: push-hosts.json missing or unreadable")
      PushDiagnostics.record(code: "no-hosts", folder: folder)
      return nil
    }
    let liveKey = LiveActivityKeyStore.shared.existingKey()
    do {
      if let key = try keys.existingKey() {
        return hosts.opener(
          deviceKey: key,
          additionalKeys: liveKey.map { [$0] } ?? [],
          recordDiagnostics: true)
      }
      if let liveKey {
        return hosts.opener(deviceKey: liveKey, recordDiagnostics: true)
      }
      Logger.push.error("PushOpener unavailable: device key not found in shared keychain")
      PushDiagnostics.record(code: "no-key", folder: folder)
      return nil
    } catch let error as KeychainError {
      if let liveKey {
        Logger.push.info("PushOpener falling back to Live Activity key after keychain status=\(error.status)")
        return hosts.opener(deviceKey: liveKey, recordDiagnostics: false)
      }
      Logger.push.error("PushOpener unavailable: keychain error status=\(error.status)")
      PushDiagnostics.record(code: "keychain:\(error.status)", folder: folder)
      return nil
    } catch {
      if let liveKey {
        return hosts.opener(deviceKey: liveKey, recordDiagnostics: false)
      }
      Logger.push.error("PushOpener unavailable: failed to read device key")
      PushDiagnostics.record(code: "key-invalid", folder: folder)
      return nil
    }
  }
}

extension Logger {
  static let push = Logger(subsystem: "sh.kettu.ios", category: "push")
}
