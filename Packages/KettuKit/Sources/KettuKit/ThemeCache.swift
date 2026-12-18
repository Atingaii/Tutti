import Foundation

// Per-device offline theme cache: persists this device's chosen theme ID, cached host themes,
// active theme snapshot, and local copies of mapped package assets so the chosen theme applies
// cleanly offline and on cold launch before any computer connects.

public struct KettuThemeSelectionRecord: Codable, Hashable, Sendable {
  public var selectedId: String
  public var sourceHostId: String?
  public var sourceHostName: String?
  public var updatedAt: TimeInterval

  public init(
    selectedId: String = KettuThemeConstants.builtinId,
    sourceHostId: String? = nil,
    sourceHostName: String? = nil,
    updatedAt: TimeInterval = 0
  ) {
    self.selectedId = selectedId
    self.sourceHostId = sourceHostId
    self.sourceHostName = sourceHostName
    self.updatedAt = updatedAt
  }
}

public struct KettuCachedThemesState: Hashable, Sendable {
  public var selection: KettuThemeSelectionRecord
  public var hostThemes: HostThemes
  /// Independent cached snapshot of the chosen theme so it survives offline launches even if
  /// the host list has not refreshed yet or temporarily switched to another computer.
  public var activeSnapshot: InstalledTheme?
  /// Non-nil when the chosen theme's cached file was corrupted on disk.
  public var cacheError: String?

  public init(
    selection: KettuThemeSelectionRecord = KettuThemeSelectionRecord(),
    hostThemes: HostThemes = .empty,
    activeSnapshot: InstalledTheme? = nil,
    cacheError: String? = nil
  ) {
    self.selection = selection
    self.hostThemes = hostThemes
    self.activeSnapshot = activeSnapshot
    self.cacheError = cacheError
  }

  /// Resolves the active installed theme for the current selection, or nil for built-in Kettu.
  public var resolvedActiveTheme: InstalledTheme? {
    guard selection.selectedId != KettuThemeConstants.builtinId else { return nil }
    if let match = hostThemes.installed.first(where: { $0.id == selection.selectedId }) {
      return match
    }
    if let snapshot = activeSnapshot, snapshot.id == selection.selectedId {
      return snapshot
    }
    return nil
  }
}

/// Disk-backed offline cache for theme packages and per-device selection.
public struct KettuThemeCache: Sendable {
  public let rootDirectory: URL

  private var selectionFile: URL { rootDirectory.appendingPathComponent("selection.json") }
  private var hostThemesFile: URL { rootDirectory.appendingPathComponent("host-themes.json") }
  private var packagesDirectory: URL { rootDirectory.appendingPathComponent("packages", isDirectory: true) }

  public init(rootDirectory: URL) {
    self.rootDirectory = rootDirectory
  }

  public static func defaultDirectory() -> URL {
    let base =
      FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? FileManager.default.temporaryDirectory
    return base.appendingPathComponent("Kettu/ThemesCache", isDirectory: true)
  }

  /// Loads selection, cached host themes, and the chosen theme snapshot from disk.
  public func load() -> KettuCachedThemesState {
    let decoder = JSONDecoder()
    let selection: KettuThemeSelectionRecord
    if let data = try? Data(contentsOf: selectionFile),
      let decoded = try? decoder.decode(KettuThemeSelectionRecord.self, from: data)
    {
      selection = decoded
    } else {
      selection = KettuThemeSelectionRecord()
    }

    let hostThemes: HostThemes
    if let data = try? Data(contentsOf: hostThemesFile),
      let decoded = try? decoder.decode(HostThemes.self, from: data)
    {
      hostThemes = decoded
    } else {
      hostThemes = .empty
    }

    var activeSnapshot: InstalledTheme?
    var cacheError: String?
    if selection.selectedId != KettuThemeConstants.builtinId,
      let dir = packageDirectory(for: selection.selectedId)
    {
      let snapshotURL = dir.appendingPathComponent("installed-theme.json")
      if FileManager.default.fileExists(atPath: snapshotURL.path) {
        if let data = try? Data(contentsOf: snapshotURL),
          let decoded = try? decoder.decode(InstalledTheme.self, from: data)
        {
          activeSnapshot = decoded
        } else {
          cacheError = "Cached theme snapshot could not be read."
        }
      }
    }

    return KettuCachedThemesState(
      selection: selection,
      hostThemes: hostThemes,
      activeSnapshot: activeSnapshot,
      cacheError: cacheError)
  }

  public func saveSelection(_ selection: KettuThemeSelectionRecord) throws {
    try ensureDirectory(rootDirectory)
    let data = try JSONEncoder().encode(selection)
    try data.write(to: selectionFile, options: [.atomic])
  }

  public func saveHostThemes(_ themes: HostThemes) throws {
    try ensureDirectory(rootDirectory)
    let data = try JSONEncoder().encode(themes)
    try data.write(to: hostThemesFile, options: [.atomic])
  }

  /// Saves a full snapshot of an installed theme into its per-theme package folder on disk.
  public func saveThemeSnapshot(_ theme: InstalledTheme) throws {
    guard let dir = packageDirectory(for: theme.id) else {
      throw ThemeFileError(code: "unsafe-path", file: theme.id, line: 1)
    }
    try ensureDirectory(dir)
    let data = try JSONEncoder().encode(theme)
    try data.write(to: dir.appendingPathComponent("installed-theme.json"), options: [.atomic])
  }

  /// Writes one validated package asset (`assets/...`) into the theme's offline cache directory.
  @discardableResult
  public func saveAsset(_ data: Data, themeId: String, relativePath: String) throws -> URL {
    guard let destination = resolvedAssetFileURL(themeId: themeId, relativePath: relativePath) else {
      throw ThemeFileError(code: "unsafe-path", file: relativePath, line: 1)
    }
    try ensureDirectory(destination.deletingLastPathComponent())
    try data.write(to: destination, options: [.atomic])
    return destination
  }

  /// Returns the cached local file URL for `relativePath` (`assets/...`) if it exists on disk.
  public func assetURL(themeId: String, relativePath: String) -> URL? {
    guard let url = resolvedAssetFileURL(themeId: themeId, relativePath: relativePath) else { return nil }
    return FileManager.default.fileExists(atPath: url.path) ? url : nil
  }

  /// Returns all existing cached local URLs for a list of package-relative asset paths.
  public func cachedAssets(themeId: String, paths: [String]) -> [String: URL] {
    var result: [String: URL] = [:]
    for path in paths {
      if let normalized = KettuThemePath.normalizeAssetPath(path),
        let url = assetURL(themeId: themeId, relativePath: normalized)
      {
        result[normalized] = url
      }
    }
    return result
  }

  /// Removes cached package directories whose theme IDs are not in `keeping`.
  public func prunePackages(keeping activeIds: Set<String>) {
    guard
      let entries = try? FileManager.default.contentsOfDirectory(
        at: packagesDirectory, includingPropertiesForKeys: nil)
    else { return }
    for entry in entries {
      let id = entry.lastPathComponent
      if !activeIds.contains(id) {
        try? FileManager.default.removeItem(at: entry)
      }
    }
  }

  /// Removes a single theme's cached package folder and assets.
  public func removePackage(themeId: String) {
    guard let dir = packageDirectory(for: themeId) else { return }
    try? FileManager.default.removeItem(at: dir)
  }

  private func packageDirectory(for themeId: String) -> URL? {
    guard KettuThemePath.isValidThemeId(themeId), themeId != KettuThemeConstants.builtinId else { return nil }
    return packagesDirectory.appendingPathComponent(themeId, isDirectory: true)
  }

  private func resolvedAssetFileURL(themeId: String, relativePath: String) -> URL? {
    guard let dir = packageDirectory(for: themeId),
      let normalized = KettuThemePath.normalizeAssetPath(relativePath)
    else { return nil }
    let base = dir.standardizedFileURL
    let candidate = normalized.split(separator: "/").reduce(base) { partial, part in
      partial.appendingPathComponent(String(part))
    }.standardizedFileURL
    let basePrefix = base.path.hasSuffix("/") ? base.path : base.path + "/"
    guard candidate.path.hasPrefix(basePrefix) else { return nil }
    return candidate
  }

  private func ensureDirectory(_ url: URL) throws {
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  }
}

// MARK: App Group Notification Sound Snapshot (shared with KettuNotifications)

/// Staged notification sound filenames per scenario written by the main app to the App Group
/// container (`Library/Sounds/`) so the notification service extension can attach theme sounds.
public struct ThemeNotificationSoundsSnapshot: Codable, Hashable, Sendable {
  public var themeId: String
  /// Map from `KettuNotificationSoundScenario.rawValue` to filename inside `Library/Sounds/`.
  public var files: [String: String]

  public init(themeId: String = KettuThemeConstants.builtinId, files: [String: String] = [:]) {
    self.themeId = themeId
    self.files = files
  }

  public func soundFilename(for kind: PushNotice.Kind) -> String? {
    let scenario: KettuNotificationSoundScenario? =
      switch kind {
      case .permission: .approval
      case .turnEnded, .routineEnded: .turnEnded
      case .error, .routinePaused: .error
      case .planLimit, .deviceRequest, .deviceJoined: nil
      }
    guard let scenario, let name = files[scenario.rawValue], !name.isEmpty,
      !name.contains("/"), !name.contains("..")
    else { return nil }
    return name
  }
}

extension AppGroupFile where Value == ThemeNotificationSoundsSnapshot {
  public static func themeNotificationSounds(in folder: URL) -> AppGroupFile<ThemeNotificationSoundsSnapshot> {
    AppGroupFile(
      url: folder.appendingPathComponent("theme-sounds.json"),
      protection: .completeFileProtectionUntilFirstUserAuthentication)
  }
}
