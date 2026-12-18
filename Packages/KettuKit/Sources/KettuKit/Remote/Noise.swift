import CryptoKit
import Foundation

// The Noise handshakes a device and a host run, Noise_IK_25519_AESGCM_SHA256 for a paired device
// and Noise_IKpsk1_25519_AESGCM_SHA256 for pairing, as revision 34 of the Noise Protocol
// Framework defines them, on CryptoKit alone. The hosts run the same handshakes on WebCrypto.

/// The largest Noise message, handshake or transport.
public let maxNoiseMessage = 65535

private let dhLength = 32
private let tagLength = 16

public enum NoisePattern: String, Sendable, Hashable {
  case ik = "IK"
  case ikpsk1 = "IKpsk1"

  var protocolName: String { "Noise_\(rawValue)_25519_AESGCM_SHA256" }

  // Both patterns have the pre-message `<- s`: the initiator knows the responder's static key.
  fileprivate var messages: [[Token]] {
    switch self {
    case .ik: [[.e, .es, .s, .ss], [.e, .ee, .se]]
    case .ikpsk1: [[.e, .es, .s, .ss, .psk], [.e, .ee, .se]]
    }
  }
}

private enum Token { case e, s, ee, es, se, ss, psk }

public enum NoiseError: Error, Hashable, Sendable {
  case decryptFailed
  case tooLong
  case tooShort
  /// The responder refused the initiator's static key.
  case refused
  /// A low-order public key, whose shared secret would be all zeros.
  case keyExchangeFailed
  case outOfTurn
  case failed
  case finished
  case notFinished
  case alreadySplit
  case nonceExhausted
  case invalidKey
  case invalidPSK
}

/// An X25519 key pair.
public struct NoiseKeyPair: Sendable {
  public let privateKey: Curve25519.KeyAgreement.PrivateKey

  public init() {
    privateKey = Curve25519.KeyAgreement.PrivateKey()
  }

  /// A key pair from the 32 raw bytes of an X25519 private key.
  public init(rawPrivateKey: Data) throws {
    guard rawPrivateKey.count == dhLength else { throw NoiseError.invalidKey }
    privateKey = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: rawPrivateKey)
  }

  public var publicKey: Data { privateKey.publicKey.rawRepresentation }
  public var rawPrivateKey: Data { privateKey.rawRepresentation }
}

private func dh(_ local: NoiseKeyPair, _ remote: Data) throws -> Data {
  let secret: Data
  do {
    let publicKey = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: remote)
    secret = try local.privateKey.sharedSecretFromKeyAgreement(with: publicKey).withUnsafeBytes { Data($0) }
  } catch {
    throw NoiseError.keyExchangeFailed
  }
  // The hosts' WebCrypto refuses a low-order key; so does this side.
  guard secret.contains(where: { $0 != 0 }) else { throw NoiseError.keyExchangeFailed }
  return secret
}

private func sha256(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }

/// Noise's HKDF, which is RFC 5869's with the chaining key as the salt and no info.
private func hkdf(_ chainingKey: Data, _ input: Data, outputs: Int) -> [Data] {
  let derived = HKDF<SHA256>.deriveKey(
    inputKeyMaterial: SymmetricKey(data: input), salt: chainingKey, info: Data(), outputByteCount: 32 * outputs)
  let bytes = derived.withUnsafeBytes { Data($0) }
  return (0..<outputs).map { bytes.subdata(in: $0 * 32..<($0 + 1) * 32) }
}

/// AES-256-GCM with Noise's nonce: 32 zero bits, then a 64-bit big-endian counter. A failed
/// decryption still uses up its nonce, so a cipher fails closed where Noise would let the caller
/// retry.
public struct NoiseCipherState: Sendable {
  private var key: SymmetricKey?
  private var nonce: UInt64 = 0

  /// A cipher on the 32-byte `key`, or one that passes data through unchanged without a key.
  public init(key: Data?) {
    self.key = key.map { SymmetricKey(data: $0) }
  }

  public var hasKey: Bool { key != nil }

  public mutating func encrypt(_ plaintext: Data, ad: Data = Data()) throws -> Data {
    guard let key else { return Data(plaintext) }
    guard plaintext.count + tagLength <= maxNoiseMessage else { throw NoiseError.tooLong }
    let box = try AES.GCM.seal(plaintext, using: key, nonce: try nextNonce(), authenticating: ad)
    // The box's parts are slices of its combined form; the copy starts at index 0.
    return Data(box.ciphertext) + box.tag
  }

  public mutating func decrypt(_ ciphertext: Data, ad: Data = Data()) throws -> Data {
    guard let key else { return Data(ciphertext) }
    guard ciphertext.count <= maxNoiseMessage else { throw NoiseError.tooLong }
    let nonce = try nextNonce()
    guard ciphertext.count >= tagLength else { throw NoiseError.decryptFailed }
    do {
      let box = try AES.GCM.SealedBox(
        nonce: nonce, ciphertext: ciphertext.dropLast(tagLength), tag: ciphertext.suffix(tagLength))
      return Data(try AES.GCM.open(box, using: key, authenticating: ad))
    } catch {
      throw NoiseError.decryptFailed
    }
  }

  /// Noise's `Rekey()`: the key becomes the first 32 bytes of encrypting 32 zeros with the
  /// nonce 2^64 - 1, which no message uses. The counter goes on.
  public mutating func rekey() throws {
    guard let key else { throw NoiseError.invalidKey }
    let nonce = try AES.GCM.Nonce(data: Data(repeating: 0, count: 4) + Data(repeating: 0xff, count: 8))
    let box = try AES.GCM.seal(Data(count: 32), using: key, nonce: nonce, authenticating: Data())
    self.key = SymmetricKey(data: box.ciphertext.prefix(32))
  }

  private mutating func nextNonce() throws -> AES.GCM.Nonce {
    // Noise reserves 2^64 - 1 for Rekey().
    guard nonce < UInt64.max else { throw NoiseError.nonceExhausted }
    var bytes = Data(count: 4)
    withUnsafeBytes(of: nonce.bigEndian) { bytes.append(contentsOf: $0) }
    nonce += 1
    return try AES.GCM.Nonce(data: bytes)
  }
}

/// One cipher for each direction, from Noise's `Split()`.
public struct NoiseTransportCiphers: Sendable {
  public var send: NoiseCipherState
  public var receive: NoiseCipherState

  public init(send: NoiseCipherState, receive: NoiseCipherState) {
    self.send = send
    self.receive = receive
  }
}

private struct SymmetricState {
  var chainingKey: Data
  var hash: Data
  var cipher = NoiseCipherState(key: nil)

  init(protocolName: String) {
    let name = Data(protocolName.utf8)
    hash = name.count <= 32 ? name + Data(count: 32 - name.count) : sha256(name)
    chainingKey = hash
  }

  mutating func mixKey(_ input: Data) {
    let out = hkdf(chainingKey, input, outputs: 2)
    chainingKey = out[0]
    cipher = NoiseCipherState(key: out[1])
  }

  mutating func mixHash(_ data: Data) {
    hash = sha256(hash + data)
  }

  mutating func mixKeyAndHash(_ input: Data) {
    let out = hkdf(chainingKey, input, outputs: 3)
    chainingKey = out[0]
    mixHash(out[1])
    cipher = NoiseCipherState(key: out[2])
  }

  mutating func encryptAndHash(_ plaintext: Data) throws -> Data {
    let ciphertext = try cipher.encrypt(plaintext, ad: hash)
    mixHash(ciphertext)
    return ciphertext
  }

  mutating func decryptAndHash(_ ciphertext: Data) throws -> Data {
    let plaintext = try cipher.decrypt(ciphertext, ad: hash)
    mixHash(ciphertext)
    return plaintext
  }

  func split() -> (NoiseCipherState, NoiseCipherState) {
    let out = hkdf(chainingKey, Data(), outputs: 2)
    return (NoiseCipherState(key: out[0]), NoiseCipherState(key: out[1]))
  }
}

/// One side of a handshake: the initiator writes the first message and reads the second, the
/// responder the other way round. Any failure ends it for good.
public struct NoiseHandshake: Sendable {
  public enum Role: Sendable {
    /// The responder's static public key, which IK needs before the first message.
    case initiator(remoteStaticKey: Data)
    /// Decides on the initiator's static key as soon as the first message reveals it, before
    /// anything after it is decrypted. A refused key ends the handshake.
    case responder(accept: @Sendable (Data) -> Bool)
  }

  /// Binds both handshakes to this channel format, so a later format cannot be mistaken for it.
  public static let prologue = Data("kettu-channel/1".utf8)

  private let messages: [[Token]]
  private let isInitiator: Bool
  private let accept: (@Sendable (Data) -> Bool)?
  private let staticKey: NoiseKeyPair
  private let psk: Data?
  private let fixedEphemeral: NoiseKeyPair?
  private var symmetric: SymmetricState
  private var ephemeral: NoiseKeyPair?
  private var remoteEphemeral: Data?
  /// The other side's static key: the responder's from the start, the initiator's once read.
  public private(set) var remoteStaticKey: Data?
  private var index = 0
  private var failed = false
  private var didSplit = false

  /// - Parameters:
  ///   - psk: the 32-byte pre-shared key, which IKpsk1 needs and IK takes none of.
  ///   - prologue: only for test vectors; every connection uses `prologue`.
  ///   - ephemeral: only for test vectors; a fixed ephemeral key gives up forward secrecy.
  public init(
    pattern: NoisePattern, role: Role, staticKey: NoiseKeyPair, psk: Data? = nil,
    prologue: Data = NoiseHandshake.prologue, ephemeral: NoiseKeyPair? = nil
  ) throws {
    guard (pattern == .ikpsk1) == (psk != nil) else { throw NoiseError.invalidPSK }
    if let psk, psk.count != 32 { throw NoiseError.invalidPSK }
    messages = pattern.messages
    self.staticKey = staticKey
    self.psk = psk
    fixedEphemeral = ephemeral
    symmetric = SymmetricState(protocolName: pattern.protocolName)
    symmetric.mixHash(prologue)
    switch role {
    case .initiator(let remoteStaticKey):
      guard remoteStaticKey.count == dhLength else { throw NoiseError.invalidKey }
      isInitiator = true
      accept = nil
      self.remoteStaticKey = remoteStaticKey
      symmetric.mixHash(remoteStaticKey)
    case .responder(let accept):
      isInitiator = false
      self.accept = accept
      symmetric.mixHash(staticKey.publicKey)
    }
  }

  public var isFinished: Bool { index == messages.count }

  /// Noise's `GetHandshakeHash()`, which both sides share once the handshake is finished.
  public var handshakeHash: Data {
    get throws {
      guard isFinished else { throw NoiseError.notFinished }
      return symmetric.hash
    }
  }

  public mutating func writeMessage(_ payload: Data = Data()) throws -> Data {
    try step(writing: true) { handshake in
      var out = Data()
      for token in handshake.messages[handshake.index] {
        switch token {
        case .e:
          let ephemeral = handshake.fixedEphemeral ?? NoiseKeyPair()
          handshake.ephemeral = ephemeral
          out += ephemeral.publicKey
          handshake.mixEphemeral(ephemeral.publicKey)
        case .s:
          out += try handshake.symmetric.encryptAndHash(handshake.staticKey.publicKey)
        default:
          try handshake.mix(token)
        }
      }
      out += try handshake.symmetric.encryptAndHash(payload)
      guard out.count <= maxNoiseMessage else { throw NoiseError.tooLong }
      return out
    }
  }

  public mutating func readMessage(_ message: Data) throws -> Data {
    try step(writing: false) { handshake in
      guard message.count <= maxNoiseMessage else { throw NoiseError.tooLong }
      let message = Data(message)
      var offset = 0
      func take(_ length: Int) throws -> Data {
        guard offset + length <= message.count else { throw NoiseError.tooShort }
        defer { offset += length }
        return message.subdata(in: offset..<offset + length)
      }
      for token in handshake.messages[handshake.index] {
        switch token {
        case .e:
          let remote = try take(dhLength)
          handshake.remoteEphemeral = remote
          handshake.mixEphemeral(remote)
        case .s:
          let length = handshake.symmetric.cipher.hasKey ? dhLength + tagLength : dhLength
          let remoteStatic = try handshake.symmetric.decryptAndHash(try take(length))
          if let accept = handshake.accept, !accept(remoteStatic) { throw NoiseError.refused }
          handshake.remoteStaticKey = remoteStatic
        default:
          try handshake.mix(token)
        }
      }
      return try handshake.symmetric.decryptAndHash(message.subdata(in: offset..<message.count))
    }
  }

  /// Noise's `Split()`, once, after the last message: a second pair would reuse every nonce.
  public mutating func split() throws -> NoiseTransportCiphers {
    guard isFinished, !failed else { throw NoiseError.notFinished }
    guard !didSplit else { throw NoiseError.alreadySplit }
    didSplit = true
    let (initiatorToResponder, responderToInitiator) = symmetric.split()
    return isInitiator
      ? NoiseTransportCiphers(send: initiatorToResponder, receive: responderToInitiator)
      : NoiseTransportCiphers(send: responderToInitiator, receive: initiatorToResponder)
  }

  private mutating func step(writing: Bool, _ run: (inout NoiseHandshake) throws -> Data) throws -> Data {
    guard !failed else { throw NoiseError.failed }
    guard !isFinished else { throw NoiseError.finished }
    let initiatorTurn = index % 2 == 0
    guard writing == (initiatorTurn == isInitiator) else { throw NoiseError.outOfTurn }
    // Failed until the step completes, so a throw anywhere in it ends the handshake.
    failed = true
    let out = try run(&self)
    failed = false
    index += 1
    return out
  }

  private mutating func mixEphemeral(_ publicKey: Data) {
    symmetric.mixHash(publicKey)
    if psk != nil { symmetric.mixKey(publicKey) }
  }

  private mutating func mix(_ token: Token) throws {
    // A DH token names the initiator's key first and the responder's second.
    let pair: (initiator: Token, responder: Token)
    switch token {
    case .psk:
      symmetric.mixKeyAndHash(psk ?? Data())
      return
    case .ee: pair = (.e, .e)
    case .es: pair = (.e, .s)
    case .se: pair = (.s, .e)
    case .ss: pair = (.s, .s)
    case .e, .s: return
    }
    let (mine, theirs) = isInitiator ? (pair.initiator, pair.responder) : (pair.responder, pair.initiator)
    guard let local = mine == .e ? ephemeral : staticKey,
      let remote = theirs == .e ? remoteEphemeral : remoteStaticKey
    else { throw NoiseError.failed }
    symmetric.mixKey(try dh(local, remote))
  }
}
