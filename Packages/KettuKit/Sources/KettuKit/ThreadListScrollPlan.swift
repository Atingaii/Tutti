import CoreGraphics

/// Pure index mapping and bounds validation for scrolling a conversation `List` via UIKit without
/// passing stale index paths into `UICollectionView.scrollToItem(at:at:animated:)`.
///
/// On iOS 26, `SwiftUI.UpdateCoalescingCollectionView.updateContent()` applies `ScrollViewProxy`
/// scroll targets inside the UIKit update cycle without checking live section/item counts. When
/// the backing collection view shrinks, swaps sessions, or has uncommitted updates, UIKit raises
/// `NSInternalInconsistencyException` (`SIGABRT`). Resolving targets against the live section
/// counts outside the update cycle guarantees every scroll target is strictly in bounds.
public enum ThreadListScrollPlan: Sendable {
  /// The intended row in the conversation list.
  public enum Target: Equatable, Sendable {
    /// Scroll to the trailing row of the list (the end sentinel).
    /// `expectedMinimumRows` is the minimum total row count expected once the latest state update
    /// has been committed to the backing collection view.
    case bottom(expectedMinimumRows: Int)
    /// Scroll to a specific row index in section 0.
    /// `expectedMinimumRows` guards against scrolling before newly expanded or prepended rows
    /// have been committed to the backing collection view.
    case item(rowIndex: Int, expectedMinimumRows: Int)
  }

  /// Outcome of validating a scroll target against the live collection view snapshot.
  public enum Resolution: Equatable, Sendable {
    /// Safe to pass `IndexPath(item: item, section: section)` to `UICollectionView.scrollToItem`.
    case ready(section: Int, item: Int)
    /// The collection view is still laying out, has uncommitted batch updates, or has not yet
    /// committed the expected rows; retry on the next tick.
    case retry
    /// The request cannot be satisfied safely (detached window, invalid target, or retries
    /// exhausted without an in-bounds index path); discard it.
    case drop
  }

  /// Number of optional header rows rendered above the conversation items in section 0.
  public static func leadingRowCount(
    hasEarlierSentinel: Bool,
    hasStepSentBack: Bool
  ) -> Int {
    (hasEarlierSentinel ? 1 : 0) + (hasStepSentBack ? 1 : 0)
  }

  /// Maps an index in the full `items` array to its section-0 row index in the conversation `List`,
  /// or `nil` if the item lies outside the currently drawn window.
  public static func rowIndex(
    itemIndex: Int,
    itemCount: Int,
    drawnStart: Int,
    hasEarlierSentinel: Bool,
    hasStepSentBack: Bool
  ) -> Int? {
    let clampedStart = max(0, drawnStart)
    guard itemIndex >= clampedStart, itemIndex < itemCount else { return nil }
    return leadingRowCount(
      hasEarlierSentinel: hasEarlierSentinel,
      hasStepSentBack: hasStepSentBack
    ) + (itemIndex - clampedStart)
  }

  /// Minimum total row count the conversation `List` should contain once the current state is
  /// committed (leading rows + drawn conversation items + trailing end sentinel).
  public static func expectedMinimumRows(
    itemCount: Int,
    drawnStart: Int,
    hasEarlierSentinel: Bool,
    hasStepSentBack: Bool
  ) -> Int {
    let clampedStart = max(0, drawnStart)
    let visibleItems = max(0, itemCount - clampedStart)
    return leadingRowCount(
      hasEarlierSentinel: hasEarlierSentinel,
      hasStepSentBack: hasStepSentBack
    ) + visibleItems + 1
  }

  /// Validates a scroll target against live `UICollectionView` invariants.
  ///
  /// Whenever `.ready(section:item:)` is returned, the caller is guaranteed:
  /// - `hasWindow && hasNonZeroBounds && !hasUncommittedUpdates`
  /// - `0 <= section < sectionItemCounts.count`
  /// - `0 <= item < sectionItemCounts[section]`
  public static func resolve(
    target: Target,
    hasWindow: Bool,
    hasNonZeroBounds: Bool,
    hasUncommittedUpdates: Bool,
    sectionItemCounts: [Int],
    remainingRetries: Int
  ) -> Resolution {
    guard hasWindow else { return .drop }
    let canRetry = remainingRetries > 0

    guard hasNonZeroBounds, !hasUncommittedUpdates else {
      return canRetry ? .retry : .drop
    }
    guard !sectionItemCounts.isEmpty else {
      return canRetry ? .retry : .drop
    }

    switch target {
    case .bottom(let expectedMinimumRows):
      guard let lastNonEmptySection = sectionItemCounts.lastIndex(where: { $0 > 0 }) else {
        return canRetry ? .retry : .drop
      }
      let totalRows = sectionItemCounts.reduce(0) { $0 + max(0, $1) }
      if expectedMinimumRows > 0, totalRows < expectedMinimumRows, canRetry {
        return .retry
      }
      return .ready(section: lastNonEmptySection, item: sectionItemCounts[lastNonEmptySection] - 1)

    case .item(let rowIndex, let expectedMinimumRows):
      guard rowIndex >= 0 else { return .drop }
      let sectionZeroCount = max(0, sectionItemCounts[0])
      let neededRows = max(rowIndex + 1, expectedMinimumRows)
      if sectionZeroCount < neededRows {
        if canRetry { return .retry }
        // Retries exhausted: still allow scrolling if the requested row itself is strictly in bounds.
        if rowIndex < sectionZeroCount {
          return .ready(section: 0, item: rowIndex)
        }
        return .drop
      }
      return .ready(section: 0, item: rowIndex)
    }
  }

  /// 计算垂直滚动容器严格贴合内容最底部的目标 `contentOffset.y`，
  /// 与 `ThreadOutlineScroll` 中的 `toEnd` 计算口径保持一致，并对非有限值做安全防护。
  public static func bottomContentOffsetY(
    contentHeight: Double,
    boundsHeight: Double,
    topInset: Double,
    bottomInset: Double
  ) -> Double {
    let safeContent = GeometrySafety.nonNegativeFinite(contentHeight)
    let safeBounds = GeometrySafety.nonNegativeFinite(boundsHeight)
    let safeTop = GeometrySafety.finite(topInset)
    let safeBottom = GeometrySafety.finite(bottomInset)
    let minY = -safeTop
    let maxY = safeContent + safeBottom - safeBounds
    return Swift.max(minY, maxY)
  }

  /// 计算当前 `contentOffset.y` 距离最底部的剩余垂直距离（pt）；`<= 0` 表示已到达或越过底部。
  public static func remainingToBottom(
    currentOffsetY: Double,
    contentHeight: Double,
    boundsHeight: Double,
    topInset: Double,
    bottomInset: Double
  ) -> Double {
    let safeCurrent = GeometrySafety.finite(currentOffsetY)
    let target = bottomContentOffsetY(
      contentHeight: contentHeight,
      boundsHeight: boundsHeight,
      topInset: topInset,
      bottomInset: bottomInset
    )
    return GeometrySafety.finite(target - safeCurrent)
  }

  /// 判断新到达的滚动请求是否应让位给当前正在执行的主动跳底收敛任务。
  /// 当用户主动点击回到底部按钮并处于动画/自调整收敛阶段时，普通流式跟随请求不应打断它；
  /// 但再次主动跳底、行定位跳转或显式取消仍会照常接管。
  public static func shouldPreserveActiveRequest(
    activeIsSettlingBottom: Bool,
    incomingIsBottom: Bool,
    incomingSettles: Bool
  ) -> Bool {
    activeIsSettlingBottom && incomingIsBottom && !incomingSettles
  }

  /// 从候选 `UICollectionView` 的窗口坐标矩形中选出最匹配列表背景探测视图的索引。
  /// 通过几何覆盖度与尺寸量级过滤，精准锁定当前会话列表，排除分栏侧边栏与行内嵌套小型集合视图。
  public static func bestMatchingCollectionIndex(
    probeFrame: CGRect,
    candidates: [CGRect]
  ) -> Int? {
    guard GeometrySafety.isValidRect(probeFrame),
      probeFrame.width > 1,
      probeFrame.height > 1
    else {
      return nil
    }
    let probeArea = probeFrame.width * probeFrame.height
    guard probeArea.isFinite, probeArea > 0 else { return nil }

    var bestIndex: Int?
    var bestScore = -1.0

    for (index, candidate) in candidates.enumerated() {
      guard GeometrySafety.isValidRect(candidate),
        candidate.width > 1,
        candidate.height > 1
      else {
        continue
      }
      // 候选列表宽高需与会话列表容器同量级，避免误匹配消息行内嵌套的横向列表。
      guard candidate.width >= probeFrame.width * 0.7,
        candidate.height >= probeFrame.height * 0.5
      else {
        continue
      }
      let overlap = probeFrame.intersection(candidate)
      guard !overlap.isNull, !overlap.isEmpty else { continue }
      let overlapWidthRatio = overlap.width / Swift.min(probeFrame.width, candidate.width)
      let overlapHeightRatio = overlap.height / Swift.min(probeFrame.height, candidate.height)
      guard overlapWidthRatio >= 0.7, overlapHeightRatio >= 0.7 else { continue }

      let overlapArea = overlap.width * overlap.height
      let unionArea = probeArea + (candidate.width * candidate.height) - overlapArea
      guard unionArea.isFinite, unionArea > 0 else { continue }
      let iou = Double(overlapArea / unionArea)
      if iou > bestScore {
        bestScore = iou
        bestIndex = index
      }
    }

    return bestIndex
  }
}
