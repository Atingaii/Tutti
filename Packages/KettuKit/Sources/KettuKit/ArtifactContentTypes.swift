import Foundation

/// The types Kettu shows with a viewer of its own: an artifact made from one holds only its
/// content, in the file the type names, with its pictures beside it.
public enum ArtifactTypeName: String, Sendable {
  case document, slides, sheet

  /// The newest format of each type's content this app can show.
  public var format: Int { 1 }

  /// The file holding the content.
  public var entry: String {
    switch self {
    case .document: "document.md"
    case .slides: "slides.json"
    case .sheet: "workbook.json"
    }
  }
}

/// A deck, `slides.json`: each slide a layout and its text, with pictures under `images/`.
public struct SlideDeck: Decodable, Hashable, Sendable {
  public enum Theme: String, Decodable, Sendable {
    case light, dark

    public init(from decoder: any Decoder) throws {
      try self.init(lenient: decoder, or: .light)
    }
  }

  public var title: String?
  public var theme: Theme
  /// "16:9" or "4:3".
  public var aspect: String?
  public var slides: [Slide]

  enum CodingKeys: String, CodingKey { case title, theme, aspect, slides }

  public init(title: String? = nil, theme: Theme = .light, aspect: String? = nil, slides: [Slide]) {
    self.title = title
    self.theme = theme
    self.aspect = aspect
    self.slides = slides
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    title = try c.decodeIfPresent(String.self, forKey: .title)
    theme = try c.decodeIfPresent(Theme.self, forKey: .theme) ?? .light
    aspect = try c.decodeIfPresent(String.self, forKey: .aspect)
    slides = try c.decode([Slide].self, forKey: .slides)
  }

  public static func parse(_ data: Data) throws -> SlideDeck { try JSONValue(parsing: data).decode() }

  /// A slide's size in CSS pixels, which it is laid out at and scaled from.
  public var size: (width: Double, height: Double) { aspect == "4:3" ? (960, 720) : (1280, 720) }
}

/// Position and size of a slide layout part or freeform element in slide logical pixels.
public struct SlideBox: Codable, Hashable, Sendable {
  public var x: Double
  public var y: Double
  public var w: Double
  public var h: Double

  public init(x: Double, y: Double, w: Double, h: Double) {
    self.x = x
    self.y = y
    self.w = w
    self.h = h
  }
}

public enum SlideTextAlign: String, Codable, Hashable, Sendable {
  case left, center, right

  public init(from decoder: any Decoder) throws {
    try self.init(lenient: decoder, or: .left)
  }
}

public enum SlideTextValign: String, Codable, Hashable, Sendable {
  case top, middle, bottom

  public init(from decoder: any Decoder) throws {
    try self.init(lenient: decoder, or: .top)
  }
}

public enum SlideShapeKind: String, Codable, Hashable, Sendable {
  case rect
  case roundRect = "round-rect"
  case ellipse
  case line

  public init(from decoder: any Decoder) throws {
    try self.init(lenient: decoder, or: .rect)
  }
}

/// Typography and alignment options for text and shape elements on a slide.
public struct SlideTextStyle: Codable, Hashable, Sendable {
  /// Font size in the slide's logical pixels.
  public var size: Double?
  public var bold: Bool?
  public var italic: Bool?
  /// `#rrggbb` hex color string.
  public var color: String?
  public var align: SlideTextAlign?
  public var valign: SlideTextValign?
  /// Renders each line as a bullet item when true.
  public var bullets: Bool?

  public init(
    size: Double? = nil,
    bold: Bool? = nil,
    italic: Bool? = nil,
    color: String? = nil,
    align: SlideTextAlign? = nil,
    valign: SlideTextValign? = nil,
    bullets: Bool? = nil
  ) {
    self.size = size
    self.bold = bold
    self.italic = italic
    self.color = color
    self.align = align
    self.valign = valign
    self.bullets = bullets
  }
}

/// A freeform element placed on a slide at `box` over the layout parts.
public struct SlideElement: Decodable, Hashable, Sendable {
  public enum Kind: Hashable, Sendable {
    case text(text: String, role: String?, style: SlideTextStyle)
    case image(image: String, alt: String?)
    case shape(shape: SlideShapeKind, fill: String?, line: String?, text: String?, style: SlideTextStyle)
    case table(rows: [[String]], size: Double?)
    case unknown(type: String)
  }

  public var box: SlideBox
  public var kind: Kind

  public init(box: SlideBox, kind: Kind) {
    self.box = box
    self.kind = kind
  }

  private enum CodingKeys: String, CodingKey {
    case type, x, y, w, h
    case text, role, size, bold, italic, color, align, valign, bullets
    case image, alt
    case shape, fill, line
    case rows
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    box = SlideBox(
      x: try c.decodeIfPresent(Double.self, forKey: .x) ?? 0,
      y: try c.decodeIfPresent(Double.self, forKey: .y) ?? 0,
      w: try c.decodeIfPresent(Double.self, forKey: .w) ?? 0,
      h: try c.decodeIfPresent(Double.self, forKey: .h) ?? 0)
    let style = SlideTextStyle(
      size: try c.decodeIfPresent(Double.self, forKey: .size),
      bold: try c.decodeIfPresent(Bool.self, forKey: .bold),
      italic: try c.decodeIfPresent(Bool.self, forKey: .italic),
      color: try c.decodeIfPresent(String.self, forKey: .color),
      align: try c.decodeIfPresent(SlideTextAlign.self, forKey: .align),
      valign: try c.decodeIfPresent(SlideTextValign.self, forKey: .valign),
      bullets: try c.decodeIfPresent(Bool.self, forKey: .bullets))
    let type = try c.decodeIfPresent(String.self, forKey: .type) ?? ""
    switch type {
    case "text":
      kind = .text(
        text: try c.decodeIfPresent(String.self, forKey: .text) ?? "",
        role: try c.decodeIfPresent(String.self, forKey: .role),
        style: style)
    case "image":
      kind = .image(
        image: try c.decodeIfPresent(String.self, forKey: .image) ?? "",
        alt: try c.decodeIfPresent(String.self, forKey: .alt))
    case "shape":
      kind = .shape(
        shape: try c.decodeIfPresent(SlideShapeKind.self, forKey: .shape) ?? .rect,
        fill: try c.decodeIfPresent(String.self, forKey: .fill),
        line: try c.decodeIfPresent(String.self, forKey: .line),
        text: try c.decodeIfPresent(String.self, forKey: .text),
        style: style)
    case "table":
      kind = .table(
        rows: try c.decodeIfPresent([[String]].self, forKey: .rows) ?? [],
        size: try c.decodeIfPresent(Double.self, forKey: .size))
    default:
      kind = .unknown(type: type)
    }
  }
}

/// Font sizing rules for slide tables, matching desktop (`ELEMENT_TABLE_SIZE = 20` for freeform
/// table elements; `25` or dense `20` above 10 rows for layout tables) and Android.
public enum SlideTableSizing {
  public static let defaultFreeElementFontSize: Double = 20
  public static let defaultLayoutFontSize: Double = 25
  public static let denseLayoutFontSize: Double = 20
  public static let denseLayoutRowThreshold: Int = 10

  /// Resolves the cell font size (in slide logical CSS pixels) for a layout or freeform table.
  public static func fontSize(
    explicitSize: Double? = nil,
    bodyRowCount: Int,
    isFreeElement: Bool
  ) -> Double {
    if let explicitSize, explicitSize.isFinite, explicitSize > 0 {
      return explicitSize
    }
    if isFreeElement {
      return defaultFreeElementFontSize
    }
    return bodyRowCount > denseLayoutRowThreshold ? denseLayoutFontSize : defaultLayoutFontSize
  }
}

public struct Slide: Decodable, Hashable, Sendable {
  public enum Layout: Hashable, Sendable {
    case title(title: String, subtitle: String?)
    case section(title: String, subtitle: String?)
    case bullets(title: String, bullets: [Bullet], image: String?, alt: String?)
    case twoColumn(title: String?, left: Column, right: Column)
    case image(title: String?, image: String, alt: String, caption: String?)
    case quote(quote: String, attribution: String?)
    case stats(title: String?, stats: [Stat])
    case table(title: String?, columns: [String], rows: [[String]])
    case blank
  }

  /// A point, with points of its own under it.
  public struct Bullet: Decodable, Hashable, Sendable {
    public var text: String
    public var bullets: [String]

    enum CodingKeys: String, CodingKey { case text, bullets }

    public init(text: String, bullets: [String] = []) {
      self.text = text
      self.bullets = bullets
    }

    public init(from decoder: any Decoder) throws {
      if let text = try? decoder.singleValueContainer().decode(String.self) {
        self.text = text
        bullets = []
        return
      }
      let c = try decoder.container(keyedBy: CodingKeys.self)
      text = try c.decode(String.self, forKey: .text)
      bullets = try c.decodeIfPresent([String].self, forKey: .bullets) ?? []
    }
  }

  public struct Column: Decodable, Hashable, Sendable {
    public var heading: String?
    public var text: String?
    public var bullets: [Bullet]?
  }

  public struct Stat: Decodable, Hashable, Sendable {
    public var value: String
    public var label: String?
  }

  public var layout: Layout
  public var notes: String?
  /// Explicit positioned boxes for layout parts when moved/resized manually.
  public var boxes: [String: SlideBox]?
  /// Freeform elements layered above the layout parts.
  public var elements: [SlideElement]?

  public init(
    layout: Layout,
    notes: String? = nil,
    boxes: [String: SlideBox]? = nil,
    elements: [SlideElement]? = nil
  ) {
    self.layout = layout
    self.notes = notes
    self.boxes = boxes
    self.elements = elements
  }

  enum CodingKeys: String, CodingKey {
    case layout, title, subtitle, bullets, image, alt, left, right, caption, quote, attribution, stats, columns, rows
    case notes, boxes, elements
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    func text(_ key: CodingKeys) throws -> String? { try c.decodeIfPresent(String.self, forKey: key) }
    notes = try text(.notes)
    boxes = try c.decodeIfPresent([String: SlideBox].self, forKey: .boxes)
    elements = try c.decodeIfPresent([SlideElement].self, forKey: .elements)
    switch try c.decodeIfPresent(String.self, forKey: .layout) ?? "blank" {
    case "title":
      layout = .title(title: try text(.title) ?? "", subtitle: try text(.subtitle))
    case "section":
      layout = .section(title: try text(.title) ?? "", subtitle: try text(.subtitle))
    case "bullets":
      layout = .bullets(
        title: try text(.title) ?? "", bullets: try c.decodeIfPresent([Bullet].self, forKey: .bullets) ?? [],
        image: try text(.image), alt: try text(.alt))
    case "two-column":
      layout = .twoColumn(
        title: try text(.title), left: try c.decode(Column.self, forKey: .left),
        right: try c.decode(Column.self, forKey: .right))
    case "image":
      layout = .image(
        title: try text(.title), image: try c.decode(String.self, forKey: .image), alt: try text(.alt) ?? "",
        caption: try text(.caption))
    case "quote":
      layout = .quote(quote: try text(.quote) ?? "", attribution: try text(.attribution))
    case "stats":
      layout = .stats(title: try text(.title), stats: try c.decodeIfPresent([Stat].self, forKey: .stats) ?? [])
    case "table":
      layout = .table(
        title: try text(.title), columns: try c.decodeIfPresent([String].self, forKey: .columns) ?? [],
        rows: try c.decodeIfPresent([[String]].self, forKey: .rows) ?? [])
    case "blank":
      layout = .blank
    default:
      // Fall back to a blank slide rather than failing the whole deck on a future layout name.
      layout = .blank
    }
  }

  /// Every picture path referenced by this slide's layout and freeform elements.
  public var images: [String] {
    var out: [String] = []
    switch layout {
    case .bullets(_, _, let image?, _), .image(_, let image, _, _):
      if !image.isEmpty { out.append(image) }
    default:
      break
    }
    for element in elements ?? [] {
      if case .image(let image, _) = element.kind, !image.isEmpty {
        out.append(image)
      }
    }
    return out
  }
}
