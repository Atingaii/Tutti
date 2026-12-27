import Foundation

/// Decides how tapping a sent or carried `Attachment` in a conversation should read and open it.
public enum AttachmentOpenPlan: Equatable, Sendable {
  /// A sent image kept in the session's blob store (`sessions.blob`), opened in `MediaViewer`.
  case imageBlob(sessionId: String, hash: String, name: String)
  /// A non-image file kept in the session's blob store (`sessions.blob`), opened in `SentAttachmentSheet`.
  case documentBlob(sessionId: String, hash: String, name: String, mimeType: String?)
  /// An image or video referenced by `uri` (`media.read`), opened in `MediaViewer`.
  case mediaURI(projectPath: String, path: String, kind: MediaKind)
  /// An audio clip referenced by `uri` (`media.read`), opened in the audio player drawer.
  case audioURI(projectPath: String, path: String)
  /// A file inside one of the session's project/worktree roots (`files.read`), opened in `FilePreview`.
  case projectFile(projectPath: String, relativePath: String, line: Int?)
  /// A user-attached file or folder outside the project root (`file.read` / folder browser), opened
  /// in `DeliveredFileSheet`.
  case hostFile(path: String, isFolder: Bool)
  /// Neither `blob` nor a safe local `uri` is present on the attachment.
  case unavailable(name: String)

  /// Resolves the open action for `attachment` inside `sessionId` with candidate `roots` (ordered
  /// by priority, e.g. `[worktreeFolder, projectPath]`).
  public static func resolve(
    _ attachment: Attachment,
    sessionId: String,
    roots: [String]
  ) -> AttachmentOpenPlan {
    if let blob = attachment.blob?.trimmingCharacters(in: .whitespacesAndNewlines), !blob.isEmpty {
      if attachment.type == "image" {
        return .imageBlob(sessionId: sessionId, hash: blob, name: attachment.name)
      }
      return .documentBlob(sessionId: sessionId, hash: blob, name: attachment.name, mimeType: attachment.mimeType)
    }

    guard let rawURI = attachment.uri?.trimmingCharacters(in: .whitespacesAndNewlines), !rawURI.isEmpty else {
      return .unavailable(name: attachment.name)
    }
    guard LocalFileLink.isLocalTarget(rawURI), !MediaReferences.containsGlob(rawURI) else {
      return .unavailable(name: attachment.name)
    }

    let decodedPath: String
    if MediaReferences.isFileURI(rawURI) {
      guard
        let parsed = URL(string: rawURI) ?? MediaReferences.encodeFileURI(rawURI).flatMap(URL.init(string:)),
        let local = MediaReferences.fileURLPath(parsed)
      else {
        return .unavailable(name: attachment.name)
      }
      decodedPath = local
    } else {
      decodedPath = rawURI.removingPercentEncoding ?? rawURI
    }
    guard !decodedPath.isEmpty, !decodedPath.hasPrefix("\\\\") else {
      return .unavailable(name: attachment.name)
    }

    let uniqueRoots = roots.filter { !$0.isEmpty }
    let isFolder = attachment.type == "folder" || decodedPath.hasSuffix("/") || decodedPath.hasSuffix("\\")
    if isFolder {
      if let folderPath = resolveFolderPath(decodedPath, roots: uniqueRoots) {
        return .hostFile(path: folderPath, isFolder: true)
      }
      return .unavailable(name: attachment.name)
    }

    guard let resolved = LocalFileLink.classify(rawURI, roots: uniqueRoots) else {
      return .unavailable(name: attachment.name)
    }
    switch resolved.action {
    case .media(let path, let kind):
      if let root = resolved.matchedRoot ?? uniqueRoots.first {
        return .mediaURI(projectPath: root, path: path, kind: kind)
      }
      if isExplicitHostPath(decodedPath) {
        return .hostFile(path: decodedPath, isFolder: false)
      }
      return .unavailable(name: attachment.name)
    case .audio(let path):
      if let root = resolved.matchedRoot ?? uniqueRoots.first {
        return .audioURI(projectPath: root, path: path)
      }
      if isExplicitHostPath(decodedPath) {
        return .hostFile(path: decodedPath, isFolder: false)
      }
      return .unavailable(name: attachment.name)
    case .projectFile(let relativePath, let line):
      if let root = resolved.matchedRoot ?? uniqueRoots.first {
        return .projectFile(projectPath: root, relativePath: relativePath, line: line)
      }
      return .unavailable(name: attachment.name)
    case .unreadable(let cleanPath, .outsideProject):
      if isExplicitHostPath(cleanPath) {
        return .hostFile(path: cleanPath, isFolder: false)
      }
      return .unavailable(name: attachment.name)
    case .unreadable(_, .traversal), .unreadable(_, .invalid):
      return .unavailable(name: attachment.name)
    }
  }

  private static func isExplicitHostPath(_ path: String) -> Bool {
    guard !path.hasPrefix("\\\\") else { return false }
    let segments = path.split(whereSeparator: { $0 == "/" || $0 == "\\" })
    guard !segments.contains("..") else { return false }
    return path.hasPrefix("/") || path.hasPrefix("~/") || path.hasPrefix("~\\") || MediaReferences.hasDrive(path)
  }

  private static func resolveFolderPath(_ rawPath: String, roots: [String]) -> String? {
    var trimmed = rawPath
    while trimmed.count > 1, trimmed.hasSuffix("/") || trimmed.hasSuffix("\\") {
      trimmed.removeLast()
    }
    if isExplicitHostPath(trimmed) {
      return trimmed
    }
    guard let root = roots.first else { return nil }
    let segments = trimmed.split(whereSeparator: { $0 == "/" || $0 == "\\" })
    guard !segments.contains("..") else { return nil }
    var resolved: [Substring] = []
    for segment in segments where !segment.isEmpty && segment != "." {
      resolved.append(segment)
    }
    guard !resolved.isEmpty else { return root }
    var cleanRoot = root
    while cleanRoot.count > 1, cleanRoot.hasSuffix("/") || cleanRoot.hasSuffix("\\") {
      cleanRoot.removeLast()
    }
    return cleanRoot + "/" + resolved.joined(separator: "/")
  }
}
