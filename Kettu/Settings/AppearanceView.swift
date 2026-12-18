import KettuKit
import SwiftUI

/// Appearance: chosen theme entry linking to Marketplace > Installed > Themes, color mode as three
/// small phones (with single-mode pinning when active), the text size Kettu follows with a sample
/// reply in it, then motion, the app icon and the language.
struct AppearanceView: View {
  @Environment(AppModel.self) private var app
  @AppStorage(TextSizeChoice.key) private var textSize = TextSizeChoice.followsIOS
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @AppStorage("appearance") private var appearance = Appearance.system
  @State private var icon = AppIconChoice.current
  @State private var themes = ThemeStore.shared

  private var targetHost: HostModel? { themes.targetHost(in: app) }
  private var themesHost: HostModel? { targetHost ?? app.hosts.first }

  private var activeLightColors: ThemePreviewColors {
    if themes.pinnedMode == .dark { return .kettu(dark: false) }
    return ThemePreviewColors.from(installed: themes.activeInstalledTheme, dark: false)
  }

  private var activeDarkColors: ThemePreviewColors {
    if themes.pinnedMode == .light { return .kettu(dark: true) }
    return ThemePreviewColors.from(installed: themes.activeInstalledTheme, dark: true)
  }

  var body: some View {
    Form {
      if let broken = themes.brokenActiveTheme {
        brokenThemeSection(broken)
      }
      themeSection
      colorModeSection
      textSizeSection
      otherSection
    }
    .formPage(Text("Appearance"))
    .onAppear { icon = AppIconChoice.current }
    .task(id: targetHost?.id) {
      await themes.refresh(from: targetHost)
    }
  }

  // MARK: Sections

  private func brokenThemeSection(_ broken: BrokenThemeNotice) -> some View {
    Section {
      VStack(alignment: .leading, spacing: 10) {
        Banner(tone: .warn, icon: .alertCircle) {
          VStack(alignment: .leading, spacing: 2) {
            Text("Couldn't load \"\(broken.name)\"").fontWeight(.medium)
            Text("Using the built-in Kettu theme instead. \(broken.reason)")
          }
        }
        Button("Use Tutti") {
          themes.select(id: KettuThemeConstants.builtinId, crossFade: true)
        }
        .buttonStyle(.secondary(.small))
      }
      .padding(.vertical, 2)
    }
    .kettuProtectedSurface()
  }

  private var themeSection: some View {
    Section {
      if let host = themesHost {
        NavigationLink(value: AppRoute.marketplace(hostId: host.id, tab: .installedThemes)) {
          themeRowContent
        }
      } else {
        NavigationLink {
          StandaloneInstalledThemesPage()
        } label: {
          themeRowContent
        }
      }
    } footer: {
      FormFootnoteMark {
        if let pinned = themes.pinnedMode {
          let modeLabel = pinned == .dark ? String(localized: "Dark") : String(localized: "Light")
          Text(
            "\(themes.activeThemeName) is a \(modeLabel) theme. Browse, switch, or remove themes in Marketplace.")
        } else {
          Text("Browse, switch, or install theme packages in Marketplace. Your choice applies only to this device.")
        }
      }
    }
  }

  private var themeRowContent: some View {
    LabeledContent {
      HStack(spacing: 8) {
        if themes.brokenActiveTheme != nil {
          Pill("Needs attention", tone: .warn)
        } else {
          ThemeRowSwatch(
            light: activeLightColors,
            dark: activeDarkColors,
            pinnedMode: themes.pinnedMode)
        }
        Text(verbatim: themes.activeThemeName)
          .lineLimit(1)
      }
    } label: {
      Label("Theme", image: .appearance)
    }
  }

  private var colorModeSection: some View {
    Section {
      HStack(spacing: 12) {
        ForEach(Appearance.allCases) { mode($0) }
      }
      .formRowInsets(EdgeInsets(top: 14, leading: 14, bottom: 12, trailing: 14))
    } header: {
      HStack {
        Text("Color mode")
        if let pinned = themes.pinnedMode {
          Spacer(minLength: 8)
          Text(verbatim: ThemePresentation.modeBadge(for: pinned)).fontWeight(.regular)
        }
      }
    } footer: {
      if let pinned = themes.pinnedMode {
        let pinnedLabel = pinned == .dark ? String(localized: "Dark") : String(localized: "Light")
        FormFootnoteMark {
          Text(
            "Pinned to \(pinnedLabel) by \(themes.activeThemeName). Your \(appearance.name) choice returns when you switch to a theme with both modes."
          )
        }
      }
    }
  }

  private var textSizeSection: some View {
    Section {
      VStack(spacing: 12) {
        TextSizeSample()
        TextSizeSlider(textSize: $textSize)
      }
      .formRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
    } header: {
      Text("Text size")
      Spacer(minLength: 8)
      if textSize == TextSizeChoice.followsIOS {
        Text("\(Text(TextSizeChoice.iosSize.name)), as in iOS").fontWeight(.regular)
      } else {
        Button("Use iOS size") { textSize = TextSizeChoice.followsIOS }
          .fontWeight(.regular)
          .foregroundStyle(Palette.control)
      }
    } footer: {
      FormFootnoteMark {
        Text("Follows the text size in iOS Settings until you move it. Replies, lists and menus scale together.")
      }
    }
  }

  private var otherSection: some View {
    Section {
      LabeledContent {
        Text(reduceMotion ? "On · follows iOS" : "Follows iOS")
      } label: {
        Label("Reduce motion", image: .activity)
      }
      NavigationLink(value: AppRoute.you(.appIcon)) {
        LabeledContent {
          AppIconValue(choice: icon)
        } label: {
          Label("App icon", image: .apps)
        }
      }
      NavigationLink(value: AppRoute.language) {
        LabeledContent {
          app.language.shownName
        } label: {
          Label("Language", image: .language)
        }
      }
    }
  }

  // MARK: Color Mode Tile

  /// One color mode (`.mode`): a small phone in it, System half light and half dark, ringed when
  /// chosen, its name under it. Single-mode themes pin the active mode and disable the others while
  /// preserving the user's saved choice underneath.
  private func mode(_ choice: Appearance) -> some View {
    let pinned = themes.pinnedMode
    let isPinnedMatch: Bool = {
      guard let pinned else { return false }
      return (pinned == .light && choice == .light) || (pinned == .dark && choice == .dark)
    }()
    let chosen = pinned != nil ? isPinnedMatch : (choice == appearance)
    let isDisabled = pinned != nil && !isPinnedMatch
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    return Button {
      guard pinned == nil, !chosen else { return }
      WindowCrossFade.run { appearance = choice }
    } label: {
      VStack(spacing: 9) {
        ZStack {
          switch choice {
          case .system:
            PhonePreview(colors: activeLightColors)
            PhonePreview(colors: activeDarkColors).clipShape(LowerRightHalf())
          case .light: PhonePreview(colors: activeLightColors)
          case .dark: PhonePreview(colors: activeDarkColors)
          }
        }
        .frame(height: 138)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Palette.lineStrong, lineWidth: 0.5))
        .background {
          if chosen {
            shape.inset(by: -5).fill(Palette.controlTint)
            shape.inset(by: -1.5).fill(Palette.control)
          }
        }
        HStack(spacing: 4) {
          if chosen {
            Image(icon: .check).font(Typography.icon(15, .semibold)).foregroundStyle(Palette.control)
          }
          Text(choice.name)
        }
        .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
        .foregroundStyle(chosen ? Palette.ink : Palette.ink2)
        .frame(height: 20)
      }
      .frame(maxWidth: .infinity)
      .opacity(isDisabled ? 0.42 : 1)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(pinned != nil)
    .accessibilityLabel(choice.name)
    .accessibilityAddTraits(chosen ? .isSelected : [])
  }
}

/// Compact 22x22 theme swatch shown beside the chosen theme name in Settings > Appearance.
private struct ThemeRowSwatch: View {
  let light: ThemePreviewColors
  let dark: ThemePreviewColors
  let pinnedMode: KettuThemeMode?

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
    Group {
      if pinnedMode == .light {
        single(light)
      } else if pinnedMode == .dark {
        single(dark)
      } else {
        ZStack {
          ZStack(alignment: .topLeading) {
            light.bg
            Circle().fill(light.accent).frame(width: 6, height: 6).padding(3.5)
          }
          ZStack(alignment: .bottomTrailing) {
            dark.bg
            Circle().fill(dark.accent).frame(width: 6, height: 6).padding(3.5)
          }
          .clipShape(LowerRightHalf())
        }
      }
    }
    .frame(width: 22, height: 22)
    .clipShape(shape)
    .overlay(shape.strokeBorder(Palette.lineStrong, lineWidth: 0.5))
    .accessibilityHidden(true)
  }

  private func single(_ colors: ThemePreviewColors) -> some View {
    ZStack {
      colors.bg
      Circle().fill(colors.accent).frame(width: 7, height: 7)
    }
  }
}

/// The triangle under the diagonal from the top right to the bottom left, where System's phone is
/// dark.
nonisolated struct LowerRightHalf: Shape {
  func path(in rect: CGRect) -> Path {
    Path { path in
      path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
      path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
      path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
      path.closeSubpath()
    }
  }
}

/// A sketch of Home in one mode and theme palette: the top bar, the greeting, three rows, the tab
/// bar and the new session button.
struct PhonePreview: View {
  let colors: ThemePreviewColors

  var body: some View {
    ZStack(alignment: .bottom) {
      colors.bg
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 4) {
          Circle().fill(colors.ink.opacity(0.8)).frame(width: 11, height: 11)
          Capsule().fill(colors.subtle).frame(width: 34, height: 11)
        }
        GeometryReader { geo in
          RoundedRectangle(cornerRadius: 3).fill(colors.ink).frame(width: geo.size.width * 0.62, height: 6)
        }
        .frame(height: 6)
        .padding(.top, 10)
        .padding(.bottom, 1)
        ForEach(0..<3, id: \.self) { index in
          HStack(spacing: 5) {
            Circle().fill(index == 0 ? colors.accent : colors.subtle).frame(width: 10, height: 10)
            GeometryReader { geo in
              VStack(alignment: .leading, spacing: 4) {
                Capsule().fill(colors.line).frame(height: 4)
                Capsule().fill(colors.subtle).frame(height: 3)
              }
              .frame(width: index == 2 ? geo.size.width * 0.6 : geo.size.width, alignment: .leading)
            }
            .frame(height: 11)
          }
          .padding(.top, 8)
        }
        Spacer(minLength: 0)
      }
      .padding(.vertical, 11)
      .padding(.horizontal, 10)
      HStack(spacing: 9) {
        Capsule().fill(colors.bar).overlay(Capsule().strokeBorder(colors.edge, lineWidth: 0.5)).frame(height: 15)
        Circle().fill(colors.bar).overlay(Circle().strokeBorder(colors.edge, lineWidth: 0.5)).frame(
          width: 15, height: 15)
      }
      .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
      .padding(.horizontal, 10)
      .padding(.bottom, 9)
    }
    .accessibilityHidden(true)
  }
}

/// The seven standard text sizes as steps between a small and a large A (`.slider`); the size is
/// applied when the thumb is let go, since every page is drawn again at it.
private struct TextSizeSlider: View {
  @Binding var textSize: Int
  @State private var dragged: Double?

  var body: some View {
    HStack(spacing: 12) {
      Text(verbatim: "A").font(.system(size: 13)).foregroundStyle(.secondary)
      Slider(
        value: Binding(
          get: { dragged ?? Double(TextSizeChoice.shownIndex(textSize)) },
          set: { dragged = $0 }),
        in: 0...Double(TextSizeChoice.sizes.count - 1), step: 1
      ) { editing in
        guard !editing, let dragged else { return }
        self.dragged = nil
        textSize = Int(dragged.rounded())
      }
      .accessibilityLabel(Text("Text size"))
      Text(verbatim: "A").font(.system(size: 20)).foregroundStyle(.secondary)
    }
    .padding(.horizontal, 4)
  }
}

/// The text size Kettu draws at: iOS's own until one of the seven standard sizes is picked on
/// Appearance, then that size on every window, set as a trait override so UIKit and SwiftUI type
/// both follow it.
@MainActor
enum TextSizeChoice {
  static let key = "textSize"
  /// Stored when no size is picked.
  static let followsIOS = -1
  static let sizes: [UIContentSizeCategory] = [
    .extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge, .extraExtraExtraLarge,
  ]

  static func traits(_ stored: Int) -> UITraitCollection? {
    sizes.indices.contains(stored) ? UITraitCollection(preferredContentSizeCategory: sizes[stored]) : nil
  }

  /// iOS's own size for Kettu, Control Center's per-app size included; a window's override does not
  /// change it.
  static var iosSize: DynamicTypeSize {
    DynamicTypeSize(UIApplication.shared.preferredContentSizeCategory) ?? .large
  }

  /// The step the slider shows: the picked size, or iOS's own with accessibility sizes at the end.
  static func shownIndex(_ stored: Int) -> Int {
    if sizes.indices.contains(stored) { return stored }
    let ios = UIApplication.shared.preferredContentSizeCategory
    if ios.isAccessibilityCategory { return sizes.count - 1 }
    return sizes.firstIndex(of: ios) ?? 3
  }

  /// Sets the stored size on every window scene, or removes the override so iOS's size shows.
  static func apply(_ stored: Int) {
    Typography.sizeTraits = traits(stored)
    for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
      if sizes.indices.contains(stored) {
        scene.traitOverrides.preferredContentSizeCategory = sizes[stored]
      } else if scene.traitOverrides.contains(UITraitPreferredContentSizeCategory.self) {
        scene.traitOverrides.remove(UITraitPreferredContentSizeCategory.self)
      }
    }
  }
}

/// A sent message and a reply at the size Kettu shows them now (`.sample`).
private struct TextSizeSample: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      Text("Add a \(Text(verbatim: "--json").font(.system(.callout, design: .monospaced))) flag to the report.")
        .foregroundStyle(Palette.ink)
        .padding(.vertical, 7)
        .padding(.horizontal, 12)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
        .frame(maxWidth: .infinity, alignment: .trailing)
      MarkdownText(
        markdown: String(localized: "The report command now takes `--json`. It prints the same rows the table shows."),
        selectsText: false)
    }
    .font(Typography.scaled(16, relativeTo: .callout))
    .padding(12)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .accessibilityElement(children: .combine)
  }
}

extension DynamicTypeSize {
  /// The size's name as iOS Settings says it.
  var name: LocalizedStringKey {
    switch self {
    case .xSmall: "Extra small"
    case .small: "Small"
    case .medium: "Medium"
    case .large: "Large"
    case .xLarge: "Extra large"
    case .xxLarge: "Extra extra large"
    case .xxxLarge: "Largest"
    default: "Accessibility size"
    }
  }
}

extension Appearance {
  var name: String {
    switch self {
    case .system: String(localized: "System")
    case .light: String(localized: "Light")
    case .dark: String(localized: "Dark")
    }
  }
}

/// Lays a picture of the window over it, makes the change, then fades the picture out, so a change
/// of the whole look cross-fades instead of jumping. A fade is no motion, so Reduce Motion keeps it.
@MainActor
enum WindowCrossFade {
  static func run(duration: TimeInterval = 0.3, _ change: () -> Void) {
    let window = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap(\.windows)
      .first(where: \.isKeyWindow)
    guard let window, let picture = window.snapshotView(afterScreenUpdates: false) else {
      change()
      return
    }
    picture.isUserInteractionEnabled = false
    window.addSubview(picture)
    change()
    UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) {
      picture.alpha = 0
    } completion: { _ in
      picture.removeFromSuperview()
    }
  }
}
