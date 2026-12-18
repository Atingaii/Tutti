import CryptoKit
import Foundation
import Synchronization
import os

/// Per-host cache and in-flight request coalescer for artifact lists, version metadata, and
/// immutable version files.
///
/// Immutable version files (`artifacts.file`) and versioned contents (`artifacts.read` with an
/// explicit version) never change once written, so they are cached in a bounded memory LRU (and
/// optionally in a bounded on-disk LRU cache). Artifact lists (`artifacts.list`) are cached for a
/// freshness window and invalidated immediately on `artifacts.changed`, `artifacts.version`,
/// reconnects, or local mutations.
///
/// Concurrent callers for the same resource share a single underlying RPC. Cancelling one caller's
/// task immediately cancels only that caller without disturbing other waiters; the underlying RPC
/// is cancelled only once the last active waiter cancels.
public final class ArtifactCache: Sendable {
  public struct Limits: Sendable {
    /// Total bytes kept in memory for immutable version files.
    public var maxMemoryFileBytes: Int
    /// Maximum number of immutable version files kept in memory.
    public var maxMemoryFileCount: Int
    /// Total bytes kept on disk for immutable version files when `diskFolder` is configured.
    public var maxDiskFileBytes: Int
    /// Total estimated bytes kept in memory for immutable `ArtifactContent` entries.
    public var maxMemoryContentBytes: Int
    /// Maximum number of `ArtifactContent` entries kept in memory.
    public var maxMemoryContentCount: Int
    /// How long a cached `artifacts.list` remains fresh without an invalidation event.
    public var listFreshness: TimeInterval

    public init(
      maxMemoryFileBytes: Int = 32 * 1024 * 1024,
      maxMemoryFileCount: Int = 256,
      maxDiskFileBytes: Int = 64 * 1024 * 1024,
      maxMemoryContentBytes: Int = 8 * 1024 * 1024,
      maxMemoryContentCount: Int = 64,
      listFreshness: TimeInterval = 60
    ) {
      self.maxMemoryFileBytes = maxMemoryFileBytes
      self.maxMemoryFileCount = maxMemoryFileCount
      self.maxDiskFileBytes = maxDiskFileBytes
      self.maxMemoryContentBytes = maxMemoryContentBytes
      self.maxMemoryContentCount = maxMemoryContentCount
      self.listFreshness = listFreshness
    }
  }

  /// Root directory under Caches where per-host immutable artifact files are stored.
  public static var defaultDiskRoot: URL {
    URL.cachesDirectory.appending(path: "ArtifactFiles", directoryHint: .isDirectory)
  }

  /// Per-host directory under `root`, hashed so host identifiers never form path components.
  public static func diskFolder(for hostId: String, under root: URL = defaultDiskRoot) -> URL {
    let digest = SHA256.hash(data: Data(hostId.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    return root.appending(path: digest, directoryHint: .isDirectory)
  }

  private struct FileKey: Hashable, Sendable {
    var id: String
    var version: Int
    var path: String
  }

  private struct ContentKey: Hashable, Sendable {
    var id: String
    var version: Int
  }

  private struct LatestContentKey: Hashable, Sendable {
    var id: String
    var generation: UInt64
  }

  private struct ListFlightKey: Hashable, Sendable {
    var deleted: Bool
    var generation: UInt64
  }

  private struct CachedList: Sendable {
    var items: [ArtifactSummary]
    var fetchedAt: Date
  }

  /// Coalesced in-flight operation; all mutable properties are protected by `ArtifactCache.state`.
  private final class Flight<Value: Sendable>: @unchecked Sendable {
    var task: Task<Void, Never>?
    var active: Set<UUID> = []
    var continuations: [UUID: CheckedContinuation<Value, any Error>] = [:]
    var result: Result<Value, any Error>?
  }

  /// Doubly-linked O(1) LRU cache bounded by both total byte cost and item count.
  /// Accessed only while holding `ArtifactCache.state`.
  private final class BoundedByteCache<Key: Hashable, Value> {
    private final class Node {
      let key: Key
      var value: Value
      var bytes: Int
      var prev: Node?
      var next: Node?

      init(key: Key, value: Value, bytes: Int) {
        self.key = key
        self.value = value
        self.bytes = bytes
      }
    }

    let maxBytes: Int
    let maxCount: Int
    private var map: [Key: Node] = [:]
    private var head: Node?
    private var tail: Node?
    private(set) var totalBytes = 0

    var count: Int { map.count }

    init(maxBytes: Int, maxCount: Int) {
      self.maxBytes = maxBytes
      self.maxCount = maxCount
    }

    func get(_ key: Key) -> Value? {
      guard let node = map[key] else { return nil }
      moveToHead(node)
      return node.value
    }

    func set(_ key: Key, value: Value, bytes: Int) {
      if let existing = map.removeValue(forKey: key) {
        unlink(existing)
        totalBytes -= existing.bytes
      }
      guard bytes >= 0, bytes <= maxBytes, maxCount > 0 else { return }
      let node = Node(key: key, value: value, bytes: bytes)
      map[key] = node
      insertAtHead(node)
      totalBytes += bytes
      while totalBytes > maxBytes || map.count > maxCount, let oldest = tail {
        map.removeValue(forKey: oldest.key)
        unlink(oldest)
        totalBytes -= oldest.bytes
      }
    }

    func remove(where predicate: (Key) -> Bool) {
      let keys = map.keys.filter(predicate)
      for key in keys {
        if let node = map.removeValue(forKey: key) {
          unlink(node)
          totalBytes -= node.bytes
        }
      }
    }

    func removeAll() {
      map.removeAll()
      head = nil
      tail = nil
      totalBytes = 0
    }

    private func insertAtHead(_ node: Node) {
      node.prev = nil
      node.next = head
      head?.prev = node
      head = node
      if tail == nil { tail = node }
    }

    private func moveToHead(_ node: Node) {
      guard head !== node else { return }
      unlink(node)
      insertAtHead(node)
    }

    private func unlink(_ node: Node) {
      let prev = node.prev
      let next = node.next
      if let prev { prev.next = next } else { head = next }
      if let next { next.prev = prev } else { tail = prev }
      node.prev = nil
      node.next = nil
    }
  }

  private struct State {
    var liveList: CachedList?
    var deletedList: CachedList?
    var liveGeneration: UInt64 = 0
    var deletedGeneration: UInt64 = 0
    var listFlights: [ListFlightKey: Flight<[ArtifactSummary]>] = [:]

    var fileCache: BoundedByteCache<FileKey, Data>
    var fileFlights: [FileKey: Flight<Data>] = [:]
    var diskGeneration: UInt64 = 0

    var contentCache: BoundedByteCache<ContentKey, ArtifactContent>
    var contentFlights: [ContentKey: Flight<ArtifactContent>] = [:]
    var latestContentFlights: [LatestContentKey: Flight<ArtifactContent>] = [:]
    var contentGeneration: [String: UInt64] = [:]

    init(limits: Limits) {
      fileCache = BoundedByteCache(maxBytes: limits.maxMemoryFileBytes, maxCount: limits.maxMemoryFileCount)
      contentCache = BoundedByteCache(maxBytes: limits.maxMemoryContentBytes, maxCount: limits.maxMemoryContentCount)
    }
  }

  public let limits: Limits
  public let diskFolder: URL?
  private let now: @Sendable () -> Date
  private let state: Mutex<State>
  private let diskQueue = DispatchQueue(label: "sh.kettu.artifact-cache", qos: .utility)

  public init(
    limits: Limits = Limits(),
    diskFolder: URL? = nil,
    now: @escaping @Sendable () -> Date = { .now }
  ) {
    self.limits = limits
    self.diskFolder = diskFolder
    self.now = now
    state = Mutex(State(limits: limits))
  }

  // MARK: Lists

  /// Returns a cached `artifacts.list` when fresh, otherwise coalesces concurrent requests into a
  /// single RPC. Setting `forceRefresh` bypasses any cached entry and starts a fresh generation.
  public func list(
    deleted: Bool,
    forceRefresh: Bool = false,
    fetch: @escaping @Sendable () async throws -> [ArtifactSummary]
  ) async throws -> [ArtifactSummary] {
    if Task.isCancelled { throw CancellationError() }
    let currentTime = now()
    let freshness = limits.listFreshness

    let key: ListFlightKey = state.withLock { state in
      if forceRefresh {
        if deleted {
          state.deletedList = nil
          state.deletedGeneration &+= 1
        } else {
          state.liveList = nil
          state.liveGeneration &+= 1
        }
      }
      let generation = deleted ? state.deletedGeneration : state.liveGeneration
      return ListFlightKey(deleted: deleted, generation: generation)
    }

    return try await coalesced(
      slot: Self.listSlot,
      key: key,
      cached: { state in
        guard !forceRefresh else { return nil }
        let entry = deleted ? state.deletedList : state.liveList
        guard let entry, currentTime.timeIntervalSince(entry.fetchedAt) < freshness else { return nil }
        return entry.items
      },
      operation: fetch,
      store: { [now] state, items in
        let currentGeneration = deleted ? state.deletedGeneration : state.liveGeneration
        guard currentGeneration == key.generation else { return }
        let cached = CachedList(items: items, fetchedAt: now())
        if deleted {
          state.deletedList = cached
        } else {
          state.liveList = cached
        }
      }
    )
  }

  /// Marks both live and deleted artifact lists stale so the next read fetches from the host.
  /// In-flight requests from an earlier generation will not overwrite the fresh cache.
  public func invalidateLists() {
    state.withLock { state in
      state.liveList = nil
      state.deletedList = nil
      state.liveGeneration &+= 1
      state.deletedGeneration &+= 1
    }
  }

  /// Drops cached `ArtifactContent` metadata for `id` (e.g. after rename) and invalidates lists.
  public func invalidateContent(id: String) {
    state.withLock { state in
      state.contentGeneration[id, default: 0] &+= 1
      state.contentCache.remove { $0.id == id }
      state.liveList = nil
      state.deletedList = nil
      state.liveGeneration &+= 1
      state.deletedGeneration &+= 1
    }
  }

  // MARK: Version content (`artifacts.read`)

  /// Stores an already-fetched `ArtifactContent` under its immutable version key.
  public func remember(_ content: ArtifactContent, for id: String) {
    let cost = Self.estimatedBytes(content)
    state.withLock { state in
      state.contentCache.set(ContentKey(id: id, version: content.version), value: content, bytes: cost)
    }
  }

  /// Returns cached `ArtifactContent` for an explicit `version` or coalesces concurrent reads.
  /// Reads with `version == nil` (latest) coalesce within the current list generation and populate
  /// the immutable version cache with the returned version.
  public func content(
    id: String,
    version: Int?,
    fetch: @escaping @Sendable () async throws -> ArtifactContent
  ) async throws -> ArtifactContent {
    if Task.isCancelled { throw CancellationError() }
    let startContentGen = state.withLock { $0.contentGeneration[id, default: 0] }

    if let version {
      let key = ContentKey(id: id, version: version)
      return try await coalesced(
        slot: Self.contentSlot,
        key: key,
        cached: { state in state.contentCache.get(key) },
        operation: fetch,
        store: { state, content in
          guard state.contentGeneration[id, default: 0] == startContentGen else { return }
          state.contentCache.set(
            ContentKey(id: id, version: content.version), value: content, bytes: Self.estimatedBytes(content))
        }
      )
    }

    let listGen = state.withLock { $0.liveGeneration }
    let key = LatestContentKey(id: id, generation: listGen)
    return try await coalesced(
      slot: Self.latestContentSlot,
      key: key,
      cached: { _ in nil },
      operation: fetch,
      store: { state, content in
        guard state.contentGeneration[id, default: 0] == startContentGen else { return }
        state.contentCache.set(
          ContentKey(id: id, version: content.version), value: content, bytes: Self.estimatedBytes(content))
      }
    )
  }

  // MARK: Immutable version files (`artifacts.file`)

  /// Returns cached bytes for `(id, version, path)` from memory or disk, otherwise coalesces
  /// concurrent requests into a single `artifacts.file` RPC.
  public func file(
    id: String,
    version: Int,
    path: String,
    fetch: @escaping @Sendable () async throws -> Data
  ) async throws -> Data {
    if Task.isCancelled { throw CancellationError() }
    let key = FileKey(id: id, version: version, path: path)
    let startDiskGen = state.withLock { $0.diskGeneration }

    return try await coalesced(
      slot: Self.fileSlot,
      key: key,
      cached: { state in state.fileCache.get(key) },
      operation: { [self] in
        if let diskFile = self.diskFileURL(for: key) {
          let cached: Data? = await Task.detached(priority: .utility) {
            try? Data(contentsOf: diskFile)
          }.value
          if let cached {
            try Task.checkCancellation()
            self.touchDiskFile(diskFile, diskGeneration: startDiskGen)
            return cached
          }
        }
        try Task.checkCancellation()
        let data = try await fetch()
        self.writeDiskFile(data, for: key, diskGeneration: startDiskGen)
        return data
      },
      store: { state, data in
        guard state.diskGeneration == startDiskGen else { return }
        state.fileCache.set(key, value: data, bytes: data.count)
      }
    )
  }

  // MARK: Memory & disk lifecycle

  /// Drops all in-memory caches (e.g. on a system memory warning) while keeping disk files intact.
  public func clearMemory() {
    state.withLock { state in
      state.fileCache.removeAll()
      state.contentCache.removeAll()
      state.liveList = nil
      state.deletedList = nil
      state.liveGeneration &+= 1
      state.deletedGeneration &+= 1
    }
  }

  /// Clears both memory and on-disk caches for this host without blocking the caller.
  public func clearAll() {
    let target = invalidateAllState()
    guard let target else { return }
    diskQueue.async { Self.removeDiskFolder(target) }
  }

  /// Clears both memory and on-disk caches and waits for the disk removal to finish.
  public func clearAllAndWait() {
    let target = invalidateAllState()
    guard let target else { return }
    diskQueue.sync { Self.removeDiskFolder(target) }
  }

  /// Drains pending background disk writes, for deterministic testing.
  func flushDiskNow() {
    diskQueue.sync {}
  }

  var memoryFileBytes: Int { state.withLock { $0.fileCache.totalBytes } }
  var memoryFileCount: Int { state.withLock { $0.fileCache.count } }
  var memoryContentCount: Int { state.withLock { $0.contentCache.count } }

  // MARK: Coalescing engine

  private struct FlightSlot<Key: Hashable & Sendable, Value: Sendable>: Sendable {
    let get: @Sendable (inout State, Key) -> Flight<Value>?
    let set: @Sendable (inout State, Key, Flight<Value>?) -> Void
  }

  private static var listSlot: FlightSlot<ListFlightKey, [ArtifactSummary]> {
    FlightSlot(get: { $0.listFlights[$1] }, set: { $0.listFlights[$1] = $2 })
  }

  private static var contentSlot: FlightSlot<ContentKey, ArtifactContent> {
    FlightSlot(get: { $0.contentFlights[$1] }, set: { $0.contentFlights[$1] = $2 })
  }

  private static var latestContentSlot: FlightSlot<LatestContentKey, ArtifactContent> {
    FlightSlot(get: { $0.latestContentFlights[$1] }, set: { $0.latestContentFlights[$1] = $2 })
  }

  private static var fileSlot: FlightSlot<FileKey, Data> {
    FlightSlot(get: { $0.fileFlights[$1] }, set: { $0.fileFlights[$1] = $2 })
  }

  private enum JoinOutcome<Value: Sendable>: Sendable {
    case hit(Value)
    case joined(Flight<Value>, start: Bool)
  }

  private func coalesced<Key: Hashable & Sendable, Value: Sendable>(
    slot: FlightSlot<Key, Value>,
    key: Key,
    cached: (inout State) -> Value?,
    operation: @escaping @Sendable () async throws -> Value,
    store: (@Sendable (inout State, Value) -> Void)?
  ) async throws -> Value {
    let waiterId = UUID()
    let outcome: JoinOutcome<Value> = state.withLock { state in
      if let hit = cached(&state) {
        return .hit(hit)
      }
      if let existing = slot.get(&state, key) {
        existing.active.insert(waiterId)
        return .joined(existing, start: false)
      }
      let created = Flight<Value>()
      created.active.insert(waiterId)
      slot.set(&state, key, created)
      return .joined(created, start: true)
    }

    let flight: Flight<Value>
    let start: Bool
    switch outcome {
    case .hit(let value):
      return value
    case .joined(let joined, let shouldStart):
      flight = joined
      start = shouldStart
    }

    if start {
      let task = Task {
        let result: Result<Value, any Error>
        do {
          result = .success(try await operation())
        } catch {
          result = .failure(error)
        }
        let waiters: [CheckedContinuation<Value, any Error>] = self.state.withLock { state in
          flight.result = result
          if slot.get(&state, key) === flight {
            slot.set(&state, key, nil)
          }
          if case .success(let value) = result {
            store?(&state, value)
          }
          let ready = Array(flight.continuations.values)
          for id in flight.continuations.keys { flight.active.remove(id) }
          flight.continuations.removeAll()
          return ready
        }
        for continuation in waiters {
          continuation.resume(with: result)
        }
      }
      let cancelNow = state.withLock { _ -> Bool in
        flight.task = task
        return flight.result == nil && flight.active.isEmpty
      }
      if cancelNow { task.cancel() }
    }

    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let immediate: Result<Value, any Error>? = self.state.withLock { _ in
          guard flight.active.contains(waiterId) else {
            return .failure(CancellationError())
          }
          if let result = flight.result {
            flight.active.remove(waiterId)
            return result
          }
          flight.continuations[waiterId] = continuation
          return nil
        }
        if let immediate {
          continuation.resume(with: immediate)
        }
      }
    } onCancel: {
      let (continuation, taskToCancel): (CheckedContinuation<Value, any Error>?, Task<Void, Never>?) =
        self.state.withLock { state in
          let wasActive = flight.active.remove(waiterId) != nil
          let pending = flight.continuations.removeValue(forKey: waiterId)
          if wasActive, flight.result == nil, flight.active.isEmpty {
            if slot.get(&state, key) === flight {
              slot.set(&state, key, nil)
            }
            return (pending, flight.task)
          }
          return (pending, nil)
        }
      continuation?.resume(throwing: CancellationError())
      taskToCancel?.cancel()
    }
  }

  // MARK: Disk persistence

  private func invalidateAllState() -> URL? {
    state.withLock { state in
      state.diskGeneration &+= 1
      state.fileCache.removeAll()
      state.contentCache.removeAll()
      state.liveList = nil
      state.deletedList = nil
      state.liveGeneration &+= 1
      state.deletedGeneration &+= 1
    }
    return diskFolder
  }

  private func diskFileURL(for key: FileKey) -> URL? {
    guard let diskFolder else { return nil }
    let raw = "\(key.id)\u{0}\(key.version)\u{0}\(key.path)"
    let hash = SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
    return diskFolder.appending(path: "\(hash).bin")
  }

  private func touchDiskFile(_ file: URL, diskGeneration: UInt64) {
    let timestamp = now()
    diskQueue.async {
      guard self.state.withLock({ $0.diskGeneration }) == diskGeneration else { return }
      try? FileManager.default.setAttributes([.modificationDate: timestamp], ofItemAtPath: file.path)
    }
  }

  private func writeDiskFile(_ data: Data, for key: FileKey, diskGeneration: UInt64) {
    guard let folder = diskFolder, let file = diskFileURL(for: key), data.count <= limits.maxDiskFileBytes else {
      return
    }
    let timestamp = now()
    let maxDiskBytes = limits.maxDiskFileBytes
    diskQueue.async {
      guard self.state.withLock({ $0.diskGeneration }) == diskGeneration else { return }
      let manager = FileManager.default
      do {
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        var targetFolder = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? targetFolder.setResourceValues(values)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUnlessOpen])
        try? manager.setAttributes([.modificationDate: timestamp], ofItemAtPath: file.path)
        Self.evictDisk(in: folder, limit: maxDiskBytes)
      } catch {
        Logger.artifactCache.error("Could not write artifact file to cache: \(error.localizedDescription)")
      }
    }
  }

  private static func evictDisk(in folder: URL, limit: Int) {
    let manager = FileManager.default
    let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
    guard let urls = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys) else { return }
    var entries: [(url: URL, size: Int, modified: Date)] = []
    var total = 0
    for url in urls where url.pathExtension == "bin" {
      let values = try? url.resourceValues(forKeys: Set(keys))
      let size = values?.fileSize ?? 0
      let modified = values?.contentModificationDate ?? .distantPast
      entries.append((url, size, modified))
      total += size
    }
    guard total > limit else { return }
    entries.sort { $0.modified < $1.modified }
    for entry in entries {
      guard total > limit else { break }
      try? manager.removeItem(at: entry.url)
      total -= entry.size
    }
  }

  private static func removeDiskFolder(_ folder: URL) {
    let manager = FileManager.default
    guard manager.fileExists(atPath: folder.path) else { return }
    do {
      try manager.removeItem(at: folder)
    } catch {
      Logger.artifactCache.error("Could not remove artifact cache folder: \(error.localizedDescription)")
    }
  }

  private static func estimatedBytes(_ content: ArtifactContent) -> Int {
    content.title.utf8.count
      + content.html.utf8.count
      + content.files.reduce(0) { $0 + $1.path.utf8.count + $1.type.utf8.count + 32 }
      + 128
  }
}

extension Logger {
  static let artifactCache = Logger(subsystem: "sh.kettu.ios", category: "artifact-cache")
}
