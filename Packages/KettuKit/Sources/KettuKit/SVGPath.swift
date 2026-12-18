import CoreGraphics
import Foundation

/// Reads SVG path data into a CGPath, for Lucide icons and the agents' marks. The system draws
/// SVG only as fixed images, which scale the stroke with the size; Kettu's icons keep one stroke
/// width at every size.
public enum SVGPath {
  public static func parse(_ data: String) -> CGPath {
    var scanner = Scanner(Array(data.utf8))
    let path = CGMutablePath()
    var command: UInt8 = 0
    var current = CGPoint.zero
    var start = CGPoint.zero
    var lastControl: CGPoint?
    var lastQuad: CGPoint?

    while true {
      scanner.skipSeparators()
      guard let byte = scanner.peek() else { break }
      if scanner.isCommand(byte) {
        command = byte
        scanner.advance()
      } else if command == 0 {
        break
      }
      let relative = command >= 0x61  // lowercase
      let base = relative ? current : .zero
      func point() -> CGPoint? {
        guard let x = scanner.number(), let y = scanner.number() else { return nil }
        return CGPoint(x: base.x + x, y: base.y + y)
      }
      var control: CGPoint?
      var quad: CGPoint?

      switch command | 0x20 {
      case UInt8(ascii: "m"):
        guard let p = point() else { return path }
        path.move(to: p)
        current = p
        start = p
        // Further pairs after a moveto are linetos.
        command = relative ? UInt8(ascii: "l") : UInt8(ascii: "L")
      case UInt8(ascii: "l"):
        guard let p = point() else { return path }
        path.addLine(to: p)
        current = p
      case UInt8(ascii: "h"):
        guard let x = scanner.number() else { return path }
        current = CGPoint(x: (relative ? current.x : 0) + x, y: current.y)
        path.addLine(to: current)
      case UInt8(ascii: "v"):
        guard let y = scanner.number() else { return path }
        current = CGPoint(x: current.x, y: (relative ? current.y : 0) + y)
        path.addLine(to: current)
      case UInt8(ascii: "c"):
        guard let c1 = point(), let c2 = point(), let p = point() else { return path }
        path.addCurve(to: p, control1: c1, control2: c2)
        control = c2
        current = p
      case UInt8(ascii: "s"):
        guard let c2 = point(), let p = point() else { return path }
        let c1 = lastControl.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
        path.addCurve(to: p, control1: c1, control2: c2)
        control = c2
        current = p
      case UInt8(ascii: "q"):
        guard let c = point(), let p = point() else { return path }
        path.addQuadCurve(to: p, control: c)
        quad = c
        current = p
      case UInt8(ascii: "t"):
        guard let p = point() else { return path }
        let c = lastQuad.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
        path.addQuadCurve(to: p, control: c)
        quad = c
        current = p
      case UInt8(ascii: "a"):
        guard let rx = scanner.number(), let ry = scanner.number(), let angle = scanner.number(),
          let large = scanner.flag(), let sweep = scanner.flag(), let p = point()
        else { return path }
        addArc(path, from: current, to: p, rx: rx, ry: ry, angle: angle, large: large, sweep: sweep)
        current = p
      case UInt8(ascii: "z"):
        path.closeSubpath()
        current = start
      default:
        return path
      }
      lastControl = control
      lastQuad = quad
    }
    return path
  }

  /// An elliptical arc in SVG's endpoint form, converted to center form and drawn as curves.
  private static func addArc(
    _ path: CGMutablePath, from p0: CGPoint, to p1: CGPoint, rx: Double, ry: Double, angle: Double, large: Bool,
    sweep: Bool
  ) {
    var rx = abs(rx)
    var ry = abs(ry)
    if p0 == p1 { return }
    if rx == 0 || ry == 0 {
      path.addLine(to: p1)
      return
    }
    let phi = angle * .pi / 180
    let cosPhi = cos(phi)
    let sinPhi = sin(phi)
    let dx = (p0.x - p1.x) / 2
    let dy = (p0.y - p1.y) / 2
    let x1 = cosPhi * dx + sinPhi * dy
    let y1 = -sinPhi * dx + cosPhi * dy
    let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
    if lambda > 1 {
      rx *= lambda.squareRoot()
      ry *= lambda.squareRoot()
    }
    let numerator = max(0, rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1)
    let denominator = rx * rx * y1 * y1 + ry * ry * x1 * x1
    var factor = (numerator / denominator).squareRoot()
    if large == sweep { factor = -factor }
    let cx1 = factor * rx * y1 / ry
    let cy1 = -factor * ry * x1 / rx
    let center = CGPoint(
      x: cosPhi * cx1 - sinPhi * cy1 + (p0.x + p1.x) / 2,
      y: sinPhi * cx1 + cosPhi * cy1 + (p0.y + p1.y) / 2)
    func angleOf(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
      let sign: Double = ux * vy - uy * vx < 0 ? -1 : 1
      let dot = (ux * vx + uy * vy) / ((ux * ux + uy * uy).squareRoot() * (vx * vx + vy * vy).squareRoot())
      return sign * acos(min(1, max(-1, dot)))
    }
    let theta1 = angleOf(1, 0, (x1 - cx1) / rx, (y1 - cy1) / ry)
    var delta = angleOf((x1 - cx1) / rx, (y1 - cy1) / ry, (-x1 - cx1) / rx, (-y1 - cy1) / ry)
    if !sweep, delta > 0 { delta -= 2 * .pi }
    if sweep, delta < 0 { delta += 2 * .pi }

    // Unit-circle arc, scaled and rotated into place.
    let transform = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: phi).scaledBy(x: rx, y: ry)
    let segments = max(1, Int((abs(delta) / (.pi / 2)).rounded(.up)))
    let step = delta / Double(segments)
    let k = 4.0 / 3.0 * tan(step / 4)
    var a = theta1
    for _ in 0..<segments {
      let b = a + step
      let c1 = CGPoint(x: cos(a) - k * sin(a), y: sin(a) + k * cos(a)).applying(transform)
      let c2 = CGPoint(x: cos(b) + k * sin(b), y: sin(b) - k * cos(b)).applying(transform)
      let end = CGPoint(x: cos(b), y: sin(b)).applying(transform)
      path.addCurve(to: end, control1: c1, control2: c2)
      a = b
    }
  }
}

private struct Scanner {
  let bytes: [UInt8]
  var index = 0

  init(_ bytes: [UInt8]) { self.bytes = bytes }

  func peek() -> UInt8? { index < bytes.count ? bytes[index] : nil }
  mutating func advance() { index += 1 }

  func isCommand(_ byte: UInt8) -> Bool {
    "MmLlHhVvCcSsQqTtAaZz".utf8.contains(byte)
  }

  mutating func skipSeparators() {
    while let byte = peek(), byte == 0x20 || byte == 0x2C || byte == 0x0A || byte == 0x0D || byte == 0x09 { advance() }
  }

  /// An arc flag, which may be written with no separator before the next number.
  mutating func flag() -> Bool? {
    skipSeparators()
    guard let byte = peek(), byte == UInt8(ascii: "0") || byte == UInt8(ascii: "1") else { return nil }
    advance()
    return byte == UInt8(ascii: "1")
  }

  mutating func number() -> Double? {
    skipSeparators()
    let begin = index
    if let byte = peek(), byte == UInt8(ascii: "-") || byte == UInt8(ascii: "+") { advance() }
    var seenDot = false
    var seenDigit = false
    while let byte = peek() {
      if byte >= 0x30 && byte <= 0x39 {
        seenDigit = true
        advance()
      } else if byte == UInt8(ascii: "."), !seenDot {
        seenDot = true
        advance()
      } else if byte == UInt8(ascii: "e") || byte == UInt8(ascii: "E"), seenDigit {
        advance()
        if let sign = peek(), sign == UInt8(ascii: "-") || sign == UInt8(ascii: "+") { advance() }
      } else {
        break
      }
    }
    guard seenDigit else {
      index = begin
      return nil
    }
    return Double(String(decoding: bytes[begin..<index], as: UTF8.self))
  }
}
