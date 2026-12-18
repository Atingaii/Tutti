import KettuKit
import SwiftUI

/// Where the request bar goes: the tab bar's own accessory on iOS 26.1 and later, which can be
/// turned off while nothing waits; above the tab bar on each tab root before that.
enum RequestBarPlace {
  static var inTabBar: Bool {
    if #available(iOS 26.1, *) { true } else { false }
  }
}

/// What the request bar says: one request's session and what it wants, or the sources' marks
/// stacked with how many wait and their names. A request from another computer than the one the
/// tabs show names it.
struct RequestBarLabel: View {
  let items: [NeedItem]
  /// Squeezed into the tab bar's row once the tab bar is minimized.
  var inline = false
  @Environment(AppModel.self) private var app

  var body: some View {
    HStack(spacing: inline ? 9 : 12) {
      marks
      VStack(alignment: .leading, spacing: inline ? 0 : 1) {
        title
          .font(inline ? Typography.scaled(14.5, .medium, relativeTo: .subheadline) : Typography.rowTitle)
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        second
          .font(Typography.scaled(inline ? 12.5 : 14.5, relativeTo: .subheadline))
          .lineLimit(1)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if !inline {
        Image(icon: .chevronUp).font(Typography.icon(15)).foregroundStyle(Palette.ink3)
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(label)
    .accessibilityHint(Text("Shows the requests"))
  }

  private var markSize: CGFloat { inline ? 26 : 30 }

  @ViewBuilder private var marks: some View {
    if let item = items.first, items.count == 1 {
      NeedMark(item: item, bot: item.bot(in: app), size: markSize)
        .overlay(alignment: .topTrailing) { AskDot(size: inline ? 7 : 9).offset(x: 3, y: -3) }
    } else {
      HStack(spacing: -markSize / 3) {
        ForEach(items.prefix(3)) { item in
          NeedMark(item: item, bot: item.bot(in: app), size: markSize)
        }
      }
    }
  }

  private var title: Text {
    if let item = items.first, items.count == 1 { return Text(verbatim: item.name(in: app)) }
    return Text("\(items.count) need you")
  }

  @ViewBuilder private var second: some View {
    let asks = app.requests.asks
    if let item = items.first, items.count == 1 {
      let mono: CGFloat = inline ? 12 : 13
      if let other = elsewhere(item) {
        HStack(spacing: 4) {
          HostIcon(other.info, size: inline ? 10 : 11.5, relativeTo: .subheadline).fixedSize()
          Text("\(Text(verbatim: other.displayName)) · \(item.line(asks, view: app.requests.view(item), mono: mono))")
        }
        .foregroundStyle(Palette.ink2)
      } else {
        HStack(spacing: 6) {
          Image(icon: item.icon(asks)).font(Typography.icon(inline ? 12.5 : 14.5)).foregroundStyle(Palette.attDot)
          item.line(asks, view: app.requests.view(item), mono: mono).foregroundStyle(Palette.ink2)
        }
      }
    } else {
      Text(verbatim: items.map { $0.name(in: app) }.joined(separator: " · ")).foregroundStyle(Palette.ink2)
    }
  }

  /// The computer a request comes from, while the tabs show only another one.
  private func elsewhere(_ item: NeedItem) -> HostModel? {
    guard let shown = app.hostFilter, shown != item.host.id else { return nil }
    return item.host
  }

  private var label: Text {
    if let item = items.first, items.count == 1 {
      return Text(
        "\(Text(verbatim: item.name(in: app))) · \(item.line(app.requests.asks, view: app.requests.view(item)))")
    }
    return Text(
      "\(Text("\(items.count) need you")) · \(Text(verbatim: items.map { $0.name(in: app) }.joined(separator: ", ")))"
    )
  }
}

/// The request bar on glass, ringed in the fox orange like the session's dock; a tap opens the
/// sheet that answers them.
struct RequestBarButton: View {
  let items: [NeedItem]
  @Environment(AppModel.self) private var app

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
    Button {
      app.requests.openSheet()
    } label: {
      RequestBarLabel(items: items)
        .padding(.leading, 12)
        .padding(.trailing, 18)
        .padding(.vertical, 10)
        .contentShape(shape)
    }
    .buttonStyle(.plain)
    .kettuGlass(in: shape, interactive: true, fallback: .tray)
    .overlay { shape.strokeBorder(Palette.attRing, lineWidth: 1).allowsHitTesting(false) }
  }
}

/// The request bar over the bottom of a tab's root while something waits, where the tab bar has no
/// accessory to hold it. It covers the list rather than moving it.
private struct RequestBarInset: ViewModifier {
  let on: Bool
  @Environment(AppModel.self) private var app

  func body(content: Content) -> some View {
    let items = on ? app.requests.items(in: app) : []
    content
      .safeAreaInset(edge: .bottom, spacing: 0) {
        VStack(spacing: 0) {
          if !items.isEmpty {
            RequestBarButton(items: items)
              .frame(maxWidth: 560)
              .padding(.horizontal, 8)
              .padding(.bottom, 8)
              .frame(maxWidth: .infinity)
              .transition(.move(edge: .bottom).combined(with: .opacity))
              .onGeometryChange(for: CGFloat.self) {
                $0.size.height
              } action: {
                app.requests.room($0)
              }
          }
        }
        .animation(.snappy, value: items.isEmpty)
      }
      .ignoresSafeArea(.keyboard, edges: .bottom)
  }
}

/// The request bar in the tab bar's accessory, on every tab root while something waits.
private struct RequestBarAccessory: ViewModifier {
  @Environment(AppModel.self) private var app

  func body(content: Content) -> some View {
    if #available(iOS 26.1, *) {
      // Because `NavigationStack` wraps `TabView`, pushed screens already cover the tab bar and
      // its accessory. Keeping the accessory enabled while requests wait lets it slide back with
      // the Tab Dock from frame 0 during interactive swipe-back instead of snapping in on release.
      let shown = !app.requests.items(in: app).isEmpty
      content.tabViewBottomAccessory(isEnabled: shown) { AccessoryRequestBar() }
    } else {
      content
    }
  }
}

/// The accessory's content: the bar on the system's glass, small once the tab bar is minimized.
@available(iOS 26.0, *)
private struct AccessoryRequestBar: View {
  @Environment(AppModel.self) private var app
  @Environment(\.tabViewBottomAccessoryPlacement) private var placement

  var body: some View {
    let items = app.requests.items(in: app)
    let inline = placement == .inline
    Button {
      app.requests.openSheet()
    } label: {
      Group {
        if !items.isEmpty { RequestBarLabel(items: items, inline: inline) }
      }
      .padding(.leading, inline ? 8 : 12)
      .padding(.trailing, inline ? 12 : 18)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .overlay { Capsule(style: .continuous).strokeBorder(Palette.attRing, lineWidth: 1).allowsHitTesting(false) }
    // Minimized, the bar sits in the tab bar's row and leaves nothing above it to make room for.
    .onGeometryChange(for: CGFloat.self) {
      $0.size.height
    } action: {
      app.requests.room(placement == .inline ? 0 : $0 + 8)
    }
  }
}

/// Lifts what sits at the bottom of the window, such as a toast, over the request bar while the
/// bar shows.
private struct AboveRequestBar: ViewModifier {
  @Environment(AppModel.self) private var app

  func body(content: Content) -> some View {
    let shown = app.tabRootInFront && !app.requests.items(in: app).isEmpty
    content.padding(.bottom, shown ? app.requests.barHeight : 0)
  }
}

extension View {
  /// The request bar over the bottom of this tab root; `on` is false where the tab bar holds it.
  func requestBarInset(_ on: Bool = true) -> some View {
    modifier(RequestBarInset(on: on))
  }

  /// The request bar in this tab view's bottom accessory, where the system has one that turns off.
  func requestBarAccessory() -> some View {
    modifier(RequestBarAccessory())
  }

  /// Keeps this, at the bottom of the window, above the request bar while the bar shows.
  func aboveRequestBar() -> some View {
    modifier(AboveRequestBar())
  }
}
