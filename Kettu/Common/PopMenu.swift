import KettuKit
import SwiftUI

// Every small menu that opens at its button: one line a row, the icon first, the value and the
// check at the end, and no text under a name. The one in use sits on a wash with its name in
// medium. The system's menu puts its check in front and cannot be told not to, so the card is
// drawn here. A long press on a list's row keeps the system's own menu, which has no check.

/// One line of a `PopButton`'s menu.
struct PopItem {
  enum Kind {
    case row, line, head
    /// Up to three big buttons side by side.
    case tiles([PopItem])
  }

  var kind = Kind.row
  var icon: ImageResource?
  /// Drawn in place of `icon`, such as an agent's or a computer's mark.
  var art: AnyView?
  var name = ""
  /// Optional short secondary line under `name`, e.g. why a disabled choice cannot be picked yet.
  var note: String?
  var value: String?
  /// The value in the attention orange.
  var warm = false
  /// Drawn at the row's end, before the check, such as moving dots or an unread dot.
  var tail: AnyView?
  var on = false
  var danger = false
  var disabled = false
  /// The menu stays open after a tap, for switches.
  var stays = false
  /// The next level, which takes the card's place.
  var more: [PopItem]?
  var action: @MainActor () -> Void = {}

  static var line: PopItem { PopItem(kind: .line) }

  static func head(_ name: String) -> PopItem { PopItem(kind: .head, name: name) }

  static func tiles(_ items: [PopItem]) -> PopItem { PopItem(kind: .tiles(items)) }

  static func row(
    _ name: String, icon: ImageResource? = nil, note: String? = nil, value: String? = nil, warm: Bool = false,
    on: Bool = false, danger: Bool = false, disabled: Bool = false, stays: Bool = false,
    action: @escaping @MainActor () -> Void
  ) -> PopItem {
    PopItem(
      icon: icon, name: name, note: note, value: value, warm: warm, on: on, danger: danger, disabled: disabled,
      stays: stays, action: action)
  }

  /// A row with its own mark in place of an icon.
  static func row<Art: View>(
    _ name: String, art: Art, value: String? = nil, warm: Bool = false, on: Bool = false, disabled: Bool = false,
    action: @escaping @MainActor () -> Void
  ) -> PopItem {
    PopItem(art: AnyView(art), name: name, value: value, warm: warm, on: on, disabled: disabled, action: action)
  }

  /// The row with a mark of its own at its end.
  func tail<Mark: View>(_ mark: Mark) -> PopItem {
    var item = self
    item.tail = AnyView(mark)
    return item
  }

  /// A row that opens another level in the card.
  static func more(
    _ name: String, icon: ImageResource? = nil, value: String? = nil, disabled: Bool = false, _ items: [PopItem]
  ) -> PopItem {
    PopItem(icon: icon, name: name, value: value, disabled: disabled, more: items)
  }
}

/// The menu open in a window, owned by the nearest `popHost`.
@MainActor @Observable
final class PopState {
  fileprivate(set) var items: () -> [PopItem] = { [] }
  fileprivate(set) var from: UUID?
  fileprivate(set) var frame = CGRect.zero
  fileprivate(set) var open = false
  /// The way into the rows' further levels, by index.
  fileprivate(set) var level: [Int] = []

  nonisolated init() {}

  fileprivate func show(_ items: @escaping () -> [PopItem], from id: UUID, at frame: CGRect) {
    self.items = items
    from = id
    self.frame = frame
    level = []
    withAnimation(.spring(duration: 0.3, bounce: 0.18)) { open = true }
  }

  func close() {
    guard open else { return }
    withAnimation(.easeOut(duration: 0.16)) { open = false }
  }
}

extension EnvironmentValues {
  @Entry var popState: PopState?
}

/// A button whose menu opens at it. With `primary`, a tap does that and a long press opens the menu.
struct PopButton<Label: View>: View {
  let items: () -> [PopItem]
  var primary: (() -> Void)?
  @ViewBuilder let label: Label
  @Environment(\.popState) private var pop
  @State private var id = UUID()
  @State private var frame = CGRect.zero
  @State private var held = false

  init(
    items: @escaping () -> [PopItem], primary: (() -> Void)? = nil, @ViewBuilder label: () -> Label
  ) {
    self.items = items
    self.primary = primary
    self.label = label()
  }

  var body: some View {
    Button {
      if held {
        held = false
        return
      }
      if let primary { primary() } else { toggle() }
    } label: {
      label
    }
    .simultaneousGesture(
      LongPressGesture(minimumDuration: 0.35).onEnded { _ in
        guard primary != nil else { return }
        held = true
        toggle()
        // The finger may lift outside the button, which then never fires.
        Task {
          try? await Task.sleep(for: .seconds(0.8))
          held = false
        }
      }, including: primary == nil ? .subviews : .all
    )
    .onGeometryChange(for: CGRect.self) {
      $0.frame(in: .global)
    } action: { next in
      frame = next
    }
    .sensoryFeedback(.selection, trigger: held) { _, now in now }
    .accessibilityAction(named: Text("Show menu")) { toggle() }
  }

  private func toggle() {
    guard let pop else { return }
    if pop.open && pop.from == id { pop.close() } else { pop.show(items, from: id, at: frame) }
  }
}

extension View {
  /// Lets the `PopButton`s inside open their menus over this view: once at the window's root and
  /// once in each sheet or full-screen cover.
  func popHost() -> some View { modifier(PopHost()) }
}

private struct PopHost: ViewModifier {
  @State private var pop = PopState()
  /// The wider of the two side insets, such as beside the camera of a phone on its side.
  @State private var side: CGFloat = 0

  /// A long name is cut here on a wide window rather than drawing the menu across all of it.
  private static let widest: CGFloat = 400

  func body(content: Content) -> some View {
    content.environment(\.popState, pop).onGeometryChange(for: CGFloat.self) {
      max($0.safeAreaInsets.leading, $0.safeAreaInsets.trailing)
    } action: {
      side = $0
    }
    .overlay {
      if pop.open {
        GeometryReader { proxy in card(in: proxy.frame(in: .global)) }
          .ignoresSafeArea()
      }
    }
  }

  private func card(in window: CGRect) -> some View {
    let button = pop.frame.offsetBy(dx: -window.minX, dy: -window.minY)
    let up = button.midY > window.height / 2
    // A whole row's menu opens under its value, at the row's end.
    let trailing = button.midX > window.width / 2 || button.width > 280
    let room = (up ? button.minY : window.height - button.maxY) - 6 - 56
    let margin = max(10, side)
    return ZStack {
      Color.clear.contentShape(Rectangle()).onTapGesture { pop.close() }
        .accessibilityLabel("Close menu").accessibilityAddTraits(.isButton)
      PopPlace(button: button, up: up, trailing: trailing, margin: margin, room: max(160, room)) {
        PopCard(pop: pop, room: max(160, room), widest: min(Self.widest, max(0, window.width - margin * 2)))
      }
    }
    .transition(
      .scale(
        scale: 0.6,
        anchor: UnitPoint(
          x: window.width > 0 ? button.midX / window.width : 0.5,
          y: window.height > 0 ? (up ? button.minY : button.maxY) / window.height : 0.5)
      )
      .combined(with: .opacity)
    )
    .accessibilityAddTraits(.isModal)
    .accessibilityAction(.escape) { pop.close() }
  }
}

/// Puts the card over or under its button, lined up with the button's near end and moved in from
/// there as far as it takes to keep both of the card's sides on the screen.
private struct PopPlace: Layout {
  let button: CGRect
  let up: Bool
  let trailing: Bool
  let margin: CGFloat
  let room: CGFloat

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    proposal.replacingUnspecifiedDimensions()
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    guard let card = subviews.first else { return }
    let offer = ProposedViewSize(width: bounds.width, height: room)
    let size = card.sizeThatFits(offer)
    let x = FloatingMenuLayout.leadingOffset(
      anchorMinX: trailing ? button.maxX + 4 - size.width : button.minX - 8, anchorLeadInset: 0,
      menuWidth: size.width, containerWidth: bounds.width, horizontalMargin: margin)
    let y = up ? button.minY - 6 - size.height : button.maxY + 6
    card.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), anchor: .topLeading, proposal: offer)
  }
}

/// The card's rows at the width of the longest one, or at `widest` when that is less.
private struct PopWidth: Layout {
  let widest: CGFloat

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    guard let rows = subviews.first else { return .zero }
    let natural = rows.sizeThatFits(.unspecified)
    guard natural.width > widest else { return natural }
    return CGSize(width: widest, height: rows.sizeThatFits(ProposedViewSize(width: widest, height: nil)).height)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    subviews.first?.place(
      at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
  }
}

/// A row's name, and its value at the end. When they do not both fit, the name is cut short.
private struct PopWords: Layout {
  /// What stays free after the name, and between that and the value.
  private static let after: CGFloat = 28
  private static let before: CGFloat = 10

  private func widths(_ room: CGFloat?, _ subviews: Subviews) -> (name: CGFloat, value: CGFloat, whole: CGFloat) {
    let name = subviews.first?.sizeThatFits(.unspecified).width ?? 0
    let value = subviews.count > 1 ? subviews[1].sizeThatFits(.unspecified).width : 0
    let gap = Self.after + (subviews.count > 1 ? Self.before : 0)
    let natural = name + gap + value
    guard let room, room.isFinite else { return (name, value, natural) }
    let fit = FloatingMenuLayout.rowWidths(title: name, value: value, room: room - gap)
    return (fit.title, fit.value, max(room, 0))
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let height = subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
    return CGSize(width: widths(proposal.width, subviews).whole, height: height)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let widths = widths(bounds.width, subviews)
    subviews.first?.place(
      at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading,
      proposal: ProposedViewSize(width: widths.name, height: bounds.height))
    if subviews.count > 1 {
      subviews[1].place(
        at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing,
        proposal: ProposedViewSize(width: widths.value, height: bounds.height))
    }
  }
}

private struct PopCard: View {
  let pop: PopState
  let room: CGFloat
  /// The most the card may take of the window's width.
  let widest: CGFloat
  @State private var natural: CGFloat = 0
  @Environment(\.colorScheme) private var scheme

  /// The level shown, with the name of the row it came from.
  private var shown: (title: String?, items: [PopItem]) {
    var items = pop.items()
    var title: String?
    for index in pop.level {
      guard items.indices.contains(index), let more = items[index].more else { break }
      title = items[index].name
      items = more
    }
    return (title, items)
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
    let shown = shown
    ScrollView {
      PopWidth(widest: widest) {
        VStack(alignment: .leading, spacing: 0) {
          if let title = shown.title {
            Button {
              withAnimation(.snappy(duration: 0.2)) { _ = pop.level.popLast() }
            } label: {
              HStack(spacing: 10) {
                Image(icon: .back).font(Typography.icon(15)).frame(width: 20)
                Text(verbatim: title).font(Typography.scaled(15, .medium, relativeTo: .subheadline))
                  .lineLimit(1)
                Spacer(minLength: 18)
              }
              .foregroundStyle(Palette.ink3).padding(.horizontal, 10).frame(minWidth: 224).frame(height: 40)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
          }
          ForEach(Array(shown.items.enumerated()), id: \.offset) { index, item in
            line(item, at: index)
          }
        }
        .padding(6)
      }
      .onGeometryChange(for: CGFloat.self) {
        $0.size.height
      } action: {
        natural = $0
      }
    }
    .scrollBounceBehavior(.basedOnSize)
    .scrollIndicators(.hidden)
    .fixedSize(horizontal: true, vertical: false)
    .frame(height: natural == 0 ? nil : min(natural, room))
    .clipShape(shape)
    .background(Palette.raised.opacity(0.72), in: shape)
    .kettuGlass(in: shape)
    .shadow(color: .black.opacity(scheme == .dark ? 0.4 : 0.14), radius: 24, y: 8)
    .accessibilityElement(children: .contain)
  }

  @ViewBuilder private func line(_ item: PopItem, at index: Int) -> some View {
    switch item.kind {
    case .line:
      Palette.line.frame(height: 0.5).padding(.vertical, 5).padding(.horizontal, 10)
    case .head:
      Text(verbatim: item.name).font(Typography.facts).foregroundStyle(Palette.ink3).lineLimit(1)
        .padding(.horizontal, 10).frame(height: 28)
    case .tiles(let tiles):
      HStack(spacing: 0) {
        ForEach(Array(tiles.enumerated()), id: \.offset) { _, tile in
          Button {
            pick(tile, at: index)
          } label: {
            VStack(spacing: 5) {
              if let icon = tile.icon { Image(icon: icon).font(Typography.icon(20)) }
              Text(verbatim: tile.name).font(Typography.scaled(12, .medium, relativeTo: .caption))
                .lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity).frame(minWidth: 72).frame(height: 56).contentShape(Rectangle())
          }
          .buttonStyle(PopRowStyle(on: false, danger: false))
          .disabled(tile.disabled)
        }
      }
      .foregroundStyle(Palette.ink)
    case .row:
      row(item, at: index)
    }
  }

  private func row(_ item: PopItem, at index: Int) -> some View {
    let ink = item.danger ? Palette.danger : Palette.ink
    return Button {
      pick(item, at: index)
    } label: {
      HStack(spacing: 10) {
        if let art = item.art {
          art.frame(width: 20)
        } else if let icon = item.icon {
          Image(icon: icon).font(Typography.icon(17)).frame(width: 20)
            .foregroundStyle(item.danger ? ink : Palette.ink2)
        }
        if let note = item.note {
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: item.name).font(Typography.scaled(16, item.on ? .medium : .regular, relativeTo: .callout))
              .foregroundStyle(ink)
            Text(verbatim: note).font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
              .fixedSize(horizontal: false, vertical: true)
          }
          Spacer(minLength: 12)
        } else {
          PopWords {
            Text(verbatim: item.name).font(Typography.scaled(16, item.on ? .medium : .regular, relativeTo: .callout))
              .foregroundStyle(ink)
            if let value = item.value {
              Text(verbatim: value).font(Typography.scaled(15, relativeTo: .subheadline))
                .foregroundStyle(item.warm ? Palette.att : Palette.ink3).minimumScaleFactor(0.7)
            }
          }
        }
        if let tail = item.tail { tail }
        if item.on { Image(icon: .check).font(Typography.icon(15, .semibold)).foregroundStyle(ink) }
        if item.more != nil {
          Image(icon: .chevronRight).font(Typography.icon(12)).foregroundStyle(Palette.faint).padding(.leading, -4)
        }
      }
      .lineLimit(item.note == nil ? 1 : 2)
      .padding(.horizontal, 10)
      .padding(.vertical, item.note == nil ? 0 : 6)
      .frame(minWidth: 224, minHeight: 44)
      .opacity(item.disabled ? 0.4 : 1)
      .contentShape(Rectangle())
    }
    .buttonStyle(PopRowStyle(on: item.on && !item.stays, danger: item.danger))
    .disabled(item.disabled)
    .accessibilityAddTraits(item.on ? .isSelected : [])
  }

  private func pick(_ item: PopItem, at index: Int) {
    if item.more != nil {
      withAnimation(.snappy(duration: 0.2)) { pop.level.append(index) }
      return
    }
    if !item.stays { pop.close() }
    item.action()
  }
}

/// A row's wash: the choice in use, or under the finger.
private struct PopRowStyle: ButtonStyle {
  let on: Bool
  let danger: Bool
  @Environment(\.colorScheme) private var scheme

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .background(
        on && danger
          ? Palette.dangerStrong.opacity(scheme == .dark ? 0.2 : 0.1)
          : on ? Palette.selected : configuration.isPressed ? Palette.hover : .clear,
        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
  }
}
