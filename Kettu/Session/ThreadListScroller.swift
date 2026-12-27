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
  /// A thread that just opened may be drawn before its list is there.
  private static let maxLandingRetries = 40
  private static let retryInterval = Duration.milliseconds(16)
  /// 首段跳底动画等待分片（6 × 60ms = 360ms），既覆盖系统动画时长，也能在用户触屏时快速让位。
  private static let animationWaitSteps = 6
  private static let animationWaitSlice = Duration.milliseconds(60)
  /// 落地贴底收敛参数：处理下方自调整高度 cell 撑高 contentSize 与流式输出新增行。
  private static let maxSettlePasses = 12
  private static let settleInterval = Duration.milliseconds(40)
  private static let settleTolerance: Double = 2
  private static let requiredSettledChecks = 2

  /// Follows the finger that moves the thread, such as for the header over a Bot's chat.
  let drag = ThreadDrag()
  private let tap = ThreadTap()
  private weak var collectionView: UICollectionView? {
    didSet {
      drag.follow(collectionView)
      tap.follow(collectionView)
    }
  }
  /// Called as a row of the thread starts to open or close under the finger, and once it is done.
  var opening: ((_ now: Bool) -> Void)?
  private var open: OpenedRow?
  private weak var containerProbeView: UIView?
  private var requestGeneration: UInt64 = 0
  private var pendingRequest: Request?
  private var pendingTask: Task<Void, Never>?
  /// Where the last animated scroll to the end goes, for as long as it can take.
  private var sent: (to: CGFloat, until: CFTimeInterval)?

  isolated deinit {
    drag.follow(nil)
    tap.follow(nil)
    open?.link.invalidate()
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

  /// Less than `screens` screens of the thread are left above what is on screen, as the list itself
  /// stands: SwiftUI's own reading of it stops for a moment after rows are put above. False while the
  /// list is not in a window, as behind another page.
  func isNearTop(_ screens: CGFloat) -> Bool {
    guard let list = resolveLiveCollectionView() else { return false }
    return list.contentOffset.y + list.adjustedContentInset.top < list.bounds.height * screens
  }

  /// UIKit is taking the list somewhere this scroller did not send it, as after a tap on the status
  /// bar. Not so a list that SwiftUI lays out anew, which can stand at its top for a moment, or the
  /// way to an end that came closer, as when the phone turns.
  var isTakenElsewhere: Bool {
    guard let collectionView, collectionView.isScrollAnimating else { return false }
    guard let sent, CACurrentMediaTime() < sent.until else { return true }
    return collectionView.contentOffset.y < sent.to - 2
  }

  /// A row that opens or closes under the finger.
  private struct OpenedRow {
    weak var cell: UICollectionViewCell?
    /// Its height before, and where in the list the finger was.
    let height: CGFloat
    let touched: CGFloat
    let until: CFTimeInterval
    let link: CADisplayLink
    let size: NSKeyValueObservation?
  }

  /// A row opens or closes under the finger. The list lets go of its end meanwhile: this is no new
  /// output, and going to the end would take the row away.
  var isOpening: Bool { open != nil }

  /// Called before the row changes, which is `gliding` to its new height or there at once.
  func holdForOpening(gliding: Bool) {
    cancel()
    open?.link.invalidate()
    open = nil
    guard let list = resolveLiveCollectionView() else { return }
    opening?(true)
    let link = CADisplayLink(
      target: DisplayTick { [weak self] in self?.keepOpenedInView() }, selector: #selector(DisplayTick.tick))
    let touched = tap.last(within: 1, in: list)
    let cell = touched.flatMap { list.indexPathForItem(at: $0) }.flatMap(list.cellForItem)
    open = OpenedRow(
      cell: cell, height: cell?.frame.height ?? 0, touched: touched?.y ?? 0,
      until: CACurrentMediaTime() + OpenInPlace.rest, link: link,
      size: gliding ? Self.keepAtEnd(list) : nil)
    link.add(to: .main, forMode: .common)
  }

  /// A row that glides shut at the end takes the end up with it for a frame, before the list comes
  /// down. One that is shut at once does not: the list comes down by itself, and would do so twice.
  private static func keepAtEnd(_ list: UICollectionView) -> NSKeyValueObservation {
    list.observe(\.contentSize) { list, _ in
      MainActor.assumeIsolated {
        let end = list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height
        let top = -list.adjustedContentInset.top
        if list.contentOffset.y > max(end, top) { list.contentOffset.y = max(end, top) }
      }
    }
  }

  /// The row stays where it is, and the list only goes up by as much as what opened would reach under
  /// the composer, never so far that the line tapped leaves at the top.
  private func keepOpenedInView() {
    guard let opened = open else { return }
    guard let list = collectionView, CACurrentMediaTime() < opened.until, !list.isTracking else {
      opened.link.invalidate()
      open = nil
      opening?(false)
      return
    }
    guard let cell = opened.cell, cell.window != nil else { return }
    let grown = cell.frame.height - opened.height
    guard grown > 0 else { return }
    // From the finger to the end of its line, and the room a card's end wants over the composer.
    let line: CGFloat = 30
    let room: CGFloat = 18
    let top = list.bounds.minY + list.adjustedContentInset.top
    let bottom = list.bounds.maxY - list.adjustedContentInset.bottom
    let up = min(opened.touched + line + grown + room - bottom, opened.touched - line - top)
    if up > 0 { list.contentOffset.y += up }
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

    let retries = pendingRequest?.settle == true ? Self.maxLandingRetries : Self.maxRetries
    for attempt in 0...retries {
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

      let remainingRetries = retries - attempt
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
    sent = animated ? (targetY, CACurrentMediaTime() + 0.6) : nil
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
    // Never the whole window: during a push or a pop the page under this one has a list of the same
    // frame, and scrolling that one leaves this thread at its top.
    return nil
  }

  /// The page the probe is on. A SwiftUI page's own view does not lead to its controller, so the
  /// nearest one may be the navigation controller, which holds the page under this one too.
  private func searchRoot(for probe: UIView, in window: UIWindow) -> UIView {
    var current = probe.superview
    while let view = current {
      if var controller = view.next as? UIViewController {
        while let page = controller.children.first(where: { $0.viewIfLoaded.map(probe.isDescendant(of:)) == true }) {
          controller = page
        }
        return controller.viewIfLoaded ?? view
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

/// Says how far the finger that moves the thread is from where it went down, as the list's own pan
/// has it. That is the finger's way alone, whatever else moves the thread.
final class ThreadDrag: NSObject {
  var moved: ((_ y: CGFloat, _ began: Bool) -> Void)?
  private weak var pan: UIPanGestureRecognizer?

  fileprivate func follow(_ list: UICollectionView?) {
    let next = list?.panGestureRecognizer
    guard next !== pan else { return }
    pan?.removeTarget(self, action: #selector(panned))
    next?.addTarget(self, action: #selector(panned))
    pan = next
  }

  @objc private func panned(_ pan: UIPanGestureRecognizer) {
    guard pan.state == .began || pan.state == .changed else { return }
    moved?(pan.translation(in: pan.view?.window).y, pan.state == .began)
  }
}

/// Remembers where the thread was last touched, and takes no touch from what is there.
private final class ThreadTap: UIGestureRecognizer {
  private var at: CGPoint = .zero
  private var time: CFTimeInterval = 0

  init() {
    super.init(target: nil, action: nil)
    cancelsTouchesInView = false
    delaysTouchesEnded = false
  }

  func follow(_ list: UICollectionView?) {
    guard view !== list else { return }
    view?.removeGestureRecognizer(self)
    list?.addGestureRecognizer(self)
  }

  /// In the list's own coordinates; nil when that was longer ago, as for VoiceOver.
  func last(within seconds: CFTimeInterval, in list: UICollectionView) -> CGPoint? {
    CACurrentMediaTime() - time < seconds ? at : nil
  }

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { remember(touches) }

  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
    remember(touches)
    state = .failed
  }

  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }

  override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
  override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

  private func remember(_ touches: Set<UITouch>) {
    guard let touch = touches.first else { return }
    at = touch.location(in: view)
    time = CACurrentMediaTime()
  }
}

/// What a display link calls, so the link does not keep its owner.
private final class DisplayTick {
  private let action: () -> Void
  init(_ action: @escaping () -> Void) { self.action = action }
  @objc func tick() { action() }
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
