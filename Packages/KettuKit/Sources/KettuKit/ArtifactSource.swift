import Foundation

/// The start tags of an artifact's HTML as written, found without running or fully parsing it, as
/// the hosts find them: each element of a served page is marked with where its start tag lies, so
/// a comment's element can be found on the page again. Offsets are in UTF-16 units, as the hosts
/// count them.
public enum ArtifactSource {
  /// The attribute each start tag gets as it is served: the mark and its offset in the file.
  public static let attribute = "data-kettu-src"

  /// Elements whose text is not markup, so a tag inside one is no element.
  private static let rawText: Set<String> = [
    "script", "style", "textarea", "title", "xmp", "iframe", "noembed", "noframes", "noscript",
  ]

  /// A start tag: where its `<` is, its lowercase name and where the name ends.
  public struct StartTag: Equatable, Sendable {
    public var start: Int
    public var name: String
    public var nameEnd: Int
    /// After its `>`.
    public var end: Int
  }

  /// A new mark: eight lowercase letters and digits, new for each response.
  public static func newMark() -> String {
    String((0..<8).map { _ in "abcdefghijklmnopqrstuvwxyz0123456789".randomElement()! })
  }

  /// The HTML with each start tag marked with `mark` and its offset, as a frame is served it.
  public static func markSources(_ html: String, mark: String) -> String {
    let units = Array(html.utf16)
    var out: [UInt16] = []
    out.reserveCapacity(units.count + units.count / 8)
    var from = 0
    eachStartTag(units) { tag in
      out.append(contentsOf: units[from..<tag.nameEnd])
      out.append(contentsOf: " \(attribute)=\"\(mark):\(tag.start)\"".utf16)
      from = tag.nameEnd
    }
    guard from > 0 else { return html }
    out.append(contentsOf: units[from...])
    return String(decoding: out, as: UTF16.self)
  }

  /// The start tags written in the HTML, in order, outside comments and the text of raw text
  /// elements such as scripts, styles and text areas.
  public static func startTags(_ html: String) -> [StartTag] {
    var tags: [StartTag] = []
    eachStartTag(Array(html.utf16)) { tags.append($0) }
    return tags
  }

  private static func eachStartTag(_ html: [UInt16], _ visit: (StartTag) -> Void) {
    let n = html.count
    var i = 0
    while i < n {
      guard let lt = index(of: 0x3C, in: html, from: i), lt + 1 < n else { return }
      let next = html[lt + 1]
      if starts(html, at: lt, with: "<!--") {
        guard let end = index(of: "-->", in: html, from: lt + 4) else { return }
        i = end + 3
        continue
      }
      if next == 0x2F || next == 0x21 || next == 0x3F {
        // An end tag, a doctype or a processing instruction: no element starts in it.
        guard let end = index(of: 0x3E, in: html, from: lt + 2) else { return }
        i = end + 1
        continue
      }
      guard isLetter(next) else {
        i = lt + 1
        continue
      }
      var nameEnd = lt + 2
      while nameEnd < n {
        let c = html[nameEnd]
        if isSpace(c) || c == 0x2F || c == 0x3E { break }
        nameEnd += 1
      }
      // A tag the text ends inside is no element.
      guard let end = tagEnd(html, from: nameEnd) else { return }
      let name = String(decoding: html[(lt + 1)..<nameEnd], as: UTF16.self).lowercased()
      visit(StartTag(start: lt, name: name, nameEnd: nameEnd, end: end))
      i = end
      if name == "plaintext" { return }
      if rawText.contains(name) {
        guard let close = rawTextEnd(html, name: name, from: end) else { return }
        i = close
      }
    }
  }

  /// Where a start tag ends, after its `>`, reading its attributes from after its name; nil if it
  /// never does.
  private static func tagEnd(_ text: [UInt16], from: Int) -> Int? {
    let n = text.count
    var i = from
    while i < n {
      let c = text[i]
      if c == 0x3E { return i + 1 }
      if isSpace(c) || c == 0x2F {
        i += 1
        continue
      }
      // A name may begin with "=", as the tokenizer reads it; after that "=" starts the value.
      i += 1
      while i < n {
        let d = text[i]
        if isSpace(d) || d == 0x2F || d == 0x3E || d == 0x3D { break }
        i += 1
      }
      var j = i
      while j < n && isSpace(text[j]) { j += 1 }
      guard j < n, text[j] == 0x3D else { continue }
      j += 1
      while j < n && isSpace(text[j]) { j += 1 }
      if j < n, text[j] == 0x22 || text[j] == 0x27 {
        guard let close = index(of: text[j], in: text, from: j + 1) else { return nil }
        i = close + 1
      } else {
        while j < n && !isSpace(text[j]) && text[j] != 0x3E { j += 1 }
        i = j
      }
    }
    return nil
  }

  /// Where the end tag of a raw text element begins its last character, `</name` followed by a
  /// space, `/` or `>`, as the hosts resume; nil if it never closes.
  private static func rawTextEnd(_ text: [UInt16], name: String, from: Int) -> Int? {
    let close = Array("</\(name)".utf16)
    var i = from
    while i + close.count < text.count {
      var matches = true
      for (k, unit) in close.enumerated() where lower(text[i + k]) != unit {
        matches = false
        break
      }
      if matches {
        let after = text[i + close.count]
        if isSpace(after) || after == 0x2F || after == 0x3E { return i + close.count }
      }
      i += 1
    }
    return nil
  }

  private static func lower(_ c: UInt16) -> UInt16 { c >= 0x41 && c <= 0x5A ? c + 0x20 : c }

  private static func isSpace(_ c: UInt16) -> Bool {
    // Tab, line feed, form feed, carriage return and space, as HTML's tokenizer has them.
    c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0C || c == 0x0D
  }

  private static func isLetter(_ c: UInt16) -> Bool { (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) }

  private static func index(of unit: UInt16, in text: [UInt16], from: Int) -> Int? {
    var i = from
    while i < text.count {
      if text[i] == unit { return i }
      i += 1
    }
    return nil
  }

  private static func index(of string: String, in text: [UInt16], from: Int) -> Int? {
    var i = from
    while i < text.count {
      if starts(text, at: i, with: string) { return i }
      i += 1
    }
    return nil
  }

  private static func starts(_ text: [UInt16], at index: Int, with string: String) -> Bool {
    let units = Array(string.utf16)
    guard index + units.count <= text.count else { return false }
    return Array(text[index..<(index + units.count)]) == units
  }
}

/// A pin of a comment thread on the page it is on.
public struct CommentPinPlace: Equatable, Sendable {
  /// The thread's number, as its row shows it.
  public var number: Int
  /// The start tag of its element in the file shown; nil pins the page itself.
  public var source: Int?
}

extension Comments {
  /// The pins a page shows, as the desktop places them: the open threads, numbered in order, on
  /// their elements when they point into the file shown and still match, else on the page.
  public static func pins(_ threads: [CommentThread], file: String = ArtifactPaths.entry) -> [CommentPinPlace] {
    threads.filter { !$0.isResolved }.enumerated().map { index, thread in
      let anchor = thread.anchor
      let source = anchor.missing || anchor.path != file ? nil : anchor.offset
      return CommentPinPlace(number: index + 1, source: source)
    }
  }

  /// The sessions open comments can be sent to, best first: the project's own top-level sessions,
  /// the ones changing the artifact now first, then the one that wrote it last, then the rest by
  /// when they were last used.
  public static func sendTargets(
    _ sessions: [SessionSummary], project: String, editing: [String], author: String
  ) -> [SessionSummary] {
    let preferred = editing + [author]
    let rank = { (id: String) in preferred.firstIndex(of: id) ?? preferred.count }
    return sessions.filter {
      $0.projectPath == project && $0.origin == .user && $0.parentId == nil && $0.archivedAt == nil
    }
    .sorted { rank($0.id) == rank($1.id) ? $0.updatedAt > $1.updatedAt : rank($0.id) < rank($1.id) }
  }
}
