import KettuKit
import SwiftUI
import UniformTypeIdentifiers

/// A file's uncommitted change as git's letter after its name, in the change's color.
struct ChangeLetter: View {
  let status: ChangeStatus

  var body: some View {
    Text(verbatim: status.letter)
      .font(.system(size: 12, weight: .semibold, design: .monospaced))
      .foregroundStyle(status.treeColor)
      .frame(minWidth: 14)
      .accessibilityLabel(status.label)
  }
}

extension ChangeStatus {
  var letter: String {
    switch self {
    case .added: "A"
    case .untracked: "U"
    case .modified: "M"
    case .renamed: "R"
    case .copied: "C"
    case .typechange: "T"
    case .deleted: "D"
    case .conflicted: "!"
    case .other: "?"
    }
  }

  /// A change's color in the tree and in Changes: modified amber, new green, removed red.
  var treeColor: Color {
    switch self {
    case .added, .untracked, .copied: Palette.ok
    case .deleted, .conflicted: Palette.dangerStrong
    case .modified, .renamed, .typechange, .other: Palette.warning
    }
  }

  var label: String {
    switch self {
    case .added: String(localized: "Added")
    case .untracked: String(localized: "Untracked")
    case .modified: String(localized: "Modified")
    case .renamed: String(localized: "Renamed")
    case .copied: String(localized: "Copied")
    case .typechange: String(localized: "Type changed")
    case .deleted: String(localized: "Deleted")
    case .conflicted: String(localized: "Conflicted")
    case .other: String(localized: "Changed")
    }
  }
}

/// A file's one-color mark in the panel's tree, by its kind.
struct TreeMark: View {
  let name: String
  var ignored = false

  var body: some View {
    Image(icon: Self.icon(name))
      .font(Typography.icon(18))
      .foregroundStyle(ignored ? Palette.faint : Palette.iconInk)
      .frame(width: Typography.iconSpace(20))
      .accessibilityHidden(true)
  }

  static func icon(_ name: String) -> ImageResource {
    let lower = name.lowercased()
    if lower.hasPrefix(".") && lower.hasSuffix("ignore") { return .eyeOff }
    switch lower.split(separator: ".").last.map(String.init) ?? "" {
    case "ts", "tsx", "mts", "cts": return .typescript
    case "md", "mdx", "markdown", "txt", "rst": return .note
    case "sh", "bash", "zsh", "fish": return .terminal
    case "png", "jpg", "jpeg", "gif", "webp", "heic", "svg": return .image
    case "mp4", "mov", "m4v", "webm": return .video
    case "yaml", "yml", "toml": return .settings
    case "json", "jsonc", "js", "jsx", "mjs", "cjs", "swift", "py", "go", "rs", "html", "htm", "css", "scss", "xml",
      "plist", "c", "h", "cpp", "java", "kt", "rb":
      return .code
    default: return .file
    }
  }
}

/// A project or host file read from the host only when the share sheet asks for it.
/// Prefers `file.read` (works for arbitrary binary, PDF, Office, media and large files), falling
/// back to `files.read` / `media.read` for older hosts.
struct HostFileExport: Transferable {
  let client: HostClient
  let projectPath: String?
  let path: String

  private static let legacyMediaLimit = 128 * 1024 * 1024

  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(exportedContentType: .data) { file in
      if let downloaded = try? await file.client.downloadFileToTemp(
        path: file.path, projectPath: file.projectPath)
      {
        return SentTransferredFile(downloaded.url)
      }
      let data = try await file.readLegacy()
      let folder = FileManager.default.temporaryDirectory.appending(
        path: UUID().uuidString, directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let url = folder.appending(path: FilePath.name(file.path))
      try data.write(to: url)
      return SentTransferredFile(url)
    }
  }

  private func readLegacy() async throws -> Data {
    guard let projectPath else {
      throw HostRequestError(
        code: "unsupported", message: String(localized: "Update Tutti on the host to download this file."))
    }
    switch try await client.readFile(projectPath, path: path) {
    case .text(_, _, let text, _, _):
      return Data(text.utf8)
    case .media(_, let media) where media.size <= Self.legacyMediaLimit:
      let reader = MediaRangeReader(client: client, projectPath: projectPath, path: path)
      var data = Data()
      while data.count < media.size {
        guard
          case .granted(_, _, let length, let bytes) = try await reader.read(
            offset: data.count, length: 4 * 1024 * 1024),
          length > 0
        else { break }
        data.append(bytes)
      }
      return data
    default:
      throw HostRequestError(
        code: "unsupported", message: String(localized: "This file can't be shared from the phone."))
    }
  }
}

/// Streams a remote folder (or path list) from the host as a live ZIP archive via `file.archive`.
struct HostFolderArchiveExport: Transferable {
  let client: HostClient
  let projectPath: String?
  let paths: [String]
  let archiveName: String?

  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(exportedContentType: .zip) { archive in SentTransferredFile(try await archive.file()) }
  }

  /// Packs the folder on the host and saves the archive in a temporary folder of its own.
  func file() async throws -> URL {
    let result = try await client.archiveFiles(paths: paths, projectPath: projectPath, archiveName: archiveName)
    guard case .granted(let archiveName, _, _, let bytes) = result else {
      throw HostRequestError(
        code: "unavailable", message: String(localized: "Couldn't archive this folder on the host."))
    }
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "kettu-zip-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let leaf = (archiveName as NSString).lastPathComponent
    let baseName =
      (!leaf.isEmpty && leaf != "." && leaf != ".." && leaf != "/" && leaf.lowercased() != ".zip")
      ? leaf : "archive.zip"
    let safeName = baseName.lowercased().hasSuffix(".zip") ? baseName : "\(baseName).zip"
    let url = folder.appending(path: safeName)
    try bytes.write(to: url)
    return url
  }
}
