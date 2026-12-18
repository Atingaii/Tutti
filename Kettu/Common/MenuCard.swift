import KettuKit
import SwiftUI

/// A small menu that opens right at its button, for what the system's menu cannot hold (`.menu`):
/// rows on Liquid Glass, radius 20. With `glow`, Ultracode's light rises from its lower edge.
/// When `maxHeight` is set, short content hugs its natural height without extra blank space while
/// taller content scrolls smoothly inside the card, keeping optional header/footer chrome visible
/// whenever there is enough room for the list.
struct MenuCard<Content: View, Header: View, Footer: View>: View {
  let glow: Bool
  let maxHeight: CGFloat?
  let scrollToID: AnyHashable?
  let content: Content
  let header: Header
  let footer: Footer

  private static var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 20, style: .continuous) }

  init(
    glow: Bool = false,
    maxHeight: CGFloat? = nil,
    scrollToID: AnyHashable? = nil,
    @ViewBuilder content: () -> Content,
    @ViewBuilder header: () -> Header,
    @ViewBuilder footer: () -> Footer
  ) {
    self.glow = glow
    self.maxHeight = maxHeight
    self.scrollToID = scrollToID
    self.content = content()
    self.header = header()
    self.footer = footer()
  }

  private var hasHeader: Bool { Header.self != EmptyView.self }
  private var hasFooter: Bool { Footer.self != EmptyView.self }

  private var estimatedChromeHeight: CGFloat {
    (hasHeader ? 56 : 0) + (hasFooter ? 56 : 0)
  }

  var body: some View {
    cardBody
      .background(alignment: .bottom) {
        if glow { UltraFloor().frame(height: 150).transition(.opacity) }
      }
      .clipShape(Self.shape)
      .kettuGlass(in: Self.shape)
      .animation(.easeInOut(duration: 0.6), value: glow)
  }

  @ViewBuilder private var cardBody: some View {
    if let maxHeight {
      let pinChrome =
        (hasHeader || hasFooter)
        && FloatingMenuLayout.keepsPinnedChrome(
          cardMaxHeight: maxHeight,
          fixedChromeHeight: estimatedChromeHeight
        )
      MenuMaxHeightCapLayout(maxHeight: maxHeight) {
        VStack(alignment: .leading, spacing: 0) {
          if pinChrome {
            if hasHeader { header }
            MenuAdaptiveScroll(scrollToID: scrollToID) { content }
            if hasFooter { footer }
          } else {
            MenuAdaptiveScroll(scrollToID: scrollToID) {
              if hasHeader { header }
              content
              if hasFooter { footer }
            }
          }
        }
        .padding(6)
      }
    } else {
      VStack(alignment: .leading, spacing: 0) {
        if hasHeader { header }
        content
        if hasFooter { footer }
      }
      .padding(6)
    }
  }
}

extension MenuCard where Header == EmptyView, Footer == EmptyView {
  init(
    glow: Bool = false,
    maxHeight: CGFloat? = nil,
    scrollToID: AnyHashable? = nil,
    @ViewBuilder content: () -> Content
  ) {
    self.init(glow: glow, maxHeight: maxHeight, scrollToID: scrollToID, content: content) {
      EmptyView()
    } footer: {
      EmptyView()
    }
  }
}

extension MenuCard where Footer == EmptyView {
  init(
    glow: Bool = false,
    maxHeight: CGFloat? = nil,
    scrollToID: AnyHashable? = nil,
    @ViewBuilder content: () -> Content,
    @ViewBuilder header: () -> Header
  ) {
    self.init(glow: glow, maxHeight: maxHeight, scrollToID: scrollToID, content: content, header: header) {
      EmptyView()
    }
  }
}

extension MenuCard where Header == EmptyView {
  init(
    glow: Bool = false,
    maxHeight: CGFloat? = nil,
    scrollToID: AnyHashable? = nil,
    @ViewBuilder content: () -> Content,
    @ViewBuilder footer: () -> Footer
  ) {
    self.init(glow: glow, maxHeight: maxHeight, scrollToID: scrollToID, content: content) {
      EmptyView()
    } footer: {
      footer()
    }
  }
}

/// Clamps the proposed and resulting height of its child to `maxHeight`, even when the parent
/// proposes `nil` height, so `ViewThatFits(in: .vertical)` always switches to scrolling at the cap.
struct MenuMaxHeightCapLayout: Layout {
  let maxHeight: CGFloat

  init(maxHeight: CGFloat) {
    self.maxHeight = maxHeight
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    guard let child = subviews.first else { return .zero }
    let cap = GeometrySafety.nonNegativeFinite(maxHeight)
    let cappedHeight = GeometrySafety.cappedDimension(proposal.height, max: cap)
    let size = child.sizeThatFits(
      ProposedViewSize(width: GeometrySafety.proposalWidth(proposal.width), height: cappedHeight)
    )
    return CGSize(
      width: GeometrySafety.nonNegativeFinite(size.width),
      height: GeometrySafety.clamped(size.height, min: 0, max: cappedHeight)
    )
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    guard let child = subviews.first else { return }
    child.place(
      at: bounds.origin,
      anchor: .topLeading,
      proposal: ProposedViewSize(
        width: GeometrySafety.nonNegativeFinite(bounds.width),
        height: GeometrySafety.nonNegativeFinite(bounds.height)
      )
    )
  }
}

/// Renders rows at their natural height when they fit and switches to a `ScrollView` once bounded,
/// optionally scrolling the currently selected item into view on open.
struct MenuAdaptiveScroll<Content: View>: View {
  let scrollToID: AnyHashable?
  let content: Content

  init(scrollToID: AnyHashable? = nil, @ViewBuilder content: () -> Content) {
    self.scrollToID = scrollToID
    self.content = content()
  }

  var body: some View {
    ViewThatFits(in: .vertical) {
      VStack(alignment: .leading, spacing: 0) { content }
      ScrollViewReader { proxy in
        ScrollView {
          VStack(alignment: .leading, spacing: 0) { content }
        }
        .scrollBounceBehavior(.basedOnSize)
        .onAppear {
          if let scrollToID {
            proxy.scrollTo(scrollToID, anchor: .center)
          }
        }
      }
    }
  }
}

private struct MenuSafeTopKey: EnvironmentKey {
  static let defaultValue: CGFloat? = nil
}

extension EnvironmentValues {
  /// Global Y coordinate of the enclosing page's top safe-area boundary (below status bar and
  /// navigation bar), used by bottom-anchored floating menus to stay inside the safe area.
  var menuSafeTop: CGFloat? {
    get { self[MenuSafeTopKey.self] }
    set { self[MenuSafeTopKey.self] = newValue }
  }
}

private struct ProvideMenuSafeTop: ViewModifier {
  @State private var safeTop: CGFloat?

  init() {}

  func body(content: Content) -> some View {
    content
      .environment(\.menuSafeTop, safeTop)
      .measureMenuSafeTop($safeTop)
  }
}

extension View {
  /// Measures the global Y coordinate of this view's top safe-area edge and writes it to `safeTop`
  /// only when it moves meaningfully, avoiding churn during scrolling or streaming updates.
  func measureMenuSafeTop(_ safeTop: Binding<CGFloat?>) -> some View {
    background {
      Color.clear.onGeometryChange(for: CGFloat?.self) { proxy in
        let frame = proxy.frame(in: .global)
        guard GeometrySafety.isValidRect(frame), proxy.safeAreaInsets.top.isFinite else { return nil }
        let top = frame.minY + proxy.safeAreaInsets.top
        return top.isFinite ? top : nil
      } action: { next in
        guard let next else { return }
        if let current = safeTop.wrappedValue, !GeometrySafety.valueChangedMeaningfully(from: current, to: next) {
          return
        }
        safeTop.wrappedValue = next
      }
    }
  }

  /// Publishes this page's top safe-area boundary to descendant bottom-anchored floating menus via
  /// `\.menuSafeTop`.
  func provideMenuSafeTop() -> some View {
    modifier(ProvideMenuSafeTop())
  }
}

/// Ultracode's light: a blurred violet-to-blue ridge along the card's lower edge whose peaks and
/// valleys rise and fall against each other while it drifts sideways.
struct UltraFloor: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    // 20fps 驱动光波慢漂移，视觉同样柔顺且大幅削减 ProMotion 120Hz 下的模糊与合成开销。
    TimelineView(.periodic(from: .now, by: reduceMotion ? 3600 : 0.05)) { context in
      let t = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate / 4 * 2 * .pi
      ZStack {
        Ridge(t: t, scale: 1)
          .fill(
            LinearGradient(
              stops: [
                .init(color: Color(hex: 0xE879F9), location: 0.3), .init(color: Color(hex: 0x8B5CF6), location: 0.5),
                .init(color: Color(hex: 0x3B82F6), location: 0.75),
              ], startPoint: .top, endPoint: .bottom))
        Ridge(t: t + 0.9, scale: 0.8).fill(.white.opacity(scheme == .dark ? 0.2 : 0.6)).blendMode(.plusLighter)
      }
      .offset(x: 14 * sin(t / 3))
      .blur(radius: 12)
      .opacity(0.45)
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }

  private nonisolated struct Ridge: Shape {
    let t: Double
    let scale: Double

    func path(in rect: CGRect) -> Path {
      let w = rect.width
      let h = rect.height
      let peak = 0.2 * h * scale
      let valley = 0.14 * h * scale
      let base = h * (1 - 0.5 * scale)
      let left = base - 0.16 * h + peak * sin(t)
      let mid = base - 0.06 * h - peak * sin(t + 0.5)
      let right = base - 0.12 * h + peak * sin(t + 1)
      let valleyL = base + 0.1 * h + valley * sin(t + .pi / 2 + 0.25)
      let valleyR = base + 0.1 * h + valley * sin(t - .pi / 2 + 0.75)
      var path = Path()
      path.move(to: CGPoint(x: -40, y: h + 40))
      path.addLine(to: CGPoint(x: -40, y: left))
      path.addQuadCurve(to: CGPoint(x: w * 0.3, y: valleyL), control: CGPoint(x: w * 0.12, y: left))
      path.addQuadCurve(to: CGPoint(x: w * 0.5, y: mid), control: CGPoint(x: w * 0.4, y: mid))
      path.addQuadCurve(to: CGPoint(x: w * 0.72, y: valleyR), control: CGPoint(x: w * 0.62, y: mid))
      path.addQuadCurve(to: CGPoint(x: w + 40, y: right), control: CGPoint(x: w * 0.88, y: right))
      path.addLine(to: CGPoint(x: w + 40, y: h + 40))
      path.closeSubpath()
      return path
    }
  }
}

/// A row of a `MenuCard`: its icon first, the name, and a check at the end of the chosen one.
struct MenuRow<Lead: View, Trail: View>: View {
  let title: Text
  var on = false
  var dim = false
  var tint: Color?
  /// Draws the title in violet with a light running through it.
  var shimmer = false
  @ViewBuilder var lead: Lead
  @ViewBuilder var trail: Trail

  var body: some View {
    HStack(spacing: 11) {
      lead.foregroundStyle(Palette.iconInk).frame(width: 20)
      if shimmer {
        ShimmerText(text: title.font(Typography.body)).lineLimit(1)
      } else {
        title
          .font(Typography.body.weight(on ? .medium : .regular))
          .foregroundStyle(tint ?? Palette.ink)
          .lineLimit(1)
      }
      Spacer(minLength: 12)
      trail.font(Typography.scaled(14.5, relativeTo: .subheadline)).foregroundStyle(Palette.ink3)
      if on {
        Image(icon: .check).font(Typography.icon(16, .semibold)).foregroundStyle(Palette.control)
      }
    }
    .opacity(dim ? 0.4 : 1)
    .padding(.horizontal, 12)
    .frame(minHeight: 42)
    .background(on ? Palette.hover : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(on ? .isSelected : [])
  }
}

extension MenuRow where Trail == EmptyView {
  init(title: Text, on: Bool = false, dim: Bool = false, tint: Color? = nil, @ViewBuilder lead: () -> Lead) {
    self.init(title: title, on: on, dim: dim, tint: tint, lead: lead) { EmptyView() }
  }
}

/// A menu row's icon, in the icon gray.
struct MenuIcon: View {
  let icon: ImageResource
  init(_ icon: ImageResource) { self.icon = icon }

  var body: some View {
    Image(icon: icon).font(Typography.icon(18)).foregroundStyle(Palette.iconInk)
  }
}

/// A `MenuCard` row that does something: the row with a pressed ground, dimmed while disabled.
struct MenuButton<Lead: View, Trail: View>: View {
  let title: Text
  var on = false
  var tint: Color?
  let action: () -> Void
  @ViewBuilder var lead: Lead
  @ViewBuilder var trail: Trail

  var body: some View {
    Button(action: action) {
      MenuRow(title: title, on: on, tint: tint) {
        lead
      } trail: {
        trail
      }
    }
    .buttonStyle(MenuCardRowStyle())
  }
}

extension MenuButton where Trail == EmptyView {
  init(title: Text, on: Bool = false, tint: Color? = nil, action: @escaping () -> Void, @ViewBuilder lead: () -> Lead) {
    self.init(title: title, on: on, tint: tint, action: action, lead: lead) { EmptyView() }
  }
}

/// A menu level's first row, which goes back to the level before.
struct MenuBack: View {
  let title: Text
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 11) {
        Image(icon: .back)
          .font(Typography.icon(16))
          .foregroundStyle(Palette.iconInk)
          .frame(width: Typography.iconSpace(20))
        title.font(Typography.body.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(1)
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 12)
      .frame(minHeight: 42)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text("Back"))
  }
}

/// A quiet line at the foot of a `MenuCard`.
struct MenuFoot: View {
  let text: Text

  var body: some View {
    text
      .font(Typography.pill)
      .foregroundStyle(Palette.ink3)
      .lineLimit(1)
      .truncationMode(.middle)
      .padding(.horizontal, 12)
      .padding(.top, 3)
      .padding(.bottom, 5)
  }
}

/// The hairline between two groups of a `MenuCard`, edge to edge.
struct MenuRule: View {
  var body: some View {
    Rectangle().fill(Palette.line).frame(height: 0.5).padding(.vertical, 6).padding(.horizontal, 12)
  }
}

/// A group's gray title in a `MenuCard` (`.mhead`).
struct MenuHead: View {
  let text: Text

  var body: some View {
    text
      .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
      .foregroundStyle(Palette.ink3)
      .lineLimit(1)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 12)
      .padding(.top, 8)
      .padding(.bottom, 4)
      .accessibilityAddTraits(.isHeader)
  }
}
