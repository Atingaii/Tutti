import Foundation

/// Per-flow byte caps for files picked from the device before loading bytes into memory.
public enum PickedFileLimits {
  /// Bot space uploads travel as host binary payloads (`ByteStreams.maxUpload`).
  public static let botSpaceBytes = ByteStreams.maxUpload
  /// Workflow YAML imports match the host workflow file size cap (256 KiB).
  public static let workflowBytes = 256 * 1024
  /// SSH private key files are plain-text key blocks (PEM/OpenSSH); 64 KiB covers any valid key.
  public static let sshPrivateKeyBytes = 64 * 1024

  /// Theme `.zip` packages allow up to `KettuThemeConstants.maxPackageBytes`; `.json` manifests
  /// allow up to `KettuThemeConstants.maxBytes`.
  public static func themeBytes(forFileName fileName: String) -> Int {
    let ext = (fileName as NSString).pathExtension.lowercased()
    return ext == "zip" ? KettuThemeConstants.maxPackageBytes : KettuThemeConstants.maxBytes
  }
}

/// Failures returned by `PickedFileReader.readUTF8Text(at:maxBytes:)`.
public enum PickedTextFailure: Error, Hashable, Sendable {
  case tooLarge(maxBytes: Int)
  case notUTF8
}

/// Bounded file readers for user-picked files, enforcing size caps before allocating memory.
public enum PickedFileReader {
  /// Reads up to `maxBytes` from `url`, throwing `AttachmentFile.ReadFailure.tooLarge` if larger.
  public static func readBytes(at url: URL, maxBytes: Int) throws -> Data {
    try AttachmentFile.readBoundedBytes(at: url, maxBytes: maxBytes)
  }

  /// Reads up to `maxBytes` from `url` and validates UTF-8 text without NUL bytes.
  public static func readUTF8Text(at url: URL, maxBytes: Int) throws -> String {
    let data: Data
    do {
      data = try AttachmentFile.readBoundedBytes(at: url, maxBytes: maxBytes)
    } catch AttachmentFile.ReadFailure.tooLarge {
      throw PickedTextFailure.tooLarge(maxBytes: maxBytes)
    }
    guard !data.contains(0), let text = String(data: data, encoding: .utf8) else {
      throw PickedTextFailure.notUTF8
    }
    return text
  }
}
