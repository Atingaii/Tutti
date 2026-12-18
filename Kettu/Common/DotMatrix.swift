import SwiftUI

/// The running turn's 3 by 3 dots in the fox orange, which act out what the turn is doing as on
/// the desktop: commands chase round the edge, thinking twinkles, reading scans rows, searching
/// sweeps, editing swaps a checkerboard, fetching spreads out, compacting draws in and writing
/// fills in reading order. Only opacity moves; with Reduce Motion each holds its first frame.
struct DotMatrix: View {
  enum Phase { case chase, think, read, search, edit, fetch, compact, write }

  var phase: Phase = .chase
  /// The side of the square the nine dots fill.
  var size: CGFloat = 16
  /// Dot tint; defaults to Kettu's fox orange, or secondary ink for calm background/waiting work.
  var tint: Color = Palette.fox
  /// 是否处于在线实时运行态；离线缓存态为 `false`，以静态淡灰九点阵展示并停用帧循环。
  var live: Bool = true
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Group {
      if !live || reduceMotion {
        canvas(at: 0)
      } else {
        // 以 20fps 驱动点阵呼吸，视觉节奏与高刷一致但大幅降低 ProMotion 120Hz 下的主线程/GPU 负载。
        TimelineView(.periodic(from: .now, by: 0.05)) { context in
          canvas(at: context.date.timeIntervalSinceReferenceDate)
        }
      }
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }

  /// One draw for all nine dots, on the drafts' 12-point grid.
  private func canvas(at t: TimeInterval) -> some View {
    Canvas { context, canvasSize in
      let scale = canvasSize.width / 12
      let color = live ? tint : Palette.faint
      for index in 0..<9 {
        let x = index % 3
        let y = index / 3
        let rect = CGRect(
          x: (2 + Double(x) * 4 - 1.4) * scale, y: (2 + Double(y) * 4 - 1.4) * scale, width: 2.8 * scale,
          height: 2.8 * scale)
        let alpha = live ? Self.opacity(phase, x: x, y: y, at: t) : 0.45
        context.fill(Path(ellipseIn: rect), with: .color(color.opacity(alpha)))
      }
    }
  }

  private enum Keys { case trail, twinkle, swap, edge, mid, fill }

  private static let ring = [0, 1, 2, 7, -1, 3, 6, 5, 4]
  private static let twinkle = [0, 0.53, 0.21, 0.78, 0.37, 0.91, 0.12, 0.66, 0.45]

  /// The desktop's table: each phase's period, easing, keyframes and where in the loop a dot starts.
  static func opacity(_ phase: Phase, x: Int, y: Int, at t: TimeInterval) -> Double {
    let hyp = hypot(Double(x - 1), Double(y - 1))
    let index = y * 3 + x
    if phase == .chase && ring[index] < 0 { return 0.22 }
    let (period, eased, keys, start): (Double, Bool, Keys, Double) =
      switch phase {
      case .chase: (0.96, false, .trail, Double(ring[index]) / 8)
      case .think: (2, true, .twinkle, (1 - twinkle[index]).truncatingRemainder(dividingBy: 1))
      case .read: (1.5, false, .trail, (Double(y) * 1.2 + Double(x) * 0.3) / 3.6)
      case .search: x == 1 ? (1.6, false, .mid, 0) : (1.6, false, .edge, Double(x) / 4)
      case .edit: (1.4, true, .swap, (x + y) % 2 == 1 ? 0.5 : 0)
      case .fetch: (1.2, false, .trail, hyp / 2.6)
      case .compact: (1.2, false, .trail, (2.0.squareRoot() - hyp) / 2.6)
      case .write: (1.8, false, .fill, Double(index) * 0.05)
      }
    // A delay of (start - 1) periods: at time 0 the dot is already (1 - start) into its loop.
    var p = (t / period + 1 - start).truncatingRemainder(dividingBy: 1)
    if p < 0 { p += 1 }
    return value(keys, at: p, eased: eased)
  }

  private static let trailFrames: [(Double, Double)] = [(0, 1), (0.4, 0.22), (1, 0.22)]
  private static let twinkleFrames: [(Double, Double)] = [(0, 0.22), (0.15, 1), (0.3, 0.22), (1, 0.22)]
  private static let swapFrames: [(Double, Double)] = [(0, 0.22), (0.5, 1), (1, 0.22)]
  private static let edgeFrames: [(Double, Double)] = [
    (0, 1), (0.125, 0.74), (0.25, 0.22), (0.75, 0.22), (0.875, 0.74), (1, 1),
  ]
  private static let midFrames: [(Double, Double)] = [
    (0, 0.22), (0.125, 0.36), (0.25, 1), (0.375, 0.36), (0.5, 0.22), (0.625, 0.36), (0.75, 1), (0.875, 0.36),
    (1, 0.22),
  ]
  private static let fillFrames: [(Double, Double)] = [(0, 1), (0.55, 1), (0.62, 0.22), (1, 0.22)]

  private static func value(_ keys: Keys, at p: Double, eased: Bool) -> Double {
    let frames: [(Double, Double)] =
      switch keys {
      case .trail: trailFrames
      case .twinkle: twinkleFrames
      case .swap: swapFrames
      case .edge: edgeFrames
      case .mid: midFrames
      case .fill: fillFrames
      }
    for index in 1..<frames.count {
      let b = frames[index]
      if p <= b.0 {
        let a = frames[index - 1]
        var f = b.0 > a.0 ? (p - a.0) / (b.0 - a.0) : 1
        // CSS ease-in-out, close enough as a smoothstep, applies within each keyframe span.
        if eased { f = f * f * (3 - 2 * f) }
        return a.1 + (b.1 - a.1) * f
      }
    }
    return frames.last?.1 ?? 0.22
  }
}
