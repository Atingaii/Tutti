import Foundation
import Security
import Synchronization

// Binary Data Lane protocol codecs (`rd/control` length-prefixed UTF-8 JSON and `rd/video`
// 24-byte Big-Endian packet framing), immediate receive-ack scheduling, and
// `RemoteDesktopBinarySession` managing `rd/control` + `rd/video` streams over `ClientDataLane`.

/// Wire constants for the binary Remote Desktop Data Lane protocol (`sh.kettu.remote-desktop`).
public enum RemoteDesktopBinaryConstants {
  public static let pluginId = "sh.kettu.remote-desktop"
  public static let controlChannel = "rd/control"
  public static let videoChannel = "rd/video"

  public static let controlInitWindow = 262_144
  public static let videoInitWindow = 1_048_576

  public static let controlHeaderBytes = 4
  public static let maxControlMessageBytes = 65_536

  public static let videoHeaderBytes = 24
  public static let videoProtocolVersion: UInt8 = 1
  public static let maxVideoPayloadBytes = 4_194_304
  public static let maxDisplayIndex: UInt8 = 15

  public static let flagCursorIncluded: UInt8 = 0x01
  public static let flagHardwareEncoded: UInt8 = 0x02

  public static let frameKindH264Config: UInt8 = 0x01
  public static let frameKindH264Key: UInt8 = 0x02
  public static let frameKindH264Delta: UInt8 = 0x03
  public static let frameKindJpeg: UInt8 = 0x10

  /// Minimum interval between `video.requestKeyframe` recovery requests (300 ms).
  public static let keyframeRecoveryMinGap: Duration = .milliseconds(300)
  /// Maximum queued frames in the decoder before deferring immediate receive-acks.
  public static let maxDecoderQueueBeforeAckDefer = 2
}

// MARK: - Binary `rd/video` Packet Framing (24-byte Big-Endian Header)

/// Decoded `rd/video` packet with its 24-byte Big-Endian header fields and raw payload (zero base64).
public struct RemoteDesktopVideoPacket: Hashable, Sendable {
  public var kind: RemoteDesktopFrame.Kind
  public var displayIndex: Int
  public var cursorIncluded: Bool
  public var hardwareEncoded: Bool
  public var seq: UInt32
  public var timestampUs: UInt64
  public var width: Int
  public var height: Int
  public var payload: Data

  public init(
    kind: RemoteDesktopFrame.Kind,
    displayIndex: Int,
    cursorIncluded: Bool,
    hardwareEncoded: Bool,
    seq: UInt32,
    timestampUs: UInt64,
    width: Int,
    height: Int,
    payload: Data
  ) {
    self.kind = kind
    self.displayIndex = displayIndex
    self.cursorIncluded = cursorIncluded
    self.hardwareEncoded = hardwareEncoded
    self.seq = seq
    self.timestampUs = timestampUs
    self.width = width
    self.height = height
    self.payload = payload
  }

  /// Total wire byte size (24-byte header + raw payload length), reported in `video.ack.bytes`.
  public var wireByteCount: Int {
    RemoteDesktopBinaryConstants.videoHeaderBytes + payload.count
  }

  /// Converts this binary packet into a `RemoteDesktopFrame` for the shared decoder pipeline.
  public func asFrame(viewerId: String) -> RemoteDesktopFrame {
    RemoteDesktopFrame(
      viewerId: viewerId,
      kind: kind,
      displayIndex: displayIndex,
      seq: Int(seq),
      timestampUs: Int64(bitPattern: timestampUs),
      width: width,
      height: height,
      cursorIncluded: cursorIncluded,
      hardwareEncoded: hardwareEncoded,
      data: payload
    )
  }
}

/// Errors encountered when encoding or decoding binary `rd/video` or `rd/control` frames.
public enum RemoteDesktopBinaryError: Error, Equatable, Sendable, LocalizedError {
  case invalidVersion(UInt8)
  case invalidFrameKind(UInt8)
  case invalidDisplayIndex(Int)
  case invalidDimensions(width: Int, height: Int)
  case payloadTooLarge(Int)
  case invalidControlLength(Int)
  case invalidControlJSON
  case truncatedFrame

  public var errorDescription: String? {
    switch self {
    case .invalidVersion(let v): "Unsupported rd/video header version \(v)"
    case .invalidFrameKind(let k): "Unknown rd/video frameKind 0x\(String(k, radix: 16))"
    case .invalidDisplayIndex(let i): "Invalid rd/video displayIndex \(i)"
    case .invalidDimensions(let w, let h): "Invalid rd/video dimensions \(w)x\(h)"
    case .payloadTooLarge(let n): "rd/video payload length \(n) exceeds limit"
    case .invalidControlLength(let n): "Invalid rd/control frame length \(n)"
    case .invalidControlJSON: "Invalid UTF-8 JSON object on rd/control"
    case .truncatedFrame: "Truncated binary frame"
    }
  }
}

/// Stateless 24-byte Big-Endian `rd/video` and 4-byte Big-Endian `rd/control` wire codecs.
public enum RemoteDesktopBinaryCodec {
  public static func frameKindByte(for kind: RemoteDesktopFrame.Kind) -> UInt8 {
    switch kind {
    case .config: RemoteDesktopBinaryConstants.frameKindH264Config
    case .key: RemoteDesktopBinaryConstants.frameKindH264Key
    case .delta: RemoteDesktopBinaryConstants.frameKindH264Delta
    case .jpeg: RemoteDesktopBinaryConstants.frameKindJpeg
    }
  }

  public static func frameKind(from byte: UInt8) -> RemoteDesktopFrame.Kind? {
    switch byte {
    case RemoteDesktopBinaryConstants.frameKindH264Config: .config
    case RemoteDesktopBinaryConstants.frameKindH264Key: .key
    case RemoteDesktopBinaryConstants.frameKindH264Delta: .delta
    case RemoteDesktopBinaryConstants.frameKindJpeg: .jpeg
    default: nil
    }
  }

  /// Encodes one `rd/video` packet into its exact 24-byte Big-Endian header + raw payload.
  public static func encodeVideoPacket(_ packet: RemoteDesktopVideoPacket) throws -> Data {
    guard (0...Int(RemoteDesktopBinaryConstants.maxDisplayIndex)).contains(packet.displayIndex) else {
      throw RemoteDesktopBinaryError.invalidDisplayIndex(packet.displayIndex)
    }
    guard (0...Int(UInt16.max)).contains(packet.width), (0...Int(UInt16.max)).contains(packet.height) else {
      throw RemoteDesktopBinaryError.invalidDimensions(width: packet.width, height: packet.height)
    }
    guard packet.payload.count <= RemoteDesktopBinaryConstants.maxVideoPayloadBytes else {
      throw RemoteDesktopBinaryError.payloadTooLarge(packet.payload.count)
    }

    var out = Data(capacity: RemoteDesktopBinaryConstants.videoHeaderBytes + packet.payload.count)
    out.append(RemoteDesktopBinaryConstants.videoProtocolVersion)
    out.append(frameKindByte(for: packet.kind))
    out.append(UInt8(packet.displayIndex))
    var flags: UInt8 = 0
    if packet.cursorIncluded { flags |= RemoteDesktopBinaryConstants.flagCursorIncluded }
    if packet.hardwareEncoded { flags |= RemoteDesktopBinaryConstants.flagHardwareEncoded }
    out.append(flags)
    appendBE(packet.seq, to: &out)
    appendBE(packet.timestampUs, to: &out)
    appendBE(UInt16(packet.width), to: &out)
    appendBE(UInt16(packet.height), to: &out)
    appendBE(UInt32(packet.payload.count), to: &out)
    out.append(packet.payload)
    return out
  }

  /// Decodes a complete single `rd/video` frame buffer.
  public static func decodeVideoPacket(_ data: Data) throws -> RemoteDesktopVideoPacket {
    guard data.count >= RemoteDesktopBinaryConstants.videoHeaderBytes else {
      throw RemoteDesktopBinaryError.truncatedFrame
    }
    let header = try parseVideoHeader(data)
    let total = RemoteDesktopBinaryConstants.videoHeaderBytes + Int(header.payloadLen)
    guard data.count == total else {
      throw RemoteDesktopBinaryError.truncatedFrame
    }
    let payloadStart = data.index(data.startIndex, offsetBy: RemoteDesktopBinaryConstants.videoHeaderBytes)
    let payload = header.payloadLen == 0 ? Data() : Data(data[payloadStart..<data.endIndex])
    return RemoteDesktopVideoPacket(
      kind: header.kind,
      displayIndex: Int(header.displayIndex),
      cursorIncluded: header.cursorIncluded,
      hardwareEncoded: header.hardwareEncoded,
      seq: header.seq,
      timestampUs: header.timestampUs,
      width: Int(header.width),
      height: Int(header.height),
      payload: payload
    )
  }

  struct ParsedVideoHeader {
    let kind: RemoteDesktopFrame.Kind
    let displayIndex: UInt8
    let cursorIncluded: Bool
    let hardwareEncoded: Bool
    let seq: UInt32
    let timestampUs: UInt64
    let width: UInt16
    let height: UInt16
    let payloadLen: UInt32
  }

  static func parseVideoHeader(_ buffer: Data, offset: Int = 0) throws -> ParsedVideoHeader {
    guard buffer.count - offset >= RemoteDesktopBinaryConstants.videoHeaderBytes else {
      throw RemoteDesktopBinaryError.truncatedFrame
    }
    let base = buffer.startIndex + offset
    let version = buffer[base]
    guard version == RemoteDesktopBinaryConstants.videoProtocolVersion else {
      throw RemoteDesktopBinaryError.invalidVersion(version)
    }
    let kindByte = buffer[base + 1]
    guard let kind = frameKind(from: kindByte) else {
      throw RemoteDesktopBinaryError.invalidFrameKind(kindByte)
    }
    let displayIndex = buffer[base + 2]
    guard displayIndex <= RemoteDesktopBinaryConstants.maxDisplayIndex else {
      throw RemoteDesktopBinaryError.invalidDisplayIndex(Int(displayIndex))
    }
    let flags = buffer[base + 3]
    let seq = readUInt32BE(buffer, at: base + 4)
    let timestampUs = readUInt64BE(buffer, at: base + 8)
    let width = readUInt16BE(buffer, at: base + 16)
    let height = readUInt16BE(buffer, at: base + 18)
    let payloadLen = readUInt32BE(buffer, at: base + 20)
    guard Int(payloadLen) <= RemoteDesktopBinaryConstants.maxVideoPayloadBytes else {
      throw RemoteDesktopBinaryError.payloadTooLarge(Int(payloadLen))
    }
    return ParsedVideoHeader(
      kind: kind,
      displayIndex: displayIndex,
      cursorIncluded: (flags & RemoteDesktopBinaryConstants.flagCursorIncluded) != 0,
      hardwareEncoded: (flags & RemoteDesktopBinaryConstants.flagHardwareEncoded) != 0,
      seq: seq,
      timestampUs: timestampUs,
      width: width,
      height: height,
      payloadLen: payloadLen
    )
  }

  /// Encodes one JSON object into `uint32 BE` length (`1...65_536`) + UTF-8 JSON bytes for `rd/control`.
  public static func encodeControlMessage(_ value: JSONValue) throws -> Data {
    guard case .object = value else {
      throw RemoteDesktopBinaryError.invalidControlJSON
    }
    let body = try JSONEncoder().encode(value)
    guard body.count >= 1, body.count <= RemoteDesktopBinaryConstants.maxControlMessageBytes else {
      throw RemoteDesktopBinaryError.invalidControlLength(body.count)
    }
    var out = Data(capacity: RemoteDesktopBinaryConstants.controlHeaderBytes + body.count)
    appendBE(UInt32(body.count), to: &out)
    out.append(body)
    return out
  }

  private static func appendBE(_ value: UInt16, to data: inout Data) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
  }

  private static func appendBE(_ value: UInt32, to data: inout Data) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
  }

  private static func appendBE(_ value: UInt64, to data: inout Data) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
  }

  static func readUInt16BE(_ data: Data, at index: Data.Index) -> UInt16 {
    (UInt16(data[index]) << 8) | UInt16(data[index + 1])
  }

  static func readUInt32BE(_ data: Data, at index: Data.Index) -> UInt32 {
    (UInt32(data[index]) << 24)
      | (UInt32(data[index + 1]) << 16)
      | (UInt32(data[index + 2]) << 8)
      | UInt32(data[index + 3])
  }

  static func readUInt64BE(_ data: Data, at index: Data.Index) -> UInt64 {
    (UInt64(readUInt32BE(data, at: index)) << 32) | UInt64(readUInt32BE(data, at: index + 4))
  }
}

/// Streaming reassembler for arbitrary byte chunks arriving over `rd/video`.
public struct RemoteDesktopVideoStreamDecoder: Sendable {
  private var buffer = Data()
  private var readOffset = 0

  public init() {}

  public mutating func push(_ chunk: Data) throws -> [RemoteDesktopVideoPacket] {
    if !chunk.isEmpty {
      if readOffset == buffer.count {
        buffer.removeAll(keepingCapacity: true)
        readOffset = 0
      }
      buffer.append(chunk)
    }

    var packets: [RemoteDesktopVideoPacket] = []
    while buffer.count - readOffset >= RemoteDesktopBinaryConstants.videoHeaderBytes {
      let header = try RemoteDesktopBinaryCodec.parseVideoHeader(buffer, offset: readOffset)
      let frameBytes = RemoteDesktopBinaryConstants.videoHeaderBytes + Int(header.payloadLen)
      guard buffer.count - readOffset >= frameBytes else { break }

      let payloadStart = buffer.startIndex + readOffset + RemoteDesktopBinaryConstants.videoHeaderBytes
      let payloadEnd = payloadStart + Int(header.payloadLen)
      let payload = header.payloadLen == 0 ? Data() : Data(buffer[payloadStart..<payloadEnd])
      readOffset += frameBytes
      packets.append(
        RemoteDesktopVideoPacket(
          kind: header.kind,
          displayIndex: Int(header.displayIndex),
          cursorIncluded: header.cursorIncluded,
          hardwareEncoded: header.hardwareEncoded,
          seq: header.seq,
          timestampUs: header.timestampUs,
          width: Int(header.width),
          height: Int(header.height),
          payload: payload
        ))
    }

    compactIfNeeded()
    return packets
  }

  public mutating func reset() {
    buffer.removeAll(keepingCapacity: false)
    readOffset = 0
  }

  private mutating func compactIfNeeded() {
    if readOffset == buffer.count {
      buffer.removeAll(keepingCapacity: buffer.count <= 256 * 1024)
      readOffset = 0
    } else if readOffset >= 65_536 && readOffset * 2 >= buffer.count {
      buffer = Data(buffer[(buffer.startIndex + readOffset)...])
      readOffset = 0
    }
  }
}

/// Streaming reassembler for 4-byte Big-Endian length-prefixed UTF-8 JSON frames over `rd/control`.
public struct RemoteDesktopControlDecoder: Sendable {
  private var buffer = Data()
  private var readOffset = 0

  public init() {}

  public mutating func push(_ chunk: Data) throws -> [JSONValue] {
    if !chunk.isEmpty {
      if readOffset == buffer.count {
        buffer.removeAll(keepingCapacity: true)
        readOffset = 0
      }
      buffer.append(chunk)
    }

    var messages: [JSONValue] = []
    while buffer.count - readOffset >= RemoteDesktopBinaryConstants.controlHeaderBytes {
      let lenIndex = buffer.startIndex + readOffset
      let length = Int(RemoteDesktopBinaryCodec.readUInt32BE(buffer, at: lenIndex))
      guard length >= 1, length <= RemoteDesktopBinaryConstants.maxControlMessageBytes else {
        throw RemoteDesktopBinaryError.invalidControlLength(length)
      }
      let frameBytes = RemoteDesktopBinaryConstants.controlHeaderBytes + length
      guard buffer.count - readOffset >= frameBytes else { break }

      let bodyStart = lenIndex + RemoteDesktopBinaryConstants.controlHeaderBytes
      let bodyEnd = bodyStart + length
      let body = Data(buffer[bodyStart..<bodyEnd])
      readOffset += frameBytes

      guard let decoded = try? JSONValue(parsing: body), case .object = decoded else {
        throw RemoteDesktopBinaryError.invalidControlJSON
      }
      messages.append(decoded)
    }

    compactIfNeeded()
    return messages
  }

  public mutating func reset() {
    buffer.removeAll(keepingCapacity: false)
    readOffset = 0
  }

  private mutating func compactIfNeeded() {
    if readOffset == buffer.count {
      buffer.removeAll(keepingCapacity: buffer.count <= 65_536)
      readOffset = 0
    } else if readOffset >= 16_384 && readOffset * 2 >= buffer.count {
      buffer = Data(buffer[(buffer.startIndex + readOffset)...])
      readOffset = 0
    }
  }
}

// MARK: - Typed `rd/control` Messages

/// Control messages sent from viewer to host over the binary Data Lane `rd/control` stream.
public enum RemoteDesktopViewerToHostControl: Hashable, Sendable {
  case input(RemoteDesktopInputEvent)
  case videoAck(seq: Int, recvAtUs: Int64? = nil, bytes: Int? = nil, decodeMs: Double? = nil)
  case videoPause(paused: Bool)
  case videoRequestKeyframe
  case sessionSetQuality(RemoteDesktopQuality)
  case sessionSelectDisplay(displayIndex: Int)
  case sessionSetMode(RemoteDesktopMode)
  case sessionSetLocalCursor(localCursor: Bool)
  case sessionTakeOver
  case sessionPing(id: Int, sentAtMs: Int64)
  case clipboard(RemoteDesktopClipboardPart)

  public var json: JSONValue {
    switch self {
    case .input(let event):
      return ["type": "input", "event": event.json]
    case .videoAck(let seq, let recvAtUs, let bytes, let decodeMs):
      var obj: JSONObject = ["type": "video.ack", "seq": .int(seq)]
      if let recvAtUs, recvAtUs >= 0 { obj["recvAtUs"] = .int(Int(recvAtUs)) }
      if let bytes, bytes > 0 { obj["bytes"] = .int(bytes) }
      if let decodeMs, decodeMs.isFinite { obj["decodeMs"] = .double(decodeMs) }
      return .object(obj)
    case .videoPause(let paused):
      return ["type": "video.pause", "paused": .bool(paused)]
    case .videoRequestKeyframe:
      return ["type": "video.requestKeyframe"]
    case .sessionSetQuality(let quality):
      return ["type": "session.setQuality", "quality": .string(quality.rawValue)]
    case .sessionSelectDisplay(let displayIndex):
      return ["type": "session.selectDisplay", "displayIndex": .int(displayIndex)]
    case .sessionSetMode(let mode):
      return ["type": "session.setMode", "mode": .string(mode.rawValue)]
    case .sessionSetLocalCursor(let localCursor):
      return ["type": "session.setLocalCursor", "localCursor": .bool(localCursor)]
    case .sessionTakeOver:
      return ["type": "session.takeOver"]
    case .sessionPing(let id, let sentAtMs):
      return ["type": "session.ping", "id": .int(id), "sentAtMs": .int(Int(sentAtMs))]
    case .clipboard(let part):
      return part.json
    }
  }
}

/// Control messages sent from host to viewer over the binary Data Lane `rd/control` stream.
public enum RemoteDesktopHostToViewerControl: Hashable, Sendable {
  case sessionReady(
    viewerId: String,
    mode: RemoteDesktopMode?,
    displays: [RemoteDesktopDisplay],
    activeDisplayIndex: Int,
    codec: RemoteDesktopCodec,
    hardware: Bool,
    width: Int,
    height: Int,
    activeController: RemoteDesktopControllerInfo?,
    agentOperator: RemoteDesktopAgentOperator?,
    /// The computer shares its clipboard with the device that controls it.
    clipboard: Bool
  )
  case displaysChanged(displays: [RemoteDesktopDisplay], activeDisplayIndex: Int)
  case cursorState(RemoteDesktopCursorState)
  case modeChanged(viewerId: String, mode: RemoteDesktopMode, activeController: RemoteDesktopControllerInfo?)
  case notice(code: RemoteDesktopNoticeCode, rawCode: String, message: String)
  case sessionStats(RemoteDesktopSessionStats)
  case sessionClosed(viewerId: String, reason: RemoteDesktopCloseReason, rawReason: String)
  case sessionPong(id: Int, sentAtMs: Int64, hostTimeMs: Int64)
  case clipboard(RemoteDesktopClipboardPart)
  /// Something was copied there that is too long to be carried over.
  case clipboardLong
  case unknown(type: String)

  public init?(json value: JSONValue) {
    guard case .object(let obj) = value, let type = obj["type"]?.stringValue else { return nil }
    switch type {
    case "session.ready":
      guard let viewerId = obj["viewerId"]?.stringValue else { return nil }
      let mode = obj["mode"]?.stringValue.flatMap(RemoteDesktopMode.init(rawValue:))
      let displays: [RemoteDesktopDisplay] =
        if case .array(let items)? = obj["displays"] {
          items.compactMap { try? $0.decode(as: RemoteDesktopDisplay.self) }
        } else {
          []
        }
      let activeDisplayIndex = obj["activeDisplayIndex"]?.intValue ?? 0
      let codec = obj["codec"]?.stringValue.flatMap(RemoteDesktopCodec.init(rawValue:)) ?? .h264
      let hardware = obj["hardware"]?.boolValue ?? obj["hardwareEncoder"]?.boolValue ?? false
      let width = obj["width"]?.intValue ?? 0
      let height = obj["height"]?.intValue ?? 0
      let activeController: RemoteDesktopControllerInfo? =
        if let raw = obj["activeController"], raw != .null {
          try? raw.decode(as: RemoteDesktopControllerInfo.self)
        } else {
          nil
        }
      let agentOperator: RemoteDesktopAgentOperator? =
        if let raw = obj["agentOperator"], raw != .null {
          try? raw.decode(as: RemoteDesktopAgentOperator.self)
        } else {
          nil
        }
      self = .sessionReady(
        viewerId: viewerId,
        mode: mode,
        displays: displays,
        activeDisplayIndex: activeDisplayIndex,
        codec: codec,
        hardware: hardware,
        width: width,
        height: height,
        activeController: activeController,
        agentOperator: agentOperator,
        clipboard: obj["clipboard"]?.boolValue == true
      )

    case "displays.changed":
      guard case .array(let items)? = obj["displays"] else { return nil }
      let displays = items.compactMap { try? $0.decode(as: RemoteDesktopDisplay.self) }
      let activeDisplayIndex = obj["activeDisplayIndex"]?.intValue ?? 0
      self = .displaysChanged(displays: displays, activeDisplayIndex: activeDisplayIndex)

    case "cursor.state":
      guard let x = obj["x"]?.numberValue, let y = obj["y"]?.numberValue else { return nil }
      let visible = obj["visible"]?.boolValue ?? true
      let shape = obj["shape"]?.stringValue.flatMap(RemoteDesktopCursorState.Shape.init(rawValue:)) ?? .arrow
      self = .cursorState(RemoteDesktopCursorState(x: x, y: y, visible: visible, shape: shape))

    case "mode.changed":
      guard let viewerId = obj["viewerId"]?.stringValue,
        let mode = obj["mode"]?.stringValue.flatMap(RemoteDesktopMode.init(rawValue:))
      else { return nil }
      let controller: RemoteDesktopControllerInfo? =
        if let raw = obj["activeController"], raw != .null {
          try? raw.decode(as: RemoteDesktopControllerInfo.self)
        } else {
          nil
        }
      self = .modeChanged(viewerId: viewerId, mode: mode, activeController: controller)

    case "notice":
      guard let rawCode = obj["code"]?.stringValue else { return nil }
      let code = RemoteDesktopNoticeCode(rawValue: rawCode) ?? .unknown
      let message = obj["message"]?.stringValue ?? ""
      self = .notice(code: code, rawCode: rawCode, message: message)

    case "session.stats":
      guard let stats = try? value.decode(as: RemoteDesktopSessionStats.self) else { return nil }
      self = .sessionStats(stats)

    case "session.closed":
      let viewerId = obj["viewerId"]?.stringValue ?? ""
      let rawReason = obj["reason"]?.stringValue ?? ""
      let reason = RemoteDesktopCloseReason(rawValue: rawReason) ?? .unknown
      self = .sessionClosed(viewerId: viewerId, reason: reason, rawReason: rawReason)

    case "session.pong":
      guard let id = obj["id"]?.intValue else { return nil }
      let sentAtMs = Self.int64(obj["sentAtMs"]) ?? 0
      let hostTimeMs = Self.int64(obj["hostTimeMs"]) ?? 0
      self = .sessionPong(id: id, sentAtMs: sentAtMs, hostTimeMs: hostTimeMs)

    case "clipboard":
      guard let part = RemoteDesktopClipboardPart(json: obj) else { return nil }
      self = .clipboard(part)

    case "clipboard.long":
      self = .clipboardLong

    default:
      self = .unknown(type: type)
    }
  }

  private static func int64(_ value: JSONValue?) -> Int64? {
    if let i = value?.intValue { return Int64(i) }
    if let n = value?.numberValue, n.isFinite { return Int64(n) }
    return nil
  }
}

// MARK: - Immediate Receive-Ack Backpressure Scheduler

/// Schedules immediate receive-acks on video packet arrival and defers only when decoder queue
/// backlog exceeds `maxQueueDepth` (default 2 frames).
public struct RemoteDesktopReceiveAckScheduler: Sendable {
  public struct Ack: Hashable, Sendable {
    public var seq: Int
    public var recvAtUs: Int64
    public var bytes: Int

    public init(seq: Int, recvAtUs: Int64, bytes: Int) {
      self.seq = seq
      self.recvAtUs = recvAtUs
      self.bytes = bytes
    }
  }

  public let maxQueueDepth: Int
  private var deferred: [Ack] = []

  public init(maxQueueDepth: Int = RemoteDesktopBinaryConstants.maxDecoderQueueBeforeAckDefer) {
    self.maxQueueDepth = max(0, maxQueueDepth)
  }

  public var deferredCount: Int { deferred.count }

  /// Handles a newly received video packet. Returns acks to transmit immediately (typically `[ack]`,
  /// or `[]` if `decoderQueueDepth > maxQueueDepth` so ack is deferred to exert gentle backpressure).
  public mutating func onPacketReceived(
    seq: Int,
    recvAtUs: Int64,
    bytes: Int,
    decoderQueueDepth: Int
  ) -> [Ack] {
    let ack = Ack(seq: seq, recvAtUs: recvAtUs, bytes: bytes)
    if decoderQueueDepth <= maxQueueDepth {
      if deferred.isEmpty {
        return [ack]
      }
      var ready = deferred
      deferred.removeAll(keepingCapacity: true)
      ready.append(ack)
      return ready
    }
    // Keep queue bounded so stalled decoders never grow memory unboundedly.
    if deferred.count >= 64 {
      deferred.removeFirst()
    }
    deferred.append(ack)
    return []
  }

  /// Flushes deferred receive-acks once `decoderQueueDepth` drops back to `<= maxQueueDepth`.
  public mutating func onDecoderQueueDrained(decoderQueueDepth: Int) -> [Ack] {
    guard decoderQueueDepth <= maxQueueDepth, !deferred.isEmpty else { return [] }
    let ready = deferred
    deferred.removeAll(keepingCapacity: true)
    return ready
  }

  public mutating func reset() {
    deferred.removeAll(keepingCapacity: false)
  }
}

// MARK: - Binary Viewer Session (`rd/control` + `rd/video` over `ClientDataLane`)

/// Parameters passed when opening a binary Data Lane Remote Desktop viewer session.
public struct RemoteDesktopBinaryOpenParams: Hashable, Sendable {
  public var mode: RemoteDesktopMode
  public var takeOver: Bool
  public var quality: RemoteDesktopQuality?
  public var codec: RemoteDesktopCodec?
  public var displayIndex: Int?
  public var mapPrimaryModifier: Bool?
  public var localCursor: Bool?
  /// This device can take part in sharing the clipboard.
  public var clipboard: Bool
  public var bypassP2pBackoff: Bool

  public init(
    mode: RemoteDesktopMode = .control,
    takeOver: Bool = false,
    quality: RemoteDesktopQuality? = nil,
    codec: RemoteDesktopCodec? = nil,
    displayIndex: Int? = nil,
    mapPrimaryModifier: Bool? = nil,
    localCursor: Bool? = true,
    clipboard: Bool = false,
    bypassP2pBackoff: Bool = false
  ) {
    self.mode = mode
    self.takeOver = takeOver
    self.quality = quality
    self.codec = codec
    self.displayIndex = displayIndex
    self.mapPrimaryModifier = mapPrimaryModifier
    self.localCursor = localCursor
    self.clipboard = clipboard
    self.bypassP2pBackoff = bypassP2pBackoff
  }
}

/// Inbound lifecycle, control, and binary video events emitted by `RemoteDesktopBinarySession`.
public enum RemoteDesktopBinaryInbound: Sendable {
  public enum Phase: Hashable, Sendable {
    case connecting
    case p2p
    case live
  }

  case phase(Phase, routeKind: RemoteDesktopRouteKind?)
  case control(RemoteDesktopHostToViewerControl)
  case video(RemoteDesktopVideoPacket)
  /// Older host without `"data-lane"` on a non-official-relay route; caller may fall back to legacy RPC.
  case fallbackRpc(routeKind: RemoteDesktopRouteKind)
  case error(HostRequestError)
  case closed(reason: RemoteDesktopCloseReason?, transportDropped: Bool, routeKind: RemoteDesktopRouteKind?)
}

/// Manages one binary Remote Desktop viewer session (`rd/control` + `rd/video`) over an encrypted
/// `ClientDataLane`, enforcing strict `.noCommunity` policy (Direct/LAN -> P2P -> self-hosted or
/// paid Official Relay Pro; strictly excluding Community Sponsored Pool and main relay).
public final class RemoteDesktopBinarySession: Sendable {
  private struct State {
    var closed = false
    var receivedServerClose = false
    var routeKind: RemoteDesktopRouteKind?
    var lane: ClientDataLane?
    var ownsLane = false
    var controlStream: MuxStream?
    var videoStream: MuxStream?
    var tasks: [Task<Void, Never>] = []
  }

  public let viewerId: String
  public let events: AsyncStream<RemoteDesktopBinaryInbound>

  private let eventContinuation: AsyncStream<RemoteDesktopBinaryInbound>.Continuation
  private let outboundStream: AsyncStream<RemoteDesktopViewerToHostControl>
  private let outboundContinuation: AsyncStream<RemoteDesktopViewerToHostControl>.Continuation
  private let state = Mutex(State())

  private init(viewerId: String) {
    self.viewerId = viewerId
    (self.events, self.eventContinuation) = AsyncStream.makeStream(of: RemoteDesktopBinaryInbound.self)
    (self.outboundStream, self.outboundContinuation) = AsyncStream.makeStream(of: RemoteDesktopViewerToHostControl.self)
  }

  public var routeKind: RemoteDesktopRouteKind? {
    state.withLock { $0.routeKind }
  }

  public var isClosed: Bool {
    state.withLock { $0.closed }
  }

  /// Opens a new binary Remote Desktop session against `remote`, strictly enforcing `.noCommunity`.
  public static func open(
    via remote: RemoteChannel,
    params: RemoteDesktopBinaryOpenParams = RemoteDesktopBinaryOpenParams()
  ) -> RemoteDesktopBinarySession {
    let session = RemoteDesktopBinarySession(viewerId: generateViewerId())
    let task = Task<Void, Never> { [weak session] in
      guard let session else { return }
      await session.runDial(remote: remote, params: params)
    }
    session.registerTask(task)
    return session
  }

  /// Attaches a binary Remote Desktop session directly to an already-open `ClientDataLane`
  /// (useful for loopback integration tests or caller-owned lanes).
  public static func attach(
    lane: ClientDataLane,
    params: RemoteDesktopBinaryOpenParams = RemoteDesktopBinaryOpenParams(),
    ownsLane: Bool = false
  ) -> RemoteDesktopBinarySession {
    let session = RemoteDesktopBinarySession(viewerId: generateViewerId())
    let task = Task<Void, Never> { [weak session] in
      guard let session else { return }
      await session.runAttached(lane: lane, params: params, ownsLane: ownsLane)
    }
    session.registerTask(task)
    return session
  }

  /// Queues a fire-and-forget `rd/control` message to be written in strict FIFO order.
  public func send(_ message: RemoteDesktopViewerToHostControl) {
    guard !isClosed else { return }
    outboundContinuation.yield(message)
  }

  /// Closes both streams, cancels pending tasks, and tears down the owned Data Lane.
  public func close() {
    let teardown = state.withLock {
      state -> (
        tasks: [Task<Void, Never>], control: MuxStream?, video: MuxStream?, lane: ClientDataLane?, ownsLane: Bool
      )? in
      guard !state.closed else { return nil }
      state.closed = true
      let info = (state.tasks, state.controlStream, state.videoStream, state.lane, state.ownsLane)
      state.tasks.removeAll()
      state.controlStream = nil
      state.videoStream = nil
      state.lane = nil
      return info
    }
    guard let teardown else { return }
    outboundContinuation.finish()
    for task in teardown.tasks { task.cancel() }
    teardown.video?.cancel()
    teardown.control?.cancel()
    if teardown.ownsLane {
      teardown.lane?.close()
    }
    eventContinuation.finish()
  }

  // MARK: - Internal lifecycle

  private func runDial(remote: RemoteChannel, params: RemoteDesktopBinaryOpenParams) async {
    let ctx = await remote.dataLaneContext()
    guard !isClosed else { return }

    // Legacy host without `"data-lane"`: ONLY permit RPC fallback when not on a blocked community/main relay.
    if ctx.isConnected, !ctx.supportsDataLane, !ctx.isOnBlockedRdRelay {
      let route: RemoteDesktopRouteKind = {
        switch ctx.currentReach {
        case .direct(let addr): addr.isPrivateLAN ? .lanDirect : .direct
        case .relay(_, _, _, true): .ownRelay
        case .relay(_, _, _, false): .officialRelay
        default: .direct
        }
      }()
      emit(.fallbackRpc(routeKind: route))
      close()
      return
    }

    emit(.phase(ctx.isOnBlockedRdRelay ? .p2p : .connecting, routeKind: nil))

    let lane: ClientDataLane
    do {
      lane = try await ClientDataLane.dial(
        via: remote,
        policy: .noCommunity,
        bypassP2pBackoff: params.bypassP2pBackoff,
        onStage: { [weak self] stage in
          guard let self else { return }
          switch stage {
          case .dialingDirect, .dialingRelay:
            self.emit(.phase(.connecting, routeKind: nil))
          case .punchingP2p:
            self.emit(.phase(.p2p, routeKind: nil))
          }
        }
      )
    } catch is CancellationError {
      close()
      return
    } catch let error as HostRequestError {
      // Fall back to legacy RPC ONLY if an older host responded `unavailable` on an allowed path.
      if error.code == "unavailable", !ctx.isOnBlockedRdRelay {
        let route: RemoteDesktopRouteKind = {
          switch ctx.currentReach {
          case .direct(let addr): addr.isPrivateLAN ? .lanDirect : .direct
          case .relay(_, _, _, true): .ownRelay
          case .relay(_, _, _, false): .officialRelay
          default: .direct
          }
        }()
        emit(.fallbackRpc(routeKind: route))
        close()
        return
      }
      emit(.error(error.markingRemoteDesktopRelayRestrictedIfNeeded()))
      close()
      return
    } catch {
      emit(.error(HostRequestError(code: "unavailable", message: error.localizedDescription)))
      close()
      return
    }

    await runAttached(lane: lane, params: params, ownsLane: true)
  }

  private func runAttached(lane: ClientDataLane, params: RemoteDesktopBinaryOpenParams, ownsLane: Bool) async {
    guard !isClosed else {
      if ownsLane { lane.close() }
      return
    }

    // Defense-in-depth fail-closed check: never stream Remote Desktop over Community Pool or main relay.
    guard lane.routeKind.satisfies(.noCommunity) else {
      if ownsLane { lane.close() }
      emit(.error(ClientDataLane.officialRelayRestrictedError(p2pReason: .unsupported)))
      close()
      return
    }

    let viewerRoute = RemoteDesktopRouteKind(dataLaneRoute: lane.routeKind)
    state.withLock {
      $0.lane = lane
      $0.ownsLane = ownsLane
      $0.routeKind = viewerRoute
    }

    let controlMeta = Self.buildControlMeta(viewerId: viewerId, params: params)

    // 1. Open `rd/control` FIRST (`initWindow: 262_144`).
    let controlStream: MuxStream
    do {
      controlStream = try await lane.openStream(
        target: .plugin(
          pluginId: RemoteDesktopBinaryConstants.pluginId,
          channel: RemoteDesktopBinaryConstants.controlChannel
        ),
        initWindow: RemoteDesktopBinaryConstants.controlInitWindow,
        meta: controlMeta
      )
    } catch is CancellationError {
      close()
      return
    } catch let error as HostRequestError {
      emit(.error(error.markingRemoteDesktopRelayRestrictedIfNeeded()))
      close()
      return
    } catch {
      emit(.error(HostRequestError(code: "unavailable", message: error.localizedDescription)))
      close()
      return
    }

    guard !isClosed else {
      controlStream.cancel()
      return
    }

    state.withLock { $0.controlStream = controlStream }

    // Start control reader & writer before opening `rd/video` so `session.ready` is processed immediately.
    let controlReadTask = Task<Void, Never> { [weak self] in
      guard let self else { return }
      await self.readControlLoop(controlStream, routeKind: viewerRoute)
    }
    let controlWriteTask = Task<Void, Never> { [weak self] in
      guard let self else { return }
      await self.writeControlLoop(controlStream)
    }
    registerTask(controlReadTask)
    registerTask(controlWriteTask)

    // 2. Open `rd/video` SECOND on the exact same Data Lane (`initWindow: 1_048_576`).
    let videoStream: MuxStream
    do {
      videoStream = try await lane.openStream(
        target: .plugin(
          pluginId: RemoteDesktopBinaryConstants.pluginId,
          channel: RemoteDesktopBinaryConstants.videoChannel
        ),
        initWindow: RemoteDesktopBinaryConstants.videoInitWindow,
        meta: ["viewerId": .string(viewerId)]
      )
    } catch is CancellationError {
      close()
      return
    } catch let error as HostRequestError {
      emit(.error(error.markingRemoteDesktopRelayRestrictedIfNeeded()))
      close()
      return
    } catch {
      emit(.error(HostRequestError(code: "unavailable", message: error.localizedDescription)))
      close()
      return
    }

    guard !isClosed else {
      videoStream.cancel()
      return
    }

    state.withLock { $0.videoStream = videoStream }
    emit(.phase(.live, routeKind: viewerRoute))

    let videoReadTask = Task<Void, Never> { [weak self] in
      guard let self else { return }
      await self.readVideoLoop(videoStream)
    }
    registerTask(videoReadTask)
  }

  private func readControlLoop(_ stream: MuxStream, routeKind: RemoteDesktopRouteKind) async {
    var decoder = RemoteDesktopControlDecoder()
    for await event in stream.events {
      if isClosed { return }
      switch event {
      case .data(let chunk):
        stream.consume(chunk.count)
        guard let messages = try? decoder.push(chunk) else { continue }
        for json in messages {
          guard let msg = RemoteDesktopHostToViewerControl(json: json) else { continue }
          if case .sessionClosed = msg {
            state.withLock { $0.receivedServerClose = true }
          }
          emit(.control(msg))
        }
      case .end:
        continue
      case .closed(let error):
        let hadServerClose = state.withLock { $0.receivedServerClose }
        if !hadServerClose {
          if let error = error?.markingRemoteDesktopRelayRestrictedIfNeeded(), error.isOfficialRelayRestricted {
            emit(.error(error))
          } else {
            emit(.closed(reason: nil, transportDropped: true, routeKind: routeKind))
          }
        }
        close()
        return
      }
    }
  }

  private func writeControlLoop(_ stream: MuxStream) async {
    for await message in outboundStream {
      if isClosed || stream.isClosed { return }
      guard let encoded = try? RemoteDesktopBinaryCodec.encodeControlMessage(message.json) else { continue }
      do {
        try await stream.write(encoded)
      } catch {
        return
      }
    }
  }

  private func readVideoLoop(_ stream: MuxStream) async {
    var decoder = RemoteDesktopVideoStreamDecoder()
    for await event in stream.events {
      if isClosed { return }
      switch event {
      case .data(let chunk):
        stream.consume(chunk.count)
        guard let packets = try? decoder.push(chunk) else {
          emit(.error(HostRequestError(code: "internal", message: "Malformed rd/video binary packet")))
          close()
          return
        }
        for packet in packets {
          emit(.video(packet))
        }
      case .end:
        continue
      case .closed:
        return
      }
    }
  }

  private func emit(_ event: RemoteDesktopBinaryInbound) {
    guard !isClosed else { return }
    eventContinuation.yield(event)
  }

  private func registerTask(_ task: Task<Void, Never>) {
    let shouldCancel = state.withLock { state -> Bool in
      if state.closed { return true }
      state.tasks.append(task)
      return false
    }
    if shouldCancel { task.cancel() }
  }

  public static func buildControlMeta(viewerId: String, params: RemoteDesktopBinaryOpenParams) -> JSONObject {
    var meta: JSONObject = [
      "viewerId": .string(viewerId),
      "mode": .string(params.mode.rawValue),
    ]
    if params.takeOver { meta["takeOver"] = .bool(true) }
    if let quality = params.quality { meta["quality"] = .string(quality.rawValue) }
    if let codec = params.codec { meta["codec"] = .string(codec.rawValue) }
    if let displayIndex = params.displayIndex { meta["displayIndex"] = .int(displayIndex) }
    if let mapPrimaryModifier = params.mapPrimaryModifier {
      meta["mapPrimaryModifier"] = .bool(mapPrimaryModifier)
    }
    if let localCursor = params.localCursor {
      meta["localCursor"] = .bool(localCursor)
    }
    if params.clipboard { meta["clipboard"] = .bool(true) }
    return meta
  }

  /// Generates a 16-hex viewer identifier (`rd_<16 hex>`) matching the host's viewer ID format.
  public static func generateViewerId() -> String {
    var bytes = [UInt8](repeating: 0, count: 8)
    _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
    return "rd_" + bytes.map { String(format: "%02x", $0) }.joined()
  }
}
