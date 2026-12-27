import CoreText
import SwiftUI
import Synchronization
import UIKit

/// Separate text size roles controlled in Settings > Appearance > Text.
nonisolated enum TextSizeRole: Hashable, Sendable {
  case interface
  case reply
  case code
}

/// The kit's type: the system font everywhere, SF Mono for code, paths and commands, and Source
/// Serif 4 only for New session's greeting, the first run and an artifact's documents. Chinese
/// falls back to the system font in every role. Every size follows Dynamic Type.
enum Typography {
  private nonisolated(unsafe) static var contentSizeObserver: NSObjectProtocol?

  /// The bundled faces carry only their Latin subset; other scripts fall back to the system font.
  static func registerFonts() {
    let urls = Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? []
    for url in urls {
      CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }
    if contentSizeObserver == nil {
      contentSizeObserver = NotificationCenter.default.addObserver(
        forName: UIContentSizeCategory.didChangeNotification, object: nil, queue: nil
      ) { _ in
        clearScaledFonts()
      }
    }
  }

  /// Empties the scaled font cache, e.g. after any text size setting or system category changes.
  nonisolated static func clearScaledFonts() {
    scaledFonts.withLock { $0.removeAll() }
  }

  /// The text size picked on Appearance, or nil while Kettu follows iOS. UIKit's metrics read
  /// iOS's own size, not a window's, so every size measured through them passes it.
  nonisolated(unsafe) static var sizeTraits: UITraitCollection? {
    didSet { clearScaledFonts() }
  }

  /// The reply text size override picked on Appearance, or nil while replies follow the interface size.
  nonisolated(unsafe) static var replySizeTraits: UITraitCollection? {
    didSet { clearScaledFonts() }
  }

  /// The code text size override picked on Appearance, or nil while code follows the interface size.
  nonisolated(unsafe) static var codeSizeTraits: UITraitCollection? {
    didSet { clearScaledFonts() }
  }

  /// The active trait override for `role`, falling back to the interface size for reply and code.
  nonisolated static func traits(for role: TextSizeRole) -> UITraitCollection? {
    switch role {
    case .interface: sizeTraits
    case .reply: replySizeTraits ?? sizeTraits
    case .code: codeSizeTraits ?? sizeTraits
    }
  }

  /// `font` scaled like `style` at the active text size for `role`.
  static func scale(
    _ font: UIFont, like style: UIFont.TextStyle, maximumPointSize: CGFloat? = nil,
    for role: TextSizeRole = .interface, traitsOverride: UITraitCollection? = nil
  ) -> UIFont {
    let metrics = UIFontMetrics(forTextStyle: style)
    let traits = traitsOverride ?? traits(for: role)
    guard let maximumPointSize else { return metrics.scaledFont(for: font, compatibleWith: traits) }
    return metrics.scaledFont(for: font, maximumPointSize: maximumPointSize, compatibleWith: traits)
  }

  /// Active theme font family overrides per role (nil means built-in default; text size is never overridden).
  nonisolated private struct ThemeFontFamilies: Hashable, Sendable {
    var ui: String?
    var prose: String?
    var code: String?
    var heading: String?
  }

  nonisolated private static let themeFontFamilies = Mutex<ThemeFontFamilies>(ThemeFontFamilies())

  /// Applies optional theme font family overrides without altering user-configured text size.
  nonisolated static func applyThemeFonts(ui: String?, prose: String?, code: String?, heading: String?) {
    let next = ThemeFontFamilies(ui: ui, prose: prose, code: code, heading: heading)
    let changed = themeFontFamilies.withLock { current -> Bool in
      guard current != next else { return false }
      current = next
      return true
    }
    if changed {
      scaledFonts.withLock { $0.removeAll() }
    }
  }

  nonisolated static func clearThemeFonts() {
    applyThemeFonts(ui: nil, prose: nil, code: nil, heading: nil)
  }

  nonisolated private struct FontKey: Hashable {
    let size: CGFloat
    let weight: CGFloat
    let mono: Bool
    let icon: Bool
    let heading: Bool
    let style: UIFont.TextStyle
    let maximum: CGFloat?
    let role: TextSizeRole
    let sizeCategory: String
  }

  nonisolated private struct ScaledFont: @unchecked Sendable {
    let ui: UIFont
    let font: Font
  }

  /// Fonts scaled at the text size now, which views ask for on every draw; emptied when the text
  /// size or active theme font changes.
  nonisolated private static let scaledFonts = Mutex<[FontKey: ScaledFont]>([:])

  private static func customUIFont(family: String, size: CGFloat, weight: UIFont.Weight) -> UIFont? {
    let baseDesc = UIFontDescriptor(fontAttributes: [
      .family: family,
      .traits: [UIFontDescriptor.TraitKey.weight: weight.rawValue],
    ])
    let candidate = UIFont(descriptor: baseDesc, size: size)
    if candidate.familyName.caseInsensitiveCompare(family) == .orderedSame
      || candidate.fontName.localizedCaseInsensitiveContains(family)
    {
      return candidate
    }
    if let named = UIFont(name: family, size: size) {
      return named
    }
    return nil
  }

  private static func scaledFont(
    _ size: CGFloat, _ weight: UIFont.Weight, mono: Bool = false, icon: Bool = false, heading: Bool = false,
    like style: UIFont.TextStyle, maximumPointSize: CGFloat? = nil, for role: TextSizeRole = .interface,
    traitsOverride: UITraitCollection? = nil
  ) -> ScaledFont {
    let resolvedTraits = traitsOverride ?? traits(for: role)
    let sizeCategory: String =
      if let explicit = resolvedTraits?.preferredContentSizeCategory, explicit != .unspecified {
        explicit.rawValue
      } else {
        UITraitCollection.current.preferredContentSizeCategory.rawValue
      }
    let key = FontKey(
      size: size, weight: weight.rawValue, mono: mono, icon: icon, heading: heading, style: style,
      maximum: maximumPointSize, role: role, sizeCategory: sizeCategory)
    if let known = scaledFonts.withLock({ $0[key] }) { return known }
    let families = themeFontFamilies.withLock { $0 }
    let base: UIFont
    if icon {
      base = .systemFont(ofSize: size, weight: weight)
    } else if mono {
      if let family = families.code, let custom = customUIFont(family: family, size: size, weight: weight) {
        base = custom
      } else {
        base = .monospacedSystemFont(ofSize: size, weight: weight)
      }
    } else {
      let preferredFamily = heading ? (families.heading ?? families.ui) : families.ui
      if let family = preferredFamily, let custom = customUIFont(family: family, size: size, weight: weight) {
        base = custom
      } else {
        base = .systemFont(ofSize: size, weight: weight)
      }
    }
    let ui = scale(base, like: style, maximumPointSize: maximumPointSize, for: role, traitsOverride: resolvedTraits)
    let made = ScaledFont(ui: ui, font: Font(ui))
    scaledFonts.withLock { $0[key] = made }
    return made
  }

  /// The system font at `size` and `weight` scaled like `style`, as UIKit text takes it.
  static func system(
    _ size: CGFloat, _ weight: UIFont.Weight = .regular, like style: UIFont.TextStyle,
    for role: TextSizeRole = .interface, traitsOverride: UITraitCollection? = nil
  ) -> UIFont {
    scaledFont(size, weight, like: style, for: role, traitsOverride: traitsOverride).ui
  }

  /// The system font scaled for replies at `size` and `weight`.
  static func reply(
    _ size: CGFloat, _ weight: UIFont.Weight = .regular, like style: UIFont.TextStyle,
    traits: UITraitCollection? = nil
  ) -> Font {
    scaledFont(size, weight, like: style, for: .reply, traitsOverride: traits).font
  }

  /// SF Mono scaled for code at `size`, as UIKit text takes it.
  static func codeMonoUI(
    _ size: CGFloat, like style: UIFont.TextStyle, weight: UIFont.Weight = .regular,
    traits: UITraitCollection? = nil
  ) -> UIFont {
    scaledFont(size, weight, mono: true, like: style, for: .code, traitsOverride: traits).ui
  }

  /// SF Mono scaled for code at `size`.
  static func codeMono(
    _ size: CGFloat, relativeTo style: Font.TextStyle = .footnote, weight: UIFont.Weight = .regular,
    traits: UITraitCollection? = nil
  ) -> Font {
    scaledFont(size, weight, mono: true, like: style.uiStyle, for: .code, traitsOverride: traits).font
  }

  /// The system font of `style` at Kettu's text size.
  static func preferred(_ style: UIFont.TextStyle) -> UIFont {
    .preferredFont(forTextStyle: style, compatibleWith: sizeTraits)
  }

  // MARK: The scale

  /// A tab root's opening sentence (`.hello`), 26 / 600.
  static var hello: Font { scaledFont(26, .semibold, heading: true, like: .title1).font }
  /// A page's own title, 28 / 600.
  static var pageTitle: Font { scaledFont(28, .semibold, heading: true, like: .title1).font }
  /// A bar's or a sheet's title, 17 / 600.
  static var navTitle: Font { scaledFont(17, .semibold, heading: true, like: .headline).font }
  /// A row's title and a reply's text, 16.
  static var rowTitle: Font { scaledFont(16, .medium, like: .callout).font }
  static var body: Font { scaledFont(16, .regular, like: .callout).font }
  /// A row's facts, a bar's second line, a group's footer, 13.
  static var facts: Font { scaledFont(13, .regular, like: .footnote).font }
  /// A list section's title (`.sec`), 13.5 / 500.
  static var section: Font { scaled(13.5, .medium, relativeTo: .footnote) }
  /// A button's label at each size: 13.5, 15 and 16 / 600.
  static var buttonSmall: Font { scaled(13.5, .medium, relativeTo: .footnote) }
  static var button: Font { scaled(15, .medium, relativeTo: .subheadline) }
  static var buttonLarge: Font { scaled(16, .semibold, relativeTo: .callout) }
  /// A pill's label, 12.5 / 500, and a tag's, 11 / 500.
  static var pill: Font { scaled(12.5, .medium, relativeTo: .caption) }
  static var tag: Font { scaled(11, .medium, relativeTo: .caption2) }

  /// The serif of the greeting and the first run, or the active theme's prose font.
  static func prose(_ size: CGFloat = 17, relativeTo style: Font.TextStyle = .body) -> Font {
    let families = themeFontFamilies.withLock { $0 }
    if let proseFamily = families.prose {
      if proseFamily == "__system__" {
        return scaledFont(size, .regular, like: style.uiStyle).font
      }
      if let custom = customUIFont(family: proseFamily, size: size, weight: .regular) {
        return Font(scale(custom, like: style.uiStyle))
      }
    }
    return .custom("Source Serif 4", size: size, relativeTo: style)
  }

  /// SF Mono at `size`, scaled like `style`.
  static func mono(_ size: CGFloat = 14, relativeTo style: Font.TextStyle = .callout, weight: UIFont.Weight = .regular)
    -> Font
  {
    scaledFont(size, weight, mono: true, like: style.uiStyle).font
  }

  /// A command or a path inside a card or a step.
  static var code: Font { mono(13, relativeTo: .footnote) }

  /// The system font at a size the text styles do not have, scaled like `style`.
  static func scaled(
    _ size: CGFloat, _ weight: UIFont.Weight = .regular, relativeTo style: Font.TextStyle,
    maximumPointSize: CGFloat? = nil
  ) -> Font {
    scaledFont(size, weight, like: style.uiStyle, maximumPointSize: maximumPointSize).font
  }

  // MARK: Icons

  /// A kit icon drawn `size` points at the default text size, following Kettu's text size.
  static func icon(_ size: CGFloat, _ weight: UIFont.Weight = .regular) -> Font {
    scaledFont(size, weight, icon: true, like: .body, maximumPointSize: size * IconGrowth.largest).font
  }

  /// A frame's `length` around an icon, grown as `icon(_:_:)` grows its icon.
  static func iconSpace(_ length: CGFloat) -> CGFloat {
    let scaled = UIFontMetrics(forTextStyle: .body).scaledValue(for: length, compatibleWith: sizeTraits)
    return min(scaled, length * IconGrowth.largest)
  }
}

extension Font.TextStyle {
  var uiStyle: UIFont.TextStyle {
    switch self {
    case .largeTitle: .largeTitle
    case .title: .title1
    case .title2: .title2
    case .title3: .title3
    case .headline: .headline
    case .subheadline: .subheadline
    case .callout: .callout
    case .footnote: .footnote
    case .caption: .caption1
    case .caption2: .caption2
    default: .body
    }
  }
}
