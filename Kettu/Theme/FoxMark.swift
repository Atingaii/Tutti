import KettuKit
import SwiftUI

/// Kettu's flat fox-orange fox without its tile, in the theme's two sets of colors; the logo beside
/// the greeting.
struct FoxMark: View {
  @ScaledMetric private var size: CGFloat

  init(size: CGFloat = 34, relativeTo style: Font.TextStyle = .largeTitle) {
    _size = ScaledMetric(wrappedValue: size, relativeTo: style)
  }

  var body: some View {
    ZStack {
      ForEach(Array(FoxPaths.parts.enumerated()), id: \.offset) { _, part in
        VectorShape(path: part.path, viewBox: FoxPaths.viewBox).fill(part.color)
      }
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }
}

// From the brand's kettu-fox-flat-on-light.svg and -on-dark.svg, whose group is moved 3.5 right.
private enum FoxPaths {
  static let viewBox = CGRect(x: 296.5, y: 303, width: 648, height: 648)

  static let parts: [(path: CGPath, color: Color)] = [
    (
      "M 328 324.5 C 353 323.5 493.8 388.3 559.5 494.5 C 526 560.5 425 635.5 350.5 638.5 C 311.5 583.8 292.6 489.2 300 408 C 307.2 358.1 316.5 325.1 328 324.5 Z",
      0xF98A44, 0xFF9452
    ),
    (
      "M 328 324.5 C 382 369.5 426 446.5 454.5 540.5 C 425 580 380 617 350.5 638.5 C 311.5 583.8 292.6 489.2 300 408 C 307.2 358.1 316.5 325.1 328 324.5 Z",
      0xFDC29C, 0xFFD2B2
    ),
    (
      "M 912 324.5 C 887 323.5 746.2 388.3 680.5 494.5 C 714 560.5 815 635.5 889.5 638.5 C 928.5 583.8 947.4 489.2 940 408 C 932.8 358.1 923.5 325.1 912 324.5 Z",
      0xF27434, 0xFF7F3E
    ),
    (
      "M 912 324.5 C 858 369.5 814 446.5 785.5 540.5 C 815 580 860 617 889.5 638.5 C 928.5 583.8 947.4 489.2 940 408 C 932.8 358.1 923.5 325.1 912 324.5 Z",
      0xFAB38A, 0xFFC29E
    ),
    (
      "M 362 633 C 417.3 543.8 521.9 488 620 488 C 718.1 488 822.7 543.8 878 633 C 882 651 861.6 709.9 847.6 719.9 C 786.5 754.8 730.1 804.6 687.6 847.9 C 657.2 879.4 630 928 620 928 C 610 928 582.8 879.4 552.4 847.9 C 509.9 804.6 453.5 754.8 392.4 719.9 C 378.4 709.9 358 651 362 633 Z",
      0xF2581B, 0xFF6A2B
    ),
    (
      "M 360.5 624.5 C 413.1 605.5 475.4 636.9 512.5 675.5 C 589.4 755.3 595 844.1 620 922 L 624 925 L 626.9 928.8 C 622.9 929.5 623 929.5 620 929.5 C 590.6 929.5 568.5 890.1 539.5 860.5 C 497.5 817.6 443.1 769.4 383.5 735.5 C 359.9 722.1 339.5 712.3 323.5 700.5 C 306.7 688.1 309.8 670 319.5 657.5 C 330.1 643.8 345.8 629.8 360.5 624.5 Z",
      0xFDD9BF, 0xFFE6D2
    ),
    (
      "M 879.5 624.5 C 826.9 605.5 764.6 636.9 727.5 675.5 C 650.6 755.3 645 844.1 620 922 L 616 925 L 613.1 928.8 C 617.1 929.5 617 929.5 620 929.5 C 649.4 929.5 671.5 890.1 700.5 860.5 C 742.5 817.6 796.9 769.4 856.5 735.5 C 880.1 722.1 900.5 712.3 916.5 700.5 C 933.3 688.1 930.2 670 920.5 657.5 C 909.9 643.8 894.2 629.8 879.5 624.5 Z",
      0xFBCDAE, 0xFFDAC0
    ),
  ].map { (SVGPath.parse($0.0), Color(light: $0.1, dark: $0.2)) }
}
