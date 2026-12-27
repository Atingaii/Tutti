import AVFoundation
import KettuKit
import SwiftUI
import UIKit

/// Touch interaction mode for the Remote Desktop canvas.
enum RemoteDesktopTouchMode: String, CaseIterable, Identifiable {
  case trackpad
  case direct

  var id: String { rawValue }

  /// Default interaction mode: Trackpad on iPhone, Direct Touch on iPad.
  static var platformDefault: RemoteDesktopTouchMode {
    UIDevice.current.userInterfaceIdiom == .pad ? .direct : .trackpad
  }
}

/// Full-screen hardware-decoded Remote Desktop video canvas supporting:
/// - `AVSampleBufferDisplayLayer` (VideoToolbox H.264) with seamless JPEG fallback `UIImageView`.
/// - Pinch-to-zoom (`1.0x...4.0x`) around the pinch midpoint with bounded pan and trackpad edge-follow.
/// - Trackpad mode: nonlinear relative pointer motion, local cursor overlay pin, single-tap left click,
///   double-tap double-click, double-tap & hold drag, two-finger tap right click, two-finger scroll wheel.
/// - Direct Touch mode: direct `[0..1]` mapping for taps/drags, long-press right click, pinch zoom & two-finger pan.
struct RemoteDesktopCanvasView: UIViewRepresentable {
  let stream: RemoteDesktopStream
  let touchMode: RemoteDesktopTouchMode
  let pictureSize: CGSize?
  let fallbackImage: UIImage?
  let usingJpegFallback: Bool
  let cursor: RemoteDesktopCursorState
  let cursorIncluded: Bool
  let canControl: Bool
  let hasStickyModifiers: Bool
  @Binding var viewport: RemoteDesktopViewport

  func makeUIView(context: Context) -> RemoteDesktopCanvasUIView {
    RemoteDesktopCanvasUIView(stream: stream)
  }

  func updateUIView(_ view: RemoteDesktopCanvasUIView, context: Context) {
    view.onViewportChange = { next in
      if viewport != next { viewport = next }
    }
    view.update(
      touchMode: touchMode,
      pictureSize: pictureSize,
      fallbackImage: fallbackImage,
      usingJpegFallback: usingJpegFallback,
      cursor: cursor,
      cursorIncluded: cursorIncluded,
      canControl: canControl,
      hasStickyModifiers: hasStickyModifiers,
      viewport: viewport
    )
  }
}

final class RemoteDesktopCanvasUIView: UIView, UIGestureRecognizerDelegate {
  private let stream: RemoteDesktopStream
  private let videoContainer = UIView()
  private let fallbackImageView = UIImageView()
  private let cursorPin = RemoteDesktopCursorOverlayView()

  private var touchMode: RemoteDesktopTouchMode = .trackpad
  private var videoSize = CGSize(width: 1920, height: 1080)
  private var cursor = RemoteDesktopCursorState(x: 0.5, y: 0.5, visible: true, shape: .arrow)
  private var cursorIncluded = true
  private var canControl = false
  private var hasStickyModifiers = false
  private var viewport = RemoteDesktopViewport()

  var onViewportChange: ((RemoteDesktopViewport) -> Void)?

  // Gesture recognizers
  private lazy var singleTapGesture: UITapGestureRecognizer = {
    let g = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap(_:)))
    g.numberOfTapsRequired = 1
    g.numberOfTouchesRequired = 1
    g.delegate = self
    return g
  }()

  private lazy var doubleTapGesture: UITapGestureRecognizer = {
    let g = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
    g.numberOfTapsRequired = 2
    g.numberOfTouchesRequired = 1
    g.delegate = self
    return g
  }()

  private lazy var twoFingerTapGesture: UITapGestureRecognizer = {
    let g = UITapGestureRecognizer(target: self, action: #selector(handleTwoFingerTap(_:)))
    g.numberOfTapsRequired = 1
    g.numberOfTouchesRequired = 2
    g.delegate = self
    return g
  }()

  private lazy var oneFingerPanGesture: UIPanGestureRecognizer = {
    let g = UIPanGestureRecognizer(target: self, action: #selector(handleOneFingerPan(_:)))
    g.minimumNumberOfTouches = 1
    g.maximumNumberOfTouches = 1
    g.delegate = self
    return g
  }()

  private lazy var twoFingerPanGesture: UIPanGestureRecognizer = {
    let g = UIPanGestureRecognizer(target: self, action: #selector(handleTwoFingerPan(_:)))
    g.minimumNumberOfTouches = 2
    g.maximumNumberOfTouches = 2
    g.delegate = self
    return g
  }()

  private lazy var pinchGesture: UIPinchGestureRecognizer = {
    let g = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
    g.delegate = self
    return g
  }()

  private lazy var longPressGesture: UILongPressGestureRecognizer = {
    let g = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
    g.minimumPressDuration = 0.42
    g.numberOfTouchesRequired = 1
    g.allowableMovement = 14
    g.delegate = self
    return g
  }()

  /// Double-tap-and-hold recognizer for trackpad left-button drag/selection.
  private lazy var trackpadDragHoldGesture: UILongPressGestureRecognizer = {
    let g = UILongPressGestureRecognizer(target: self, action: #selector(handleTrackpadDoubleTapDrag(_:)))
    g.numberOfTapsRequired = 1
    g.minimumPressDuration = 0.12
    g.numberOfTouchesRequired = 1
    g.allowableMovement = 24
    g.delegate = self
    return g
  }()

  private enum TrackpadDragSource {
    case none
    case pan
    case dragHold
  }

  // Live gesture tracking state
  private var lastPanPoint: CGPoint = .zero
  private var lastPanTimestamp: TimeInterval = 0
  private var lastDragHoldPoint: CGPoint = .zero
  private var lastDragHoldTimestamp: TimeInterval = 0
  private var lastTwoFingerPoint: CGPoint = .zero
  private var pinchStartScale: Double = 1.0
  private var isPinching = false
  private var activeTrackpadDragSource: TrackpadDragSource = .none
  private var isPanTrackingTrackpad = false
  private var isDirectDragging = false
  private var isTrackpadDragging: Bool { activeTrackpadDragSource != .none }
  private var primaryTouchDownTimestamp: TimeInterval = 0
  private var primaryTouchDownPoint: CGPoint = .zero
  private var lastTapUpTimestamp: TimeInterval = 0
  private var lastTapUpPoint: CGPoint = .zero
  private let hapticLight = UIImpactFeedbackGenerator(style: .light)
  private let hapticMedium = UIImpactFeedbackGenerator(style: .medium)

  init(stream: RemoteDesktopStream) {
    self.stream = stream
    super.init(frame: .zero)
    backgroundColor = .black
    clipsToBounds = true
    isMultipleTouchEnabled = true

    videoContainer.backgroundColor = .black
    videoContainer.clipsToBounds = true
    stream.decoder.layer.videoGravity = .resizeAspect
    videoContainer.layer.addSublayer(stream.decoder.layer)

    fallbackImageView.contentMode = .scaleAspectFit
    fallbackImageView.isHidden = true
    videoContainer.addSubview(fallbackImageView)

    addSubview(videoContainer)
    addSubview(cursorPin)
    cursorPin.isUserInteractionEnabled = false

    singleTapGesture.require(toFail: doubleTapGesture)
    singleTapGesture.require(toFail: trackpadDragHoldGesture)

    addGestureRecognizer(singleTapGesture)
    addGestureRecognizer(doubleTapGesture)
    addGestureRecognizer(twoFingerTapGesture)
    addGestureRecognizer(oneFingerPanGesture)
    addGestureRecognizer(twoFingerPanGesture)
    addGestureRecognizer(pinchGesture)
    addGestureRecognizer(longPressGesture)
    addGestureRecognizer(trackpadDragHoldGesture)

    isAccessibilityElement = true
    accessibilityTraits = [.allowsDirectInteraction]
    accessibilityLabel = String(localized: "Remote desktop screen")
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func update(
    touchMode: RemoteDesktopTouchMode,
    pictureSize: CGSize?,
    fallbackImage: UIImage?,
    usingJpegFallback: Bool,
    cursor: RemoteDesktopCursorState,
    cursorIncluded: Bool,
    canControl: Bool,
    hasStickyModifiers: Bool,
    viewport: RemoteDesktopViewport
  ) {
    var needsRelayout = false
    let modeChanged = self.touchMode != touchMode
    if modeChanged {
      self.touchMode = touchMode
      trackpadDragHoldGesture.isEnabled = (touchMode == .trackpad)
      longPressGesture.isEnabled = (touchMode == .direct)
      needsRelayout = true
    }
    if modeChanged || !canControl {
      if isPanTrackingTrackpad {
        isPanTrackingTrackpad = false
        stream.endTrackpadInteraction()
      }
      if activeTrackpadDragSource != .none {
        activeTrackpadDragSource = .none
        stream.endTrackpadInteraction()
        stream.releaseHeldButtonIfNeeded()
      }
      if isDirectDragging {
        isDirectDragging = false
        stream.releaseHeldButtonIfNeeded()
      }
    }
    if let pictureSize, pictureSize.width > 0, pictureSize.height > 0, pictureSize != self.videoSize {
      self.videoSize = pictureSize
      needsRelayout = true
    }
    fallbackImageView.image = fallbackImage
    fallbackImageView.isHidden = !(usingJpegFallback && fallbackImage != nil)
    self.cursor = cursor
    self.cursorIncluded = cursorIncluded
    self.canControl = canControl
    self.hasStickyModifiers = hasStickyModifiers
    if self.viewport != viewport {
      self.viewport = viewport
      needsRelayout = true
    }
    updateCursorOverlay()
    if needsRelayout { setNeedsLayout() }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let container = RemoteDesktopViewport.Size(width: Double(bounds.width), height: Double(bounds.height))
    let video = RemoteDesktopViewport.Size(width: Double(videoSize.width), height: Double(videoSize.height))
    var clamped = viewport
    clamped.clampPan(videoSize: video, containerSize: container)
    if clamped != viewport {
      viewport = clamped
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        self.onViewportChange?(self.viewport)
      }
    }
    let rect = viewport.videoRect(videoSize: video, containerSize: container)
    let frame = CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
    videoContainer.frame = frame
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    stream.decoder.layer.frame = videoContainer.bounds
    CATransaction.commit()
    fallbackImageView.frame = videoContainer.bounds
    updateCursorOverlay()
  }

  private func updateCursorOverlay() {
    let showPin = (touchMode == .trackpad || !cursorIncluded) && cursor.visible && bounds.width > 0 && bounds.height > 0
    cursorPin.isHidden = !showPin
    guard showPin else { return }
    let container = RemoteDesktopViewport.Size(width: Double(bounds.width), height: Double(bounds.height))
    let video = RemoteDesktopViewport.Size(width: Double(videoSize.width), height: Double(videoSize.height))
    let pt = viewport.viewPoint(forNormalized: cursor.x, y: cursor.y, videoSize: video, containerSize: container)
    // Draw the pointer at its real size relative to how large the desktop is drawn on this device.
    let rect = viewport.videoRect(videoSize: video, containerSize: container)
    let scale = RemoteDesktopCursorMetrics.scale(
      videoRectWidth: rect.width,
      desktopLogicalWidth: stream.activeDisplayLogicalSize.width
    )
    cursorPin.configure(
      shape: cursor.shape,
      dragging: isTrackpadDragging,
      modifiersActive: hasStickyModifiers,
      readOnly: !canControl,
      scale: scale
    )
    cursorPin.positionHotspot(at: CGPoint(x: pt.x, y: pt.y))
  }

  // MARK: - UIGestureRecognizerDelegate

  func gestureRecognizer(
    _ gestureRecognizer: UIGestureRecognizer,
    shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
  ) -> Bool {
    let pair = Set([ObjectIdentifier(gestureRecognizer), ObjectIdentifier(otherGestureRecognizer)])
    let pinchPanPair = Set([ObjectIdentifier(pinchGesture), ObjectIdentifier(twoFingerPanGesture)])
    return pair == pinchPanPair
  }

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    super.touchesBegan(touches, with: event)
    if touches.count == 1, (event?.allTouches?.count ?? 1) == 1, let touch = touches.first {
      primaryTouchDownTimestamp = ProcessInfo.processInfo.systemUptime
      primaryTouchDownPoint = touch.location(in: self)
    }
  }

  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
    super.touchesEnded(touches, with: event)
    if touches.count == 1, let touch = touches.first {
      let now = ProcessInfo.processInfo.systemUptime
      let point = touch.location(in: self)
      let elapsed = now - primaryTouchDownTimestamp
      let moved = hypot(point.x - primaryTouchDownPoint.x, point.y - primaryTouchDownPoint.y)
      if elapsed >= 0, elapsed < 0.25, moved < 14 {
        lastTapUpTimestamp = now
        lastTapUpPoint = point
      }
    }
  }

  // MARK: - Gesture Handlers

  @objc private func handleSingleTap(_ gesture: UITapGestureRecognizer) {
    guard !isTrackpadDragging else { return }
    let point = gesture.location(in: self)
    lastTapUpTimestamp = ProcessInfo.processInfo.systemUptime
    lastTapUpPoint = point
    guard canControl else { return }
    hapticLight.impactOccurred(intensity: 0.45)

    switch touchMode {
    case .trackpad:
      stream.sendTrackpadMouseButton(.left, action: .click)
    case .direct:
      guard let norm = normalizedPoint(for: point) else { return }
      stream.sendDirectMove(x: norm.x, y: norm.y)
      stream.sendMouseButton(.left, action: .click, x: norm.x, y: norm.y)
      syncCursorOverlayFromStream()
    }
  }

  @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
    let point = gesture.location(in: self)
    guard canControl else { return }
    hapticLight.impactOccurred(intensity: 0.65)

    switch touchMode {
    case .trackpad:
      stream.sendTrackpadMouseButton(.left, action: .doubleClick)
    case .direct:
      guard let norm = normalizedPoint(for: point) else { return }
      stream.sendDirectMove(x: norm.x, y: norm.y)
      stream.sendMouseButton(.left, action: .doubleClick, x: norm.x, y: norm.y)
      syncCursorOverlayFromStream()
    }
  }

  @objc private func handleTwoFingerTap(_ gesture: UITapGestureRecognizer) {
    guard canControl else { return }
    hapticMedium.impactOccurred(intensity: 0.65)
    switch touchMode {
    case .trackpad:
      stream.sendTrackpadMouseButton(.right, action: .click)
    case .direct:
      let point = gesture.location(in: self)
      if let norm = normalizedPoint(for: point) {
        stream.sendMouseButton(.right, action: .click, x: norm.x, y: norm.y)
        syncCursorOverlayFromStream()
      } else {
        stream.sendMouseButton(.right, action: .click)
      }
    }
  }

  @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
    guard touchMode == .direct, canControl, gesture.state == .began else { return }
    let point = gesture.location(in: self)
    guard let norm = normalizedPoint(for: point) else { return }
    hapticMedium.impactOccurred(intensity: 0.8)
    stream.sendDirectMove(x: norm.x, y: norm.y)
    stream.sendMouseButton(.right, action: .click, x: norm.x, y: norm.y)
    syncCursorOverlayFromStream()
  }

  @objc private func handleTrackpadDoubleTapDrag(_ gesture: UILongPressGestureRecognizer) {
    guard touchMode == .trackpad else { return }
    let point = gesture.location(in: self)
    let now = ProcessInfo.processInfo.systemUptime

    switch gesture.state {
    case .began:
      guard canControl, activeTrackpadDragSource == .none else { return }
      activeTrackpadDragSource = .dragHold
      lastDragHoldPoint = point
      lastDragHoldTimestamp = now
      hapticMedium.impactOccurred(intensity: 0.7)
      stream.beginTrackpadInteraction()
      stream.sendTrackpadMouseButton(.left, action: .down)
      syncCursorOverlayFromStream()

    case .changed:
      guard activeTrackpadDragSource == .dragHold else { return }
      let dx = Double(point.x - lastDragHoldPoint.x)
      let dy = Double(point.y - lastDragHoldPoint.y)
      let dt = max(0.004, now - lastDragHoldTimestamp)
      lastDragHoldPoint = point
      lastDragHoldTimestamp = now
      stream.sendTrackpadMove(dx: dx, dy: dy, dt: dt, zoomScale: viewport.scale)
      autoFollowZoomedCursor()

    case .ended, .cancelled, .failed:
      guard activeTrackpadDragSource == .dragHold else { return }
      activeTrackpadDragSource = .none
      stream.endTrackpadInteraction()
      stream.sendTrackpadMouseButton(.left, action: .up, applyStickyModifiers: false)
      syncCursorOverlayFromStream()

    default:
      break
    }
  }

  @objc private func handleOneFingerPan(_ gesture: UIPanGestureRecognizer) {
    let point = gesture.location(in: self)
    let now = ProcessInfo.processInfo.systemUptime

    switch gesture.state {
    case .began:
      lastPanPoint = point
      lastPanTimestamp = now
      if !canControl { return }

      if touchMode == .trackpad {
        isPanTrackingTrackpad = true
        stream.beginTrackpadInteraction()
        // Support rapid tap-then-drag within 320ms as left-button drag with zero deadzone.
        let dtTap = now - lastTapUpTimestamp
        let dist = hypot(point.x - lastTapUpPoint.x, point.y - lastTapUpPoint.y)
        if dtTap > 0 && dtTap < 0.32 && dist < 36, activeTrackpadDragSource == .none {
          lastTapUpTimestamp = 0
          activeTrackpadDragSource = .pan
          hapticLight.impactOccurred(intensity: 0.6)
          stream.sendTrackpadMouseButton(.left, action: .down)
          syncCursorOverlayFromStream()
        }
      } else if let norm = normalizedPoint(for: point) {
        isDirectDragging = true
        stream.sendDirectMove(x: norm.x, y: norm.y)
        stream.sendMouseButton(.left, action: .down, x: norm.x, y: norm.y)
        syncCursorOverlayFromStream()
      }

    case .changed:
      let dx = Double(point.x - lastPanPoint.x)
      let dy = Double(point.y - lastPanPoint.y)
      let dt = max(0.004, now - lastPanTimestamp)
      lastPanPoint = point
      lastPanTimestamp = now

      if !canControl {
        // In read-only mode, single-finger drag pans a zoomed viewport naturally.
        if viewport.scale > 1.0 {
          applyViewportPan(dx: dx, dy: dy)
        }
        return
      }

      switch touchMode {
      case .trackpad:
        if !isPanTrackingTrackpad {
          isPanTrackingTrackpad = true
          stream.beginTrackpadInteraction()
        }
        stream.sendTrackpadMove(dx: dx, dy: dy, dt: dt, zoomScale: viewport.scale)
        autoFollowZoomedCursor()
      case .direct:
        if let norm = normalizedPoint(for: point) {
          stream.sendDirectMove(x: norm.x, y: norm.y)
          syncCursorOverlayFromStream()
        }
      }

    case .ended, .cancelled, .failed:
      if isPanTrackingTrackpad {
        isPanTrackingTrackpad = false
        stream.endTrackpadInteraction()
      }
      if activeTrackpadDragSource == .pan {
        activeTrackpadDragSource = .none
        stream.sendTrackpadMouseButton(.left, action: .up, applyStickyModifiers: false)
        syncCursorOverlayFromStream()
      }
      if isDirectDragging {
        isDirectDragging = false
        if let norm = normalizedPoint(for: point) {
          stream.sendMouseButton(.left, action: .up, x: norm.x, y: norm.y, applyStickyModifiers: false)
          syncCursorOverlayFromStream()
        } else {
          stream.sendMouseButton(.left, action: .up, applyStickyModifiers: false)
        }
      }

    default:
      break
    }
  }

  @objc private func handleTwoFingerPan(_ gesture: UIPanGestureRecognizer) {
    let point = gesture.location(in: self)
    switch gesture.state {
    case .began:
      lastTwoFingerPoint = point

    case .changed:
      let dx = Double(point.x - lastTwoFingerPoint.x)
      let dy = Double(point.y - lastTwoFingerPoint.y)
      lastTwoFingerPoint = point
      guard dx != 0 || dy != 0 else { return }

      if isPinching || !canControl || (touchMode == .direct && viewport.scale > 1.01) {
        applyViewportPan(dx: dx, dy: dy)
      } else if touchMode == .trackpad {
        // Smooth two-finger scroll wheel anchored at the virtual trackpad cursor.
        stream.sendTrackpadWheel(deltaX: dx * 1.35, deltaY: dy * 1.35)
      } else {
        // Unzoomed Direct mode two-finger scroll at the touch midpoint.
        if let norm = normalizedPoint(for: point) {
          stream.sendWheel(deltaX: dx * 1.35, deltaY: dy * 1.35, x: norm.x, y: norm.y)
        } else {
          stream.sendWheel(deltaX: dx * 1.35, deltaY: dy * 1.35)
        }
      }

    case .ended, .cancelled, .failed:
      break

    default:
      break
    }
  }

  @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
    let container = RemoteDesktopViewport.Size(width: Double(bounds.width), height: Double(bounds.height))
    let video = RemoteDesktopViewport.Size(width: Double(videoSize.width), height: Double(videoSize.height))
    let center = gesture.location(in: self)
    let anchor = RemoteDesktopViewport.Point(x: Double(center.x), y: Double(center.y))

    switch gesture.state {
    case .began:
      pinchStartScale = viewport.scale
      isPinching = false

    case .changed:
      if !isPinching && abs(gesture.scale - 1.0) > 0.04 {
        isPinching = true
      }
      guard isPinching else { return }
      var next = viewport
      next.zoom(
        to: pinchStartScale * Double(gesture.scale),
        anchor: anchor,
        videoSize: video,
        containerSize: container
      )
      commitViewport(next)

    case .ended, .cancelled, .failed:
      isPinching = false

    default:
      break
    }
  }

  // MARK: - Coordinate Helpers

  private func normalizedPoint(for point: CGPoint) -> RemoteDesktopViewport.Point? {
    let container = RemoteDesktopViewport.Size(width: Double(bounds.width), height: Double(bounds.height))
    let video = RemoteDesktopViewport.Size(width: Double(videoSize.width), height: Double(videoSize.height))
    return viewport.normalizedPoint(
      for: RemoteDesktopViewport.Point(x: Double(point.x), y: Double(point.y)),
      videoSize: video,
      containerSize: container,
      clampToBounds: true
    )
  }

  private func applyViewportPan(dx: Double, dy: Double) {
    let container = RemoteDesktopViewport.Size(width: Double(bounds.width), height: Double(bounds.height))
    let video = RemoteDesktopViewport.Size(width: Double(videoSize.width), height: Double(videoSize.height))
    var next = viewport
    next.pan(dx: dx, dy: dy, videoSize: video, containerSize: container)
    commitViewport(next)
  }

  private func syncCursorOverlayFromStream() {
    cursor = stream.cursor
    updateCursorOverlay()
  }

  private func autoFollowZoomedCursor() {
    cursor = stream.cursor
    guard viewport.scale > 1.0 else {
      updateCursorOverlay()
      return
    }
    let container = RemoteDesktopViewport.Size(width: Double(bounds.width), height: Double(bounds.height))
    let video = RemoteDesktopViewport.Size(width: Double(videoSize.width), height: Double(videoSize.height))
    var next = viewport
    next.autoPanToKeepCursorVisible(
      cursorX: cursor.x,
      cursorY: cursor.y,
      videoSize: video,
      containerSize: container
    )
    if next != viewport {
      commitViewport(next)
    } else {
      updateCursorOverlay()
    }
  }

  private func commitViewport(_ next: RemoteDesktopViewport) {
    viewport = next
    setNeedsLayout()
    layoutIfNeeded()
    onViewportChange?(next)
  }
}

/// Crisp high-contrast local cursor overlay rendered at the projected trackpad hotspot so pointer
/// movement has zero perceived network latency even over cellular relays.
private final class RemoteDesktopCursorOverlayView: UIView {
  private let shapeLayer = CAShapeLayer()
  private let ringLayer = CAShapeLayer()
  private var currentShape: RemoteDesktopCursorState.Shape = .arrow
  private var currentScale: Double = 1

  override init(frame: CGRect) {
    super.init(frame: CGRect(x: 0, y: 0, width: 32, height: 32))
    isOpaque = false
    backgroundColor = .clear

    ringLayer.fillColor = UIColor.clear.cgColor
    ringLayer.isHidden = true
    layer.addSublayer(ringLayer)

    shapeLayer.fillColor = UIColor(white: 0.08, alpha: 0.94).cgColor
    shapeLayer.strokeColor = UIColor.white.cgColor
    shapeLayer.lineJoin = .round
    shapeLayer.lineCap = .round
    shapeLayer.shadowColor = UIColor.black.cgColor
    shapeLayer.shadowOpacity = 0.45
    layer.addSublayer(shapeLayer)

    rebuildPath(for: .arrow)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func configure(
    shape: RemoteDesktopCursorState.Shape,
    dragging: Bool,
    modifiersActive: Bool,
    readOnly: Bool,
    scale: Double
  ) {
    let factor = RemoteDesktopCursorMetrics.clamp(scale)
    if currentShape != shape || currentScale != factor {
      currentShape = shape
      currentScale = factor
      rebuildPath(for: shape)
    }
    alpha = readOnly ? 0.55 : 1.0
    if dragging || modifiersActive {
      ringLayer.isHidden = false
      let ringColor = dragging ? UIColor(Palette.switchOn) : UIColor(Palette.paneYou)
      ringLayer.strokeColor = ringColor.withAlphaComponent(0.9).cgColor
      ringLayer.fillColor = ringColor.withAlphaComponent(0.18).cgColor
      let radius = (dragging ? 13 : 11) * CGFloat(factor)
      let hotspot = RemoteDesktopCursorMetrics.artHotspot(for: shape)
      ringLayer.lineWidth = CGFloat(RemoteDesktopCursorMetrics.lineWidth(base: 2.0, scale: factor))
      ringLayer.path =
        UIBezierPath(
          ovalIn: CGRect(
            x: hotspot.x * factor - radius,
            y: hotspot.y * factor - radius,
            width: radius * 2,
            height: radius * 2
          )
        ).cgPath
    } else {
      ringLayer.isHidden = true
    }
  }

  func positionHotspot(at point: CGPoint) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    let rect = RemoteDesktopCursorMetrics.frame(
      hotspotAt: RemoteDesktopViewport.Point(x: Double(point.x), y: Double(point.y)),
      shape: currentShape,
      scale: currentScale
    )
    frame = CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
    CATransaction.commit()
  }

  private func rebuildPath(for shape: RemoteDesktopCursorState.Shape) {
    let path = UIBezierPath()
    switch shape {
    case .arrow, .pointingHand:
      path.move(to: CGPoint(x: 6, y: 5))
      path.addLine(to: CGPoint(x: 6, y: 24))
      path.addLine(to: CGPoint(x: 11.2, y: 19.4))
      path.addLine(to: CGPoint(x: 14.5, y: 26))
      path.addLine(to: CGPoint(x: 17.4, y: 24.6))
      path.addLine(to: CGPoint(x: 14.2, y: 18.2))
      path.addLine(to: CGPoint(x: 20.4, y: 18.2))
      path.close()
      shapeLayer.fillColor = UIColor(white: 0.08, alpha: 0.94).cgColor

    case .ibeam:
      path.move(to: CGPoint(x: 12, y: 6))
      path.addLine(to: CGPoint(x: 20, y: 6))
      path.move(to: CGPoint(x: 16, y: 6))
      path.addLine(to: CGPoint(x: 16, y: 26))
      path.move(to: CGPoint(x: 12, y: 26))
      path.addLine(to: CGPoint(x: 20, y: 26))
      shapeLayer.fillColor = UIColor.clear.cgColor

    case .crosshair:
      path.move(to: CGPoint(x: 16, y: 6))
      path.addLine(to: CGPoint(x: 16, y: 26))
      path.move(to: CGPoint(x: 6, y: 16))
      path.addLine(to: CGPoint(x: 26, y: 16))
      shapeLayer.fillColor = UIColor.clear.cgColor

    case .resizeHorizontal:
      path.move(to: CGPoint(x: 6, y: 16))
      path.addLine(to: CGPoint(x: 26, y: 16))
      path.move(to: CGPoint(x: 10, y: 12))
      path.addLine(to: CGPoint(x: 6, y: 16))
      path.addLine(to: CGPoint(x: 10, y: 20))
      path.move(to: CGPoint(x: 22, y: 12))
      path.addLine(to: CGPoint(x: 26, y: 16))
      path.addLine(to: CGPoint(x: 22, y: 20))
      shapeLayer.fillColor = UIColor.clear.cgColor

    case .resizeVertical:
      path.move(to: CGPoint(x: 16, y: 6))
      path.addLine(to: CGPoint(x: 16, y: 26))
      path.move(to: CGPoint(x: 12, y: 10))
      path.addLine(to: CGPoint(x: 16, y: 6))
      path.addLine(to: CGPoint(x: 20, y: 10))
      path.move(to: CGPoint(x: 12, y: 22))
      path.addLine(to: CGPoint(x: 16, y: 26))
      path.addLine(to: CGPoint(x: 20, y: 22))
      shapeLayer.fillColor = UIColor.clear.cgColor
    }
    // The art is drawn at scale 1 on a 32 pt grid; scale it, keeping lines crisp at small sizes.
    let factor = CGFloat(currentScale)
    path.apply(CGAffineTransform(scaleX: factor, y: factor))
    shapeLayer.lineWidth = CGFloat(RemoteDesktopCursorMetrics.lineWidth(base: 1.6, scale: currentScale))
    shapeLayer.shadowRadius = 3 * factor
    shapeLayer.shadowOffset = CGSize(width: 0, height: 1.5 * factor)
    shapeLayer.path = path.cgPath
  }
}
