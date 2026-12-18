import KettuKit
import SwiftUI

/// The colors a task's parts share beside the palette's.
enum TaskInk {
  /// Waiting for the person, as the desktop's sidebar marks it.
  static let amber = Palette.limitWarn
  static let amberText = Palette.warning
  /// Auto's sparkle, the desktop's violet.
  static let auto = Palette.violet
  /// A step not reached yet.
  static let track = Palette.ringTrack
  /// A step an ended task never reached.
  static let off = Palette.lineSubtle
  /// The Flowchart's ground and its dots.
  static let canvas = Palette.desk
  static let dot = Palette.ringTrack
}

extension StepState {
  /// The step's color on the ring: green done, fox orange running, amber waiting for the person,
  /// red stuck, gray not reached or waiting to start.
  var ringColor: Color {
    switch self {
    case .done: Palette.ok
    case .running: Palette.fox
    case .needsYou: TaskInk.amber
    case .error: Palette.dangerStrong
    case .waiting, .notReached, .unknown: TaskInk.track
    }
  }
}

/// A task's progress as a session's plan ring draws a plan: a segment per step of its workflow,
/// clockwise from the top, in the step's color; a running step breathes. An ended task's steps it
/// never reached fade further.
struct TaskRing: View {
  let states: [StepState]
  var ended = false
  var size: CGFloat = 18
  var line: CGFloat = 2.6
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  init(states: [StepState], ended: Bool = false, size: CGFloat = 18, line: CGFloat = 2.6) {
    self.states = states
    self.ended = ended
    self.size = size
    self.line = line
  }

  init(task: TaskSummary, size: CGFloat = 18, line: CGFloat = 2.6) {
    self.init(
      states: task.steps.map(\.state), ended: task.status == .dropped || task.status == .cancelled, size: size,
      line: line)
  }

  var body: some View {
    let breathes = !reduceMotion && states.contains(.running)
    Group {
      // 静态环形零 TimelineView；运行态用 15fps 单层 Canvas 绘制替代 30fps 重建十余个 Circle().trim()。
      if breathes {
        TimelineView(.periodic(from: .now, by: 1.0 / 15.0)) { context in
          let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
          ringCanvas(breath: 0.62 + 0.38 * cos(phase * 2 * .pi))
        }
      } else {
        ringCanvas(breath: 1)
      }
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }

  private func ringCanvas(breath: Double) -> some View {
    let count = max(states.count, 1)
    let step = 1 / Double(count)
    // Past twelve steps the segments join, as on the desktop.
    let gap = count > 12 || count == 1 ? 0 : (2.2 + line) / (Double.pi * Double(size - line))
    return Canvas { context, canvasSize in
      let radius = max(1, min(canvasSize.width, canvasSize.height) / 2 - line / 2)
      let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
      let style = StrokeStyle(lineWidth: line, lineCap: .round)
      for (index, state) in states.enumerated() {
        let start = (Double(index) * step + gap / 2) * 360 - 90
        let end = (Double(index + 1) * step - gap / 2) * 360 - 90
        var path = Path()
        path.addArc(
          center: center, radius: radius, startAngle: .degrees(start), endAngle: .degrees(end), clockwise: false)
        context.stroke(path, with: .color(color(state).opacity(state == .running ? breath : 1)), style: style)
      }
    }
  }

  private func color(_ state: StepState) -> Color {
    ended && state != .done && state != .error ? TaskInk.off : state.ringColor
  }
}
