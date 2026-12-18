import KettuKit
import SwiftUI

// Each artifact kind's look, from the desktop's artifact tokens: the icon's color, and the two
// glows its card's page lies over.

extension Palette {
  static let kindWeb = Color(light: 0x2D6E7E, dark: 0x6CC0D2)
  static let kindCanvas = Color(light: 0x7653C9, dark: 0xA88BEB)
  static let kindDocument = Color(light: 0x2F6BD1, dark: 0x7FA9F2)
  static let kindSlides = Color(light: 0xC65A14, dark: 0xF2A066)
  static let kindSheet = Color(light: 0x1E7E4B, dark: 0x5CC88E)
  /// Each kind's tint, behind its icon on a tile.
  static let kindWebTint = Color(light: 0xE6F2F4, dark: 0x1E3236)
  static let kindCanvasTint = Color(light: 0xF1EDFB, dark: 0x2B2540)
  static let kindDocumentTint = Color(light: 0xE8F0FC, dark: 0x1F2A3D)
  static let kindSlidesTint = Color(light: 0xFCEFE5, dark: 0x3A271B)
  static let kindSheetTint = Color(light: 0xE6F5EC, dark: 0x1B3326)
  /// The ground an artifact's page lies on: white, and the darkest ground in dark so sheets
  /// stand out over it.
  static let paper = Color(light: 0xFFFFFF, dark: 0x0E0E10)
  /// A card's inset panel and the page lying on it.
  static let artifactPanel = Color(light: 0xF4F4F5, dark: 0x161618)
  static let artifactPage = Color(light: 0xFFFFFF, dark: 0x303034)
  /// The viewer's ground behind a page that sets none of its own.
  static let artifactView = Color(light: 0xF6F7F9, dark: 0x121316)
  /// A comment's pin while it is open, and once resolved.
  static let pinResolved = Color(light: 0xA6A6AB, dark: 0x6A6A70)
}

extension ArtifactKind {
  var color: Color {
    switch self {
    case .web: Palette.kindWeb
    case .canvas: Palette.kindCanvas
    case .document: Palette.kindDocument
    case .slides: Palette.kindSlides
    case .sheet: Palette.kindSheet
    }
  }

  /// The kind's tint, behind its icon on a tile.
  var tint: Color {
    switch self {
    case .web: Palette.kindWebTint
    case .canvas: Palette.kindCanvasTint
    case .document: Palette.kindDocumentTint
    case .slides: Palette.kindSlidesTint
    case .sheet: Palette.kindSheetTint
    }
  }

  /// The kind's icon on its tile and on the empty library's rows.
  var tileIcon: ImageResource {
    switch self {
    case .web: .globe
    case .canvas: .paint
    case .document: .file
    case .slides: .slides
    case .sheet: .table
    }
  }

  /// The two colors of the glow its page lies over: its own, and a neighbor's.
  var glows: (Color, Color) {
    let (web, canvas, document, slides, sheet) = (
      Color(hex: 0x6CC0D2), Color(hex: 0xA88BEB), Color(hex: 0x7FA9F2), Color(hex: 0xF2A066), Color(hex: 0x5CC88E)
    )
    return switch self {
    case .web: (web, document)
    case .canvas: (canvas, document)
    case .document: (document, web)
    case .slides: (slides, canvas)
    case .sheet: (sheet, web)
    }
  }

  /// The kind as its tab names many of it.
  var pluralName: String {
    switch self {
    case .web: String(localized: "Pages")
    case .canvas: String(localized: "Canvases")
    case .document: String(localized: "Documents")
    case .slides: String(localized: "Slides")
    case .sheet: String(localized: "Sheets")
    }
  }

  /// The kind's icon before a row's version.
  var symbol: ImageResource {
    switch self {
    case .web: .browser
    case .canvas: .shapes
    case .document: .doc
    case .slides: .slides
    case .sheet: .table
    }
  }

  /// The kind on its own, as a card's line and the Kind filter name it.
  var shortName: String {
    switch self {
    case .web: String(localized: "Page")
    case .canvas: String(localized: "Canvas")
    case .document: String(localized: "Document")
    case .slides: String(localized: "Slides")
    case .sheet: String(localized: "Sheet")
    }
  }

  var name: String {
    switch self {
    case .web: String(localized: "Web page")
    case .canvas: String(localized: "Canvas")
    case .document: String(localized: "Document")
    case .slides: String(localized: "Slides")
    case .sheet: String(localized: "Sheet")
    }
  }
}

extension ShareAccess {
  /// The level as a card's accessibility value names it.
  var word: String {
    switch self {
    case .private: String(localized: "private")
    case .code: String(localized: "with a code")
    case .public: String(localized: "public")
    }
  }
}

/// Three soft blobs in the kind's colors behind a card's page; they hold still, so a page of
/// cards costs nothing.
struct ArtifactGlow: View {
  let kind: ArtifactKind
  var blur: CGFloat = 16
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    GeometryReader { geometry in
      let size = geometry.size
      let (main, other) = kind.glows
      ZStack(alignment: .topLeading) {
        Ellipse().fill(main)
          .frame(width: size.width * 0.66, height: size.height * 0.5)
          .offset(x: -size.width * 0.18, y: size.height * 0.4)
        Ellipse().fill(other)
          .frame(width: size.width * 0.62, height: size.height * 0.52)
          .offset(x: size.width * 0.54, y: size.height * 0.3)
        Ellipse().fill(main)
          .frame(width: size.width * 0.7, height: size.height * 0.5)
          .offset(x: size.width * 0.18, y: size.height * 0.64)
      }
      .blur(radius: blur)
    }
    // Softer on the dark page, as the desktop's tokens set it.
    .opacity(colorScheme == .dark ? 0.46 : 0.62)
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}
