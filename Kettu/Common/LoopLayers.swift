import QuartzCore
import SwiftUI
import UIKit

// Motion that repeats for as long as it is on screen, run by the system's render server: a list
// with sessions at work, or a thread being written, spends no main thread time on its marks, so
// they never take a frame from a scroll and keep moving while the main thread is busy.

/// A view whose layers repeat an animation. Every loop is timed from the same clock, so marks of a
/// kind move in step wherever they are, and one that scrolls back on screen is where it would be.
class LoopView: UIView {
  /// The size the layers were last laid out for.
  private var laidSize = CGSize.zero

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    isAccessibilityElement = false
    backgroundColor = .clear
    registerForTraitChanges([
      UITraitUserInterfaceStyle.self, UITraitDisplayScale.self, KettuThemeGenerationTrait.self,
      KettuProtectedSurfaceTrait.self,
    ]) { (self: LoopView, _: UITraitCollection) in self.redraw() }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  /// Sets the layers' shapes, colors and loops for the bounds and traits as they are.
  func draw(in size: CGSize) {}

  /// Draws again what a new value changes.
  final func redraw() {
    guard bounds.width > 0, bounds.height > 0 else { return }
    laidSize = bounds.size
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    draw(in: bounds.size)
    CATransaction.commit()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    if laidSize != bounds.size { redraw() }
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    // A layer loses its animations while it is out of the window, as in a row kept for reuse.
    if window != nil { redraw() }
  }

  /// Repeats `values` at `times`, which run from 0 to 1 over `period`, on the shared clock. `shift`
  /// is how far into the loop, from 0 to 1, the layer already is when the clock's loop starts.
  final func loop(
    _ layer: CALayer, _ path: String, _ values: [Any], at times: [Double], period: Double, shift: Double = 0,
    eased: Bool = false
  ) {
    let animation = CAKeyframeAnimation(keyPath: path)
    animation.values = values
    animation.keyTimes = times.map { NSNumber(value: $0) }
    animation.duration = period
    animation.repeatCount = .infinity
    if eased {
      animation.timingFunctions = Array(
        repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: max(0, times.count - 1))
    }
    // The start of a loop that began before now, so every layer of the period agrees on it.
    let now = layer.convertTime(CACurrentMediaTime(), from: nil)
    animation.beginTime = ((now / period).rounded(.down) - 1 - shift) * period
    animation.isRemovedOnCompletion = false
    // As smooth as marks this small read, without holding a ProMotion screen at 120 Hz.
    animation.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 60, preferred: 30)
    layer.add(animation, forKey: path)
  }
}

// MARK: Dots

/// Dots of one color that light up in turn, each on its own loop.
struct LoopDots: UIViewRepresentable {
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

  func makeUIView(context: Context) -> DotsView { DotsView() }

  func updateUIView(_ view: DotsView, context: Context) { view.show(self) }

  func sizeThatFits(_ proposal: ProposedViewSize, uiView: DotsView, context: Context) -> CGSize? {
    proposal.replacingUnspecifiedDimensions(by: .zero)
  }

  final class DotsView: LoopView {
    private var shown: LoopDots?

    func show(_ next: LoopDots) {
      if let shown, shown.dots == next.dots, shown.color == next.color, shown.period == next.period,
        shown.eased == next.eased, shown.moves == next.moves
      {
        return
      }
      shown = next
      redraw()
    }

    override func draw(in size: CGSize) {
      guard let shown else { return }
      let kept = layer.sublayers ?? []
      for extra in kept.dropFirst(shown.dots.count) { extra.removeFromSuperlayer() }
      let color = UIColor(shown.color).resolvedColor(with: traitCollection).cgColor
      for (index, dot) in shown.dots.enumerated() {
        let mark: CALayer
        if index < kept.count {
          mark = kept[index]
        } else {
          mark = CALayer()
          layer.addSublayer(mark)
        }
        let frame = CGRect(
          x: dot.frame.minX * size.width, y: dot.frame.minY * size.width, width: dot.frame.width * size.width,
          height: dot.frame.height * size.width)
        mark.frame = frame
        mark.cornerRadius = frame.width / 2
        mark.backgroundColor = color
        mark.contentsScale = traitCollection.displayScale
        mark.opacity = Float(dot.rest)
        if shown.moves, !dot.values.isEmpty {
          loop(
            mark, "opacity", dot.values, at: dot.times, period: shown.period, shift: dot.shift, eased: shown.eased)
        } else {
          mark.removeAllAnimations()
        }
      }
    }
  }
}

// MARK: Light

/// A band of light that crosses the view from the left to the right, again and again.
struct LoopLight: UIViewRepresentable {
  let color: Color
  let period: Double
  /// The band's width as a share of the view's, and where its left edge starts and ends.
  let width: Double
  let from: Double
  let to: Double
  /// The band's lean, in degrees; a leaning one is drawn taller, so it still reaches both edges.
  var lean: Double = 0

  func makeUIView(context: Context) -> LightView { LightView() }

  func updateUIView(_ view: LightView, context: Context) { view.show(self) }

  func sizeThatFits(_ proposal: ProposedViewSize, uiView: LightView, context: Context) -> CGSize? {
    proposal.replacingUnspecifiedDimensions(by: .zero)
  }

  final class LightView: LoopView {
    private let band = CAGradientLayer()
    private var shown: LoopLight?

    override init(frame: CGRect) {
      super.init(frame: frame)
      band.startPoint = CGPoint(x: 0, y: 0.5)
      band.endPoint = CGPoint(x: 1, y: 0.5)
      layer.addSublayer(band)
    }

    func show(_ next: LoopLight) {
      if let shown, shown.color == next.color, shown.period == next.period, shown.width == next.width,
        shown.from == next.from, shown.to == next.to, shown.lean == next.lean
      {
        return
      }
      shown = next
      redraw()
    }

    override func draw(in size: CGSize) {
      guard let shown else { return }
      let color = UIColor(shown.color).resolvedColor(with: traitCollection)
      let clear = color.withAlphaComponent(0).cgColor
      band.colors = [clear, color.cgColor, clear]
      let width = size.width * shown.width
      band.transform = CATransform3DIdentity
      band.bounds = CGRect(x: 0, y: 0, width: width, height: size.height * (shown.lean == 0 ? 1 : 1.6))
      band.position = CGPoint(x: size.width * shown.from + width / 2, y: size.height / 2)
      band.transform = CATransform3DMakeRotation(shown.lean * .pi / 180, 0, 0, 1)
      loop(
        band, "position.x", [size.width * shown.from + width / 2, size.width * shown.to + width / 2], at: [0, 1],
        period: shown.period)
    }
  }
}

// MARK: Rings

/// Arcs of a ring that breathe together, each in its own color.
struct LoopArcs: UIViewRepresentable {
  struct Arc: Equatable {
    /// Clockwise from the right, in degrees.
    var start: Double
    var end: Double
    var color: Color
  }

  let arcs: [Arc]
  let line: CGFloat
  /// The opacity at the end of a breath out.
  let low: Double
  let period: Double

  func makeUIView(context: Context) -> ArcsView { ArcsView() }

  func updateUIView(_ view: ArcsView, context: Context) { view.show(self) }

  func sizeThatFits(_ proposal: ProposedViewSize, uiView: ArcsView, context: Context) -> CGSize? {
    proposal.replacingUnspecifiedDimensions(by: .zero)
  }

  final class ArcsView: LoopView {
    private var shown: LoopArcs?

    func show(_ next: LoopArcs) {
      if let shown, shown.arcs == next.arcs, shown.line == next.line, shown.low == next.low,
        shown.period == next.period
      {
        return
      }
      shown = next
      redraw()
    }

    override func draw(in size: CGSize) {
      guard let shown else { return }
      let kept = layer.sublayers?.compactMap { $0 as? CAShapeLayer } ?? []
      for extra in kept.dropFirst(shown.arcs.count) { extra.removeFromSuperlayer() }
      let radius = max(1, min(size.width, size.height) / 2 - shown.line / 2)
      for (index, arc) in shown.arcs.enumerated() {
        let mark: CAShapeLayer
        if index < kept.count {
          mark = kept[index]
        } else {
          mark = CAShapeLayer()
          mark.fillColor = nil
          mark.lineCap = .round
          layer.addSublayer(mark)
        }
        mark.frame = CGRect(origin: .zero, size: size)
        mark.contentsScale = traitCollection.displayScale
        mark.lineWidth = shown.line
        mark.strokeColor = UIColor(arc.color).resolvedColor(with: traitCollection).cgColor
        mark.path =
          UIBezierPath(
            arcCenter: CGPoint(x: size.width / 2, y: size.height / 2), radius: radius,
            startAngle: arc.start * .pi / 180, endAngle: arc.end * .pi / 180, clockwise: true
          ).cgPath
        loop(mark, "opacity", [1, shown.low, 1], at: [0, 0.5, 1], period: shown.period, eased: true)
      }
    }
  }
}

/// A ring that grows out of a mark and fades as it goes.
struct LoopPulse: UIViewRepresentable {
  let color: Color
  let line: CGFloat
  /// The ring's size at the start and at the end, as shares of the view's.
  let from: Double
  let to: Double
  let period: Double

  func makeUIView(context: Context) -> PulseView { PulseView() }

  func updateUIView(_ view: PulseView, context: Context) { view.show(self) }

  func sizeThatFits(_ proposal: ProposedViewSize, uiView: PulseView, context: Context) -> CGSize? {
    proposal.replacingUnspecifiedDimensions(by: .zero)
  }

  final class PulseView: LoopView {
    private let ring = CAShapeLayer()
    private var shown: LoopPulse?

    override init(frame: CGRect) {
      super.init(frame: frame)
      ring.fillColor = nil
      layer.addSublayer(ring)
    }

    func show(_ next: LoopPulse) {
      if let shown, shown.color == next.color, shown.line == next.line, shown.from == next.from,
        shown.to == next.to, shown.period == next.period
      {
        return
      }
      shown = next
      redraw()
    }

    override func draw(in size: CGSize) {
      guard let shown else { return }
      ring.frame = CGRect(origin: .zero, size: size)
      ring.contentsScale = traitCollection.displayScale * 2
      ring.lineWidth = shown.line
      ring.strokeColor = UIColor(shown.color).resolvedColor(with: traitCollection).cgColor
      ring.path = CGPath(ellipseIn: CGRect(origin: .zero, size: size), transform: nil)
      loop(ring, "transform.scale", [shown.from, shown.to], at: [0, 1], period: shown.period)
      loop(ring, "opacity", [1, 0], at: [0, 1], period: shown.period)
    }
  }
}
