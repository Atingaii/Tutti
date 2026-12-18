import CoreMedia
import Foundation

/// The codecs a device streams in.
public enum MobileDeviceCodec: Hashable, Sendable {
  case h264, hevc

  /// From WebCodecs' codec string, as `avc1.640033` or `hvc1.1.6.L153.B0`.
  public init?(webCodecs codec: String) {
    switch codec.prefix(while: { $0 != "." }).lowercased() {
    case "avc1", "avc3": self = .h264
    case "hvc1", "hev1": self = .hevc
    default: return nil
    }
  }
}

/// A device stream's decoder configuration: its avcC or hvcC record read into the parameter sets
/// VideoToolbox takes. Access units carry each NAL unit after its big-endian length, which is
/// `lengthSize` bytes long, as the record says.
public struct MobileDeviceVideoFormat: Hashable, Sendable {
  public enum Failure: Error, Hashable, Sendable {
    case malformedRecord
    case malformedAccessUnit
    case rejected(OSStatus)
  }

  public let codec: MobileDeviceCodec
  /// The SPS and PPS for H.264; the VPS, SPS and PPS for HEVC; in the record's order.
  public let parameterSets: [Data]
  public let lengthSize: Int

  /// Reads `record` as the codec's; with no codec, as whichever record it is.
  public init(record: Data, codec: MobileDeviceCodec?) throws {
    let bytes = [UInt8](record)
    let read: Record
    switch codec {
    case .h264?: read = try Self.avcC(bytes)
    case .hevc?: read = try Self.hvcC(bytes)
    case nil: read = try (try? Self.avcC(bytes)) ?? Self.hvcC(bytes)
    }
    self.codec = read.codec
    parameterSets = read.sets
    lengthSize = read.lengthSize
  }

  /// The format VideoToolbox decodes with, its dimensions taken from the SPS.
  public func formatDescription() throws -> CMVideoFormatDescription {
    let joined = parameterSets.flatMap { [UInt8]($0) }
    let sizes = parameterSets.map(\.count)
    var format: CMFormatDescription?
    let status = joined.withUnsafeBufferPointer { buffer -> OSStatus in
      guard let base = buffer.baseAddress else { return kCMFormatDescriptionError_InvalidParameter }
      var pointers: [UnsafePointer<UInt8>] = []
      var offset = 0
      for size in sizes {
        pointers.append(base + offset)
        offset += size
      }
      switch codec {
      case .h264:
        return CMVideoFormatDescriptionCreateFromH264ParameterSets(
          allocator: kCFAllocatorDefault, parameterSetCount: sizes.count, parameterSetPointers: pointers,
          parameterSetSizes: sizes, nalUnitHeaderLength: Int32(lengthSize), formatDescriptionOut: &format)
      case .hevc:
        return CMVideoFormatDescriptionCreateFromHEVCParameterSets(
          allocator: kCFAllocatorDefault, parameterSetCount: sizes.count, parameterSetPointers: pointers,
          parameterSetSizes: sizes, nalUnitHeaderLength: Int32(lengthSize), extensions: nil,
          formatDescriptionOut: &format)
      }
    }
    guard status == noErr, let format else { throw Failure.rejected(status) }
    return format
  }

  /// One access unit as a sample to decode; its NAL units' lengths must fill it exactly.
  public func sampleBuffer(_ accessUnit: Data, format: CMVideoFormatDescription) throws -> CMSampleBuffer {
    guard fillsExactly(accessUnit) else { throw Failure.malformedAccessUnit }
    var block: CMBlockBuffer?
    var status = CMBlockBufferCreateWithMemoryBlock(
      allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: accessUnit.count,
      blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0, dataLength: accessUnit.count,
      flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
    guard status == noErr, let block else { throw Failure.rejected(status) }
    status = accessUnit.withUnsafeBytes { bytes in
      CMBlockBufferReplaceDataBytes(
        with: bytes.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: accessUnit.count)
    }
    guard status == noErr else { throw Failure.rejected(status) }
    var sample: CMSampleBuffer?
    var size = accessUnit.count
    status = CMSampleBufferCreateReady(
      allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format, sampleCount: 1,
      sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1, sampleSizeArray: &size,
      sampleBufferOut: &sample)
    guard status == noErr, let sample else { throw Failure.rejected(status) }
    return sample
  }

  private func fillsExactly(_ accessUnit: Data) -> Bool {
    let bytes = [UInt8](accessUnit)
    var offset = 0
    while offset < bytes.count {
      guard offset + lengthSize <= bytes.count else { return false }
      let length = bytes[offset..<offset + lengthSize].reduce(0) { $0 << 8 | Int($1) }
      offset += lengthSize + length
      guard length > 0, offset <= bytes.count else { return false }
    }
    return !bytes.isEmpty
  }

  // MARK: Records

  private typealias Record = (codec: MobileDeviceCodec, sets: [Data], lengthSize: Int)

  /// ISO/IEC 14496-15's AVCDecoderConfigurationRecord.
  private static func avcC(_ bytes: [UInt8]) throws -> Record {
    guard bytes.count >= 7, bytes[0] == 1 else { throw Failure.malformedRecord }
    let lengthSize = Int(bytes[4] & 0x03) + 1
    var reader = Reader(bytes: bytes, offset: 5)
    let sps = try reader.units(count: Int(try reader.byte() & 0x1f))
    let pps = try reader.units(count: Int(try reader.byte()))
    guard lengthSize != 3, !sps.isEmpty, !pps.isEmpty,
      sps.allSatisfy({ $0[0] & 0x1f == 7 }), pps.allSatisfy({ $0[0] & 0x1f == 8 })
    else { throw Failure.malformedRecord }
    return (.h264, (sps + pps).map { Data($0) }, lengthSize)
  }

  /// ISO/IEC 14496-15's HEVCDecoderConfigurationRecord; only its VPS, SPS and PPS arrays are kept.
  private static func hvcC(_ bytes: [UInt8]) throws -> Record {
    guard bytes.count >= 23, bytes[0] == 1 else { throw Failure.malformedRecord }
    let lengthSize = Int(bytes[21] & 0x03) + 1
    var reader = Reader(bytes: bytes, offset: 22)
    var sets: [[UInt8]] = []
    var types = Set<UInt8>()
    for _ in 0..<Int(try reader.byte()) {
      let type = try reader.byte() & 0x3f
      let units = try reader.units(count: Int(try reader.uint16()))
      guard units.allSatisfy({ ($0[0] >> 1) & 0x3f == type }) else { throw Failure.malformedRecord }
      guard (32...34).contains(type) else { continue }
      types.insert(type)
      sets += units
    }
    guard lengthSize != 3, types == [32, 33, 34] else { throw Failure.malformedRecord }
    return (.hevc, sets.map { Data($0) }, lengthSize)
  }

  private struct Reader {
    let bytes: [UInt8]
    var offset: Int

    mutating func byte() throws -> UInt8 {
      guard offset < bytes.count else { throw Failure.malformedRecord }
      defer { offset += 1 }
      return bytes[offset]
    }

    mutating func uint16() throws -> Int { Int(try byte()) << 8 | Int(try byte()) }

    /// `count` NAL units, each after its 16-bit length.
    mutating func units(count: Int) throws -> [[UInt8]] {
      try (0..<count).map { _ in
        let length = try uint16()
        guard length > 0, offset + length <= bytes.count else { throw Failure.malformedRecord }
        defer { offset += length }
        return Array(bytes[offset..<offset + length])
      }
    }
  }
}
