import Foundation
import Observation

/// A file or folder the mention list offers, by its path in the session's folder.
public struct MentionRow: Identifiable, Hashable, Sendable {
  public let path: String
  public let folder: Bool
  /// One of the files the session's tool calls read or edited.
  public let used: Bool

  public init(path: String, folder: Bool, used: Bool) {
    self.path = path
    self.folder = folder
    self.used = used
  }

  public var id: String { (folder ? "d:" : "f:") + path }

  /// What the text says for it: a file's name, or a folder's with `/` after it.
  public var name: String { FilePath.name(path) + (folder ? "/" : "") }
}

/// Timing for re-listing a folder while an `@` mention is open and has no files yet.
public struct MentionRefreshPolicy: Hashable, Sendable {
  /// Minimum interval between non-forced retries (such as query edits) while the list is empty.
  public var minRetryInterval: Duration
  /// Debounce wait after a query change before re-listing an empty folder.
  public var queryDebounce: Duration
  /// Backoff delays between automatic retries while the list stays empty; the last delay repeats.
  public var emptyRetryDelays: [Duration]

  public init(minRetryInterval: Duration, queryDebounce: Duration, emptyRetryDelays: [Duration]) {
    self.minRetryInterval = minRetryInterval
    self.queryDebounce = queryDebounce
    self.emptyRetryDelays = emptyRetryDelays
  }

  public static let `default` = MentionRefreshPolicy(
    minRetryInterval: .seconds(1),
    queryDebounce: .milliseconds(180),
    emptyRetryDelays: [.seconds(2), .seconds(3), .seconds(5)]
  )

  func retryDelay(for attempt: Int) -> Duration? {
    guard !emptyRetryDelays.isEmpty else { return nil }
    return emptyRetryDelays[min(attempt, emptyRetryDelays.count - 1)]
  }
}

/// The session folder's files, listed again each time a mention starts, so files made since show.
/// Empty results are never cached as final for an active mention: query edits, host updates, and
/// gentle backed-off retries re-check until files appear or the mention ends.
@Observable
@MainActor
public final class MentionFiles {
  public private(set) var paths: [String]?
  public private(set) var folders: [String] = []
  /// Cached path set so keystrokes do not rebuild a `Set` over large repos on the main thread.
  @ObservationIgnored private var pathSet: Set<String> = []
  /// The folder for the currently active `@` mention, or nil once forgotten.
  @ObservationIgnored private var activeFolder: String?
  /// The folder whose paths are currently stored in `paths`.
  @ObservationIgnored private var loadedFolder: String?
  /// The folder with a cached non-empty list for the active mention; empty results are not cached here.
  @ObservationIgnored private var cachedNonEmptyFolder: String?
  /// Token of the in-flight request, if any, so concurrent triggers coalesce without blocking a new mention.
  @ObservationIgnored private var inFlightToken: UInt64?
  /// A forced refresh arrived while a request for the same mention was already in flight.
  @ObservationIgnored private var pendingForceRefresh = false
  /// When the last fetch attempt completed for the active mention, for retry throttling.
  @ObservationIgnored private var lastAttemptAt: ContinuousClock.Instant?
  /// Incremented whenever a mention ends or switches folders so stale answers are ignored.
  @ObservationIgnored private var generation: UInt64 = 0
  @ObservationIgnored private var queryTask: Task<Void, Never>?

  @ObservationIgnored private let policy: MentionRefreshPolicy
  @ObservationIgnored private let now: @MainActor () -> ContinuousClock.Instant
  @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void

  public init(
    policy: MentionRefreshPolicy = .default,
    now: @escaping @MainActor () -> ContinuousClock.Instant = { .now },
    sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
  ) {
    self.policy = policy
    self.now = now
    self.sleep = sleep
  }

  /// Lists `folder`'s files when needed. Non-empty lists stay cached for the active mention unless
  /// `force` is true; empty results and failures are retried without locking the cache.
  public func load(_ client: HostClient, folder: String, force: Bool = false) async {
    if loadedFolder != folder {
      resetCachedPaths(for: folder)
    }
    activeFolder = folder

    if !force, cachedNonEmptyFolder == folder, let paths, !paths.isEmpty {
      return
    }
    if !force, let last = lastAttemptAt, now() - last < policy.minRetryInterval {
      return
    }
    if inFlightToken == generation {
      if force { pendingForceRefresh = true }
      return
    }

    let token = generation
    inFlightToken = token
    defer {
      if inFlightToken == token { inFlightToken = nil }
    }

    while !Task.isCancelled, token == generation, activeFolder == folder {
      pendingForceRefresh = false
      let fetched: FileList?
      do {
        fetched = try await client.files(folder)
      } catch {
        fetched = nil
      }
      guard !Task.isCancelled, token == generation, activeFolder == folder else { return }
      lastAttemptAt = now()

      if let list = fetched {
        let nextPaths = list.paths
        if paths != nextPaths {
          if nextPaths.isEmpty {
            self.paths = []
            self.folders = []
            self.pathSet = []
          } else {
            let (nextFolders, nextSet) = await Task.detached(priority: .userInitiated) {
              (Self.folders(of: nextPaths), Set(nextPaths))
            }.value
            guard !Task.isCancelled, token == generation, activeFolder == folder else { return }
            self.paths = nextPaths
            self.folders = nextFolders
            self.pathSet = nextSet
          }
        }
        // Only cache non-empty results so files created after opening `@` can appear without closing `@`.
        cachedNonEmptyFolder = nextPaths.isEmpty ? nil : folder
      } else {
        cachedNonEmptyFolder = nil
      }

      if !pendingForceRefresh { break }
    }
  }

  /// Loads `folder` and keeps it fresh while an `@` mention stays open: re-lists on host updates
  /// (`git.changed`, reconnect, foreground) and gently retries while the list is still empty.
  public func follow(_ client: HostClient, folder: String, updates: AsyncStream<HostUpdate>) async {
    defer {
      queryTask?.cancel()
      queryTask = nil
    }
    await load(client, folder: folder)
    guard !Task.isCancelled, activeFolder == folder else { return }

    async let hostUpdates: Void = followUpdates(client, folder: folder, updates: updates)
    async let emptyRetries: Void = retryWhileEmpty(client, folder: folder)
    _ = await (hostUpdates, emptyRetries)
  }

  private func followUpdates(_ client: HostClient, folder: String, updates: AsyncStream<HostUpdate>) async {
    for await update in updates {
      guard !Task.isCancelled, activeFolder == folder else { break }
      if Self.shouldRefresh(after: update, folder: folder) {
        await load(client, folder: folder, force: true)
      }
    }
  }

  private func retryWhileEmpty(_ client: HostClient, folder: String) async {
    var attempt = 0
    while !Task.isCancelled, activeFolder == folder, paths?.isEmpty ?? true {
      guard let delay = policy.retryDelay(for: attempt) else { break }
      var remaining = delay
      while remaining > .zero {
        do {
          try await sleep(remaining)
        } catch {
          return
        }
        guard !Task.isCancelled, activeFolder == folder, paths?.isEmpty ?? true else { return }
        guard let last = lastAttemptAt else { break }
        let elapsed = now() - last
        if elapsed >= delay {
          remaining = .zero
        } else {
          remaining = delay - max(.zero, elapsed)
        }
      }
      await load(client, folder: folder)
      attempt += 1
    }
  }

  /// Schedules a debounced re-fetch when the user edits the `@` query while no files are cached yet.
  public func queryChanged(_ client: HostClient, folder: String) {
    guard activeFolder == folder else { return }
    if cachedNonEmptyFolder == folder, let paths, !paths.isEmpty { return }
    queryTask?.cancel()
    let token = generation
    let debounce = policy.queryDebounce
    queryTask = Task { @MainActor [weak self] in
      guard let self else { return }
      if debounce > .zero {
        do {
          try await self.sleep(debounce)
        } catch {
          return
        }
      }
      guard !Task.isCancelled, self.generation == token, self.activeFolder == folder else { return }
      await self.load(client, folder: folder)
    }
  }

  /// Ends the active mention so the next `@` re-lists the folder from the host.
  public func forget() {
    generation &+= 1
    activeFolder = nil
    cachedNonEmptyFolder = nil
    lastAttemptAt = nil
    pendingForceRefresh = false
    queryTask?.cancel()
    queryTask = nil
  }

  /// Whether a host update can bring new or changed files for `folder`.
  public static func shouldRefresh(after update: HostUpdate, folder: String) -> Bool {
    switch update {
    case .connected, .foreground:
      return true
    case .resumed:
      return false
    case .event(let json):
      guard case .changed(let status)? = GitEvent(json: json) else { return false }
      return status.projectPath == folder
    }
  }

  private func resetCachedPaths(for folder: String) {
    generation &+= 1
    loadedFolder = folder
    cachedNonEmptyFolder = nil
    lastAttemptAt = nil
    pendingForceRefresh = false
    queryTask?.cancel()
    queryTask = nil
    if paths != nil { paths = nil }
    if !folders.isEmpty { folders = [] }
    pathSet = []
  }

  /// Every folder that holds one of the files.
  nonisolated public static func folders(of files: [String]) -> [String] {
    var seen = Set<String>()
    for file in files {
      var folder = FilePath.folder(file)
      while !folder.isEmpty, seen.insert(folder).inserted { folder = FilePath.folder(folder) }
    }
    return seen.sorted()
  }

  /// The rows for `query`: the session's own files that match first, then the project's files
  /// and folders, best first; with nothing typed, the session's own files alone.
  public func rows(_ query: String, used: [String], limit: Int = 30) -> [MentionRow] {
    let own = used.filter { pathSet.isEmpty || pathSet.contains($0) }
    let usedRows = own.filter { query.isEmpty || PathFilter.match(query, $0) != nil }.prefix(6)
      .map { MentionRow(path: $0, folder: false, used: true) }
    guard !query.isEmpty, let paths else { return Array(usedRows) }
    let taken = Set(usedRows.map(\.path))
    let files = PathFilter.filter(query, paths, limit: limit).matches.map { ($0, false) }
    let inFolders = PathFilter.filter(query, folders, limit: limit).matches.map { ($0, true) }
    let others = (files + inFolders)
      .sorted { $0.0.score != $1.0.score ? $0.0.score > $1.0.score : $0.0.path < $1.0.path }
      .filter { !taken.contains($0.0.path) || $0.1 }
      .prefix(limit)
      .map { MentionRow(path: $0.0.path, folder: $0.1, used: false) }
    return Array(usedRows) + others
  }

  /// The files the session's tool calls read or edited, most recent first, relative to `folder`.
  public static func used(in entries: [ThreadEntry], folder: String, limit: Int = 30) -> [String] {
    let prefix = folder.hasSuffix("/") ? folder : folder + "/"
    var seen = Set<String>()
    var used: [String] = []
    for entry in entries.reversed() {
      guard case .tool(let tool) = entry, tool.toolKind == .read || tool.toolKind == .edit else { continue }
      for location in tool.locations where location.path.hasPrefix(prefix) {
        let inside = String(location.path.dropFirst(prefix.count))
        guard seen.insert(inside).inserted else { continue }
        used.append(inside)
        if used.count >= limit { return used }
      }
    }
    return used
  }
}
