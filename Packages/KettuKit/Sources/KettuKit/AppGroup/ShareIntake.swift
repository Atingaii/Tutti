import Foundation

/// Shared limits for the iOS Share Extension so images and files enforce the exact same count
/// and byte caps before copying.
public enum ShareIntakeLimit {
  public static let maxAttachments = AttachmentLimits.count
  public static let maxFileBytes = ByteStreams.maxUpload
}

/// Outcome of staging one shared file or image into the Share Extension's temporary folder.
public enum ShareIntakeStageResult: Equatable, Sendable {
  case staged(URL)
  case tooLarge(name: String)
}

/// Pre-checked file staging for the Share Extension.
public enum ShareIntake {
  /// Checks the source file size before creating a staging folder or copying bytes. If the size is
  /// unknown before copying (for example from a virtual file provider), re-checks the staged copy
  /// and deletes it immediately when oversized.
  public static func stageFile(
    from sourceURL: URL,
    into folder: URL,
    maxBytes: Int = ShareIntakeLimit.maxFileBytes
  ) throws -> ShareIntakeStageResult {
    let limit = max(0, maxBytes)
    let name = displayName(for: sourceURL)
    let resolved = sourceURL.resolvingSymlinksInPath()
    if let size = AttachmentFile.fileSize(at: resolved), size > Int64(limit) {
      return .tooLarge(name: name)
    }

    let manager = FileManager.default
    // One folder per item so two files with the same name keep their names.
    let place = folder.appending(path: UUID().uuidString)
    try manager.createDirectory(at: place, withIntermediateDirectories: true)
    let copy = place.appending(path: name)
    do {
      try manager.copyItem(at: sourceURL, to: copy)
      if let copiedSize = AttachmentFile.fileSize(at: copy), copiedSize > Int64(limit) {
        try? manager.removeItem(at: place)
        return .tooLarge(name: name)
      }
      return .staged(copy)
    } catch {
      try? manager.removeItem(at: place)
      throw error
    }
  }

  /// Safe display/copy name for a shared file URL.
  public static func displayName(for url: URL) -> String {
    let raw = url.lastPathComponent
    return raw.isEmpty ? "File" : raw
  }
}

/// Tracks accepted attachments and skipped items (oversized or over the attachment count cap)
/// across both images and files in the Share Extension.
public struct ShareIntakeTracker: Equatable, Sendable {
  public let maxAttachments: Int
  public private(set) var attachedCount = 0
  public private(set) var tooLargeNames: [String] = []
  public private(set) var skippedForLimitCount = 0

  public init(maxAttachments: Int = ShareIntakeLimit.maxAttachments) {
    self.maxAttachments = max(0, maxAttachments)
  }

  public var hasAttachmentRoom: Bool { attachedCount < maxAttachments }

  /// Reserves capacity before loading a file/image provider. Returns `false` and counts the item
  /// as skipped when the attachment cap is already reached so no file is loaded or copied.
  public mutating func reserveSlotOrSkipOverLimit() -> Bool {
    guard hasAttachmentRoom else {
      skippedForLimitCount += 1
      return false
    }
    return true
  }

  public mutating func recordAttached() {
    attachedCount += 1
  }

  public mutating func recordTooLarge(name: String) {
    tooLargeNames.append(name)
  }
}
