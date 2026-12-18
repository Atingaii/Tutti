// Turns the icons generate.mjs exported (stroked 24 x 24 Hugeicons) into custom SF Symbols:
// each stroke is outlined at the kit's 1.8 width, the outlines are merged, and the result is
// written as the Regular-M glyph of a symbol template.
//
//   swift tools/icons/symbols.swift <icons.json> <Icons.xcassets>
import CoreGraphics
import Foundation

struct Element: Decodable {
  let tag: String
  let d: String?
  let cx: Double?
  let cy: Double?
  let r: Double?
  let rx: Double?
  let ry: Double?
  let cap: String
  let join: String
  let transform: String?
  let fill: Bool?
  let width: Double?
}

let strokeWidth: CGFloat = 1.8
// The 24-point icon box spans 100 units, the template's point size, centered on the cap height.
let scale: CGFloat = 100 / 24
let baseline: CGFloat = 1126
let capline: CGFloat = 1055.54
let left: CGFloat = 1300
// SwiftUI finds no symbol for an image scale it has no glyph for (`.imageScale(.small)`, the
// large scale of bar items), so each icon is also drawn at the small and large scales, sized
// as SF Symbols sizes them, centered on those rows' cap heights.
struct Variant {
  let name: String
  let size: CGFloat
  let middle: CGFloat
}
let variants = [
  Variant(name: "S", size: 0.78, middle: (696 + 625.541) / 2),
  Variant(name: "M", size: 1, middle: (baseline + capline) / 2),
  Variant(name: "L", size: 1.29, middle: (1556 + 1485.54) / 2),
]

// MARK: SVG path data

struct PathParser {
  let chars: [Character]
  var i = 0
  init(_ d: String) { chars = Array(d) }

  mutating func skip() {
    while i < chars.count, chars[i] == " " || chars[i] == "," || chars[i] == "\n" || chars[i] == "\t" { i += 1 }
  }

  mutating func atNumber() -> Bool {
    skip()
    guard i < chars.count else { return false }
    let c = chars[i]
    return c.isNumber || c == "-" || c == "+" || c == "."
  }

  mutating func number() -> CGFloat {
    skip()
    var s = ""
    var seenDot = false
    var seenExp = false
    if i < chars.count, chars[i] == "-" || chars[i] == "+" {
      s.append(chars[i])
      i += 1
    }
    while i < chars.count {
      let c = chars[i]
      if c.isNumber {
        s.append(c)
      } else if c == ".", !seenDot, !seenExp {
        seenDot = true
        s.append(c)
      } else if c == "e" || c == "E", !seenExp {
        seenExp = true
        s.append(c)
        if i + 1 < chars.count, chars[i + 1] == "-" || chars[i + 1] == "+" {
          i += 1
          s.append(chars[i])
        }
      } else {
        break
      }
      i += 1
    }
    return CGFloat(Double(s) ?? 0)
  }

  mutating func flag() -> Bool {
    skip()
    let c = chars[i]
    i += 1
    return c == "1"
  }

  mutating func path() -> CGMutablePath {
    let p = CGMutablePath()
    var cmd: Character = "M"
    var cur = CGPoint.zero
    var start = CGPoint.zero
    var lastCtrl: CGPoint?
    var lastQuad: CGPoint?
    while true {
      skip()
      if i >= chars.count { break }
      if chars[i].isLetter, chars[i] != "e", chars[i] != "E" {
        cmd = chars[i]
        i += 1
      }
      let rel = cmd.isLowercase
      func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { rel ? CGPoint(x: cur.x + x, y: cur.y + y) : CGPoint(x: x, y: y) }
      var ctrl: CGPoint?
      var quad: CGPoint?
      switch cmd.uppercased() {
      case "M":
        cur = pt(number(), number())
        start = cur
        p.move(to: cur)
        cmd = rel ? "l" : "L"
      case "L":
        cur = pt(number(), number())
        p.addLine(to: cur)
      case "H":
        let x = number()
        cur = CGPoint(x: rel ? cur.x + x : x, y: cur.y)
        p.addLine(to: cur)
      case "V":
        let y = number()
        cur = CGPoint(x: cur.x, y: rel ? cur.y + y : y)
        p.addLine(to: cur)
      case "C":
        let c1 = pt(number(), number())
        let c2 = pt(number(), number())
        let e = pt(number(), number())
        p.addCurve(to: e, control1: c1, control2: c2)
        ctrl = c2
        cur = e
      case "S":
        let c1 = lastCtrl.map { CGPoint(x: 2 * cur.x - $0.x, y: 2 * cur.y - $0.y) } ?? cur
        let c2 = pt(number(), number())
        let e = pt(number(), number())
        p.addCurve(to: e, control1: c1, control2: c2)
        ctrl = c2
        cur = e
      case "Q":
        let c = pt(number(), number())
        let e = pt(number(), number())
        p.addQuadCurve(to: e, control: c)
        quad = c
        cur = e
      case "T":
        let c = lastQuad.map { CGPoint(x: 2 * cur.x - $0.x, y: 2 * cur.y - $0.y) } ?? cur
        let e = pt(number(), number())
        p.addQuadCurve(to: e, control: c)
        quad = c
        cur = e
      case "A":
        let rx = number()
        let ry = number()
        let angle = number()
        let large = flag()
        let sweep = flag()
        let e = pt(number(), number())
        arc(p, from: cur, to: e, rx: rx, ry: ry, angle: angle, large: large, sweep: sweep)
        cur = e
      case "Z":
        p.closeSubpath()
        cur = start
      default:
        fatalError("unsupported path command \(cmd)")
      }
      lastCtrl = ctrl
      lastQuad = quad
      if cmd.uppercased() == "Z" {
        skip()
        if i < chars.count, !chars[i].isLetter { fatalError("numbers after Z") }
      }
    }
    return p
  }
}

/// An SVG elliptical arc as cubic curves (SVG 1.1, appendix F.6).
func arc(
  _ p: CGMutablePath, from: CGPoint, to: CGPoint, rx: CGFloat, ry: CGFloat, angle: CGFloat, large: Bool, sweep: Bool
) {
  var rx = abs(rx)
  var ry = abs(ry)
  if rx == 0 || ry == 0 || from == to {
    p.addLine(to: to)
    return
  }
  let phi = angle * .pi / 180
  let cosP = cos(phi)
  let sinP = sin(phi)
  let dx = (from.x - to.x) / 2
  let dy = (from.y - to.y) / 2
  let x1 = cosP * dx + sinP * dy
  let y1 = -sinP * dx + cosP * dy
  let lambda = x1 * x1 / (rx * rx) + y1 * y1 / (ry * ry)
  if lambda > 1 {
    rx *= sqrt(lambda)
    ry *= sqrt(lambda)
  }
  let num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
  let den = rx * rx * y1 * y1 + ry * ry * x1 * x1
  var coef = sqrt(max(0, num / den))
  if large == sweep { coef = -coef }
  let cxp = coef * rx * y1 / ry
  let cyp = -coef * ry * x1 / rx
  let cx = cosP * cxp - sinP * cyp + (from.x + to.x) / 2
  let cy = sinP * cxp + cosP * cyp + (from.y + to.y) / 2
  func ang(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
    let a = atan2(ux * vy - uy * vx, ux * vx + uy * vy)
    return a
  }
  let t1 = ang(1, 0, (x1 - cxp) / rx, (y1 - cyp) / ry)
  var dt = ang((x1 - cxp) / rx, (y1 - cyp) / ry, (-x1 - cxp) / rx, (-y1 - cyp) / ry)
  if !sweep && dt > 0 { dt -= 2 * .pi }
  if sweep && dt < 0 { dt += 2 * .pi }
  let segments = Int(ceil(abs(dt) / (.pi / 2)))
  let delta = dt / CGFloat(segments)
  let k = 4.0 / 3.0 * tan(delta / 4)
  var t = t1
  func point(_ t: CGFloat) -> CGPoint {
    CGPoint(x: cx + rx * cos(t) * cosP - ry * sin(t) * sinP, y: cy + rx * cos(t) * sinP + ry * sin(t) * cosP)
  }
  func deriv(_ t: CGFloat) -> CGPoint {
    CGPoint(x: -rx * sin(t) * cosP - ry * cos(t) * sinP, y: -rx * sin(t) * sinP + ry * cos(t) * cosP)
  }
  for _ in 0..<segments {
    let a = point(t)
    let b = point(t + delta)
    let da = deriv(t)
    let db = deriv(t + delta)
    p.addCurve(
      to: b, control1: CGPoint(x: a.x + k * da.x, y: a.y + k * da.y),
      control2: CGPoint(x: b.x - k * db.x, y: b.y - k * db.y))
    t += delta
  }
}

func matrix(_ s: String) -> CGAffineTransform {
  let n = s.replacingOccurrences(of: "matrix(", with: "").replacingOccurrences(of: ")", with: "")
    .split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { Double($0) }.map { CGFloat($0) }
  return CGAffineTransform(a: n[0], b: n[1], c: n[2], d: n[3], tx: n[4], ty: n[5])
}

func outline(_ elements: [Element]) -> CGPath {
  var merged: CGPath?
  for e in elements {
    var shape: CGPath
    switch e.tag {
    case "path":
      var parser = PathParser(e.d ?? "")
      shape = parser.path()
    case "circle":
      let r = CGFloat(e.r ?? 0)
      shape = CGPath(
        ellipseIn: CGRect(x: CGFloat(e.cx ?? 0) - r, y: CGFloat(e.cy ?? 0) - r, width: 2 * r, height: 2 * r),
        transform: nil)
    case "ellipse":
      let rx = CGFloat(e.rx ?? 0)
      let ry = CGFloat(e.ry ?? 0)
      shape = CGPath(
        ellipseIn: CGRect(x: CGFloat(e.cx ?? 0) - rx, y: CGFloat(e.cy ?? 0) - ry, width: 2 * rx, height: 2 * ry),
        transform: nil)
    default: fatalError("unsupported element \(e.tag)")
    }
    if let t = e.transform {
      var m = matrix(t)
      shape = shape.copy(using: &m) ?? shape
    }
    let cap: CGLineCap = e.cap == "round" ? .round : e.cap == "square" ? .square : .butt
    let join: CGLineJoin = e.join == "round" ? .round : e.join == "bevel" ? .bevel : .miter
    // Hugeicons draws its dots as near-zero strokes 2.5 wide; at 1.8 they nearly vanish.
    let width = (e.width ?? 0) > 2 ? CGFloat(e.width!) : strokeWidth
    var stroked = shape.copy(strokingWithWidth: width, lineCap: cap, lineJoin: join, miterLimit: 4)
    if e.fill == true { stroked = stroked.union(shape) }
    merged = merged.map { $0.union(stroked) } ?? stroked.normalized()
  }
  return merged ?? CGMutablePath()
}

func svgPath(_ path: CGPath, _ v: Variant) -> String {
  var out = ""
  func f(_ v: CGFloat) -> String { String(format: "%.3f", v).replacingOccurrences(of: ".000", with: "") }
  func p(_ pt: CGPoint) -> String {
    "\(f(left + 50 + (pt.x * scale - 50) * v.size)) \(f(v.middle + (pt.y * scale - 50) * v.size))"
  }
  path.applyWithBlock { el in
    let e = el.pointee
    switch e.type {
    case .moveToPoint: out += "M\(p(e.points[0]))"
    case .addLineToPoint: out += "L\(p(e.points[0]))"
    case .addQuadCurveToPoint: out += "Q\(p(e.points[0])) \(p(e.points[1]))"
    case .addCurveToPoint: out += "C\(p(e.points[0])) \(p(e.points[1])) \(p(e.points[2]))"
    case .closeSubpath: out += "Z"
    @unknown default: break
    }
  }
  return out
}

func template(_ path: CGPath) -> String {
  let guide = "fill:none;stroke:#27AAE1;opacity:1;stroke-width:0.5;"
  let margins = variants.map { v in
    let l = left + 50 - 50 * v.size
    let r = left + 50 + 50 * v.size
    let y1 = v.middle - 60
    let y2 = v.middle + 60
    return
      "  <line id=\"left-margin-Regular-\(v.name)\" style=\"\(guide)\" x1=\"\(l)\" x2=\"\(l)\" y1=\"\(y1)\" y2=\"\(y2)\"/>\n"
      + "  <line id=\"right-margin-Regular-\(v.name)\" style=\"\(guide)\" x1=\"\(r)\" x2=\"\(r)\" y1=\"\(y1)\" y2=\"\(y2)\"/>"
  }.joined(separator: "\n")
  let glyphs = variants.map { v in
    "  <g id=\"Regular-\(v.name)\">\n   <path d=\"\(svgPath(path, v))\"/>\n  </g>"
  }.joined(separator: "\n")
  return """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd">
    <svg version="1.1" xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="3300" height="2200">
     <!--glyph: "", point size: 100.0, font version: "", template writer version: "138.0.0"-->
     <g id="Notes">
      <rect height="2200" id="artboard" style="fill:white;opacity:1" width="3300" x="0" y="0"/>
      <text id="template-version" style="stroke:none;fill:black;font-family:sans-serif;font-size:13;" transform="matrix(1 0 0 1 3036 1933)">Template v.3.0</text>
     </g>
     <g id="Guides">
      <line id="Baseline-S" style="\(guide)" x1="263" x2="3036" y1="696" y2="696"/>
      <line id="Capline-S" style="\(guide)" x1="263" x2="3036" y1="625.541" y2="625.541"/>
      <line id="Baseline-M" style="\(guide)" x1="263" x2="3036" y1="\(baseline)" y2="\(baseline)"/>
      <line id="Capline-M" style="\(guide)" x1="263" x2="3036" y1="\(capline)" y2="\(capline)"/>
      <line id="Baseline-L" style="\(guide)" x1="263" x2="3036" y1="1556" y2="1556"/>
      <line id="Capline-L" style="\(guide)" x1="263" x2="3036" y1="1485.54" y2="1485.54"/>
    \(margins)
     </g>
     <g id="Symbols">
    \(glyphs)
     </g>
    </svg>

    """
}

let args = CommandLine.arguments
let icons = try JSONDecoder().decode([String: [Element]].self, from: Data(contentsOf: URL(fileURLWithPath: args[1])))
let catalog = URL(fileURLWithPath: args[2])
let fm = FileManager.default
try? fm.removeItem(at: catalog)
try fm.createDirectory(at: catalog, withIntermediateDirectories: true)
try #"{"info":{"author":"xcode","version":1}}"#.appending("\n").write(
  to: catalog.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
for (name, elements) in icons.sorted(by: { $0.key < $1.key }) {
  let dir = catalog.appendingPathComponent("\(name).symbolset")
  try fm.createDirectory(at: dir, withIntermediateDirectories: true)
  try template(outline(elements)).write(
    to: dir.appendingPathComponent("\(name).svg"), atomically: true, encoding: .utf8)
  let contents = """
    {"info":{"author":"xcode","version":1},"symbols":[{"filename":"\(name).svg","idiom":"universal"}]}

    """
  try contents.write(to: dir.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
}
print("wrote \(icons.count) symbols to \(catalog.path)")
