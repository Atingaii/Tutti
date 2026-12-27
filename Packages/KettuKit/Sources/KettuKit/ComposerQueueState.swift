import Foundation
import Observation

extension QueuedPrompt {
  /// True while this item is a local optimistic placeholder awaiting the host's `itemId`.
  public var isOptimisticPending: Bool {
    PendingQueuedPrompt.isOptimistic(id: id)
  }

  /// 判断该队列条目是否为可立即发送（Send now / steer）的消息。
  /// 尚未拿到主机 `itemId` 的本地乐观占位、子会话完成回报（`from.ended`）、Kettu 内部提醒（`kettu`）、
  /// 卡片审批回复（`approval`）与空内容条目均排除在外。
  public var isSendable: Bool {
    if isOptimisticPending { return false }
    if from?.ended != nil { return false }
    if kettu == true || approval == true { return false }
    return !content.isEmpty
  }
}

extension Sequence where Element == QueuedPrompt {
  /// 返回队列中第一条可立即发送的消息；若队列为空或全为不可发送条目则返回 nil。
  public var firstSendable: QueuedPrompt? {
    first(where: \.isSendable)
  }
}

/// Resolved single-line preview for a queued prompt: comment summary first, then
/// whitespace-collapsed plain text, then an attachment count fallback.
public enum QueuedPromptSnippet: Equatable, Sendable {
  case text(String)
  case comments(Int)
  case attachments(Int)
  case empty
}

extension QueuedPrompt {
  /// Number of non-text attachment or reference blocks in the sanitized message content.
  public var attachmentCount: Int {
    content.displayContent.reduce(into: 0) { count, part in
      if case .ref = part { count += 1 }
    }
  }

  /// Collapses newlines and runs of whitespace into single spaces and trims both ends.
  public static func collapseSingleLine(_ raw: String) -> String {
    raw
      .components(separatedBy: .whitespacesAndNewlines)
      .filter { !$0.isEmpty }
      .joined(separator: " ")
  }

  /// Single-line snippet used by both the collapsed queue preview bar and expanded queue rows.
  public var previewSnippet: QueuedPromptSnippet {
    if let comments {
      let summary = Self.collapseSingleLine(comments.text)
      if !summary.isEmpty { return .text(summary) }
      if comments.count > 0 { return .comments(comments.count) }
    }
    let collapsed = Self.collapseSingleLine(SessionMentions.visibleText(content.plainText))
    if !collapsed.isEmpty { return .text(collapsed) }
    let count = attachmentCount
    if count > 0 { return .attachments(count) }
    return .empty
  }
}

/// Responsive vertical bounds for the expanded composer queue list so long queues remain
/// scrollable without crowding the composer or colliding with the navigation bar when the
/// keyboard is open.
public enum ComposerQueueLayout {
  public static let defaultUnfocusedMaxHeight: Double = 240
  public static let defaultFocusedMaxHeight: Double = 156
  public static let unfocusedCap: Double = 280
  public static let focusedCap: Double = 180
  public static let minListHeight: Double = 96
  public static let compactFloorHeight: Double = 64
  public static let topChromeReserve: Double = 120
  public static let headerChromeReserve: Double = 56

  /// Computes the maximum height of the expanded queue scroll area from the stable global top Y
  /// coordinate of `ComposerTray` (which does not shift when the queue above it expands or
  /// collapses) and whether the composer text field currently holds keyboard focus.
  public static func expandedListMaxHeight(composerTopY: Double, keyboardFocused: Bool) -> Double {
    guard composerTopY.isFinite, composerTopY > 0 else {
      return keyboardFocused ? defaultFocusedMaxHeight : defaultUnfocusedMaxHeight
    }
    let available = max(0, composerTopY - topChromeReserve - headerChromeReserve)
    if available <= minListHeight {
      return max(compactFloorHeight, available).rounded()
    }
    let ratio = keyboardFocused ? 0.58 : 0.48
    let cap = keyboardFocused ? focusedCap : unfocusedCap
    return min(cap, max(minListHeight, available * ratio)).rounded()
  }
}

/// Continuous geometry for a single card in the desktop-aligned periscope queue stack.
public struct ComposerQueueCardPlacement: Equatable, Sendable {
  /// Vertical translation relative to the resting front card (negative moves upward).
  public var offsetY: Double
  /// Visual depth from the front card (0 at the front, growing toward the back).
  public var depth: Double
  /// Horizontal inset applied to both leading and trailing edges to create stacked perspective.
  public var horizontalInset: Double
  /// Rendered card height (interpolated between the tucked front tab and an open card row).
  public var height: Double
  /// Bottom padding that centers card contents above either the composer tray or the card in front.
  public var bottomPadding: Double
  /// Top corner radius in points.
  public var topCornerRadius: Double
  /// Bottom corner radius in points (0 when tucked behind the composer, rounded once fanned open).
  public var bottomCornerRadius: Double
  /// Opacity applied to text and inner controls based on depth.
  public var contentOpacity: Double
  /// Overall card opacity (fades out once scrolled past the composer or past the top peek cap).
  public var cardOpacity: Double
  /// Layering order so cards closer to the front always draw above cards behind them.
  public var zIndex: Double
  /// Whether the card is sufficiently visible to accept taps and inline actions.
  public var isInteractive: Bool
  /// Whether the card should be mounted in the view hierarchy.
  public var isVisible: Bool

  public init(
    offsetY: Double,
    depth: Double,
    horizontalInset: Double,
    height: Double,
    bottomPadding: Double,
    topCornerRadius: Double,
    bottomCornerRadius: Double,
    contentOpacity: Double,
    cardOpacity: Double,
    zIndex: Double,
    isInteractive: Bool,
    isVisible: Bool
  ) {
    self.offsetY = offsetY
    self.depth = depth
    self.horizontalInset = horizontalInset
    self.height = height
    self.bottomPadding = bottomPadding
    self.topCornerRadius = topCornerRadius
    self.bottomCornerRadius = bottomCornerRadius
    self.contentOpacity = contentOpacity
    self.cardOpacity = cardOpacity
    self.zIndex = zIndex
    self.isInteractive = isInteractive
    self.isVisible = isVisible
  }
}

/// Geometry and gesture math for the desktop-aligned periscope queue stack above `ComposerTray`.
///
/// Mirrors the desktop `QueueStack` model adapted for iOS touch ergonomics:
/// - A single queued item never collapses and exposes inline actions directly at its natural height.
/// - Multiple items fold into stacked peek cards (up to two 6pt edges peeking above the front card).
/// - Expanding fans cards upward with touch-friendly 44pt step spacing; queues exceeding visible
///   capacity fold extra cards into up to three top peek edges and scroll like a periscope.
public enum ComposerQueueStackLayout {
  /// Distance the front card tucks behind `ComposerTray` (`zIndex(1)`).
  public static let tuckHeight: Double = 24
  /// Exposed height of the front card above the composer tray.
  public static let tabVisibleHeight: Double = 42
  /// Total height of the front tab including the portion tucked behind the composer tray.
  public static let tabHeight: Double = tabVisibleHeight + tuckHeight
  /// Full height of an expanded card row.
  public static let rowHeight: Double = 50
  /// Vertical step between adjacent expanded cards (44pt touch target with 6pt overlap).
  public static let rowStep: Double = 44
  /// Exposed vertical peek edge for folded or overflow cards.
  public static let peekStep: Double = 6
  /// Per-layer horizontal inset while folded.
  public static let foldedInsetStep: Double = 8
  /// Per-layer horizontal inset while fanned open.
  public static let openInsetStep: Double = 7
  /// Outer horizontal margin keeping the tucked card inside the straight top span of `ComposerTray`.
  public static let horizontalMargin: Double = 22
  /// Maximum peek edges shown above the front card while folded.
  public static let maxFoldedPeeks: Int = 2
  /// Maximum peek edges shown above the visible window while expanded.
  public static let maxOverflowPeeks: Int = 3
  /// Height of the compact floating bar (count/range, Paused/Resume, Collapse) above expanded cards.
  public static let topBarHeight: Double = 28
  /// Spacing between the top peek edge and the floating control bar.
  public static let topBarSpacing: Double = 6
  /// Drag travel in points required to advance the periscope by one card.
  public static let dragTravelPerRow: Double = 44
  /// Maximum overscroll in rows allowed past either end during a rubber-banded drag.
  public static let maxOverscroll: Double = 0.3
  /// Minimum and maximum number of expanded cards visible simultaneously.
  public static let minVisibleCards: Int = 2
  public static let focusedVisibleCards: Int = 3
  public static let unfocusedVisibleCards: Int = 4

  private static let depthContentOpacities: [Double] = [1.0, 0.82, 0.64, 0.52]

  private static func clamp(_ value: Double, _ lo: Double, _ hi: Double) -> Double {
    GeometrySafety.clamped(value, min: lo, max: hi)
  }

  private static func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double {
    a + (b - a) * t
  }

  /// Number of full cards shown simultaneously when the stack is fanned open.
  public static func visibleCapacity(composerTopY: Double, keyboardFocused: Bool) -> Int {
    let preferred = keyboardFocused ? focusedVisibleCards : unfocusedVisibleCards
    guard composerTopY.isFinite, composerTopY > 0 else {
      return preferred
    }
    let available = max(0, composerTopY - ComposerQueueLayout.topChromeReserve)
    // Allow the stack to occupy up to 75% of the viewport above the composer when focused so
    // portrait iPhones comfortably show 3 cards while landscape/cramped layouts step down to 2.
    let budget = available * (keyboardFocused ? 0.78 : 0.65)
    let fixedChrome =
      tabVisibleHeight + Double(maxOverflowPeeks) * peekStep + topBarHeight + topBarSpacing
    let usableForSteps = max(0, budget - fixedChrome)
    let fitSteps = GeometrySafety.safeInt(usableForSteps / rowStep, rounding: .down, in: 0...preferred) + 1
    return max(minVisibleCards, min(preferred, fitSteps))
  }

  /// Safely resolves the front card index for a continuous scroll offset.
  public static func frontIndex(scrollOffset: Double, count: Int) -> Int {
    guard count > 0 else { return 0 }
    return GeometrySafety.safeInt(scrollOffset, in: 0...(count - 1))
  }

  /// Maximum scroll offset (in rows) for a queue of `count` items within `capacity`.
  public static func maxOffset(count: Int, capacity: Int) -> Double {
    Double(max(0, count - max(1, capacity)))
  }

  /// Clamps a scroll offset to the valid range for the current queue size.
  public static func clampedOffset(_ offset: Double, count: Int, capacity: Int) -> Double {
    guard offset.isFinite else { return 0 }
    return clamp(offset, 0, maxOffset(count: count, capacity: capacity))
  }

  /// Applies gentle rubber-band resistance when dragging beyond either end of the stack.
  public static func rubberBandOffset(raw: Double, maxOffset: Double) -> Double {
    let safeMax = GeometrySafety.nonNegativeFinite(maxOffset)
    guard raw.isFinite else { return 0 }
    if raw < 0 {
      return clamp(raw * 0.3, -maxOverscroll, 0)
    }
    if raw > safeMax {
      return clamp(safeMax + (raw - safeMax) * 0.3, safeMax, safeMax + maxOverscroll)
    }
    return raw
  }

  /// Snaps a continuous drag offset to the nearest whole card index, incorporating flick velocity.
  public static func snappedOffset(
    current: Double,
    predictedDeltaRows: Double = 0,
    count: Int,
    capacity: Int
  ) -> Double {
    let upper = maxOffset(count: count, capacity: capacity)
    guard upper > 0 else { return 0 }
    let safeCurrent = GeometrySafety.finite(current)
    let safeDelta = GeometrySafety.finite(predictedDeltaRows)
    let projected = safeCurrent + clamp(safeDelta, -1.0, 1.0)
    return clamp(projected.rounded(), 0, upper)
  }

  /// Vertical rise (in points) that stacked cards extend above the front card's exposed height.
  public static func rise(count: Int, open: Bool, capacity: Int) -> Double {
    guard count > 1 else { return 0 }
    if !open {
      return Double(min(count - 1, maxFoldedPeeks)) * peekStep
    }
    let shown = min(count, max(minVisibleCards, capacity))
    let foldedAbove = min(max(0, count - shown), maxOverflowPeeks)
    return Double(shown - 1) * rowStep + Double(foldedAbove) * peekStep
  }

  /// Whether the floating top control bar should be shown above the cards.
  public static func showsTopBar(count: Int, open: Bool, paused: Bool) -> Bool {
    guard count > 0 else { return false }
    if count > 1 && open { return true }
    return paused
  }

  /// Exact visible height occupied by the queue stack above `ComposerTray` (excluding `tuckHeight`).
  public static func totalVisibleHeight(
    count: Int,
    open: Bool,
    paused: Bool,
    capacity: Int
  ) -> Double {
    guard count > 0 else { return 0 }
    let effectiveOpen = count > 1 && open
    let stackRise = rise(count: count, open: effectiveOpen, capacity: capacity)
    let barReserve =
      showsTopBar(count: count, open: effectiveOpen, paused: paused)
      ? topBarHeight + topBarSpacing
      : 0
    return tabVisibleHeight + stackRise + barReserve
  }

  /// Computes continuous layout geometry for the card at `index` in a queue of `count` items.
  public static func placement(
    for index: Int,
    count: Int,
    open: Bool,
    offset: Double,
    capacity: Int,
    tucked: Bool = true
  ) -> ComposerQueueCardPlacement {
    let effectiveOpen = count > 1 && open
    let baseHeight = tucked ? tabHeight : tabVisibleHeight
    let baseBottomPad = tucked ? tuckHeight : 0
    let baseBottomRadius: Double = tucked ? 0 : 15

    if !effectiveOpen {
      let k = min(index, maxFoldedPeeks)
      let visible = index <= maxFoldedPeeks
      return ComposerQueueCardPlacement(
        offsetY: -Double(k) * peekStep,
        depth: Double(k),
        horizontalInset: Double(k) * foldedInsetStep,
        height: baseHeight,
        bottomPadding: baseBottomPad,
        topCornerRadius: 16,
        bottomCornerRadius: baseBottomRadius,
        contentOpacity: index == 0 ? 1 : 0,
        cardOpacity: visible ? 1 : 0,
        zIndex: Double(50 - index),
        isInteractive: index == 0,
        isVisible: visible
      )
    }

    let safeCapacity = max(minVisibleCards, capacity)
    let safeOffset = GeometrySafety.finite(offset)
    let pos = Double(index) - safeOffset
    let zIndex = 100.0 - (pos * 10.0).rounded()
    let last = Double(safeCapacity - 1)

    let offsetY: Double
    let depth: Double
    let inset: Double
    let shape: Double
    let contentOpacity: Double
    let cardOpacity: Double

    if pos < 0 {
      // Scrolled past the front: slides down behind the composer tray.
      let d = -pos
      offsetY = d * rowStep
      depth = 0
      inset = 0
      shape = 0
      contentOpacity = clamp(1 - d * 1.4, 0, 1)
      cardOpacity = clamp(1 - d, 0, 1)
    } else if pos <= last {
      let lo = GeometrySafety.safeInt(pos, rounding: .down, in: 0...(safeCapacity - 1))
      let hi = min(lo + 1, safeCapacity - 1)
      let loFade = depthContentOpacities[min(lo, depthContentOpacities.count - 1)]
      let hiFade = depthContentOpacities[min(hi, depthContentOpacities.count - 1)]
      offsetY = -pos * rowStep
      depth = pos
      inset = pos * openInsetStep
      shape = min(pos, 1)
      contentOpacity = lerp(loFade, hiFade, pos - Double(lo))
      cardOpacity = 1
    } else {
      // Above the visible window: folds into top peek edges (up to maxOverflowPeeks).
      let d = pos - last
      let clampedPeek = min(d, Double(maxOverflowPeeks))
      let tailFade = depthContentOpacities[min(safeCapacity - 1, depthContentOpacities.count - 1)]
      offsetY = -last * rowStep - clampedPeek * peekStep
      depth = last + clampedPeek
      inset = (last + clampedPeek) * openInsetStep
      shape = 1
      contentOpacity = tailFade * clamp(1 - d, 0, 1)
      cardOpacity = clamp(Double(maxOverflowPeeks) - d, 0, 1)
    }

    return ComposerQueueCardPlacement(
      offsetY: offsetY,
      depth: depth,
      horizontalInset: inset,
      height: lerp(baseHeight, rowHeight, shape),
      bottomPadding: lerp(baseBottomPad, rowHeight - rowStep, shape),
      topCornerRadius: lerp(16, 13, shape),
      bottomCornerRadius: lerp(baseBottomRadius, 13, shape),
      contentOpacity: contentOpacity,
      cardOpacity: cardOpacity,
      zIndex: zIndex,
      isInteractive: contentOpacity > 0.3 && cardOpacity > 0.3,
      isVisible: cardOpacity > 0.01
    )
  }
}

/// 决定会话输入框右侧主按钮与独立停止按钮状态的输入上下文。
public struct ComposerControlsInput: Equatable, Sendable {
  /// 当前会话运行状态。
  public var status: SessionStatus
  /// 当前会话消息队列（队首在前）。
  public var queue: [QueuedPrompt]
  /// 消息队列是否处于暂停状态（如停止、失败或重启后等待恢复）。
  public var queuePaused: Bool
  /// 当前会话是否处于后台任务空闲等待态（底层 prompt 未关但主回复已暂停）。
  public var waitingBackground: Bool
  /// 输入框是否包含草稿内容（非空白文本、附件或批注评论，包含仍在上传中的附件）。
  public var hasDraftContent: Bool
  /// 当前草稿是否满足发送条件（包含附件上传完成与连接/暂存条件）。
  public var canSendDraft: Bool
  /// 当前是否存在等待权限审批且可用文字拒绝的请求。
  public var hasWaitingPermission: Bool
  /// 是否已选择待随下一条消息生效的智能体切换。
  public var isSwitchingAgent: Bool
  /// 主机当前是否已连接。
  public var isConnected: Bool
  /// 当前展示的会话线程是否为实时在线状态（非缓存快照）。
  public var isLiveThread: Bool
  /// 当前是否已有“立即发送队列消息”请求在途，用于防止重复点击。
  public var isSendingQueuedNow: Bool
  /// Device-local preference for sending while a turn is running (queue vs send now / steer).
  public var runningSendMode: RunningSendMode
  /// Whether the session's active agent supports steering messages into a running turn.
  public var supportsSteering: Bool

  public init(
    status: SessionStatus,
    waitingBackground: Bool = false,
    queue: [QueuedPrompt] = [],
    queuePaused: Bool = false,
    hasDraftContent: Bool = false,
    canSendDraft: Bool = false,
    hasWaitingPermission: Bool = false,
    isSwitchingAgent: Bool = false,
    isConnected: Bool = true,
    isLiveThread: Bool = true,
    isSendingQueuedNow: Bool = false,
    runningSendMode: RunningSendMode = .queue,
    supportsSteering: Bool = false
  ) {
    self.status = status
    self.waitingBackground = waitingBackground
    self.queue = queue
    self.queuePaused = queuePaused
    self.hasDraftContent = hasDraftContent
    self.canSendDraft = canSendDraft
    self.hasWaitingPermission = hasWaitingPermission
    self.isSwitchingAgent = isSwitchingAgent
    self.isConnected = isConnected
    self.isLiveThread = isLiveThread
    self.isSendingQueuedNow = isSendingQueuedNow
    self.runningSendMode = runningSendMode
    self.supportsSteering = supportsSteering
  }
}

/// 会话输入框右侧操作区（主按钮 + 独立停止按钮）的解析结果。
public struct ComposerControlsState: Equatable, Sendable {
  /// 主按钮对应的交互形态。
  public enum PrimaryAction: Equatable, Sendable {
    /// 拒绝当前等待中的权限请求并发送草稿（长按可改为排队）。
    case denyAndSend
    /// Running-turn draft send that queues by default (hold for Send now).
    case queueDraft
    /// Running-turn draft send that steers into the active turn by default (hold to queue).
    case steerDraft
    /// 运行中且输入框为空、队列存在可发送消息：主按钮显示发送，点击复用“立即发送”逻辑发送该队首消息。
    case sendQueuedHead(itemId: String)
    /// 运行中且无可发送草稿或可发送队首消息：主按钮显示停止。
    case stop
    /// 非运行态发送草稿（`enabled` 为 false 时呈现禁用态）。
    case sendDraft(enabled: Bool)
  }

  /// 右下角主按钮的动作形态。
  public var primary: PrimaryAction
  /// 主按钮当前是否允许交互（例如在途发送队首或无内容时为 false）。
  public var primaryEnabled: Bool
  /// 是否在主按钮旁显示独立的停止按钮（确保运行中主按钮切为发送时仍有一键停止入口）。
  public var showsSeparateStop: Bool
  /// 独立停止按钮是否允许交互（仅主机在线连接时可点）。
  public var stopEnabled: Bool

  public init(
    primary: PrimaryAction,
    primaryEnabled: Bool,
    showsSeparateStop: Bool,
    stopEnabled: Bool
  ) {
    self.primary = primary
    self.primaryEnabled = primaryEnabled
    self.showsSeparateStop = showsSeparateStop
    self.stopEnabled = stopEnabled
  }

  /// 根据当前会话与输入框状态，解析主按钮与独立停止按钮的展示与可用状态。
  public static func resolve(_ input: ComposerControlsInput) -> ComposerControlsState {
    let waitingBackground = input.status == .running && input.waitingBackground
    let running = (input.status == .running && !waitingBackground) || input.status == .awaitingPermission

    // 1. 存在待审批权限请求且草稿可发送：主按钮用于“拒绝并发送”，运行中保留独立停止按钮。
    if input.hasWaitingPermission, input.canSendDraft {
      return ComposerControlsState(
        primary: .denyAndSend,
        primaryEnabled: true,
        showsSeparateStop: running,
        stopEnabled: running && input.isConnected
      )
    }

    // 2. Running with a sendable draft: steer or queue according to preference and agent capability,
    // while keeping the separate Stop button reachable.
    if running, input.canSendDraft {
      let effectiveMode = input.runningSendMode.effectiveMode(supportsSteering: input.supportsSteering)
      return ComposerControlsState(
        primary: effectiveMode == .steer ? .steerDraft : .queueDraft,
        primaryEnabled: true,
        showsSeparateStop: true,
        stopEnabled: input.isConnected
      )
    }

    // 3. 活跃运行中、输入框为空、队列未暂停且存在可发送队首消息：
    // 主按钮显示发送并复用“立即发送”发送队首；在途期间禁用防连点，独立停止按钮始终可达。
    if input.status == .running,
      !waitingBackground,
      !input.hasWaitingPermission,
      !input.hasDraftContent,
      !input.queuePaused,
      !input.isSwitchingAgent,
      input.isConnected,
      input.isLiveThread,
      let head = input.queue.firstSendable
    {
      return ComposerControlsState(
        primary: .sendQueuedHead(itemId: head.id),
        primaryEnabled: !input.isSendingQueuedNow,
        showsSeparateStop: true,
        stopEnabled: input.isConnected
      )
    }

    // 4. 其余运行中场景（空队列、仅含不可发送条目、队列已暂停、等待审批、附件上传中、未连接等）：
    // 主按钮本身即停止按钮，不重复渲染第二个停止按钮。
    if running {
      return ComposerControlsState(
        primary: .stop,
        primaryEnabled: input.isConnected,
        showsSeparateStop: false,
        stopEnabled: input.isConnected
      )
    }

    // 5. 非运行态：常规发送按钮。
    return ComposerControlsState(
      primary: .sendDraft(enabled: input.canSendDraft),
      primaryEnabled: input.canSendDraft,
      showsSeparateStop: false,
      stopEnabled: false
    )
  }
}

/// 协调单会话内队列消息的“立即发送（`sessions.sendNow`）”请求：
/// - 保证同一会话同一时刻仅允许一个 `sessions.sendNow` 请求在途，拦截双击或并发点击；
/// - 失败时不删除或篡改队列内容，将错误交给调用方展示并释放锁定以便重试。
@Observable
@MainActor
public final class QueueSendNowCoordinator {
  /// 当前在途发送的队列条目 ID；无在途请求时为 nil。
  public private(set) var inFlightItemId: String?

  public init() {}

  /// 当前是否已有队列立即发送请求在途。
  public var isSending: Bool { inFlightItemId != nil }

  /// 同步抢占在途锁并启动异步 `sessions.sendNow` 请求；若已有请求在途则返回 nil。
  /// 供按钮点击入口调用，确保同一事件循环内的连续点击立即被拦截且按钮同步进入禁用态。
  @discardableResult
  public func startSendNow(
    sessionId: String,
    itemId: String,
    using client: HostClient,
    onError: @escaping @MainActor (any Error) -> Void
  ) -> Task<Void, Never>? {
    guard inFlightItemId == nil else { return nil }
    inFlightItemId = itemId
    return Task { @MainActor [weak self] in
      defer {
        if self?.inFlightItemId == itemId { self?.inFlightItemId = nil }
      }
      do {
        try await client.sendNow(sessionId, itemId: itemId)
      } catch {
        onError(error)
      }
    }
  }

  /// 在无在途请求时发送指定 `itemId` 的 `sessions.sendNow` 请求。
  /// - Returns: 实际发起了请求返回 `true`；已有在途请求被忽略返回 `false`。
  @discardableResult
  public func sendNow(
    sessionId: String,
    itemId: String,
    using client: HostClient
  ) async throws -> Bool {
    guard inFlightItemId == nil else { return false }
    inFlightItemId = itemId
    defer {
      if inFlightItemId == itemId { inFlightItemId = nil }
    }
    try await client.sendNow(sessionId, itemId: itemId)
    return true
  }

  /// 查找队列中第一条可发送条目，并在无在途请求时发起 `sessions.sendNow`。
  /// - Returns: 实际发送的条目 ID；若无满足条件的可发送条目或已有请求在途则返回 `nil`。
  @discardableResult
  public func sendFirstSendable(
    sessionId: String,
    in queue: [QueuedPrompt],
    using client: HostClient
  ) async throws -> String? {
    guard inFlightItemId == nil, let first = queue.firstSendable else { return nil }
    inFlightItemId = first.id
    defer {
      if inFlightItemId == first.id { inFlightItemId = nil }
    }
    try await client.sendNow(sessionId, itemId: first.id)
    return first.id
  }
}
