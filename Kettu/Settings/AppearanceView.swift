import KettuKit
import SwiftUI
import WidgetKit

/// Appearance on this device: light or dark, the theme as a strip of cards with what it lets you
/// adjust, the text size and the app's icon.
struct AppearanceView: View {
  @Environment(AppModel.self) private var app
  @AppStorage(TextSizeChoice.key) private var textSize = TextSizeChoice.followsIOS
  @AppStorage(TextSizeChoice.replyKey) private var replyTextSize = TextSizeChoice.followsInterface
  @AppStorage(TextSizeChoice.codeKey) private var codeTextSize = TextSizeChoice.followsInterface
  @AppStorage(TerminalTextSize.key) private var terminalTextSize = TerminalTextSize.regular
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @AppStorage("appearance") private var appearance = Appearance.system
  @State private var icon = AppIconChoice.current
  @State private var themes = ThemeStore.shared
  @State private var adjusting: InstalledTheme?

  private var targetHost: HostModel? { themes.targetHost(in: app) }

  var body: some View {
    Form {
      if let broken = themes.brokenActiveTheme {
        brokenThemeSection(broken)
      }
      mode
      strip
      if let active = themes.activeInstalledTheme, !active.theme.mobileVisibleOptions.isEmpty {
        Section {
          SetAction {
            adjusting = active
          } row: {
            SetRow(
              Text("Adjust this theme"), note: Text(verbatim: adjustable(active)), lead: .icon(.sliders)
            ) {}
          }
        }
      }
      Section {
        SetMenu(Text("Interface size"), value: sizeName) { sizes }
        SetMenu(Text("Reply size"), value: roleSizeName(replyTextSize)) {
          roleSizes(selected: replyTextSize) { next in
            TextSizeChoice.applyReply(next)
            replyTextSize = next
          }
        }
        SetMenu(Text("Code size"), value: roleSizeName(codeTextSize)) {
          roleSizes(selected: codeTextSize) { next in
            TextSizeChoice.applyCode(next)
            codeTextSize = next
          }
        }
        SetMenu(Text("Terminal size"), value: Text(terminalDisplaySize, format: .number)) { terminalSizes }
        textPreview
      } header: {
        Text("Text")
      }
      Section {
        SetLink(.you(.appIcon)) {
          SetRow(
            Text(verbatim: icon.name), note: Text("\(AppIconChoice.allCases.count - 1) more to pick from"),
            lead: .picture(
              AnyView(
                icon.preview.resizable().frame(width: 40, height: 40)
                  .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                  .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                      .strokeBorder(Color(light: 0x000000, 0, dark: 0xFFFFFF, 0.16), lineWidth: 0.5))))
          ) {}
        }
      } header: {
        Text("App icon")
      }
      Section {
        SetRow(Text("Reduce motion"), value: reduceMotion ? Text("On · follows iOS") : Text("Follows iOS"))
      }
      tokenUnit
    }
    .formPage(Text("Appearance"), subtitle: Text("On this \(UIDevice.current.model)"))
    .onAppear { icon = AppIconChoice.current }
    .task(id: targetHost?.id) {
      await themes.refresh(from: targetHost)
    }
    .drawer(item: $adjusting) { ThemeAdjustDrawer(installed: $0, host: targetHost) }
  }

  // MARK: Sections

  private var tokenUnit: some View {
    Section {
      Segmented(
        selection: Binding {
          TokenUnitStore.shared.unit
        } set: { next in
          TokenUnitStore.shared.unit = next
          WidgetCenter.shared.reloadTimelines(ofKind: "usage")
        }, options: TokenUnit.allCases, large: true
      ) { unit in
        switch unit {
        case .locale: Text("Follow language")
        case .kmb: Text(verbatim: "K / M / B")
        }
      }
      .accessibilityLabel(Text("Token unit"))
      .formBareRow()
    } header: {
      Text("Token unit")
    } footer: {
      FormFootnoteMark { Text("How large token counts are shortened.") }
    }
  }

  private func brokenThemeSection(_ broken: BrokenThemeNotice) -> some View {
    Section {
      Banner(tone: .warn, icon: .alertCircle) {
        VStack(alignment: .leading, spacing: 0) {
          Text("Couldn't load \"\(broken.name)\"").fontWeight(.semibold)
          Text("Using the built-in Tutti theme instead. \(broken.reason)")
          Button("Use Tutti") {
            themes.select(id: KettuThemeConstants.builtinId, crossFade: true)
          }
          .buttonStyle(.secondary(.small))
          .padding(.top, 10)
        }
      }
      .formBareRow()
    }
    .kettuProtectedSurface()
  }

  /// Light, dark or the system's. A theme with one mode holds it there and says so.
  private var mode: some View {
    let pinned = themes.pinnedMode
    let shown: Appearance = pinned == .light ? .light : pinned == .dark ? .dark : appearance
    return Section {
      Segmented(
        selection: Binding {
          shown
        } set: { next in
          guard pinned == nil, next != appearance else { return }
          WindowCrossFade.run { appearance = next }
        }, options: Appearance.allCases, large: true
      ) { Text(verbatim: $0.name) }
      .disabled(pinned != nil)
      .opacity(pinned == nil ? 1 : 0.5)
      .formBareRow()
    } footer: {
      if let pinned {
        let name = pinned == .dark ? String(localized: "Dark") : String(localized: "Light")
        FormFootnoteMark {
          Text(
            "Pinned to \(name) by \(themes.activeThemeName). Your \(appearance.name) choice returns when you switch to a theme with both modes."
          )
        }
      }
    }
  }

  private var strip: some View {
    Section {
      ScrollViewReader { proxy in
        ScrollView(.horizontal) {
          HStack(alignment: .top, spacing: 10) {
            card(nil)
            ForEach(themes.installed) { card($0) }
            more
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 4)
        }
        .scrollIndicators(.hidden)
        .onAppear { proxy.scrollTo(themes.activeInstalledTheme?.id ?? KettuThemeConstants.builtinId, anchor: .center) }
      }
      .padding(.horizontal, -16)
      .formBareRow()
    }
  }

  private func card(_ theme: InstalledTheme?) -> some View {
    let on = themes.activeInstalledTheme?.id == theme?.id
    let dark = (themes.pinnedMode == nil ? colorScheme : appearance.colorScheme ?? colorScheme) == .dark
    return Button {
      themes.select(id: theme?.id ?? KettuThemeConstants.builtinId, host: targetHost)
    } label: {
      ThemeStripCard(
        name: theme.map { Text(verbatim: $0.theme.name) } ?? Text(verbatim: "Tutti"),
        colors: .from(
          installed: theme, optionValues: theme.map { themes.optionValues(for: $0.id) }, dark: dark),
        accent: theme == nil ? Palette.control : nil, on: on)
    }
    .buttonStyle(.plain)
    .id(theme?.id ?? KettuThemeConstants.builtinId)
    .accessibilityAddTraits(on ? .isSelected : [])
  }

  /// The Marketplace's themes: where more come from, and where one is updated or removed.
  @ViewBuilder private var more: some View {
    let label = VStack(spacing: 9) {
      let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
      Image(icon: .marketplace).font(Typography.icon(24)).foregroundStyle(Palette.ink2)
        .frame(width: 112, height: 146)
        .background { Color.clear.raised(.card, in: shape) }
      Text("More").font(Typography.scaled(14, .medium, relativeTo: .subheadline)).foregroundStyle(Palette.ink)
    }
    if let host = targetHost ?? app.hosts.first {
      NavigationLink(value: AppRoute.marketplace(hostId: host.id, tab: .installedThemes)) { label }
        .buttonStyle(.plain)
        .accessibilityLabel("More themes")
    } else {
      NavigationLink {
        StandaloneInstalledThemesPage()
      } label: {
        label
      }
      .buttonStyle(.plain)
      .accessibilityLabel("More themes")
    }
  }

  /// "Accent, Contrast, Background": what the theme lets you change.
  private func adjustable(_ installed: InstalledTheme) -> String {
    let names = installed.theme.mobileVisibleOptions.map { $0.label.resolved(locale: WorkflowLocale.code) }
    return ((names.first.map { [$0] } ?? []) + names.dropFirst().map { $0.lowercased() })
      .formatted(.list(type: .and, width: .narrow))
  }

  private var sizeName: Text {
    TextSizeChoice.sizes.indices.contains(textSize)
      ? Text(TextSizeChoice.size(textSize).name) : Text("Follow iOS")
  }

  private var sizes: [PopItem] {
    let own = TextSizeChoice.sizes.indices.contains(textSize)
    return [
      .row(String(localized: "Follow iOS"), icon: .phone, on: !own) { textSize = TextSizeChoice.followsIOS },
      .line,
    ]
      + TextSizeChoice.sizes.indices.map { index in
        .row(String(localized: TextSizeChoice.size(index).name), icon: .font, on: textSize == index) {
          textSize = index
        }
      }
  }

  private func roleSizeName(_ stored: Int) -> Text {
    TextSizeChoice.sizes.indices.contains(stored)
      ? Text(TextSizeChoice.size(stored).name) : Text("Follow interface")
  }

  private func roleSizes(selected: Int, pick: @escaping (Int) -> Void) -> [PopItem] {
    let own = TextSizeChoice.sizes.indices.contains(selected)
    return [
      .row(String(localized: "Follow interface"), icon: .phone, on: !own) { pick(TextSizeChoice.followsInterface) },
      .line,
    ]
      + TextSizeChoice.sizes.indices.map { index in
        .row(String(localized: TextSizeChoice.size(index).name), icon: .font, on: selected == index) {
          pick(index)
        }
      }
  }

  private var terminalDisplaySize: Int {
    TerminalTextSize.all.contains(terminalTextSize) ? terminalTextSize : TerminalTextSize.regular
  }

  private var terminalSizes: [PopItem] {
    TerminalTextSize.all.map { size in
      .row(size.formatted(), icon: .terminal, on: size == terminalDisplaySize) { terminalTextSize = size }
    }
  }

  private var textPreview: some View {
    let _ = dynamicTypeSize
    let _ = textSize
    let replyFont = ReplyType.font(sizeChoice: replyTextSize)
    let codeFont = Typography.codeMono(
      12.5, relativeTo: .footnote, traits: TextSizeChoice.effectiveTraits(codeTextSize))
    let traits = UITraitCollection(userInterfaceStyle: colorScheme == .dark ? .dark : .light)
    let proseMarkdown = String(localized: "Updated `formatDate()` to keep the time zone.")
    let proseSource =
      (try? AttributedString(
        markdown: proseMarkdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
      ?? AttributedString(proseMarkdown)
    let previewText = ReplyAttributes(
      font: replyFont,
      color: UIColor(Palette.prose),
      pr: nil,
      traits: traits,
      baseSize: 16,
      baseStyle: .callout,
      codeChoice: codeTextSize
    ).make(proseSource)
    let codeShape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    return VStack(alignment: .leading, spacing: 10) {
      SelectableReplyText(text: previewText, onReply: nil)
        .allowsHitTesting(false)
      ScrollView(.horizontal, showsIndicators: false) {
        Text(verbatim: "func formatDate(_ d: Date) -> String {\n  d.formatted(.iso8601)\n}")
          .font(codeFont)
          .foregroundStyle(Palette.ink)
          .lineSpacing(3)
          .fixedSize()
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 9)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Palette.codeBlock, in: codeShape)
      .overlay(codeShape.strokeBorder(Palette.codeBlockRing, lineWidth: 0.5))
      .allowsHitTesting(false)
    }
    .padding(.vertical, 6)
    .accessibilityElement(children: .combine)
  }
}

/// A theme as a small conversation in its colors (`.thm`), ringed when it is the one in use.
private struct ThemeStripCard: View {
  let name: Text
  let colors: ThemePreviewColors
  var accent: Color?
  let on: Bool

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
    VStack(spacing: 9) {
      VStack(alignment: .leading, spacing: 0) {
        Capsule().fill(colors.ink).frame(width: 44, height: 8)
        Capsule().fill(colors.line).frame(width: 80, height: 5).padding(.top, 10)
        Capsule().fill(colors.line).frame(width: 66, height: 5).padding(.top, 7)
        Capsule().fill(colors.subtle).frame(width: 58, height: 22).frame(maxWidth: .infinity, alignment: .trailing)
          .padding(.top, 15)
        Spacer(minLength: 0)
        Capsule().fill(colors.subtle).frame(height: 26)
          .overlay(alignment: .trailing) {
            Circle().fill(accent ?? colors.accent).frame(width: 18, height: 18).padding(4)
          }
          .padding(.horizontal, -2)
      }
      .padding(EdgeInsets(top: 16, leading: 14, bottom: 10, trailing: 14))
      .frame(width: 112, height: 146)
      .background(colors.bg, in: shape)
      .overlay(shape.strokeBorder(Palette.lineStrong, lineWidth: 0.5))
      .overlay {
        if on { shape.inset(by: -3).stroke(Palette.control, lineWidth: 2) }
      }
      name
        .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
        .frame(width: 112)
    }
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }
}

/// What a theme lets you adjust, over the page so each change shows behind it.
private struct ThemeAdjustDrawer: View {
  let installed: InstalledTheme
  let host: HostModel?
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.putAway) private var putAway
  @State private var themes = ThemeStore.shared

  private var values: [String: KettuThemeOptionValue] { themes.resolvedOptionValues(for: installed) }

  var body: some View {
    let values = values
    VStack(spacing: 0) {
      DrawerBar(title: Text("Adjust \(installed.theme.name)")) {
        if themes.hasCustomOptions(for: installed) {
          Button("Reset") { themes.resetOptions(for: installed, host: host) }
            .buttonStyle(.secondary(.small))
        }
      }
      ScrollView {
        VStack(spacing: 0) {
          SetFieldCard {
            ForEach(installed.theme.mobileVisibleOptions) { option in row(option, values) }
          }
          if installed.theme.hasDesktopOnlyOptions {
            SetNote(Text("A few more options work on a computer only."))
          }
        }
        .padding(.bottom, 12)
      }
      .scrollBounceBehavior(.basedOnSize)
      Button("Done", action: putAway)
        .buttonStyle(.primary(.large, fill: true))
        .padding(EdgeInsets(top: 4, leading: 16, bottom: 12, trailing: 16))
    }
    .drawerHeight(.half(420, tall: 640))
  }

  private func words(_ text: KettuThemeLocalizedText) -> Text {
    Text(verbatim: text.resolved(locale: WorkflowLocale.code))
  }

  private func set(_ value: KettuThemeOptionValue, _ id: String) {
    themes.setOptionValue(value, optionId: id, for: installed, host: host)
  }

  @ViewBuilder private func row(_ option: KettuThemeOption, _ values: [String: KettuThemeOptionValue]) -> some View {
    switch option {
    case .choice(let choice):
      let picked = values[choice.id]?.stringValue ?? choice.defaultValue
      if choice.choices.count <= 6, choice.choices.allSatisfy({ $0.swatch != nil }) {
        swatches(choice, picked)
      } else {
        SetMenu(
          words(choice.label),
          value: choice.choices.first { $0.value == picked }.map { words($0.label) } ?? Text(verbatim: picked)
        ) {
          choice.choices.map { item in
            .row(
              item.label.resolved(locale: WorkflowLocale.code),
              art: Circle().fill(color(item.swatch) ?? Palette.subtle).frame(width: 14, height: 14),
              on: item.value == picked
            ) { set(.string(item.value), choice.id) }
          }
        }
        .buttonStyle(.plain)
      }
    case .toggle(let toggle):
      SetSwitch(
        words(toggle.label), note: toggle.description.map(words),
        on: Binding {
          values[toggle.id]?.boolValue ?? toggle.defaultValue
        } set: {
          set(.bool($0), toggle.id)
        })
    case .range(let range):
      let value = min(range.max, max(range.min, values[range.id]?.numberValue ?? range.defaultValue))
      HStack(spacing: 16) {
        words(range.label).font(Typography.body).foregroundStyle(Palette.ink)
          .frame(maxWidth: .infinity, alignment: .leading)
        slider(range, value).tint(Palette.control).frame(maxWidth: 170)
      }
      .accessibilityElement(children: .contain)
    }
  }

  @ViewBuilder private func slider(_ range: KettuThemeRangeOption, _ value: Double) -> some View {
    let binding = Binding {
      value
    } set: { (next: Double) in
      set(.number(next), range.id)
    }
    if let step = range.step, step > 0 {
      Slider(value: binding, in: range.min...range.max, step: step) { words(range.label) }
    } else {
      Slider(value: binding, in: range.min...range.max) { words(range.label) }
    }
  }

  private func swatches(_ choice: KettuThemeChoiceOption, _ picked: String) -> some View {
    HStack(spacing: 8) {
      words(choice.label).font(Typography.body).foregroundStyle(Palette.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
      ForEach(choice.choices) { item in
        let on = item.value == picked
        Button {
          set(.string(item.value), choice.id)
        } label: {
          Circle().fill(color(item.swatch) ?? Palette.subtle)
            .overlay(Circle().strokeBorder(Palette.line, lineWidth: 0.5))
            .frame(width: 28, height: 28)
            .overlay { if on { Circle().inset(by: -3).stroke(Palette.control, lineWidth: 2) } }
            .frame(width: 32, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(words(item.label))
        .accessibilityAddTraits(on ? .isSelected : [])
      }
    }
  }

  private func color(_ swatch: KettuThemeOptionSwatch?) -> Color? {
    let mode = installed.theme.pinnedMode ?? (colorScheme == .dark ? .dark : .light)
    return swatch?.rgba(for: mode).map { Color(red: $0.r, green: $0.g, blue: $0.b, opacity: $0.a) }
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

/// The text size Kettu draws at: iOS's own until one of the seven standard sizes is picked on
/// Appearance, then that size on every window, set as a trait override so UIKit and SwiftUI type
/// both follow it.
@MainActor
enum TextSizeChoice {
  static let key = "textSize"
  static let replyKey = "replyTextSize"
  static let codeKey = "codeTextSize"
  /// Stored when no size is picked.
  static let followsIOS = -1
  static let followsInterface = -1
  static let sizes: [UIContentSizeCategory] = [
    .extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge, .extraExtraExtraLarge,
  ]

  static func traits(_ stored: Int) -> UITraitCollection? {
    sizes.indices.contains(stored) ? UITraitCollection(preferredContentSizeCategory: sizes[stored]) : nil
  }

  /// Effective traits for a reply or code choice, falling back to the interface size.
  static func effectiveTraits(_ stored: Int) -> UITraitCollection? {
    traits(stored) ?? Typography.sizeTraits
  }

  /// One of the seven sizes, by its place.
  static func size(_ index: Int) -> DynamicTypeSize { DynamicTypeSize(sizes[index]) ?? .large }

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

  static func applyReply(_ stored: Int) {
    Typography.replySizeTraits = traits(stored)
  }

  static func applyCode(_ stored: Int) {
    Typography.codeSizeTraits = traits(stored)
  }
}

extension DynamicTypeSize {
  /// The size's name as iOS Settings says it.
  var name: LocalizedStringResource {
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
