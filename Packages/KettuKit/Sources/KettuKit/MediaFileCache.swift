import Foundation
import Synchronization

/// Content/metadata fingerprint derived from a host's `MediaFile` descriptor.
public struct MediaFileFingerprint: Hashable, Sendable {
  public var kind: MediaKind
  public var mimeType: String
  public var size: Int
  public var width: Int?
  public var height: Int?
  /// Finite disk modification timestamp in milliseconds, when reported by the host.
  public var mtimeMs: Double?
  /// Non-empty opaque version string (`size:mtime:ctime:headHash`), when reported by the host.
  public var version: String?

  public init(_ file: MediaFile) {
    self.kind = file.kind
    self.mimeType = file.mimeType
    self.size = file.size
    self.width = file.width
    self.height = file.height
    if let mtime = file.mtimeMs, mtime.isFinite {
      self.mtimeMs = mtime
    } else {
      self.mtimeMs = nil
    }
    if let raw = file.version?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
      self.version = raw
    } else {
      self.version = nil
    }
  }

  /// True when the host reported at least one change-sensitive validator (`version` or `mtimeMs`),
  /// allowing a lightweight `length: 0` metadata probe to confirm the file has not changed on disk.
  public var supportsLightweightProbe: Bool {
    version != nil || mtimeMs != nil
  }

  /// True when even basic non-version metadata (`kind`, `mimeType`, `size`, `width`, `height`)
  /// proves the file on disk differs from `self` (useful for legacy hosts without `version`/`mtimeMs`).
  public func differsInBasicMetadata(from other: MediaFileFingerprint) -> Bool {
    kind != other.kind
      || mimeType != other.mimeType
      || size != other.size
      || width != other.width
      || height != other.height
  }

  /// Whether `other` proves the file on disk is still the same version as `self`.
  ///
  /// Returns `false` when either side lacks strong validators (`version`/`mtimeMs`) so older hosts
  /// safely fall back to reading full bytes instead of trusting a weak size-only match.
  public func matchesForReuse(_ other: MediaFileFingerprint) -> Bool {
    guard supportsLightweightProbe, other.supportsLightweightProbe else { return false }
    guard !differsInBasicMetadata(from: other) else { return false }
    if let lhsVersion = version, let rhsVersion = other.version {
      guard lhsVersion == rhsVersion else { return false }
    } else if version != nil || other.version != nil {
      return false
    }
    if let lhsMtime = mtimeMs, let rhsMtime = other.mtimeMs {
      guard lhsMtime == rhsMtime else { return false }
    } else if mtimeMs != nil || other.mtimeMs != nil {
      return false
    }
    return true
  }
}

/// Canonical identity of a cached media resource across path spellings and hosts.
public enum MediaCacheKey: Hashable, Sendable {
  /// A mutable host file read via `media.read`, keyed by normalized project-relative path while
  /// preserving `sessionId` isolation for out-of-project authorization boundaries.
  case file(hostId: String, projectPath: String, normalizedPath: String, sessionId: String?)
  /// An immutable content-addressed blob stored in a session thread.
  case blob(hostId: String, sessionId: String, hash: String)
  /// Immutable inline base64 media carried by a thread entry.
  case carried(hostId: String, key: String)

  /// Builds a canonical `.file` cache key normalizing `./`, absolute paths, and `file:` URIs.
  public static func file(
    hostId: String,
    projectPath: String,
    path: String,
    sessionId: String?
  ) -> MediaCacheKey {
    let normalizedProject = normalizeProjectPath(projectPath)
    let normalizedFile = MediaReferences.sameFile(path, in: normalizedProject)
    return .file(
      hostId: hostId,
      projectPath: normalizedProject,
      normalizedPath: normalizedFile,
      sessionId: sessionId)
  }

  /// True for mutable disk-backed files that require fingerprint validation/revalidation.
  public var isMutableFile: Bool {
    if case .file = self { true } else { false }
  }

  public var hostId: String {
    switch self {
    case .file(let hostId, _, _, _), .blob(let hostId, _, _), .carried(let hostId, _):
      hostId
    }
  }

  public var storageKey: String {
    switch self {
    case .file(let hostId, let projectPath, let normalizedPath, let sessionId):
      "file\u{0}\(hostId)\u{0}\(projectPath)\u{0}\(sessionId ?? "")\u{0}\(normalizedPath)"
    case .blob(let hostId, let sessionId, let hash):
      "blob\u{0}\(hostId)\u{0}\(sessionId)\u{0}\(hash)"
    case .carried(let hostId, let key):
      "carried\u{0}\(hostId)\u{0}\(key)"
    }
  }

  fileprivate static func normalizeProjectPath(_ projectPath: String) -> String {
    var root = projectPath.replacingOccurrences(of: "\\", with: "/")
    while root.count > 1, root.hasSuffix("/") { root.removeLast() }
    return root
  }
}

/// Identifies one decoded thumbnail variant (dimensions + display scale) for a media resource.
public struct MediaThumbnailVariant: Hashable, Sendable {
  public var width: Double
  public var height: Double
  public var scale: Double

  public init(width: Double, height: Double, scale: Double) {
    self.width = width
    self.height = height
    self.scale = scale
  }

  public var storageSuffix: String {
    "\(width)x\(height)@\(scale)"
  }
}

/// Controls how aggressively a cached `.file` resource revalidates against the host.
public enum MediaRevalidationPolicy: Equatable, Sendable {
  /// Reuse memory cache while within the freshness interval and at/above the active invalidation
  /// epoch; otherwise verify with a lightweight `length: 0` probe (or full read on legacy hosts).
  case standard
  /// Bypass the freshness interval and verify against the host now (still deduplicated across
  /// concurrent callers and still a 0-byte probe when strong validators are available).
  /// Immutable sources ignore this policy and always hit directly.
  case force
}

/// Resolved bytes and metadata returned by `MediaResourceCache`.
public struct MediaBytesPayload: Equatable, Sendable {
  public var data: Data
  public var media: MediaFile?
  /// Monotonic content revision for this cache key; increments whenever the bytes are replaced.
  public var revision: UInt64
  /// True when this load replaced previously cached content with updated bytes from the host.
  public var contentChanged: Bool

  public init(data: Data, media: MediaFile?, revision: UInt64, contentChanged: Bool) {
    self.data = data
    self.media = media
    self.revision = revision
    self.contentChanged = contentChanged
  }
}

/// Resolved thumbnail alongside its content revision.
public struct MediaThumbnailPayload<Thumbnail: AnyObject & Sendable>: Sendable {
  public var thumbnail: Thumbnail
  public var revision: UInt64
  public var contentChanged: Bool

  public init(thumbnail: Thumbnail, revision: UInt64, contentChanged: Bool) {
    self.thumbnail = thumbnail
    self.revision = revision
    self.contentChanged = contentChanged
  }
}

/// Protocol-level media read failure reported by `MediaResourceCache`.
public enum MediaReadFailure: Error, Equatable, Sendable {
  case notFound
  case forbidden
  case notMedia
  case tooLarge
  case unsupported(String)

  public init?(_ read: MediaRead) {
    switch read {
    case .granted: return nil
    case .notFound: self = .notFound
    case .forbidden: self = .forbidden
    case .notMedia: self = .notMedia
    case .unsupported(let kind): self = .unsupported(kind)
    }
  }
}

/// Reference-counted in-flight async operation: multiple waiters share one underlying task, and a
/// waiter cancelling only cancels the underlying task when zero waiters remain.
private final class SharedMediaOperation<Value: Sendable>: @unchecked Sendable {
  private struct State {
    var result: Result<Value, any Error>?
    var waiters: [UUID: CheckedContinuation<Value, any Error>] = [:]
    var task: Task<Void, Never>?
  }

  private let state = Mutex(State())

  init(operation: @escaping @Sendable () async throws -> Value) {
    let task = Task { [weak self] in
      let outcome: Result<Value, any Error>
      do {
        outcome = .success(try await operation())
      } catch {
        outcome = .failure(error)
      }
      self?.finish(with: outcome)
    }
    state.withLock { $0.task = task }
  }

  private func finish(with outcome: Result<Value, any Error>) {
    let pending = state.withLock { s -> [CheckedContinuation<Value, any Error>] in
      guard s.result == nil else { return [] }
      s.result = outcome
      s.task = nil
      let list = Array(s.waiters.values)
      s.waiters.removeAll()
      return list
    }
    for continuation in pending {
      continuation.resume(with: outcome)
    }
  }

  func value() async throws -> Value {
    try Task.checkCancellation()
    let waiterId = UUID()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let immediate: Result<Value, any Error>? = state.withLock { s in
          if let result = s.result { return result }
          if Task.isCancelled { return .failure(CancellationError()) }
          s.waiters[waiterId] = continuation
          return nil
        }
        if let immediate {
          continuation.resume(with: immediate)
        }
      }
    } onCancel: {
      let cancelled = state.withLock { s -> (CheckedContinuation<Value, any Error>?, Task<Void, Never>?) in
        let cont = s.waiters.removeValue(forKey: waiterId)
        guard s.waiters.isEmpty, s.result == nil else { return (cont, nil) }
        s.result = .failure(CancellationError())
        let task = s.task
        s.task = nil
        return (cont, task)
      }
      cancelled.0?.resume(throwing: CancellationError())
      cancelled.1?.cancel()
    }
  }
}

/// What a `MediaResourceCache` keeps its values in: an `NSCache`, which the system empties when memory
/// is short, whatever its limit. A test that needs its values to stay, or to go, hands in its own.
class MediaCacheStore<Value: AnyObject> {
  private let cache = NSCache<NSString, Value>()

  init(costLimit: Int) { cache.totalCostLimit = costLimit }

  func object(forKey key: NSString) -> Value? { cache.object(forKey: key) }
  func setObject(_ value: Value, forKey key: NSString, cost: Int) { cache.setObject(value, forKey: key, cost: cost) }
  func removeObject(forKey key: NSString) { cache.removeObject(forKey: key) }
  func removeAllObjects() { cache.removeAllObjects() }
}

/// Fingerprint-aware in-memory byte and thumbnail cache with lightweight `length: 0` revalidation,
/// scoped invalidation epochs, freshness throttling, legacy-host fallback, and in-flight dedup.
public final class MediaResourceCache<Thumbnail: AnyObject & Sendable>: @unchecked Sendable {
  final class KeptBytes {
    let data: Data
    let media: MediaFile?
    let revision: UInt64

    init(data: Data, media: MediaFile?, revision: UInt64) {
      self.data = data
      self.media = media
      self.revision = revision
    }
  }

  final class KeptThumbnail {
    let thumbnail: Thumbnail
    let revision: UInt64

    init(thumbnail: Thumbnail, revision: UInt64) {
      self.thumbnail = thumbnail
      self.revision = revision
    }
  }

  private struct HostSessionKey: Hashable {
    let hostId: String
    let sessionId: String
  }

  private struct HostProjectKey: Hashable {
    let hostId: String
    let projectPath: String
  }

  private struct FileEntryMeta {
    var fingerprint: MediaFileFingerprint
    var revision: UInt64
    var validatedEpoch: UInt64
    var validatedAt: ContinuousClock.Instant
    var storedSequence: UInt64
    var lastAccessedAt: ContinuousClock.Instant
  }

  private struct InFlightBytes {
    let token: UUID
    let requestEpoch: UInt64
    let operation: SharedMediaOperation<MediaBytesPayload>
  }

  private enum ThumbnailProbeOutcome: Sendable {
    case unchanged(revision: UInt64)
    case changed
  }

  private struct InFlightThumbnailProbe {
    let token: UUID
    let requestEpoch: UInt64
    let operation: SharedMediaOperation<ThumbnailProbeOutcome>
  }

  private struct CachedSnapshot: Sendable {
    let data: Data
    let media: MediaFile?
    let fingerprint: MediaFileFingerprint
    let revision: UInt64
  }

  private struct State {
    var entries: [MediaCacheKey: FileEntryMeta] = [:]
    var thumbnailVariantsByKey: [MediaCacheKey: Set<MediaThumbnailVariant>] = [:]
    var inFlightBytes: [MediaCacheKey: InFlightBytes] = [:]
    var inFlightThumbnailProbes: [MediaCacheKey: InFlightThumbnailProbe] = [:]

    var epochCounter: UInt64 = 0
    var globalEpoch: UInt64 = 0
    var lastGlobalInvalidatedAt: ContinuousClock.Instant?
    var hostEpochs: [String: UInt64] = [:]
    var lastHostInvalidatedAt: [String: ContinuousClock.Instant] = [:]
    var sessionEpochs: [HostSessionKey: UInt64] = [:]
    var projectEpochs: [HostProjectKey: UInt64] = [:]
    var itemEpochs: [MediaCacheKey: UInt64] = [:]

    var revisionCounter: UInt64 = 0
    var sequenceCounter: UInt64 = 0

    mutating func nextRevision() -> UInt64 {
      revisionCounter += 1
      return revisionCounter
    }

    mutating func nextSequence() -> UInt64 {
      sequenceCounter += 1
      return sequenceCounter
    }

    mutating func nextEpoch() -> UInt64 {
      epochCounter += 1
      return epochCounter
    }

    func effectiveEpoch(for key: MediaCacheKey) -> UInt64 {
      guard case .file(let hostId, let projectPath, _, let sessionId) = key else { return 0 }
      var required = max(globalEpoch, hostEpochs[hostId] ?? 0)
      if let projectEpoch = projectEpochs[HostProjectKey(hostId: hostId, projectPath: projectPath)] {
        required = max(required, projectEpoch)
      }
      if let sessionId,
        let sessionEpoch = sessionEpochs[HostSessionKey(hostId: hostId, sessionId: sessionId)]
      {
        required = max(required, sessionEpoch)
      }
      if let itemEpoch = itemEpochs[key] {
        required = max(required, itemEpoch)
      }
      return required
    }
  }

  private let byteCache: MediaCacheStore<KeptBytes>
  private let thumbnailCache: MediaCacheStore<KeptThumbnail>
  private let maxMetadataEntries: Int
  private let revalidationInterval: Duration
  private let clock: @Sendable () -> ContinuousClock.Instant
  private let state = Mutex(State())

  public convenience init(
    bytesCostLimit: Int = 96 * 1024 * 1024,
    thumbnailsCostLimit: Int = 16 * 1024 * 1024,
    maxMetadataEntries: Int = 2_000,
    revalidationInterval: Duration = .seconds(5),
    now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }
  ) {
    self.init(
      bytes: MediaCacheStore(costLimit: bytesCostLimit), thumbnails: MediaCacheStore(costLimit: thumbnailsCostLimit),
      maxMetadataEntries: maxMetadataEntries, revalidationInterval: revalidationInterval, now: now)
  }

  /// Keeps what it reads in the stores given, for tests.
  init(
    bytes: MediaCacheStore<KeptBytes>,
    thumbnails: MediaCacheStore<KeptThumbnail>,
    maxMetadataEntries: Int = 2_000,
    revalidationInterval: Duration,
    now: @escaping @Sendable () -> ContinuousClock.Instant
  ) {
    self.byteCache = bytes
    self.thumbnailCache = thumbnails
    self.maxMetadataEntries = max(1, maxMetadataEntries)
    self.revalidationInterval = revalidationInterval
    self.clock = now
  }

  // MARK: - Synchronous Queries & Invalidation

  /// Returns a previously decoded thumbnail when it is still aligned with the latest known
  /// revision of `key`. Returns `nil` once the file is known to have changed or been evicted.
  public func keptThumbnail(
    for key: MediaCacheKey,
    variant: MediaThumbnailVariant
  ) -> MediaThumbnailPayload<Thumbnail>? {
    let thumbStorageKey = Self.thumbnailStorageKey(key, variant)
    return state.withLock { s in
      guard let kept = thumbnailCache.object(forKey: thumbStorageKey) else { return nil }
      if key.isMutableFile {
        guard let meta = s.entries[key], meta.revision == kept.revision else {
          thumbnailCache.removeObject(forKey: thumbStorageKey)
          s.thumbnailVariantsByKey[key]?.remove(variant)
          return nil
        }
        s.entries[key]?.lastAccessedAt = clock()
      }
      return MediaThumbnailPayload(thumbnail: kept.thumbnail, revision: kept.revision, contentChanged: false)
    }
  }

  /// True when `key` is a mutable `.file` whose metadata is absent, invalidated by an epoch bump,
  /// or older than `revalidationInterval`. Always `false` for immutable `.blob` / `.carried` keys.
  public func needsRevalidation(for key: MediaCacheKey) -> Bool {
    guard key.isMutableFile else { return false }
    let now = clock()
    return state.withLock { s in
      guard let meta = s.entries[key] else { return true }
      let required = s.effectiveEpoch(for: key)
      guard meta.validatedEpoch >= required else { return true }
      return meta.validatedAt.duration(to: now) >= revalidationInterval
    }
  }

  /// Current invalidation epoch affecting `key` (captured before an out-of-band `length: 0` probe).
  public func currentEpoch(for key: MediaCacheKey) -> UInt64 {
    state.withLock { $0.effectiveEpoch(for: key) }
  }

  /// Latest known content revision for `key`, if cached.
  public func currentRevision(for key: MediaCacheKey) -> UInt64? {
    state.withLock { s in
      if key.isMutableFile {
        return s.entries[key]?.revision
      }
      return byteCache.object(forKey: key.storageKey as NSString)?.revision
    }
  }

  /// Marks all `.file` entries across all hosts stale, optionally throttled by `minInterval`.
  @discardableResult
  public func invalidateAll(minInterval: Duration = .zero) -> Bool {
    let now = clock()
    return state.withLock { s in
      if minInterval > .zero,
        let last = s.lastGlobalInvalidatedAt,
        last.duration(to: now) < minInterval
      {
        return false
      }
      s.globalEpoch = s.nextEpoch()
      s.lastGlobalInvalidatedAt = now
      return true
    }
  }

  /// Marks all `.file` entries for `hostId` stale (e.g., on reconnect or foreground return).
  @discardableResult
  public func invalidateHost(_ hostId: String, minInterval: Duration = .zero) -> Bool {
    let now = clock()
    return state.withLock { s in
      if minInterval > .zero,
        let last = s.lastHostInvalidatedAt[hostId],
        last.duration(to: now) < minInterval
      {
        return false
      }
      s.hostEpochs[hostId] = s.nextEpoch()
      s.lastHostInvalidatedAt[hostId] = now
      return true
    }
  }

  /// Marks all `.file` entries scoped to `(hostId, sessionId)` stale (e.g., after a turn/tool update).
  public func invalidateSession(hostId: String, sessionId: String) {
    state.withLock { s in
      s.sessionEpochs[HostSessionKey(hostId: hostId, sessionId: sessionId)] = s.nextEpoch()
    }
  }

  /// Marks all `.file` entries under `(hostId, projectPath)` stale.
  public func invalidateProject(hostId: String, projectPath: String) {
    let normalizedProject = MediaCacheKey.normalizeProjectPath(projectPath)
    state.withLock { s in
      s.projectEpochs[HostProjectKey(hostId: hostId, projectPath: normalizedProject)] = s.nextEpoch()
    }
  }

  /// Marks a single `.file` entry stale and removes its cached bytes and thumbnails (e.g., manual Retry).
  public func invalidateItem(_ key: MediaCacheKey) {
    guard key.isMutableFile else { return }
    state.withLock { s in
      s.itemEpochs[key] = s.nextEpoch()
      evictLocked(key, state: &s)
    }
  }

  /// Drops metadata, bytes, thumbnails, and epoch tracking for a removed session.
  public func forgetSession(hostId: String, sessionId: String) {
    state.withLock { s in
      s.sessionEpochs.removeValue(forKey: HostSessionKey(hostId: hostId, sessionId: sessionId))
      let matchingKeys = s.entries.keys.filter { key in
        if case .file(let h, _, _, let sid) = key { return h == hostId && sid == sessionId }
        return false
      }
      for key in matchingKeys {
        evictLocked(key, state: &s)
        s.itemEpochs.removeValue(forKey: key)
      }
    }
  }

  /// Incorporates an out-of-band `length: 0` probe result (such as `MediaViewer` neighbor probing)
  /// to refresh unchanged entries or immediately evict stale bytes and thumbnails when changed/gone.
  ///
  /// Returns `true` if previously cached content was invalidated because the file changed or vanished.
  @discardableResult
  public func recordProbe(
    _ read: MediaRead,
    for key: MediaCacheKey,
    observedEpoch: UInt64? = nil
  ) -> Bool {
    guard key.isMutableFile else { return false }
    let now = clock()
    return state.withLock { s in
      let epoch = observedEpoch ?? s.effectiveEpoch(for: key)
      switch read {
      case .granted(let probedFile, _, _, _):
        guard let meta = s.entries[key] else { return false }
        let probedFP = MediaFileFingerprint(probedFile)
        if meta.fingerprint.matchesForReuse(probedFP) {
          s.entries[key]?.validatedAt = now
          s.entries[key]?.validatedEpoch = max(meta.validatedEpoch, epoch)
          s.entries[key]?.lastAccessedAt = now
          return false
        }
        // Evict immediately when strong validators disagree or when basic metadata (`size`/type/dimensions)
        // changed on a legacy host. If a legacy host reports identical basic metadata, do not extend
        // freshness or falsely fire a change event; normal revalidation will re-read when due.
        let confirmedChanged =
          (meta.fingerprint.supportsLightweightProbe && probedFP.supportsLightweightProbe)
          || meta.fingerprint.differsInBasicMetadata(from: probedFP)
        guard confirmedChanged else { return false }
        s.itemEpochs[key] = s.nextEpoch()
        evictLocked(key, state: &s)
        return true
      case .notFound, .forbidden, .notMedia:
        let hadEntry = s.entries[key] != nil || byteCache.object(forKey: key.storageKey as NSString) != nil
        if hadEntry {
          s.itemEpochs[key] = s.nextEpoch()
          evictLocked(key, state: &s)
        }
        return hadEntry
      case .unsupported:
        return false
      }
    }
  }

  /// Releases all cached bytes, thumbnails, and metadata (e.g., on memory warning).
  /// Monotonic epoch and revision counters are preserved so in-flight callers never collide.
  public func trimMemory() {
    state.withLock { s in
      byteCache.removeAllObjects()
      thumbnailCache.removeAllObjects()
      s.entries.removeAll()
      s.thumbnailVariantsByKey.removeAll()
    }
  }

  // MARK: - Bytes Loading

  /// Loads bytes for an immutable source (`.blob` or `.carried`), hitting memory cache directly
  /// and deduplicating concurrent cold misses.
  public func loadImmutableBytes(
    for key: MediaCacheKey,
    fetch: @escaping @Sendable () async throws -> Data
  ) async throws -> MediaBytesPayload {
    let storageKey = key.storageKey
    while true {
      try Task.checkCancellation()
      let step: (hit: MediaBytesPayload?, operation: SharedMediaOperation<MediaBytesPayload>?) = state.withLock { s in
        if let kept = byteCache.object(forKey: storageKey as NSString) {
          return (
            MediaBytesPayload(data: kept.data, media: kept.media, revision: kept.revision, contentChanged: false), nil
          )
        }
        if let active = s.inFlightBytes[key] {
          return (nil, active.operation)
        }
        let opToken = UUID()
        let op = SharedMediaOperation<MediaBytesPayload> { [weak self] in
          guard let self else { throw CancellationError() }
          defer {
            self.state.withLock { s in
              if s.inFlightBytes[key]?.token == opToken {
                s.inFlightBytes.removeValue(forKey: key)
              }
            }
          }
          let data = try await fetch()
          return self.state.withLock { s in
            if let existing = self.byteCache.object(forKey: storageKey as NSString) {
              return MediaBytesPayload(
                data: existing.data, media: existing.media, revision: existing.revision, contentChanged: false)
            }
            let revision = s.nextRevision()
            self.byteCache.setObject(
              KeptBytes(data: data, media: nil, revision: revision), forKey: storageKey as NSString, cost: data.count)
            return MediaBytesPayload(data: data, media: nil, revision: revision, contentChanged: false)
          }
        }
        s.inFlightBytes[key] = InFlightBytes(token: opToken, requestEpoch: 0, operation: op)
        return (nil, op)
      }
      if let hit = step.hit { return hit }
      guard let op = step.operation else { continue }
      do {
        return try await op.value()
      } catch is CancellationError where !Task.isCancelled {
        continue
      }
    }
  }

  /// Loads bytes for a mutable `.file` source with freshness throttling, lightweight `length: 0`
  /// fingerprint revalidation, legacy-host fallback, and concurrent request deduplication.
  public func loadFileBytes(
    for key: MediaCacheKey,
    maxBytes: Int,
    policy: MediaRevalidationPolicy = .standard,
    probe: @escaping @Sendable () async throws -> MediaRead,
    readFull: @escaping @Sendable () async throws -> MediaRead
  ) async throws -> MediaBytesPayload {
    let storageKey = key.storageKey
    while true {
      try Task.checkCancellation()
      let step: (hit: MediaBytesPayload?, operation: SharedMediaOperation<MediaBytesPayload>?) = state.withLock { s in
        let now = clock()
        let requiredEpoch = s.effectiveEpoch(for: key)
        let keptBytes = byteCache.object(forKey: storageKey as NSString)
        let existingMeta = s.entries[key]

        // Fast-path: fresh byte cache hit within TTL and at/above required invalidation epoch.
        if policy == .standard,
          let kept = keptBytes,
          let meta = existingMeta,
          kept.revision == meta.revision,
          meta.validatedEpoch >= requiredEpoch,
          meta.validatedAt.duration(to: now) < revalidationInterval
        {
          s.entries[key]?.lastAccessedAt = now
          return (
            MediaBytesPayload(data: kept.data, media: kept.media, revision: kept.revision, contentChanged: false), nil
          )
        }

        // Deduplicate against an active in-flight request that already covers `requiredEpoch`.
        if let active = s.inFlightBytes[key], active.requestEpoch >= requiredEpoch {
          return (nil, active.operation)
        }

        let opToken = UUID()
        let opSequence = s.nextSequence()
        let opEpoch = requiredEpoch
        let cached: CachedSnapshot? =
          if let kept = keptBytes, let meta = existingMeta, kept.revision == meta.revision {
            CachedSnapshot(
              data: kept.data, media: kept.media, fingerprint: meta.fingerprint, revision: meta.revision)
          } else {
            nil
          }

        let op = SharedMediaOperation<MediaBytesPayload> { [weak self] in
          guard let self else { throw CancellationError() }
          defer {
            self.state.withLock { s in
              if s.inFlightBytes[key]?.token == opToken {
                s.inFlightBytes.removeValue(forKey: key)
              }
            }
          }
          return try await self.executeFileBytesLoad(
            key: key,
            storageKey: storageKey,
            maxBytes: maxBytes,
            cached: cached,
            opEpoch: opEpoch,
            opSequence: opSequence,
            probe: probe,
            readFull: readFull)
        }
        s.inFlightBytes[key] = InFlightBytes(token: opToken, requestEpoch: opEpoch, operation: op)
        return (nil, op)
      }

      if let hit = step.hit { return hit }
      guard let op = step.operation else { continue }
      do {
        return try await op.value()
      } catch is CancellationError where !Task.isCancelled {
        // Shared op cancelled because its previous sole waiter left; retry for this active caller.
        continue
      }
    }
  }

  private func executeFileBytesLoad(
    key: MediaCacheKey,
    storageKey: String,
    maxBytes: Int,
    cached: CachedSnapshot?,
    opEpoch: UInt64,
    opSequence: UInt64,
    probe: @escaping @Sendable () async throws -> MediaRead,
    readFull: @escaping @Sendable () async throws -> MediaRead
  ) async throws -> MediaBytesPayload {
    var knownChanged = false

    // Step 1: Lightweight `length: 0` probe when we hold cached bytes with strong host validators.
    if let cached, cached.fingerprint.supportsLightweightProbe {
      let probeRead: MediaRead
      do {
        probeRead = try await probe()
      } catch is CancellationError {
        throw CancellationError()
      } catch {
        // Transient transport/offline/busy error during revalidation: keep serving cached bytes
        // without advancing `validatedAt`/`validatedEpoch` so the next attempt revalidates.
        return MediaBytesPayload(
          data: cached.data, media: cached.media, revision: cached.revision, contentChanged: false)
      }

      switch probeRead {
      case .granted(let probedFile, _, _, _):
        guard probedFile.size <= maxBytes else {
          evictIfNotSuperseded(key, opSequence: opSequence)
          throw MediaReadFailure.tooLarge
        }
        let probedFP = MediaFileFingerprint(probedFile)
        if cached.fingerprint.matchesForReuse(probedFP) {
          let now = clock()
          return state.withLock { s in
            if let existing = s.entries[key], existing.storedSequence > opSequence,
              let newer = byteCache.object(forKey: storageKey as NSString), newer.revision == existing.revision
            {
              return MediaBytesPayload(
                data: newer.data, media: newer.media, revision: newer.revision, contentChanged: false)
            }
            if let current = s.entries[key], current.revision == cached.revision {
              s.entries[key]?.validatedAt = now
              s.entries[key]?.validatedEpoch = max(current.validatedEpoch, opEpoch)
              s.entries[key]?.lastAccessedAt = now
            }
            return MediaBytesPayload(
              data: cached.data, media: cached.media, revision: cached.revision, contentChanged: false)
          }
        }
        // Fingerprint changed (or probe unexpectedly omitted strong validators): fetch full bytes.
        knownChanged = true
      default:
        evictIfNotSuperseded(key, opSequence: opSequence)
        throw MediaReadFailure(probeRead) ?? MediaReadFailure.notMedia
      }
    }

    // Step 2: Full read (`length: maxBytes`) for cold misses, legacy hosts, or confirmed changes.
    let fullRead: MediaRead
    do {
      fullRead = try await readFull()
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      if knownChanged {
        // We already confirmed the cached file is stale; evict it and surface the error.
        evictIfNotSuperseded(key, opSequence: opSequence)
        throw error
      }
      if let cached {
        // Legacy-host revalidation encountered a transient transport error; preserve offline viewing.
        return MediaBytesPayload(
          data: cached.data, media: cached.media, revision: cached.revision, contentChanged: false)
      }
      throw error
    }

    guard case .granted(let file, _, _, let bytes) = fullRead else {
      evictIfNotSuperseded(key, opSequence: opSequence)
      throw MediaReadFailure(fullRead) ?? MediaReadFailure.notMedia
    }
    guard file.size <= bytes.count, bytes.count <= maxBytes else {
      evictIfNotSuperseded(key, opSequence: opSequence)
      throw MediaReadFailure.tooLarge
    }

    let now = clock()
    let newFP = MediaFileFingerprint(file)
    return state.withLock { s in
      // Guard against an older in-flight request overwriting a newer request's committed cache.
      if let existing = s.entries[key], existing.storedSequence > opSequence {
        if let newer = byteCache.object(forKey: storageKey as NSString), newer.revision == existing.revision {
          return MediaBytesPayload(
            data: newer.data, media: newer.media, revision: newer.revision, contentChanged: false)
        }
        return MediaBytesPayload(data: bytes, media: file, revision: existing.revision, contentChanged: false)
      }

      let revision: UInt64
      let contentChanged: Bool

      if let cached {
        let sameLegacy =
          !cached.fingerprint.supportsLightweightProbe
          && !newFP.supportsLightweightProbe
          && cached.fingerprint == newFP
        let sameContent =
          !knownChanged
          && bytes == cached.data
          && (cached.fingerprint.matchesForReuse(newFP) || sameLegacy
            || (!cached.fingerprint.supportsLightweightProbe && newFP.supportsLightweightProbe
              && cached.media?.mimeType == file.mimeType))
        if sameContent {
          revision = cached.revision
          contentChanged = false
        } else {
          evictThumbnailsLocked(key, state: &s)
          revision = s.nextRevision()
          contentChanged = true
        }
      } else if let priorMeta = s.entries[key] {
        // Full bytes were evicted by `NSCache` while metadata remained.
        if priorMeta.fingerprint.matchesForReuse(newFP) {
          revision = priorMeta.revision
          contentChanged = false
        } else {
          evictThumbnailsLocked(key, state: &s)
          revision = s.nextRevision()
          contentChanged = true
        }
      } else {
        evictThumbnailsLocked(key, state: &s)
        revision = s.nextRevision()
        contentChanged = false
      }

      byteCache.setObject(
        KeptBytes(data: bytes, media: file, revision: revision), forKey: storageKey as NSString, cost: bytes.count)
      s.entries[key] = FileEntryMeta(
        fingerprint: newFP,
        revision: revision,
        validatedEpoch: opEpoch,
        validatedAt: now,
        storedSequence: opSequence,
        lastAccessedAt: now)
      pruneMetadataIfNeededLocked(&s)
      return MediaBytesPayload(data: bytes, media: file, revision: revision, contentChanged: contentChanged)
    }
  }

  // MARK: - Thumbnail Loading

  /// Loads and caches a decoded thumbnail for an immutable source (`.blob` / `.carried`).
  public func loadImmutableThumbnail(
    for key: MediaCacheKey,
    variant: MediaThumbnailVariant,
    fetch: @escaping @Sendable () async throws -> Data,
    decode: @escaping @Sendable (Data, MediaFile?) async throws -> (thumbnail: Thumbnail, cost: Int)
  ) async throws -> MediaThumbnailPayload<Thumbnail> {
    let thumbStorageKey = Self.thumbnailStorageKey(key, variant)
    if let hit = keptThumbnail(for: key, variant: variant) {
      return hit
    }
    let payload = try await loadImmutableBytes(for: key, fetch: fetch)
    if let hit = keptThumbnail(for: key, variant: variant), hit.revision == payload.revision {
      return hit
    }
    let decoded = try await decode(payload.data, payload.media)
    state.withLock { s in
      thumbnailCache.setObject(
        KeptThumbnail(thumbnail: decoded.thumbnail, revision: payload.revision),
        forKey: thumbStorageKey,
        cost: max(0, decoded.cost))
      s.thumbnailVariantsByKey[key, default: []].insert(variant)
    }
    return MediaThumbnailPayload(
      thumbnail: decoded.thumbnail, revision: payload.revision, contentChanged: false)
  }

  /// Loads and caches a decoded thumbnail for a mutable `.file` source, revalidating fingerprints
  /// when stale and automatically invalidating obsolete thumbnails on file change.
  public func loadFileThumbnail(
    for key: MediaCacheKey,
    variant: MediaThumbnailVariant,
    maxBytes: Int,
    policy: MediaRevalidationPolicy = .standard,
    probe: @escaping @Sendable () async throws -> MediaRead,
    readFull: @escaping @Sendable () async throws -> MediaRead,
    decode: @escaping @Sendable (Data, MediaFile?) async throws -> (thumbnail: Thumbnail, cost: Int)
  ) async throws -> MediaThumbnailPayload<Thumbnail> {
    let thumbStorageKey = Self.thumbnailStorageKey(key, variant)
    let byteStorageKey = key.storageKey as NSString

    // Fast-path 1: Fresh thumbnail hit (0 RPCs, 0 decoding).
    let initial:
      (
        freshHit: MediaThumbnailPayload<Thumbnail>?,
        probeCandidate: (thumbnail: Thumbnail, revision: UInt64, fingerprint: MediaFileFingerprint, epoch: UInt64)?
      ) = state.withLock { s in
        let now = clock()
        let requiredEpoch = s.effectiveEpoch(for: key)
        guard let kept = thumbnailCache.object(forKey: thumbStorageKey),
          let meta = s.entries[key],
          kept.revision == meta.revision
        else {
          return (nil, nil)
        }
        if policy == .standard,
          meta.validatedEpoch >= requiredEpoch,
          meta.validatedAt.duration(to: now) < revalidationInterval
        {
          s.entries[key]?.lastAccessedAt = now
          return (
            MediaThumbnailPayload(thumbnail: kept.thumbnail, revision: kept.revision, contentChanged: false), nil
          )
        }
        // If full bytes were evicted by `NSCache` but thumbnail + strong fingerprint remain,
        // try a deduplicated `length: 0` probe first to avoid re-downloading full bytes when unchanged.
        if byteCache.object(forKey: byteStorageKey) == nil, meta.fingerprint.supportsLightweightProbe {
          return (nil, (kept.thumbnail, kept.revision, meta.fingerprint, requiredEpoch))
        }
        return (nil, nil)
      }

    if let freshHit = initial.freshHit {
      return freshHit
    }

    // Fast-path 2: Warm thumbnail whose full bytes were evicted — verify via `length: 0` probe.
    if let candidate = initial.probeCandidate {
      let outcome = try await runThumbnailProbe(
        for: key,
        expectedRevision: candidate.revision,
        expectedFingerprint: candidate.fingerprint,
        requiredEpoch: candidate.epoch,
        maxBytes: maxBytes,
        probe: probe)
      if case .unchanged(let rev) = outcome, rev == candidate.revision {
        return MediaThumbnailPayload(
          thumbnail: candidate.thumbnail, revision: candidate.revision, contentChanged: false)
      }
    }

    // Standard path: validate or refresh bytes (reuses bytes on probe hit without downloading).
    let payload = try await loadFileBytes(
      for: key, maxBytes: maxBytes, policy: policy, probe: probe, readFull: readFull)

    // Reuse an already-decoded thumbnail for the validated revision (0 re-decoding on unchanged probe).
    if let kept = keptThumbnail(for: key, variant: variant), kept.revision == payload.revision {
      return MediaThumbnailPayload(
        thumbnail: kept.thumbnail, revision: payload.revision, contentChanged: payload.contentChanged)
    }

    let decoded = try await decode(payload.data, payload.media)

    // Commit decoded thumbnail only if the entry has not advanced to a newer revision while decoding.
    state.withLock { s in
      guard s.entries[key]?.revision == payload.revision else { return }
      thumbnailCache.setObject(
        KeptThumbnail(thumbnail: decoded.thumbnail, revision: payload.revision),
        forKey: thumbStorageKey,
        cost: max(0, decoded.cost))
      s.thumbnailVariantsByKey[key, default: []].insert(variant)
    }

    return MediaThumbnailPayload(
      thumbnail: decoded.thumbnail, revision: payload.revision, contentChanged: payload.contentChanged)
  }

  private func runThumbnailProbe(
    for key: MediaCacheKey,
    expectedRevision: UInt64,
    expectedFingerprint: MediaFileFingerprint,
    requiredEpoch: UInt64,
    maxBytes: Int,
    probe: @escaping @Sendable () async throws -> MediaRead
  ) async throws -> ThumbnailProbeOutcome {
    while true {
      try Task.checkCancellation()
      let op: SharedMediaOperation<ThumbnailProbeOutcome> = state.withLock { s in
        if let active = s.inFlightThumbnailProbes[key], active.requestEpoch >= requiredEpoch {
          return active.operation
        }
        let opToken = UUID()
        let opSequence = s.nextSequence()
        let opEpoch = requiredEpoch
        let created = SharedMediaOperation<ThumbnailProbeOutcome> { [weak self] in
          guard let self else { throw CancellationError() }
          defer {
            self.state.withLock { s in
              if s.inFlightThumbnailProbes[key]?.token == opToken {
                s.inFlightThumbnailProbes.removeValue(forKey: key)
              }
            }
          }
          let probeRead: MediaRead
          do {
            probeRead = try await probe()
          } catch is CancellationError {
            throw CancellationError()
          } catch {
            // Transient error: keep serving warm thumbnail without refreshing validity timestamp.
            return .unchanged(revision: expectedRevision)
          }
          switch probeRead {
          case .granted(let probedFile, _, _, _):
            guard probedFile.size <= maxBytes else {
              self.evictIfNotSuperseded(key, opSequence: opSequence)
              throw MediaReadFailure.tooLarge
            }
            let probedFP = MediaFileFingerprint(probedFile)
            if expectedFingerprint.matchesForReuse(probedFP) {
              let now = self.clock()
              return self.state.withLock { s in
                if let current = s.entries[key], current.revision == expectedRevision {
                  s.entries[key]?.validatedAt = now
                  s.entries[key]?.validatedEpoch = max(current.validatedEpoch, opEpoch)
                  s.entries[key]?.lastAccessedAt = now
                  return .unchanged(revision: expectedRevision)
                }
                return .changed
              }
            }
            return .changed
          default:
            self.evictIfNotSuperseded(key, opSequence: opSequence)
            throw MediaReadFailure(probeRead) ?? MediaReadFailure.notMedia
          }
        }
        s.inFlightThumbnailProbes[key] = InFlightThumbnailProbe(
          token: opToken, requestEpoch: opEpoch, operation: created)
        return created
      }
      do {
        return try await op.value()
      } catch is CancellationError where !Task.isCancelled {
        continue
      }
    }
  }

  // MARK: - Internal Helpers

  private func evictIfNotSuperseded(_ key: MediaCacheKey, opSequence: UInt64) {
    state.withLock { s in
      if let existing = s.entries[key], existing.storedSequence > opSequence { return }
      evictLocked(key, state: &s)
    }
  }

  private func evictLocked(_ key: MediaCacheKey, state s: inout State) {
    byteCache.removeObject(forKey: key.storageKey as NSString)
    evictThumbnailsLocked(key, state: &s)
    s.entries.removeValue(forKey: key)
  }

  private func evictThumbnailsLocked(_ key: MediaCacheKey, state s: inout State) {
    guard let variants = s.thumbnailVariantsByKey.removeValue(forKey: key) else { return }
    for variant in variants {
      thumbnailCache.removeObject(forKey: Self.thumbnailStorageKey(key, variant))
    }
  }

  private func pruneMetadataIfNeededLocked(_ s: inout State) {
    guard s.entries.count > maxMetadataEntries else { return }
    let overflow = s.entries.count - maxMetadataEntries
    let victims = s.entries
      .sorted { $0.value.lastAccessedAt < $1.value.lastAccessedAt }
      .prefix(overflow)
      .map(\.key)
    for victim in victims {
      evictLocked(victim, state: &s)
    }
  }

  private static func thumbnailStorageKey(_ key: MediaCacheKey, _ variant: MediaThumbnailVariant) -> NSString {
    "\(key.storageKey)\u{0}\(variant.storageSuffix)" as NSString
  }
}

/// Determines whether incoming thread patch batches may have created, modified, or deleted
/// disk-backed media files referenced by a session.
public enum MediaThreadMutation {
  public static func mayHaveMutatedMedia(
    previous: [String: ThreadEntry],
    current: [String: ThreadEntry],
    batches: [PatchBatch],
    after seq: Int
  ) -> Bool {
    for batch in batches where batch.seq > seq {
      for patch in batch.patches {
        switch patch {
        case .threadReset, .threadTruncate:
          return true
        case .entryAdd(let entry):
          if let id = entry["id"]?.stringValue, let decoded = current[id] {
            switch decoded {
            case .agent, .turnEnd:
              return true
            case .tool(let tool) where tool.status == .completed || tool.status == .failed:
              return true
            default:
              break
            }
          } else {
            let kind = entry["kind"]?.stringValue
            if kind == "agent" || kind == "turn_end" { return true }
            if kind == "tool" {
              let status = entry["status"]?.stringValue
              if status == "completed" || status == "failed" { return true }
            }
          }
        case .entryUpdate(let id, _):
          if case .tool(let after) = current[id],
            after.status == .completed || after.status == .failed
          {
            if case .tool(let before) = previous[id], before.status == after.status {
              continue
            }
            return true
          }
        case .entryAppendText, .entryAppendOutput, .sessionUpdate:
          continue
        }
      }
    }
    return false
  }
}
