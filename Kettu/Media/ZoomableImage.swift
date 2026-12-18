import SwiftUI
import UIKit

/// A picture that fits the space and zooms with a pinch or a double tap, panning when zoomed:
/// the system scroll view's own zooming.
struct ZoomableImage: UIViewRepresentable {
  let image: UIImage
  let label: String
  /// A zoom asked for by buttons beside the picture, done once per new value.
  var command: ZoomCommand?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func makeUIView(context: Context) -> ZoomingScrollView { ZoomingScrollView() }

  func updateUIView(_ view: ZoomingScrollView, context: Context) {
    view.show(image, label: label)
    view.animates = !reduceMotion
    if let command, command.id != view.lastCommand {
      view.lastCommand = command.id
      view.perform(command.action)
    }
  }
}

/// A zoom a button asks a zoomable picture for.
struct ZoomCommand: Equatable {
  enum Action { case zoomIn, zoomOut, fit }

  let id = UUID()
  let action: Action
}

final class ZoomingScrollView: UIScrollView, UIScrollViewDelegate {
  private static let zoomTolerance: CGFloat = 0.01

  private let imageView = UIImageView()
  private var fittedFor: CGSize = .zero
  var animates = true
  var lastCommand: UUID?
  /// Called once an active zoom, pan, or deceleration gesture finishes.
  var onInteractionEnded: (() -> Void)?

  var isZoomed: Bool {
    zoomScale > minimumZoomScale + Self.zoomTolerance
  }

  var isInteracting: Bool {
    isZooming || isZoomBouncing || isDragging || isDecelerating
  }

  init() {
    super.init(frame: .zero)
    delegate = self
    minimumZoomScale = 1
    maximumZoomScale = 4
    showsHorizontalScrollIndicator = false
    showsVerticalScrollIndicator = false
    contentInsetAdjustmentBehavior = .never
    decelerationRate = .fast
    imageView.isAccessibilityElement = true
    imageView.accessibilityTraits = .image
    addSubview(imageView)
    let doubleTap = UITapGestureRecognizer(target: self, action: #selector(zoomOnDoubleTap))
    doubleTap.numberOfTapsRequired = 2
    addGestureRecognizer(doubleTap)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  func show(_ image: UIImage, label: String) {
    imageView.accessibilityLabel = label
    guard imageView.image !== image else { return }
    imageView.image = image
    zoomScale = minimumZoomScale
    fittedFor = .zero
    contentOffset = .zero
    if bounds.width > 0, bounds.height > 0 {
      layoutImageIfNeeded()
    } else {
      setNeedsLayout()
    }
  }

  /// Resets zoom back to the fitted state, used when an off-screen page leaves the viewport.
  func resetZoom(animated: Bool = false) {
    guard isZoomed || abs(zoomScale - minimumZoomScale) > 0.001 else { return }
    setZoomScale(minimumZoomScale, animated: animated)
    if !animated {
      layoutImageIfNeeded()
      contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top)
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard bounds.width > 0, bounds.height > 0 else { return }
    layoutImageIfNeeded()
  }

  private func layoutImageIfNeeded() {
    guard bounds.width > 0, bounds.height > 0, let image = imageView.image, image.size.width > 0,
      image.size.height > 0
    else { return }
    // The fitted size is laid out once per viewport size while unzoomed; active zoom stays intact
    // across bar-height updates, safe-area changes, and rotations.
    var refitted = false
    if !isZoomed, !isZooming, fittedFor != bounds.size {
      if zoomScale != minimumZoomScale {
        zoomScale = minimumZoomScale
      }
      imageView.transform = .identity
      let scale = min(bounds.width / image.size.width, bounds.height / image.size.height)
      let fittedSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
      imageView.frame = CGRect(origin: .zero, size: fittedSize)
      contentSize = fittedSize
      fittedFor = bounds.size
      refitted = true
    }
    center()
    if refitted {
      contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top)
    }
  }

  // At the fitted size there is nothing to pan, so a drag goes to the pages and to the viewer's
  // swipe down, which this scroll view would otherwise take.
  override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
    if gestureRecognizer === panGestureRecognizer && !isZoomed { return false }
    return super.gestureRecognizerShouldBegin(gestureRecognizer)
  }

  func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

  func scrollViewDidZoom(_ scrollView: UIScrollView) { center() }

  func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
    if !isZoomed {
      layoutImageIfNeeded()
    } else {
      center()
    }
    if !isInteracting {
      onInteractionEnded?()
    }
  }

  func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
    if !decelerate, !isInteracting {
      onInteractionEnded?()
    }
  }

  func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
    if !isInteracting {
      onInteractionEnded?()
    }
  }

  private func center() {
    let x = max(0, (bounds.width - contentSize.width) / 2)
    let y = max(0, (bounds.height - contentSize.height) / 2)
    let next = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
    if abs(contentInset.top - next.top) > 0.5 || abs(contentInset.left - next.left) > 0.5
      || abs(contentInset.bottom - next.bottom) > 0.5 || abs(contentInset.right - next.right) > 0.5
    {
      contentInset = next
    }
  }

  func perform(_ action: ZoomCommand.Action) {
    switch action {
    case .zoomIn: setZoomScale(min(maximumZoomScale, zoomScale * 1.5), animated: animates)
    case .zoomOut: setZoomScale(max(minimumZoomScale, zoomScale / 1.5), animated: animates)
    case .fit: setZoomScale(minimumZoomScale, animated: animates)
    }
  }

  @objc private func zoomOnDoubleTap(_ gesture: UITapGestureRecognizer) {
    if isZoomed {
      setZoomScale(minimumZoomScale, animated: animates)
      return
    }
    guard bounds.width > 0, bounds.height > 0, imageView.bounds.width > 0, imageView.bounds.height > 0 else { return }
    let rawPoint = gesture.location(in: imageView)
    let point = CGPoint(
      x: min(max(0, rawPoint.x), imageView.bounds.width),
      y: min(max(0, rawPoint.y), imageView.bounds.height))
    let scale = min(maximumZoomScale, 2.5)
    let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
    zoom(
      to: CGRect(origin: CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2), size: size),
      animated: animates)
  }
}
