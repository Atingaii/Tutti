import Foundation

/// A slash token that was just chosen from the completion menu, kept suppressed if the caret stays
/// on its edge or the user deletes its trailing space before editing the token itself.
public struct CompletedSlash: Equatable, Hashable, Sendable {
  /// UTF-16 offset where the `/` of the chosen token starts.
  public var start: Int
  /// The chosen command or skill name without its leading `/`.
  public var name: String

  public init(start: Int, name: String) {
    self.start = start
    self.name = name
  }
}

/// Snapshot tracked across composer updates to distinguish active slash typing from caret-only moves.
public struct SlashPopoverState: Equatable, Hashable, Sendable {
  public var text: String
  public var caret: Int
  /// UTF-16 start offset of the slash word currently open in the menu, or `nil` when closed.
  public var activeStart: Int?

  public init(text: String = "", caret: Int = 0, activeStart: Int? = nil) {
    self.text = text
    self.caret = caret
    self.activeStart = activeStart
  }
}

/// Combined input key for observing draft and caret transitions together in SwiftUI composers.
public struct SlashTriggerInput: Equatable, Hashable, Sendable {
  public var text: String
  public var caret: Int

  public init(text: String, caret: Int) {
    self.text = text
    self.caret = caret
  }
}

/// A `/word` token around the caret: where its `/` starts and the query text after it, in UTF-16
/// units. Matches desktop `@shared/slash` word-boundary semantics so slash commands and skills can
/// trigger at the start of a draft or anywhere mid-sentence without disrupting paths or URLs.
public struct SlashQuery: Equatable, Hashable, Sendable {
  /// UTF-16 offset of the leading `/`.
  public let start: Int
  /// The text following `/` up to the end of the slash word.
  public let query: String

  /// Maximum UTF-16 scan distance on either side of the caret so huge single-line pastes without
  /// whitespace stay strictly O(1) per keystroke.
  private static let maxScanUnits = 512

  /// ASCII closing or clause punctuation that cleanly terminates a slash token after the caret
  /// without ever belonging to a command name (`:` and `.` remain valid inside command names).
  private static let asciiTokenTerminators: Set<unichar> = [
    0x2C,  // ,
    0x3B,  // ;
    0x21,  // !
    0x3F,  // ?
    0x29,  // )
    0x5D,  // ]
    0x7D,  // }
    0x3E,  // >
    0x27,  // '
    0x22,  // "
  ]

  public init(start: Int, query: String) {
    self.start = start
    self.query = query
  }

  /// Exclusive UTF-16 end offset of the full `/query` token.
  public var end: Int {
    start + 1 + (query as NSString).length
  }

  /// UTF-16 range covering the leading `/` and `query`.
  public var range: NSRange {
    NSRange(location: start, length: 1 + (query as NSString).length)
  }

  /// Whether a `/` at `index` starts a slash word rather than continuing an ASCII path or URL:
  /// at the start of text, after whitespace/newline, or after a non-ASCII character (such as CJK
  /// text or emoji).
  public static func startsSlashWord(in nsText: NSString, at index: Int) -> Bool {
    guard index >= 0, index < nsText.length else { return false }
    if index == 0 { return true }
    let prevUnit = nsText.character(at: index - 1)
    return prevUnit > 0x7F || isWhitespace(prevUnit)
  }

  /// The `/word` the caret is currently in, or `nil` when not in a valid slash word.
  ///
  /// Rejects paths and URLs such as `a/b`, `src/main.swift`, `https://example.com`, `./run.sh`,
  /// `//comment`, and `/usr/local/bin`.
  public static func at(_ text: String, caret: Int) -> SlashQuery? {
    let nsText = text as NSString
    guard caret > 0, caret <= nsText.length else { return nil }

    let floorIndex = max(0, caret - maxScanUnits)
    var at = caret - 1
    var foundStart: Int?
    while at >= floorIndex {
      let unit = nsText.character(at: at)
      if isWhitespace(unit) || asciiTokenTerminators.contains(unit) {
        break
      }
      if unit == 0x2F {  // '/'
        if startsSlashWord(in: nsText, at: at) {
          foundStart = at
          break
        }
        // A `/` following an ASCII non-whitespace character belongs to a path, URL, or `//`.
        return nil
      }
      at -= 1
    }

    guard let start = foundStart else { return nil }

    let ceilingIndex = min(nsText.length, start + 1 + maxScanUnits)
    var end = caret
    while end < ceilingIndex {
      let unit = nsText.character(at: end)
      if isWhitespace(unit) || unit > 0x7F || asciiTokenTerminators.contains(unit) {
        break
      }
      if unit == 0x2F {
        // A second `/` inside the same token marks a path such as `/usr/local/bin`.
        return nil
      }
      end += 1
    }

    let queryLength = end - (start + 1)
    guard queryLength >= 0 else { return nil }
    let query = nsText.substring(with: NSRange(location: start + 1, length: queryLength))
    guard !query.contains("/") else { return nil }
    return SlashQuery(start: start, query: query)
  }

  /// Whether a recently chosen slash token still stands at its position and the caret has not moved
  /// into a different `/word`.
  public static func keepsCompleted(
    _ text: String,
    completed: CompletedSlash?,
    raw: SlashQuery?
  ) -> Bool {
    guard let completed else { return false }
    if let raw, raw.start != completed.start { return false }
    let nsText = text as NSString
    let token = "/" + completed.name
    let tokenLength = (token as NSString).length
    guard completed.start >= 0, completed.start + tokenLength <= nsText.length else { return false }
    return nsText.substring(with: NSRange(location: completed.start, length: tokenLength)) == token
  }

  /// Resolves whether the slash completion menu should open for `(text, caret)`, suppressing
  /// recently completed tokens and caret-only moves back onto the trailing-whitespace boundary of
  /// an already-committed command or skill.
  public static func popoverAt(
    _ text: String,
    caret: Int,
    commands: [SlashCommand],
    completed: CompletedSlash? = nil,
    activeTyping: Bool = false
  ) -> SlashQuery? {
    guard let found = at(text, caret: caret) else { return nil }
    if let completed, found.start == completed.start, found.query == completed.name {
      return nil
    }
    let nsText = text as NSString
    let end = found.end
    if !activeTyping, caret == end, end < nsText.length, isWhitespace(nsText.character(at: end)) {
      if commands.contains(where: { $0.name == found.query }) {
        return nil
      }
    }
    return found
  }

  /// Pure state transition across text and caret updates so actively typing an exact command or
  /// skill right before existing whitespace keeps the menu open, while moving the caret back onto
  /// an already-committed `/cmd arg` stays closed.
  public static func nextPopoverState(
    from prev: SlashPopoverState,
    text: String,
    caret: Int,
    commands: [SlashCommand],
    completed: CompletedSlash? = nil
  ) -> (state: SlashPopoverState, slash: SlashQuery?) {
    let raw = at(text, caret: caret)
    let activeTyping: Bool =
      if let raw {
        prev.activeStart == raw.start
          || (text != prev.text && !hasCommittedToken(in: prev.text, start: raw.start, query: raw.query))
      } else {
        false
      }
    let effectiveCompleted = keepsCompleted(text, completed: completed, raw: raw) ? completed : nil
    let slash = popoverAt(
      text,
      caret: caret,
      commands: commands,
      completed: effectiveCompleted,
      activeTyping: activeTyping
    )
    return (SlashPopoverState(text: text, caret: caret, activeStart: slash?.start), slash)
  }

  /// Commands whose name matches `query` (case-insensitive): prefix matches first, then substring
  /// matches, preserving source order within each group.
  public static func matching(_ commands: [SlashCommand], query: String) -> [SlashCommand] {
    let needle = query.lowercased()
    if needle.isEmpty { return commands }
    var prefix: [SlashCommand] = []
    var inside: [SlashCommand] = []
    for command in commands {
      let lowered = command.name.lowercased()
      if lowered.hasPrefix(needle) {
        prefix.append(command)
      } else if lowered.contains(needle) {
        inside.append(command)
      }
    }
    return prefix + inside
  }

  /// Replaces only this `/query` token in `text` with `/name ` (avoiding a double space when a
  /// space already follows the token) and returns the updated text and caret right after the space.
  public func replaced(in text: String, with name: String) -> (text: String, caret: Int) {
    let nsText = text as NSString
    let clampedStart = min(max(0, start), nsText.length)
    let clampedEnd = min(max(clampedStart, end), nsText.length)
    let prefix = nsText.substring(to: clampedStart) + "/" + name
    let suffix = nsText.substring(from: clampedEnd)
    let next = suffix.hasPrefix(" ") ? prefix + suffix : prefix + " " + suffix
    return (next, (prefix as NSString).length + 1)
  }

  /// Inserts `/` at `caret` on a clean word boundary (used by the `+` menu's Commands action) so
  /// the slash menu opens immediately without merging into adjacent ASCII text.
  public static func insert(in text: String, at caret: Int) -> (text: String, caret: Int) {
    let nsText = text as NSString
    let safeCaret = clampedBoundary(caret, in: nsText)
    if at(text, caret: safeCaret) != nil {
      return (text, safeCaret)
    }
    let before = nsText.substring(to: safeCaret)
    let after = nsText.substring(from: safeCaret)
    let needsLeadingSpace = !(before.isEmpty || before.last?.isWhitespace == true)
    let needsTrailingSpace = !after.isEmpty && after.first?.isWhitespace != true
    let leading = needsLeadingSpace ? " /" : "/"
    let trailing = needsTrailingSpace ? " " : ""
    let next = before + leading + trailing + after
    let nextCaret = (before as NSString).length + (leading as NSString).length
    return (next, nextCaret)
  }

  /// Inserts `/name ` directly at `caret` on a clean word boundary when no active `/token` is
  /// being replaced.
  public static func insertCommand(
    _ name: String,
    in text: String,
    at caret: Int
  ) -> (text: String, caret: Int) {
    let nsText = text as NSString
    let safeCaret = clampedBoundary(caret, in: nsText)
    let before = nsText.substring(to: safeCaret)
    let after = nsText.substring(from: safeCaret)
    let needsLeadingSpace = !(before.isEmpty || before.last?.isWhitespace == true)
    let head = before + (needsLeadingSpace ? " /" : "/") + name
    let next = after.hasPrefix(" ") ? head + after : head + " " + after
    return (next, (head as NSString).length + 1)
  }

  /// Committed `/name` tokens in `text` that match `commands` and are followed by whitespace,
  /// excluding the `active` slash token currently being edited.
  public static func committedTokens(
    in text: String,
    commands: [SlashCommand],
    active: SlashQuery? = nil
  ) -> [String] {
    guard !commands.isEmpty, text.contains("/") else { return [] }
    let known = Set(commands.map(\.name))
    let nsText = text as NSString
    let length = nsText.length
    var seen: Set<String> = []
    var result: [String] = []
    var index = 0
    while index < length {
      guard nsText.character(at: index) == 0x2F, startsSlashWord(in: nsText, at: index) else {
        index += 1
        continue
      }
      var end = index + 1
      let limit = min(length, index + 1 + maxScanUnits)
      while end < limit {
        let unit = nsText.character(at: end)
        if isWhitespace(unit) || unit > 0x7F || asciiTokenTerminators.contains(unit) {
          break
        }
        end += 1
      }
      let nameLength = end - (index + 1)
      if nameLength > 0, end < length, isWhitespace(nsText.character(at: end)) {
        if active?.start != index {
          let name = nsText.substring(with: NSRange(location: index + 1, length: nameLength))
          if known.contains(name), active?.query != name {
            let token = "/" + name
            if seen.insert(token).inserted {
              result.append(token)
            }
          }
        }
      }
      index = max(end, index + 1)
    }
    return result
  }

  /// Builds the slash list for an empty Bot chat: agent commands merged with Kettu commands,
  /// excluding `/btw` since side chats require an existing session.
  public static func botEmptyCommands(
    agentCommands: [SlashCommand],
    kettuCommands: [KettuCommand]
  ) -> [SlashCommand] {
    agentCommands.merged(withKettu: kettuCommands).filter { $0.name != "btw" }
  }

  private static func hasCommittedToken(in text: String, start: Int, query: String) -> Bool {
    let nsText = text as NSString
    let token = "/" + query
    let tokenLength = (token as NSString).length
    let end = start + tokenLength
    guard start >= 0, end < nsText.length else { return false }
    guard nsText.substring(with: NSRange(location: start, length: tokenLength)) == token else { return false }
    return isWhitespace(nsText.character(at: end))
  }

  private static func clampedBoundary(_ caret: Int, in nsText: NSString) -> Int {
    var clamped = min(max(0, caret), nsText.length)
    if clamped > 0, clamped < nsText.length {
      let prev = nsText.character(at: clamped - 1)
      let next = nsText.character(at: clamped)
      if (0xD800...0xDBFF).contains(prev), (0xDC00...0xDFFF).contains(next) {
        clamped += 1
      }
    }
    return clamped
  }

  private static func isWhitespace(_ unit: unichar) -> Bool {
    guard let scalar = UnicodeScalar(unit) else { return false }
    return CharacterSet.whitespacesAndNewlines.contains(scalar)
  }
}
