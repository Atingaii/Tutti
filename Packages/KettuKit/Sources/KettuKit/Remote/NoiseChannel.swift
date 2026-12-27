import Compression
import Foundation

/// Channel messages over the Noise transport ciphers a handshake splits into, frame for frame as
/// the hosts write them. Each frame is one transport message: a flags byte, the payload's
/// big-endian length, the payload, and zeros up to 256, 512, 1,024 and so on, so the relay learns
/// only those sizes. A message too long for one frame spans several.
public struct NoiseChannel: Sendable {
  public enum Message: Sendable, Hashable {
    case json(JSONValue)
    /// Part of the byte stream `stream`.
    case bytes(stream: UInt32, data: Data)
  }

  public enum Failure: Error, Hashable, Sendable {
    /// Longer than 32 MiB, joined from its frames or inflated.
    case tooLong
    case notJSON
    case frameTooShort
    case unknownFlags(UInt8)
    case lengthPastFrame
    case paddingNotZero
    case kindChanged
    case noStreamId
    case malformedDeflate
    /// The channel ended earlier and reads or writes nothing more.
    case ended
  }

  /// A whole message of the other side's whose text is not JSON. The channel goes on, since the
  /// frames were read and the next message starts anew.
  struct Unreadable: Error, Hashable {
    /// What the message says before its payload, such as its type and the request it answers.
    let head: JSONValue
    let failure: ReplyFailure
  }

  /// The longest message, joined from its frames or inflated.
  public static let maxMessage = 32 * 1024 * 1024

  static let maxFrame = maxNoiseMessage - 16
  static let minFrame = 256
  static let header = 3
  static let maxPayload = maxFrame - header
  static let compressOver = 1024

  static let kindMask: UInt8 = 0b11
  static let jsonKind: UInt8 = 0
  static let deflatedKind: UInt8 = 1
  static let bytesKind: UInt8 = 2
  static let rekeyFlag: UInt8 = 0x40
  static let moreFlag: UInt8 = 0x80

  private var ciphers: NoiseTransportCiphers
  private let rekeyBytes: Int
  private let rekeyInterval: TimeInterval
  private let now: @Sendable () -> Date
  private var sentOnKey = 0
  private var keySince: Date
  private var partial: (kind: UInt8, body: Data)?
  private var ended = false

  /// - Parameters:
  ///   - rekeyBytes: bytes a sending key carries before it changes, 1 GiB unless a test lowers it.
  ///   - rekeyInterval: how long a sending key is used before it changes, an hour.
  public init(
    ciphers: NoiseTransportCiphers, rekeyBytes: Int = 1024 * 1024 * 1024, rekeyInterval: TimeInterval = 3600,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.ciphers = ciphers
    self.rekeyBytes = rekeyBytes
    self.rekeyInterval = rekeyInterval
    self.now = now
    keySince = now()
  }

  /// The frames that carry `message`, to write in order. A message that cannot be sent throws
  /// without ending the channel; a frame that fails to encrypt ends it.
  public mutating func seal(_ message: Message) throws -> [Data] {
    guard !ended else { throw Failure.ended }
    var (kind, body) = try Self.encode(message)
    if kind == Self.jsonKind && body.count > Self.compressOver {
      body = try RawDeflate.deflate(body)
      kind = Self.deflatedKind
    }
    return try seal(kind, body)
  }

  mutating func seal(_ kind: UInt8, _ body: Data) throws -> [Data] {
    var frames: [Data] = []
    var offset = 0
    repeat {
      let end = min(offset + Self.maxPayload, body.count)
      let payload = body.subdata(in: offset..<end)
      offset = end
      frames.append(try writeFrame(kind | (offset < body.count ? Self.moreFlag : 0), payload))
    } while offset < body.count
    return frames
  }

  /// Reads one transport message from the other side: the message it completes, or nil while a
  /// message goes on. A frame that fails to decrypt, has an unknown flag, a length past the frame
  /// or padding that is not zero, a message past 32 MiB, or one that says nothing that can be read
  /// ends the channel; one that says what it is before its text breaks throws `Unreadable`.
  public mutating func open(_ sealed: Data) throws -> Message? {
    guard !ended else { throw Failure.ended }
    do {
      return try read(sealed)
    } catch let error as Unreadable {
      throw error
    } catch {
      ended = true
      throw error
    }
  }

  private mutating func writeFrame(_ flags: UInt8, _ payload: Data) throws -> Data {
    var frame = Data(count: Self.paddedSize(Self.header + payload.count))
    sentOnKey += frame.count
    // The last frame on a key says so, and the other side changes its key once it has read it.
    let rekey = sentOnKey >= rekeyBytes || now().timeIntervalSince(keySince) >= rekeyInterval
    frame[0] = flags | (rekey ? Self.rekeyFlag : 0)
    frame[1] = UInt8(payload.count >> 8)
    frame[2] = UInt8(payload.count & 0xff)
    frame.replaceSubrange(Self.header..<Self.header + payload.count, with: payload)
    do {
      let sealed = try ciphers.send.encrypt(frame)
      if rekey {
        try ciphers.send.rekey()
        sentOnKey = 0
        keySince = now()
      }
      return sealed
    } catch {
      // The frame's nonce is spent, so the other side could read nothing after it.
      ended = true
      throw error
    }
  }

  private mutating func read(_ sealed: Data) throws -> Message? {
    let frame = try ciphers.receive.decrypt(sealed)
    guard frame.count >= Self.header else { throw Failure.frameTooShort }
    let flags = frame[0]
    let kind = flags & Self.kindMask
    let known = Self.kindMask | Self.rekeyFlag | Self.moreFlag
    guard flags & ~known == 0, kind != Self.kindMask else { throw Failure.unknownFlags(flags) }
    let end = Self.header + (Int(frame[1]) << 8 | Int(frame[2]))
    guard end <= frame.count else { throw Failure.lengthPastFrame }
    guard frame[end...].allSatisfy({ $0 == 0 }) else { throw Failure.paddingNotZero }
    if flags & Self.rekeyFlag != 0 { try ciphers.receive.rekey() }

    var joined = partial ?? (kind, Data())
    guard joined.kind == kind else { throw Failure.kindChanged }
    guard joined.body.count + end - Self.header <= Self.maxMessage else { throw Failure.tooLong }
    joined.body += frame[Self.header..<end]
    if flags & Self.moreFlag != 0 {
      partial = joined
      return nil
    }
    partial = nil
    return try Self.decode(kind, joined.body)
  }

  /// The smallest of 256, 512, 1,024 and so on that holds `length`, or the largest frame.
  static func paddedSize(_ length: Int) -> Int {
    var size = minFrame
    while size < length && size < maxFrame { size *= 2 }
    return min(size, maxFrame)
  }

  private static func encode(_ message: Message) throws -> (UInt8, Data) {
    switch message {
    case .json(let value):
      let body: Data
      do {
        body = try jsonEncoder.encode(value)
      } catch {
        throw Failure.notJSON
      }
      guard body.count <= maxMessage else { throw Failure.tooLong }
      return (jsonKind, body)
    case .bytes(let stream, let data):
      guard 4 + data.count <= maxMessage else { throw Failure.tooLong }
      var body = Data(capacity: 4 + data.count)
      withUnsafeBytes(of: stream.bigEndian) { body.append(contentsOf: $0) }
      body += data
      return (bytesKind, body)
    }
  }

  private static func decode(_ kind: UInt8, _ body: Data) throws -> Message {
    if kind == bytesKind {
      guard body.count >= 4 else { throw Failure.noStreamId }
      let stream = body.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
      return .bytes(stream: stream, data: Data(body.dropFirst(4)))
    }
    let json = kind == deflatedKind ? try RawDeflate.inflate(body, limit: maxMessage) : body
    // 零拷贝严格校验 UTF-8，避免对最大 32MiB 的消息额外复制一份完整 String。
    guard Self.isValidUTF8(json) else { throw broken(json, code: "notUTF8") }
    do {
      return .json(try JSONValue(parsing: json))
    } catch {
      throw broken(json, code: String((error as NSError).code))
    }
  }

  /// The hosts write a message's type and id first, then its payload, which is what breaks.
  private static func broken(_ json: Data, code: String) -> any Error {
    let start = json.prefix(256)
    let payload = [#","result":"#, #","event":"#, #","error":"#].compactMap { start.range(of: Data($0.utf8)) }
      .map(\.lowerBound).min()
    guard let payload, let head = try? JSONValue(parsing: json[..<payload] + Data("}".utf8)), head["type"] != nil else {
      return Failure.notJSON
    }
    return Unreadable(head: head, failure: ReplyFailure(stage: .parse, code: code))
  }

  /// 零堆分配流式严格校验 UTF-8 字节序列。
  private static func isValidUTF8(_ data: Data) -> Bool {
    data.withUnsafeBytes { raw in
      let bytes = raw.bindMemory(to: UInt8.self)
      var iterator = bytes.makeIterator()
      var codec = UTF8()
      while true {
        switch codec.decode(&iterator) {
        case .scalarValue: continue
        case .emptyInput: return true
        case .error: return false
        }
      }
    }
  }

  // Sorted keys keep a message's bytes the same from one send to the next.
  private static let jsonEncoder: JSONEncoder = {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return encoder
  }()
}

/// DEFLATE without a header, as the hosts' `deflate-raw` streams write and read it; Apple's
/// `COMPRESSION_ZLIB` is that format.
enum RawDeflate {
  static func deflate(_ data: Data) throws -> Data {
    var out = Data()
    let filter = try OutputFilter(.compress, using: .zlib) { chunk in
      if let chunk { out += chunk }
    }
    try filter.write(data)
    try filter.finalize()
    return out
  }

  /// Stops as soon as the output passes `limit`, however small the input.
  static func inflate(_ data: Data, limit: Int) throws -> Data {
    var out = Data()
    var tooLong = false
    do {
      let filter = try OutputFilter(.decompress, using: .zlib) { chunk in
        guard let chunk else { return }
        out += chunk
        if out.count > limit {
          tooLong = true
          throw NoiseChannel.Failure.tooLong
        }
      }
      try filter.write(data)
      try filter.finalize()
    } catch {
      throw tooLong ? NoiseChannel.Failure.tooLong : NoiseChannel.Failure.malformedDeflate
    }
    return out
  }
}
