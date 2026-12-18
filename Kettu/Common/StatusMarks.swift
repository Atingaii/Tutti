import KettuKit
import SwiftUI

// The status marks, one drawing each, used everywhere (Home's rows, the session, the island, the
// widgets and notifications draw these and no others): the running dot matrix (`DotMatrix`), the
// waiting dot, the plan ring with n/m, the workflow ring (`TaskRing`), the limit ring and the
// concentric plan rings, the context pie, the green check and the orange count.

/// A ring filled clockwise from the top to `share` in `color`, over the kit's ring track.
struct ProgressRing: View {
  let share: Double
  let color: Color
  var size: CGFloat = 16
  /// The kit's default: a seventh of the size, at least 2 points.
  var width: CGFloat?

  var body: some View {
    let line = width ?? max(2, size / 7)
    ZStack {
      Circle().stroke(Palette.ringTrack, lineWidth: line)
      Circle()
        .trim(from: 0, to: min(max(share, 0), 1))
        .stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round))
        .rotationEffect(.degrees(-90))
        .animation(.easeOut(duration: 0.3), value: share)
    }
    .padding(line / 2)
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }
}

/// A plan limit's ring: blue under 70% used, amber from 70%, red from 90% or used up.
struct LimitRing: View {
  let percent: Int
  var level: PlanLimit.Level?
  var size: CGFloat = 16
  var width: CGFloat?
  var showRemaining = false

  init(
    percent: Int, level: PlanLimit.Level? = nil, size: CGFloat = 16, width: CGFloat? = nil,
    showRemaining: Bool = false
  ) {
    self.percent = percent
    self.level = level
    self.size = size
    self.width = width
    self.showRemaining = showRemaining
  }

  init(window: CardWindow, size: CGFloat = 16, width: CGFloat? = nil, showRemaining: Bool = false) {
    self.init(
      percent: window.reached ? 100 : window.percent, level: window.level, size: size, width: width,
      showRemaining: showRemaining)
  }

  var body: some View {
    let level = level ?? (percent >= 90 ? .bad : percent >= 70 ? .warn : .ok)
    let color =
      switch level {
      case .ok: Palette.limitOk
      case .warn: Palette.limitWarn
      case .bad: Palette.limitBad
      }
    let display = showRemaining ? max(0, 100 - min(100, max(0, percent))) : min(100, max(0, percent))
    ProgressRing(share: Double(display) / 100, color: color, size: size, width: width)
  }
}

/// An account's windows as concentric limit rings, the longest window outermost.
struct PlanRings: View {
  let windows: [CardWindow]
  var size: CGFloat = 56
  var stroke: CGFloat = 5
  var gap: CGFloat = 2.5
  var showRemaining = false

  var body: some View {
    ZStack {
      ForEach(Array(windows.enumerated()), id: \.offset) { index, window in
        let inset = CGFloat(index) * (stroke + gap)
        LimitRing(window: window, size: size - inset * 2, width: stroke, showRemaining: showRemaining)
      }
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }
}

/// Where the plan's turn is: its current step breathes only while the turn runs, holds still while
/// it waits for the user, and the whole ring turns gray once the turn ends with steps left.
enum PlanPhase {
  case running, waiting, ended

  init(_ status: SessionStatus) {
    switch status {
    case .running: self = .running
    case .awaitingPermission: self = .waiting
    default: self = .ended
    }
  }
}

struct PlanProgressRing: View {
  private enum Segment {
    case done, active, todo
  }

  private let segments: [Segment]
  private let phase: PlanPhase
  private let size: CGFloat
  private let width: CGFloat?
  private let accented: Bool
  private let track: Color

  init(
    items: [PlanItem],
    phase: PlanPhase = .running,
    size: CGFloat = 15,
    width: CGFloat? = nil,
    accented: Bool = false,
    track: Color = Palette.ringTrack
  ) {
    let activeIndex: Int? =
      phase == .ended
      ? nil
      : (items.firstIndex { $0.status == .inProgress } ?? items.firstIndex { $0.status == .pending })
    if items.isEmpty {
      segments = [.todo]
    } else {
      segments = items.enumerated().map { index, item in
        if item.status == .completed { return .done }
        if index == activeIndex { return .active }
        return .todo
      }
    }
    self.phase = phase
    self.size = size
    self.width = width
    self.accented = accented
    self.track = track
  }

  init(
    done: Int,
    total: Int,
    currentStep: Int? = nil,
    phase: PlanPhase = .running,
    size: CGFloat = 15,
    width: CGFloat? = nil,
    accented: Bool = false,
    track: Color = Palette.ringTrack
  ) {
    let count = max(total, 1)
    let clampedDone = min(max(done, 0), count)
    let activeIndex: Int?
    if phase == .ended || clampedDone >= count {
      activeIndex = nil
    } else if let currentStep {
      activeIndex = min(max(currentStep - 1, clampedDone), count - 1)
    } else {
      activeIndex = clampedDone
    }
    segments = (0..<count).map { index in
      if index < clampedDone { return .done }
      if index == activeIndex { return .active }
      return .todo
    }
    self.phase = phase
    self.size = size
    self.width = width
    self.accented = accented
    self.track = track
  }

  private var allDone: Bool {
    !segments.isEmpty && segments.allSatisfy { $0 == .done }
  }

  private func segmentColor(_ segment: Segment) -> Color {
    if accented {
      switch segment {
      case .done: return .primary
      case .active: return .primary.opacity(0.48)
      case .todo: return .primary.opacity(0.20)
      }
    }
    if phase == .ended && !allDone {
      return segment == .done ? Palette.ink3 : track
    }
    switch segment {
    case .done: return Palette.ok
    case .active: return Palette.paneAgent
    case .todo: return track
    }
  }

  var body: some View {
    let line = width ?? max(2, size / 7)
    let count = max(segments.count, 1)
    let step = 1.0 / Double(count)
    let circumference = Double.pi * Double(max(1, size - line))
    let segArc = circumference / Double(count)
    let segmented = count >= 2 && count <= 12 && segArc >= Double(line) + 2.0
    let gap = segmented ? min(Double(line + 1.5) / circumference, step * 0.42) : 0

    ZStack {
      if count == 1 {
        Circle()
          .stroke(segmentColor(segments[0]), lineWidth: line)
      } else if segmented {
        ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
          let from = Double(index) * step + gap / 2
          let to = Double(index + 1) * step - gap / 2
          Circle()
            .trim(from: from, to: to)
            .stroke(segmentColor(segment), style: StrokeStyle(lineWidth: line, lineCap: .round))
            .rotationEffect(.degrees(-90))
        }
      } else {
        Circle().stroke(segmentColor(.todo), lineWidth: line)
        ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
          if segment != .todo {
            Circle()
              .trim(from: Double(index) * step, to: Double(index + 1) * step)
              .stroke(segmentColor(segment), style: StrokeStyle(lineWidth: line, lineCap: .butt))
              .rotationEffect(.degrees(-90))
          }
        }
      }
    }
    .padding(line / 2)
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }
}

/// How full the context is, as a pie on a disc tinted in its color: green below half, blue to
/// 79%, orange to 94% and red from 95%.
struct ContextPie: View {
  let share: Double
  var size: CGFloat = 16

  static func color(_ share: Double) -> Color {
    let percent = (share * 100).rounded()
    if percent >= 95 { return Palette.usageRed }
    if percent >= 80 { return Palette.usageOrange }
    if percent >= 50 { return Palette.usageBlue }
    return Palette.usageGreen
  }

  var body: some View {
    let color = Self.color(share)
    ZStack {
      Circle().fill(color.opacity(0.16))
      PieWedge(fraction: min(1, max(0, share))).fill(color)
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }
}

nonisolated struct PieWedge: Shape {
  var fraction: Double

  func path(in rect: CGRect) -> Path {
    var path = Path()
    let center = CGPoint(x: rect.midX, y: rect.midY)
    guard fraction > 0 else { return path }
    path.move(to: center)
    path.addArc(
      center: center, radius: min(rect.width, rect.height) / 2, startAngle: .degrees(-90),
      endAngle: .degrees(-90 + 360 * fraction), clockwise: false)
    path.closeSubpath()
    return path
  }
}

/// The solid orange dot of something waiting for the user, with its halo (`.wait-dot`), which
/// breathes unless `still` or Reduce Motion is on.
struct WaitDot: View {
  var size: CGFloat = 8
  var color: Color = Palette.attDot
  var still = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var wide = false

  var body: some View {
    Circle()
      .fill(color)
      .frame(width: size, height: size)
      .background {
        // 使用纯合成层 scaleEffect 替代动态 padding，避免呼吸动画每帧触发布局重算。
        Circle()
          .fill(color.opacity(wide ? 0.08 : 0.2))
          .frame(width: size * 1.75, height: size * 1.75)
          .scaleEffect(wide ? 1.26 : 1.0)
      }
      .frame(width: size * 2, height: size * 2)
      .onAppear {
        guard !reduceMotion, !still else { return }
        withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { wide = true }
      }
      .accessibilityHidden(true)
  }
}

/// Done: the green check in its circle.
struct DoneCheck: View {
  var size: CGFloat = 16

  var body: some View {
    Image(icon: .checkCircle).font(.system(size: size)).foregroundStyle(Palette.ok).accessibilityHidden(true)
  }
}

/// How many things wait for the user: white figures on the fox orange (`.badge`), on the
/// control blue for an unread count, or muted gray for ready-to-deliver fallback counts.
struct CountBadge: View {
  enum Style { case attention, blue, muted }

  let count: Int
  var style: Style = .attention

  init(count: Int, blue: Bool = false) {
    self.count = count
    self.style = blue ? .blue : .attention
  }

  init(count: Int, style: Style) {
    self.count = count
    self.style = style
  }

  var body: some View {
    Text(verbatim: OverviewBadgeState.formattedCount(count))
      .font(Typography.scaled(11.5, .semibold, relativeTo: .caption2))
      .monospacedDigit()
      .foregroundStyle(style == .muted ? Palette.ink2 : .white)
      .padding(.horizontal, 5)
      .frame(minWidth: 18, minHeight: 18)
      .background(fill, in: Capsule())
      .overlay {
        if style == .muted {
          Capsule().strokeBorder(Palette.lineStrong, lineWidth: 0.5)
        }
      }
  }

  private var fill: Color {
    switch style {
    case .attention: Palette.attDot
    case .blue: Palette.control
    case .muted: Palette.subtle
    }
  }
}

/// Corner-anchored count badge for toolbar / top-bar icon buttons (such as Overview), ringed with
/// the surface background and offset outward by digit width so 2-digit and `99+` counts sit cleanly
/// at the top-trailing shoulder without obscuring the underlying icon.
struct ToolbarCountBadge: View {
  let count: Int
  var style: CountBadge.Style = .attention
  /// Smaller sizing for compact 34–36pt sidebar icon buttons vs 42pt Liquid Glass buttons.
  var compact = false
  var ground: Color = Palette.app

  var body: some View {
    let minDim: CGFloat = compact ? 16 : 17
    let hPad: CGFloat = compact ? (count >= 10 ? 4 : 3.5) : (count >= 10 ? 4.5 : 4)
    Text(verbatim: OverviewBadgeState.formattedCount(count))
      .font(Typography.scaled(compact ? 10.5 : 11, .semibold, relativeTo: .caption2))
      .monospacedDigit()
      .lineLimit(1)
      .foregroundStyle(style == .muted ? Palette.ink2 : .white)
      .padding(.horizontal, hPad)
      .frame(minWidth: minDim, minHeight: minDim)
      .background(fill, in: Capsule())
      .overlay {
        if style == .muted {
          Capsule().strokeBorder(Palette.lineStrong, lineWidth: 0.5)
        }
      }
      .padding(1.5)
      .background(ground, in: Capsule())
      .fixedSize()
      .offset(x: xOffset, y: yOffset)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }

  /// Expands outward toward the trailing side as digit width grows so the badge's leading edge
  /// never creeps inward over the inbox glyph.
  private var xOffset: CGFloat {
    if compact {
      if count > 99 { return 11 }
      if count >= 10 { return 8 }
      return 5
    } else {
      if count > 99 { return 9 }
      if count >= 10 { return 6 }
      return 4
    }
  }

  private var yOffset: CGFloat {
    compact ? -4 : -5
  }

  private var fill: Color {
    switch style {
    case .attention: Palette.attDot
    case .blue: Palette.control
    case .muted: Palette.subtle
    }
  }
}

/// The unread dot, blue.
struct UnreadDot: View {
  var body: some View {
    Circle().fill(Palette.control).frame(width: 7, height: 7).accessibilityHidden(true)
  }
}

/// The orange dot on a mark's corner while its session waits for the user (`.mk-dot`), ringed in
/// the ground it sits on.
struct AskDot: View {
  var size: CGFloat = 9
  var ground: Color = Palette.card

  var body: some View {
    Circle()
      .fill(Palette.attDot)
      .frame(width: size, height: size)
      .padding(size > 8 ? 2 : 1.5)
      .background(ground, in: Circle())
      .accessibilityHidden(true)
  }
}
