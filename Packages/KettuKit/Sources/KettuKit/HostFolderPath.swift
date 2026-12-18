import Foundation

/// Operating system family of a remote host, used for path syntax and volume shortcuts.
public enum HostFolderPlatform: Equatable, Hashable, Sendable {
  case macOS
  case windows
  case linux

  /// Infers the host platform from `HostInfo.system` and an optional observed host path.
  public static func detect(system: String?, samplePath: String? = nil) -> HostFolderPlatform {
    if let system {
      if let hostOS = DevicePlatform.hostOS(system) {
        switch hostOS {
        case .macOS: return .macOS
        case .windows: return .windows
        case .linux: return .linux
        }
      }
      let lower = system.lowercased()
      if lower.contains("windows") || lower.contains("win32") {
        return .windows
      }
      if lower.contains("mac") || lower.contains("darwin") {
        return .macOS
      }
      if lower.contains("linux") {
        return .linux
      }
    }
    if let samplePath {
      if samplePath.contains("\\")
        || samplePath.range(of: #"^[A-Za-z]:"#, options: .regularExpression) != nil
      {
        return .windows
      }
    }
    return .linux
  }

  /// Default path separator for this platform.
  public var separator: Character {
    self == .windows ? "\\" : "/"
  }
}

/// One breadcrumb segment in the remote host folder path trail.
public struct HostFolderCrumb: Equatable, Hashable, Identifiable, Sendable {
  public var name: String
  public var path: String
  /// True for the virtual Windows "This PC" entry above all drive letters.
  public var isDrivesPlace: Bool

  public var id: String { path }

  public init(name: String, path: String, isDrivesPlace: Bool = false) {
    self.name = name
    self.path = path
    self.isDrivesPlace = isDrivesPlace
  }
}

/// Quick-access location shown at the top of the remote folder browser.
public struct HostFolderShortcut: Equatable, Hashable, Identifiable, Sendable {
  public enum Kind: Equatable, Hashable, Sendable {
    case home
    case volumes
    case root
    case drives
    case drive(String)
  }

  public var path: String
  public var kind: Kind

  public var id: String { path }

  public init(path: String, kind: Kind) {
    self.path = path
    self.kind = kind
  }
}

/// Cross-platform path helpers for browsing folders, mounted volumes, and Windows drive roots
/// on a remote Kettu host.
public enum HostFolderPath {
  /// Virtual location above a Windows host's drive roots, matching the desktop browser's `DRIVES`.
  public static let drivesSentinel = "drives:"

  /// Returns whether `path` is the virtual Windows drives overview sentinel.
  public static func isDrivesSentinel(_ path: String) -> Bool {
    path == drivesSentinel
  }

  /// Returns whether `folder` starts with a Windows drive designator such as `C:` or `D:\`.
  public static func isWindowsDrivePath(_ folder: String) -> Bool {
    folder.range(of: #"^[A-Za-z]:"#, options: .regularExpression) != nil
  }

  /// Returns the path separator for `path`, falling back to `platform`'s default.
  public static func separator(of path: String, platform: HostFolderPlatform? = nil) -> Character {
    if path.contains("\\") && !path.contains("/") { return "\\" }
    if isWindowsDrivePath(path) { return "\\" }
    if path.contains("/") { return "/" }
    return platform?.separator ?? "/"
  }

  /// Home-directory query accepted by `paths.complete` (`~/` on POSIX, `~\` on Windows).
  public static func homeListing(for platform: HostFolderPlatform) -> String {
    platform == .windows ? "~\\" : "~/"
  }

  /// Formats `folder` with a trailing separator so `paths.complete` lists its children.
  public static func listing(_ folder: String, platform: HostFolderPlatform) -> String {
    let sep = separator(of: folder, platform: platform)
    if folder.hasSuffix(String(sep)) || (platform == .windows && folder.hasSuffix("/")) {
      return folder
    }
    return folder + String(sep)
  }

  /// Joins a child entry `name` onto `folder` using the folder's separator.
  public static func join(_ folder: String, _ name: String) -> String {
    let sep = separator(of: folder)
    return folder.hasSuffix(String(sep)) ? folder + name : folder + String(sep) + name
  }

  /// The root prefix of `folder`: `/`, a Windows drive root (`C:\`), or a UNC share root
  /// (`\\server\share\`).
  public static func root(of folder: String, platform: HostFolderPlatform) -> String {
    if platform != .windows && !isWindowsDrivePath(folder) && !folder.hasPrefix("\\\\") {
      return "/"
    }
    if let range = folder.range(of: #"^[A-Za-z]:[\\/]?"#, options: .regularExpression) {
      return "\(folder[range].prefix(2))\\"
    }
    if let range = folder.range(of: #"^\\\\[^\\/]+[\\/][^\\/]+[\\/]?"#, options: .regularExpression) {
      let matched = String(folder[range])
      if matched.hasSuffix("\\") || matched.hasSuffix("/") {
        return String(matched.dropLast()) + "\\"
      }
      return matched + "\\"
    }
    return "\\"
  }

  /// Breadcrumb trail from the top root down to `folder`. When `supportsDrives` is true on a
  /// Windows drive path, the virtual `drives:` place precedes the drive root.
  public static func crumbs(
    of folder: String,
    platform: HostFolderPlatform,
    supportsDrives: Bool = false
  ) -> [HostFolderCrumb] {
    let drivesCrumb = HostFolderCrumb(name: "", path: drivesSentinel, isDrivesPlace: true)
    if isDrivesSentinel(folder) {
      return [drivesCrumb]
    }
    if folder.hasPrefix("~") {
      return [HostFolderCrumb(name: folder, path: folder)]
    }

    let rootPath = root(of: folder, platform: platform)
    let isWin = platform == .windows || isWindowsDrivePath(folder) || folder.hasPrefix("\\\\")
    let remainder = String(folder.dropFirst(min(rootPath.count, folder.count)))
    let parts = remainder.split(whereSeparator: { isWin ? ($0 == "\\" || $0 == "/") : $0 == "/" })

    var list: [HostFolderCrumb] = [HostFolderCrumb(name: rootPath, path: rootPath)]
    if supportsDrives && isWin && isWindowsDrivePath(folder) {
      list.insert(drivesCrumb, at: 0)
    }

    var current = rootPath
    for part in parts where !part.isEmpty {
      let name = String(part)
      current = join(current, name)
      list.append(HostFolderCrumb(name: name, path: current))
    }
    return list
  }

  /// The folder immediately above `folder`, `drives:` above a Windows drive root when
  /// `supportsDrives` is true, or `nil` at the top of the hierarchy.
  public static func parent(
    of folder: String,
    platform: HostFolderPlatform,
    supportsDrives: Bool = false
  ) -> String? {
    let trail = crumbs(of: folder, platform: platform, supportsDrives: supportsDrives)
    return trail.count > 1 ? trail[trail.count - 2].path : nil
  }

  /// Quick-access locations for jumping directly to the home folder, external volumes, root,
  /// or Windows drives without stepping through intermediate parent folders.
  public static func shortcuts(
    platform: HostFolderPlatform,
    homePath: String?,
    currentFolder: String,
    drives: [String]?,
    supportsDrives: Bool
  ) -> [HostFolderShortcut] {
    let homeTarget = homePath ?? homeListing(for: platform)
    var out: [HostFolderShortcut] = [HostFolderShortcut(path: homeTarget, kind: .home)]

    switch platform {
    case .macOS:
      out.append(HostFolderShortcut(path: "/Volumes", kind: .volumes))
      out.append(HostFolderShortcut(path: "/", kind: .root))
    case .linux:
      out.append(HostFolderShortcut(path: "/", kind: .root))
    case .windows:
      if supportsDrives {
        out.append(HostFolderShortcut(path: drivesSentinel, kind: .drives))
        if let drives {
          for drive in drives {
            out.append(HostFolderShortcut(path: drive, kind: .drive(drive)))
          }
        }
      } else {
        let sample = isWindowsDrivePath(currentFolder) ? currentFolder : (homePath ?? "")
        if isWindowsDrivePath(sample) {
          let driveRoot = root(of: sample, platform: .windows)
          out.append(HostFolderShortcut(path: driveRoot, kind: .drive(driveRoot)))
        }
      }
    }
    return out
  }

  /// Returns whether `path` is inside a macOS mounted volume directory (`/Volumes` or `/Volumes/...`).
  public static func isMountedVolumePath(_ path: String, platform: HostFolderPlatform) -> Bool {
    guard platform == .macOS else { return false }
    let trimmed = path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    return trimmed == "/Volumes" || trimmed.hasPrefix("/Volumes/")
  }

  /// Returns `true` when `paths.complete` indicates a folder that does not exist or cannot be
  /// read by the host (for example an unmounted or permission-blocked volume).
  public static func isUnreadable(_ completion: PathCompletion) -> Bool {
    completion.exact == nil && completion.entries.isEmpty
  }

  /// Normalizes trailing separators for equality comparison between displayed paths and shortcuts.
  public static func normalizedForComparison(_ path: String, platform: HostFolderPlatform) -> String {
    if isDrivesSentinel(path) { return path }
    if path.hasPrefix("~") {
      return "~"
    }
    let rootPath = root(of: path, platform: platform)
    if path == rootPath {
      return platform == .windows ? rootPath.uppercased() : rootPath
    }
    let sep = separator(of: path, platform: platform)
    var trimmed = path
    while trimmed.count > rootPath.count && trimmed.hasSuffix(String(sep)) {
      trimmed.removeLast()
    }
    return platform == .windows ? trimmed.lowercased() : trimmed
  }
}
