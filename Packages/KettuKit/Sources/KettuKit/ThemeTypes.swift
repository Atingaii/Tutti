import Foundation

// Theme package format 1 and format 2 wire models, constants, Marketplace theme summary,
// and pure CSS color + gradient fallback parser matching desktop `src/shared/themes.ts`
// and `src/shared/market-publish.ts`.

public enum KettuThemeConstants {
  public static let formatV1 = 1
  public static let formatV2 = 2
  public static let builtinId = "kettu"
  public static let maxBytes = 256 * 1024
  public static let maxPackageBytes = 25 * 1024 * 1024
  public static let maxPackageFiles = 500
  public static let maxCssBytes = 512 * 1024
  public static let maxImageBytes = 5 * 1024 * 1024
  public static let maxSvgBytes = 512 * 1024
  public static let maxVideoBytes = 15 * 1024 * 1024
  public static let maxFontBytes = 4 * 1024 * 1024
  public static let maxAudioBytes = 2 * 1024 * 1024
  public static let maxCodeBytes = 512 * 1024

  /// Tokens drawn in Marketplace theme preview cards (`PREVIEW_TOKENS`).
  public static let previewTokens: [String] = [
    "bg-app",
    "bg-sidebar",
    "bg-surface",
    "bg-subtle",
    "bg-selected",
    "border-default",
    "border-subtle",
    "border-strong",
    "primary-from",
    "primary-to",
  ]

  /// Color tokens a theme may override (`THEME_TOKENS`). Brand marks and agent brand colors
  /// are intentionally excluded so Kettu and agent marks remain protected.
  public static let knownColorTokens: Set<String> = [
    "bg-app", "bg-sidebar", "bg-surface", "bg-subtle", "bg-code-inline", "bg-code-block",
    "bg-hover", "bg-selected", "bg-raised", "queue-back",
    "border-default", "border-subtle", "border-strong",
    "text-primary", "text-secondary", "text-tertiary", "text-placeholder", "text-disabled",
    "icon-default", "attention", "attention-dot", "danger", "success", "merged", "info", "warning",
    "link", "link-hover",
    "danger-tint", "danger-border", "success-tint", "info-tint", "warning-tint", "info-tint-hover",
    "focus", "selection", "edit-ring", "edit-selection",
    "primary-from", "primary-to", "primary-hover-from", "primary-hover-to",
    "primary-ring", "primary-highlight", "primary-foreground",
    "switch-on", "switch-thumb", "track", "control-on", "send",
    "scrollbar-thumb", "scrim", "viewer-scrim",
    "toast", "toast-foreground", "toast-success", "toast-warning", "toast-info", "toast-muted",
    "tooltip-bg", "tooltip-fg", "tooltip-border", "mark", "checker",
    "agent-opencode", "agent-pi", "agent-other",
    "heat-hue", "heat-0",
    "context-1", "context-2", "context-3", "context-4", "context-5", "context-6", "context-7",
    "limit-ok", "limit-warn", "limit-bad",
    "usage-green", "usage-blue", "usage-orange", "usage-red",
    "syntax-keyword", "syntax-string", "syntax-number", "syntax-function", "syntax-type", "syntax-comment",
    "diff-add", "diff-add-word", "diff-del", "diff-del-word",
    "code-success", "code-danger", "code-inline",
    "terminal-background", "terminal-foreground", "terminal-cursor", "terminal-selection",
    "ansi-black", "ansi-red", "ansi-green", "ansi-yellow", "ansi-blue", "ansi-magenta", "ansi-cyan", "ansi-white",
    "ansi-bright-black", "ansi-bright-red", "ansi-bright-green", "ansi-bright-yellow",
    "ansi-bright-blue", "ansi-bright-magenta", "ansi-bright-cyan", "ansi-bright-white",
    "message-user-bg", "message-user-fg", "message-user-border",
    "message-agent-bg", "message-agent-fg", "message-agent-border",
    "link-underline-color", "link-underline-hover-color", "link-icon-bg",
    "code-block-header-bg", "code-block-header-fg", "code-block-border",
    "composer-bg", "composer-tray-bg", "composer-border", "composer-fg", "composer-send-bg", "composer-send-fg",
    "sidebar-item-fg", "sidebar-item-hover-bg", "sidebar-item-hover-fg",
    "sidebar-item-active-bg", "sidebar-item-active-fg", "sidebar-group-fg",
    "tab-track-bg", "tab-bg", "tab-fg", "tab-hover-bg", "tab-hover-fg", "tab-active-bg", "tab-active-fg",
    "tab-indicator",
    "button-secondary-bg", "button-secondary-fg", "button-secondary-hover-bg",
    "button-outline-bg", "button-outline-fg", "button-outline-border",
    "button-ghost-fg", "button-ghost-hover-bg",
    "button-destructive-bg", "button-destructive-fg",
    "switch-off", "scrollbar-thumb-hover", "scrollbar-track",
    "subagent-bg", "subagent-border", "subagent-done", "subagent-done-bg", "subagent-done-border",
    "subagent-stopped", "subagent-stopped-bg", "subagent-stopped-border",
    "subagent-failed", "subagent-failed-bg", "subagent-failed-border",
    "status-dot-running", "status-dot-active", "status-dot-waiting", "status-dot-done",
    "status-dot-error", "status-dot-warning", "status-dot-idle", "status-dot-live", "status-dot-unread",
  ]

  /// Background color tokens that also accept safe CSS gradients in format 2 themes.
  public static let backgroundColorTokens: Set<String> = [
    "bg-app", "bg-sidebar", "bg-surface", "bg-subtle", "bg-code-inline", "bg-code-block",
    "bg-hover", "bg-selected", "bg-raised", "queue-back", "tooltip-bg", "toast", "scrim", "viewer-scrim",
  ]

  /// Fallback token derivation order matching desktop `THEME_FALLBACKS`.
  public static let fallbacks: [(token: String, from: String)] = [
    ("primary-to", "primary-from"),
    ("primary-hover-from", "primary-from"),
    ("primary-hover-to", "primary-to"),
    ("primary-foreground", "bg-surface"),
    ("bg-raised", "bg-surface"),
    ("track", "border-default"),
    ("control-on", "attention"),
    ("switch-on", "control-on"),
    ("send", "control-on"),
    ("code-success", "success"),
    ("code-danger", "danger"),
    ("code-inline", "text-primary"),
    ("message-user-bg", "bg-hover"),
    ("message-user-fg", "text-primary"),
    ("message-agent-fg", "text-primary"),
    ("link-underline-color", "border-strong"),
    ("link-underline-hover-color", "link-hover"),
    ("code-block-header-fg", "text-secondary"),
    ("composer-bg", "bg-surface"),
    ("composer-tray-bg", "bg-subtle"),
    ("composer-border", "border-subtle"),
    ("composer-fg", "text-primary"),
    ("composer-send-bg", "primary-from"),
    ("composer-send-fg", "primary-foreground"),
    ("sidebar-item-fg", "text-secondary"),
    ("sidebar-item-hover-bg", "bg-hover"),
    ("sidebar-item-hover-fg", "text-primary"),
    ("sidebar-item-active-bg", "bg-selected"),
    ("sidebar-item-active-fg", "text-primary"),
    ("sidebar-group-fg", "text-disabled"),
    ("tab-track-bg", "bg-hover"),
    ("tab-fg", "text-secondary"),
    ("tab-hover-bg", "bg-hover"),
    ("tab-hover-fg", "text-primary"),
    ("tab-active-bg", "bg-app"),
    ("tab-active-fg", "text-primary"),
    ("tab-indicator", "text-primary"),
    ("button-secondary-bg", "bg-subtle"),
    ("button-secondary-fg", "text-primary"),
    ("button-secondary-hover-bg", "bg-hover"),
    ("button-outline-bg", "bg-surface"),
    ("button-outline-fg", "text-primary"),
    ("button-outline-border", "border-default"),
    ("button-ghost-fg", "text-secondary"),
    ("button-ghost-hover-bg", "bg-hover"),
    ("button-destructive-bg", "danger"),
    ("button-destructive-fg", "bg-surface"),
    ("switch-off", "track"),
    ("scrollbar-thumb-hover", "scrollbar-thumb"),
    ("subagent-bg", "bg-surface"),
    ("subagent-border", "border-subtle"),
    ("subagent-done", "success"),
    ("subagent-done-border", "border-subtle"),
    ("subagent-stopped", "text-tertiary"),
    ("subagent-stopped-border", "border-subtle"),
    ("subagent-failed", "danger"),
    ("subagent-failed-border", "border-subtle"),
    ("status-dot-running", "control-on"),
    ("status-dot-active", "send"),
    ("status-dot-waiting", "attention-dot"),
    ("status-dot-done", "success"),
    ("status-dot-error", "danger"),
    ("status-dot-warning", "warning"),
    ("status-dot-idle", "border-strong"),
    ("status-dot-live", "success"),
    ("status-dot-unread", "control-on"),
  ]

  public static let bundledUIFonts: Set<String> = ["system", "inter", "source-serif-4", "jetbrains-mono"]
  public static let bundledProseFonts: Set<String> = ["system", "inter", "source-serif-4", "jetbrains-mono"]
  public static let bundledCodeFonts: Set<String> = ["system", "jetbrains-mono"]
}

/// Color mode supported by a Kettu theme variant.
public enum KettuThemeMode: String, Codable, Hashable, Sendable, CaseIterable {
  case light
  case dark
}

/// Regions that may define a theme background image or overlay.
public enum KettuThemeBackgroundRegion: String, Codable, Hashable, Sendable, CaseIterable {
  case window
  case sidebar
  case thread
  case composer
}

/// Image scaling mode for a theme background.
public enum KettuThemeBackgroundFit: String, Codable, Hashable, Sendable, CaseIterable {
  case cover
  case contain
  case fill
  case tile
}

/// Notification sound scenarios a format 2 theme package may customize.
public enum KettuNotificationSoundScenario: String, Codable, Hashable, Sendable, CaseIterable {
  case approval
  case turnEnded
  case bot
  case subtask
  case error
}

/// A non-color token value in `tokens`: numeric length/number or string (such as `"12px"` or enum).
public enum KettuThemeTokenValue: Codable, Hashable, Sendable {
  case number(Double)
  case string(String)

  public init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let number = try? container.decode(Double.self), number.isFinite {
      self = .number(number)
    } else if let integer = try? container.decode(Int.self) {
      self = .number(Double(integer))
    } else if let text = try? container.decode(String.self) {
      self = .string(text)
    } else {
      throw DecodingError.typeMismatch(
        KettuThemeTokenValue.self,
        DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Expected number or string token value")
      )
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .number(let value): try container.encode(value)
    case .string(let text): try container.encode(text)
    }
  }

  /// Parses a numeric or CSS pixel length (`"12px"`, `"0"`, or `12`).
  public var pixelLength: Double? {
    switch self {
    case .number(let value):
      return value.isFinite ? value : nil
    case .string(let raw):
      let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmed == "0" { return 0 }
      let lower = trimmed.lowercased()
      guard lower.hasSuffix("px") else { return nil }
      let numberPart = String(lower.dropLast(2))
      guard let parsed = Double(numberPart), parsed.isFinite else { return nil }
      return parsed
    }
  }

  public var doubleValue: Double? {
    if case .number(let value) = self, value.isFinite { return value }
    return nil
  }

  public var stringValue: String? {
    if case .string(let text) = self { return text }
    return nil
  }
}

/// A background definition on a theme or variant.
public struct KettuThemeBackground: Codable, Hashable, Sendable {
  /// Package-relative asset path under `assets/`.
  public var src: String
  public var fit: KettuThemeBackgroundFit?
  public var position: String?
  public var overlay: String?
  public var overlayOpacity: Double?
  public var blur: Double?
  public var opacity: Double?

  public init(
    src: String,
    fit: KettuThemeBackgroundFit? = nil,
    position: String? = nil,
    overlay: String? = nil,
    overlayOpacity: Double? = nil,
    blur: Double? = nil,
    opacity: Double? = nil
  ) {
    self.src = src
    self.fit = fit
    self.position = position
    self.overlay = overlay
    self.overlayOpacity = overlayOpacity
    self.blur = blur
    self.opacity = opacity
  }

  private enum CodingKeys: String, CodingKey {
    case src, fit, position, overlay, overlayOpacity, blur, opacity
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    src = try c.decode(String.self, forKey: .src)
    if let fitRaw = try? c.decodeIfPresent(String.self, forKey: .fit) {
      fit = KettuThemeBackgroundFit(rawValue: fitRaw)
    } else {
      fit = nil
    }
    position = try? c.decodeIfPresent(String.self, forKey: .position)
    overlay = try? c.decodeIfPresent(String.self, forKey: .overlay)
    overlayOpacity = try? c.decodeIfPresent(Double.self, forKey: .overlayOpacity)
    if let blurVal = try? c.decodeIfPresent(KettuThemeTokenValue.self, forKey: .blur) {
      blur = blurVal.pixelLength
    } else {
      blur = nil
    }
    opacity = try? c.decodeIfPresent(Double.self, forKey: .opacity)
  }
}

/// Desktop-only window translucency settings; decoded cleanly for round-trips and ignored on iOS.
public struct KettuThemeWindowStyle: Codable, Hashable, Sendable {
  public var material: String?
  public var opacity: Double?

  public init(material: String? = nil, opacity: Double? = nil) {
    self.material = material
    self.opacity = opacity
  }
}

/// Desktop-only icon overrides; decoded cleanly for round-trips and ignored on iOS.
public struct KettuThemeIcons: Codable, Hashable, Sendable {
  public var app: String?
  public var tray: String?
  public var ui: [String: String]?
  public var files: [String: String]?
  public var folders: [String: String]?

  public init(
    app: String? = nil, tray: String? = nil, ui: [String: String]? = nil,
    files: [String: String]? = nil, folders: [String: String]? = nil
  ) {
    self.app = app
    self.tray = tray
    self.ui = ui
    self.files = files
    self.folders = folders
  }

  public var hasFileIcons: Bool {
    !(files ?? [:]).isEmpty || !(folders ?? [:]).isEmpty
  }
}

/// A custom font face bundled inside a format 2 theme package (`assets/...`).
public struct KettuThemeFontFace: Codable, Hashable, Sendable {
  public var family: String
  public var src: String
  public var weight: String?
  public var style: String?

  public init(family: String, src: String, weight: String? = nil, style: String? = nil) {
    self.family = family
    self.src = src
    self.weight = weight
    self.style = style
  }

  private enum CodingKeys: String, CodingKey { case family, src, weight, style }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    family = try c.decode(String.self, forKey: .family)
    src = try c.decode(String.self, forKey: .src)
    if let weightStr = try? c.decodeIfPresent(String.self, forKey: .weight) {
      weight = weightStr
    } else if let weightNum = try? c.decodeIfPresent(Int.self, forKey: .weight) {
      weight = String(weightNum)
    } else if let weightDouble = try? c.decodeIfPresent(Double.self, forKey: .weight) {
      weight = String(Int(weightDouble.rounded()))
    } else {
      weight = nil
    }
    style = try? c.decodeIfPresent(String.self, forKey: .style)
  }
}

public struct KettuThemeFonts: Codable, Hashable, Sendable {
  public var ui: String?
  public var prose: String?
  public var code: String?
  public var heading: String?
  public var faces: [KettuThemeFontFace]?

  public init(
    ui: String? = nil, prose: String? = nil, code: String? = nil,
    heading: String? = nil, faces: [KettuThemeFontFace]? = nil
  ) {
    self.ui = ui
    self.prose = prose
    self.code = code
    self.heading = heading
    self.faces = faces
  }

  public var hasAny: Bool {
    ui != nil || prose != nil || code != nil || heading != nil || !(faces ?? []).isEmpty
  }
}

public struct KettuThemeVariant: Codable, Hashable, Sendable {
  public var colors: [String: String]
  public var tokens: [String: KettuThemeTokenValue]?
  public var code: String?
  public var backgrounds: [String: KettuThemeBackground]?
  public var window: KettuThemeWindowStyle?
  public var icons: KettuThemeIcons?

  public init(
    colors: [String: String] = [:],
    tokens: [String: KettuThemeTokenValue]? = nil,
    code: String? = nil,
    backgrounds: [String: KettuThemeBackground]? = nil,
    window: KettuThemeWindowStyle? = nil,
    icons: KettuThemeIcons? = nil
  ) {
    self.colors = colors
    self.tokens = tokens
    self.code = code
    self.backgrounds = backgrounds
    self.window = window
    self.icons = icons
  }

  private enum CodingKeys: String, CodingKey {
    case colors, tokens, code, backgrounds, window, icons
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    colors = (try? c.decodeIfPresent([String: String].self, forKey: .colors)) ?? [:]
    tokens = try? c.decodeIfPresent([String: KettuThemeTokenValue].self, forKey: .tokens)
    code = try? c.decodeIfPresent(String.self, forKey: .code)
    backgrounds = try? c.decodeIfPresent([String: KettuThemeBackground].self, forKey: .backgrounds)
    window = try? c.decodeIfPresent(KettuThemeWindowStyle.self, forKey: .window)
    icons = try? c.decodeIfPresent(KettuThemeIcons.self, forKey: .icons)
  }

  /// Resolves token color strings with desktop fallback inheritance applied.
  public func resolvedColors() -> [String: String] {
    var resolved = colors
    for (token, from) in KettuThemeConstants.fallbacks {
      if resolved[token] == nil, let inherited = resolved[from] {
        resolved[token] = inherited
      }
    }
    return resolved
  }
}

public struct KettuThemeDefinition: Codable, Hashable, Sendable {
  public var format: Int?
  public var name: String
  public var author: String?
  public var version: String?
  public var license: String?
  public var description: String?
  public var preview: String?
  public var fonts: KettuThemeFonts?
  public var tokens: [String: KettuThemeTokenValue]?
  public var backgrounds: [String: KettuThemeBackground]?
  public var window: KettuThemeWindowStyle?
  public var icons: KettuThemeIcons?
  public var sounds: [String: String]?
  public var light: KettuThemeVariant?
  public var dark: KettuThemeVariant?

  public init(
    format: Int? = nil,
    name: String,
    author: String? = nil,
    version: String? = nil,
    license: String? = nil,
    description: String? = nil,
    preview: String? = nil,
    fonts: KettuThemeFonts? = nil,
    tokens: [String: KettuThemeTokenValue]? = nil,
    backgrounds: [String: KettuThemeBackground]? = nil,
    window: KettuThemeWindowStyle? = nil,
    icons: KettuThemeIcons? = nil,
    sounds: [String: String]? = nil,
    light: KettuThemeVariant? = KettuThemeVariant(),
    dark: KettuThemeVariant? = KettuThemeVariant()
  ) {
    self.format = format
    self.name = name
    self.author = author
    self.version = version
    self.license = license
    self.description = description
    self.preview = preview
    self.fonts = fonts
    self.tokens = tokens
    self.backgrounds = backgrounds
    self.window = window
    self.icons = icons
    self.sounds = sounds
    self.light = light
    self.dark = dark
  }

  private enum CodingKeys: String, CodingKey {
    case format, kettuTheme, name, author, version, license, description, preview,
      fonts, tokens, backgrounds, window, icons, sounds, light, dark
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    format =
      (try? c.decodeIfPresent(Int.self, forKey: .format))
      ?? (try? c.decodeIfPresent(Int.self, forKey: .kettuTheme))
    name = try c.decode(String.self, forKey: .name)
    author = try? c.decodeIfPresent(String.self, forKey: .author)
    version = try? c.decodeIfPresent(String.self, forKey: .version)
    license = try? c.decodeIfPresent(String.self, forKey: .license)
    description = try? c.decodeIfPresent(String.self, forKey: .description)
    preview = try? c.decodeIfPresent(String.self, forKey: .preview)
    fonts = try? c.decodeIfPresent(KettuThemeFonts.self, forKey: .fonts)
    tokens = try? c.decodeIfPresent([String: KettuThemeTokenValue].self, forKey: .tokens)
    backgrounds = try? c.decodeIfPresent([String: KettuThemeBackground].self, forKey: .backgrounds)
    window = try? c.decodeIfPresent(KettuThemeWindowStyle.self, forKey: .window)
    icons = try? c.decodeIfPresent(KettuThemeIcons.self, forKey: .icons)
    sounds = try? c.decodeIfPresent([String: String].self, forKey: .sounds)
    light = try? c.decodeIfPresent(KettuThemeVariant.self, forKey: .light)
    dark = try? c.decodeIfPresent(KettuThemeVariant.self, forKey: .dark)
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encodeIfPresent(format, forKey: .format)
    try c.encode(name, forKey: .name)
    try c.encodeIfPresent(author, forKey: .author)
    try c.encodeIfPresent(version, forKey: .version)
    try c.encodeIfPresent(license, forKey: .license)
    try c.encodeIfPresent(description, forKey: .description)
    try c.encodeIfPresent(preview, forKey: .preview)
    try c.encodeIfPresent(fonts, forKey: .fonts)
    try c.encodeIfPresent(tokens, forKey: .tokens)
    try c.encodeIfPresent(backgrounds, forKey: .backgrounds)
    try c.encodeIfPresent(window, forKey: .window)
    try c.encodeIfPresent(icons, forKey: .icons)
    try c.encodeIfPresent(sounds, forKey: .sounds)
    try c.encodeIfPresent(light, forKey: .light)
    try c.encodeIfPresent(dark, forKey: .dark)
  }

  /// Mode a single-mode theme pins while chosen, or nil when both (or neither) modes are defined.
  public var pinnedMode: KettuThemeMode? {
    if light != nil && dark == nil { return .light }
    if dark != nil && light == nil { return .dark }
    return nil
  }

  /// Color modes explicitly defined by this theme (both when omitted in a token-only v2 theme).
  public var supportedModes: [KettuThemeMode] {
    if let pinned = pinnedMode { return [pinned] }
    return [.light, .dark]
  }

  /// Variant for `mode`, falling back to the single defined variant for single-mode themes.
  public func variant(for mode: KettuThemeMode) -> KettuThemeVariant? {
    switch mode {
    case .light: light ?? dark
    case .dark: dark ?? light
    }
  }

  /// Resolved colors for `mode`, applying desktop fallback rules.
  public func resolvedColors(for mode: KettuThemeMode) -> [String: String] {
    variant(for: mode)?.resolvedColors() ?? [:]
  }

  /// Merges shared and variant-level value tokens for `mode`, with variant winning.
  public func resolvedTokens(for mode: KettuThemeMode) -> [String: KettuThemeTokenValue] {
    var merged = tokens ?? [:]
    if let variantTokens = variant(for: mode)?.tokens {
      for (key, value) in variantTokens { merged[key] = value }
    }
    return merged
  }

  /// Merges shared and variant-level backgrounds for `mode`, with variant winning per region.
  public func resolvedBackgrounds(for mode: KettuThemeMode) -> [KettuThemeBackgroundRegion: KettuThemeBackground] {
    var merged: [KettuThemeBackgroundRegion: KettuThemeBackground] = [:]
    if let shared = backgrounds {
      for (key, value) in shared {
        if let region = KettuThemeBackgroundRegion(rawValue: key) { merged[region] = value }
      }
    }
    if let own = variant(for: mode)?.backgrounds {
      for (key, value) in own {
        if let region = KettuThemeBackgroundRegion(rawValue: key) { merged[region] = value }
      }
    }
    return merged
  }

  /// Package-relative assets under `assets/` that iOS can apply (fonts, image backgrounds, sounds, preview).
  /// Desktop-only icon packs and video backgrounds are skipped to avoid unnecessary transfers.
  public var applicableAssetPaths: [String] {
    var paths: [String] = []
    var seen: Set<String> = []
    func add(_ raw: String?, predicate: (KettuThemeAssetKind) -> Bool) {
      guard let raw, let normalized = KettuThemePath.normalizeAssetPath(raw),
        let classified = KettuThemePath.classifyAsset(normalized),
        predicate(classified.kind),
        seen.insert(normalized).inserted
      else { return }
      paths.append(normalized)
    }

    if let faces = fonts?.faces {
      for face in faces {
        add(face.src) { $0 == .font }
      }
    }
    for map in [backgrounds, light?.backgrounds, dark?.backgrounds] {
      if let map {
        for bg in map.values {
          add(bg.src) { $0 == .image }
        }
      }
    }
    if let sounds {
      for sound in sounds.values {
        add(sound) { $0 == .audio }
      }
    }
    add(preview) { $0 == .image }
    return paths
  }

  /// Derives Marketplace theme part badges from this manifest, matching desktop `themePartsOf`.
  public func derivedParts(hasCss: Bool = false) -> [MarketThemePart] {
    var parts: [MarketThemePart] = []
    let hasColors = !(light?.colors ?? [:]).isEmpty || !(dark?.colors ?? [:]).isEmpty
    if hasColors { parts.append(.colors) }
    if fonts?.hasAny == true { parts.append(.fonts) }

    var allTokenKeys = Set((tokens ?? [:]).keys)
    allTokenKeys.formUnion((light?.tokens ?? [:]).keys)
    allTokenKeys.formUnion((dark?.tokens ?? [:]).keys)

    if window != nil || light?.window != nil || dark?.window != nil
      || allTokenKeys.contains(where: { Self.isShapeToken($0) })
    {
      parts.append(.shape)
    }
    if allTokenKeys.contains(where: { Self.isTypeToken($0) }) {
      parts.append(.type)
    }
    if allTokenKeys.contains(where: { Self.isDensityToken($0) }) {
      parts.append(.density)
    }
    if allTokenKeys.contains(where: { !Self.isShapeToken($0) && !Self.isTypeToken($0) && !Self.isDensityToken($0) }) {
      parts.append(.components)
    }
    let hasBg =
      !(backgrounds ?? [:]).isEmpty || !(light?.backgrounds ?? [:]).isEmpty || !(dark?.backgrounds ?? [:]).isEmpty
    if hasBg { parts.append(.background) }

    let hasIcons =
      icons?.hasFileIcons == true || light?.icons?.hasFileIcons == true || dark?.icons?.hasFileIcons == true
    if hasIcons { parts.append(.icons) }

    if !(sounds ?? [:]).isEmpty { parts.append(.sounds) }

    let hasCode =
      light?.code != nil || dark?.code != nil
      || (light?.colors.keys.contains(where: { $0.hasPrefix("syntax-") }) == true)
      || (dark?.colors.keys.contains(where: { $0.hasPrefix("syntax-") }) == true)
    if hasCode { parts.append(.code) }

    if hasCss { parts.append(.css) }
    return parts
  }

  private static func isShapeToken(_ key: String) -> Bool {
    key == "radius" || key.hasPrefix("radius-") || key == "hairline" || key.hasPrefix("border-width")
      || key.hasPrefix("elevation-") || key.hasPrefix("blur-")
  }

  private static func isTypeToken(_ key: String) -> Bool {
    key.hasPrefix("type-") || key.hasPrefix("line-height-") || key.hasPrefix("letter-spacing-")
      || key.hasPrefix("weight-")
  }

  private static func isDensityToken(_ key: String) -> Bool {
    let exact: Set<String> = [
      "spacing-scale", "row-height", "sidebar-row-height", "button-height", "card-header",
      "top-bar", "sheet-gap", "composer-min",
    ]
    return exact.contains(key) || key.hasPrefix("control-height")
  }
}

/// Marketplace origin recorded for a theme installed from the Kettu Marketplace.
public struct ThemeMarketplaceSource: Codable, Hashable, Sendable {
  public var listingId: String
  public var version: String
  public var handle: String?
  public var official: Bool?

  public init(listingId: String, version: String, handle: String? = nil, official: Bool? = nil) {
    self.listingId = listingId
    self.version = version
    self.handle = handle
    self.official = official
  }
}

public struct InstalledThemePlugin: Codable, Hashable, Sendable {
  public var id: String
  public var title: String

  public init(id: String, title: String) {
    self.id = id
    self.title = title
  }
}

public struct InstalledTheme: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var theme: KettuThemeDefinition
  public var ignored: [String]
  public var catalog: String?
  public var marketplace: ThemeMarketplaceSource?
  public var plugin: InstalledThemePlugin?
  public var hasCss: Bool?
  public var assets: [String]?

  public init(
    id: String,
    theme: KettuThemeDefinition,
    ignored: [String] = [],
    catalog: String? = nil,
    marketplace: ThemeMarketplaceSource? = nil,
    plugin: InstalledThemePlugin? = nil,
    hasCss: Bool? = nil,
    assets: [String]? = nil
  ) {
    self.id = id
    self.theme = theme
    self.ignored = ignored
    self.catalog = catalog
    self.marketplace = marketplace
    self.plugin = plugin
    self.hasCss = hasCss
    self.assets = assets
  }

  private enum CodingKeys: String, CodingKey {
    case id, theme, ignored, catalog, marketplace, plugin, hasCss, assets
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    theme = try c.decode(KettuThemeDefinition.self, forKey: .theme)
    ignored = (try? c.decodeIfPresent([String].self, forKey: .ignored)) ?? []
    catalog = try? c.decodeIfPresent(String.self, forKey: .catalog)
    marketplace = try? c.decodeIfPresent(ThemeMarketplaceSource.self, forKey: .marketplace)
    plugin = try? c.decodeIfPresent(InstalledThemePlugin.self, forKey: .plugin)
    hasCss = try? c.decodeIfPresent(Bool.self, forKey: .hasCss)
    assets = try? c.decodeIfPresent([String].self, forKey: .assets)
  }

  public var isPluginProvided: Bool { plugin != nil }
  public var isRemovable: Bool { plugin == nil && id != KettuThemeConstants.builtinId }
}

public struct ThemeFileError: Codable, Hashable, Sendable, Error {
  public var code: String
  public var path: String?
  public var variant: String?
  public var file: String?
  public var line: Int?
  public var asset: String?
  public var rule: String?

  public init(
    code: String,
    path: String? = nil,
    variant: String? = nil,
    file: String? = nil,
    line: Int? = nil,
    asset: String? = nil,
    rule: String? = nil
  ) {
    self.code = code
    self.path = path
    self.variant = variant
    self.file = file
    self.line = line
    self.asset = asset
    self.rule = rule
  }
}

public struct ThemeLoadFailure: Codable, Hashable, Sendable {
  public var code: String
  public var error: ThemeFileError?

  public init(code: String, error: ThemeFileError? = nil) {
    self.code = code
    self.error = error
  }
}

public struct FailedThemeEntry: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var failure: ThemeLoadFailure
  public var marketplace: ThemeMarketplaceSource?

  public init(id: String, failure: ThemeLoadFailure, marketplace: ThemeMarketplaceSource? = nil) {
    self.id = id
    self.failure = failure
    self.marketplace = marketplace
  }
}

public struct FailedPluginTheme: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var plugin: InstalledThemePlugin
  public var failure: ThemeLoadFailure

  public init(id: String, plugin: InstalledThemePlugin, failure: ThemeLoadFailure) {
    self.id = id
    self.plugin = plugin
    self.failure = failure
  }
}

public struct HostThemes: Codable, Hashable, Sendable {
  public var installed: [InstalledTheme]
  public var failed: [FailedThemeEntry]
  public var failedPlugins: [FailedPluginTheme]

  public static let empty = HostThemes(installed: [], failed: [], failedPlugins: [])

  public init(
    installed: [InstalledTheme] = [],
    failed: [FailedThemeEntry] = [],
    failedPlugins: [FailedPluginTheme] = []
  ) {
    self.installed = installed
    self.failed = failed
    self.failedPlugins = failedPlugins
  }

  private enum CodingKeys: String, CodingKey { case installed, failed, failedPlugins }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    installed = (try? c.decodeIfPresent([InstalledTheme].self, forKey: .installed)) ?? []
    failed = (try? c.decodeIfPresent([FailedThemeEntry].self, forKey: .failed)) ?? []
    failedPlugins = (try? c.decodeIfPresent([FailedPluginTheme].self, forKey: .failedPlugins)) ?? []
  }
}

/// Binary asset payload returned by `themes.asset`.
public struct ThemeAssetResponse: Codable, Hashable, Sendable {
  public var mimeType: String
  public var dataBase64: String

  public init(mimeType: String, dataBase64: String) {
    self.mimeType = mimeType
    self.dataBase64 = dataBase64
  }

  public var decodedData: Data? {
    Data(base64Encoded: dataBase64)
  }
}

public struct CatalogThemePreview: Codable, Hashable, Sendable {
  public var light: [String: String]
  public var dark: [String: String]

  public init(light: [String: String] = [:], dark: [String: String] = [:]) {
    self.light = light
    self.dark = dark
  }

  private enum CodingKeys: String, CodingKey { case light, dark }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    light = (try? c.decodeIfPresent([String: String].self, forKey: .light)) ?? [:]
    dark = (try? c.decodeIfPresent([String: String].self, forKey: .dark)) ?? [:]
  }
}

public struct CatalogTheme: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var name: String
  public var author: String
  public var version: String
  public var license: String
  public var preview: CatalogThemePreview
  public var action: String

  public init(
    id: String, name: String, author: String, version: String, license: String,
    preview: CatalogThemePreview = CatalogThemePreview(), action: String = "install"
  ) {
    self.id = id
    self.name = name
    self.author = author
    self.version = version
    self.license = license
    self.preview = preview
    self.action = action
  }
}

public struct ThemeCatalogState: Codable, Hashable, Sendable {
  public var status: String
  public var themes: [CatalogTheme]

  public var isOK: Bool { status == "ok" }

  public init(status: String, themes: [CatalogTheme] = []) {
    self.status = status
    self.themes = themes
  }

  private enum CodingKeys: String, CodingKey { case status, themes }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    status = try c.decode(String.self, forKey: .status)
    themes = (try? c.decodeIfPresent([CatalogTheme].self, forKey: .themes)) ?? []
  }
}

public struct ThemeInstallResponse: Codable, Hashable, Sendable {
  /// `installed`, `conflict`, `failed`, or `cancelled`.
  public var status: String
  public var id: String?
  public var ignored: [String]
  public var show: Bool?
  public var token: String?
  public var name: String?
  public var installedName: String?
  public var file: String?
  public var error: ThemeFileError?

  public init(
    status: String, id: String? = nil, ignored: [String] = [], show: Bool? = nil,
    token: String? = nil, name: String? = nil, installedName: String? = nil,
    file: String? = nil, error: ThemeFileError? = nil
  ) {
    self.status = status
    self.id = id
    self.ignored = ignored
    self.show = show
    self.token = token
    self.name = name
    self.installedName = installedName
    self.file = file
    self.error = error
  }

  private enum CodingKeys: String, CodingKey {
    case status, id, ignored, show, token, name, installedName, file, error
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    status = try c.decode(String.self, forKey: .status)
    id = try? c.decodeIfPresent(String.self, forKey: .id)
    ignored = (try? c.decodeIfPresent([String].self, forKey: .ignored)) ?? []
    show = try? c.decodeIfPresent(Bool.self, forKey: .show)
    token = try? c.decodeIfPresent(String.self, forKey: .token)
    name = try? c.decodeIfPresent(String.self, forKey: .name)
    installedName = try? c.decodeIfPresent(String.self, forKey: .installedName)
    file = try? c.decodeIfPresent(String.self, forKey: .file)
    error = try? c.decodeIfPresent(ThemeFileError.self, forKey: .error)
  }
}

// MARK: Marketplace Theme Summary

/// What parts a Marketplace theme listing customizes (`MARKET_THEME_PARTS`).
public enum MarketThemePart: String, Codable, Hashable, Sendable, CaseIterable {
  case colors
  case fonts
  case shape
  case type
  case density
  case components
  case background
  case icons
  case sounds
  case code
  case css

  /// Whether iOS ignores this desktop-only theme part.
  public var isDesktopOnlyOnIOS: Bool {
    switch self {
    case .css, .icons: true
    default: false
    }
  }
}

/// Summary carried on Marketplace `theme` listings so cards and detail pages render
/// light/dark swatches, preview images, included parts, contrast warnings, and CSS notes
/// without downloading the full theme package.
public struct MarketThemeSummary: Codable, Hashable, Sendable {
  public var modes: [KettuThemeMode]
  public var preview: [String: [String: String]]
  public var image: MarketIcon?
  public var parts: [MarketThemePart]
  public var contrast: [String: Int]
  public var css: Bool

  public init(
    modes: [KettuThemeMode] = [.light, .dark],
    preview: [String: [String: String]] = [:],
    image: MarketIcon? = nil,
    parts: [MarketThemePart] = [],
    contrast: [String: Int] = [:],
    css: Bool = false
  ) {
    self.modes = modes
    self.preview = preview
    self.image = image
    self.parts = parts
    self.contrast = contrast
    self.css = css
  }

  private enum CodingKeys: String, CodingKey {
    case modes, preview, image, parts, contrast, css
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    if let rawModes = try? c.decodeIfPresent([String].self, forKey: .modes) {
      var parsed: [KettuThemeMode] = []
      for raw in rawModes {
        if let mode = KettuThemeMode(rawValue: raw), !parsed.contains(mode) {
          parsed.append(mode)
        }
      }
      modes = parsed.isEmpty ? [.light, .dark] : parsed
    } else {
      modes = [.light, .dark]
    }
    preview = (try? c.decodeIfPresent([String: [String: String]].self, forKey: .preview)) ?? [:]
    image = MarketIconDecoder.decodeIcon(from: c, forKey: .image)
    if let rawParts = try? c.decodeIfPresent([String].self, forKey: .parts) {
      var parsed: [MarketThemePart] = []
      for raw in rawParts {
        if let part = MarketThemePart(rawValue: raw), !parsed.contains(part) {
          parsed.append(part)
        }
      }
      parts = parsed
    } else {
      parts = []
    }
    contrast = (try? c.decodeIfPresent([String: Int].self, forKey: .contrast)) ?? [:]
    css = (try? c.decodeIfPresent(Bool.self, forKey: .css)) ?? false
  }

  public var pinnedMode: KettuThemeMode? {
    modes.count == 1 ? modes.first : nil
  }

  public var supportsLight: Bool { modes.contains(.light) }
  public var supportsDark: Bool { modes.contains(.dark) }

  public func previewColors(for mode: KettuThemeMode) -> [String: String] {
    if let direct = preview[mode.rawValue] { return direct }
    if let firstMode = modes.first, let fallback = preview[firstMode.rawValue] { return fallback }
    return [:]
  }

  public var lightContrastIssues: Int { max(0, contrast["light"] ?? 0) }
  public var darkContrastIssues: Int { max(0, contrast["dark"] ?? 0) }
  public var totalContrastIssues: Int { lightContrastIssues + darkContrastIssues }
}

// MARK: CSS Color and Gradient Parser

/// sRGB color channels in `0...1` parsed from theme CSS tokens (`#hex`, `rgb()`, `hsl()`,
/// `oklch()`, `oklab()`, `transparent`, and CSS gradient fallback first-stop colors).
public struct ThemeColorRGBA: Hashable, Sendable {
  public var r: Double
  public var g: Double
  public var b: Double
  public var a: Double

  public init(r: Double, g: Double, b: Double, a: Double = 1) {
    self.r = min(1, max(0, r))
    self.g = min(1, max(0, g))
    self.b = min(1, max(0, b))
    self.a = min(1, max(0, a))
  }

  public static func parse(_ raw: String) -> ThemeColorRGBA? {
    let source = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if source == "transparent" { return ThemeColorRGBA(r: 0, g: 0, b: 0, a: 0) }

    if source.hasPrefix("#") {
      let hex = String(source.dropFirst())
      guard [3, 4, 6, 8].contains(hex.count), hex.allSatisfy(\.isHexDigit) else { return nil }
      let full = hex.count <= 4 ? hex.flatMap { [$0, $0] }.map(String.init).joined() : hex
      func byte(_ offset: Int) -> Double {
        let start = full.index(full.startIndex, offsetBy: offset)
        let end = full.index(start, offsetBy: 2)
        return Double(Int(full[start..<end], radix: 16) ?? 0) / 255.0
      }
      return ThemeColorRGBA(r: byte(0), g: byte(2), b: byte(4), a: full.count == 8 ? byte(6) : 1)
    }

    guard let open = source.firstIndex(of: "("), source.hasSuffix(")") else { return nil }
    let name = String(source[..<open])
    guard ["rgb", "rgba", "hsl", "hsla", "oklch", "oklab"].contains(name) else { return nil }
    let args = String(source[source.index(after: open)..<source.index(before: source.endIndex)])

    var parts: [String]
    var alphaPart: String?
    if args.contains(",") {
      if args.contains("/") { return nil }
      parts = args.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
      if parts.count == 4 { alphaPart = parts.removeLast() }
    } else {
      let slashSplit = args.split(separator: "/", omittingEmptySubsequences: false)
      if slashSplit.count > 2 { return nil }
      parts = slashSplit[0].split(whereSeparator: \.isWhitespace).map(String.init)
      if slashSplit.count == 2 { alphaPart = slashSplit[1].trimmingCharacters(in: .whitespaces) }
    }
    guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty }) else { return nil }
    guard let x = parseComponent(parts[0]), let y = parseComponent(parts[1]), let z = parseComponent(parts[2]) else {
      return nil
    }
    let alphaComp = alphaPart.map(parseComponent) ?? (1.0, "")
    guard let alphaComp, let alpha = amount(alphaComp, range: 1) else { return nil }

    switch name {
    case "rgb", "rgba":
      guard let r = amount(x, range: 255), let g = amount(y, range: 255), let b = amount(z, range: 255) else {
        return nil
      }
      return ThemeColorRGBA(r: r / 255.0, g: g / 255.0, b: b / 255.0, a: alpha)
    case "hsl", "hsla":
      guard let h = hue(x) else { return nil }
      let s = y.unit.isEmpty ? y.value / 100.0 : amount(y, range: 1)
      let l = z.unit.isEmpty ? z.value / 100.0 : amount(z, range: 1)
      guard let s, let l else { return nil }
      return fromHSL(h: h, s: min(1, max(0, s)), l: min(1, max(0, l)), alpha: alpha)
    case "oklch":
      guard let lightness = amount(x, range: 1), let chroma = amount(y, range: 0.4), let angle = hue(z) else {
        return nil
      }
      let rad = angle * .pi / 180.0
      return fromOklab(l: lightness, a: chroma * cos(rad), b: chroma * sin(rad), alpha: alpha)
    case "oklab":
      guard let lightness = amount(x, range: 1), let a = amount(y, range: 0.4), let b = amount(z, range: 0.4) else {
        return nil
      }
      return fromOklab(l: lightness, a: a, b: b, alpha: alpha)
    default:
      return nil
    }
  }

  /// Parses a CSS color or extracts the first valid stop color from a safe CSS gradient
  /// (`linear-gradient`, `radial-gradient`, `conic-gradient` and repeating variants).
  public static func parseOrGradientFallback(_ raw: String) -> ThemeColorRGBA? {
    if let direct = parse(raw) { return direct }
    return gradientFallbackColor(raw)
  }

  /// Validates a safe CSS gradient and returns its first color stop, or nil if invalid.
  public static func gradientFallbackColor(_ raw: String) -> ThemeColorRGBA? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.count <= 512 else { return nil }
    let lower = trimmed.lowercased()
    if lower.contains(";") || lower.contains("{") || lower.contains("}") || lower.contains("\\")
      || lower.contains("/*") || lower.contains("url(") || lower.contains("var(")
    {
      return nil
    }
    let prefixes = [
      ("repeating-linear-gradient(", "linear"),
      ("repeating-radial-gradient(", "radial"),
      ("repeating-conic-gradient(", "conic"),
      ("linear-gradient(", "linear"),
      ("radial-gradient(", "radial"),
      ("conic-gradient(", "conic"),
    ]
    guard let match = prefixes.first(where: { lower.hasPrefix($0.0) }), lower.hasSuffix(")") else {
      return nil
    }
    let innerStart = trimmed.index(trimmed.startIndex, offsetBy: match.0.count)
    let innerEnd = trimmed.index(before: trimmed.endIndex)
    let inner = String(trimmed[innerStart..<innerEnd])
    guard let args = splitTopLevelCommas(inner), args.count >= 2, args.allSatisfy({ !$0.isEmpty }) else {
      return nil
    }
    let isConic = match.1 == "conic"
    var startIndex = 0
    if parseGradientStop(args[0], conic: isConic) == nil {
      guard isValidGradientLead(kind: match.1, raw: args[0]) else { return nil }
      startIndex = 1
    }
    let stops = args[startIndex...]
    guard stops.count >= 2 else { return nil }
    var firstColor: ThemeColorRGBA?
    for stop in stops {
      guard let color = parseGradientStop(stop, conic: isConic) else { return nil }
      if firstColor == nil { firstColor = color }
    }
    return firstColor
  }

  private static func splitTopLevelCommas(_ input: String) -> [String]? {
    var parts: [String] = []
    var depth = 0
    var current = ""
    for ch in input {
      if ch == "(" {
        depth += 1
        if depth > 1 { return nil }
        current.append(ch)
      } else if ch == ")" {
        depth -= 1
        if depth < 0 { return nil }
        current.append(ch)
      } else if ch == "," && depth == 0 {
        parts.append(current.trimmingCharacters(in: .whitespacesAndNewlines))
        current = ""
      } else {
        current.append(ch)
      }
    }
    guard depth == 0 else { return nil }
    parts.append(current.trimmingCharacters(in: .whitespacesAndNewlines))
    return parts
  }

  private static func splitTopLevelSpaces(_ input: String) -> [String]? {
    var tokens: [String] = []
    var depth = 0
    var current = ""
    for ch in input {
      if ch == "(" {
        depth += 1
        if depth > 1 { return nil }
        current.append(ch)
      } else if ch == ")" {
        depth -= 1
        if depth < 0 { return nil }
        current.append(ch)
      } else if ch.isWhitespace && depth == 0 {
        if !current.isEmpty {
          tokens.append(current)
          current = ""
        }
      } else {
        current.append(ch)
      }
    }
    guard depth == 0 else { return nil }
    if !current.isEmpty { tokens.append(current) }
    return tokens
  }

  private static func parseGradientStop(_ raw: String, conic: Bool) -> ThemeColorRGBA? {
    guard let tokens = splitTopLevelSpaces(raw), (1...3).contains(tokens.count) else { return nil }
    guard let color = parse(tokens[0]) else { return nil }
    for idx in 1..<tokens.count {
      if !isValidStopPosition(tokens[idx], conic: conic) { return nil }
    }
    return color
  }

  private static func isValidStopPosition(_ raw: String, conic: Bool) -> Bool {
    let lower = raw.lowercased()
    if lower == "0" { return true }
    let units = conic ? ["%", "deg", "rad", "grad", "turn"] : ["%", "px"]
    for unit in units where lower.hasSuffix(unit) {
      let num = String(lower.dropLast(unit.count))
      return Double(num)?.isFinite == true
    }
    return false
  }

  private static func isValidAngleToken(_ raw: String) -> Bool {
    let lower = raw.lowercased()
    if lower == "0" { return true }
    for unit in ["deg", "rad", "grad", "turn"] where lower.hasSuffix(unit) {
      let num = String(lower.dropLast(unit.count))
      return Double(num)?.isFinite == true
    }
    return false
  }

  private static func isValidGradientLead(kind: String, raw: String) -> Bool {
    guard let tokens = splitTopLevelSpaces(raw.lowercased()), !tokens.isEmpty else { return false }
    let horizontal: Set<String> = ["left", "right"]
    let vertical: Set<String> = ["top", "bottom"]
    let radialPos: Set<String> = ["left", "center", "right", "top", "bottom"]
    let radialShapes: Set<String> = ["circle", "ellipse"]
    let radialExtents: Set<String> = ["closest-side", "closest-corner", "farthest-side", "farthest-corner"]

    func validAt(_ slice: ArraySlice<String>) -> Bool {
      guard (1...2).contains(slice.count) else { return false }
      return slice.allSatisfy { radialPos.contains($0) || isValidStopPosition($0, conic: false) }
    }

    switch kind {
    case "linear":
      if tokens.count == 1 { return isValidAngleToken(tokens[0]) }
      guard tokens[0] == "to", tokens.count <= 3 else { return false }
      if tokens.count == 2 { return horizontal.contains(tokens[1]) || vertical.contains(tokens[1]) }
      return (horizontal.contains(tokens[1]) && vertical.contains(tokens[2]))
        || (vertical.contains(tokens[1]) && horizontal.contains(tokens[2]))
    case "radial":
      let atIdx = tokens.firstIndex(of: "at")
      let head = atIdx.map { Array(tokens[..<$0]) } ?? tokens
      if let atIdx, !validAt(tokens[(atIdx + 1)...]) { return false }
      if head.isEmpty { return atIdx == 0 }
      guard head.count <= 2 else { return false }
      var sawShape = false
      var sawExtent = false
      for tok in head {
        if radialShapes.contains(tok) && !sawShape {
          sawShape = true
        } else if radialExtents.contains(tok) && !sawExtent {
          sawExtent = true
        } else {
          return false
        }
      }
      return true
    case "conic":
      var idx = 0
      if tokens[idx] == "from" {
        idx += 1
        guard idx < tokens.count, isValidAngleToken(tokens[idx]) else { return false }
        idx += 1
      }
      if idx < tokens.count, tokens[idx] == "at" {
        return validAt(tokens[(idx + 1)...])
      }
      return idx > 0 && idx == tokens.count
    default:
      return false
    }
  }

  private static func parseComponent(_ part: String) -> (value: Double, unit: String)? {
    if part == "none" { return (0, "") }
    let units = ["deg", "rad", "grad", "turn", "%"]
    for unit in units where part.hasSuffix(unit) {
      let numStr = String(part.dropLast(unit.count))
      if let value = Double(numStr), value.isFinite { return (value, unit) }
      return nil
    }
    guard let value = Double(part), value.isFinite else { return nil }
    return (value, "")
  }

  private static func amount(_ part: (value: Double, unit: String), range: Double) -> Double? {
    if part.unit == "%" { return (part.value / 100.0) * range }
    return part.unit.isEmpty ? part.value : nil
  }

  private static func hue(_ part: (value: Double, unit: String)) -> Double? {
    guard part.unit != "%" else { return nil }
    let factor: Double
    switch part.unit {
    case "", "deg": factor = 1
    case "rad": factor = 180.0 / .pi
    case "grad": factor = 0.9
    case "turn": factor = 360.0
    default: return nil
    }
    return ((part.value * factor).truncatingRemainder(dividingBy: 360.0) + 360.0).truncatingRemainder(dividingBy: 360.0)
  }

  private static func encodeSRGB(_ linear: Double) -> Double {
    let c = min(1, max(0, linear))
    return c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1.0 / 2.4) - 0.055
  }

  private static func fromOklab(l: Double, a: Double, b: Double, alpha: Double) -> ThemeColorRGBA {
    let l_ = pow(l + 0.3963377774 * a + 0.2158037573 * b, 3)
    let m_ = pow(l - 0.1055613458 * a - 0.0638541728 * b, 3)
    let s_ = pow(l - 0.0894841775 * a - 1.291485548 * b, 3)
    return ThemeColorRGBA(
      r: encodeSRGB(4.0767416621 * l_ - 3.3077115913 * m_ + 0.2309699292 * s_),
      g: encodeSRGB(-1.2684380046 * l_ + 2.6097574011 * m_ - 0.3413193965 * s_),
      b: encodeSRGB(-0.0041960863 * l_ - 0.7034186147 * m_ + 1.707614701 * s_),
      a: alpha)
  }

  private static func fromHSL(h: Double, s: Double, l: Double, alpha: Double) -> ThemeColorRGBA {
    func channel(_ n: Double) -> Double {
      let k = (n + h / 30.0).truncatingRemainder(dividingBy: 12.0)
      return l - s * min(l, 1 - l) * max(-1, min(k - 3, 9 - k, 1))
    }
    return ThemeColorRGBA(r: channel(0), g: channel(8), b: channel(4), a: alpha)
  }
}
