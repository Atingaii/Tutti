import CoreText
import KettuKit
import SwiftUI
import UIKit

extension NSAttributedString.Key {
  /// A mention or link the composer draws as a raised chip; its value is a `ComposerChip`.
  nonisolated static let composerChip = NSAttributedString.Key("KettuComposerChip")
  /// CoreText run delegate used to collapse hidden prefixes and reserve leading chip space.
  nonisolated static let composerChipRunDelegate = NSAttributedString.Key(kCTRunDelegateAttributeName as String)
}

/// Immutable CoreText run metrics retained by a `CTRunDelegate` for hidden chip characters.
private nonisolated final class ChipRunMetrics {
  let width: CGFloat
  let ascent: CGFloat
  let descent: CGFloat

  init(width: CGFloat, ascent: CGFloat, descent: CGFloat) {
    self.width = width
    self.ascent = ascent
    self.descent = descent
  }

  nonisolated deinit {}

  static func makeDelegate(width: CGFloat, font: UIFont) -> CTRunDelegate? {
    let metrics = ChipRunMetrics(
      width: max(0, width),
      ascent: max(0, font.ascender),
      descent: max(0, -font.descender)
    )
    var callbacks = CTRunDelegateCallbacks(
      version: kCTRunDelegateVersion1,
      dealloc: { refCon in
        Unmanaged<ChipRunMetrics>.fromOpaque(refCon).release()
      },
      getAscent: { refCon in
        Unmanaged<ChipRunMetrics>.fromOpaque(refCon).takeUnretainedValue().ascent
      },
      getDescent: { refCon in
        Unmanaged<ChipRunMetrics>.fromOpaque(refCon).takeUnretainedValue().descent
      },
      getWidth: { refCon in
        Unmanaged<ChipRunMetrics>.fromOpaque(refCon).takeUnretainedValue().width
      }
    )
    let opaque = Unmanaged.passRetained(metrics).toOpaque()
    guard let delegate = CTRunDelegateCreate(&callbacks, opaque) else {
      Unmanaged<ChipRunMetrics>.fromOpaque(opaque).release()
      return nil
    }
    return delegate
  }
}

/// What a chip in the composer draws besides its text: an icon, for a pull request or an issue the
/// "#" its number follows and its title once known, and for a long address "…" in place of its
/// path's middle. The characters it hides, such as `@`, `https://` or a path's middle, stay in the
/// text, so what is sent is what was typed.
nonisolated final class ComposerChip: NSObject {
  let icon: UIImage
  let font: UIFont
  let mark: String?
  /// How many leading UTF-16 code units the icon and mark stand in for.
  let hidden: Int
  /// UTF-16 characters inside the token, from its start, drawn as "…" instead.
  let middle: NSRange?
  /// UTF-16 offset where secondary text starts (URL path or GitHub suffix); drawn lighter.
  let path: Int?
  /// Drawn after the text: a pull request's or issue's title, clamped to the available line width.
  let trail: String?
  /// Horizontal width reserved before the first visible character for padding, icon, gap, and mark.
  let leadWidth: CGFloat

  init(
    icon: UIImage,
    font: UIFont,
    mark: String?,
    hidden: Int,
    middle: NSRange? = nil,
    path: Int? = nil,
    trail: String? = nil,
    leadWidth: CGFloat
  ) {
    self.icon = icon
    self.font = font
    self.mark = mark
    self.hidden = hidden
    self.middle = middle
    self.path = path
    self.trail = trail
    self.leadWidth = leadWidth
  }

  nonisolated deinit {}

  static let ellipsis = ComposerChipLayoutMath.ellipsis

  static let padding = CGFloat(ComposerChipLayoutMath.padding)
  static let iconSide = CGFloat(ComposerChipLayoutMath.iconSide)
  static let gap = CGFloat(ComposerChipLayoutMath.gap)
  static let outset = CGFloat(ComposerChipLayoutMath.outset)
  static let radius = CGFloat(ComposerChipLayoutMath.radius)

  /// The chip for a token: a mention such as `@report.ts` or `@terminal:ab12cd34`, or a web
  /// address, which reads as its host and path and, on GitHub, as a pull request's or issue's number.
  @MainActor static func of(
    _ token: String,
    title: String? = nil,
    font: UIFont,
    maxWidth: CGFloat? = nil,
    trailingReserve: CGFloat = 0
  ) -> ComposerChip? {
    guard let spec = ComposerChipSpec.parse(token) else { return nil }

    let ink = UIColor(Palette.ink3)
    func image(_ icon: ImageResource, _ color: UIColor = ink) -> UIImage {
      let config = UIImage.SymbolConfiguration(pointSize: iconSide - 1)
      return (UIImage(resource: icon).applyingSymbolConfiguration(config) ?? UIImage(resource: icon))
        .withTintColor(color, renderingMode: .alwaysOriginal)
    }

    let icon: UIImage
    switch spec.kind {
    case .mention(.terminal): icon = image(.terminal)
    case .mention(.device): icon = image(.phone)
    case .mention(.page): icon = image(.browser)
    case .mention(.folder): icon = image(.folder)
    case .mention(.file): icon = image(.file)
    case .githubPull: icon = image(.pr, UIColor(Palette.ghOpen))
    case .githubIssue: icon = image(.dot, UIColor(Palette.ghOpen))
    case .webLink: icon = image(.globe)
    }

    let measure: (String) -> Double = { text in
      Double((text as NSString).size(withAttributes: [.font: font]).width)
    }
    let leadWidth = ComposerChipLayoutMath.leadWidth(mark: spec.mark, measure: measure)
    let fittedTrail: String?
    if let title {
      let bodyWidth = measure(spec.visibleBodyText(in: token))
      let effectiveMaxWidth = Double(maxWidth ?? CGFloat(ComposerChipLayoutMath.defaultFallbackMaxWidth))
      fittedTrail = ComposerChipLayoutMath.fittedTrail(
        title,
        leadWidth: leadWidth,
        bodyWidth: bodyWidth,
        maxChipWidth: effectiveMaxWidth,
        trailingReserve: Double(trailingReserve),
        measure: measure
      )
    } else {
      fittedTrail = nil
    }

    return ComposerChip(
      icon: icon,
      font: font,
      mark: spec.mark,
      hidden: spec.hiddenLead,
      middle: spec.middle,
      path: spec.dimmedFrom,
      trail: fittedTrail,
      leadWidth: CGFloat(leadWidth)
    )
  }
}

/// A paragraph of the composer that draws its chips' raised boxes and icons under the text.
nonisolated final class ComposerChipFragment: NSTextLayoutFragment {
  override var renderingSurfaceBounds: CGRect {
    super.renderingSurfaceBounds.insetBy(dx: -2, dy: -ComposerChip.outset - 2)
  }

  override func draw(at point: CGPoint, in context: CGContext) {
    for line in textLineFragments {
      let string = line.attributedString
      let nsString = string.string as NSString
      let origin = CGPoint(x: point.x + line.typographicBounds.minX, y: point.y + line.typographicBounds.minY)
      string.enumerateAttribute(.composerChip, in: line.characterRange) { value, range, _ in
        guard let chip = value as? ComposerChip, range.length > 0 else { return }
        let font = chip.font
        // The whole token in the paragraph, of which this line may hold a part.
        var token = NSRange()
        _ = string.attribute(
          .composerChip, at: range.location, longestEffectiveRange: &token,
          in: NSRange(location: 0, length: string.length))
        let start = line.locationForCharacter(at: range.location).x
        let lastIndex = NSMaxRange(range) - 1
        let rawLastSeq = nsString.rangeOfComposedCharacterSequence(at: lastIndex)
        let lastSeq =
          rawLastSeq.location >= range.location && NSMaxRange(rawLastSeq) <= NSMaxRange(range)
          ? rawLastSeq
          : NSRange(location: lastIndex, length: 1)
        let lastIsHidden =
          string.attribute(.composerChipRunDelegate, at: lastSeq.location, effectiveRange: nil) != nil
        let textEnd: CGFloat
        if lastIsHidden {
          textEnd = line.locationForCharacter(at: NSMaxRange(range)).x
        } else {
          let lastText = nsString.substring(with: lastSeq)
          let lastFont = string.attribute(.font, at: lastSeq.location, effectiveRange: nil) as? UIFont ?? font
          textEnd =
            line.locationForCharacter(at: lastSeq.location).x
            + (lastText as NSString).size(withAttributes: [.font: lastFont]).width
        }
        let room = string.attribute(.kern, at: lastIndex, effectiveRange: nil) as? CGFloat ?? 0
        let visibleStartIndex = token.location + chip.hidden
        let visibleStartX: Double? =
          range.location == token.location && NSLocationInRange(visibleStartIndex, range)
          ? Double(line.locationForCharacter(at: visibleStartIndex).x)
          : nil

        let geometry = ComposerChipLayoutMath.segmentGeometry(
          tokenRange: token,
          segmentRange: range,
          hiddenLead: chip.hidden,
          leadWidth: Double(chip.leadWidth),
          hasMark: chip.mark != nil,
          hasTrail: chip.trail != nil,
          lineOriginX: Double(origin.x),
          segmentStartX: Double(start),
          textEndX: Double(textEnd),
          visibleStartX: visibleStartX,
          trailingKern: Double(room)
        )

        let baseline = origin.y + line.glyphOrigin.y
        let box = CGRect(
          x: CGFloat(geometry.boxMinX),
          y: baseline - font.ascender - ComposerChip.outset,
          width: CGFloat(geometry.boxMaxX - geometry.boxMinX),
          height: font.ascender - font.descender + ComposerChip.outset * 2
        )
        let path = Self.boxPath(for: box, startsToken: geometry.startsToken, endsToken: geometry.endsToken)
        context.saveGState()
        context.setShadow(
          offset: CGSize(width: 0, height: 0.5), blur: 1.5, color: UIColor.black.withAlphaComponent(0.08).cgColor)
        context.setFillColor(UIColor(Palette.card).cgColor)
        context.addPath(path)
        context.fillPath()
        context.restoreGState()
        context.setStrokeColor(UIColor(Palette.line).cgColor)
        context.setLineWidth(0.5)
        context.addPath(path)
        context.strokePath()

        UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext() }

        if geometry.drawsIcon {
          let side = ComposerChip.iconSide
          let iconRect = CGRect(x: CGFloat(geometry.iconMinX), y: box.midY - side / 2, width: side, height: side)
          chip.icon.draw(in: iconRect)
          if geometry.drawsMark, let mark = chip.mark {
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor(Palette.ink)]
            (mark as NSString).draw(
              at: CGPoint(x: CGFloat(geometry.markMinX), y: baseline - font.ascender), withAttributes: attributes)
          }
        }

        let light: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor(Palette.ink3)]
        if let middle = chip.middle {
          // Drawn up to the path's last "/", which is shown, in the room left before it.
          let at = token.location + NSMaxRange(middle)
          let beforeMiddle = token.location + middle.location - 1
          if NSLocationInRange(at, line.characterRange), NSLocationInRange(beforeMiddle, line.characterRange) {
            let width = (ComposerChip.ellipsis as NSString).size(withAttributes: light).width
            let ellipsisX = max(box.minX, origin.x + line.locationForCharacter(at: at).x - width)
            (ComposerChip.ellipsis as NSString).draw(
              at: CGPoint(x: ellipsisX, y: baseline - font.ascender), withAttributes: light)
          }
        }

        if geometry.drawsTrail, let trail = chip.trail {
          let clipRect = CGRect(
            x: CGFloat(geometry.trailMinX),
            y: box.minY,
            width: CGFloat(geometry.trailMaxWidth) + 1,
            height: box.height
          )
          context.saveGState()
          context.clip(to: clipRect)
          (trail as NSString).draw(
            at: CGPoint(x: CGFloat(geometry.trailMinX), y: baseline - font.ascender), withAttributes: light)
          context.restoreGState()
        }
      }
    }
    super.draw(at: point, in: context)
  }

  private static func boxPath(for box: CGRect, startsToken: Bool, endsToken: Bool) -> CGPath {
    let radius = ComposerChip.radius
    if startsToken && endsToken {
      return UIBezierPath(roundedRect: box, cornerRadius: radius).cgPath
    }
    if startsToken {
      return UIBezierPath(
        roundedRect: box,
        byRoundingCorners: [.topLeft, .bottomLeft],
        cornerRadii: CGSize(width: radius, height: radius)
      ).cgPath
    }
    if endsToken {
      return UIBezierPath(
        roundedRect: box,
        byRoundingCorners: [.topRight, .bottomRight],
        cornerRadii: CGSize(width: radius, height: radius)
      ).cgPath
    }
    return UIBezierPath(rect: box).cgPath
  }
}

extension ComposerChip {
  /// Lays a chip out over `range` of `storage`: collapses hidden characters via `CTRunDelegate`,
  /// reserves leading room for the icon and mark, and adds trailing room for padding and `trail`.
  @MainActor static func apply(_ chip: ComposerChip, to storage: NSTextStorage, range: NSRange, font: UIFont) {
    guard range.length > chip.hidden, chip.hidden > 0 else { return }
    storage.addAttribute(.composerChip, value: chip, range: range)
    storage.addAttribute(.font, value: font, range: range)
    storage.addAttribute(.foregroundColor, value: UIColor(Palette.ink), range: range)
    if let path = chip.path, path > chip.hidden, path < range.length {
      storage.addAttribute(
        .foregroundColor, value: UIColor(Palette.ink3),
        range: NSRange(location: range.location + path, length: range.length - path))
    }

    let leadRange = NSRange(location: range.location, length: chip.hidden)
    storage.addAttribute(.foregroundColor, value: UIColor.clear, range: leadRange)
    if let leadDelegate = ChipRunMetrics.makeDelegate(width: chip.leadWidth, font: font) {
      if chip.hidden > 1, let zeroDelegate = ChipRunMetrics.makeDelegate(width: 0, font: font) {
        storage.addAttribute(
          .composerChipRunDelegate, value: zeroDelegate,
          range: NSRange(location: range.location, length: chip.hidden - 1))
      } else if chip.hidden > 1 {
        storage.addAttribute(
          .font, value: font.withSize(0.01), range: NSRange(location: range.location, length: chip.hidden - 1))
      }
      storage.addAttribute(
        .composerChipRunDelegate, value: leadDelegate,
        range: NSRange(location: range.location + chip.hidden - 1, length: 1))
    } else {
      storage.addAttribute(.font, value: font.withSize(0.01), range: leadRange)
      storage.addAttribute(
        .kern, value: chip.leadWidth, range: NSRange(location: range.location + chip.hidden - 1, length: 1))
    }

    if let middle = chip.middle, middle.location > chip.hidden, NSMaxRange(middle) < range.length {
      let middleRange = NSRange(location: range.location + middle.location, length: middle.length)
      storage.addAttribute(.foregroundColor, value: UIColor.clear, range: middleRange)
      if let zeroDelegate = ChipRunMetrics.makeDelegate(width: 0, font: font) {
        storage.addAttribute(.composerChipRunDelegate, value: zeroDelegate, range: middleRange)
      } else {
        storage.addAttribute(.font, value: font.withSize(0.01), range: middleRange)
      }
      let width = (ellipsis as NSString).size(withAttributes: [.font: font]).width
      storage.addAttribute(
        .kern, value: width, range: NSRange(location: range.location + middle.location - 1, length: 1))
    }

    var end = padding
    if let trail = chip.trail { end += gap + (trail as NSString).size(withAttributes: [.font: font]).width }
    let nsString = storage.string as NSString
    let lastIndex = NSMaxRange(range) - 1
    let rawLastSeq = nsString.rangeOfComposedCharacterSequence(at: lastIndex)
    let kernRange =
      rawLastSeq.location >= range.location + chip.hidden && NSMaxRange(rawLastSeq) <= NSMaxRange(range)
      ? rawLastSeq
      : NSRange(location: lastIndex, length: 1)
    storage.addAttribute(.kern, value: end, range: kernRange)
  }

  /// Removes all chip-related attributes from `range` so reset spans return to clean plain text.
  @MainActor static func removeAttributes(in storage: NSTextStorage, range: NSRange) {
    storage.removeAttribute(.composerChip, range: range)
    storage.removeAttribute(.composerChipRunDelegate, range: range)
    storage.removeAttribute(.kern, range: range)
  }

  /// Returns `true` when `attributes` still carries any chip attribute that must not leak into
  /// `UITextView.typingAttributes`.
  static func hasChipAttributes(in attributes: [NSAttributedString.Key: Any]) -> Bool {
    attributes[.composerChip] != nil
      || attributes[.composerChipRunDelegate] != nil
      || attributes[.kern] != nil
  }

  /// The web addresses in `text`, as whole words with unbalanced trailing sentence punctuation removed.
  static func links(in text: String) -> [String] {
    PlainTextStylePlanner.links(in: text)
  }
}
