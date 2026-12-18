import CryptoKit
import KettuKit
import Observation
import SwiftUI

/// The Files page's state: the project's files, their uncommitted changes, which folders are
/// open, and what the filter or the content search found.
@Observable
final class FilesModel {
  enum Search {
    case idle
    case searching(String)
    case done(String, FileSearch)
    case failed(String, String)
  }

  let host: HostModel
  let projectPath: String
  private let watch: GitWatch
  private(set) var list: FileList?
  private(set) var tree = FileTree(paths: [])
  private(set) var failure: String?
  /// Uncommitted changes by project-relative path, deleted files included.
  private(set) var changes: [String: ChangeStatus] = [:]
  var expanded: Set<String> = [] {
    didSet { Self.saved[key]?.expanded = expanded }
  }
  /// Files and folders whose name starts with a dot.
  var showHidden = UserDefaults.standard.object(forKey: "files.showHidden") as? Bool ?? true {
    didSet {
      UserDefaults.standard.set(showHidden, forKey: "files.showHidden")
      Task { await rebuildTree() }
    }
  }
  /// Files and folders ignored by `.gitignore`.
  var showIgnored = UserDefaults.standard.object(forKey: "files.showIgnored") as? Bool ?? false {
    didSet {
      UserDefaults.standard.set(showIgnored, forKey: "files.showIgnored")
      Task {
        await rebuildTree()
        if showIgnored {
          await loadExpandedIgnoredFolders(force: false)
        }
      }
    }
  }
  /// Lazy `files.listFolder` snapshots keyed by ignored folder path.
  private(set) var folderReads: [String: FolderList] = [:]
  /// Ignored folders currently being loaded via `files.listFolder`.
  private(set) var loadingFolders: Set<String> = []
  /// Per-folder read errors keyed by ignored folder path.
  private(set) var folderReadErrors: [String: String] = [:]
  /// Monotonic counter bumped whenever `folderReads` updates so path filtering refreshes cleanly.
  private(set) var folderReadsVersion = 0
  var query = ""
  private(set) var filtered: (matches: [PathMatch], total: Int)?
  private(set) var search: Search = .idle
  /// The row revealed from elsewhere, filled as selected.
  private(set) var selected: String?
  /// Bumped to scroll the selected row into view.
  private(set) var revealCount = 0

  /// A filter that matches more shows the best ones; typing more finds the rest.
  static let filterLimit = 1000

  /// What each project's page last read, kept in memory and in the caches folder, so the tree
  /// shows while the host is away.
  private struct Saved {
    var list: FileList
    var tree: FileTree
    var changes: [String: ChangeStatus]
    var expanded: Set<String>
    var folderReads: [String: FolderList]
    var showHidden: Bool
    var showIgnored: Bool
  }

  @ObservationIgnored private static var saved: [String: Saved] = [:]

  private var key: String { "\(host.id)\n\(projectPath)" }

  init(host: HostModel, projectPath: String) {
    self.host = host
    self.projectPath = projectPath
    watch = GitWatch(client: host.client, projectPath: projectPath)
    if let saved = Self.saved[key] {
      list = saved.list
      changes = saved.changes
      expanded = saved.expanded
      folderReads = saved.folderReads
      if saved.showHidden == showHidden && saved.showIgnored == showIgnored {
        tree = saved.tree
      } else {
        tree = Self.buildTree(
          from: saved.list,
          changes: saved.changes,
          showHidden: showHidden,
          showIgnored: showIgnored,
          folderReads: saved.folderReads
        )
      }
    }
  }

  /// The host is away, not just connecting: the page shows what it read before.
  var offline: Bool {
    switch host.state {
    case .hostOffline, .unreachable: true
    default: false
    }
  }

  /// Merges deleted git paths and builds `FileTree` off the main thread (including empty folders,
  /// ignored files, and lazily loaded ignored folders) so large repositories stay responsive.
  private nonisolated static func buildTree(
    from list: FileList,
    changes: [String: ChangeStatus],
    showHidden: Bool,
    showIgnored: Bool,
    folderReads: [String: FolderList]
  ) -> FileTree {
    let existing = Set(list.paths)
    let deleted = changes.compactMap { $0.value == .deleted && !existing.contains($0.key) ? $0.key : nil }
    let paths = deleted.isEmpty ? list.paths : list.paths + deleted
    return FileTree(
      paths: paths,
      folders: list.folders,
      ignoredPaths: showIgnored ? list.ignored : [],
      ignoredFolders: showIgnored ? list.ignoredFolders : [],
      folderReads: showIgnored ? folderReads : [:],
      showHidden: showHidden
    )
  }

  /// Collects all currently loaded file paths eligible for path filtering and sibling media paging.
  private nonisolated static func filterablePaths(
    _ list: FileList,
    showHidden: Bool,
    showIgnored: Bool,
    folderReads: [String: FolderList]
  ) -> [String] {
    var result: [String] = []
    var seen: Set<String> = []
    let visible: (String) -> Bool = { path in
      !path.isEmpty && (showHidden || !FilePath.isHidden(path))
    }

    for path in list.paths where visible(path) && seen.insert(path).inserted {
      result.append(path)
    }
    if showIgnored {
      for path in list.ignored where visible(path) && seen.insert(path).inserted {
        result.append(path)
      }
      let ignoredRoots = list.ignoredFolders.filter(visible)
      if !ignoredRoots.isEmpty {
        for (folder, read) in folderReads
        where ignoredRoots.contains(where: { FilePath.isWithin(folder, folder: $0) }) {
          for path in read.files where visible(path) && seen.insert(path).inserted {
            result.append(path)
          }
        }
      }
    }
    return result
  }

  private func rebuildTree() async {
    guard let list else { return }
    let changes = self.changes
    let showHidden = self.showHidden
    let showIgnored = self.showIgnored
    let folderReads = self.folderReads
    tree = await Task.detached(priority: .userInitiated) {
      Self.buildTree(
        from: list,
        changes: changes,
        showHidden: showHidden,
        showIgnored: showIgnored,
        folderReads: folderReads
      )
    }.value
    save()
  }

  /// Whether turning on `showIgnored` can reveal git-ignored entries hidden by the current filter.
  var hasFilterableIgnoredEntries: Bool {
    guard !showIgnored, let list else { return false }
    return list.hasIgnoredEntries
  }

  /// Whether turning on `showHidden` can reveal dot-prefixed entries hidden by the current filter.
  var hasFilterableHiddenEntries: Bool {
    guard !showHidden, let list else { return false }
    let normalHasHidden =
      list.paths.contains(where: FilePath.isHidden)
      || list.folders.contains(where: FilePath.isHidden)
      || changes.contains { $0.value == .deleted && FilePath.isHidden($0.key) }
    if normalHasHidden { return true }
    let ignoredHasHidden =
      list.ignored.contains(where: FilePath.isHidden)
      || list.ignoredFolders.contains(where: FilePath.isHidden)
    guard ignoredHasHidden else { return false }
    if showIgnored { return true }
    let hasVisibleNonHiddenIgnored =
      list.ignored.contains { !FilePath.isHidden($0) }
      || list.ignoredFolders.contains { !FilePath.isHidden($0) }
    return !hasVisibleNonHiddenIgnored
  }

  private func pruneFolderReads(for list: FileList) {
    guard !folderReads.isEmpty || !folderReadErrors.isEmpty else { return }
    let roots = list.ignoredFolders
    var changed = false
    for folder in Array(folderReads.keys) {
      let valid = expanded.contains(folder) && roots.contains(where: { FilePath.isWithin(folder, folder: $0) })
      if !valid {
        folderReads.removeValue(forKey: folder)
        changed = true
      }
    }
    for folder in Array(folderReadErrors.keys) {
      if !roots.contains(where: { FilePath.isWithin(folder, folder: $0) }) {
        folderReadErrors.removeValue(forKey: folder)
      }
    }
    if changed { folderReadsVersion += 1 }
  }

  /// Lazily reads direct children of an ignored folder (or nested subfolder inside one).
  func loadFolder(_ folder: String, force: Bool = false) async {
    guard showIgnored, !offline else { return }
    guard force || folderReads[folder] == nil else { return }
    guard !loadingFolders.contains(folder) else { return }
    loadingFolders.insert(folder)
    folderReadErrors[folder] = nil
    defer { loadingFolders.remove(folder) }
    do {
      let read = try await host.client.listFolder(projectPath, path: folder)
      guard showIgnored else { return }
      folderReads[folder] = read
      folderReadsVersion += 1
      await rebuildTree()
    } catch let error as HostRequestError where error.code == "unknown_method" {
      folderReads[folder] = FolderList(files: [], folders: [], truncated: false)
      folderReadsVersion += 1
    } catch {
      folderReadErrors[folder] = host.words(for: error) ?? error.localizedDescription
    }
  }

  private func loadExpandedIgnoredFolders(force: Bool) async {
    guard showIgnored, !offline else { return }
    let ordered = expanded.sorted { $0.count < $1.count }
    for folder in ordered where tree.isLazyIgnoredFolder(folder) {
      if force || folderReads[folder] == nil {
        await loadFolder(folder, force: force)
      }
    }
  }

  private nonisolated struct Stored: Codable, Sendable {
    var list: FileList
    var changes: [String: ChangeStatus]
    var expanded: Set<String>
  }

  /// Where the file trees are kept, one file per project.
  static let storeFolder = URL.cachesDirectory.appending(path: "ProjectFiles", directoryHint: .isDirectory)

  private var storeURL: URL {
    let name = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
    return Self.storeFolder.appending(path: "\(name).json")
  }

  private func save() {
    guard let list else { return }
    Self.saved[key] = Saved(
      list: list,
      tree: tree,
      changes: changes,
      expanded: expanded,
      folderReads: folderReads,
      showHidden: showHidden,
      showIgnored: showIgnored
    )
    let stored = Stored(list: list, changes: changes, expanded: expanded)
    let url = storeURL
    Task.detached(priority: .utility) {
      try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try? JSONEncoder().encode(stored).write(to: url, options: .atomic)
    }
  }

  /// What an earlier launch read, before the host answers.
  private func restore() async {
    let url = storeURL
    guard
      let stored = await Task.detached(operation: { () -> Stored? in
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Stored.self, from: data)
      }).value, list == nil
    else { return }
    changes = stored.changes
    expanded = stored.expanded
    list = stored.list
    await rebuildTree()
  }

  func collapseAll() { expanded = [] }

  var treeRows: [FileTree.Row] { tree.rows(open: expanded) }

  /// The folders that hold a change somewhere inside, for their dot.
  var changedFolders: Set<String> {
    var folders: Set<String> = []
    for path in changes.keys {
      var folder = FilePath.folder(path)
      while !folder.isEmpty, folders.insert(folder).inserted { folder = FilePath.folder(folder) }
    }
    return folders
  }

  /// Reads the list and the changes, as when the page opens or is pulled to refresh; this also
  /// shows the edits made outside an agent, which the host does not report.
  func load() async {
    if list == nil { await restore() }
    await loadList()
    do {
      try await showChanges(watch.status())
    } catch {
      // The tree shows without the letters when the repository cannot be read; while the host is
      // away it keeps the ones it had.
      if !offline { changes = [:] }
    }
  }

  private func loadList() async {
    do {
      let list = try await host.client.files(projectPath)
      self.list = list
      pruneFolderReads(for: list)
      await rebuildTree()
      if showIgnored {
        await loadExpandedIgnoredFolders(force: true)
      }
      failure = nil
    } catch {
      failure = error.localizedDescription
    }
  }

  private func showChanges(_ status: GitStatus) async throws {
    guard status.repo != nil else {
      changes = [:]
      return
    }
    var changes: [String: ChangeStatus] = [:]
    for file in try await host.client.gitChanges(projectPath) {
      if let path = status.projectRelative(file.path) { changes[path] = file.status }
    }
    let hadDeleted = self.changes.values.contains(.deleted) || changes.values.contains(.deleted)
    self.changes = changes
    if hadDeleted { await rebuildTree() } else { save() }
  }

  /// Reads the list and the changes again whenever the project's repository changes, and after a
  /// reconnect and back in the foreground.
  func follow() async {
    for await update in host.updates() {
      do {
        guard let status = try await watch.status(after: update) else { continue }
        await loadList()
        try await showChanges(status)
      } catch {
        if !offline { changes = [:] }
      }
    }
  }

  func stopWatching() {
    let watch = watch
    Task { try? await watch.stop() }
  }

  func toggle(_ folder: String) {
    if expanded.contains(folder) {
      expanded.remove(folder)
    } else {
      expanded.insert(folder)
      if showIgnored, tree.isLazyIgnoredFolder(folder), folderReads[folder] == nil {
        Task { await loadFolder(folder) }
      }
    }
  }

  /// Shows a file in the tree: its folders open, the filter cleared, and the row selected.
  func reveal(_ path: String) {
    query = ""
    let ancestors = FilePath.foldersAbove(path)
    expanded.formUnion(ancestors)
    selected = path
    revealCount += 1
    if showIgnored {
      let unread = ancestors.filter { tree.isLazyIgnoredFolder($0) && folderReads[$0] == nil }
      if !unread.isEmpty {
        Task {
          for folder in unread {
            await loadFolder(folder)
          }
        }
      }
    }
  }

  /// The words to search the contents for when the query starts with `?`, or with the full-width
  /// `？` a Chinese keyboard types; nil when the query is a filter.
  static func searchText(_ query: String) -> String? {
    guard let first = query.first, first == "?" || first == "？" else { return nil }
    return query.dropFirst().trimmingCharacters(in: .whitespaces)
  }

  /// Follows what is typed: a filter at once, a `?` search after a pause in the typing.
  func update(for query: String) async {
    guard let list else { return }
    if let text = Self.searchText(query) {
      filtered = nil
      guard !text.isEmpty else {
        search = .idle
        return
      }
      try? await Task.sleep(for: .milliseconds(250))
      if Task.isCancelled { return }
      search = .searching(text)
      do {
        let result = try await host.client.searchFiles(projectPath, query: text)
        if !Task.isCancelled { search = .done(text, result) }
      } catch {
        if !Task.isCancelled { search = .failed(text, error.localizedDescription) }
      }
    } else {
      search = .idle
      let text = query.trimmingCharacters(in: .whitespaces)
      guard !text.isEmpty else {
        filtered = nil
        return
      }
      let limit = Self.filterLimit
      let showHidden = self.showHidden
      let showIgnored = self.showIgnored
      let folderReads = self.folderReads
      let result = await Task.detached {
        let candidates = Self.filterablePaths(
          list,
          showHidden: showHidden,
          showIgnored: showIgnored,
          folderReads: folderReads
        )
        return PathFilter.filter(text, candidates, limit: limit)
      }.value
      if !Task.isCancelled { filtered = result }
    }
  }

  /// The pictures and videos in a file's folder, in the tree's order, for the viewer to page through.
  func mediaBeside(_ path: String) -> [String] {
    guard let list else { return [] }
    let folder = FilePath.folder(path)
    return Self.filterablePaths(list, showHidden: showHidden, showIgnored: showIgnored, folderReads: folderReads)
      .filter { FilePath.folder($0) == folder && [.image, .video].contains(FilePath.mediaKind($0)) }
      .sorted { FilePath.name($0).lowercased() < FilePath.name($1).lowercased() }
  }

  /// Direct file and subfolder names inside `folder` (empty string for project root) for duplicate checks.
  func existingNames(in folder: String) -> Set<String> {
    var names: Set<String> = []
    let prefix = folder.isEmpty ? "" : folder + "/"
    func collect(_ paths: [String]) {
      for path in paths {
        guard path.hasPrefix(prefix) else { continue }
        let rest = path.dropFirst(prefix.count)
        if let slash = rest.firstIndex(of: "/") {
          names.insert(String(rest[..<slash]))
        } else if !rest.isEmpty {
          names.insert(String(rest))
        }
      }
    }
    if let list {
      collect(list.paths)
      collect(list.folders)
      collect(list.ignored)
      collect(list.ignoredFolders)
    }
    if let read = folderReads[folder] {
      collect(read.files)
      collect(read.folders)
    }
    return names
  }

  /// Creates an empty file or folder inside `folder`, reloads the tree, and returns its project-relative path.
  func createItem(in folder: String, name: String, isFolder: Bool) async throws -> String {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let relative = folder.isEmpty ? trimmed : "\(folder)/\(trimmed)"
    try await host.client.createFile(projectPath, path: relative, folder: isFolder)
    if !folder.isEmpty { expanded.formUnion(FilePath.foldersAbove(relative)) }
    if isFolder { expanded.insert(relative) }
    await load()
    return relative
  }

  /// Renames a file or folder in place (keeping the same parent directory) and reloads the tree.
  func renameItem(at path: String, to newName: String) async throws -> String {
    let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
    let parent = FilePath.folder(path)
    let target = parent.isEmpty ? trimmed : "\(parent)/\(trimmed)"
    guard target != path else { return path }
    try await host.client.renameFile(projectPath, from: path, to: target)
    if expanded.remove(path) != nil { expanded.insert(target) }
    await load()
    return target
  }

  /// Deletes a file or folder (moving to Trash by default, or permanently when `permanently` is true).
  func deleteItem(at path: String, permanently: Bool = false) async throws {
    try await host.client.deleteFiles(projectPath, paths: [path], permanently: permanently)
    expanded.remove(path)
    await load()
  }
}
