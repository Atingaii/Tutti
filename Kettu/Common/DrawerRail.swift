import KettuKit
import SwiftUI

/// One place in the column down the left of a drawer, such as an agent or a computer: a wash behind
/// the one looked at and a blue bar at the edge of the one in use. Looking at a place changes
/// nothing but what stands beside the column.
struct RailSlot<Mark: View>: View {
  let looked: Bool
  let using: Bool
  @ViewBuilder let mark: Mark

  /// How wide the column is.
  static var width: CGFloat { 54 }

  var body: some View {
    mark
      .frame(width: 42, height: 42)
      .background {
        if looked { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.07)) }
      }
      .frame(width: Self.width, height: 44)
      .overlay(alignment: .leading) {
        if using {
          UnevenRoundedRectangle(bottomTrailingRadius: 2, topTrailingRadius: 2).fill(Palette.control)
            .frame(width: 3, height: 18)
        }
      }
      .contentShape(Rectangle())
  }
}

extension View {
  /// A small dot on a corner of a mark in the column, cut out of it by a ring of the drawer's ground.
  func railDot(_ color: Color?, at corner: Alignment, x: CGFloat, y: CGFloat) -> some View {
    overlay(alignment: corner) {
      if let color {
        Circle().fill(color).frame(width: 7, height: 7)
          .background(Circle().fill(Palette.panel).frame(width: 10, height: 10))
          .offset(x: x, y: y)
      }
    }
  }
}

// MARK: - Computers

/// The computers down the left of a drawer that picks something on one of them. Give each
/// `ComputerSlot` its computer's id with `id`, and the one to have in view at first as `start`.
struct ComputerRail<Slots: View>: View {
  let start: String?
  @ViewBuilder let slots: Slots

  var body: some View {
    ScrollViewReader { reader in
      ScrollView {
        VStack(spacing: 3) { slots }
          .padding(.top, 16)
          .padding(.bottom, 10)
      }
      .scrollIndicators(.hidden)
      .scrollBounceBehavior(.basedOnSize)
      .onAppear { if let start { reader.scrollTo(start) } }
    }
    .frame(width: RailSlot<EmptyView>.width)
  }
}

/// The dots that tell apart computers with the same mark, as several often run the same system. The
/// same computer has the same dot in every drawer and beside its name there.
enum ComputerDots {
  private static let names = ["teal", "violet", "rose", "green", "amber", "slate"]

  /// By the computer's id, for those whose mark another one has too. The colors follow the order
  /// given, so pass the paired computers in the user's order.
  static func colors(_ computers: [HostInfo]) -> [String: Color] {
    var colors: [String: Color] = [:]
    for same in Dictionary(grouping: computers, by: { HostSystem($0.system)?.name ?? $0.kind.rawValue }).values
    where same.count > 1 {
      for (index, info) in same.enumerated() { colors[info.id] = AgentDot.color(names[index % names.count]) }
    }
    return colors
  }
}

/// A computer in the column: its mark alone, since names can be long. Its name stands beside the
/// column once it is looked at.
struct ComputerSlot: View {
  let info: HostInfo
  let name: String
  /// Tells it from another computer with the same mark.
  var color: Color?
  let looked: Bool
  var using = false
  /// How it is while it cannot be reached, which dims it.
  var away: String?
  /// Marks a computer that runs short of something.
  var warning: Color?
  /// How many things are picked on it.
  var count = 0
  let look: () -> Void

  var body: some View {
    Button(action: look) {
      RailSlot(looked: looked, using: using) {
        HostIcon(info, size: 22, relativeTo: .callout).foregroundStyle(Palette.ink)
          .railDot(color, at: .bottomTrailing, x: 2, y: 1)
          .railDot(count == 0 ? warning : nil, at: .topTrailing, x: 2, y: -1)
          .overlay(alignment: .topTrailing) {
            if count > 0 {
              Text(count, format: .number)
                .font(.system(size: 10, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
                .padding(.horizontal, 4)
                .frame(minWidth: 16, minHeight: 16)
                .background(Palette.control, in: Capsule())
                .fixedSize()
                .offset(x: 9, y: -5)
                .transition(.scale.combined(with: .opacity))
            }
          }
      }
      .opacity(away == nil || count > 0 ? 1 : 0.45)
      .animation(.snappy(duration: 0.18), value: count)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text(verbatim: name))
    .accessibilityValue(
      Text(
        verbatim: [
          using ? String(localized: "In use") : nil, count > 0 ? String(localized: "\(count) selected") : nil, away,
        ].compactMap(\.self).joined(separator: ", "))
    )
    .accessibilityAddTraits(looked ? .isSelected : [])
  }
}

/// A computer's name at the top beside the column, after its dot.
struct ComputerTitle: View {
  let name: String
  var color: Color?

  var body: some View {
    HStack(spacing: 6) {
      if let color { Circle().fill(color).frame(width: 7, height: 7) }
      Text(verbatim: name).font(Typography.scaled(15, .semibold, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.middle)
    }
  }
}

/// A computer's name over what a search found on it.
struct ComputerGroupHead: View {
  let info: HostInfo
  let name: String
  var color: Color?

  var body: some View {
    HStack(spacing: 6) {
      HostIcon(info, size: 13, relativeTo: .caption)
      if let color { Circle().fill(color).frame(width: 6, height: 6) }
      Text(verbatim: name).lineLimit(1).truncationMode(.middle)
    }
    .font(Typography.scaled(12, .medium, relativeTo: .caption))
    .foregroundStyle(Palette.ink3)
    .padding(.top, 10)
    .padding(.bottom, 2)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isHeader)
  }
}

/// An icon button's face at the end of a drawer's head.
struct DrawerHeadIcon: View {
  let icon: ImageResource

  init(_ icon: ImageResource) { self.icon = icon }

  var body: some View {
    Image(icon: icon).font(Typography.icon(19)).foregroundStyle(Palette.ink2)
      .frame(width: 42, height: 44)
      .contentShape(Rectangle())
  }
}
