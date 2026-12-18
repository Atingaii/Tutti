import Foundation

/// Classifies, wraps, and resolves local file-path links inside replies and Markdown previews so
/// taps open images/videos in the media viewer and project files in the file preview while keeping
/// host security boundaries intact.
public enum LocalFileLink {
  /// Internal absolute URL scheme used to wrap local links so UIKit's `UITextView` and SwiftUI's
  /// `Text` reliably treat relative paths, POSIX absolute paths, Windows paths, and `file:` URIs
  /// as tappable links without handing them to the system URL opener.
  public static let scheme = "kettu-file"

  public enum UnreadableReason: Equatable, Sendable {
    case outsideProject
    case traversal
    case invalid
  }

  public enum Action: Equatable, Sendable {
    /// Image or video opened in the media viewer via `media.read`.
    case media(path: String, kind: MediaKind)
    /// Audio file referenced by path via `media.read`.
    case audio(path: String)
    /// File inside the session's project opened in `FilePreview` via `files.read`.
    case projectFile(relativePath: String, line: Int?)
    /// Local path that cannot be opened directly as a project file.
    case unreadable(path: String, reason: UnreadableReason)
  }

  private static let lineSuffixRegex = try! NSRegularExpression(
    pattern: #"^(.*?)(?::(\d+)(?:(?::\d+)|(?:[-–]\d+))?|#L(\d+)(?:-L?\d+)?)$"#)

  /// Whether `url` represents a local file link (either already wrapped with `kettu-file:` or a
  /// raw local path / `file:` URI / Windows drive path).
  public static func isLocalURL(_ url: URL) -> Bool {
    if url.scheme?.lowercased() == scheme { return true }
    let raw = url.relativeString
    return isLocalTarget(raw)
  }

  /// Whether a raw Markdown link destination is a local path rather than a web URL, mailto link,
  /// fragment, or protocol-relative URL.
  public static func isLocalTarget(_ raw: String) -> Bool {
    let value = raw.trimmingCharacters(in: .whitespaces)
    guard !value.isEmpty, !value.hasPrefix("#"), !value.hasPrefix("//") else { return false }
    if MediaReferences.isFileURI(value) { return true }
    if MediaReferences.hasDrive(value) { return true }
    return !MediaReferences.hasScheme(value)
  }

  /// Wraps a local link `URL` into an absolute `kettu-file://open?target=...` URL; returns `nil`
  /// for web URLs, mailto links, fragments, or other non-local schemes.
  public static func wrap(_ url: URL) -> URL? {
    if url.scheme?.lowercased() == scheme { return url }
    let raw = url.relativeString
    guard isLocalTarget(raw) else { return nil }
    var components = URLComponents()
    components.scheme = scheme
    components.host = "open"
    components.queryItems = [URLQueryItem(name: "target", value: raw)]
    return components.url
  }

  /// Extracts the original target string from a wrapped `kettu-file:` URL, or returns the raw
  /// string of a direct local `URL` (`file:` or schemeless path); returns `nil` for web/external
  /// URLs.
  public static func unwrap(_ url: URL) -> String? {
    if url.scheme?.lowercased() == scheme {
      let target = URLComponents(url: url, resolvingAgainstBaseURL: false)?
        .queryItems?.first(where: { $0.name == "target" })?.value
      guard let target, !target.isEmpty else { return nil }
      return target
    }
    let raw = url.relativeString
    return isLocalTarget(raw) ? raw : nil
  }

  /// Human-readable path for copying to the clipboard from a link's context menu.
  public static func displayPath(for url: URL) -> String? {
    guard let raw = unwrap(url) else { return nil }
    if MediaReferences.isFileURI(raw),
      let parsed = URL(string: raw) ?? MediaReferences.encodeFileURI(raw).flatMap(URL.init(string:)),
      let path = MediaReferences.fileURLPath(parsed)
    {
      return path
    }
    return raw.removingPercentEncoding ?? raw
  }

  /// Classifies a local link target for routing on tap. Returns `nil` when `rawTarget` is not a
  /// local link (e.g., `https://...`, `mailto:...`, `#anchor`).
  public static func classify(
    _ rawTarget: String,
    projectPath: String?,
    relativeToFile: String? = nil
  ) -> Action? {
    let trimmed = rawTarget.trimmingCharacters(in: .whitespaces)
    guard isLocalTarget(trimmed) else { return nil }
    if MediaReferences.containsGlob(trimmed) {
      return .unreadable(path: trimmed, reason: .invalid)
    }

    // Parse `file:` URI first so host checks and fragment extraction are unambiguous.
    let decodedPath: String
    let fragment: String?
    let mediaRawPath: String
    if MediaReferences.isFileURI(trimmed) {
      guard let parsed = URL(string: trimmed) ?? MediaReferences.encodeFileURI(trimmed).flatMap(URL.init(string:)),
        let local = MediaReferences.fileURLPath(parsed)
      else {
        return .unreadable(path: trimmed, reason: .invalid)
      }
      // Reject Windows UNC paths inside file URIs (`\\server\share`).
      if local.hasPrefix("\\\\") { return .unreadable(path: local, reason: .invalid) }
      decodedPath = local
      fragment = parsed.fragment(percentEncoded: false)
      // Preserve clean `file:` URI (without `#...`) so host `media.read` matches raw thread text.
      if let hash = trimmed.firstIndex(of: "#") {
        mediaRawPath = String(trimmed[..<hash])
      } else {
        mediaRawPath = trimmed
      }
    } else {
      let decoded = trimmed.removingPercentEncoding ?? trimmed
      if decoded.hasPrefix("\\\\") { return .unreadable(path: decoded, reason: .invalid) }
      decodedPath = decoded
      fragment = nil
      mediaRawPath = decoded
    }

    let combined = fragment.map { "\(decodedPath)#\($0)" } ?? decodedPath
    let (cleanPath, line) = splitLineSuffix(combined)
    guard !cleanPath.isEmpty else { return .unreadable(path: trimmed, reason: .invalid) }
    if MediaReferences.containsGlob(cleanPath) {
      return .unreadable(path: cleanPath, reason: .invalid)
    }

    // Media files (images, videos, audio) route to `media.read`, which supports both project files
    // and out-of-project files explicitly named by the session's thread.
    if let kind = FilePath.mediaKind(cleanPath) {
      let mediaPath: String
      if let relativeToFile, let projectPath,
        !isAbsolute(cleanPath), !cleanPath.hasPrefix("~/"), !cleanPath.hasPrefix("~\\"),
        let resolved = resolveRelativeMedia(cleanPath, relativeToFile: relativeToFile, projectPath: projectPath)
      {
        mediaPath = resolved
      } else if MediaReferences.isFileURI(mediaRawPath) {
        mediaPath = mediaRawPath
      } else {
        mediaPath = cleanPath
      }
      switch kind {
      case .image, .video:
        return .media(path: mediaPath, kind: kind)
      case .audio:
        return .audio(path: mediaPath)
      case .document, .other:
        break
      }
    }

    // Non-media files open in `FilePreview` via `files.read`, which strictly requires a safe
    // project-relative path without traversal.
    guard let projectPath, !projectPath.isEmpty else {
      return .unreadable(path: cleanPath, reason: .outsideProject)
    }
    return resolveProjectFile(cleanPath, line: line, projectPath: projectPath, relativeToFile: relativeToFile)
  }

  /// Resolves a Markdown image path written inside a previewed Markdown file (`relativeToFile`,
  /// relative to `projectPath`) to a project-relative path with `/`, or `nil` if it escapes the
  /// project root or uses a non-local scheme.
  public static func resolveRelativeMedia(
    _ written: String,
    relativeToFile: String,
    projectPath: String
  ) -> String? {
    let trimmed = written.trimmingCharacters(in: .whitespaces)
    guard isLocalTarget(trimmed), !MediaReferences.containsGlob(trimmed) else { return nil }
    var value: String
    if MediaReferences.isFileURI(trimmed) {
      guard let parsed = URL(string: trimmed) ?? MediaReferences.encodeFileURI(trimmed).flatMap(URL.init(string:)),
        let local = MediaReferences.fileURLPath(parsed)
      else { return nil }
      value = local
    } else {
      value = trimmed.removingPercentEncoding ?? trimmed
      if value.count >= 4, value.first == "/", MediaReferences.hasDrive(String(value.dropFirst())) {
        value.removeFirst()
      }
    }
    if value.hasPrefix("~/") || value.hasPrefix("~\\") || value.hasPrefix("\\\\") { return nil }
    let segments: [Substring]
    if isAbsolute(value) {
      guard let inside = insideRoot(value, projectPath: projectPath) else { return nil }
      segments = inside.split(whereSeparator: { $0 == "/" || $0 == "\\" })
    } else {
      let baseFolder = FilePath.folder(relativeToFile)
      let baseSegments = baseFolder.isEmpty ? [] : baseFolder.split(separator: "/")
      segments = baseSegments + value.split(whereSeparator: { $0 == "/" || $0 == "\\" })
    }
    guard let normalized = normalizeSegments(segments) else { return nil }
    return normalized
  }

  /// Strips `:line`, `:line:col`, `:line-end`, or `#Lline(-Lend)` suffixes from a local file path.
  public static func splitLineSuffix(_ path: String) -> (path: String, line: Int?) {
    let ns = path as NSString
    let range = NSRange(location: 0, length: ns.length)
    guard let match = lineSuffixRegex.firstMatch(in: path, range: range) else { return (path, nil) }
    let head = ns.substring(with: match.range(at: 1))
    guard !head.isEmpty else { return (path, nil) }
    let lineText: String? =
      if match.range(at: 2).location != NSNotFound {
        ns.substring(with: match.range(at: 2))
      } else if match.range(at: 3).location != NSNotFound {
        ns.substring(with: match.range(at: 3))
      } else {
        nil
      }
    let parsedLine = lineText.flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil }
    return (head, parsedLine)
  }

  // MARK: - Private helpers

  private static func resolveProjectFile(
    _ cleanPath: String,
    line: Int?,
    projectPath: String,
    relativeToFile: String?
  ) -> Action {
    var value = cleanPath
    if value.count >= 4, value.first == "/", MediaReferences.hasDrive(String(value.dropFirst())) {
      value.removeFirst()
    }
    if value.hasPrefix("~/") || value.hasPrefix("~\\") {
      return .unreadable(path: value, reason: .outsideProject)
    }
    if value.hasSuffix("/") || value.hasSuffix("\\") {
      return .unreadable(path: value, reason: .invalid)
    }

    if isAbsolute(value) {
      guard let inside = insideRoot(value, projectPath: projectPath) else {
        return .unreadable(path: value, reason: .outsideProject)
      }
      let segments = inside.split(whereSeparator: { $0 == "/" || $0 == "\\" })
      guard let normalized = normalizeSegments(segments) else {
        return .unreadable(path: value, reason: .traversal)
      }
      return .projectFile(relativePath: normalized, line: line)
    }

    let rawSegments = value.split(whereSeparator: { $0 == "/" || $0 == "\\" })
    let baseSegments: [Substring]
    if let relativeToFile {
      let baseFolder = FilePath.folder(relativeToFile)
      baseSegments = baseFolder.isEmpty ? [] : baseFolder.split(separator: "/")
    } else {
      baseSegments = []
    }
    guard let normalized = normalizeSegments(baseSegments + rawSegments) else {
      return .unreadable(path: value, reason: .traversal)
    }
    return .projectFile(relativePath: normalized, line: line)
  }

  private static func isAbsolute(_ path: String) -> Bool {
    path.hasPrefix("/") || path.hasPrefix("\\") || MediaReferences.hasDrive(path)
  }

  private static func insideRoot(_ path: String, projectPath: String) -> String? {
    var root = projectPath
    while root.count > 1, root.hasSuffix("/") || root.hasSuffix("\\") { root.removeLast() }
    if !MediaReferences.hasDrive(root) && !root.hasPrefix("\\\\") {
      if path.hasPrefix(root + "/") || path.hasPrefix(root + "\\") {
        return String(path.dropFirst(root.count + 1))
      }
      return nil
    }
    let prefix = root.replacingOccurrences(of: "\\", with: "/") + "/"
    let slashed = path.replacingOccurrences(of: "\\", with: "/")
    guard slashed.count > prefix.count,
      slashed.prefix(prefix.count).lowercased() == prefix.lowercased()
    else { return nil }
    return String(slashed.dropFirst(prefix.count))
  }

  private static func normalizeSegments(_ segments: [Substring]) -> String? {
    var resolved: [Substring] = []
    for segment in segments {
      if segment.isEmpty || segment == "." { continue }
      if segment == ".." {
        guard !resolved.isEmpty else { return nil }
        resolved.removeLast()
      } else {
        resolved.append(segment)
      }
    }
    guard !resolved.isEmpty else { return nil }
    return resolved.joined(separator: "/")
  }
}
