import Foundation
import Testing

@testable import KettuKit

/// Hex text and bytes, as the vectors and fixtures write them.
func fromHex(_ text: String) -> Data {
  var data = Data(capacity: text.count / 2)
  var index = text.startIndex
  while index < text.endIndex {
    let next = text.index(index, offsetBy: 2)
    data.append(UInt8(text[index..<next], radix: 16)!)
    index = next
  }
  return data
}

func toHex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

func resource(_ name: String) throws -> Data {
  let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Resources"))
  return try Data(contentsOf: url)
}

/// Cacophony's test vectors (public domain), the same file the hosts test with: the two
/// protocols the channel runs.
struct NoiseVector: Decodable, CustomTestStringConvertible {
  struct Message: Decodable {
    var payload: String
    var ciphertext: String
  }

  var protocol_name: String
  var init_prologue: String
  var init_psks: [String]?
  var init_static: String
  var init_ephemeral: String
  var init_remote_static: String
  var resp_prologue: String
  var resp_psks: [String]?
  var resp_static: String
  var resp_ephemeral: String
  var handshake_hash: String
  var messages: [Message]

  var testDescription: String { protocol_name }
  var pattern: NoisePattern { protocol_name.contains("psk1") ? .ikpsk1 : .ik }

  static let all: [NoiseVector] = {
    struct File: Decodable { var vectors: [NoiseVector] }
    // readsBothVectors fails when the file cannot be read.
    return (try? JSONDecoder().decode(File.self, from: resource("noise-vectors")).vectors) ?? []
  }()
}

private func flip(_ data: Data, at index: Int) -> Data {
  var out = data
  out[index] ^= 1
  return out
}

private func sides(
  _ pattern: NoisePattern, responderPSK: Data? = nil, accept: @escaping @Sendable (Data) -> Bool = { _ in true }
)
  throws -> (device: NoiseKeyPair, initiator: NoiseHandshake, responder: NoiseHandshake)
{
  let device = NoiseKeyPair()
  let host = NoiseKeyPair()
  let psk = pattern == .ikpsk1 ? Data(repeating: 7, count: 32) : nil
  let initiator = try NoiseHandshake(
    pattern: pattern, role: .initiator(remoteStaticKey: host.publicKey), staticKey: device, psk: psk)
  let responder = try NoiseHandshake(
    pattern: pattern, role: .responder(accept: accept), staticKey: host, psk: responderPSK ?? psk)
  return (device, initiator, responder)
}

/// The two sides' ciphers after an IK handshake between generated keys.
func connectedCiphers() throws -> (device: NoiseTransportCiphers, host: NoiseTransportCiphers) {
  var (_, initiator, responder) = try sides(.ik)
  _ = try responder.readMessage(try initiator.writeMessage())
  _ = try initiator.readMessage(try responder.writeMessage())
  return (try initiator.split(), try responder.split())
}

@Suite struct NoiseVectors {
  @Test(arguments: NoiseVector.all, [true, false])
  func reproducesEveryMessageAndTheHandshakeHash(vector: NoiseVector, asInitiator: Bool) throws {
    let initiatorStatic = try NoiseKeyPair(rawPrivateKey: fromHex(vector.init_static))
    let initiatorPublic = initiatorStatic.publicKey
    var handshake =
      asInitiator
      ? try NoiseHandshake(
        pattern: vector.pattern, role: .initiator(remoteStaticKey: fromHex(vector.init_remote_static)),
        staticKey: initiatorStatic, psk: vector.init_psks.map { fromHex($0[0]) },
        prologue: fromHex(vector.init_prologue),
        ephemeral: try NoiseKeyPair(rawPrivateKey: fromHex(vector.init_ephemeral)))
      : try NoiseHandshake(
        pattern: vector.pattern, role: .responder(accept: { $0 == initiatorPublic }),
        staticKey: try NoiseKeyPair(rawPrivateKey: fromHex(vector.resp_static)),
        psk: vector.resp_psks.map { fromHex($0[0]) }, prologue: fromHex(vector.resp_prologue),
        ephemeral: try NoiseKeyPair(rawPrivateKey: fromHex(vector.resp_ephemeral)))
    var ciphers: NoiseTransportCiphers?
    for (index, message) in vector.messages.enumerated() {
      let sending = (index % 2 == 0) == asInitiator
      if !handshake.isFinished {
        if sending {
          #expect(toHex(try handshake.writeMessage(fromHex(message.payload))) == message.ciphertext)
        } else {
          #expect(toHex(try handshake.readMessage(fromHex(message.ciphertext))) == message.payload)
        }
        continue
      }
      if ciphers == nil { ciphers = try handshake.split() }
      if sending {
        #expect(toHex(try ciphers!.send.encrypt(fromHex(message.payload))) == message.ciphertext)
      } else {
        #expect(toHex(try ciphers!.receive.decrypt(fromHex(message.ciphertext))) == message.payload)
      }
    }
    #expect(ciphers != nil)
    #expect(toHex(try handshake.handshakeHash) == vector.handshake_hash)
  }

  @Test func readsBothVectors() {
    #expect(
      NoiseVector.all.map(\.protocol_name) == ["Noise_IK_25519_AESGCM_SHA256", "Noise_IKpsk1_25519_AESGCM_SHA256"])
  }
}

@Suite struct NoiseHandshakes {
  @Test(arguments: [NoisePattern.ik, .ikpsk1])
  func connectsTwoGeneratedKeys(pattern: NoisePattern) throws {
    var (device, initiator, responder) = try sides(pattern)
    let hello = try responder.readMessage(try initiator.writeMessage(Data("hello".utf8)))
    #expect(responder.remoteStaticKey == device.publicKey)
    let welcome = try initiator.readMessage(try responder.writeMessage(Data("welcome".utf8)))
    #expect(hello == Data("hello".utf8))
    #expect(welcome == Data("welcome".utf8))
    #expect(try initiator.handshakeHash == responder.handshakeHash)

    var toHost = try initiator.split()
    var toDevice = try responder.split()
    #expect(try toDevice.receive.decrypt(try toHost.send.encrypt(Data("up".utf8))) == Data("up".utf8))
    #expect(try toHost.receive.decrypt(try toDevice.send.encrypt(Data("down".utf8))) == Data("down".utf8))
  }

  @Test func bindsBothSidesToTheChannelPrologue() throws {
    let host = NoiseKeyPair()
    var initiator = try NoiseHandshake(
      pattern: .ik, role: .initiator(remoteStaticKey: host.publicKey), staticKey: NoiseKeyPair(),
      prologue: Data("kettu-channel/2".utf8))
    var responder = try NoiseHandshake(pattern: .ik, role: .responder(accept: { _ in true }), staticKey: host)
    #expect(String(decoding: NoiseHandshake.prologue, as: UTF8.self) == "kettu-channel/1")
    #expect(throws: NoiseError.decryptFailed) { try responder.readMessage(try initiator.writeMessage()) }
  }

  @Test func refusesAnUnknownKeyAndStaysFailed() throws {
    var (_, initiator, responder) = try sides(.ik, accept: { _ in false })
    let message = try initiator.writeMessage(Data("hello".utf8))
    #expect(throws: NoiseError.refused) { try responder.readMessage(message) }
    #expect(responder.remoteStaticKey == nil)
    #expect(throws: NoiseError.failed) { try responder.writeMessage() }
    #expect(throws: NoiseError.failed) { try responder.readMessage(message) }
  }

  @Test func failsTheFirstMessageWithAWrongPairingSecret() throws {
    var (_, initiator, responder) = try sides(.ikpsk1, responderPSK: Data(repeating: 8, count: 32))
    #expect(throws: NoiseError.decryptFailed) { try responder.readMessage(try initiator.writeMessage()) }
  }

  @Test func failsOnAChangedByteInEitherMessage() throws {
    var first = try sides(.ik)
    let message = try first.initiator.writeMessage(Data("hello".utf8))
    #expect(throws: NoiseError.decryptFailed) {
      try first.responder.readMessage(flip(message, at: message.count - 1))
    }

    var second = try sides(.ik)
    _ = try second.responder.readMessage(try second.initiator.writeMessage())
    let answer = try second.responder.writeMessage()
    #expect(throws: NoiseError.decryptFailed) { try second.initiator.readMessage(flip(answer, at: 40)) }
  }

  @Test func refusesAMessageThatIsTooShortOrOutOfTurn() throws {
    var (_, initiator, responder) = try sides(.ik)
    #expect(throws: NoiseError.outOfTurn) { try initiator.readMessage(Data(count: 48)) }
    #expect(throws: NoiseError.tooShort) { try responder.readMessage(Data(repeating: 9, count: 40)) }
  }

  @Test func refusesALowOrderEphemeralKey() throws {
    var (_, initiator, responder) = try sides(.ik)
    var message = try initiator.writeMessage()
    message.replaceSubrange(0..<32, with: Data(count: 32))
    #expect(throws: NoiseError.keyExchangeFailed) { try responder.readMessage(message) }
  }

  @Test func checksItsOptions() {
    let key = NoiseKeyPair()
    let responder = NoiseHandshake.Role.responder(accept: { _ in true })
    #expect(throws: NoiseError.invalidPSK) { try NoiseHandshake(pattern: .ikpsk1, role: responder, staticKey: key) }
    #expect(throws: NoiseError.invalidPSK) {
      try NoiseHandshake(pattern: .ik, role: responder, staticKey: key, psk: Data(count: 32))
    }
    #expect(throws: NoiseError.invalidPSK) {
      try NoiseHandshake(pattern: .ikpsk1, role: responder, staticKey: key, psk: Data(count: 16))
    }
    #expect(throws: NoiseError.invalidKey) {
      try NoiseHandshake(pattern: .ik, role: .initiator(remoteStaticKey: Data(count: 31)), staticKey: key)
    }
  }

  @Test func splitsOnlyOnceAfterTheLastMessage() throws {
    var (_, initiator, responder) = try sides(.ik)
    #expect(throws: NoiseError.notFinished) { try initiator.split() }
    _ = try responder.readMessage(try initiator.writeMessage())
    _ = try initiator.readMessage(try responder.writeMessage())
    _ = try initiator.split()
    #expect(throws: NoiseError.alreadySplit) { try initiator.split() }
  }
}

@Suite struct NoiseCiphers {
  @Test func failsOnAChangedByte() throws {
    var (device, host) = try connectedCiphers()
    let sealed = try device.send.encrypt(Data("hello".utf8))
    #expect(throws: NoiseError.decryptFailed) { try host.receive.decrypt(flip(sealed, at: 2)) }
  }

  @Test func refusesAMessagePastTheNoiseLimit() throws {
    var (device, host) = try connectedCiphers()
    #expect(throws: NoiseError.tooLong) { try device.send.encrypt(Data(count: 65520)) }
    #expect(throws: NoiseError.tooLong) { try host.receive.decrypt(Data(count: 65536)) }
    let sealed = try device.send.encrypt(Data(count: 65519))
    #expect(sealed.count == 65535)
    #expect(try host.receive.decrypt(sealed) == Data(count: 65519))
  }

  @Test func failsOnAReplayedOrSkippedMessage() throws {
    var (device, host) = try connectedCiphers()
    let once = try device.send.encrypt(Data("once".utf8))
    #expect(try host.receive.decrypt(once) == Data("once".utf8))
    #expect(throws: NoiseError.decryptFailed) { try host.receive.decrypt(once) }

    var (other, otherHost) = try connectedCiphers()
    _ = try other.send.encrypt(Data("first".utf8))
    let second = try other.send.encrypt(Data("second".utf8))
    #expect(throws: NoiseError.decryptFailed) { try otherHost.receive.decrypt(second) }
  }

  @Test func keepsWorkingOnceBothSidesRekey() throws {
    var (device, host) = try connectedCiphers()
    _ = try host.receive.decrypt(try device.send.encrypt(Data("before".utf8)))
    try device.send.rekey()
    try host.receive.rekey()
    #expect(try host.receive.decrypt(try device.send.encrypt(Data("after".utf8))) == Data("after".utf8))
  }

  @Test func failsWhenOnlyOneSideRekeys() throws {
    var (device, host) = try connectedCiphers()
    try device.send.rekey()
    #expect(throws: NoiseError.decryptFailed) { try host.receive.decrypt(try device.send.encrypt(Data("after".utf8))) }
  }
}
