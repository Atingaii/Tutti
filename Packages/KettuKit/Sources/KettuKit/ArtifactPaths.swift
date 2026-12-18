import Foundation

/// An artifact's files as its origin serves them, the way the desktop serves them: each version's
/// files under `/_kettu/v/<n>/`, so a page's relative paths stay in its version, and nothing else
/// but Kettu's own reserved paths.
public enum ArtifactPaths {
  /// The page an artifact opens on.
  public static let entry = "index.html"
  /// A canvas document, the entry of a canvas made of a file per page.
  public static let canvas = "canvas.json"
  /// Kettu's own paths start with it, so no artifact file may.
  public static let reserved = "_kettu"

  private static let versionPrefix = "\(reserved)/v/"

  /// A file of a version a request asks for.
  public struct Served: Hashable, Sendable {
    /// One page of an older canvas, by its group, 0 outside any, and its place there from 1.
    public struct Page: Hashable, Sendable {
      public var group: Int
      public var index: Int
    }

    public var version: Int
    public var path: String
    /// For an older canvas's entry page alone: one of its pages, shown by itself.
    public var page: Page?
  }

  /// The path of a version's file on its origin, escaped for a URL, from its root.
  public static func urlPath(version: Int, path: String = entry) -> String {
    let escaped = path.split(separator: "/", omittingEmptySubsequences: false).map {
      $0.addingPercentEncoding(withAllowedCharacters: segment) ?? ""
    }
    return "/\(versionPrefix)\(version)/\(escaped.joined(separator: "/"))"
  }

  /// What a URL's path, as escaped in it, and its query ask for: a version's file, a folder's
  /// path standing for the `index.html` in it. Nil for any path that names no file of a version.
  public static func served(percentEncodedPath: String, query: [URLQueryItem]) -> Served? {
    guard percentEncodedPath.hasPrefix("/"),
      let decoded = String(percentEncodedPath.dropFirst()).removingPercentEncoding,
      decoded.hasPrefix(versionPrefix)
    else { return nil }
    let after = decoded.dropFirst(versionPrefix.count)
    guard let slash = after.firstIndex(of: "/"), after[..<slash].wholeMatch(of: /[1-9][0-9]{0,8}/) != nil,
      let version = Int(after[..<slash])
    else { return nil }
    let rest = String(after[after.index(after: slash)...])
    let path = rest.isEmpty || rest.hasSuffix("/") ? rest + entry : rest
    guard pathProblem(path) == nil else { return nil }
    var served = Served(version: version, path: path)
    let pages = query.filter { $0.name == "page" }
    guard pages.count <= 1 else { return nil }
    if let raw = pages.first?.value {
      guard path == entry, let match = raw.wholeMatch(of: /(0|[1-9][0-9]{0,3})\.([1-9][0-9]{0,3})/),
        let group = Int(match.1), let index = Int(match.2)
      else { return nil }
      served.page = Served.Page(group: group, index: index)
    }
    return served
  }

  /// Why `path` cannot be an artifact file's path, or nil when it may be one.
  static func pathProblem(_ path: String) -> String? {
    if path.isEmpty || path.count > 512 { return "length" }
    if path.hasPrefix("/") || path.hasPrefix(reserved) { return "root" }
    for scalar in path.unicodeScalars where scalar.value < 0x20 || scalar.value == 0x7F || scalar == "\\" {
      return "character"
    }
    for segment in path.split(separator: "/", omittingEmptySubsequences: false)
    where segment.isEmpty || segment == "." || segment == ".." {
      return "segment"
    }
    return nil
  }

  /// The type a file is served with, by its extension; an unknown one is plain bytes.
  public static func contentType(_ path: String) -> String {
    let name = path.split(separator: "/").last.map(String.init) ?? path
    guard let dot = name.lastIndex(of: "."), dot > name.startIndex else { return "application/octet-stream" }
    return types[name[name.index(after: dot)...].lowercased()] ?? "application/octet-stream"
  }

  public static func isHTML(_ path: String) -> Bool { contentType(path).hasPrefix("text/html") }

  private static let segment = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))

  private static let types: [String: String] = [
    "html": "text/html; charset=utf-8", "htm": "text/html; charset=utf-8", "css": "text/css; charset=utf-8",
    "js": "text/javascript; charset=utf-8", "mjs": "text/javascript; charset=utf-8",
    "json": "application/json; charset=utf-8", "map": "application/json; charset=utf-8",
    "webmanifest": "application/manifest+json; charset=utf-8", "txt": "text/plain; charset=utf-8",
    "md": "text/markdown; charset=utf-8", "csv": "text/csv; charset=utf-8",
    "tsv": "text/tab-separated-values; charset=utf-8", "xml": "application/xml; charset=utf-8",
    "svg": "image/svg+xml", "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif",
    "webp": "image/webp", "avif": "image/avif", "bmp": "image/bmp", "ico": "image/x-icon", "woff": "font/woff",
    "woff2": "font/woff2", "ttf": "font/ttf", "otf": "font/otf", "mp3": "audio/mpeg", "wav": "audio/wav",
    "ogg": "audio/ogg", "m4a": "audio/mp4", "mp4": "video/mp4", "webm": "video/webm", "wasm": "application/wasm",
    "pdf": "application/pdf", "glb": "model/gltf-binary", "gltf": "model/gltf+json",
  ]
}
