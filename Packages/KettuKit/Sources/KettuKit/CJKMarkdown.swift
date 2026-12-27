import Foundation

/// The desktop's Markdown rules for Chinese, Japanese and Korean text (`cjk-autolink.ts`,
/// `glued-links.ts`, `cjk-plugin.ts`), applied to the source before Foundation parses it:
/// - a bare address ends at CJK punctuation, at a delimiter CJK text follows, and where a CJK
///   letter joins it to the next address;
/// - `**`, `*` and `~~` next to CJK text open and close beside punctuation;
/// - only `~~` strikes through.
///
/// Code, link destinations, `<…>` and backslash escapes are left as written. Parse the result, then
/// pass it through `strip`.
public enum CJKMarkdown {
  /// Put between a delimiter and punctuation so CommonMark's flanking rule lets it open or close.
  /// A noncharacter, which no text holds; `strip` takes it out again.
  static let marker = Unicode.Scalar(0xFDD0 as UInt16)!

  public static func prepare(_ markdown: String) -> String {
    guard needsWork(markdown) else { return markdown }
    let lines = markdown.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false)
      .map { String($0) }
    var out: [String] = []
    out.reserveCapacity(lines.count)
    var block: [String] = []
    var fence: MathMarkup.FenceMarker?
    var inList = false
    var blankBefore = true
    var indentedCode = false
    /// How far in an indented code block starts: four past the text of the item it is in.
    var codeIndent = 4

    func flush() {
      guard !block.isEmpty else { return }
      out.append(inline(block.joined(separator: "\n")))
      block = []
    }

    for line in lines {
      if let open = fence {
        out.append(line)
        if MathMarkup.closesFence(line, opening: open) { fence = nil }
        continue
      }
      let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
      let body = String(unquoted(line))
      // A quote's empty line ends its paragraph too.
      if body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        flush()
        out.append(line)
        blankBefore = true
        continue
      }
      let item = MathMarkup.isListItem(line)
      let indent = MathMarkup.indentWidth(body)
      if item {
        inList = true
        let marked = body.drop(while: \.isWhitespace)
        let marker = marked.prefix(while: { !$0.isWhitespace })
        codeIndent = indent + marker.count + marked.dropFirst(marker.count).prefix(while: \.isWhitespace).count + 4
      } else if indent == 0 && blankBefore {
        inList = false
        codeIndent = 4
      }
      if let open = MathMarkup.openingFence(line, allowListPrefix: true, inList: inList) {
        flush()
        fence = open
        out.append(line)
        blankBefore = false
        continue
      }
      indentedCode = !item && indent >= codeIndent && (blankBefore || indentedCode)
      blankBefore = false
      // A link reference definition is its address, not text.
      if indentedCode || (trimmed.hasPrefix("[") && trimmed.contains("]:")) {
        flush()
        out.append(line)
        continue
      }
      // No span crosses into a list item, a heading or a table's row.
      if item || trimmed.hasPrefix("#") || trimmed.hasPrefix("|") { flush() }
      block.append(line)
    }
    flush()
    return out.joined(separator: "\n")
  }

  /// The line past the `>` marks of a quote.
  private static func unquoted(_ line: String) -> Substring {
    var rest = line[...]
    while true {
      let marked = rest.drop(while: { $0 == " " })
      guard rest.count - marked.count < 4, marked.first == ">" else { return rest }
      rest = marked.dropFirst()
      if rest.first == " " { rest = rest.dropFirst() }
    }
  }

  public static func strip(_ text: AttributedString) -> AttributedString {
    var text = text
    while let found = text.unicodeScalars.firstIndex(of: marker) {
      text.unicodeScalars.remove(at: found)
    }
    return text
  }

  /// Whether any rule could change `markdown`: a tilde, or CJK text with an asterisk or an address.
  private static func needsWork(_ markdown: String) -> Bool {
    var cjk = false
    var other = false
    var previous: UInt8 = 0
    for byte in markdown.utf8 {
      if byte == UInt8(ascii: "~") { return true }
      if byte >= 0xE2 { cjk = true }
      // `*`, the `:/` of an address, or the `w.` of `www.`.
      if byte == UInt8(ascii: "*") || (byte == UInt8(ascii: "/") && previous == UInt8(ascii: ":"))
        || (byte == UInt8(ascii: ".") && (previous | 0x20) == UInt8(ascii: "w"))
      {
        other = true
      }
      if cjk && other { return true }
      previous = byte
    }
    return false
  }

  // MARK: - One block's inline text

  private static func inline(_ block: String) -> String {
    let source = Array(block.unicodeScalars)
    var out: [Unicode.Scalar] = []
    /// Which of `out` is code, an address or a destination, which no delimiter rule touches.
    var opaque: [Bool] = []
    out.reserveCapacity(source.count)
    opaque.reserveCapacity(source.count)
    func emit(_ scalars: some Sequence<Unicode.Scalar>, asWritten: Bool) {
      for scalar in scalars {
        out.append(scalar)
        opaque.append(asWritten)
      }
    }

    let closers = codeClosers(source)
    let links = linkTexts(source, closers)
    /// Up to here the text is a link's, where an address is not linked again.
    var linkEnd = 0
    var i = 0
    while i < source.count {
      let scalar = source[i]
      if scalar == "\\", i + 1 < source.count {
        emit(source[i...i + 1], asWritten: true)
        i += 2
        continue
      }
      if scalar == "`" {
        let length = run(source, from: i)
        let end = closers[i].map { $0 + length } ?? i + length
        emit(source[i..<end], asWritten: true)
        i = end
        continue
      }
      if scalar == "<", let end = angleEnd(source, from: i) {
        emit(source[i..<end], asWritten: true)
        i = end
        continue
      }
      if scalar == "[", let close = links[i] {
        linkEnd = max(linkEnd, close)
      }
      if scalar == "]", i + 1 < source.count, source[i + 1] == "(", let end = destinationEnd(source, from: i + 1) {
        emit(source[i..<i + 1], asWritten: false)
        emit(source[i + 1..<end], asWritten: true)
        i = end
        continue
      }
      if let www = address(source, at: i) {
        var end = i
        while end < source.count, !source[end].properties.isWhitespace, source[end] != "<",
          !(source[end] == "|" && block.hasPrefix("|")), !(i < linkEnd && source[end] == "]")
        {
          end += 1
        }
        if i >= linkEnd, let cut = boundary(source, from: i, to: end) {
          let trimmed = trim(source, from: i, to: cut)
          let written = String(String.UnicodeScalarView(source[i..<trimmed]))
          if hasHost(written, www: www) {
            emit((www ? "[\(written)](http://\(written))" : "<\(written)>").unicodeScalars, asWritten: true)
            emit(source[trimmed..<cut], asWritten: false)
            i = cut
            continue
          }
        }
        emit(source[i..<end], asWritten: true)
        i = end
        continue
      }
      out.append(scalar)
      opaque.append(false)
      i += 1
    }
    return delimited(out, opaque)
  }

  /// Escapes single tildes, and marks the delimiters CJK text would keep from opening or closing.
  private static func delimited(_ text: [Unicode.Scalar], _ opaque: [Bool]) -> String {
    var result = String.UnicodeScalarView()
    result.reserveCapacity(text.count)
    var i = 0
    while i < text.count {
      let scalar = text[i]
      guard !opaque[i], scalar == "*" || scalar == "~" else {
        result.append(scalar)
        i += 1
        continue
      }
      var end = i
      while end < text.count, text[end] == scalar, !opaque[end] { end += 1 }
      if scalar == "~", end - i == 1 {
        result.append("\\")
        result.append(scalar)
        i = end
        continue
      }
      let before = i > 0 ? text[i - 1] : " "
      let after = end < text.count ? text[end] : " "
      let near = isCJK(before) || isCJK(after)
      let spaced = before.properties.isWhitespace || after.properties.isWhitespace
      // Opening before punctuation, right after a letter; an emoji counts, as on the desktop.
      let opens = !spaced && (near || isSymbol(before)) && isPunctuation(after) && !isPunctuation(before)
      // Closing after punctuation, right before a letter.
      let closes = !spaced && (near || isSymbol(after)) && isPunctuation(before) && !isPunctuation(after)
      if closes { result.append(marker) }
      result.append(contentsOf: text[i..<end])
      if opens { result.append(marker) }
      i = end
    }
    return String(result)
  }

  // MARK: - Addresses

  /// Whether an address starts at `i`, and if so whether it is a `www.` one.
  private static func address(_ text: [Unicode.Scalar], at i: Int) -> Bool? {
    let first = text[i].value | 0x20
    guard first == 0x68 || first == 0x77 else { return nil }
    if first == 0x68 {
      guard starts(text, at: i, with: "http://") || starts(text, at: i, with: "https://") else { return nil }
      if i > 0, text[i - 1].isASCII, text[i - 1].properties.isAlphabetic { return nil }
      return false
    }
    guard starts(text, at: i, with: "www.") else { return nil }
    if i > 0, !text[i - 1].properties.isWhitespace, !"(*_~[]".unicodeScalars.contains(text[i - 1]) { return nil }
    return true
  }

  private static func starts(_ text: [Unicode.Scalar], at i: Int, with prefix: String) -> Bool {
    var at = i
    for expected in prefix.unicodeScalars {
      guard at < text.count else { return false }
      let found = text[at]
      let lowered = found.value >= 0x41 && found.value <= 0x5A ? found.value + 0x20 : found.value
      guard lowered == expected.value else { return false }
      at += 1
    }
    return true
  }

  /// The punctuation `@streamdown/cjk` ends an address at.
  private static let addressEnds = Set("。．，、？！：；（）【】「」『』〈〉《》".unicodeScalars)

  /// Where the CJK rules end the address before Markdown's own end, or nil when they do not.
  private static func boundary(_ text: [Unicode.Scalar], from start: Int, to end: Int) -> Int? {
    var open = 0
    var i = start
    while i < end {
      let scalar = text[i]
      if addressEnds.contains(scalar) { return i }
      if isCJKLetter(scalar), starts(text, at: i + 1, with: "http://") || starts(text, at: i + 1, with: "https://") {
        return i
      }
      if scalar == "(" { open += 1 }
      if scalar == ")" { open -= 1 }
      if i > start, !scalar.isASCII {
        let previous = text[i - 1]
        // A `)` that closes one the address opened is part of it.
        let wrapper = previous == "*" || previous == "~" || (previous == ")" && open < 0)
        if wrapper, isCJKLetter(scalar) { return i }
        if "!\"'*,.:;?_~".unicodeScalars.contains(previous) || wrapper, isPunctuation(scalar) || isSymbol(scalar) {
          return i
        }
      }
      i += 1
    }
    return nil
  }

  /// Leaves off what GFM leaves off an address's end.
  private static func trim(_ text: [Unicode.Scalar], from start: Int, to end: Int) -> Int {
    var open = 0
    for scalar in text[start..<end] {
      if scalar == "(" { open += 1 }
      if scalar == ")" { open -= 1 }
    }
    var end = end
    while end > start {
      let last = text[end - 1]
      if last == ")", open < 0 {
        open += 1
      } else if !"!\"'*,.:;?_~".unicodeScalars.contains(last) {
        break
      }
      end -= 1
    }
    return end
  }

  private static func hasHost(_ written: String, www: Bool) -> Bool {
    if www { return written.count > 4 }
    guard let slashes = written.range(of: "//") else { return false }
    return written[slashes.upperBound...].first.map { $0.isLetter || $0.isNumber || $0 == "[" } ?? false
  }

  // MARK: - Spans

  private static func run(_ text: [Unicode.Scalar], from start: Int) -> Int {
    var end = start
    while end < text.count, text[end] == text[start] { end += 1 }
    return end - start
  }

  /// For each run of backticks that opens a code span, where its closing run starts.
  private static func codeClosers(_ text: [Unicode.Scalar]) -> [Int: Int] {
    var runs: [(start: Int, length: Int)] = []
    var i = 0
    while i < text.count {
      if text[i] == "`" {
        let length = run(text, from: i)
        runs.append((i, length))
        i += length
      } else {
        i += 1
      }
    }
    var later: [Int: [Int]] = [:]
    for found in runs.reversed() { later[found.length, default: []].append(found.start) }
    var closers: [Int: Int] = [:]
    var covered = 0
    for found in runs where found.start >= covered {
      // The nearest of the same length is last, once those passed are dropped.
      while let next = later[found.length]?.last, next <= found.start { later[found.length]?.removeLast() }
      guard let close = later[found.length]?.last else { continue }
      closers[found.start] = close
      covered = close + found.length
    }
    return closers
  }

  /// Each `[` of an inline or reference link, with where its `]` is.
  private static func linkTexts(_ text: [Unicode.Scalar], _ closers: [Int: Int]) -> [Int: Int] {
    var open: [Int] = []
    var links: [Int: Int] = [:]
    var i = 0
    while i < text.count {
      if text[i] == "\\" {
        i += 2
        continue
      }
      if let close = closers[i] {
        i = close + run(text, from: i)
        continue
      }
      if text[i] == "[" {
        open.append(i)
      } else if text[i] == "]", let start = open.popLast(), i + 1 < text.count, text[i + 1] == "(" || text[i + 1] == "["
      {
        links[start] = i
      }
      i += 1
    }
    return links
  }

  /// Past the `>` of an autolink or a tag that starts at `start`.
  private static func angleEnd(_ text: [Unicode.Scalar], from start: Int) -> Int? {
    var i = start + 1
    guard i < text.count, text[i].isASCII, text[i].properties.isAlphabetic || text[i] == "/" || text[i] == "!" else {
      return nil
    }
    while i < text.count, text[i] != "<", text[i] != "\n" {
      if text[i] == ">" { return i + 1 }
      i += 1
    }
    return nil
  }

  /// Past the `)` that closes the destination opening at `start`, on the same line.
  private static func destinationEnd(_ text: [Unicode.Scalar], from start: Int) -> Int? {
    var depth = 0
    var i = start
    while i < text.count, text[i] != "\n" {
      if text[i] == "\\" {
        i += 2
        continue
      }
      if text[i] == "(" { depth += 1 }
      if text[i] == ")" {
        depth -= 1
        if depth == 0 { return i + 1 }
      }
      i += 1
    }
    return nil
  }

  // MARK: - Characters

  private static func isPunctuation(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.properties.generalCategory {
    case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation, .initialPunctuation,
      .finalPunctuation, .otherPunctuation:
      true
    default:
      scalar.isASCII && isSymbol(scalar)
    }
  }

  private static func isSymbol(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.properties.generalCategory {
    case .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol: true
    default: false
    }
  }

  private static func isCJKLetter(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.value {
    case 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xAC00...0xD7AF, 0xF900...0xFAFF,
      0x20000...0x3FFFF:
      !isPunctuation(scalar)
    default: false
    }
  }

  /// A CJK letter, or the punctuation written with them.
  private static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.value {
    case 0x3000...0x303F, 0xFE30...0xFE4F, 0xFF00...0xFF60: true
    default: isCJKLetter(scalar)
    }
  }
}
