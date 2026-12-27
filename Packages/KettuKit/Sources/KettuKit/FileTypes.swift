import Foundation

// A project's files as the host lists, reads and searches them. Paths are relative to the
// project's root, with `/` between segments on every platform.

public struct FileList: Codable, Hashable, Sendable {
  public var paths: [String]
  /// Empty folders on disk that no path in `paths` names.
  public var folders: [String]
  /// Files git ignores outside `ignoredFolders`.
  public var ignored: [String]
  /// Folders git ignores as a whole, whose children are read lazily with `files.listFolder`.
  public var ignoredFolders: [String]
  /// The project holds more files than the host lists; the list stops there.
  public var truncated: Bool

  public init(
    paths: [String],
    folders: [String] = [],
    ignored: [String] = [],
    ignoredFolders: [String] = [],
    truncated: Bool
  ) {
    self.paths = paths
    self.folders = folders
    self.ignored = ignored
    self.ignoredFolders = ignoredFolders
    self.truncated = truncated
  }

  private enum CodingKeys: String, CodingKey {
    case paths, folders, ignored, ignoredFolders, truncated
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    paths = try c.decodeIfPresent([String].self, forKey: .paths) ?? []
    folders = try c.decodeIfPresent([String].self, forKey: .folders) ?? []
    ignored = try c.decodeIfPresent([String].self, forKey: .ignored) ?? []
    ignoredFolders = try c.decodeIfPresent([String].self, forKey: .ignoredFolders) ?? []
    truncated = try c.decodeIfPresent(Bool.self, forKey: .truncated) ?? false
  }

  /// Whether the host reported any git-ignored files or folders.
  public var hasIgnoredEntries: Bool {
    !ignored.isEmpty || !ignoredFolders.isEmpty
  }
}

/// A folder's direct files and subfolders returned by `files.listFolder`.
public struct FolderList: Codable, Hashable, Sendable {
  public var files: [String]
  public var folders: [String]
  /// The folder holds more entries than the host returns; the list stops there.
  public var truncated: Bool

  public init(files: [String], folders: [String], truncated: Bool = false) {
    self.files = files
    self.folders = folders
    self.truncated = truncated
  }

  private enum CodingKeys: String, CodingKey {
    case files, folders, truncated
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    files = try c.decodeIfPresent([String].self, forKey: .files) ?? []
    folders = try c.decodeIfPresent([String].self, forKey: .folders) ?? []
    truncated = try c.decodeIfPresent(Bool.self, forKey: .truncated) ?? false
  }
}

public enum MediaKind: String, Codable, Sendable {
  case image, audio, video, document, other

  public init(from decoder: any Decoder) throws {
    self = MediaKind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
  }
}

/// A media file as the host finds it for this device, which reads it with `media.read`.
public struct MediaFile: Codable, Hashable, Sendable {
  public var name: String
  public var kind: MediaKind
  /// From the file's first bytes, never its name.
  public var mimeType: String
  /// Bytes.
  public var size: Int
  /// Pixels, when the header holds them.
  public var width: Int?
  public var height: Int?
  /// Last modified time on disk (ms), when reported by the host.
  public var mtimeMs: Double?
  /// Opaque content/stat fingerprint reported by the host that changes when overwritten in place.
  public var version: String?

  public init(
    name: String,
    kind: MediaKind,
    mimeType: String,
    size: Int,
    width: Int? = nil,
    height: Int? = nil,
    mtimeMs: Double? = nil,
    version: String? = nil
  ) {
    self.name = name
    self.kind = kind
    self.mimeType = mimeType
    self.size = size
    self.width = width
    self.height = height
    self.mtimeMs = mtimeMs
    self.version = version
  }
}

/// `media.read`: a part of a media file, or why the host reads none.
public enum MediaRead: Hashable, Sendable {
  /// `length` bytes from `offset`, fewer than asked when the file ends first; `media.size` is the
  /// whole file's.
  case granted(media: MediaFile, offset: Int, length: Int, bytes: Data)
  case notFound
  /// Outside the project, and not named by the session's thread.
  case forbidden
  /// Not named as media, or its bytes are none.
  case notMedia
  case unsupported(kind: String)

  init(json: JSONValue) throws {
    let kind = json["kind"]?.stringValue ?? ""
    switch kind {
    case "granted":
      guard let bytes = json["bytes"]?.bytesValue else {
        throw HostRequestError(code: "internal", message: t("The host sent a malformed answer."))
      }
      self = .granted(
        media: try (json["media"] ?? .null).decode(), offset: json["offset"]?.intValue ?? 0,
        length: json["length"]?.intValue ?? bytes.count, bytes: bytes)
    case "not_found": self = .notFound
    case "forbidden": self = .forbidden
    case "not_media": self = .notMedia
    default: self = .unsupported(kind: kind)
    }
  }
}

/// A file as `files.read` gives it. A kind this version does not know is `unsupported`.
public enum FileContent: Codable, Hashable, Sendable {
  /// `version` is the SHA-256 of the bytes; `editable` is false when they are not valid UTF-8.
  case text(path: String, size: Int, text: String, version: String, editable: Bool)
  /// Named as media, and its first bytes agree: not read here, but with `media.read`.
  case media(path: String, media: MediaFile)
  case binary(path: String, size: Int)
  /// Larger than `limit`; not read.
  case tooLarge(path: String, size: Int, limit: Int)
  case unsupported(kind: String)

  private enum Keys: String, CodingKey {
    case kind, path, size, text, version, editable, media, limit
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    let kind = try c.decode(String.self, forKey: .kind)
    switch kind {
    case "text":
      let text = try c.decode(String.self, forKey: .text)
      self = .text(
        path: try c.decode(String.self, forKey: .path),
        size: try c.decodeIfPresent(Int.self, forKey: .size) ?? text.utf8.count,
        text: text,
        version: try c.decodeIfPresent(String.self, forKey: .version) ?? "",
        editable: try c.decodeIfPresent(Bool.self, forKey: .editable) ?? false)
    case "media":
      self = .media(
        path: try c.decode(String.self, forKey: .path), media: try c.decode(MediaFile.self, forKey: .media))
    case "binary":
      self = .binary(
        path: try c.decode(String.self, forKey: .path), size: try c.decodeIfPresent(Int.self, forKey: .size) ?? 0)
    case "too-large":
      self = .tooLarge(
        path: try c.decode(String.self, forKey: .path),
        size: try c.decodeIfPresent(Int.self, forKey: .size) ?? 0,
        limit: try c.decodeIfPresent(Int.self, forKey: .limit) ?? 0)
    default: self = .unsupported(kind: kind)
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: Keys.self)
    switch self {
    case .text(let path, let size, let text, let version, let editable):
      try c.encode("text", forKey: .kind)
      try c.encode(path, forKey: .path)
      try c.encode(size, forKey: .size)
      try c.encode(text, forKey: .text)
      try c.encode(version, forKey: .version)
      try c.encode(editable, forKey: .editable)
    case .media(let path, let media):
      try c.encode("media", forKey: .kind)
      try c.encode(path, forKey: .path)
      try c.encode(media, forKey: .media)
    case .binary(let path, let size):
      try c.encode("binary", forKey: .kind)
      try c.encode(path, forKey: .path)
      try c.encode(size, forKey: .size)
    case .tooLarge(let path, let size, let limit):
      try c.encode("too-large", forKey: .kind)
      try c.encode(path, forKey: .path)
      try c.encode(size, forKey: .size)
      try c.encode(limit, forKey: .limit)
    case .unsupported(let kind):
      try c.encode(kind, forKey: .kind)
    }
  }
}

public struct FileMatch: Codable, Hashable, Sendable {
  public var path: String
  /// 1-based.
  public var line: Int
  /// The line, cut to the host's limit.
  public var text: String

  public init(path: String, line: Int, text: String) {
    self.path = path
    self.line = line
    self.text = text
  }
}

public struct FileSearch: Codable, Hashable, Sendable {
  public var matches: [FileMatch]
  /// More lines match than the host returns.
  public var truncated: Bool

  public init(matches: [FileMatch], truncated: Bool) {
    self.matches = matches
    self.truncated = truncated
  }

  private enum CodingKeys: String, CodingKey {
    case matches, truncated
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    matches = try c.decodeIfPresent([FileMatch].self, forKey: .matches) ?? []
    truncated = try c.decodeIfPresent(Bool.self, forKey: .truncated) ?? false
  }
}

/// The parts of a project-relative path.
public enum FilePath {
  public static func name(_ path: String) -> String {
    path.lastIndex(of: "/").map { String(path[path.index(after: $0)...]) } ?? path
  }

  /// "" for a file at the root.
  public static func folder(_ path: String) -> String {
    path.lastIndex(of: "/").map { String(path[..<$0]) } ?? ""
  }

  /// Every folder above the path, outermost first, so revealing a file can open them.
  public static func foldersAbove(_ path: String) -> [String] {
    var folders: [String] = []
    var index = path.startIndex
    while let slash = path[index...].firstIndex(of: "/") {
      folders.append(String(path[..<slash]))
      index = path.index(after: slash)
    }
    return folders
  }

  /// Whether any segment of the path starts with a dot (e.g. `.env`, `.github/workflows`).
  public static func isHidden(_ path: String) -> Bool {
    path.split(separator: "/").contains { $0.hasPrefix(".") }
  }

  /// Whether `path` equals `folder` or lies strictly inside `folder`.
  public static func isWithin(_ path: String, folder: String) -> Bool {
    guard !folder.isEmpty else { return true }
    return path == folder || path.hasPrefix(folder + "/")
  }

  /// Whether the name nominates the file as a picture; its first bytes decide.
  public static func isImage(_ path: String) -> Bool {
    ["png", "jpg", "jpeg", "gif", "webp", "avif", "bmp", "ico", "svg"].contains(extensionOf(path))
  }

  /// Whether the name nominates the file as sound or video.
  public static func isPlayable(_ path: String) -> Bool {
    ["mp3", "wav", "m4a", "aac", "ogg", "oga", "opus", "flac", "weba", "mp4", "m4v", "webm", "mov", "mkv"]
      .contains(extensionOf(path))
  }

  /// Whether the name nominates a document previewable natively via QuickLook (PDF / Office / iWork).
  public static func isDocument(_ path: String) -> Bool {
    ["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "rtf", "csv"]
      .contains(extensionOf(path))
  }

  private static func extensionOf(_ path: String) -> String {
    let name = name(path)
    return name.lastIndex(of: ".").map { name[name.index(after: $0)...].lowercased() } ?? ""
  }
}

/// A project's files as a tree: each folder's folders, then its files, each by name.
public struct FileTree: Sendable {
  public struct Row: Hashable, Sendable, Identifiable {
    public var path: String
    public var depth: Int
    public var isFolder: Bool
    /// True for git-ignored files, git-ignored folders, and folders that only contain ignored entries.
    public var isIgnored: Bool
    public var id: String { path }

    public init(path: String, depth: Int, isFolder: Bool, isIgnored: Bool = false) {
      self.path = path
      self.depth = depth
      self.isFolder = isFolder
      self.isIgnored = isIgnored
    }
  }

  private struct Folder: Sendable {
    var folders: [String] = []
    var files: [String] = []
  }

  private var index: [String: Folder] = ["": Folder()]
  private var ignoredPaths: Set<String> = []
  private var ignoredRoots: Set<String> = []

  public init(
    paths: [String],
    folders: [String] = [],
    ignoredPaths: [String] = [],
    ignoredFolders: [String] = [],
    folderReads: [String: FolderList] = [:],
    showHidden: Bool = true
  ) {
    let visible: (String) -> Bool = { path in
      !path.isEmpty && (showHidden || !FilePath.isHidden(path))
    }

    var seenFiles: Set<String> = []
    var nonIgnoredFiles: Set<String> = []
    var nonIgnoredFolders: Set<String> = []

    func markAncestors(_ folder: String) {
      var current = folder
      while !current.isEmpty, nonIgnoredFolders.insert(current).inserted {
        current = FilePath.folder(current)
      }
    }

    for path in paths where visible(path) {
      if seenFiles.insert(path).inserted {
        addFile(path)
        nonIgnoredFiles.insert(path)
        markAncestors(FilePath.folder(path))
      }
    }

    for folder in folders where visible(folder) {
      addFolder(folder)
      markAncestors(folder)
    }

    for path in ignoredPaths where visible(path) {
      if seenFiles.insert(path).inserted {
        addFile(path)
      }
    }

    for folder in ignoredFolders where visible(folder) {
      ignoredRoots.insert(folder)
      addFolder(folder)
    }

    // Merge lazy `files.listFolder` results outermost first so nested subfolders attach cleanly.
    if !ignoredRoots.isEmpty && !folderReads.isEmpty {
      let orderedReads = folderReads.sorted { $0.key.count < $1.key.count }
      for (folder, read) in orderedReads {
        guard index[folder] != nil, isLazyIgnoredFolder(folder) else { continue }
        for childFolder in read.folders where visible(childFolder) {
          addFolder(childFolder)
        }
        for childFile in read.files where visible(childFile) {
          if seenFiles.insert(childFile).inserted {
            addFile(childFile)
          }
        }
      }
    }

    for file in seenFiles where !nonIgnoredFiles.contains(file) {
      self.ignoredPaths.insert(file)
    }
    for folder in index.keys where !folder.isEmpty && !nonIgnoredFolders.contains(folder) {
      self.ignoredPaths.insert(folder)
    }

    let byName = { (a: String, b: String) in FilePath.name(a).lowercased() < FilePath.name(b).lowercased() }
    for key in index.keys {
      index[key]?.folders.sort(by: byName)
      index[key]?.files.sort(by: byName)
    }
  }

  private mutating func addFile(_ path: String) {
    let parent = FilePath.folder(path)
    addFolder(parent)
    index[parent]?.files.append(path)
  }

  private mutating func addFolder(_ path: String) {
    guard index[path] == nil else { return }
    index[path] = Folder()
    let parent = FilePath.folder(path)
    addFolder(parent)
    index[parent]?.folders.append(path)
  }

  /// Whether `folder` is a git-ignored folder root or nested inside one, so its children are
  /// fetched lazily via `files.listFolder` when expanded.
  public func isLazyIgnoredFolder(_ folder: String) -> Bool {
    guard !folder.isEmpty, !ignoredRoots.isEmpty else { return false }
    if ignoredRoots.contains(folder) { return true }
    var current = FilePath.folder(folder)
    while !current.isEmpty {
      if ignoredRoots.contains(current) { return true }
      current = FilePath.folder(current)
    }
    return false
  }

  /// Whether `path` should render dimmed as git-ignored.
  public func isIgnored(_ path: String) -> Bool {
    ignoredPaths.contains(path)
  }

  /// The rows on screen: the root's folders and files, and the insides of the open folders.
  public func rows(open: Set<String>) -> [Row] {
    var rows: [Row] = []
    func walk(_ path: String, _ depth: Int) {
      guard let folder = index[path] else { return }
      for child in folder.folders {
        rows.append(Row(path: child, depth: depth, isFolder: true, isIgnored: ignoredPaths.contains(child)))
        if open.contains(child) { walk(child, depth + 1) }
      }
      for file in folder.files {
        rows.append(Row(path: file, depth: depth, isFolder: false, isIgnored: ignoredPaths.contains(file)))
      }
    }
    walk("", 0)
    return rows
  }
}

/// The filter's fuzzy match of a path, as the desktop ranks it.
public struct PathMatch: Hashable, Sendable {
  public var path: String
  public var score: Double
  /// Offsets into the path's unicode scalars of the matched characters, for marking them.
  public var positions: [Int]
}

public enum PathFilter {
  private static let separators: Set<Unicode.Scalar> = ["/", "-", "_", ".", " "]

  /// Whether the query's characters appear in the path in order, ignoring case, and how well:
  /// consecutive characters, characters at the start of a word and characters in the file name
  /// count for more, and a shorter path wins a tie. Nil when they do not appear.
  public static func match(_ query: String, _ path: String) -> PathMatch? {
    let q = normalize(query)
    if q.isEmpty { return PathMatch(path: path, score: 0, positions: []) }
    let scalars = Array(path.unicodeScalars)
    let lower = scalars.map(lowercase)
    // As fzf's first algorithm: forward to the end of the first full match, then back from there,
    // which settles on the shortest stretch that ends there.
    var at = 0
    for char in q {
      guard let found = lower[at...].firstIndex(of: char) else { return nil }
      at = found + 1
    }
    at -= 1
    var positions = [Int](repeating: 0, count: q.count)
    for i in stride(from: q.count - 1, through: 0, by: -1) {
      while lower[at] != q[i] { at -= 1 }
      positions[i] = at
      at -= 1
    }
    let nameStart = (scalars.dropLast().lastIndex(of: "/") ?? -1) + 1
    var score = 0.0
    for (i, index) in positions.enumerated() {
      score += 1
      if i > 0 && positions[i - 1] == index - 1 { score += 5 }
      if index == 0 || separators.contains(scalars[index - 1]) { score += 4 }
      if index >= nameStart { score += 2 }
    }
    return PathMatch(path: path, score: score - Double(scalars.count) / 1000, positions: positions)
  }

  /// The paths that match, best first, at most `limit` of them, and how many matched in all.
  public static func filter(_ query: String, _ paths: [String], limit: Int) -> (matches: [PathMatch], total: Int) {
    let matches = paths.compactMap { match(query, $0) }.sorted {
      $0.score != $1.score ? $0.score > $1.score : $0.path < $1.path
    }
    return (Array(matches.prefix(limit)), matches.count)
  }

  private static func normalize(_ query: String) -> [Unicode.Scalar] {
    query.unicodeScalars.filter { !$0.properties.isWhitespace }.map(lowercase)
  }

  private static func lowercase(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
    scalar.properties.lowercaseMapping.unicodeScalars.first ?? scalar
  }
}
