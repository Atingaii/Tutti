import Foundation

// macOS file access permission thread entry and protected-location classifier.

/// Access level requested for protected macOS files or folders.
public enum FileAccessMode: String, Codable, Hashable, Sendable {
  case read
  case write

  public init(from decoder: any Decoder) throws {
    try self.init(lenient: decoder, or: .read)
  }
}

/// Resolution outcome for a `file_access` thread entry.
public enum FileAccessOutcome: String, Codable, Hashable, Sendable {
  case granted
  case copied
  case declined
  case notApplicable = "not_applicable"
  case other

  public init(from decoder: any Decoder) throws {
    try self.init(lenient: decoder, or: .other)
  }
}

/// How a `file_access` entry was created: blocking `request_file_access` tool call or turn-end EPERM hint.
public enum FileAccessSource: String, Codable, Hashable, Sendable {
  case tool
  case fallback

  public init(from decoder: any Decoder) throws {
    try self.init(lenient: decoder, or: .tool)
  }
}

/// High-level macOS privacy-protected area category for a path.
public enum FileAccessCategory: String, Codable, Hashable, Sendable {
  case otherApp = "other_app"
  case desktop
  case documents
  case downloads
  case icloud
  case volumes
  case mail
  case messages
  case safari
  case protected
}

/// Read-only session attachment copy created when the user chose "Allow only this file".
public struct FileAccessCopiedFile: Codable, Hashable, Sendable {
  public var originalPath: String
  public var copiedPath: String
  public var name: String

  public init(originalPath: String, copiedPath: String, name: String) {
    self.originalPath = originalPath
    self.copiedPath = copiedPath
    self.name = name
  }
}

/// macOS file access permission card: either a blocking `request_file_access` tool call (`tool`)
/// waiting for the user, or a non-blocking turn-end hint card (`fallback`) when an agent hit EPERM
/// on a protected path without calling the tool.
public struct FileAccessEntry: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var source: FileAccessSource
  /// Host wait id for blocking tool calls; 0 for non-blocking fallback cards.
  public var requestId: Int
  public var paths: [String]
  public var access: FileAccessMode
  public var reason: String
  /// True when any requested path is a directory (hides the single-file copy option).
  public var hasDirectory: Bool
  public var outcome: FileAccessOutcome?
  /// Read-only copies created when the user chose "Allow only this file".
  public var copied: [FileAccessCopiedFile]?
  /// True when Full Disk Access took effect after reopening Kettu.
  public var reopened: Bool?
  /// True when the user dismissed a non-blocking fallback hint card.
  public var dismissed: Bool?
  /// Paired device that answered Not now; nil when one of the host's own windows did.
  public var device: FromDevice?
  /// The entry before it, to place it back after a replay.
  public var after: String?

  public init(
    id: String,
    source: FileAccessSource = .tool,
    requestId: Int = 0,
    paths: [String],
    access: FileAccessMode = .read,
    reason: String = "",
    hasDirectory: Bool = false,
    outcome: FileAccessOutcome? = nil,
    copied: [FileAccessCopiedFile]? = nil,
    reopened: Bool? = nil,
    dismissed: Bool? = nil,
    device: FromDevice? = nil,
    after: String? = nil
  ) {
    self.id = id
    self.source = source
    self.requestId = requestId
    self.paths = paths
    self.access = access
    self.reason = reason
    self.hasDirectory = hasDirectory
    self.outcome = outcome
    self.copied = copied
    self.reopened = reopened
    self.dismissed = dismissed
    self.device = device
    self.after = after
  }

  private enum CodingKeys: String, CodingKey {
    case id, source, requestId, paths, access, reason, hasDirectory, outcome, copied, reopened, dismissed, device, after
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    source = try c.decodeIfPresent(FileAccessSource.self, forKey: .source) ?? .tool
    requestId = try c.decodeIfPresent(Int.self, forKey: .requestId) ?? 0
    paths = try c.decodeIfPresent([String].self, forKey: .paths) ?? []
    access = try c.decodeIfPresent(FileAccessMode.self, forKey: .access) ?? .read
    reason = try c.decodeIfPresent(String.self, forKey: .reason) ?? ""
    hasDirectory = try c.decodeIfPresent(Bool.self, forKey: .hasDirectory) ?? false
    outcome = try c.decodeIfPresent(FileAccessOutcome.self, forKey: .outcome)
    copied = try c.decodeIfPresent([FileAccessCopiedFile].self, forKey: .copied)
    reopened = try c.decodeIfPresent(Bool.self, forKey: .reopened)
    dismissed = try c.decodeIfPresent(Bool.self, forKey: .dismissed)
    device = try c.decodeIfPresent(FromDevice.self, forKey: .device)
    after = try c.decodeIfPresent(String.self, forKey: .after)
  }

  /// True while a blocking `request_file_access` tool call is actively waiting for the user.
  public var isWaitingTool: Bool { source == .tool && outcome == nil }

  /// True once a blocking `request_file_access` tool call has settled.
  public var isSettledTool: Bool { source == .tool && outcome != nil }

  /// True while a non-blocking turn-end hint card is visible (not settled and not dismissed).
  public var isActiveFallback: Bool { source == .fallback && outcome == nil && dismissed != true }

  /// True when the single-file read-only copy option is offered alongside Full Disk Access.
  public var allowsSingleFile: Bool { access == .read && !hasDirectory }
}

/// Human-friendly metadata for a macOS path shown inside a `file_access` card.
public struct ProtectedPathInfo: Hashable, Sendable {
  /// Expanded absolute path.
  public var path: String
  /// File or folder basename.
  public var name: String
  public var category: FileAccessCategory
  /// Recognized app name when inside another app's container (for example "WeChat").
  public var appName: String?
  /// Short readable parent segments shown after the location label.
  public var crumbs: [String]
  public var isDirectory: Bool

  public init(
    path: String,
    name: String,
    category: FileAccessCategory,
    appName: String? = nil,
    crumbs: [String] = [],
    isDirectory: Bool = false
  ) {
    self.path = path
    self.name = name
    self.category = category
    self.appName = appName
    self.crumbs = crumbs
    self.isDirectory = isDirectory
  }
}

/// Classifies macOS protected file paths into friendly display names, app labels, and breadcrumbs.
public enum FileAccessPathClassifier {
  public static let toolName = "request_file_access"

  private static let knownAppContainers: [(pattern: String, name: String)] = [
    (#"^com\.tencent\.xinWeChat$"#, "WeChat"),
    (#"xinWeChat"#, "WeChat"),
    (#"^com\.tencent\.qq$"#, "QQ"),
    (#"\.tencent\.qq\b"#, "QQ"),
    (#"^com\.tencent\.WeWorkMac$"#, "WeCom"),
    (#"WeWorkMac"#, "WeCom"),
    (#"^com\.alibaba\.DingTalkMac$"#, "DingTalk"),
    (#"DingTalk"#, "DingTalk"),
    (#"^(?:com\.electron\.lark|com\.bytedance\.feishu)$"#, "Feishu"),
    (#"^ru\.keepcoder\.Telegram$"#, "Telegram"),
    (#"Telegram"#, "Telegram"),
    (#"WhatsApp"#, "WhatsApp"),
    (#"^com\.tinyspeck\.slackmacgap$"#, "Slack"),
    (#"^com\.apple\.Notes$"#, "Notes"),
    (#"^com\.apple\.mail$"#, "Mail"),
    (#"^com\.apple\.MobileSMS$"#, "Messages"),
    (#"^com\.apple\.Safari$"#, "Safari"),
    (#"^com\.apple\.Photos$"#, "Photos"),
    (#"^com\.apple\.Preview$"#, "Preview"),
    (#"^com\.microsoft\.Word$"#, "Microsoft Word"),
    (#"^com\.microsoft\.Excel$"#, "Microsoft Excel"),
    (#"^com\.microsoft\.Powerpoint$"#, "Microsoft PowerPoint"),
    (#"^com\.microsoft\.Outlook$"#, "Microsoft Outlook"),
  ]

  private static let containerScaffold: Set<String> = [
    "Data",
    "Library",
    "Application Support",
    "Caches",
    "Documents",
    "xwechat_files",
  ]

  private static func matchesRegex(_ text: String, pattern: String) -> Bool {
    text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
  }

  private static func isSelfBundle(_ id: String) -> Bool {
    matchesRegex(id, pattern: #"(?:^|\.)sh\.kettu\."#)
  }

  private static func isOpaqueSegment(_ segment: String) -> Bool {
    matchesRegex(segment, pattern: #"^(?:[0-9a-f]{16,}|[0-9a-f-]{24,}|wxid_[a-z0-9_-]+|v\d+_[a-z0-9]+)$"#)
  }

  private static func appNameForContainer(_ id: String) -> String? {
    for (pattern, name) in knownAppContainers {
      if matchesRegex(id, pattern: pattern) { return name }
    }
    return nil
  }

  private static func normalizeSlashes(_ input: String) -> String {
    var result = ""
    result.reserveCapacity(input.count)
    var prevSlash = false
    for ch in input {
      if ch == "/" {
        if !prevSlash { result.append(ch) }
        prevSlash = true
      } else {
        result.append(ch)
        prevSlash = false
      }
    }
    while result.count > 1 && result.hasSuffix("/") {
      result.removeLast()
    }
    return result
  }

  /// Infers a POSIX home directory prefix (e.g. `/Users/alice`) from a list of host paths.
  public static func inferHomeDir(from paths: [String]) -> String {
    for raw in paths {
      let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      guard trimmed.hasPrefix("/") else { continue }
      let parts = trimmed.split(separator: "/", omittingEmptySubsequences: true)
      if parts.count >= 2 && (parts[0] == "Users" || parts[0] == "home") {
        return "/\(parts[0])/\(parts[1])"
      }
    }
    return "/Users/user"
  }

  /// Expands a leading `~` against `homeDir` and normalizes redundant slashes.
  public static func expandHomePath(_ rawPath: String, homeDir: String) -> String {
    let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return "" }
    let home = normalizeSlashes(homeDir)
    if trimmed == "~" { return home }
    if trimmed.hasPrefix("~/") {
      return normalizeSlashes("\(home)/\(trimmed.dropFirst(2))")
    }
    return normalizeSlashes(trimmed)
  }

  /// Resolves `.` and `..` segments cleanly on a POSIX path without touching the filesystem.
  public static func normalizeFileAccessPath(_ rawPath: String, homeDir: String) -> String {
    let expanded = expandHomePath(rawPath, homeDir: homeDir)
    if expanded.isEmpty { return "" }
    let absolute = expanded.hasPrefix("/")
    let parts = expanded.split(separator: "/").map(String.init).filter { !$0.isEmpty && $0 != "." }
    var stack: [String] = []
    for segment in parts {
      if segment == ".." {
        if !stack.isEmpty { stack.removeLast() }
      } else {
        stack.append(segment)
      }
    }
    if stack.isEmpty { return absolute ? "/" : "" }
    return "\(absolute ? "/" : "")\(stack.joined(separator: "/"))"
  }

  private static func splitPathParts(_ normalized: String) -> (parent: [String], name: String) {
    let parts = normalized.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
    let name = parts.last ?? normalized
    let parent = parts.count > 1 ? Array(parts.dropLast()) : []
    return (parent, name)
  }

  /// Keeps up to 3 readable trailing directory segments, dropping sandbox boilerplate and opaque hashes.
  private static func readableCrumbs(_ segments: [String], filterContainer: Bool = false) -> [String] {
    let filtered: [String]
    if filterContainer {
      filtered = segments.enumerated().compactMap { index, seg in
        if containerScaffold.contains(seg) { return nil }
        if index < segments.count - 1 && isOpaqueSegment(seg) { return nil }
        return seg
      }
    } else {
      filtered = segments
    }
    let usable = filtered.isEmpty ? Array(segments.suffix(3)) : filtered
    return Array(usable.suffix(3))
  }

  private static func relativeUnder(_ normalized: String, prefix: String) -> [String]? {
    if normalized == prefix { return [] }
    let slashPrefix = prefix.hasSuffix("/") ? prefix : "\(prefix)/"
    if normalized.hasPrefix(slashPrefix) {
      return normalized.dropFirst(slashPrefix.count)
        .split(separator: "/", omittingEmptySubsequences: true)
        .map(String.init)
    }
    return nil
  }

  /// Classifies a macOS path into a protected location, or returns nil when outside protected areas.
  public static func classifyProtectedPath(
    _ rawPath: String,
    homeDir: String,
    isDirectoryHint: Bool? = nil
  ) -> ProtectedPathInfo? {
    let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return nil }
    let isDirectory = isDirectoryHint ?? (trimmed.count > 1 && trimmed.hasSuffix("/"))
    let normalized = normalizeFileAccessPath(trimmed, homeDir: homeDir)
    let home = normalizeFileAccessPath(homeDir, homeDir: homeDir)
    if normalized.isEmpty || home.isEmpty { return nil }

    let (_, name) = splitPathParts(normalized)

    // ~/Library/Containers/<bundleId>/...
    if let containers = relativeUnder(normalized, prefix: "\(home)/Library/Containers"),
      let bundleId = containers.first
    {
      if isSelfBundle(bundleId) { return nil }
      let appName = appNameForContainer(bundleId)
      let rest = Array(containers.dropFirst())
      let parentSegs = isDirectory ? rest : Array(rest.dropLast())
      return ProtectedPathInfo(
        path: normalized,
        name: rest.isEmpty ? bundleId : name,
        category: .otherApp,
        appName: appName,
        crumbs: readableCrumbs(parentSegs, filterContainer: true),
        isDirectory: isDirectory || rest.isEmpty)
    }

    // ~/Library/Group Containers/<groupId>/...
    if let groupContainers = relativeUnder(normalized, prefix: "\(home)/Library/Group Containers"),
      let groupId = groupContainers.first
    {
      if isSelfBundle(groupId) { return nil }
      let appName = appNameForContainer(groupId)
      let rest = Array(groupContainers.dropFirst())
      let parentSegs = isDirectory ? rest : Array(rest.dropLast())
      return ProtectedPathInfo(
        path: normalized,
        name: rest.isEmpty ? groupId : name,
        category: .otherApp,
        appName: appName,
        crumbs: readableCrumbs(parentSegs, filterContainer: true),
        isDirectory: isDirectory || rest.isEmpty)
    }

    // Mail, Messages, Safari
    if let mail = relativeUnder(normalized, prefix: "\(home)/Library/Mail") {
      return ProtectedPathInfo(
        path: normalized,
        name: mail.isEmpty ? "Mail" : name,
        category: .mail,
        appName: nil,
        crumbs: readableCrumbs(isDirectory ? mail : Array(mail.dropLast())),
        isDirectory: isDirectory || mail.isEmpty)
    }
    if let messages = relativeUnder(normalized, prefix: "\(home)/Library/Messages") {
      return ProtectedPathInfo(
        path: normalized,
        name: messages.isEmpty ? "Messages" : name,
        category: .messages,
        appName: nil,
        crumbs: readableCrumbs(isDirectory ? messages : Array(messages.dropLast())),
        isDirectory: isDirectory || messages.isEmpty)
    }
    if let safari = relativeUnder(normalized, prefix: "\(home)/Library/Safari") {
      return ProtectedPathInfo(
        path: normalized,
        name: safari.isEmpty ? "Safari" : name,
        category: .safari,
        appName: nil,
        crumbs: readableCrumbs(isDirectory ? safari : Array(safari.dropLast())),
        isDirectory: isDirectory || safari.isEmpty)
    }

    let protectedLibraryRoots = [
      "\(home)/Library/Calendars",
      "\(home)/Library/Contacts",
      "\(home)/Library/Cookies",
      "\(home)/Library/HomeKit",
      "\(home)/Library/Suggestions",
      "\(home)/Library/Application Support/AddressBook",
      "\(home)/Library/Application Support/CallHistoryDB",
      "\(home)/Library/Application Support/com.apple.TCC",
      "/Library/Application Support/com.apple.TCC",
    ]
    for root in protectedLibraryRoots {
      if let rel = relativeUnder(normalized, prefix: root) {
        return ProtectedPathInfo(
          path: normalized,
          name: name,
          category: .protected,
          appName: nil,
          crumbs: readableCrumbs(isDirectory ? rel : Array(rel.dropLast())),
          isDirectory: isDirectory || rel.isEmpty)
      }
    }

    // Desktop, Documents, Downloads
    if let desktop = relativeUnder(normalized, prefix: "\(home)/Desktop") {
      return ProtectedPathInfo(
        path: normalized,
        name: desktop.isEmpty ? "Desktop" : name,
        category: .desktop,
        appName: nil,
        crumbs: readableCrumbs(isDirectory ? desktop : Array(desktop.dropLast())),
        isDirectory: isDirectory || desktop.isEmpty)
    }
    if let documents = relativeUnder(normalized, prefix: "\(home)/Documents") {
      return ProtectedPathInfo(
        path: normalized,
        name: documents.isEmpty ? "Documents" : name,
        category: .documents,
        appName: nil,
        crumbs: readableCrumbs(isDirectory ? documents : Array(documents.dropLast())),
        isDirectory: isDirectory || documents.isEmpty)
    }
    if let downloads = relativeUnder(normalized, prefix: "\(home)/Downloads") {
      return ProtectedPathInfo(
        path: normalized,
        name: downloads.isEmpty ? "Downloads" : name,
        category: .downloads,
        appName: nil,
        crumbs: readableCrumbs(isDirectory ? downloads : Array(downloads.dropLast())),
        isDirectory: isDirectory || downloads.isEmpty)
    }

    // iCloud Drive (~/Library/Mobile Documents)
    if let icloud = relativeUnder(normalized, prefix: "\(home)/Library/Mobile Documents") {
      let cleaned = icloud.first == "com~apple~CloudDocs" ? Array(icloud.dropFirst()) : icloud
      return ProtectedPathInfo(
        path: normalized,
        name: cleaned.isEmpty ? "iCloud Drive" : name,
        category: .icloud,
        appName: nil,
        crumbs: readableCrumbs(isDirectory ? cleaned : Array(cleaned.dropLast())),
        isDirectory: isDirectory || cleaned.isEmpty)
    }

    // Removable and network volumes
    if let volumes = relativeUnder(normalized, prefix: "/Volumes"),
      let volumeName = volumes.first
    {
      let rest = Array(volumes.dropFirst())
      let parentSegs = rest.isEmpty ? [] : [volumeName] + (isDirectory ? rest : Array(rest.dropLast()))
      return ProtectedPathInfo(
        path: normalized,
        name: rest.isEmpty ? volumeName : name,
        category: .volumes,
        appName: nil,
        crumbs: readableCrumbs(parentSegs),
        isDirectory: isDirectory || rest.isEmpty)
    }

    return nil
  }

  /// Formats any path for display in the file access card, falling back to generic `.protected`
  /// metadata when the path is outside the built-in location table.
  public static func describeFileAccessPath(
    _ rawPath: String,
    homeDir: String? = nil,
    isDirectoryHint: Bool? = nil
  ) -> ProtectedPathInfo {
    let effectiveHome = homeDir ?? inferHomeDir(from: [rawPath])
    if let classified = classifyProtectedPath(rawPath, homeDir: effectiveHome, isDirectoryHint: isDirectoryHint) {
      return classified
    }
    let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
    let isDirectory = isDirectoryHint ?? (trimmed.count > 1 && trimmed.hasSuffix("/"))
    let normalized = normalizeFileAccessPath(trimmed, homeDir: effectiveHome)
    let pathToUse = normalized.isEmpty ? trimmed : normalized
    let (parent, name) = splitPathParts(pathToUse)
    return ProtectedPathInfo(
      path: pathToUse,
      name: name,
      category: .protected,
      appName: nil,
      crumbs: readableCrumbs(parent),
      isDirectory: isDirectory)
  }
}
