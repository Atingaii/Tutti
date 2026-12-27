import SwiftUI
import UIKit

/// What the thread's text marks: the words of a find, yellow, and orange in the match shown; and
/// the passages the user commented on, tinted blue with the comment's number after them.
struct ThreadMarks: Equatable {
  var words: [String] = []
  /// This message is the find's match shown.
  var current = false
  /// The commented passages, in the comments' order.
  var comments: [String] = []

  var isEmpty: Bool { words.isEmpty && comments.isEmpty }

  static let find = UIColor {
    $0.userInterfaceStyle == .dark
      ? UIColor(red: 0.98, green: 0.8, blue: 0.08, alpha: 0.3) : UIColor(red: 0.98, green: 0.8, blue: 0.08, alpha: 0.45)
  }
  static let found = UIColor(Palette.fox).withAlphaComponent(0.42)
  static let comment = UIColor { traits in
    UIColor(Palette.control).resolvedColor(with: traits).withAlphaComponent(
      traits.userInterfaceStyle == .dark ? 0.22 : 0.14)
  }

  /// The text with its marks.
  func apply(to text: NSAttributedString) -> NSAttributedString {
    guard !isEmpty else { return text }
    let marked = NSMutableAttributedString(attributedString: text)
    let whole = marked.string as NSString
    for word in words where word.count >= 2 {
      var from = 0
      while from < whole.length {
        let found = whole.range(
          of: word, options: [.caseInsensitive, .diacriticInsensitive],
          range: NSRange(location: from, length: whole.length - from))
        guard found.location != NSNotFound else { break }
        marked.addAttribute(.backgroundColor, value: current ? Self.found : Self.find, range: found)
        from = found.location + found.length
      }
    }
    // Badges go in from the last, so the earlier ranges stay where they were found.
    var badges: [(Int, Int)] = []
    for (index, passage) in comments.enumerated() {
      let trimmed = passage.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { continue }
      let found = whole.range(of: trimmed)
      guard found.location != NSNotFound else { continue }
      marked.addAttribute(.backgroundColor, value: Self.comment, range: found)
      badges.append((found.location + found.length, index + 1))
    }
    for (at, number) in badges.sorted(by: { $0.0 > $1.0 }) {
      let font = marked.attribute(.font, at: max(0, at - 1), effectiveRange: nil) as? UIFont ?? .systemFont(ofSize: 16)
      marked.insert(Self.badge(number, font: font), at: at)
    }
    return marked
  }

  /// The same marks on SwiftUI text, the comments' numbers left out.
  func apply(to text: AttributedString) -> AttributedString {
    guard !words.isEmpty || !comments.isEmpty else { return text }
    var marked = text
    let plain = String(text.characters)
    func mark(_ needle: String, _ color: UIColor, caseless: Bool) {
      var from = plain.startIndex
      var attrCursor = marked.startIndex
      while let found = plain.range(
        of: needle, options: caseless ? [.caseInsensitive] : [], range: from..<plain.endIndex)
      {
        let skip = plain.distance(from: from, to: found.lowerBound)
        let length = plain.distance(from: found.lowerBound, to: found.upperBound)
        let start = marked.characters.index(attrCursor, offsetBy: skip)
        let end = marked.characters.index(start, offsetBy: length)
        marked[start..<end].backgroundColor = Color(uiColor: color)
        from = found.upperBound
        attrCursor = end
      }
    }
    for word in words where word.count >= 2 { mark(word, current ? Self.found : Self.find, caseless: true) }
    for passage in comments where !passage.isEmpty { mark(passage, Self.comment, caseless: false) }
    return marked
  }

  /// A comment's number on a small blue capsule, set after its passage.
  private static func badge(_ number: Int, font: UIFont) -> NSAttributedString {
    let label = "\(number)" as NSString
    let attributes: [NSAttributedString.Key: Any] = [
      .font: UIFont.systemFont(ofSize: 10.5, weight: .semibold), .foregroundColor: UIColor(Palette.control),
    ]
    let textSize = label.size(withAttributes: attributes)
    let size = CGSize(width: max(16, ceil(textSize.width) + 8), height: 16)
    let image = UIGraphicsImageRenderer(size: CGSize(width: size.width + 3, height: size.height)).image { _ in
      let box = CGRect(x: 3, y: 0, width: size.width, height: size.height)
      UIColor(Palette.control).withAlphaComponent(0.12).setFill()
      UIBezierPath(roundedRect: box, cornerRadius: 8).fill()
      label.draw(
        at: CGPoint(x: box.midX - textSize.width / 2, y: box.midY - textSize.height / 2), withAttributes: attributes)
    }
    let attachment = NSTextAttachment(image: image)
    attachment.bounds = CGRect(x: 0, y: (font.capHeight - size.height) / 2, width: size.width + 3, height: size.height)
    return NSAttributedString(attachment: attachment)
  }
}

extension EnvironmentValues {
  @Entry var threadMarks = ThreadMarks()
}
