import KettuHighlight
import KettuKit
import SwiftUI

/// A text's lines, each colored by its language, numbered as `TextLines` numbers them.
nonisolated struct CodeLines: Sendable {
  let lines: [AttributedString]

  static let tabWidth = 4

  /// Parses and colors the whole text, which can take a while for a large file; call it off the
  /// main thread.
  init(_ text: String, language: CodeLanguage?) {
    let units = Array(text.utf16)
    var tokens = [CodeColors.Token](repeating: .plain, count: units.count)
    if let language {
      // Later spans are more specific and win where they overlap.
      for span in SyntaxHighlighter.shared.spans(in: text, language: language) {
        guard let token = CodeColors.token(span.name) else { continue }
        let end = min(span.range.location + span.range.length, units.count)
        if span.range.location < end {
          tokens.replaceSubrange(
            span.range.location..<end, with: repeatElement(token, count: end - span.range.location))
        }
      }
    }
    var lines: [AttributedString] = []
    var start = 0
    while start < units.count {
      let newline = units[start...].firstIndex(of: 10) ?? units.count
      let end = newline > start && units[newline - 1] == 13 ? newline - 1 : newline
      lines.append(Self.line(units, tokens, start..<end))
      start = newline + 1
    }
    self.lines = lines
  }

  private static func line(_ units: [UInt16], _ tokens: [CodeColors.Token], _ range: Range<Int>) -> AttributedString {
    var line = AttributedString()
    var runStart = range.lowerBound
    while runStart < range.upperBound {
      let token = tokens[runStart]
      var runEnd = runStart + 1
      while runEnd < range.upperBound, tokens[runEnd] == token { runEnd += 1 }
      let text = String(decoding: units[runStart..<runEnd], as: UTF16.self)
      var run = AttributedString(text.replacingOccurrences(of: "\t", with: String(repeating: " ", count: tabWidth)))
      run.foregroundColor = CodeColors.color(token)
      line += run
      runStart = runEnd
    }
    return line
  }
}

extension CodeLanguage {
  /// The language as its name is written.
  var displayName: String {
    switch self {
    case .typescript: "TypeScript"
    case .tsx: "TSX"
    case .javascript: "JavaScript"
    case .python: "Python"
    case .go: "Go"
    case .rust: "Rust"
    case .swift: "Swift"
    case .json: "JSON"
    case .yaml: "YAML"
    case .bash: "Shell"
    case .css: "CSS"
    case .html: "HTML"
    }
  }
}
