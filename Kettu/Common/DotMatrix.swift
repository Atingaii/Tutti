import SwiftUI

/// The running turn's 3 by 3 dots in the fox orange, which act out what the turn is doing as on
/// the desktop: commands chase round the edge, thinking twinkles, reading scans rows, searching
/// sweeps, editing swaps a checkerboard, fetching spreads out, compacting draws in and writing
/// fills in reading order. Only opacity moves; with Reduce Motion each holds its first frame.
struct DotMatrix: View {
  enum Phase: CaseIterable { case chase, think, read, search, edit, fetch, compact, write }

  var phase: Phase = .chase
  /// The side of the square the nine dots fill.
  var size: CGFloat = 16
  /// Dot tint; defaults to Kettu's fox orange, or secondary ink for calm background/waiting work.
  var tint: Color = Palette.fox
  /// 是否处于在线实时运行态；离线缓存态为 `false`，以静态淡灰九点阵展示。
  var live: Bool = true
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let loop = Self.loops[phase]!
    LoopDots(
      dots: live ? loop.dots : Self.still, color: live ? tint : Palette.faint, period: loop.period,
      eased: loop.eased, moves: live && !reduceMotion
    )
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }

  private struct Loop {
    let period: Double
    let eased: Bool
    let dots: [LoopDots.Dot]
  }

  /// Each phase's nine dots on the drafts' 12-point grid, made once.
  private static let loops: [Phase: Loop] = Dictionary(
    uniqueKeysWithValues: Phase.allCases.map { phase in
      let table = Self.table(phase)
      let dots = (0..<9).map { (index: Int) -> LoopDots.Dot in
        let (keys, start) = table.dot(index % 3, index / 3)
        guard let frames = keys?.frames else { return LoopDots.Dot(frame: frame(index), rest: 0.22) }
        // A delay of (start - 1) periods: at time 0 the dot is already (1 - start) into its loop.
        let shift = (1 - start).truncatingRemainder(dividingBy: 1)
        return LoopDots.Dot(
          frame: frame(index), rest: value(frames, at: shift, eased: table.eased), values: frames.map(\.1),
          times: frames.map(\.0), shift: shift)
      }
      return (phase, Loop(period: table.period, eased: table.eased, dots: dots))
    })

  /// The dots of a computer that is away: gray and even.
  private static let still = (0..<9).map { LoopDots.Dot(frame: frame($0), rest: 0.45) }

  private static func frame(_ index: Int) -> CGRect {
    CGRect(
      x: (2 + Double(index % 3) * 4 - 1.4) / 12, y: (2 + Double(index / 3) * 4 - 1.4) / 12, width: 2.8 / 12,
      height: 2.8 / 12)
  }

  private enum Keys {
    case trail, twinkle, swap, edge, mid, fill

    var frames: [(Double, Double)] {
      switch self {
      case .trail: trailFrames
      case .twinkle: twinkleFrames
      case .swap: swapFrames
      case .edge: edgeFrames
      case .mid: midFrames
      case .fill: fillFrames
      }
    }
  }

  /// The nine dots of a chase, row by row, where `rounds` have gone by since it began.
  static func chase(at rounds: Double) -> [Double] {
    let table = table(.chase)
    return (0..<9).map { index in
      let (keys, start) = table.dot(index % 3, index / 3)
      guard let frames = keys?.frames else { return 0.22 }
      return value(frames, at: (rounds + 1 - start).truncatingRemainder(dividingBy: 1), eased: table.eased)
    }
  }

  private static let ring = [0, 1, 2, 7, -1, 3, 6, 5, 4]
  private static let twinkle = [0, 0.53, 0.21, 0.78, 0.37, 0.91, 0.12, 0.66, 0.45]

  /// The desktop's table: each phase's period, easing, and a dot's keyframes, nil for one that holds
  /// still, with where in the loop it starts.
  private static func table(
    _ phase: Phase
  ) -> (period: Double, eased: Bool, dot: (_ x: Int, _ y: Int) -> (Keys?, Double)) {
    let hyp = { (x: Int, y: Int) in hypot(Double(x - 1), Double(y - 1)) }
    return switch phase {
    case .chase:
      (0.96, false, { x, y in ring[y * 3 + x] < 0 ? (nil, 0) : (.trail, Double(ring[y * 3 + x]) / 8) })
    case .think: (2, true, { x, y in (.twinkle, 1 - twinkle[y * 3 + x]) })
    case .read: (1.5, false, { x, y in (.trail, (Double(y) * 1.2 + Double(x) * 0.3) / 3.6) })
    case .search: (1.6, false, { x, _ in x == 1 ? (.mid, 0) : (.edge, Double(x) / 4) })
    case .edit: (1.4, true, { x, y in (.swap, (x + y) % 2 == 1 ? 0.5 : 0) })
    case .fetch: (1.2, false, { x, y in (.trail, hyp(x, y) / 2.6) })
    case .compact: (1.2, false, { x, y in (.trail, (2.0.squareRoot() - hyp(x, y)) / 2.6) })
    case .write: (1.8, false, { x, y in (.fill, Double(y * 3 + x) * 0.05) })
    }
  }

  fileprivate static let trailFrames: [(Double, Double)] = [(0, 1), (0.4, 0.22), (1, 0.22)]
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

  /// The opacity `p` of the way through a loop of `frames`, for a dot that holds still.
  private static func value(_ frames: [(Double, Double)], at p: Double, eased: Bool) -> Double {
    for index in 1..<frames.count {
      let b = frames[index]
      if p <= b.0 {
        let a = frames[index - 1]
        var f = b.0 > a.0 ? (p - a.0) / (b.0 - a.0) : 1
        if eased { f = f * f * (3 - 2 * f) }
        return a.1 + (b.1 - a.1) * f
      }
    }
    return frames.last?.1 ?? 0.22
  }
}
