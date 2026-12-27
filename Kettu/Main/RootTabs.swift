import KettuKit
import SwiftUI

/// Home, Library, Routines and Computers as icons without names, with New session as the separate
/// round button, and what waits for you over them. The same tabs fill an iPhone and stand as the
/// list beside the page where there is room. A tab carries a dot at most, orange when something
/// there waits for you and red when something failed, never a count: the bar over the tabs says
/// what waits.
struct RootTabs: View {
  private enum Choice: Hashable {
    case section(AppSection)
    case newSession
  }

  /// The tabs stand in the system's column at the side of the window (`SideTabs`), not under the list.
  var barless = false
  @Environment(AppModel.self) private var app
  @Environment(\.colorScheme) private var scheme
  @State private var tab = Choice.section(.home)
  @State private var startingNewSession = false

  var body: some View {
    TabView(selection: $tab) {
      Tab(value: Choice.section(.home)) {
        root(.home) { StandingPage { HomeView() }.equatable() }
      } label: {
        TabIcon.view(.home, "Home", scheme: scheme)
      }
      Tab(value: Choice.section(.library)) {
        root(.library) { StandingPage { LibraryView() }.equatable() }
      } label: {
        TabIcon.view(.library, "Library", mark: app.tabMark(.library), scheme: scheme)
      }
      Tab(value: Choice.section(.routines)) {
        root(.routines) { StandingPage { RoutinesView(root: true) }.equatable() }
      } label: {
        TabIcon.view(.routines, "Routines", mark: app.tabMark(.routines), scheme: scheme)
      }
      Tab(value: Choice.section(.computers)) {
        root(.computers) { StandingPage { ComputersTab() }.equatable() }
      } label: {
        TabIcon.view(.laptop, "Computers", scheme: scheme)
      }
      // New session is the separate round button and never stays chosen.
      Tab(value: Choice.newSession, role: Self.separate) {
        Color.clear
      } label: {
        TabIcon.view(.newSession, "New session", scheme: scheme)
      }
    }
    // The chosen tab is ink on the selected gray; the pages keep the blue tint.
    .tint(Palette.ink)
    .toolbar(.hidden, for: .navigationBar)
    .kettuTabBarMinimizeOnScrollDown()
    .requestBarAccessory(!barless)
    .onChange(of: tab) { old, new in
      switch new {
      case .section(let section):
        app.section = section
        if startingNewSession {
          startingNewSession = false
          app.startNewSession()
        }
      case .newSession:
        // Switching back inside the change itself left the section's stack with the tab bar over
        // its pushed pages and without their top inset, so the tabs go back on the next turn and
        // New session is pushed once they are there.
        startingNewSession = true
        DispatchQueue.main.async { tab = old }
      }
    }
    .onChange(of: app.section, initial: true) { tab = .section(app.section) }
  }

  /// Wraps a tab root with the page blue tint (since `TabView` uses `Palette.ink` for the selected
  /// tab item) and the fallback bottom request bar inset only when the system tab bar cannot host
  /// the request bar accessory directly, avoiding an unused bottom `safeAreaInset` wrapper on
  /// iOS 26.1+ tab root lists.
  @ViewBuilder
  private func root<Content: View>(_ section: AppSection, @ViewBuilder _ content: () -> Content) -> some View {
    let page = content().tint(Palette.control).clearsFoldedTabBar().measuresTabBar(section)
    if barless {
      page.requestBarInset(true)
        .toolbar(.hidden, for: .tabBar)
    } else if RequestBarPlace.inTabBar {
      page
    } else {
      page.requestBarInset(true)
    }
  }

  /// iOS 27+ 用 `.prominent`、iOS 26 用 `.search` 将新建会话拆成独立悬浮圆钮；
  /// iOS 18 底栏不支持分离角色，返回 `nil` 作为常规第 5 个标签触发新建会话。
  private static var separate: TabRole? {
    #if compiler(>=6.4)
      if #available(iOS 27.0, *) {
        return .prominent
      }
    #endif
    if #available(iOS 26.0, *) {
      return .search
    } else {
      return nil
    }
  }
}

/// The same tabs standing in the column an open iPhone Duo on its side keeps for the time and the
/// page's buttons. A tab bar there would belong to the list and lie under the page.
struct SideTabs: View {
  @Environment(AppModel.self) private var app
  @Environment(\.colorScheme) private var scheme
  @Namespace private var chosen

  private static let width: CGFloat = 48

  var body: some View {
    VStack(spacing: 12) {
      VStack(spacing: 0) {
        tab(.home) { TabIcon.view(.home, "Home", scheme: scheme) }
        tab(.library) { TabIcon.view(.library, "Library", mark: app.tabMark(.library), scheme: scheme) }
        tab(.routines) { TabIcon.view(.routines, "Routines", mark: app.tabMark(.routines), scheme: scheme) }
        tab(.computers) { TabIcon.view(.laptop, "Computers", scheme: scheme) }
      }
      .kettuGlass(in: Capsule(style: .continuous))
      Button {
        // These buttons belong to the list, so the page it opens takes the place of the one there.
        app.listActs = true
        app.startNewSession()
      } label: {
        TabIcon.view(.newSession, "New session", scheme: scheme)
          .frame(width: Self.width, height: Self.width)
          .contentShape(Circle())
      }
      .buttonStyle(.plain)
      .kettuGlass(in: Circle(), interactive: true)
    }
    .foregroundStyle(Palette.ink)
  }

  private func tab(_ section: AppSection, @ViewBuilder label: () -> some View) -> some View {
    let isChosen = app.section == section
    return Button {
      withAnimation(.snappy(duration: 0.26)) {
        app.section = section
        app.youInList = false
      }
    } label: {
      label()
        .frame(width: Self.width, height: Self.width)
        .background {
          if isChosen {
            Circle().fill(Palette.ink.opacity(0.1)).padding(3)
              .matchedGeometryEffect(id: "chosen", in: chosen)
          }
        }
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(isChosen ? .isSelected : [])
  }
}

/// The tabs filling the window, in one `NavigationStack` around them so a pushed page covers the
/// tab bar natively and going back slides it in again from the first frame.
struct TabsMain: View {
  @Environment(AppModel.self) private var app
  @State private var showingShortcuts = false

  var body: some View {
    NavigationStack(path: Binding(get: { app.paths[.home] ?? [] }, set: { app.paths[.home] = $0 })) {
      RootTabs()
        .navigationDestination(for: AppRoute.self) { RouteView(route: $0) }
    }
    .tint(Palette.control)
    .kettuKeyboardShortcuts(
      handlers: KeyboardShortcutHandlers(
        newSession: { app.startNewSession() },
        search: { app.open(.search) },
        openYou: { app.open(.settings) },
        toggleSidebar: {},
        goBack: { app.goBack() },
        toggleHelp: { showingShortcuts.toggle() },
        closeOrLeave: { app.goBack() },
        previousSession: {},
        nextSession: {},
        toggleTerminal: { NotificationCenter.default.post(name: .kettuToggleTerminal, object: nil) },
        newTerminal: { NotificationCenter.default.post(name: .kettuNewTerminal, object: nil) }
      ),
      showingHelp: $showingShortcuts
    )
  }
}

/// What a tab says besides its icon: something there waits for you, or something failed.
enum TabMark: Hashable {
  case waiting, failed

  var color: Color { self == .waiting ? Palette.attDot : Palette.dangerStrong }
  var words: LocalizedStringKey { self == .waiting ? "Something needs you" : "Something failed" }
}

/// The tab bar's icons. The bar tints a plain one; a marked one is drawn whole, since the bar
/// would tint its dot too.
enum TabIcon {
  private struct Key: Hashable {
    let icon: ImageResource
    let mark: TabMark?
    let dark: Bool
  }

  private static var made: [Key: UIImage] = [:]

  static func view(_ icon: ImageResource, _ label: LocalizedStringKey, mark: TabMark? = nil, scheme: ColorScheme)
    -> some View
  {
    Image(uiImage: image(icon, mark: mark, dark: scheme == .dark))
      .accessibilityLabel(label)
      .accessibilityValue(mark.map { Text($0.words) } ?? Text(verbatim: ""))
  }

  private static func image(_ icon: ImageResource, mark: TabMark?, dark: Bool) -> UIImage {
    let key = Key(icon: icon, mark: mark, dark: mark != nil && dark)
    if let image = made[key] { return image }
    let config = UIImage.SymbolConfiguration(pointSize: 21)
    let plain = UIImage(resource: icon).applyingSymbolConfiguration(config) ?? UIImage(resource: icon)
    let image = mark.map { marked(plain, $0, dark: dark) } ?? plain.withRenderingMode(.alwaysTemplate)
    made[key] = image
    return image
  }

  private static func marked(_ plain: UIImage, _ mark: TabMark, dark: Bool) -> UIImage {
    let look = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
    let icon = plain.withTintColor(UIColor(Palette.ink).resolvedColor(with: look), renderingMode: .alwaysOriginal)
    let size = icon.size
    let box = CGSize(width: size.width + 8, height: size.height)
    return UIGraphicsImageRenderer(size: box).image { context in
      icon.draw(in: CGRect(x: 4, y: 0, width: size.width, height: size.height))
      let dot = CGRect(x: box.width - 9, y: 0, width: 8, height: 8)
      let canvas = context.cgContext
      canvas.setBlendMode(.clear)
      canvas.fillEllipse(in: dot.insetBy(dx: -2, dy: -2))
      canvas.setBlendMode(.normal)
      UIColor(mark.color).resolvedColor(with: look).setFill()
      canvas.fillEllipse(in: dot)
    }
    .withRenderingMode(.alwaysOriginal)
  }
}

extension AppModel {
  /// The dot on a tab: what waits for you there first, then what failed.
  func tabMark(_ section: AppSection) -> TabMark? {
    switch section {
    case .home, .computers: nil
    case .library: requests.digest(in: self).tasks ? .waiting : nil
    case .routines: requests.digest(in: self).runs ? .waiting : nil
    }
  }
}
