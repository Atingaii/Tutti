import Foundation

// Format 1 and format 2 Kettu theme package path validation, manifest parsing, asset classification,
// token/radius/font/background/sound resolution, and single-mode color scheme pinning.

public enum KettuThemeAssetKind: String, Codable, Hashable, Sendable {
  case image
  case svg
  case video
  case font
  case audio
  case code
}

/// Safe package path helpers matching desktop `src/shared/theme-paths.ts` and `src/shared/theme-package.ts`.
public enum KettuThemePath {
  private static let windowsReserved: Set<String> = [
    "con", "prn", "aux", "nul",
    "com1", "com2", "com3", "com4", "com5", "com6", "com7", "com8", "com9",
    "lpt1", "lpt2", "lpt3", "lpt4", "lpt5", "lpt6", "lpt7", "lpt8", "lpt9",
  ]
  private static let imageExtensions: Set<String> = [".png", ".jpg", ".jpeg", ".webp", ".gif", ".avif"]
  private static let videoExtensions: Set<String> = [".mp4", ".webm"]
  private static let fontExtensions: Set<String> = [".woff2", ".ttf", ".otf"]
  private static let coreTextFontExtensions: Set<String> = [".ttf", ".otf"]
  private static let disallowedFontExtensions: Set<String> = [".woff", ".eot", ".ttc", ".dfont"]
  private static let audioExtensions: Set<String> = [".wav", ".mp3", ".ogg", ".m4a", ".flac"]
  private static let iOSPlayableAudioExtensions: Set<String> = [".wav", ".mp3", ".m4a", ".flac", ".aiff", ".caf"]
  private static let notificationSoundExtensions: Set<String> = [".wav", ".aiff", ".caf"]

  public static func isValidThemeId(_ id: String) -> Bool {
    guard !id.isEmpty, id.count <= 64 else { return false }
    let bytes = Array(id.utf8)
    guard let first = bytes.first, isAsciiLowerAlphaNum(first) else { return false }
    return bytes.allSatisfy { isAsciiLowerAlphaNum($0) || $0 == UInt8(ascii: "-") }
  }

  public static func themeSlug(_ name: String) -> String {
    let folded = name.decomposedStringWithCompatibilityMapping.lowercased()
    var result = ""
    var lastWasDash = false
    for scalar in folded.unicodeScalars {
      if (scalar.value >= 97 && scalar.value <= 122) || (scalar.value >= 48 && scalar.value <= 57) {
        result.append(Character(scalar))
        lastWasDash = false
      } else if !result.isEmpty && !lastWasDash {
        result.append("-")
        lastWasDash = true
      }
    }
    while result.hasSuffix("-") { result.removeLast() }
    if result.count > 48 {
      result = String(result.prefix(48))
      while result.hasSuffix("-") { result.removeLast() }
    }
    return result
  }

  public static func safePackagePath(_ file: String) -> Bool {
    guard !file.isEmpty, file.count <= 512 else { return false }
    for scalar in file.unicodeScalars {
      if scalar.properties.generalCategory == .control { return false }
      switch scalar {
      case "\\", ":", "*", "?", "\"", "<", ">", "|": return false
      default: break
      }
    }
    let parts = file.split(separator: "/", omittingEmptySubsequences: false)
    for part in parts {
      if part.isEmpty || part == "." || part == ".." { return false }
      if part.hasSuffix(".") || part.hasSuffix(" ") { return false }
      let stem = part.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
      if windowsReserved.contains(stem.lowercased()) { return false }
    }
    return true
  }

  public static func normalizeAssetPath(_ raw: String) -> String? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    if hasURLScheme(trimmed) { return nil }
    if trimmed.hasPrefix("//") || trimmed.hasPrefix("/") || trimmed.hasPrefix("\\") { return nil }
    if trimmed.contains("?") || trimmed.contains("#") || trimmed.contains("\\") { return nil }
    let withoutDot = trimmed.hasPrefix("./") ? String(trimmed.dropFirst(2)) : trimmed
    guard withoutDot.hasPrefix("assets/") else { return nil }
    return safePackagePath(withoutDot) ? withoutDot : nil
  }

  public static func fileExtension(of path: String) -> String {
    let name = path.split(separator: "/").last.map(String.init) ?? path
    guard let dot = name.lastIndex(of: "."), dot > name.startIndex else { return "" }
    return String(name[dot...]).lowercased()
  }

  public static func classifyAsset(_ path: String) -> (kind: KettuThemeAssetKind, ext: String)? {
    let ext = fileExtension(of: path)
    if disallowedFontExtensions.contains(ext) { return nil }
    if imageExtensions.contains(ext) { return (.image, ext) }
    if ext == ".svg" { return (.svg, ext) }
    if videoExtensions.contains(ext) { return (.video, ext) }
    if fontExtensions.contains(ext) { return (.font, ext) }
    if audioExtensions.contains(ext) { return (.audio, ext) }
    if ext == ".json" { return (.code, ext) }
    return nil
  }

  public static func isDisallowedFont(_ path: String) -> Bool {
    disallowedFontExtensions.contains(fileExtension(of: path))
  }

  public static func isCoreTextRegisterableFont(_ path: String) -> Bool {
    coreTextFontExtensions.contains(fileExtension(of: path))
  }

  public static func isSupportedBackgroundImage(_ path: String) -> Bool {
    imageExtensions.contains(fileExtension(of: path))
  }

  public static func isPlayableAudioOnIOS(_ path: String) -> Bool {
    iOSPlayableAudioExtensions.contains(fileExtension(of: path))
  }

  public static func isNotificationSoundCompatible(_ path: String) -> Bool {
    notificationSoundExtensions.contains(fileExtension(of: path))
  }

  public static func maxBytes(for kind: KettuThemeAssetKind) -> Int {
    switch kind {
    case .image: KettuThemeConstants.maxImageBytes
    case .svg: KettuThemeConstants.maxSvgBytes
    case .video: KettuThemeConstants.maxVideoBytes
    case .font: KettuThemeConstants.maxFontBytes
    case .audio: KettuThemeConstants.maxAudioBytes
    case .code: KettuThemeConstants.maxCodeBytes
    }
  }

  public static func validAssetMagic(kind: KettuThemeAssetKind, ext: String, data: Data) -> Bool {
    let bytes = [UInt8](data.prefix(64))
    switch kind {
    case .image:
      switch ext {
      case ".png":
        return data.count >= 24 && bytes.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
      case ".jpg", ".jpeg":
        return data.count >= 4 && bytes.starts(with: [0xFF, 0xD8, 0xFF])
      case ".gif":
        return data.count >= 6
          && (bytes.starts(with: Array("GIF87a".utf8)) || bytes.starts(with: Array("GIF89a".utf8)))
      case ".webp":
        return data.count >= 12 && bytes.starts(with: Array("RIFF".utf8))
          && bytes.count >= 12 && Array(bytes[8..<12]) == Array("WEBP".utf8)
      case ".avif":
        return data.count >= 12 && Array(bytes[4..<8]) == Array("ftyp".utf8)
      default:
        return false
      }
    case .font:
      switch ext {
      case ".woff2":
        return data.count >= 4 && bytes.starts(with: Array("wOF2".utf8))
      case ".ttf":
        return data.count >= 4
          && (bytes.starts(with: [0x00, 0x01, 0x00, 0x00]) || bytes.starts(with: Array("true".utf8)))
      case ".otf":
        return data.count >= 4 && bytes.starts(with: Array("OTTO".utf8))
      default:
        return false
      }
    case .audio:
      switch ext {
      case ".wav":
        return data.count >= 12 && bytes.starts(with: Array("RIFF".utf8))
          && Array(bytes[8..<12]) == Array("WAVE".utf8)
      case ".mp3":
        return data.count >= 3
          && (bytes.starts(with: Array("ID3".utf8)) || (bytes[0] == 0xFF && (bytes[1] & 0xE0) == 0xE0))
      case ".ogg":
        return data.count >= 4 && bytes.starts(with: Array("OggS".utf8))
      case ".m4a":
        return data.count >= 8 && Array(bytes[4..<8]) == Array("ftyp".utf8)
      case ".flac":
        return data.count >= 4 && bytes.starts(with: Array("fLaC".utf8))
      default:
        return false
      }
    case .video:
      return data.count >= 8
    case .svg, .code:
      return !data.isEmpty
    }
  }

  private static func isAsciiLowerAlphaNum(_ byte: UInt8) -> Bool {
    (byte >= 97 && byte <= 122) || (byte >= 48 && byte <= 57)
  }

  private static func hasURLScheme(_ raw: String) -> Bool {
    guard let colon = raw.firstIndex(of: ":"), colon > raw.startIndex else { return false }
    let scheme = raw[..<colon]
    guard let first = scheme.first, first.isASCII, first.isLetter else { return false }
    return scheme.allSatisfy { ch in
      ch.isASCII && (ch.isLetter || ch.isNumber || ch == "+" || ch == "." || ch == "-")
    }
  }
}

// MARK: Value Token Specifications

public enum KettuThemeValueTokenSpec: Hashable, Sendable {
  case length(min: Double, max: Double, defaultValue: Double)
  case number(min: Double, max: Double, defaultValue: Double)
  case enumValues([String], defaultValue: String)
  case shadow(defaultValue: String)

  /// Non-color value token specifications matching desktop `src/shared/theme-tokens.ts`.
  public static let all: [String: KettuThemeValueTokenSpec] = [
    // Shape: radius
    "radius": .length(min: 0, max: 24, defaultValue: 6),
    "radius-xs": .length(min: 0, max: 12, defaultValue: 2),
    "radius-sm": .length(min: 0, max: 16, defaultValue: 4.2),
    "radius-md": .length(min: 0, max: 18, defaultValue: 4.8),
    "radius-lg": .length(min: 0, max: 24, defaultValue: 6),
    "radius-tile": .length(min: 0, max: 24, defaultValue: 7.2),
    "radius-xl": .length(min: 0, max: 28, defaultValue: 9.6),
    "radius-2xl": .length(min: 0, max: 32, defaultValue: 12),
    "radius-card": .length(min: 0, max: 32, defaultValue: 12),
    "radius-modal": .length(min: 0, max: 32, defaultValue: 12),
    "radius-dialog": .length(min: 0, max: 32, defaultValue: 12),
    "radius-segments": .length(min: 0, max: 24, defaultValue: 8),
    "radius-segment": .length(min: 0, max: 20, defaultValue: 6),
    "radius-pill": .length(min: 0, max: 9999, defaultValue: 9999),
    // Borders
    "hairline": .length(min: 0, max: 3, defaultValue: 1),
    "border-width": .length(min: 0, max: 4, defaultValue: 1),
    "border-width-strong": .length(min: 0, max: 4, defaultValue: 1.5),
    "border-width-focus": .length(min: 0, max: 4, defaultValue: 1.5),
    // Elevation
    "elevation-card": .shadow(defaultValue: "none"),
    "elevation-control": .shadow(defaultValue: "none"),
    "elevation-control-hover": .shadow(defaultValue: "none"),
    "elevation-raised": .shadow(defaultValue: "none"),
    "elevation-float": .shadow(defaultValue: "none"),
    "elevation-popover": .shadow(defaultValue: "none"),
    "elevation-dialog": .shadow(defaultValue: "none"),
    "elevation-toast": .shadow(defaultValue: "none"),
    "elevation-primary": .shadow(defaultValue: "none"),
    "elevation-thumb": .shadow(defaultValue: "none"),
    "elevation-sunk": .shadow(defaultValue: "none"),
    "elevation-sheet": .shadow(defaultValue: "none"),
    "elevation-tray-pop": .shadow(defaultValue: "none"),
    "elevation-attention": .shadow(defaultValue: "none"),
    // Blur
    "blur-surface": .length(min: 0, max: 40, defaultValue: 0),
    "blur-sidebar": .length(min: 0, max: 40, defaultValue: 0),
    "blur-overlay": .length(min: 0, max: 40, defaultValue: 0),
    "blur-subtle": .length(min: 0, max: 40, defaultValue: 6),
    "blur-medium": .length(min: 0, max: 40, defaultValue: 12),
    "blur-strong": .length(min: 0, max: 40, defaultValue: 18),
    // Typography ratios (base text size stays user-owned)
    "type-scale-display": .number(min: 0.75, max: 1.5, defaultValue: 1),
    "type-scale-heading": .number(min: 0.8, max: 1.4, defaultValue: 1),
    "type-scale-small": .number(min: 0.8, max: 1.2, defaultValue: 1),
    "type-scale-caption": .number(min: 0.8, max: 1.25, defaultValue: 1),
    "type-ratio-h1": .number(min: 1.05, max: 2.2, defaultValue: 1.3333),
    "type-ratio-h2": .number(min: 1, max: 1.8, defaultValue: 1.1),
    "type-ratio-h3": .number(min: 0.95, max: 1.5, defaultValue: 1),
    "type-ratio-prose-muted": .number(min: 0.75, max: 1, defaultValue: 0.88),
    "line-height-ui": .number(min: 1.15, max: 1.8, defaultValue: 1.4),
    "line-height-prose": .number(min: 1.25, max: 2.1, defaultValue: 1.65),
    "line-height-code": .number(min: 1.2, max: 1.9, defaultValue: 1.5),
    "letter-spacing-display": .number(min: -0.06, max: 0.12, defaultValue: -0.02),
    "letter-spacing-heading": .number(min: -0.05, max: 0.12, defaultValue: -0.01),
    "letter-spacing-ui": .number(min: -0.03, max: 0.08, defaultValue: 0),
    "letter-spacing-mono": .number(min: -0.04, max: 0.08, defaultValue: 0),
    "weight-regular": .number(min: 300, max: 500, defaultValue: 400),
    "weight-medium": .number(min: 400, max: 600, defaultValue: 500),
    "weight-semibold": .number(min: 500, max: 700, defaultValue: 600),
    "weight-bold": .number(min: 600, max: 800, defaultValue: 700),
    // Density
    "spacing-scale": .number(min: 0.75, max: 1.35, defaultValue: 1),
    "row-height": .length(min: 24, max: 48, defaultValue: 32),
    "sidebar-row-height": .length(min: 22, max: 44, defaultValue: 28),
    "control-height": .length(min: 24, max: 44, defaultValue: 32),
    "control-height-sm": .length(min: 20, max: 36, defaultValue: 26),
    "button-height": .length(min: 24, max: 44, defaultValue: 32),
    "card-header": .length(min: 28, max: 56, defaultValue: 40),
    "top-bar": .length(min: 34, max: 56, defaultValue: 44),
    "sheet-gap": .length(min: 4, max: 24, defaultValue: 12),
    "composer-min": .length(min: 40, max: 140, defaultValue: 68),
    // Motion
    "motion-scale": .number(min: 0, max: 3, defaultValue: 1),
    "motion-easing": .enumValues(
      [
        "cubic-bezier(0.2, 0.8, 0.2, 1)",
        "cubic-bezier(0.22, 1, 0.36, 1)",
        "cubic-bezier(0.16, 1, 0.3, 1)",
        "cubic-bezier(0.165, 0.84, 0.44, 1)",
        "cubic-bezier(0.4, 0, 0.2, 1)",
        "ease", "ease-out", "ease-in-out", "linear",
      ],
      defaultValue: "cubic-bezier(0.2, 0.8, 0.2, 1)"),
    "motion-none": .enumValues(["off", "on"], defaultValue: "off"),
    // Component slots
    "message-user-radius": .length(min: 0, max: 32, defaultValue: 12),
    "message-user-padding-x": .length(min: 0, max: 32, defaultValue: 14),
    "message-user-padding-y": .length(min: 0, max: 24, defaultValue: 8),
    "message-user-border-width": .length(min: 0, max: 4, defaultValue: 0),
    "message-user-shadow": .shadow(defaultValue: "none"),
    "message-agent-radius": .length(min: 0, max: 32, defaultValue: 0),
    "message-agent-padding-x": .length(min: 0, max: 32, defaultValue: 0),
    "message-agent-padding-y": .length(min: 0, max: 24, defaultValue: 0),
    "message-agent-border-width": .length(min: 0, max: 4, defaultValue: 0),
    "message-agent-shadow": .shadow(defaultValue: "none"),
    "link-weight": .number(min: 300, max: 700, defaultValue: 400),
    "link-underline": .enumValues(["always", "hover", "none"], defaultValue: "always"),
    "link-underline-width": .length(min: 0, max: 4, defaultValue: 1),
    "link-underline-offset": .length(min: 0, max: 8, defaultValue: 3),
    "link-icon-radius": .length(min: 0, max: 12, defaultValue: 3),
    "code-block-radius": .length(min: 0, max: 24, defaultValue: 9.6),
    "code-block-border-width": .length(min: 0, max: 4, defaultValue: 0.5),
    "code-block-header-height": .length(min: 24, max: 48, defaultValue: 32),
    "code-block-shadow": .shadow(defaultValue: "none"),
    "composer-radius": .length(min: 0, max: 32, defaultValue: 16),
    "composer-border-width": .length(min: 0, max: 4, defaultValue: 0.5),
    "composer-shadow": .shadow(defaultValue: "none"),
    "sidebar-item-radius": .length(min: 0, max: 20, defaultValue: 8),
    "tab-height": .length(min: 22, max: 44, defaultValue: 28),
    "tab-radius": .length(min: 0, max: 20, defaultValue: 8),
    "tab-active-shadow": .shadow(defaultValue: "none"),
    "button-radius": .length(min: 0, max: 24, defaultValue: 9.6),
    "button-radius-sm": .length(min: 0, max: 20, defaultValue: 7),
    "button-font-weight": .number(min: 300, max: 700, defaultValue: 500),
    "button-shadow": .shadow(defaultValue: "none"),
    "switch-width": .length(min: 24, max: 48, defaultValue: 32),
    "switch-height": .length(min: 14, max: 28, defaultValue: 20),
    "switch-radius": .length(min: 0, max: 9999, defaultValue: 6),
    "switch-thumb-radius": .length(min: 0, max: 9999, defaultValue: 4.5),
    "switch-thumb-shadow": .shadow(defaultValue: "none"),
    "scrollbar-size": .length(min: 4, max: 18, defaultValue: 10),
    "scrollbar-inset": .length(min: 0, max: 6, defaultValue: 3),
    "scrollbar-radius": .length(min: 0, max: 9999, defaultValue: 9999),
    "scrollbar-width": .enumValues(["thin", "auto", "none"], defaultValue: "thin"),
    "subagent-radius": .length(min: 0, max: 24, defaultValue: 10),
    "subagent-shadow": .shadow(defaultValue: "none"),
    "status-dot-size": .length(min: 4, max: 14, defaultValue: 6),
    "status-dot-radius": .length(min: 0, max: 9999, defaultValue: 9999),
    "status-dot-halo": .length(min: 0, max: 8, defaultValue: 3),
    "terminal-cursor-style": .enumValues(["bar", "block", "underline"], defaultValue: "bar"),
  ]
}

// MARK: Format 1 & Format 2 Manifest Parser and Package Validator

public struct KettuThemeAssetRef: Hashable, Sendable {
  public var asset: String
  public var kinds: [KettuThemeAssetKind]
  public var path: String

  public init(asset: String, kinds: [KettuThemeAssetKind], path: String) {
    self.asset = asset
    self.kinds = kinds
    self.path = path
  }
}

public struct KettuParsedThemeManifest: Hashable, Sendable {
  public var theme: KettuThemeDefinition
  public var format: Int
  public var ignored: [String]
  public var assetRefs: [KettuThemeAssetRef]

  public init(theme: KettuThemeDefinition, format: Int, ignored: [String], assetRefs: [KettuThemeAssetRef]) {
    self.theme = theme
    self.format = format
    self.ignored = ignored
    self.assetRefs = assetRefs
  }
}

public struct KettuThemePackageFile: Hashable, Sendable {
  public var path: String
  public var data: Data

  public init(path: String, data: Data) {
    self.path = path
    self.data = data
  }
}

public struct KettuValidatedThemePackage: Hashable, Sendable {
  public var theme: KettuThemeDefinition
  public var format: Int
  public var ignored: [String]
  public var hasCss: Bool
  public var assets: [String: KettuThemeAssetKind]

  public init(
    theme: KettuThemeDefinition,
    format: Int,
    ignored: [String],
    hasCss: Bool,
    assets: [String: KettuThemeAssetKind]
  ) {
    self.theme = theme
    self.format = format
    self.ignored = ignored
    self.hasCss = hasCss
    self.assets = assets
  }
}

/// Validates and parses format 1 and format 2 Kettu theme manifests and packages.
public enum KettuThemeManifestParser {
  private static let maxIgnored = 50
  private static let topKeysV1: Set<String> = ["kettuTheme", "name", "author", "version", "fonts", "light", "dark"]
  private static let topKeysV2: Set<String> = [
    "kettuTheme", "name", "author", "version", "license", "description", "preview",
    "fonts", "tokens", "backgrounds", "window", "icons", "sounds", "light", "dark",
  ]
  private static let variantKeysV1: Set<String> = ["colors", "code"]
  private static let variantKeysV2: Set<String> = ["colors", "tokens", "code", "backgrounds", "window", "icons"]
  private static let bgKeys: Set<String> = ["src", "fit", "position", "overlay", "overlayOpacity", "blur", "opacity"]
  private static let windowKeys: Set<String> = ["material", "opacity"]
  private static let windowMaterials: Set<String> = [
    "none", "acrylic", "mica", "vibrancy", "sidebar", "under-window", "hud",
  ]
  private static let iconKeys: Set<String> = ["app", "tray", "ui", "files", "folders"]
  private static let fontFaceKeys: Set<String> = ["family", "src", "weight", "style"]
  private static let fontStyles: Set<String> = ["normal", "italic", "oblique"]
  private static let positionKeywords: Set<String> = [
    "center", "top", "bottom", "left", "right",
    "top left", "top right", "bottom left", "bottom right",
    "left top", "right top", "left bottom", "right bottom",
  ]

  public static func parseManifest(
    _ source: String,
    file: String = "theme.json"
  ) -> Result<KettuParsedThemeManifest, ThemeFileError> {
    let data = Data(source.utf8)
    guard data.count <= KettuThemeConstants.maxBytes else {
      return .failure(ThemeFileError(code: "too-large", file: file, line: 1))
    }
    guard let json = try? JSONDecoder().decode(JSONValue.self, from: data),
      case .object(let raw) = json
    else {
      return .failure(ThemeFileError(code: "not-json", file: file, line: 1))
    }

    guard let formatNumber = raw["kettuTheme"]?.intValue, formatNumber >= 1 else {
      return .failure(ThemeFileError(code: "not-theme", file: file, line: 1))
    }
    guard formatNumber <= KettuThemeConstants.formatV2 else {
      return .failure(ThemeFileError(code: "newer-format", file: file, line: 1))
    }
    let isV2 = formatNumber >= 2

    guard let name = plainText(raw["name"], max: 64) else {
      return .failure(ThemeFileError(code: "invalid-field", path: "name", file: file, line: 1))
    }
    guard KettuThemePath.themeSlug(name) != KettuThemeConstants.builtinId else {
      return .failure(ThemeFileError(code: "reserved-name", file: file, line: 1))
    }

    var theme = KettuThemeDefinition(format: formatNumber, name: name, light: nil, dark: nil)
    var ignored: [String] = []
    var assetRefs: [KettuThemeAssetRef] = []

    func addIgnored(_ path: String) {
      if ignored.count < maxIgnored { ignored.append(String(path.prefix(120))) }
    }

    func trackAsset(_ value: JSONValue?, kinds: [KettuThemeAssetKind], fieldPath: String) -> String? {
      guard let rawString = value?.stringValue,
        let normalized = KettuThemePath.normalizeAssetPath(rawString)
      else { return nil }
      assetRefs.append(KettuThemeAssetRef(asset: normalized, kinds: kinds, path: fieldPath))
      return normalized
    }

    let allowedTop = isV2 ? topKeysV2 : topKeysV1
    for key in raw.keys.sorted() where !allowedTop.contains(key) {
      addIgnored(key)
    }

    if let rawAuthor = raw["author"] {
      guard let author = plainText(rawAuthor, max: 100) else {
        return .failure(ThemeFileError(code: "invalid-field", path: "author", file: file, line: 1))
      }
      theme.author = author
    }
    if let rawVersion = raw["version"] {
      guard let version = plainText(rawVersion, max: 32), isValidSemver(version) else {
        return .failure(ThemeFileError(code: "invalid-field", path: "version", file: file, line: 1))
      }
      theme.version = version
    }

    if isV2 {
      if let rawLicense = raw["license"] {
        guard let license = plainText(rawLicense, max: 64) else {
          return .failure(ThemeFileError(code: "invalid-field", path: "license", file: file, line: 1))
        }
        theme.license = license
      }
      if let rawDescription = raw["description"] {
        guard let description = plainText(rawDescription, max: 280) else {
          return .failure(ThemeFileError(code: "invalid-field", path: "description", file: file, line: 1))
        }
        theme.description = description
      }
      if let rawPreview = raw["preview"] {
        guard let preview = trackAsset(rawPreview, kinds: [.image, .svg], fieldPath: "preview") else {
          return .failure(ThemeFileError(code: "invalid-field", path: "preview", file: file, line: 1))
        }
        theme.preview = preview
      }
    }

    func parseValueTokens(_ section: JSONValue, prefix: String) -> Result<
      [String: KettuThemeTokenValue], ThemeFileError
    > {
      guard case .object(let obj) = section else {
        return .failure(ThemeFileError(code: "invalid-field", path: prefix, file: file, line: 1))
      }
      var parsed: [String: KettuThemeTokenValue] = [:]
      for key in obj.keys.sorted() {
        let value = obj[key]!
        let fieldPath = "\(prefix).\(key)"
        guard let spec = KettuThemeValueTokenSpec.all[key] else {
          addIgnored(fieldPath)
          continue
        }
        switch spec {
        case .length(let minVal, let maxVal, _):
          guard let px = parseLengthPx(value) else {
            return .failure(ThemeFileError(code: "invalid-field", path: fieldPath, file: file, line: 1))
          }
          parsed[key] = .number(clamp(px, minVal, maxVal))
        case .number(let minVal, let maxVal, _):
          guard let num = value.numberValue, num.isFinite else {
            return .failure(ThemeFileError(code: "invalid-field", path: fieldPath, file: file, line: 1))
          }
          parsed[key] = .number(clamp(num, minVal, maxVal))
        case .enumValues(let allowed, _):
          guard let str = value.stringValue, allowed.contains(str) else {
            return .failure(ThemeFileError(code: "invalid-field", path: fieldPath, file: file, line: 1))
          }
          parsed[key] = .string(str)
        case .shadow:
          // Shadows are validated as non-empty string or object/array and kept as opaque value on iOS.
          if let str = value.stringValue {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count <= 512,
              !trimmed.contains(";"), !trimmed.contains("{"), !trimmed.contains("}")
            else {
              return .failure(ThemeFileError(code: "invalid-field", path: fieldPath, file: file, line: 1))
            }
            parsed[key] = .string(trimmed)
          } else if case .object = value {
            parsed[key] = .string("custom")
          } else if case .array = value {
            parsed[key] = .string("custom")
          } else {
            return .failure(ThemeFileError(code: "invalid-field", path: fieldPath, file: file, line: 1))
          }
        }
      }
      return .success(parsed)
    }

    func parseBackgrounds(_ section: JSONValue, prefix: String) -> Result<
      [String: KettuThemeBackground], ThemeFileError
    > {
      guard case .object(let obj) = section else {
        return .failure(ThemeFileError(code: "invalid-field", path: prefix, file: file, line: 1))
      }
      var parsed: [String: KettuThemeBackground] = [:]
      for region in obj.keys.sorted() {
        let fieldPath = "\(prefix).\(region)"
        guard KettuThemeBackgroundRegion(rawValue: region) != nil else {
          addIgnored(fieldPath)
          continue
        }
        guard case .object(let bgObj) = obj[region] else {
          return .failure(ThemeFileError(code: "invalid-field", path: fieldPath, file: file, line: 1))
        }
        for key in bgObj.keys.sorted() where !bgKeys.contains(key) {
          addIgnored("\(fieldPath).\(key)")
        }
        guard let src = trackAsset(bgObj["src"], kinds: [.image, .svg, .video], fieldPath: "\(fieldPath).src") else {
          return .failure(ThemeFileError(code: "invalid-field", path: "\(fieldPath).src", file: file, line: 1))
        }
        var bg = KettuThemeBackground(src: src)
        if let rawFit = bgObj["fit"] {
          guard let str = rawFit.stringValue, let fit = KettuThemeBackgroundFit(rawValue: str) else {
            return .failure(ThemeFileError(code: "invalid-field", path: "\(fieldPath).fit", file: file, line: 1))
          }
          bg.fit = fit
        }
        if let rawPos = bgObj["position"] {
          guard let pos = parsePosition(rawPos) else {
            return .failure(ThemeFileError(code: "invalid-field", path: "\(fieldPath).position", file: file, line: 1))
          }
          bg.position = pos
        }
        if let rawOverlay = bgObj["overlay"] {
          guard let str = rawOverlay.stringValue, str.count <= 100, ThemeColorRGBA.parse(str) != nil else {
            return .failure(ThemeFileError(code: "invalid-color", path: "\(fieldPath).overlay", file: file, line: 1))
          }
          bg.overlay = str.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let rawOverlayOpacity = bgObj["overlayOpacity"] {
          guard let num = rawOverlayOpacity.numberValue, num.isFinite else {
            return .failure(
              ThemeFileError(code: "invalid-field", path: "\(fieldPath).overlayOpacity", file: file, line: 1))
          }
          bg.overlayOpacity = clamp(num, 0, 1)
        }
        if let rawBlur = bgObj["blur"] {
          guard let px = parseLengthPx(rawBlur) else {
            return .failure(ThemeFileError(code: "invalid-field", path: "\(fieldPath).blur", file: file, line: 1))
          }
          bg.blur = clamp(px, 0, 64)
        }
        if let rawOpacity = bgObj["opacity"] {
          guard let num = rawOpacity.numberValue, num.isFinite else {
            return .failure(ThemeFileError(code: "invalid-field", path: "\(fieldPath).opacity", file: file, line: 1))
          }
          bg.opacity = clamp(num, 0, 1)
        }
        parsed[region] = bg
      }
      return .success(parsed)
    }

    func parseWindow(_ section: JSONValue, prefix: String) -> Result<KettuThemeWindowStyle, ThemeFileError> {
      guard case .object(let obj) = section else {
        return .failure(ThemeFileError(code: "invalid-field", path: prefix, file: file, line: 1))
      }
      for key in obj.keys.sorted() where !windowKeys.contains(key) {
        addIgnored("\(prefix).\(key)")
      }
      var style = KettuThemeWindowStyle()
      if let rawMat = obj["material"] {
        guard let str = rawMat.stringValue, windowMaterials.contains(str) else {
          return .failure(ThemeFileError(code: "invalid-field", path: "\(prefix).material", file: file, line: 1))
        }
        style.material = str
      }
      if let rawOpacity = obj["opacity"] {
        guard let num = rawOpacity.numberValue, num.isFinite else {
          return .failure(ThemeFileError(code: "invalid-field", path: "\(prefix).opacity", file: file, line: 1))
        }
        style.opacity = clamp(num, 0.2, 1)
      }
      return .success(style)
    }

    func parseIcons(_ section: JSONValue, prefix: String) -> Result<KettuThemeIcons, ThemeFileError> {
      guard case .object(let obj) = section else {
        return .failure(ThemeFileError(code: "invalid-field", path: prefix, file: file, line: 1))
      }
      for key in obj.keys.sorted() where !iconKeys.contains(key) {
        addIgnored("\(prefix).\(key)")
      }
      var icons = KettuThemeIcons()
      if let appVal = obj["app"] {
        guard let asset = trackAsset(appVal, kinds: [.image, .svg], fieldPath: "\(prefix).app") else {
          return .failure(ThemeFileError(code: "invalid-field", path: "\(prefix).app", file: file, line: 1))
        }
        icons.app = asset
      }
      if let trayVal = obj["tray"] {
        guard let asset = trackAsset(trayVal, kinds: [.image, .svg], fieldPath: "\(prefix).tray") else {
          return .failure(ThemeFileError(code: "invalid-field", path: "\(prefix).tray", file: file, line: 1))
        }
        icons.tray = asset
      }
      func parseMap(_ val: JSONValue, path: String) -> Result<[String: String], ThemeFileError> {
        guard case .object(let map) = val, map.count <= 256 else {
          return .failure(ThemeFileError(code: "invalid-field", path: path, file: file, line: 1))
        }
        var out: [String: String] = [:]
        for key in map.keys.sorted() {
          let itemPath = "\(path).\(key)"
          guard isValidIconKey(key), let asset = trackAsset(map[key], kinds: [.image, .svg], fieldPath: itemPath) else {
            return .failure(ThemeFileError(code: "invalid-field", path: itemPath, file: file, line: 1))
          }
          out[key] = asset
        }
        return .success(out)
      }
      if let uiVal = obj["ui"] {
        switch parseMap(uiVal, path: "\(prefix).ui") {
        case .success(let map): if !map.isEmpty { icons.ui = map }
        case .failure(let err): return .failure(err)
        }
      }
      if let filesVal = obj["files"] {
        switch parseMap(filesVal, path: "\(prefix).files") {
        case .success(let map): if !map.isEmpty { icons.files = map }
        case .failure(let err): return .failure(err)
        }
      }
      if let foldersVal = obj["folders"] {
        switch parseMap(foldersVal, path: "\(prefix).folders") {
        case .success(let map): if !map.isEmpty { icons.folders = map }
        case .failure(let err): return .failure(err)
        }
      }
      return .success(icons)
    }

    // Parse variants (format 1 requires both light and dark; format 2 allows single-mode).
    let allowedVariantKeys = isV2 ? variantKeysV2 : variantKeysV1
    for mode in KettuThemeMode.allCases {
      let modeKey = mode.rawValue
      guard let rawVariant = raw[modeKey] else {
        if !isV2 {
          return .failure(ThemeFileError(code: "missing-variant", variant: modeKey, file: file, line: 1))
        }
        continue
      }
      guard case .object(let variantObj) = rawVariant else {
        return .failure(ThemeFileError(code: "invalid-field", path: modeKey, file: file, line: 1))
      }
      for key in variantObj.keys.sorted() where !allowedVariantKeys.contains(key) {
        addIgnored("\(modeKey).\(key)")
      }
      var variant = KettuThemeVariant()
      if let rawColors = variantObj["colors"] {
        guard case .object(let colorsObj) = rawColors else {
          return .failure(ThemeFileError(code: "invalid-field", path: "\(modeKey).colors", file: file, line: 1))
        }
        for token in colorsObj.keys.sorted() {
          let path = "\(modeKey).colors.\(token)"
          guard KettuThemeConstants.knownColorTokens.contains(token) else {
            addIgnored(path)
            continue
          }
          guard let value = colorsObj[token]?.stringValue else {
            return .failure(ThemeFileError(code: "invalid-color", path: path, file: file, line: 1))
          }
          let validColor = value.count <= 100 && ThemeColorRGBA.parse(value) != nil
          let validGradient =
            isV2 && KettuThemeConstants.backgroundColorTokens.contains(token)
            && ThemeColorRGBA.gradientFallbackColor(value) != nil
          guard validColor || validGradient else {
            return .failure(ThemeFileError(code: "invalid-color", path: path, file: file, line: 1))
          }
          variant.colors[token] = value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
      }
      if let rawCode = variantObj["code"] {
        guard let codeStr = rawCode.stringValue else {
          return .failure(ThemeFileError(code: "invalid-field", path: "\(modeKey).code", file: file, line: 1))
        }
        if isValidCodeThemeName(codeStr) {
          variant.code = codeStr
        } else if isV2 && (codeStr.hasPrefix("assets/") || codeStr.hasPrefix("./assets/")) {
          guard let asset = trackAsset(rawCode, kinds: [.code], fieldPath: "\(modeKey).code"),
            asset.lowercased().hasSuffix(".json")
          else {
            return .failure(ThemeFileError(code: "invalid-field", path: "\(modeKey).code", file: file, line: 1))
          }
          variant.code = asset
        } else {
          return .failure(ThemeFileError(code: "invalid-field", path: "\(modeKey).code", file: file, line: 1))
        }
      }
      if isV2, let rawTokens = variantObj["tokens"] {
        switch parseValueTokens(rawTokens, prefix: "\(modeKey).tokens") {
        case .success(let tokens): if !tokens.isEmpty { variant.tokens = tokens }
        case .failure(let err): return .failure(err)
        }
      }
      if isV2, let rawBg = variantObj["backgrounds"] {
        switch parseBackgrounds(rawBg, prefix: "\(modeKey).backgrounds") {
        case .success(let bgs): if !bgs.isEmpty { variant.backgrounds = bgs }
        case .failure(let err): return .failure(err)
        }
      }
      if isV2, let rawWin = variantObj["window"] {
        switch parseWindow(rawWin, prefix: "\(modeKey).window") {
        case .success(let win): variant.window = win
        case .failure(let err): return .failure(err)
        }
      }
      if isV2, let rawIcons = variantObj["icons"] {
        switch parseIcons(rawIcons, prefix: "\(modeKey).icons") {
        case .success(let icons): variant.icons = icons
        case .failure(let err): return .failure(err)
        }
      }
      if mode == .light { theme.light = variant } else { theme.dark = variant }
    }

    // Parse fonts
    if let rawFonts = raw["fonts"] {
      guard case .object(let fontsObj) = rawFonts else {
        return .failure(ThemeFileError(code: "invalid-field", path: "fonts", file: file, line: 1))
      }
      var chosen = KettuThemeFonts()
      var customFamilies: Set<String> = []
      if isV2, let rawFaces = fontsObj["faces"] {
        guard case .array(let faceArray) = rawFaces, faceArray.count <= 16 else {
          return .failure(ThemeFileError(code: "invalid-field", path: "fonts.faces", file: file, line: 1))
        }
        var faces: [KettuThemeFontFace] = []
        for (idx, entry) in faceArray.enumerated() {
          let facePath = "fonts.faces[\(idx)]"
          guard case .object(let faceObj) = entry else {
            return .failure(ThemeFileError(code: "invalid-field", path: facePath, file: file, line: 1))
          }
          for key in faceObj.keys.sorted() where !fontFaceKeys.contains(key) {
            addIgnored("\(facePath).\(key)")
          }
          guard let family = plainText(faceObj["family"], max: 64), isValidFontFamily(family) else {
            return .failure(ThemeFileError(code: "invalid-field", path: "\(facePath).family", file: file, line: 1))
          }
          guard let src = trackAsset(faceObj["src"], kinds: [.font], fieldPath: "\(facePath).src") else {
            return .failure(ThemeFileError(code: "invalid-field", path: "\(facePath).src", file: file, line: 1))
          }
          var face = KettuThemeFontFace(family: family, src: src)
          if let rawWeight = faceObj["weight"] {
            guard let weight = parseFontWeight(rawWeight) else {
              return .failure(ThemeFileError(code: "invalid-field", path: "\(facePath).weight", file: file, line: 1))
            }
            face.weight = weight
          }
          if let rawStyle = faceObj["style"] {
            guard let styleStr = rawStyle.stringValue, fontStyles.contains(styleStr) else {
              return .failure(ThemeFileError(code: "invalid-field", path: "\(facePath).style", file: file, line: 1))
            }
            face.style = styleStr
          }
          customFamilies.insert(family)
          faces.append(face)
        }
        if !faces.isEmpty { chosen.faces = faces }
      }

      for role in fontsObj.keys.sorted() {
        if isV2 && role == "faces" { continue }
        let faceVal = fontsObj[role]?.stringValue
        switch role {
        case "heading" where isV2:
          guard let face = faceVal,
            KettuThemeConstants.bundledUIFonts.contains(face) || customFamilies.contains(face)
          else {
            return .failure(ThemeFileError(code: "invalid-field", path: "fonts.heading", file: file, line: 1))
          }
          chosen.heading = face
        case "ui":
          guard let face = faceVal,
            KettuThemeConstants.bundledUIFonts.contains(face) || (isV2 && customFamilies.contains(face))
          else {
            return .failure(ThemeFileError(code: "invalid-field", path: "fonts.ui", file: file, line: 1))
          }
          chosen.ui = face
        case "prose":
          guard let face = faceVal,
            KettuThemeConstants.bundledProseFonts.contains(face) || (isV2 && customFamilies.contains(face))
          else {
            return .failure(ThemeFileError(code: "invalid-field", path: "fonts.prose", file: file, line: 1))
          }
          chosen.prose = face
        case "code":
          guard let face = faceVal,
            KettuThemeConstants.bundledCodeFonts.contains(face) || (isV2 && customFamilies.contains(face))
          else {
            return .failure(ThemeFileError(code: "invalid-field", path: "fonts.code", file: file, line: 1))
          }
          chosen.code = face
        default:
          addIgnored("fonts.\(role)")
        }
      }
      if chosen.hasAny { theme.fonts = chosen }
    }

    if isV2 {
      if let rawTokens = raw["tokens"] {
        switch parseValueTokens(rawTokens, prefix: "tokens") {
        case .success(let tokens): if !tokens.isEmpty { theme.tokens = tokens }
        case .failure(let err): return .failure(err)
        }
      }
      if let rawBg = raw["backgrounds"] {
        switch parseBackgrounds(rawBg, prefix: "backgrounds") {
        case .success(let bgs): if !bgs.isEmpty { theme.backgrounds = bgs }
        case .failure(let err): return .failure(err)
        }
      }
      if let rawWin = raw["window"] {
        switch parseWindow(rawWin, prefix: "window") {
        case .success(let win): theme.window = win
        case .failure(let err): return .failure(err)
        }
      }
      if let rawIcons = raw["icons"] {
        switch parseIcons(rawIcons, prefix: "icons") {
        case .success(let icons): theme.icons = icons
        case .failure(let err): return .failure(err)
        }
      }
      if let rawSounds = raw["sounds"] {
        guard case .object(let soundsObj) = rawSounds else {
          return .failure(ThemeFileError(code: "invalid-field", path: "sounds", file: file, line: 1))
        }
        var sounds: [String: String] = [:]
        for scenario in soundsObj.keys.sorted() {
          guard KettuNotificationSoundScenario(rawValue: scenario) != nil else {
            addIgnored("sounds.\(scenario)")
            continue
          }
          guard let asset = trackAsset(soundsObj[scenario], kinds: [.audio], fieldPath: "sounds.\(scenario)") else {
            return .failure(ThemeFileError(code: "invalid-field", path: "sounds.\(scenario)", file: file, line: 1))
          }
          sounds[scenario] = asset
        }
        if !sounds.isEmpty { theme.sounds = sounds }
      }
    }

    return .success(
      KettuParsedThemeManifest(theme: theme, format: formatNumber, ignored: ignored, assetRefs: assetRefs))
  }

  /// Validates an unpacked theme package file list (format 1 single manifest or format 2 package).
  /// `theme.css` is accepted and safely ignored on iOS without failing installation.
  public static func validatePackage(
    _ files: [KettuThemePackageFile]
  ) -> Result<KettuValidatedThemePackage, ThemeFileError> {
    guard !files.isEmpty else {
      return .failure(ThemeFileError(code: "not-package", file: "theme.json", line: 1))
    }
    guard files.count <= KettuThemeConstants.maxPackageFiles else {
      return .failure(ThemeFileError(code: "too-large", file: "theme.json", line: 1))
    }

    let ordered = files.sorted { $0.path < $1.path }
    var seen: Set<String> = []
    var totalBytes = 0
    var manifestFile: KettuThemePackageFile?
    var hasCss = false
    var assetEntries: [(file: KettuThemePackageFile, kind: KettuThemeAssetKind, ext: String)] = []

    for entry in ordered {
      guard KettuThemePath.safePackagePath(entry.path) else {
        return .failure(ThemeFileError(code: "unsafe-path", file: String(entry.path.prefix(200)), line: 1))
      }
      let key = entry.path.precomposedStringWithCanonicalMapping.lowercased()
      guard seen.insert(key).inserted else {
        return .failure(ThemeFileError(code: "unsafe-path", file: entry.path, line: 1))
      }
      totalBytes += entry.data.count
      guard totalBytes <= KettuThemeConstants.maxPackageBytes else {
        return .failure(ThemeFileError(code: "too-large", file: entry.path, line: 1))
      }
      if entry.path == "theme.json" {
        guard entry.data.count <= KettuThemeConstants.maxBytes else {
          return .failure(ThemeFileError(code: "file-too-large", file: "theme.json", line: 1))
        }
        manifestFile = entry
      } else if entry.path == "theme.css" {
        guard entry.data.count <= KettuThemeConstants.maxCssBytes else {
          return .failure(ThemeFileError(code: "file-too-large", file: "theme.css", line: 1))
        }
        hasCss = true
      } else if entry.path.hasPrefix("assets/") {
        if KettuThemePath.isDisallowedFont(entry.path) {
          return .failure(ThemeFileError(code: "invalid-font", file: entry.path, line: 1))
        }
        guard let classified = KettuThemePath.classifyAsset(entry.path) else {
          return .failure(ThemeFileError(code: "disallowed-file", file: entry.path, line: 1))
        }
        assetEntries.append((entry, classified.kind, classified.ext))
      } else {
        return .failure(ThemeFileError(code: "disallowed-file", file: entry.path, line: 1))
      }
    }

    guard let manifestFile else {
      return .failure(ThemeFileError(code: "not-package", file: "theme.json", line: 1))
    }
    guard let manifestText = String(data: manifestFile.data, encoding: .utf8) else {
      return .failure(ThemeFileError(code: "not-json", file: "theme.json", line: 1))
    }

    let parsed: KettuParsedThemeManifest
    switch parseManifest(manifestText) {
    case .success(let ok): parsed = ok
    case .failure(let err): return .failure(err)
    }

    if parsed.format == 1 {
      if hasCss {
        return .failure(ThemeFileError(code: "disallowed-file", file: "theme.css", line: 1))
      }
      if let extra = assetEntries.first {
        return .failure(ThemeFileError(code: "disallowed-file", file: extra.file.path, line: 1))
      }
    }

    var assets: [String: KettuThemeAssetKind] = [:]
    for item in assetEntries {
      guard item.file.data.count <= KettuThemePath.maxBytes(for: item.kind) else {
        return .failure(ThemeFileError(code: "file-too-large", file: item.file.path, line: 1))
      }
      guard KettuThemePath.validAssetMagic(kind: item.kind, ext: item.ext, data: item.file.data) else {
        let code = item.kind == .font ? "invalid-font" : "invalid-asset"
        return .failure(ThemeFileError(code: code, file: item.file.path, line: 1))
      }
      assets[item.file.path] = item.kind
    }

    for ref in parsed.assetRefs {
      guard let found = assets[ref.asset] else {
        return .failure(ThemeFileError(code: "missing-asset", file: "theme.json", line: 1, asset: ref.asset))
      }
      guard ref.kinds.contains(found) else {
        let code = ref.kinds == [.font] ? "invalid-font" : "invalid-asset"
        return .failure(ThemeFileError(code: code, file: "theme.json", line: 1))
      }
    }

    return .success(
      KettuValidatedThemePackage(
        theme: parsed.theme,
        format: parsed.format,
        ignored: parsed.ignored,
        hasCss: hasCss,
        assets: assets))
  }

  private static func clamp(_ value: Double, _ minVal: Double, _ maxVal: Double) -> Double {
    min(maxVal, max(minVal, value))
  }

  private static func plainText(_ value: JSONValue?, max: Int) -> String? {
    guard let raw = value?.stringValue else { return nil }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.count <= max else { return nil }
    guard !trimmed.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else { return nil }
    return trimmed
  }

  private static func parseLengthPx(_ value: JSONValue) -> Double? {
    if let num = value.numberValue, num.isFinite { return num }
    guard let raw = value.stringValue else { return nil }
    return KettuThemeTokenValue.string(raw).pixelLength
  }

  private static func parseFontWeight(_ value: JSONValue) -> String? {
    if let num = value.numberValue, num.isFinite {
      return String(Int(clamp(num, 1, 1000).rounded()))
    }
    guard let raw = value.stringValue else { return nil }
    let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: \.isWhitespace)
    guard (1...2).contains(parts.count) else { return nil }
    var nums: [Int] = []
    for part in parts {
      guard part.count <= 4, part.allSatisfy(\.isNumber), let n = Int(part) else { return nil }
      nums.append(min(1000, max(1, n)))
    }
    if nums.count == 2 && nums[0] > nums[1] {
      return "\(nums[1]) \(nums[0])"
    }
    return nums.map(String.init).joined(separator: " ")
  }

  private static func parsePosition(_ value: JSONValue) -> String? {
    guard let raw = value.stringValue else { return nil }
    let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
      .split(whereSeparator: \.isWhitespace)
      .joined(separator: " ")
    if positionKeywords.contains(normalized) { return normalized }
    let parts = normalized.split(separator: " ")
    guard parts.count == 2, parts[0].hasSuffix("%"), parts[1].hasSuffix("%"),
      let x = Double(parts[0].dropLast()), x.isFinite,
      let y = Double(parts[1].dropLast()), y.isFinite
    else { return nil }
    return "\(clamp(x, 0, 100))% \(clamp(y, 0, 100))%"
  }

  private static func isValidSemver(_ version: String) -> Bool {
    version.wholeMatch(of: /\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?/) != nil
  }

  private static func isValidCodeThemeName(_ name: String) -> Bool {
    name.wholeMatch(of: /[a-z0-9-]{1,64}/) != nil
  }

  private static func isValidFontFamily(_ name: String) -> Bool {
    name.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9 _-]{0,63}/) != nil
  }

  private static func isValidIconKey(_ key: String) -> Bool {
    key.wholeMatch(of: /[A-Za-z0-9._-]{1,64}/) != nil
  }
}

// MARK: Theme Resolution for iOS Surfaces

/// Clamped corner radii mapped from a theme's shape tokens onto iOS surfaces.
/// Built-in defaults match iOS's native kit geometry when a theme omits radius tokens.
public struct KettuResolvedRadii: Codable, Hashable, Sendable {
  public static let builtIn = KettuResolvedRadii(
    hasCustomRadius: false,
    card: 18,
    banner: 14,
    control: 12,
    pill: 7,
    codeBlock: 12,
    composerCard: 18,
    composerTray: 26,
    messageUser: 18,
    tile: 11,
    modal: 18)

  public var hasCustomRadius: Bool
  public var card: Double
  public var banner: Double
  public var control: Double
  public var pill: Double
  public var codeBlock: Double
  public var composerCard: Double
  public var composerTray: Double
  public var messageUser: Double
  public var tile: Double
  public var modal: Double

  public init(
    hasCustomRadius: Bool,
    card: Double,
    banner: Double,
    control: Double,
    pill: Double,
    codeBlock: Double,
    composerCard: Double,
    composerTray: Double,
    messageUser: Double,
    tile: Double,
    modal: Double
  ) {
    self.hasCustomRadius = hasCustomRadius
    self.card = card
    self.banner = banner
    self.control = control
    self.pill = pill
    self.codeBlock = codeBlock
    self.composerCard = composerCard
    self.composerTray = composerTray
    self.messageUser = messageUser
    self.tile = tile
    self.modal = modal
  }

  public static func resolve(from tokens: [String: KettuThemeTokenValue]) -> KettuResolvedRadii {
    func length(_ key: String, min minVal: Double, max maxVal: Double) -> Double? {
      guard let raw = tokens[key]?.pixelLength else { return nil }
      return min(maxVal, max(minVal, raw))
    }

    let base = length("radius", min: 0, max: 24)
    let explicitCard = length("radius-card", min: 0, max: 32) ?? length("radius-2xl", min: 0, max: 32)
    let explicitModal = length("radius-modal", min: 0, max: 32) ?? length("radius-dialog", min: 0, max: 32)
    let explicitControl = length("button-radius", min: 0, max: 24) ?? length("radius-xl", min: 0, max: 28)
    let explicitPill = length("radius-pill", min: 0, max: 9999)
    let explicitTile = length("radius-tile", min: 0, max: 24)
    let explicitCode = length("code-block-radius", min: 0, max: 24)
    let explicitComposer = length("composer-radius", min: 0, max: 32)
    let explicitMessageUser = length("message-user-radius", min: 0, max: 32)

    let hasAny =
      base != nil || explicitCard != nil || explicitModal != nil || explicitControl != nil || explicitPill != nil
      || explicitTile != nil || explicitCode != nil || explicitComposer != nil || explicitMessageUser != nil

    guard hasAny else { return .builtIn }

    // Scale relative to desktop's default base radius of 6 so `radius: 6` preserves native iOS curves,
    // `radius: 0` produces crisp sharp corners, and higher values stay within safe visual bounds.
    let scale = (base ?? 6.0) / 6.0
    func scaled(_ builtIn: Double, max maxVal: Double) -> Double {
      min(maxVal, max(0, (builtIn * scale * 10).rounded() / 10))
    }

    let card = explicitCard ?? scaled(builtIn.card, max: 28)
    let banner = explicitCard.map { min(24, $0) } ?? scaled(builtIn.banner, max: 24)
    let control = explicitControl ?? scaled(builtIn.control, max: 22)
    let pill: Double =
      if let explicitPill {
        min(999, max(0, explicitPill))
      } else if base != nil {
        scaled(builtIn.pill, max: 16)
      } else {
        builtIn.pill
      }
    let codeBlock = explicitCode ?? scaled(builtIn.codeBlock, max: 22)
    let composerCard = explicitComposer ?? scaled(builtIn.composerCard, max: 26)
    let composerTray = explicitComposer.map { min(30, $0 + 6) } ?? scaled(builtIn.composerTray, max: 30)
    let messageUser = explicitMessageUser ?? scaled(builtIn.messageUser, max: 26)
    let tile = explicitTile ?? scaled(builtIn.tile, max: 18)
    let modal = explicitModal ?? explicitCard ?? scaled(builtIn.modal, max: 28)

    return KettuResolvedRadii(
      hasCustomRadius: true,
      card: card,
      banner: banner,
      control: control,
      pill: pill,
      codeBlock: codeBlock,
      composerCard: composerCard,
      composerTray: composerTray,
      messageUser: messageUser,
      tile: tile,
      modal: modal)
  }
}

/// Resolved font choice for a single typography role (`ui`, `prose`, `code`, `heading`).
public enum KettuResolvedFontChoice: Hashable, Sendable {
  case builtInDefault
  case system
  case bundled(familyName: String)
  case custom(familyName: String, assetPaths: [String])
}

public struct KettuResolvedFonts: Hashable, Sendable {
  public static let builtIn = KettuResolvedFonts(
    ui: .builtInDefault, prose: .builtInDefault, code: .builtInDefault, heading: .builtInDefault)

  public var ui: KettuResolvedFontChoice
  public var prose: KettuResolvedFontChoice
  public var code: KettuResolvedFontChoice
  public var heading: KettuResolvedFontChoice

  public init(
    ui: KettuResolvedFontChoice = .builtInDefault,
    prose: KettuResolvedFontChoice = .builtInDefault,
    code: KettuResolvedFontChoice = .builtInDefault,
    heading: KettuResolvedFontChoice = .builtInDefault
  ) {
    self.ui = ui
    self.prose = prose
    self.code = code
    self.heading = heading
  }

  public static func resolve(from fonts: KettuThemeFonts?) -> KettuResolvedFonts {
    guard let fonts else { return .builtIn }
    var facesByFamily: [String: [String]] = [:]
    for face in fonts.faces ?? [] {
      if let normalized = KettuThemePath.normalizeAssetPath(face.src),
        KettuThemePath.isCoreTextRegisterableFont(normalized)
      {
        facesByFamily[face.family, default: []].append(normalized)
      }
    }

    func resolveRole(_ raw: String?) -> KettuResolvedFontChoice {
      guard let raw, !raw.isEmpty else { return .builtInDefault }
      switch raw {
      case "system": return .system
      case "inter": return .system
      case "source-serif-4": return .bundled(familyName: "Source Serif 4")
      case "jetbrains-mono": return .bundled(familyName: "JetBrains Mono")
      default:
        if let assets = facesByFamily[raw], !assets.isEmpty {
          return .custom(familyName: raw, assetPaths: assets)
        }
        // Unsupported font formats such as woff2 or missing faces fall back silently to built-in.
        return .builtInDefault
      }
    }

    return KettuResolvedFonts(
      ui: resolveRole(fonts.ui),
      prose: resolveRole(fonts.prose),
      code: resolveRole(fonts.code),
      heading: resolveRole(fonts.heading))
  }
}

/// Resolved background settings for one applicable region on iOS.
public struct KettuResolvedBackground: Hashable, Sendable {
  public var assetPath: String
  public var fit: KettuThemeBackgroundFit
  public var position: String
  public var opacity: Double
  public var blur: Double
  public var overlay: ThemeColorRGBA?
  public var overlayOpacity: Double
  /// True when Reduce Motion requires rendering only a static frame (e.g. GIF).
  public var staticOnly: Bool

  public init(
    assetPath: String,
    fit: KettuThemeBackgroundFit = .cover,
    position: String = "center",
    opacity: Double = 1,
    blur: Double = 0,
    overlay: ThemeColorRGBA? = nil,
    overlayOpacity: Double = 1,
    staticOnly: Bool = false
  ) {
    self.assetPath = assetPath
    self.fit = fit
    self.position = position
    self.opacity = opacity
    self.blur = blur
    self.overlay = overlay
    self.overlayOpacity = overlayOpacity
    self.staticOnly = staticOnly
  }
}

/// Full resolved theme snapshot for one color mode and accessibility environment.
public struct KettuResolvedTheme: Hashable, Sendable {
  public static let builtIn = KettuResolvedTheme(
    themeId: KettuThemeConstants.builtinId,
    pinnedMode: nil,
    colors: [:],
    radii: .builtIn,
    fonts: .builtIn,
    backgrounds: [:],
    sounds: [:])

  public var themeId: String
  public var pinnedMode: KettuThemeMode?
  public var colors: [String: ThemeColorRGBA]
  public var radii: KettuResolvedRadii
  public var fonts: KettuResolvedFonts
  public var backgrounds: [KettuThemeBackgroundRegion: KettuResolvedBackground]
  public var sounds: [KettuNotificationSoundScenario: String]

  public init(
    themeId: String,
    pinnedMode: KettuThemeMode?,
    colors: [String: ThemeColorRGBA],
    radii: KettuResolvedRadii,
    fonts: KettuResolvedFonts,
    backgrounds: [KettuThemeBackgroundRegion: KettuResolvedBackground],
    sounds: [KettuNotificationSoundScenario: String]
  ) {
    self.themeId = themeId
    self.pinnedMode = pinnedMode
    self.colors = colors
    self.radii = radii
    self.fonts = fonts
    self.backgrounds = backgrounds
    self.sounds = sounds
  }
}

/// Resolves an installed theme definition into iOS-ready colors, radii, fonts, backgrounds, and sounds.
public enum KettuThemeResolver {
  public static func resolve(
    installed: InstalledTheme?,
    mode: KettuThemeMode,
    reduceTransparency: Bool = false,
    reduceMotion: Bool = false
  ) -> KettuResolvedTheme {
    guard let installed, installed.id != KettuThemeConstants.builtinId else {
      return .builtIn
    }
    let def = installed.theme
    let effectiveMode = def.pinnedMode ?? mode

    // Colors: parse allowed color tokens and gradient fallbacks; unmapped tokens remain absent
    // so Palette falls back to built-in values. Brand tokens are never in knownColorTokens.
    var colors: [String: ThemeColorRGBA] = [:]
    let rawColors = def.resolvedColors(for: effectiveMode)
    colors.reserveCapacity(rawColors.count)
    for (token, css) in rawColors where KettuThemeConstants.knownColorTokens.contains(token) {
      if let direct = ThemeColorRGBA.parse(css) {
        colors[token] = direct
      } else if KettuThemeConstants.backgroundColorTokens.contains(token),
        let fallback = ThemeColorRGBA.gradientFallbackColor(css)
      {
        colors[token] = fallback
      }
    }

    // Radii
    let tokens = def.resolvedTokens(for: effectiveMode)
    let radii = KettuResolvedRadii.resolve(from: tokens)

    // Fonts
    let fonts = KettuResolvedFonts.resolve(from: def.fonts)

    // Backgrounds: ignore video/SVG assets cleanly, respect Reduce Transparency & Reduce Motion.
    var backgrounds: [KettuThemeBackgroundRegion: KettuResolvedBackground] = [:]
    if !reduceTransparency {
      for (region, bg) in def.resolvedBackgrounds(for: effectiveMode) {
        guard let asset = KettuThemePath.normalizeAssetPath(bg.src),
          KettuThemePath.isSupportedBackgroundImage(asset)
        else { continue }
        let overlayColor = bg.overlay.flatMap(ThemeColorRGBA.parse)
        backgrounds[region] = KettuResolvedBackground(
          assetPath: asset,
          fit: bg.fit ?? .cover,
          position: bg.position ?? "center",
          opacity: min(1, max(0, bg.opacity ?? 1)),
          blur: min(64, max(0, bg.blur ?? 0)),
          overlay: overlayColor,
          overlayOpacity: min(1, max(0, bg.overlayOpacity ?? 1)),
          staticOnly: reduceMotion)
      }
    }

    // Notification sounds: keep valid playable audio paths for known scenarios.
    var sounds: [KettuNotificationSoundScenario: String] = [:]
    for (rawScenario, rawAsset) in def.sounds ?? [:] {
      guard let scenario = KettuNotificationSoundScenario(rawValue: rawScenario),
        let asset = KettuThemePath.normalizeAssetPath(rawAsset),
        KettuThemePath.isPlayableAudioOnIOS(asset)
      else { continue }
      sounds[scenario] = asset
    }

    return KettuResolvedTheme(
      themeId: installed.id,
      pinnedMode: def.pinnedMode,
      colors: colors,
      radii: radii,
      fonts: fonts,
      backgrounds: backgrounds,
      sounds: sounds)
  }
}

// MARK: Single-Mode Color Scheme Pinning Policy

/// Pure color-mode selection policy: pins color mode when a single-mode theme is active and
/// restores the user's saved preference (`system`, `light`, or `dark`) when switching back.
public enum KettuColorModePreference: String, Codable, Hashable, Sendable, CaseIterable {
  case system
  case light
  case dark
}

public struct KettuColorModePolicy: Hashable, Sendable {
  public var userPreference: KettuColorModePreference
  public var pinnedMode: KettuThemeMode?

  public init(userPreference: KettuColorModePreference, pinnedMode: KettuThemeMode?) {
    self.userPreference = userPreference
    self.pinnedMode = pinnedMode
  }

  /// Effective color mode override, or nil when following the OS (`system` without pinning).
  public var effectiveOverride: KettuThemeMode? {
    if let pinnedMode { return pinnedMode }
    switch userPreference {
    case .system: return nil
    case .light: return .light
    case .dark: return .dark
    }
  }

  /// Resolves the concrete light/dark mode given the system's current appearance.
  public func resolvedMode(systemIsDark: Bool) -> KettuThemeMode {
    if let override = effectiveOverride { return override }
    return systemIsDark ? .dark : .light
  }

  /// True while a single-mode theme locks the interface to one color mode.
  public var isPinned: Bool { pinnedMode != nil }
}
