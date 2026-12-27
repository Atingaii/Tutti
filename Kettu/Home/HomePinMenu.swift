import KettuKit
import SwiftUI

/// Pin item for system-drawn context menus (`.contextMenu`): it opens the same drawer of places as
/// the swipe, where the tick stands at the row's end, or is a plain `Pin` / `Unpin` button when only
/// one place is left. The places are no submenu here: the system draws a choice's tick in front, and
/// beside the disabled two-line row it drew the other choices greyed and doubled (iOS 27.3).
struct PinSystemMenuItem: View {
  let target: PinPickerTarget
  var disabled = false
  @Environment(AppModel.self) private var app

  var body: some View {
    switch PinMenuModel.build(target.menuInput(showsComputerLevel: app.showsComputerLevel)).style {
    case .plain(.pin(let scope)):
      Button {
        app.applyPinChoice(target, scope: scope)
      } label: {
        Label("Pin", image: .pin)
      }
      .disabled(disabled)
    case .plain(.unpin):
      Button {
        app.applyPinChoice(target, scope: nil)
      } label: {
        Label("Unpin", image: .unpin)
      }
      .disabled(disabled)
    case .plain(.disabled(let computer)):
      Button {
      } label: {
        Label("Pin", image: .pin)
        Text("Update \(computer) first")
      }
      .disabled(true)
    case .submenu:
      Button {
        app.pinning = target
      } label: {
        Label("Pin", image: .pin)
      }
      .disabled(disabled)
    }
  }
}

/// Shared `PopItem` builder for app-drawn menus (`SessionScreen`, `TaskScreen`, `SelectSessionsPage`):
/// no empty slot in front, and the tick always stands at the end of the chosen row.
enum PinPopMenuItems {
  @MainActor static func item(
    model: PinMenuModel,
    disabled: Bool = false,
    onPick: @escaping @MainActor (PinScope) -> Void,
    onUnpin: @escaping @MainActor () -> Void
  ) -> PopItem {
    switch model.style {
    case .plain(.pin(let scope)):
      return .row(String(localized: "Pin"), icon: .pin, disabled: disabled) { onPick(scope) }
    case .plain(.unpin):
      return .row(String(localized: "Unpin"), icon: .unpin, disabled: disabled) { onUnpin() }
    case .plain(.disabled(let computer)):
      return .row(
        String(localized: "Pin"), icon: .pin, note: String(localized: "Update \(computer) first"), disabled: true
      ) {}
    case .submenu:
      return .more(
        String(localized: "Pin"), icon: .pin, disabled: disabled,
        subItems(model: model, onPick: onPick, onUnpin: onUnpin)
      )
    }
  }

  @MainActor static func subItems(
    model: PinMenuModel,
    onPick: @escaping @MainActor (PinScope) -> Void,
    onUnpin: @escaping @MainActor () -> Void
  ) -> [PopItem] {
    var items: [PopItem] = model.choices.map { choice in
      let note = choice.updateComputerName.map { String(localized: "Update \($0) first") }
      return .row(
        choice.scope.menuTitle,
        note: note,
        on: choice.selected,
        disabled: !choice.enabled
      ) {
        if let scope = choice.actionScope { onPick(scope) }
      }
    }
    if model.canUnpin {
      items.append(.line)
      items.append(.row(String(localized: "Unpin")) { onUnpin() })
    }
    return items
  }
}

/// App-drawn bottom drawer opened by a swipe-to-pin action: offers the same pin places in fixed
/// order, with the tick at the row's end, no empty slot in front, and Unpin after a separator once
/// pinned. Dismissing without choosing leaves everything unchanged.
struct PinPlaceDrawer: View {
  let target: PinPickerTarget
  @Environment(AppModel.self) private var app
  @Environment(\.putAway) private var putAway

  var body: some View {
    let model = PinMenuModel.build(target.menuInput(showsComputerLevel: app.showsComputerLevel))
    VStack(spacing: 0) {
      DrawerBar(title: Text("Pin"))
      VStack(spacing: 10) {
        VStack(spacing: 0) {
          ForEach(Array(model.choices.enumerated()), id: \.element.id) { index, choice in
            if index > 0 {
              Palette.line.frame(height: 0.5).padding(.horizontal, 16)
            }
            choiceRow(choice)
          }
          if model.canUnpin {
            Palette.line.frame(height: 1).padding(.vertical, 2)
            Button {
              putAway()
              app.applyPinChoice(target, scope: nil)
            } label: {
              HStack(spacing: 12) {
                Text("Unpin")
                  .font(Typography.scaled(16, relativeTo: .callout))
                  .foregroundStyle(Palette.ink)
                  .lineLimit(1)
                Spacer(minLength: 8)
              }
              .padding(.horizontal, 16)
              .frame(minHeight: 48)
              .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
          }
        }
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
      }
      .padding(.horizontal, 16)
      .padding(.bottom, 14)
    }
    .drawerHeight(.fit)
  }

  private func choiceRow(_ choice: PinMenuChoice) -> some View {
    Button {
      putAway()
      if let scope = choice.actionScope {
        app.applyPinChoice(target, scope: scope)
      }
    } label: {
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: choice.scope.menuTitle)
            .font(Typography.scaled(16, choice.selected ? .medium : .regular, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          if let computer = choice.updateComputerName {
            Text("Update \(computer) first")
              .font(Typography.facts)
              .foregroundStyle(Palette.ink3)
              .lineLimit(2)
          }
        }
        Spacer(minLength: 8)
        if choice.selected {
          Image(icon: .check)
            .font(Typography.icon(17, .semibold))
            .foregroundStyle(Palette.control)
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, choice.updateComputerName == nil ? 0 : 8)
      .frame(minHeight: 48)
      .opacity(choice.enabled ? 1 : 0.45)
      .contentShape(Rectangle())
    }
    .buttonStyle(RowPressStyle())
    .disabled(!choice.enabled)
    .accessibilityAddTraits(choice.selected ? .isSelected : [])
  }
}
