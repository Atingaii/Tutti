import Foundation

/// Balanced binary reduction that builds a tree of depth at most `ceil(log2(items.count))`
/// instead of a linear left-leaning chain of depth `items.count`.
///
/// Essential when concatenating SwiftUI `Text` fragments (`Text("\($0)\($1)")`), where a linear
/// `.reduce` over thousands of runs builds a deep recursive `Text.Storage` tree that overflows the
/// 1 MB iOS main thread stack (`SIGSEGV`) during layout, diffing, or deallocation.
public enum BalancedReduce {
  public static func reduce<T>(_ items: [T], combine: (T, T) -> T) -> T? {
    guard !items.isEmpty else { return nil }
    if items.count == 1 { return items[0] }
    var level = items
    while level.count > 1 {
      var next: [T] = []
      next.reserveCapacity((level.count + 1) / 2)
      var i = 0
      while i < level.count {
        if i + 1 < level.count {
          next.append(combine(level[i], level[i + 1]))
        } else {
          next.append(level[i])
        }
        i += 2
      }
      level = next
    }
    return level[0]
  }
}

/// Strictly linear O(N) scanner for sent-message chips (`https://...`, `http://...`, `@...`),
/// web URLs, and leading slash commands, replacing Swift `Regex` (`libswift_StringProcessing`)
/// in synchronous SwiftUI rendering paths.
public enum SentChipScanner {
  public struct Token: Equatable, Sendable {
    public let range: Range<String.Index>
    public let isMention: Bool

    public init(range: Range<String.Index>, isMention: Bool) {
      self.range = range
      self.isMention = isMention
    }
  }

  /// Maximum length of a single chip token; longer unbroken blobs (e.g. pasted cookies or base64
  /// dumps) stay plain text so SwiftUI and TextKit 2 never lay out multi-kilobyte unbroken runs.
  public static let defaultMaxTokenLength = 2048
  /// Maximum number of inline chips emitted per text run to bound SwiftUI layout work on huge logs.
  public static let defaultMaxTokenCount = 256

  private static func isURLStop(_ ch: Character) -> Bool {
    ch.isWhitespace || ch == "<" || ch == ">" || ch == "(" || ch == ")" || ch == "[" || ch == "]"
  }

  private static func isURLTrailingPunctuation(_ ch: Character) -> Bool {
    switch ch {
    case ".", ",", ";", ":", "!", "?", "'", "\"": true
    default: false
    }
  }

  private static func isMentionTrailingPunctuation(_ ch: Character) -> Bool {
    switch ch {
    case ".", ",", ";", ":", "!", "?", "'", "\"", ")": true
    default: false
    }
  }

  /// Finds HTTP(S) URLs and `@` mentions in `text` in a single strictly O(N) forward pass.
  public static func tokens(
    in text: String,
    maxTokenLength: Int = defaultMaxTokenLength,
    maxTokens: Int = defaultMaxTokenCount
  ) -> [Token] {
    guard !text.isEmpty, maxTokens > 0 else { return [] }
    guard text.contains("@") || text.contains("://") else { return [] }

    var out: [Token] = []
    var i = text.startIndex
    let end = text.endIndex

    while i < end {
      let ch = text[i]
      if ch == "h", let schemeEnd = httpSchemeEnd(in: text, at: i) {
        var scan = schemeEnd
        var bodyCount = 0
        while scan < end, !isURLStop(text[scan]) {
          scan = text.index(after: scan)
          bodyCount += 1
        }
        var trimmedEnd = scan
        var trimmedBody = bodyCount
        while trimmedEnd > schemeEnd {
          let prev = text.index(before: trimmedEnd)
          if isURLTrailingPunctuation(text[prev]) {
            trimmedEnd = prev
            trimmedBody -= 1
          } else {
            break
          }
        }
        // Equivalent to `https?://[^\s<>()\[\]]+[^\s<>()\[\].,;:!?'"]`: at least 2 chars after `://`.
        if trimmedBody >= 2 {
          let totalLen = (schemeEnd == text.index(i, offsetBy: 8, limitedBy: end) ? 8 : 7) + trimmedBody
          if totalLen <= maxTokenLength {
            out.append(Token(range: i..<trimmedEnd, isMention: false))
            if out.count >= maxTokens { break }
          }
          i = trimmedEnd
        } else {
          // Advance past the entire non-stop punctuation tail so repeated punctuation is never rescanned.
          i = scan
        }
        continue
      }

      if ch == "@" {
        let afterAt = text.index(after: i)
        var scan = afterAt
        var bodyCount = 0
        while scan < end, !text[scan].isWhitespace {
          scan = text.index(after: scan)
          bodyCount += 1
        }
        var trimmedEnd = scan
        var trimmedBody = bodyCount
        while trimmedEnd > afterAt {
          let prev = text.index(before: trimmedEnd)
          if isMentionTrailingPunctuation(text[prev]) {
            trimmedEnd = prev
            trimmedBody -= 1
          } else {
            break
          }
        }
        // Equivalent to `@[^\s]+[^\s.,;:!?'")]`: at least 2 chars after `@`.
        if trimmedBody >= 2 {
          if 1 + trimmedBody <= maxTokenLength {
            out.append(Token(range: i..<trimmedEnd, isMention: true))
            if out.count >= maxTokens { break }
          }
          i = trimmedEnd
        } else {
          // Only whitespace or mention-trailing punctuation followed `@`, so nothing matchable lies in `afterAt..<scan`.
          i = scan
        }
        continue
      }

      i = text.index(after: i)
    }
    return out
  }

  /// Finds HTTP(S) web URL ranges in `text` in a single O(N) pass (without `@` mentions).
  public static func webURLRanges(
    in text: String,
    maxTokenLength: Int = defaultMaxTokenLength,
    maxTokens: Int = defaultMaxTokenCount
  ) -> [Range<String.Index>] {
    guard !text.isEmpty, maxTokens > 0, text.contains("://") else { return [] }
    var out: [Range<String.Index>] = []
    var i = text.startIndex
    let end = text.endIndex

    while i < end {
      let ch = text[i]
      if (ch == "h" || ch == "H"), let schemeEnd = httpSchemeEnd(in: text, at: i, caseInsensitive: true) {
        var scan = schemeEnd
        var bodyCount = 0
        while scan < end, !isURLStop(text[scan]) {
          scan = text.index(after: scan)
          bodyCount += 1
        }
        var trimmedEnd = scan
        var trimmedBody = bodyCount
        while trimmedEnd > schemeEnd {
          let prev = text.index(before: trimmedEnd)
          if isURLTrailingPunctuation(text[prev]) {
            trimmedEnd = prev
            trimmedBody -= 1
          } else {
            break
          }
        }
        if trimmedBody >= 2 {
          let schemeLen = text.distance(from: i, to: schemeEnd)
          if schemeLen + trimmedBody <= maxTokenLength {
            out.append(i..<trimmedEnd)
            if out.count >= maxTokens { break }
          }
          i = trimmedEnd
        } else {
          i = scan
        }
        continue
      }
      i = text.index(after: i)
    }
    return out
  }

  /// Strips a leading `http://` or `https://` prefix in O(1) without regex.
  public static func stripHTTPPrefix(_ token: String) -> String {
    if token.hasPrefix("https://") { return String(token.dropFirst(8)) }
    if token.hasPrefix("http://") { return String(token.dropFirst(7)) }
    return token
  }

  /// Matches a leading `/[A-Za-z0-9_:.-]+` slash command token in O(N) without regex.
  public static func leadingSlashCommand(in text: String) -> Range<String.Index>? {
    guard text.first == "/" else { return nil }
    var cursor = text.index(after: text.startIndex)
    let afterSlash = cursor
    while cursor < text.endIndex {
      let ch = text[cursor]
      guard ch.isASCII,
        ch.isLetter || ch.isNumber || ch == "_" || ch == ":" || ch == "." || ch == "-"
      else { break }
      cursor = text.index(after: cursor)
    }
    return cursor > afterSlash ? text.startIndex..<cursor : nil
  }

  private static func httpSchemeEnd(
    in text: String, at start: String.Index, caseInsensitive: Bool = false
  ) -> String.Index? {
    let rest = text[start...]
    if !caseInsensitive {
      if rest.hasPrefix("https://") { return text.index(start, offsetBy: 8) }
      if rest.hasPrefix("http://") { return text.index(start, offsetBy: 7) }
      return nil
    }
    if let end8 = text.index(start, offsetBy: 8, limitedBy: text.endIndex),
      text[start..<end8].lowercased() == "https://"
    {
      return end8
    }
    if let end7 = text.index(start, offsetBy: 7, limitedBy: text.endIndex),
      text[start..<end7].lowercased() == "http://"
    {
      return end7
    }
    return nil
  }
}

/// Strictly linear O(N) parsers replacing backtracking regexes across session rendering,
/// forms, artifact HTML inspection, and terminal log cleanup.
public enum SafeTextParsers {
  /// Validates `^[^\s@]+@[^\s@]+\.[^\s@]+$` in strictly O(N) time without backtracking.
  public static func isValidEmail(_ text: String) -> Bool {
    guard !text.isEmpty else { return false }
    var atIndex: String.Index?
    var dotAfterAt = false
    var lastCharWasDot = false
    var charsAfterAt = 0

    for idx in text.indices {
      let ch = text[idx]
      if ch.isWhitespace { return false }
      if ch == "@" {
        if atIndex != nil || idx == text.startIndex { return false }
        atIndex = idx
        continue
      }
      if atIndex != nil {
        if ch == "." {
          // Require at least one non-dot character between `@` and `.`.
          if charsAfterAt == 0 { return false }
          dotAfterAt = true
          lastCharWasDot = true
        } else {
          lastCharWasDot = false
        }
        charsAfterAt += 1
      }
    }
    guard atIndex != nil, dotAfterAt, !lastCharWasDot else { return false }
    return true
  }

  /// Finds the index immediately after any leading whitespace, HTML comments (`<!-- ... -->`,
  /// `<? ... >`) and `<!doctype ...>` declaration in strictly O(N) time, or the start when anything
  /// else comes before a doctype. What counts is what the HTML parser passes over, so markup
  /// put at the index stands before every tag.
  public static func htmlDoctypeEndIndex(in html: String) -> String.Index {
    let utf8 = html.utf8
    var i = utf8.startIndex
    let end = utf8.endIndex

    while i < end {
      let b = utf8[i]
      if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D || b == 0x0C {
        i = utf8.index(after: i)
        continue
      }
      if b == 0x3C {  // '<'
        if startsWithASCII(utf8, at: i, literal: "<!--") {
          guard let closeEnd = htmlCommentEnd(utf8, from: utf8.index(i, offsetBy: 4)) else {
            return html.startIndex
          }
          i = closeEnd
          continue
        }
        // `<?xml ...>` reads as a comment too.
        if startsWithASCII(utf8, at: i, literal: "<?") {
          guard let close = utf8[i...].firstIndex(of: 0x3E) else { return html.startIndex }
          i = utf8.index(after: close)
          continue
        }
        // Check for case-insensitive `<!doctype ...>`.
        if startsWithASCII(utf8, at: i, literal: "<!doctype", caseInsensitive: true) {
          var scan = utf8.index(i, offsetBy: 9)
          while scan < end {
            if utf8[scan] == 0x3E {  // '>'
              return utf8.index(after: scan)
            }
            scan = utf8.index(after: scan)
          }
          return html.startIndex
        }
      }
      break
    }
    return html.startIndex
  }

  /// Where a comment whose text starts at `start` ends: after `-->` or `--!>`, or at once for
  /// `<!-->` and `<!--->`.
  private static func htmlCommentEnd(_ utf8: String.UTF8View, from start: String.Index) -> String.Index? {
    for abrupt in [">", "->"] where startsWithASCII(utf8, at: start, literal: abrupt) {
      return utf8.index(start, offsetBy: abrupt.utf8.count)
    }
    var i = start
    while i < utf8.endIndex {
      if utf8[i] == 0x2D {  // '-'
        if startsWithASCII(utf8, at: i, literal: "-->") { return utf8.index(i, offsetBy: 3) }
        if startsWithASCII(utf8, at: i, literal: "--!>") { return utf8.index(i, offsetBy: 4) }
      }
      i = utf8.index(after: i)
    }
    return nil
  }

  /// Collapses each newline along with any surrounding whitespace (`\s*\n\s*`) into a single space
  /// in strictly O(N) time without regex backtracking.
  public static func collapseNewlines(_ text: String) -> String {
    guard text.contains("\n") else { return text }
    var out = ""
    out.reserveCapacity(text.count)
    var i = text.startIndex
    let end = text.endIndex
    while i < end {
      if text[i].isWhitespace {
        let wsStart = i
        var sawNewline = false
        while i < end, text[i].isWhitespace {
          if text[i] == "\n" || text[i] == "\r\n" { sawNewline = true }
          i = text.index(after: i)
        }
        if sawNewline {
          out.append(" ")
        } else {
          out.append(contentsOf: text[wsStart..<i])
        }
      } else {
        out.append(text[i])
        i = text.index(after: i)
      }
    }
    return out
  }

  /// Strips ANSI OSC (`ESC ] ... BEL/ST`), CSI (`ESC [ ... @-~`), and 2-byte (`ESC @-_`)
  /// escape sequences in strictly O(N) time without regex.
  public static func stripANSIEscapes(_ output: String) -> String {
    guard output.contains("\u{1B}") else { return output }
    let bytes = Array(output.utf8)
    let count = bytes.count
    var out: [UInt8] = []
    out.reserveCapacity(count)
    var i = 0

    while i < count {
      if bytes[i] == 0x1B, i + 1 < count {
        let next = bytes[i + 1]
        if next == 0x5D {  // OSC: ESC ] ... (BEL | ESC \)
          var j = i + 2
          var closed = false
          while j < count {
            if bytes[j] == 0x07 {
              j += 1
              closed = true
              break
            }
            if bytes[j] == 0x1B, j + 1 < count, bytes[j + 1] == 0x5C {
              j += 2
              closed = true
              break
            }
            if bytes[j] == 0x1B {
              break
            }
            j += 1
          }
          if closed {
            i = j
            continue
          }
        } else if next == 0x5B {  // CSI: ESC [ [0-9;?]* [ -/]* [@-~]
          var j = i + 2
          while j < count, (0x30...0x3F).contains(bytes[j]) { j += 1 }
          while j < count, (0x20...0x2F).contains(bytes[j]) { j += 1 }
          if j < count, (0x40...0x7E).contains(bytes[j]) {
            i = j + 1
            continue
          }
        } else if (0x40...0x5F).contains(next) {  // 2-byte ESC @-_
          i += 2
          continue
        }
      }
      out.append(bytes[i])
      i += 1
    }
    return String(decoding: out, as: UTF8.self)
  }

  /// Extracts leading bold text (`**...**` or `__...__`) from the first line of `text` in bounded
  /// O(N) time, replacing `/^(?:\*\*|__)(.+?)(?:\*\*|__)/`.
  public static func leadingBoldText(in text: String, maxScanChars: Int = 512) -> Substring? {
    guard text.hasPrefix("**") || text.hasPrefix("__") else { return nil }
    let afterOpen = text.index(text.startIndex, offsetBy: 2)
    guard afterOpen < text.endIndex else { return nil }
    // Restrict search to the first line (matching `.` not crossing `\n`) and cap scan length.
    var lineEnd = afterOpen
    var scanned = 0
    while lineEnd < text.endIndex, text[lineEnd] != "\n", text[lineEnd] != "\r", scanned < maxScanChars {
      lineEnd = text.index(after: lineEnd)
      scanned += 1
    }
    // Find earliest closing `**` or `__` with at least 1 character inside (matching `.+?`).
    var cursor = afterOpen
    while cursor < lineEnd {
      let next = text.index(after: cursor)
      guard next < lineEnd else { break }
      if text[next...].hasPrefix("**") || text[next...].hasPrefix("__") {
        let candidate = text[afterOpen..<next]
        return candidate.isEmpty ? nil : candidate
      }
      cursor = next
    }
    return nil
  }

  /// Parses an MCP tool call title (`mcp__<server>__<tool>`, `kettu: <tool>`, `kettu.<tool>`,
  /// `kettu_<tool>`, `kettu/<tool>`) in strictly O(N) time, replacing backtracking `wholeMatch`
  /// regexes (`claudeName`, `colonName`, `joinedName`).
  public static func parseMcpToolTitle(_ rawTitle: String) -> (server: String, tool: String, direct: Bool)? {
    let name = rawTitle.trimmingCharacters(in: .whitespaces)
    guard !name.isEmpty else { return nil }

    // 1. `mcp__(\S+?)__(\S+)`
    if name.hasPrefix("mcp__") {
      let afterPrefix = name.index(name.startIndex, offsetBy: 5)
      if afterPrefix < name.endIndex, !name[afterPrefix...].contains(where: \.isWhitespace) {
        if let sep = name[afterPrefix...].range(of: "__"),
          sep.lowerBound > afterPrefix,
          sep.upperBound < name.endIndex
        {
          return (String(name[afterPrefix..<sep.lowerBound]), String(name[sep.upperBound...]), true)
        }
      }
      return nil
    }

    // 2. `kettu\s*[:：]\s*([a-z0-9_]+)` and `kettu([_.\/])([a-z0-9_]+)`
    if name.hasPrefix("kettu") {
      var cursor = name.index(name.startIndex, offsetBy: 5)
      guard cursor < name.endIndex else { return nil }

      // `kettu([_.\/])([a-z0-9_]+)`
      let sep = name[cursor]
      if sep == "_" || sep == "." || sep == "/" {
        let toolStart = name.index(after: cursor)
        guard toolStart < name.endIndex, isLowerAlnumUnderscore(name[toolStart...]) else { return nil }
        return ("kettu", String(name[toolStart...]), sep != ".")
      }

      // `kettu\s*[:：]\s*([a-z0-9_]+)`
      while cursor < name.endIndex, name[cursor].isWhitespace {
        cursor = name.index(after: cursor)
      }
      guard cursor < name.endIndex, name[cursor] == ":" || name[cursor] == "：" else { return nil }
      cursor = name.index(after: cursor)
      while cursor < name.endIndex, name[cursor].isWhitespace {
        cursor = name.index(after: cursor)
      }
      guard cursor < name.endIndex, isLowerAlnumUnderscore(name[cursor...]) else { return nil }
      return ("kettu", String(name[cursor...]), true)
    }

    return nil
  }

  /// Parses `/(?:mcp__kettu__|kettu\s*[:：]\s*|kettu[_.\/])?([a-z_]+)/` in strictly O(N) time.
  public static func parseWorkflowToolName(_ title: String) -> String? {
    let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return nil }

    var start = text.startIndex
    if text.hasPrefix("mcp__kettu__") {
      start = text.index(start, offsetBy: 12)
    } else if text.hasPrefix("kettu") {
      var cursor = text.index(start, offsetBy: 5)
      if cursor < text.endIndex {
        let ch = text[cursor]
        if ch == "_" || ch == "." || ch == "/" {
          start = text.index(after: cursor)
        } else {
          while cursor < text.endIndex, text[cursor].isWhitespace {
            cursor = text.index(after: cursor)
          }
          if cursor < text.endIndex, text[cursor] == ":" || text[cursor] == "：" {
            cursor = text.index(after: cursor)
            while cursor < text.endIndex, text[cursor].isWhitespace {
              cursor = text.index(after: cursor)
            }
            start = cursor
          }
        }
      }
    }

    guard start < text.endIndex else { return nil }
    for ch in text[start...] {
      guard ch.isASCII, (ch >= "a" && ch <= "z") || ch == "_" else { return nil }
    }
    return String(text[start...])
  }

  // MARK: - Helpers

  private static func isLowerAlnumUnderscore(_ slice: Substring) -> Bool {
    guard !slice.isEmpty else { return false }
    return slice.allSatisfy { ch in
      ch.isASCII && ((ch >= "a" && ch <= "z") || (ch >= "0" && ch <= "9") || ch == "_")
    }
  }

  private static func startsWithASCII(
    _ utf8: String.UTF8View, at start: String.UTF8View.Index, literal: String, caseInsensitive: Bool = false
  ) -> Bool {
    var i = start
    for target in literal.utf8 {
      guard i < utf8.endIndex else { return false }
      var actual = utf8[i]
      if caseInsensitive, actual >= 0x41, actual <= 0x5A {
        actual += 32
      }
      if actual != target { return false }
      i = utf8.index(after: i)
    }
    return true
  }
}
