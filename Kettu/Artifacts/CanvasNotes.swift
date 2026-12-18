import KettuKit
import SwiftUI
import UIKit

// A canvas document's notes as the desktop draws them: text, sticky notes, pen strokes and
// shapes, in canvas pixels on the layer the pages lie on, in the note colors of its tokens.

extension CanvasNote.NoteColor {
  var color: Color {
    switch self {
    case .ink: Color(light: 0x1F1F1F, dark: 0xEDEDED)
    case .red: Color(light: 0xE5484D, dark: 0xFF6369)
    case .orange: Color(light: 0xF2581B, dark: 0xFF7A3D)
    case .yellow: Color(light: 0xE9A800, dark: 0xF5C542)
    case .green: Color(light: 0x30A46C, dark: 0x4CC38A)
    case .blue: Color(light: 0x0090FF, dark: 0x52A9FF)
    case .violet: Color(light: 0x7653C9, dark: 0xA88BEB)
    }
  }
}

extension Palette {
  /// A sticky note's paper and text, whatever its color.
  static let stickyPaper = Color(light: 0xFFF0B3, dark: 0x5A4812)
  static let stickyInk = Color(light: 0x4D3B00, dark: 0xFDEEB5)
}

/// The notes over a canvas's pages. It takes no touches, so the canvas's gestures pass through.
final class CanvasNotesView: UIView {
  /// The name of an agent whose session drew a note.
  var author: (String) -> String = { _ in "" }
  private var notes: [CanvasNote] = []
  private var pages: [String: CanvasBox] = [:]

  /// Text stays sharp up to the canvas's largest zoom.
  private static let sharpness: CGFloat = 2

  init() {
    super.init(frame: .zero)
    isUserInteractionEnabled = false
    clipsToBounds = false
    isAccessibilityElement = false
  }

  required init?(coder: NSCoder) { nil }

  func show(_ notes: [CanvasNote], pages: [String: CanvasBox]) {
    self.notes = notes
    self.pages = pages
    draw()
  }

  /// Draws every note again, as a change of color mode needs.
  func draw() {
    layer.sublayers?.forEach { $0.removeFromSuperlayer() }
    subviews.forEach { $0.removeFromSuperview() }
    for note in notes {
      let color = UIColor(note.color.color).resolvedColor(with: traitCollection)
      switch note.kind {
      case .text(let x, let y, let text, let size):
        addText(text, at: CGPoint(x: x, y: y), size: size, color: color)
      case .sticky(let x, let y, let width, let text, let done):
        addSticky(text, at: CGPoint(x: x, y: y), width: width, done: done, by: note.by.map(author))
      case .pen(let points, let width, let marker):
        addPen(points, width: width, marker: marker, color: color)
      case .shape(let shape, _, _, _, _, let width, _, _):
        let ends = note.ends(joinedTo: pages)
        addShape(
          shape, from: CGPoint(x: ends.x1, y: ends.y1), to: CGPoint(x: ends.x2, y: ends.y2), width: width,
          color: color)
      }
    }
  }

  private func addText(_ text: String, at point: CGPoint, size: Double, color: UIColor) {
    let label = UILabel()
    label.attributedText = NSAttributedString(
      string: text, attributes: [.font: UIFont.systemFont(ofSize: size, weight: .medium), .paragraphStyle: lines(1.3)])
    label.textColor = color
    label.numberOfLines = 0
    label.contentScaleFactor = traitCollection.displayScale * Self.sharpness
    label.frame = CGRect(origin: point, size: label.sizeThatFits(CGSize(width: 100_000, height: 100_000)))
    addSubview(label)
  }

  private func addSticky(_ text: String, at point: CGPoint, width: Double, done: Bool, by: String?) {
    let paper = UIView()
    paper.backgroundColor = UIColor(Palette.stickyPaper)
    paper.layer.cornerRadius = 3
    paper.layer.shadowColor = UIColor.black.cgColor
    paper.layer.shadowOpacity = 0.14
    paper.layer.shadowRadius = 10
    paper.layer.shadowOffset = CGSize(width: 0, height: 6)
    let inner = width - 32
    let label = UILabel()
    label.attributedText = NSAttributedString(
      string: text, attributes: [.font: UIFont.systemFont(ofSize: 15), .paragraphStyle: lines(1.5)])
    label.textColor = UIColor(Palette.stickyInk)
    label.numberOfLines = 0
    label.contentScaleFactor = traitCollection.displayScale * Self.sharpness
    let textHeight = label.sizeThatFits(CGSize(width: inner, height: 100_000)).height
    label.frame = CGRect(x: 16, y: 14, width: inner, height: textHeight)
    paper.addSubview(label)
    var bottom = label.frame.maxY
    if let by, !by.isEmpty {
      let tag = UILabel()
      tag.text = by
      tag.font = .systemFont(ofSize: 12)
      tag.textColor = UIColor(Palette.stickyInk).withAlphaComponent(0.65)
      tag.contentScaleFactor = label.contentScaleFactor
      tag.frame = CGRect(x: 16, y: bottom + 10, width: inner, height: 16)
      paper.addSubview(tag)
      bottom = tag.frame.maxY
    }
    let height = max(CanvasNote.stickyHeight(width), bottom + 12)
    paper.frame = CGRect(x: point.x, y: point.y, width: width, height: height)
    paper.layer.shadowPath = UIBezierPath(roundedRect: paper.bounds, cornerRadius: 3).cgPath
    addSubview(paper)
    guard done else { return }
    // Handled: faded, with a check on its corner.
    paper.alpha = 0.55
    let badge = UIView(frame: CGRect(x: point.x + width - 12, y: point.y - 10, width: 22, height: 22))
    badge.backgroundColor = UIColor(Palette.ok)
    badge.layer.cornerRadius = 11
    let tick = CAShapeLayer()
    let check = UIBezierPath()
    check.move(to: CGPoint(x: 6.7, y: 11))
    check.addLine(to: CGPoint(x: 9.4, y: 13.7))
    check.addLine(to: CGPoint(x: 15.3, y: 7.8))
    tick.path = check.cgPath
    tick.fillColor = nil
    tick.strokeColor = UIColor.white.cgColor
    tick.lineWidth = 2.2
    tick.lineCap = .round
    tick.lineJoin = .round
    badge.layer.addSublayer(tick)
    addSubview(badge)
  }

  /// A stroke through its points, smoothed through their midpoints: a pen as wide as the
  /// desktop's outline at even pressure, a highlighter wider and see-through.
  private func addPen(_ points: [Double], width: Double, marker: Bool, color: UIColor) {
    var at: [CGPoint] = []
    for i in stride(from: 0, to: points.count - 2, by: 3) { at.append(CGPoint(x: points[i], y: points[i + 1])) }
    guard let first = at.first else { return }
    let path = UIBezierPath()
    path.move(to: first)
    if at.count == 1 {
      path.addLine(to: first)
    } else {
      for i in 1..<at.count {
        let mid = CGPoint(x: (at[i - 1].x + at[i].x) / 2, y: (at[i - 1].y + at[i].y) / 2)
        path.addQuadCurve(to: mid, controlPoint: at[i - 1])
      }
      path.addLine(to: at[at.count - 1])
    }
    let stroke = CAShapeLayer()
    stroke.path = path.cgPath
    stroke.fillColor = nil
    stroke.strokeColor = color.cgColor
    stroke.lineWidth = marker ? width * 4 : width * 1.5
    stroke.lineCap = .round
    stroke.lineJoin = .round
    stroke.opacity = marker ? 0.35 : 1
    layer.addSublayer(stroke)
  }

  private func addShape(_ shape: CanvasNote.Shape, from a: CGPoint, to b: CGPoint, width: Double, color: UIColor) {
    let box = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    let line = CAShapeLayer()
    line.fillColor = nil
    line.strokeColor = color.cgColor
    line.lineWidth = width
    line.lineCap = .round
    switch shape {
    case .rect: line.path = UIBezierPath(roundedRect: box, cornerRadius: 6).cgPath
    case .ellipse: line.path = UIBezierPath(ovalIn: box).cgPath
    case .line, .arrow:
      let path = UIBezierPath()
      path.move(to: a)
      path.addLine(to: b)
      line.path = path.cgPath
    }
    layer.addSublayer(line)
    guard shape == .arrow else { return }
    // The desktop's marker: four strokes long and wide, its tip a little past the end.
    let length = hypot(b.x - a.x, b.y - a.y)
    guard length > 0 else { return }
    let dx = (b.x - a.x) / length
    let dy = (b.y - a.y) / length
    let tip = CGPoint(x: b.x + dx * width * 0.8, y: b.y + dy * width * 0.8)
    let base = CGPoint(x: b.x - dx * width * 3.2, y: b.y - dy * width * 3.2)
    let head = UIBezierPath()
    head.move(to: tip)
    head.addLine(to: CGPoint(x: base.x - dy * width * 2, y: base.y + dx * width * 2))
    head.addLine(to: CGPoint(x: base.x + dy * width * 2, y: base.y - dx * width * 2))
    head.close()
    let fill = CAShapeLayer()
    fill.path = head.cgPath
    fill.fillColor = color.cgColor
    layer.addSublayer(fill)
  }

  private func lines(_ height: CGFloat) -> NSParagraphStyle {
    let style = NSMutableParagraphStyle()
    style.lineHeightMultiple = height
    return style
  }
}
