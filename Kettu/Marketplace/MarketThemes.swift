import KettuKit
import SwiftUI
import UniformTypeIdentifiers

// Marketplace Themes UI: Discover theme cards from `MarketThemeSummary`, theme listing detail
// preview and metadata sections, `Installed > Themes` list with built-in Kettu, Marketplace,
// plugin-provided, and file-installed themes, plus broken-theme recovery banner.

// MARK: Shared Theme Labels & Helpers

enum ThemePresentation {
  static func modeBadge(for mode: KettuThemeMode) -> String {
    switch mode {
    case .light: String(localized: "Light only")
    case .dark: String(localized: "Dark only")
    }
  }

  static func modesDescription(for modes: [KettuThemeMode]) -> String {
    if modes.count == 1, let only = modes.first {
      return modeBadge(for: only)
    }
    return String(localized: "Light and Dark")
  }

  static func partLabel(for part: MarketThemePart) -> String {
    switch part {
    case .colors: String(localized: "Colors")
    case .fonts: String(localized: "Fonts")
    case .shape: String(localized: "Shape")
    case .type: String(localized: "Typography")
    case .density: String(localized: "Density")
    case .components: String(localized: "Components")
    case .background: String(localized: "Background")
    case .icons: String(localized: "Icons")
    case .sounds: String(localized: "Sounds")
    case .code: String(localized: "Code")
    case .css: String(localized: "Custom CSS")
    }
  }

  static func partIcon(for part: MarketThemePart) -> ImageResource {
    switch part {
    case .colors: .paint
    case .fonts, .type: .font
    case .shape, .components: .shapes
    case .density: .sliders
    case .background: .image
    case .icons: .apps
    case .sounds: .volumeUp
    case .code: .code
    case .css: .sourceCode
    }
  }
}

/// Pending name-conflict confirmation returned by `themes.installMarketplace` or `themes.add`.
struct ThemeConflictState: Identifiable, Hashable {
  let id = UUID()
  let token: String
  let name: String
  let installedName: String
}

// MARK: Swatch & Preview Components

/// Compact swatch showing either a verified theme preview image (`data:` URL) or a dual/single
/// mode color preview drawn from `ThemePreviewColors`.
struct ThemeCardSwatch: View {
  let light: ThemePreviewColors
  let dark: ThemePreviewColors
  var pinnedMode: KettuThemeMode? = nil
  var imageDataURL: String? = nil
  var size: CGFloat = 52

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    Group {
      if let image = PluginIcon.image(from: imageDataURL) {
        Image(uiImage: image)
          .resizable()
          .aspectRatio(contentMode: .fill)
          .frame(width: size, height: size)
      } else if pinnedMode == .light {
        singleSwatch(light)
      } else if pinnedMode == .dark {
        singleSwatch(dark)
      } else {
        ZStack {
          singleSwatch(light)
          singleSwatch(dark).clipShape(LowerRightHalf())
        }
      }
    }
    .frame(width: size, height: size)
    .clipShape(shape)
    .overlay(shape.strokeBorder(Palette.lineStrong, lineWidth: 0.5))
    .accessibilityHidden(true)
  }

  private func singleSwatch(_ colors: ThemePreviewColors) -> some View {
    ZStack {
      colors.bg
      VStack(spacing: 4) {
        HStack(spacing: 3) {
          Circle().fill(colors.accent).frame(width: 8, height: 8)
          RoundedRectangle(cornerRadius: 2).fill(colors.ink.opacity(0.65)).frame(height: 4)
        }
        RoundedRectangle(cornerRadius: 4)
          .fill(colors.card)
          .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(colors.line, lineWidth: 0.5))
          .frame(height: 16)
        HStack(spacing: 3) {
          RoundedRectangle(cornerRadius: 2).fill(colors.subtle).frame(height: 6)
          RoundedRectangle(cornerRadius: 2).fill(colors.bar).frame(width: 14, height: 6)
        }
      }
      .padding(6)
    }
  }
}

/// Interactive light/dark preview card for a theme listing or installed theme detail page.
struct ThemeDetailPreviewCard: View {
  let summary: MarketThemeSummary
  let imageDataURL: String?
  var installed: InstalledTheme? = nil
  @Environment(\.colorScheme) private var systemScheme
  @State private var themes = ThemeStore.shared
  @State private var selectedMode: KettuThemeMode = .light
  @State private var initialized = false

  private var modes: [KettuThemeMode] {
    if let installed {
      var list: [KettuThemeMode] = []
      if installed.theme.light != nil { list.append(.light) }
      if installed.theme.dark != nil { list.append(.dark) }
      if !list.isEmpty { return list }
    }
    return summary.modes
  }

  private var pinnedMode: KettuThemeMode? {
    installed?.theme.pinnedMode ?? summary.pinnedMode
  }

  private var activeMode: KettuThemeMode {
    pinnedMode ?? selectedMode
  }

  private var activeColors: ThemePreviewColors {
    if let installed {
      return ThemePreviewColors.from(
        installed: installed,
        optionValues: themes.optionValues(for: installed.id),
        dark: activeMode == .dark)
    }
    return ThemePreviewColors.from(
      colors: summary.previewColors(for: activeMode),
      dark: activeMode == .dark)
  }

  private var shouldUseLivePreview: Bool {
    guard let installed else { return false }
    return !installed.theme.mobileVisibleOptions.isEmpty
  }

  var body: some View {
    VStack(spacing: 12) {
      if modes.count > 1 {
        Segmented(selection: $selectedMode, options: KettuThemeMode.allCases) { mode in
          Text(mode == .dark ? "Dark" : "Light")
        }
      } else if let pinned = pinnedMode {
        HStack(spacing: 6) {
          Image(icon: pinned == .dark ? .moon : .sun).font(Typography.icon(13))
          Text(verbatim: ThemePresentation.modeBadge(for: pinned))
        }
        .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
        .foregroundStyle(Palette.ink2)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Palette.subtle, in: Capsule())
      }

      if !shouldUseLivePreview, let image = PluginIcon.image(from: imageDataURL) {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        Image(uiImage: image)
          .resizable()
          .aspectRatio(contentMode: .fit)
          .frame(maxWidth: .infinity, maxHeight: 220)
          .clipShape(shape)
          .overlay(shape.strokeBorder(Palette.lineStrong, lineWidth: 0.5))
      } else {
        HStack(spacing: 14) {
          let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
          PhonePreview(colors: activeColors)
            .frame(maxWidth: 160, minHeight: 210, maxHeight: 210)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Palette.lineStrong, lineWidth: 0.75))

          VStack(alignment: .leading, spacing: 8) {
            swatchStrip(title: String(localized: "Background"), color: activeColors.bg)
            swatchStrip(title: String(localized: "Surface"), color: activeColors.card)
            swatchStrip(title: String(localized: "Subtle"), color: activeColors.subtle)
            swatchStrip(title: String(localized: "Accent"), color: activeColors.accent)
            swatchStrip(title: String(localized: "Border"), color: activeColors.line)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    }
    .padding(14)
    .kitCard(padding: nil)
    .formBareRow()
    .onAppear {
      if !initialized {
        initialized = true
        selectedMode = pinnedMode ?? (systemScheme == .dark ? .dark : .light)
      }
    }
  }

  private func swatchStrip(title: String, color: Color) -> some View {
    HStack(spacing: 8) {
      RoundedRectangle(cornerRadius: 5, style: .continuous)
        .fill(color)
        .frame(width: 24, height: 24)
        .overlay(
          RoundedRectangle(cornerRadius: 5, style: .continuous)
            .strokeBorder(Palette.lineStrong, lineWidth: 0.5))
      Text(verbatim: title)
        .font(Typography.scaled(13, relativeTo: .footnote))
        .foregroundStyle(Palette.ink2)
        .lineLimit(1)
    }
  }
}

// MARK: Declarative Theme Options Section

/// Renders declarative format 2 theme options (`choice` with swatch dot, `toggle` with Kettu-blue
/// `SoftSwitch`, and `range` with `Slider`) for an installed theme, applying updates immediately.
/// Entirely hidden when the theme declares no mobile-applicable options.
struct ThemeOptionsSection: View {
  let installed: InstalledTheme
  let host: HostModel?

  @Environment(\.colorScheme) private var colorScheme
  @State private var themes = ThemeStore.shared

  private var visibleOptions: [KettuThemeOption] {
    installed.theme.mobileVisibleOptions
  }

  private var locale: String { WorkflowLocale.code }

  private var resolvedMode: KettuThemeMode {
    installed.theme.pinnedMode ?? (colorScheme == .dark ? .dark : .light)
  }

  private var resolvedValues: [String: KettuThemeOptionValue] {
    themes.resolvedOptionValues(for: installed)
  }

  var body: some View {
    if !visibleOptions.isEmpty {
      Section {
        ForEach(visibleOptions) { option in
          optionRow(option)
        }
      } header: {
        HStack {
          Text("Theme options")
          Spacer(minLength: 8)
          if themes.hasCustomOptions(for: installed) {
            Button("Reset") {
              themes.resetOptions(for: installed, host: host)
            }
            .font(Typography.scaled(13, .medium, relativeTo: .footnote))
            .foregroundStyle(Palette.control)
            .textCase(nil)
          }
        }
      } footer: {
        if installed.theme.hasDesktopOnlyOptions {
          FormFootnoteMark {
            Text("Options that only apply on desktop (such as window material) are hidden on mobile.")
          }
        }
      }
    }
  }

  @ViewBuilder
  private func optionRow(_ option: KettuThemeOption) -> some View {
    switch option {
    case .choice(let choiceOption):
      choiceRow(choiceOption)
    case .toggle(let toggleOption):
      toggleRow(toggleOption)
    case .range(let rangeOption):
      rangeRow(rangeOption)
    }
  }

  private func choiceRow(_ option: KettuThemeChoiceOption) -> some View {
    let selectedValue = resolvedValues[option.id]?.stringValue ?? option.defaultValue
    let description = option.description?.resolved(locale: locale)
    return VStack(alignment: .leading, spacing: 10) {
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: option.label.resolved(locale: locale))
          .font(Typography.scaled(15, .medium, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
        if let description, !description.isEmpty {
          Text(verbatim: description)
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
            .fixedSize(horizontal: false, vertical: true)
        }
      }

      MarketFlow(spacing: 8) {
        ForEach(option.choices) { choice in
          let isSelected = choice.value == selectedValue
          Button {
            guard !isSelected else { return }
            themes.setOptionValue(.string(choice.value), optionId: option.id, for: installed, host: host)
          } label: {
            HStack(spacing: 6) {
              if let rgba = choice.swatch?.rgba(for: resolvedMode) {
                Circle()
                  .fill(Color(red: rgba.r, green: rgba.g, blue: rgba.b, opacity: rgba.a))
                  .frame(width: 12, height: 12)
                  .overlay(Circle().strokeBorder(Palette.lineStrong, lineWidth: 0.5))
              }
              Text(verbatim: choice.label.resolved(locale: locale))
                .font(Typography.scaled(13.5, isSelected ? .semibold : .medium, relativeTo: .footnote))
                .foregroundStyle(isSelected ? Palette.control : Palette.ink)
                .lineLimit(1)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(
              isSelected ? Palette.controlTint : Palette.subtle,
              in: Capsule()
            )
            .overlay(
              Capsule()
                .strokeBorder(isSelected ? Palette.control : Palette.line, lineWidth: isSelected ? 1.25 : 0.5)
            )
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
      }
    }
    .padding(.vertical, 4)
  }

  private func toggleRow(_ option: KettuThemeToggleOption) -> some View {
    let current = resolvedValues[option.id]?.boolValue ?? option.defaultValue
    let description = option.description?.resolved(locale: locale)
    return Toggle(
      isOn: Binding(
        get: { current },
        set: { next in
          themes.setOptionValue(.bool(next), optionId: option.id, for: installed, host: host)
        }
      )
    ) {
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: option.label.resolved(locale: locale))
          .font(Typography.scaled(15, .medium, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
        if let description, !description.isEmpty {
          Text(verbatim: description)
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
    }
    .toggleStyle(.soft)
    .padding(.vertical, 2)
  }

  private func rangeRow(_ option: KettuThemeRangeOption) -> some View {
    let current = resolvedValues[option.id]?.numberValue ?? option.defaultValue
    let clamped = min(option.max, max(option.min, current))
    let description = option.description?.resolved(locale: locale)
    return VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(verbatim: option.label.resolved(locale: locale))
          .font(Typography.scaled(15, .medium, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
        Spacer(minLength: 8)
        Text(verbatim: formattedRangeValue(clamped, step: option.step, unit: option.unit))
          .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
          .foregroundStyle(Palette.ink2)
          .monospacedDigit()
      }
      if let description, !description.isEmpty {
        Text(verbatim: description)
          .font(Typography.scaled(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .fixedSize(horizontal: false, vertical: true)
      }
      if let step = option.step, step > 0 {
        Slider(
          value: Binding(
            get: { clamped },
            set: { next in
              themes.setOptionValue(.number(next), optionId: option.id, for: installed, host: host)
            }
          ),
          in: option.min...option.max,
          step: step
        )
        .tint(Palette.control)
      } else {
        Slider(
          value: Binding(
            get: { clamped },
            set: { next in
              themes.setOptionValue(.number(next), optionId: option.id, for: installed, host: host)
            }
          ),
          in: option.min...option.max
        )
        .tint(Palette.control)
      }
    }
    .padding(.vertical, 4)
  }

  private func formattedRangeValue(_ value: Double, step: Double?, unit: String?) -> String {
    let text: String
    if abs(value.rounded() - value) < 0.0005 && (step == nil || abs(step!.rounded() - step!) < 0.0005) {
      text = "\(Int(value.rounded()))"
    } else if let step, step < 0.1 {
      text = String(format: "%.2f", value)
    } else {
      text = String(format: "%.1f", value)
    }
    if let unit, !unit.isEmpty {
      return "\(text)\(unit)"
    }
    return text
  }
}

// MARK: Discover > Themes Card

/// Theme card on Discover rendered purely from `MarketThemeSummary` and verified `themeImage`
/// without downloading the package.
struct ThemeDiscoverRow: View {
  let model: MarketplaceModel
  let item: CommunityItem
  var hideKind: Bool = true
  @State private var themes = ThemeStore.shared
  @State private var conflict: ThemeConflictState?

  private var summary: MarketThemeSummary? { item.theme }
  private var installed: InstalledTheme? { themes.installedTheme(forListingId: item.id) }
  private var isActive: Bool {
    if let installed { return themes.selectedId == installed.id && themes.brokenActiveTheme == nil }
    return false
  }
  private var updateVersion: String? {
    model.communityUpdate(item.id, kind: "theme")
  }
  private var isBusy: Bool {
    model.busy.contains("community:\(item.id)") || themes.installingListingId == item.id
  }

  private var title: String { item.shownName(locale: WorkflowLocale.code) }
  private var summaryText: String { item.shownDescription(locale: WorkflowLocale.code) }
  private var publisher: String { item.official == true ? "Tutti" : "@\(item.handle)" }

  var body: some View {
    RowLink {
      CommunityItemPage(model: model, listingId: item.id, name: title)
    } label: {
      HStack(alignment: .top, spacing: 12) {
        ThemeCardSwatch(
          light: ThemePreviewColors.from(summary: summary, dark: false),
          dark: ThemePreviewColors.from(summary: summary, dark: true),
          pinnedMode: summary?.pinnedMode,
          imageDataURL: item.themeImage,
          size: 52)

        VStack(alignment: .leading, spacing: 4) {
          Text(verbatim: title)
            .font(Typography.scaled(15.5, .semibold, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)

          if !summaryText.isEmpty {
            Text(verbatim: summaryText)
              .font(Typography.scaled(13.5, relativeTo: .footnote))
              .foregroundStyle(Palette.ink2)
              .lineLimit(2)
              .fixedSize(horizontal: false, vertical: true)
          }

          metaLine

          if let summary {
            badgesRow(summary)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }

        trailingAction
      }
      .padding(.vertical, 3)
      .contentShape(Rectangle())
    }
    .marketRowInsets()
    .alert(
      String(localized: "Replace existing theme?"),
      isPresented: Binding(get: { conflict != nil }, set: { if !$0 { conflict = nil } }),
      presenting: conflict
    ) { item in
      Button("Cancel", role: .cancel) { conflict = nil }
      Button("Replace", role: .destructive) {
        Task { await model.replaceThemeConflict(token: item.token, name: item.name) }
      }
    } message: { item in
      Text("A theme named \"\(item.installedName)\" is already installed. Replace it with \"\(item.name)\"?")
    }
  }

  private var metaLine: some View {
    var parts: [String] = [publisher]
    if !hideKind { parts.append(String(localized: "Theme")) }
    if let pinned = summary?.pinnedMode {
      parts.append(ThemePresentation.modeBadge(for: pinned))
    }
    if item.official != true, let installs = item.installs, installs > 0 {
      parts.append(
        installs < 1000
          ? String(localized: "\(installs) installs")
          : String(localized: "\(installs.formatted(.number.notation(.compactName))) installs"))
    }
    return Text(verbatim: parts.joined(separator: " - "))
      .font(Typography.scaled(12.5, relativeTo: .caption))
      .foregroundStyle(Palette.ink3)
      .lineLimit(1)
  }

  @ViewBuilder
  private func badgesRow(_ summary: MarketThemeSummary) -> some View {
    let visibleParts = summary.parts.filter { $0 != .css }.prefix(4)
    let hasContrastWarning = summary.totalContrastIssues > 0
    if !visibleParts.isEmpty || summary.css || hasContrastWarning {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 5) {
          ForEach(Array(visibleParts), id: \.self) { part in
            ThemeSmallChip(text: ThemePresentation.partLabel(for: part), tone: .neutral)
          }
          if summary.css {
            ThemeSmallChip(text: String(localized: "Custom CSS (desktop)"), tone: .neutral)
          }
          if hasContrastWarning {
            ThemeSmallChip(
              text: String(localized: "Low contrast (\(summary.totalContrastIssues))"),
              icon: .alert,
              tone: .warn)
          }
        }
      }
      .padding(.top, 2)
    }
  }

  @ViewBuilder
  private var trailingAction: some View {
    if isBusy {
      DotMatrix(phase: .chase, size: 15, tint: Palette.control)
        .frame(width: 68, height: 30)
    } else if let installed {
      if updateVersion != nil {
        MarketPillButton(title: "Update") {
          Task {
            if let hit = await model.installMarketplaceTheme(
              listingId: item.id, name: title, update: true, use: isActive)
            {
              conflict = hit
            }
          }
        }
      } else if isActive {
        Pill("Active", tone: .ok)
      } else {
        MarketPillButton(title: "Use") {
          themes.select(id: installed.id, host: model.host, crossFade: true)
          model.show(String(localized: "Switched to \(installed.theme.name) on this \(UIDevice.current.model)."))
        }
      }
    } else {
      MarketPillButton(title: "Install") {
        Task {
          if let hit = await model.installMarketplaceTheme(listingId: item.id, name: title, update: false, use: true) {
            conflict = hit
          }
        }
      }
    }
  }
}

/// Compact pill chip for theme parts, desktop-only CSS notes, and amber contrast warnings.
struct ThemeSmallChip: View {
  let text: String
  var icon: ImageResource? = nil
  var tone: Tone = .neutral

  var body: some View {
    HStack(spacing: 3) {
      if let icon {
        Image(icon: icon).font(Typography.icon(11, .semibold))
      }
      Text(verbatim: text).lineLimit(1)
    }
    .font(Typography.scaled(11, .medium, relativeTo: .caption2))
    .foregroundStyle(tone == .neutral ? Palette.ink2 : tone.ink)
    .padding(.horizontal, 6)
    .padding(.vertical, 3)
    .background(
      tone == .neutral ? Palette.subtle : tone.tint, in: RoundedRectangle(cornerRadius: 6, style: .continuous)
    )
    .fixedSize()
  }
}

// MARK: Theme Listing Detail Sections

/// Theme-specific detail sections shown inside `CommunityItemPage` for `kind == "theme"`.
struct ThemeListingDetailSections: View {
  let model: MarketplaceModel
  let listing: MarketListing
  var preview: Bool = false

  @State private var themes = ThemeStore.shared

  private var summary: MarketThemeSummary {
    listing.theme ?? MarketThemeSummary()
  }

  private var installedTheme: InstalledTheme? {
    preview ? nil : themes.installedTheme(forListingId: listing.id)
  }

  var body: some View {
    Section {
      ThemeDetailPreviewCard(
        summary: summary,
        imageDataURL: listing.resolvedThemeImage,
        installed: installedTheme)
    }

    if let installedTheme {
      ThemeOptionsSection(installed: installedTheme, host: model.host)
    }

    if summary.totalContrastIssues > 0 {
      Section {
        Banner(tone: .warn, icon: .alert) {
          VStack(alignment: .leading, spacing: 3) {
            Text("Low contrast warning").fontWeight(.semibold)
            Text(contrastMessage)
          }
        }
        .formBareRow()
      }
    }

    if !summary.parts.isEmpty {
      Section {
        ForEach(summary.parts, id: \.self) { part in
          HStack(spacing: 12) {
            Image(icon: ThemePresentation.partIcon(for: part))
              .font(Typography.icon(17))
              .foregroundStyle(Palette.ink2)
              .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 2) {
              Text(verbatim: ThemePresentation.partLabel(for: part))
                .font(Typography.scaled(15, .medium, relativeTo: .callout))
                .foregroundStyle(Palette.ink)
              if let note = partIOSNote(for: part) {
                Text(verbatim: note)
                  .font(Typography.scaled(12.5, relativeTo: .caption))
                  .foregroundStyle(Palette.ink3)
              }
            }
            Spacer(minLength: 0)
            if part.isDesktopOnlyOnIOS {
              Pill("Desktop only", tone: .neutral)
            }
          }
          .padding(.vertical, 2)
        }
      } header: {
        Text("Included parts")
      }
    }

    Section {
      MarketBeforeInstallRow(
        icon: .paint,
        title: Text("Installs on \(model.host.displayName), applies per device"),
        detail: Text(
          "Choosing this theme updates this \(UIDevice.current.model) and caches its assets for offline use without changing other devices."
        )
      )
      if let pinned = summary.pinnedMode {
        let modeLabel = pinned == .dark ? String(localized: "Dark") : String(localized: "Light")
        MarketBeforeInstallRow(
          icon: pinned == .dark ? .moon : .sun,
          title: Text("Pins color mode to \(modeLabel)"),
          detail: Text(
            "While this theme is chosen, color mode stays in \(modeLabel). Your saved preference returns when you switch back."
          )
        )
      }
      MarketBeforeInstallRow(
        icon: .checkCircle,
        title: Text("Your text size stays yours"),
        detail: Text(
          "Themes never override your Text size in Settings > Appearance, and trust sheets always stay in the built-in Tutti palette."
        )
      )
      if summary.css {
        MarketBeforeInstallRow(
          icon: .info,
          title: Text("Desktop custom CSS is ignored on iOS"),
          detail: Text(
            "This theme package includes custom CSS for desktop Tutti. iOS ignores custom CSS and applies all supported tokens and assets."
          )
        )
      }
    } header: {
      Text("Before you install")
    }
  }

  private var contrastMessage: String {
    let light = summary.lightContrastIssues
    let dark = summary.darkContrastIssues
    if light > 0 && dark > 0 {
      return String(
        localized:
          "Contrast checks flagged \(light) low-contrast color pairs in Light mode and \(dark) in Dark mode. Some text may be harder to read."
      )
    } else if light > 0 {
      return String(
        localized:
          "Contrast checks flagged \(light) low-contrast color pairs in Light mode. Some text may be harder to read.")
    } else {
      return String(
        localized:
          "Contrast checks flagged \(dark) low-contrast color pairs in Dark mode. Some text may be harder to read.")
    }
  }

  private func partIOSNote(for part: MarketThemePart) -> String? {
    switch part {
    case .css:
      String(localized: "Applies on desktop Tutti; safely ignored on iOS.")
    case .icons:
      String(localized: "File and tray icon packs apply on desktop; ignored on iOS.")
    case .background:
      String(localized: "Image backgrounds apply on iOS; video backgrounds and translucency are ignored.")
    case .fonts:
      String(localized: "Bundled and package TTF/OTF fonts apply; unsupported font formats fall back cleanly.")
    default:
      nil
    }
  }
}

// MARK: Installed > Themes Section

/// `Installed > Themes`: built-in Kettu, Marketplace themes, plugin-provided themes, file-installed
/// themes, broken-theme recovery banner, and local `.json`/`.zip` package import.
struct InstalledThemesSection: View {
  let model: MarketplaceModel
  let needle: String

  @State private var themes = ThemeStore.shared
  @State private var removing: InstalledTheme?
  @State private var conflict: ThemeConflictState?
  @State private var showFileImporter = false
  @State private var importError: String?
  @State private var reinstallingBroken = false

  private var host: HostModel { model.host }
  private var isOnline: Bool { host.state.isConnected }

  private var filteredInstalled: [InstalledTheme] {
    var list = themes.installed
    // Keep offline cached snapshot visible when offline if it isn't already in `installed`.
    if let snapshot = themes.activeSnapshot, !list.contains(where: { $0.id == snapshot.id }) {
      list.insert(snapshot, at: 0)
    }
    guard !needle.isEmpty else { return list }
    return list.filter { item in
      let haystack = [
        item.theme.name,
        item.id,
        item.theme.author ?? "",
        item.plugin?.title ?? "",
      ].joined(separator: " ").lowercased()
      return haystack.contains(needle)
    }
  }

  private var showBuiltin: Bool {
    needle.isEmpty || "kettu".contains(needle) || "built-in".contains(needle)
  }

  var body: some View {
    Group {
      if let broken = themes.brokenActiveTheme {
        brokenThemeBanner(broken)
      }

      if !isOnline {
        Section {
          Banner(tone: .neutral, icon: .computer) {
            VStack(alignment: .leading, spacing: 2) {
              Text("\(host.displayName) is offline").fontWeight(.medium)
              Text(
                "You can still switch between built-in Tutti and cached themes on this \(UIDevice.current.model). Connect to install, update, or remove themes."
              )
            }
          }
          .formBareRow()
        }
      }

      if showBuiltin || !filteredInstalled.isEmpty {
        Section {
          if showBuiltin {
            builtInKettuRow
          }
          ForEach(filteredInstalled) { item in
            installedThemeRow(item)
          }
        } header: {
          MarketGroupHeader(
            title: Text("Themes"),
            count: (showBuiltin ? 1 : 0) + filteredInstalled.count
          ) {
            if isOnline {
              Button {
                showFileImporter = true
              } label: {
                HStack(spacing: 4) {
                  Image(icon: .fileAdd).font(Typography.icon(13, .semibold))
                  Text("Import file")
                }
                .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
                .foregroundStyle(Palette.control)
                .textCase(nil)
              }
              .buttonStyle(.plain)
            }
          }
        } footer: {
          FormFootnoteMark {
            Text(
              "Themes install on \(host.displayName). The theme you choose applies only on this \(UIDevice.current.model) and is cached for offline use."
            )
          }
        }
      } else {
        Section {
          MarketNote(text: Text("No installed theme matches \"\(model.query)\"."))
        }
      }

      if !themes.failed.isEmpty || !themes.failedPlugins.isEmpty {
        failedThemesSection
      }
    }
    .fileImporter(
      isPresented: $showFileImporter,
      allowedContentTypes: [.json, .zip]
    ) { result in
      Task { await handleFileImport(result) }
    }
    .alert(
      removing.map { String(localized: "Remove the theme \"\($0.theme.name)\"?") } ?? "",
      isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
      presenting: removing
    ) { item in
      Button("Cancel", role: .cancel) { removing = nil }
      Button("Remove", role: .destructive) {
        Task { await confirmRemove(item) }
      }
    } message: { item in
      if themes.selectedId == item.id {
        Text(
          "This removes \"\(item.theme.name)\" from \(host.displayName). This \(UIDevice.current.model) will switch back to Tutti."
        )
      } else {
        Text(
          "This removes \"\(item.theme.name)\" from \(host.displayName). Any device using it switches back to Tutti."
        )
      }
    }
    .alert(
      String(localized: "Replace existing theme?"),
      isPresented: Binding(get: { conflict != nil }, set: { if !$0 { conflict = nil } }),
      presenting: conflict
    ) { item in
      Button("Cancel", role: .cancel) { conflict = nil }
      Button("Replace", role: .destructive) {
        Task { await model.replaceThemeConflict(token: item.token, name: item.name) }
      }
    } message: { item in
      Text("A theme named \"\(item.installedName)\" is already installed. Replace it with \"\(item.name)\"?")
    }
    .alert(
      String(localized: "Couldn't install theme"),
      isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(verbatim: importError ?? "")
    }
  }

  /// Protected recovery banner styled with the built-in Kettu palette so broken themes never
  /// obscure the recovery controls.
  private func brokenThemeBanner(_ broken: BrokenThemeNotice) -> some View {
    Section {
      VStack(alignment: .leading, spacing: 10) {
        HStack(alignment: .top, spacing: 10) {
          Image(icon: .alertCircle)
            .font(Typography.icon(18, .semibold))
            .foregroundStyle(Palette.danger)
          VStack(alignment: .leading, spacing: 3) {
            Text("Couldn't load \"\(broken.name)\"")
              .font(Typography.scaled(15, .semibold, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
            Text(verbatim: broken.reason)
              .font(Typography.scaled(13, relativeTo: .footnote))
              .foregroundStyle(Palette.ink2)
              .fixedSize(horizontal: false, vertical: true)
            Text("Showing built-in Tutti until you switch or reinstall it.")
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
          }
        }
        HStack(spacing: 10) {
          Button("Use Tutti") {
            themes.select(id: KettuThemeConstants.builtinId, crossFade: true)
          }
          .buttonStyle(.secondary(.small))

          if let market = broken.marketplace, isOnline {
            Button {
              Task { await reinstallBroken(listingId: market.listingId, name: broken.name) }
            } label: {
              if reinstallingBroken {
                ProgressView().controlSize(.small)
              } else {
                Text("Reinstall")
              }
            }
            .buttonStyle(.primary(.small))
            .disabled(reinstallingBroken)
          }
        }
      }
      .padding(14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Palette.dangerTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .strokeBorder(Palette.dangerBorder, lineWidth: 0.75)
      )
      .kettuProtectedSurface()
      .formBareRow()
    }
  }

  private var builtInKettuRow: some View {
    let isActive = themes.selectedId == KettuThemeConstants.builtinId && themes.brokenActiveTheme == nil
    return HStack(spacing: 12) {
      ThemeCardSwatch(light: .kettu(dark: false), dark: .kettu(dark: true), size: 44)
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          Text(verbatim: "Tutti")
            .font(Typography.scaled(15.5, .semibold, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
          Pill("Built-in", tone: .neutral)
        }
        Text("Default Tutti light and dark palette")
          .font(Typography.scaled(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      if isActive {
        Pill("Active", tone: .ok)
      } else {
        MarketPillButton(title: "Use") {
          themes.select(id: KettuThemeConstants.builtinId, crossFade: true)
          model.show(String(localized: "Switched back to Tutti."))
        }
      }
    }
    .padding(.vertical, 2)
    .marketRowInsets(tight: true)
  }

  @ViewBuilder
  private func installedThemeRow(_ item: InstalledTheme) -> some View {
    let isActive = themes.selectedId == item.id && themes.brokenActiveTheme == nil
    let updateVersion = item.marketplace.flatMap {
      model.communityInstalled?.standings[$0.listingId]?.update(from: $0.version)
    }
    let isUpdating =
      item.marketplace.map {
        model.busy.contains("community:\($0.listingId)") || themes.installingListingId == $0.listingId
      } ?? false

    HStack(spacing: 12) {
      themeRowLeading(item)
      trailingControls(item: item, isActive: isActive, updateVersion: updateVersion, isUpdating: isUpdating)
    }
    .padding(.vertical, 2)
    .marketRowInsets(tight: true)
    .contextMenu {
      if !isActive {
        Button {
          themes.select(id: item.id, host: host, crossFade: true)
        } label: {
          Label("Use theme", image: .check)
        }
      }
      if let market = item.marketplace, updateVersion != nil, isOnline {
        Button {
          Task {
            if let hit = await model.installMarketplaceTheme(
              listingId: market.listingId, name: item.theme.name, update: true, use: isActive)
            {
              conflict = hit
            }
          }
        } label: {
          Label("Update", image: .download)
        }
      }
      if item.isRemovable && isOnline {
        Divider()
        Button(role: .destructive) {
          removing = item
        } label: {
          Label("Remove", image: .trash)
        }
      }
    }
  }

  @ViewBuilder
  private func themeRowLeading(_ item: InstalledTheme) -> some View {
    let options = themes.optionValues(for: item.id)
    let label = HStack(spacing: 12) {
      ThemeCardSwatch(
        light: ThemePreviewColors.from(installed: item, optionValues: options, dark: false),
        dark: ThemePreviewColors.from(installed: item, optionValues: options, dark: true),
        pinnedMode: item.theme.pinnedMode,
        size: 44)
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 5) {
          Text(verbatim: item.theme.name)
            .font(Typography.scaled(15.5, .semibold, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          if let pinned = item.theme.pinnedMode {
            ThemeSmallChip(text: ThemePresentation.modeBadge(for: pinned), tone: .neutral)
          }
        }
        Text(verbatim: themeOriginLine(item))
          .font(Typography.scaled(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }

    if let market = item.marketplace {
      RowLink {
        CommunityItemPage(model: model, listingId: market.listingId, name: item.theme.name)
      } label: {
        label
      }
    } else {
      RowLink {
        InstalledThemeDetailPage(model: model, item: item)
      } label: {
        label
      }
    }
  }

  @ViewBuilder
  private func trailingControls(
    item: InstalledTheme,
    isActive: Bool,
    updateVersion: String?,
    isUpdating: Bool
  ) -> some View {
    HStack(spacing: 8) {
      if isUpdating {
        DotMatrix(phase: .chase, size: 15, tint: Palette.control).frame(width: 48, height: 30)
      } else if let market = item.marketplace, updateVersion != nil, isOnline {
        MarketPillButton(title: "Update") {
          Task {
            if let hit = await model.installMarketplaceTheme(
              listingId: market.listingId, name: item.theme.name, update: true, use: isActive)
            {
              conflict = hit
            }
          }
        }
      } else if isActive {
        Pill("Active", tone: .ok)
      } else {
        MarketPillButton(title: "Use") {
          themes.select(id: item.id, host: host, crossFade: true)
          model.show(String(localized: "Switched to \(item.theme.name) on this \(UIDevice.current.model)."))
        }
      }

      if item.isRemovable && isOnline {
        PopButton {
          var items: [PopItem] = []
          if !isActive {
            items.append(
              .row(String(localized: "Use theme"), icon: .check) {
                themes.select(id: item.id, host: host, crossFade: true)
              })
          }
          items.append(.row(String(localized: "Remove"), icon: .trash, danger: true) { removing = item })
          return items
        } label: {
          Image(icon: .more)
            .font(Typography.icon(17))
            .foregroundStyle(Palette.ink3)
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("More options for \(item.theme.name)"))
      }
    }
  }

  private var failedThemesSection: some View {
    Section {
      ForEach(themes.failed) { entry in
        HStack(spacing: 12) {
          Image(icon: .alertCircle)
            .font(Typography.icon(18))
            .foregroundStyle(Palette.danger)
            .frame(width: 32, height: 32)
            .background(Palette.dangerTint, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: entry.id)
              .font(Typography.scaled(15, .medium, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
            Text(verbatim: ThemeStore.describeFailure(entry.failure))
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
          }
          Spacer(minLength: 8)
          if let market = entry.marketplace, isOnline {
            MarketPillButton(title: "Reinstall") {
              Task {
                if let hit = await model.installMarketplaceTheme(
                  listingId: market.listingId, name: entry.id, update: true, use: false)
                {
                  conflict = hit
                }
              }
            }
          }
        }
        .padding(.vertical, 2)
      }
      ForEach(themes.failedPlugins) { entry in
        NavigationLink(value: AppRoute.plugin(hostId: host.id, pluginId: entry.plugin.id)) {
          HStack(spacing: 12) {
            Image(icon: .alertCircle)
              .font(Typography.icon(18))
              .foregroundStyle(Palette.danger)
              .frame(width: 32, height: 32)
              .background(Palette.dangerTint, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
              Text(verbatim: entry.id)
                .font(Typography.scaled(15, .medium, relativeTo: .callout))
                .foregroundStyle(Palette.ink)
              Text("From \(entry.plugin.title) - \(ThemeStore.describeFailure(entry.failure))")
                .font(Typography.scaled(12.5, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
            }
          }
        }
        .padding(.vertical, 2)
      }
    } header: {
      Text("Themes with problems")
    }
    .kettuProtectedSurface()
  }

  private func themeOriginLine(_ item: InstalledTheme) -> String {
    if let plugin = item.plugin {
      return String(localized: "From \(plugin.title)")
    }
    var parts: [String] = []
    if let market = item.marketplace {
      parts.append(String(localized: "Marketplace"))
      parts.append("v\(market.version)")
    } else {
      parts.append(String(localized: "Installed from file"))
      if let version = item.theme.version { parts.append("v\(version)") }
    }
    if let author = item.theme.author, !author.isEmpty {
      parts.append(author)
    }
    return parts.joined(separator: " - ")
  }

  private func reinstallBroken(listingId: String, name: String) async {
    reinstallingBroken = true
    defer { reinstallingBroken = false }
    if let hit = await model.installMarketplaceTheme(listingId: listingId, name: name, update: true, use: true) {
      conflict = hit
    }
  }

  private func confirmRemove(_ item: InstalledTheme) async {
    do {
      try await themes.remove(theme: item, on: host)
      await model.loadCommunityInstalled(refresh: true)
      model.show(String(localized: "Removed \"\(item.theme.name)\"."))
    } catch {
      model.show(error.localizedDescription, ok: false)
    }
  }

  private func handleFileImport(_ result: Result<URL, any Error>) async {
    let url: URL
    do {
      url = try result.get()
    } catch {
      importError = error.localizedDescription
      return
    }
    let fileName = url.lastPathComponent
    let maxBytes = PickedFileLimits.themeBytes(forFileName: fileName)
    do {
      let data = try await Task.detached(priority: .userInitiated) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        return try PickedFileReader.readBytes(at: url, maxBytes: maxBytes)
      }.value
      let response = try await themes.installFile(
        fileName: fileName, data: data, on: host, activate: true)
      switch response.status {
      case "installed":
        let displayName = response.name ?? url.deletingPathExtension().lastPathComponent
        model.show(String(localized: "Installed \"\(displayName)\" and switched to it."))
      case "conflict":
        if let token = response.token {
          conflict = ThemeConflictState(
            token: token,
            name: response.name ?? url.deletingPathExtension().lastPathComponent,
            installedName: response.installedName ?? response.name ?? url.deletingPathExtension().lastPathComponent)
        }
      default:
        importError =
          response.error.map(ThemeStore.describeError)
          ?? String(localized: "Could not read this theme file.")
      }
    } catch AttachmentFile.ReadFailure.tooLarge {
      importError = ThemeStore.describeError(ThemeFileError(code: "too-large", file: fileName, line: 1))
    } catch {
      importError = error.localizedDescription
    }
  }
}

// MARK: Standalone Offline Themes View (fallback when no computer is paired yet)

/// Shown from Settings > Appearance when no computer is paired yet, letting users view built-in
/// Kettu and any cached themes on this device.
struct StandaloneInstalledThemesPage: View {
  @State private var themes = ThemeStore.shared

  var body: some View {
    Form {
      if let broken = themes.brokenActiveTheme {
        Section {
          VStack(alignment: .leading, spacing: 10) {
            Text("Couldn't load \"\(broken.name)\"")
              .font(Typography.scaled(15, .semibold, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
            Text(verbatim: broken.reason)
              .font(Typography.scaled(13, relativeTo: .footnote))
              .foregroundStyle(Palette.ink2)
            Button("Use Tutti") {
              themes.select(id: KettuThemeConstants.builtinId, crossFade: true)
            }
            .buttonStyle(.secondary(.small))
          }
          .padding(14)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(Palette.dangerTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
          .kettuProtectedSurface()
          .formBareRow()
        }
      }

      Section {
        HStack(spacing: 12) {
          ThemeCardSwatch(light: .kettu(dark: false), dark: .kettu(dark: true), size: 44)
          VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
              Text(verbatim: "Tutti")
                .font(Typography.scaled(15.5, .semibold, relativeTo: .callout))
                .foregroundStyle(Palette.ink)
              Pill("Built-in", tone: .neutral)
            }
            Text("Default Tutti light and dark palette")
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          if themes.selectedId == KettuThemeConstants.builtinId {
            Pill("Active", tone: .ok)
          } else {
            MarketPillButton(title: "Use") {
              themes.select(id: KettuThemeConstants.builtinId, crossFade: true)
            }
          }
        }
        .padding(.vertical, 2)
        .marketRowInsets(tight: true)

        ForEach(themes.installed) { item in
          let isActive = themes.selectedId == item.id && themes.brokenActiveTheme == nil
          let options = themes.optionValues(for: item.id)
          HStack(spacing: 12) {
            RowLink {
              InstalledThemeDetailPage(model: nil, item: item)
            } label: {
              HStack(spacing: 12) {
                ThemeCardSwatch(
                  light: ThemePreviewColors.from(installed: item, optionValues: options, dark: false),
                  dark: ThemePreviewColors.from(installed: item, optionValues: options, dark: true),
                  pinnedMode: item.theme.pinnedMode,
                  size: 44)
                VStack(alignment: .leading, spacing: 2) {
                  Text(verbatim: item.theme.name)
                    .font(Typography.scaled(15.5, .semibold, relativeTo: .callout))
                    .foregroundStyle(Palette.ink)
                  Text("Cached on this \(UIDevice.current.model)")
                    .font(Typography.scaled(12.5, relativeTo: .caption))
                    .foregroundStyle(Palette.ink3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
              }
            }
            if isActive {
              Pill("Active", tone: .ok)
            } else {
              MarketPillButton(title: "Use") {
                themes.select(id: item.id, crossFade: true)
              }
            }
          }
          .padding(.vertical, 2)
          .marketRowInsets(tight: true)
        }
      } header: {
        Text("Themes")
      } footer: {
        FormFootnoteMark {
          Text("Pair a computer to browse and install themes from the Tutti Marketplace.")
        }
      }
    }
    .formPage(Text("Themes"))
  }
}

// MARK: Installed Theme Detail Page (file-installed, plugin-provided, or offline cached)

/// Detail page for an installed theme without a Marketplace listing page (or when offline),
/// showing a live preview card, activation controls, and declarative format 2 theme options.
struct InstalledThemeDetailPage: View {
  let model: MarketplaceModel?
  let item: InstalledTheme

  @Environment(\.dismiss) private var dismiss
  @State private var themes = ThemeStore.shared
  @State private var confirmingRemove = false

  private var current: InstalledTheme {
    themes.installed.first(where: { $0.id == item.id }) ?? item
  }

  private var isActive: Bool {
    themes.selectedId == current.id && themes.brokenActiveTheme == nil
  }

  private var host: HostModel? { model?.host }
  private var isOnline: Bool { host?.state.isConnected == true }

  private var syntheticSummary: MarketThemeSummary {
    var modes: [KettuThemeMode] = []
    if current.theme.light != nil { modes.append(.light) }
    if current.theme.dark != nil { modes.append(.dark) }
    return MarketThemeSummary(modes: modes.isEmpty ? [.light, .dark] : modes)
  }

  var body: some View {
    Form {
      Section {
        ThemeDetailPreviewCard(summary: syntheticSummary, imageDataURL: nil, installed: current)
      }

      Section {
        if isActive {
          MarketGrayCapsuleButton(
            title: Text("Active on this \(UIDevice.current.model)"),
            icon: .check,
            tint: Palette.ink2,
            disabled: true
          ) {}
          .formBareRow()
        } else {
          MarketBlueCapsuleButton(title: Text("Use this theme"), icon: .paint) {
            themes.select(id: current.id, host: host, crossFade: true)
            model?.show(
              String(localized: "Switched to \(current.theme.name) on this \(UIDevice.current.model)."))
          }
          .formBareRow()
        }
      }

      ThemeOptionsSection(installed: current, host: host)

      if let plugin = current.plugin, let host {
        Section {
          NavigationLink(value: AppRoute.plugin(hostId: host.id, pluginId: plugin.id)) {
            LabeledContent {
              Text(verbatim: plugin.title)
            } label: {
              Label("Plugin", image: .puzzle)
            }
          }
        } header: {
          Text("Provided by")
        }
      }

      if current.theme.author != nil || current.theme.version != nil || current.theme.description != nil {
        Section {
          if let description = current.theme.description, !description.isEmpty {
            Text(verbatim: description)
              .font(Typography.scaled(14, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink2)
              .fixedSize(horizontal: false, vertical: true)
          }
          if let author = current.theme.author, !author.isEmpty {
            LabeledContent("Author", value: author)
          }
          if let version = current.theme.version, !version.isEmpty {
            LabeledContent("Version", value: version)
          }
          LabeledContent(
            "Modes",
            value: ThemePresentation.modesDescription(for: syntheticSummary.modes))
        } header: {
          Text("About")
        }
      }
    }
    .formPage(Text(verbatim: current.theme.name))
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        PopButton {
          var items: [PopItem] = []
          if let market = current.marketplace, let model, isOnline {
            items.append(
              .row(String(localized: "Check for updates"), icon: .refresh) {
                Task {
                  await model.checkSingleThemeUpdate(
                    listingId: market.listingId, name: current.theme.name, installedVersion: market.version)
                }
              })
          }
          if !isActive {
            items.append(
              .row(String(localized: "Use this theme"), icon: .check) {
                themes.select(id: current.id, host: host, crossFade: true)
              })
          }
          if themes.hasCustomOptions(for: current) {
            items.append(
              .row(String(localized: "Reset options"), icon: .undo) { themes.resetOptions(for: current, host: host) })
          }
          if current.isRemovable, host != nil, isOnline {
            if !items.isEmpty { items.append(.line) }
            items.append(
              .row(String(localized: "Remove"), icon: .trash, danger: true) { confirmingRemove = true })
          }
          return items
        } label: {
          Image(icon: .more)
        }
        .accessibilityLabel(Text("More options"))
      }
    }
    .confirmationDialog(
      Text("Remove \(current.theme.name)?"),
      isPresented: $confirmingRemove,
      titleVisibility: .visible
    ) {
      Button("Remove", role: .destructive) {
        guard let host else { return }
        Task {
          do {
            try await themes.remove(theme: current, on: host)
            await model?.loadCommunityInstalled(refresh: true)
            model?.show(String(localized: "Removed \"\(current.theme.name)\"."))
            dismiss()
          } catch {
            model?.show(error.localizedDescription, ok: false)
          }
        }
      }
    } message: {
      if let host {
        Text("This removes \"\(current.theme.name)\" from \(host.displayName).")
      }
    }
  }
}
