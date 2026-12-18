import KettuKit
import SwiftUI

/// A run of a sent message drawn on a raised white chip, as the composer draws it: a mention, an
/// address or a pull request or issue.
struct ChipRun: TextAttribute {}

/// Draws a raised white box behind each stretch of `ChipRun` text, then the text over it.
struct ChipRenderer: TextRenderer {
  func draw(layout: Text.Layout, in context: inout GraphicsContext) {
    for line in layout {
      var boxes: [CGRect] = []
      for run in line where run[ChipRun.self] != nil {
        let rect = run.typographicBounds.rect
        if let last = boxes.last, abs(last.maxX - rect.minX) < 1.5 {
          boxes[boxes.count - 1] = last.union(rect)
        } else {
          boxes.append(rect)
        }
      }
      for box in boxes {
        let path = Path(roundedRect: box.insetBy(dx: 0, dy: -2), cornerRadius: 8, style: .continuous)
        context.fill(path, with: .color(Palette.card))
        context.stroke(path, with: .color(Palette.lineStrong), lineWidth: 0.5)
      }
      for run in line { context.draw(run) }
    }
  }
}

/// A sent message's plain text cut into its words and its chips.
enum SentChips {
  private static let pattern = /(https?:\/\/[^\s<>()\[\]]+[^\s<>()\[\].,;:!?'"])|(@[^\s]+[^\s.,;:!?'")])/

  /// The text with each mention and address drawn as a chip, nil when it has none.
  @MainActor static func texts(_ piece: AttributedString, context: ReferenceContext) -> [Text]? {
    let whole = String(piece.characters)
    let matches = whole.matches(of: pattern)
    guard !matches.isEmpty else { return nil }
    var parts: [Text] = []
    var at = whole.startIndex
    for match in matches {
      if at < match.range.lowerBound { parts.append(plain(piece, whole, at..<match.range.lowerBound)) }
      parts.append(chip(String(whole[match.range]), context: context))
      at = match.range.upperBound
    }
    if at < whole.endIndex { parts.append(plain(piece, whole, at..<whole.endIndex)) }
    return parts
  }

  /// A link the Markdown already made, such as `[name](https://…)`, as a chip of its address.
  @MainActor static func link(_ url: URL, context: ReferenceContext) -> Text {
    chip(url.absoluteString, context: context)
  }

  private static func plain(_ piece: AttributedString, _ whole: String, _ range: Range<String.Index>) -> Text {
    var part = AttributedString(whole[range])
    part.mergeAttributes(piece.runs.first?.attributes ?? AttributeContainer())
    return Text(part)
  }

  @MainActor private static func chip(_ token: String, context: ReferenceContext) -> Text {
    let pad = Text(verbatim: "\u{202F}")
    var inner: [Text] = []
    if token.hasPrefix("@") {
      let icon: ImageResource =
        token.hasPrefix("@terminal:")
        ? .terminal
        : token.hasPrefix("@device:")
          ? .phone
          : token.hasPrefix("@page:")
            ? .browser
            : token.hasSuffix("/") ? .folder : .file
      inner = [
        Text(Image(icon: icon)).font(Typography.icon(14)).foregroundStyle(Palette.ink3),
        Text(verbatim: unbroken(String(token.dropFirst()))).foregroundStyle(Palette.threadInk),
      ]
    } else if let url = URL(string: token), let found = context.reference(url, text: token) {
      inner = [Text(Image(icon: found.look.icon)).font(Typography.icon(14)).foregroundStyle(found.look.color)]
      let number = GitHubReference(link: url).map { "#\($0.number)" } ?? token
      inner.append(Text(verbatim: " " + number).fontWeight(.medium).foregroundStyle(Palette.threadInk))
      if let title = found.title { inner.append(Text(verbatim: " " + title).foregroundStyle(Palette.threadMuted)) }
    } else {
      var shown = token.replacing(/^https?:\/\//, with: "")
      if shown.hasPrefix("www.") { shown.removeFirst(4) }
      inner = [
        Text(Image(icon: .globe)).font(Typography.icon(14)).foregroundStyle(Palette.ink3),
        Text(verbatim: unbroken(shown)).foregroundStyle(Palette.threadInk),
      ]
    }
    return ([pad] + inner + [pad]).reduce(Text(verbatim: "")) { Text("\($0)\($1)") }.customAttribute(ChipRun())
  }

  /// A chip's words kept on one line after its icon: its hyphens, spaces, slashes and colons no
  /// place to break.
  private static func unbroken(_ text: String) -> String {
    "\u{00A0}"
      + text.replacingOccurrences(of: "-", with: "\u{2011}").replacingOccurrences(of: " ", with: "\u{00A0}")
      .replacingOccurrences(of: "/", with: "\u{2060}/\u{2060}").replacingOccurrences(of: ":", with: "\u{2060}:\u{2060}")
  }

  /// A message's leading slash command, such as `/review`, in blue.
  static func command(_ piece: AttributedString) -> (Text, AttributedString)? {
    let whole = String(piece.characters)
    guard let match = whole.prefixMatch(of: /\/[A-Za-z0-9_:.-]+/) else { return nil }
    var rest = piece
    rest.characters.removeFirst(whole.distance(from: whole.startIndex, to: match.range.upperBound))
    return (Text(verbatim: String(whole[match.range])).foregroundStyle(Palette.control), rest)
  }
}
