import Foundation

/// Extracts plain and VoiceOver-readable text from reply `NSAttributedString` runs.
public enum ReplyAccessibilityText {
  /// The object replacement character inserted by `NSAttributedString(attachment:)`.
  public static let attachmentCharacter = "\u{FFFC}"
  /// The thin space inserted beside decorative link and reference icons.
  public static let thinSpace = "\u{2009}"

  /// Strips attachment placeholders, icon thin spaces, and outer whitespace from a string.
  public static func plain(_ string: String) -> String {
    string
      .replacingOccurrences(of: attachmentCharacter, with: "")
      .replacingOccurrences(of: thinSpace, with: "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// Builds VoiceOver-readable text for `range` (or the entire string when `nil`), expanding each
  /// attachment placeholder (`\u{FFFC}`) with the non-empty label returned by `attachmentLabel`
  /// while removing decorative attachments, icon thin spaces, and outer whitespace.
  public static func spoken(
    in text: NSAttributedString,
    range: NSRange? = nil,
    attachmentKey: NSAttributedString.Key = NSAttributedString.Key("NSAttachment"),
    attachmentLabel: (Any) -> String?
  ) -> String {
    let full = NSRange(location: 0, length: text.length)
    let target = range.map { NSIntersectionRange($0, full) } ?? full
    guard target.length > 0 else { return "" }

    let nsString = text.string as NSString
    if nsString.range(of: attachmentCharacter, options: [], range: target).location == NSNotFound {
      return plain(nsString.substring(with: target))
    }

    var out = ""
    out.reserveCapacity(target.length)
    text.enumerateAttribute(attachmentKey, in: target, options: []) { value, runRange, _ in
      let slice = nsString.substring(with: runRange)
      guard let value, let label = attachmentLabel(value), !label.isEmpty else {
        out.append(
          slice
            .replacingOccurrences(of: attachmentCharacter, with: "")
            .replacingOccurrences(of: thinSpace, with: ""))
        return
      }
      // Remove decorative thin spaces before substituting the label so formula characters stay intact.
      let cleaned = slice.replacingOccurrences(of: thinSpace, with: "")
      out.append(cleaned.replacingOccurrences(of: attachmentCharacter, with: label))
    }
    return out.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
