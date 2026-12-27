import Foundation
import Synchronization
import Testing

@testable import KettuKit

@Suite("Media file fingerprint validation and caching (#401)")
struct MediaFileCacheTests {
  /// Deterministic synthetic clock for instant, flake-free TTL and cooldown tests.
  private final class FakeClock: Sendable {
    private let current = Mutex<ContinuousClock.Instant>(.now)

    var now: ContinuousClock.Instant {
      current.withLock { $0 }
    }

    func advance(by duration: Duration) {
      current.withLock { $0 = $0.advanced(by: duration) }
    }
  }

  /// Lightweight Sendable reference thumbnail stand-in for cross-platform `swift test`.
  private final class StubThumbnail: Sendable, Equatable {
    let tag: String
    let bytes: Data

    init(tag: String, bytes: Data) {
      self.tag = tag
      self.bytes = bytes
    }

    static func == (lhs: StubThumbnail, rhs: StubThumbnail) -> Bool {
      lhs.tag == rhs.tag && lhs.bytes == rhs.bytes
    }
  }

  private struct TransportFailure: Error, Equatable {}

  /// Keeps all it is given until it is told to let go. The cache under test uses it inside its lock.
  private final class HoldingStore<Value: AnyObject>: MediaCacheStore<Value> {
    private var kept: [NSString: Value] = [:]

    init() { super.init(costLimit: 0) }

    override func object(forKey key: NSString) -> Value? { kept[key] }
    override func setObject(_ value: Value, forKey key: NSString, cost: Int) { kept[key] = value }
    override func removeObject(forKey key: NSString) { kept[key] = nil }
    override func removeAllObjects() { kept = [:] }
  }

  /// Lets go of all it is given at once, as the app's may when the system is short of memory.
  private final class EmptyStore<Value: AnyObject>: MediaCacheStore<Value> {
    init() { super.init(costLimit: 0) }

    override func object(forKey key: NSString) -> Value? { nil }
    override func setObject(_ value: Value, forKey key: NSString, cost: Int) {}
  }

  private static func holdingCache(_ clock: FakeClock) -> MediaResourceCache<StubThumbnail> {
    MediaResourceCache(
      bytes: HoldingStore(), thumbnails: HoldingStore(), revalidationInterval: .seconds(5), now: { clock.now })
  }

  private static func emptyCache(_ clock: FakeClock) -> MediaResourceCache<StubThumbnail> {
    MediaResourceCache(
      bytes: EmptyStore(), thumbnails: EmptyStore(), revalidationInterval: .seconds(5), now: { clock.now })
  }

  private static func fileRead(
    name: String = "preview.png",
    mimeType: String = "image/png",
    bytes: Data,
    size: Int? = nil,
    width: Int? = 640,
    height: Int? = 480,
    mtimeMs: Double? = nil,
    version: String? = nil,
    probeOnly: Bool = false
  ) -> MediaRead {
    let media = MediaFile(
      name: name,
      kind: .image,
      mimeType: mimeType,
      size: size ?? bytes.count,
      width: width,
      height: height,
      mtimeMs: mtimeMs,
      version: version)
    let payload = probeOnly ? Data() : bytes
    return .granted(media: media, offset: 0, length: payload.count, bytes: payload)
  }

  // MARK: - Protocol Decoding & Fingerprint Extraction

  @Test func mediaFileDecodesVersionAndMtimeMsWithLegacyFallback() throws {
    let modernRead = try MediaRead(
      json: [
        "kind": "granted",
        "media": [
          "name": "shot.png",
          "kind": "image",
          "mimeType": "image/png",
          "size": 1024,
          "width": 800,
          "height": 600,
          "mtimeMs": .double(1_734_567_890_123.5),
          "version": "1024:1734567890123.5:1734567890123.5:deadbeef01234567",
        ],
        "offset": 0,
        "length": 0,
        "bytes": .bytes(Data()),
      ])
    guard case .granted(let modern, 0, 0, let empty) = modernRead else {
      Issue.record("Expected granted probe read")
      return
    }
    #expect(empty.isEmpty)
    #expect(modern.mtimeMs == 1_734_567_890_123.5)
    #expect(modern.version == "1024:1734567890123.5:1734567890123.5:deadbeef01234567")
    let modernFP = MediaFileFingerprint(modern)
    #expect(modernFP.supportsLightweightProbe)

    // Integer JSON `mtimeMs` decodes cleanly as Double.
    let intMtimeRead = try MediaRead(
      json: [
        "kind": "granted",
        "media": [
          "name": "shot.png",
          "kind": "image",
          "mimeType": "image/png",
          "size": 1024,
          "mtimeMs": 1_734_567_890_000,
        ],
        "offset": 0,
        "length": 0,
        "bytes": .bytes(Data()),
      ])
    guard case .granted(let intMtime, _, _, _) = intMtimeRead else {
      Issue.record("Expected granted integer mtimeMs read")
      return
    }
    #expect(intMtime.mtimeMs == 1_734_567_890_000.0)
    #expect(intMtime.version == nil)
    #expect(MediaFileFingerprint(intMtime).supportsLightweightProbe)

    // Legacy host omitting both `mtimeMs` and `version` decodes safely.
    let legacyJSON = Data(#"{"name":"old.png","kind":"image","mimeType":"image/png","size":512}"#.utf8)
    let legacy = try JSONDecoder().decode(MediaFile.self, from: legacyJSON)
    #expect(legacy.mtimeMs == nil)
    #expect(legacy.version == nil)
    let legacyFP = MediaFileFingerprint(legacy)
    #expect(!legacyFP.supportsLightweightProbe)
    #expect(!legacyFP.matchesForReuse(legacyFP))

    // Blank version strings and non-finite mtimeMs sanitize to nil.
    let malformed = MediaFile(
      name: "bad.png", kind: .image, mimeType: "image/png", size: 100, mtimeMs: .nan, version: "   ")
    let sanitized = MediaFileFingerprint(malformed)
    #expect(sanitized.mtimeMs == nil)
    #expect(sanitized.version == nil)
    #expect(!sanitized.supportsLightweightProbe)
  }

  // MARK: - Version / mtimeMs / Size Change Invalidation

  @Test func sameNameFileVersionChangeInvalidatesBytesAndAllThumbnailVariants() async throws {
    let clock = FakeClock()
    let cache = Self.holdingCache(clock)
    let key = MediaCacheKey.file(
      hostId: "host-1", projectPath: "/Users/alice/app", path: "out/render.png", sessionId: "s-1")
    let smallVariant = MediaThumbnailVariant(width: 38, height: 26, scale: 2)
    let retinaVariant = MediaThumbnailVariant(width: 38, height: 26, scale: 3)

    // Both versions intentionally share identical byte count and mtimeMs; only `version` changes.
    let v1Bytes = Data("IMAGE-V1".utf8)
    let v2Bytes = Data("IMAGE-V2".utf8)
    #expect(v1Bytes.count == v2Bytes.count)

    struct DiskState: Sendable {
      var bytes: Data
      var version: String
      var mtimeMs: Double
      var probeCount = 0
      var fullCount = 0
      var decodeCount = 0
    }
    let disk = Mutex(DiskState(bytes: v1Bytes, version: "8:1000:1000:aaaa", mtimeMs: 1000))

    let probe: @Sendable () async throws -> MediaRead = {
      disk.withLock { s in
        s.probeCount += 1
        return Self.fileRead(bytes: s.bytes, mtimeMs: s.mtimeMs, version: s.version, probeOnly: true)
      }
    }
    let readFull: @Sendable () async throws -> MediaRead = {
      disk.withLock { s in
        s.fullCount += 1
        return Self.fileRead(bytes: s.bytes, mtimeMs: s.mtimeMs, version: s.version)
      }
    }
    let decode: @Sendable (Data, MediaFile?) async throws -> (thumbnail: StubThumbnail, cost: Int) = { data, media in
      let seq = disk.withLock { s -> Int in
        s.decodeCount += 1
        return s.decodeCount
      }
      return (StubThumbnail(tag: "\(media?.version ?? "none")#\(seq)", bytes: data), data.count)
    }

    // 1. Cold load populates byte cache and two thumbnail variants.
    let thumbSmallV1 = try await cache.loadFileThumbnail(
      for: key, variant: smallVariant, maxBytes: 1024, probe: probe, readFull: readFull, decode: decode)
    let thumbRetinaV1 = try await cache.loadFileThumbnail(
      for: key, variant: retinaVariant, maxBytes: 1024, probe: probe, readFull: readFull, decode: decode)
    #expect(thumbSmallV1.thumbnail.bytes == v1Bytes)
    #expect(thumbRetinaV1.thumbnail.bytes == v1Bytes)
    #expect(thumbSmallV1.revision == thumbRetinaV1.revision)
    #expect(cache.keptThumbnail(for: key, variant: smallVariant)?.thumbnail == thumbSmallV1.thumbnail)
    #expect(cache.keptThumbnail(for: key, variant: retinaVariant)?.thumbnail == thumbRetinaV1.thumbnail)

    let afterCold = disk.withLock { ($0.probeCount, $0.fullCount, $0.decodeCount) }
    #expect(afterCold == (0, 1, 2))

    // 2. Within freshness window, repeated loads hit cache with 0 RPCs and 0 decodes.
    clock.advance(by: .seconds(2))
    let cachedBytes = try await cache.loadFileBytes(for: key, maxBytes: 1024, probe: probe, readFull: readFull)
    let cachedThumb = try await cache.loadFileThumbnail(
      for: key, variant: smallVariant, maxBytes: 1024, probe: probe, readFull: readFull, decode: decode)
    #expect(cachedBytes.data == v1Bytes)
    #expect(!cachedBytes.contentChanged)
    #expect(cachedThumb.thumbnail == thumbSmallV1.thumbnail)
    #expect(disk.withLock { ($0.probeCount, $0.fullCount, $0.decodeCount) } == (0, 1, 2))

    // 3. Overwrite the same filename on disk with new version and trigger session invalidation (new turn).
    disk.withLock { s in
      s.bytes = v2Bytes
      s.version = "8:1000:1000:bbbb"
    }
    cache.invalidateSession(hostId: "host-1", sessionId: "s-1")
    #expect(cache.needsRevalidation(for: key))

    // 4. Reloading bytes probes (`length: 0`), detects version mismatch, downloads new bytes,
    //    advances revision, and evicts BOTH previously cached thumbnail variants.
    let updatedBytes = try await cache.loadFileBytes(for: key, maxBytes: 1024, probe: probe, readFull: readFull)
    #expect(updatedBytes.data == v2Bytes)
    #expect(updatedBytes.contentChanged)
    #expect(updatedBytes.revision != thumbSmallV1.revision)
    #expect(cache.keptThumbnail(for: key, variant: smallVariant) == nil)
    #expect(cache.keptThumbnail(for: key, variant: retinaVariant) == nil)

    let afterUpdate = disk.withLock { ($0.probeCount, $0.fullCount, $0.decodeCount) }
    #expect(afterUpdate == (1, 2, 2))

    // 5. Loading thumbnail now decodes from updated in-memory bytes (0 extra RPCs).
    let thumbSmallV2 = try await cache.loadFileThumbnail(
      for: key, variant: smallVariant, maxBytes: 1024, probe: probe, readFull: readFull, decode: decode)
    #expect(thumbSmallV2.thumbnail.bytes == v2Bytes)
    #expect(thumbSmallV2.revision == updatedBytes.revision)
    #expect(disk.withLock { ($0.probeCount, $0.fullCount, $0.decodeCount) } == (1, 2, 3))
  }

  @Test func mtimeMsAndSizeChangesInvalidateAndCanonicalPathsShareCache() async throws {
    let clock = FakeClock()
    let cache = Self.holdingCache(clock)

    // Different spellings of the same file within the same project & session collapse to one key.
    let relKey = MediaCacheKey.file(
      hostId: "h1", projectPath: "/Users/alice/app/", path: "./assets/chart.png", sessionId: "s-1")
    let absKey = MediaCacheKey.file(
      hostId: "h1", projectPath: "/Users/alice/app", path: "/Users/alice/app/assets/chart.png", sessionId: "s-1")
    let uriKey = MediaCacheKey.file(
      hostId: "h1", projectPath: "/Users/alice/app", path: "file:///Users/alice/app/assets/chart.png", sessionId: "s-1")
    let otherSessionKey = MediaCacheKey.file(
      hostId: "h1", projectPath: "/Users/alice/app", path: "assets/chart.png", sessionId: "s-2")

    #expect(relKey == absKey)
    #expect(relKey == uriKey)
    #expect(relKey != otherSessionKey)

    // Host reporting `mtimeMs` + `size` without `version`.
    let state = Mutex<(bytes: Data, mtimeMs: Double, probes: Int, fulls: Int)>((Data("v1".utf8), 1_000, 0, 0))
    let probe: @Sendable () async throws -> MediaRead = {
      state.withLock { s in
        s.probes += 1
        return Self.fileRead(bytes: s.bytes, mtimeMs: s.mtimeMs, version: nil, probeOnly: true)
      }
    }
    let readFull: @Sendable () async throws -> MediaRead = {
      state.withLock { s in
        s.fulls += 1
        return Self.fileRead(bytes: s.bytes, mtimeMs: s.mtimeMs, version: nil)
      }
    }

    let first = try await cache.loadFileBytes(for: relKey, maxBytes: 1024, probe: probe, readFull: readFull)
    #expect(first.data == Data("v1".utf8))
    // Equivalent absolute path hits warm cache directly.
    let viaAbs = try await cache.loadFileBytes(for: absKey, maxBytes: 1024, probe: probe, readFull: readFull)
    #expect(viaAbs.data == Data("v1".utf8))
    #expect(state.withLock { ($0.probes, $0.fulls) } == (0, 1))

    // Also load in `s-2` to verify session isolation.
    _ = try await cache.loadFileBytes(for: otherSessionKey, maxBytes: 1024, probe: probe, readFull: readFull)
    #expect(state.withLock { ($0.probes, $0.fulls) } == (0, 2))

    // Change only `mtimeMs` (same size) and invalidate only `s-1`.
    state.withLock { s in
      s.bytes = Data("v2".utf8)
      s.mtimeMs = 2_000
    }
    cache.invalidateSession(hostId: "h1", sessionId: "s-1")
    #expect(cache.needsRevalidation(for: uriKey))
    #expect(!cache.needsRevalidation(for: otherSessionKey))

    let afterMtime = try await cache.loadFileBytes(for: uriKey, maxBytes: 1024, probe: probe, readFull: readFull)
    #expect(afterMtime.data == Data("v2".utf8))
    #expect(afterMtime.contentChanged)
    #expect(state.withLock { ($0.probes, $0.fulls) } == (1, 3))

    // Change only `size` (same `mtimeMs`) and force revalidation (as MediaViewer does).
    state.withLock { s in
      s.bytes = Data("v3-larger".utf8)
    }
    let afterSize = try await cache.loadFileBytes(
      for: absKey, maxBytes: 1024, policy: .force, probe: probe, readFull: readFull)
    #expect(afterSize.data == Data("v3-larger".utf8))
    #expect(afterSize.contentChanged)
    #expect(afterSize.revision != afterMtime.revision)
    #expect(state.withLock { ($0.probes, $0.fulls) } == (2, 4))
  }

  // MARK: - Unchanged Fingerprint Reuse & Evicted-Bytes Warm Thumbnail

  @Test func unchangedFingerprintReusesBytesAndThumbnailsWithoutRedownloading() async throws {
    let clock = FakeClock()
    let cache = Self.holdingCache(clock)
    let key = MediaCacheKey.file(hostId: "h1", projectPath: "/p", path: "diagram.png", sessionId: "s1")
    let variant = MediaThumbnailVariant(width: 38, height: 26, scale: 3)
    let imageBytes = Data(repeating: 0x42, count: 256)

    let counters = Mutex<(probes: Int, fulls: Int, decodes: Int)>((0, 0, 0))
    let probe: @Sendable () async throws -> MediaRead = {
      counters.withLock { $0.probes += 1 }
      return Self.fileRead(bytes: imageBytes, mtimeMs: 5_000, version: "256:5000:5000:abcd", probeOnly: true)
    }
    let readFull: @Sendable () async throws -> MediaRead = {
      counters.withLock { $0.fulls += 1 }
      return Self.fileRead(bytes: imageBytes, mtimeMs: 5_000, version: "256:5000:5000:abcd")
    }
    let decode: @Sendable (Data, MediaFile?) async throws -> (thumbnail: StubThumbnail, cost: Int) = { data, _ in
      let n = counters.withLock { c -> Int in
        c.decodes += 1
        return c.decodes
      }
      return (StubThumbnail(tag: "thumb-\(n)", bytes: data), 64)
    }

    let firstThumb = try await cache.loadFileThumbnail(
      for: key, variant: variant, maxBytes: 1024, probe: probe, readFull: readFull, decode: decode)
    #expect(counters.withLock { ($0.probes, $0.fulls, $0.decodes) } == (0, 1, 1))

    // Advance past freshness TTL -> single lightweight probe, 0 full downloads, 0 thumbnail re-decodes.
    clock.advance(by: .seconds(6))
    let afterTTL = try await cache.loadFileThumbnail(
      for: key, variant: variant, maxBytes: 1024, probe: probe, readFull: readFull, decode: decode)
    #expect(afterTTL.thumbnail == firstThumb.thumbnail)
    #expect(afterTTL.revision == firstThumb.revision)
    #expect(!afterTTL.contentChanged)
    #expect(counters.withLock { ($0.probes, $0.fulls, $0.decodes) } == (1, 1, 1))

    // Force revalidation (e.g., MediaViewer open) -> single lightweight probe, still 0 full downloads.
    let afterForce = try await cache.loadFileBytes(
      for: key, maxBytes: 1024, policy: .force, probe: probe, readFull: readFull)
    #expect(afterForce.data == imageBytes)
    #expect(afterForce.revision == firstThumb.revision)
    #expect(!afterForce.contentChanged)
    #expect(counters.withLock { ($0.probes, $0.fulls, $0.decodes) } == (2, 1, 1))
  }

  @Test func evictedBytesWithWarmThumbnailRevalidatesViaProbeWithoutFullDownload() async throws {
    let clock = FakeClock()
    // Tiny byte budget (64 B) forces `NSCache` to evict full bytes while thumbnails stay.
    let cache = MediaResourceCache<StubThumbnail>(
      bytes: MediaCacheStore(costLimit: 64),
      thumbnails: HoldingStore(),
      revalidationInterval: .seconds(5),
      now: { clock.now })
    let keyA = MediaCacheKey.file(hostId: "h1", projectPath: "/p", path: "a.png", sessionId: "s1")
    let keyB = MediaCacheKey.file(hostId: "h1", projectPath: "/p", path: "b.png", sessionId: "s1")
    let variant = MediaThumbnailVariant(width: 38, height: 26, scale: 2)

    let bytesA = Data(repeating: 0xAA, count: 60)
    let bytesB = Data(repeating: 0xBB, count: 60)
    let countersA = Mutex<(probes: Int, fulls: Int, decodes: Int)>((0, 0, 0))

    let probeA: @Sendable () async throws -> MediaRead = {
      countersA.withLock { $0.probes += 1 }
      return Self.fileRead(name: "a.png", bytes: bytesA, mtimeMs: 100, version: "60:100:100:aaaa", probeOnly: true)
    }
    let fullA: @Sendable () async throws -> MediaRead = {
      countersA.withLock { $0.fulls += 1 }
      return Self.fileRead(name: "a.png", bytes: bytesA, mtimeMs: 100, version: "60:100:100:aaaa")
    }
    let decodeA: @Sendable (Data, MediaFile?) async throws -> (thumbnail: StubThumbnail, cost: Int) = { data, _ in
      countersA.withLock { $0.decodes += 1 }
      return (StubThumbnail(tag: "a", bytes: data), 16)
    }

    let thumbA1 = try await cache.loadFileThumbnail(
      for: keyA, variant: variant, maxBytes: 1024, probe: probeA, readFull: fullA, decode: decodeA)
    // Load keyB so `byteCache` evicts keyA's 60-byte payload.
    _ = try await cache.loadFileBytes(
      for: keyB,
      maxBytes: 1024,
      probe: { Self.fileRead(name: "b.png", bytes: bytesB, mtimeMs: 200, version: "60:200:200:bbbb", probeOnly: true) },
      readFull: { Self.fileRead(name: "b.png", bytes: bytesB, mtimeMs: 200, version: "60:200:200:bbbb") })

    // Invalidate session and reload keyA's thumbnail: probe confirms unchanged, 0 extra full reads.
    cache.invalidateSession(hostId: "h1", sessionId: "s1")
    let thumbA2 = try await cache.loadFileThumbnail(
      for: keyA, variant: variant, maxBytes: 1024, probe: probeA, readFull: fullA, decode: decodeA)
    #expect(thumbA2.thumbnail == thumbA1.thumbnail)
    #expect(countersA.withLock { ($0.probes, $0.fulls, $0.decodes) } == (1, 1, 1))
  }

  // MARK: - A Cache That Keeps Nothing

  @Test func readsAndFollowsAFileWhenNothingIsKept() async throws {
    let clock = FakeClock()
    let cache = Self.emptyCache(clock)
    let key = MediaCacheKey.file(hostId: "h1", projectPath: "/p", path: "a.png", sessionId: "s1")
    let disk = Mutex((bytes: Data("first".utf8), version: "1", reads: 0))
    let probe: @Sendable () async throws -> MediaRead = {
      disk.withLock { Self.fileRead(bytes: $0.bytes, mtimeMs: 1, version: $0.version, probeOnly: true) }
    }
    let readFull: @Sendable () async throws -> MediaRead = {
      disk.withLock {
        $0.reads += 1
        return Self.fileRead(bytes: $0.bytes, mtimeMs: 1, version: $0.version)
      }
    }

    let first = try await cache.loadFileBytes(for: key, maxBytes: 1024, probe: probe, readFull: readFull)
    let again = try await cache.loadFileBytes(for: key, maxBytes: 1024, probe: probe, readFull: readFull)
    #expect(first.data == Data("first".utf8))
    #expect(again.data == first.data)
    #expect(again.revision == first.revision)
    #expect(!again.contentChanged)
    #expect(disk.withLock { $0.reads } == 2, "nothing was kept, so the file is read each time")

    disk.withLock {
      $0.bytes = Data("other".utf8)
      $0.version = "2"
    }
    let changed = try await cache.loadFileBytes(for: key, maxBytes: 1024, probe: probe, readFull: readFull)
    #expect(changed.data == Data("other".utf8))
    #expect(changed.revision != first.revision)
    #expect(changed.contentChanged)
  }

  @Test func decodesAThumbnailEachTimeWhenNothingIsKept() async throws {
    let clock = FakeClock()
    let cache = Self.emptyCache(clock)
    let key = MediaCacheKey.file(hostId: "h1", projectPath: "/p", path: "a.png", sessionId: "s1")
    let variant = MediaThumbnailVariant(width: 38, height: 26, scale: 2)
    let bytes = Data("picture".utf8)
    let decodes = Mutex(0)
    for _ in 0..<2 {
      let thumbnail = try await cache.loadFileThumbnail(
        for: key, variant: variant, maxBytes: 1024,
        probe: { Self.fileRead(bytes: bytes, mtimeMs: 1, version: "1", probeOnly: true) },
        readFull: { Self.fileRead(bytes: bytes, mtimeMs: 1, version: "1") },
        decode: { data, _ in
          decodes.withLock { $0 += 1 }
          return (StubThumbnail(tag: "t", bytes: data), data.count)
        })
      #expect(thumbnail.thumbnail == StubThumbnail(tag: "t", bytes: bytes))
      #expect(cache.keptThumbnail(for: key, variant: variant) == nil)
    }
    #expect(decodes.withLock { $0 } == 2)
  }

  @Test func readsAnImmutableSourceWhenNothingIsKept() async throws {
    let cache = Self.emptyCache(FakeClock())
    let key = MediaCacheKey.blob(hostId: "h1", sessionId: "s1", hash: "sha256-b1")
    let fetches = Mutex(0)
    for _ in 0..<2 {
      let read = try await cache.loadImmutableBytes(for: key) {
        fetches.withLock { $0 += 1 }
        return Data("blob".utf8)
      }
      #expect(read.data == Data("blob".utf8))
    }
    #expect(fetches.withLock { $0 } == 2)
  }

  // MARK: - Legacy Host Fallback (Missing version & mtimeMs)

  @Test func legacyHostWithoutFingerprintFieldsFallsBackSafelyAndUpgradesWhenSupported() async throws {
    let clock = FakeClock()
    let cache = Self.holdingCache(clock)
    let key = MediaCacheKey.file(hostId: "old-host", projectPath: "/p", path: "shot.png", sessionId: "s1")
    let variant = MediaThumbnailVariant(width: 38, height: 26, scale: 2)

    struct LegacyDisk: Sendable {
      var bytes: Data
      var mtimeMs: Double? = nil
      var version: String? = nil
      var probes = 0
      var fulls = 0
      var decodes = 0
    }
    let disk = Mutex(LegacyDisk(bytes: Data("AAAA".utf8)))

    let probe: @Sendable () async throws -> MediaRead = {
      disk.withLock { s in
        s.probes += 1
        return Self.fileRead(bytes: s.bytes, mtimeMs: s.mtimeMs, version: s.version, probeOnly: true)
      }
    }
    let readFull: @Sendable () async throws -> MediaRead = {
      disk.withLock { s in
        s.fulls += 1
        return Self.fileRead(bytes: s.bytes, mtimeMs: s.mtimeMs, version: s.version)
      }
    }
    let decode: @Sendable (Data, MediaFile?) async throws -> (thumbnail: StubThumbnail, cost: Int) = { data, _ in
      let seq = disk.withLock { s -> Int in
        s.decodes += 1
        return s.decodes
      }
      return (StubThumbnail(tag: "legacy-\(seq)", bytes: data), data.count)
    }

    // 1. Cold load from legacy host (no version, no mtimeMs).
    let t1 = try await cache.loadFileThumbnail(
      for: key, variant: variant, maxBytes: 1024, probe: probe, readFull: readFull, decode: decode)
    #expect(t1.thumbnail.bytes == Data("AAAA".utf8))
    #expect(disk.withLock { ($0.probes, $0.fulls, $0.decodes) } == (0, 1, 1))

    // 2. Within TTL, scrolling hits memory cache with 0 RPCs.
    clock.advance(by: .seconds(2))
    let freshHit = try await cache.loadFileBytes(for: key, maxBytes: 1024, probe: probe, readFull: readFull)
    #expect(freshHit.data == Data("AAAA".utf8))
    #expect(disk.withLock { ($0.probes, $0.fulls, $0.decodes) } == (0, 1, 1))

    // 3. After invalidation with identical content: skips useless probe, does 1 full read,
    //    recognizes identical bytes and keeps revision + existing thumbnail (no extra decode).
    cache.invalidateSession(hostId: "old-host", sessionId: "s1")
    let unchanged = try await cache.loadFileThumbnail(
      for: key, variant: variant, maxBytes: 1024, probe: probe, readFull: readFull, decode: decode)
    #expect(unchanged.thumbnail == t1.thumbnail)
    #expect(unchanged.revision == t1.revision)
    #expect(!unchanged.contentChanged)
    #expect(disk.withLock { ($0.probes, $0.fulls, $0.decodes) } == (0, 2, 1))

    // 4. Same-size overwrite on legacy host ("AAAA" -> "BBBB"): skips probe, full read detects
    //    changed bytes, evicts old thumbnail, bumps revision, and decodes updated thumbnail.
    disk.withLock { $0.bytes = Data("BBBB".utf8) }
    clock.advance(by: .seconds(6))
    let updated = try await cache.loadFileThumbnail(
      for: key, variant: variant, maxBytes: 1024, probe: probe, readFull: readFull, decode: decode)
    #expect(updated.thumbnail.bytes == Data("BBBB".utf8))
    #expect(updated.revision != t1.revision)
    #expect(updated.contentChanged)
    #expect(disk.withLock { ($0.probes, $0.fulls, $0.decodes) } == (0, 3, 2))

    // 5. If the host later upgrades and starts returning `version`/`mtimeMs`, the cache upgrades
    //    and uses lightweight `length: 0` probes on subsequent revalidations.
    disk.withLock { s in
      s.mtimeMs = 9_000
      s.version = "4:9000:9000:bbbb"
    }
    cache.invalidateSession(hostId: "old-host", sessionId: "s1")
    let upgraded = try await cache.loadFileBytes(for: key, maxBytes: 1024, probe: probe, readFull: readFull)
    #expect(upgraded.data == Data("BBBB".utf8))
    #expect(disk.withLock { ($0.probes, $0.fulls) } == (0, 4))

    cache.invalidateSession(hostId: "old-host", sessionId: "s1")
    let probedAfterUpgrade = try await cache.loadFileBytes(for: key, maxBytes: 1024, probe: probe, readFull: readFull)
    #expect(probedAfterUpgrade.data == Data("BBBB".utf8))
    #expect(disk.withLock { ($0.probes, $0.fulls) } == (1, 4))

    // 6. If a probe unexpectedly drops validators (returns nil version & nil mtimeMs), safely fall back to full read.
    disk.withLock { s in
      s.bytes = Data("CCCC".utf8)
      s.mtimeMs = nil
      s.version = nil
    }
    cache.invalidateSession(hostId: "old-host", sessionId: "s1")
    let safeFallback = try await cache.loadFileBytes(for: key, maxBytes: 1024, probe: probe, readFull: readFull)
    #expect(safeFallback.data == Data("CCCC".utf8))
    #expect(safeFallback.contentChanged)
    #expect(disk.withLock { ($0.probes, $0.fulls) } == (2, 5))
  }

  // MARK: - Immutable Non-.file Sources

  @Test func immutableBlobAndCarriedSourcesHitDirectlyWithoutRevalidation() async throws {
    let clock = FakeClock()
    let cache = Self.holdingCache(clock)
    let blobKey = MediaCacheKey.blob(hostId: "h1", sessionId: "s1", hash: "sha256-deadbeef")
    let carriedKey = MediaCacheKey.carried(hostId: "h1", key: "s1/e1#0")
    let variant = MediaThumbnailVariant(width: 38, height: 26, scale: 3)

    #expect(!blobKey.isMutableFile)
    #expect(!carriedKey.isMutableFile)
    #expect(!cache.needsRevalidation(for: blobKey))
    #expect(!cache.needsRevalidation(for: carriedKey))

    let counters = Mutex<(blobFetches: Int, carriedFetches: Int, decodes: Int)>((0, 0, 0))
    let blobData = Data("blob-image".utf8)
    let carriedData = Data("carried-image".utf8)

    let blobThumb1 = try await cache.loadImmutableThumbnail(
      for: blobKey,
      variant: variant,
      fetch: {
        counters.withLock { $0.blobFetches += 1 }
        return blobData
      },
      decode: { data, _ in
        counters.withLock { $0.decodes += 1 }
        return (StubThumbnail(tag: "blob", bytes: data), data.count)
      })
    let carriedBytes1 = try await cache.loadImmutableBytes(for: carriedKey) {
      counters.withLock { $0.carriedFetches += 1 }
      return carriedData
    }

    // Advance time far beyond TTL and trigger every invalidation scope.
    clock.advance(by: .seconds(3600))
    cache.invalidateAll()
    cache.invalidateHost("h1")
    cache.invalidateSession(hostId: "h1", sessionId: "s1")
    cache.invalidateProject(hostId: "h1", projectPath: "/p")
    cache.invalidateItem(blobKey)
    #expect(!cache.needsRevalidation(for: blobKey))
    #expect(!cache.needsRevalidation(for: carriedKey))

    // Both immutable sources hit directly with 0 extra fetches or decodes.
    let blobThumb2 = try await cache.loadImmutableThumbnail(
      for: blobKey,
      variant: variant,
      fetch: {
        counters.withLock { $0.blobFetches += 1 }
        return blobData
      },
      decode: { data, _ in
        counters.withLock { $0.decodes += 1 }
        return (StubThumbnail(tag: "blob", bytes: data), data.count)
      })
    let carriedBytes2 = try await cache.loadImmutableBytes(for: carriedKey) {
      counters.withLock { $0.carriedFetches += 1 }
      return carriedData
    }
    #expect(blobThumb2.thumbnail == blobThumb1.thumbnail)
    #expect(carriedBytes2.data == carriedBytes1.data)
    #expect(counters.withLock { ($0.blobFetches, $0.carriedFetches, $0.decodes) } == (1, 1, 1))

    // `trimMemory` releases immutable cache entries cleanly.
    cache.trimMemory()
    #expect(cache.keptThumbnail(for: blobKey, variant: variant) == nil)
    _ = try await cache.loadImmutableBytes(for: carriedKey) {
      counters.withLock { $0.carriedFetches += 1 }
      return carriedData
    }
    #expect(counters.withLock { $0.carriedFetches } == 2)
  }

  // MARK: - Concurrency Deduplication, Cancellation & Epoch Ordering

  @Test func concurrentRequestsDeduplicateAndIsolateWaiterCancellation() async throws {
    let clock = FakeClock()
    let cache = Self.holdingCache(clock)
    let key = MediaCacheKey.file(hostId: "h1", projectPath: "/p", path: "shared.png", sessionId: "s1")
    let payloadV1 = Data("shared-v1".utf8)
    let payloadV2 = Data("shared-v2".utf8)

    final class Counters: Sendable {
      let calls = Mutex<(probes: Int, fulls: Int)>((0, 0))
    }
    let counters = Counters()

    // 1. Six concurrent cold misses coalesce into a single `readFull` RPC.
    let results = try await withThrowingTaskGroup(of: MediaBytesPayload.self) { group in
      for _ in 0..<6 {
        group.addTask {
          try await cache.loadFileBytes(
            for: key,
            maxBytes: 1024,
            probe: {
              counters.calls.withLock { $0.probes += 1 }
              return Self.fileRead(bytes: payloadV1, mtimeMs: 100, version: "v1", probeOnly: true)
            },
            readFull: {
              counters.calls.withLock { $0.fulls += 1 }
              try await Task.sleep(for: .milliseconds(30))
              return Self.fileRead(bytes: payloadV1, mtimeMs: 100, version: "v1")
            })
        }
      }
      var collected: [MediaBytesPayload] = []
      for try await item in group { collected.append(item) }
      return collected
    }
    #expect(results.count == 6)
    #expect(results.allSatisfy { $0.data == payloadV1 && $0.revision == results[0].revision })
    #expect(counters.calls.withLock { ($0.probes, $0.fulls) } == (0, 1))

    // 2. Partial cancellation: waiter A cancels while waiter B shares the same in-flight revalidation;
    //    waiter A receives CancellationError while waiter B completes successfully.
    cache.invalidateSession(hostId: "h1", sessionId: "s1")
    let gate = Mutex<CheckedContinuation<Void, Never>?>(nil)
    let probeEntered = Mutex(false)

    let sharedProbe: @Sendable () async throws -> MediaRead = {
      counters.calls.withLock { $0.probes += 1 }
      await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
        gate.withLock { $0 = cont }
        probeEntered.withLock { $0 = true }
      }
      return Self.fileRead(bytes: payloadV2, mtimeMs: 200, version: "v2", probeOnly: true)
    }
    let sharedFull: @Sendable () async throws -> MediaRead = {
      counters.calls.withLock { $0.fulls += 1 }
      return Self.fileRead(bytes: payloadV2, mtimeMs: 200, version: "v2")
    }

    let waiterA = Task {
      try await cache.loadFileBytes(for: key, maxBytes: 1024, probe: sharedProbe, readFull: sharedFull)
    }
    // Wait until waiterA's shared probe is in flight. When the system is short of memory it empties
    // the cache, and then nothing is probed: that fails here rather than waits for ever.
    try await waitFor { probeEntered.withLock { $0 } }
    let waiterB = Task {
      try await cache.loadFileBytes(for: key, maxBytes: 1024, probe: sharedProbe, readFull: sharedFull)
    }
    // Give waiterB a moment to attach to the shared operation, then cancel waiterA only.
    try await Task.sleep(for: .milliseconds(15))
    waiterA.cancel()
    let aResult = await waiterA.result
    if case .failure(let err) = aResult {
      #expect(err is CancellationError)
    } else {
      Issue.record("Expected cancelled waiterA to throw CancellationError")
    }

    // Release the shared probe -> waiterB finishes with v2 without restarting the probe.
    gate.withLock { g in
      let c = g
      g = nil
      return c
    }?.resume()
    let bPayload = try await waiterB.value
    #expect(bPayload.data == payloadV2)
    #expect(bPayload.contentChanged)
    #expect(counters.calls.withLock { ($0.probes, $0.fulls) } == (1, 2))

    // 3. Full cancellation: when the sole waiter cancels, the underlying task is cancelled and a
    //    subsequent caller starts fresh and succeeds cleanly.
    let cancelKey = MediaCacheKey.file(hostId: "h1", projectPath: "/p", path: "cancel-sole.png", sessionId: "s1")
    let cancelEntered = Mutex<CheckedContinuation<Void, Never>?>(nil)
    let cancelStartedFlag = Mutex(false)
    let underlyingCancelled = Mutex(false)

    let soleWaiter = Task {
      try await cache.loadFileBytes(
        for: cancelKey,
        maxBytes: 1024,
        probe: { Self.fileRead(bytes: payloadV1, mtimeMs: 100, version: "v1", probeOnly: true) },
        readFull: {
          let notify = cancelEntered.withLock { s -> CheckedContinuation<Void, Never>? in
            cancelStartedFlag.withLock { $0 = true }
            let c = s
            s = nil
            return c
          }
          notify?.resume()
          do {
            try await Task.sleep(for: .seconds(5))
          } catch is CancellationError {
            underlyingCancelled.withLock { $0 = true }
            throw CancellationError()
          }
          return Self.fileRead(bytes: payloadV1, mtimeMs: 100, version: "v1")
        })
    }
    await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
      let already = cancelEntered.withLock { s -> Bool in
        if cancelStartedFlag.withLock({ $0 }) { return true }
        s = cont
        return false
      }
      if already { cont.resume() }
    }
    soleWaiter.cancel()
    let soleResult = await soleWaiter.result
    if case .failure(let err) = soleResult {
      #expect(err is CancellationError)
    } else {
      Issue.record("Expected cancelled sole waiter to throw CancellationError")
    }
    try await Task.sleep(for: .milliseconds(20))
    #expect(underlyingCancelled.withLock { $0 })

    let recovered = try await cache.loadFileBytes(
      for: cancelKey,
      maxBytes: 1024,
      probe: { Self.fileRead(bytes: payloadV1, mtimeMs: 100, version: "v1", probeOnly: true) },
      readFull: { Self.fileRead(bytes: payloadV1, mtimeMs: 100, version: "v1") })
    #expect(recovered.data == payloadV1)
  }

  @Test func invalidationMidFlightStartsFreshEpochAndPreventsStaleOverwrite() async throws {
    let clock = FakeClock()
    let cache = Self.holdingCache(clock)
    let key = MediaCacheKey.file(hostId: "h1", projectPath: "/p", path: "race.png", sessionId: "s1")

    let r1Entered = Mutex<CheckedContinuation<Void, Never>?>(nil)
    let r1Gate = Mutex<CheckedContinuation<Void, Never>?>(nil)
    let r1StartedFlag = Mutex(false)

    // R1 starts at epoch 0 and stalls before returning stale v1.
    let r1 = Task {
      try await cache.loadFileBytes(
        for: key,
        maxBytes: 1024,
        probe: { Self.fileRead(bytes: Data("v1".utf8), mtimeMs: 100, version: "v1", probeOnly: true) },
        readFull: {
          await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            let notify = r1Entered.withLock { s -> CheckedContinuation<Void, Never>? in
              r1StartedFlag.withLock { $0 = true }
              let c = s
              s = nil
              return c
            }
            r1Gate.withLock { $0 = cont }
            notify?.resume()
          }
          return Self.fileRead(bytes: Data("v1".utf8), mtimeMs: 100, version: "v1")
        })
    }

    await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
      let already = r1Entered.withLock { s -> Bool in
        if r1StartedFlag.withLock({ $0 }) { return true }
        s = cont
        return false
      }
      if already { cont.resume() }
    }

    // Session invalidates while R1 is still in flight -> R2 must NOT join R1.
    cache.invalidateSession(hostId: "h1", sessionId: "s1")
    let r2Payload = try await cache.loadFileBytes(
      for: key,
      maxBytes: 1024,
      probe: { Self.fileRead(bytes: Data("v2".utf8), mtimeMs: 200, version: "v2", probeOnly: true) },
      readFull: { Self.fileRead(bytes: Data("v2".utf8), mtimeMs: 200, version: "v2") })
    #expect(r2Payload.data == Data("v2".utf8))

    // Now let stale R1 finish: it must NOT overwrite R2's newer cache entry.
    r1Gate.withLock { g in
      let c = g
      g = nil
      return c
    }?.resume()
    _ = try await r1.value

    let afterBoth = try await cache.loadFileBytes(
      for: key,
      maxBytes: 1024,
      probe: {
        Issue.record("Expected fresh v2 cache hit without extra probe")
        return .notFound
      },
      readFull: {
        Issue.record("Expected fresh v2 cache hit without extra full read")
        return .notFound
      })
    #expect(afterBoth.data == Data("v2".utf8))
    #expect(afterBoth.revision == r2Payload.revision)
  }

  // MARK: - Error Handling, Out-of-Band Probes & Cooldowns

  @Test func errorHandlingCoversColdMissDeletedTooLargeAndTransientProbeErrors() async throws {
    let clock = FakeClock()
    let cache = Self.holdingCache(clock)
    let key = MediaCacheKey.file(hostId: "h1", projectPath: "/p", path: "err.png", sessionId: "s1")
    let variant = MediaThumbnailVariant(width: 38, height: 26, scale: 2)

    // 1. Cold miss + transport error propagates and does not poison cache.
    await #expect(throws: TransportFailure.self) {
      _ = try await cache.loadFileBytes(
        for: key,
        maxBytes: 1024,
        probe: { throw TransportFailure() },
        readFull: { throw TransportFailure() })
    }

    // 2. Populate cache cleanly with v1 bytes & thumbnail.
    let v1 = Data("v1-ok".utf8)
    let thumbV1 = try await cache.loadFileThumbnail(
      for: key,
      variant: variant,
      maxBytes: 1024,
      probe: { Self.fileRead(bytes: v1, mtimeMs: 100, version: "v1", probeOnly: true) },
      readFull: { Self.fileRead(bytes: v1, mtimeMs: 100, version: "v1") },
      decode: { data, _ in (StubThumbnail(tag: "v1", bytes: data), data.count) })
    #expect(thumbV1.thumbnail.bytes == v1)

    // 3. Transient transport error during revalidation probe keeps cached bytes usable offline
    //    without marking the entry fresh.
    cache.invalidateSession(hostId: "h1", sessionId: "s1")
    let offlineFallback = try await cache.loadFileBytes(
      for: key,
      maxBytes: 1024,
      probe: { throw TransportFailure() },
      readFull: { throw TransportFailure() })
    #expect(offlineFallback.data == v1)
    #expect(!offlineFallback.contentChanged)
    #expect(cache.needsRevalidation(for: key))

    // 4. Probe detects change, then `readFull` fails -> evicts known-stale cache and surfaces error.
    await #expect(throws: TransportFailure.self) {
      _ = try await cache.loadFileBytes(
        for: key,
        maxBytes: 1024,
        probe: { Self.fileRead(bytes: Data("v2".utf8), mtimeMs: 200, version: "v2", probeOnly: true) },
        readFull: { throw TransportFailure() })
    }
    #expect(cache.keptThumbnail(for: key, variant: variant) == nil)

    // 5. Re-populate, then file is deleted on disk (`.notFound`) -> evicts bytes + thumbnail & throws `.notFound`.
    _ = try await cache.loadFileThumbnail(
      for: key,
      variant: variant,
      maxBytes: 1024,
      probe: { Self.fileRead(bytes: v1, mtimeMs: 100, version: "v1", probeOnly: true) },
      readFull: { Self.fileRead(bytes: v1, mtimeMs: 100, version: "v1") },
      decode: { data, _ in (StubThumbnail(tag: "v1", bytes: data), data.count) })
    cache.invalidateSession(hostId: "h1", sessionId: "s1")
    await #expect(throws: MediaReadFailure.notFound) {
      _ = try await cache.loadFileBytes(
        for: key,
        maxBytes: 1024,
        probe: { .notFound },
        readFull: { .notFound })
    }
    #expect(cache.keptThumbnail(for: key, variant: variant) == nil)

    // 6. Probe reports file grew past `maxBytes` -> evicts cache & throws `.tooLarge` without calling `readFull`.
    _ = try await cache.loadFileBytes(
      for: key,
      maxBytes: 1024,
      probe: { Self.fileRead(bytes: v1, mtimeMs: 100, version: "v1", probeOnly: true) },
      readFull: { Self.fileRead(bytes: v1, mtimeMs: 100, version: "v1") })
    let fullCalled = Mutex(false)
    await #expect(throws: MediaReadFailure.tooLarge) {
      _ = try await cache.loadFileBytes(
        for: key,
        maxBytes: 1024,
        policy: .force,
        probe: { Self.fileRead(bytes: v1, size: 2048, mtimeMs: 300, version: "v3", probeOnly: true) },
        readFull: {
          fullCalled.withLock { $0 = true }
          return Self.fileRead(bytes: v1, size: 2048, mtimeMs: 300, version: "v3")
        })
    }
    #expect(!fullCalled.withLock { $0 })
  }

  @Test func recordProbeAndHostCooldownAndThreadMutationDetection() async throws {
    let clock = FakeClock()
    let cache = Self.holdingCache(clock)
    let key = MediaCacheKey.file(hostId: "h1", projectPath: "/p", path: "neighbor.png", sessionId: "s1")
    let variant = MediaThumbnailVariant(width: 38, height: 26, scale: 2)
    let bytes = Data("neighbor-v1".utf8)

    _ = try await cache.loadFileThumbnail(
      for: key,
      variant: variant,
      maxBytes: 1024,
      probe: { Self.fileRead(bytes: bytes, mtimeMs: 100, version: "v1", probeOnly: true) },
      readFull: { Self.fileRead(bytes: bytes, mtimeMs: 100, version: "v1") },
      decode: { data, _ in (StubThumbnail(tag: "n1", bytes: data), data.count) })

    // Cooldown throttles rapid foreground invalidations while explicit (`minInterval: .zero`) runs immediately.
    #expect(cache.invalidateHost("h1", minInterval: .seconds(5)))
    clock.advance(by: .seconds(2))
    #expect(!cache.invalidateHost("h1", minInterval: .seconds(5)))
    clock.advance(by: .seconds(4))
    #expect(cache.invalidateHost("h1", minInterval: .seconds(5)))
    #expect(cache.invalidateHost("h1", minInterval: .zero))

    // Out-of-band `recordProbe` with matching fingerprint refreshes validity and keeps thumbnail.
    let epoch = cache.currentEpoch(for: key)
    let changedOnMatch = cache.recordProbe(
      Self.fileRead(bytes: bytes, mtimeMs: 100, version: "v1", probeOnly: true),
      for: key,
      observedEpoch: epoch)
    #expect(!changedOnMatch)
    #expect(!cache.needsRevalidation(for: key))
    #expect(cache.keptThumbnail(for: key, variant: variant) != nil)

    // Out-of-band `recordProbe` with changed fingerprint immediately evicts bytes & thumbnail.
    let changedOnDiff = cache.recordProbe(
      Self.fileRead(bytes: Data("neighbor-v2".utf8), mtimeMs: 200, version: "v2", probeOnly: true),
      for: key,
      observedEpoch: epoch)
    #expect(changedOnDiff)
    #expect(cache.keptThumbnail(for: key, variant: variant) == nil)
    #expect(cache.needsRevalidation(for: key))

    // `MediaThreadMutation.mayHaveMutatedMedia` ignores streaming text/output and catches file-mutating transitions.
    let streamingBatch = PatchBatch(
      sessionId: "s1",
      seq: 2,
      from: nil,
      patches: [
        .entryAppendText(id: "a1", text: "delta"),
        .entryAppendOutput(id: "t1", text: "line\n"),
        .sessionUpdate(["status": "running"]),
      ])
    #expect(!MediaThreadMutation.mayHaveMutatedMedia(previous: [:], current: [:], batches: [streamingBatch], after: 1))

    let agentAddBatch = PatchBatch(
      sessionId: "s1",
      seq: 3,
      from: nil,
      patches: [.entryAdd(["id": "a2", "kind": "agent"])])
    #expect(MediaThreadMutation.mayHaveMutatedMedia(previous: [:], current: [:], batches: [agentAddBatch], after: 2))
    // Already-applied seq is ignored.
    #expect(!MediaThreadMutation.mayHaveMutatedMedia(previous: [:], current: [:], batches: [agentAddBatch], after: 3))

    let resetBatch = PatchBatch(sessionId: "s1", seq: 4, from: nil, patches: [.threadReset])
    #expect(MediaThreadMutation.mayHaveMutatedMedia(previous: [:], current: [:], batches: [resetBatch], after: 3))

    let runningTool = ToolEntry(
      id: "tool-1", title: "Render", toolKind: .execute, status: .inProgress,
      content: [], locations: [])
    let completedTool = ToolEntry(
      id: "tool-1", title: "Render", toolKind: .execute, status: .completed,
      content: [], locations: [])
    let toolUpdateBatch = PatchBatch(
      sessionId: "s1", seq: 5, from: nil, patches: [.entryUpdate(id: "tool-1", changes: ["status": "completed"])])
    #expect(
      MediaThreadMutation.mayHaveMutatedMedia(
        previous: ["tool-1": .tool(runningTool)],
        current: ["tool-1": .tool(completedTool)],
        batches: [toolUpdateBatch],
        after: 4))
    // Repeat update on an already-completed tool does not re-trigger invalidation.
    #expect(
      !MediaThreadMutation.mayHaveMutatedMedia(
        previous: ["tool-1": .tool(completedTool)],
        current: ["tool-1": .tool(completedTool)],
        batches: [toolUpdateBatch],
        after: 4))
  }

  // MARK: - End-to-End HostClient media.read Integration

  @Test func hostClientReadMediaIntegratesWithMediaResourceCacheAcrossOverwrite() async throws {
    final class DiskStubChannel: HostChannel, @unchecked Sendable {
      struct FileState {
        var bytes: Data
        var mtimeMs: Double
        var version: String
        var requests: [(path: String, length: Int?)] = []
      }
      let state: Mutex<FileState>

      init(bytes: Data, mtimeMs: Double, version: String) {
        self.state = Mutex(FileState(bytes: bytes, mtimeMs: mtimeMs, version: version))
      }

      func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
        #expect(method == "media.read")
        let path = params["path"]?.stringValue ?? ""
        let reqLength = params["length"]?.intValue
        return state.withLock { s in
          s.requests.append((path: path, length: reqLength))
          let sliceLength = min(reqLength ?? s.bytes.count, s.bytes.count)
          let slice = Data(s.bytes.prefix(sliceLength))
          return .object([
            "kind": .string("granted"),
            "media": .object([
              "name": .string("mock.png"),
              "kind": .string("image"),
              "mimeType": .string("image/png"),
              "size": .int(s.bytes.count),
              "width": .int(100),
              "height": .int(100),
              "mtimeMs": .double(s.mtimeMs),
              "version": .string(s.version),
            ]),
            "offset": .int(0),
            "length": .int(slice.count),
            "bytes": .bytes(slice),
          ])
        }
      }

      func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
    }

    let channel = DiskStubChannel(bytes: Data("PNG-FIRST".utf8), mtimeMs: 1_000, version: "9:1000:1000:1111")
    let client = HostClient(channel: channel)
    let clock = FakeClock()
    let cache = Self.holdingCache(clock)
    let key = MediaCacheKey.file(hostId: "h1", projectPath: "/proj", path: "out/mock.png", sessionId: "s1")

    let probe: @Sendable () async throws -> MediaRead = {
      try await client.readMediaWithFallback(projectPath: "/proj", path: "out/mock.png", sessionId: "s1", length: 0)
    }
    let readFull: @Sendable () async throws -> MediaRead = {
      try await client.readMediaWithFallback(projectPath: "/proj", path: "out/mock.png", sessionId: "s1", length: 1024)
    }

    // Cold read fetches full bytes.
    let first = try await cache.loadFileBytes(for: key, maxBytes: 1024, probe: probe, readFull: readFull)
    #expect(first.data == Data("PNG-FIRST".utf8))
    #expect(first.media?.version == "9:1000:1000:1111")

    // Revalidate while unchanged -> sends only length: 0 probe, keeps bytes.
    cache.invalidateSession(hostId: "h1", sessionId: "s1")
    let same = try await cache.loadFileBytes(for: key, maxBytes: 1024, probe: probe, readFull: readFull)
    #expect(same.data == Data("PNG-FIRST".utf8))
    #expect(!same.contentChanged)

    // Overwrite file on host with same path -> probe sees new version -> downloads fresh bytes.
    channel.state.withLock { s in
      s.bytes = Data("PNG-SECOND-VERSION".utf8)
      s.mtimeMs = 2_000
      s.version = "18:2000:2000:2222"
    }
    cache.invalidateSession(hostId: "h1", sessionId: "s1")
    let refreshed = try await cache.loadFileBytes(for: key, maxBytes: 1024, probe: probe, readFull: readFull)
    #expect(refreshed.data == Data("PNG-SECOND-VERSION".utf8))
    #expect(refreshed.media?.version == "18:2000:2000:2222")
    #expect(refreshed.contentChanged)
    #expect(refreshed.revision != first.revision)

    let lengths = channel.state.withLock { $0.requests.map(\.length) }
    #expect(lengths == [1024, 0, 0, 1024])
  }
}
