import KettuKit
import SwiftUI

/// The composer: the field's card inset in a Liquid Glass tray, and under it the tray's row, which
/// names where the session runs or holds New session's pickers, with an optional quiet line under
/// the row. A state of the message being written has a row of its own over the card. Dimmed, the row
/// fades while its host is away.
struct ComposerTray<Field: View, Row: View, Note: View, StateRow: View>: View {
  var dimmed = false
  /// The row folds away while the keyboard is up, so the box sits on the keyboard.
  var folded = false
  @ViewBuilder let field: () -> Field
  @ViewBuilder let row: () -> Row
  @ViewBuilder let note: () -> Note
  @ViewBuilder let state: () -> StateRow
  private var focus: Binding<Bool>?
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.kettuProtectedSurface) private var protectedSurface

  init(
    dimmed: Bool = false, folded: Bool = false, @ViewBuilder field: @escaping () -> Field,
    @ViewBuilder row: @escaping () -> Row, @ViewBuilder note: @escaping () -> Note,
    @ViewBuilder state: @escaping () -> StateRow
  ) {
    self.dimmed = dimmed
    self.folded = folded
    self.field = field
    self.row = row
    self.note = note
    self.state = state
  }

  /// Lets a tap on an empty part of the box focus its field. Pass nil while nothing can be typed.
  func typing(_ focus: Binding<Bool>?) -> Self {
    var tray = self
    tray.focus = focus
    return tray
  }

  var body: some View {
    let radii = Palette.radii(dark: colorScheme == .dark, protected: protectedSurface)
    let innerRadius: CGFloat = radii.hasCustomRadius ? radii.composerCard : 25
    let outerRadius: CGFloat = radii.hasCustomRadius ? radii.composerTray : 30
    let inner = RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
    VStack(spacing: 0) {
      state()
        .clipShape(
          UnevenRoundedRectangle(
            topLeadingRadius: innerRadius, bottomLeadingRadius: min(innerRadius, 12),
            bottomTrailingRadius: min(innerRadius, 12), topTrailingRadius: innerRadius, style: .continuous)
        )
        .padding([.horizontal, .top], 5)
      field()
        .padding(.horizontal, 7)
        .padding(.top, 13)
        .padding(.bottom, 7)
        // Behind the field, so its text and buttons keep their own taps.
        .background {
          if let focus {
            Color.clear.contentShape(inner).onTapGesture { focus.wrappedValue = true }
          }
        }
        // The shadow is cast by the card's shape, not the field typed into over it.
        .background {
          inner.fill(Palette.composerCard).shadow(color: .black.opacity(0.07), radius: 6, y: 2)
          ThemeBackgroundLayer(region: .composer).clipShape(inner)
        }
        .overlay(inner.strokeBorder(Palette.line, lineWidth: 0.5))
        .padding([.horizontal, .top], 5)
      if !folded {
        HStack(spacing: 5) { row() }
          .font(.system(size: 12.5, weight: .medium))
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .padding(.horizontal, 18)
          .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
          .transition(.opacity)
        if Note.self != EmptyView.self {
          note()
            .font(Typography.scaled(12.5, relativeTo: .footnote))
            .foregroundStyle(Palette.faint)
            .lineLimit(1)
            .padding(.horizontal, 18)
            .padding(.top, -3)
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .transition(.opacity)
        }
      }
    }
    .padding(.bottom, folded ? 5 : 0)
    .animation(.easeOut(duration: 0.2), value: folded)
    .kettuGlass(in: RoundedRectangle(cornerRadius: outerRadius, style: .continuous), fallback: .tray)
    .padding(.horizontal, 8)
    .padding(.bottom, 2)
  }
}

extension ComposerTray where Note == EmptyView, StateRow == EmptyView {
  init(
    dimmed: Bool = false, folded: Bool = false, @ViewBuilder field: @escaping () -> Field,
    @ViewBuilder row: @escaping () -> Row
  ) {
    self.init(dimmed: dimmed, folded: folded, field: field, row: row, note: { EmptyView() }, state: { EmptyView() })
  }
}

extension ComposerTray where Note == EmptyView {
  init(
    dimmed: Bool = false, folded: Bool = false, @ViewBuilder field: @escaping () -> Field,
    @ViewBuilder row: @escaping () -> Row, @ViewBuilder state: @escaping () -> StateRow
  ) {
    self.init(dimmed: dimmed, folded: folded, field: field, row: row, note: { EmptyView() }, state: state)
  }
}

extension ComposerTray where StateRow == EmptyView {
  init(
    dimmed: Bool = false, folded: Bool = false, @ViewBuilder field: @escaping () -> Field,
    @ViewBuilder row: @escaping () -> Row, @ViewBuilder note: @escaping () -> Note
  ) {
    self.init(dimmed: dimmed, folded: folded, field: field, row: row, note: note, state: { EmptyView() })
  }
}

/// An item of the tray's row: an icon and a name, with a chevron when it opens a menu.
struct TrayItem<Leading: View>: View {
  let title: String
  var picks = false
  @ViewBuilder let icon: () -> Leading

  var body: some View {
    HStack(spacing: 6) {
      icon().frame(width: 15, height: 15)
      HStack(spacing: 3) {
        Text(title).lineLimit(1)
        if picks {
          Image(icon: .chevronDown).font(Typography.icon(11)).foregroundStyle(Palette.faint)
        }
      }
    }
    .contentShape(Rectangle())
  }
}
