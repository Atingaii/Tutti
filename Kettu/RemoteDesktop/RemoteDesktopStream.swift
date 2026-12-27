import AVFoundation
import KettuKit
import Observation
import UIKit

/// Quick keyboard macros offered in the Remote Desktop floating toolbar.
enum RemoteDesktopMacro: String, CaseIterable, Identifiable {
  case copy
  case paste
  case undo
  case switchApp

  var id: String { rawValue }
}

/// Manages one live Remote Desktop session for a paired desktop host:
/// - Connects primarily over the encrypted binary Data Lane (`rd/control` + `rd/video`) using
///   direct LAN/VPN, self-hosted relay, or automatic WebRTC P2P (`kettu-data`), strictly blocking
///   all official relays (fail-closed, zero fallback).
/// - Falls back to legacy RPC ONLY on non-official routes (LAN direct / self-hosted relay) when
///   talking to older hosts lacking `"data-lane"`.
/// - Sends immediate monotonic receive-acks (`video.ack` with `recvAtUs` and full packet `bytes`),
///   deferring only when decoder queue backlog exceeds 2 frames, plus async `decodeMs` updates.
/// - Coalesces continuous pointer/scroll inputs per display frame (~16 ms) while forwarding button,
///   key, and text edges fire-and-forget with zero drop.
/// - Negotiates `localCursor` and tracks E2E RTT (`session.ping`/`pong`) and `session.stats` for
///   the Diagnostics HUD.
@Observable
final class RemoteDesktopStream {
  struct RestrictionInfo: Equatable {
    let officialRelayRestricted: Bool
    let p2pReason: P2pFailureReason?
    let retryAfterMs: Int?
    let rawMessage: String
  }

  enum Phase: Equatable {
    case connecting
    case connectingP2p
    case reconnectingP2p
    case live
    case paused
    case restricted(RestrictionInfo)
    case closed(RemoteDesktopCloseReason, String)
    case failed(String)

    var isEnded: Bool {
      switch self {
      case .restricted, .closed, .failed: true
      case .connecting, .connectingP2p, .reconnectingP2p, .live, .paused: false
      }
    }
  }

  struct Notice: Equatable, Identifiable {
    let id = UUID()
    let code: RemoteDesktopNoticeCode
    let rawCode: String
    let message: String
    /// Said by this app, in `message`, rather than by the computer.
    var isOwn = false
  }

  private static let monotonicOrigin = ContinuousClock.now
  private static let p2pAutoReconnectDelays: [Duration] = [
    .milliseconds(1500),
    .milliseconds(3000),
    .milliseconds(6000),
  ]

  let host: HostModel
  @ObservationIgnored let decoder = DeviceDecoder()

  private(set) var phase: Phase = .connecting
  private(set) var routeKind: RemoteDesktopRouteKind?
  private(set) var viewerId: String?
  private(set) var mode: RemoteDesktopMode = .view
  private(set) var quality: RemoteDesktopQuality = .auto
  private(set) var codec: RemoteDesktopCodec = .h264
  private(set) var displays: [RemoteDesktopDisplay] = []
  private(set) var activeDisplayIndex = 0
  private(set) var activeController: RemoteDesktopControllerInfo?
  private(set) var agentOperator: RemoteDesktopAgentOperator?
  private(set) var cursor = RemoteDesktopCursorState(x: 0.5, y: 0.5, visible: true, shape: .arrow)
  private(set) var cursorIncluded = true
  private(set) var localCursorEnabled = RemoteDesktopPointerPreference.current()
  private(set) var hardwareEncoded = false
  private(set) var pictureSize: CGSize?
  private(set) var fallbackImage: UIImage?
  private(set) var usingJpegFallback = false
  private(set) var hasRenderedFrame = false
  private(set) var averageDecodeMs: Double?
  private(set) var e2eRttMs: Double?
  private(set) var sessionStats: RemoteDesktopSessionStats?
  private(set) var localFps: Double?
  private(set) var localBitrateBps: Double?
  private(set) var localIdrPerMin: Int = 0
  private(set) var localDroppedFrames: Int = 0
  private(set) var connectionState: ConnectionState
  private(set) var notice: Notice?
  private(set) var isTakingOver = false
  private(set) var isSwitchingDisplay = false
  /// Local sticky modifiers (`meta`, `ctrl`, `alt`, `shift`) applied to the next click or key.
  var stickyModifiers = RemoteDesktopStickyModifiers()
  /// Read-only touch lock toggled from the toolbar (separate from another device holding control).
  private(set) var touchLocked = false

  @ObservationIgnored private let client: RemoteDesktopClient
  @ObservationIgnored private var binarySession: RemoteDesktopBinarySession?
  @ObservationIgnored private var binaryTask: Task<Void, Never>?
  @ObservationIgnored private var usingLegacyRpc = false
  @ObservationIgnored private var messagesTask: Task<Void, Never>?
  @ObservationIgnored private var openTask: Task<Void, Never>?
  @ObservationIgnored private var ackTask: Task<Void, Never>?
  @ObservationIgnored private var inputTask: Task<Void, Never>?
  @ObservationIgnored private var binaryInputFlushTask: Task<Void, Never>?
  @ObservationIgnored private var cursorReconcileTask: Task<Void, Never>?
  @ObservationIgnored private var displaySwitchTask: Task<Void, Never>?
  @ObservationIgnored private var pingTask: Task<Void, Never>?
  @ObservationIgnored private var p2pReconnectTask: Task<Void, Never>?
  @ObservationIgnored private var firstFrameWatchdogTask: Task<Void, Never>?
  @ObservationIgnored private var briefNoticeTask: Task<Void, Never>?
  @ObservationIgnored private var openBuffer = RemoteDesktopOpenEventBuffer()
  @ObservationIgnored private var gate = RemoteDesktopFrameGate()
  @ObservationIgnored private var acks = RemoteDesktopAcks()
  @ObservationIgnored private var ackScheduler = RemoteDesktopReceiveAckScheduler()
  @ObservationIgnored private var inputs = RemoteDesktopInputQueue()
  @ObservationIgnored private var clipboard = RemoteDesktopClipboardShare()
  @ObservationIgnored private var sharesClipboard = false
  @ObservationIgnored private var started = false
  @ObservationIgnored private var sceneActive = true
  @ObservationIgnored private var pausedByScene = false
  @ObservationIgnored private var resumingConnection = false
  @ObservationIgnored private var generation = 0
  @ObservationIgnored private var p2pReconnectAttempt = 0
  @ObservationIgnored private var nextPingId = 1
  @ObservationIgnored private var pendingJpegDecodes = 0
  @ObservationIgnored private var latestJpegSeq = 0
  @ObservationIgnored private var lastRecovery: ContinuousClock.Instant?
  @ObservationIgnored private var leftButtonHeld = false
  /// Synchronizes the virtual trackpad cursor with authoritative host `cursor.state` events.
  @ObservationIgnored private var cursorSync = RemoteDesktopTrackpadCursorSync()
  @ObservationIgnored private var recentFrameTimes: [ContinuousClock.Instant] = []
  @ObservationIgnored private var recentByteSamples: [(ContinuousClock.Instant, Int)] = []
  @ObservationIgnored private var recentIdrTimes: [ContinuousClock.Instant] = []

  init(host: HostModel) {
    self.host = host
    self.connectionState = host.state
    self.client = RemoteDesktopClient(channel: host.client.channel)
  }

  isolated deinit {
    messagesTask?.cancel()
    openTask?.cancel()
    binaryTask?.cancel()
    binarySession?.close()
    ackTask?.cancel()
    inputTask?.cancel()
    binaryInputFlushTask?.cancel()
    cursorReconcileTask?.cancel()
    displaySwitchTask?.cancel()
    pingTask?.cancel()
    p2pReconnectTask?.cancel()
    firstFrameWatchdogTask?.cancel()
    briefNoticeTask?.cancel()
  }

  /// Active monitor metadata when reported by the host.
  var activeDisplay: RemoteDesktopDisplay? {
    displays.first { $0.index == activeDisplayIndex } ?? displays.first
  }

  /// Logical dimensions of the active monitor used for relative trackpad projection.
  var activeDisplayLogicalSize: (width: Double, height: Double) {
    if let display = activeDisplay, display.width > 0, display.height > 0 {
      return (display.logicalWidth, display.logicalHeight)
    }
    if let size = pictureSize, size.width > 0, size.height > 0 {
      return (Double(size.width), Double(size.height))
    }
    return (1920, 1080)
  }

  /// True when interactive inputs are currently permitted to be sent to the host.
  var canControl: Bool {
    mode == .control && !touchLocked && viewerId != nil && connectionState.isConnected && !pausedByScene
  }

  /// True when opened in view-only mode because another device holds exclusive control.
  var controlledByAnotherDevice: Bool {
    guard mode == .view, let controller = activeController else { return false }
    return controller.viewerId != viewerId
  }

  /// True when the connected host runs macOS (drives shortcut modifier defaults and keycaps).
  var hostIsMacOS: Bool {
    let raw = host.adminIfCreated?.details?.system ?? host.info.system ?? ""
    return DevicePlatform.hostOS(raw) == .macOS
  }

  // MARK: - Merged Telemetry for Diagnostics HUD

  var displayFps: Double? {
    if let stats = sessionStats, stats.fps > 0 { return stats.fps }
    return localFps
  }

  var displayRttMs: Double? {
    if let e2eRttMs { return e2eRttMs }
    if let stats = sessionStats, stats.rttMs > 0 { return stats.rttMs }
    return nil
  }

  var displayDecodeMs: Double? {
    if let averageDecodeMs { return averageDecodeMs }
    if let stats = sessionStats, stats.decodeMs > 0 { return stats.decodeMs }
    return nil
  }

  var displayEncodeMs: Double? {
    guard let stats = sessionStats, stats.timing.encodeMs > 0 else { return nil }
    return stats.timing.encodeMs
  }

  var displayBitrateBps: Double? {
    if let stats = sessionStats, stats.bitrateBps > 0 { return stats.bitrateBps }
    return localBitrateBps
  }

  var displayEstimatedBandwidthBps: Double? {
    guard let stats = sessionStats, stats.estimatedBandwidthBps > 0 else { return nil }
    return stats.estimatedBandwidthBps
  }

  var displayIdrPerMin: Int {
    if let stats = sessionStats { return max(stats.keyframesLastMinute, localIdrPerMin) }
    return localIdrPerMin
  }

  var displayDroppedFrames: Int {
    if let stats = sessionStats { return stats.droppedFrames + localDroppedFrames }
    return localDroppedFrames
  }

  var displayHardwareEncoded: Bool {
    sessionStats?.hardware ?? hardwareEncoded
  }

  // MARK: - Lifecycle

  /// Subscribes to `remoteDesktop.*` host events and opens the viewer stream.
  func start() {
    guard !started else { return }
    started = true
    connectionState = host.state
    let messages = host.remoteDesktopMessages()
    messagesTask = Task { [weak self] in
      for await message in messages {
        guard let self else { return }
        await self.handle(message)
      }
    }
    if host.state.isConnected {
      openStream(bypassBackoff: false)
    }
  }

  /// Tears down the viewer and closes the host session cleanly.
  func stop() {
    guard started || viewerId != nil || binarySession != nil else { return }
    started = false
    generation += 1
    messagesTask?.cancel()
    messagesTask = nil
    teardownActiveSession(closeRemoteViewer: true)
    if let remote = host.remote {
      Task.detached(priority: .utility) {
        await remote.closeP2pConnections()
      }
    }
  }

  /// Retries opening a fresh viewer stream after a failure, restriction, or host-side close.
  func reconnect(bypassBackoff: Bool = true) {
    p2pReconnectAttempt = 0
    guard started else {
      start()
      return
    }
    openStream(bypassBackoff: bypassBackoff)
  }

  /// Pauses video and releases P2P / Data Lane sockets when the app leaves `.active`, then
  /// reconnects automatically with a fresh keyframe upon returning to `.active`.
  func setSceneActive(_ active: Bool) {
    guard sceneActive != active else { return }
    sceneActive = active
    guard started else { return }

    if !active {
      releaseHeldButtonIfNeeded()
      inputs.clear()
      stickyModifiers.clear()
      releaseLocalCursorControl()
      gate.lost()
      guard !pausedByScene else { return }
      pausedByScene = true
      if !phase.isEnded { phase = .paused }

      if let session = binarySession {
        session.send(.videoPause(paused: true))
        generation += 1
        teardownActiveSession(closeRemoteViewer: false)
        if let remote = host.remote {
          Task.detached(priority: .utility) {
            await remote.closeP2pConnections()
          }
        }
      } else if let currentViewerId = viewerId {
        let client = client
        Task {
          _ = try? await client.pause(viewerId: currentViewerId, paused: true)
        }
      }
    } else {
      guard pausedByScene else { return }
      pausedByScene = false
      if !usingLegacyRpc {
        if connectionState.isConnected, !phase.isEnded || phase == .paused {
          openStream(bypassBackoff: true)
        }
        return
      }
      guard let currentViewerId = viewerId else {
        if connectionState.isConnected, !phase.isEnded { openStream(bypassBackoff: true) }
        return
      }
      gate.lost()
      acks.reset()
      if phase == .paused { phase = hasRenderedFrame ? .live : .connecting }
      let gen = generation
      Task { [weak self] in
        guard let self else { return }
        do {
          _ = try await self.client.pause(viewerId: currentViewerId, paused: false)
          guard self.generation == gen, self.viewerId == currentViewerId else { return }
          if !self.hasRenderedFrame {
            self.scheduleFirstFrameWatchdog(for: currentViewerId, generation: gen)
          }
        } catch {
          guard self.generation == gen else { return }
          if let hostErr = error as? HostRequestError, hostErr.isOfficialRelayRestricted {
            self.failStream(with: hostErr)
          } else {
            self.openStream(bypassBackoff: true)
          }
        }
      }
    }
  }

  // MARK: - Viewer Controls

  /// Claims exclusive control of the host computer, demoting any other active controller to view-only.
  func takeOver() {
    guard viewerId != nil, !isTakingOver else { return }
    touchLocked = false
    if let session = binarySession {
      isTakingOver = true
      session.send(.sessionTakeOver)
      Task { [weak self] in
        try? await Task.sleep(for: .milliseconds(600))
        self?.isTakingOver = false
      }
      return
    }
    guard let currentViewerId = viewerId else { return }
    isTakingOver = true
    Task { [weak self] in
      guard let self else { return }
      defer { self.isTakingOver = false }
      do {
        let result = try await self.client.takeOver(viewerId: currentViewerId)
        guard self.viewerId == currentViewerId else { return }
        self.mode = result.mode
        self.activeController = result.activeController
      } catch {
        self.notice = Notice(
          code: .unknown,
          rawCode: "takeover_failed",
          message: error.localizedDescription,
          isOwn: true
        )
      }
    }
  }

  /// Toggles read-only touch lock. Locking demotes to `view` mode on the host; unlocking restores `control`.
  func setTouchLocked(_ locked: Bool) {
    guard touchLocked != locked else { return }
    touchLocked = locked
    if locked {
      releaseHeldButtonIfNeeded()
      inputs.clear()
      stickyModifiers.clear()
      releaseLocalCursorControl()
    }
    let nextMode: RemoteDesktopMode = locked ? .view : .control
    if let session = binarySession {
      session.send(.sessionSetMode(nextMode))
      return
    }
    guard let currentViewerId = viewerId else { return }
    Task { [weak self] in
      guard let self else { return }
      do {
        let result = try await self.client.setMode(viewerId: currentViewerId, mode: nextMode)
        guard self.viewerId == currentViewerId else { return }
        self.mode = result.mode
        self.activeController = result.activeController
      } catch {
        // Keep local touch lock intact even if the remote mode call fails transiently.
      }
    }
  }

  /// Switches the active captured monitor when the host has multiple displays.
  func selectDisplay(_ index: Int) {
    guard viewerId != nil, index != activeDisplayIndex else { return }
    releaseHeldButtonIfNeeded()
    inputs.clear()
    resetCursorForDisplayChange()
    isSwitchingDisplay = true
    gate.lost()
    if let session = binarySession {
      activeDisplayIndex = index
      if let target = displays.first(where: { $0.index == index }), target.width > 0, target.height > 0 {
        pictureSize = CGSize(width: target.width, height: target.height)
      }
      session.send(.sessionSelectDisplay(displayIndex: index))
      displaySwitchTask?.cancel()
      let gen = generation
      displaySwitchTask = Task { [weak self] in
        try? await Task.sleep(for: .milliseconds(600))
        guard !Task.isCancelled, let self, self.generation == gen else { return }
        self.displaySwitchTask = nil
        self.isSwitchingDisplay = false
      }
      return
    }
    guard let currentViewerId = viewerId else { return }
    let gen = generation
    Task { [weak self] in
      guard let self else { return }
      defer {
        if self.generation == gen {
          self.isSwitchingDisplay = false
        }
      }
      do {
        let result = try await self.client.selectDisplay(viewerId: currentViewerId, displayIndex: index)
        guard self.generation == gen, self.viewerId == currentViewerId else { return }
        self.activeDisplayIndex = result.activeDisplayIndex
        if result.display.width > 0, result.display.height > 0 {
          self.pictureSize = CGSize(width: result.display.width, height: result.display.height)
        }
        self.resetCursorForDisplayChange()
      } catch {
        self.notice = Notice(
          code: .unknown, rawCode: "display_failed", message: error.localizedDescription, isOwn: true)
      }
    }
  }

  /// Updates the stream quality preset (`smooth`, `auto`, `crisp`, `native`).
  func setQuality(_ next: RemoteDesktopQuality) {
    guard quality != next else { return }
    quality = next
    if let session = binarySession {
      session.send(.sessionSetQuality(next))
      return
    }
    guard let currentViewerId = viewerId else { return }
    Task { [weak self] in
      guard let self else { return }
      if let confirmed = try? await self.client.setQuality(viewerId: currentViewerId, quality: next),
        self.viewerId == currentViewerId
      {
        self.quality = confirmed
      }
    }
  }

  /// Negotiates local cursor overlay rendering (`cursorIncluded == false` on video frames).
  func setLocalCursor(_ enabled: Bool) {
    guard localCursorEnabled != enabled else { return }
    localCursorEnabled = enabled
    RemoteDesktopPointerPreference.store(enabled)
    binarySession?.send(.sessionSetLocalCursor(localCursor: enabled))
  }

  func dismissNotice() {
    notice = nil
  }

  private func sayTextIsTooLong() {
    notice = Notice(
      code: .unknown, rawCode: "clipboard_long",
      message: String(localized: "The text you copied is too long to carry over. The limit is a million characters."),
      isOwn: true)
  }

  /// Pastes what was copied on this device since the last time. False when there is no such text, and
  /// the computer is to paste what its own clipboard holds.
  private func pasteFromHere() -> Bool {
    guard sharesClipboard, let session = binarySession else { return false }
    let pasteboard = UIPasteboard.general
    switch clipboard.paste(change: pasteboard.hasStrings ? pasteboard.changeCount : nil, read: { pasteboard.string }) {
    case .shortcut: return false
    case .tooLong: sayTextIsTooLong()
    case .carry(let parts):
      flushPendingBinaryInputs()
      for part in parts { session.send(.clipboard(part)) }
    }
    return true
  }

  /// Takes away what a picture ends, should the computer never say that it is over.
  private func pictureShown() {
    if notice?.code.endsWithPicture == true { notice = nil }
  }

  /// Shows what the host says, or takes away what is over.
  private func take(_ code: RemoteDesktopNoticeCode, _ rawCode: String, _ message: String) {
    switch code.effect(on: notice?.code, message: message) {
    case .show: notice = Notice(code: code, rawCode: rawCode, message: message)
    case .showBriefly:
      if notice?.isOwn == true { return }
      let brief = Notice(code: code, rawCode: rawCode, message: message)
      notice = brief
      briefNoticeTask?.cancel()
      briefNoticeTask = Task { [weak self] in
        try? await Task.sleep(for: RemoteDesktopNoticeCode.unknownStays)
        guard !Task.isCancelled, let self, self.notice?.id == brief.id else { return }
        self.notice = nil
      }
    case .clear: notice = nil
    case .keep: break
    }
  }

  // MARK: - Input Injection

  /// Marks the start of a continuous trackpad drag gesture so delayed host cursor echoes do not
  /// pull the virtual cursor backwards mid-drag.
  func beginTrackpadInteraction() {
    guard canControl else { return }
    cursorReconcileTask?.cancel()
    cursorReconcileTask = nil
    cursorSync.beginInteraction()
  }

  /// Marks the end of a continuous trackpad drag gesture and immediately flushes any pending
  /// coalesced pointer move so the final resting coordinate reaches the host without delay.
  func endTrackpadInteraction() {
    guard cursorSync.isInteracting else { return }
    cursorSync.endInteraction(at: Self.monotonicSeconds())
    flushPendingBinaryInputs()
  }

  /// Advances the normalized virtual trackpad cursor using smooth nonlinear acceleration scaled
  /// inversely with `zoomScale` and transmits an authoritative absolute `.mouseMove(x:y:)` so the
  /// host pointer stays aligned with the local cursor overlay without cumulative relative drift.
  func sendTrackpadMove(dx: Double, dy: Double, dt: Double, zoomScale: Double = 1.0, sensitivity: Double = 1.0) {
    guard canControl else { return }
    let logical = activeDisplayLogicalSize
    guard
      let target = cursorSync.applyTrackpadDelta(
        dx: dx,
        dy: dy,
        dt: dt,
        logicalWidth: logical.width,
        logicalHeight: logical.height,
        zoomScale: zoomScale,
        sensitivity: sensitivity,
        at: Self.monotonicSeconds()
      )
    else { return }
    cursorReconcileTask?.cancel()
    cursorReconcileTask = nil
    cursor = cursorSync.cursor
    enqueueInput(.mouseMove(x: target.x, y: target.y))
  }

  /// Dispatches a mouse button action at the current virtual trackpad cursor coordinates so clicks
  /// and drags always land at the exact hotspot shown on screen.
  func sendTrackpadMouseButton(
    _ button: RemoteDesktopInputEvent.MouseButton,
    action: RemoteDesktopInputEvent.MouseAction,
    applyStickyModifiers: Bool = true
  ) {
    sendMouseButton(
      button,
      action: action,
      x: cursor.x,
      y: cursor.y,
      applyStickyModifiers: applyStickyModifiers
    )
  }

  /// Dispatches a two-finger scroll wheel event anchored at the current virtual trackpad cursor.
  func sendTrackpadWheel(deltaX: Double, deltaY: Double) {
    guard canControl else { return }
    guard deltaX != 0 || deltaY != 0 else { return }
    cursorReconcileTask?.cancel()
    cursorReconcileTask = nil
    cursorSync.recordLocalAction(at: Self.monotonicSeconds())
    sendWheel(deltaX: deltaX, deltaY: deltaY, x: cursor.x, y: cursor.y)
  }

  /// Moves the host pointer to normalized `[0, 1]` coordinates (used by Direct Touch mode).
  func sendDirectMove(x: Double, y: Double) {
    guard canControl else { return }
    let target = cursorSync.applyDirectPosition(x: x, y: y, at: Self.monotonicSeconds())
    cursorReconcileTask?.cancel()
    cursorReconcileTask = nil
    cursor = cursorSync.cursor
    enqueueInput(.mouseMove(x: target.x, y: target.y))
  }

  /// Sends a mouse button action, automatically applying and consuming armed sticky modifiers on
  /// press/click actions.
  func sendMouseButton(
    _ button: RemoteDesktopInputEvent.MouseButton,
    action: RemoteDesktopInputEvent.MouseAction,
    x: Double? = nil,
    y: Double? = nil,
    applyStickyModifiers: Bool = true
  ) {
    guard canControl else { return }
    if button == .left {
      if action == .down { leftButtonHeld = true }
      if action == .up || action == .click || action == .doubleClick { leftButtonHeld = false }
    }
    let modifiers: [RemoteDesktopModifier] =
      if applyStickyModifiers, action == .click || action == .doubleClick || action == .down {
        stickyModifiers.consumeForInput()
      } else {
        []
      }
    let now = Self.monotonicSeconds()
    cursorReconcileTask?.cancel()
    cursorReconcileTask = nil
    let clampedX: Double?
    let clampedY: Double?
    if let x, let y {
      let target = cursorSync.applyDirectPosition(x: x, y: y, at: now)
      cursor = cursorSync.cursor
      clampedX = target.x
      clampedY = target.y
    } else {
      cursorSync.recordLocalAction(at: now)
      clampedX = nil
      clampedY = nil
    }
    enqueueInput(.mouseButton(button: button, action: action, x: clampedX, y: clampedY, modifiers: modifiers))
  }

  /// Sends a two-finger scroll wheel delta.
  func sendWheel(deltaX: Double, deltaY: Double, x: Double? = nil, y: Double? = nil) {
    guard canControl else { return }
    guard deltaX != 0 || deltaY != 0 else { return }
    enqueueInput(.wheel(deltaX: deltaX, deltaY: deltaY, x: x, y: y))
  }

  /// Sends a W3C `KeyboardEvent.code` key action, merging active sticky modifiers.
  func sendKey(
    code: String,
    action: RemoteDesktopInputEvent.KeyAction = .press,
    extraModifiers: [RemoteDesktopModifier] = [],
    applyStickyModifiers: Bool = true
  ) {
    guard canControl else { return }
    var merged = extraModifiers
    if applyStickyModifiers, action == .press || action == .down {
      for mod in stickyModifiers.consumeForInput() where !merged.contains(mod) {
        merged.append(mod)
      }
    }
    enqueueInput(.key(code: code, action: action, modifiers: merged))
  }

  /// Sends atomic Unicode text (e.g. multi-character IME sentences or dictation) via `.text`.
  func sendText(_ text: String) {
    guard canControl, !text.isEmpty else { return }
    if stickyModifiers.hasActiveModifiers, text.count == 1, let code = Self.keyCode(forSingleCharacter: text) {
      let mods = stickyModifiers.consumeForInput()
      enqueueInput(.key(code: code, action: .press, modifiers: mods))
      return
    }
    let pieces = MobileDeviceFlow.textPieces(text)
    if pieces.isEmpty {
      enqueueInput(.text(text))
    } else {
      for piece in pieces {
        enqueueInput(.text(piece))
      }
    }
  }

  /// Sends one of the toolbar's quick macros using the target host OS's primary shortcut modifier.
  func sendMacro(_ macro: RemoteDesktopMacro) {
    guard canControl else { return }
    let primary: RemoteDesktopModifier = hostIsMacOS ? .meta : .ctrl
    switch macro {
    case .copy:
      sendKey(code: "KeyC", action: .press, extraModifiers: [primary], applyStickyModifiers: false)
    case .paste:
      if pasteFromHere() { return }
      sendKey(code: "KeyV", action: .press, extraModifiers: [primary], applyStickyModifiers: false)
    case .undo:
      sendKey(code: "KeyZ", action: .press, extraModifiers: [primary], applyStickyModifiers: false)
    case .switchApp:
      let switcher: RemoteDesktopModifier = hostIsMacOS ? .meta : .alt
      sendKey(code: "Tab", action: .press, extraModifiers: [switcher], applyStickyModifiers: false)
    }
  }

  /// Releases a left button drag if one is currently held (e.g. on backgrounding or touch cancel).
  func releaseHeldButtonIfNeeded() {
    guard leftButtonHeld else { return }
    leftButtonHeld = false
    guard mode == .control else { return }
    let releaseEvent = RemoteDesktopInputEvent.mouseButton(button: .left, action: .up, x: cursor.x, y: cursor.y)
    if let session = binarySession {
      flushPendingBinaryInputs()
      session.send(.input(releaseEvent))
      return
    }
    guard let currentViewerId = viewerId else { return }
    let client = client
    Task {
      try? await client.input(viewerId: currentViewerId, event: releaseEvent)
    }
  }

  // MARK: - Internal Open & Binary Data Lane Session

  /// Whether the active control lane runs over a relay tier blocked for Remote Desktop
  /// (Community Sponsored Pool or primary fallback main relay). Paid Official Relay (Pro) and
  /// self-hosted relays are permitted.
  private var isControlLaneOnBlockedRdRelay: Bool {
    host.isOnBlockedRdRelay
  }

  private func openStream(bypassBackoff: Bool, isAutoReconnect: Bool = false) {
    generation += 1
    let gen = generation
    teardownActiveSession(closeRemoteViewer: true)

    phase = isAutoReconnect ? .reconnectingP2p : .connecting
    hasRenderedFrame = false
    usingJpegFallback = false
    fallbackImage = nil
    notice = nil
    clearNumbers()
    agentOperator = nil
    resetCursorForDisplayChange()

    let desiredMode: RemoteDesktopMode = touchLocked ? .view : .control
    let desiredQuality = quality
    let desiredDisplay: Int? = displays.isEmpty ? nil : activeDisplayIndex

    // Prefer the binary Data Lane (`rd/control` + `rd/video`) with strict `.noCommunity` QoS policy.
    if let remote = host.remote {
      usingLegacyRpc = false
      let params = RemoteDesktopBinaryOpenParams(
        mode: desiredMode,
        takeOver: false,
        quality: desiredQuality,
        codec: .h264,
        displayIndex: desiredDisplay,
        mapPrimaryModifier: true,
        localCursor: localCursorEnabled,
        clipboard: true,
        bypassP2pBackoff: bypassBackoff
      )
      let session = RemoteDesktopBinarySession.open(via: remote, params: params)
      binarySession = session
      clipboard = RemoteDesktopClipboardShare()
      sharesClipboard = false
      viewerId = session.viewerId

      binaryTask = Task { [weak self] in
        for await inbound in session.events {
          guard let self, self.generation == gen else { return }
          self.handleBinaryInbound(inbound, generation: gen)
        }
      }
      return
    }

    // Without a `RemoteChannel` (e.g. mock/preview channel), never allow community/main relays.
    if isControlLaneOnBlockedRdRelay {
      phase = .restricted(
        RestrictionInfo(
          officialRelayRestricted: true,
          p2pReason: .unsupported,
          retryAfterMs: nil,
          rawMessage: ""
        ))
      return
    }
    openLegacyRpcStream(routeKind: .direct, generation: gen)
  }

  private func handleBinaryInbound(_ inbound: RemoteDesktopBinaryInbound, generation gen: Int) {
    guard self.generation == gen else { return }
    switch inbound {
    case .phase(let nextPhase, let route):
      if let route { routeKind = route }
      switch nextPhase {
      case .connecting:
        if !hasRenderedFrame && phase != .reconnectingP2p { phase = .connecting }
      case .p2p:
        if !hasRenderedFrame {
          phase = p2pReconnectAttempt > 0 ? .reconnectingP2p : .connectingP2p
        }
      case .live:
        p2pReconnectAttempt = 0
        if !pausedByScene, !hasRenderedFrame {
          phase = .connecting
        }
      }

    case .control(let control):
      applyBinaryControl(control, generation: gen)

    case .video(let packet):
      receiveBinaryVideo(packet, generation: gen)

    case .fallbackRpc(let route):
      // Strict defense-in-depth: NEVER fall back to legacy RPC over community or main relays.
      guard !isControlLaneOnBlockedRdRelay, route != .relay else {
        failStream(with: ClientDataLane.officialRelayRestrictedError(p2pReason: .unsupported))
        return
      }
      binarySession?.close()
      binarySession = nil
      binaryTask?.cancel()
      binaryTask = nil
      openLegacyRpcStream(routeKind: route, generation: gen)

    case .error(let error):
      failStream(with: error)

    case .closed(let reason, let transportDropped, let closedRoute):
      let activeRoute = closedRoute ?? routeKind
      if transportDropped, activeRoute == .p2p, started, sceneActive, !pausedByScene,
        p2pReconnectAttempt < Self.p2pAutoReconnectDelays.count
      {
        scheduleP2pAutoReconnect(generation: gen)
        return
      }
      let finalReason = reason ?? .hostDisconnected
      end(.closed(finalReason, finalReason.rawValue))
    }
  }

  private func applyBinaryControl(_ control: RemoteDesktopHostToViewerControl, generation gen: Int) {
    switch control {
    case .sessionReady(
      let readyViewerId,
      let readyMode,
      let readyDisplays,
      let readyDisplayIndex,
      let readyCodec,
      let readyHardware,
      let readyWidth,
      let readyHeight,
      let controller,
      let operatorInfo,
      let readyClipboard
    ):
      sharesClipboard = readyClipboard
      viewerId = readyViewerId
      if let readyMode { mode = readyMode }
      displays = readyDisplays
      activeDisplayIndex = readyDisplayIndex
      codec = readyCodec
      hardwareEncoded = readyHardware
      activeController = controller
      agentOperator = operatorInfo
      if readyWidth > 0, readyHeight > 0 {
        pictureSize = CGSize(width: readyWidth, height: readyHeight)
      }
      p2pReconnectAttempt = 0
      startPingLoop(generation: gen)
      if !sceneActive {
        pausedByScene = true
        phase = .paused
        binarySession?.send(.videoPause(paused: true))
      } else {
        scheduleFirstFrameWatchdog(for: readyViewerId, generation: gen)
      }

    case .displaysChanged(let nextDisplays, let nextIndex):
      applyDisplaysUpdate(nextDisplays, activeIndex: nextIndex)

    case .cursorState(let nextCursor):
      handleHostCursorState(nextCursor)

    case .modeChanged(_, let nextMode, let controller):
      if mode == .control && nextMode == .view {
        leftButtonHeld = false
        inputs.clear()
        stickyModifiers.clear()
        releaseLocalCursorControl()
      }
      mode = nextMode
      activeController = controller
      isTakingOver = false
      if nextMode == .control { touchLocked = false }

    case .notice(let code, let rawCode, let message):
      take(code, rawCode, message)

    case .sessionStats(let stats):
      sessionStats = stats
      hardwareEncoded = stats.hardware

    case .sessionClosed(_, let reason, let rawReason):
      end(.closed(reason, rawReason))

    case .sessionPong(_, let sentAtMs, _):
      let rtt = Double(max(0, Self.monotonicMillis() - sentAtMs))
      if let current = e2eRttMs {
        e2eRttMs = current * 0.7 + rtt * 0.3
      } else {
        e2eRttMs = rtt
      }

    case .clipboard(let part):
      guard let text = clipboard.receive(part) else { return }
      UIPasteboard.general.string = text
      clipboard.took(change: UIPasteboard.general.changeCount)

    case .clipboardLong:
      sayTextIsTooLong()

    case .unknown:
      break
    }
  }

  private func receiveBinaryVideo(_ packet: RemoteDesktopVideoPacket, generation gen: Int) {
    let now = ContinuousClock.now
    let recvAtUs = Self.monotonicMicros(at: now)
    let wireBytes = packet.wireByteCount

    // Record local rolling FPS, bitrate, and IDR/min telemetry.
    recordPacketMetrics(kind: packet.kind, wireBytes: wireBytes, at: now)

    // Immediate monotonic receive-ack; defer ONLY when decoder queue backlog > 2 frames.
    let queueDepth = decoder.pendingDecodeCount + pendingJpegDecodes
    let immediateAcks = ackScheduler.onPacketReceived(
      seq: Int(packet.seq),
      recvAtUs: recvAtUs,
      bytes: wireBytes,
      decoderQueueDepth: queueDepth
    )
    if let session = binarySession {
      for ack in immediateAcks {
        session.send(.videoAck(seq: ack.seq, recvAtUs: ack.recvAtUs, bytes: ack.bytes))
      }
    }

    let frame = packet.asFrame(viewerId: viewerId ?? "")
    receiveFrame(frame, generation: gen, binaryMode: true)
  }

  private func scheduleP2pAutoReconnect(generation gen: Int) {
    let attemptIndex = p2pReconnectAttempt
    p2pReconnectAttempt += 1
    let delay = Self.p2pAutoReconnectDelays[min(attemptIndex, Self.p2pAutoReconnectDelays.count - 1)]
    teardownActiveSession(closeRemoteViewer: false)
    phase = .reconnectingP2p
    let nextGen = generation
    p2pReconnectTask = Task { [weak self] in
      try? await Task.sleep(for: delay)
      guard !Task.isCancelled, let self, self.generation == nextGen, self.started, self.sceneActive else { return }
      self.openStream(bypassBackoff: true, isAutoReconnect: true)
    }
  }

  private func startPingLoop(generation gen: Int) {
    pingTask?.cancel()
    pingTask = Task { [weak self] in
      while !Task.isCancelled {
        guard let self, self.generation == gen, let session = self.binarySession, !session.isClosed else { return }
        let id = self.nextPingId
        self.nextPingId += 1
        session.send(.sessionPing(id: id, sentAtMs: Self.monotonicMillis()))
        try? await Task.sleep(for: .seconds(2))
      }
    }
  }

  // MARK: - Legacy RPC Fallback (Non-Official Routes Only)

  private func openLegacyRpcStream(routeKind: RemoteDesktopRouteKind, generation gen: Int) {
    // Hard ban: NEVER call legacy `remoteDesktop.open` over community or main relays.
    guard !isControlLaneOnBlockedRdRelay, routeKind != .relay else {
      failStream(with: ClientDataLane.officialRelayRestrictedError(p2pReason: .unsupported))
      return
    }
    usingLegacyRpc = true
    self.routeKind = routeKind
    openBuffer.reset()

    let desiredMode: RemoteDesktopMode = touchLocked ? .view : .control
    let desiredQuality = quality
    let desiredDisplay: Int? = displays.isEmpty ? nil : activeDisplayIndex

    openTask = Task { [weak self] in
      guard let self else { return }
      do {
        let result = try await self.client.open(
          mode: desiredMode,
          takeOver: false,
          quality: desiredQuality,
          codec: .h264,
          displayIndex: desiredDisplay,
          mapPrimaryModifier: true,
          localCursor: self.localCursorEnabled
        )
        guard self.generation == gen else {
          let orphan = result.viewerId
          let client = self.client
          Task.detached(priority: .utility) { try? await client.close(viewerId: orphan) }
          return
        }
        self.viewerId = result.viewerId
        self.mode = result.mode
        self.displays = result.displays
        self.activeDisplayIndex = result.activeDisplayIndex
        self.codec = result.codec
        self.hardwareEncoded = result.hardwareEncoder
        self.activeController = result.activeController
        if result.width > 0, result.height > 0 {
          self.pictureSize = CGSize(width: result.width, height: result.height)
        }
        if !self.sceneActive {
          self.pausedByScene = true
          self.phase = .paused
          _ = try? await self.client.pause(viewerId: result.viewerId, paused: true)
        } else {
          self.scheduleFirstFrameWatchdog(for: result.viewerId, generation: gen)
        }
        for event in self.openBuffer.resolve(viewerId: result.viewerId) {
          self.apply(event)
        }
      } catch is CancellationError {
      } catch {
        guard self.generation == gen else { return }
        self.openBuffer.clear()
        self.failStream(with: error)
      }
    }
  }

  private func handle(_ message: ChannelMessage) async {
    switch message {
    case .state(let state):
      connectionState = state
      guard state == .connected else {
        releaseHeldButtonIfNeeded()
        inputs.clear()
        return
      }
      if resumingConnection {
        resumingConnection = false
        if binarySession != nil, sceneActive, !pausedByScene {
          requestKeyframeRecovery()
          return
        }
        if usingLegacyRpc, viewerId != nil, sceneActive, !pausedByScene {
          requestKeyframeRecovery()
          return
        }
      }
      if RemoteDesktopReconnectPolicy.shouldOpenOnConnect(
        started: started,
        ended: phase.isEnded,
        hasBinarySession: binarySession != nil,
        hasViewerId: viewerId != nil,
        hasRenderedFrame: hasRenderedFrame,
        usingLegacyRpc: usingLegacyRpc
      ) {
        openStream(bypassBackoff: false)
      }

    case .resumed:
      resumingConnection = true

    case .reach(let reach):
      // If a legacy RPC session's control lane moved onto an official relay, stop it immediately
      // and pivot to binary Data Lane / P2P (fail-closed, zero official relay streaming).
      if usingLegacyRpc, case .relay(_, _, _, false) = reach, started, !phase.isEnded {
        openStream(bypassBackoff: false)
      }

    case .event(let json):
      // On binary sessions, video/control events arrive over `rd/control` & `rd/video`; ignore
      // legacy `remoteDesktop.frame` events so frames are never double-decoded.
      let event = await Task.detached(priority: .userInitiated) {
        try? RemoteDesktopEvent(json: json)
      }.value
      guard let event else { return }
      if !usingLegacyRpc {
        if case .status(let status) = event {
          if !status.displays.isEmpty, displays.isEmpty { displays = status.displays }
          activeController = status.activeController
          agentOperator = status.agentOperator
        }
        return
      }
      if let event = openBuffer.push(event) { apply(event) }

    case .closing, .deviceName, .host, .features, .terminal, .terminalsRestarted, .answered, .resync, .waiting:
      break
    }
  }

  private func apply(_ event: RemoteDesktopEvent) {
    switch event {
    case .status(let status):
      if !status.displays.isEmpty, displays.isEmpty {
        displays = status.displays
      }
      activeController = status.activeController
      agentOperator = status.agentOperator

    case .frame(let frame):
      guard frame.viewerId == viewerId else { return }
      recordPacketMetrics(
        kind: frame.kind,
        wireBytes: RemoteDesktopBinaryConstants.videoHeaderBytes + frame.data.count,
        at: .now
      )
      receiveFrame(frame, generation: generation, binaryMode: false)

    case .cursor(let eventViewerId, let nextCursor):
      guard eventViewerId == viewerId else { return }
      handleHostCursorState(nextCursor)

    case .displays(let eventViewerId, let nextDisplays, let nextIndex):
      guard eventViewerId == viewerId else { return }
      applyDisplaysUpdate(nextDisplays, activeIndex: nextIndex)

    case .modeChanged(let eventViewerId, let nextMode, let controller):
      guard eventViewerId == viewerId else { return }
      if mode == .control && nextMode == .view {
        leftButtonHeld = false
        inputs.clear()
        stickyModifiers.clear()
        releaseLocalCursorControl()
      }
      mode = nextMode
      activeController = controller
      if nextMode == .control { touchLocked = false }

    case .notice(let eventViewerId, let code, let rawCode, let message):
      guard eventViewerId == viewerId else { return }
      take(code, rawCode, message)

    case .stats(let eventViewerId, let stats):
      guard eventViewerId == viewerId else { return }
      sessionStats = stats
      hardwareEncoded = stats.hardware

    case .closed(let eventViewerId, let reason, let rawReason):
      guard eventViewerId == viewerId else { return }
      end(.closed(reason, rawReason))

    case .other:
      break
    }
  }

  // MARK: - Decode & Latest-Frame Rendering

  private func receiveFrame(_ frame: RemoteDesktopFrame, generation gen: Int, binaryMode: Bool) {
    if isSwitchingDisplay {
      if frame.displayIndex != activeDisplayIndex {
        // Ignore stale in-flight frames from the previous display so they cannot overwrite the
        // new display's aspect ratio / `pictureSize`.
        if !binaryMode {
          recordLegacyAck(seq: frame.seq, decodeMs: nil)
        }
        return
      }
      isSwitchingDisplay = false
      displaySwitchTask?.cancel()
      displaySwitchTask = nil
    }
    if frame.width > 0, frame.height > 0 {
      let announced = CGSize(width: frame.width, height: frame.height)
      if pictureSize == nil { pictureSize = announced }
    }
    if cursorIncluded != frame.cursorIncluded { cursorIncluded = frame.cursorIncluded }
    if hardwareEncoded != frame.hardwareEncoded { hardwareEncoded = frame.hardwareEncoded }

    let seq = frame.seq
    switch gate.admit(frame.kind) {
    case .configure:
      decoder.configure(record: frame.data, codec: .h264) { [weak self] size in
        guard let self, self.generation == gen else { return }
        if let size, size.width > 0, size.height > 0 {
          if self.pictureSize != size { self.pictureSize = size }
        } else if size == nil {
          self.gate.lost()
          self.requestKeyframeRecovery()
        }
        if !binaryMode {
          self.recordLegacyAck(seq: seq, decodeMs: nil)
        }
      }

    case .jpeg:
      let data = frame.data
      let startedAt = ContinuousClock.now
      pendingJpegDecodes += 1
      latestJpegSeq = seq
      Task { [weak self] in
        let image = await Task.detached(priority: .userInitiated) {
          UIImage(data: data)?.preparingForDisplay()
        }.value
        guard let self, self.generation == gen else { return }
        self.pendingJpegDecodes = max(0, self.pendingJpegDecodes - 1)
        let decodeMs = (ContinuousClock.now - startedAt) / .milliseconds(1)
        // Render only the latest JPEG frame when bursts queue up.
        if let image, seq == self.latestJpegSeq {
          self.pictureShown()
          self.fallbackImage = image
          self.usingJpegFallback = true
          self.codec = .jpeg
          self.hasRenderedFrame = true
          self.firstFrameWatchdogTask?.cancel()
          self.firstFrameWatchdogTask = nil
          self.updateAverageDecodeMs(decodeMs)
          let pixelSize = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
          if pixelSize.width > 0, pixelSize.height > 0, self.pictureSize != pixelSize {
            self.pictureSize = pixelSize
          }
          if !self.pausedByScene, self.phase != .live {
            self.phase = .live
          }
        }
        if binaryMode {
          self.sendBinaryDecodeFollowUp(seq: seq, decodeMs: decodeMs)
        } else {
          self.recordLegacyAck(seq: seq, decodeMs: decodeMs)
        }
      }

    case .skip:
      localDroppedFrames += 1
      if !binaryMode {
        recordLegacyAck(seq: seq, decodeMs: nil)
      }
      requestKeyframeRecovery()

    case .decode:
      let startedAt = ContinuousClock.now
      decoder.decode(frame.data, dropStaleDisplay: true) { [weak self] outcome in
        guard let self, self.generation == gen else { return }
        let decodeMs = (ContinuousClock.now - startedAt) / .milliseconds(1)
        switch outcome {
        case .shown(let size):
          self.pictureShown()
          self.updateAverageDecodeMs(decodeMs)
          if !self.hasRenderedFrame {
            self.hasRenderedFrame = true
            self.firstFrameWatchdogTask?.cancel()
            self.firstFrameWatchdogTask = nil
          }
          if self.usingJpegFallback {
            self.usingJpegFallback = false
            self.fallbackImage = nil
          }
          self.codec = .h264
          if size.width > 0, size.height > 0, self.pictureSize != size {
            self.pictureSize = size
          }
          if !self.pausedByScene, self.phase != .live {
            self.phase = .live
          }
        case .failed:
          self.localDroppedFrames += 1
          self.gate.lost()
          self.requestKeyframeRecovery()
        }
        if binaryMode {
          self.sendBinaryDecodeFollowUp(seq: seq, decodeMs: decodeMs)
        } else {
          self.recordLegacyAck(seq: seq, decodeMs: decodeMs)
        }
      }
    }
  }

  private func sendBinaryDecodeFollowUp(seq: Int, decodeMs: Double) {
    guard let session = binarySession else { return }
    // Flush any deferred receive-acks now that decoder backlog decreased.
    let queueDepth = decoder.pendingDecodeCount + pendingJpegDecodes
    for ack in ackScheduler.onDecoderQueueDrained(decoderQueueDepth: queueDepth) {
      session.send(.videoAck(seq: ack.seq, recvAtUs: ack.recvAtUs, bytes: ack.bytes))
    }
    if decodeMs.isFinite, decodeMs >= 0 {
      session.send(.videoAck(seq: seq, decodeMs: decodeMs))
    }
  }

  private func recordPacketMetrics(kind: RemoteDesktopFrame.Kind, wireBytes: Int, at now: ContinuousClock.Instant) {
    if kind != .config {
      recentFrameTimes.append(now)
      let fpsCutoff = now - .seconds(1)
      recentFrameTimes.removeAll { $0 < fpsCutoff }
      localFps = Double(recentFrameTimes.count)
    }
    if kind == .key {
      recentIdrTimes.append(now)
    }
    let idrCutoff = now - .seconds(60)
    recentIdrTimes.removeAll { $0 < idrCutoff }
    localIdrPerMin = recentIdrTimes.count

    recentByteSamples.append((now, wireBytes))
    let bpsCutoff = now - .seconds(1)
    recentByteSamples.removeAll { $0.0 < bpsCutoff }
    let totalBytes = recentByteSamples.reduce(0) { $0 + $1.1 }
    localBitrateBps = Double(totalBytes) * 8.0
  }

  private func updateAverageDecodeMs(_ decodeMs: Double) {
    guard decodeMs.isFinite, decodeMs >= 0 else { return }
    if let current = averageDecodeMs {
      averageDecodeMs = current * 0.8 + decodeMs * 0.2
    } else {
      averageDecodeMs = decodeMs
    }
  }

  /// Sends coalesced per-frame ACKs on legacy RPC fallback.
  private func recordLegacyAck(seq: Int, decodeMs: Double?) {
    guard acks.done(seq: seq, decodeMs: decodeMs) else { return }
    guard ackTask == nil else { return }
    let gen = generation
    ackTask = Task { [weak self] in
      defer { self?.ackTask = nil }
      while let self, self.generation == gen, let pending = self.acks.take() {
        guard let currentViewerId = self.viewerId else { break }
        do {
          try await self.client.ack(
            viewerId: currentViewerId,
            seq: pending.seq,
            recvAtUs: Self.monotonicMicros(),
            decodeMs: pending.decodeMs
          )
        } catch {
          guard self.generation == gen else { break }
          if let hostErr = error as? HostRequestError, hostErr.isOfficialRelayRestricted {
            self.failStream(with: hostErr)
          } else if (error as? HostRequestError)?.code == "unavailable" {
            self.requestKeyframeRecovery()
          }
          break
        }
      }
    }
  }

  private func scheduleFirstFrameWatchdog(for targetViewerId: String, generation gen: Int) {
    firstFrameWatchdogTask?.cancel()
    firstFrameWatchdogTask = Task { [weak self] in
      let delays: [Duration] = [.milliseconds(1500), .milliseconds(2500)]
      for delay in delays {
        try? await Task.sleep(for: delay)
        guard !Task.isCancelled, let self else { return }
        guard self.generation == gen, self.viewerId == targetViewerId, !self.hasRenderedFrame else { return }
        if self.started, self.sceneActive, !self.pausedByScene, self.connectionState.isConnected {
          self.requestKeyframeRecovery()
        }
      }
    }
  }

  private func teardownActiveSession(closeRemoteViewer: Bool) {
    openTask?.cancel()
    openTask = nil
    binaryTask?.cancel()
    binaryTask = nil
    ackTask?.cancel()
    ackTask = nil
    inputTask?.cancel()
    inputTask = nil
    binaryInputFlushTask?.cancel()
    binaryInputFlushTask = nil
    cursorReconcileTask?.cancel()
    cursorReconcileTask = nil
    displaySwitchTask?.cancel()
    displaySwitchTask = nil
    pingTask?.cancel()
    pingTask = nil
    p2pReconnectTask?.cancel()
    p2pReconnectTask = nil
    firstFrameWatchdogTask?.cancel()
    firstFrameWatchdogTask = nil

    if let session = binarySession {
      binarySession = nil
      session.close()
    }

    openBuffer.clear()
    inputs.clear()
    acks.reset()
    ackScheduler.reset()
    gate.lost()
    stickyModifiers.clear()
    leftButtonHeld = false
    isSwitchingDisplay = false
    cursorSync.releaseLocalControl()
    pendingJpegDecodes = 0
    lastRecovery = nil
    decoder.reset()

    if let closingId = viewerId {
      viewerId = nil
      if closeRemoteViewer, usingLegacyRpc {
        let client = client
        Task.detached(priority: .userInitiated) {
          try? await client.close(viewerId: closingId)
        }
      }
    }
  }

  private func failStream(with error: any Error) {
    if let hostErr = error as? HostRequestError, hostErr.isOfficialRelayRestricted {
      end(
        .restricted(
          RestrictionInfo(
            officialRelayRestricted: true,
            p2pReason: hostErr.p2pReason,
            retryAfterMs: hostErr.retryAfterMs,
            rawMessage: hostErr.message
          )))
      return
    }
    end(.failed(host.words(for: error) ?? error.localizedDescription))
  }

  /// Ends the screen. A frame still being decoded belongs to an earlier generation, so it cannot
  /// bring the picture or its numbers back.
  private func end(_ next: Phase) {
    generation += 1
    teardownActiveSession(closeRemoteViewer: false)
    clearNumbers()
    phase = next
  }

  private func clearNumbers() {
    sessionStats = nil
    e2eRttMs = nil
    averageDecodeMs = nil
    localFps = nil
    localBitrateBps = nil
    localIdrPerMin = 0
    localDroppedFrames = 0
    recentFrameTimes.removeAll()
    recentByteSamples.removeAll()
    recentIdrTimes.removeAll()
  }

  /// Rate-limited keyframe recovery: `>= 300ms` over binary `rd/control`, or pause/resume fallback
  /// for older legacy RPC hosts.
  private func requestKeyframeRecovery() {
    guard started, sceneActive, !pausedByScene, let currentViewerId = viewerId else { return }
    let now = ContinuousClock.now
    if let session = binarySession {
      if let lastRecovery, now - lastRecovery < RemoteDesktopBinaryConstants.keyframeRecoveryMinGap {
        return
      }
      lastRecovery = now
      session.send(.videoRequestKeyframe)
      return
    }

    if let lastRecovery, now - lastRecovery < .milliseconds(1200) { return }
    lastRecovery = now
    let gen = generation
    Task { [weak self] in
      guard let self else { return }
      do {
        try await self.client.requestKeyframe(viewerId: currentViewerId)
      } catch {
        guard self.generation == gen, self.viewerId == currentViewerId else { return }
        if let hostErr = error as? HostRequestError, hostErr.isOfficialRelayRestricted {
          self.failStream(with: hostErr)
          return
        }
        let code = (error as? HostRequestError)?.code
        if code == "unavailable" {
          self.openStream(bypassBackoff: false)
          return
        }
        do {
          _ = try await self.client.pause(viewerId: currentViewerId, paused: true)
          guard self.generation == gen, self.viewerId == currentViewerId else { return }
          _ = try await self.client.pause(viewerId: currentViewerId, paused: false)
        } catch {
          guard self.generation == gen, self.viewerId == currentViewerId else { return }
          if let hostErr = error as? HostRequestError, hostErr.isOfficialRelayRestricted {
            self.failStream(with: hostErr)
          } else if (error as? HostRequestError)?.code == "unavailable" {
            self.openStream(bypassBackoff: false)
          }
        }
      }
    }
  }

  private func applyDisplaysUpdate(_ nextDisplays: [RemoteDesktopDisplay], activeIndex nextIndex: Int) {
    let previousIndex = activeDisplayIndex
    let previousDisplay = activeDisplay
    displays = nextDisplays
    activeDisplayIndex = nextIndex
    isSwitchingDisplay = false
    displaySwitchTask?.cancel()
    displaySwitchTask = nil
    let updatedDisplay = activeDisplay
    if let active = updatedDisplay, active.width > 0, active.height > 0 {
      pictureSize = CGSize(width: active.width, height: active.height)
    }
    let topologyChanged =
      previousIndex != nextIndex
      || previousDisplay?.id != updatedDisplay?.id
      || previousDisplay?.width != updatedDisplay?.width
      || previousDisplay?.height != updatedDisplay?.height
      || previousDisplay?.scaleFactor != updatedDisplay?.scaleFactor
    if topologyChanged {
      resetCursorForDisplayChange()
    }
  }

  private func handleHostCursorState(_ nextCursor: RemoteDesktopCursorState) {
    let outcome = cursorSync.receiveHostCursor(
      nextCursor,
      at: Self.monotonicSeconds(),
      rttMs: displayRttMs,
      canControl: canControl
    )
    if cursor != cursorSync.cursor {
      cursor = cursorSync.cursor
    }
    switch outcome {
    case .applied, .suppressed:
      cursorReconcileTask?.cancel()
      cursorReconcileTask = nil
    case .deferredReconciliation(let delay):
      scheduleCursorReconciliation(after: delay)
    }
  }

  private func scheduleCursorReconciliation(after delay: TimeInterval) {
    cursorReconcileTask?.cancel()
    let gen = generation
    let clampedDelay = max(0.01, min(delay, RemoteDesktopTrackpadCursorSync.maxHoldOffSeconds))
    cursorReconcileTask = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(Int((clampedDelay * 1000.0).rounded(.up))))
      guard !Task.isCancelled, let self, self.generation == gen else { return }
      self.cursorReconcileTask = nil
      let now = Self.monotonicSeconds()
      if self.cursorSync.reconcilePendingIfReady(at: now, rttMs: self.displayRttMs) {
        self.cursor = self.cursorSync.cursor
      } else if let remaining = self.cursorSync.remainingHoldOff(at: now, rttMs: self.displayRttMs) {
        self.scheduleCursorReconciliation(after: remaining)
      }
    }
  }

  private func resetCursorForDisplayChange() {
    cursorReconcileTask?.cancel()
    cursorReconcileTask = nil
    cursorSync.resetForDisplayChange()
    if cursor != cursorSync.cursor {
      cursor = cursorSync.cursor
    }
  }

  private func releaseLocalCursorControl() {
    cursorReconcileTask?.cancel()
    cursorReconcileTask = nil
    cursorSync.releaseLocalControl()
  }

  /// Dispatches input events:
  /// - On binary `rd/control`: fire-and-forget; continuous moves/wheels coalesce per display frame
  ///   (~16 ms), while button/key/text edges flush immediately with zero drop.
  /// - On legacy RPC fallback: serialized RPC queue.
  private func enqueueInput(_ event: RemoteDesktopInputEvent) {
    if let session = binarySession {
      switch event {
      case .mouseButton, .key, .text:
        // Flush any coalesced pointer move first so clicks land at the exact latest position.
        flushPendingBinaryInputs()
        session.send(.input(event))
      case .mouseMove, .mouseMoveRel, .wheel:
        inputs.add(event)
        scheduleBinaryInputFlush()
      }
      return
    }

    inputs.add(event)
    guard inputTask == nil else { return }
    let gen = generation
    inputTask = Task { [weak self] in
      defer { self?.inputTask = nil }
      while let self, self.generation == gen, let next = self.inputs.next() {
        guard self.canControl, let currentViewerId = self.viewerId else {
          self.inputs.clear()
          break
        }
        try? await self.client.input(viewerId: currentViewerId, event: next)
      }
    }
  }

  private func flushPendingBinaryInputs() {
    binaryInputFlushTask?.cancel()
    binaryInputFlushTask = nil
    guard let session = binarySession else { return }
    guard canControl else {
      inputs.clear()
      return
    }
    while let pending = inputs.next() {
      session.send(.input(pending))
    }
  }

  private func scheduleBinaryInputFlush() {
    guard binaryInputFlushTask == nil else { return }
    let gen = generation
    binaryInputFlushTask = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(16))
      guard let self else { return }
      self.binaryInputFlushTask = nil
      guard self.generation == gen, self.canControl, let session = self.binarySession else {
        self.inputs.clear()
        return
      }
      while let next = self.inputs.next() {
        session.send(.input(next))
      }
    }
  }

  private static func monotonicSeconds(at now: ContinuousClock.Instant = .now) -> TimeInterval {
    let delta = now - monotonicOrigin
    let seconds = delta / .seconds(1)
    return seconds.isFinite && seconds >= 0 ? seconds : 0
  }

  private static func monotonicMicros(at now: ContinuousClock.Instant = .now) -> Int64 {
    let delta = now - monotonicOrigin
    let micros = delta / .microseconds(1)
    return micros.isFinite && micros >= 0 ? Int64(micros) : 0
  }

  private static func monotonicMillis(at now: ContinuousClock.Instant = .now) -> Int64 {
    monotonicMicros(at: now) / 1000
  }

  private static func keyCode(forSingleCharacter text: String) -> String? {
    guard let scalar = text.unicodeScalars.first, text.unicodeScalars.count == 1 else { return nil }
    switch scalar.value {
    case 0x61...0x7A:  // a-z
      return "Key\(Character(UnicodeScalar(scalar.value - 32)!))"
    case 0x41...0x5A:  // A-Z
      return "Key\(Character(scalar))"
    case 0x30...0x39:  // 0-9
      return "Digit\(Character(scalar))"
    case 0x20:
      return "Space"
    case 0x09:
      return "Tab"
    case 0x0A, 0x0D:
      return "Enter"
    default:
      return nil
    }
  }
}
