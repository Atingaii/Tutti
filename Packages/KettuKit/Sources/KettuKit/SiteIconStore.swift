import Foundation

/// The outcome of asking Google's favicon service for one site host.
public enum SiteIconFetchResult: Sendable, Equatable {
  /// The service returned a valid icon payload.
  case icon(Data)
  /// The service answered without a usable icon (such as 404, non-image, oversized or undecodable).
  case missing
  /// The service could not be reached (network error or timeout); not persisted to disk.
  case unreachable
}

/// Fetches and caches site icon bytes per candidate host, trying a link's full host first and
/// falling back to its registrable domain when the full host has no icon.
///
/// Storing results per candidate host lets sibling subdomains share a fetched registrable-domain
/// icon, deduplicates concurrent fallback requests, keeps per-host negative cache and exponential
/// backoff clean, and allows pre-existing empty subdomain cache files to fall back immediately.
public actor SiteIconStore {
  /// The largest icon kept, matching desktop.
  public static let maxBytes = 16 * 1024
  /// How long a fetched icon is kept on disk and in memory.
  public static let keptFor: TimeInterval = 30 * 86_400
  /// How long a missing-icon answer (e.g. 404) is kept per candidate host.
  public static let noneKeptFor: TimeInterval = 86_400
  /// The initial wait before retrying a candidate host after a transient transport failure.
  public static let retryBase: TimeInterval = 30
  /// The longest backoff wait for repeated transient transport failures.
  public static let retryMax: TimeInterval = 10 * 60
  /// The most icon payloads kept in memory at once.
  public static let maxMemoryEntries = 200

  public typealias Fetcher = @Sendable (URL) async -> SiteIconFetchResult
  public typealias Validator = @Sendable (Data) -> Bool
  public typealias Clock = @Sendable () -> Date

  private struct CachedIcon {
    let data: Data
    let expiresAt: Date
  }

  private struct Failure {
    let at: Date
    let count: Int
  }

  private enum DiskEntry: Sendable {
    case icon(Data, expiresAt: Date)
    case missing(until: Date)
  }

  private enum Outcome: Sendable {
    case cachedIcon(Data, expiresAt: Date)
    case cachedMissing(until: Date)
    case fetchedIcon(Data, at: Date)
    case fetchedMissing(at: Date)
    case unreachable(at: Date)
  }

  private let folder: URL?
  private let maxBytes: Int
  private let keptFor: TimeInterval
  private let noneKeptFor: TimeInterval
  private let retryBase: TimeInterval
  private let retryMax: TimeInterval
  private let maxMemoryEntries: Int
  private let now: Clock
  private let validate: Validator
  private let fetch: Fetcher

  private var cached: [String: CachedIcon] = [:]
  private var cacheOrder: [String] = []
  private var missingUntil: [String: Date] = [:]
  private var failed: [String: Failure] = [:]
  private var inFlight: [String: Task<Data?, Never>] = [:]
  /// Incremented on `clear()` so in-flight loads never write back stale state.
  private var generation = 0

  public init(
    folder: URL?,
    maxBytes: Int = SiteIconStore.maxBytes,
    keptFor: TimeInterval = SiteIconStore.keptFor,
    noneKeptFor: TimeInterval = SiteIconStore.noneKeptFor,
    retryBase: TimeInterval = SiteIconStore.retryBase,
    retryMax: TimeInterval = SiteIconStore.retryMax,
    maxMemoryEntries: Int = SiteIconStore.maxMemoryEntries,
    now: @escaping Clock = { .now },
    validate: @escaping Validator = { !$0.isEmpty },
    fetch: @escaping Fetcher
  ) {
    self.folder = folder
    self.maxBytes = maxBytes
    self.keptFor = keptFor
    self.noneKeptFor = noneKeptFor
    self.retryBase = retryBase
    self.retryMax = retryMax
    self.maxMemoryEntries = maxMemoryEntries
    self.now = now
    self.validate = validate
    self.fetch = fetch
  }

  /// A fetcher backed by `URLSession` that accepts only HTTP 200 `image/*` payloads within the
  /// byte limit and passing `validate`.
  public static func urlSessionFetcher(
    session: URLSession,
    maxBytes: Int = maxBytes,
    validate: @escaping Validator = { !$0.isEmpty }
  ) -> Fetcher {
    { source in
      do {
        let (data, response) = try await session.data(from: source)
        let status = (response as? HTTPURLResponse)?.statusCode
        // The service answers a site it has no icon for with a 404 and a generic globe.
        guard status == 200,
          response.mimeType?.lowercased().hasPrefix("image/") == true,
          !data.isEmpty,
          data.count <= maxBytes,
          validate(data)
        else { return .missing }
        return .icon(data)
      } catch {
        return .unreachable
      }
    }
  }

  /// Loads icon bytes for `link`, trying its full host first and falling back to its registrable
  /// domain when the full host has no icon. Returns nil when no candidate yields an icon.
  public func load(for link: URL) async -> Data? {
    let candidates = SiteIcon.sites(of: link)
    guard !candidates.isEmpty else { return nil }
    let gen = generation
    for candidate in candidates {
      if let data = await loadCandidate(candidate, generation: gen) {
        return generation == gen ? data : nil
      }
      if generation != gen { return nil }
    }
    return nil
  }

  /// Forgets all cached icons, negative cache entries and failure backoff, and cancels in-flight
  /// loads.
  public func clear() {
    generation += 1
    for task in inFlight.values { task.cancel() }
    inFlight.removeAll()
    cached.removeAll()
    cacheOrder.removeAll()
    missingUntil.removeAll()
    failed.removeAll()
  }

  private func loadCandidate(_ candidate: String, generation gen: Int) async -> Data? {
    let current = now()
    if let entry = cached[candidate] {
      if current < entry.expiresAt {
        touchOrder(candidate)
        return entry.data
      }
      cached.removeValue(forKey: candidate)
      cacheOrder.removeAll { $0 == candidate }
    }
    if let until = missingUntil[candidate] {
      if current < until { return nil }
      missingUntil.removeValue(forKey: candidate)
    }
    if let pending = inFlight[candidate] {
      return await pending.value
    }
    if let failure = failed[candidate] {
      if current.timeIntervalSince(failure.at) < retryDelay(for: failure.count) {
        return nil
      }
    }
    guard let source = SiteIcon.serviceURL(forSite: candidate) else { return nil }

    let file = folder?.appending(path: candidate)
    let maxBytes = self.maxBytes
    let keptFor = self.keptFor
    let noneKeptFor = self.noneKeptFor
    let nowClock = self.now
    let validate = self.validate
    let fetch = self.fetch

    // Detached so one caller's cancellation (e.g. a scrolled-away SwiftUI row) does not abort a
    // fallback fetch shared by another subdomain; `clear()` cancels it explicitly.
    let task = Task.detached(priority: .utility) { () -> Data? in
      let checkTime = nowClock()
      let outcome: Outcome
      if let file,
        let disk = Self.readDiskCache(
          file: file, now: checkTime, maxBytes: maxBytes, keptFor: keptFor,
          noneKeptFor: noneKeptFor, validate: validate)
      {
        switch disk {
        case .icon(let data, let expiresAt):
          outcome = .cachedIcon(data, expiresAt: expiresAt)
        case .missing(let until):
          outcome = .cachedMissing(until: until)
        }
      } else if Task.isCancelled {
        return nil
      } else {
        let result = await fetch(source)
        if Task.isCancelled { return nil }
        let doneTime = nowClock()
        switch result {
        case .icon(let data) where !data.isEmpty && data.count <= maxBytes && validate(data):
          outcome = .fetchedIcon(data, at: doneTime)
        case .icon, .missing:
          outcome = .fetchedMissing(at: doneTime)
        case .unreachable:
          outcome = .unreachable(at: doneTime)
        }
      }
      return await self.finishCandidate(candidate, generation: gen, outcome: outcome)
    }
    inFlight[candidate] = task
    return await task.value
  }

  private func finishCandidate(_ candidate: String, generation gen: Int, outcome: Outcome) -> Data? {
    guard generation == gen else { return nil }
    inFlight.removeValue(forKey: candidate)
    switch outcome {
    case .cachedIcon(let data, let expiresAt):
      failed.removeValue(forKey: candidate)
      missingUntil.removeValue(forKey: candidate)
      rememberIcon(candidate, data: data, expiresAt: expiresAt)
      return data
    case .cachedMissing(let until):
      failed.removeValue(forKey: candidate)
      missingUntil[candidate] = until
      return nil
    case .fetchedIcon(let data, let at):
      failed.removeValue(forKey: candidate)
      missingUntil.removeValue(forKey: candidate)
      rememberIcon(candidate, data: data, expiresAt: at.addingTimeInterval(keptFor))
      if let folder {
        Self.writeDiskCache(data: data, candidate: candidate, folder: folder, modifiedAt: at)
      }
      return data
    case .fetchedMissing(let at):
      failed.removeValue(forKey: candidate)
      missingUntil[candidate] = at.addingTimeInterval(noneKeptFor)
      if let folder {
        // Persist an empty sentinel file for one day to avoid re-asking Google for known misses.
        Self.writeDiskCache(data: Data(), candidate: candidate, folder: folder, modifiedAt: at)
      }
      return nil
    case .unreachable(let at):
      let count = (failed[candidate]?.count ?? 0) + 1
      failed[candidate] = Failure(at: at, count: count)
      return nil
    }
  }

  private func rememberIcon(_ candidate: String, data: Data, expiresAt: Date) {
    cached[candidate] = CachedIcon(data: data, expiresAt: expiresAt)
    touchOrder(candidate)
    while cacheOrder.count > maxMemoryEntries {
      let oldest = cacheOrder.removeFirst()
      cached.removeValue(forKey: oldest)
    }
  }

  private func touchOrder(_ candidate: String) {
    cacheOrder.removeAll { $0 == candidate }
    cacheOrder.append(candidate)
  }

  private func retryDelay(for failures: Int) -> TimeInterval {
    min(retryBase * pow(2.0, Double(max(failures - 1, 0))), retryMax)
  }

  private static func readDiskCache(
    file: URL,
    now: Date,
    maxBytes: Int,
    keptFor: TimeInterval,
    noneKeptFor: TimeInterval,
    validate: Validator
  ) -> DiskEntry? {
    guard
      let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
      let data = try? Data(contentsOf: file)
    else { return nil }
    let age = now.timeIntervalSince(modified)
    if data.isEmpty {
      return age < noneKeptFor ? .missing(until: modified.addingTimeInterval(noneKeptFor)) : nil
    }
    guard age < keptFor, data.count <= maxBytes, validate(data) else { return nil }
    return .icon(data, expiresAt: modified.addingTimeInterval(keptFor))
  }

  private static func writeDiskCache(data: Data, candidate: String, folder: URL, modifiedAt: Date) {
    let file = folder.appending(path: candidate)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try? data.write(to: file, options: .atomic)
    try? FileManager.default.setAttributes([.modificationDate: modifiedAt], ofItemAtPath: file.path)
  }
}
