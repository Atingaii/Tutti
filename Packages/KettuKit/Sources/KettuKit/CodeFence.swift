import Foundation

/// A Markdown code block's parsed fence info string: the language from its first word and the
/// optional title or file name declared beside it, as the desktop parses code fences.
public struct CodeFence: Equatable, Hashable, Sendable {
  /// The fence's language token, such as `"ts"` from `ts title="src/clock.ts"` or `ts:src/clock.ts`.
  public let language: String?
  /// The fence's title or file name, when present and non-empty.
  public let title: String?
  /// The card a `ui` fence holds, as `ui chart` does; nil for every other fence.
  public let card: String?

  /// The label shown in the code block's header: its title when present, otherwise its language.
  public var header: String? { title ?? language }

  public init(language: String?, title: String? = nil) {
    self.language = Self.nonEmpty(language)
    self.title = Self.nonEmpty(title)
    self.card = nil
  }

  /// Parses a Markdown fence info string such as `ts title="src/clock.ts"`, `python title='app.py'`,
  /// `sh title=deploy.sh`, `ts:src/clock.ts`, `ts src/clock.ts`, or `ts {1,3} showLineNumbers`.
  public init(info: String?) {
    guard let raw = info?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
      self.language = nil
      self.title = nil
      self.card = nil
      return
    }

    let firstEnd = raw.firstIndex(where: \.isWhitespace) ?? raw.endIndex
    let firstWord = raw[..<firstEnd]
    let tail = raw[firstEnd...].drop(while: \.isWhitespace)

    let parsedLanguage: String?
    let colonTitle: String?
    let meta: Substring

    if Self.startsWithAttribute(firstWord) {
      // No language precedes the attributes (e.g. `title="src/clock.ts"`).
      parsedLanguage = nil
      colonTitle = nil
      meta = raw[...]
    } else if let colon = firstWord.firstIndex(of: ":"), colon > firstWord.startIndex {
      parsedLanguage = Self.nonEmpty(String(firstWord[..<colon]))
      let afterColon = firstWord.index(after: colon)
      colonTitle = afterColon < firstWord.endIndex ? Self.nonEmpty(String(firstWord[afterColon...])) : nil
      meta = tail
    } else {
      parsedLanguage = Self.nonEmpty(String(firstWord))
      colonTitle = nil
      meta = tail
    }

    let metaTitle = Self.parseTitle(in: meta)
    self.language = parsedLanguage
    self.title = metaTitle ?? colonTitle
    self.card = firstWord.lowercased() == ReplyCard.language ? ReplyCard.name(meta: String(tail)) : nil
  }

  private static func nonEmpty(_ value: String?) -> String? {
    guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
    return trimmed
  }

  /// Whether a token begins with an `identifier=` attribute assignment.
  private static func startsWithAttribute(_ token: Substring) -> Bool {
    guard let equals = token.firstIndex(of: "="), equals > token.startIndex else { return false }
    return isAttributeName(token[..<equals])
  }

  private static func isAttributeName(_ text: Substring) -> Bool {
    guard let first = text.first, first.isASCII, first.isLetter else { return false }
    return text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
  }

  /// Matches bare path-like tokens in fence metadata (e.g. `src/usage/day-key.ts`, `app.py`),
  /// mirroring the desktop's `PATHLIKE` rule in strictly O(N) time without regex backtracking.
  private static func isPathLike(_ word: String) -> Bool {
    guard !word.isEmpty else { return false }
    var hasSlash = false
    var segmentLen = 0
    var lastSlashIndex: String.Index?

    for idx in word.indices {
      let ch = word[idx]
      if ch == "/" || ch == "\\" {
        guard segmentLen > 0 else { return false }
        hasSlash = true
        lastSlashIndex = idx
        segmentLen = 0
      } else if isPathWordChar(ch, allowTilde: true) {
        segmentLen += 1
      } else {
        return false
      }
    }
    // Trailing slash is not allowed by either branch.
    guard segmentLen > 0 else { return false }

    let leafStart = lastSlashIndex.map { word.index(after: $0) } ?? word.startIndex
    let leaf = word[leafStart...]
    // Branch 2: `(?:[\w.~@-]+[\\/])+[\w.@-]+$` (has slash, leaf has no `~`).
    if hasSlash && !leaf.contains("~") {
      return true
    }
    // Branch 1: `(?:[\w.~@-]+[\\/])*[\w.@-]*\.[\w-]+$` (leaf has a dot, no `~`, valid ext).
    guard let dot = leaf.lastIndex(of: ".") else { return false }
    let beforeDot = leaf[..<dot]
    let afterDot = leaf[leaf.index(after: dot)...]
    guard !afterDot.isEmpty else { return false }
    guard !beforeDot.contains("~") else { return false }
    return afterDot.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
  }

  private static func isPathWordChar(_ ch: Character, allowTilde: Bool) -> Bool {
    ch.isLetter || ch.isNumber || ch == "_" || ch == "." || ch == "@" || ch == "-" || (allowTilde && ch == "~")
  }

  /// Extracts the title from the fence metadata after the language word.
  /// Supports `title=`, `file=`, `filename=`, and `name=` (double-quoted, single-quoted, or
  /// unquoted), falling back to the first bare path-like word.
  private static func parseTitle(in meta: Substring) -> String? {
    guard !meta.isEmpty else { return nil }

    var explicitTitle: String?
    var fileTitle: String?
    var pathTitle: String?

    var index = meta.startIndex
    while index < meta.endIndex {
      while index < meta.endIndex, meta[index].isWhitespace {
        index = meta.index(after: index)
      }
      guard index < meta.endIndex else { break }

      // Skip brace metadata blocks such as `{1,3}` or `{1, 3}`.
      if meta[index] == "{" {
        while index < meta.endIndex, meta[index] != "}" {
          index = meta.index(after: index)
        }
        if index < meta.endIndex { index = meta.index(after: index) }
        continue
      }

      // Check for a `key=value` attribute starting at `index`.
      if let (key, value, nextIndex) = readAttribute(in: meta, from: index) {
        index = nextIndex
        if let clean = nonEmpty(value) {
          switch key.lowercased() {
          case "title":
            if explicitTitle == nil { explicitTitle = clean }
          case "file", "filename", "name":
            if fileTitle == nil { fileTitle = clean }
          default:
            break
          }
        }
        continue
      }

      // Read a standalone word (such as `showLineNumbers` or `src/clock.ts`).
      let start = index
      while index < meta.endIndex, !meta[index].isWhitespace {
        index = meta.index(after: index)
      }
      let word = String(meta[start..<index])
      if pathTitle == nil, !word.contains("="), isPathLike(word) {
        pathTitle = word
      }
    }

    return explicitTitle ?? fileTitle ?? pathTitle
  }

  /// Reads an `identifier=value` pair at `start`, advancing past quoted values (including spaces
  /// and escaped quotes). Returns `nil` if `start` does not begin an attribute assignment.
  private static func readAttribute(in text: Substring, from start: Substring.Index) -> (
    key: Substring, value: String?, next: Substring.Index
  )? {
    var cursor = start
    while cursor < text.endIndex, !text[cursor].isWhitespace, text[cursor] != "=" {
      cursor = text.index(after: cursor)
    }
    guard cursor < text.endIndex, text[cursor] == "=" else { return nil }
    let key = text[start..<cursor]
    guard isAttributeName(key) else { return nil }

    let valueStart = text.index(after: cursor)
    guard valueStart < text.endIndex, !text[valueStart].isWhitespace else {
      return (key, nil, valueStart)
    }

    let first = text[valueStart]
    if first == "\"" || first == "'" {
      var i = text.index(after: valueStart)
      var value = ""
      while i < text.endIndex {
        let ch = text[i]
        if ch == "\\" {
          let next = text.index(after: i)
          if next < text.endIndex, text[next] == first || text[next] == "\\" {
            value.append(text[next])
            i = text.index(after: next)
            continue
          }
        }
        if ch == first {
          return (key, value, text.index(after: i))
        }
        value.append(ch)
        i = text.index(after: i)
      }
      // Unclosed quote (for example while streaming): consume the rest and ignore the partial value.
      return (key, nil, text.endIndex)
    }

    var end = valueStart
    while end < text.endIndex, !text[end].isWhitespace {
      end = text.index(after: end)
    }
    return (key, String(text[valueStart..<end]), end)
  }
}
