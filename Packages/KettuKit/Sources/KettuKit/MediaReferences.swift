import Foundation

// The media files a conversation names, as the desktop finds them: a reply's Markdown images and
// the inline code and links that name a media file, and the files a tool call names.

extension FilePath {
  /// The kind a file's name nominates it as, or nil when it names no media; its first bytes decide.
  public static func mediaKind(_ path: String) -> MediaKind? {
    let name = name(path.replacingOccurrences(of: "\\", with: "/"))
    let dot = name.lastIndex(of: ".").map { name[name.index(after: $0)...].lowercased() } ?? ""
    if ["png", "jpg", "jpeg", "gif", "webp", "avif", "bmp", "ico", "svg"].contains(dot) { return .image }
    if ["mp4", "m4v", "webm", "mov", "mkv"].contains(dot) { return .video }
    if ["mp3", "wav", "m4a", "aac", "ogg", "oga", "opus", "flac", "weba"].contains(dot) { return .audio }
    return nil
  }
}

/// A media file referenced by a reply or tool call, together with how it was referenced.
public struct MediaReference: Hashable, Sendable {
  /// Where the reference came from: an explicit Markdown image (`![alt](src)`), inline code or a
  /// link inside prose/tables, or a tool call's diff/location.
  public enum Origin: Hashable, Sendable {
    case image
    case text
    case tool
  }

  public var path: String
  public var origin: Origin

  public init(path: String, origin: Origin) {
    self.path = path
    self.origin = origin
  }
}

public enum MediaReferences {
  private static let schemePattern = #"^[a-zA-Z][a-zA-Z\d+.-]*:"#
  private static let drivePattern = #"^[a-zA-Z]:[\\/]"#
  private static let pathStartPattern = #"^(?:/(?!/)|~[\\/]|\.{1,2}[\\/]|[a-zA-Z]:[\\/]|[fF][iI][lL][eE]:)"#
  private static let fencePattern = #"^ {0,3}(`{3,}|~{3,})"#
  private static let indentedPattern = #"^(?: {4}|\t)"#
  /// Matches Markdown images and links whose unbracketed destination contains whitespace and looks
  /// like a local path (explicit path prefix, `file:` URI, or relative file path with extension).
  private static let spacedDestinationRegex = try! NSRegularExpression(
    pattern: #"(!?\[[^\]\n]*\])\(([^()<>\n]+)\)"#)
  private static let escapableInAngleRegex = try! NSRegularExpression(
    pattern: #"\\(?=[!-/:-@\[-`{-~])"#)
  private static let globCharacters = CharacterSet(charactersIn: "*?")
  private static let relativeFileWithExtensionPattern =
    #"^[^\s#:][^()<>\n]*\.[a-zA-Z\d]{1,10}(?::\d+(?:(?::\d+)|(?:[-–]\d+))?|#L\d+(?:-L?\d+)?)?$"#

  /// Wraps unbracketed local image and file-link destinations that contain whitespace in `<...>`,
  /// the CommonMark syntax Foundation's Markdown parser accepts. Fenced code blocks, indented code
  /// lines, and inline code spans are left untouched.
  public static func prepareMarkdown(_ markdown: String) -> String {
    guard markdown.contains("](") else { return markdown }
    var out = ""
    var prose = ""
    var fence: String?
    let lines = splitPreservingLineEndings(markdown)
    for line in lines {
      if let open = fence {
        out += line
        if closesFence(line, opening: open) { fence = nil }
        continue
      }
      if let open = openingFence(line) {
        out += wrapOutsideCodeSpans(prose) + line
        prose = ""
        fence = open
        continue
      }
      if isIndentedCode(line) {
        out += wrapOutsideCodeSpans(prose) + line
        prose = ""
        continue
      }
      prose += line
    }
    return out + wrapOutsideCodeSpans(prose)
  }

  /// A file reference's text when it names a media file: a path relative to the session's folder,
  /// absolute, `~/` or a `file:` URI, ending in a media file's extension. Text with a space counts
  /// only from an explicit path start, so a command such as `ffmpeg -i a.mp4` stays text. Glob
  /// patterns such as `qa-*.jpg` are ignored.
  public static func path(_ text: String) -> String? {
    let value = text.trimmingCharacters(in: .whitespaces)
    guard isLocalPath(value), !containsGlob(value) else { return nil }
    let inspected = pathForExtensionCheck(value)
    guard let inspected, FilePath.mediaKind(inspected) != nil else { return nil }
    return value
  }

  /// A folder reference written in inline code, ending in `/` or `\`, used to qualify bare media
  /// filenames mentioned later in the same block (e.g., `` `/tmp/shots/`: `a.png` ``).
  public static func folder(_ text: String) -> String? {
    let value = text.trimmingCharacters(in: .whitespaces)
    guard value.count >= 2, value.hasSuffix("/") || value.hasSuffix("\\"), !isFileURI(value),
      !containsGlob(value), isLocalPath(value)
    else { return nil }
    return value
  }

  /// Whether `path` is a bare filename with no directory separator and not a `file:` URI.
  public static func isBareName(_ path: String) -> Bool {
    !path.contains("/") && !path.contains("\\") && !isFileURI(path)
  }

  /// Whether `path` is a single segment directly under root such as `/icon.png`.
  public static func isRootFile(_ path: String) -> Bool {
    guard path.hasPrefix("/") else { return false }
    let rest = path.dropFirst()
    return !rest.isEmpty && !rest.contains("/") && !rest.contains("\\")
  }

  /// Whether `path` is a bare filename or root-level `/name` that may be an example rather than a
  /// concrete file path.
  public static func isBareOrRootFile(_ path: String) -> Bool {
    isBareName(path) || isRootFile(path)
  }

  /// Whether a `not_found` or `not_media` failure for `path` should be hidden silently instead of
  /// showing an error card, matching the desktop's rules.
  public static func shouldHideFailure(origin: MediaReference.Origin, path: String) -> Bool {
    switch origin {
    case .image: return false
    case .text: return true
    case .tool: return isBareOrRootFile(path)
    }
  }

  /// Ordered, deduplicated path candidates to send to `media.read` for a referenced `path`.
  ///
  /// The host authorizes files outside the project by checking whether the thread's raw Markdown
  /// mentions the requested path string. Because Foundation's Markdown parser percent-encodes
  /// non-ASCII characters (and spaces inside `<...>`) while agents may have written either raw
  /// UTF-8 or percent-encoded paths/`file:` URIs, trying both representations ensures authorization
  /// succeeds without relaxing host security checks.
  public static func readCandidates(for path: String) -> [String] {
    var result: [String] = []
    func appendUnique(_ candidate: String?) {
      guard let candidate, !candidate.isEmpty, !result.contains(candidate) else { return }
      result.append(candidate)
    }
    appendUnique(path)
    if isFileURI(path) {
      if let url = parseFileURL(path) {
        let local = fileURLPath(url)
        appendUnique(local)
      }
      if path.contains("%"), let decoded = path.removingPercentEncoding,
        !decoded.contains("#"), !decoded.contains("?")
      {
        appendUnique(decoded)
      } else if !path.contains("%"), let encoded = encodeFileURI(path) {
        appendUnique(encoded)
      }
    } else {
      if path.contains("%") {
        appendUnique(path.removingPercentEncoding)
      } else if let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
        encoded != path
      {
        appendUnique(encoded)
      }
    }
    return result
  }

  /// 提取媒体路径面向用户展示的文件名，兼容未百分号编码的 `file:` URI 与 Windows 反斜杠路径。
  public static func displayName(for path: String) -> String {
    let normalized: String
    if isFileURI(path), let url = parseFileURL(path), let local = fileURLPath(url) {
      normalized = local
    } else {
      normalized = path.removingPercentEncoding ?? path
    }
    return FilePath.name(normalized.replacingOccurrences(of: "\\", with: "/"))
  }

  /// The media references a reply names, in order and each once: explicit Markdown images first-class
  /// with `.image`, and inline code and links to local paths with `.text` (tables included).
  public static func references(inMarkdown markdown: String) -> [MediaReference] {
    let prepared = prepareMarkdown(markdown)
    let options = AttributedString.MarkdownParsingOptions(
      interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
    guard let parsed = try? AttributedString(markdown: prepared, options: options) else { return [] }
    return references(inText: parsed)
  }

  /// The media references a parsed text names; a code block names none. If the same file appears
  /// both as an explicit Markdown image and as a text/link reference, its origin is `.image`.
  public static func references(inText parsed: AttributedString) -> [MediaReference] {
    var found: [MediaReference] = []
    var folder: String?
    var currentBlock: PresentationIntent?

    func add(_ path: String?, origin: MediaReference.Origin) {
      guard let path else { return }
      let key = sameFile(path)
      if let existing = found.firstIndex(where: { sameFile($0.path) == key }) {
        if origin == .image && found[existing].origin != .image {
          found[existing] = MediaReference(path: path, origin: .image)
        }
        return
      }
      found.append(MediaReference(path: path, origin: origin))
    }

    for run in parsed.runs {
      // 块级元素切换时重置行内文件夹前缀，确保目录前缀仅在当前块内生效，避免跨段落错拼。
      if run.presentationIntent != currentBlock {
        currentBlock = run.presentationIntent
        folder = nil
      }
      let inCodeBlock = run.presentationIntent?.components.contains {
        if case .codeBlock = $0.kind { true } else { false }
      }
      if inCodeBlock == true { continue }
      if let image = run.imageURL {
        // An image's source is a path whatever its spaces, as the desktop takes it.
        if let target = localTarget(image, allowSpaces: true), !containsGlob(target),
          let check = pathForExtensionCheck(target), FilePath.mediaKind(check) != nil
        {
          add(target, origin: .image)
        }
      } else if run.inlinePresentationIntent?.contains(.code) == true {
        let code = String(parsed[run.range].characters)
        if let dir = self.folder(code) {
          folder = dir
          continue
        }
        if let media = path(code) {
          let qualified = folder != nil && isBareName(media) ? folder! + media : media
          add(qualified, origin: .text)
        }
      } else if let link = run.link {
        if let target = localTarget(link, allowSpaces: true), !containsGlob(target),
          let check = pathForExtensionCheck(target), FilePath.mediaKind(check) != nil
        {
          add(target, origin: .text)
        }
      }
    }
    return found
  }

  /// The media references across a sequence of parsed texts (such as table cells), deduplicated
  /// while keeping `.image` precedence.
  public static func references(inTexts texts: [AttributedString]) -> [MediaReference] {
    var found: [MediaReference] = []
    for text in texts {
      for reference in references(inText: text) {
        let key = sameFile(reference.path)
        if let existing = found.firstIndex(where: { sameFile($0.path) == key }) {
          if reference.origin == .image && found[existing].origin != .image {
            found[existing] = reference
          }
        } else {
          found.append(reference)
        }
      }
    }
    return found
  }

  /// The media files a reply names, in order and each once: its Markdown images of a local media
  /// file, and the inline code and links to local paths that name one.
  public static func inMarkdown(_ markdown: String) -> [String] {
    references(inMarkdown: markdown).map(\.path)
  }

  /// The media files a parsed text names, as `inMarkdown` finds them; a code block names none.
  public static func inText(_ parsed: AttributedString) -> [String] {
    references(inText: parsed).map(\.path)
  }

  /// The media files a tool call names: its diffs' paths, then its locations, each once. Its
  /// command and output are full of paths, so they are not read; a call whose content carries a
  /// picture shows that alone, and what a deletion names is gone.
  public static func inTool(_ tool: ToolEntry) -> [String] {
    if tool.toolKind == .delete { return [] }
    if tool.content.contains(where: { if case .ref(.image) = $0 { true } else { false } }) { return [] }
    var paths: [String] = []
    for content in tool.content {
      switch content {
      case .diff(let diff): paths.append(diff.path)
      case .digest(let digest) where digest.of == .diff: if let path = digest.path { paths.append(path) }
      default: continue
      }
    }
    paths += tool.locations.map(\.path)
    var seen = Set<String>()
    return paths.filter { !containsGlob($0) && FilePath.mediaKind($0) != nil && seen.insert(sameFile($0)).inserted }
  }

  /// A path as written, the same for two ways a message writes one file.
  public static func sameFile(_ path: String) -> String {
    var file = path
    if isFileURI(file), let url = parseFileURL(file), let local = fileURLPath(url) {
      file = local
    } else if file.contains("%"), let decoded = file.removingPercentEncoding {
      file = decoded
    }
    file = file.replacingOccurrences(of: "\\", with: "/")
    while file.hasPrefix("./") { file.removeFirst(2) }
    return file
  }

  /// 将路径相对于会话项目目录进一步归一化，使同一文件的绝对路径、`file:` URI 与项目相对路径映射为同一去重键。
  public static func sameFile(_ path: String, in projectPath: String?) -> String {
    let normalized = sameFile(path)
    guard var root = projectPath?.replacingOccurrences(of: "\\", with: "/"), !root.isEmpty else {
      return normalized
    }
    while root.count > 1, root.hasSuffix("/") { root.removeLast() }
    let prefix = root == "/" ? "/" : root + "/"
    if hasDrive(root) || root.hasPrefix("//") {
      if normalized.count > prefix.count,
        normalized.prefix(prefix.count).lowercased() == prefix.lowercased()
      {
        return String(normalized.dropFirst(prefix.count))
      }
    } else if normalized.hasPrefix(prefix), normalized.count > prefix.count {
      return String(normalized.dropFirst(prefix.count))
    }
    return normalized
  }

  private static func parseFileURL(_ text: String) -> URL? {
    URL(string: text) ?? encodeFileURI(text).flatMap(URL.init(string:))
  }

  // MARK: - Internal helpers

  /// A link or image URL's target when it names a local path, preserving valid `file:` URI
  /// encoding and decoding percent-encoded local paths while rejecting non-local hosts/schemes.
  static func localTarget(_ url: URL, allowSpaces: Bool) -> String? {
    if let unwrapped = LocalFileLink.unwrap(url) {
      return normalizedLocalTarget(unwrapped, allowSpaces: allowSpaces)
    }
    let text = url.relativeString
    return normalizedLocalTarget(text, allowSpaces: allowSpaces)
  }

  static func normalizedLocalTarget(_ text: String, allowSpaces: Bool) -> String? {
    guard !text.isEmpty, !text.hasPrefix("#"), !text.hasPrefix("//") else { return nil }
    if isFileURI(text) {
      guard let parsed = URL(string: text) ?? encodeFileURI(text).flatMap(URL.init(string:)) else { return nil }
      let host = parsed.host(percentEncoded: false) ?? ""
      guard host.isEmpty || host.lowercased() == "localhost" else { return nil }
      // Strip URL fragment (such as `#L12`) from media `file:` URIs while preserving encoding.
      var cleaned = text
      if let hash = cleaned.firstIndex(of: "#") { cleaned = String(cleaned[..<hash]) }
      return cleaned.isEmpty ? nil : cleaned
    }
    guard !hasScheme(text) || hasDrive(text) else { return nil }
    let decoded = text.removingPercentEncoding ?? text
    let stripped = stripLineSuffix(decoded)
    guard !stripped.isEmpty, !stripped.contains("\n") else { return nil }
    if !allowSpaces && stripped.contains(where: \.isWhitespace) && !hasPathStart(stripped) { return nil }
    return stripped
  }

  static func isFileURI(_ text: String) -> Bool {
    text.lowercased().hasPrefix("file:")
  }

  static func hasScheme(_ text: String) -> Bool {
    text.range(of: schemePattern, options: .regularExpression) != nil
  }

  static func hasDrive(_ text: String) -> Bool {
    text.range(of: drivePattern, options: .regularExpression) != nil
  }

  static func hasPathStart(_ text: String) -> Bool {
    text.range(of: pathStartPattern, options: .regularExpression) != nil
  }

  static func containsGlob(_ text: String) -> Bool {
    text.rangeOfCharacter(from: globCharacters) != nil
  }

  static func fileURLPath(_ url: URL) -> String? {
    guard url.scheme?.lowercased() == "file" else { return nil }
    let host = url.host(percentEncoded: false) ?? ""
    guard host.isEmpty || host.lowercased() == "localhost" else { return nil }
    var path = url.path(percentEncoded: false)
    guard !path.isEmpty else { return nil }
    // `/C:/path` -> `C:/path` for Windows host paths.
    if path.count >= 4, path.first == "/", hasDrive(String(path.dropFirst())) {
      path.removeFirst()
    }
    return path
  }

  static func encodeFileURI(_ text: String) -> String? {
    guard isFileURI(text) else { return nil }
    var allowed = CharacterSet.urlPathAllowed
    allowed.insert(charactersIn: ":/?#[]@!$&'()*+,;=%")
    return text.addingPercentEncoding(withAllowedCharacters: allowed)
  }

  private static func isLocalPath(_ value: String) -> Bool {
    guard !value.isEmpty, !value.contains("\n"), !value.hasPrefix("#"), !value.hasPrefix("//") else { return false }
    if hasScheme(value) && !hasDrive(value) && !isFileURI(value) { return false }
    if isFileURI(value) {
      let parsed = URL(string: value) ?? encodeFileURI(value).flatMap(URL.init(string:))
      guard let parsed else { return false }
      let host = parsed.host(percentEncoded: false) ?? ""
      guard host.isEmpty || host.lowercased() == "localhost" else { return false }
    }
    if value.contains(where: \.isWhitespace) && !hasPathStart(value) { return false }
    return true
  }

  private static func pathForExtensionCheck(_ value: String) -> String? {
    if isFileURI(value) {
      guard let url = URL(string: value) ?? encodeFileURI(value).flatMap(URL.init(string:)) else { return nil }
      return fileURLPath(url)
    }
    return stripLineSuffix(value.removingPercentEncoding ?? value)
  }

  private static func stripLineSuffix(_ value: String) -> String {
    if let range = value.range(of: #"(?::\d+(?:(?::\d+)|(?:[-–]\d+))?|#L\d+(?:-L?\d+)?)$"#, options: .regularExpression)
    {
      return String(value[..<range.lowerBound])
    }
    return value
  }

  // MARK: - Spaced Markdown destination wrapping

  private static func splitPreservingLineEndings(_ text: String) -> [Substring] {
    var lines: [Substring] = []
    var start = text.startIndex
    while start < text.endIndex {
      if let newline = text[start...].firstIndex(of: "\n") {
        let next = text.index(after: newline)
        lines.append(text[start..<next])
        start = next
      } else {
        lines.append(text[start...])
        break
      }
    }
    return lines
  }

  private static func openingFence(_ line: Substring) -> String? {
    let string = String(line)
    guard let range = string.range(of: fencePattern, options: .regularExpression) else { return nil }
    return String(string[range]).trimmingCharacters(in: .whitespaces)
  }

  private static func closesFence(_ line: Substring, opening: String) -> Bool {
    guard let marker = openingFence(line), marker.first == opening.first, marker.count >= opening.count else {
      return false
    }
    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed == marker
  }

  private static func isIndentedCode(_ line: Substring) -> Bool {
    String(line).range(of: indentedPattern, options: .regularExpression) != nil
  }

  /// Wraps spaced local destinations outside backtick code spans.
  private static func wrapOutsideCodeSpans(_ text: String) -> String {
    guard text.contains("](") else { return text }
    guard text.contains("`") else { return wrapDestinations(text) }
    var runs: [(Range<String.Index>, Int)] = []
    var index = text.startIndex
    while index < text.endIndex {
      if text[index] == "`" {
        let start = index
        while index < text.endIndex, text[index] == "`" { index = text.index(after: index) }
        runs.append((start..<index, text.distance(from: start, to: index)))
      } else {
        index = text.index(after: index)
      }
    }
    var out = ""
    var done = text.startIndex
    var i = 0
    while i < runs.count {
      let open = runs[i]
      if let j = runs[(i + 1)...].firstIndex(where: { $0.1 == open.1 }) {
        let close = runs[j]
        out += wrapDestinations(String(text[done..<open.0.lowerBound]))
        out += text[open.0.lowerBound..<close.0.upperBound]
        done = close.0.upperBound
        i = j + 1
      } else {
        i += 1
      }
    }
    return out + wrapDestinations(String(text[done...]))
  }

  private static func wrapDestinations(_ prose: String) -> String {
    guard prose.contains("](") else { return prose }
    let ns = prose as NSString
    let matches = spacedDestinationRegex.matches(in: prose, range: NSRange(location: 0, length: ns.length))
    guard !matches.isEmpty else { return prose }
    var out = ""
    var cursor = 0
    for match in matches {
      let destRange = match.range(at: 2)
      let dest = ns.substring(with: destRange)
      guard shouldWrapDestination(dest) else { continue }
      let labelRange = match.range(at: 1)
      let label = ns.substring(with: labelRange)
      let escaped = escapableInAngleRegex.stringByReplacingMatches(
        in: dest, range: NSRange(location: 0, length: (dest as NSString).length), withTemplate: #"\\\\"#)
      out += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
      out += "\(label)(<\(escaped)>)"
      cursor = NSMaxRange(match.range)
    }
    if cursor == 0 { return prose }
    return out + ns.substring(from: cursor)
  }

  private static func shouldWrapDestination(_ destination: String) -> Bool {
    guard destination.contains(where: \.isWhitespace) else { return false }
    // Do not wrap standard Markdown links that already carry an optional title like `url "title"`.
    if destination.contains("\"") || destination.contains("'") { return false }
    if hasPathStart(destination) {
      if isFileURI(destination) {
        let encoded = encodeFileURI(destination).flatMap(URL.init(string:))
        let host = encoded?.host(percentEncoded: false) ?? ""
        return encoded != nil && (host.isEmpty || host.lowercased() == "localhost")
      }
      return true
    }
    // Relative path containing spaces with a clear file extension (e.g., `My Folder/qa-1.jpg`).
    guard !hasScheme(destination), !destination.hasPrefix("#"), !destination.hasPrefix("//") else { return false }
    return destination.range(of: relativeFileWithExtensionPattern, options: .regularExpression) != nil
  }
}
