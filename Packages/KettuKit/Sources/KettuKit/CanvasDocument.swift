import Foundation

/// A canvas artifact's document, `canvas.json`: its canvases, the pages on them, each an HTML file
/// of the same version, and the notes drawn over them. The interface calls a canvas a page and a
/// page a frame, as design tools do; field names follow the format.
public struct CanvasDocument: Hashable, Sendable {
  public struct Sheet: Hashable, Sendable {
    public var id: String
    public var name: String
  }

  public struct Page: Hashable, Sendable {
    public var id: String
    public var canvas: String
    public var name: String
    public var file: String
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
  }

  public var canvases: [Sheet]
  /// In paint order, first at the back.
  public var pages: [Page]
  /// In paint order, over the pages.
  public var notes: [CanvasNote]

  public static let defaultPageSize = (width: 1280.0, height: 800.0)
  static let pageGap = 48.0

  /// The document as a version stores it, read without the checks the host made on writing it: a
  /// page or note it cannot read is left out rather than failing the whole.
  public static func parse(_ data: Data) throws -> CanvasDocument {
    let value = try JSONDecoder().decode(JSONValue.self, from: data)
    guard value.objectValue != nil else { throw CanvasDocumentError() }
    var canvases = array(value["canvases"]).compactMap { sheet -> Sheet? in
      guard let id = sheet["id"]?.stringValue else { return nil }
      return Sheet(id: id, name: sheet["name"]?.stringValue ?? "")
    }
    if canvases.isEmpty { canvases = [Sheet(id: "canvas-1", name: "Page 1")] }
    // Pages and notes may leave out their canvas when there is only one.
    let only = canvases.count == 1 ? canvases[0].id : nil
    var placed: [Page] = []
    var loose: [(index: Int, page: Page)] = []
    for item in array(value["pages"]) {
      guard let id = item["id"]?.stringValue, let file = item["file"]?.stringValue,
        let canvas = item["canvas"]?.stringValue ?? only
      else { continue }
      let x = item["x"]?.numberValue
      let y = item["y"]?.numberValue
      let page = Page(
        id: id, canvas: canvas, name: item["name"]?.stringValue ?? "", file: file, x: x ?? 0, y: y ?? 0,
        width: size(item["width"], defaultPageSize.width), height: size(item["height"], defaultPageSize.height))
      if x == nil || y == nil { loose.append((placed.count, page)) }
      placed.append(page)
    }
    // A page written without a place goes after the pages already placed on its canvas.
    var unplaced = Set(loose.map(\.index))
    for (index, page) in loose {
      let others = placed.enumerated().filter { $0.element.canvas == page.canvas && !unplaced.contains($0.offset) }
        .map(\.element)
      if let right = others.map({ $0.x + $0.width }).max(), let top = others.map(\.y).min() {
        placed[index].x = right + pageGap
        placed[index].y = top
      }
      unplaced.remove(index)
    }
    let notes = array(value["notes"]).compactMap { CanvasNote(json: $0, only: only) }
    return CanvasDocument(canvases: canvases, pages: placed, notes: notes)
  }

  /// One canvas's pages and notes where the document puts them, with the bounds around them all.
  /// Pages are numbered in the document's order across every canvas, as comments count them; a
  /// page whose file `has` says the version lacks is blank.
  public func layout(canvas: String, has: (String) -> Bool) -> CanvasLayout {
    var placed: [PlacedPage] = []
    for (number, page) in pages.enumerated() where page.canvas == canvas {
      let blank = !has(page.file)
      placed.append(
        PlacedPage(
          page: CanvasPage(
            name: page.name.isEmpty ? nil : page.name, number: number + 1, group: 0, index: placed.count + 1,
            width: page.width, height: page.height, file: page.file, id: page.id, blank: blank),
          x: page.x, y: page.y))
    }
    let notes = notes.filter { $0.canvas == canvas }
    let boxes = placed.map(\.box) + notes.map { $0.box }
    guard let left = boxes.map(\.x).min(), let top = boxes.map(\.y).min(),
      let right = boxes.map({ $0.x + $0.width }).max(), let bottom = boxes.map({ $0.y + $0.height }).max()
    else { return CanvasLayout(pages: [], titles: [], width: 0, height: 0) }
    return CanvasLayout(
      pages: placed, titles: [], x: left, y: top, width: right - left, height: bottom - top, notes: notes)
  }

  /// A card's thumbnail of it: its first canvas's pages, moved to start at the origin, as the
  /// desktop lays them out; nil when that canvas has none.
  public func thumbnailPages(has: (String) -> Bool) -> [PlacedPage]? {
    guard let first = canvases.first else { return nil }
    let pages = layout(canvas: first.id, has: has).pages
    guard let left = pages.map(\.x).min(), let top = pages.map(\.y).min() else { return nil }
    return pages.prefix(Artifacts.thumbnailPages).map {
      PlacedPage(page: $0.page, x: ($0.x - left).rounded(), y: ($0.y - top).rounded())
    }
  }

  /// Where a line, arrow or shape joined to pages runs: from the edge of one to the edge of the
  /// other, its own points where it is joined to none.
  public func ends(of note: CanvasNote) -> (x1: Double, y1: Double, x2: Double, y2: Double) {
    note.ends(
      joinedTo: Dictionary(pages.map { ($0.id, CanvasBox(x: $0.x, y: $0.y, width: $0.width, height: $0.height)) }) {
        first, _ in first
      })
  }

  private static func array(_ value: JSONValue?) -> [JSONValue] {
    if case .array(let items) = value { items } else { [] }
  }

  private static func size(_ value: JSONValue?, _ fallback: Double) -> Double {
    guard let number = value?.numberValue, number.isFinite else { return fallback }
    return min(8_000, max(64, number.rounded()))
  }
}

struct CanvasDocumentError: Error {}

/// Something drawn on a canvas: text, a sticky note, a pen stroke or a shape. Not a page, and it
/// runs no code.
public struct CanvasNote: Hashable, Sendable {
  public enum NoteColor: String, Sendable {
    case ink, red, orange, yellow, green, blue, violet
  }

  public enum Shape: String, Sendable {
    case rect, ellipse, line, arrow
  }

  public enum Kind: Hashable, Sendable {
    case text(x: Double, y: Double, text: String, size: Double)
    /// `done`: an agent or the user marked it handled.
    case sticky(x: Double, y: Double, width: Double, text: String, done: Bool)
    /// x, y and pressure of each point, in canvas pixels.
    case pen(points: [Double], width: Double, marker: Bool)
    /// A line or arrow joined to a page's edge by `from` or `to` follows the page.
    case shape(Shape, x1: Double, y1: Double, x2: Double, y2: Double, width: Double, from: String?, to: String?)
  }

  public var id: String
  public var canvas: String
  public var color: NoteColor
  /// Who drew it: a session id, or nil for the user.
  public var by: String?
  public var kind: Kind

  init?(json: JSONValue, only: String?) {
    guard let id = json["id"]?.stringValue, let canvas = json["canvas"]?.stringValue ?? only,
      let kind = json["kind"]?.stringValue
    else { return nil }
    self.id = id
    self.canvas = canvas
    by = json["by"]?.stringValue
    func number(_ key: String) -> Double? { json[key]?.numberValue.flatMap { $0.isFinite ? $0 : nil } }
    func flag(_ key: String) -> Bool { if case .bool(true) = json[key] { true } else { false } }
    switch kind {
    case "text":
      guard let x = number("x"), let y = number("y"), let text = json["text"]?.stringValue else { return nil }
      self.kind = .text(x: x, y: y, text: text, size: min(400, max(8, number("size") ?? 24)))
    case "sticky":
      guard let x = number("x"), let y = number("y") else { return nil }
      self.kind = .sticky(
        x: x, y: y, width: min(2000, max(80, number("width") ?? 240)), text: json["text"]?.stringValue ?? "",
        done: flag("done"))
    case "pen":
      guard case .array(let raw) = json["points"] else { return nil }
      let points = raw.compactMap(\.numberValue)
      guard points.count == raw.count, points.count >= 3, points.count % 3 == 0 else { return nil }
      self.kind = .pen(points: points, width: number("width") ?? 4, marker: flag("marker"))
    default:
      guard let shape = Shape(rawValue: kind), let x1 = number("x1"), let y1 = number("y1"), let x2 = number("x2"),
        let y2 = number("y2")
      else { return nil }
      self.kind = .shape(
        shape, x1: x1, y1: y1, x2: x2, y2: y2, width: number("width") ?? 3, from: json["from"]?.stringValue,
        to: json["to"]?.stringValue)
    }
    color = json["color"]?.stringValue.flatMap(NoteColor.init) ?? (kind == "sticky" ? .yellow : .ink)
  }

  /// Its box on its canvas, as the desktop measures it for fitting.
  public var box: CanvasBox {
    switch kind {
    case .text(let x, let y, let text, let size):
      CanvasBox(x: x, y: y, width: max(40, Double(text.count) * size * 0.55), height: size * 1.4)
    case .sticky(let x, let y, let width, _, _):
      CanvasBox(x: x, y: y, width: width, height: Self.stickyHeight(width))
    case .pen(let points, let width, _):
      Self.bounds(points, pad: width)
    case .shape(_, let x1, let y1, let x2, let y2, _, _, _):
      CanvasBox(x: min(x1, x2), y: min(y1, y2), width: abs(x2 - x1), height: abs(y2 - y1))
    }
  }

  /// Where a line, arrow or shape joined to pages runs: from the edge of one page to the edge of
  /// the other, by the pages' boxes by id, its own points where it is joined to none.
  public func ends(joinedTo pages: [String: CanvasBox]) -> (x1: Double, y1: Double, x2: Double, y2: Double) {
    guard case .shape(_, var x1, var y1, var x2, var y2, _, let fromId, let toId) = kind else { return (0, 0, 0, 0) }
    let from = fromId.flatMap { pages[$0] }
    let to = toId.flatMap { pages[$0] }
    func centre(_ p: CanvasBox) -> (Double, Double) { (p.x + p.width / 2, p.y + p.height / 2) }
    func edge(_ p: CanvasBox, toward: (Double, Double)) -> (Double, Double) {
      let c = centre(p)
      let dx = toward.0 - c.0
      let dy = toward.1 - c.1
      let scale = min(dx == 0 ? .infinity : p.width / 2 / abs(dx), dy == 0 ? .infinity : p.height / 2 / abs(dy))
      return scale.isFinite ? (c.0 + dx * scale, c.1 + dy * scale) : c
    }
    if let from { (x1, y1) = edge(from, toward: to.map(centre) ?? (x2, y2)) }
    if let to { (x2, y2) = edge(to, toward: from.map(centre) ?? (x1, y1)) }
    return (x1, y1, x2, y2)
  }

  /// A sticky note's least height for its width.
  public static func stickyHeight(_ width: Double) -> Double { max(110, width * 0.62) }

  private static func bounds(_ points: [Double], pad: Double) -> CanvasBox {
    var left = Double.infinity
    var top = Double.infinity
    var right = -Double.infinity
    var bottom = -Double.infinity
    for i in stride(from: 0, to: points.count - 2, by: 3) {
      left = min(left, points[i])
      top = min(top, points[i + 1])
      right = max(right, points[i])
      bottom = max(bottom, points[i + 1])
    }
    return CanvasBox(x: left - pad, y: top - pad, width: right - left + 2 * pad, height: bottom - top + 2 * pad)
  }
}
