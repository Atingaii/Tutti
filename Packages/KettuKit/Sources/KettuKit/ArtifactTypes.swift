import Foundation

/// An artifact as the host lists it.
public struct ArtifactSummary: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var title: String
  /// The project's folder, or a scratch folder for No project.
  public var project: String
  public var scratch: Bool
  /// The session it shows under: its latest version's, else its creator; empty when imported.
  public var sessionId: String
  /// The latest.
  public var version: Int
  /// Two or more is a canvas.
  public var pages: Int
  public var size: Int
  /// When the latest version was made, in milliseconds.
  public var updatedAt: Double
  public var deletedAt: Double?
  /// The sessions whose running turn changed it.
  public var editing: [String]
  /// The latest version is a canvas document, whatever its page count.
  public var canvas: Bool
  /// The type it was made from, such as "document" or "slides"; nil for a page.
  public var type: String?

  public init(
    id: String, title: String, project: String, scratch: Bool, sessionId: String, version: Int, pages: Int,
    size: Int, updatedAt: Double, deletedAt: Double?, editing: [String], canvas: Bool = false, type: String? = nil
  ) {
    self.id = id
    self.title = title
    self.project = project
    self.scratch = scratch
    self.sessionId = sessionId
    self.version = version
    self.pages = pages
    self.size = size
    self.updatedAt = updatedAt
    self.deletedAt = deletedAt
    self.editing = editing
    self.canvas = canvas
    self.type = type
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    title = try c.decode(String.self, forKey: .title)
    project = try c.decode(String.self, forKey: .project)
    scratch = try c.decodeIfPresent(Bool.self, forKey: .scratch) ?? false
    sessionId = try c.decodeIfPresent(String.self, forKey: .sessionId) ?? ""
    version = try c.decode(Int.self, forKey: .version)
    pages = try c.decodeIfPresent(Int.self, forKey: .pages) ?? 1
    size = try c.decodeIfPresent(Int.self, forKey: .size) ?? 0
    updatedAt = try c.decodeIfPresent(Double.self, forKey: .updatedAt) ?? 0
    deletedAt = try c.decodeIfPresent(Double.self, forKey: .deletedAt)
    editing = try c.decodeIfPresent([String].self, forKey: .editing) ?? []
    // Older hosts leave both out.
    canvas = try c.decodeIfPresent(Bool.self, forKey: .canvas) ?? false
    type = try c.decodeIfPresent(String.self, forKey: .type)
  }

  public var isCanvas: Bool { canvas || pages >= 2 }
  public var isImported: Bool { sessionId == Artifacts.noSession }

  /// What it is, as its card's icon and colors say: its type, else a canvas or a web page.
  public var kind: ArtifactKind {
    switch type {
    case "document": .document
    case "slides": .slides
    case "sheet": .sheet
    default: canvas || pages >= 2 ? .canvas : .web
    }
  }
}

/// An artifact's kind, as the desktop names them.
public enum ArtifactKind: String, Hashable, Sendable, CaseIterable {
  case web, canvas, document, slides, sheet
}

/// A session using an artifact now: its running turn read it, or changed it.
public struct ArtifactSession: Codable, Hashable, Sendable {
  /// Where it did what it did last: a file, the element it changed, a canvas page.
  public struct Focus: Codable, Hashable, Sendable {
    public var path: String?
    public var offset: Int?
    public var page: String?
  }

  public var sessionId: String
  /// Its running turn changed it; false while it only reads.
  public var editing: Bool
  /// What it did last: "read", "write", "draw" or "move"; older hosts leave it out.
  public var doing: String?
  public var focus: Focus?

  public init(sessionId: String, editing: Bool, doing: String? = nil, focus: Focus? = nil) {
    self.sessionId = sessionId
    self.editing = editing
    self.doing = doing
    self.focus = focus
  }

  private enum CodingKeys: String, CodingKey {
    case sessionId, editing, doing, focus
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    sessionId = try c.decode(String.self, forKey: .sessionId)
    editing = try c.decodeIfPresent(Bool.self, forKey: .editing) ?? false
    doing = try c.decodeIfPresent(String.self, forKey: .doing)
    focus = try c.decodeIfPresent(Focus.self, forKey: .focus)
  }
}

public struct VersionSummary: Codable, Hashable, Sendable, Identifiable {
  public var version: Int
  public var createdAt: Double
  /// A session id; nil for the user.
  public var author: String?
  public var note: String?
  public var size: Int

  public var id: Int { version }

  public init(version: Int, createdAt: Double = 0, author: String? = nil, note: String? = nil, size: Int = 0) {
    self.version = version
    self.createdAt = createdAt
    self.author = author
    self.note = note
    self.size = size
  }

  private enum CodingKeys: String, CodingKey {
    case version, createdAt, author, note, size
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    version = try c.decode(Int.self, forKey: .version)
    createdAt = try c.decodeIfPresent(Double.self, forKey: .createdAt) ?? 0
    author = try c.decodeIfPresent(String.self, forKey: .author)
    note = try c.decodeIfPresent(String.self, forKey: .note)
    size = try c.decodeIfPresent(Int.self, forKey: .size) ?? 0
  }
}

public struct ArtifactContent: Codable, Hashable, Sendable {
  public var title: String
  public var version: Int
  /// The entry page's text; empty for a typed artifact and for a canvas document without one.
  public var html: String
  /// The version's files; an older host lists none, its one file being the entry page.
  public var files: [ArtifactFileInfo]
  /// The type it was made from, whose viewer shows it.
  public var type: ArtifactTypeInfo?

  public init(title: String, version: Int, html: String, files: [ArtifactFileInfo] = [], type: ArtifactTypeInfo? = nil)
  {
    self.title = title
    self.version = version
    self.html = html
    self.files = files
    self.type = type
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    title = try c.decode(String.self, forKey: .title)
    version = try c.decode(Int.self, forKey: .version)
    html = try c.decodeIfPresent(String.self, forKey: .html) ?? ""
    files = try c.decodeIfPresent([ArtifactFileInfo].self, forKey: .files) ?? []
    type = try c.decodeIfPresent(ArtifactTypeInfo.self, forKey: .type)
  }

  /// Whether the version holds a file at `path`; an older host's holds only its entry page.
  public func has(_ path: String) -> Bool {
    files.isEmpty ? path == ArtifactPaths.entry : files.contains { $0.path == path }
  }

  /// A canvas document is its entry, whatever its page count.
  public var isCanvasDocument: Bool { files.contains { $0.path == ArtifactPaths.canvas } }

  /// Whether this app has no way to show the version: it is of a type, or a format of one, the app
  /// has no viewer for. A host names no type to an app older than the type, so a version without
  /// one is a page only when it holds an entry page.
  public var isUnknown: Bool {
    if let type { return ArtifactTypeName(rawValue: type.name)?.format != type.format }
    return !isCanvasDocument && !has(ArtifactPaths.entry)
  }
}

/// A file of a version: its path, its size in bytes and the type it is served with.
public struct ArtifactFileInfo: Codable, Hashable, Sendable {
  public var path: String
  public var size: Int
  public var type: String

  public init(path: String, size: Int, type: String) {
    self.path = path
    self.size = size
    self.type = type
  }
}

/// A version's type, such as "document" or "slides", and the version of its content format.
public struct ArtifactTypeInfo: Codable, Hashable, Sendable {
  public var name: String
  public var format: Int

  public init(name: String, format: Int) {
    self.name = name
    self.format = format
  }
}

/// An artifacts event from the host. Others come back nil.
public enum ArtifactEvent: Hashable, Sendable {
  /// The list changed; a page showing it reads again.
  case changed
  case version(id: String, version: Int)
  case activity(id: String, viewers: Int, sessions: [ArtifactSession])
  /// Its comments changed, so a viewer reads them again.
  case comments(id: String)

  public init?(json: JSONValue) {
    switch json["type"]?.stringValue {
    case "artifacts.changed": self = .changed
    case "artifacts.version":
      guard let id = json["id"]?.stringValue, let version = json["version"]?.intValue else { return nil }
      self = .version(id: id, version: version)
    case "artifacts.activity":
      guard let id = json["id"]?.stringValue else { return nil }
      let sessions = (try? (json["sessions"] ?? []).decode(as: [JSONValue].self))?.compactMap {
        try? $0.decode(as: ArtifactSession.self)
      }
      self = .activity(id: id, viewers: json["viewers"]?.intValue ?? 0, sessions: sessions ?? [])
    case "artifacts.comments":
      guard let id = json["id"]?.stringValue else { return nil }
      self = .comments(id: id)
    default: return nil
    }
  }
}

/// The rules artifacts follow wherever they show.
public enum Artifacts {
  /// The session id of an artifact the user imported, which no session created.
  public static let noSession = ""
  public static let titleChars = 120
  /// How long a deleted artifact stays in Recently deleted.
  public static let keepDeletedMs = 30 * 24 * 60 * 60 * 1000.0

  /// A card's thumbnail renders at this size, a page's viewport, before it is scaled down.
  public static let thumbnailWidth = 1280.0
  public static let thumbnailHeight = 800.0
  /// Room around a canvas's pages in its thumbnail, in thumbnail pixels.
  public static let thumbnailInset = 64.0
  /// The most pages a canvas's thumbnail lays out.
  public static let thumbnailPages = 500

  /// Where a page may load scripts, styles, fonts and data from, besides its own origin.
  public static let cdns = [
    "https://cdnjs.cloudflare.com", "https://cdn.jsdelivr.net", "https://unpkg.com", "https://esm.sh",
    "https://cdn.tailwindcss.com", "https://fonts.googleapis.com", "https://fonts.gstatic.com",
  ]

  /// The page's content security policy: inline scripts and `eval` run, and nothing loads from
  /// anywhere but its own origin and the CDNs.
  public static var contentSecurityPolicy: String {
    let cdns = Self.cdns.joined(separator: " ")
    return [
      "default-src 'none'", "script-src 'self' 'unsafe-inline' 'unsafe-eval' blob: \(cdns)",
      "style-src 'self' 'unsafe-inline' \(cdns)", "font-src 'self' data: \(cdns)", "img-src 'self' data: blob: \(cdns)",
      "media-src 'self' data: blob:", "connect-src 'self' \(cdns)", "worker-src 'self' blob:", "frame-src 'self'",
      "form-action 'none'", "base-uri 'self'",
    ].joined(separator: "; ")
  }

  /// Whole days before Recently deleted removes an artifact for good: 30 on the day it went.
  public static func daysLeft(deletedAt: Double, now: Double) -> Int {
    let since = max(0, now - deletedAt)
    return max(1, Int(((keepDeletedMs - since) / 86_400_000).rounded(.up)))
  }

  /// The style that shows one page of a canvas alone, at the top left, as the desktop serves it.
  public static func pageStyle(group: Int, index: Int) -> String {
    let page = ":nth-child(\(index) of [data-page])"
    let reset = "html,body{margin:0!important;padding:0!important}"
    if group == 0 {
      return "\(reset)body>:not(\(page)){display:none!important}body>\(page){margin:0!important}"
    }
    let row = ":nth-child(\(group) of [data-page-group])"
    return "\(reset)body>:not(\(row)){display:none!important}body>\(row){display:contents!important}"
      + "body>\(row)>:not(\(page)){display:none!important}body>\(row)>\(page){margin:0!important}"
  }

  /// The HTML with a style element at the end of its head, or where the parser would put one.
  public static func withStyle(_ html: String, css: String) -> String {
    withHeadEnd(html, "<style>\(css)</style>")
  }

  /// The HTML with markup at the end of its head, after what the page declares there itself.
  public static func withHeadEnd(_ html: String, _ markup: String) -> String {
    let at =
      html.range(of: #"</head\s*>"#, options: [.regularExpression, .caseInsensitive])?.lowerBound
      ?? html.range(of: #"<body[\s>]"#, options: [.regularExpression, .caseInsensitive])?.lowerBound
      ?? html.range(of: #"^\s*<!doctype[^>]*>"#, options: [.regularExpression, .caseInsensitive])?.upperBound
      ?? html.startIndex
    return String(html[..<at]) + markup + String(html[at...])
  }

  /// `withHeadStart` for a page nothing else guards, such as a delivered file: the markup goes
  /// before every tag the page brings, whatever it opens with, after a leading doctype so the page
  /// keeps its mode.
  public static func withLeadingHeadStart(_ html: String, _ markup: String) -> String {
    let page = html.unicodeScalars.first == "\u{FEFF}" ? String(html.unicodeScalars.dropFirst()) : html
    let at = SafeTextParsers.htmlDoctypeEndIndex(in: page)
    return String(page[..<at]) + markup + String(page[at...])
  }

  /// The HTML with markup at the start of its head, before anything that loads, such as a policy.
  public static func withHeadStart(_ html: String, _ markup: String) -> String {
    let at =
      html.range(of: #"<head(\s[^>]*)?>"#, options: [.regularExpression, .caseInsensitive])?.upperBound
      ?? html.range(of: #"^\s*<!doctype[^>]*>"#, options: [.regularExpression, .caseInsensitive])?.upperBound
      ?? html.startIndex
    return String(html[..<at]) + markup + String(html[at...])
  }
}

// MARK: Canvas

/// One page of a canvas: as an older canvas's markup marks it, or a canvas document's page.
public struct CanvasPage: Hashable, Sendable {
  /// As written; nil when empty, for the page to be named by its number.
  public var name: String?
  /// In reading order, from 1; a canvas document's count across all its canvases.
  public var number: Int
  /// The body's `data-page-group` child it is in, from 1, or 0 outside any.
  public var group: Int
  /// Its place among the pages there, from 1.
  public var index: Int
  public var width: Double
  public var height: Double
  /// A canvas document's page: its own HTML file, nil while the version holds none yet.
  public var file: String? = nil
  /// A canvas document's page: its id there.
  public var id: String? = nil
  /// A canvas document's page whose file the version lacks: an empty frame an agent is to draw.
  public var blank = false
}

/// A row of the canvas: a group's pages under its title, or a run of pages outside any group.
public struct CanvasRow: Hashable, Sendable {
  public var title: String?
  public var pages: [CanvasPage]
}

/// A page and its place on the canvas, in canvas pixels.
public struct PlacedPage: Hashable, Sendable {
  public var page: CanvasPage
  public var x: Double
  public var y: Double

  public var box: CanvasBox { CanvasBox(x: x, y: y, width: page.width, height: page.height) }
}

/// A group's title over the first line of its row.
public struct RowTitle: Hashable, Sendable {
  public var title: String
  public var x: Double
  public var y: Double
  public var width: Double
}

public struct CanvasLayout: Hashable, Sendable {
  public var pages: [PlacedPage]
  public var titles: [RowTitle]
  /// Around everything on it: an older canvas's rows start at the origin, a canvas document's
  /// pages and notes lie anywhere.
  public var x: Double
  public var y: Double
  public var width: Double
  public var height: Double
  /// A canvas document's notes, drawn over its pages.
  public var notes: [CanvasNote]

  public init(
    pages: [PlacedPage], titles: [RowTitle], x: Double = 0, y: Double = 0, width: Double, height: Double,
    notes: [CanvasNote] = []
  ) {
    self.pages = pages
    self.titles = titles
    self.x = x
    self.y = y
    self.width = width
    self.height = height
    self.notes = notes
  }

  public var box: CanvasBox { CanvasBox(x: x, y: y, width: width, height: height) }

  /// A canvas document's pages' boxes by their ids, which lines and arrows join.
  public var pageBoxes: [String: CanvasBox] {
    Dictionary(pages.compactMap { placed in placed.page.id.map { ($0, placed.box) } }) { first, _ in first }
  }
}

public struct CanvasBox: Hashable, Sendable {
  public var x: Double
  public var y: Double
  public var width: Double
  public var height: Double

  public init(x: Double, y: Double, width: Double, height: Double) {
    self.x = x
    self.y = y
    self.width = width
    self.height = height
  }
}

/// A canvas's pages, found in its markup without running it, and their places on the canvas.
public enum Canvas {
  public static let defaultPageSize = (width: 1280.0, height: 800.0)
  public static let pageGap = 48.0
  public static let rowGap = 220.0
  public static let rowPages = 6

  /// The rows of the pages an artifact's HTML marks, in reading order: the body's children with
  /// `data-page`, and the `data-page` children of its `data-page-group` children.
  public static func rows(html: String) -> [CanvasRow] {
    var rows: [CanvasRow] = []
    var looseRow: Int?
    var groups = 0
    var looseIndex = 0
    var number = 0
    func page(_ attributes: [String: String], group: Int, index: Int) -> CanvasPage {
      number += 1
      let name = attributes["data-page"]?.trimmingCharacters(in: .whitespacesAndNewlines)
      let size = pageSize(attributes["data-page-size"])
      return CanvasPage(
        name: name?.isEmpty == false ? name : nil, number: number, group: group, index: index, width: size.width,
        height: size.height)
    }
    for child in MarkupTree.bodyChildren(html) {
      // Counted as `:nth-child(n of [data-page-group])` counts them.
      let group: Int? =
        child.attributes["data-page-group"] != nil
        ? {
          groups += 1; return groups
        }() : nil
      if child.attributes["data-page"] != nil {
        if looseRow == nil {
          rows.append(CanvasRow(title: nil, pages: []))
          looseRow = rows.count - 1
        }
        looseIndex += 1
        rows[looseRow!].pages.append(page(child.attributes, group: 0, index: looseIndex))
        continue
      }
      guard let group else { continue }
      looseRow = nil
      var index = 0
      var pages: [CanvasPage] = []
      for element in child.children where element["data-page"] != nil {
        index += 1
        pages.append(page(element, group: group, index: index))
      }
      if !pages.isEmpty {
        let title = child.attributes["data-page-group"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        rows.append(CanvasRow(title: title?.isEmpty == false ? title : nil, pages: pages))
      }
    }
    return rows
  }

  static func pageSize(_ value: String?) -> (width: Double, height: Double) {
    guard let value,
      let match = value.wholeMatch(of: /\s*(\d{1,5})\s*[xX×]\s*(\d{1,5})\s*/),
      let width = Double(match.1), let height = Double(match.2)
    else { return defaultPageSize }
    let clamp = { (n: Double) in min(8_000, max(64, n)) }
    return (clamp(width), clamp(height))
  }

  /// Each page's place in canvas pixels; a row wraps after six pages.
  public static func layout(_ rows: [CanvasRow]) -> CanvasLayout {
    var pages: [PlacedPage] = []
    var titles: [RowTitle] = []
    var y = 0.0
    var width = 0.0
    for row in rows {
      for start in stride(from: 0, to: row.pages.count, by: rowPages) {
        var x = 0.0
        var height = 0.0
        for page in row.pages[start..<min(row.pages.count, start + rowPages)] {
          pages.append(PlacedPage(page: page, x: x, y: y))
          x += page.width + pageGap
          height = max(height, page.height)
        }
        if start == 0, let title = row.title { titles.append(RowTitle(title: title, x: 0, y: y, width: x - pageGap)) }
        width = max(width, x - pageGap)
        y += height + rowGap
      }
    }
    return CanvasLayout(pages: pages, titles: titles, width: width, height: max(0, y - rowGap))
  }

  /// Where a canvas's pages land in its thumbnail: scaled to fit inside the inset and centred.
  public static func thumbnailFit(_ pages: [PlacedPage]) -> (scale: Double, x: Double, y: Double) {
    let width = pages.map { $0.x + $0.page.width }.max() ?? 0
    let height = pages.map { $0.y + $0.page.height }.max() ?? 0
    guard width > 0, height > 0 else { return (1, 0, 0) }
    let scale = min(
      (Artifacts.thumbnailWidth - 2 * Artifacts.thumbnailInset) / width,
      (Artifacts.thumbnailHeight - 2 * Artifacts.thumbnailInset) / height)
    return (scale, (Artifacts.thumbnailWidth - width * scale) / 2, (Artifacts.thumbnailHeight - height * scale) / 2)
  }
}

// MARK: Camera

/// Where the canvas shows on screen: screen = canvas * z + (x, y), in points.
public struct Camera: Hashable, Sendable {
  public var x: Double
  public var y: Double
  public var z: Double

  public init(x: Double, y: Double, z: Double) {
    self.x = x
    self.y = y
    self.z = z
  }

  public static let minZoom = 0.05
  /// WebKit draws a page at the screen's own scale, so past 2x it shows blurred.
  public static let maxZoom = 2.0
  /// Room kept beside what a fit shows, and above it for the labels.
  static let fitSide = 16.0
  static let fitAbove = 40.0
  static let fitBelow = 16.0

  public static func clampZoom(_ z: Double) -> Double { min(maxZoom, max(minZoom, z)) }

  /// 计算完整展示 `box` 并居中的相机位置，最高不超过 100%，避让四周悬浮栏与安全区。
  public static func fit(
    _ box: CanvasBox, width: Double, height: Double, top: Double = 0, bottom: Double = 0, left: Double = 0,
    right: Double = 0
  ) -> Camera {
    let roomWidth = max(1, width - left - right - 2 * fitSide)
    let roomHeight = max(1, height - top - bottom - fitAbove - fitBelow)
    let z = clampZoom(min(1, roomWidth / max(1, box.width), roomHeight / max(1, box.height)))
    return Camera(
      x: left + fitSide + (roomWidth - box.width * z) / 2 - box.x * z,
      y: top + fitAbove + (roomHeight - box.height * z) / 2 - box.y * z, z: z)
  }

  /// Zoomed to `z` with the canvas point under the screen point (`sx`, `sy`) kept there.
  public func zoomed(to z: Double, at sx: Double, _ sy: Double) -> Camera {
    let next = Camera.clampZoom(z)
    let wx = (sx - x) / self.z
    let wy = (sy - y) / self.z
    return Camera(x: sx - wx * next, y: sy - wy * next, z: next)
  }

  /// Between two cameras at `t` from 0 to 1: the zoom on a log scale, and the canvas point at the
  /// view's centre in a straight line, so a zoom does not swing sideways.
  public static func between(_ a: Camera, _ b: Camera, t: Double, width: Double, height: Double) -> Camera {
    let z = exp(log(a.z) + (log(b.z) - log(a.z)) * t)
    let from = ((width / 2 - a.x) / a.z, (height / 2 - a.y) / a.z)
    let to = ((width / 2 - b.x) / b.z, (height / 2 - b.y) / b.z)
    let wx = from.0 + (to.0 - from.0) * t
    let wy = from.1 + (to.1 - from.1) * t
    return Camera(x: width / 2 - wx * z, y: height / 2 - wy * z, z: z)
  }

  /// The part of the canvas the view shows.
  public func visible(width: Double, height: Double) -> CanvasBox {
    CanvasBox(x: -x / z, y: -y / z, width: width / z, height: height / z)
  }

  /// 将 `box` 移入可视区域所需的最小平移量，四周保留 `margin` 间距并避开栏位与安全区。
  public func revealing(
    _ box: CanvasBox, width: Double, height: Double, top: Double = 0, bottom: Double = 0, left: Double = 0,
    right: Double = 0, margin: Double = 16
  ) -> Camera {
    func shift(_ start: Double, _ end: Double, _ low: Double, _ high: Double) -> Double {
      if end - start > high - low - 2 * margin || start < low + margin { return low + margin - start }
      if end > high - margin { return high - margin - end }
      return 0
    }
    let pageLeft = box.x * z + x
    let upper = box.y * z + y
    return Camera(
      x: x + shift(pageLeft, pageLeft + box.width * z, left, width - right),
      y: y + shift(upper, upper + box.height * z, top, height - bottom), z: z)
  }

  /// The page at a screen point.
  public func page(at sx: Double, _ sy: Double, in pages: [PlacedPage]) -> Int? {
    let wx = (sx - x) / z
    let wy = (sy - y) / z
    return pages.firstIndex { wx >= $0.x && wx <= $0.x + $0.page.width && wy >= $0.y && wy <= $0.y + $0.page.height }
  }

  /// Pages within one and a half views of the visible area, nearest first, at most `max`.
  public func livePages(_ pages: [PlacedPage], width: Double, height: Double, max limit: Int) -> [Int] {
    let area = visible(width: width, height: height)
    let reach = (x: area.width * 1.5, y: area.height * 1.5)
    let cx = area.x + area.width / 2
    let cy = area.y + area.height / 2
    var near: [(index: Int, distance: Double)] = []
    for (index, p) in pages.enumerated() {
      let dx = max(area.x - (p.x + p.page.width), p.x - (area.x + area.width), 0)
      let dy = max(area.y - (p.y + p.page.height), p.y - (area.y + area.height), 0)
      if dx > reach.x || dy > reach.y { continue }
      near.append((index, hypot(p.x + p.page.width / 2 - cx, p.y + p.page.height / 2 - cy)))
    }
    return near.sorted { $0.distance < $1.distance }.prefix(limit).map(\.index)
  }

  /// Whether the gap between rows leaves room for page names, and for a group's title.
  public var labelRoom: (names: Bool, title: Bool) {
    let gap = Canvas.rowGap * z
    return (gap >= 44, gap >= 22)
  }

  /// A page's name shows while the page is at least this wide on screen.
  public static let nameMinWidth = 56.0
  /// A group's title shows while its row is at least this wide on screen.
  public static let titleMinWidth = 80.0
}

// MARK: FocusZoom

/// 单页聚焦预览的缩放与内边距计算：未放大时在栏位之间居中呈现全貌，放大后无缝铺满整块屏幕。
public enum FocusZoom {
  /// 四周内边距，单位为逻辑点。
  public struct Insets: Equatable, Sendable {
    public var top: Double
    public var bottom: Double
    public var left: Double
    public var right: Double

    public init(top: Double = 0, bottom: Double = 0, left: Double = 0, right: Double = 0) {
      self.top = top
      self.bottom = bottom
      self.left = left
      self.right = right
    }
  }

  /// 一页画板在当前屏幕视口下的关键缩放档位。
  public struct Metrics: Equatable, Sendable {
    /// 完整放下整张画板的最小适配倍率。
    public var fitScale: Double
    /// 首次进入聚焦模式时的初始倍率：超长竖页按宽度适配，常规画板完整居中。
    public var initialScale: Double
    /// 初始是否顶部对齐（用于超长竖向网页设计稿）。
    public var startsAtTop: Bool
    /// 让画板高度恰好铺满屏幕安全区高度的倍率，适合宽屏桌面稿左右扫读。
    public var fillHeightScale: Double
    /// 是否值得在菜单中提供“铺满高度”快捷选项（宽稿高度倍率显著大于全貌倍率）。
    public var canFillHeight: Bool
    /// 双击时自动切换的目标阅读倍率。
    public var readingScale: Double
    /// 允许的最大缩放倍率。
    public var maxScale: Double

    public init(
      fitScale: Double = 1, initialScale: Double = 1, startsAtTop: Bool = false, fillHeightScale: Double = 1,
      canFillHeight: Bool = false, readingScale: Double = 1, maxScale: Double = 2.5
    ) {
      self.fitScale = fitScale
      self.initialScale = initialScale
      self.startsAtTop = startsAtTop
      self.fillHeightScale = fillHeightScale
      self.canFillHeight = canFillHeight
      self.readingScale = readingScale
      self.maxScale = maxScale
    }
  }

  /// 适配全貌时四周预留的呼吸留白。
  public static let fitPadding = 12.0
  /// 最低缩放倍率下限。
  public static let minScaleFloor = 0.05
  /// 最高缩放倍率上限。
  public static let maxScaleCap = 4.0

  /// 根据画板原始尺寸、屏幕尺寸、物理安全区和悬浮栏占位，计算全部缩放档位。
  public static func metrics(
    pageWidth: Double, pageHeight: Double, viewportWidth: Double, viewportHeight: Double, safe: Insets, bars: Insets
  ) -> Metrics {
    let pw = max(1, pageWidth)
    let ph = max(1, pageHeight)
    let roomW = max(1, viewportWidth - bars.left - bars.right - fitPadding * 2)
    let roomH = max(1, viewportHeight - bars.top - bars.bottom - fitPadding * 2)
    let fitW = roomW / pw
    let fitH = roomH / ph
    let fitScale = max(minScaleFloor, min(1, fitW, fitH))

    // 若画板极度修长（按高度硬塞比按宽度缩小超过 35%），初始改为按宽度铺开并顶部对齐，便于直接下滑阅读。
    let startsAtTop = fitH < fitW * 0.65 && fitW > fitScale * 1.15
    let initialScale = startsAtTop ? max(fitScale, min(1, fitW)) : fitScale

    let fullH = max(1, viewportHeight - safe.top - safe.bottom) / ph
    let rawMax = max(2.5, fullH * 2.0, fitScale * 6.0)
    let maxScale = min(maxScaleCap, max(initialScale * 2.0, rawMax))
    let fillHeightScale = min(maxScale, max(fitScale, fullH))
    let canFillHeight = fillHeightScale > fitScale * 1.15
    let readingScale =
      canFillHeight
      ? fillHeightScale
      : min(maxScale, max(initialScale * 2.2, 1.0))

    return Metrics(
      fitScale: fitScale, initialScale: initialScale, startsAtTop: startsAtTop,
      fillHeightScale: fillHeightScale, canFillHeight: canFillHeight, readingScale: readingScale,
      maxScale: maxScale)
  }

  /// 根据当前缩放后的内容尺寸与沉浸态，计算全屏 UIScrollView 的 contentInset：
  /// 内容小于可用视口时自动居中；一旦放大超过可用视口，内边距回落为安全区/栏高，让画板铺满全屏且边缘可滑出遮挡。
  public static func contentInsets(
    viewportWidth: Double, viewportHeight: Double, contentWidth: Double, contentHeight: Double, safe: Insets,
    bars: Insets, chromeHidden: Bool
  ) -> Insets {
    let horizontalSafeW = max(1, viewportWidth - safe.left - safe.right)
    let left: Double
    let right: Double
    if contentWidth <= horizontalSafeW {
      let extra = (horizontalSafeW - contentWidth) / 2
      left = safe.left + extra
      right = safe.right + extra
    } else {
      left = safe.left
      right = safe.right
    }

    let topBound = chromeHidden ? safe.top : bars.top
    let bottomBound = chromeHidden ? safe.bottom : bars.bottom
    let verticalAvail = max(1, viewportHeight - topBound - bottomBound)
    let top: Double
    let bottom: Double
    if contentHeight <= verticalAvail {
      let extra = (verticalAvail - contentHeight) / 2
      top = topBound + extra
      bottom = bottomBound + extra
    } else {
      top = topBound
      bottom = bottomBound
    }

    return Insets(top: top, bottom: bottom, left: left, right: right)
  }
}

// MARK: Markup

/// Just enough of HTML's tree building to find the body's children and theirs, without running
/// or loading anything: implied body, void and raw-text elements, comments, and end tags closing
/// what the parser would close.
enum MarkupTree {
  struct Child {
    var attributes: [String: String]
    var children: [[String: String]] = []
  }

  private static let void: Set<String> = [
    "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr", "param",
    "keygen",
  ]
  private static let rawText: Set<String> = [
    "script", "style", "textarea", "title", "xmp", "iframe", "noembed", "noframes",
  ]
  private static let head: Set<String> = [
    "html", "head", "meta", "link", "style", "script", "title", "base", "noscript", "template",
  ]
  /// Start tags that close an open paragraph.
  private static let closesParagraph: Set<String> = [
    "address", "article", "aside", "blockquote", "details", "dialog", "div", "dl", "fieldset", "figcaption", "figure",
    "footer", "form", "h1", "h2", "h3", "h4", "h5", "h6", "header", "hgroup", "hr", "main", "menu", "nav", "ol", "p",
    "pre", "section", "summary", "table", "ul", "li", "dd", "dt",
  ]
  private static let scope: Set<String> = [
    "applet", "caption", "html", "table", "td", "th", "marquee", "object", "template", "button", "svg", "math",
  ]
  private static let special: Set<String> = closesParagraph.union(scope).union([
    "body", "img", "input", "select", "textarea", "iframe", "tbody", "thead", "tfoot", "tr", "nav", "center",
  ])

  static func bodyChildren(_ html: String) -> [Child] {
    var children: [Child] = []
    var stack: [String] = []
    var inBody = false
    var foreign = 0
    var scanner = MarkupScanner(html)
    while let token = scanner.next() {
      switch token {
      case .text(let blank):
        if !blank { inBody = true }
      case .start(let name, let attributes, let selfClosing):
        if !inBody {
          if name == "body" {
            inBody = true
            continue
          }
          if head.contains(name) { continue }
          inBody = true
        }
        if name == "body" || name == "html" || name == "head" { continue }
        if foreign == 0 { closeImplied(before: name, in: &stack) }
        if stack.isEmpty {
          children.append(Child(attributes: attributes))
        } else if stack.count == 1, !children.isEmpty {
          children[children.count - 1].children.append(attributes)
        }
        let closed = void.contains(name) || (foreign > 0 && selfClosing) || rawText.contains(name)
        if name == "svg" || name == "math" { foreign += closed ? 0 : 1 }
        if !closed { stack.append(name) }
      case .end(let name):
        guard inBody, name != "body", name != "html", name != "br", name != "p" || stack.contains("p") else { continue }
        guard let at = matching(name, in: stack) else { continue }
        for popped in stack[at...] where popped == "svg" || popped == "math" { foreign = max(0, foreign - 1) }
        stack.removeSubrange(at...)
      }
    }
    return children
  }

  /// Where the end tag `name` closes to, or nil when the parser would ignore it.
  private static func matching(_ name: String, in stack: [String]) -> Int? {
    for index in stack.indices.reversed() {
      if stack[index] == name { return index }
      if special.contains(name) ? scope.contains(stack[index]) : special.contains(stack[index]) { return nil }
    }
    return nil
  }

  private static func closeImplied(before name: String, in stack: inout [String]) {
    func closeInScope(_ target: Set<String>, stopAtSpecial: Bool) {
      for index in stack.indices.reversed() {
        if target.contains(stack[index]) {
          stack.removeSubrange(index...)
          return
        }
        if scope.contains(stack[index]) { return }
        if stopAtSpecial, special.contains(stack[index]), !["address", "div", "p"].contains(stack[index]) { return }
      }
    }
    if closesParagraph.contains(name) { closeInScope(["p"], stopAtSpecial: false) }
    switch name {
    case "li": closeInScope(["li"], stopAtSpecial: true)
    case "dd", "dt": closeInScope(["dd", "dt"], stopAtSpecial: true)
    case "h1", "h2", "h3", "h4", "h5", "h6":
      if let last = stack.last, ["h1", "h2", "h3", "h4", "h5", "h6"].contains(last) { stack.removeLast() }
    case "option", "optgroup":
      if stack.last == "option" { stack.removeLast() }
      if name == "optgroup", stack.last == "optgroup" { stack.removeLast() }
    default: break
    }
  }
}

/// HTML's tokens as far as the tree above needs them.
struct MarkupScanner {
  enum Token: Equatable {
    case start(String, [String: String], selfClosing: Bool)
    case end(String)
    /// A run of text; `blank` when it is only whitespace.
    case text(blank: Bool)
  }

  private let text: [Unicode.Scalar]
  private var i = 0
  private var rawEnd: String?

  init(_ html: String) {
    text = Array(html.unicodeScalars)
  }

  private static func isSpace(_ c: Unicode.Scalar) -> Bool {
    c == " " || c == "\t" || c == "\n" || c == "\u{c}" || c == "\r"
  }

  private static func isLetter(_ c: Unicode.Scalar) -> Bool {
    (c >= "a" && c <= "z") || (c >= "A" && c <= "Z")
  }

  private func starts(with prefix: String, at index: Int, ignoringCase: Bool = false) -> Bool {
    var at = index
    for scalar in prefix.unicodeScalars {
      guard at < text.count else { return false }
      let c = text[at]
      if ignoringCase ? String(c).lowercased() != String(scalar).lowercased() : c != scalar { return false }
      at += 1
    }
    return true
  }

  private func find(_ needle: String, from index: Int) -> Int? {
    var at = index
    while at < text.count {
      if starts(with: needle, at: at) { return at }
      at += 1
    }
    return nil
  }

  mutating func next() -> Token? {
    if let raw = rawEnd {
      rawEnd = nil
      var at = i
      while at < text.count {
        if text[at] == "<", starts(with: "</" + raw, at: at, ignoringCase: true) {
          let after = at + 2 + raw.unicodeScalars.count
          if after >= text.count || Self.isSpace(text[after]) || text[after] == ">" || text[after] == "/" { break }
        }
        at += 1
      }
      i = at
      guard at < text.count else { return .end(raw) }
    }
    guard i < text.count else { return nil }
    if text[i] != "<" {
      var blank = true
      while i < text.count, text[i] != "<" {
        if !Self.isSpace(text[i]) { blank = false }
        i += 1
      }
      return .text(blank: blank)
    }
    if starts(with: "<!--", at: i) {
      i = find("-->", from: i + 4).map { $0 + 3 } ?? text.count
      return next()
    }
    guard i + 1 < text.count else {
      i = text.count
      return .text(blank: false)
    }
    let c = text[i + 1]
    if c == "!" || c == "?" || (c == "/" && !(i + 2 < text.count && Self.isLetter(text[i + 2]))) {
      i = find(">", from: i + 1).map { $0 + 1 } ?? text.count
      return next()
    }
    if c == "/" {
      i += 2
      let name = readName()
      i = find(">", from: i).map { $0 + 1 } ?? text.count
      return .end(name)
    }
    guard Self.isLetter(c) else {
      i += 1
      return .text(blank: false)
    }
    i += 1
    let name = readName()
    var attributes: [String: String] = [:]
    var selfClosing = false
    while i < text.count {
      let d = text[i]
      if d == ">" {
        i += 1
        break
      }
      if Self.isSpace(d) {
        i += 1
        continue
      }
      if d == "/" {
        selfClosing = i + 1 < text.count && text[i + 1] == ">"
        i += 1
        continue
      }
      selfClosing = false
      var attribute = String.UnicodeScalarView()
      attribute.append(d)
      i += 1
      while i < text.count, !Self.isSpace(text[i]), text[i] != "/", text[i] != ">", text[i] != "=" {
        attribute.append(text[i])
        i += 1
      }
      var value = ""
      var j = i
      while j < text.count, Self.isSpace(text[j]) { j += 1 }
      if j < text.count, text[j] == "=" {
        j += 1
        while j < text.count, Self.isSpace(text[j]) { j += 1 }
        var raw = String.UnicodeScalarView()
        if j < text.count, text[j] == "\"" || text[j] == "'" {
          let quote = text[j]
          j += 1
          while j < text.count, text[j] != quote {
            raw.append(text[j])
            j += 1
          }
          j += 1
        } else {
          while j < text.count, !Self.isSpace(text[j]), text[j] != ">" {
            raw.append(text[j])
            j += 1
          }
        }
        value = Self.decodeEntities(String(raw))
        i = j
      }
      let key = String(attribute).lowercased()
      if attributes[key] == nil { attributes[key] = value }
    }
    if ["script", "style", "textarea", "title", "xmp", "iframe", "noembed", "noframes"].contains(name) {
      rawEnd = name
    }
    return .start(name, attributes, selfClosing: selfClosing)
  }

  private mutating func readName() -> String {
    var name = String.UnicodeScalarView()
    while i < text.count, !Self.isSpace(text[i]), text[i] != "/", text[i] != ">" {
      name.append(text[i])
      i += 1
    }
    return String(name).lowercased()
  }

  private static let named: [String: String] = [
    "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{a0}", "middot": "·", "mdash": "—",
    "ndash": "–", "hellip": "…", "times": "×", "rarr": "→", "larr": "←",
  ]

  static func decodeEntities(_ value: String) -> String {
    guard value.contains("&") else { return value }
    return value.replacing(/&(#[xX][0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);/) { match in
      let body = String(match.1)
      if body.hasPrefix("#x") || body.hasPrefix("#X") {
        return UInt32(body.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String($0) } ?? String(match.0)
      }
      if body.hasPrefix("#") {
        return UInt32(body.dropFirst()).flatMap(Unicode.Scalar.init).map { String($0) } ?? String(match.0)
      }
      return named[body] ?? String(match.0)
    }
  }
}
