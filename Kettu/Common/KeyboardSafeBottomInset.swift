import KettuKit
import Observation
import SwiftUI
import UIKit

/// Tracks docked software/hardware keyboard overlap for a specific screen container and guarantees
/// the bottom inset strictly resets to zero whenever the keyboard is dismissed, the app returns
/// from background/lock, or the screen detaches/is covered by a modal.
///
/// Pairing `.ignoresSafeArea(.keyboard, edges: .bottom)` with `KeyboardInsetAnchor` and
/// `KeyboardInsetSpacer` replaces SwiftUI's implicit keyboard safe-area avoidance on screens with
/// `List` + `.safeAreaInset(edge: .bottom)` + `PlainTextEditor`, avoiding stale keyboard gaps left
/// behind after interactive scroll dismissal or rapid streaming relayouts.
@Observable
final class KeyboardInsetObserver {
  /// Additional bottom inset in points above the container's hardware bottom safe area.
  private(set) var bottomInset: CGFloat = 0
  /// Whether a docked keyboard is currently occupying space above the bottom safe area.
  private(set) var isVisible = false
  /// 键盘收起时底部悬浮栏向硬件底部安全区下沉的距离（pt）；仅在窗口挂载或屏幕旋转/安全区变化时更新，
  /// 键盘动画期间保持不变，避免引发外层容器额外重组。
  private(set) var bottomSafeAreaSink: CGFloat = 0

  @ObservationIgnored private var state = KeyboardInsetState()
  @ObservationIgnored private weak var anchorView: KeyboardInsetAnchorView?
  @ObservationIgnored private let bridge = NotificationBridge()
  @ObservationIgnored private var publishedInset: CGFloat = 0
  @ObservationIgnored private var publishedVisible = false
  @ObservationIgnored private var publishedBottomSink: CGFloat = 0
  @ObservationIgnored private var targetBottomSink: CGFloat = 0
  @ObservationIgnored private var hasPendingPublish = false
  @ObservationIgnored private var pendingPublishAnimation: KeyboardInsetAnimation = .immediate
  @ObservationIgnored private var deferredReconcileTask: Task<Void, Never>?
  @ObservationIgnored private var scrollRevealTask: Task<Void, Never>?
  /// 已挂接完成回调的模态转场协调器标识，避免重复注册同一个关闭动画回调。
  @ObservationIgnored private var observedDismissCoordinatorID: ObjectIdentifier?

  init() {
    bridge.owner = self
    let center = NotificationCenter.default
    center.addObserver(
      bridge,
      selector: #selector(NotificationBridge.keyboardWillShow(_:)),
      name: UIResponder.keyboardWillShowNotification,
      object: nil
    )
    center.addObserver(
      bridge,
      selector: #selector(NotificationBridge.keyboardDidShow(_:)),
      name: UIResponder.keyboardDidShowNotification,
      object: nil
    )
    center.addObserver(
      bridge,
      selector: #selector(NotificationBridge.keyboardWillChangeFrame(_:)),
      name: UIResponder.keyboardWillChangeFrameNotification,
      object: nil
    )
    center.addObserver(
      bridge,
      selector: #selector(NotificationBridge.keyboardDidChangeFrame(_:)),
      name: UIResponder.keyboardDidChangeFrameNotification,
      object: nil
    )
    center.addObserver(
      bridge,
      selector: #selector(NotificationBridge.keyboardWillHide(_:)),
      name: UIResponder.keyboardWillHideNotification,
      object: nil
    )
    center.addObserver(
      bridge,
      selector: #selector(NotificationBridge.keyboardDidHide(_:)),
      name: UIResponder.keyboardDidHideNotification,
      object: nil
    )
    center.addObserver(
      bridge,
      selector: #selector(NotificationBridge.willEnterForeground(_:)),
      name: UIApplication.willEnterForegroundNotification,
      object: nil
    )
    center.addObserver(
      bridge,
      selector: #selector(NotificationBridge.didBecomeActive(_:)),
      name: UIApplication.didBecomeActiveNotification,
      object: nil
    )
    center.addObserver(
      bridge,
      selector: #selector(NotificationBridge.didEnterBackground(_:)),
      name: UIApplication.didEnterBackgroundNotification,
      object: nil
    )
    center.addObserver(
      bridge,
      selector: #selector(NotificationBridge.textDidBeginEditing(_:)),
      name: UITextView.textDidBeginEditingNotification,
      object: nil
    )
    center.addObserver(
      bridge,
      selector: #selector(NotificationBridge.textDidBeginEditing(_:)),
      name: UITextField.textDidBeginEditingNotification,
      object: nil
    )
    center.addObserver(
      bridge,
      selector: #selector(NotificationBridge.textDidEndEditing(_:)),
      name: UITextView.textDidEndEditingNotification,
      object: nil
    )
    center.addObserver(
      bridge,
      selector: #selector(NotificationBridge.textDidEndEditing(_:)),
      name: UITextField.textDidEndEditingNotification,
      object: nil
    )
  }

  isolated deinit {
    deferredReconcileTask?.cancel()
    deferredReconcileTask = nil
    scrollRevealTask?.cancel()
    scrollRevealTask = nil
    NotificationCenter.default.removeObserver(bridge)
  }

  func attach(to view: KeyboardInsetAnchorView) {
    guard anchorView !== view else { return }
    // The replaced anchor keeps its observer, so that it can claim it again on entering a window.
    // Its callbacks are ignored meanwhile, as they check `anchorView === view`.
    anchorView = view
    view.observer = self
    if view.window != nil {
      handleWindowAttachmentChanged(attached: true, from: view)
      scheduleReconcileAfterWindowAttach()
    }
  }

  /// 主动收起当前窗口内活跃的可编辑输入焦点（不误伤正文只读选区），用于滚动拖拽开始时兜底收起键盘。
  func dismissKeyboard() {
    guard let window = anchorView?.window else { return }
    let hasTrackedKeyboard =
      state.isKeyboardVisible
      || state.bottomInset > KeyboardInsetState.epsilon
      || publishedVisible
      || publishedInset > 0
    guard UIResponder.dismissActiveTextInput(in: window, fallbackWindowEndEditing: hasTrackedKeyboard) else {
      return
    }
    scheduleReconcile(delayMilliseconds: 320)
  }

  /// 供滚动空闲回调调用的轻量对账：既有未归零垫高时防残余空白，也在输入框已聚焦但垫高卡在 0 时补救。
  func reconcileIfNeeded() {
    let hasInset = state.bottomInset > 0 || state.isKeyboardVisible || publishedInset > 0 || publishedVisible
    let hasActiveResponder = anchorView?.window.map(UIResponder.hasActiveTextInputFirstResponder(in:)) ?? false
    guard hasInset || hasActiveResponder else { return }
    reconcileNow()
  }

  /// 立即根据窗口挂载、模态遮挡、当前可编辑第一响应者与实时 `UIKeyboardLayoutGuide` 对账底部垫高。
  func reconcileNow() {
    guard let view = anchorView, let window = view.window else {
      let update = state.windowAttachmentChanged(attached: false)
      apply(update)
      return
    }
    ensureWindowAttached(view: view, window: window)
    syncSceneFlags(from: window)
    refreshBottomSafeAreaSink(from: view, window: window)
    let covered = Self.coveringPresentedModal(from: view) != nil
    observeModalDismissalIfNeeded(from: view)
    let hasResponder = UIResponder.hasActiveTextInputFirstResponder(in: window)
    let guideInset = additionalInset(fromGuideFrame: view.currentGuideFrame, view: view, window: window)
    let update = state.reconcile(
      guideInset: guideInset,
      hasTextInputFirstResponder: hasResponder,
      isCoveredByModal: covered,
      now: ProcessInfo.processInfo.systemUptime
    )
    apply(update)
  }

  /// 安排延迟对账；当 `retryIfStillHidden` 开启且首拍后仍未抬起时，会在转场结束后再复核一次。
  func scheduleReconcile(delayMilliseconds: Int = 180, retryIfStillHidden: Bool = false) {
    deferredReconcileTask?.cancel()
    deferredReconcileTask = Task { @MainActor [weak self] in
      if delayMilliseconds > 0 {
        try? await Task.sleep(for: .milliseconds(delayMilliseconds))
      }
      guard !Task.isCancelled, let self else { return }
      self.reconcileNow()
      guard retryIfStillHidden, !self.state.isKeyboardVisible else { return }
      try? await Task.sleep(for: .milliseconds(240))
      guard !Task.isCancelled else { return }
      self.reconcileNow()
    }
  }

  /// 系统图片/文件/相机选择器或弹窗关闭后调用，清除遮挡期残留的 guide 缓存并安排两拍兜底对账。
  func scheduleReconcileAfterModalDismiss() {
    anchorView?.invalidateReportedGuideFrame()
    reconcileNow()
    scheduleReconcile(delayMilliseconds: 150, retryIfStillHidden: true)
  }

  // MARK: Anchor Callbacks

  fileprivate func handleWindowAttachmentChanged(attached: Bool, from view: KeyboardInsetAnchorView) {
    guard anchorView === view else { return }
    if let window = view.window, attached {
      syncSceneFlags(from: window)
      refreshBottomSafeAreaSink(from: view, window: window)
    }
    let update = state.windowAttachmentChanged(attached: attached)
    apply(update)
  }

  fileprivate func scheduleReconcileAfterWindowAttach() {
    DispatchQueue.main.async { [weak self] in
      self?.reconcileNow()
    }
    scheduleReconcile(delayMilliseconds: 180, retryIfStillHidden: true)
  }

  /// 处理 `UIKeyboardLayoutGuide` 实时变化；返回 true 表示已采纳该帧，false 表示因模态遮挡或动画锁被暂缓
  /// （此时调用方不应更新去重缓存，以免遮挡/锁期解除后漏掉恢复事件）。
  fileprivate func handleGuideFrameChanged(_ guideFrame: KeyboardRect, from view: KeyboardInsetAnchorView) -> Bool {
    guard anchorView === view, let window = view.window else { return false }
    ensureWindowAttached(view: view, window: window)
    syncSceneFlags(from: window)
    refreshBottomSafeAreaSink(from: view, window: window)
    let covered = Self.coveringPresentedModal(from: view) != nil
    observeModalDismissalIfNeeded(from: view)
    if covered != state.isCoveredByModal {
      apply(state.modalCoverageChanged(covered: covered))
    }
    if covered {
      return false
    }
    let now = ProcessInfo.processInfo.systemUptime
    let inset = additionalInset(fromGuideFrame: guideFrame, view: view, window: window)
    let hasResponder = UIResponder.hasActiveTextInputFirstResponder(in: window)
    let lockedBefore = state.isNotificationLocked(at: now)
    let update = state.guideDidUpdate(
      inset: inset,
      hasTextInputFirstResponder: hasResponder,
      now: now
    )
    apply(update)
    if lockedBefore && inset > 0 && !state.isKeyboardVisible {
      // 若非零 guide 在锁定期被暂缓且仍未抬起，不写入去重缓存，锁期结束后自动复核。
      scheduleReconcile(delayMilliseconds: 150, retryIfStillHidden: true)
      return false
    }
    return true
  }

  /// Reconciles the bottom inset whenever container bounds, window size, or hardware safe area
  /// changes (such as switching between folded/unfolded screens or vertical-bar transitions).
  fileprivate func handleContainerGeometryChanged() {
    reconcileNow()
    scheduleReconcile(delayMilliseconds: 120)
  }

  // MARK: Notification Handlers

  fileprivate func handleKeyboardWillChange(_ notification: Notification) {
    guard let view = anchorView, let window = view.window else {
      apply(state.windowAttachmentChanged(attached: false), immediatePublish: true)
      return
    }
    ensureWindowAttached(view: view, window: window)
    syncSceneFlags(from: window)
    refreshBottomSafeAreaSink(from: view, window: window)
    let covered = Self.coveringPresentedModal(from: view) != nil
    if covered != state.isCoveredByModal {
      apply(state.modalCoverageChanged(covered: covered), immediatePublish: true)
    }
    observeModalDismissalIfNeeded(from: view)
    let animation = Self.animation(from: notification)
    let isLocal = (notification.userInfo?[UIResponder.keyboardIsLocalUserInfoKey] as? NSNumber)?.boolValue
    let hasResponder = UIResponder.hasActiveTextInputFirstResponder(in: window)
    let inset = additionalInset(from: notification, view: view, window: window)
    let update = state.keyboardWillChange(
      inset: inset,
      animation: animation,
      isLocal: isLocal,
      now: ProcessInfo.processInfo.systemUptime,
      hasTextInputFirstResponder: hasResponder
    )
    // 键盘通知处于主线程顶层事件循环，直接同步发布避免多余一帧延迟，让输入栏与键盘同步起飞。
    apply(update, immediatePublish: true)
    if state.isKeyboardVisible {
      scheduleScrollFocusedInputIntoView(delayMilliseconds: 120)
    } else if inset > 0 {
      // 若非零键盘通知因模态退场竞态或跨进程转场被暂缓，在转场结束后自动补账
      scheduleReconcile(delayMilliseconds: 150, retryIfStillHidden: true)
    }
  }

  fileprivate func handleKeyboardDidChange(_ notification: Notification) {
    guard let view = anchorView, let window = view.window else {
      apply(state.windowAttachmentChanged(attached: false), immediatePublish: true)
      return
    }
    ensureWindowAttached(view: view, window: window)
    syncSceneFlags(from: window)
    refreshBottomSafeAreaSink(from: view, window: window)
    let covered = Self.coveringPresentedModal(from: view) != nil
    if covered != state.isCoveredByModal {
      apply(state.modalCoverageChanged(covered: covered), immediatePublish: true)
    }
    observeModalDismissalIfNeeded(from: view)
    let isLocal = (notification.userInfo?[UIResponder.keyboardIsLocalUserInfoKey] as? NSNumber)?.boolValue
    let hasResponder = UIResponder.hasActiveTextInputFirstResponder(in: window)
    let inset = additionalInset(from: notification, view: view, window: window)
    let update = state.keyboardDidChange(
      inset: inset,
      isLocal: isLocal,
      hasTextInputFirstResponder: hasResponder
    )
    apply(update, immediatePublish: true)
    if state.isKeyboardVisible {
      scheduleScrollFocusedInputIntoView(delayMilliseconds: 40)
    } else if inset > 0 {
      scheduleReconcile(delayMilliseconds: 150, retryIfStillHidden: true)
    }
  }

  fileprivate func handleKeyboardWillHide(_ notification: Notification) {
    let animation = Self.animation(from: notification)
    let update = state.keyboardWillHide(animation: animation, now: ProcessInfo.processInfo.systemUptime)
    apply(update, immediatePublish: true)
  }

  fileprivate func handleKeyboardDidHide() {
    let update = state.keyboardDidHide()
    apply(update, immediatePublish: true)
    // 第三方输入法切换内部面板时偶发瞬态 hide 通知而键盘并未真正收起；若仍有活跃输入焦点，稍后按真实 guide 复核。
    if let window = anchorView?.window, UIResponder.hasActiveTextInputFirstResponder(in: window) {
      scheduleReconcile(delayMilliseconds: 120, retryIfStillHidden: true)
    }
  }

  fileprivate func handleSceneForeground(active: Bool) {
    let hasResponder = anchorView?.window.map(UIResponder.hasActiveTextInputFirstResponder(in:)) ?? false
    let update = state.sceneStateChanged(
      inForeground: true,
      isActive: active,
      hasTextInputFirstResponder: hasResponder
    )
    apply(update)
    scheduleReconcile(delayMilliseconds: active ? 80 : 180, retryIfStillHidden: true)
  }

  fileprivate func handleSceneBackground() {
    let hasResponder = anchorView?.window.map(UIResponder.hasActiveTextInputFirstResponder(in:)) ?? false
    let update = state.sceneStateChanged(
      inForeground: false,
      isActive: false,
      hasTextInputFirstResponder: hasResponder
    )
    apply(update)
  }

  fileprivate func handleTextDidBeginEditing(_ notification: Notification) {
    guard let view = anchorView, let window = view.window else { return }
    if let editedView = notification.object as? UIView, editedView.window !== window {
      return
    }
    ensureWindowAttached(view: view, window: window)
    observeModalDismissalIfNeeded(from: view)
    // 输入框重新获得焦点时补一次对账，避免模态刚退场期间丢失键盘通知导致输入框藏在键盘下方。
    scheduleReconcile(delayMilliseconds: 120, retryIfStillHidden: true)
    if state.isKeyboardVisible {
      scheduleScrollFocusedInputIntoView(delayMilliseconds: 80)
    }
  }

  fileprivate func handleTextDidEndEditing(_ notification: Notification) {
    guard let window = anchorView?.window else { return }
    if let editedView = notification.object as? UIView, editedView.window !== window {
      return
    }
    // Wait just past the standard 0.25s dismissal curve; if no responder remains and any stale
    // inset survived a dropped hide notification, reconciliation clears it unconditionally.
    scheduleReconcile(delayMilliseconds: 320)
  }

  // MARK: Geometry & Publishing Helpers

  /// 若当前锚点确实已在 window 内但状态机仍记录为未挂载，自动同步为已挂载。
  private func ensureWindowAttached(view: KeyboardInsetAnchorView, window: UIWindow) {
    guard anchorView === view, view.window === window, !state.isAttachedToWindow else { return }
    apply(state.windowAttachmentChanged(attached: true))
  }

  /// 若祖先控制器链上有正在转场（尤其是退场）的模态控制器，挂接其完成回调，
  /// 转场结束瞬间清除 guide 缓存并重新对账。
  private func observeModalDismissalIfNeeded(from view: UIView) {
    guard
      let coordinator = Self.presentedExternalModals(from: view)
        .compactMap(\.transitionCoordinator)
        .first
    else {
      return
    }
    let coordinatorID = ObjectIdentifier(coordinator as AnyObject)
    guard observedDismissCoordinatorID != coordinatorID else { return }
    observedDismissCoordinatorID = coordinatorID
    _ = coordinator.animate(alongsideTransition: nil) { [weak self] _ in
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        if self.observedDismissCoordinatorID == coordinatorID {
          self.observedDismissCoordinatorID = nil
        }
        self.scheduleReconcileAfterModalDismiss()
      }
    }
  }

  private func syncSceneFlags(from window: UIWindow) {
    let activation = window.windowScene?.activationState
    let inForeground = activation == nil || activation == .foregroundActive || activation == .foregroundInactive
    let isActive = activation == nil || activation == .foregroundActive
    if inForeground != state.isSceneInForeground || isActive != state.isSceneActive {
      let hasResponder = UIResponder.hasActiveTextInputFirstResponder(in: window)
      let update = state.sceneStateChanged(
        inForeground: inForeground,
        isActive: isActive,
        hasTextInputFirstResponder: hasResponder
      )
      apply(update)
    }
  }

  /// Allow floating/split keyboard detection on iPad and unfolded large-format displays (iPhone Duo),
  /// while keeping compact phones strictly docked so third-party IME frame quirks never zero out the inset.
  private static func allowsFloatingKeyboard(in window: UIWindow) -> Bool {
    OrientationLock.supportsFreeRotation(in: window)
  }

  private func additionalInset(
    from notification: Notification,
    view: KeyboardInsetAnchorView,
    window: UIWindow
  ) -> Double {
    guard let screenFrame = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
    else {
      return 0
    }
    let keyboardInWindow = window.convert(screenFrame, from: nil)
    let containerInWindow = view.convert(view.bounds, to: window)
    return KeyboardInsetState.additionalBottomInset(
      keyboardFrame: KeyboardRect(keyboardInWindow),
      containerFrame: KeyboardRect(containerInWindow),
      windowHeight: Double(window.bounds.height),
      windowBottomSafeArea: Double(window.safeAreaInsets.bottom),
      allowsFloatingKeyboard: Self.allowsFloatingKeyboard(in: window)
    )
  }

  private func additionalInset(
    fromGuideFrame guideFrame: KeyboardRect,
    view: KeyboardInsetAnchorView,
    window: UIWindow
  ) -> Double {
    let containerInWindow = view.convert(view.bounds, to: window)
    return KeyboardInsetState.additionalBottomInset(
      guideFrame: guideFrame,
      containerFrame: KeyboardRect(containerInWindow),
      windowHeight: Double(window.bounds.height),
      windowBottomSafeArea: Double(window.safeAreaInsets.bottom),
      allowsFloatingKeyboard: Self.allowsFloatingKeyboard(in: window)
    )
  }

  private func apply(_ update: KeyboardInsetUpdate, immediatePublish: Bool = false) {
    guard
      update.changed || abs(Double(publishedInset) - update.bottomInset) >= KeyboardInsetState.epsilon
        || publishedVisible != update.isVisible
    else {
      return
    }
    if immediatePublish {
      publishState(animation: update.animation)
    } else {
      schedulePublish(animation: update.animation)
    }
  }

  /// 延迟检查当前处于编辑态的内嵌输入框是否被键盘或底部输入栏遮挡，若是则自动将所在滚动容器滚出遮挡区。
  private func scheduleScrollFocusedInputIntoView(delayMilliseconds: Int = 80) {
    scrollRevealTask?.cancel()
    scrollRevealTask = Task { @MainActor [weak self] in
      if delayMilliseconds > 0 {
        try? await Task.sleep(for: .milliseconds(delayMilliseconds))
      }
      guard !Task.isCancelled, let self else { return }
      self.scrollFocusedInputAboveKeyboardIfNeeded()
    }
  }

  private func scrollFocusedInputAboveKeyboardIfNeeded() {
    guard state.isKeyboardVisible, state.bottomInset > 0,
      let anchor = anchorView, let window = anchor.window,
      Self.coveringPresentedModal(from: anchor) == nil,
      let inputView = UIResponder.activeTextInputView(in: window)
    else {
      return
    }
    // 查找包裹该输入框的外层竖向可滚动容器（跳过 UITextView 自身与非滚动容器，底部固定输入栏天然不命中）
    var ancestor = inputView.superview
    var enclosingScrollView: UIScrollView?
    while let current = ancestor {
      if let scrollView = current as? UIScrollView,
        !(scrollView is UITextView),
        scrollView.isScrollEnabled,
        scrollView.bounds.height > 120
      {
        let visibleHeight =
          scrollView.bounds.height - scrollView.adjustedContentInset.top - scrollView.adjustedContentInset.bottom
        if scrollView.contentSize.height > visibleHeight + 1 {
          enclosingScrollView = scrollView
          break
        }
      }
      ancestor = current.superview
    }
    guard let scrollView = enclosingScrollView,
      !scrollView.isTracking, !scrollView.isDragging, !scrollView.isDecelerating
    else {
      return
    }
    let inputFrame = inputView.convert(inputView.bounds, to: window)
    let scrollFrame = scrollView.convert(scrollView.bounds, to: window)
    let keyboardTopY = window.bounds.height - window.safeAreaInsets.bottom - CGFloat(state.bottomInset)
    let scrollVisibleBottomY = scrollFrame.maxY - scrollView.adjustedContentInset.bottom
    let safeBottomY = min(keyboardTopY, scrollVisibleBottomY) - 16
    let safeTopY = scrollFrame.minY + scrollView.adjustedContentInset.top + 12
    guard safeBottomY > safeTopY, inputFrame.maxY > safeBottomY else { return }

    let maxUp = max(0, inputFrame.minY - safeTopY)
    let delta = min(inputFrame.maxY - safeBottomY, maxUp)
    guard delta > 2 else { return }

    let minOffsetY = -scrollView.adjustedContentInset.top
    let maxOffsetY = max(
      minOffsetY,
      scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom
    )
    let targetY = min(max(scrollView.contentOffset.y + delta, minOffsetY), maxOffsetY)
    guard abs(targetY - scrollView.contentOffset.y) > 2 else { return }
    scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: targetY), animated: true)
  }

  /// 根据当前容器与窗口硬件底部安全区的实际重叠高度，计算键盘收起态的温和下沉量。
  /// 仅在视图尺寸有效且变化超过阈值时异步发布，防止在 UIKit 布局回调中同步修改 `@Observable` 属性，
  /// 且不覆写已在排队中的键盘动画参数。
  private func refreshBottomSafeAreaSink(from view: KeyboardInsetAnchorView, window: UIWindow) {
    guard view.bounds.height > 0, view.bounds.width > 0 else { return }
    let containerInWindow = view.convert(view.bounds, to: window)
    let effectiveSafe = KeyboardInsetState.effectiveBottomSafeArea(
      containerFrame: KeyboardRect(containerInWindow),
      windowHeight: Double(window.bounds.height),
      windowBottomSafeArea: Double(window.safeAreaInsets.bottom)
    )
    let nextSink = CGFloat(KeyboardInsetState.closedBottomBarSink(effectiveBottomSafeArea: effectiveSafe))
    guard abs(nextSink - targetBottomSink) > 0.25 || (nextSink == 0 && targetBottomSink != 0) else { return }
    targetBottomSink = nextSink
    if !hasPendingPublish {
      schedulePublish(animation: .immediate)
    }
  }

  /// Defers `@Observable` writes out of UIKit layout and window-transition passes to prevent
  /// re-entrant SwiftUI AttributeGraph updates while coalescing burst notifications in the same turn.
  private func schedulePublish(animation: KeyboardInsetAnimation) {
    pendingPublishAnimation = animation
    guard !hasPendingPublish else { return }
    hasPendingPublish = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.hasPendingPublish = false
      let requested = self.pendingPublishAnimation
      self.pendingPublishAnimation = .immediate
      self.publishState(animation: requested)
    }
  }

  private func publishState(animation: KeyboardInsetAnimation) {
    let targetInset = CGFloat(state.bottomInset)
    let targetVisible = state.isKeyboardVisible
    let nextBottomSink = targetBottomSink
    let insetDiffers = abs(publishedInset - targetInset) > 0.25 || (targetInset == 0 && publishedInset != 0)
    let visibleDiffers = publishedVisible != targetVisible
    let sinkDiffers =
      abs(publishedBottomSink - nextBottomSink) > 0.25 || (nextBottomSink == 0 && publishedBottomSink != 0)
    guard insetDiffers || visibleDiffers || sinkDiffers else { return }

    publishedInset = targetInset
    publishedVisible = targetVisible
    publishedBottomSink = nextBottomSink

    // 底部安全区下沉量属于静态几何适配，始终无动画同步写入，避免与键盘动画耦合。
    if sinkDiffers {
      var transaction = Transaction()
      transaction.disablesAnimations = true
      withTransaction(transaction) {
        bottomSafeAreaSink = nextBottomSink
      }
    }

    guard insetDiffers || visibleDiffers else { return }

    // 仅在对应字段实际变化时写入可观察属性，避免交互拖拽键盘高度时重复唤醒仅订阅 isVisible 的视图。
    if let swiftUIAnimation = Self.swiftUIAnimation(for: animation) {
      withAnimation(swiftUIAnimation) {
        if insetDiffers { bottomInset = targetInset }
        if visibleDiffers { isVisible = targetVisible }
      }
    } else {
      var transaction = Transaction()
      transaction.disablesAnimations = true
      withTransaction(transaction) {
        if insetDiffers { bottomInset = targetInset }
        if visibleDiffers { isVisible = targetVisible }
      }
    }
  }

  private static func animation(from notification: Notification) -> KeyboardInsetAnimation {
    let info = notification.userInfo
    let duration = (info?[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue ?? 0.25
    let curve = (info?[UIResponder.keyboardAnimationCurveUserInfoKey] as? NSNumber)?.intValue ?? 7
    return KeyboardInsetAnimation(duration: duration, curveRawValue: curve)
  }

  private static func swiftUIAnimation(for animation: KeyboardInsetAnimation) -> Animation? {
    guard animation.isAnimated else { return nil }
    if UIAccessibility.isReduceMotionEnabled {
      return .easeOut(duration: min(animation.duration, 0.15))
    }
    switch animation.curveRawValue {
    case UIView.AnimationCurve.easeInOut.rawValue:
      return .easeInOut(duration: animation.duration)
    case UIView.AnimationCurve.easeIn.rawValue:
      return .easeIn(duration: animation.duration)
    case UIView.AnimationCurve.easeOut.rawValue:
      return .easeOut(duration: animation.duration)
    case UIView.AnimationCurve.linear.rawValue:
      return .linear(duration: animation.duration)
    default:
      // UIKit 私有曲线 7 为系统软件键盘原生临界阻尼弹簧，比手写三阶贝塞尔更快跟手、无拖尾。
      return .interpolatingSpring(mass: 3, stiffness: 1000, damping: 500, initialVelocity: 0)
    }
  }

  /// 查找当前视图祖先控制器链上所有覆盖在外的模态控制器（包含正在退场中的实例）。
  private static func presentedExternalModals(from view: UIView) -> [UIViewController] {
    var ancestors: [UIViewController] = []
    var current: UIResponder? = view.next
    while let responder = current {
      if let controller = responder as? UIViewController {
        ancestors.append(controller)
      }
      current = responder.next
    }
    var modals: [UIViewController] = []
    for controller in ancestors {
      if let presented = controller.presentedViewController,
        !ancestors.contains(where: { $0 === presented }),
        !modals.contains(where: { $0 === presented })
      {
        modals.append(presented)
      }
    }
    return modals
  }

  /// 返回当前仍在有效遮挡底层的模态控制器；正在退场（`isBeingDismissed`）的模态不视为遮挡，
  /// 避免相册/文件/相机选择器关闭过渡期间拦截底层输入框的键盘弹出通知。
  private static func coveringPresentedModal(from view: UIView) -> UIViewController? {
    presentedExternalModals(from: view).first { !$0.isBeingDismissed }
  }

  /// Selector-based `NotificationCenter` receiver isolated on `MainActor` to avoid non-Sendable
  /// `Notification` captures across Swift 6 concurrency domains.
  private final class NotificationBridge: NSObject {
    weak var owner: KeyboardInsetObserver?

    @objc func keyboardWillShow(_ notification: Notification) {
      owner?.handleKeyboardWillChange(notification)
    }

    @objc func keyboardDidShow(_ notification: Notification) {
      owner?.handleKeyboardDidChange(notification)
    }

    @objc func keyboardWillChangeFrame(_ notification: Notification) {
      owner?.handleKeyboardWillChange(notification)
    }

    @objc func keyboardDidChangeFrame(_ notification: Notification) {
      owner?.handleKeyboardDidChange(notification)
    }

    @objc func keyboardWillHide(_ notification: Notification) {
      owner?.handleKeyboardWillHide(notification)
    }

    @objc func keyboardDidHide(_ notification: Notification) {
      owner?.handleKeyboardDidHide()
    }

    @objc func willEnterForeground(_ notification: Notification) {
      owner?.handleSceneForeground(active: false)
    }

    @objc func didBecomeActive(_ notification: Notification) {
      owner?.handleSceneForeground(active: true)
    }

    @objc func didEnterBackground(_ notification: Notification) {
      owner?.handleSceneBackground()
    }

    @objc func textDidBeginEditing(_ notification: Notification) {
      owner?.handleTextDidBeginEditing(notification)
    }

    @objc func textDidEndEditing(_ notification: Notification) {
      owner?.handleTextDidEndEditing(notification)
    }
  }
}

/// Invisible full-bleed background probe that connects a SwiftUI screen to `KeyboardInsetObserver`
/// for window attachment, modal coverage, and live `UIKeyboardLayoutGuide` tracking.
struct KeyboardInsetAnchor: UIViewRepresentable {
  let observer: KeyboardInsetObserver

  func makeUIView(context: Context) -> KeyboardInsetAnchorView {
    let view = KeyboardInsetAnchorView()
    observer.attach(to: view)
    return view
  }

  func updateUIView(_ view: KeyboardInsetAnchorView, context: Context) {
    observer.attach(to: view)
  }
}

final class KeyboardInsetAnchorView: UIView {
  weak var observer: KeyboardInsetObserver?
  private let guideSpacer = UIView()
  private var lastReportedGuideFrame: KeyboardRect?
  private var lastBoundsSize: CGSize = .zero
  private var lastWindowSize: CGSize = .zero
  private var lastWindowSafeAreaBottom: CGFloat = -1

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = .clear
    isUserInteractionEnabled = false
    isAccessibilityElement = false
    accessibilityElementsHidden = true

    keyboardLayoutGuide.followsUndockedKeyboard = false
    keyboardLayoutGuide.usesBottomSafeArea = false

    guideSpacer.backgroundColor = .clear
    guideSpacer.isUserInteractionEnabled = false
    guideSpacer.translatesAutoresizingMaskIntoConstraints = false
    addSubview(guideSpacer)
    NSLayoutConstraint.activate([
      guideSpacer.leadingAnchor.constraint(equalTo: leadingAnchor),
      guideSpacer.widthAnchor.constraint(equalToConstant: 1),
      guideSpacer.topAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor),
      guideSpacer.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
  }

  required init?(coder: NSCoder) { nil }

  /// Container-local layout frame of `keyboardLayoutGuide`, or an empty rect when detached.
  var currentGuideFrame: KeyboardRect {
    guard window != nil, bounds.height > 0, bounds.width > 0 else {
      return KeyboardRect(x: 0, y: 0, width: 0, height: 0)
    }
    return KeyboardRect(keyboardLayoutGuide.layoutFrame)
  }

  override func willMove(toWindow newWindow: UIWindow?) {
    super.willMove(toWindow: newWindow)
    if newWindow == nil {
      resetTrackedGeometry()
      observer?.handleWindowAttachmentChanged(attached: false, from: self)
    }
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    let attached = window != nil
    // SwiftUI can make a second anchor and still update the first before it drops it, as when a
    // link rebuilds the navigation stack. The one that is in a window is the one to follow.
    if attached { observer?.attach(to: self) }
    observer?.handleWindowAttachmentChanged(attached: attached, from: self)
    if attached {
      resetTrackedGeometry()
      observer?.scheduleReconcileAfterWindowAttach()
    }
  }

  /// 清除已上报的 guide 缓存，确保模态退场或重新对账后下一次布局变化必能重新上报。
  func invalidateReportedGuideFrame() {
    lastReportedGuideFrame = nil
  }

  override func safeAreaInsetsDidChange() {
    super.safeAreaInsetsDidChange()
    checkGeometryChanges(reportGuideDelta: false)
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    checkGeometryChanges(reportGuideDelta: true)
  }

  private func resetTrackedGeometry() {
    lastReportedGuideFrame = nil
    lastBoundsSize = .zero
    lastWindowSize = .zero
    lastWindowSafeAreaBottom = -1
  }

  private func checkGeometryChanges(reportGuideDelta: Bool) {
    guard let window, bounds.height > 0, bounds.width > 0 else { return }
    let windowSize = window.bounds.size
    let windowBottomSafeArea = window.safeAreaInsets.bottom
    let geometryChanged =
      abs(bounds.width - lastBoundsSize.width) > 0.5
      || abs(bounds.height - lastBoundsSize.height) > 0.5
      || abs(windowSize.width - lastWindowSize.width) > 0.5
      || abs(windowSize.height - lastWindowSize.height) > 0.5
      || abs(windowBottomSafeArea - lastWindowSafeAreaBottom) > 0.5

    if geometryChanged {
      lastBoundsSize = bounds.size
      lastWindowSize = windowSize
      lastWindowSafeAreaBottom = windowBottomSafeArea
      lastReportedGuideFrame = nil
      observer?.handleContainerGeometryChanged()
      return
    }

    guard reportGuideDelta else { return }
    let guideFrame = currentGuideFrame
    if Self.guideFrameChanged(lastReportedGuideFrame, guideFrame) {
      if observer?.handleGuideFrameChanged(guideFrame, from: self) == true {
        lastReportedGuideFrame = guideFrame
      }
    }
  }

  private static func guideFrameChanged(_ previous: KeyboardRect?, _ next: KeyboardRect) -> Bool {
    guard let previous else { return true }
    if previous.isEmpty && next.isEmpty { return false }
    if previous.isEmpty != next.isEmpty { return true }
    return abs(previous.x - next.x) > 0.5
      || abs(previous.y - next.y) > 0.5
      || abs(previous.width - next.width) > 0.5
      || abs(previous.height - next.height) > 0.5
  }
}

/// Reserves tracked keyboard height at the bottom of a `.safeAreaInset(edge: .bottom)` stack.
/// Kept as a dedicated child view so interactive keyboard frames never force parent screens to
/// re-evaluate their body.
struct KeyboardInsetSpacer: View {
  let observer: KeyboardInsetObserver
  /// 键盘收起态外层向安全区下沉的距离（pt）；键盘抬起时由本占位视图自动补回，保证贴齐键盘顶边。
  var bottomSink: CGFloat = 0
  var fill: Color = Palette.app

  var body: some View {
    let height = CGFloat(
      KeyboardInsetState.effectiveSpacerHeight(
        keyboardInset: Double(observer.bottomInset),
        isKeyboardVisible: observer.isVisible,
        bottomSink: Double(bottomSink)
      )
    )
    Color.clear
      .frame(height: height)
      .background {
        // 仅在键盘实际抬起且需要独立背板时铺色，避免键盘收起（height == 0）时在底部安全区上沿
        // 覆盖一层纯色矩形、硬切上方液态玻璃托盘向下扩散的阴影。
        if height > 0, fill != .clear {
          fill.ignoresSafeArea(edges: .bottom)
        }
      }
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }
}

/// 包裹底部 `.safeAreaInset(edge: .bottom)` 的输入/操作栏与 `KeyboardInsetSpacer`，将顶部渐隐遮罩与
/// 底部背板统一绘制在最底层，保证悬浮液态玻璃托盘及其阴影始终位于背景之上，不被键盘占位视图
/// 在托盘底边硬切出纯色横线。
///
/// 键盘收起时借助 `observer.bottomSafeAreaSink` 向硬件底部安全区温和下沉（全面屏 iPhone 约下沉 16pt，
/// 距屏底约 20pt），避免托盘与 Home 指示条之间留白过大；键盘高度与显隐变化仍隔离在叶节点
/// `KeyboardInsetSpacer` 中，交互拖拽键盘时不会触发宿主页面或输入区重算 `body`。
struct KeyboardSafeBottomBar<Content: View>: View {
  let observer: KeyboardInsetObserver
  var fill: Color? = Palette.app
  var topFadeOverhang: CGFloat = 24
  var topFadeHeight: CGFloat = 48
  @ViewBuilder let content: () -> Content

  init(
    observer: KeyboardInsetObserver,
    fill: Color? = Palette.app,
    topFadeOverhang: CGFloat = 24,
    topFadeHeight: CGFloat = 48,
    @ViewBuilder content: @escaping () -> Content
  ) {
    self.observer = observer
    self.fill = fill
    self.topFadeOverhang = topFadeOverhang
    self.topFadeHeight = topFadeHeight
    self.content = content
  }

  var body: some View {
    let bottomSink = observer.bottomSafeAreaSink
    VStack(spacing: 0) {
      content()
      KeyboardInsetSpacer(observer: observer, bottomSink: bottomSink, fill: .clear)
    }
    .background {
      if let fill {
        VStack(spacing: 0) {
          LinearGradient(
            stops: [
              .init(color: fill.opacity(0), location: 0),
              .init(color: fill, location: 0.92),
              .init(color: fill, location: 1),
            ],
            startPoint: .top,
            endPoint: .bottom
          )
          .frame(height: topFadeHeight)
          fill
        }
        .padding(.top, -topFadeOverhang)
        .ignoresSafeArea(edges: .bottom)
        .allowsHitTesting(false)
      }
    }
    .padding(.bottom, -bottomSink)
  }
}

/// Adds tracked keyboard bottom inset to bottom overlays (such as toasts or failure popovers)
/// without subscribing the owning screen's body when those overlays are not visible.
struct KeyboardBottomPadding: ViewModifier {
  let observer: KeyboardInsetObserver
  let base: CGFloat

  func body(content: Content) -> some View {
    let bottomSink = observer.bottomSafeAreaSink
    let spacerHeight = CGFloat(
      KeyboardInsetState.effectiveSpacerHeight(
        keyboardInset: Double(observer.bottomInset),
        isKeyboardVisible: observer.isVisible,
        bottomSink: Double(bottomSink)
      )
    )
    content.padding(.bottom, max(8, base + spacerHeight - bottomSink))
  }
}

/// Lets a list over `.safeAreaInset(edge: .bottom)` take its new inset at once as the keyboard goes.
///
/// Animating it, SwiftUI draws the list cut short at the inset, then gives it its full height a frame
/// before the inset is back: a thread at its end drops by the composer's height and comes back.
/// The composer still moves with the keyboard.
struct KeyboardDismissUnanimated: ViewModifier {
  let observer: KeyboardInsetObserver

  func body(content: Content) -> some View {
    content.transaction(value: observer.isVisible) { transaction in
      if !observer.isVisible { transaction.animation = nil }
    }
  }
}

/// Invokes `onShow` once whenever the tracked keyboard transitions from hidden to visible, without
/// subscribing the enclosing screen body to frame-by-frame inset updates.
struct KeyboardShowFollow: View {
  let observer: KeyboardInsetObserver
  let onShow: () -> Void

  var body: some View {
    Color.clear
      .frame(width: 0, height: 0)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
      .onChange(of: observer.isVisible) { wasVisible, isVisible in
        if !wasVisible && isVisible { onShow() }
      }
  }
}

private extension KeyboardRect {
  init(_ rect: CGRect) {
    self.init(
      x: Double(rect.origin.x),
      y: Double(rect.origin.y),
      width: Double(rect.size.width),
      height: Double(rect.size.height)
    )
  }
}

extension View {
  /// Scrolls the field being typed in back above a keyboard that changed height, for a container
  /// that only resizes for the keyboard: its scroll views are not told, so nothing else does.
  func revealsFocusedInputOnKeyboardChange() -> some View {
    onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidChangeFrameNotification)) { _ in
      // The next turn, once the container has its new height.
      DispatchQueue.main.async { revealFocusedInput() }
    }
  }
}

private func revealFocusedInput() {
  let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
  guard
    let window = scenes.first(where: { $0.activationState == .foregroundActive })?.keyWindow,
    let input = UIResponder.activeTextInputView(in: window)
  else { return }
  var ancestor = input.superview
  while let current = ancestor {
    if let scrollView = current as? UIScrollView, !(scrollView is UITextView), scrollView.isScrollEnabled {
      let target = caretRect(of: input, in: scrollView) ?? input.convert(input.bounds, to: scrollView)
      scrollView.scrollRectToVisible(target.insetBy(dx: 0, dy: -12), animated: true)
      return
    }
    ancestor = current.superview
  }
}

/// Where the typing happens, in `view`'s coordinates: the end of the selection, since a field that
/// grew taller than the room above the keyboard cannot all be shown. Nil when the input has no
/// usable caret.
private func caretRect(of input: UIView, in view: UIView) -> CGRect? {
  guard let text = input as? UITextInput, let end = text.selectedTextRange?.end else { return nil }
  let caret = text.caretRect(for: end)
  let usable = !caret.isInfinite && caret.minX.isFinite && caret.minY.isFinite && caret.height.isFinite
  guard usable, caret.height > 0 else { return nil }
  return (text.textInputView ?? input).convert(caret, to: view)
}

private enum FirstResponderProbe {
  static weak var current: UIResponder?
}

private extension UIResponder {
  /// 判断指定响应者是否归属于当前 `window`（非视图/控制器响应者视为可继续校验）。
  private static func belongsToWindow(_ responder: UIResponder, window: UIWindow) -> Bool {
    if let view = responder as? UIView {
      return view.window === window
    }
    if let controller = responder as? UIViewController {
      return controller.viewIfLoaded?.window === window
    }
    return true
  }

  /// 判断指定响应者是否为当前 `window` 内可编辑的文本输入控件（排除只读可选中 `UITextView`）。
  private static func isEditableTextInput(_ responder: UIResponder, in window: UIWindow) -> Bool {
    guard belongsToWindow(responder, window: window) else { return false }

    // Read-only selectable UITextView overlays (such as reply text selection) become first
    // responder for the edit menu without showing a keyboard.
    if let textView = responder as? UITextView {
      return textView.isEditable
    }
    if responder is UITextField || responder is UISearchBar {
      return true
    }
    return responder is UIKeyInput
  }

  /// 在当前 `window` 视图树中递归查找真实处于第一响应者状态的视图，作为 `sendAction` 在
  /// `keyWindow` 被系统菜单、通知横幅或第三方输入法临时借走时的兜底探针。
  private static func findFirstResponderView(in root: UIView) -> UIView? {
    guard !root.isHidden, root.alpha > 0.01 else { return nil }
    if root.isFirstResponder {
      return root
    }
    for subview in root.subviews {
      if let found = findFirstResponderView(in: subview) {
        return found
      }
    }
    return nil
  }

  /// 返回当前 `window` 中活跃的可编辑文本输入视图（若有），用于焦点校验与自动滚出键盘上方。
  static func activeTextInputView(in window: UIWindow) -> UIView? {
    FirstResponderProbe.current = nil
    UIApplication.shared.sendAction(
      #selector(UIResponder.kettu_reportFirstResponder(_:)),
      to: nil,
      from: nil,
      for: nil
    )
    let probed = FirstResponderProbe.current
    FirstResponderProbe.current = nil
    if let probed, isEditableTextInput(probed, in: window) {
      if let view = probed as? UIView {
        return view
      }
      if let controller = probed as? UIViewController {
        return controller.viewIfLoaded
      }
    }
    guard let fallback = findFirstResponderView(in: window), isEditableTextInput(fallback, in: window) else {
      return nil
    }
    return fallback
  }

  /// 若当前窗口内存在可编辑文本输入第一响应者，则立即释放其焦点并返回 `true`（不误伤只读选区）。
  /// 仅当响应者链未命中当前窗口且已观测到停靠键盘时，才回退遍历视图树或调用 `window.endEditing(false)`，
  /// 兼顾第三方输入法临时借走 `keyWindow` 与无键盘日常滚动的零遍历开销。
  @discardableResult
  static func dismissActiveTextInput(in window: UIWindow, fallbackWindowEndEditing: Bool) -> Bool {
    FirstResponderProbe.current = nil
    UIApplication.shared.sendAction(
      #selector(UIResponder.kettu_reportFirstResponder(_:)),
      to: nil,
      from: nil,
      for: nil
    )
    let probed = FirstResponderProbe.current
    FirstResponderProbe.current = nil
    if let probed, belongsToWindow(probed, window: window) {
      guard isEditableTextInput(probed, in: window) else { return false }
      if !probed.resignFirstResponder() {
        window.endEditing(false)
      }
      return true
    }
    guard fallbackWindowEndEditing else { return false }
    if let fallback = findFirstResponderView(in: window) {
      guard isEditableTextInput(fallback, in: window) else { return false }
      if !fallback.resignFirstResponder() {
        window.endEditing(false)
      }
      return true
    }
    window.endEditing(false)
    return true
  }

  /// Returns true when the current first responder inside `window` is an editable text input that
  /// can legitimately host a software or hardware keyboard.
  static func hasActiveTextInputFirstResponder(in window: UIWindow) -> Bool {
    FirstResponderProbe.current = nil
    UIApplication.shared.sendAction(
      #selector(UIResponder.kettu_reportFirstResponder(_:)),
      to: nil,
      from: nil,
      for: nil
    )
    let probed = FirstResponderProbe.current
    FirstResponderProbe.current = nil
    if let probed, isEditableTextInput(probed, in: window) {
      return true
    }
    guard let fallback = findFirstResponderView(in: window) else { return false }
    return isEditableTextInput(fallback, in: window)
  }

  @objc private func kettu_reportFirstResponder(_ sender: Any?) {
    FirstResponderProbe.current = self
  }
}
