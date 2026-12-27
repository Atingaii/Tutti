import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The limits of a message's attachments, as the hosts check them.
public enum AttachmentLimits {
  /// Attachments in one message.
  public static let count = 20
  /// An image larger than this on a side is scaled to fit it before it is sent.
  public static let imageSide = 2000
  /// An image file larger than this is scaled too: 5 MB once in base64, every model's limit.
  public static let imageBytes = 3_932_160
  /// Thumbnails are this many pixels on their longer side.
  public static let thumbSide = 224
  /// A thumbnail's data URL is never longer than this.
  public static let thumbChars = 256 * 1024
  /// 文本文件内联阈值（256 KB），超过此大小由主机端以文件链接发送，不计入消息内联上限。
  public static let embedBytes = 256 * 1024
  /// 单条消息内联正文与附件合计上限（20 MB），与主机端 PROMPT_BYTES 一致。
  public static let promptBytes = 20 * 1024 * 1024
  /// The image types every model takes as images; others are encoded again first.
  public static let modelImageTypes: Set<String> = ["image/png", "image/jpeg", "image/gif", "image/webp"]
}

/// A file from the device sent as bytes: text goes as text, anything else as a file the host
/// keeps and gives the agent a link to.
public enum AttachmentFile {
  public enum ReadFailure: Error, Hashable, Sendable {
    /// File exceeds the host upload limit (`ByteStreams.maxUpload`).
    case tooLarge
  }

  /// The types besides `text/*` the hosts take as text.
  static let textTypes: Set<String> = [
    "application/json", "application/xml", "application/yaml", "application/toml", "application/sql",
  ]

  /// MIME fallbacks for common video/audio container extensions that `UTType` may not resolve.
  private static let mediaExtensionMimeTypes: [String: String] = [
    "mp4": "video/mp4",
    "m4v": "video/x-m4v",
    "mov": "video/quicktime",
    "webm": "video/webm",
    "mkv": "video/x-matroska",
    "ogv": "video/ogg",
    "avi": "video/avi",
    "3gp": "video/3gpp",
  ]

  /// Returns the regular file's byte size on disk (following symlinks), or `nil` if unavailable.
  public static func fileSize(at url: URL) -> Int64? {
    let resolved = url.resolvingSymlinksInPath()
    if let size = try? resolved.resourceValues(forKeys: [.fileSizeKey]).fileSize {
      return Int64(size)
    }
    if let attrs = try? FileManager.default.attributesOfItem(atPath: resolved.path),
      let size = (attrs[.size] as? NSNumber)?.int64Value
    {
      return size
    }
    return nil
  }

  /// Reads a file's bytes up to `maxBytes`, pre-checking its size on disk and capping the in-memory
  /// read so oversized files (such as large videos) fail with `.tooLarge` without exhausting RAM.
  public static func readBoundedBytes(at url: URL, maxBytes: Int = ByteStreams.maxUpload) throws -> Data {
    let limit = max(0, maxBytes)
    let resolved = url.resolvingSymlinksInPath()
    let knownSize = fileSize(at: resolved)
    if let knownSize, knownSize > Int64(limit) {
      throw ReadFailure.tooLarge
    }

    let handle = try FileHandle(forReadingFrom: resolved)
    defer { try? handle.close() }

    var data = Data()
    if let knownSize, knownSize > 0, knownSize <= Int64(limit) {
      data.reserveCapacity(Int(knownSize))
    }

    let chunkSize = 256 * 1024
    while true {
      let remainingToExceed = (limit - data.count) + 1
      let toRead = min(chunkSize, remainingToExceed)
      guard let chunk = try handle.read(upToCount: toRead), !chunk.isEmpty else {
        break
      }
      data.append(chunk)
      if data.count > limit {
        throw ReadFailure.tooLarge
      }
    }
    return data
  }

  /// 根据文件字节与文件名推导上传 MIME：
  /// 超过内联阈值（256 KB）的大文件由主机端直接作为文件链接发送，无需整块解码为 UTF-8 字符串，直接保留扩展名 MIME。
  public static func mimeType(_ data: Data, name: String) -> String {
    let ext = (name as NSString).pathExtension.lowercased()
    let named = UTType(filenameExtension: ext)?.preferredMIMEType ?? mediaExtensionMimeTypes[ext]
    if data.count > AttachmentLimits.embedBytes {
      return named ?? "application/octet-stream"
    }
    let isText = { (type: String) in type.hasPrefix("text/") || textTypes.contains(type) }
    if let named, !isText(named), named.hasPrefix("video/") || named.hasPrefix("audio/") {
      return named
    }
    if !data.contains(0), String(validating: data, as: UTF8.self) != nil {
      return named.flatMap { isText($0) ? $0 : nil } ?? "text/plain"
    }
    // 小体积非 UTF-8 文件避免被旧版主机误判为纯文本。
    return named.flatMap { isText($0) ? nil : $0 } ?? "application/octet-stream"
  }
}

/// An image made ready to attach, as the desktop's composer makes one: its thumbnail, and the
/// bytes to send, the original or a copy scaled to fit 2,000 px and 3.75 MB.
public struct PreparedImage: Hashable, Sendable {
  /// A JPEG data URL, or PNG when the image has transparency.
  public var thumb: String
  /// The original's pixels, turned as it is shown.
  public var width: Int
  public var height: Int
  public var bytes: Data
  public var mimeType: String
  /// Whether `bytes` were encoded again at a smaller size.
  public var scaled: Bool
}

public enum AttachmentImage {
  public enum Failure: Error, Hashable, Sendable {
    case unreadable
    /// Still over the size limit at the thumbnail's size.
    case tooLarge
  }

  /// Reads an image: its thumbnail, its size, and the bytes to send. Too large for every model,
  /// or of a type no model takes, it is encoded again, PNG when it has transparency and JPEG
  /// otherwise, smaller and smaller until it fits.
  public static func prepare(_ data: Data) throws -> PreparedImage {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let pixelWidth = properties[kCGImagePropertyPixelWidth] as? Int,
      let pixelHeight = properties[kCGImagePropertyPixelHeight] as? Int, pixelWidth > 0, pixelHeight > 0
    else { throw Failure.unreadable }
    // EXIF orientations 5 to 8 turn the picture a quarter.
    let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
    let (width, height) = orientation >= 5 ? (pixelHeight, pixelWidth) : (pixelWidth, pixelHeight)
    let mimeType = (CGImageSourceGetType(source) as String?).flatMap { UTType($0)?.preferredMIMEType } ?? ""
    let longest = max(width, height)

    guard let small = image(source, side: AttachmentLimits.thumbSide) else { throw Failure.unreadable }
    let thumb = try thumbnail(small)
    let tooLarge = longest > AttachmentLimits.imageSide || data.count > AttachmentLimits.imageBytes
    if !tooLarge && AttachmentLimits.modelImageTypes.contains(mimeType) {
      return PreparedImage(thumb: thumb, width: width, height: height, bytes: data, mimeType: mimeType, scaled: false)
    }
    var side = min(longest, AttachmentLimits.imageSide)
    guard var drawn = image(source, side: side) else { throw Failure.unreadable }
    let transparent = hasTransparency(drawn)
    let type: UTType = transparent ? .png : .jpeg
    var out = try encode(drawn, type, quality: 0.9)
    while out.count > AttachmentLimits.imageBytes {
      side = Int((Double(max(drawn.width, drawn.height)) * 0.8).rounded(.down))
      guard side >= AttachmentLimits.thumbSide, let smaller = image(source, side: side) else {
        throw Failure.tooLarge
      }
      drawn = smaller
      out = try encode(drawn, type, quality: 0.9)
    }
    return PreparedImage(
      thumb: thumb, width: width, height: height, bytes: out, mimeType: type.preferredMIMEType ?? "image/jpeg",
      scaled: drawn.width != width || drawn.height != height)
  }

  /// The image turned as it is shown, at most `side` pixels on its longer side.
  private static func image(_ source: CGImageSource, side: Int) -> CGImage? {
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: side, kCGImageSourceShouldCacheImmediately: true,
    ]
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
  }

  /// PNG when it has transparency and fits the limit, else JPEG.
  private static func thumbnail(_ image: CGImage) throws -> String {
    if hasTransparency(image) {
      let png = "data:image/png;base64," + (try encode(image, .png, quality: 1)).base64EncodedString()
      if png.utf8.count <= AttachmentLimits.thumbChars { return png }
    }
    return "data:image/jpeg;base64," + (try encode(image, .jpeg, quality: 0.82)).base64EncodedString()
  }

  private static func encode(_ image: CGImage, _ type: UTType, quality: Double) throws -> Data {
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
      throw Failure.unreadable
    }
    CGImageDestinationAddImage(
      destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { throw Failure.unreadable }
    return data as Data
  }

  /// Whether any pixel is less than opaque.
  static func hasTransparency(_ image: CGImage) -> Bool {
    switch image.alphaInfo {
    case .none, .noneSkipFirst, .noneSkipLast: return false
    default: break
    }
    let width = image.width
    let height = image.height
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
      guard
        let context = CGContext(
          data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { return false }
      context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
      return true
    }
    guard drawn else { return false }
    return stride(from: 3, to: pixels.count, by: 4).contains { pixels[$0] < 255 }
  }
}
