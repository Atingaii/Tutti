import Foundation
import Synchronization
import os

/// Dedicated X25519 key pair used exclusively for sealing and opening Live Activity envelopes.
///
/// Storing this dedicated key in the App Group container with
/// `.completeFileProtectionUntilFirstUserAuthentication` completely decouples `KettuWidgets` from
/// `securityd` / Keychain XPC (which fails with `OSStatus -25291` inside iOS 27 widget rendering
/// sandboxes) without exposing the device's primary Noise identity key.
public final class LiveActivityKeyStore: Sendable {
  fileprivate struct StoredKey: Codable, Sendable {
    var version = 1
    var privateKey: Data
  }

  /// Process-wide shared Live Activity key store.
  public static let shared = LiveActivityKeyStore()

  private let folderProvider: @Sendable () -> URL?
  private let cached = Mutex<NoiseKeyPair?>(nil)

  public init(folder: @escaping @Sendable () -> URL? = { AppGroup.container }) {
    self.folderProvider = folder
  }

  /// Returns the existing Live Activity key pair or creates and persists a new one in the App Group.
  /// Intended for the main app process only; widget extensions should call `existingKey()`.
  public func key() throws -> NoiseKeyPair {
    try cached.withLock { cached in
      if let cached { return cached }
      guard let folder = folderProvider() else {
        throw LiveActivityKeyError.missingAppGroup
      }
      let file = AppGroupFile.liveActivityKey(in: folder)
      if let stored = file.read(), let existing = try? NoiseKeyPair(rawPrivateKey: stored.privateKey) {
        cached = existing
        return existing
      }
      let fresh = NoiseKeyPair()
      try file.write(StoredKey(privateKey: fresh.rawPrivateKey))
      cached = fresh
      return fresh
    }
  }

  /// Returns the persisted Live Activity key pair if already created by the main app; nil otherwise.
  /// Performs zero Keychain / `securityd` calls, making it safe inside widget extensions on all iOS versions.
  public func existingKey() -> NoiseKeyPair? {
    cached.withLock { cached -> NoiseKeyPair? in
      if let cached { return cached }
      guard let folder = folderProvider() else { return nil }
      let file = AppGroupFile.liveActivityKey(in: folder)
      guard let stored = file.read() else { return nil }
      do {
        let pair = try NoiseKeyPair(rawPrivateKey: stored.privateKey)
        cached = pair
        return pair
      } catch {
        Logger.push.error("LiveActivityKeyStore failed to decode persisted key")
        return nil
      }
    }
  }

  /// Base64url-encoded 32-byte X25519 public key advertised to hosts in `target.activity.key`.
  public var publicKeyBase64URL: String? {
    (try? key())?.publicKey.base64URL
  }

  /// Clears the in-memory cache (used by tests after modifying files on disk).
  public func clearCache() {
    cached.withLock { $0 = nil }
  }
}

public enum LiveActivityKeyError: Error, Hashable, Sendable {
  case missingAppGroup
}

extension AppGroupFile {
  fileprivate static func liveActivityKey(in folder: URL) -> Self where Value == LiveActivityKeyStore.StoredKey {
    Self(
      url: folder.appending(path: "live-activity-key.json"),
      protection: .completeFileProtectionUntilFirstUserAuthentication)
  }
}
