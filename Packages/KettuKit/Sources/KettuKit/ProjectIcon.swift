import Foundation

/// Curated built-in project icon names persisted on host project records and shared across clients.
/// Kept in the exact canonical order defined by the host protocol.
public enum ProjectIconName: String, CaseIterable, Codable, Hashable, Sendable {
  case folder
  case code
  case terminal
  case gitBranch = "git-branch"
  case bug
  case wrench
  case settings
  case globe
  case server
  case database
  case cloud
  case cpu
  case smartphone
  case laptop
  case sparkles
  case brain
  case robot
  case flask
  case rocket
  case bolt
  case palette
  case layers
  case cube
  case package
  case file
  case book
  case notebook
  case briefcase
  case chart
  case shield
  case lock
  case compass
  case home
  case star
  case heart
  case flame
  case bulb
  case coffee
  case gamepad
  case music
  case camera
  case bookmark
}

/// Theme-adapted preset color tokens for built-in project icons, in canonical order.
public enum ProjectIconColor: String, CaseIterable, Codable, Hashable, Sendable {
  case red
  case orange
  case yellow
  case green
  case blue
  case purple
  case pink
  case slate
}

/// Supported MIME types for cached custom project icon images.
public enum ProjectIconImageMimeType: String, CaseIterable, Codable, Hashable, Sendable {
  case png = "image/png"
  case webp = "image/webp"
  case svg = "image/svg+xml"
}

/// Distinguishes omitting a field from explicitly setting it (including `nil`) in RPC patches.
public enum FieldPatch<Value: Sendable>: Sendable {
  case unchanged
  case set(Value)
}

extension FieldPatch: Equatable where Value: Equatable {}
extension FieldPatch: Hashable where Value: Hashable {}

/// Strict validation outcome for an untrusted project icon payload.
public enum ProjectIconValidation: Equatable, Sendable {
  case valid(ProjectIcon)
  case invalid(String)
}

/// Custom sidebar icon persisted on a project and synchronized across desktop, web, and mobile.
/// When absent (`nil`), clients draw the default folder icon.
public enum ProjectIcon: Hashable, Sendable {
  /// Built-in linear icon with an optional theme-adapted preset color token.
  case icon(ProjectIconName, color: ProjectIconColor? = nil)
  /// Single trimmed emoji grapheme cluster.
  case emoji(String)
  /// Cached custom image icon (`<16..64 lowercase hex>.(png|webp|svg)`) with an optional hydrated
  /// `data:` URL for client rendering.
  case image(value: String, dataUrl: String? = nil)

  /// Maximum UTF-16 code-unit length for a single emoji grapheme cluster (ZWJ/skin-tone sequences).
  public static let emojiMaxUTF16Length = 32

  /// Maximum pixel dimension (width or height) for a cached custom project icon image.
  public static let imageMaxPixels = 64

  /// Maximum raw byte size for a cached raster project icon image (PNG or WebP).
  public static let imageMaxBytes = 32 * 1024

  /// Maximum raw byte size for a cached sanitized SVG project icon image.
  public static let svgMaxBytes = 16 * 1024

  /// Maximum character length of a cached raster base64 `data:` URL.
  public static let imageDataUrlMaxChars = ((imageMaxBytes + 2) / 3) * 4 + 64

  /// Maximum character length of a cached sanitized SVG base64 `data:` URL.
  public static let svgDataUrlMaxChars = ((svgMaxBytes + 2) / 3) * 4 + 64

  /// Returns a persistence-safe copy with any hydrated `dataUrl` removed.
  public var strippingDataUrl: ProjectIcon {
    switch self {
    case .image(let value, _):
      return .image(value: value, dataUrl: nil)
    case .icon, .emoji:
      return self
    }
  }

  /// Canonical JSON payload expected by `projects.update` and persisted on project records.
  public var jsonValue: JSONValue {
    switch self {
    case .icon(let name, let color):
      var object: JSONObject = ["kind": .string("icon"), "value": .string(name.rawValue)]
      if let color { object["color"] = .string(color.rawValue) }
      return .object(object)
    case .emoji(let value):
      return .object(["kind": .string("emoji"), "value": .string(value)])
    case .image(let value, let dataUrl):
      var object: JSONObject = ["kind": .string("image"), "value": .string(value)]
      if let dataUrl { object["dataUrl"] = .string(dataUrl) }
      return .object(object)
    }
  }

  /// Builds the `projects.update` icon field patch from an editor's initial and draft icons.
  ///
  /// Returns `.unchanged` when the icon was not modified so custom desktop icons (including
  /// `kind: "image"`) are never overwritten or re-uploaded when editing other project fields.
  public static func iconPatch(
    initial: ProjectIcon?,
    draft: ProjectIcon?
  ) -> FieldPatch<ProjectIcon?> {
    if draft == initial { return .unchanged }
    if let draft, case .image(let value, _) = draft, isValidImageFile(value) {
      return .set(draft.strippingDataUrl)
    }
    return .set(draft)
  }

  /// Whether `value` is a safe cached project icon filename (`<16..64 lowercase hex>.(png|webp|svg)`).
  public static func isValidImageFile(_ value: String) -> Bool {
    guard let dot = value.lastIndex(of: ".") else { return false }
    let stem = value[..<dot]
    let ext = value[value.index(after: dot)...]
    guard ext == "png" || ext == "webp" || ext == "svg" else { return false }
    let stemCount = stem.utf8.count
    guard (16...64).contains(stemCount) else { return false }
    return stem.utf8.allSatisfy { byte in
      (0x30...0x39).contains(byte) || (0x61...0x66).contains(byte)
    }
  }

  /// Parses a cached project icon `data:` URL envelope and validates its MIME type, strict base64
  /// syntax, and decoded raw byte bounds (`<= 32 KiB` for PNG/WebP, `<= 16 KiB` for SVG).
  internal static func parseImageDataUrlEnvelope(
    _ value: String
  ) -> (mimeType: ProjectIconImageMimeType, data: Data)? {
    guard !value.isEmpty, value.utf8.count <= imageDataUrlMaxChars else { return nil }
    let mimeType: ProjectIconImageMimeType
    let prefix: String
    if value.hasPrefix("data:image/png;base64,") {
      mimeType = .png
      prefix = "data:image/png;base64,"
    } else if value.hasPrefix("data:image/webp;base64,") {
      mimeType = .webp
      prefix = "data:image/webp;base64,"
    } else if value.hasPrefix("data:image/svg+xml;base64,") {
      mimeType = .svg
      prefix = "data:image/svg+xml;base64,"
    } else {
      return nil
    }
    let maxChars = mimeType == .svg ? svgDataUrlMaxChars : imageDataUrlMaxChars
    guard value.utf8.count <= maxChars else { return nil }

    let base64 = value.dropFirst(prefix.count)
    let utf8 = base64.utf8
    guard !utf8.isEmpty, utf8.count % 4 == 0 else { return nil }

    var padding = 0
    for byte in utf8 {
      if byte == 0x3D {  // '='
        padding += 1
        if padding > 2 { return nil }
      } else {
        if padding > 0 { return nil }
        let validChar =
          (0x41...0x5A).contains(byte)  // A-Z
          || (0x61...0x7A).contains(byte)  // a-z
          || (0x30...0x39).contains(byte)  // 0-9
          || byte == 0x2B  // '+'
          || byte == 0x2F  // '/'
        if !validChar { return nil }
      }
    }

    let decodedLength = (utf8.count / 4) * 3 - padding
    let maxBytes = mimeType == .svg ? svgMaxBytes : imageMaxBytes
    guard decodedLength > 0, decodedLength <= maxBytes else { return nil }
    guard let data = Data(base64Encoded: String(base64)), !data.isEmpty, data.count <= maxBytes else {
      return nil
    }
    return (mimeType, data)
  }

  /// Whether `value` is a valid lightweight project icon `data:` URL within protocol size limits.
  public static func isValidImageDataUrl(_ value: String) -> Bool {
    parseImageDataUrlEnvelope(value) != nil
  }

  /// Returns the trimmed single emoji grapheme when `raw` is a valid custom project emoji, or
  /// `nil` when it is empty, too long, contains control characters, has multiple graphemes, or is
  /// not an emoji.
  public static func extractSingleEmoji(_ raw: String) -> String? {
    ProjectEmojiValidator.extractSingleEmoji(raw)
  }

  /// Returns true when `value` is a single valid project emoji grapheme.
  public static func isValidEmoji(_ value: String?) -> Bool {
    guard let value else { return false }
    return extractSingleEmoji(value) != nil
  }

  /// Strictly validates an untrusted JSON project icon payload.
  public static func validate(_ value: JSONValue) -> ProjectIconValidation {
    guard case .object(let object) = value else {
      return .invalid("icon must be an object or null")
    }
    switch object["kind"]?.stringValue {
    case "icon":
      guard let rawName = object["value"]?.stringValue, let name = ProjectIconName(rawValue: rawName) else {
        return .invalid("icon.value must be a supported built-in icon")
      }
      if let rawColor = object["color"], rawColor != .null {
        guard let colorString = rawColor.stringValue, let color = ProjectIconColor(rawValue: colorString) else {
          return .invalid("icon.color must be a supported color token")
        }
        return .valid(.icon(name, color: color))
      }
      return .valid(.icon(name, color: nil))
    case "emoji":
      if let rawColor = object["color"], rawColor != .null {
        return .invalid("emoji icons do not accept a color")
      }
      guard let rawEmoji = object["value"]?.stringValue else {
        return .invalid("icon.value must be an emoji string")
      }
      guard let emoji = extractSingleEmoji(rawEmoji) else {
        return .invalid("icon.value must be a single valid emoji")
      }
      return .valid(.emoji(emoji))
    case "image":
      if let rawColor = object["color"], rawColor != .null {
        return .invalid("image icons do not accept a color")
      }
      if let rawDataUrl = object["dataUrl"], rawDataUrl != .null {
        guard let dataUrl = rawDataUrl.stringValue, isValidImageDataUrl(dataUrl) else {
          return .invalid("icon.dataUrl must be a valid lightweight image data URL")
        }
        guard let rawValue = object["value"]?.stringValue,
          rawValue.isEmpty || isValidImageFile(rawValue)
        else {
          return .invalid("icon.value must be a valid cached icon filename")
        }
        return .valid(.image(value: rawValue, dataUrl: dataUrl))
      }
      guard let rawValue = object["value"]?.stringValue, isValidImageFile(rawValue) else {
        return .invalid("icon.value must be a valid cached icon filename")
      }
      return .valid(.image(value: rawValue, dataUrl: nil))
    default:
      return .invalid("icon.kind must be \"icon\", \"emoji\", or \"image\"")
    }
  }

  /// Lenient parser for persisted or remote project icon payloads. Drops malformed or unrecognized
  /// icon values to `nil`, drops unrecognized color tokens on valid built-in icons, and preserves
  /// valid `.image` filenames even when `dataUrl` is omitted or malformed.
  public static func parse(_ value: JSONValue) -> ProjectIcon? {
    guard case .object(let object) = value else { return nil }
    switch object["kind"]?.stringValue {
    case "icon":
      guard let rawName = object["value"]?.stringValue, let name = ProjectIconName(rawValue: rawName) else {
        return nil
      }
      let color = object["color"]?.stringValue.flatMap(ProjectIconColor.init(rawValue:))
      return .icon(name, color: color)
    case "emoji":
      guard let rawEmoji = object["value"]?.stringValue, let emoji = extractSingleEmoji(rawEmoji) else {
        return nil
      }
      return .emoji(emoji)
    case "image":
      guard let rawValue = object["value"]?.stringValue else { return nil }
      let validDataUrl = object["dataUrl"]?.stringValue.flatMap { isValidImageDataUrl($0) ? $0 : nil }
      if isValidImageFile(rawValue) {
        return .image(value: rawValue, dataUrl: validDataUrl)
      }
      if rawValue.isEmpty, let validDataUrl {
        return .image(value: "", dataUrl: validDataUrl)
      }
      return nil
    default:
      return nil
    }
  }
}

extension ProjectIcon: Codable {
  private enum CodingKeys: String, CodingKey { case kind, value, color, dataUrl }

  public init(from decoder: any Decoder) throws {
    let raw = try JSONValue(from: decoder)
    switch Self.validate(raw) {
    case .valid(let icon):
      self = icon
    case .invalid(let reason):
      throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: reason))
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .icon(let name, let color):
      try container.encode("icon", forKey: .kind)
      try container.encode(name.rawValue, forKey: .value)
      try container.encodeIfPresent(color?.rawValue, forKey: .color)
    case .emoji(let value):
      try container.encode("emoji", forKey: .kind)
      try container.encode(value, forKey: .value)
    case .image(let value, let dataUrl):
      try container.encode("image", forKey: .kind)
      try container.encode(value, forKey: .value)
      try container.encodeIfPresent(dataUrl, forKey: .dataUrl)
    }
  }
}

/// Validated raster or SVG payload decoded from a `ProjectIcon.image` `data:` URL.
public struct ProjectIconImagePayload: Equatable, Sendable {
  public let mimeType: ProjectIconImageMimeType
  public let data: Data
  /// Pixel width verified from the raster image header (`nil` for SVG).
  public let pixelWidth: Int?
  /// Pixel height verified from the raster image header (`nil` for SVG).
  public let pixelHeight: Int?

  public init(
    mimeType: ProjectIconImageMimeType,
    data: Data,
    pixelWidth: Int? = nil,
    pixelHeight: Int? = nil
  ) {
    self.mimeType = mimeType
    self.data = data
    self.pixelWidth = pixelWidth
    self.pixelHeight = pixelHeight
  }

  /// True when the payload is an SVG document (`image/svg+xml`).
  public var isSVG: Bool { mimeType == .svg }

  /// Decodes UTF-8 SVG markup when `isSVG` is true and the payload contains an `<svg` element.
  public var svgMarkup: String? {
    guard isSVG, !data.contains(0),
      let text = String(data: data, encoding: .utf8),
      text.range(of: "<svg", options: .caseInsensitive) != nil
    else { return nil }
    return text
  }

  /// Decodes and verifies a project icon `data:` URL: checks envelope syntax, MIME type, raw byte
  /// limits (`<= 32 KiB` for PNG/WebP, `<= 16 KiB` for SVG), magic-byte match, raster pixel bounds
  /// (`<= 64px`), and UTF-8 SVG structure.
  public static func decode(dataUrl: String) -> ProjectIconImagePayload? {
    guard let parsed = ProjectIcon.parseImageDataUrlEnvelope(dataUrl) else { return nil }
    switch parsed.mimeType {
    case .png:
      guard let size = Self.pngDimensions(parsed.data),
        size.width <= ProjectIcon.imageMaxPixels,
        size.height <= ProjectIcon.imageMaxPixels
      else { return nil }
      return ProjectIconImagePayload(
        mimeType: .png,
        data: parsed.data,
        pixelWidth: size.width,
        pixelHeight: size.height
      )
    case .webp:
      guard let size = Self.webpDimensions(parsed.data),
        size.width <= ProjectIcon.imageMaxPixels,
        size.height <= ProjectIcon.imageMaxPixels
      else { return nil }
      return ProjectIconImagePayload(
        mimeType: .webp,
        data: parsed.data,
        pixelWidth: size.width,
        pixelHeight: size.height
      )
    case .svg:
      guard !parsed.data.contains(0),
        let text = String(data: parsed.data, encoding: .utf8),
        text.range(of: "<svg", options: .caseInsensitive) != nil
      else { return nil }
      return ProjectIconImagePayload(mimeType: .svg, data: parsed.data)
    }
  }

  private static func byte(_ data: Data, at offset: Int) -> UInt8 {
    data[data.startIndex + offset]
  }

  private static func matchesASCII(_ data: Data, at offset: Int, _ expected: StaticString) -> Bool {
    let count = expected.utf8CodeUnitCount
    guard offset >= 0, offset + count <= data.count else { return false }
    return expected.withUTF8Buffer { buffer in
      for i in 0..<count where byte(data, at: offset + i) != buffer[i] {
        return false
      }
      return true
    }
  }

  private static func readUInt32BE(_ data: Data, at offset: Int) -> UInt32 {
    (UInt32(byte(data, at: offset)) << 24)
      | (UInt32(byte(data, at: offset + 1)) << 16)
      | (UInt32(byte(data, at: offset + 2)) << 8)
      | UInt32(byte(data, at: offset + 3))
  }

  private static func pngDimensions(_ data: Data) -> (width: Int, height: Int)? {
    guard data.count >= 24 else { return nil }
    let magic: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    for i in 0..<8 where byte(data, at: i) != magic[i] {
      return nil
    }
    guard matchesASCII(data, at: 12, "IHDR") else { return nil }
    let width = readUInt32BE(data, at: 16)
    let height = readUInt32BE(data, at: 20)
    guard width > 0, height > 0,
      width <= UInt32(ProjectIcon.imageMaxPixels),
      height <= UInt32(ProjectIcon.imageMaxPixels)
    else { return nil }
    return (Int(width), Int(height))
  }

  private static func webpDimensions(_ data: Data) -> (width: Int, height: Int)? {
    guard data.count >= 16,
      matchesASCII(data, at: 0, "RIFF"),
      matchesASCII(data, at: 8, "WEBP")
    else { return nil }
    if matchesASCII(data, at: 12, "VP8 ") {
      guard data.count >= 30,
        byte(data, at: 23) == 0x9D,
        byte(data, at: 24) == 0x01,
        byte(data, at: 25) == 0x2A
      else { return nil }
      let width = (Int(byte(data, at: 26)) | (Int(byte(data, at: 27)) << 8)) & 0x3FFF
      let height = (Int(byte(data, at: 28)) | (Int(byte(data, at: 29)) << 8)) & 0x3FFF
      return width > 0 && height > 0 ? (width, height) : nil
    }
    if matchesASCII(data, at: 12, "VP8L") {
      guard data.count >= 25, byte(data, at: 20) == 0x2F else { return nil }
      let b0 = Int(byte(data, at: 21))
      let b1 = Int(byte(data, at: 22))
      let b2 = Int(byte(data, at: 23))
      let b3 = Int(byte(data, at: 24))
      let width = 1 + (((b1 & 0x3F) << 8) | b0)
      let height = 1 + (((b3 & 0x0F) << 10) | (b2 << 2) | ((b1 & 0xC0) >> 6))
      return width > 0 && height > 0 ? (width, height) : nil
    }
    if matchesASCII(data, at: 12, "VP8X") {
      guard data.count >= 30 else { return nil }
      let width =
        1 + (Int(byte(data, at: 24)) | (Int(byte(data, at: 25)) << 8) | (Int(byte(data, at: 26)) << 16))
      let height =
        1 + (Int(byte(data, at: 27)) | (Int(byte(data, at: 28)) << 8) | (Int(byte(data, at: 29)) << 16))
      return width > 0 && height > 0 ? (width, height) : nil
    }
    return nil
  }
}

/// Metadata for a curated built-in project icon entry.
public struct ProjectIconCatalogEntry: Hashable, Sendable, Identifiable {
  public let name: ProjectIconName
  /// Bilingual search terms (English and Simplified Chinese) aligned with the desktop picker.
  public let keywords: [String]

  public var id: ProjectIconName { name }
}

/// Curated catalog of built-in project icons, color presets, curated emojis, and picker logic.
public enum ProjectIconCatalog {
  /// All 42 built-in project icons in canonical picker order with bilingual search keywords.
  public static let entries: [ProjectIconCatalogEntry] = [
    .init(name: .folder, keywords: ["folder", "dir", "directory", "文件夹", "目录"]),
    .init(name: .code, keywords: ["code", "dev", "source", "programming", "代码", "开发"]),
    .init(name: .terminal, keywords: ["terminal", "cli", "shell", "console", "backend", "终端", "命令行", "后端"]),
    .init(name: .gitBranch, keywords: ["git", "branch", "repo", "version", "分支", "仓库"]),
    .init(name: .bug, keywords: ["bug", "debug", "fix", "test", "调试", "测试", "修复"]),
    .init(name: .wrench, keywords: ["wrench", "tool", "tools", "build", "utils", "工具", "构建"]),
    .init(name: .settings, keywords: ["settings", "config", "gear", "ops", "设置", "配置", "运维"]),
    .init(name: .globe, keywords: ["globe", "web", "frontend", "site", "network", "网页", "前端", "网站", "地球"]),
    .init(name: .server, keywords: ["server", "api", "infra", "service", "backend", "服务器", "服务", "接口"]),
    .init(name: .database, keywords: ["database", "db", "sql", "storage", "data", "数据库", "存储", "数据"]),
    .init(name: .cloud, keywords: ["cloud", "deploy", "sync", "saas", "云", "云端", "部署"]),
    .init(name: .cpu, keywords: ["cpu", "chip", "hardware", "kernel", "system", "芯片", "硬件", "系统", "内核"]),
    .init(name: .smartphone, keywords: ["smartphone", "mobile", "phone", "ios", "android", "app", "手机", "移动", "客户端"]),
    .init(name: .laptop, keywords: ["laptop", "desktop", "computer", "mac", "client", "桌面", "电脑", "客户端"]),
    .init(name: .sparkles, keywords: ["sparkles", "ai", "llm", "magic", "agent", "智能", "灵感", "星光"]),
    .init(name: .brain, keywords: ["brain", "ai", "ml", "model", "research", "大脑", "人工智能", "模型", "研究"]),
    .init(name: .robot, keywords: ["robot", "bot", "agent", "automation", "机器人", "自动化", "智能体"]),
    .init(name: .flask, keywords: ["flask", "lab", "labs", "experiment", "demo", "prototype", "实验", "试验", "原型"]),
    .init(name: .rocket, keywords: ["rocket", "launch", "ship", "startup", "release", "火箭", "发布", "启动"]),
    .init(name: .bolt, keywords: ["bolt", "flash", "fast", "speed", "performance", "闪电", "性能", "加速"]),
    .init(
      name: .palette,
      keywords: ["palette", "design", "ui", "art", "theme", "color", "设计", "调色板", "画板", "主题"]),
    .init(name: .layers, keywords: ["layers", "stack", "architecture", "design", "图层", "架构", "栈"]),
    .init(name: .cube, keywords: ["cube", "module", "sdk", "3d", "block", "模块", "组件", "立方体"]),
    .init(name: .package, keywords: ["package", "box", "library", "npm", "release", "包", "依赖", "组件库"]),
    .init(name: .file, keywords: ["file", "doc", "document", "text", "文件", "文档"]),
    .init(name: .book, keywords: ["book", "docs", "wiki", "guide", "manual", "书", "书本", "文档库", "知识库"]),
    .init(name: .notebook, keywords: ["notebook", "note", "notes", "journal", "memo", "笔记", "备忘"]),
    .init(
      name: .briefcase,
      keywords: ["briefcase", "work", "business", "client", "company", "工作", "商务", "公司", "客户"]),
    .init(
      name: .chart,
      keywords: ["chart", "analytics", "metrics", "finance", "report", "图表", "分析", "指标", "报表"]),
    .init(name: .shield, keywords: ["shield", "security", "auth", "guard", "safe", "安全", "盾牌", "防护"]),
    .init(name: .lock, keywords: ["lock", "private", "secret", "vault", "crypto", "锁", "加密", "私密"]),
    .init(name: .compass, keywords: ["compass", "explore", "roadmap", "navigation", "指南针", "探索", "路线图"]),
    .init(name: .home, keywords: ["home", "personal", "local", "main", "首页", "个人", "主项目"]),
    .init(name: .star, keywords: ["star", "favorite", "important", "featured", "星标", "收藏", "重要"]),
    .init(name: .heart, keywords: ["heart", "love", "hobby", "life", "心", "喜欢", "生活", "爱好"]),
    .init(name: .flame, keywords: ["flame", "fire", "hot", "urgent", "prod", "火焰", "热门", "紧急", "核心"]),
    .init(name: .bulb, keywords: ["bulb", "idea", "brainstorm", "draft", "灯泡", "想法", "创意"]),
    .init(name: .coffee, keywords: ["coffee", "side", "casual", "daily", "咖啡", "日常", "副业"]),
    .init(name: .gamepad, keywords: ["gamepad", "game", "play", "fun", "游戏", "手柄", "娱乐"]),
    .init(name: .music, keywords: ["music", "audio", "sound", "media", "音乐", "音频", "声音"]),
    .init(name: .camera, keywords: ["camera", "photo", "video", "media", "image", "相机", "影像", "图片", "视频"]),
    .init(name: .bookmark, keywords: ["bookmark", "reading", "reference", "archive", "书签", "参考", "归档"]),
  ]

  /// Preset color swatches: `nil` represents the default neutral tint, followed by all 8 colors.
  public static let colorSwatches: [ProjectIconColor?] = [nil] + ProjectIconColor.allCases.map(Optional.some)

  /// All 48 curated emojis aligned with the desktop picker.
  public static let curatedEmojis: [String] = [
    "🚀", "💻", "⚡", "🛠️", "🐛", "🧪", "🌐", "📡",
    "🗄️", "☁️", "🤖", "🧠", "✨", "🎨", "📦", "📱",
    "🖥️", "🔒", "🛡️", "📚", "📝", "📊", "📈", "💼",
    "🧭", "🎯", "🔥", "💡", "⭐", "❤️", "🌱", "🌿",
    "🦊", "🐱", "🐙", "🐳", "🦀", "🐍", "💎", "🔮",
    "🎵", "📷", "🎮", "☕", "🏠", "🌍", "🏁", "📌",
  ]

  /// Filters built-in project icons by English/Chinese keywords, canonical icon names, or optional
  /// localized labels. Multi-word queries require every whitespace-separated term to match.
  public static func filterIcons(
    query: String, localizedLabel: ((ProjectIconName) -> String)? = nil
  ) -> [ProjectIconCatalogEntry] {
    let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !needle.isEmpty else { return entries }
    let terms = needle.split(whereSeparator: \.isWhitespace).map(String.init)
    guard !terms.isEmpty else { return entries }
    return entries.filter { entry in
      let label = localizedLabel?(entry.name).lowercased()
      return terms.allSatisfy { term in
        if entry.name.rawValue.contains(term) { return true }
        if let label, label.contains(term) { return true }
        return entry.keywords.contains { $0.lowercased().contains(term) }
      }
    }
  }

  /// Selects a built-in icon while preserving the currently active preset color.
  public static func pickBuiltInIcon(_ name: ProjectIconName, activeColor: ProjectIconColor?) -> ProjectIcon {
    .icon(name, color: activeColor)
  }

  /// Applies a preset color swatch to the current draft icon, defaulting to `.folder` when the
  /// draft is unset or currently an emoji.
  public static func pickColor(_ color: ProjectIconColor?, current: ProjectIcon?) -> ProjectIcon {
    if case .icon(let name, _) = current {
      return .icon(name, color: color)
    }
    return .icon(.folder, color: color)
  }

  /// Parses user-entered custom emoji input into a `.emoji` icon, or `nil` when invalid.
  public static func applyCustomEmoji(_ raw: String) -> ProjectIcon? {
    guard let emoji = ProjectIcon.extractSingleEmoji(raw) else { return nil }
    return .emoji(emoji)
  }
}

/// Platform-independent single emoji grapheme validator matching the host's
/// `extractSingleProjectEmoji` rules across iOS and macOS test runs.
private enum ProjectEmojiValidator {
  private static let keycapScalar: UInt32 = 0x20E3
  private static let variationEmoji: UInt32 = 0xFE0F
  private static let regionalStart: UInt32 = 0x1F1E6
  private static let regionalEnd: UInt32 = 0x1F1FF

  // Sorted inclusive (start, end) ranges matching Unicode Extended_Pictographic.
  private static let extendedPictographicRanges: [(UInt32, UInt32)] = [
    (0xA9, 0xA9),
    (0xAE, 0xAE),
    (0x203C, 0x203C),
    (0x2049, 0x2049),
    (0x2122, 0x2122),
    (0x2139, 0x2139),
    (0x2194, 0x2199),
    (0x21A9, 0x21AA),
    (0x231A, 0x231B),
    (0x2328, 0x2328),
    (0x23CF, 0x23CF),
    (0x23E9, 0x23F3),
    (0x23F8, 0x23FA),
    (0x24C2, 0x24C2),
    (0x25AA, 0x25AB),
    (0x25B6, 0x25B6),
    (0x25C0, 0x25C0),
    (0x25FB, 0x25FE),
    (0x2600, 0x2604),
    (0x260E, 0x260E),
    (0x2611, 0x2611),
    (0x2614, 0x2615),
    (0x2618, 0x2618),
    (0x261D, 0x261D),
    (0x2620, 0x2620),
    (0x2622, 0x2623),
    (0x2626, 0x2626),
    (0x262A, 0x262A),
    (0x262E, 0x262F),
    (0x2638, 0x263A),
    (0x2640, 0x2640),
    (0x2642, 0x2642),
    (0x2648, 0x2653),
    (0x265F, 0x2660),
    (0x2663, 0x2663),
    (0x2665, 0x2666),
    (0x2668, 0x2668),
    (0x267B, 0x267B),
    (0x267E, 0x267F),
    (0x2692, 0x2697),
    (0x2699, 0x2699),
    (0x269B, 0x269C),
    (0x26A0, 0x26A1),
    (0x26A7, 0x26A7),
    (0x26AA, 0x26AB),
    (0x26B0, 0x26B1),
    (0x26BD, 0x26BE),
    (0x26C4, 0x26C5),
    (0x26C8, 0x26C8),
    (0x26CE, 0x26CF),
    (0x26D1, 0x26D1),
    (0x26D3, 0x26D4),
    (0x26E9, 0x26EA),
    (0x26F0, 0x26F5),
    (0x26F7, 0x26FA),
    (0x26FD, 0x26FD),
    (0x2702, 0x2702),
    (0x2705, 0x2705),
    (0x2708, 0x270D),
    (0x270F, 0x270F),
    (0x2712, 0x2712),
    (0x2714, 0x2714),
    (0x2716, 0x2716),
    (0x271D, 0x271D),
    (0x2721, 0x2721),
    (0x2728, 0x2728),
    (0x2733, 0x2734),
    (0x2744, 0x2744),
    (0x2747, 0x2747),
    (0x274C, 0x274C),
    (0x274E, 0x274E),
    (0x2753, 0x2755),
    (0x2757, 0x2757),
    (0x2763, 0x2764),
    (0x2795, 0x2797),
    (0x27A1, 0x27A1),
    (0x27B0, 0x27B0),
    (0x27BF, 0x27BF),
    (0x2934, 0x2935),
    (0x2B05, 0x2B07),
    (0x2B1B, 0x2B1C),
    (0x2B50, 0x2B50),
    (0x2B55, 0x2B55),
    (0x3030, 0x3030),
    (0x303D, 0x303D),
    (0x3297, 0x3297),
    (0x3299, 0x3299),
    (0x1F004, 0x1F004),
    (0x1F02C, 0x1F02F),
    (0x1F094, 0x1F09F),
    (0x1F0AF, 0x1F0B0),
    (0x1F0C0, 0x1F0C0),
    (0x1F0CF, 0x1F0D0),
    (0x1F0F6, 0x1F0FF),
    (0x1F170, 0x1F171),
    (0x1F17E, 0x1F17F),
    (0x1F18E, 0x1F18E),
    (0x1F191, 0x1F19A),
    (0x1F1AE, 0x1F1E5),
    (0x1F201, 0x1F20F),
    (0x1F21A, 0x1F21A),
    (0x1F22F, 0x1F22F),
    (0x1F232, 0x1F23A),
    (0x1F23C, 0x1F23F),
    (0x1F249, 0x1F25F),
    (0x1F266, 0x1F321),
    (0x1F324, 0x1F393),
    (0x1F396, 0x1F397),
    (0x1F399, 0x1F39B),
    (0x1F39E, 0x1F3F0),
    (0x1F3F3, 0x1F3F5),
    (0x1F3F7, 0x1F3FA),
    (0x1F400, 0x1F4FD),
    (0x1F4FF, 0x1F53D),
    (0x1F549, 0x1F54E),
    (0x1F550, 0x1F567),
    (0x1F56F, 0x1F570),
    (0x1F573, 0x1F57A),
    (0x1F587, 0x1F587),
    (0x1F58A, 0x1F58D),
    (0x1F590, 0x1F590),
    (0x1F595, 0x1F596),
    (0x1F5A4, 0x1F5A5),
    (0x1F5A8, 0x1F5A8),
    (0x1F5B1, 0x1F5B2),
    (0x1F5BC, 0x1F5BC),
    (0x1F5C2, 0x1F5C4),
    (0x1F5D1, 0x1F5D3),
    (0x1F5DC, 0x1F5DE),
    (0x1F5E1, 0x1F5E1),
    (0x1F5E3, 0x1F5E3),
    (0x1F5E8, 0x1F5E8),
    (0x1F5EF, 0x1F5EF),
    (0x1F5F3, 0x1F5F3),
    (0x1F5FA, 0x1F64F),
    (0x1F680, 0x1F6C5),
    (0x1F6CB, 0x1F6D2),
    (0x1F6D5, 0x1F6E5),
    (0x1F6E9, 0x1F6E9),
    (0x1F6EB, 0x1F6F0),
    (0x1F6F3, 0x1F6FF),
    (0x1F7DA, 0x1F7FF),
    (0x1F80C, 0x1F80F),
    (0x1F848, 0x1F84F),
    (0x1F85A, 0x1F85F),
    (0x1F888, 0x1F88F),
    (0x1F8AE, 0x1F8AF),
    (0x1F8BC, 0x1F8BF),
    (0x1F8C2, 0x1F8CF),
    (0x1F8D9, 0x1F8FF),
    (0x1F90C, 0x1F93A),
    (0x1F93C, 0x1F945),
    (0x1F947, 0x1F9FF),
    (0x1FA58, 0x1FA5F),
    (0x1FA6E, 0x1FAFF),
    (0x1FC00, 0x1FFFD),
  ]

  static func extractSingleEmoji(_ raw: String) -> String? {
    for scalar in raw.unicodeScalars where scalar.value <= 0x1F || scalar.value == 0x7F {
      return nil
    }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.utf16.count <= ProjectIcon.emojiMaxUTF16Length else {
      return nil
    }
    // Swift `String` elements are UAX #29 extended grapheme clusters.
    guard trimmed.count == 1 else { return nil }
    let scalars = Array(trimmed.unicodeScalars)
    guard isEmojiGrapheme(scalars) else { return nil }
    return trimmed
  }

  private static func isEmojiGrapheme(_ scalars: [Unicode.Scalar]) -> Bool {
    if isRegionalFlag(scalars) || isKeycapSequence(scalars) {
      return true
    }
    return scalars.contains { isExtendedPictographic($0.value) }
  }

  private static func isRegionalFlag(_ scalars: [Unicode.Scalar]) -> Bool {
    scalars.count == 2
      && (regionalStart...regionalEnd).contains(scalars[0].value)
      && (regionalStart...regionalEnd).contains(scalars[1].value)
  }

  private static func isKeycapSequence(_ scalars: [Unicode.Scalar]) -> Bool {
    switch scalars.count {
    case 2:
      return isKeycapBase(scalars[0].value) && scalars[1].value == keycapScalar
    case 3:
      return isKeycapBase(scalars[0].value)
        && scalars[1].value == variationEmoji
        && scalars[2].value == keycapScalar
    default:
      return false
    }
  }

  private static func isKeycapBase(_ value: UInt32) -> Bool {
    value == 0x23 || value == 0x2A || (0x30...0x39).contains(value)
  }

  private static func isExtendedPictographic(_ value: UInt32) -> Bool {
    var low = 0
    var high = extendedPictographicRanges.count - 1
    while low <= high {
      let mid = (low + high) >> 1
      let range = extendedPictographicRanges[mid]
      if value < range.0 {
        high = mid - 1
      } else if value > range.1 {
        low = mid + 1
      } else {
        return true
      }
    }
    return false
  }
}
