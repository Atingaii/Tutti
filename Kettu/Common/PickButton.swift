import KettuKit
import SwiftUI

/// A `PopButton` for a choice that is as long as what the user has, such as projects or branches:
/// up to six open as the menu, more in a drawer with a search.
struct PickButton<Label: View>: View {
  /// The drawer's title, and what its search field asks for.
  let title: Text
  let prompt: Text
  let items: [PopItem]
  @ViewBuilder let label: Label
  @State private var picking = false

  private static var most: Int { 6 }

  var body: some View {
    if items.count(where: \.isRow) > Self.most {
      Button {
        picking = true
      } label: {
        label
      }
      .drawer(isPresented: $picking) { PickDrawer(title: title, prompt: prompt, items: items.filter(\.isRow)) }
    } else {
      PopButton(items: { items }) { label }
    }
  }
}

extension PopItem {
  fileprivate var isRow: Bool { if case .row = kind { true } else { false } }
}

/// The rows of a `PickButton` with many, opened where the chosen one is.
private struct PickDrawer: View {
  let title: Text
  let prompt: Text
  let items: [PopItem]

  @State private var query = ""
  @Environment(\.putAway) private var putAway

  /// The rows that match, by their place among all of them.
  private var found: [(place: Int, item: PopItem)] {
    let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
    return items.enumerated().map { (place: $0.offset, item: $0.element) }
      .filter { words.isEmpty || $0.item.name.localizedCaseInsensitiveContains(words) }
  }

  var body: some View {
    let found = found
    VStack(spacing: 0) {
      DrawerBar(title: title)
      SearchField(prompt: prompt, text: $query, raised: true)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .padding(.horizontal, 16).padding(.bottom, 10)
      if found.isEmpty {
        ContentUnavailableView.search(text: query)
      } else {
        ScrollViewReader { proxy in
          ScrollView {
            LazyVStack(spacing: 0) {
              ForEach(found, id: \.place) { place, item in
                if place != found.first?.place { DrawerLine(inset: 46) }
                row(item).id(place)
              }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .hairlineCard()
            .padding(.horizontal, 16)
            .padding(.bottom, 20)
          }
          .scrollIndicators(.hidden)
          .scrollDismissesKeyboard(.immediately)
          .onAppear {
            if let chosen = items.firstIndex(where: \.on) { proxy.scrollTo(chosen, anchor: .center) }
          }
        }
      }
    }
    .drawerHeight(.half(460, tall: 720))
  }

  private func row(_ item: PopItem) -> some View {
    Button {
      putAway()
      item.action()
    } label: {
      HStack(spacing: 10) {
        if let art = item.art {
          art.frame(width: 22)
        } else if let icon = item.icon {
          Image(icon: icon).font(Typography.icon(18)).foregroundStyle(Palette.iconInk).frame(width: 22)
        }
        Text(verbatim: item.name).font(Typography.body).fontWeight(item.on ? .medium : .regular)
          .foregroundStyle(Palette.ink).lineLimit(2).multilineTextAlignment(.leading)
          .frame(maxWidth: .infinity, alignment: .leading)
        if let value = item.value {
          Text(verbatim: value).font(Typography.facts).foregroundStyle(Palette.ink3).fixedSize()
        }
        if item.on { Image(icon: .check).font(Typography.icon(15, .semibold)).foregroundStyle(Palette.ink) }
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 6)
      .frame(minHeight: 48)
      .contentShape(Rectangle())
    }
    .buttonStyle(RowPressStyle())
    .disabled(item.disabled)
    .accessibilityAddTraits(item.on ? .isSelected : [])
  }
}
