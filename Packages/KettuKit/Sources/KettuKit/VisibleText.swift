import Foundation

/// A command as a card draws it: characters that draw nothing or turn the direction of what follows
/// stand as marks, such as `⟨U+202E⟩`. For display only; what is copied or sent is the text itself.
public enum VisibleText {
  public static func marked(_ text: String) -> String { marked(text, strict: false) }

  /// `strict` is for what may run just as it is drawn: spaces that look like the ordinary one, a lone
  /// carriage return and characters joined to those beside them are marked too.
  public static func marked(_ text: String, strict: Bool) -> String {
    let scalars = Array(text.unicodeScalars)
    var out = String.UnicodeScalarView()
    for (index, scalar) in scalars.enumerated() {
      let before = index > 0 ? scalars[index - 1] : nil
      let after = index + 1 < scalars.count ? scalars[index + 1] : nil
      let isMarked =
        strict
        ? (isUnseen(scalar) || isLookalike(scalar)) && !isEmojiStyle(scalar, before)
        : isUnseen(scalar) && !joins(scalar, before, after)
      if isMarked {
        let code = String(scalar.value, radix: 16, uppercase: true)
        out.append(contentsOf: "⟨U+\(String(repeating: "0", count: max(0, 4 - code.count)))\(code)⟩".unicodeScalars)
      } else {
        out.append(scalar)
      }
    }
    return String(out)
  }

  /// An answer's name as the host words it, with its commands in backticks as code, marked like a
  /// card's command. Marked once it is read as Markdown, which can spell such a character out.
  public static func markedName(_ name: String) -> AttributedString {
    let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    guard name.contains("`"), let words = try? AttributedString(markdown: name, options: options) else {
      return AttributedString(marked(name))
    }
    return words.runs.reduce(into: AttributedString()) { out, run in
      out += AttributedString(marked(String(words[run.range].characters)), attributes: run.attributes)
    }
  }

  /// Line breaks and tabs show as what they are.
  private static func isUnseen(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar {
    case "\n", "\r", "\t": return false
    case "\u{2800}", "\u{FFF9}"..."\u{FFFB}": return true
    default: break
    }
    switch scalar.properties.generalCategory {
    case .control, .lineSeparator, .paragraphSeparator: return true
    // The direction controls are among these; the few format characters that draw are not.
    default: return scalar.properties.isDefaultIgnorableCodePoint
    }
  }

  /// Drawn as an ordinary space or a line's end, which a shell does not take it for.
  private static func isLookalike(_ scalar: Unicode.Scalar) -> Bool {
    scalar == "\r" || (scalar != " " && scalar.properties.generalCategory == .spaceSeparator)
  }

  /// Asks for the colored form of the emoji before it.
  private static func isEmojiStyle(_ scalar: Unicode.Scalar, _ before: Unicode.Scalar?) -> Bool {
    scalar == "\u{FE0F}" && before.map(isPicture) == true
  }

  /// Part of how the characters beside it are drawn: within an emoji, after a character that has
  /// variants, or between two letters that join.
  private static func joins(_ scalar: Unicode.Scalar, _ before: Unicode.Scalar?, _ after: Unicode.Scalar?) -> Bool {
    guard let before else { return false }
    switch scalar.value {
    case 0xFE00...0xFE0F, 0xE0100...0xE01EF:
      return before.properties.isEmoji || before.properties.isIdeographic
    case 0x200C, 0x200D:
      guard let after else { return false }
      let letters: ClosedRange<UInt32> = 0x0620...0x0DFF
      if letters.contains(before.value), letters.contains(after.value) { return true }
      return scalar.value == 0x200D && (isPicture(before) || before.value == 0xFE0F) && isPicture(after)
    default: return false
    }
  }

  /// An emoji rather than a digit, which has an emoji of its own.
  private static func isPicture(_ scalar: Unicode.Scalar) -> Bool {
    scalar.properties.isEmoji && scalar.value > 0xFF
  }
}
