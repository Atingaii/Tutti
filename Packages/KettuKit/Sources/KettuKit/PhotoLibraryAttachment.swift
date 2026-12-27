import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// Media classification for an item picked from the system photo library.
public enum PhotoLibraryMediaKind: Hashable, Sendable {
  case image
  case video
}

/// A temporary copy of a transferred file stored inside a unique staging directory so it outlives
/// `FileRepresentation`'s import callback and can be removed atomically once read.
public struct StagedAttachmentFile: Hashable, Sendable {
  public let url: URL
  public let directory: URL
  public let sourceFileName: String

  public init(url: URL, directory: URL, sourceFileName: String) {
    self.url = url
    self.directory = directory
    self.sourceFileName = sourceFileName
  }

  /// Removes the staging directory and its copied file; safe to call multiple times.
  public func cleanup() {
    try? FileManager.default.removeItem(at: directory)
  }
}

/// Result of importing an image through `FileRepresentation`, carried as a value so size-limit
/// failures are not replaced by `CoreTransferable`'s generic `TransferableSupportError`.
public enum PhotoLibraryImageOutcome: Hashable, Sendable {
  case data(Data)
  case tooLarge(byteCount: Int64)
  case unreadable
  case failed(message: String)
}

/// `Transferable` wrapper that imports a photo-library image as a temporary file on disk and
/// checks its size before reading bytes into RAM.
public struct PickedImageTransfer: Transferable, Sendable {
  public let outcome: PhotoLibraryImageOutcome

  public init(outcome: PhotoLibraryImageOutcome) {
    self.outcome = outcome
  }

  public static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(importedContentType: .image) { received in
      PickedImageTransfer(
        outcome: PhotoLibraryAttachment.readTransferredImage(
          from: received.file,
          maxBytes: ByteStreams.maxUpload
        )
      )
    }
  }
}

/// Result of importing a video through `FileRepresentation`, carried as a value so size-limit and
/// staging failures are not replaced by `CoreTransferable`'s generic `TransferableSupportError`.
public enum PhotoLibraryVideoOutcome: Hashable, Sendable {
  case staged(StagedAttachmentFile)
  case tooLarge(fileName: String, byteCount: Int64)
  case unreadable
  case failed(message: String)
}

/// `Transferable` wrapper that imports a photo-library video as a temporary file on disk instead of
/// loading the entire video into RAM.
public struct PickedVideoTransfer: Transferable, Sendable {
  public let outcome: PhotoLibraryVideoOutcome

  public init(outcome: PhotoLibraryVideoOutcome) {
    self.outcome = outcome
  }

  public static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(importedContentType: .movie) { received in
      PickedVideoTransfer(
        outcome: PhotoLibraryAttachment.stageTransferredVideo(
          from: received.file,
          maxBytes: ByteStreams.maxUpload
        )
      )
    }
  }
}

/// Helpers for classifying photo-library items, normalizing video filenames/extensions, and safely
/// staging transferred video files on disk without loading oversized videos into RAM.
public enum PhotoLibraryAttachment {
  private static let tempExtensions: Set<String> = ["tmp", "temp", "part", "dat", "bin"]
  private static let fallbackVideoExtension = "mov"

  /// Whether `type` represents an image or Live Photo (which should stay on the image path).
  public static func isImageType(_ type: UTType) -> Bool {
    type.conforms(to: .image) || type.conforms(to: .livePhoto)
  }

  /// Whether `type` represents a video or movie container.
  public static func isVideoType(_ type: UTType) -> Bool {
    if type.conforms(to: .movie) || type.conforms(to: .video) {
      return true
    }
    if let ext = type.preferredFilenameExtension {
      return isVideoExtension(ext)
    }
    return false
  }

  /// Classifies a `PhotosPickerItem`'s `supportedContentTypes` into `.image` or `.video`.
  /// Images and Live Photos always stay on `.image`, even if paired with a movie representation.
  public static func mediaKind(for contentTypes: [UTType]) -> PhotoLibraryMediaKind {
    guard !contentTypes.isEmpty else { return .image }
    if contentTypes.contains(where: isImageType) {
      return .image
    }
    if contentTypes.contains(where: isVideoType) {
      return .video
    }
    return .image
  }

  /// Whether `ext` (without leading dot) is a recognized video file extension.
  public static func isVideoExtension(_ ext: String) -> Bool {
    let lower = ext.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !lower.isEmpty, isPlainExtension(lower) else { return false }
    if FilePath.mediaKind("file.\(lower)") == .video {
      return true
    }
    if let type = UTType(filenameExtension: lower) {
      return type.conforms(to: .movie) || type.conforms(to: .video)
    }
    return false
  }

  /// Whether `name` carries a recognized video extension.
  public static func isVideoFileName(_ name: String) -> Bool {
    isVideoExtension((name as NSString).pathExtension)
  }

  /// Best file extension for a video item from its `supportedContentTypes`, container header bytes,
  /// or default fallback (`mov`).
  public static func preferredVideoExtension(for contentTypes: [UTType], headerBytes: Data = Data()) -> String {
    for type in contentTypes where isVideoType(type) {
      if let ext = type.preferredFilenameExtension?.lowercased(), isPlainExtension(ext) {
        return ext
      }
    }
    if let sniffed = sniffVideoExtension(from: headerBytes) {
      return sniffed
    }
    return fallbackVideoExtension
  }

  /// Placeholder filename for a video before its exported filename is known.
  public static func defaultVideoFileName(baseName: String, contentTypes: [UTType]) -> String {
    let cleanBase = sanitizedBaseName(baseName) ?? "Video"
    return "\(cleanBase).\(preferredVideoExtension(for: contentTypes))"
  }

  /// Produces a safe, readable video filename with a valid video extension so the host preserves
  /// the extension and infers the right MIME type.
  public static func normalizedVideoFileName(
    sourceFileName: String,
    supportedContentTypes: [UTType],
    fallbackBaseName: String,
    headerBytes: Data = Data()
  ) -> String {
    let fallbackBase = sanitizedBaseName(fallbackBaseName) ?? "Video"
    let cleaned = sanitizedFileName(sourceFileName)

    guard let cleaned else {
      let ext = preferredVideoExtension(for: supportedContentTypes, headerBytes: headerBytes)
      return "\(fallbackBase).\(ext)"
    }

    let rawExt = (cleaned as NSString).pathExtension
    let rawBase = (cleaned as NSString).deletingPathExtension

    if isVideoExtension(rawExt) {
      if isSyntheticFileName(rawBase) {
        return "\(fallbackBase).\(rawExt.lowercased())"
      }
      return "\(rawBase).\(rawExt)"
    }

    let inferredExt = preferredVideoExtension(for: supportedContentTypes, headerBytes: headerBytes)
    if tempExtensions.contains(rawExt.lowercased()) {
      let base = isSyntheticFileName(rawBase) ? fallbackBase : rawBase
      return "\(base).\(inferredExt)"
    }

    let base = isSyntheticFileName(cleaned) ? fallbackBase : cleaned
    return "\(base).\(inferredExt)"
  }

  /// Pre-checks the size of `sourceURL` and reads bounded image bytes without loading oversized
  /// files into RAM.
  public static func readTransferredImage(
    from sourceURL: URL,
    maxBytes: Int = ByteStreams.maxUpload
  ) -> PhotoLibraryImageOutcome {
    let resolvedSource = sourceURL.resolvingSymlinksInPath()
    if let size = AttachmentFile.fileSize(at: resolvedSource) {
      if size > Int64(maxBytes) {
        return .tooLarge(byteCount: size)
      }
      if size == 0 {
        return .unreadable
      }
    }
    do {
      let bytes = try AttachmentFile.readBoundedBytes(at: resolvedSource, maxBytes: maxBytes)
      return bytes.isEmpty ? .unreadable : .data(bytes)
    } catch AttachmentFile.ReadFailure.tooLarge {
      return .tooLarge(byteCount: Int64(maxBytes) + 1)
    } catch {
      return .failed(message: error.localizedDescription)
    }
  }

  /// Pre-checks the size of `sourceURL` and copies it into an isolated staging directory under
  /// `temporaryRoot`. Oversized files fail immediately without copying or loading bytes into RAM.
  public static func stageTransferredVideo(
    from sourceURL: URL,
    maxBytes: Int = ByteStreams.maxUpload,
    temporaryRoot: URL = FileManager.default.temporaryDirectory
  ) -> PhotoLibraryVideoOutcome {
    let resolvedSource = sourceURL.resolvingSymlinksInPath()
    let sourceName = sourceURL.lastPathComponent

    if let size = AttachmentFile.fileSize(at: resolvedSource) {
      if size > Int64(maxBytes) {
        return .tooLarge(fileName: sourceName, byteCount: size)
      }
      if size == 0 {
        return .unreadable
      }
    }

    let fileManager = FileManager.default
    let directory = temporaryRoot.appending(
      path: "KettuPickedVideo-\(UUID().uuidString)",
      directoryHint: .isDirectory
    )

    do {
      try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
      let initialName = sanitizedFileName(sourceName) ?? "video"
      let destination = directory.appending(path: initialName, directoryHint: .notDirectory)
      try fileManager.copyItem(at: resolvedSource, to: destination)

      if let copiedSize = AttachmentFile.fileSize(at: destination) {
        if copiedSize > Int64(maxBytes) {
          try? fileManager.removeItem(at: directory)
          return .tooLarge(fileName: sourceName, byteCount: copiedSize)
        }
        if copiedSize == 0 {
          try? fileManager.removeItem(at: directory)
          return .unreadable
        }
      }

      return .staged(
        StagedAttachmentFile(
          url: destination,
          directory: directory,
          sourceFileName: sourceName
        )
      )
    } catch {
      try? fileManager.removeItem(at: directory)
      return .failed(message: error.localizedDescription)
    }
  }

  /// Applies `supportedContentTypes` and `fallbackBaseName` to a transfer outcome, renaming the
  /// staged file inside its unique staging directory when its filename needs normalization.
  public static func finalizeVideoTransfer(
    _ outcome: PhotoLibraryVideoOutcome,
    supportedContentTypes: [UTType],
    fallbackBaseName: String
  ) -> PhotoLibraryVideoOutcome {
    switch outcome {
    case .tooLarge(let fileName, let byteCount):
      let normalized = normalizedVideoFileName(
        sourceFileName: fileName,
        supportedContentTypes: supportedContentTypes,
        fallbackBaseName: fallbackBaseName
      )
      return .tooLarge(fileName: normalized, byteCount: byteCount)
    case .unreadable:
      return .unreadable
    case .failed(let message):
      return .failed(message: message)
    case .staged(let staged):
      let header = peekHeaderBytes(at: staged.url)
      let normalized = normalizedVideoFileName(
        sourceFileName: staged.sourceFileName,
        supportedContentTypes: supportedContentTypes,
        fallbackBaseName: fallbackBaseName,
        headerBytes: header
      )
      guard normalized != staged.url.lastPathComponent else {
        return .staged(staged)
      }
      let renamedURL = staged.directory.appending(path: normalized, directoryHint: .notDirectory)
      do {
        let fileManager = FileManager.default
        if normalized.lowercased() == staged.url.lastPathComponent.lowercased() {
          let intermediate = staged.directory.appending(path: "\(UUID().uuidString).tmp", directoryHint: .notDirectory)
          try fileManager.moveItem(at: staged.url, to: intermediate)
          try fileManager.moveItem(at: intermediate, to: renamedURL)
        } else {
          try fileManager.moveItem(at: staged.url, to: renamedURL)
        }
        return .staged(
          StagedAttachmentFile(
            url: renamedURL,
            directory: staged.directory,
            sourceFileName: normalized
          )
        )
      } catch {
        staged.cleanup()
        return .failed(message: error.localizedDescription)
      }
    }
  }

  /// Sniffs common video container signatures from the first 12 bytes of a file.
  static func sniffVideoExtension(from headerBytes: Data) -> String? {
    let bytes = [UInt8](headerBytes.prefix(12))
    if bytes.count >= 12,
      bytes[4] == 0x66, bytes[5] == 0x74, bytes[6] == 0x79, bytes[7] == 0x70
    {
      // ISO BMFF `ftyp` box: `qt  ` is QuickTime (.mov), other brands (isom/mp42/avc1/...) are MP4.
      if bytes[8] == 0x71, bytes[9] == 0x74, bytes[10] == 0x20, bytes[11] == 0x20 {
        return "mov"
      }
      return "mp4"
    }
    if bytes.count >= 4,
      bytes[0] == 0x1A, bytes[1] == 0x45, bytes[2] == 0xDF, bytes[3] == 0xA3
    {
      return "webm"
    }
    return nil
  }

  private static func peekHeaderBytes(at url: URL) -> Data {
    guard let handle = try? FileHandle(forReadingFrom: url) else { return Data() }
    defer { try? handle.close() }
    return (try? handle.read(upToCount: 12)) ?? Data()
  }

  private static func isPlainExtension(_ ext: String) -> Bool {
    guard !ext.isEmpty, ext.count <= 16 else { return false }
    return ext.unicodeScalars.allSatisfy { scalar in
      (scalar >= "a" && scalar <= "z") || (scalar >= "0" && scalar <= "9")
    }
  }

  private static func sanitizedFileName(_ raw: String) -> String? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty,
      trimmed != ".",
      trimmed != "..",
      !trimmed.contains("/"),
      !trimmed.contains("\\"),
      !trimmed.contains("\0")
    else { return nil }
    return trimmed
  }

  private static func sanitizedBaseName(_ raw: String) -> String? {
    guard let cleaned = sanitizedFileName(raw) else { return nil }
    return cleaned
  }

  private static func isSyntheticFileName(_ baseName: String) -> Bool {
    let trimmed = baseName.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty || trimmed == "." || trimmed == ".." {
      return true
    }
    let lowered = trimmed.lowercased()
    if lowered.hasPrefix("version="), lowered.contains("uuid=") {
      return true
    }
    if UUID(uuidString: trimmed) != nil {
      return true
    }
    return false
  }
}
