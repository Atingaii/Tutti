import Foundation

/// Quantized scroll metrics fed from the thread's list into ``ThreadOutlineTracker``.
public struct ThreadOutlineScroll: Equatable, Sendable {
  /// Scroll view content offset on the vertical axis (`contentOffset.y`).
  public var offset: Double
  /// Remaining distance from the bottom edge of the visible viewport to the end of the content.
  /// Values `<= 0` mean the thread rests at (or overscrolled past) the bottom, or fits without scrolling.
  public var toEnd: Double
  /// Height of the visible viewport between the top and bottom content insets.
  public var viewportHeight: Double
  /// Total scrollable content height (`contentSize.height`).
  public var contentHeight: Double

  public init(offset: Double = 0, toEnd: Double = 0, viewportHeight: Double = 0, contentHeight: Double = 0) {
    self.offset = GeometrySafety.finite(offset)
    self.toEnd = GeometrySafety.finite(toEnd)
    self.viewportHeight = GeometrySafety.nonNegativeFinite(viewportHeight)
    self.contentHeight = GeometrySafety.nonNegativeFinite(contentHeight)
  }

  /// Whether the thread itself moved up and left its end since `old`, as after a tap on the status
  /// bar, rather than its end moving away because it grew or its room changed.
  public func movedUp(since old: ThreadOutlineScroll) -> Bool {
    // The keyboard going away or a row that folds leaves the thread past its end for a moment, and it
    // moves up to its end from there.
    guard old.toEnd >= -2, toEnd > 2 else { return false }
    // Near the end a reading is rounded finer than far from it, which alone moves a height by up to 7.
    let rounding = abs(contentHeight - old.contentHeight)
    return rounding <= 7 && offset < old.offset - rounding && viewportHeight == old.viewportHeight
  }

  /// Builds a quantized scroll reading from raw `ScrollGeometry` dimensions, sanitizing any
  /// non-finite values emitted during layout or compact/regular size-class transitions.
  public static func quantized(
    contentOffsetY: Double,
    contentHeight: Double,
    containerHeight: Double,
    topInset: Double,
    bottomInset: Double
  ) -> ThreadOutlineScroll {
    let safeOffset = GeometrySafety.finite(contentOffsetY)
    let safeContent = GeometrySafety.nonNegativeFinite(contentHeight)
    let safeContainer = GeometrySafety.nonNegativeFinite(containerHeight)
    let safeTop = GeometrySafety.finite(topInset)
    let safeBottom = GeometrySafety.finite(bottomInset)
    let visibleHeight = GeometrySafety.nonNegativeFinite(safeContainer - safeTop - safeBottom)
    let rawToEnd = GeometrySafety.finite(safeContent + safeBottom - safeContainer - safeOffset)
    let step: Double = rawToEnd < 160 ? 2 : 12
    return ThreadOutlineScroll(
      offset: (safeOffset / step).rounded() * step,
      toEnd: (rawToEnd / step).rounded() * step,
      viewportHeight: (visibleHeight / 4).rounded() * 4,
      contentHeight: (safeContent / step).rounded() * step
    )
  }
}

/// Resolved reading position in the thread's message outline.
public struct ThreadOutlinePosition: Equatable, Sendable {
  /// Continuous reading progress in `0 ... Double(max(0, count - 1))`.
  public var progress: Double
  /// Index of the active message in `0 ..< count`.
  public var index: Int
  /// Entry identifier of the active message.
  public var entryId: String

  public init(progress: Double, index: Int, entryId: String) {
    self.progress = progress
    self.index = index
    self.entryId = entryId
  }
}

/// Layout geometry for the right-edge outline scrollbar track, ticks, thumb, and touch target.
public struct ThreadOutlineBarLayout: Equatable, Sendable {
  public static let defaultRoomTop: Double = 14
  public static let defaultMaxStep: Double = 44
  public static let defaultHitPadding: Double = 24
  public static let minimumHitHeight: Double = 56

  public let containerHeight: Double
  /// 顶部悬浮控件（例如全宽 FindBar）占用的避让高度，确保刻度与触控热区不与顶部悬浮条重叠。
  public let topClearance: Double
  public let top: Double
  public let step: Double
  public let count: Int

  public init(
    height: Double,
    count: Int,
    roomTop: Double = defaultRoomTop,
    topClearance: Double = 0,
    maxStep: Double = defaultMaxStep
  ) {
    let safeHeight = GeometrySafety.nonNegativeFinite(height)
    let safeRoomTop = GeometrySafety.nonNegativeFinite(roomTop, fallback: Self.defaultRoomTop)
    let rawTopClearance = GeometrySafety.nonNegativeFinite(topClearance)
    let safeTopClearance = safeHeight > 0 ? min(rawTopClearance, safeHeight) : rawTopClearance
    let safeMaxStep = max(1, GeometrySafety.nonNegativeFinite(maxStep, fallback: Self.defaultMaxStep))
    let availableHeight = max(0, safeHeight - safeTopClearance)
    let room = max(40, availableHeight - safeRoomTop * 2)
    let clampedCount = max(1, count)
    self.containerHeight = safeHeight
    self.topClearance = safeTopClearance
    self.count = clampedCount
    if clampedCount > 1 {
      let intervals = Double(clampedCount - 1)
      let step = min(room / intervals, safeMaxStep)
      self.step = step
      self.top = safeTopClearance + safeRoomTop + (room - step * intervals) / 2
    } else {
      self.step = 0
      self.top = safeTopClearance + safeRoomTop + room / 2
    }
  }

  /// Distance between the first and last ticks.
  public var span: Double {
    count > 1 ? step * Double(count - 1) : 0
  }

  /// Vertical coordinate of the last tick.
  public var bottom: Double {
    top + span
  }

  /// 触控条顶部边界，始终不越过 `topClearance` 以避免抢占顶部悬浮条按钮点击。
  public var hitFrameTop: Double {
    let minTop = topClearance
    let clampedHeight = hitFrameHeight
    let center = top + span / 2
    let idealTop = center - clampedHeight / 2
    let maxTop = max(minTop, containerHeight - clampedHeight)
    return min(max(minTop, idealTop), maxTop)
  }

  /// 触控条有效高度，封顶在扣除 `topClearance` 后的剩余容器高度内。
  public var hitFrameHeight: Double {
    let desiredHeight = max(Self.minimumHitHeight, span + Self.defaultHitPadding * 2)
    let available = max(0, containerHeight - topClearance)
    return containerHeight > 0 ? min(available, desiredHeight) : desiredHeight
  }

  /// Vertical coordinate for the tick at `index`.
  public func y(forIndex index: Int) -> Double {
    let clamped = min(count - 1, max(0, index))
    return top + Double(clamped) * step
  }

  /// Vertical coordinate for a continuous progress value in `0 ... Double(count - 1)`.
  public func y(forPosition progress: Double) -> Double {
    guard count > 1 else { return top }
    let clamped = GeometrySafety.clamped(progress, min: 0, max: Double(count - 1))
    return top + clamped * step
  }

  /// Clamps a touch coordinate to the track's `[top, bottom]` range.
  public func clamp(_ y: Double) -> Double {
    GeometrySafety.clamped(y, min: top, max: bottom)
  }

  /// Maps a vertical touch coordinate on the track to the nearest message index.
  public func index(forY y: Double) -> Int {
    guard count > 1, step > 0, y.isFinite else { return 0 }
    let raw = (clamp(y) - top) / step
    return GeometrySafety.safeInt(raw, in: 0...(count - 1))
  }

  /// Message indices represented by drawn ticks. Always includes `0` and `count - 1` when `count > 1`.
  public func tickIndices(minSpacing: Double = 4) -> [Int] {
    guard count > 1 else { return [0] }
    let safeMinSpacing = max(1, GeometrySafety.nonNegativeFinite(minSpacing, fallback: 4))
    let maxSlots = max(2, min(count, 4096))
    let most = GeometrySafety.safeInt(
      (span / safeMinSpacing).rounded(.down) + 1, rounding: .towardZero, in: 2...maxSlots
    )
    if count <= most { return Array(0..<count) }
    return (0..<most).map { slot in
      GeometrySafety.safeInt(Double(slot) * Double(count - 1) / Double(most - 1), in: 0...(count - 1))
    }
  }

  /// Finds the drawn tick value in `ticks` closest to `messageIndex`.
  public func representedTickIndex(for messageIndex: Int?, in ticks: [Int]) -> Int? {
    guard let messageIndex, !ticks.isEmpty else { return nil }
    var best = ticks[0]
    var bestDistance = abs(best - messageIndex)
    for tick in ticks.dropFirst() {
      let distance = abs(tick - messageIndex)
      if distance < bestDistance {
        best = tick
        bestDistance = distance
      }
    }
    return best
  }

  /// Whether the drawn tick at `slot` in `ticks` covers any find match in `hitIndices`.
  public func tickHasHit(at slot: Int, in ticks: [Int], hitIndices: Set<Int>) -> Bool {
    guard ticks.indices.contains(slot), !hitIndices.isEmpty else { return false }
    let current = ticks[slot]
    if ticks.count >= count { return hitIndices.contains(current) }
    let lowerBound = slot == 0 ? 0 : (ticks[slot - 1] + current + 1) / 2
    let upperBound = slot == ticks.count - 1 ? count - 1 : (current + ticks[slot + 1]) / 2
    guard lowerBound <= upperBound else { return hitIndices.contains(current) }
    for index in lowerBound...upperBound where hitIndices.contains(index) {
      return true
    }
    return false
  }
}

/// Pure, testable tracker for the thread's active outline position.
///
/// Combines bottom-anchoring, real-time on-screen row coordinates (immune to `UICollectionView`
/// self-sizing content-offset drift), monotonically validated off-screen coordinates, and a
/// dynamic viewport focus line that sweeps smoothly from the top reading line to the bottom edge
/// over the final viewport of scroll travel.
public struct ThreadOutlineTracker: Equatable, Sendable {
  /// Distance below the top edge of the viewport where a message counts as current while reading.
  public static let readingLine: Double = 24
  /// Distance from the end within which the thread counts as resting at the bottom.
  public static let bottomTolerance: Double = 16
  /// Wider bottom tolerance while the thread is following the latest output.
  public static let followingBottomTolerance: Double = 40

  public private(set) var rowIds: [String] = []
  private var indexById: [String: Int] = [:]

  public private(set) var scroll: ThreadOutlineScroll?
  public private(set) var following: Bool = true
  public private(set) var viewTop: Double = 0

  /// User messages currently reported visible by `onScrollVisibilityChange`.
  private var visible: Set<String> = []
  /// User messages explicitly reported hidden at least once since appearing.
  private var hidden: Set<String> = []
  /// Latest global `minY` for user messages currently on screen (or seen before first visibility callback).
  private var liveMinY: [String: Double] = [:]
  /// Document-space `top` estimates (`minY + scroll.offset`) for user messages that scrolled off screen.
  private var offscreenTops: [String: Double] = [:]
  /// Fallback anchor entry ID kept across long replies and off-screen cache invalidations.
  public private(set) var anchorEntryId: String?

  public init() {}

  /// Resets all state for a newly opened or switched session.
  public mutating func reset() {
    rowIds = []
    indexById = [:]
    scroll = nil
    following = true
    visible = []
    hidden = []
    liveMinY = [:]
    offscreenTops = [:]
    anchorEntryId = nil
  }

  /// Updates the ordered user message IDs for the session while preserving already-observed geometry.
  public mutating func setRows(_ ids: [String]) {
    var seen = Set<String>()
    seen.reserveCapacity(ids.count)
    let uniqueIds = ids.filter { seen.insert($0).inserted }
    guard uniqueIds != rowIds else { return }
    rowIds = uniqueIds
    indexById = Dictionary(uniqueKeysWithValues: uniqueIds.enumerated().map { ($0.element, $0.offset) })
    let valid = seen
    visible = visible.intersection(valid)
    hidden = hidden.intersection(valid)
    liveMinY = liveMinY.filter { valid.contains($0.key) }
    offscreenTops = offscreenTops.filter { valid.contains($0.key) }
    if let anchor = anchorEntryId, !valid.contains(anchor) {
      anchorEntryId = nil
    }
    if anchorEntryId == nil, let last = uniqueIds.last {
      anchorEntryId = last
    }
    refreshAnchorFromResolution()
  }

  /// Updates whether the thread is currently following the end.
  public mutating func setFollowing(_ value: Bool) {
    following = value
    if value, let last = rowIds.last {
      anchorEntryId = last
    }
  }

  /// Updates the viewport's top edge in global coordinates.
  public mutating func setViewTop(_ value: Double) {
    guard value.isFinite else { return }
    viewTop = value
  }

  /// Records a new quantized scroll measurement and synchronizes on-screen coordinates.
  public mutating func applyScroll(_ next: ThreadOutlineScroll) {
    scroll = next
    for (id, minY) in liveMinY {
      offscreenTops[id] = minY + next.offset
    }
    pruneConflictingOffscreenTops(offset: next.offset)
    refreshAnchorFromResolution()
  }

  /// Records a user message entering or leaving the scroll viewport.
  public mutating func setVisible(_ entryId: String, visible isVisible: Bool) {
    if isVisible {
      visible.insert(entryId)
      hidden.remove(entryId)
    } else {
      visible.remove(entryId)
      hidden.insert(entryId)
      if let minY = liveMinY.removeValue(forKey: entryId), let offset = scroll?.offset {
        offscreenTops[entryId] = minY + offset
      }
    }
    refreshAnchorFromResolution()
  }

  /// Records the latest global `minY` for a user message row.
  public mutating func recordMinY(_ entryId: String, minY: Double) {
    guard minY.isFinite else { return }
    if visible.contains(entryId) || !hidden.contains(entryId) {
      liveMinY[entryId] = minY
    }
    if let offset = scroll?.offset, offset.isFinite {
      let top = minY + offset
      guard top.isFinite else { return }
      offscreenTops[entryId] = top
      pruneConflictingOffscreenTops(around: entryId, top: top)
    }
  }

  /// Clears off-screen absolute coordinates after prepending or re-windowing items above the viewport,
  /// while preserving live on-screen coordinates and the current fallback anchor.
  public mutating func invalidateOffscreenPositions() {
    offscreenTops = [:]
    if let offset = scroll?.offset {
      for (id, minY) in liveMinY {
        offscreenTops[id] = minY + offset
      }
    }
  }

  /// Explicitly anchors the tracker on a message (for example after tapping or scrubbing to it).
  public mutating func setAnchor(_ entryId: String) {
    guard indexById[entryId] != nil else { return }
    anchorEntryId = entryId
  }

  /// Resolves the active outline position and entry ID from all available signals.
  public func resolve() -> ThreadOutlinePosition? {
    guard !rowIds.isEmpty else { return nil }
    let lastIndex = rowIds.count - 1
    guard lastIndex > 0 else {
      return ThreadOutlinePosition(progress: 0, index: 0, entryId: rowIds[0])
    }

    guard let scroll else {
      if !following, let anchor = anchorEntryId, let index = indexById[anchor] {
        return ThreadOutlinePosition(progress: Double(index), index: index, entryId: rowIds[index])
      }
      return ThreadOutlinePosition(progress: Double(lastIndex), index: lastIndex, entryId: rowIds[lastIndex])
    }

    let viewport = max(scroll.viewportHeight, 1)
    let scrollable = max(0, scroll.contentHeight - viewport)

    // Short threads that fit inside a single viewport cannot scroll.
    if scroll.contentHeight > 0, scrollable <= 1 {
      if !following, let anchor = anchorEntryId, let index = indexById[anchor] {
        return ThreadOutlinePosition(progress: Double(index), index: index, entryId: rowIds[index])
      }
      return ThreadOutlinePosition(progress: Double(lastIndex), index: lastIndex, entryId: rowIds[lastIndex])
    }

    // Threads resting at the bottom always highlight the latest message.
    let bottomLimit = following ? Self.followingBottomTolerance : Self.bottomTolerance
    if scroll.toEnd <= bottomLimit {
      return ThreadOutlinePosition(progress: Double(lastIndex), index: lastIndex, entryId: rowIds[lastIndex])
    }

    // Sweep the reading focus line smoothly from the top reading line to the bottom edge
    // across the final viewport of scroll travel so messages in the bottom viewport remain
    // reachable on both iPhone and tall iPad displays.
    let ramp = scrollable > 1 ? min(viewport, scrollable) : viewport
    let bottomBlend = 1.0 - min(1.0, max(0.0, scroll.toEnd / max(ramp, 1)))
    let topLine = min(Self.readingLine, viewport * 0.25)
    let bottomLine = max(topLine, viewport - topLine)
    let focusY = topLine + bottomBlend * (bottomLine - topLine)

    let points = orderedRelativePoints(scrollOffset: scroll.offset)
    if let resolved = interpolate(points: points, focusY: focusY, viewport: viewport, lastIndex: lastIndex) {
      return resolved
    }

    // No user message geometry has been seen yet (e.g. opened at bottom inside a multi-screen reply).
    if let anchor = anchorEntryId, let index = indexById[anchor] {
      return ThreadOutlinePosition(progress: Double(index), index: index, entryId: rowIds[index])
    }
    if scrollable > 1 {
      let ratio = GeometrySafety.clamped(1.0 - scroll.toEnd / scrollable, min: 0.0, max: 1.0)
      let progress = ratio * Double(lastIndex)
      let index = GeometrySafety.safeInt(progress, rounding: .down, in: 0...lastIndex)
      return ThreadOutlinePosition(progress: progress, index: index, entryId: rowIds[index])
    }
    return ThreadOutlinePosition(progress: Double(lastIndex), index: lastIndex, entryId: rowIds[lastIndex])
  }

  private mutating func refreshAnchorFromResolution() {
    guard let resolved = resolve() else { return }
    anchorEntryId = resolved.entryId
  }

  /// Builds monotonically increasing `(index, relativeY)` samples, giving live on-screen rows
  /// precedence over off-screen estimates so `UICollectionView` offset jumps never corrupt positions.
  private func orderedRelativePoints(scrollOffset: Double) -> [(index: Int, relY: Double)] {
    var live: [(index: Int, relY: Double)] = []
    live.reserveCapacity(liveMinY.count)
    for (id, minY) in liveMinY {
      guard let index = indexById[id] else { continue }
      live.append((index, minY - viewTop))
    }
    live.sort { $0.index < $1.index }

    let minLive = live.first
    let maxLive = live.last
    var combined = live

    for (id, top) in offscreenTops {
      guard liveMinY[id] == nil, let index = indexById[id] else { continue }
      let relY = top - (scrollOffset + viewTop)
      if let minLive {
        if index < minLive.index && relY >= minLive.relY { continue }
        if index > minLive.index && relY <= minLive.relY { continue }
      }
      if let maxLive {
        if index > maxLive.index && relY <= maxLive.relY { continue }
        if index < maxLive.index && relY >= maxLive.relY { continue }
      }
      combined.append((index, relY))
    }

    combined.sort { $0.index < $1.index }

    // Enforce strict vertical monotonicity across surviving samples.
    var monotonic: [(index: Int, relY: Double)] = []
    monotonic.reserveCapacity(combined.count)
    for point in combined {
      if let previous = monotonic.last, point.relY <= previous.relY {
        // Keep whichever sample is live; otherwise keep the newer/lower-index anchor.
        let currentIsLive = liveMinY[rowIds[point.index]] != nil
        let previousIsLive = liveMinY[rowIds[previous.index]] != nil
        if currentIsLive && !previousIsLive {
          monotonic.removeLast()
          monotonic.append(point)
        }
        continue
      }
      monotonic.append(point)
    }
    return monotonic
  }

  private func interpolate(
    points: [(index: Int, relY: Double)],
    focusY: Double,
    viewport: Double,
    lastIndex: Int
  ) -> ThreadOutlinePosition? {
    guard !points.isEmpty else { return nil }

    var currentOffset: Int?
    for (offset, point) in points.enumerated() where point.relY <= focusY {
      currentOffset = offset
    }

    if let currentOffset {
      let current = points[currentOffset]
      if current.index == lastIndex {
        return ThreadOutlinePosition(progress: Double(lastIndex), index: lastIndex, entryId: rowIds[lastIndex])
      }
      let progress: Double
      if currentOffset + 1 < points.count {
        let next = points[currentOffset + 1]
        let spanY = max(1, next.relY - current.relY)
        let fraction = min(0.999, max(0, (focusY - current.relY) / spanY))
        progress = Double(current.index) + fraction * Double(next.index - current.index)
      } else {
        // No measured row below `current`; advance gently within `current`'s turn without crossing into the next.
        let fraction = min(0.99, max(0, (focusY - current.relY) / max(viewport, 1)))
        progress = Double(current.index) + fraction
      }
      let clamped = GeometrySafety.clamped(progress, min: 0, max: Double(lastIndex))
      let index = GeometrySafety.safeInt(clamped, rounding: .down, in: 0...lastIndex)
      return ThreadOutlinePosition(progress: clamped, index: index, entryId: rowIds[index])
    }

    // All known points lie below `focusY`: the viewport is reading the reply of the previous turn.
    let first = points[0]
    if first.index == 0 {
      return ThreadOutlinePosition(progress: 0, index: 0, entryId: rowIds[0])
    }
    let distanceAboveFirst = max(0, first.relY - focusY)
    let fraction = min(0.99, max(0, 1.0 - distanceAboveFirst / max(viewport, 1)))
    let progress = Double(first.index - 1) + fraction
    let index = first.index - 1
    return ThreadOutlinePosition(progress: progress, index: index, entryId: rowIds[index])
  }

  private mutating func pruneConflictingOffscreenTops(offset: Double) {
    guard !liveMinY.isEmpty else { return }
    let liveIndices: [(index: Int, top: Double)] = liveMinY.compactMap { id, minY in
      guard let index = indexById[id] else { return nil }
      return (index, minY + offset)
    }
    guard let minLive = liveIndices.min(by: { $0.index < $1.index }),
      let maxLive = liveIndices.max(by: { $0.index < $1.index })
    else { return }
    offscreenTops = offscreenTops.filter { id, top in
      guard liveMinY[id] == nil, let index = indexById[id] else { return true }
      if index < minLive.index && top >= minLive.top { return false }
      if index > maxLive.index && top <= maxLive.top { return false }
      return true
    }
  }

  private mutating func pruneConflictingOffscreenTops(around entryId: String, top: Double) {
    guard let pivot = indexById[entryId] else { return }
    offscreenTops = offscreenTops.filter { id, otherTop in
      guard id != entryId, liveMinY[id] == nil, let otherIndex = indexById[id] else { return true }
      if otherIndex < pivot && otherTop >= top { return false }
      if otherIndex > pivot && otherTop <= top { return false }
      return true
    }
  }
}
