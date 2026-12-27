import KettuKit
import SwiftUI

/// What a tab's top bar search button does: the app's search, the tab's own, or nothing where it
/// steps aside. A tab with nothing to search puts its own action there, such as New routine.
enum TabBarSearch {
  case app, hidden
  case own(() -> Void)
  case action(icon: ImageResource, label: LocalizedStringKey, () -> Void)
}

/// A tab root's own top bar: the account at the left, which opens You, the computer switcher
/// beside it on Home, and at the right the tab's actions and search, all on Liquid Glass; once
/// content scrolls under it the bar turns to solid glass. A tab other than Home names itself with
/// a `TabTitle` at the top of its page.
struct TabTopBar<Actions: View>: View {
  typealias Search = TabBarSearch

  var search = Search.app
  /// The computer switcher and the usage button, which only Home carries.
  var home = false
  /// Actions before search, such as Home's Overview.
  @ViewBuilder var actions: Actions
  @Environment(AppModel.self) private var app

  var body: some View {
    HStack(spacing: 8) {
      Button {
        app.open(.settings)
      } label: {
        let profile = app.account.account?.profile
        AccountAvatar(name: profile?.name ?? profile?.email, url: profile?.avatarURL, size: 36)
          .frame(width: 44, height: 44).contentShape(Circle())
      }
      .buttonStyle(.plain)
      .padding(.horizontal, -4)
      .fixedSize()
      .accessibilityLabel("You")
      if home {
        ComputerScope()
          .layoutPriority(-1)
      }
      Spacer(minLength: 0)
        .layoutPriority(-2)
      Group {
        actions
        switch search {
        case .hidden: EmptyView()
        case .app where home: UsageAndSearch()
        case .app: GlassButton(.search, label: "Search") { app.open(.search) }
        case .own(let action): GlassButton(.search, label: "Search", action: action)
        case .action(let icon, let label, let action): GlassButton(icon, label: label, action: action)
        }
      }
      .fixedSize(horizontal: true, vertical: false)
    }
    .padding(.horizontal, 16)
    .frame(maxWidth: .infinity)
    .frame(height: 52)
    .kettuClearsWindowControls()
  }
}

extension TabTopBar where Actions == EmptyView {
  init(search: Search = .app, home: Bool = false) {
    self.init(search: search, home: home) { EmptyView() }
  }
}

/// Usage and search in one capsule. Usage shows no figure here: one number cannot stand for limits
/// of separate accounts.
struct UsageAndSearch: View {
  @Environment(AppModel.self) private var app

  var body: some View {
    GlassGroup {
      Button {
        app.open(.usage(hostId: nil))
      } label: {
        GlassGroupIcon(.usage)
      }
      .accessibilityLabel("Usage")
      Button {
        app.open(.search)
      } label: {
        GlassGroupIcon(.search)
      }
      .accessibilityLabel("Search")
    }
  }
}

/// A tab's name at the top of its page, with what the tab does most at the end.
struct TabTitle<Trail: View>: View {
  let title: Text
  @ViewBuilder var trail: Trail

  init(_ title: Text, @ViewBuilder trail: () -> Trail) {
    self.title = title
    self.trail = trail()
  }

  var body: some View {
    HStack(alignment: .center, spacing: 10) {
      title.font(Typography.scaled(28, .bold, relativeTo: .title)).foregroundStyle(Palette.ink)
        .lineLimit(1).minimumScaleFactor(0.8)
        .accessibilityAddTraits(.isHeader)
      Spacer(minLength: 0)
      trail
    }
    .frame(minHeight: 44)
    .padding(.horizontal, 20)
  }
}

extension TabTitle where Trail == EmptyView {
  init(_ title: Text) {
    self.init(title) { EmptyView() }
  }
}

/// The capsule at a tab title's end, such as New, Add or a filter with a chevron.
struct TitlePill: View {
  let icon: ImageResource?
  let title: Text
  var menu = false
  var tint = Palette.control

  init(_ title: Text, icon: ImageResource? = nil, menu: Bool = false, tint: Color = Palette.control) {
    self.title = title
    self.icon = icon
    self.menu = menu
    self.tint = tint
  }

  var body: some View {
    HStack(spacing: 6) {
      if let icon { Image(icon: icon).font(Typography.icon(15, .medium)) }
      title.font(Typography.scaled(15, .medium, relativeTo: .subheadline)).lineLimit(1)
      if menu { Image(icon: .chevronDown).font(Typography.icon(12)).foregroundStyle(Palette.ink3) }
    }
    .foregroundStyle(tint)
    .padding(.horizontal, 14)
    .frame(minHeight: 36)
    .contentShape(Capsule())
    .kettuGlass(in: Capsule(), interactive: true)
  }
}

extension View {
  /// Puts `TabTopBar` over a tab's root page in place of the navigation bar. `home` adds the
  /// computer switcher and the usage button; `ground` is the page's own, which its edges fade into.
  func tabTopBar(search: TabBarSearch = .app, home: Bool = false, ground: Color = Palette.app) -> some View {
    modifier(TabTopBarModifier(search: search, home: home, ground: ground) { EmptyView() })
  }

  /// Puts `TabTopBar` with the tab's own actions before search over a tab's root page.
  func tabTopBar<Actions: View>(search: TabBarSearch = .app, @ViewBuilder actions: @escaping () -> Actions)
    -> some View
  {
    modifier(TabTopBarModifier(search: search, home: false, ground: Palette.app, actions: actions))
  }
}

private struct TabTopBarModifier<Actions: View>: ViewModifier {
  let search: TabBarSearch
  let home: Bool
  let ground: Color
  @ViewBuilder let actions: () -> Actions
  @State private var scrolled = false

  func body(content: Content) -> some View {
    content
      .toolbar(.hidden, for: .navigationBar)
      .overlay(alignment: .bottom) {
        // Soft bottom-edge feather for the iOS 26+ floating glass tab bar without darkening lower
        // content. Anchor inside a zero-height safe-area clip box (matching TabTopBarScrollMask)
        // so the gradient stays flush to the physical bottom edge and never floats with a hard
        // horizontal seam above the tab bar if `.ignoresSafeArea(.container, edges: .bottom)`
        // collapses during sheet/keyboard transitions or minimized tab bar states.
        if #available(iOS 26.0, *) {
          Color.clear
            .overlay(alignment: .bottom) {
              LinearGradient(
                stops: [
                  .init(color: ground.opacity(0), location: 0),
                  .init(color: ground.opacity(0.28), location: 0.55),
                  .init(color: ground.opacity(0.65), location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
              )
              .frame(height: 44)
            }
            .clipped()
            .ignoresSafeArea(.container, edges: .bottom)
            .frame(height: 0)
            .allowsHitTesting(false)
        }
      }
      .onScrollGeometryChange(for: Bool.self) {
        $0.contentOffset.y + $0.contentInsets.top > 4
      } action: { _, now in
        scrolled = now
      }
      .safeAreaInset(edge: .top, spacing: 0) {
        TabTopBar(search: search, home: home, actions: actions)
          .background(alignment: .top) {
            // Keep the scroll mask out of the tree at rest; when content scrolls underneath, fade
            // the page's ground smoothly instead of `.bar` material so Liquid Glass pills stay untinted
            // and iPhone Duo's outer-display vertical bar never shows a gray slab or vertical seam.
            if scrolled {
              TabTopBarScrollMask(ground: ground)
                .transition(.opacity)
            }
          }
          .animation(.easeOut(duration: 0.15), value: scrolled)
      }
      // Tab root pages do not avoid the keyboard at the bottom; opting out here prevents SwiftUI
      // from leaving a stale keyboard safe-area gap (and stretching the bottom fade mask) after
      // returning from pushed keyboard screens or dismissing modals/alerts.
      .ignoresSafeArea(.keyboard, edges: .bottom)
  }
}

/// Progressive scroll-edge mask in the page's ground behind `TabTopBar`: keeps the status-bar safe area
/// and the button row (`0...42pt`) solidly on it so scrolled text never ghosts between
/// the floating controls, then eases out smoothly across a 26pt feather (`42...68pt`), blending
/// invisibly into the page ground and iPhone Duo's vertical-bar safe area without blur compositing.
private struct TabTopBarScrollMask: View {
  let ground: Color
  private static let barHeight: CGFloat = 52
  private static let bottomFeather: CGFloat = 16

  var body: some View {
    VStack(spacing: 0) {
      ground
        .ignoresSafeArea(.container, edges: .top)
        .frame(height: 0)
      LinearGradient(
        stops: [
          .init(color: ground, location: 0),
          .init(color: ground, location: 0.62),
          .init(color: ground.opacity(0.92), location: 0.68),
          .init(color: ground.opacity(0.70), location: 0.75),
          .init(color: ground.opacity(0.40), location: 0.82),
          .init(color: ground.opacity(0.13), location: 0.91),
          .init(color: ground.opacity(0), location: 1),
        ],
        startPoint: .top,
        endPoint: .bottom
      )
      .frame(height: Self.barHeight + Self.bottomFeather)
    }
    .ignoresSafeArea(.container, edges: .horizontal)
    .allowsHitTesting(false)
  }
}
