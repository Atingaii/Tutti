import Foundation

/// A card an agent draws in its reply: a fenced `ui <card>` block that holds settings, one per
/// line, and then a Markdown table. The app shows it as its title over that table.
///
/// The rules are the desktop's, and `reply-cards.json` in the tests holds what it makes of each
/// sample, so a change there comes here with a new file. Models say one thing in several ways, so
/// what they usually write is taken as well: a task list for steps, a table without its outer
/// pipes, a header left out, "(recommended)" on an option.
public struct ReplyCard: Equatable, Sendable {
  /// The fence's language, as in "```ui chart".
  public static let language = "ui"

  /// One image row of a `gallery` card: its file path or URL, its caption, and any extra columns
  /// joined with `" · "`.
  public struct GalleryItem: Equatable, Hashable, Sendable {
    public let path: String
    public let caption: String
    public let detail: String

    public init(path: String, caption: String = "", detail: String = "") {
      self.path = path
      self.caption = caption
      self.detail = detail
    }
  }

  /// A built-in card's name, or `<author>/<card>` for one from the Marketplace.
  public private(set) var type: String
  /// The settings, by lower-case name.
  public private(set) var settings: [String: String]
  /// The names of the table's columns; nil until the header row is whole.
  public private(set) var head: [String]?
  /// Rows of the table. A row counts once its line is whole, so half a row never shows.
  public private(set) var rows: [[String]] = []
  /// What `code`, `draft` and `app` carry as it is.
  public private(set) var raw: String?
  /// The lines of a finished block that no table could be read from.
  public private(set) var text: [String]?
  /// Whether the block is finished.
  public let done: Bool

  /// Reads the block of the card `name`, as `name(meta:)` gives it.
  public init(name: String, source: String, done: Bool) {
    let known = Self.kinds.contains(name)
    let alias = known || name.contains("/") ? nil : Self.aliases[name]
    type = alias?.type ?? name
    settings = alias?.kind.map { ["kind": $0] } ?? [:]
    self.done = done

    var body = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    if body.hasSuffix("\n") { body.removeLast() }
    var lines = body.components(separatedBy: "\n")
    if type == "code" || type == "draft" || type == "app" { lines = readRaw(lines) }
    readLines(lines)
    if done && rows.isEmpty && Self.trimmed(raw ?? "").isEmpty && settings["images"] == nil {
      text = lines.filter { !Self.trimmed($0).isEmpty && !Rule.setting.matches($0) }
    }
    settle()
  }

  /// The card a fence names after `ui`, as in "ui chart" or "ui someone/gantt"; `table` for none.
  public static func name(meta: String) -> String {
    Rule.name.first(meta)?[1]?.lowercased() ?? "table"
  }

  // MARK: Plain form

  /// The card as Markdown: its title over the table the agent wrote. `note` false leaves the note
  /// out, for a view that sets it in small text of its own.
  public func markdown(note: Bool = true) -> String {
    var parts: [String] = []
    if let title = settings["title"], !title.isEmpty { parts.append("**\(title)**") }
    if type == "code", let raw, !Self.trimmed(raw).isEmpty {
      let file = settings["file"].flatMap { $0.isEmpty ? nil : "\($0)\n\n" } ?? ""
      let longest = Rule.ticks.all(raw).compactMap { $0[0]?.count }.max() ?? 0
      let mark = String(repeating: "`", count: max(3, longest + 1))
      parts.append("\(file)\(mark)\(settings["lang"] ?? "")\n\(Rule.blankEnds.replacing(raw, with: ""))\n\(mark)")
      parts.append(
        rows.map { row in "\(row[0]). \(row.dropFirst().filter { !$0.isEmpty }.joined(separator: " "))" }
          .joined(separator: "\n"))
    } else if type == "draft", let raw, !Self.trimmed(raw).isEmpty {
      let lines = [("to", "To"), ("cc", "Cc"), ("subject", "Subject")].compactMap { key, label in
        settings[key].flatMap { $0.isEmpty ? nil : "\(label): \($0)" }
      }
      if !lines.isEmpty { parts.append(lines.joined(separator: "  \n")) }
      parts.append(Self.trimmed(raw))
    } else if let text {
      parts.append(text.joined(separator: "\n\n"))
    } else {
      parts.append(table)
    }
    if note, let said = self.note { parts.append(said) }
    return parts.filter { !$0.isEmpty }.joined(separator: "\n\n")
  }

  /// The card's heading, when present and non-empty.
  public var title: String? { settings["title"].flatMap { $0.isEmpty ? nil : $0 } }

  /// What the card adds under its table.
  public var note: String? { settings["note"].flatMap { $0.isEmpty ? nil : $0 } }

  /// The rows of a `gallery` card with usable paths, in row order; empty for every other card.
  public var galleryItems: [GalleryItem] {
    guard type == "gallery" else { return [] }
    return rows.compactMap { row in
      guard let first = row.first else { return nil }
      let path = Self.galleryPath(from: first)
      guard !path.isEmpty else { return nil }
      let caption = row.count > 1 ? Self.trimmed(row[1]) : ""
      let detail = row.dropFirst(2).map(Self.trimmed).filter { !$0.isEmpty }.joined(separator: " · ")
      return GalleryItem(path: path, caption: caption, detail: detail)
    }
  }

  /// The raw file paths or URLs named inside every `ui gallery` fence of `markdown`, in order;
  /// `ui gallery` blocks nested inside another code fence are ignored.
  public static func galleryPaths(in markdown: String) -> [String] {
    guard Rule.mayHold.matches(markdown) else { return [] }
    let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    let lines = normalized.components(separatedBy: "\n")
    var paths: [String] = []
    for fence in fences(lines) {
      let cardName = name(meta: fence.meta)
      guard cardName == "gallery" else { continue }
      let card = ReplyCard(name: cardName, source: fence.source, done: true)
      paths.append(contentsOf: card.galleryItems.map(\.path))
    }
    return paths
  }

  /// A reply with its cards as plain Markdown, for a copy or an export; the text itself when it
  /// holds none.
  public static func plain(_ markdown: String) -> String {
    guard Rule.mayHold.matches(markdown) else { return markdown }
    var lines = markdown.components(separatedBy: "\n")
    for fence in fences(lines).reversed() {
      let card = ReplyCard(name: name(meta: fence.meta), source: fence.source, done: true)
      lines.replaceSubrange(fence.lines, with: [card.markdown()])
    }
    return lines.joined(separator: "\n")
  }

  private var table: String {
    guard let head, !rows.isEmpty else { return "" }
    if head.allSatisfy(\.isEmpty) {
      return rows.map { row in
        let state = row.count > 1 ? row[1] : ""
        return "- \(state == "done" ? "[x] " : state == "waiting" ? "[ ] " : "")\(row[0])"
      }.joined(separator: "\n")
    }
    let rule = "|" + head.map { _ in "---" }.joined(separator: "|") + "|"
    return ([Self.line(head), rule] + rows.map(Self.line)).joined(separator: "\n")
  }

  private static func line(_ cells: [String]) -> String {
    "| " + cells.map { Rule.barePipe.replacing($0, with: "\\\\|") }.joined(separator: " | ") + " |"
  }

  // MARK: Fences

  private struct Fence {
    /// The words after `ui` on the fence's first line.
    let meta: String
    let source: String
    /// The lines the fence takes, its marks included.
    let lines: Range<Int>
  }

  /// The cards' fences in order; other fences are passed over, so a card shown as code stays code.
  private static func fences(_ lines: [String]) -> [Fence] {
    var found: [Fence] = []
    var index = 0
    while index < lines.count {
      guard let mark = Rule.fence.first(lines[index])?[1], let sign = mark.first else {
        index += 1
        continue
      }
      var end = index + 1
      while end < lines.count, !closes(lines[end], sign: sign, count: mark.count) { end += 1 }
      if let card = Rule.opens.first(lines[index]) {
        found.append(
          Fence(
            meta: trimmed((card[2] ?? "")), source: lines[(index + 1)..<max(index + 1, end)].joined(separator: "\n"),
            lines: index..<min(lines.count, end + 1)))
      }
      index = end + 1
    }
    return found
  }

  private static func closes(_ line: String, sign: Character, count: Int) -> Bool {
    let body = line.drop { $0 == " " }
    guard line.count - body.count <= 3 else { return false }
    let after = body.drop { $0 == sign }
    return body.count - after.count >= count && after.allSatisfy { $0 == " " || $0 == "\t" }
  }

  // MARK: Reading

  /// Takes the settings and the text of a card that carries text; gives back the notes after code.
  private mutating func readRaw(_ all: [String]) -> [String] {
    var lines = all
    var at = 0
    while at < lines.count, let match = Rule.rawSetting.first(lines[at]) {
      let key = (match[1] ?? "").lowercased()
      if done || at < lines.count - 1 || key == "title" { settings[key] = Self.unquoted(match[2] ?? "") }
      at += 1
    }
    if at < lines.count, Rule.blankOrRule.matches(lines[at]) {
      at += 1
    } else if !done && at >= lines.count - 1 {
      // The line being written may still turn out to be a setting.
      at = lines.count
    }
    if !done, let last = lines.last, !last.isEmpty, last.allSatisfy({ $0 == "`" }) { lines.removeLast() }
    at = min(at, lines.count)
    let notes = type == "code" ? lines.indices.first { $0 >= at && lines[$0].hasPrefix("|") } : nil
    let body = lines[at..<(notes ?? lines.count)].joined(separator: "\n")
    raw = Rule.fenceTail.replacing(Rule.fenceHead.replacing(body, with: ""), with: "")
    return notes.map { Array(lines[$0...]) } ?? []
  }

  private mutating func readLines(_ lines: [String]) {
    // Whether the header is one the model wrote, rather than one put in for a list.
    var written = false
    for (index, line) in lines.enumerated() {
      let partial = !done && index == lines.count - 1
      if Rule.outerPipe.matches(line)
        || (Rule.innerPipe.matches(line) && (head != nil || !Rule.startsSetting.matches(line)))
      {
        if partial || Rule.ruleRow.matches(line) { continue }
        let cells = Self.cells(line)
        if head != nil {
          rows.append(cells)
        } else {
          head = cells
          written = true
        }
        continue
      }
      if !written, let item = Rule.item.first(line) {
        if partial { continue }
        let text = item[2] ?? ""
        head = head ?? ["", ""]
        let state =
          if let box = item[1], box.lowercased() == "x" {
            "done"
          } else if Rule.underWay.matches(text) {
            "running"
          } else {
            item[1] == nil ? "" : "waiting"
          }
        rows.append([text, state])
        continue
      }
      guard let match = Rule.setting.first(line) else { continue }
      let key = (match[1] ?? "").lowercased()
      // A form's results are worked out on the computer.
      if key != "out", !partial || key == "title" { settings[key] = Self.unquoted(match[2] ?? "") }
    }
  }

  /// Brings the usual ways to say one thing to one.
  private mutating func settle() {
    if type != "gallery", rows.count > 1,
      rows.enumerated().allSatisfy({ index, row in
        Rule.number.first(row[0])?[1] == String(index + 1)
      })
    {
      for index in rows.indices { rows[index][0] = Rule.numberMark.replacing(rows[index][0], with: "") }
    }
    if type == "choice" {
      if settings["title"] == nil, let question = settings["question"], !question.isEmpty {
        settings["title"] = question
      }
      if settings["title"] == "" { settings["title"] = nil }
      for index in rows.indices where rows[index].dropFirst().allSatisfy(\.isEmpty) {
        guard let said = Rule.said.first(rows[index][0]) else { continue }
        rows[index].replaceSubrange(0..<min(2, rows[index].count), with: [said[1] ?? "", said[2] ?? ""])
      }
      let own = rows.indices.filter { rows[$0].count > 1 && Rule.saysRecommended.matches(rows[$0][1]) }
      if own.count == 1 {
        settings["best"] = settings["best"] ?? rows[own[0]][0]
        rows[own[0]][1] = Rule.saysRecommended.replacing(rows[own[0]][1], with: "")
      }
      if let at = rows.firstIndex(where: { Rule.recommended.matches($0[0]) }) {
        rows[at][0] = Rule.recommended.replacing(rows[at][0], with: "")
        settings["best"] = settings["best"] ?? rows[at][0]
      }
    }
    if type == "compare", let at = head?.firstIndex(where: { Rule.recommended.matches($0) }) {
      head![at] = Rule.recommended.replacing(head![at], with: "")
      settings["best"] = settings["best"] ?? head![at]
    }
    // One point of a line with a note in brackets is the point to mark.
    if type == "chart", settings["mark"] == nil, Rule.marksPoint.matches(settings["kind"] ?? "") {
      let noted = rows.indices.compactMap { index in Rule.noted.first(rows[index][0]).map { (index, $0) } }
      if noted.count == 1, let at = noted[0].1[1], let note = noted[0].1[2] {
        rows[noted[0].0][0] = at
        settings["mark"] = "\(at)\t\(note)"
      }
    }
  }

  /// The cells of a row, split at the pipes that are not escaped.
  private static func cells(_ line: String) -> [String] {
    let row = Rule.outerPipes.replacing(Rule.leadingBullet.replacing(trimmed(line), with: ""), with: "")
    var cells = [""]
    var escaped = false
    for scalar in row.unicodeScalars {
      if scalar == "|" && !escaped {
        cells.append("")
      } else {
        cells[cells.count - 1].unicodeScalars.append(scalar)
      }
      escaped = scalar == "\\"
    }
    return cells.map { trimmed($0).replacingOccurrences(of: "\\|", with: "|") }
  }

  private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

  /// Extracts a gallery path from a table cell, unwrapping enclosing backticks, Markdown image or
  /// link syntax (`![alt](<path>)`, `[label](path)`), and CommonMark `<...>` destination delimiters.
  private static func galleryPath(from cell: String) -> String {
    var value = stripBackticks(cell)
    if let destination = unwrapMarkdownLink(value) {
      value = destination
    }
    value = stripBackticks(value)
    value = unwrapAngleBrackets(value)
    return trimmed(value)
  }

  private static func stripBackticks(_ text: String) -> String {
    let value = trimmed(text)
    guard value.hasPrefix("`"), value.hasSuffix("`") else { return value }
    let leading = value.prefix { $0 == "`" }.count
    let trailing = value.reversed().prefix { $0 == "`" }.count
    guard leading == trailing, leading > 0 else { return value }
    guard value.count >= leading * 2 else { return "" }
    let inner = String(value.dropFirst(leading).dropLast(leading))
    let delimiter = String(repeating: "`", count: leading)
    if inner.contains(delimiter) { return value }
    return trimmed(inner)
  }

  private static func unwrapAngleBrackets(_ text: String) -> String {
    let value = trimmed(text)
    guard value.count >= 2, value.hasPrefix("<"), value.hasSuffix(">") else { return value }
    let inner = value.dropFirst().dropLast()
    guard !inner.contains("<"), !inner.contains(">") else { return value }
    return trimmed(String(inner))
  }

  /// Unwraps a standalone Markdown image or link cell (`![alt](dest)` or `[label](dest)`),
  /// supporting `<...>` paths with spaces, balanced parentheses in filenames, and optional titles.
  private static func unwrapMarkdownLink(_ text: String) -> String? {
    guard text.hasSuffix(")") else { return nil }
    var cursor = text.startIndex
    if cursor < text.endIndex, text[cursor] == "!" {
      cursor = text.index(after: cursor)
    }
    guard cursor < text.endIndex, text[cursor] == "[" else { return nil }

    cursor = text.index(after: cursor)
    var bracketDepth = 1
    var escaped = false
    while cursor < text.endIndex, bracketDepth > 0 {
      let ch = text[cursor]
      if escaped {
        escaped = false
      } else if ch == "\\" {
        escaped = true
      } else if ch == "[" {
        bracketDepth += 1
      } else if ch == "]" {
        bracketDepth -= 1
      }
      cursor = text.index(after: cursor)
    }
    guard bracketDepth == 0, cursor < text.endIndex, text[cursor] == "(" else { return nil }

    let finalParen = text.index(before: text.endIndex)
    var destStart = text.index(after: cursor)
    while destStart < finalParen, text[destStart].isWhitespace {
      destStart = text.index(after: destStart)
    }
    guard destStart < finalParen else { return "" }

    if text[destStart] == "<" {
      var i = text.index(after: destStart)
      var angleEscaped = false
      var closeAngle: String.Index?
      while i < finalParen {
        let ch = text[i]
        if angleEscaped {
          angleEscaped = false
        } else if ch == "\\" {
          angleEscaped = true
        } else if ch == ">" {
          closeAngle = i
          break
        } else if ch == "<" || ch == "\n" {
          return nil
        }
        i = text.index(after: i)
      }
      guard let closeAngle else { return nil }
      let trailing = trimmed(String(text[text.index(after: closeAngle)..<finalParen]))
      if !trailing.isEmpty, !isQuotedTitle(trailing) { return nil }
      return trimmed(String(text[text.index(after: destStart)..<closeAngle]))
    }

    var parenDepth = 1
    var scan = destStart
    var inQuote: Character?
    var scanEscaped = false
    var previousWasWhitespace = false
    while scan < finalParen {
      let ch = text[scan]
      if scanEscaped {
        scanEscaped = false
      } else if ch == "\\" {
        scanEscaped = true
      } else if let quote = inQuote {
        if ch == quote { inQuote = nil }
      } else if previousWasWhitespace && (ch == "\"" || ch == "'") {
        inQuote = ch
      } else if ch == "(" {
        parenDepth += 1
      } else if ch == ")" {
        parenDepth -= 1
        if parenDepth == 0 { return nil }
      }
      previousWasWhitespace = ch.isWhitespace
      scan = text.index(after: scan)
    }
    guard parenDepth == 1 else { return nil }

    let rawDest = trimmed(String(text[destStart..<finalParen]))
    return stripOptionalLinkTitle(rawDest)
  }

  private static func isQuotedTitle(_ text: String) -> Bool {
    guard text.count >= 2, let first = text.first, first == "\"" || first == "'", text.last == first else {
      return false
    }
    return true
  }

  private static func stripOptionalLinkTitle(_ dest: String) -> String {
    guard dest.count >= 4, let quote = dest.last, quote == "\"" || quote == "'" else { return dest }
    var index = dest.index(before: dest.endIndex)
    while index > dest.startIndex {
      index = dest.index(before: index)
      if dest[index] == quote {
        let isEscaped = index > dest.startIndex && dest[dest.index(before: index)] == "\\"
        if isEscaped { continue }
        if index > dest.startIndex, dest[dest.index(before: index)].isWhitespace {
          let prefix = trimmed(String(dest[..<index]))
          return prefix.isEmpty ? dest : prefix
        }
        return dest
      }
    }
    return dest
  }

  private static func unquoted(_ value: String) -> String {
    let value = trimmed(value)
    guard value.count > 1, value.hasPrefix("\""), value.hasSuffix("\"") else { return value }
    let inner = value.dropFirst().dropLast()
    return inner.contains("\"") ? value : String(inner)
  }

  /// The cards Kettu draws itself.
  private static let kinds: Set<String> = [
    "stats", "chart", "usage", "points", "compare", "checks", "steps", "facts", "table", "links", "files", "gallery",
    "code", "timeline", "choice", "ask", "form", "todo", "draft", "app",
  ]

  /// Names a block may give that belong to one of the built-in cards.
  private static let aliases: [String: (type: String, kind: String?)] = [
    "stat": ("stats", nil), "metric": ("stats", nil), "metrics": ("stats", nil),
    "bar": ("chart", "bar"), "column": ("chart", "column"), "line": ("chart", "line"), "area": ("chart", "area"),
    "stacked": ("chart", "stacked"), "share": ("chart", "share"), "pie": ("chart", "share"),
    "donut": ("chart", "share"), "scatter": ("chart", "scatter"),
    "link": ("links", nil), "file": ("files", nil), "fact": ("facts", nil), "point": ("points", nil),
    "step": ("steps", nil), "check": ("checks", nil), "question": ("ask", nil), "questions": ("ask", nil),
    "schedule": ("timeline", nil), "agenda": ("timeline", nil),
  ]

  /// The patterns of a block's lines, written once each. `\z` is the very end, which `$` is not.
  private enum Rule {
    static let mayHold = Pattern(#"(?im)(?:`{3}|~{3})[ \t]*ui(?:[ \t]|$)"#)
    static let fence = Pattern(#"^ {0,3}(`{3,}|~{3,})"#)
    static let opens = Pattern(#"(?i)^ {0,3}(`{3,}|~{3,})[ \t]*ui(?:[ \t]+(.*))?\z"#)
    static let name = Pattern(#"^\s*@?([A-Za-z0-9_-]+(?:/[A-Za-z0-9_.-]+)?)"#)
    static let setting = Pattern(#"(?i)^([a-z]+):\s*(.*)\z"#)
    static let startsSetting = Pattern(#"(?i)^[a-z]+:"#)
    /// The settings of the cards that carry text as it is, which ends them at the first other line.
    static let rawSetting = Pattern(
      #"(?i)^(title|file|lang|language|note|to|cc|subject|kind|submit|tone|height|src):\s*(.*)\z"#)
    static let ruleRow = Pattern(#"^\s*\|?\s*:?-+:?\s*(?:\|\s*:?-+:?\s*)*\|?\s*\z"#)
    static let outerPipe = Pattern(#"^\s*\|"#)
    static let innerPipe = Pattern(#"\s\|\s"#)
    static let outerPipes = Pattern(#"^\||(?<!\\)\|\z"#)
    static let barePipe = Pattern(#"(?<!\\)\|"#)
    static let leadingBullet = Pattern(#"^[-*]\s+(?=[^|]*\s\|)"#)
    static let item = Pattern(#"^\s*(?:[-*]|[0-9]+\.)\s+(?:\[([ xX~-])\]\s*)?(.+)\z"#)
    static let underWay = Pattern(#"中\z|^正在|ing(?![A-Za-z0-9_])"#)
    static let blankOrRule = Pattern(#"^(?:-{3,})?\s*\z"#)
    static let fenceHead = Pattern(#"^(?:-{3,}|\s*```[A-Za-z0-9_]*)\s*\n"#)
    static let fenceTail = Pattern(#"\n\s*```\s*\z"#)
    static let ticks = Pattern("`+")
    static let blankEnds = Pattern(#"^\n+|\s+\z"#)
    static let number = Pattern(#"^([0-9]+)[.、)]\s*\S"#)
    static let numberMark = Pattern(#"^[0-9]+[.、)]\s*"#)
    static let said = Pattern(#"^(.{1,24}?)[：:]\s*(.+)\z"#)
    static let recommended = Pattern(#"(?i)\s*[（(]\s*(?:推荐|建议|首选|おすすめ|추천|recommended)\s*[)）]\s*\z"#)
    static let saysRecommended = Pattern(#"^(?:我(?:的)?|最)?(?:推荐|建议)[：:，,]\s*"#)
    static let marksPoint = Pattern("line|area|column")
    static let noted = Pattern(#"^(.+?)\s*[（(](.+?)[)）]\z"#)
  }

  /// A regular expression over UTF-16 text, as the rules are written for.
  private struct Pattern: Sendable {
    private let regex: NSRegularExpression?

    init(_ pattern: String) { regex = try? NSRegularExpression(pattern: pattern) }

    func matches(_ text: String) -> Bool { first(text) != nil }

    /// The first match and its groups, nil where a group took no part.
    func first(_ text: String) -> [String?]? {
      regex?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)).map { groups($0, text) }
    }

    func all(_ text: String) -> [[String?]] {
      regex?.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { groups($0, text) } ?? []
    }

    func replacing(_ text: String, with template: String) -> String {
      regex?.stringByReplacingMatches(
        in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template) ?? text
    }

    private func groups(_ match: NSTextCheckingResult, _ text: String) -> [String?] {
      (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
    }
  }
}
