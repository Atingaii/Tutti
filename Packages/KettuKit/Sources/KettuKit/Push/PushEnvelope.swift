import CryptoKit
import Foundation
import os

/// Notifications a host sends this device while it is away, through the project's push gateway,
/// as the hosts' `push.ts` defines them. From protocol 4 the device sets its APNs target and the
/// notifications it wants over the channel; the host seals each one to the device's X25519 key and
/// signs it with its Ed25519 key, so only this device reads it and no other host passes for this
/// one. The envelope, in bytes:
///
///     envelope = 0x01 || E || AES-256-GCM(key, nonce, aad = 0x01 || E, S || B)
///     key, nonce = HKDF-SHA256(X25519(device, E), salt = E || D, info = "kettu-push-seal/1"), 32 + 12 bytes
///     S = Ed25519 over "kettu-push-content/1\n" || D || E || B
///
/// E is a fresh X25519 key, D the device's public key and B the content, UTF-8 JSON.
public enum Push {
  /// The welcome's feature of a host that sends notifications.
  public static let feature = "push"
  /// The first protocol version in which a device may ask a host for notifications.
  public static let version = 4

  static let sealVersion: UInt8 = 1
  static let sealContext = "kettu-push-seal/1"
  static let contentContext = "kettu-push-content/1"
  static let keyBytes = 32
  static let signatureBytes = 64
  static let tagBytes = 16
  static let nonceBytes = 12

  /// An envelope opened with the device's key: the content's bytes, the host's signature over it
  /// and the text that signature covers.
  struct Opened: Sendable {
    var body: Data
    var signature: Data
    var signed: Data
  }

  /// Opens an envelope with the device's key; nil when it is not one sealed to that key.
  static func open(_ envelope: Data, device: NoiseKeyPair) -> Opened? {
    let envelope = Data(envelope)
    let header = 1 + keyBytes
    guard envelope.count >= header + tagBytes + signatureBytes, envelope.first == sealVersion else { return nil }
    let ephemeral = envelope.subdata(in: 1..<header)
    do {
      let publicKey = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: ephemeral)
      let shared = try device.privateKey.sharedSecretFromKeyAgreement(with: publicKey).withUnsafeBytes { Data($0) }
      // The hosts' WebCrypto refuses a low-order key; so does this side.
      guard shared.contains(where: { $0 != 0 }) else { return nil }
      let (key, nonce) = keys(shared: shared, ephemeral: ephemeral, device: device.publicKey)
      let sealed = envelope.subdata(in: header..<envelope.count)
      let box = try AES.GCM.SealedBox(
        nonce: AES.GCM.Nonce(data: nonce), ciphertext: sealed.dropLast(tagBytes), tag: sealed.suffix(tagBytes))
      let plain = try AES.GCM.open(box, using: key, authenticating: envelope.prefix(header))
      let signature = plain.prefix(signatureBytes)
      let body = plain.dropFirst(signatureBytes)
      return Opened(
        body: Data(body), signature: Data(signature),
        signed: signedText(device: device.publicKey, ephemeral: ephemeral, body: Data(body)))
    } catch {
      return nil
    }
  }

  /// The envelope's AES key and nonce from the X25519 secret.
  static func keys(shared: Data, ephemeral: Data, device: Data) -> (SymmetricKey, Data) {
    let okm = HKDF<SHA256>.deriveKey(
      inputKeyMaterial: SymmetricKey(data: shared), salt: ephemeral + device, info: Data(sealContext.utf8),
      outputByteCount: keyBytes + nonceBytes
    ).withUnsafeBytes { Data($0) }
    return (SymmetricKey(data: okm.prefix(keyBytes)), okm.suffix(nonceBytes))
  }

  static func signedText(device: Data, ephemeral: Data, body: Data) -> Data {
    Data("\(contentContext)\n".utf8) + device + ephemeral + body
  }

  /// Whether the host whose Ed25519 key is `hostKey` signed what was opened.
  static func verify(_ opened: Opened, hostKey: Data) -> Bool {
    guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: hostKey) else { return false }
    return key.isValidSignature(opened.signature, for: opened.signed)
  }
}

/// Opens what hosts send this device: the envelopes of its notifications and of its Live
/// Activity's state, each checked against the key of the host it names.
public struct PushOpener: Sendable {
  /// Primary X25519 key pair used first when opening envelopes.
  public let deviceKey: NoiseKeyPair
  /// Additional candidate X25519 key pairs tried if `deviceKey` does not open the envelope.
  public let additionalKeys: [NoiseKeyPair]
  /// Optional lazy fallback key provider invoked only when all eager keys fail AEAD decryption.
  /// Allows Live Activity extensions to avoid touching Keychain/securityd on modern hosts while
  /// remaining compatible with legacy hosts that still seal to the primary device key.
  private let fallbackKeyProvider: (@Sendable () -> NoiseKeyPair?)?
  /// The Ed25519 keys of the hosts this device knows, by their ids.
  public let hostKeys: [String: Data]
  /// Whether failure reason codes are persisted to the App Group diagnostic log.
  public let recordDiagnostics: Bool

  public init(
    deviceKey: NoiseKeyPair,
    additionalKeys: [NoiseKeyPair] = [],
    fallbackKeyProvider: (@Sendable () -> NoiseKeyPair?)? = nil,
    hostKeys: [String: Data],
    recordDiagnostics: Bool = false
  ) {
    self.deviceKey = deviceKey
    self.additionalKeys = additionalKeys
    self.fallbackKeyProvider = fallbackKeyProvider
    self.hostKeys = hostKeys
    self.recordDiagnostics = recordDiagnostics
  }

  private func recordFailure(_ code: String) {
    guard recordDiagnostics else { return }
    PushDiagnostics.record(code: code)
  }

  private func decrypt(_ envelope: Data) -> Push.Opened? {
    if let opened = Push.open(envelope, device: deviceKey) {
      return opened
    }
    for key in additionalKeys where key.publicKey != deviceKey.publicKey {
      if let opened = Push.open(envelope, device: key) {
        return opened
      }
    }
    if let fallback = fallbackKeyProvider?(), fallback.publicKey != deviceKey.publicKey {
      if let opened = Push.open(envelope, device: fallback) {
        return opened
      }
    }
    return nil
  }

  /// The content of an envelope in base64url, as a push carries it; nil when it is not sealed to
  /// this device, its host is not one this device knows, or that host did not sign it.
  public func open(_ sealed: String) -> PushContent? {
    guard let envelope = Data(base64URL: sealed) else {
      Logger.push.error("PushOpener failed: invalid base64url envelope")
      recordFailure("bad-base64")
      return nil
    }
    guard let opened = decrypt(envelope) else {
      Logger.push.error("PushOpener failed: AEAD decrypt failed for device key")
      recordFailure("aead-fail")
      return nil
    }
    guard let json = try? JSONDecoder().decode(JSONValue.self, from: opened.body) else {
      Logger.push.error("PushOpener failed: decrypted payload is not valid JSON")
      recordFailure("bad-json")
      return nil
    }
    guard let content = PushContent(json: json) else {
      let kind = json["kind"]?.stringValue ?? "missing"
      let version = json["v"]?.intValue ?? -1
      Logger.push.error("PushOpener failed: unsupported PushContent v=\(version) kind=\(kind, privacy: .public)")
      recordFailure("bad-content:v=\(version)")
      return nil
    }
    guard let key = hostKeys[content.host] else {
      Logger.push.error("PushOpener failed: unknown host key (knownHosts=\(self.hostKeys.count))")
      recordFailure("unknown-host:n=\(hostKeys.count)")
      return nil
    }
    guard Relay.hostId(publicKey: key) == content.host, Push.verify(opened, hostKey: key) else {
      Logger.push.error("PushOpener failed: host signature verification failed")
      recordFailure("bad-sig")
      return nil
    }
    return content
  }
}

extension Data {
  /// Base64url without padding, as the hosts write it; nil for any other text.
  init?(base64URL text: String) {
    guard text.utf8.count % 4 != 1,
      text.utf8.allSatisfy({
        $0 == 0x2d || $0 == 0x5f || (0x30...0x39).contains($0) || (0x41...0x5a).contains($0)
          || (0x61...0x7a).contains($0)
      })
    else { return nil }
    var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    base64 += String(repeating: "=", count: (4 - base64.utf8.count % 4) % 4)
    self.init(base64Encoded: base64)
  }

  var base64URL: String {
    base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
  }
}
