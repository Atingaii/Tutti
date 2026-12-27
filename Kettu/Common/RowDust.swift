import KettuKit
import QuartzCore
import SwiftUI
import UIKit

/// 标识参与“灰飞烟灭”粒子消散的列表项（支持父行与展开子行共享同一键）。
enum DustKey {
  static func session(hostId: String, sessionId: String) -> String {
    "session:\(hostId)/\(sessionId)"
  }

  static func task(hostId: String, taskId: String) -> String {
    "task:\(hostId)/\(taskId)"
  }
}

/// 同一删除目标内各分片的排序位置（主行在前，展开的子行树紧随其后）。
enum DustPart: Int {
  case primary = 0
  case children = 1
}

/// 列表行在“灰飞烟灭”删除流程中的视觉状态。
enum DustRowPhase: Equatable {
  /// 已确认删除，正在等待系统确认弹窗退场（行保持可见但禁用再次点击）。
  case preparing
  /// 粒子层已无缝接管绘制，原行透明占位等待清扫波扫完后平滑合拢。
  case dissolving
}

/// 协调列表行的锚点注册、像素捕获、120Hz 粒子播控以及乐观删除/失败回滚。
@MainActor
final class DustCoordinator {
  static let shared = DustCoordinator()

  /// 按 key 独立观察的行状态表，仅触发被删除行的刷新，避免列表其余行重绘。
  private let phases = ObservedByKey<String, DustRowPhase>()
  /// 当前屏幕上挂载的锚点视图弱引用表，按 key 分组。
  private var anchors: [String: [WeakAnchor]] = [:]
  /// 正在播放中的粒子覆盖层，按 key 索引，便于删除失败时立即中止回滚。
  private var activeOverlays: [String: DustOverlayView] = [:]
  /// 防重复触发删除的进行中集合。
  private var inFlight: Set<String> = []
  /// 单调递增的删除事务令牌，与 HostCache 的 `at` 令牌一一对应。
  private var nextToken: Double = 1

  private init() {}

  private struct WeakAnchor {
    weak var view: DustAnchorView?
    let part: DustPart
    let background: Color
  }

  func phase(for key: String) -> DustRowPhase? {
    phases[key]
  }

  func register(_ view: DustAnchorView, for key: String, part: DustPart, background: Color) {
    var list = (anchors[key] ?? []).filter { $0.view != nil && $0.view !== view }
    list.append(WeakAnchor(view: view, part: part, background: background))
    anchors[key] = list
  }

  func unregister(_ view: DustAnchorView, for key: String) {
    guard var list = anchors[key] else { return }
    list.removeAll { $0.view == nil || $0.view === view }
    anchors[key] = list.isEmpty ? nil : list
  }

  // MARK: - 会话与任务删除入口

  /// 带“灰飞烟灭”粒子消散效果的会话删除：
  /// 1) 等待确认弹窗彻底退场；2) 捕获行像素并同一帧起播粒子、隐藏占位；
  /// 3) 立即并行发起删除 RPC，清扫波扫过后平滑合拢列表；4) 若 RPC 失败则中止粒子并恢复会话。
  func deleteSession(host: HostModel, sessionId: String, onFinished: (() -> Void)? = nil) {
    let key = DustKey.session(hostId: host.id, sessionId: sessionId)
    guard inFlight.insert(key).inserted else { return }
    let token = allocateToken()

    Task { @MainActor in
      defer {
        inFlight.remove(key)
        onFinished?()
      }
      await performDelete(
        key: key,
        hold: { host.holdDeleteSession(sessionId, at: token) },
        commit: { host.commitDeleteSession(sessionId, at: token) },
        deleteImmediate: { host.deleteSessionNow(sessionId, at: token) },
        performRPC: { try await host.client.delete(sessionId) },
        settle: { deleted, removedIds in
          host.settleDeleteSession(sessionId, at: token, deleted: deleted, removedIds: removedIds)
        },
        onError: { error in
          host.actionError = host.words(for: error)
        }
      )
    }
  }

  /// 带“灰飞烟灭”粒子消散效果的工作流任务删除。
  func deleteTask(host: HostModel, taskId: String, onFinished: (() -> Void)? = nil) {
    let key = DustKey.task(hostId: host.id, taskId: taskId)
    guard inFlight.insert(key).inserted else { return }
    let token = allocateToken()

    Task { @MainActor in
      defer {
        inFlight.remove(key)
        onFinished?()
      }
      await performDelete(
        key: key,
        hold: { host.holdDeleteTask(taskId, at: token) },
        commit: { host.commitDeleteTask(taskId, at: token) },
        deleteImmediate: { host.deleteTaskNow(taskId, at: token) },
        performRPC: { try await host.client.deleteTask(taskId) },
        settle: { deleted, _ in
          host.settleDeleteTask(taskId, at: token, deleted: deleted)
        },
        onError: { error in
          host.actionError = host.words(for: error)
        }
      )
    }
  }

  // MARK: - 消散编排核心

  /// 在动画内修改主机数据并让首页列表同步取用，否则合并刷新会让行在动画之外才消失。
  @discardableResult private static func shown<Result>(_ animation: Animation, _ change: () -> Result) -> Result {
    withAnimation(animation) {
      let result = change()
      HomeBoard.refreshNow()
      return result
    }
  }

  private func allocateToken() -> Double {
    let now = Date.now.timeIntervalSince1970 * 1000
    nextToken = max(nextToken + 1, now)
    return nextToken
  }

  private func performDelete(
    key: String,
    hold: @escaping () -> Set<String>,
    commit: @escaping () -> Set<String>,
    deleteImmediate: @escaping () -> Set<String>,
    performRPC: @escaping () async throws -> Void,
    settle: @escaping (Bool, Set<String>) -> Void,
    onError: @escaping (any Error) -> Void
  ) async {
    // 遵循系统“减弱动态效果”设置：跳过粒子直接轻柔移除。
    guard !UIAccessibility.isReduceMotionEnabled else {
      let removed = Self.shown(.easeOut(duration: 0.18)) { deleteImmediate() }
      do {
        try await performRPC()
        settle(true, removed)
      } catch {
        Self.shown(.easeOut(duration: 0.18)) { settle(false, removed) }
        onError(error)
      }
      return
    }

    // 标记准备态，防止弹窗收起间隙重复点击该行。
    phases[key] = .preparing

    if let window = primaryWindow(for: key) {
      await Self.waitForAlertDismissal(in: window)
    }

    // 弹窗完全收起后再捕获行像素并启动粒子；若行已不可见则退回直接乐观删除。
    guard let started = startDust(for: key) else {
      phases[key] = nil
      let removed = Self.shown(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.2)) { deleteImmediate() }
      do {
        try await performRPC()
        settle(true, removed)
      } catch {
        Self.shown(.easeOut(duration: 0.18)) { settle(false, removed) }
        onError(error)
      }
      return
    }

    // 同一帧内占位隐藏原行并挂起缓存移除，确保粒子与原 UI 零闪烁交接。
    phases[key] = .dissolving
    let heldIds = hold()
    Self.playDustHaptic()

    // 后台立即发起真实删除 RPC，与清扫波并行执行，不拖慢列表合拢。
    let rpcTask = Task {
      try await performRPC()
    }

    // 安排在清扫波扫完整行后平滑合拢列表行高；合拢动画期间继续保持原行隐形，
    // 防止 UICollectionView 退场过渡时已化灰的行短暂闪现。
    let collapseDelayMs = Int(started.collapseDelayMs.rounded())
    let collapseTask = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(max(0, collapseDelayMs)))
      guard !Task.isCancelled else { return }
      _ = Self.shown(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.22)) { commit() }
      // 等待 0.22s 收拢过渡完全结束、单元格离屏后再清理占位态。
      try? await Task.sleep(for: .milliseconds(280))
      guard !Task.isCancelled else { return }
      if phases[key] == .dissolving {
        phases[key] = nil
      }
    }

    do {
      try await rpcTask.value
      // 等待合拢任务完成（若 RPC 比清扫波更快完成，确保行占位不被提前清除）。
      await collapseTask.value
      settle(true, heldIds)
    } catch {
      collapseTask.cancel()
      started.overlay.stopAndRemove()
      if activeOverlays[key] === started.overlay { activeOverlays[key] = nil }
      Self.shown(.easeOut(duration: 0.18)) {
        phases[key] = nil
        settle(false, heldIds)
      }
      onError(error)
    }
  }

  private struct StartedDust {
    let overlay: DustOverlayView
    let collapseDelayMs: Double
  }

  /// 捕获目标 key 对应的全部可见分片像素并挂载 120Hz 粒子覆盖层（同步绘制第 0 帧）。
  private func startDust(for key: String) -> StartedDust? {
    let entries = (anchors[key] ?? []).compactMap {
      entry -> (view: DustAnchorView, part: DustPart, background: Color)? in
      guard let view = entry.view, view.window != nil, !view.isHidden, view.alpha > 0.01 else { return nil }
      return (view, entry.part, entry.background)
    }
    guard !entries.isEmpty else { return nil }

    guard let window = entries.first?.view.window else { return nil }
    let displayScale = window.traitCollection.displayScale
    let rawScale = Double(displayScale > 0 ? displayScale : window.screen.scale)
    let renderScale = min(max(1.0, rawScale), 2.0)

    // 先按分片角色（主行优先、子行其次），再按屏幕 Y 坐标从上到下排序。
    let sorted = entries.sorted { lhs, rhs in
      if lhs.part.rawValue != rhs.part.rawValue { return lhs.part.rawValue < rhs.part.rawValue }
      let ly = lhs.view.convert(lhs.view.bounds, to: window).minY
      let ry = rhs.view.convert(rhs.view.bounds, to: window).minY
      return ly < ry
    }

    var captured: [(visibleRect: CGRect, scrollView: UIScrollView?, image: CGImage, background: DustRGBA)] = []
    var unionRect = CGRect.null
    var overlayClip = window.bounds
    var sourceScrollView: UIScrollView?

    for entry in sorted {
      let anchor = entry.view
      let scrollView = Self.enclosingScrollView(of: anchor)
      if sourceScrollView == nil { sourceScrollView = scrollView }

      let clipRect: CGRect
      if let scrollView {
        let scrollWindowRect = scrollView.convert(scrollView.bounds, to: window)
        clipRect = scrollWindowRect.inset(by: scrollView.safeAreaInsets)
        overlayClip = clipRect
      } else {
        clipRect = window.bounds
      }

      let anchorRect = anchor.convert(anchor.bounds, to: window)
      let captureTarget = Self.captureTargetView(for: anchor, anchorRect: anchorRect, in: window)
      let targetRect = captureTarget.convert(captureTarget.bounds, to: window)
      let pieceRect = captureTarget === window ? anchorRect : targetRect
      let visibleRect = pieceRect.intersection(clipRect)
      guard !visibleRect.isNull, visibleRect.width >= 1, visibleRect.height >= 1 else { continue }

      guard
        let cgImage = Self.captureImage(
          of: captureTarget, targetRect: targetRect, visibleRect: visibleRect, scale: renderScale)
      else {
        continue
      }

      let bgRGBA = Self.resolveRGBA(entry.background, traits: anchor.traitCollection)
      captured.append((visibleRect, scrollView, cgImage, bgRGBA))
      unionRect = unionRect.isNull ? visibleRect : unionRect.union(visibleRect)
    }

    guard !captured.isEmpty, !unionRect.isNull else { return nil }

    let left = max(overlayClip.minX, floor(unionRect.minX - DustSimulation.roomLeft))
    let top = max(overlayClip.minY, floor(unionRect.minY - DustSimulation.roomAbove))
    let right = min(overlayClip.maxX, ceil(unionRect.maxX + DustSimulation.roomRight))
    let bottom = min(overlayClip.maxY, ceil(unionRect.maxY + DustSimulation.roomBelow))
    let viewRect = CGRect(x: left, y: top, width: max(1, right - left), height: max(1, bottom - top))
    guard viewRect.width >= 2, viewRect.height >= 2 else { return nil }

    var sources: [DustPieceSource] = []
    sources.reserveCapacity(captured.count)
    for item in captured {
      guard let bytes = Self.extractPremultipliedBGRA(from: item.image) else { continue }
      sources.append(
        DustPieceSource(
          originX: Double(item.visibleRect.minX - viewRect.minX),
          originY: Double(item.visibleRect.minY - viewRect.minY),
          widthPt: Double(item.visibleRect.width),
          heightPt: Double(item.visibleRect.height),
          pixelWidth: item.image.width,
          pixelHeight: item.image.height,
          bytesPerRow: item.image.width * 4,
          bgraBytes: bytes,
          background: item.background
        )
      )
    }

    guard let simulation = DustSimulation(pieces: sources, renderScale: renderScale) else { return nil }
    guard
      let overlay = DustOverlayView(
        frame: viewRect,
        renderScale: renderScale,
        simulation: simulation,
        sourceScrollView: sourceScrollView
      )
    else { return nil }

    overlay.onFinish = { [weak self, weak overlay] in
      guard let self, let overlay else { return }
      if self.activeOverlays[key] === overlay {
        self.activeOverlays[key] = nil
      }
    }

    // 取消同一 key 可能残留的旧覆盖层，挂入顶层并立即同步画出第 0 帧。
    activeOverlays[key]?.stopAndRemove()
    activeOverlays[key] = overlay
    window.addSubview(overlay)
    overlay.start()

    let lastPieceIndex = max(0, simulation.pieceCount - 1)
    return StartedDust(overlay: overlay, collapseDelayMs: simulation.sweepPassedMs(for: lastPieceIndex))
  }

  private func primaryWindow(for key: String) -> UIWindow? {
    anchors[key]?.compactMap { $0.view?.window }.first
  }

  // MARK: - 弹窗退场等待与像素采集辅助

  private static func playDustHaptic() {
    let generator = UIImpactFeedbackGenerator(style: .soft)
    generator.prepare()
    generator.impactOccurred(intensity: 0.55)
  }

  private static func waitForAlertDismissal(in window: UIWindow) async {
    let deadline = ContinuousClock.now + .milliseconds(600)
    while ContinuousClock.now < deadline {
      if !hasActiveAlert(in: window) { break }
      try? await Task.sleep(for: .milliseconds(16))
    }
    await nextFrame()
    await nextFrame()
  }

  private static func hasActiveAlert(in window: UIWindow) -> Bool {
    if containsAlertOrDismissing(from: window.rootViewController) { return true }
    guard let scene = window.windowScene else { return false }
    for other in scene.windows
    where other !== window && !other.isHidden && other.alpha > 0.01 && other.windowLevel > .normal {
      if containsAlertOrDismissing(from: other.rootViewController) { return true }
    }
    return false
  }

  private static func containsAlertOrDismissing(from root: UIViewController?) -> Bool {
    var current = root
    while let vc = current {
      if vc is UIAlertController || vc.isBeingDismissed { return true }
      current = vc.presentedViewController
    }
    return false
  }

  private static func nextFrame() async {
    await withCheckedContinuation { continuation in
      let waiter = SingleFrameWaiter {
        continuation.resume()
      }
      waiter.start()
    }
  }

  private static func enclosingScrollView(of view: UIView) -> UIScrollView? {
    var current = view.superview
    while let candidate = current {
      if let scroll = candidate as? UIScrollView { return scroll }
      current = candidate.superview
    }
    return nil
  }

  /// 优先定位 SwiftUI List/Form 的单元格 `contentView`（包含行装饰如折叠箭头和树线且不混入卡片底色），
  /// 若尺寸不匹配或不在列表单元格中，则回退到窗口裁剪截图。
  private static func captureTargetView(for anchor: UIView, anchorRect: CGRect, in window: UIWindow) -> UIView {
    var current = anchor.superview
    while let candidate = current {
      if let cell = candidate as? UICollectionViewCell {
        let rect = cell.contentView.convert(cell.contentView.bounds, to: window)
        if abs(rect.height - anchorRect.height) <= 44 && abs(rect.width - anchorRect.width) <= 80 {
          return cell.contentView
        }
        break
      }
      if let cell = candidate as? UITableViewCell {
        let rect = cell.contentView.convert(cell.contentView.bounds, to: window)
        if abs(rect.height - anchorRect.height) <= 44 && abs(rect.width - anchorRect.width) <= 80 {
          return cell.contentView
        }
        break
      }
      current = candidate.superview
    }
    return window
  }

  private static func captureImage(
    of view: UIView,
    targetRect: CGRect,
    visibleRect: CGRect,
    scale: Double
  ) -> CGImage? {
    let format = UIGraphicsImageRendererFormat()
    format.scale = CGFloat(scale)
    format.opaque = false
    format.preferredRange = .standard

    let renderer = UIGraphicsImageRenderer(size: visibleRect.size, format: format)
    let drawOrigin = CGPoint(x: targetRect.minX - visibleRect.minX, y: targetRect.minY - visibleRect.minY)
    let drawRect = CGRect(origin: drawOrigin, size: targetRect.size)

    let image = renderer.image { _ in
      view.drawHierarchy(in: drawRect, afterScreenUpdates: false)
    }
    return image.cgImage
  }

  private static func extractPremultipliedBGRA(from cgImage: CGImage) -> [UInt8]? {
    let width = cgImage.width
    let height = cgImage.height
    guard width > 0, height > 0 else { return nil }
    let bytesPerRow = width * 4
    var bytes = [UInt8](repeating: 0, count: height * bytesPerRow)
    let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
    let colorSpace = CGColorSpaceCreateDeviceRGB()

    let ok = bytes.withUnsafeMutableBytes { raw -> Bool in
      guard let base = raw.baseAddress,
        let ctx = CGContext(
          data: base,
          width: width,
          height: height,
          bitsPerComponent: 8,
          bytesPerRow: bytesPerRow,
          space: colorSpace,
          bitmapInfo: bitmapInfo
        )
      else { return false }
      ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
      return true
    }
    return ok ? bytes : nil
  }

  private static func resolveRGBA(_ color: Color, traits: UITraitCollection) -> DustRGBA {
    let resolved = UIColor(color).resolvedColor(with: traits)
    var r: CGFloat = 1
    var g: CGFloat = 1
    var b: CGFloat = 1
    var a: CGFloat = 1
    if resolved.getRed(&r, green: &g, blue: &b, alpha: &a) {
      return DustRGBA(
        r: UInt8((min(1, max(0, r)) * 255).rounded()),
        g: UInt8((min(1, max(0, g)) * 255).rounded()),
        b: UInt8((min(1, max(0, b)) * 255).rounded()),
        a: UInt8((min(1, max(0, a)) * 255).rounded())
      )
    }
    var white: CGFloat = 1
    if resolved.getWhite(&white, alpha: &a) {
      let byte = UInt8((min(1, max(0, white)) * 255).rounded())
      return DustRGBA(r: byte, g: byte, b: byte, a: UInt8((min(1, max(0, a)) * 255).rounded()))
    }
    return DustRGBA(r: 255, g: 255, b: 255, a: 255)
  }
}

// MARK: - 120Hz 双缓冲粒子渲染覆盖层

/// 顶层透传触摸的粒子播放视图，使用双缓冲预乘 BGRA32 位图上下文与 120Hz CADisplayLink 绘制微尘。
private final class DustOverlayView: UIView {
  var onFinish: (() -> Void)?

  private var simulation: DustSimulation
  private let pixelWidth: Int
  private let pixelHeight: Int
  private let contexts: [CGContext]
  private var bufferIndex = 0
  private weak var sourceScrollView: UIScrollView?
  private var displayLink: CADisplayLink?
  private var startTime: CFTimeInterval = 0
  private var finished = false

  init?(
    frame: CGRect,
    renderScale: Double,
    simulation: DustSimulation,
    sourceScrollView: UIScrollView?
  ) {
    let pixelW = max(1, Int((Double(frame.width) * renderScale).rounded()))
    let pixelH = max(1, Int((Double(frame.height) * renderScale).rounded()))
    let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
    let colorSpace = CGColorSpaceCreateDeviceRGB()

    guard
      let ctx0 = CGContext(
        data: nil,
        width: pixelW,
        height: pixelH,
        bitsPerComponent: 8,
        bytesPerRow: pixelW * 4,
        space: colorSpace,
        bitmapInfo: bitmapInfo
      ),
      let ctx1 = CGContext(
        data: nil,
        width: pixelW,
        height: pixelH,
        bitsPerComponent: 8,
        bytesPerRow: pixelW * 4,
        space: colorSpace,
        bitmapInfo: bitmapInfo
      )
    else { return nil }

    self.simulation = simulation
    self.pixelWidth = pixelW
    self.pixelHeight = pixelH
    self.contexts = [ctx0, ctx1]
    self.sourceScrollView = sourceScrollView
    super.init(frame: frame)

    isUserInteractionEnabled = false
    backgroundColor = .clear
    isOpaque = false
    layer.contentsScale = CGFloat(renderScale)
    layer.contentsGravity = .resize
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not supported")
  }

  /// 同步绘制第 0 帧并启动 120Hz 刷帧驱动。
  func start() {
    guard !finished else { return }
    startTime = CACurrentMediaTime()
    renderFrame(elapsedMs: 0)

    let proxy = DisplayLinkProxy(owner: self)
    let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick(_:)))
    link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
    link.add(to: .main, forMode: .common)
    displayLink = link
  }

  /// 删除失败回滚时立即停止粒子绘制并移除覆盖层。
  func stopAndRemove() {
    simulation.stopAll()
    finish()
  }

  override func willMove(toWindow newWindow: UIWindow?) {
    super.willMove(toWindow: newWindow)
    if newWindow == nil {
      displayLink?.invalidate()
      displayLink = nil
    }
  }

  fileprivate func tick() {
    guard !finished else { return }
    // 若发起删除的列表页已被 pop 离开窗口，立即收尾清理，避免灰尘留在无关页面上。
    if let scroll = sourceScrollView, scroll.window == nil {
      finish()
      return
    }
    let elapsedMs = (CACurrentMediaTime() - startTime) * 1000.0
    let active = renderFrame(elapsedMs: elapsedMs)
    if !active || elapsedMs >= simulation.totalDurationMs {
      finish()
    }
  }

  @discardableResult
  private func renderFrame(elapsedMs: Double) -> Bool {
    bufferIndex ^= 1
    let ctx = contexts[bufferIndex]
    guard let data = ctx.data else { return false }
    let ptr = data.assumingMemoryBound(to: UInt32.self)
    let active = simulation.render(at: elapsedMs, into: ptr, width: pixelWidth, height: pixelHeight)
    let image = ctx.makeImage()

    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer.contents = image
    CATransaction.commit()
    return active
  }

  private func finish() {
    guard !finished else { return }
    finished = true
    displayLink?.invalidate()
    displayLink = nil
    removeFromSuperview()
    onFinish?()
  }
}

/// 打破 CADisplayLink 对 DustOverlayView 的强引用循环。
private final class DisplayLinkProxy: NSObject {
  weak var owner: DustOverlayView?

  init(owner: DustOverlayView) {
    self.owner = owner
  }

  @objc func tick(_ link: CADisplayLink) {
    guard let owner else {
      link.invalidate()
      return
    }
    owner.tick()
  }
}

/// 等待单次屏幕垂直同步帧的轻量回调器，附带超时兜底防止后台挂起永久等待。
private final class SingleFrameWaiter: NSObject {
  private var onFire: (() -> Void)?
  private var link: CADisplayLink?
  private var timeoutTask: Task<Void, Never>?

  init(onFire: @escaping () -> Void) {
    self.onFire = onFire
  }

  func start() {
    let displayLink = CADisplayLink(target: self, selector: #selector(fired))
    displayLink.add(to: .main, forMode: .common)
    link = displayLink
    // 兜底：若应用退入后台停止刷帧，50ms 后自动恢复续体。
    timeoutTask = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .milliseconds(50))
      self?.complete()
    }
  }

  @objc private func fired() {
    complete()
  }

  private func complete() {
    timeoutTask?.cancel()
    timeoutTask = nil
    link?.invalidate()
    link = nil
    let callback = onFire
    onFire = nil
    callback?()
  }
}

// MARK: - SwiftUI 行锚点修饰器

/// 挂载在列表行背景中的透明定位视图，零绘制开销，仅用于向 DustCoordinator 注册位置。
final class DustAnchorView: UIView {
  private var registeredKey: String?
  private var part: DustPart = .primary
  private var backgroundToken: Color = Palette.app

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    backgroundColor = .clear
    isOpaque = false
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not supported")
  }

  func update(key: String, part: DustPart, background: Color) {
    if let old = registeredKey, old != key {
      DustCoordinator.shared.unregister(self, for: old)
    }
    registeredKey = key
    self.part = part
    self.backgroundToken = background
    if window != nil {
      DustCoordinator.shared.register(self, for: key, part: part, background: background)
    }
  }

  func unregister() {
    guard let key = registeredKey else { return }
    DustCoordinator.shared.unregister(self, for: key)
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    guard let key = registeredKey else { return }
    if window != nil {
      DustCoordinator.shared.register(self, for: key, part: part, background: backgroundToken)
    } else {
      DustCoordinator.shared.unregister(self, for: key)
    }
  }
}

private struct DustAnchorRepresentable: UIViewRepresentable {
  let key: String
  let part: DustPart
  let background: Color

  func makeUIView(context: Context) -> DustAnchorView {
    let view = DustAnchorView()
    view.update(key: key, part: part, background: background)
    return view
  }

  func updateUIView(_ uiView: DustAnchorView, context: Context) {
    uiView.update(key: key, part: part, background: background)
  }

  static func dismantleUIView(_ uiView: DustAnchorView, coordinator: ()) {
    uiView.unregister()
  }
}

private struct DustRowModifier: ViewModifier {
  let key: String
  let part: DustPart
  let background: Color

  func body(content: Content) -> some View {
    let phase = DustCoordinator.shared.phase(for: key)
    content
      .opacity(phase == .dissolving ? 0 : 1)
      .allowsHitTesting(phase == nil)
      .background(DustAnchorRepresentable(key: key, part: part, background: background))
  }
}

extension View {
  /// 为列表行绑定“灰飞烟灭”锚点与占位隐藏能力。
  func dustAnchor(key: String, part: DustPart = .primary, background: Color = Palette.app) -> some View {
    modifier(DustRowModifier(key: key, part: part, background: background))
  }
}
