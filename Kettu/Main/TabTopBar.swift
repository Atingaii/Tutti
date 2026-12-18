import KettuKit
import SwiftUI

/// What a tab's top bar search button does: the app's search, the tab's own, or nothing where it
/// steps aside. A tab with nothing to search puts its own action there, such as New routine.
enum TabBarSearch {
  case app, hidden
  case own(() -> Void)
  case action(icon: ImageResource, label: LocalizedStringKey, () -> Void)
}

/// A tab root's own top bar (`.topbar`): the account at the left, which opens Settings, the
/// computer scope beside it, and the tab's actions at the right, all on Liquid Glass; once content
/// scrolls under it the bar turns to solid glass. The tab's opening sentence (`TabHello`) goes
/// under it, in the page.
struct TabTopBar<Actions: View>: View {
  typealias Search = TabBarSearch

  var search = Search.app
  /// Actions before search, such as Home's Overview.
  @ViewBuilder var actions: Actions
  @Environment(AppModel.self) private var app

  var body: some View {
    HStack(spacing: 10) {
      Button {
        app.open(.settings)
      } label: {
        let profile = app.account.account?.profile
        AccountAvatar(name: profile?.name ?? profile?.email, url: profile?.avatarURL, size: 36)
      }
      .buttonStyle(.plain)
      .fixedSize()
      .accessibilityLabel("You")
      ComputerScope()
        .layoutPriority(-1)
      Spacer(minLength: 0)
        .layoutPriority(-2)
      Group {
        actions
        switch search {
        case .hidden: EmptyView()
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
  }
}

extension TabTopBar where Actions == EmptyView {
  init(search: Search = .app) {
    self.init(search: search) { EmptyView() }
  }
}

extension View {
  /// Puts `TabTopBar` over a tab's root page in place of the navigation bar.
  /// `overview` puts Home's Overview button before search.
  func tabTopBar(search: TabBarSearch = .app, overview: Bool = false) -> some View {
    modifier(
      TabTopBarModifier(search: search) {
        if overview { OverviewButton() }
      })
  }

  /// Puts `TabTopBar` with the tab's own actions before search over a tab's root page.
  func tabTopBar<Actions: View>(search: TabBarSearch = .app, @ViewBuilder actions: @escaping () -> Actions)
    -> some View
  {
    modifier(TabTopBarModifier(search: search, actions: actions))
  }
}

private struct TabTopBarModifier<Actions: View>: ViewModifier {
  let search: TabBarSearch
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
                  .init(color: Palette.app.opacity(0), location: 0),
                  .init(color: Palette.app.opacity(0.28), location: 0.55),
                  .init(color: Palette.app.opacity(0.65), location: 1),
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
        TabTopBar(search: search, actions: actions)
          .background(alignment: .top) {
            // Keep the scroll mask out of the tree at rest; when content scrolls underneath, fade
            // `Palette.app` smoothly instead of `.bar` material so Liquid Glass pills stay untinted
            // and iPhone Duo's outer-display vertical bar never shows a gray slab or vertical seam.
            if scrolled {
              TabTopBarScrollMask()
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

/// Progressive `Palette.app` scroll-edge mask behind `TabTopBar`: keeps the status-bar safe area
/// and the button row (`0...42pt`) solidly on `Palette.app` so scrolled text never ghosts between
/// the floating controls, then eases out smoothly across a 26pt feather (`42...68pt`), blending
/// invisibly into the page ground and iPhone Duo's vertical-bar safe area without blur compositing.
private struct TabTopBarScrollMask: View {
  private static let barHeight: CGFloat = 52
  private static let bottomFeather: CGFloat = 16

  var body: some View {
    VStack(spacing: 0) {
      Palette.app
        .ignoresSafeArea(.container, edges: .top)
        .frame(height: 0)
      LinearGradient(
        stops: [
          .init(color: Palette.app, location: 0),
          .init(color: Palette.app, location: 0.62),
          .init(color: Palette.app.opacity(0.92), location: 0.68),
          .init(color: Palette.app.opacity(0.70), location: 0.75),
          .init(color: Palette.app.opacity(0.40), location: 0.82),
          .init(color: Palette.app.opacity(0.13), location: 0.91),
          .init(color: Palette.app.opacity(0), location: 1),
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

/// The Home Inbox glass button (`.overview` Kanban icon): solid `attDot` capsule badge counting
/// ONLY blocking requests (`Needs you`) across all computers, matching the Home request bar.
/// Hidden when zero blocking requests wait.
struct OverviewButton: View {
  @Environment(AppModel.self) private var app

  var body: some View {
    let badge = OverviewBadgeState.resolve(waitingCount: app.requests.items(in: app).count)
    GlassButton(.overview, label: "Inbox") { app.open(.overview) }
      .overlay(alignment: .topTrailing) {
        if case .waiting(let count) = badge {
          ToolbarCountBadge(count: count, style: .attention)
        }
      }
      .accessibilityValue(badge.displayText.map { Text(verbatim: $0) } ?? Text(verbatim: ""))
  }
}

/// The computer scope (`.scope`): a glass capsule that says All, or the chosen computer's mark,
/// name and state. It filters every tab. A tap opens the sheet of
/// computers; a long press opens the system menu, where a finger slides onto a computer.
struct ComputerScope: View {
  /// Compact sizing for narrow split sidebars (`304pt` / `280pt`) so a selected computer name
  /// stays generously readable and truncates cleanly instead of overflowing the top bar.
  var compact: Bool = false
  @Environment(AppModel.self) private var app
  @State private var picking = false

  var body: some View {
    Menu {
      ComputerMenuItems()
    } label: {
      label
    } primaryAction: {
      picking = true
    }
    .menuOrder(.fixed)
    .menuIndicator(.hidden)
    .buttonStyle(.plain)
    .tint(Palette.ink)
    .sheet(isPresented: $picking) { ComputerPickerSheet() }
    .accessibilityLabel(Text("Computers"))
    .accessibilityValue(shown.map { Text(verbatim: $0.displayName) } ?? Text("All computers"))
  }

  /// The computer the capsule names: the chosen one, nil while All is.
  private var shown: HostModel? { app.hostFilter.flatMap(app.host) }

  private var label: some View {
    let host = shown
    return HStack(spacing: compact ? 5 : 7) {
      if let host {
        HostIcon(host.info, size: compact ? 13.5 : 15, relativeTo: .subheadline)
          .opacity(host.signal == .offline ? 0.45 : 1)
          .fixedSize()
        Text(verbatim: host.displayName)
          .lineLimit(1)
          .truncationMode(.tail)
          .layoutPriority(-1)
        ComputerDot(host: host, size: compact ? 7 : 8)
          .padding(.horizontal, compact ? 1 : 3)
          .fixedSize()
      } else {
        Image(icon: .layers)
          .font(Typography.icon(compact ? 15.5 : 17))
          .fixedSize()
        Text("All")
          .lineLimit(1)
          .fixedSize()
      }
      Image(icon: .chevronDown)
        .font(Typography.icon(compact ? 12 : 14))
        .foregroundStyle(Palette.ink3)
        .fixedSize()
    }
    .font(Typography.scaled(compact ? 14 : 15, .medium, relativeTo: .subheadline))
    .foregroundStyle(Palette.ink)
    .padding(.leading, compact ? 8 : 10)
    .padding(.trailing, compact ? 9 : 12)
    .frame(height: compact ? 34 : 38)
    .contentShape(Capsule())
    .kettuGlass(in: Capsule(), interactive: true)
  }
}

struct HostFilterChips: View {
  @Environment(AppModel.self) private var app
  @Namespace private var chips
  /// Non-observed storage for chip frames read only during scrub gestures, avoiding layout feedback loops.
  @State private var chipFrames = ChipFramesBox()
  @State private var scrubFrom: Int?
  /// Stays true a moment after a scrub so the chip under the lifted finger does not also fire.
  @State private var scrubbed = false

  private final class ChipFramesBox {
    var frames: [Int: CGRect] = [:]
  }

  /// More chips than this scroll, and no longer scrub.
  private static let fitting = 4

  private var order: [String?] { [nil] + app.hosts.map(\.id) }

  var body: some View {
    Group {
      if app.hosts.count > Self.fitting {
        ScrollView(.horizontal) { row }
          .scrollIndicators(.hidden)
          .scrollClipDisabled()
      } else {
        row.simultaneousGesture(scrub)
      }
    }
    .sensoryFeedback(.selection, trigger: app.hostFilter)
  }

  private var row: some View {
    HStack(spacing: 4) {
      chip(0, key: nil, name: String(localized: "All"), signal: nil) {
        Image(icon: .layers)
      }
      ForEach(Array(app.hosts.enumerated()), id: \.element.id) { index, host in
        chip(index + 1, key: host.id, name: host.displayName, signal: host.signal) {
          HostIcon(host.info, size: 15, relativeTo: .subheadline)
        }
      }
    }
    .coordinateSpace(.named("chips"))
  }

  private func chip<Symbol: View>(
    _ index: Int, key: String?, name: String, signal: HostSignal?, @ViewBuilder symbol: () -> Symbol
  ) -> some View {
    HostChip(
      name: name, signal: signal, on: app.hostFilter == key, space: chips, lifted: scrubFrom != nil,
      action: { if !scrubbed { choose(key) } }, symbol: symbol
    )
    .onGeometryChange(for: CGRect.self) {
      $0.frame(in: .named("chips"))
    } action: { frame in
      guard GeometrySafety.isValidRect(frame) else { return }
      chipFrames.frames[index] = frame
    }
  }

  private func choose(_ next: String?) {
    withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) { app.hostFilter = next }
  }

  private var scrub: some Gesture {
    DragGesture(minimumDistance: 6, coordinateSpace: .named("chips"))
      .onChanged { drag in
        let order = order
        guard !order.isEmpty else { return }
        if scrubFrom == nil {
          // Chips change width as the choice moves, so steps are counted from where the finger
          // went down, one collapsed chip's width each, instead of hit-testing the live frames.
          scrubFrom =
            chipFrames.frames.first { $0.value.insetBy(dx: -2, dy: -8).contains(drag.startLocation) }?.key
            ?? order.firstIndex(of: app.hostFilter) ?? 0
          scrubbed = true
        }
        let delta = drag.translation.width.isFinite ? Double(drag.translation.width) / 42.0 : 0
        let index = GeometrySafety.safeInt(Double(scrubFrom ?? 0) + delta, in: 0...(order.count - 1))
        if order[index] != app.hostFilter { choose(order[index]) }
      }
      .onEnded { _ in
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { scrubFrom = nil }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { scrubbed = false }
      }
  }
}

/// One choice of the computer filter: its symbol, with a green dot while the computer is online
/// and faint while it is offline; chosen, it opens into a white chip with the name.
struct HostChip<Symbol: View>: View {
  let name: String
  /// The computer's state; nil for the chip of all computers.
  let signal: HostSignal?
  let on: Bool
  let space: Namespace.ID
  /// While the filter is scrubbed the chosen chip lifts a little under the finger.
  var lifted = false
  let action: () -> Void
  @ViewBuilder var symbol: Symbol

  var body: some View {
    Button(action: action) {
      HStack(spacing: on && signal != nil ? 10 : 6) {
        symbol
          .font(.system(size: 15, weight: on ? .medium : .regular))
          .opacity(signal == .offline ? 0.45 : 1)
          .overlay(alignment: .topTrailing) {
            if let signal { ConnectionMark(signal: signal, size: 6).offset(x: 5, y: -4) }
          }
        if on {
          Text(name).font(.subheadline.weight(.medium)).lineLimit(1).frame(maxWidth: 150)
            .fixedSize()
            .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .leading)))
        }
      }
      .foregroundStyle(
        on ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary)
      )
      .padding(.horizontal, on ? 12 : 9)
      .frame(height: 34)
      .background {
        if on {
          Capsule().fill(Palette.raised)
            .shadow(color: .black.opacity(lifted ? 0.16 : 0.08), radius: lifted ? 8 : 3, y: lifted ? 3 : 1)
            .matchedGeometryEffect(id: "chip", in: space)
            .scaleEffect(lifted ? 1.07 : 1)
        }
      }
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(name)
    .accessibilityValue(Text(verbatim: signal?.name ?? ""))
    .accessibilityAddTraits(on ? .isSelected : [])
  }
}
