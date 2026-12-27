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
    ring(breathes: breathes)
      .overlay {
        // The running steps breathe in layers of their own, so the ring itself is drawn once.
        if breathes {
          LoopArcs(
            arcs: arcs.filter { $0.state == .running }.map {
              .init(start: $0.start, end: $0.end, color: color($0.state))
            },
            line: line, low: 0.24, period: 1.6)
        }
      }
      .frame(width: size, height: size)
      .accessibilityHidden(true)
  }

  /// Each step's segment, clockwise from the top, in degrees from the right.
  private var arcs: [(state: StepState, start: Double, end: Double)] {
    let count = max(states.count, 1)
    let step = 1 / Double(count)
    // Past twelve steps the segments join, as on the desktop.
    let gap = count > 12 || count == 1 ? 0 : (2.2 + line) / (Double.pi * Double(size - line))
    return states.enumerated().map { index, state in
      (state, (Double(index) * step + gap / 2) * 360 - 90, (Double(index + 1) * step - gap / 2) * 360 - 90)
    }
  }

  private func ring(breathes: Bool) -> some View {
    Canvas { context, canvasSize in
      let radius = max(1, min(canvasSize.width, canvasSize.height) / 2 - line / 2)
      let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
      let style = StrokeStyle(lineWidth: line, lineCap: .round)
      for arc in arcs where !(breathes && arc.state == .running) {
        var path = Path()
        path.addArc(
          center: center, radius: radius, startAngle: .degrees(arc.start), endAngle: .degrees(arc.end),
          clockwise: false)
        context.stroke(path, with: .color(color(arc.state)), style: style)
      }
    }
  }

  private func color(_ state: StepState) -> Color {
    ended && state != .done && state != .error ? TaskInk.off : state.ringColor
  }
}
