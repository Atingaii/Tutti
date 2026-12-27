import Foundation

/// Size and placement math for the local cursor overlay drawn over the remote picture.
///
/// The overlay art is authored on a 32 pt grid at the size of a real desktop pointer (the arrow is
/// about 14 x 21 pt). The overlay follows how large the desktop is drawn on the phone, so a whole
/// screen squeezed onto a phone gets a small pointer and a zoomed-in view gets a bigger one,
/// bounded so it stays visible on one end and does not cover the picture on the other.
public enum RemoteDesktopCursorMetrics {
  /// Side of the square art grid, in points, at scale 1.
  public static let artSide: Double = 32
  /// Smallest overlay scale: the arrow stays about 8.4 x 12.6 pt, still easy to find and aim.
  public static let minScale: Double = 0.6
  /// Largest overlay scale: the arrow stops growing at about 17.5 x 26 pt when zoomed in far.
  public static let maxScale: Double = 1.25
  /// Thinnest stroke drawn for the outline and ring so lines stay crisp at small scales.
  public static let minLineWidth: Double = 1.0

  /// Overlay scale for a desktop that is `desktopLogicalWidth` points wide on the host and is
  /// drawn `videoRectWidth` points wide on this device (zoom included).
  ///
  /// The result moves half as fast as the picture's own ratio: a phone usually draws a desktop at
  /// 0.2 to 0.5 of its size, where a true-to-life pointer (4 to 10 pt tall) would be too small to
  /// see and would sit on the floor no matter how far the user zooms. `1` is the real pointer size;
  /// the result is clamped to `minScale...maxScale`. Invalid input falls back to `1`.
  public static func scale(videoRectWidth: Double, desktopLogicalWidth: Double) -> Double {
    guard videoRectWidth.isFinite, desktopLogicalWidth.isFinite, videoRectWidth > 0, desktopLogicalWidth > 0
    else { return clamp(1) }
    return clamp(0.5 + 0.5 * videoRectWidth / desktopLogicalWidth)
  }

  /// Clamps `value` to `minScale...maxScale`.
  public static func clamp(_ value: Double) -> Double {
    guard value.isFinite else { return 1 }
    return min(maxScale, max(minScale, value))
  }

  /// Hotspot inside the art grid at scale 1: the tip of the arrow, the center of the other shapes.
  public static func artHotspot(for shape: RemoteDesktopCursorState.Shape) -> (x: Double, y: Double) {
    switch shape {
    case .arrow, .pointingHand: (6, 5)
    case .ibeam, .crosshair, .resizeHorizontal, .resizeVertical: (16, 16)
    }
  }

  /// Frame of the overlay view that puts the shape's hotspot exactly on `point`.
  public static func frame(
    hotspotAt point: RemoteDesktopViewport.Point,
    shape: RemoteDesktopCursorState.Shape,
    scale: Double
  ) -> RemoteDesktopViewport.Rect {
    let factor = clamp(scale)
    let hotspot = artHotspot(for: shape)
    let side = artSide * factor
    return RemoteDesktopViewport.Rect(
      x: point.x - hotspot.x * factor,
      y: point.y - hotspot.y * factor,
      width: side,
      height: side
    )
  }

  /// Stroke width for a line that is `base` points wide at scale 1, never thinner than `minLineWidth`.
  public static func lineWidth(base: Double, scale: Double) -> Double {
    max(minLineWidth, base * clamp(scale))
  }
}
