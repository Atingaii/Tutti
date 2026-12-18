import KettuKit
import SwiftUI
import UIKit

/// Result of measuring an inline next-message suggestion along with its trailing accept pill.
struct SuggestionLayoutResult: Equatable {
  /// Clipped preview string (with trailing ellipsis when truncated to `maxLines`).
  let displayText: String
  /// Number of visual lines occupied by `displayText` plus the trailing pill.
  let lineCount: Int
  /// Top-left origin of the trailing accept pill inside the text view's coordinate space.
  let pillOrigin: CGPoint
}

/// Offscreen TextKit layout calculator that places the trailing inline `→|` pill immediately
/// after the last visible glyph and reserves room for it when clamping long guesses to 3 lines.
@MainActor
enum SuggestionOverlayLayout {
  static let pillWidth: CGFloat = 28
  static let pillHeight: CGFloat = 22
  static let pillGap: CGFloat = 6

  private struct CacheKey: Hashable {
    let preview: String
    let quantizedWidth: Int
    let fontSize: CGFloat
    let maxLines: Int
  }

  private static var lastKey: CacheKey?
  private static var lastResult: SuggestionLayoutResult?

  /// Computes the clipped suggestion string, line count, and trailing pill origin for `width`.
  static func layout(
    previewText: String,
    width: CGFloat,
    font: UIFont,
    maxLines: Int = PromptSuggestion.maxPreviewLines
  ) -> SuggestionLayoutResult {
    let clampedMaxLines = max(1, maxLines)
    guard width > 1, !previewText.isEmpty else {
      return SuggestionLayoutResult(displayText: previewText, lineCount: 1, pillOrigin: .zero)
    }

    let key = CacheKey(
      preview: previewText,
      quantizedWidth: Int((width * 2).rounded()),
      fontSize: font.pointSize,
      maxLines: clampedMaxLines
    )
    if lastKey == key, let cached = lastResult {
      return cached
    }

    let full = measure(text: previewText, width: width, font: font)
    let resolved: SuggestionLayoutResult
    if full.lineCount <= clampedMaxLines {
      resolved = SuggestionLayoutResult(
        displayText: previewText,
        lineCount: max(1, full.lineCount),
        pillOrigin: full.pillOrigin
      )
    } else {
      let chars = Array(previewText)
      var lo = 0
      var hi = chars.count - 1
      var best = 0
      while lo <= hi {
        let mid = (lo + hi) / 2
        let candidate = clippedPrefix(chars, count: mid)
        let measured = measure(text: candidate, width: width, font: font)
        if measured.lineCount <= clampedMaxLines {
          best = mid
          lo = mid + 1
        } else {
          hi = mid - 1
        }
      }
      let finalText = clippedPrefix(chars, count: best)
      let finalMeasure = measure(text: finalText, width: width, font: font)
      resolved = SuggestionLayoutResult(
        displayText: finalText,
        lineCount: min(clampedMaxLines, max(1, finalMeasure.lineCount)),
        pillOrigin: finalMeasure.pillOrigin
      )
    }

    lastKey = key
    lastResult = resolved
    return resolved
  }

  private static func clippedPrefix(_ chars: [Character], count: Int) -> String {
    guard count > 0 else { return "\u{2026}" }
    var end = min(count, chars.count)
    while end > 0, chars[end - 1].isWhitespace {
      end -= 1
    }
    return String(chars[..<end]) + "\u{2026}"
  }

  private static func measure(text: String, width: CGFloat, font: UIFont) -> (lineCount: Int, pillOrigin: CGPoint) {
    let storage = NSTextStorage()
    let attributed = NSMutableAttributedString(string: text, attributes: [.font: font])

    // Attach an invisible run of width `pillGap + pillWidth` so TextKit wraps the trailing pill
    // onto the next line automatically when the last text line has no room left.
    let attachment = NSTextAttachment()
    let attachHeight = min(pillHeight, max(1, font.lineHeight))
    attachment.bounds = CGRect(
      x: 0,
      y: (font.capHeight - attachHeight) / 2,
      width: pillGap + pillWidth,
      height: attachHeight
    )
    attributed.append(NSAttributedString(attachment: attachment))
    storage.setAttributedString(attributed)

    let layoutManager = NSLayoutManager()
    let container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
    container.lineFragmentPadding = 0
    container.lineBreakMode = .byWordWrapping
    container.maximumNumberOfLines = 0
    layoutManager.addTextContainer(container)
    storage.addLayoutManager(layoutManager)
    layoutManager.ensureLayout(for: container)

    let glyphRange = layoutManager.glyphRange(for: container)
    var lineCount = 0
    layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { _, _, _, _, _ in
      lineCount += 1
    }

    let attachmentCharIndex = max(0, attributed.length - 1)
    let attachmentGlyphIndex = layoutManager.glyphIndexForCharacter(at: attachmentCharIndex)
    let lineRect = layoutManager.lineFragmentRect(forGlyphAt: attachmentGlyphIndex, effectiveRange: nil)
    let glyphRect = layoutManager.boundingRect(
      forGlyphRange: NSRange(location: attachmentGlyphIndex, length: 1),
      in: container
    )

    // When the pill wrapped to the start of a new line, flush it to the leading edge instead of
    // indenting it by `pillGap`.
    let rawX = glyphRect.minX < 0.5 ? 0 : glyphRect.minX + pillGap
    let clampedX = min(max(0, rawX), max(0, width - pillWidth))
    let centeredY = lineRect.minY + (lineRect.height - pillHeight) / 2
    return (max(1, lineCount), CGPoint(x: clampedX, y: max(0, centeredY)))
  }
}

/// Inline grey suggestion overlay drawn over an empty `PlainTextEditor` with a trailing `→|`
/// button. Taps on the grey text pass through to the underlying editor so the user can start
/// typing immediately; tapping the `→|` pill fills the draft and holding opens a system Menu.
struct SuggestionInlineOverlay: View {
  let previewText: String
  let style: UIFont.TextStyle
  let maxLines: Int
  let color: Color
  let onAccept: () -> Void
  let onEdit: () -> Void
  let onSendNow: () -> Void
  let onDismiss: () -> Void

  @State private var width: CGFloat = 0
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    let _ = dynamicTypeSize
    let font = Typography.preferred(style)
    let measured = SuggestionOverlayLayout.layout(
      previewText: previewText,
      width: width,
      font: font,
      maxLines: maxLines
    )
    SuggestionPreviewTextView(text: measured.displayText, font: font, color: color)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
      .onGeometryChange(for: CGFloat.self) {
        GeometrySafety.nonNegativeFinite($0.size.width)
      } action: { next in
        if GeometrySafety.valueChangedMeaningfully(from: width, to: next) {
          width = next
        }
      }
      .overlay(alignment: .topLeading) {
        if width > 1 {
          pillControl
            .offset(x: measured.pillOrigin.x, y: measured.pillOrigin.y)
        }
      }
  }

  private var pillControl: some View {
    let shape = RoundedRectangle(cornerRadius: 7.5, style: .continuous)
    let fill = colorScheme == .dark ? Palette.raised : Palette.card
    return Menu {
      Button(action: onEdit) {
        Label {
          Text("Edit this")
        } icon: {
          Image(icon: .arrowRightToLine)
        }
        Text("Put it in the box to edit")
      }
      Button(action: onSendNow) {
        Label {
          Text("Send now")
        } icon: {
          Image(icon: .send)
        }
        Text("Send this suggestion straight away")
      }
      Divider()
      Button(action: onDismiss) {
        Label {
          Text("Dismiss suggestion")
        } icon: {
          Image(icon: .close)
        }
      }
    } label: {
      Image(icon: .arrowRightToLine)
        .font(Typography.icon(13, .medium))
        .foregroundStyle(Palette.ink2)
        .frame(width: SuggestionOverlayLayout.pillWidth, height: SuggestionOverlayLayout.pillHeight)
        .background(fill, in: shape)
        .overlay(shape.strokeBorder(Palette.lineStrong, lineWidth: 0.75))
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.32 : 0.06), radius: 1.5, y: 1)
        .contentShape(Rectangle().inset(by: -10))
    } primaryAction: {
      onAccept()
    }
    .menuOrder(.fixed)
    .tint(Palette.ink)
    .menuIndicator(.hidden)
    .buttonStyle(.plain)
    .accessibilityLabel(Text("Use suggested message"))
    .accessibilityValue(Text(verbatim: previewText))
    .accessibilityHint(Text("Tap to put in the box, or hold for more options"))
  }
}

/// Draws the clipped suggestion preview using the exact same TextKit 1 layout manager as
/// `SuggestionOverlayLayout` so line breaks match the trailing pill position with zero drift.
private struct SuggestionPreviewTextView: UIViewRepresentable {
  let text: String
  let font: UIFont
  let color: Color
  @Environment(\.colorScheme) private var colorScheme

  func makeUIView(context: Context) -> SuggestionTextDrawView {
    SuggestionTextDrawView()
  }

  func updateUIView(_ view: SuggestionTextDrawView, context: Context) {
    let _ = colorScheme
    view.update(text: text, font: font, color: UIColor(color))
  }
}

private final class SuggestionTextDrawView: UIView {
  private var text = ""
  private var font = UIFont.preferredFont(forTextStyle: .callout)
  private var color = UIColor.placeholderText

  override init(frame: CGRect) {
    super.init(frame: frame)
    isOpaque = false
    backgroundColor = .clear
    isUserInteractionEnabled = false
    contentMode = .redraw
    registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: SuggestionTextDrawView, _: UITraitCollection) in
      view.setNeedsDisplay()
    }
  }

  required init?(coder: NSCoder) { nil }

  func update(text: String, font: UIFont, color: UIColor) {
    let changed = self.text != text || self.font != font || self.color != color
    self.text = text
    self.font = font
    self.color = color
    if changed { setNeedsDisplay() }
  }

  override func draw(_ rect: CGRect) {
    guard !text.isEmpty, bounds.width > 1 else { return }
    let storage = NSTextStorage(
      string: text,
      attributes: [.font: font, .foregroundColor: color]
    )
    let layoutManager = NSLayoutManager()
    let container = NSTextContainer(size: CGSize(width: bounds.width, height: .greatestFiniteMagnitude))
    container.lineFragmentPadding = 0
    container.lineBreakMode = .byWordWrapping
    container.maximumNumberOfLines = 0
    layoutManager.addTextContainer(container)
    storage.addLayoutManager(layoutManager)
    let glyphRange = layoutManager.glyphRange(for: container)
    layoutManager.drawGlyphs(forGlyphRange: glyphRange, at: .zero)
  }
}
