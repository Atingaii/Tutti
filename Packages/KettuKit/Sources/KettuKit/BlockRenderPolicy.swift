import Foundation

/// Computes bounded `WKSnapshotConfiguration.snapshotWidth` values in points so rasterized math,
/// Mermaid, and SVG blocks stay crisp for zoom without allocating 6x bitmaps on 3x Retina displays.
public enum BlockSnapshotSizing {
  /// Maximum rendered point dimension on either axis before clamping.
  public static let largestPointSide: Double = 4096
  /// Maximum rasterized pixel dimension on either axis.
  public static let maxPixelSide: Double = 4096
  /// Maximum rasterized pixel count per image (~16 MB at 4 bytes/pixel).
  public static let maxImagePixels: Double = 4_000_000

  public struct Plan: Equatable, Sendable {
    public let pointWidth: Double
    public let pointHeight: Double
    public let snapshotWidth: Double
    public let estimatedPixelsWidth: Double
    public let estimatedPixelsHeight: Double

    public init(
      pointWidth: Double,
      pointHeight: Double,
      snapshotWidth: Double,
      estimatedPixelsWidth: Double,
      estimatedPixelsHeight: Double
    ) {
      self.pointWidth = pointWidth
      self.pointHeight = pointHeight
      self.snapshotWidth = snapshotWidth
      self.estimatedPixelsWidth = estimatedPixelsWidth
      self.estimatedPixelsHeight = estimatedPixelsHeight
    }
  }

  /// Plans a bounded snapshot width in points for a rendered block of `(width, height)` CSS points.
  ///
  /// WebKit multiplies `WKSnapshotConfiguration.snapshotWidth` by the display's native scale factor
  /// (`2.0` or `3.0`). Passing `size.width * 2` on a 3x iPhone therefore produced 6x pixel bitmaps
  /// (40-90 MB per Mermaid diagram), immediately thrashing the renderer cache. Keeping the pixel
  /// side limit at 4096 and total pixel budget at 4M preserves sharp typography on wide multi-subgraph
  /// flowcharts while keeping each rasterized bitmap within ~16 MB.
  public static func plan(
    width: Double,
    height: Double,
    displayScale: Double,
    isMath: Bool
  ) -> Plan {
    let safeWidth = max(1, width)
    let safeHeight = max(1, height)
    let clampedWidth: Double
    let clampedHeight: Double
    if isMath {
      clampedWidth = min(safeWidth, largestPointSide)
      clampedHeight = min(safeHeight, largestPointSide)
    } else {
      let clampScale = min(1, largestPointSide / max(safeWidth, safeHeight))
      clampedWidth = max(1, safeWidth * clampScale)
      clampedHeight = max(1, safeHeight * clampScale)
    }
    let screenScale = max(1, displayScale)
    // Formulas render at native screen scale so inline math stays 1:1 in points; diagrams target
    // 2x-2.5x pixel density for pinch-to-zoom clarity while staying within the pixel budget.
    let desiredPixelScale = isMath ? screenScale : max(2, min(screenScale, 2.5))
    let areaScale = (maxImagePixels / max(1, clampedWidth * clampedHeight)).squareRoot()
    let sideScale = maxPixelSide / max(1, max(clampedWidth, clampedHeight))
    let pixelScale = max(0.25, min(desiredPixelScale, areaScale, sideScale))
    let snapshotWidth = max(1, clampedWidth * pixelScale / screenScale)
    let estimatedWidth = snapshotWidth * screenScale
    let estimatedHeight = estimatedWidth * (clampedHeight / clampedWidth)
    return Plan(
      pointWidth: clampedWidth,
      pointHeight: clampedHeight,
      snapshotWidth: snapshotWidth,
      estimatedPixelsWidth: estimatedWidth,
      estimatedPixelsHeight: estimatedHeight
    )
  }
}

/// Computes target dimensions for the shared off-screen `WKWebView` so wide or tall diagrams never
/// clip against a stale smaller viewport while idle or oversized canvases reclaim backing memory.
public enum BlockViewportSizing {
  /// Baseline viewport side in points; keeps Mermaid layout unconstrained and avoids resizing for
  /// typical formulas and medium diagrams.
  public static let defaultSide: Double = 800
  /// Reclaim oversized viewports once a subsequent block fits well below this threshold.
  public static let shrinkThresholdSide: Double = 1280

  public struct Plan: Equatable, Sendable {
    public let width: Double
    public let height: Double
    public let needsResize: Bool

    public init(width: Double, height: Double, needsResize: Bool) {
      self.width = width
      self.height = height
      self.needsResize = needsResize
    }
  }

  public static func plan(
    currentWidth: Double,
    currentHeight: Double,
    contentWidth: Double,
    contentHeight: Double
  ) -> Plan {
    let requiredWidth = min(BlockSnapshotSizing.largestPointSide, max(defaultSide, ceil(max(1, contentWidth))))
    let requiredHeight = min(BlockSnapshotSizing.largestPointSide, max(defaultSide, ceil(max(1, contentHeight))))
    let needsGrow = currentWidth + 0.5 < requiredWidth || currentHeight + 0.5 < requiredHeight
    if needsGrow {
      return Plan(width: requiredWidth, height: requiredHeight, needsResize: true)
    }
    let shrinkLimitWidth = max(requiredWidth * 1.5, shrinkThresholdSide)
    let shrinkLimitHeight = max(requiredHeight * 1.5, shrinkThresholdSide)
    let needsShrink = currentWidth > shrinkLimitWidth + 0.5 || currentHeight > shrinkLimitHeight + 0.5
    if needsShrink {
      return Plan(width: requiredWidth, height: requiredHeight, needsResize: true)
    }
    return Plan(width: currentWidth, height: currentHeight, needsResize: false)
  }
}

/// Bounded LRU index with active-view retention so off-screen diagrams are evicted under budget
/// pressure while on-screen views are never cleared back to a stuck placeholder.
public struct BlockRenderCacheIndex<Key: Hashable> {
  public let maxKept: Int
  public let maxBytes: Int
  public private(set) var order: [Key] = []
  public private(set) var keptBytes = 0
  private var bytesByKey: [Key: Int] = [:]
  private var activeCounts: [Key: Int] = [:]

  public init(maxKept: Int = 64, maxBytes: Int = 64 * 1024 * 1024) {
    self.maxKept = max(1, maxKept)
    self.maxBytes = max(1, maxBytes)
  }

  public func isActive(_ key: Key) -> Bool {
    activeCounts[key, default: 0] > 0
  }

  /// Marks `key` as currently displayed by a live view.
  public mutating func retain(_ key: Key) {
    activeCounts[key, default: 0] += 1
    touch(key)
  }

  /// Decrements the live view count for `key` and evicts excess off-screen entries once unpinned.
  public mutating func release(_ key: Key) -> [Key] {
    guard let count = activeCounts[key] else { return [] }
    if count <= 1 {
      activeCounts.removeValue(forKey: key)
      return evict(protecting: nil)
    }
    activeCounts[key] = count - 1
    return []
  }

  /// Refreshes LRU recency for an already cached key.
  public mutating func touch(_ key: Key) {
    guard bytesByKey[key] != nil else { return }
    order.removeAll { $0 == key }
    order.append(key)
  }

  /// Records or updates `key` with its bitmap byte cost and returns off-screen keys to evict.
  public mutating func record(_ key: Key, bytes: Int) -> [Key] {
    let clampedBytes = max(0, bytes)
    if let existing = bytesByKey[key] {
      keptBytes -= existing
    }
    bytesByKey[key] = clampedBytes
    keptBytes += clampedBytes
    order.removeAll { $0 == key }
    order.append(key)
    return evict(protecting: key)
  }

  /// Explicitly removes `key` from the cache index.
  public mutating func remove(_ key: Key) {
    if let existing = bytesByKey.removeValue(forKey: key) {
      keptBytes -= existing
    }
    order.removeAll { $0 == key }
  }

  /// Evicts older off-screen entries under memory pressure while keeping all active keys and up to
  /// `keepingRecent` most recent off-screen entries.
  public mutating func trimMemory(keepingRecent: Int = 8) -> [Key] {
    let keep = max(0, keepingRecent)
    let inactive = order.filter { !isActive($0) }
    guard inactive.count > keep else { return [] }
    let toEvict = Array(inactive.prefix(inactive.count - keep))
    for key in toEvict {
      remove(key)
    }
    return toEvict
  }

  private mutating func evict(protecting newest: Key?) -> [Key] {
    var evicted: [Key] = []
    while order.count > maxKept || (keptBytes > maxBytes && order.count > 1) {
      guard let index = order.firstIndex(where: { $0 != newest && !isActive($0) }) else {
        break
      }
      let victim = order.remove(at: index)
      if let existing = bytesByKey.removeValue(forKey: victim) {
        keptBytes -= existing
      }
      evicted.append(victim)
    }
    return evicted
  }
}

extension BlockRenderCacheIndex: Sendable where Key: Sendable {}
