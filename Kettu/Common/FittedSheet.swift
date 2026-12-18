import KettuKit
import SwiftUI

/// A sheet that opens as tall as its header and content, up to the whole height, so nothing is
/// cut on first view; what is taller scrolls under the header.
struct FittedSheet<Header: View, Content: View>: View {
  var desk = false
  @ViewBuilder var header: Header
  @ViewBuilder var content: Content
  @State private var headerHeight: CGFloat = 0
  @State private var contentHeight: CGFloat = 0
  @State private var detent = PresentationDetent.medium

  private var fit: PresentationDetent {
    if let total = GeometrySafety.fittedDetentHeight(content: contentHeight, extras: [headerHeight], padding: 8) {
      return .height(total)
    }
    return .medium
  }

  var body: some View {
    VStack(spacing: 0) {
      header.onGeometryChange(for: CGFloat.self) {
        GeometrySafety.nonNegativeFinite($0.size.height)
      } action: {
        if GeometrySafety.valueChangedMeaningfully(from: headerHeight, to: $0) { headerHeight = $0 }
      }
      ScrollView {
        content
          .onGeometryChange(for: CGFloat.self) {
            GeometrySafety.nonNegativeFinite($0.size.height)
          } action: {
            if GeometrySafety.valueChangedMeaningfully(from: contentHeight, to: $0) { contentHeight = $0 }
          }
      }
      .scrollBounceBehavior(.basedOnSize)
    }
    .presentationDetents([fit, .large], selection: $detent)
    .onChange(of: fit) { if detent != .large { detent = fit } }
    .kettuSheet(desk: desk)
  }
}
