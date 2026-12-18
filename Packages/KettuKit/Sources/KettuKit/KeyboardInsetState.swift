import Foundation

/// Platform-independent rectangle in window coordinates used for keyboard overlap math.
public struct KeyboardRect: Equatable, Sendable {
  public var x: Double
  public var y: Double
  public var width: Double
  public var height: Double

  public init(x: Double, y: Double, width: Double, height: Double) {
    self.x = x
    self.y = y
    self.width = width
    self.height = height
  }

  public var minX: Double { x }
  public var maxX: Double { x + width }
  public var minY: Double { y }
  public var maxY: Double { y + height }

  public var isFinite: Bool {
    x.isFinite && y.isFinite && width.isFinite && height.isFinite
  }

  public var isEmpty: Bool {
    width <= 0 || height <= 0
  }
}

/// Animation parameters extracted from a UIKit keyboard notification.
public struct KeyboardInsetAnimation: Equatable, Sendable {
  public var duration: Double
  public var curveRawValue: Int

  public static let immediate = KeyboardInsetAnimation(duration: 0, curveRawValue: 0)

  public init(duration: Double, curveRawValue: Int) {
    self.duration = duration.isFinite ? max(0, duration) : 0
    self.curveRawValue = curveRawValue
  }

  public var isAnimated: Bool {
    duration > 0.001
  }
}

/// Output emitted by `KeyboardInsetState` after handling a keyboard or lifecycle event.
public struct KeyboardInsetUpdate: Equatable, Sendable {
  /// Additional bottom inset in points above the container's hardware bottom safe area.
  public var bottomInset: Double
  /// Whether a docked keyboard currently occupies space over the bottom of the container.
  public var isVisible: Bool
  /// Animation parameters to use when publishing this state to SwiftUI.
  public var animation: KeyboardInsetAnimation
  /// True when either `bottomInset` or `isVisible` changed meaningfully.
  public var changed: Bool

  public init(
    bottomInset: Double,
    isVisible: Bool,
    animation: KeyboardInsetAnimation,
    changed: Bool
  ) {
    self.bottomInset = bottomInset
    self.isVisible = isVisible
    self.animation = animation
    self.changed = changed
  }
}

/// Deterministic state machine and geometry calculator that tracks bottom keyboard overlap for
/// screens hosting a bottom composer inset.
///
/// SwiftUI's implicit keyboard safe-area avoidance on `List` + `.safeAreaInset(edge: .bottom)`
/// can remain stuck at a stale keyboard height after interactive scroll dismissal, rapid
/// streaming relayouts, background/foreground transitions, or modal/navigation changes. This
/// state machine fuses UIKit keyboard notifications, live `UIKeyboardLayoutGuide` readings,
/// window/scene lifecycle, modal coverage, and active text-input responder checks so the
/// bottom inset always tracks the real keyboard and strictly resets to zero whenever no
/// keyboard is active.
public struct KeyboardInsetState: Equatable, Sendable {
  /// Sub-point differences below this threshold are treated as equal (or zero near the floor).
  public static let epsilon: Double = 0.5
  /// Vertical margin below the window's bottom edge within which a keyboard is considered docked.
  public static let floatingTolerance: Double = 12.0
  /// Extra cushion appended to a notification's duration while suppressing stale guide reads.
  public static let transitionLockPadding: Double = 0.05

  /// iPhone 等不支持浮动键盘的设备上允许的底部贴合误差（覆盖 Home 指示条与第三方输入法工具栏微差，同时仍拒绝半空悬浮过渡帧）。
  public static let phoneDockTolerance: Double = 44.0

  /// Current additional bottom inset in points above the hardware bottom safe area.
  public private(set) var bottomInset: Double = 0
  /// Whether a docked keyboard is currently considered visible over the container.
  public private(set) var isKeyboardVisible: Bool = false
  /// Whether the tracked view is currently attached to a window.
  public private(set) var isAttachedToWindow: Bool = false
  /// Whether the hosting scene is in the foreground (`.foregroundActive` or `.foregroundInactive`).
  public private(set) var isSceneInForeground: Bool = true
  /// Whether the hosting scene is actively receiving user input (`.foregroundActive`).
  public private(set) var isSceneActive: Bool = true
  /// Whether a modal view controller is currently presented above the tracked view's hierarchy.
  public private(set) var isCoveredByModal: Bool = false
  /// Monotonic deadline (in seconds) during which a notification animation owns the target inset.
  public private(set) var notificationLockUntil: Double?

  public init() {}

  // MARK: Geometry Helpers

  /// 键盘收起时底部悬浮输入托盘基准槽位距屏幕底边的目标距离（pt）。
  /// 叠加 `ComposerTray` 自身 2pt 底距后总底距为 20pt，在带 Home Indicator 的全面屏 iPhone（安全区 34pt、
  /// Home 条顶边约 13pt）上可温和下沉 16pt，既消除过大空白又与 Home 条保持约 7pt 清晰间隙。
  public static let closedBottomBarTargetInset: Double = 18.0

  /// 计算底部悬浮栏在键盘收起时应向容器有效硬件底部安全区下沉的距离（pt）。
  /// 无 Home 指示条设备或未触碰屏底的 iPad 居中弹窗（`effectiveBottomSafeArea <= targetClosedBottom`）返回 `0`。
  public static func closedBottomBarSink(
    effectiveBottomSafeArea: Double,
    targetClosedBottom: Double = closedBottomBarTargetInset
  ) -> Double {
    guard effectiveBottomSafeArea.isFinite, targetClosedBottom.isFinite,
      effectiveBottomSafeArea > targetClosedBottom
    else {
      return 0
    }
    return effectiveBottomSafeArea - targetClosedBottom
  }

  /// 计算 `KeyboardInsetSpacer` 在当前键盘状态下的实际占位高度（pt）。
  /// 键盘收起时返回 `0`，让容器通过负底部内边距自然下沉 `bottomSink`；
  /// 键盘弹出或交互拖拽时补回 `bottomSink`，保证输入托盘始终精确贴在键盘顶边上方且不被遮挡。
  public static func effectiveSpacerHeight(
    keyboardInset: Double,
    isKeyboardVisible: Bool,
    bottomSink: Double
  ) -> Double {
    let inset = keyboardInset.isFinite ? max(0, keyboardInset) : 0
    let sink = bottomSink.isFinite ? max(0, bottomSink) : 0
    guard isKeyboardVisible || inset > epsilon else { return 0 }
    return inset + sink
  }

  /// Computes how much of the window's hardware bottom safe area overlaps the bottom of
  /// `containerFrame`. Using window geometry avoids reading any stale keyboard safe area
  /// cached on an ancestor hosting controller.
  public static func effectiveBottomSafeArea(
    containerFrame: KeyboardRect,
    windowHeight: Double,
    windowBottomSafeArea: Double
  ) -> Double {
    guard containerFrame.isFinite, windowHeight.isFinite, windowBottomSafeArea.isFinite,
      windowHeight > 0, windowBottomSafeArea > 0
    else {
      return 0
    }
    let safeLine = windowHeight - windowBottomSafeArea
    let penetrated = containerFrame.maxY - safeLine
    return min(windowBottomSafeArea, max(0, penetrated))
  }

  /// Computes the additional bottom inset (above hardware bottom safe area) required so a bottom
  /// composer sits cleanly on top of a docked keyboard. Returns `0` for off-screen, non-overlapping,
  /// split-window, or floating/undocked keyboards.
  public static func additionalBottomInset(
    keyboardFrame: KeyboardRect,
    containerFrame: KeyboardRect,
    windowHeight: Double,
    windowBottomSafeArea: Double,
    allowsFloatingKeyboard: Bool = true
  ) -> Double {
    guard keyboardFrame.isFinite, containerFrame.isFinite, windowHeight.isFinite,
      windowHeight > 0, !keyboardFrame.isEmpty, !containerFrame.isEmpty
    else {
      return 0
    }
    // Off-screen vertically (dismissed below the window or above it).
    if keyboardFrame.minY >= windowHeight - epsilon || keyboardFrame.maxY <= epsilon {
      return 0
    }
    // Keyboard belongs to another horizontal window (e.g. iPad Stage Manager / Split View).
    if keyboardFrame.maxX <= containerFrame.minX + epsilon
      || keyboardFrame.minX >= containerFrame.maxX - epsilon
    {
      return 0
    }
    // iPad 上拒绝浮动/分离键盘；iPhone 上无浮动键盘，放宽底部贴合容差以避免误杀第三方输入法。
    let dockTolerance = allowsFloatingKeyboard ? floatingTolerance : max(floatingTolerance, phoneDockTolerance)
    if keyboardFrame.maxY < windowHeight - dockTolerance {
      return 0
    }
    let rawOverlap = min(containerFrame.height, max(0, containerFrame.maxY - keyboardFrame.minY))
    guard rawOverlap > epsilon else { return 0 }
    let safeBottom = effectiveBottomSafeArea(
      containerFrame: containerFrame,
      windowHeight: windowHeight,
      windowBottomSafeArea: windowBottomSafeArea
    )
    return normalize(rawOverlap - safeBottom)
  }

  /// Converts a raw bottom overlap height measured from `UIKeyboardLayoutGuide` (with
  /// `usesBottomSafeArea = false`) into the additional inset above hardware bottom safe area.
  public static func additionalBottomInset(
    guideOverlapHeight: Double,
    containerFrame: KeyboardRect,
    windowHeight: Double,
    windowBottomSafeArea: Double
  ) -> Double {
    guard guideOverlapHeight.isFinite, guideOverlapHeight > epsilon,
      containerFrame.isFinite, !containerFrame.isEmpty
    else {
      return 0
    }
    let clampedOverlap = min(containerFrame.height, guideOverlapHeight)
    let safeBottom = effectiveBottomSafeArea(
      containerFrame: containerFrame,
      windowHeight: windowHeight,
      windowBottomSafeArea: windowBottomSafeArea
    )
    return normalize(clampedOverlap - safeBottom)
  }

  /// Converts a container-local `UIKeyboardLayoutGuide.layoutFrame` into the additional bottom
  /// inset above the hardware bottom safe area, rejecting detached, floating, horizontally
  /// disjoint, or off-screen guide frames that can transiently appear during display transitions.
  public static func additionalBottomInset(
    guideFrame: KeyboardRect,
    containerFrame: KeyboardRect,
    windowHeight: Double,
    windowBottomSafeArea: Double,
    allowsFloatingKeyboard: Bool = true
  ) -> Double {
    guard guideFrame.isFinite, !guideFrame.isEmpty,
      containerFrame.isFinite, !containerFrame.isEmpty,
      guideFrame.height > epsilon
    else {
      return 0
    }
    // Off-screen vertically relative to the container.
    if guideFrame.minY >= containerFrame.height - epsilon || guideFrame.maxY <= epsilon {
      return 0
    }
    // Horizontally disjoint from the container.
    if guideFrame.maxX <= epsilon || guideFrame.minX >= containerFrame.width - epsilon {
      return 0
    }
    // 拒绝半空悬浮或分离态的过渡 guide；iPhone 无浮动键盘，使用略宽的底部容差防止误归零。
    let dockTolerance = allowsFloatingKeyboard ? floatingTolerance : max(floatingTolerance, phoneDockTolerance)
    if guideFrame.maxY < containerFrame.height - dockTolerance {
      return 0
    }
    let rawOverlap = min(containerFrame.height, max(0, containerFrame.height - guideFrame.minY))
    return additionalBottomInset(
      guideOverlapHeight: rawOverlap,
      containerFrame: containerFrame,
      windowHeight: windowHeight,
      windowBottomSafeArea: windowBottomSafeArea
    )
  }

  /// Normalizes non-finite, negative, or sub-threshold heights strictly to `0`.
  public static func normalize(_ inset: Double) -> Double {
    guard inset.isFinite, inset >= epsilon else { return 0 }
    return inset
  }

  // MARK: Keyboard Notifications

  /// 当前是否正处于键盘通知动画锁定期内。
  public func isNotificationLocked(at now: Double) -> Bool {
    notificationLockUntil.map { now < $0 } ?? false
  }

  /// Handles `UIResponder.keyboardWillShowNotification` and `keyboardWillChangeFrameNotification`.
  @discardableResult
  public mutating func keyboardWillChange(
    inset rawInset: Double,
    animation: KeyboardInsetAnimation,
    isLocal: Bool?,
    now: Double,
    hasTextInputFirstResponder: Bool = false
  ) -> KeyboardInsetUpdate {
    let inset = Self.normalize(rawInset)

    // A zero-height frame update is always an authoritative dismissal regardless of scene state.
    if inset == 0 {
      return applyHidden(animation: animation, now: now)
    }

    // Never lift a detached, backgrounded, or modal-covered screen.
    if !isAttachedToWindow || !isSceneInForeground || isCoveredByModal {
      return resetImmediately()
    }

    // 仅在窗口内没有活跃文本焦点时，才忽略非激活过渡期到达的外部键盘通知，避免跨进程选择器或第三方输入法误丢高度。
    if isLocal == false && !isSceneActive && !hasTextInputFirstResponder {
      return noChange()
    }

    if animation.isAnimated {
      notificationLockUntil = now + animation.duration + Self.transitionLockPadding
    } else {
      notificationLockUntil = nil
    }

    return commit(inset: inset, visible: true, animation: animation)
  }

  /// Handles `UIResponder.keyboardDidShowNotification` and `keyboardDidChangeFrameNotification`.
  @discardableResult
  public mutating func keyboardDidChange(
    inset rawInset: Double,
    isLocal: Bool?,
    hasTextInputFirstResponder: Bool = false
  ) -> KeyboardInsetUpdate {
    notificationLockUntil = nil
    let inset = Self.normalize(rawInset)

    if inset == 0 || !isAttachedToWindow || !isSceneInForeground || isCoveredByModal {
      return commit(inset: 0, visible: false, animation: .immediate)
    }
    if isLocal == false && !isSceneActive && !hasTextInputFirstResponder {
      return noChange()
    }
    return commit(inset: inset, visible: true, animation: .immediate)
  }

  /// Handles `UIResponder.keyboardWillHideNotification`.
  @discardableResult
  public mutating func keyboardWillHide(
    animation: KeyboardInsetAnimation,
    now: Double
  ) -> KeyboardInsetUpdate {
    applyHidden(animation: animation, now: now)
  }

  /// Handles `UIResponder.keyboardDidHideNotification`.
  @discardableResult
  public mutating func keyboardDidHide() -> KeyboardInsetUpdate {
    notificationLockUntil = nil
    return commit(inset: 0, visible: false, animation: .immediate)
  }

  // MARK: Live Guide & Lifecycle Events

  /// Handles live layout readings from `UIKeyboardLayoutGuide` (such as frame-by-frame
  /// interactive scroll dismissal).
  @discardableResult
  public mutating func guideDidUpdate(
    inset rawInset: Double,
    hasTextInputFirstResponder: Bool,
    now: Double
  ) -> KeyboardInsetUpdate {
    if !isAttachedToWindow || !isSceneInForeground || isCoveredByModal {
      return resetImmediately()
    }

    let inset = Self.normalize(rawInset)
    let locked = notificationLockUntil.map { now < $0 } ?? false

    if locked {
      // 隐藏动画锁期内，若窗口内已经恢复活跃文本焦点且实时 guide 明确非零（如切输入法或弹窗关闭瞬间恢复），
      // 必须立刻打破旧隐藏锁抬起输入框；若确实无活跃焦点则继续拦截残留 guide，防止收起后留白。
      if !isKeyboardVisible {
        if inset > 0 && hasTextInputFirstResponder {
          notificationLockUntil = nil
          return commit(inset: inset, visible: true, animation: .immediate)
        }
        return noChange()
      }
      // If the keyboard already dropped and no responder remains, clear immediately.
      if inset == 0 && !hasTextInputFirstResponder {
        notificationLockUntil = nil
        return commit(inset: 0, visible: false, animation: .immediate)
      }
      return noChange()
    }

    notificationLockUntil = nil

    if inset == 0 {
      return commit(inset: 0, visible: false, animation: .immediate)
    }

    // Refuse ghost non-zero guide heights once the keyboard has been dismissed and no editable
    // responder is active in this window.
    guard isKeyboardVisible || hasTextInputFirstResponder else {
      return noChange()
    }

    return commit(inset: inset, visible: true, animation: .immediate)
  }

  /// Records the tracked view entering or leaving a `UIWindow` (e.g. navigation push/pop).
  @discardableResult
  public mutating func windowAttachmentChanged(attached: Bool) -> KeyboardInsetUpdate {
    isAttachedToWindow = attached
    if !attached {
      notificationLockUntil = nil
      return commit(inset: 0, visible: false, animation: .immediate)
    }
    return noChange()
  }

  /// Records app/scene foreground and activation transitions.
  @discardableResult
  public mutating func sceneStateChanged(
    inForeground: Bool,
    isActive: Bool,
    hasTextInputFirstResponder: Bool
  ) -> KeyboardInsetUpdate {
    isSceneInForeground = inForeground
    isSceneActive = inForeground && isActive
    if !inForeground || !hasTextInputFirstResponder {
      notificationLockUntil = nil
      return commit(inset: 0, visible: false, animation: .immediate)
    }
    return noChange()
  }

  /// Records whether a modal sheet or full-screen cover is currently presented above this screen.
  @discardableResult
  public mutating func modalCoverageChanged(covered: Bool) -> KeyboardInsetUpdate {
    isCoveredByModal = covered
    if covered {
      notificationLockUntil = nil
      return commit(inset: 0, visible: false, animation: .immediate)
    }
    return noChange()
  }

  /// Authoritative reconciliation run after foregrounding, returning to a window, finishing text
  /// editing, or settling scroll gestures. Guarantees any stale non-zero inset is cleared when no
  /// editable first responder remains.
  @discardableResult
  public mutating func reconcile(
    guideInset rawGuideInset: Double,
    hasTextInputFirstResponder: Bool,
    isCoveredByModal covered: Bool,
    now: Double
  ) -> KeyboardInsetUpdate {
    isCoveredByModal = covered
    if !isAttachedToWindow || !isSceneInForeground || covered || !hasTextInputFirstResponder {
      notificationLockUntil = nil
      return commit(inset: 0, visible: false, animation: .immediate)
    }

    // 仅当当前处于有效键盘展示/高度调整动画的锁定期内，才暂缓用过渡期 guide 覆盖目标高度；
    // 若当前底部垫高仍为 0（例如模态选择器刚关闭、此前隐藏动画锁尚未过期），则立即按实时 guide 抬起输入框，
    // 避免输入框隐藏在输入法下方。
    if isKeyboardVisible, let lockUntil = notificationLockUntil, now < lockUntil {
      return noChange()
    }

    notificationLockUntil = nil
    let guideInset = Self.normalize(rawGuideInset)
    return commit(inset: guideInset, visible: guideInset > 0, animation: .immediate)
  }

  // MARK: Internal Helpers

  private mutating func applyHidden(
    animation: KeyboardInsetAnimation,
    now: Double
  ) -> KeyboardInsetUpdate {
    if animation.isAnimated {
      notificationLockUntil = now + animation.duration + Self.transitionLockPadding
    } else {
      notificationLockUntil = nil
    }
    return commit(inset: 0, visible: false, animation: animation)
  }

  private mutating func resetImmediately() -> KeyboardInsetUpdate {
    notificationLockUntil = nil
    return commit(inset: 0, visible: false, animation: .immediate)
  }

  private mutating func commit(
    inset: Double,
    visible: Bool,
    animation: KeyboardInsetAnimation
  ) -> KeyboardInsetUpdate {
    let normalized = visible ? Self.normalize(inset) : 0
    let normalizedVisible = normalized > 0
    let insetChanged = abs(bottomInset - normalized) >= Self.epsilon || (normalized == 0 && bottomInset != 0)
    let visibilityChanged = isKeyboardVisible != normalizedVisible
    bottomInset = normalized
    isKeyboardVisible = normalizedVisible
    return KeyboardInsetUpdate(
      bottomInset: bottomInset,
      isVisible: isKeyboardVisible,
      animation: animation,
      changed: insetChanged || visibilityChanged
    )
  }

  private func noChange() -> KeyboardInsetUpdate {
    KeyboardInsetUpdate(
      bottomInset: bottomInset,
      isVisible: isKeyboardVisible,
      animation: .immediate,
      changed: false
    )
  }
}
