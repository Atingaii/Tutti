import CryptoKit
import Foundation
import Synchronization
import Testing

@testable import KettuKit

/// Frames and handshakes the hosts' own code wrote, by tools/channel-fixtures/generate.mjs.
struct ChannelFixtures: Decodable {
  struct Spec: Decodable {
    var json: JSONValue?
    var bytes: Bool?
    var stream: UInt32?
    var data: String?
    var pattern: Int?
    /// Milliseconds since the channel was made.
    var at: Double?

    var message: NoiseChannel.Message {
      guard bytes == true else { return .json(json ?? .null) }
      return .bytes(stream: stream ?? 0, data: pattern.map(patternBytes) ?? fromHex(data ?? ""))
    }
  }

  struct Case: Decodable, CustomTestStringConvertible {
    var name: String
    var sendKey: String
    var rekeyBytes: Int?
    var reproducible: Bool
    var messages: [Spec]
    var frames: [String]?
    var frameDigests: [String]?
    var frameLengths: [Int]?

    var testDescription: String { name }
  }

  struct Connection: Decodable {
    var deviceStatic: String
    var deviceEphemeral: String
    var hostStatic: String
    var hostEphemeral: String
    var devicePublic: String
    var hostPublic: String
    var messages: [String]
    var handshakeHash: String
    var hello: JSONValue
    var helloFrames: [String]
    var welcome: JSONValue
    var welcomeFrames: [String]
  }

  /// The same connection while pairing: IKpsk1 with the code's secret, and a hello with the device.
  struct Pairing: Decodable {
    var secret: String
    var messages: [String]
    var handshakeHash: String
    var hello: JSONValue
    var helloFrames: [String]
    var welcome: JSONValue
    var welcomeFrames: [String]
  }

  var source: String
  var connection: Connection
  var pairing: Pairing?
  var channels: [Case]

  static let file: ChannelFixtures? = try? JSONDecoder().decode(
    ChannelFixtures.self, from: resource("channel-fixtures"))
}

/// The pattern the hosts' channel tests fill bytes with.
func patternBytes(_ length: Int) -> Data {
  Data((0..<length).map { UInt8(truncatingIfNeeded: $0 * 31 + 7) })
}

final class TestClock: Sendable {
  private let value = Mutex(Date(timeIntervalSince1970: 0))
  var now: Date { value.withLock { $0 } }
  func set(_ date: Date) { value.withLock { $0 = date } }
}

private func channel(key: String, rekeyBytes: Int? = nil, clock: TestClock = TestClock()) -> NoiseChannel {
  let ciphers = NoiseTransportCiphers(
    send: NoiseCipherState(key: fromHex(key)), receive: NoiseCipherState(key: fromHex(key)))
  return NoiseChannel(ciphers: ciphers, rekeyBytes: rekeyBytes ?? 1024 * 1024 * 1024, now: { clock.now })
}

private func sha256(_ data: Data) -> String { toHex(Data(SHA256.hash(data: data))) }

private func readAll(_ frames: [Data], into channel: inout NoiseChannel) throws -> [NoiseChannel.Message] {
  try frames.compactMap { try channel.open($0) }
}

@Suite struct ChannelFixtureTests {
  private var cases: [ChannelFixtures.Case] { ChannelFixtures.file?.channels ?? [] }

  @Test func readsTheFixtures() throws {
    let file = try #require(ChannelFixtures.file)
    #expect(file.channels.count == 11)
    #expect(file.source.hasPrefix("KettuAI/Kettu "))
  }

  @Test(arguments: ChannelFixtures.file?.channels ?? [])
  func decodesTheHostsFrames(fixture: ChannelFixtures.Case) throws {
    let expected = fixture.messages.map(\.message)
    let frames = try fixture.frames.map { $0.map(fromHex) } ?? reproduced(fixture)
    if fixture.frames == nil {
      // Only digests of a large message's frames are kept: frames that match them are the host's.
      #expect(frames.map(sha256) == fixture.frameDigests)
      #expect(frames.map(\.count) == fixture.frameLengths)
    }
    var receiver = channel(key: fixture.sendKey, rekeyBytes: fixture.rekeyBytes)
    #expect(try readAll(frames, into: &receiver) == expected)
  }

  @Test(arguments: (ChannelFixtures.file?.channels ?? []).filter(\.reproducible))
  func reproducesTheHostsFramesByteForByte(fixture: ChannelFixtures.Case) throws {
    let frames = try reproduced(fixture)
    if let expected = fixture.frames {
      #expect(frames.map(toHex) == expected)
    } else {
      #expect(frames.map(sha256) == fixture.frameDigests)
    }
  }

  @Test func compressesAsTheHostsDoWhereTheBytesMayDiffer() throws {
    let fixture = try #require(cases.first { $0.name.contains("raw-deflated") })
    let frames = try reproduced(fixture)
    let hosts = try #require(fixture.frames).map(fromHex)
    #expect(frames.map(\.count) == hosts.map(\.count))
    var reader = NoiseChannel(
      ciphers: NoiseTransportCiphers(
        send: NoiseCipherState(key: nil), receive: NoiseCipherState(key: fromHex(fixture.sendKey))))
    #expect(try readAll(frames, into: &reader) == fixture.messages.map(\.message))
  }

  private func reproduced(_ fixture: ChannelFixtures.Case) throws -> [Data] {
    let clock = TestClock()
    var sender = channel(key: fixture.sendKey, rekeyBytes: fixture.rekeyBytes, clock: clock)
    return try fixture.messages.flatMap { spec in
      if let at = spec.at { clock.set(Date(timeIntervalSince1970: at / 1000)) }
      return try sender.seal(spec.message)
    }
  }
}

@Suite struct ChannelConnectionFixture {
  @Test func reproducesTheHandshakeAndTheHelloAsTheDevice() throws {
    let fixture = try #require(ChannelFixtures.file?.connection)
    var initiator = try NoiseHandshake(
      pattern: .ik, role: .initiator(remoteStaticKey: fromHex(fixture.hostPublic)),
      staticKey: try NoiseKeyPair(rawPrivateKey: fromHex(fixture.deviceStatic)),
      ephemeral: try NoiseKeyPair(rawPrivateKey: fromHex(fixture.deviceEphemeral)))
    #expect(toHex(try initiator.writeMessage()) == fixture.messages[0])
    #expect(try initiator.readMessage(fromHex(fixture.messages[1])).isEmpty)
    #expect(toHex(try initiator.handshakeHash) == fixture.handshakeHash)

    let hello = helloMessage(ClientInfo(version: "0.1.0", platform: "ios"))
    #expect(hello == fixture.hello)
    var channel = NoiseChannel(ciphers: try initiator.split())
    #expect(try channel.seal(.json(hello)).map(toHex) == fixture.helloFrames)
    let welcome = try #require(try channel.open(fromHex(fixture.welcomeFrames[0])))
    #expect(welcome == .json(fixture.welcome))
    let parsed = try #require(Welcome(json: fixture.welcome))
    #expect(parsed.name == "Studio")
    #expect(parsed.addresses == [DirectAddress(host: "192.168.1.20", port: 47123)])
  }

  @Test func reproducesTheHostsAnswerAsTheResponder() throws {
    let fixture = try #require(ChannelFixtures.file?.connection)
    let devicePublic = fromHex(fixture.devicePublic)
    var responder = try NoiseHandshake(
      pattern: .ik, role: .responder(accept: { $0 == devicePublic }),
      staticKey: try NoiseKeyPair(rawPrivateKey: fromHex(fixture.hostStatic)),
      ephemeral: try NoiseKeyPair(rawPrivateKey: fromHex(fixture.hostEphemeral)))
    #expect(try responder.readMessage(fromHex(fixture.messages[0])).isEmpty)
    #expect(responder.remoteStaticKey == devicePublic)
    #expect(toHex(try responder.writeMessage()) == fixture.messages[1])
    var channel = NoiseChannel(ciphers: try responder.split())
    #expect(try channel.open(fromHex(fixture.helloFrames[0])) == .json(fixture.hello))
    #expect(try channel.seal(.json(fixture.welcome)).map(toHex) == fixture.welcomeFrames)
  }
}

/// A frame as a peer might build it, right or wrong.
private func seal(
  _ cipher: inout NoiseCipherState, _ flags: UInt8, _ payload: Data, size: Int? = nil, length: Int? = nil
) throws -> Data {
  var frame = Data(count: size ?? NoiseChannel.paddedSize(payload.count + 3))
  let length = length ?? payload.count
  frame[0] = flags
  frame[1] = UInt8(length >> 8)
  frame[2] = UInt8(length & 0xff)
  frame.replaceSubrange(3..<3 + payload.count, with: payload)
  return try cipher.encrypt(frame)
}

@Suite struct ChannelFrames {
  private let more: UInt8 = 0x80

  private func pair() throws -> (device: NoiseTransportCiphers, host: NoiseChannel) {
    let (device, host) = try connectedCiphers()
    return (device, NoiseChannel(ciphers: host))
  }

  @Test func padsEachFrameToTheSmallestSizeThatHoldsIt() throws {
    let (device, _) = try connectedCiphers()
    var channel = NoiseChannel(ciphers: device)
    let sizes = [256, 512, 1024, 2048, 4096, 8192, 16384, 32768, 65519]
    for size in sizes {
      let frames = try channel.seal(.bytes(stream: 1, data: patternBytes(size - 3 - 4)))
      #expect(frames.map(\.count) == [size + 16])
    }
    #expect(try channel.seal(.bytes(stream: 1, data: patternBytes(254 - 4))).map(\.count) == [512 + 16])
  }

  @Test func refusesAMessageOver32MiBWithoutEndingTheChannel() throws {
    var (device, host) = try pair()
    var channel = NoiseChannel(ciphers: device)
    #expect(throws: NoiseChannel.Failure.tooLong) {
      try channel.seal(.bytes(stream: 4, data: Data(count: NoiseChannel.maxMessage - 3)))
    }
    #expect(throws: NoiseChannel.Failure.tooLong) {
      try channel.seal(.json(.string(String(repeating: "x", count: NoiseChannel.maxMessage))))
    }
    #expect(throws: NoiseChannel.Failure.notJSON) { try channel.seal(.json(.double(.nan))) }
    let frames = try channel.seal(.json("still open"))
    #expect(try readAll(frames, into: &host) == [.json("still open")])
  }

  @Test func carriesAMessageOf32MiB() throws {
    var (device, host) = try pair()
    var channel = NoiseChannel(ciphers: device)
    let data = patternBytes(NoiseChannel.maxMessage - 4)
    #expect(
      try readAll(try channel.seal(.bytes(stream: 4, data: data)), into: &host) == [.bytes(stream: 4, data: data)])
  }

  @Test func endsWhenFramesJoinPast32MiB() throws {
    var (device, host) = try pair()
    let payload = patternBytes(NoiseChannel.maxPayload)
    let fitting = NoiseChannel.maxMessage / NoiseChannel.maxPayload
    for _ in 0..<fitting { #expect(try host.open(try seal(&device.send, 2 | more, payload)) == nil) }
    #expect(throws: NoiseChannel.Failure.tooLong) { try host.open(try seal(&device.send, 2 | more, payload)) }
  }

  @Test func endsOnADeflatedMessageThatInflatesPast32MiB() throws {
    var (device, host) = try pair()
    let json = Data("\"\(String(repeating: "a", count: NoiseChannel.maxMessage))\"".utf8)
    let deflated = try RawDeflate.deflate(json)
    #expect(deflated.count < NoiseChannel.maxPayload)
    #expect(throws: NoiseChannel.Failure.tooLong) { try host.open(try seal(&device.send, 1, deflated)) }
  }

  @Test func endsOnDeflatedBytesThatAreNotDeflate() throws {
    var (device, host) = try pair()
    let deflated = try RawDeflate.deflate(Data("\"\(String(repeating: "b", count: 4000))\"".utf8))
    #expect(throws: NoiseChannel.Failure.malformedDeflate) {
      try host.open(try seal(&device.send, 1, Data(repeating: 0xff, count: 8) + deflated))
    }
  }

  @Test(arguments: [0b11, 0b100, 0b1010_0000] as [UInt8])
  func endsOnUnknownFlags(flags: UInt8) throws {
    var (device, host) = try pair()
    #expect(throws: NoiseChannel.Failure.unknownFlags(flags)) {
      try host.open(try seal(&device.send, flags, patternBytes(8)))
    }
  }

  @Test func endsOnALengthPastTheFrame() throws {
    var (device, host) = try pair()
    #expect(throws: NoiseChannel.Failure.lengthPastFrame) {
      try host.open(try seal(&device.send, 2, patternBytes(8), length: 254))
    }
  }

  @Test func endsOnAFrameTooShortForItsHeader() throws {
    var (device, host) = try pair()
    #expect(throws: NoiseChannel.Failure.frameTooShort) { try host.open(try device.send.encrypt(Data([2, 0]))) }
  }

  @Test func endsOnPaddingThatIsNotZero() throws {
    var (device, host) = try pair()
    var frame = Data(count: 256)
    frame.replaceSubrange(0..<8, with: [2, 0, 5, 0, 0, 0, 1, 9])
    frame[255] = 1
    #expect(throws: NoiseChannel.Failure.paddingNotZero) { try host.open(try device.send.encrypt(frame)) }
  }

  @Test func endsOnAMessageThatChangesKindBetweenFrames() throws {
    var (device, host) = try pair()
    #expect(try host.open(try seal(&device.send, 2 | more, patternBytes(8))) == nil)
    #expect(throws: NoiseChannel.Failure.kindChanged) { try host.open(try seal(&device.send, 0, patternBytes(8))) }
  }

  @Test func endsOnABytesMessageWithoutAStreamId() throws {
    var (device, host) = try pair()
    #expect(throws: NoiseChannel.Failure.noStreamId) { try host.open(try seal(&device.send, 2, Data([1, 2]))) }
  }

  @Test func endsOnJSONThatIsNotUTF8OrNotJSON() throws {
    var (device, host) = try pair()
    #expect(throws: NoiseChannel.Failure.notJSON) {
      try host.open(try seal(&device.send, 0, Data([0x22, 0xff, 0x22])))
    }
    var (other, otherHost) = try pair()
    #expect(throws: NoiseChannel.Failure.notJSON) { try otherHost.open(try seal(&other.send, 0, Data("{nope".utf8))) }
  }

  @Test func readsAMessageWithHalfAnEmojiAndGoesOn() throws {
    var (device, host) = try pair()
    let broken = Data(#"{"type":"event","event":{"text":"half \ud83c"}}"#.utf8)
    #expect(
      try host.open(try seal(&device.send, 0, broken))
        == .json(["type": "event", "event": ["text": "half \u{FFFD}"]]))
    #expect(try host.open(try seal(&device.send, 0, Data("1".utf8))) == .json(1))
  }

  @Test func endsOnAFrameThatFailsToDecryptAndStaysEnded() throws {
    var (device, host) = try pair()
    var channel = NoiseChannel(ciphers: device)
    var first = try channel.seal(.json(1))[0]
    let second = try channel.seal(.json(2))[0]
    first[20] ^= 1
    #expect(throws: NoiseError.decryptFailed) { try host.open(first) }
    #expect(throws: NoiseChannel.Failure.ended) { try host.open(second) }
    #expect(throws: NoiseChannel.Failure.ended) { try host.seal(.json(3)) }
  }

  @Test func keepsTheOrderOfMessagesAcrossFrames() throws {
    var (device, host) = try pair()
    var channel = NoiseChannel(ciphers: device)
    let sent: [NoiseChannel.Message] = [
      .json(["long": .string(String(repeating: "y", count: 300_000))]),
      .json("short"),
      .bytes(stream: 1, data: patternBytes(150_000)),
      .bytes(stream: 2, data: patternBytes(3)),
      .json(["long": .string(String(repeating: "z", count: 5000))]),
      .json([1, 2, 3]),
    ]
    let frames = try sent.flatMap { try channel.seal($0) }
    #expect(try readAll(frames, into: &host) == sent)
  }
}
