/// Whether a shell command, as written so far, goes on with the next line. The same rule as the
/// desktop app's `shell-open.ts`: it reads what decides that (quotes, brackets, operators, compound
/// commands and here-documents) and runs nothing. What it cannot follow is `unsure`, never a guess.
enum ShellEnd {
  case complete
  /// Only a backslash at its end carries it on.
  case line
  /// Something else than a backslash carries it on.
  case open
  case unsure
}

/// Text as the desktop reads it: UTF-16 units, so that a place in it is found at once and `\r\n` is
/// two of them.
typealias ShellText = ArraySlice<UInt16>

extension UInt16 {
  init(ascii scalar: Unicode.Scalar) { self = UInt16(UInt8(ascii: scalar)) }

  /// What the desktop's JavaScript takes for white space.
  var isShellSpace: Bool {
    switch self {
    case 0x09...0x0D, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF: true
    default: false
    }
  }

  var isShellDigit: Bool { (0x30...0x39).contains(self) }

  /// A letter, a digit or `_`.
  var isShellWord: Bool {
    isShellDigit || (0x41...0x5A).contains(self) || (0x61...0x7A).contains(self) || self == 0x5F
  }

  /// A letter, a digit, `_`, `.` or `-`.
  var isShellName: Bool { isShellWord || self == 0x2E || self == 0x2D }

  func isOne(of characters: StaticString) -> Bool {
    characters.withUTF8Buffer { $0.contains { UInt16($0) == self } }
  }
}

extension ShellText {
  init(_ text: String) { self = Array(text.utf16)[...] }

  var string: String { String(decoding: self, as: UTF16.self) }

  /// The unit at a place, or nil outside the text.
  func at(_ index: Int) -> UInt16? { indices.contains(index) ? self[index] : nil }

  func holds(_ characters: StaticString, at index: Int) -> Bool {
    characters.withUTF8Buffer { units in
      index >= startIndex && index + units.count <= endIndex
        && units.indices.allSatisfy { self[index + $0] == UInt16(units[$0]) }
    }
  }

  func find(_ character: Unicode.Scalar, from: Int) -> Int? {
    let unit = UInt16(ascii: character)
    return from < endIndex ? self[from...].firstIndex(of: unit) : nil
  }

  /// The first place at or after `from` whose unit is not one of these.
  func skip(from: Int, while belongs: (UInt16) -> Bool) -> Int {
    var i = from
    while i < endIndex, belongs(self[i]) { i += 1 }
    return i
  }
}

extension ShellEnd {
  private static let opens = [
    "if": "fi", "for": "done", "while": "done", "until": "done", "select": "done", "case": "esac", "{": "}",
  ]
  private static let closes = Set(opens.values)
  /// Words a command follows, as one follows a `;`.
  private static let leadWords: Set = ["then", "do", "else", "elif", "!", "time"]

  private static func endsKeyword(_ unit: UInt16) -> Bool { unit.isShellSpace || unit.isOne(of: ";&|()<>") }
  private static func endsWord(_ unit: UInt16) -> Bool { endsKeyword(unit) || unit.isOne(of: "'\"`\\") }

  /// Where the quote that opens before `from` ends.
  private static func quoteEnd(_ text: ShellText, from: Int, quote: UInt16, escapes: Bool) -> Int? {
    var i = from
    while i < text.endIndex {
      if escapes, text[i] == UInt16(ascii: "\\") {
        i += 1
      } else if text[i] == quote {
        return i
      }
      i += 1
    }
    return nil
  }

  /// A double-quoted text whose own commands hold quotes ends elsewhere than at the next quote.
  private static func nestsQuotes(_ inside: ShellText) -> Bool {
    let opened = inside.indices.count { inside.holds("$(", at: $0) }
    let closed = inside.count { $0 == UInt16(ascii: ")") }
    return closed < opened || !inside.count { $0 == UInt16(ascii: "`") }.isMultiple(of: 2)
  }

  /// The word after a `<<` that ends the here-document, and where that word itself ends.
  private static func heredoc(_ text: ShellText, at start: Int) -> (word: ShellText, tabs: Bool, end: Int)? {
    // Without a word after it, the `-` of a `<<-` is the word.
    if text.at(start + 2) == UInt16(ascii: "-"), let found = heredocWord(text, from: start + 3) {
      return (found.word, true, found.end)
    }
    return heredocWord(text, from: start + 2).map { ($0.word, false, $0.end) }
  }

  private static func heredocWord(_ text: ShellText, from: Int) -> (word: ShellText, end: Int)? {
    var i = text.skip(from: from) { $0.isOne(of: " \t") }
    if let quote = text.at(i), quote.isOne(of: "'\"") {
      let end = text.skip(from: i + 1) { $0 != quote && $0 != UInt16(ascii: "\n") }
      return end > i + 1 && text.at(end) == quote ? (text[(i + 1)..<end], end + 1) : nil
    }
    if text.at(i) == UInt16(ascii: "\\") { i += 1 }
    let end = text.skip(from: i, while: \.isShellName)
    return end > i ? (text[i..<end], end) : nil
  }

  static func of(_ command: String) -> ShellEnd {
    let text = ShellText(command)
    var closers: [String] = []
    var heredocs: [(word: ShellText, tabs: Bool)] = []
    // A command may start here, so a word such as `if` or `done` is one of the shell's.
    var leads = true
    var wordStart = true
    // The last thing was a pipe, `&&` or `||`.
    var joins = false
    var i = 0
    while i < text.count {
      let unit = text[i]
      if unit == UInt16(ascii: "\n") {
        i += 1
        for (word, tabs) in heredocs {
          var found = false
          while !found, i <= text.count {
            let end = text.find("\n", from: i) ?? text.count
            let line = text[i..<end]
            found = (tabs ? line.drop { $0 == UInt16(ascii: "\t") } : line) == word
            i = end + 1
          }
          if !found { return .open }
        }
        heredocs = []
        leads = true
        wordStart = true
        continue
      }
      if unit.isShellSpace {
        wordStart = true
        i += 1
        continue
      }
      if unit == UInt16(ascii: "#"), wordStart {
        // After a `$( )` it is part of the word, after a `( )` a comment.
        if text.at(i - 1) == UInt16(ascii: ")") { return .unsure }
        i = text.find("\n", from: i) ?? text.count
        continue
      }
      if unit == UInt16(ascii: "\\") {
        if i == text.count - 1 { return closers.isEmpty && heredocs.isEmpty ? .line : .open }
        // One before a line's end joins the lines; any other is part of a word.
        if text[i + 1] != UInt16(ascii: "\n") {
          leads = false
          wordStart = false
          joins = false
        }
        i += 2
        continue
      }
      if unit.isOne(of: ";&|") {
        let double = text.at(i + 1) == unit
        joins =
          unit == UInt16(ascii: "|")
          || (unit == UInt16(ascii: "&") && (double || text.at(i - 1) == UInt16(ascii: "|")))
        i += double ? 2 : 1
        leads = true
        wordStart = true
        continue
      }
      if unit == UInt16(ascii: "(") {
        closers.append(")")
        joins = false
        leads = true
        wordStart = true
        i += 1
        continue
      }
      if unit == UInt16(ascii: ")") {
        let top = closers.last
        // A pattern of `case` ends in one that nothing opened.
        if top == ")" { closers.removeLast() } else if top != "esac" { return .unsure }
        // A function's body follows its `()`.
        joins = text.at(i - 1) == UInt16(ascii: "(")
        leads = top == "esac" || joins
        wordStart = true
        i += 1
        continue
      }
      if text.holds("<<", at: i), text.at(i + 2) != UInt16(ascii: "<") {
        guard let found = heredoc(text, at: i) else { return .unsure }
        heredocs.append((found.word, found.tabs))
        i = found.end
        leads = false
        wordStart = false
        joins = false
        continue
      }
      if unit.isOne(of: "<>") {
        i += text.holds("<<<", at: i) ? 3 : 1
        leads = false
        joins = false
        wordStart = true
        continue
      }
      joins = false
      if unit.isOne(of: "'\"`") {
        let escapes = unit != UInt16(ascii: "'") || text.at(i - 1) == UInt16(ascii: "$")
        guard let end = quoteEnd(text, from: i + 1, quote: unit, escapes: escapes) else { return .open }
        if unit == UInt16(ascii: "\""), nestsQuotes(text[(i + 1)..<end]) { return .unsure }
        leads = false
        wordStart = false
        i = end + 1
        continue
      }
      if text.holds("${", at: i) {
        guard let end = text.find("}", from: i) else { return .unsure }
        let inside = text[(i + 2)..<end]
        if inside.contains(where: { $0.isOne(of: "'\"`\n") })
          || inside.indices.contains(where: { inside.holds("$(", at: $0) || inside.holds("${", at: $0) })
        {
          return .unsure
        }
        leads = false
        wordStart = false
        i = end + 1
        continue
      }
      var end = i + 1
      while end < text.count, !endsWord(text[end]), !text.holds("${", at: end) { end += 1 }
      if leads, wordStart, text.holds("\\\n", at: end) { return .unsure }
      // A word with a quote or a `$( )` in it is no keyword.
      let whole = wordStart && (end == text.count || endsKeyword(text[end]))
      let keyword = whole && leads ? text[i..<end].string : ""
      if let closer = opens[keyword] {
        closers.append(closer)
        leads = keyword != "for" && keyword != "select" && keyword != "case"
      } else if closes.contains(keyword) {
        if closers.popLast() != keyword { return .unsure }
        leads = false
      } else {
        leads = leadWords.contains(keyword)
      }
      wordStart = false
      i = end
    }
    return joins || !closers.isEmpty || !heredocs.isEmpty ? .open : .complete
  }
}
