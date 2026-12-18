// Turns the text of the desktop's marks into outlines, in the fonts their SVG names as a browser
// on the Mac picks them, so the app draws them as paths. Reads a JSON list of texts and prints
// their path data, in the same order.
//
//   swift tools/agent-marks/text.swift <texts.json>
import AppKit
import CoreText

struct Item: Decodable {
  let text: String
  let x: Double
  let y: Double
  let family: String
  let size: Double
  let weight: String
  let style: String
  let anchor: String
  let spacing: Double
}

func weight(_ value: String) -> NSFont.Weight {
  switch Int(value) ?? (value == "bold" ? 700 : 400) {
  case ..<350: .light
  case ..<450: .regular
  case ..<550: .medium
  case ..<650: .semibold
  default: .bold
  }
}

/// The first family of the list the Mac has, as a browser picks it.
func font(_ item: Item) -> NSFont {
  let italic = item.style == "italic"
  for name in item.family.split(separator: ",").map({ $0.trimmingCharacters(in: CharacterSet(charactersIn: " '\"")) }) {
    switch name.lowercased() {
    case "sf mono", "monospace":
      return NSFont.monospacedSystemFont(ofSize: item.size, weight: weight(item.weight))
    case "serif":
      return NSFont(name: italic ? "Times-Italic" : "Times-Roman", size: item.size)!
    default:
      var traits: NSFontTraitMask = italic ? .italicFontMask : []
      if weight(item.weight) >= .semibold { traits.insert(.boldFontMask) }
      if let found = NSFontManager.shared.font(withFamily: name, traits: traits, weight: 5, size: item.size) {
        return found
      }
    }
  }
  fatalError("No font for \(item.family)")
}

func svg(_ path: CGPath) -> String {
  var d = ""
  func n(_ v: CGFloat) -> String { String(format: "%.3f", v).replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression) }
  path.applyWithBlock { element in
    let p = element.pointee.points
    switch element.pointee.type {
    case .moveToPoint: d += "M\(n(p[0].x)) \(n(p[0].y))"
    case .addLineToPoint: d += "L\(n(p[0].x)) \(n(p[0].y))"
    case .addQuadCurveToPoint: d += "Q\(n(p[0].x)) \(n(p[0].y)) \(n(p[1].x)) \(n(p[1].y))"
    case .addCurveToPoint: d += "C\(n(p[0].x)) \(n(p[0].y)) \(n(p[1].x)) \(n(p[1].y)) \(n(p[2].x)) \(n(p[2].y))"
    case .closeSubpath: d += "Z"
    @unknown default: break
    }
  }
  return d
}

let items = try JSONDecoder().decode([Item].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
var outlines: [String] = []
for item in items {
  let attributed = NSAttributedString(
    string: item.text, attributes: [.font: font(item), .kern: item.spacing])
  let line = CTLineCreateWithAttributedString(attributed)
  let width = CTLineGetTypographicBounds(line, nil, nil, nil)
  let start = item.anchor == "middle" ? -width / 2 : item.anchor == "end" ? -width : 0
  let path = CGMutablePath()
  for run in CTLineGetGlyphRuns(line) as! [CTRun] {
    let runFont = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
    let count = CTRunGetGlyphCount(run)
    var glyphs = [CGGlyph](repeating: 0, count: count)
    var positions = [CGPoint](repeating: .zero, count: count)
    CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
    CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
    for i in 0..<count {
      // SVG's y runs down from the baseline; Core Text's runs up.
      var place = CGAffineTransform(translationX: item.x + start + positions[i].x, y: item.y).scaledBy(x: 1, y: -1)
      if let glyph = CTFontCreatePathForGlyph(runFont, glyphs[i], &place) { path.addPath(glyph) }
    }
  }
  outlines.append(svg(path))
}
print(String(data: try JSONEncoder().encode(outlines), encoding: .utf8)!)
