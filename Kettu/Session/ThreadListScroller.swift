import KettuKit
import SwiftUI
import UIKit

/// Drives `SessionScreen`'s conversation `List` scroll position directly through the backing
/// `UICollectionView` outside SwiftUI's `UpdateCycle`, guarding every scroll against detached
/// windows, zero bounds, uncommitted batch updates, and stale out-of-bounds index paths.
///
/// Replacing `ScrollViewReader` + `ScrollViewProxy.scrollTo(_:anchor:)` on `List` avoids
/// `SwiftUI.UpdateCoalescingCollectionView.updateContent()` passing unvalidated index paths to
/// `UICollectionView.scrollToItem(at:at:animated:)`, which raises `NSInternalInconsistencyException`
/// (`SIGABRT`) on iOS 26 when the list shrinks or changes during reconnects.
final class ThreadListScroller {
  private struct Request {
    let generation: UInt64
    let isBottom: Bool
    let settle: Bool
    let position: UICollectionView.ScrollPosition
    let animated: Bool
    let stopIfUserDragging: Bool
    let onlyIf: () -> Bool
    let resolveTarget: () -> ThreadListScrollPlan.Target?
  }

  private static let maxRetries = 8
  private static let retryInterval = Duration.milliseconds(16)
  /// 首段跳底动画等待分片（6 × 60ms = 360ms），既覆盖系统动画时长，也能在用户触屏时快速让位。
  private static let animationWaitSteps = 6
  private static let animationWaitSlice = Duration.milliseconds(60)
  /// 落地贴底收敛参数：处理下方自调整高度 cell 撑高 contentSize 与流式输出新增行。
  private static let maxSettlePasses = 12
  private static let settleInterval = Duration.milliseconds(40)
  private static let settleTolerance: Double = 2
  private static let requiredSettledChecks = 2

  private weak var collectionView: UICollectionView?
  private weak var containerProbeView: UIView?
  private var requestGeneration: UInt64 = 0
  private var pendingRequest: Request?
  private var pendingTask: Task<Void, Never>?

  isolated deinit {
    pendingTask?.cancel()
    pendingTask = nil
  }

  /// 记录会话 `List` 底层 `UICollectionView`（来自行内探测视图的直接祖先链）。
  /// 绝不在 UIKit 视图层级回调中同步触发滚动或修改 SwiftUI 状态。
  func attach(_ collectionView: UICollectionView) {
    let changed = self.collectionView !== collectionView
    self.collectionView = collectionView
    if changed, let request = pendingRequest {
      schedule(generation: request.generation)
    }
  }

  /// 记录挂在 `List` 背景上的常驻容器探测视图，作为哨兵行未入屏或 `List` 重建时的兜底定位锚点。
  func attachContainerProbe(_ view: UIView) {
    containerProbeView = view
    guard collectionView == nil || collectionView?.window == nil else { return }
    if resolveLiveCollectionView() != nil, let request = pendingRequest {
      schedule(generation: request.generation)
    }
  }

  /// Cancels any pending scroll request, such as when the user begins dragging, the screen leaves
  /// the window, or the displayed session changes.
  func cancel() {
    requestGeneration &+= 1
    pendingRequest = nil
    pendingTask?.cancel()
    pendingTask = nil
  }

  /// 调度一次带边界校验的滚底请求；`settle` 为 `true` 时会在动画落定后持续收敛到真实最底端。
  func scrollToBottom(
    animated: Bool,
    stopIfUserDragging: Bool = true,
    settle: Bool = false,
    onlyIf: @escaping () -> Bool = { true },
    resolveTarget: @escaping () -> ThreadListScrollPlan.Target?
  ) {
    enqueue(
      isBottom: true,
      settle: settle,
      position: .bottom,
      animated: animated,
      stopIfUserDragging: stopIfUserDragging,
      onlyIf: onlyIf,
      resolveTarget: resolveTarget
    )
  }

  /// Schedules a bounds-checked scroll to a specific row in section 0 of the conversation `List`.
  func scrollToRow(
    position: UICollectionView.ScrollPosition = .top,
    animated: Bool,
    stopIfUserDragging: Bool = false,
    onlyIf: @escaping () -> Bool = { true },
    resolveTarget: @escaping () -> ThreadListScrollPlan.Target?
  ) {
    enqueue(
      isBottom: false,
      settle: false,
      position: position,
      animated: animated,
      stopIfUserDragging: stopIfUserDragging,
      onlyIf: onlyIf,
      resolveTarget: resolveTarget
    )
  }

  private func enqueue(
    isBottom: Bool,
    settle: Bool,
    position: UICollectionView.ScrollPosition,
    animated: Bool,
    stopIfUserDragging: Bool,
    onlyIf: @escaping () -> Bool,
    resolveTarget: @escaping () -> ThreadListScrollPlan.Target?
  ) {
    // 若用户主动触发的跳底收敛正在进行中，普通流式跟随请求不应打断并覆盖它。
    if let active = pendingRequest,
      ThreadListScrollPlan.shouldPreserveActiveRequest(
        activeIsSettlingBottom: active.isBottom && active.settle,
        incomingIsBottom: isBottom,
        incomingSettles: settle
      )
    {
      return
    }
    requestGeneration &+= 1
    let request = Request(
      generation: requestGeneration,
      isBottom: isBottom,
      settle: settle,
      position: position,
      animated: animated,
      stopIfUserDragging: stopIfUserDragging,
      onlyIf: onlyIf,
      resolveTarget: resolveTarget
    )
    pendingRequest = request
    schedule(generation: request.generation)
  }

  private func schedule(generation: UInt64) {
    pendingTask?.cancel()
    pendingTask = Task { @MainActor [weak self] in
      await self?.execute(generation: generation)
    }
  }

  private func execute(generation: UInt64) async {
    // 始终先跳出当前 SwiftUI UpdateCycle / 布局回合，再读取 UICollectionView 状态或触发滚动。
    await Task.yield()

    for attempt in 0...Self.maxRetries {
      guard !Task.isCancelled,
        generation == requestGeneration,
        let request = pendingRequest,
        request.generation == generation
      else {
        return
      }
      guard request.onlyIf() else {
        clearIfCurrent(generation)
        return
      }
      guard let target = request.resolveTarget() else {
        clearIfCurrent(generation)
        return
      }

      let remainingRetries = Self.maxRetries - attempt
      guard let collectionView = resolveLiveCollectionView() else {
        if remainingRetries > 0 {
          try? await Task.sleep(for: Self.retryInterval)
          continue
        }
        clearIfCurrent(generation)
        return
      }

      if request.stopIfUserDragging, collectionView.isTracking || collectionView.isDragging {
        clearIfCurrent(generation)
        return
      }

      let bounds = collectionView.bounds
      let hasNonZeroBounds =
        bounds.width.isFinite && bounds.height.isFinite && bounds.width > 0 && bounds.height > 0
      let hasWindow = collectionView.window != nil
      let hasUncommittedUpdates = collectionView.hasUncommittedUpdates

      let sectionItemCounts: [Int]
      if hasWindow, hasNonZeroBounds, !hasUncommittedUpdates, collectionView.dataSource != nil {
        let sectionCount = collectionView.numberOfSections
        var counts: [Int] = []
        counts.reserveCapacity(max(0, sectionCount))
        if sectionCount > 0 {
          for section in 0..<sectionCount {
            counts.append(collectionView.numberOfItems(inSection: section))
          }
        }
        sectionItemCounts = counts
      } else {
        sectionItemCounts = []
      }

      switch ThreadListScrollPlan.resolve(
        target: target,
        hasWindow: hasWindow,
        hasNonZeroBounds: hasNonZeroBounds,
        hasUncommittedUpdates: hasUncommittedUpdates,
        sectionItemCounts: sectionItemCounts,
        remainingRetries: remainingRetries
      ) {
      case .ready(let section, let item):
        switch target {
        case .bottom:
          // 等待首帧布局产出有效的 contentSize，避免过早算出 0 高度导致未滚动。
          let contentHeight = collectionView.contentSize.height
          if (!contentHeight.isFinite || contentHeight <= 0), remainingRetries > 0 {
            try? await Task.sleep(for: Self.retryInterval)
            continue
          }
          scrollCollectionToBottom(collectionView, animated: request.animated)
          if request.settle {
            await settleToBottom(
              generation: generation,
              request: request,
              initialAnimated: request.animated
            )
          }
          clearIfCurrent(generation)
          return

        case .item:
          clearIfCurrent(generation)
          // Final defensive guard directly before UIKit's bounds assertion.
          guard collectionView.window != nil,
            !collectionView.hasUncommittedUpdates,
            collectionView.dataSource != nil,
            section >= 0,
            section < collectionView.numberOfSections,
            item >= 0,
            item < collectionView.numberOfItems(inSection: section)
          else {
            return
          }
          collectionView.scrollToItem(
            at: IndexPath(item: item, section: section),
            at: request.position,
            animated: request.animated
          )
          return
        }

      case .retry:
        try? await Task.sleep(for: Self.retryInterval)

      case .drop:
        clearIfCurrent(generation)
        return
      }
    }

    clearIfCurrent(generation)
  }

  /// 直接使用与 `ThreadOutlineScroll.toEnd` 完全一致的底部偏移公式驱动 `setContentOffset`，
  /// 规避 `scrollToItem` 在 0pt/估算高度尾行与底部 `safeAreaInset` 下的欠滚或无响应问题。
  private func scrollCollectionToBottom(_ collectionView: UICollectionView, animated: Bool) {
    let targetY = CGFloat(
      ThreadListScrollPlan.bottomContentOffsetY(
        contentHeight: Double(collectionView.contentSize.height),
        boundsHeight: Double(collectionView.bounds.height),
        topInset: Double(collectionView.adjustedContentInset.top),
        bottomInset: Double(collectionView.adjustedContentInset.bottom)
      )
    )
    guard targetY.isFinite else { return }
    // 若列表正处于惯性减速，先刹停惯性再启动滚底，防止 UIKit 减速动画吞掉本次跳转。
    if collectionView.isDecelerating {
      collectionView.setContentOffset(collectionView.contentOffset, animated: false)
    }
    guard abs(targetY - collectionView.contentOffset.y) > 0.5 else { return }
    collectionView.setContentOffset(
      CGPoint(x: collectionView.contentOffset.x, y: targetY),
      animated: animated
    )
  }

  /// 主动跳底动画结束后做多拍贴底校验：下方自调整高度 cell 撑高 `contentSize` 或流式新增行时，
  /// 自动无跳变补齐剩余距离直到真正贴合最底端；一旦用户触屏拖拽立即停手让位。
  private func settleToBottom(
    generation: UInt64,
    request: Request,
    initialAnimated: Bool
  ) async {
    if initialAnimated {
      for _ in 0..<Self.animationWaitSteps {
        try? await Task.sleep(for: Self.animationWaitSlice)
        guard !Task.isCancelled,
          generation == requestGeneration,
          request.onlyIf(),
          let collectionView = resolveLiveCollectionView(),
          !(collectionView.isTracking || collectionView.isDragging)
        else {
          return
        }
      }
    } else {
      try? await Task.sleep(for: Self.settleInterval)
    }

    var settledChecks = 0
    for _ in 0..<Self.maxSettlePasses {
      guard !Task.isCancelled,
        generation == requestGeneration,
        request.onlyIf(),
        let collectionView = resolveLiveCollectionView(),
        collectionView.window != nil,
        !(collectionView.isTracking || collectionView.isDragging)
      else {
        return
      }

      if !collectionView.hasUncommittedUpdates {
        let remaining = ThreadListScrollPlan.remainingToBottom(
          currentOffsetY: Double(collectionView.contentOffset.y),
          contentHeight: Double(collectionView.contentSize.height),
          boundsHeight: Double(collectionView.bounds.height),
          topInset: Double(collectionView.adjustedContentInset.top),
          bottomInset: Double(collectionView.adjustedContentInset.bottom)
        )
        if remaining > Self.settleTolerance {
          settledChecks = 0
          scrollCollectionToBottom(collectionView, animated: false)
        } else {
          settledChecks += 1
          if settledChecks >= Self.requiredSettledChecks {
            return
          }
        }
      }

      try? await Task.sleep(for: Self.settleInterval)
    }
  }

  /// 返回当前仍在窗口中的宿主 `UICollectionView`；若引用丢失或已离屏，则通过常驻容器探测视图自动重绑。
  private func resolveLiveCollectionView() -> UICollectionView? {
    if let collectionView, collectionView.window != nil {
      return collectionView
    }
    guard let probe = containerProbeView, let window = probe.window else {
      return nil
    }
    let probeFrame = probe.convert(probe.bounds, to: window)
    let localRoot = searchRoot(for: probe, in: window)
    if let matched = findMatchingCollectionView(in: localRoot, window: window, probeFrame: probeFrame) {
      self.collectionView = matched
      return matched
    }
    if localRoot !== window,
      let matched = findMatchingCollectionView(in: window, window: window, probeFrame: probeFrame)
    {
      self.collectionView = matched
      return matched
    }
    return nil
  }

  private func searchRoot(for probe: UIView, in window: UIWindow) -> UIView {
    var current = probe.superview
    while let view = current {
      if view.next is UIViewController {
        return view
      }
      current = view.superview
    }
    return window
  }

  private func findMatchingCollectionView(
    in root: UIView,
    window: UIWindow,
    probeFrame: CGRect
  ) -> UICollectionView? {
    var candidates: [UICollectionView] = []
    var stack: [UIView] = [root]
    while let current = stack.popLast() {
      if current.isHidden || current.alpha <= 0.01 { continue }
      if let collectionView = current as? UICollectionView, collectionView.window === window {
        candidates.append(collectionView)
      }
      stack.append(contentsOf: current.subviews)
    }
    guard !candidates.isEmpty else { return nil }
    let frames = candidates.map { $0.convert($0.bounds, to: window) }
    guard
      let matchedIndex = ThreadListScrollPlan.bestMatchingCollectionIndex(
        probeFrame: probeFrame,
        candidates: frames
      )
    else {
      return nil
    }
    return candidates[matchedIndex]
  }

  private func clearIfCurrent(_ generation: UInt64) {
    if pendingRequest?.generation == generation {
      pendingRequest = nil
      pendingTask = nil
    }
  }
}

/// Non-interactive probe placed inside conversation `List` sentinel rows so `ThreadListScroller`
/// captures the exact ancestor `UICollectionView` backing this `SessionScreen` (never a sibling
/// sidebar `List` in split view).
struct ThreadListProbe: UIViewRepresentable {
  let scroller: ThreadListScroller

  func makeUIView(context: Context) -> ProbeView {
    let view = ProbeView()
    view.isUserInteractionEnabled = false
    view.backgroundColor = .clear
    view.scroller = scroller
    return view
  }

  func updateUIView(_ view: ProbeView, context: Context) {
    view.scroller = scroller
    view.attachIfPossible()
  }

  final class ProbeView: UIView {
    weak var scroller: ThreadListScroller?

    override func didMoveToSuperview() {
      super.didMoveToSuperview()
      attachIfPossible()
    }

    override func didMoveToWindow() {
      super.didMoveToWindow()
      attachIfPossible()
    }

    func attachIfPossible() {
      guard let scroller else { return }
      var candidate = superview
      while let view = candidate {
        if let collectionView = view as? UICollectionView {
          scroller.attach(collectionView)
          return
        }
        candidate = view.superview
      }
    }
  }
}

/// 挂在会话 `List` 背景层的常驻非交互探测视图：即便顶部/底部哨兵行未入屏或 `List` 重建，
/// 也能通过窗口几何匹配可靠找回当前会话对应的 `UICollectionView`。
struct ThreadListContainerProbe: UIViewRepresentable {
  let scroller: ThreadListScroller

  func makeUIView(context: Context) -> ContainerProbeView {
    let view = ContainerProbeView()
    view.isUserInteractionEnabled = false
    view.backgroundColor = .clear
    view.scroller = scroller
    return view
  }

  func updateUIView(_ view: ContainerProbeView, context: Context) {
    view.scroller = scroller
    view.registerIfPossible()
  }

  final class ContainerProbeView: UIView {
    weak var scroller: ThreadListScroller?

    override func didMoveToWindow() {
      super.didMoveToWindow()
      registerIfPossible()
    }

    override func layoutSubviews() {
      super.layoutSubviews()
      registerIfPossible()
    }

    func registerIfPossible() {
      guard let scroller else { return }
      scroller.attachContainerProbe(self)
    }
  }
}
