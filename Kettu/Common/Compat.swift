import KettuKit
import SwiftUI

/// 液态玻璃在 iOS 18 上的回退外观材质分类。
enum GlassFallback {
  /// 常规页面上的悬浮按钮、胶囊与菜单卡片：半透明磨砂叠加微浮起提亮、细边框与轻阴影。
  case surface
  /// 底部输入托盘、回答区与操作栏：贴合桌面托盘质感的磨砂微灰底色，衬托内部白卡或大按钮。
  case tray
  /// 深色全屏覆盖层（相机扫码、媒体大图、深色终端底栏）：暗色磨砂与细白高光描边。
  case darkOverlay
}

extension View {
  /// iOS 26+ 使用原生液态玻璃，iOS 18 回退到贴合 Kettu 设计语言的磨砂浮起表面。
  @ViewBuilder
  func kettuGlass<S: InsettableShape>(
    in shape: S,
    interactive: Bool = false,
    tint: Color? = nil,
    fallback: GlassFallback = .surface
  ) -> some View {
    if #available(iOS 26.0, *) {
      let base: Glass = tint.map { Glass.regular.tint($0) } ?? .regular
      glassEffect(interactive ? base.interactive() : base, in: shape)
    } else {
      background {
        GlassFallbackBackdrop(shape: shape, tint: tint, fallback: fallback)
      }
      .contentShape(shape)
    }
  }

  /// 兼容导航栏标题与文本副标题：iOS 26+ 使用原生 `navigationSubtitle`，iOS 18 回退为双行居中标题栏。
  @ViewBuilder
  func kettuNavigationTitle(_ title: Text, subtitle: Text?) -> some View {
    if #available(iOS 26.0, *) {
      if let subtitle {
        navigationTitle(title)
          .navigationSubtitle(subtitle)
      } else {
        navigationTitle(title)
      }
    } else {
      navigationTitle(title)
        .toolbar {
          if let subtitle {
            ToolbarItem(placement: .principal) {
              NavTitleStack(title: title) {
                subtitle
                  .font(Typography.scaled(12.5, relativeTo: .caption))
                  .foregroundStyle(Palette.ink3)
                  .lineLimit(1)
                  .truncationMode(.middle)
              }
            }
          }
        }
    }
  }

  /// 兼容导航栏标题与字符串副标题，空字符串时仅展示单行主标题。
  @ViewBuilder
  func kettuNavigationTitle(_ title: Text, subtitle: String?) -> some View {
    let trimmed = subtitle?.isEmpty == false ? subtitle : nil
    kettuNavigationTitle(title, subtitle: trimmed.map { Text(verbatim: $0) })
  }

  /// 兼容导航栏标题与自定义副标题视图：iOS 26+ 放入 `.subtitle` 槽位，iOS 18 合并进 `.principal` 双行展示。
  @ViewBuilder
  func kettuNavigationTitle<Subtitle: View>(
    _ title: Text,
    @ViewBuilder subtitle: @escaping () -> Subtitle
  ) -> some View {
    if #available(iOS 26.0, *) {
      navigationTitle(title)
        .toolbar {
          ToolbarItem(placement: .subtitle) {
            subtitle()
          }
        }
    } else {
      navigationTitle(title)
        .toolbar {
          ToolbarItem(placement: .principal) {
            NavTitleStack(title: title, subtitle: subtitle)
          }
        }
    }
  }

  /// 兼容 iOS 26 顶部硬边缘滚动过渡效果；iOS 18 导航栏滚动时系统默认自动磨砂遮挡，直接透传即可。
  @ViewBuilder
  func kettuScrollEdgeHardTop() -> some View {
    if #available(iOS 26.0, *) {
      scrollEdgeEffectStyle(.hard, for: .top)
    } else {
      self
    }
  }

  /// 兼容 iOS 26 `safeAreaBar`：顶部在 iOS 26+ 使用原生 `safeAreaBar`、iOS 18 回退为无间距
  /// `safeAreaInset`；底部统一走 `kettuAnchoredBottomBar`，绕开 iOS 26/27 原生
  /// `.safeAreaBar(edge: .bottom)` 在带键盘页面退场或弹窗关闭后残留键盘偏移而悬停中屏的缺陷。
  @ViewBuilder
  func kettuSafeAreaBar<Content: View>(
    edge: VerticalEdge = .top,
    @ViewBuilder content: @escaping () -> Content
  ) -> some View {
    switch edge {
    case .top:
      if #available(iOS 26.0, *) {
        safeAreaBar(edge: .top, content: content)
      } else {
        safeAreaInset(edge: .top, spacing: 0, content: content)
      }
    case .bottom:
      kettuAnchoredBottomBar(content: content)
    }
  }

  /// Anchors a bottom action or selection bar via `.overlay` instead of SwiftUI's
  /// `.safeAreaBar(edge: .bottom)`, which can retain a stale keyboard inset on iOS 26/27 after
  /// returning from a pushed keyboard screen or dismissing a text-field alert or sheet.
  ///
  /// Measures the rendered bar height (resetting to `0` when conditionally hidden) to reserve
  /// scroll-content bottom clearance, and opts out of keyboard bottom safe-area avoidance.
  /// Pass `ignoresKeyboardOnContent: false` on `.searchable` lists so filtered results can still
  /// scroll above the search keyboard while keeping the bottom bar pinned behind the keyboard.
  func kettuAnchoredBottomBar<Content: View>(
    extraBottomMargin: CGFloat = 0,
    ignoresKeyboardOnContent: Bool = true,
    @ViewBuilder content: @escaping () -> Content
  ) -> some View {
    modifier(
      AnchoredBottomBarModifier(
        extraBottomMargin: extraBottomMargin,
        ignoresKeyboardOnContent: ignoresKeyboardOnContent,
        bar: content
      )
    )
  }

  /// 兼容 iOS 26 向下滚动收起底栏；iOS 18 不支持该行为，保持原样。
  @ViewBuilder
  func kettuTabBarMinimizeOnScrollDown() -> some View {
    if #available(iOS 26.0, *) {
      tabBarMinimizeBehavior(.onScrollDown)
    } else {
      self
    }
  }

  /// Reports changes to the system vertical bar edge (`toolbarVerticalEdge`) on iOS 27.1+ outer
  /// displays at this view's position in the navigation hierarchy, while remaining
  /// source-compatible with Xcode 26 / Swift 6.3 and Xcode 27.0 / Swift 6.4.0 toolchains.
  func kettuOnVerticalBarEdgeChange(_ action: @escaping (SessionVerticalBarEdge?) -> Void) -> some View {
    modifier(KettuVerticalBarEdgeObserver(action: action))
  }

  /// Opts full-screen custom-chrome surfaces (such as media viewers and the QR scanner) out of
  /// iOS 27.1+'s side vertical bar on compact outer displays so horizontal controls remain intact.
  @ViewBuilder
  func kettuVerticalBarDisabled() -> some View {
    #if compiler(>=6.4.1)
      if #available(iOS 27.1, *) {
        toolbarVerticalBehavior(.disabled)
      } else {
        self
      }
    #else
      self
    #endif
  }
}

private struct KettuVerticalBarEdgeObserver: ViewModifier {
  let action: (SessionVerticalBarEdge?) -> Void

  #if compiler(>=6.4.1)
    @ViewBuilder
    func body(content: Content) -> some View {
      if #available(iOS 27.1, *) {
        content.modifier(IOS27VerticalBarEdgeObserver(action: action))
      } else {
        content
      }
    }
  #else
    func body(content: Content) -> some View {
      content
    }
  #endif
}

#if compiler(>=6.4.1)
  @available(iOS 27.1, *)
  private struct IOS27VerticalBarEdgeObserver: ViewModifier {
    @Environment(\.toolbarVerticalEdge) private var toolbarVerticalEdge
    let action: (SessionVerticalBarEdge?) -> Void

    func body(content: Content) -> some View {
      let edge: SessionVerticalBarEdge? =
        switch toolbarVerticalEdge {
        case .leading: .leading
        case .trailing: .trailing
        case nil: nil
        }
      content
        .onChange(of: edge, initial: true) { _, next in
          action(next)
        }
    }
  }
#endif

extension ToolbarContent {
  /// 兼容 iOS 26 隐藏工具栏共享玻璃底板；iOS 18 无共享玻璃底板，直接透传。
  @ToolbarContentBuilder
  func kettuSharedBackgroundHidden() -> some ToolbarContent {
    if #available(iOS 26.0, *) {
      sharedBackgroundVisibility(.hidden)
    } else {
      self
    }
  }
}

/// 兼容 iOS 26 `ToolbarSpacer(.fixed, ...)`；iOS 18 下由系统自带按钮间距处理。
struct KettuToolbarSpacer: ToolbarContent {
  var placement: ToolbarItemPlacement = .topBarTrailing

  var body: some ToolbarContent {
    if #available(iOS 26.0, *) {
      ToolbarSpacer(.fixed, placement: placement)
    }
  }
}

extension EnvironmentValues {
  /// Measured height of an enclosing `kettuAnchoredBottomBar`, propagated to custom scroll
  /// containers (such as `DeskFormStyle`) that declare their own bottom `.contentMargins`.
  @Entry var kettuAnchoredBottomBarHeight: CGFloat = 0
}

/// Anchors a bottom chrome bar via overlay, measuring its live height (including `0` when hidden)
/// to reserve bottom scroll-content clearance without relying on `.safeAreaBar(edge: .bottom)`.
private struct AnchoredBottomBarModifier<Bar: View>: ViewModifier {
  let extraBottomMargin: CGFloat
  let ignoresKeyboardOnContent: Bool
  @ViewBuilder let bar: () -> Bar

  @State private var barHeight: CGFloat = 0

  private var resolvedBottomMargin: CGFloat? {
    let total = barHeight + extraBottomMargin
    return total > 0 ? total : nil
  }

  func body(content: Content) -> some View {
    if ignoresKeyboardOnContent {
      content
        .environment(\.kettuAnchoredBottomBarHeight, barHeight)
        .contentMargins(.bottom, resolvedBottomMargin, for: .scrollContent)
        .overlay(alignment: .bottom) {
          measuredBar
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
    } else {
      content
        .environment(\.kettuAnchoredBottomBarHeight, barHeight)
        .contentMargins(.bottom, resolvedBottomMargin, for: .scrollContent)
        .overlay {
          VStack(spacing: 0) {
            Spacer(minLength: 0)
            measuredBar
          }
          .ignoresSafeArea(.keyboard, edges: .bottom)
        }
    }
  }

  private var measuredBar: some View {
    VStack(spacing: 0) {
      bar()
    }
    .onGeometryChange(for: CGFloat.self) { proxy in
      GeometrySafety.nonNegativeFinite(proxy.size.height)
    } action: { height in
      let measured = ceil(height)
      if abs(barHeight - measured) > 0.5 {
        barHeight = measured
      }
    }
  }
}

/// iOS 18 双行导航栏居中标题容器。
private struct NavTitleStack<Subtitle: View>: View {
  let title: Text
  @ViewBuilder let subtitle: () -> Subtitle

  var body: some View {
    VStack(spacing: 1) {
      title
        .font(Typography.navTitle)
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
        .truncationMode(.middle)
      subtitle()
    }
    .accessibilityElement(children: .combine)
  }
}

/// iOS 18 液态玻璃回退背景，将材质、边框与阴影绘制在形状层而非内容层，避免文字投影与重绘开销。
private struct GlassFallbackBackdrop<S: InsettableShape>: View {
  let shape: S
  let tint: Color?
  let fallback: GlassFallback
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let dark = scheme == .dark
    ZStack {
      switch fallback {
      case .surface:
        shape.fill(.regularMaterial)
        shape.fill(dark ? Color.white.opacity(0.06) : Color.white.opacity(0.62))
      case .tray:
        shape.fill(.regularMaterial)
        shape.fill(Palette.tray.opacity(dark ? 0.72 : 0.78))
      case .darkOverlay:
        shape.fill(.ultraThinMaterial)
        shape.fill(Color.black.opacity(0.28))
      }
      if let tint {
        shape.fill(tint)
      }
    }
    .shadow(color: shadowColor(dark), radius: shadowRadius, y: shadowY)
    .overlay(shape.strokeBorder(borderColor(dark), lineWidth: 0.5))
  }

  private func borderColor(_ dark: Bool) -> Color {
    switch fallback {
    case .surface:
      dark ? .white.opacity(0.15) : .black.opacity(0.08)
    case .tray:
      Palette.line
    case .darkOverlay:
      .white.opacity(0.20)
    }
  }

  private func shadowColor(_ dark: Bool) -> Color {
    switch fallback {
    case .surface:
      .black.opacity(dark ? 0.42 : 0.08)
    case .tray:
      .black.opacity(dark ? 0.46 : 0.09)
    case .darkOverlay:
      .black.opacity(0.35)
    }
  }

  private var shadowRadius: CGFloat {
    switch fallback {
    case .surface, .darkOverlay: 8
    case .tray: 10
    }
  }

  private var shadowY: CGFloat {
    switch fallback {
    case .surface, .darkOverlay: 3
    case .tray: 4
    }
  }
}
