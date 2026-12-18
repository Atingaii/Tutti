import KettuKit
import SwiftUI
import UIKit

/// The reply's type: 16 points that follow Dynamic Type, at the desktop's line height.
enum ReplyType {
  static let leading: CGFloat = 1.65

  static func font(_ size: CGFloat = 16, weight: UIFont.Weight = .regular) -> UIFont {
    Typography.system(size, weight, like: .callout)
  }

  /// The space between lines that brings `font` to `leading` times its size.
  static func lineSpacing(_ font: UIFont) -> CGFloat { max(0, (font.pointSize * leading - font.lineHeight).rounded()) }

  static func mono(_ size: CGFloat) -> UIFont {
    .monospacedSystemFont(ofSize: size, weight: .regular)
  }
}

/// Inline code's tint, a rounded box a little wider than its text, as on the desktop.
nonisolated enum CodeGround {
  static let radius: CGFloat = 4
  /// The room beside the code's text inside its box, kept free of the text around it by kerning.
  static let inset: CGFloat = 4
  /// How far the box reaches above and below the code's own font.
  static let outset: CGFloat = 1
}

extension NSAttributedString.Key {
  /// Inline code's tint, a resolved color that `CodeGroundFragment` draws as the code's box.
  nonisolated static let codeGround = NSAttributedString.Key("KettuCodeGround")
  /// A quote's bar beside its paragraphs, a `QuoteBar` that `CodeGroundFragment` draws.
  nonisolated static let quoteBar = NSAttributedString.Key("KettuQuoteBar")
}

/// The 2 point bar at a quote's side, at `x` from the text's edge. A paragraph that `opens` the
/// quote starts the bar at its first line; a later one carries it on from the paragraph above.
nonisolated final class QuoteBar: NSObject, Sendable {
  let x: CGFloat
  let color: UIColor
  let opens: Bool

  init(x: CGFloat, color: UIColor, opens: Bool) {
    self.x = x
    self.color = color
    self.opens = opens
  }

  override func isEqual(_ object: Any?) -> Bool {
    guard let other = object as? QuoteBar else { return false }
    return x == other.x && opens == other.opens && color == other.color
  }

  override var hash: Int { x.hashValue ^ opens.hashValue }
}

/// A paragraph of the selectable reply that draws its inline code's rounded boxes under the text.
nonisolated final class CodeGroundFragment: NSTextLayoutFragment {
  private var quoteBar: QuoteBar? {
    guard let paragraph = textElement as? NSTextParagraph, paragraph.attributedString.length > 0 else { return nil }
    return paragraph.attributedString.attribute(.quoteBar, at: 0, effectiveRange: nil) as? QuoteBar
  }

  /// The quote's bar in the fragment's own space, from its first line down to its last.
  private func barRect(_ bar: QuoteBar) -> CGRect? {
    guard let first = textLineFragments.first, let last = textLineFragments.last else { return nil }
    let top = bar.opens ? first.typographicBounds.minY : 0
    return CGRect(x: bar.x - layoutFragmentFrame.minX, y: top, width: 2, height: last.typographicBounds.maxY - top)
  }

  override var renderingSurfaceBounds: CGRect {
    let bounds = super.renderingSurfaceBounds.insetBy(dx: -CodeGround.inset, dy: -CodeGround.outset)
    guard let bar = quoteBar, let rect = barRect(bar) else { return bounds }
    return bounds.union(rect)
  }

  override func draw(at point: CGPoint, in context: CGContext) {
    if let bar = quoteBar, let rect = barRect(bar) {
      context.setFillColor(bar.color.cgColor)
      context.fill(rect.offsetBy(dx: point.x, dy: point.y))
    }
    for line in textLineFragments {
      let string = line.attributedString
      let origin = CGPoint(x: point.x + line.typographicBounds.minX, y: point.y + line.typographicBounds.minY)
      string.enumerateAttribute(.codeGround, in: line.characterRange) { value, range, _ in
        guard let color = value as? UIColor,
          let font = string.attribute(.font, at: range.location, effectiveRange: nil) as? UIFont
        else { return }
        // At the start of a line no character before it makes room, so the box reaches into the margin.
        let start = line.locationForCharacter(at: range.location).x - CodeGround.inset
        let end = line.locationForCharacter(at: NSMaxRange(range)).x
        let baseline = origin.y + line.glyphOrigin.y
        let box = CGRect(
          x: origin.x + start, y: baseline - font.ascender - CodeGround.outset, width: end - start,
          height: font.ascender - font.descender + CodeGround.outset * 2)
        context.setFillColor(color.cgColor)
        context.addPath(UIBezierPath(roundedRect: box, cornerRadius: CodeGround.radius).cgPath)
        context.fillPath()
      }
    }
    super.draw(at: point, in: context)
  }
}

/// A file reference's icon, in the thread's ink as the kit's references draw it.
enum FileReference {
  static let color = Palette.threadInk
  /// "report.js:42" as its name and its line, which reads quieter.
  static func split(_ text: String) -> (String, String) {
    guard let range = text.range(of: #":\d+(-\d+)?$"#, options: .regularExpression) else { return (text, "") }
    return (String(text[..<range.lowerBound]), String(text[range]))
  }
}

/// What a reply's text read of what is drawn or read only after it first shows: its formulas, its
/// links' site icons and its GitHub references. A text kept for reuse is made again once one of them
/// reads differently.
final class ReplyLookups {
  var formulas: [BlockRenderer.Key] = []
  var sites: [URL] = []
  var references: [String] = []
  private let table: GitHubReferences?

  init(table: GitHubReferences?) {
    self.table = table
  }

  private enum Drawing: Hashable {
    case waiting
    case image(width: CGFloat, height: CGFloat, baseline: CGFloat)
    case failed(start: Int)
  }

  /// How each reads now. Read in a view's body, it draws the view again when one of them changes.
  var current: [AnyHashable] {
    var now = formulas.map { key -> AnyHashable in
      switch BlockRenderer.shared.drawn[key] {
      case .image(_, let size, let baseline, _):
        Drawing.image(width: size.width, height: size.height, baseline: baseline)
      case .failed(_, let start): Drawing.failed(start: start)
      case nil: Drawing.waiting
      }
    }
    now += sites.map { AnyHashable(SiteIcons.shared.icon(for: $0) != nil) }
    now += references.map { AnyHashable(table?.found[$0]) }
    return now
  }
}

/// A block of a reply's Markdown as UIKit text, for the selectable reply: inline code in the pale
/// fox orange, links underlined with their site's or file's icon, a pull request or an issue with
/// its state's icon.
struct ReplyAttributes {
  let font: UIFont
  var color: UIColor = UIColor(Palette.prose)
  var strike = false
  var alignment: NSTextAlignment = .natural
  var lineSpacing: CGFloat?
  let pr: PullRequestRef?
  var references = ReferenceContext()
  let traits: UITraitCollection
  /// Notes what the text read that is drawn or read later, for a text kept for reuse.
  var lookups: ReplyLookups?

  func make(_ text: AttributedString) -> NSAttributedString {
    let out = NSMutableAttributedString()
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineSpacing = lineSpacing ?? ReplyType.lineSpacing(font)
    paragraph.alignment = alignment
    let base: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
    let ink = UIColor(Palette.ink)
    for run in text.runs {
      let string = String(text[run.range].characters)
      var attributes = base
      let intent = run.inlinePresentationIntent ?? []
      if strike || intent.contains(.strikethrough) {
        attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
      }
      if intent.contains(.code), let tex = MathMarkup.tex(string) {
        out.append(
          InlineMath.attributed(
            tex, font: font, base: attributes, dark: traits.userInterfaceStyle == .dark, lookups: lookups))
        continue
      }
      if intent.contains(.code) {
        attributes[.font] = ReplyType.mono((font.pointSize * 0.9 * 2).rounded() / 2)
        attributes[.foregroundColor] = UIColor(Palette.codeInline)
        attributes[.codeGround] = UIColor(Palette.codeInlineBg).resolvedColor(with: traits)
        out.append(NSAttributedString(string: string, attributes: attributes))
        continue
      }
      attributes[.font] = styled(intent)
      if intent.contains(.stronglyEmphasized) { attributes[.foregroundColor] = ink }
      if let url = run.link {
        let reference = references.reference(url, text: string, lookups: lookups)
        out.append(reference.map { symbol($0.look.icon, $0.look.color, tag: "ref:\($0.look)") } ?? linkIcon(url))
        out.append(NSAttributedString(string: "\u{2009}", attributes: base))
        // Wrap local file links in the internal scheme so UITextView always treats them as tappable.
        attributes[.link] = LocalFileLink.wrap(url) ?? url
        attributes[.foregroundColor] = ink
        attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
        attributes[.underlineColor] = UIColor(Palette.lineStrong)
        // A bare address reads as the short form and the title; the agent's own words stay.
        if let short = reference?.short {
          var name = attributes
          name[.font] = UIFont.systemFont(ofSize: font.pointSize, weight: .medium)
          out.append(NSAttributedString(string: short, attributes: name))
          if let title = reference?.title {
            attributes[.foregroundColor] = UIColor(Palette.ink3)
            out.append(NSAttributedString(string: " · " + title, attributes: attributes))
          }
          continue
        }
        let web = url.scheme == "http" || url.scheme == "https"
        let (name, line) = web ? (string, "") : FileReference.split(string)
        out.append(NSAttributedString(string: name, attributes: attributes))
        if !line.isEmpty {
          attributes[.foregroundColor] = UIColor(Palette.ink3)
          out.append(NSAttributedString(string: line, attributes: attributes))
        }
      } else if let imageURL = run.imageURL, imageURL.scheme == "http" || imageURL.scheme == "https" {
        // Remote images are shown as confirmed web links rather than fetched automatically.
        out.append(linkIcon(imageURL))
        out.append(NSAttributedString(string: "\u{2009}", attributes: base))
        attributes[.link] = imageURL
        attributes[.foregroundColor] = ink
        attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
        attributes[.underlineColor] = UIColor(Palette.lineStrong)
        let label =
          string.trimmingCharacters(in: .whitespaces).isEmpty
          ? (imageURL.host(percentEncoded: false) ?? imageURL.absoluteString) : string
        out.append(NSAttributedString(string: label, attributes: attributes))
      } else if let pr, let range = string.range(of: "#\(pr.number)") {
        let before = String(string[..<range.lowerBound])
        let after = String(string[range.upperBound...])
        if !before.isEmpty { out.append(NSAttributedString(string: before, attributes: attributes)) }
        out.append(symbol(PullRequestLook.icon(pr.state), PullRequestLook.color(pr.state), tag: "pr:\(pr.state)"))
        var number = attributes
        number[.font] = UIFont.systemFont(ofSize: font.pointSize, weight: .semibold)
        number[.foregroundColor] = ink
        out.append(NSAttributedString(string: "#\(pr.number)", attributes: number))
        if !after.isEmpty { out.append(NSAttributedString(string: after, attributes: attributes)) }
      } else {
        out.append(NSAttributedString(string: string, attributes: attributes))
      }
    }
    padCode(out)
    return out
  }

  /// Kerns the last character of each piece of inline code, and the character before it, so its
  /// box has room beside the text.
  private func padCode(_ out: NSMutableAttributedString) {
    let string = out.string as NSString
    out.enumerateAttribute(.codeGround, in: NSRange(location: 0, length: out.length)) { value, range, _ in
      guard value != nil, range.length > 0 else { return }
      out.addAttribute(
        .kern, value: CodeGround.inset, range: string.rangeOfComposedCharacterSequence(at: NSMaxRange(range) - 1))
      if range.location > 0 {
        out.addAttribute(
          .kern, value: CodeGround.inset, range: string.rangeOfComposedCharacterSequence(at: range.location - 1))
      }
    }
  }

  private func styled(_ intent: InlinePresentationIntent) -> UIFont {
    var traits: UIFontDescriptor.SymbolicTraits = []
    if intent.contains(.stronglyEmphasized) { traits.insert(.traitBold) }
    if intent.contains(.emphasized) { traits.insert(.traitItalic) }
    guard !traits.isEmpty else { return font }
    if traits == .traitBold { return UIFont.systemFont(ofSize: font.pointSize, weight: .semibold) }
    guard let descriptor = font.fontDescriptor.withSymbolicTraits(traits) else { return font }
    return UIFont(descriptor: descriptor, size: font.pointSize)
  }

  /// An attachment equal to another with the same key and bounds, where NSTextAttachment compares
  /// by identity, so a text built again with the same icons reads as unchanged to its text view.
  nonisolated final class KeyedTextAttachment: NSTextAttachment, @unchecked Sendable {
    let cacheKey: String

    init(image: UIImage, cacheKey: String) {
      self.cacheKey = cacheKey
      super.init(data: nil, ofType: nil)
      self.image = image
    }

    override init(data contentData: Data?, ofType uti: String?) {
      cacheKey = ""
      super.init(data: contentData, ofType: uti)
    }

    required init?(coder: NSCoder) {
      cacheKey = ""
      super.init(coder: coder)
    }

    override func isEqual(_ object: Any?) -> Bool {
      guard let other = object as? KeyedTextAttachment else { return false }
      return cacheKey == other.cacheKey && bounds == other.bounds
    }

    override var hash: Int {
      var hasher = Hasher()
      hasher.combine(cacheKey)
      hasher.combine(bounds.width)
      hasher.combine(bounds.height)
      return hasher.finalize()
    }
  }

  private static var symbolCache: [String: UIImage] = [:]

  /// A web link's site icon, a gray globe where the site has none, the pull request's state icon
  /// for its own link, or a file's icon.
  private func linkIcon(_ url: URL) -> NSAttributedString {
    if let pr, url.absoluteString == pr.url {
      return symbol(PullRequestLook.icon(pr.state), PullRequestLook.color(pr.state), tag: "pr:\(pr.state)")
    }
    let web = url.scheme == "http" || url.scheme == "https"
    if web { lookups?.sites.append(url) }
    if web, let site = SiteIcons.shared.icon(for: url) {
      let hostKey = SiteIcon.site(of: url) ?? url.absoluteString
      return attachment(site, side: 16, cacheKey: "site:\(hostKey)")
    }
    if web { return symbol(.globe, Palette.ink3, tag: "globe") }
    let target = LocalFileLink.displayPath(for: url) ?? url.relativeString
    let stripped = LocalFileLink.splitLineSuffix(target).path
    if FilePath.mediaKind(stripped) == .image {
      return symbol(.image, FileReference.color, tag: "image")
    }
    return symbol(.doc, FileReference.color, tag: "doc")
  }

  private func symbol(_ icon: ImageResource, _ color: Color, tag: String) -> NSAttributedString {
    let pt = (font.pointSize * 0.92).rounded()
    let dark = traits.userInterfaceStyle == .dark
    let key = "sym:\(tag):\(pt):\(dark ? 1 : 0)"
    let image: UIImage
    if let cached = Self.symbolCache[key] {
      image = cached
    } else {
      let config = UIImage.SymbolConfiguration(pointSize: pt)
      let built = (UIImage(resource: icon).applyingSymbolConfiguration(config) ?? UIImage())
        .withTintColor(UIColor(color).resolvedColor(with: traits), renderingMode: .alwaysOriginal)
      if Self.symbolCache.count > 64 { Self.symbolCache.removeAll(keepingCapacity: true) }
      Self.symbolCache[key] = built
      image = built
    }
    let attachment = KeyedTextAttachment(image: image, cacheKey: key)
    attachment.bounds = CGRect(
      x: 0, y: (font.capHeight - image.size.height) / 2, width: image.size.width, height: image.size.height)
    return NSAttributedString(attachment: attachment)
  }

  private func attachment(_ image: UIImage, side: CGFloat, cacheKey: String) -> NSAttributedString {
    let attachment = KeyedTextAttachment(image: image, cacheKey: cacheKey)
    attachment.bounds = CGRect(x: 0, y: (font.capHeight - side) / 2, width: side, height: side)
    return NSAttributedString(attachment: attachment)
  }
}

/// A reply's text the user can select, whose edit menu adds Reply when there is `onReply`, which
/// hands over the passage for a comment, and Side chat, which asks about it beside the session. Web
/// links ask before they open; a file reference names the host's file, which this device can't open.
struct SelectableReplyText: View {
  let text: NSAttributedString
  let onReply: ((String) -> Void)?
  @State private var drawn = DrawnReply()

  var body: some View {
    ReplyTextBridge(text: text, onReply: onReply, drawn: drawn)
      // A drawn view has no baselines of its own for SwiftUI, which would line a list item's marker
      // up with the text's bottom.
      .alignmentGuide(.firstTextBaseline) { drawn.view?.baselines(at: $0.width).first ?? $0[.bottom] }
      .alignmentGuide(.lastTextBaseline) { drawn.view?.baselines(at: $0.width).last ?? $0[.bottom] }
  }
}

/// The view a `SelectableReplyText` draws into, for its baselines.
final class DrawnReply {
  weak var view: ReplyTextView?
}

private struct ReplyTextBridge: UIViewRepresentable {
  let text: NSAttributedString
  let onReply: ((String) -> Void)?
  let drawn: DrawnReply

  func makeUIView(context: Context) -> ReplyTextView {
    let view = ReplyTextView(coordinator: context.coordinator)
    view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    view.setContentHuggingPriority(.defaultLow, for: .horizontal)
    view.setText(text, invalidateSize: false)
    drawn.view = view
    return view
  }

  func updateUIView(_ view: ReplyTextView, context: Context) {
    context.coordinator.onReply = onReply
    context.coordinator.sideChat = context.environment.sideChatPassage
    context.coordinator.openURL = context.environment.openURL
    view.setText(text, invalidateSize: true)
    drawn.view = view
  }

  func sizeThatFits(_ proposal: ProposedViewSize, uiView: ReplyTextView, context: Context) -> CGSize? {
    // Sync attributed text before measuring so SwiftUI layout never sizes stale content
    // when sizeThatFits runs ahead of updateUIView (e.g. after async reference lookups).
    uiView.setText(text, invalidateSize: false)
    // A stack sizes its children with no width and with a zero one to tell how far each can
    // shrink. The same answer to both made a list item's text look rigid, so the row gave it
    // half its width before the marker.
    if let width = proposal.width, width.isFinite {
      return CGSize(width: max(width, 0), height: uiView.size(for: max(width, 1)).height)
    }
    return uiView.size(for: nil)
  }

  func makeCoordinator() -> ReplyTextCoordinator { ReplyTextCoordinator(onReply: onReply) }
}

/// What a reply's text views ask of it: the edit menu, links, and its paragraphs' drawing.
final class ReplyTextCoordinator: NSObject, UITextViewDelegate, NSTextLayoutManagerDelegate {
  var onReply: ((String) -> Void)?
  var sideChat: SideChatPassage?
  var openURL: OpenURLAction?

  init(onReply: ((String) -> Void)?) { self.onReply = onReply }

  func textLayoutManager(
    _ textLayoutManager: NSTextLayoutManager, textLayoutFragmentFor location: any NSTextLocation,
    in textElement: NSTextElement
  ) -> NSTextLayoutFragment {
    CodeGroundFragment(textElement: textElement, range: textElement.elementRange)
  }

  func textView(
    _ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]
  ) -> UIMenu? {
    guard onReply != nil, range.length > 0 else { return nil }
    let quote = ReplyTextView.plain((textView.attributedText.string as NSString).substring(with: range))
    guard !quote.isEmpty else { return nil }
    var added = [
      UIAction(title: String(localized: "Reply"), image: UIImage(resource: .reply)) { [weak self] _ in
        self?.onReply?(quote)
      }
    ]
    if sideChat != nil {
      added.append(
        UIAction(title: String(localized: "Side chat"), image: UIImage(resource: .sideChat)) { [weak self] _ in
          self?.sideChat?.open(quote)
        })
    }
    var items = suggestedActions
    items.insert(contentsOf: added, at: min(1, items.count))
    return UIMenu(children: items)
  }

  func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
    guard case .link(let url) = textItem.content else { return defaultAction }
    guard ReplyTextView.opens(url) else { return nil }
    // Through the reply's own action, which opens a pull request in its sheet.
    guard let openURL else { return defaultAction }
    return UIAction { _ in openURL(url) }
  }

  func textView(_ textView: UITextView, menuConfigurationFor textItem: UITextItem, defaultMenu: UIMenu)
    -> UITextItem.MenuConfiguration?
  {
    guard case .link(let url) = textItem.content else { return .init(menu: defaultMenu) }
    guard ReplyTextView.opens(url) else { return nil }
    if LocalFileLink.isLocalURL(url) {
      var actions: [UIMenuElement] = []
      if let openURL {
        actions.append(
          UIAction(title: String(localized: "Open"), image: UIImage(resource: .eye)) { _ in
            openURL(url)
          })
      }
      if let path = LocalFileLink.displayPath(for: url) {
        actions.append(
          UIAction(title: String(localized: "Copy path"), image: UIImage(resource: .copy)) { _ in
            UIPasteboard.general.string = path
          })
      }
      return actions.isEmpty ? nil : .init(menu: UIMenu(children: actions))
    }
    return .init(menu: defaultMenu)
  }
}

/// A reply's text drawn straight from TextKit 2, one layer per paragraph, which costs a fraction of
/// a text view in a scrolling thread. A text view with the same text is laid over it once a finger
/// lands on it, before the touch is delivered, so selecting, the edit menu and links work as in any
/// text view; only one such text view is kept in the app at a time.
final class ReplyTextView: UIView {
  private let content = NSTextContentStorage()
  private let layout = PlainLinkLayout()
  private let ink = PlainLayer()
  private let coordinator: ReplyTextCoordinator
  private var sizes: [CGFloat: CGSize] = [:]
  private var lines: [CGFloat: (first: CGFloat, last: CGFloat)] = [:]
  private var laidWidth: CGFloat = -1
  /// The width and text the paragraph layers were placed for.
  private var placedWidth: CGFloat = -1
  private var placedText: NSAttributedString?
  /// Draws every paragraph again at the next placing, as colors resolve anew for a new appearance.
  private var redrawsAll = false
  private var overlay: UITextView?
  private static weak var overlaid: ReplyTextView?

  private(set) var text = NSAttributedString()

  func setText(_ newValue: NSAttributedString, invalidateSize: Bool) {
    guard !newValue.isEqual(to: text) else { return }
    text = newValue
    content.attributedString = newValue
    sizes = [:]
    lines = [:]
    laidWidth = -1
    placedText = nil
    setNeedsLayout()
    if invalidateSize {
      invalidateIntrinsicContentSize()
    }
    accessibilityLabel = Self.spokenText(in: newValue)
    accessibilityCustomActions = linkActions()
    if let overlay {
      // A selection made in the text view survives only while its text holds still.
      if overlay.isFirstResponder && overlay.selectedRange.length > 0 {
        overlay.attributedText = newValue
      } else {
        retire()
      }
    }
  }

  init(coordinator: ReplyTextCoordinator) {
    self.coordinator = coordinator
    super.init(frame: .zero)
    let container = NSTextContainer(size: .zero)
    container.lineFragmentPadding = 0
    layout.textContainer = container
    layout.delegate = coordinator
    content.addTextLayoutManager(layout)
    backgroundColor = .clear
    isOpaque = false
    // Inline code's box reaches past the text at the start of a line.
    clipsToBounds = false
    layer.addSublayer(ink)
    isAccessibilityElement = true
    accessibilityTraits = .staticText
    registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitDisplayScale.self]) {
      (self: ReplyTextView, _: UITraitCollection) in
      self.placedText = nil
      self.redrawsAll = true
      self.setNeedsLayout()
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override var intrinsicContentSize: CGSize {
    let width = bounds.width
    if width.isFinite, width > 0 {
      return size(for: width)
    }
    return size(for: nil)
  }

  /// The text's size at `width`, or its natural size for nil, kept until the text changes: each
  /// layout asks the same few widths again, and laying out the text is what costs.
  func size(for width: CGFloat?) -> CGSize {
    let finiteWidth: CGFloat? =
      if let width, width.isFinite { max(1, width) } else { nil }
    let key = finiteWidth ?? -1
    if let known = sizes[key] { return known }
    lay(finiteWidth ?? 1_000_000)
    let used = layout.usageBoundsForTextContainer
    var maxWidth: CGFloat = finiteWidth != nil && used.width.isFinite ? max(0, used.width) : 0
    var maxHeight: CGFloat = used.maxY.isFinite ? max(0, used.maxY) : 0
    // Enumerate all layout fragments with ensuresLayout because TextKit 2's
    // usageBoundsForTextContainer can under-report multi-paragraph runs with
    // paragraphSpacingBefore, inline attachments, or custom renderingSurfaceBounds.
    layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: [.ensuresLayout]) {
      fragment in
      let frame = fragment.layoutFragmentFrame
      guard GeometrySafety.isValidRect(frame) else { return true }
      if finiteWidth == nil {
        if fragment.textLineFragments.isEmpty {
          if frame.maxX < 999_999 {
            maxWidth = max(maxWidth, frame.maxX)
          }
        } else {
          // Measure actual glyph widths so centered or right-aligned paragraphs inside the
          // unconstrained 1_000_000pt probe container report their natural content width.
          for line in fragment.textLineFragments {
            let lineWidth = line.typographicBounds.width
            if lineWidth.isFinite, lineWidth >= 0 {
              let indent = frame.minX < 10_000 ? max(0, frame.minX) : 0
              maxWidth = max(maxWidth, indent + lineWidth)
            }
          }
        }
      }
      maxHeight = max(maxHeight, frame.maxY)
      let surface = fragment.renderingSurfaceBounds
      if GeometrySafety.isValidRect(surface) {
        maxHeight = max(maxHeight, frame.minY + surface.maxY)
      }
      return true
    }
    let safeWidth = ceil(maxWidth)
    let safeHeight = ceil(maxHeight)
    let size = CGSize(width: safeWidth, height: safeHeight)
    sizes[key] = size
    return size
  }

  /// The first and the last line's baselines from the top at `width`, as a text view reports them.
  func baselines(at width: CGFloat) -> (first: CGFloat, last: CGFloat) {
    let width = max(GeometrySafety.nonNegativeFinite(width, fallback: 1), 1)
    if let known = lines[width] { return known }
    lay(width)
    var first: CGFloat?
    var last: CGFloat = 0
    layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: [.ensuresLayout]) {
      fragment in
      let top = fragment.layoutFragmentFrame.minY
      guard top.isFinite else { return true }
      for line in fragment.textLineFragments {
        let baseline = top + line.typographicBounds.minY + line.glyphOrigin.y
        guard baseline.isFinite else { continue }
        if first == nil { first = baseline }
        last = baseline
      }
      return true
    }
    let found = (first: first ?? 0, last: last)
    lines[width] = found
    return found
  }

  private func lay(_ width: CGFloat) {
    guard width.isFinite, width > 0, width != laidWidth, let container = layout.textContainer else { return }
    laidWidth = width
    container.size = CGSize(width: width, height: 0)
    layout.invalidateLayout(for: layout.documentRange)
    layout.ensureLayout(for: layout.documentRange)
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    overlay?.frame = bounds
    let width = bounds.width
    guard width.isFinite, width > 0, width != placedWidth || placedText !== text else { return }
    placedWidth = width
    placedText = text
    place()
    let requiredHeight = size(for: width).height
    if bounds.height.isFinite, bounds.height + 1 < requiredHeight {
      invalidateIntrinsicContentSize()
    }
  }

  /// A layer per paragraph, as a text view does, so no single drawing grows as tall as a long reply.
  /// A paragraph that only moved keeps its drawing, so a streaming reply redraws only what changed.
  private func place() {
    let redraws = redrawsAll
    redrawsAll = false
    lay(bounds.width)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    ink.frame = bounds
    let scale = traitCollection.displayScale
    var layers = ink.sublayers?.compactMap { $0 as? ParagraphLayer } ?? []
    var used = 0
    layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: [.ensuresLayout]) {
      fragment in
      let frame = fragment.layoutFragmentFrame
      let surface = fragment.renderingSurfaceBounds
      guard GeometrySafety.isValidRect(frame), GeometrySafety.isValidRect(surface) else { return true }
      let placed = surface.offsetBy(dx: frame.minX, dy: frame.minY).integral
      guard GeometrySafety.isValidRect(placed) else { return true }
      let paragraph: ParagraphLayer
      if used < layers.count {
        paragraph = layers[used]
      } else {
        paragraph = ParagraphLayer()
        paragraph.owner = self
        ink.addSublayer(paragraph)
        layers.append(paragraph)
      }
      used += 1
      // Where the fragment's origin falls inside its whole-point layer.
      let offset = CGPoint(x: frame.minX - placed.minX, y: frame.minY - placed.minY)
      let shown = (fragment.textElement as? NSTextParagraph)?.attributedString
      let kept =
        !redraws && paragraph.contentsScale == scale && paragraph.bounds.size == placed.size
        && abs(paragraph.offset.x - offset.x) < 0.01 && abs(paragraph.offset.y - offset.y) < 0.01
        && shown.map { paragraph.shown?.isEqual(to: $0) == true } == true
      paragraph.start = fragment.rangeInElement.location
      paragraph.shown = shown
      paragraph.offset = offset
      paragraph.contentsScale = scale
      paragraph.frame = placed
      if !kept { paragraph.setNeedsDisplay() }
      return true
    }
    for extra in layers.dropFirst(used) { extra.removeFromSuperlayer() }
    CATransaction.commit()
  }

  fileprivate func render(_ paragraph: ParagraphLayer, in context: CGContext) {
    guard let start = paragraph.start, bounds.width.isFinite, bounds.width > 0 else { return }
    lay(bounds.width)
    guard let fragment = layout.textLayoutFragment(for: start) else { return }
    let offset = paragraph.offset
    UIGraphicsPushContext(context)
    traitCollection.performAsCurrent { fragment.draw(at: offset, in: context) }
    UIGraphicsPopContext()
  }

  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    guard isUserInteractionEnabled, !isHidden, alpha > 0.01, self.point(inside: point, with: event) else { return nil }
    guard event?.type == .touches || overlay != nil else { return self }
    let view = overlay ?? layOver()
    return view.hitTest(convert(point, to: view), with: event) ?? self
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window == nil { retire() }
  }

  private func layOver() -> UITextView {
    if let other = Self.overlaid, other !== self { other.retire() }
    let view = UITextView(usingTextLayoutManager: true)
    view.isEditable = false
    view.isSelectable = true
    view.isScrollEnabled = false
    view.backgroundColor = .clear
    view.textContainerInset = .zero
    view.textContainer.lineFragmentPadding = 0
    // Links keep the attributes the text gives them.
    view.linkTextAttributes = [:]
    view.tintColor = UIColor(Palette.control)
    view.dataDetectorTypes = []
    view.delegate = coordinator
    view.textLayoutManager?.delegate = coordinator
    view.clipsToBounds = false
    view.isAccessibilityElement = false
    view.attributedText = text
    view.frame = bounds
    addSubview(view)
    overlay = view
    Self.overlaid = self
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    ink.isHidden = true
    CATransaction.commit()
    return view
  }

  private func retire() {
    guard let overlay else { return }
    if overlay.isFirstResponder { overlay.resignFirstResponder() }
    overlay.removeFromSuperview()
    self.overlay = nil
    if Self.overlaid === self { Self.overlaid = nil }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    ink.isHidden = false
    CATransaction.commit()
  }

  private func linkActions() -> [UIAccessibilityCustomAction]? {
    var actions: [UIAccessibilityCustomAction] = []
    text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) { value, range, _ in
      guard let url = (value as? URL) ?? (value as? String).flatMap(URL.init(string:)), Self.opens(url) else { return }
      let name = Self.spokenText(in: text, range: range)
      actions.append(
        UIAccessibilityCustomAction(name: name.isEmpty ? url.absoluteString : name) { [weak self] _ in
          guard let self else { return false }
          if let openURL = self.coordinator.openURL {
            openURL(url)
          } else if !LocalFileLink.isLocalURL(url) {
            UIApplication.shared.open(url)
          }
          return true
        })
    }
    return actions.isEmpty ? nil : actions
  }

  /// Links that open from a reply: web links, mailto links, and local file-path references routed
  /// to the media viewer or file preview.
  static func opens(_ url: URL) -> Bool {
    ["http", "https", "mailto", LocalFileLink.scheme].contains(url.scheme ?? "") || LocalFileLink.isLocalURL(url)
  }

  /// VoiceOver-readable text for `range` (or the whole text), substituting labeled attachments such
  /// as inline maths and task checkboxes in place while omitting unlabeled decorative icons.
  static func spokenText(in text: NSAttributedString, range: NSRange? = nil) -> String {
    ReplyAccessibilityText.spoken(in: text, range: range, attachmentKey: .attachment) { value in
      (value as? NSTextAttachment)?.accessibilityLabel
    }
  }

  /// The text without its icons and the thin spaces around inline code.
  static func plain(_ string: String) -> String {
    ReplyAccessibilityText.plain(string)
  }
}

/// A layout that draws links in the attributes the text gives them, as a text view with no link
/// attributes does, in place of the platform's blue.
nonisolated private final class PlainLinkLayout: NSTextLayoutManager {
  override func renderingAttributes(forLink link: Any, at location: any NSTextLocation) -> [NSAttributedString.Key: Any]
  {
    [:]
  }
}

/// A layer that never animates its changes, as a view's own layer doesn't outside an animation.
nonisolated private class PlainLayer: CALayer {
  override func action(forKey event: String) -> (any CAAction)? { nil }
}

/// One paragraph of a `ReplyTextView`, drawn by it.
nonisolated private final class ParagraphLayer: PlainLayer {
  weak var owner: ReplyTextView?
  var start: (any NSTextLocation)?
  /// The paragraph last drawn, and where its fragment's origin sits in the layer.
  var shown: NSAttributedString?
  var offset = CGPoint.zero

  override init() {
    super.init()
    isOpaque = false
    needsDisplayOnBoundsChange = true
  }

  override init(layer: Any) { super.init(layer: layer) }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func draw(in context: CGContext) {
    // Core Animation draws these layers on the main thread.
    nonisolated(unsafe) let paragraph = self
    nonisolated(unsafe) let context = context
    MainActor.assumeIsolated { paragraph.owner?.render(paragraph, in: context) }
  }
}

/// Opens a session's side chat about a selected passage.
struct SideChatPassage: Equatable {
  let sessionId: String
  let open: (String) -> Void

  /// One session's opens the same chat, so a screen drawn again does not count as a change for
  /// every reply on it.
  static func == (lhs: Self, rhs: Self) -> Bool { lhs.sessionId == rhs.sessionId }
}

/// Opens a local file-path link from a reply or Markdown preview; false leaves the link to other
/// handlers. Equatable as a constant so setting it in the environment never invalidates thread rows.
struct OpenFileLinkAction: Equatable {
  let handler: (URL) -> Bool

  func callAsFunction(_ url: URL) -> Bool { handler(url) }

  static func == (_: Self, _: Self) -> Bool { true }
}

extension EnvironmentValues {
  /// Opens the side chat about a selected passage; nil where there is none.
  @Entry var sideChatPassage: SideChatPassage? = nil
  /// Opens a local file-path link in the media viewer or file preview; nil where none is wired.
  @Entry var openFileLink: OpenFileLinkAction? = nil
}
