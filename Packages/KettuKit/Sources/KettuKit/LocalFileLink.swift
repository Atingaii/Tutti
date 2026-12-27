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

  /// Result of classifying a local file link against one or more candidate roots (e.g. a
  /// session's worktree folder and its main project folder).
  public struct ResolvedAction: Equatable, Sendable {
    public var action: Action
    /// The root against which `action` resolved (for `.projectFile`, `.media`, or `.audio`), if any.
    public var matchedRoot: String?

    public init(action: Action, matchedRoot: String?) {
      self.action = action
      self.matchedRoot = matchedRoot
    }
  }

  /// Wraps a raw local path or `file:` URI string into an absolute `kettu-file://open?target=...`
  /// URL, even when the string contains unencoded spaces or non-ASCII characters.
  public static func wrap(target raw: String) -> URL? {
    let trimmed = raw.trimmingCharacters(in: .whitespaces)
    guard isLocalTarget(trimmed) else { return nil }
    var components = URLComponents()
    components.scheme = scheme
    components.host = "open"
    components.queryItems = [URLQueryItem(name: "target", value: trimmed)]
    return components.url
  }

  /// Wraps a local link `URL` into an absolute `kettu-file://open?target=...` URL; returns `nil`
  /// for web URLs, mailto links, fragments, or other non-local schemes.
  public static func wrap(_ url: URL) -> URL? {
    if url.scheme?.lowercased() == scheme { return url }
    return wrap(target: url.relativeString)
  }

  /// Extracts a local file target from a sent-message `@` mention token (e.g. `@docs/spec.pdf` or
  /// `@README.md:12`), returning `nil` for non-file mentions (`@terminal:`, `@device:`, `@page:`,
  /// folder mentions ending in `/`, plain handles like `@alice`, or traversal paths).
  public static func fileMentionTarget(for token: String) -> String? {
    guard token.hasPrefix("@") else { return nil }
    guard !token.hasPrefix("@terminal:"), !token.hasPrefix("@device:"), !token.hasPrefix("@page:") else { return nil }
    let raw = String(token.dropFirst()).trimmingCharacters(in: .whitespaces)
    guard !raw.isEmpty, !raw.hasSuffix("/"), !raw.hasSuffix("\\"), isLocalTarget(raw) else { return nil }
    let (clean, _) = splitLineSuffix(raw)
    guard !clean.isEmpty, !MediaReferences.containsGlob(clean) else { return nil }
    if clean.split(whereSeparator: { $0 == "/" || $0 == "\\" }).contains("..") { return nil }
    let hasSeparator = clean.contains("/") || clean.contains("\\")
    if !hasSeparator {
      // Bare `@name` without `/` must have a non-empty stem and extension (e.g. `@README.md`), so
      // `@username` mentions stay plain non-tappable chips.
      guard let dot = clean.lastIndex(of: "."), dot > clean.startIndex,
        clean.index(after: dot) < clean.endIndex
      else { return nil }
    }
    return raw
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

  /// Classifies a local link target against one or more candidate roots in priority order (e.g.
  /// `[sessionWorktree, sessionProject]`), returning the first root that grants a project file,
  /// media, or audio action while preserving traversal and outside-project boundaries.
  public static func classify(
    _ rawTarget: String,
    roots: [String],
    relativeToFile: String? = nil
  ) -> ResolvedAction? {
    var uniqueRoots: [String] = []
    for root in roots where !root.isEmpty && !uniqueRoots.contains(root) {
      uniqueRoots.append(root)
    }
    guard !uniqueRoots.isEmpty else {
      return classify(rawTarget, projectPath: nil, relativeToFile: relativeToFile).map {
        ResolvedAction(action: $0, matchedRoot: nil)
      }
    }
    var fallback: Action?
    for root in uniqueRoots {
      guard let action = classify(rawTarget, projectPath: root, relativeToFile: relativeToFile) else {
        return nil
      }
      switch action {
      case .media, .audio, .projectFile:
        return ResolvedAction(action: action, matchedRoot: root)
      case .unreadable(_, let reason):
        if fallback == nil || reason != .outsideProject {
          fallback = action
        }
      }
    }
    return fallback.map { ResolvedAction(action: $0, matchedRoot: nil) }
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

  /// Strips `:line`, `:line:col`, `:line-end`, or `#Lline(-Lend)` suffixes from a local file path
  /// in strictly O(1) amortized backward scan without regex backtracking.
  public static func splitLineSuffix(_ path: String) -> (path: String, line: Int?) {
    guard !path.isEmpty else { return (path, nil) }
    let end = path.endIndex
    // Must end with an ASCII digit.
    let lastIdx = path.index(before: end)
    guard path[lastIdx].isASCII, path[lastIdx].isNumber else { return (path, nil) }

    // Walk backward across trailing digits.
    var d2Start = end
    while d2Start > path.startIndex {
      let prev = path.index(before: d2Start)
      if path[prev].isASCII && path[prev].isNumber {
        d2Start = prev
      } else {
        break
      }
    }
    guard d2Start > path.startIndex else { return (path, nil) }

    // Check for `#L\d+(?:-L?\d+)?` first, then `:\d+(?:(?::\d+)|(?:[-–]\d+))?`.
    let sepBeforeD2 = path.index(before: d2Start)
    let sepChar = path[sepBeforeD2]

    // Case A: `#L<n>` or `#L<n>-<m>` or `#L<n>-L<m>`.
    if sepChar == "L" && sepBeforeD2 > path.startIndex {
      let beforeL = path.index(before: sepBeforeD2)
      if path[beforeL] == "#" {
        let head = String(path[..<beforeL])
        guard !head.isEmpty else { return (path, nil) }
        let parsed = Int(path[d2Start..<end]).flatMap { $0 > 0 ? $0 : nil }
        return (head, parsed)
      }
      if path[beforeL] == "-", let matched = matchHashLRange(in: path, dashIndex: beforeL) {
        return matched
      }
    } else if sepChar == "-" {
      if let matched = matchHashLRange(in: path, dashIndex: sepBeforeD2) {
        return matched
      }
    }

    // Case B: `:<n>` or `:<n>:<col>` or `:<n>-<m>` or `:<n>–<m>`.
    if sepChar == ":" {
      // Check whether this is `:<line>:<col>` (there is a preceding `:<digits>`).
      if let outer = matchColonDigitsBefore(in: path, end: sepBeforeD2) {
        return outer
      }
      let head = String(path[..<sepBeforeD2])
      guard !head.isEmpty else { return (path, nil) }
      let parsed = Int(path[d2Start..<end]).flatMap { $0 > 0 ? $0 : nil }
      return (head, parsed)
    }
    if sepChar == "-" || sepChar == "–" {
      if let outer = matchColonDigitsBefore(in: path, end: sepBeforeD2) {
        return outer
      }
    }

    return (path, nil)
  }

  private static func matchHashLRange(in path: String, dashIndex: String.Index) -> (path: String, line: Int?)? {
    var d1Start = dashIndex
    while d1Start > path.startIndex {
      let prev = path.index(before: d1Start)
      if path[prev].isASCII && path[prev].isNumber {
        d1Start = prev
      } else {
        break
      }
    }
    guard d1Start < dashIndex, d1Start > path.startIndex else { return nil }
    let lIdx = path.index(before: d1Start)
    guard path[lIdx] == "L", lIdx > path.startIndex else { return nil }
    let hashIdx = path.index(before: lIdx)
    guard path[hashIdx] == "#" else { return nil }
    let head = String(path[..<hashIdx])
    guard !head.isEmpty else { return nil }
    let parsed = Int(path[d1Start..<dashIndex]).flatMap { $0 > 0 ? $0 : nil }
    return (head, parsed)
  }

  private static func matchColonDigitsBefore(in path: String, end: String.Index) -> (path: String, line: Int?)? {
    var d1Start = end
    while d1Start > path.startIndex {
      let prev = path.index(before: d1Start)
      if path[prev].isASCII && path[prev].isNumber {
        d1Start = prev
      } else {
        break
      }
    }
    guard d1Start < end, d1Start > path.startIndex else { return nil }
    let colonIdx = path.index(before: d1Start)
    guard path[colonIdx] == ":" else { return nil }
    let head = String(path[..<colonIdx])
    guard !head.isEmpty else { return nil }
    let parsed = Int(path[d1Start..<end]).flatMap { $0 > 0 ? $0 : nil }
    return (head, parsed)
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
      let normalizedPath = stripMacOSPrivatePrefix(path)
      let normalizedRoot = stripMacOSPrivatePrefix(root)
      if normalizedPath.hasPrefix(normalizedRoot + "/") || normalizedPath.hasPrefix(normalizedRoot + "\\") {
        return String(normalizedPath.dropFirst(normalizedRoot.count + 1))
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

  /// Normalizes macOS `/private/tmp`, `/private/var`, and `/private/etc` symlink prefixes so a
  /// resolved path matches its `/tmp`, `/var`, or `/etc` project root.
  private static func stripMacOSPrivatePrefix(_ path: String) -> String {
    for alias in ["/private/tmp", "/private/var", "/private/etc"] {
      if path == alias || path.hasPrefix(alias + "/") {
        return String(path.dropFirst("/private".count))
      }
    }
    return path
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
