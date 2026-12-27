import SwiftUI

// The app runs these marks' motion in layers (`Kettu/Common/LoopLayers.swift`), which a widget can
// not hold and would not move. The marks the widgets share with the app draw here as they stand.

/// Dots of one color, each at its rest.
struct LoopDots: View {
  struct Dot: Equatable {
    /// Its frame as shares of the view's width.
    var frame: CGRect
    /// How it stands still.
    var rest: Double
    var values: [Double] = []
    var times: [Double] = []
    var shift: Double = 0
  }

  let dots: [Dot]
  let color: Color
  let period: Double
  var eased = false
  let moves: Bool

  var body: some View {
    Canvas { context, size in
      for dot in dots {
        let rect = CGRect(
          x: dot.frame.minX * size.width, y: dot.frame.minY * size.width, width: dot.frame.width * size.width,
          height: dot.frame.height * size.width)
        context.fill(Path(ellipseIn: rect), with: .color(color.opacity(dot.rest)))
      }
    }
  }
}

/// Arcs of a ring, each in its own color.
struct LoopArcs: View {
  struct Arc: Equatable {
    /// Clockwise from the right, in degrees.
    var start: Double
    var end: Double
    var color: Color
  }

  let arcs: [Arc]
  let line: CGFloat
  let low: Double
  let period: Double

  var body: some View {
    Canvas { context, size in
      let radius = max(1, min(size.width, size.height) / 2 - line / 2)
      for arc in arcs {
        var path = Path()
        path.addArc(
          center: CGPoint(x: size.width / 2, y: size.height / 2), radius: radius, startAngle: .degrees(arc.start),
          endAngle: .degrees(arc.end), clockwise: false)
        context.stroke(path, with: .color(arc.color), style: StrokeStyle(lineWidth: line, lineCap: .round))
      }
    }
  }
}
