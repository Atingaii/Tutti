import SwiftUI

/// The head of a page about one thing, its picture over its name, which shrinks into the bar as the
/// page scrolls: the picture gets smaller and moves aside, and the name comes to rest right after
/// it, so the bar always says whose page this is. The page's list only keeps the head's room
/// (`ShrinkingHeadRoom`); what is seen lies over the page.
struct ShrinkingHeadLook: Equatable {
  /// The picture's size at the top of the page.
  var picture: CGFloat = 76
  /// From the picture to the name.
  var gap: CGFloat = 10
  var name = Typography.scaled(23, .semibold, relativeTo: .title2)
  var nameSize: CGFloat = 23
  var tracking: CGFloat = -0.5

  /// You, whose name is a little smaller and bolder.
  static let you = ShrinkingHeadLook(
    gap: 12, name: Typography.scaled(22, .bold, relativeTo: .title2), nameSize: 22, tracking: -0.45)

  static let small: CGFloat = 26
  static let smallGap: CGFloat = 7
}

/// Where a page's head is: how far the page scrolled, and where the head and the bar's middle lie.
/// Only what draws the head reads it.
@MainActor @Observable
final class ShrinkingHeadPlace {
  var scrolled: CGFloat = 0
  /// The room's top and the name's middle in it, at the top of the page.
  var top: CGFloat?
  var nameMiddle: CGFloat = 0
  var bar: CGFloat?
  /// Whether the head is all in the bar, and rows run under it.
  var docked = false
}

extension EnvironmentValues {
  @Entry fileprivate var headPlace: ShrinkingHeadPlace?
}

/// The room a page's shrinking head takes in its list.
struct ShrinkingHeadRoom: View {
  let name: Text
  var look = ShrinkingHeadLook()
  @Environment(\.headPlace) private var place

  var body: some View {
    VStack(spacing: look.gap) {
      Color.clear.frame(width: look.picture, height: look.picture)
      name.font(look.name).tracking(look.tracking).lineLimit(1).opacity(0)
        .onGeometryChange(for: CGFloat.self) {
          $0.size.height
        } action: {
          place?.nameMiddle = look.picture + look.gap + $0 / 2
        }
    }
    .onGeometryChange(for: CGFloat.self) {
      $0.frame(in: .global).minY
    } action: { top in
      guard let place, place.top == nil || abs(place.scrolled) < 0.5 else { return }
      place.top = top + place.scrolled
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(name)
    .accessibilityAddTraits(.isHeader)
  }
}

private struct ShrinkingHeadLayer<Picture: View>: View {
  let name: Text
  let note: Text?
  let look: ShrinkingHeadLook
  let place: ShrinkingHeadPlace
  let picture: Picture

  @State private var nameSize = CGSize.zero
  @State private var noteWidth: CGFloat = 0

  var body: some View {
    GeometryReader { page in
      let origin = page.frame(in: .global).minY
      if let top = place.top {
        draw(width: page.size.width, top: top - origin, bar: (place.bar ?? origin - 22) - origin)
      }
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }

  private func draw(width: CGFloat, top: CGFloat, bar: CGFloat) -> some View {
    let small = ShrinkingHeadLook.small
    let gap = ShrinkingHeadLook.smallGap
    // The name moves with the page until it is level with the bar's buttons. The picture stops at
    // the bar and gives way to it.
    let nameY = max(top + place.nameMiddle - place.scrolled, bar)
    let pictureTop = max(top - place.scrolled, min(top, bar - small / 2))
    let room = nameY - nameSize.height / 2 - look.gap - pictureTop
    let size = min(look.picture, max(small, room))
    let shrunk = look.picture > small ? (look.picture - size) / (look.picture - small) : 1
    // It is over the name for as long as it is big.
    let past = max(0, shrunk - 0.35) / 0.65
    let aside = past * past * (3 - 2 * past)
    let least = min(17 / look.nameSize, 25 / max(nameSize.height, 1))
    let scale = 1 + (least - 1) * aside
    // Beside the bar's buttons there is less room for a long name.
    let widest = (width - 40) + ((width - 184 - small - gap) / least - (width - 40)) * aside
    let nameWidth = nameSize.width * scale
    let note = noteWidth > 0 ? noteWidth + 6 : 0
    let nameX = width / 2 - note / 2 * (1 - aside) + (small + gap) / 2 * aside
    let pictureX = width / 2 - (nameWidth + gap) / 2 * aside
    return ZStack(alignment: .topLeading) {
      Color.clear
        .frame(width: small + gap + nameWidth, height: small)
        .modifier(TitleGround(color: Palette.desk))
        .opacity(place.docked ? 1 : 0)
        .animation(.easeOut(duration: 0.15), value: place.docked)
        .position(x: width / 2, y: nameY)
      picture
        .scaleEffect(size / look.picture)
        .position(x: pictureX, y: pictureTop + size / 2)
      name
        .font(look.name)
        .tracking(look.tracking)
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
        .minimumScaleFactor(0.85)
        .onGeometryChange(for: CGSize.self) {
          $0.size
        } action: {
          nameSize = $0
        }
        .frame(maxWidth: max(40, widest - note * (1 - aside)))
        .scaleEffect(scale)
        .position(x: nameX, y: nameY)
      if let text = self.note {
        text
          .font(Typography.scaled(16, relativeTo: .callout))
          .foregroundStyle(Palette.faint)
          .lineLimit(1)
          .fixedSize()
          .onGeometryChange(for: CGFloat.self) {
            $0.size.width
          } action: {
            noteWidth = $0
          }
          .opacity(1 - min(1, shrunk * 2.5))
          .position(x: nameX + nameWidth / 2 + 6 + noteWidth / 2, y: nameY + 1)
      }
    }
  }
}

private struct ShrinkingHead<Picture: View>: ViewModifier {
  let name: Text
  let note: Text?
  let look: ShrinkingHeadLook
  let picture: Picture
  @State private var place = ShrinkingHeadPlace()

  func body(content: Content) -> some View {
    content
      .environment(\.headPlace, place)
      .onScrollGeometryChange(for: CGFloat.self) {
        $0.contentOffset.y + $0.contentInsets.top
      } action: { _, y in
        place.scrolled = y
        // From here on the lines under the name reach the bar.
        let docked = place.top.map { $0 + place.nameMiddle - y - (place.bar ?? 0) < 12 } ?? false
        if docked != place.docked { place.docked = docked }
      }
      .modifier(HeadEdge(place: place))
      .overlay {
        ShrinkingHeadLayer(name: name, note: note, look: look, place: place, picture: picture)
      }
      .toolbar {
        ToolbarItem(placement: .principal) {
          Color.clear
            .frame(width: 120, height: 30)
            .onGeometryChange(for: CGFloat.self) {
              $0.frame(in: .global).midY
            } action: {
              if $0 > 0 { place.bar = $0 }
            }
            .accessibilityHidden(true)
        }
      }
  }
}

/// The bar covers rows only once the head is in it.
private struct HeadEdge: ViewModifier {
  let place: ShrinkingHeadPlace

  func body(content: Content) -> some View {
    if #available(iOS 26.0, *) {
      content
        .kettuScrollEdgeTopHidden(!place.docked)
    } else {
      // The bar's own background would lie over the head.
      content
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        .overlay(alignment: .top) {
          Color.clear.frame(height: 0)
            .background { Palette.desk.ignoresSafeArea(edges: .top) }
            .opacity(place.docked ? 1 : 0)
        }
    }
  }
}

extension View {
  /// Draws the page's head over it and shrinks it into the bar. The page's list keeps its room with
  /// `ShrinkingHeadRoom`.
  func shrinkingHead<Picture: View>(
    _ name: Text, note: Text? = nil, look: ShrinkingHeadLook = ShrinkingHeadLook(),
    @ViewBuilder picture: () -> Picture
  ) -> some View {
    modifier(ShrinkingHead(name: name, note: note, look: look, picture: picture()))
  }
}
