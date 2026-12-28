import CryptoKit
import Foundation

// Domain models for Kettu Bots: persistent cross-computer coordinators, origami/monogram/image
// avatars, cross-computer targets, plugin-provided external channels, dispatch ledger requests,
// and thread entries. Field names match the host JSON contract; timestamps are milliseconds since 1970.

/// 12 只扁平折纸动物预设（绝不复用 Agent 厂商 Logo），同时兼容旧版 7 个预设名的自动映射。
public enum BotAvatarPreset: Hashable, Sendable, Codable {
  case whale
  case fox
  case elephant
  case penguin
  case rabbit
  case bear
  case owl
  case lion
  case turtle
  case snail
  case bat
  case lamb
  case other(String)

  /// 兼容旧版预设名称的静态别名（映射到最接近的折纸动物，与桌面端 `LEGACY_BOT_AVATAR_PRESETS` 一致）。
  public static let architect: BotAvatarPreset = .fox
  public static let sentinel: BotAvatarPreset = .penguin
  public static let scribe: BotAvatarPreset = .bear
  public static let courier: BotAvatarPreset = .rabbit
  public static let compass: BotAvatarPreset = .lion
  public static let anvil: BotAvatarPreset = .elephant
  public static let spark: BotAvatarPreset = .whale

  /// 全部 12 只内置扁平折纸动物预设，顺序与桌面端一致。
  public static let allPresets: [BotAvatarPreset] = [
    .whale, .fox, .elephant, .penguin, .rabbit, .bear,
    .owl, .lion, .turtle, .snail, .bat, .lamb,
  ]

  public var rawValue: String {
    switch self {
    case .whale: "whale"
    case .fox: "fox"
    case .elephant: "elephant"
    case .penguin: "penguin"
    case .rabbit: "rabbit"
    case .bear: "bear"
    case .owl: "owl"
    case .lion: "lion"
    case .turtle: "turtle"
    case .snail: "snail"
    case .bat: "bat"
    case .lamb: "lamb"
    case .other(let value): value
    }
  }

  /// 归一化后的已知折纸动物（未知值回退到 `.fox`）。
  public var resolvedAnimal: BotAvatarPreset {
    switch self {
    case .other(let raw):
      let mapped = BotAvatarPreset(rawValue: raw)
      if case .other = mapped { return .fox }
      return mapped
    default:
      return self
    }
  }

  /// 兼容旧代码的资源名属性。
  public var assetName: String {
    "BotAvatar-\(animalName)"
  }

  /// 动物英文名（用于绘制与辅助读屏）。
  public var animalName: String {
    resolvedAnimal.rawValue
  }

  /// 旧版宿主机（尚未升级 12 折纸预设前）可识别的旧预设 ID 映射。
  public var legacyRawValue: String {
    switch resolvedAnimal {
    case .whale: "spark"
    case .fox: "architect"
    case .elephant: "anvil"
    case .penguin: "sentinel"
    case .rabbit: "courier"
    case .bear: "scribe"
    case .owl: "owl"
    case .lion: "compass"
    case .turtle: "scribe"
    case .snail: "courier"
    case .bat: "sentinel"
    case .lamb: "spark"
    case .other: "architect"
    }
  }

  /// 返回使用旧预设 ID 编码的回退枚举，用于向旧版宿主机提交 avatar。
  public var legacyCompatPreset: BotAvatarPreset {
    let legacy = legacyRawValue
    return legacy == rawValue ? self : .other(legacy)
  }

  public init(rawValue: String) {
    switch rawValue {
    case "whale", "spark": self = .whale
    case "fox", "architect": self = .fox
    case "elephant", "anvil": self = .elephant
    case "penguin", "sentinel": self = .penguin
    case "rabbit", "courier": self = .rabbit
    case "bear", "scribe": self = .bear
    case "owl": self = .owl
    case "lion", "compass": self = .lion
    case "turtle": self = .turtle
    case "snail": self = .snail
    case "bat": self = .bat
    case "lamb": self = .lamb
    default: self = .other(rawValue)
    }
  }

  public init(from decoder: any Decoder) throws {
    let value = try decoder.singleValueContainer().decode(String.self)
    self.init(rawValue: value)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(rawValue)
  }
}

/// Curated background palettes shared by preset and monogram Bot avatars.
public enum BotAvatarPalette: String, Codable, Hashable, Sendable, CaseIterable {
  case fox, slate, sage, indigo, amber, rose, cyan, plum

  public init(from decoder: any Decoder) throws {
    let value = try decoder.singleValueContainer().decode(String.self)
    self = BotAvatarPalette(rawValue: value) ?? .fox
  }
}

/// Expression states supported by Bot avatar packs (aligns with host `BOT_AVATAR_STATES`).
public enum BotAvatarExpressionState: String, Codable, Hashable, Sendable, CaseIterable {
  case idle
  case working
  case needs
  case paused
  case done

  /// Maps a Bot's visual status and unread completion flag to its corresponding expression state.
  public static func from(status: BotStatus?, unread: Bool = false) -> BotAvatarExpressionState {
    switch status {
    case .needsYou: .needs
    case .running: .working
    case .paused: .paused
    case .idle, nil: unread ? .done : .idle
    }
  }
}

/// Rendering mode for a character inside an installed Bot avatar pack.
public enum BotAvatarPackMode: Hashable, Sendable, Codable {
  case tinted
  case fullBleed
  case other(String)

  public var rawValue: String {
    switch self {
    case .tinted: "tinted"
    case .fullBleed: "fullBleed"
    case .other(let value): value
    }
  }

  public init(rawValue: String) {
    switch rawValue {
    case "tinted": self = .tinted
    case "fullBleed": self = .fullBleed
    default: self = .other(rawValue)
    }
  }

  public init(from decoder: any Decoder) throws {
    let value = try decoder.singleValueContainer().decode(String.self)
    self.init(rawValue: value)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(rawValue)
  }
}

/// Bot avatar descriptor: bundled origami preset, monogram tile, uploaded image, or installed pack copy.
public enum BotAvatar: Codable, Hashable, Sendable {
  public struct Crop: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var scale: Double

    public init(x: Double, y: Double, scale: Double) {
      self.x = x
      self.y = y
      self.scale = scale
    }
  }

  /// Installed Bot avatar pack copy stored inside the Bot's directory on the host (`kind: "pack"`).
  public struct Pack: Hashable, Sendable {
    public var packId: String
    public var avatarId: String
    public var mode: BotAvatarPackMode
    public var palette: BotAvatarPalette?
    /// Idle primary image file copied inside the Bot folder (fallback for pack removal).
    public var file: String
    /// Optional per-state image files copied inside the Bot folder, keyed by expression state.
    public var stateFiles: [String: String]?
    /// Optional self-contained declarative motion rig JSON copied inside the Bot folder.
    public var rigFile: String?
    /// Optional sprite image files copied inside the Bot folder for `rigFile` layers.
    public var rigAssets: [String]?
    /// Additional unrecognized keys from newer hosts preserved losslessly across decode/encode round-trips.
    public var extraFields: JSONObject

    static let knownKeys: Set<String> = [
      "kind", "packId", "avatarId", "mode", "palette", "file", "stateFiles", "rigFile", "rigAssets",
    ]

    public init(
      packId: String,
      avatarId: String,
      mode: BotAvatarPackMode = .fullBleed,
      palette: BotAvatarPalette? = nil,
      file: String,
      stateFiles: [String: String]? = nil,
      rigFile: String? = nil,
      rigAssets: [String]? = nil,
      extraFields: JSONObject = [:]
    ) {
      self.packId = packId
      self.avatarId = avatarId
      self.mode = mode
      self.palette = palette
      self.file = file
      self.stateFiles = stateFiles
      self.rigFile = rigFile
      self.rigAssets = rigAssets
      self.extraFields = extraFields
    }

    /// Background tile palette behind transparent artwork or loading fallback monograms.
    public var tilePalette: BotAvatarPalette {
      mode == .tinted ? (palette ?? .fox) : .slate
    }

    /// Primary/idle fallback filename, preferring `file` then `stateFiles["idle"]`.
    public var primaryFile: String {
      if !file.isEmpty { return file }
      if let idle = stateFiles?[BotAvatarExpressionState.idle.rawValue], !idle.isEmpty {
        return idle
      }
      return ""
    }

    /// Resolves the best available asset filename for an expression state, falling back to `primaryFile`.
    public func assetFile(for state: BotAvatarExpressionState) -> String {
      if let match = stateFiles?[state.rawValue], !match.isEmpty {
        return match
      }
      return primaryFile
    }

    /// Resolves the best available asset filename for a Bot visual status, falling back to `primaryFile`.
    public func assetFile(for status: BotStatus?, unread: Bool = false) -> String {
      assetFile(for: BotAvatarExpressionState.from(status: status, unread: unread))
    }
  }

  case preset(preset: BotAvatarPreset, palette: BotAvatarPalette)
  case monogram(text: String, palette: BotAvatarPalette)
  case image(file: String, crop: Crop?)
  case pack(Pack)

  /// Legacy-compatible avatar representation that maps the 12 origami presets to the older 8 IDs.
  public var legacyCompat: BotAvatar {
    switch self {
    case .preset(let preset, let palette):
      .preset(preset: preset.legacyCompatPreset, palette: palette)
    case .monogram, .image, .pack:
      self
    }
  }

  /// Resolves the host avatar asset filename to fetch via `bots.readAvatar`, if this avatar is file-backed.
  public func assetFile(for status: BotStatus? = nil, unread: Bool = false) -> String? {
    switch self {
    case .preset, .monogram:
      return nil
    case .image(let file, _):
      return file.isEmpty ? nil : file
    case .pack(let pack):
      let resolved = pack.assetFile(for: status, unread: unread)
      return resolved.isEmpty ? nil : resolved
    }
  }

  /// Primary fallback asset filename for file-backed avatars (`image` or `pack`).
  public var primaryAssetFile: String? {
    switch self {
    case .preset, .monogram:
      return nil
    case .image(let file, _):
      return file.isEmpty ? nil : file
    case .pack(let pack):
      let primary = pack.primaryFile
      return primary.isEmpty ? nil : primary
    }
  }

  /// Every image file this avatar is drawn from.
  public var assetFiles: Set<String> {
    var files: Set<String> = []
    if let primaryAssetFile { files.insert(primaryAssetFile) }
    if case .pack(let pack) = self { files.formUnion(pack.stateFiles?.values.filter { !$0.isEmpty } ?? []) }
    return files
  }

  /// Whether the host named `file` after its content (`avatar.<12 hex digits>.png`), so a copy under
  /// that name is never out of date. An avatar set on an older host keeps a name such as `avatar.png`,
  /// whatever picture is behind it.
  public static func isNamedByContent(_ file: String) -> Bool { digest(in: file) != nil }

  /// Whether `data` can be kept as `file`. The host answers with the avatar a Bot has now, whichever
  /// file was asked for, so a read that crosses a change brings another picture than the name's.
  public static func isContent(_ data: Data, of file: String) -> Bool {
    guard let digest = digest(in: file) else { return true }
    return SHA256.hash(data: data).prefix(6).map { String(format: "%02x", $0) }.joined() == digest
  }

  private static func digest(in file: String) -> Substring? {
    let parts = file.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count >= 3 else { return nil }
    let digest = parts[parts.count - 2]
    return digest.count == 12 && digest.allSatisfy { $0.isASCII && $0.isHexDigit } ? digest : nil
  }

  enum CodingKeys: String, CodingKey {
    case kind, preset, palette, text, file, crop
    case packId, avatarId, mode, stateFiles, rigFile, rigAssets
  }

  private struct DynamicCodingKey: CodingKey {
    var stringValue: String
    var intValue: Int?

    init?(stringValue: String) {
      self.stringValue = stringValue
      self.intValue = nil
    }

    init?(intValue: Int) {
      self.stringValue = String(intValue)
      self.intValue = intValue
    }
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? "preset"
    switch kind {
    case "monogram":
      let text = try c.decodeIfPresent(String.self, forKey: .text) ?? "B"
      let palette = try c.decodeIfPresent(BotAvatarPalette.self, forKey: .palette) ?? .fox
      self = .monogram(text: text, palette: palette)
    case "image":
      let file = try c.decodeIfPresent(String.self, forKey: .file) ?? ""
      let crop = try c.decodeIfPresent(Crop.self, forKey: .crop)
      self = .image(file: file, crop: crop)
    case "pack":
      let packId = try c.decodeIfPresent(String.self, forKey: .packId) ?? ""
      let avatarId = try c.decodeIfPresent(String.self, forKey: .avatarId) ?? ""
      let palette = try c.decodeIfPresent(BotAvatarPalette.self, forKey: .palette)
      let mode = try c.decodeIfPresent(BotAvatarPackMode.self, forKey: .mode) ?? (palette != nil ? .tinted : .fullBleed)
      let rawStateFiles = try c.decodeIfPresent(JSONObject.self, forKey: .stateFiles)
      let stateFiles = rawStateFiles?.compactMapValues(\.stringValue)
      let file =
        try c.decodeIfPresent(String.self, forKey: .file)
        ?? stateFiles?[BotAvatarExpressionState.idle.rawValue]
        ?? ""
      let rigFile = try c.decodeIfPresent(String.self, forKey: .rigFile)
      let rigAssets = try c.decodeIfPresent([String].self, forKey: .rigAssets)
      var extraFields: JSONObject = [:]
      let dynamic = try decoder.container(keyedBy: DynamicCodingKey.self)
      for key in dynamic.allKeys where !Pack.knownKeys.contains(key.stringValue) {
        if let value = try? dynamic.decode(JSONValue.self, forKey: key) {
          extraFields[key.stringValue] = value
        }
      }
      self = .pack(
        Pack(
          packId: packId,
          avatarId: avatarId,
          mode: mode,
          palette: palette,
          file: file,
          stateFiles: stateFiles,
          rigFile: rigFile,
          rigAssets: rigAssets,
          extraFields: extraFields
        )
      )
    default:
      let preset = try c.decodeIfPresent(BotAvatarPreset.self, forKey: .preset) ?? .architect
      let palette = try c.decodeIfPresent(BotAvatarPalette.self, forKey: .palette) ?? .fox
      self = .preset(preset: preset, palette: palette)
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .preset(let preset, let palette):
      try c.encode("preset", forKey: .kind)
      try c.encode(preset, forKey: .preset)
      try c.encode(palette, forKey: .palette)
    case .monogram(let text, let palette):
      try c.encode("monogram", forKey: .kind)
      try c.encode(text, forKey: .text)
      try c.encode(palette, forKey: .palette)
    case .image(let file, let crop):
      try c.encode("image", forKey: .kind)
      try c.encode(file, forKey: .file)
      try c.encodeIfPresent(crop, forKey: .crop)
    case .pack(let pack):
      if !pack.extraFields.isEmpty {
        var extra = encoder.container(keyedBy: DynamicCodingKey.self)
        for (key, value) in pack.extraFields where !Pack.knownKeys.contains(key) {
          if let codingKey = DynamicCodingKey(stringValue: key) {
            try extra.encode(value, forKey: codingKey)
          }
        }
      }
      try c.encode("pack", forKey: .kind)
      try c.encode(pack.packId, forKey: .packId)
      try c.encode(pack.avatarId, forKey: .avatarId)
      try c.encode(pack.mode, forKey: .mode)
      try c.encodeIfPresent(pack.palette, forKey: .palette)
      try c.encode(pack.file, forKey: .file)
      try c.encodeIfPresent(pack.stateFiles, forKey: .stateFiles)
      try c.encodeIfPresent(pack.rigFile, forKey: .rigFile)
      try c.encodeIfPresent(pack.rigAssets, forKey: .rigAssets)
    }
  }
}

/// Decoded image or SVG payload parsed from a `bots.readAvatar` data URL.
public struct BotAvatarAssetData: Equatable, Sendable {
  public let mimeType: String
  public let data: Data

  public init(mimeType: String, data: Data) {
    self.mimeType = mimeType
    self.data = data
  }

  /// True when the payload is an SVG document (`image/svg+xml`).
  public var isSVG: Bool {
    mimeType == "image/svg+xml"
  }

  /// Decodes UTF-8 SVG markup when `isSVG` is true and the payload contains an `<svg` root element.
  public var svgMarkup: String? {
    guard isSVG,
      let text = String(data: data, encoding: .utf8),
      text.range(of: "<svg", options: .caseInsensitive) != nil
    else { return nil }
    return text
  }

  /// Parses a `data:<mime>[;charset=...][;base64],<payload>` URL returned by `bots.readAvatar`.
  public static func parse(dataURL: String) -> BotAvatarAssetData? {
    let trimmed = dataURL.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.lowercased().hasPrefix("data:"),
      let comma = trimmed.firstIndex(of: ",")
    else { return nil }
    let meta = trimmed[trimmed.index(trimmed.startIndex, offsetBy: 5)..<comma]
    let parts = meta.split(separator: ";").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    let mimeType = (parts.first ?? "").lowercased()
    guard !mimeType.isEmpty else { return nil }
    let isBase64 = parts.dropFirst().contains { $0.caseInsensitiveCompare("base64") == .orderedSame }
    let body = String(trimmed[trimmed.index(after: comma)...])
    let data: Data?
    if isBase64 {
      data = Data(base64Encoded: body, options: [.ignoreUnknownCharacters])
    } else {
      data = body.removingPercentEncoding?.data(using: .utf8) ?? body.data(using: .utf8)
    }
    guard let data, !data.isEmpty else { return nil }
    return BotAvatarAssetData(mimeType: mimeType, data: data)
  }
}

/// Aggregate visual status of a Bot, prioritized as needs_you > running > paused > idle.
public enum BotStatus: String, Codable, Hashable, Sendable {
  case needsYou = "needs_you"
  case running
  case paused
  case idle

  public init(from decoder: any Decoder) throws {
    let value = try decoder.singleValueContainer().decode(String.self)
    self = BotStatus(rawValue: value) ?? .idle
  }
}

/// Live adapter connection state for a plugin-provided Bot channel.
public enum BotChannelConnectionState: String, Codable, Hashable, Sendable {
  case off
  case connecting
  case connected
  case reconnecting
  case error

  public init(from decoder: any Decoder) throws {
    let value = try decoder.singleValueContainer().decode(String.self)
    self = BotChannelConnectionState(rawValue: value) ?? .off
  }
}

/// Active 6-digit owner pairing code generated for a channel on the Home Host.
public struct BotPairingCode: Codable, Hashable, Sendable {
  public var code: String
  public var expiresAt: Double

  public init(code: String, expiresAt: Double) {
    self.code = code
    self.expiresAt = expiresAt
  }
}

/// 单个 Bot 对某个已安装渠道插件的绑定配置（`plugin:<pluginId>:<channelId>`）。
public struct BotChannelBinding: Codable, Hashable, Sendable {
  public var enabled: Bool
  /// 群回复方式覆盖（`review_first` | `auto` | `kettu_only` | `summary` | `full`）。
  public var replyMode: String?
  /// 回复长度覆盖（`summary` | `full`）。
  public var replyLength: String?
  /// 路由作用域列表（如 GitHub 的 `owner/repo`）。
  public var scope: [String]?
  /// 该入口允许的最高权限级别（最高 `commands`，永不为 `full`）。
  public var maxLevel: BotGrantLevel?
  /// 该入口新对话使用的 Agent/模型/推理强度；为空时沿用 Bot 默认配置。
  public var start: BotChatStart?
  /// 该入口群聊默认改代码的目标项目；为空时在 Bot 自己空间运行。
  public var project: BotChannelProject?

  public init(
    enabled: Bool = false, replyMode: String? = nil, replyLength: String? = nil,
    scope: [String]? = nil, maxLevel: BotGrantLevel? = nil, start: BotChatStart? = nil,
    project: BotChannelProject? = nil
  ) {
    self.enabled = enabled
    self.replyMode = replyMode
    self.replyLength = replyLength
    self.scope = scope
    self.maxLevel = maxLevel
    self.start = start
    self.project = project
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
    replyMode = try c.decodeIfPresent(String.self, forKey: .replyMode)
    replyLength = try c.decodeIfPresent(String.self, forKey: .replyLength)
    scope = try c.decodeIfPresent([String].self, forKey: .scope)
    maxLevel = try c.decodeIfPresent(BotGrantLevel.self, forKey: .maxLevel)
    start = try c.decodeIfPresent(BotChatStart.self, forKey: .start)
    project = try c.decodeIfPresent(BotChannelProject.self, forKey: .project)
  }
}

/// Per-Bot channel bindings keyed by `plugin:<pluginId>:<channelId>` (zero plaintext secrets).
public typealias BotChannelsConfig = [String: BotChannelBinding]

/// Host-level shared configuration for one plugin Bot channel (persisted once across all Bots).
public struct BotChannelConfig: Codable, Hashable, Sendable {
  public var enabled: Bool
  /// Default Bot receiving messages that omit an explicit `@handle` or `/handle`.
  public var defaultBotId: String?
  /// Authorized owner sender IDs paired via 6-digit `/pair <code>`.
  public var ownerIds: [String]
  /// Whether group/topic mentions are accepted (always isolated from main chat).
  public var allowGroupMention: Bool
  /// Optional allowlist of group/room chat IDs.
  public var allowedChatIds: [String]

  public static let standard = BotChannelConfig(
    enabled: false, defaultBotId: nil, ownerIds: [], allowGroupMention: false, allowedChatIds: [])

  public init(
    enabled: Bool = false, defaultBotId: String? = nil, ownerIds: [String] = [],
    allowGroupMention: Bool = false, allowedChatIds: [String] = []
  ) {
    self.enabled = enabled
    self.defaultBotId = defaultBotId
    self.ownerIds = ownerIds
    self.allowGroupMention = allowGroupMention
    self.allowedChatIds = allowedChatIds
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
    defaultBotId = try c.decodeIfPresent(String.self, forKey: .defaultBotId)
    ownerIds = try c.decodeIfPresent([String].self, forKey: .ownerIds) ?? []
    allowGroupMention = try c.decodeIfPresent(Bool.self, forKey: .allowGroupMention) ?? false
    allowedChatIds = try c.decodeIfPresent([String].self, forKey: .allowedChatIds) ?? []
  }
}

/// Capability flags declared by an installed plugin Bot channel.
public struct BotChannelCapabilities: Codable, Hashable, Sendable {
  public var direct: Bool?
  public var group: Bool?
  public var pairing: Bool?
  public var replyModes: [String]?
  public var scopes: Bool?
  public var sharedApp: Bool?

  public init(
    direct: Bool? = nil, group: Bool? = nil, pairing: Bool? = nil, replyModes: [String]? = nil,
    scopes: Bool? = nil, sharedApp: Bool? = nil
  ) {
    self.direct = direct
    self.group = group
    self.pairing = pairing
    self.replyModes = replyModes
    self.scopes = scopes
    self.sharedApp = sharedApp
  }
}

/// Live snapshot of an installed Bot channel plugin broadcast to desktop and mobile clients.
public struct BotChannelView: Codable, Hashable, Sendable, Identifiable {
  /// Global channel key: `plugin:<pluginId>:<channelId>`.
  public var channelKey: String
  public var pluginId: String
  public var pluginName: String
  public var pluginTitle: String
  public var pluginIcon: String?
  public var channelId: String
  /// Localized title map keyed by language tag (`en`, `zh-CN`, etc.).
  public var title: [String: String]
  /// Optional localized description map keyed by language tag.
  public var description: [String: String]?
  /// Short badge text shown on Bot headers and dispatch cards (e.g. TG, FS, GH, API).
  public var shortLabel: String
  public var capabilities: BotChannelCapabilities
  /// Template illustrating how to address a Bot on this channel, e.g. `@{{handle}} <task>`.
  public var howToAsk: String
  /// Required plugin settings not yet configured in the plugin's settings page.
  public var missingRequiredSettings: [String]
  public var config: BotChannelConfig
  public var state: BotChannelConnectionState
  public var detail: String?
  public var connectedAt: Double?
  public var pairingCode: BotPairingCode?
  /// 渠道运行模式（旧主机省略时默认为 `.shared`）。
  public var mode: BotChannelMode?
  /// 一对一连接渠道的凭据表单声明。
  public var connection: BotChannelConnectionSpec?
  /// 一对一连接渠道下各 Bot 的独立连接实时快照。
  public var connections: [BotChannelConnectionView]?

  public var id: String { channelKey }

  /// 实际生效的渠道模式（兼容旧主机）。
  public var effectiveMode: BotChannelMode {
    if let mode { return mode }
    if connection != nil { return .connections }
    return .shared
  }

  /// 查询指定 Bot 在该渠道上的独立连接视图。
  public func connection(for botId: String) -> BotChannelConnectionView? {
    connections?.first { $0.botId == botId }
  }

  public init(
    channelKey: String, pluginId: String, pluginName: String = "", pluginTitle: String = "",
    pluginIcon: String? = nil, channelId: String, title: [String: String] = [:],
    description: [String: String]? = nil, shortLabel: String = "",
    capabilities: BotChannelCapabilities = BotChannelCapabilities(), howToAsk: String = "@{{handle}} <task>",
    missingRequiredSettings: [String] = [], config: BotChannelConfig = .standard,
    state: BotChannelConnectionState = .off, detail: String? = nil, connectedAt: Double? = nil,
    pairingCode: BotPairingCode? = nil, mode: BotChannelMode? = nil,
    connection: BotChannelConnectionSpec? = nil, connections: [BotChannelConnectionView]? = nil
  ) {
    self.channelKey = channelKey
    self.pluginId = pluginId
    self.pluginName = pluginName
    self.pluginTitle = pluginTitle
    self.pluginIcon = pluginIcon
    self.channelId = channelId
    self.title = title
    self.description = description
    self.shortLabel = shortLabel
    self.capabilities = capabilities
    self.howToAsk = howToAsk
    self.missingRequiredSettings = missingRequiredSettings
    self.config = config
    self.state = state
    self.detail = detail
    self.connectedAt = connectedAt
    self.pairingCode = pairingCode
    self.mode = mode
    self.connection = connection
    self.connections = connections
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    channelKey = try c.decode(String.self, forKey: .channelKey)
    pluginId = try c.decodeIfPresent(String.self, forKey: .pluginId) ?? ""
    pluginName = try c.decodeIfPresent(String.self, forKey: .pluginName) ?? ""
    pluginTitle = try c.decodeIfPresent(String.self, forKey: .pluginTitle) ?? ""
    pluginIcon = try c.decodeIfPresent(String.self, forKey: .pluginIcon)
    channelId = try c.decodeIfPresent(String.self, forKey: .channelId) ?? ""
    title = try c.decodeIfPresent([String: String].self, forKey: .title) ?? [:]
    description = try c.decodeIfPresent([String: String].self, forKey: .description)
    shortLabel = try c.decodeIfPresent(String.self, forKey: .shortLabel) ?? ""
    capabilities = try c.decodeIfPresent(BotChannelCapabilities.self, forKey: .capabilities) ?? BotChannelCapabilities()
    howToAsk = try c.decodeIfPresent(String.self, forKey: .howToAsk) ?? ""
    missingRequiredSettings = try c.decodeIfPresent([String].self, forKey: .missingRequiredSettings) ?? []
    config = try c.decodeIfPresent(BotChannelConfig.self, forKey: .config) ?? .standard
    state = try c.decodeIfPresent(BotChannelConnectionState.self, forKey: .state) ?? .off
    detail = try c.decodeIfPresent(String.self, forKey: .detail)
    connectedAt = try c.decodeIfPresent(Double.self, forKey: .connectedAt)
    pairingCode = try c.decodeIfPresent(BotPairingCode.self, forKey: .pairingCode)
    mode = try c.decodeIfPresent(BotChannelMode.self, forKey: .mode)
    connection = try c.decodeIfPresent(BotChannelConnectionSpec.self, forKey: .connection)
    connections = try c.decodeIfPresent([BotChannelConnectionView].self, forKey: .connections)
  }

  /// Localized display title for the channel plugin.
  public func shownTitle(locale: String) -> String {
    let fallback = pluginTitle.isEmpty ? (channelId.isEmpty ? channelKey : channelId) : pluginTitle
    return PluginText.pick(title, own: fallback, locale: locale)
  }

  /// Localized description for the channel plugin, if declared.
  public func shownDescription(locale: String) -> String? {
    guard let description, !description.isEmpty else { return nil }
    let picked = PluginText.pick(description, own: "", locale: locale)
    return picked.isEmpty ? nil : picked
  }

  /// Compact badge label for headers and dispatch cards, falling back to the localized title.
  public func badgeLabel(locale: String) -> String {
    let trimmed = shortLabel.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? shownTitle(locale: locale) : trimmed
  }

  /// Formats `howToAsk` by replacing `{{handle}}` placeholders with a concrete Bot handle.
  public func formattedHowToAsk(handle: String) -> String {
    let safeHandle = handle.isEmpty ? "bot" : handle
    return howToAsk.replacingOccurrences(
      of: #"\{\{\s*handle\s*\}\}"#, with: safeHandle, options: .regularExpression)
  }
}

/// Result returned by `bots.channelTest`.
public struct BotChannelTestResult: Codable, Hashable, Sendable {
  public var ok: Bool
  public var label: String?
  public var error: String?
  public var conflict: Bool?

  public init(ok: Bool, label: String? = nil, error: String? = nil, conflict: Bool? = nil) {
    self.ok = ok
    self.label = label
    self.error = error
    self.conflict = conflict
  }
}

/// Partial update payload for `bots.channelConfigure`.
public struct BotChannelConfigPatch: Hashable, Sendable {
  public var enabled: Bool?
  /// Outer nil omits the field; `.some(nil)` explicitly clears `defaultBotId` to JSON null.
  public var defaultBotId: String??
  public var ownerIds: [String]?
  public var allowGroupMention: Bool?
  public var allowedChatIds: [String]?

  public init(
    enabled: Bool? = nil, defaultBotId: String?? = nil, ownerIds: [String]? = nil,
    allowGroupMention: Bool? = nil, allowedChatIds: [String]? = nil
  ) {
    self.enabled = enabled
    self.defaultBotId = defaultBotId
    self.ownerIds = ownerIds
    self.allowGroupMention = allowGroupMention
    self.allowedChatIds = allowedChatIds
  }

  public var json: JSONValue {
    var obj: JSONObject = [:]
    if let enabled { obj["enabled"] = .bool(enabled) }
    if let defaultBotId { obj["defaultBotId"] = defaultBotId.map(JSONValue.string) ?? .null }
    if let ownerIds { obj["ownerIds"] = .array(ownerIds.map(JSONValue.string)) }
    if let allowGroupMention { obj["allowGroupMention"] = .bool(allowGroupMention) }
    if let allowedChatIds { obj["allowedChatIds"] = .array(allowedChatIds.map(JSONValue.string)) }
    return .object(obj)
  }
}

/// `bots.channelBind` 的增量更新负载。
public struct BotChannelBindingPatch: Hashable, Sendable {
  public var enabled: Bool?
  public var replyMode: String?
  public var replyLength: String?
  public var scope: [String]?
  public var maxLevel: BotGrantLevel?
  /// 外层 nil 表示不改；`.some(nil)` 表示显式清空（切回沿用 Bot 默认 Agent/模型）。
  public var start: BotChatStart??
  /// 外层 nil 表示不改；`.some(nil)` 表示显式清空（切回 Bot 自己空间）。
  public var project: BotChannelProject??

  public init(
    enabled: Bool? = nil, replyMode: String? = nil, replyLength: String? = nil,
    scope: [String]? = nil, maxLevel: BotGrantLevel? = nil,
    start: BotChatStart?? = nil, project: BotChannelProject?? = nil
  ) {
    self.enabled = enabled
    self.replyMode = replyMode
    self.replyLength = replyLength
    self.scope = scope
    self.maxLevel = maxLevel
    self.start = start
    self.project = project
  }

  public var json: JSONValue {
    var obj: JSONObject = [:]
    if let enabled { obj["enabled"] = .bool(enabled) }
    if let replyMode { obj["replyMode"] = .string(replyMode) }
    if let replyLength { obj["replyLength"] = .string(replyLength) }
    if let scope { obj["scope"] = .array(scope.map(JSONValue.string)) }
    if let maxLevel {
      obj["maxLevel"] = .string(maxLevel.rawValue)
    }
    if let start {
      if let s = start {
        var sObj: JSONObject = [:]
        if let agentId = s.agentId { sObj["agentId"] = .string(agentId) }
        if let model = s.model { sObj["model"] = .string(model) }
        if let effort = s.effort { sObj["effort"] = .string(effort) }
        obj["start"] = .object(sObj)
      } else {
        obj["start"] = .null
      }
    }
    if let project {
      if let p = project {
        obj["project"] = .object([
          "hostId": p.hostId.map(JSONValue.string) ?? .null,
          "path": .string(p.path),
          "name": .string(p.name),
        ])
      } else {
        obj["project"] = .null
      }
    }
    return .object(obj)
  }
}

/// Target authorization mode controlling which computers and projects a Bot may dispatch to.
public enum BotTargetMode: Hashable, Sendable, Codable {
  case local
  case selected
  case all
  case other(String)

  public var rawValue: String {
    switch self {
    case .local: "local"
    case .selected: "selected"
    case .all: "all"
    case .other(let value): value
    }
  }

  public init(rawValue: String) {
    switch rawValue {
    case "local": self = .local
    case "selected": self = .selected
    case "all": self = .all
    default: self = .other(rawValue)
    }
  }

  public init(from decoder: any Decoder) throws {
    let value = try decoder.singleValueContainer().decode(String.self)
    self.init(rawValue: value)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(rawValue)
  }
}

/// Per-computer project authorization granularity for explicit Bot host allowlists.
public enum BotHostProjectMode: String, Codable, Hashable, Sendable {
  case allProjects = "all_projects"
  case selectedProjects = "selected_projects"

  public init(from decoder: any Decoder) throws {
    let value = try decoder.singleValueContainer().decode(String.self)
    self = BotHostProjectMode(rawValue: value) ?? .selectedProjects
  }
}

/// Policy applied when a Bot targets an unauthorized computer or project.
public enum BotUnassignedTargetPolicy: Hashable, Sendable, Codable {
  case ask
  case deny
  case other(String)

  public var rawValue: String {
    switch self {
    case .ask: "ask"
    case .deny: "deny"
    case .other(let value): value
    }
  }

  public init(rawValue: String) {
    switch rawValue {
    case "ask": self = .ask
    case "deny": self = .deny
    default: self = .other(rawValue)
    }
  }

  public init(from decoder: any Decoder) throws {
    let value = try decoder.singleValueContainer().decode(String.self)
    self.init(rawValue: value)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(rawValue)
  }
}

/// Single authorized project entry under a Bot's explicit computer authorization record.
public struct BotAuthorizedProject: Codable, Hashable, Sendable {
  public var path: String
  public var name: String?

  public init(path: String, name: String? = nil) {
    self.path = path
    self.name = name
  }
}

/// Explicit authorization record for one computer (`hostId == nil` refers to the local Home Host).
public struct BotAuthorizedHost: Codable, Hashable, Sendable {
  public var hostId: String?
  public var hostName: String?
  public var projectMode: BotHostProjectMode
  public var projects: [BotAuthorizedProject]
  public var extraFolders: [BotAuthorizedFolder]?

  enum CodingKeys: String, CodingKey {
    case hostId, hostName, projectMode, projects, extraFolders
  }

  public init(
    hostId: String? = nil, hostName: String? = nil, projectMode: BotHostProjectMode,
    projects: [BotAuthorizedProject] = [], extraFolders: [BotAuthorizedFolder]? = nil
  ) {
    self.hostId = hostId
    self.hostName = hostName
    self.projectMode = projectMode
    self.projects = projects
    self.extraFolders = extraFolders
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    hostId = try c.decodeIfPresent(String.self, forKey: .hostId)
    hostName = try c.decodeIfPresent(String.self, forKey: .hostName)
    projectMode = try c.decodeIfPresent(BotHostProjectMode.self, forKey: .projectMode) ?? .selectedProjects
    projects = try c.decodeIfPresent([BotAuthorizedProject].self, forKey: .projects) ?? []
    extraFolders = try c.decodeIfPresent([BotAuthorizedFolder].self, forKey: .extraFolders)
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    if let hostId {
      try c.encode(hostId, forKey: .hostId)
    } else {
      try c.encodeNil(forKey: .hostId)
    }
    try c.encodeIfPresent(hostName, forKey: .hostName)
    try c.encode(projectMode, forKey: .projectMode)
    try c.encode(projects, forKey: .projects)
    try c.encodeIfPresent(extraFolders, forKey: .extraFolders)
  }
}

/// Payload for `bots.dispatch` to start or queue a Bot work session on a local or paired computer.
public struct BotDispatchParams: Hashable, Sendable {
  public var botId: String
  /// Nil encodes as JSON `null` to target the Bot's local Home Host.
  public var targetHostId: String?
  public var projectPath: String
  public var title: String
  public var prompt: String
  public var agentId: String?
  /// Outer nil omits `model` (inherits the Bot's configured model); `.some(nil)` encodes JSON `null`.
  public var model: String??
  public var worktree: Bool?
  public var sourceSessionId: String?
  /// Outer nil omits `sourceHostId`; `.some(nil)` encodes JSON `null`.
  public var sourceHostId: String??

  public init(
    botId: String, targetHostId: String? = nil, projectPath: String, title: String, prompt: String,
    agentId: String? = nil, model: String?? = nil, worktree: Bool? = nil, sourceSessionId: String? = nil,
    sourceHostId: String?? = nil
  ) {
    self.botId = botId
    self.targetHostId = targetHostId
    self.projectPath = projectPath
    self.title = title
    self.prompt = prompt
    self.agentId = agentId
    self.model = model
    self.worktree = worktree
    self.sourceSessionId = sourceSessionId
    self.sourceHostId = sourceHostId
  }

  public var json: JSONValue {
    var obj: JSONObject = [
      "botId": .string(botId),
      "targetHostId": targetHostId.map(JSONValue.string) ?? .null,
      "projectPath": .string(projectPath),
      "title": .string(title),
      "prompt": .string(prompt),
    ]
    if let agentId { obj["agentId"] = .string(agentId) }
    if let model { obj["model"] = model.map(JSONValue.string) ?? .null }
    if let worktree { obj["worktree"] = .bool(worktree) }
    if let sourceSessionId { obj["sourceSessionId"] = .string(sourceSessionId) }
    if let sourceHostId { obj["sourceHostId"] = sourceHostId.map(JSONValue.string) ?? .null }
    return .object(obj)
  }
}

/// Single managed project target; nil `hostId` refers to the Bot's local Home Host.
public struct BotTargetRef: Codable, Hashable, Sendable {
  public var hostId: String?
  public var projectPath: String
  public var projectName: String?

  public init(hostId: String? = nil, projectPath: String, projectName: String? = nil) {
    self.hostId = hostId
    self.projectPath = projectPath
    self.projectName = projectName
  }
}

/// 单个 Bot 可选的防跑飞运行限额；各项为 `nil` 表示无限制。
public struct BotLimits: Codable, Hashable, Sendable {
  /// 该 Bot 最多同时运行的工作会话数；`nil` 表示无限制。
  public var maxConcurrent: Int?
  /// 该 Bot 每日最多派发的无人值守工作会话数；`nil` 表示无限制。
  public var maxDaily: Int?
  /// 触发类工作会话的单次运行时长上限（分钟）；`nil` 表示无限制。
  public var timeLimitMinutes: Int?
  /// 无人值守来回唤醒次数上限；`nil` 表示无限制。
  public var maxUnattendedRounds: Int?

  /// 默认限额配置：四项全部为 `nil`（无限制）。
  public static let standard = BotLimits()

  /// 四项限额是否全部处于无限制状态。
  public var isUnlimited: Bool {
    maxConcurrent == nil && maxDaily == nil && timeLimitMinutes == nil && maxUnattendedRounds == nil
  }

  enum CodingKeys: String, CodingKey {
    case maxConcurrent, maxDaily, timeLimitMinutes, maxUnattendedRounds
  }

  public init(
    maxConcurrent: Int? = nil, maxDaily: Int? = nil, timeLimitMinutes: Int? = nil, maxUnattendedRounds: Int? = nil
  ) {
    self.maxConcurrent = maxConcurrent
    self.maxDaily = maxDaily
    self.timeLimitMinutes = timeLimitMinutes
    self.maxUnattendedRounds = maxUnattendedRounds
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    // 缺失或 JSON null 均解码为 nil（无限制），绝不回落为旧版硬编码默认值。
    maxConcurrent = try c.decodeIfPresent(Int.self, forKey: .maxConcurrent)
    maxDaily = try c.decodeIfPresent(Int.self, forKey: .maxDaily)
    timeLimitMinutes = try c.decodeIfPresent(Int.self, forKey: .timeLimitMinutes)
    maxUnattendedRounds = try c.decodeIfPresent(Int.self, forKey: .maxUnattendedRounds)
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    // 四个字段均须显式编码，nil 必须编码为 JSON null，确保从有限值切回无限制时宿主机可明确清除旧限额。
    if let maxConcurrent {
      try c.encode(maxConcurrent, forKey: .maxConcurrent)
    } else {
      try c.encodeNil(forKey: .maxConcurrent)
    }
    if let maxDaily {
      try c.encode(maxDaily, forKey: .maxDaily)
    } else {
      try c.encodeNil(forKey: .maxDaily)
    }
    if let timeLimitMinutes {
      try c.encode(timeLimitMinutes, forKey: .timeLimitMinutes)
    } else {
      try c.encodeNil(forKey: .timeLimitMinutes)
    }
    if let maxUnattendedRounds {
      try c.encode(maxUnattendedRounds, forKey: .maxUnattendedRounds)
    } else {
      try c.encodeNil(forKey: .maxUnattendedRounds)
    }
  }
}

/// 宿主机下发的完整 Bot 视图，汇总配置、ROLE.md、统一授权、多对话、外部入口与实时统计。
public struct BotView: Codable, Hashable, Sendable, Identifiable {
  /// 30 天无工作判定阈值（毫秒）。
  public static let idleThresholdMs: Double = 30 * 24 * 60 * 60 * 1000
  /// 默认新建对话的权限级别。
  public static let defaultChatLevel: BotGrantLevel = .commands

  public var id: String
  public var name: String
  public var handle: String
  public var description: String
  public var avatar: BotAvatar
  public var agentId: String
  public var model: String?
  public var effort: String?
  /// Bot v2 统一资源授权列表（项目、文件夹、整台电脑与 SSH 服务器）。
  public var grants: [BotGrant]?
  /// Explicit computer and project allowlist sent by newer hosts (source of truth when present).
  public var authorizedHosts: [BotAuthorizedHost]?
  /// Policy when targeting an unauthorized computer or project.
  public var unassignedTargetPolicy: BotUnassignedTargetPolicy?
  /// Legacy target scope mode kept synced for backward compatibility.
  public var targetMode: BotTargetMode?
  public var targets: [BotTargetRef]
  public var scope: PermissionScope
  public var ownerPermissionMode: String?
  public var limits: BotLimits
  /// Per-Bot plugin channel bindings keyed by `plugin:<pluginId>:<channelId>`.
  public var channels: BotChannelsConfig?
  /// Bot 挂载的 Webhook 入口列表。
  public var webhooks: [BotWebhook]?
  public var paused: Bool
  public var mainSessionId: String?
  /// 当前默认对话 ID（接收 `@handle` 与后台任务回报；镜像同步到 `mainSessionId`）。
  public var defaultChatId: String?
  /// Bot 下的全部持久对话（平权动态默认，当前默认对话排在首位）。
  public var chats: [BotChat]?
  /// 新建对话的默认权限级别。
  public var chatLevel: BotGrantLevel?
  /// 通知开关配置。
  public var notify: BotNotify?
  /// Collaboration and privacy configuration.
  public var collab: BotCollab?
  /// Whether project work sessions appear under their projects; off when nil.
  public var showWorkInProjects: Bool?
  /// ROLE.md 最近一次修改时间。
  public var roleChangedAt: Double?
  /// 创建来源信息。
  public var createdBy: BotCreatedBy?
  /// 最近一次收到或执行工作的时间。
  public var lastWorkAt: Double?
  /// 忽略 30 天闲置提示的时间戳。
  public var idleDismissedAt: Double?
  public var createdAt: Double
  public var updatedAt: Double
  public var roleMarkdown: String
  public var roleHash: String?
  public var status: BotStatus
  /// Work it finished that the user has not seen since last opening it.
  public var unread: Bool
  public var activeCount: Int
  public var needsYouCount: Int
  public var pendingHostCount: Int
  public var todayCount: Int
  public var memoryCount: Int
  public var lastActivityAt: Double?
  /// Webhook URL 基础前缀（未登录 Kettu 账号时为 nil）。
  public var webhookBaseUrl: String?
  /// 最近收到的 Webhook 调用记录。
  public var webhookDeliveries: [BotWebhookDelivery]?
  /// 正在等待主人审核发送的群回复列表。
  public var channelReplies: [BotChannelReplyWait]?
  /// 正在运行或近一周结束的 Bot 间转交工单。
  public var handoffs: [BotHandoffView]?
  /// 正在等待主人就地放行的资源/SSH 申请摘要。
  public var grantAsks: [BotGrantAsk]?
  /// 暂停期间拦截的渠道或 Webhook 来电记录。
  public var pausedCalls: [BotPausedCall]?
  /// The account at another service its assistant lives in; nil for a Bot Kettu runs itself.
  public var external: ExternalBotAccount?
  /// How that account does.
  public var externalState: ExternalBotState?

  public init(
    id: String, name: String, handle: String, description: String = "",
    avatar: BotAvatar = .preset(preset: .fox, palette: .fox), agentId: String = "claude-code",
    model: String? = nil, effort: String? = nil, grants: [BotGrant]? = nil,
    authorizedHosts: [BotAuthorizedHost]? = nil,
    unassignedTargetPolicy: BotUnassignedTargetPolicy? = nil, targetMode: BotTargetMode? = nil,
    targets: [BotTargetRef] = [],
    scope: PermissionScope = .standard, ownerPermissionMode: String? = nil,
    limits: BotLimits = .standard, channels: BotChannelsConfig? = nil, webhooks: [BotWebhook]? = nil,
    paused: Bool = false, mainSessionId: String? = nil, defaultChatId: String? = nil,
    chats: [BotChat]? = nil,
    chatLevel: BotGrantLevel? = nil, notify: BotNotify? = nil, collab: BotCollab? = nil,
    showWorkInProjects: Bool? = nil,
    roleChangedAt: Double? = nil, createdBy: BotCreatedBy? = nil, lastWorkAt: Double? = nil,
    idleDismissedAt: Double? = nil, createdAt: Double = 0, updatedAt: Double = 0,
    roleMarkdown: String = "", status: BotStatus = .idle, unread: Bool = false, activeCount: Int = 0,
    needsYouCount: Int = 0, pendingHostCount: Int = 0, todayCount: Int = 0, memoryCount: Int = 0,
    lastActivityAt: Double? = nil, webhookBaseUrl: String? = nil,
    webhookDeliveries: [BotWebhookDelivery]? = nil, channelReplies: [BotChannelReplyWait]? = nil,
    handoffs: [BotHandoffView]? = nil, grantAsks: [BotGrantAsk]? = nil,
    pausedCalls: [BotPausedCall]? = nil, external: ExternalBotAccount? = nil,
    externalState: ExternalBotState? = nil
  ) {
    self.id = id
    self.name = name
    self.handle = handle
    self.description = description
    self.avatar = avatar
    self.agentId = agentId
    self.model = model
    self.effort = effort
    self.grants = grants
    self.authorizedHosts = authorizedHosts
    self.unassignedTargetPolicy = unassignedTargetPolicy
    self.targetMode = targetMode
    self.targets = targets
    self.scope = scope
    self.ownerPermissionMode = ownerPermissionMode
    self.limits = limits
    self.channels = channels
    self.webhooks = webhooks
    self.paused = paused
    self.mainSessionId = mainSessionId
    self.defaultChatId = defaultChatId
    self.chats = chats
    self.chatLevel = chatLevel
    self.notify = notify
    self.collab = collab
    self.showWorkInProjects = showWorkInProjects
    self.roleChangedAt = roleChangedAt
    self.createdBy = createdBy
    self.lastWorkAt = lastWorkAt
    self.idleDismissedAt = idleDismissedAt
    self.createdAt = createdAt
    self.updatedAt = updatedAt
    self.roleMarkdown = roleMarkdown
    self.status = status
    self.unread = unread
    self.activeCount = activeCount
    self.needsYouCount = needsYouCount
    self.pendingHostCount = pendingHostCount
    self.todayCount = todayCount
    self.memoryCount = memoryCount
    self.lastActivityAt = lastActivityAt
    self.webhookBaseUrl = webhookBaseUrl
    self.webhookDeliveries = webhookDeliveries
    self.channelReplies = channelReplies
    self.handoffs = handoffs
    self.grantAsks = grantAsks
    self.pausedCalls = pausedCalls
    self.external = external
    self.externalState = externalState
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    name = try c.decode(String.self, forKey: .name)
    handle = try c.decodeIfPresent(String.self, forKey: .handle) ?? ""
    description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
    avatar = try c.decodeIfPresent(BotAvatar.self, forKey: .avatar) ?? .preset(preset: .fox, palette: .fox)
    agentId = try c.decodeIfPresent(String.self, forKey: .agentId) ?? "claude-code"
    model = try c.decodeIfPresent(String.self, forKey: .model)
    effort = try c.decodeIfPresent(String.self, forKey: .effort)
    grants = try? c.decodeIfPresent([BotGrant].self, forKey: .grants)
    authorizedHosts = try c.decodeIfPresent([BotAuthorizedHost].self, forKey: .authorizedHosts)
    unassignedTargetPolicy = try c.decodeIfPresent(BotUnassignedTargetPolicy.self, forKey: .unassignedTargetPolicy)
    targetMode = try c.decodeIfPresent(BotTargetMode.self, forKey: .targetMode)
    targets = try c.decodeIfPresent([BotTargetRef].self, forKey: .targets) ?? []
    scope = try c.decodeIfPresent(PermissionScope.self, forKey: .scope) ?? .standard
    ownerPermissionMode = try c.decodeIfPresent(String.self, forKey: .ownerPermissionMode)
    limits = try c.decodeIfPresent(BotLimits.self, forKey: .limits) ?? .standard
    // Tolerate legacy host channel maps by decoding per-entry bindings leniently.
    if let rawChannels = try? c.decodeIfPresent([String: JSONValue].self, forKey: .channels) {
      var parsed: BotChannelsConfig = [:]
      for (key, value) in rawChannels where key.hasPrefix("plugin:") {
        if let binding = try? value.decode(as: BotChannelBinding.self) {
          parsed[key] = binding
        }
      }
      channels = parsed
    } else {
      channels = nil
    }
    webhooks = try? c.decodeIfPresent([BotWebhook].self, forKey: .webhooks)
    paused = try c.decodeIfPresent(Bool.self, forKey: .paused) ?? false
    mainSessionId = try c.decodeIfPresent(String.self, forKey: .mainSessionId)
    defaultChatId = try c.decodeIfPresent(String.self, forKey: .defaultChatId)
    chats = try? c.decodeIfPresent([BotChat].self, forKey: .chats)
    chatLevel = try? c.decodeIfPresent(BotGrantLevel.self, forKey: .chatLevel)
    notify = try? c.decodeIfPresent(BotNotify.self, forKey: .notify)
    collab = try? c.decodeIfPresent(BotCollab.self, forKey: .collab)
    showWorkInProjects = try c.decodeIfPresent(Bool.self, forKey: .showWorkInProjects)
    roleChangedAt = try c.decodeIfPresent(Double.self, forKey: .roleChangedAt)
    createdBy = try? c.decodeIfPresent(BotCreatedBy.self, forKey: .createdBy)
    lastWorkAt = try c.decodeIfPresent(Double.self, forKey: .lastWorkAt)
    idleDismissedAt = try c.decodeIfPresent(Double.self, forKey: .idleDismissedAt)
    createdAt = try c.decodeIfPresent(Double.self, forKey: .createdAt) ?? 0
    updatedAt = try c.decodeIfPresent(Double.self, forKey: .updatedAt) ?? 0
    roleMarkdown = try c.decodeIfPresent(String.self, forKey: .roleMarkdown) ?? ""
    roleHash = try c.decodeIfPresent(String.self, forKey: .roleHash)
    status = try c.decodeIfPresent(BotStatus.self, forKey: .status) ?? (paused ? .paused : .idle)
    unread = try c.decodeIfPresent(Bool.self, forKey: .unread) ?? false
    activeCount = try c.decodeIfPresent(Int.self, forKey: .activeCount) ?? 0
    needsYouCount = try c.decodeIfPresent(Int.self, forKey: .needsYouCount) ?? 0
    pendingHostCount = try c.decodeIfPresent(Int.self, forKey: .pendingHostCount) ?? 0
    todayCount = try c.decodeIfPresent(Int.self, forKey: .todayCount) ?? 0
    memoryCount = try c.decodeIfPresent(Int.self, forKey: .memoryCount) ?? 0
    lastActivityAt = try c.decodeIfPresent(Double.self, forKey: .lastActivityAt)
    webhookBaseUrl = try c.decodeIfPresent(String.self, forKey: .webhookBaseUrl)
    webhookDeliveries = try? c.decodeIfPresent([BotWebhookDelivery].self, forKey: .webhookDeliveries)
    channelReplies = try? c.decodeIfPresent([BotChannelReplyWait].self, forKey: .channelReplies)
    handoffs = try? c.decodeIfPresent([BotHandoffView].self, forKey: .handoffs)
    grantAsks = try? c.decodeIfPresent([BotGrantAsk].self, forKey: .grantAsks)
    pausedCalls = try? c.decodeIfPresent([BotPausedCall].self, forKey: .pausedCalls)
    external = try? c.decodeIfPresent(ExternalBotAccount.self, forKey: .external)
    externalState = try? c.decodeIfPresent(ExternalBotState.self, forKey: .externalState)
  }

  /// Returns this Bot's binding for `channelKey`, if present.
  public func binding(for channelKey: String) -> BotChannelBinding? {
    channels?[channelKey]
  }

  /// Whether private mode is enabled.
  public var isPrivate: Bool { collab?.isPrivate == true }

  /// Whether this Bot's project work sessions appear under their projects unless a session says
  /// otherwise (defaults to false when nil, as on the computer).
  public var showsWorkInProjects: Bool { showWorkInProjects == true }

  /// 生效中的统一授权列表（旧主机未下发 `grants` 时由 `authorizedHosts` 和 `scope` 推导）。
  public var effectiveGrants: [BotGrant] {
    if let grants { return grants }
    let fallbackLevel: BotGrantLevel =
      switch scope.level {
      case .read: .read
      case .edit: .write
      case .commands: .commands
      }
    var derived: [BotGrant] = []
    for host in authorizedHosts ?? [] {
      if host.projectMode == .allProjects {
        derived.append(.computer(hostId: host.hostId, hostName: host.hostName, level: fallbackLevel))
      } else {
        for proj in host.projects {
          derived.append(
            .project(
              hostId: host.hostId, hostName: host.hostName, path: proj.path, name: proj.name, level: fallbackLevel))
        }
      }
      for folder in host.extraFolders ?? [] {
        derived.append(
          .folder(
            hostId: host.hostId, hostName: host.hostName, path: folder.path, name: folder.name,
            level: folder.access == .write ? .write : .read))
      }
    }
    return derived
  }

  /// 解析 Bot 当前默认对话（优先 `defaultChatId`，其次匹配 `mainSessionId` / 历史 `main` / 最近活跃个人对话）。
  /// 外部渠道对话（`kind == .channel`）永不成为默认对话。
  public var defaultChat: BotChat? {
    let raw = chats ?? []
    let candidates = raw.filter(\.isDefaultCandidate)
    if let defaultChatId, let found = candidates.first(where: { $0.id == defaultChatId }) {
      return found
    }
    if let mainSessionId, !mainSessionId.isEmpty,
      let bySession = candidates.first(where: { $0.sessionId == mainSessionId })
    {
      return bySession
    }
    if let legacyMain = candidates.first(where: { $0.kind == .main }) {
      return legacyMain
    }
    if let latest = candidates.max(by: { $0.updatedAt < $1.updatedAt }) {
      return latest
    }
    // 没有任何未归档对话时，由 `allChats` 补齐空白默认槽位；若只有外部渠道对话则无默认个人对话。
    if !raw.contains(where: { !$0.archived }) {
      return BotChat(
        id: Self.unusedMainChatId(in: raw), kind: .main, sessionId: legacyUnassignedMainSessionId(in: raw),
        title: "", archived: false, createdAt: createdAt, updatedAt: lastActivityAt ?? updatedAt)
    }
    return nil
  }

  /// 判断指定对话是否为当前默认对话。
  public func isDefaultChat(_ chat: BotChat?) -> Bool {
    guard let chat, let current = defaultChat else { return false }
    return current.id == chat.id
  }

  /// Returns `mainSessionId` only when non-empty and not already owned by any chat (open or archived)
  /// in `list`, so a stale or archived `mainSessionId` never leaks onto a newly created blank chat.
  internal func legacyUnassignedMainSessionId(in list: [BotChat]) -> String? {
    guard let mainSessionId, !mainSessionId.isEmpty else { return nil }
    guard !list.contains(where: { $0.sessionId == mainSessionId }) else { return nil }
    return mainSessionId
  }

  private static func unusedMainChatId(in chats: [BotChat]) -> String {
    let ids = Set(chats.map(\.id))
    if !ids.contains("main") { return "main" }
    var index = ids.count
    while ids.contains("main-\(index)") { index += 1 }
    return "main-\(index)"
  }

  /// 返回该 Bot 的全部对话（模型 X 平权对话）：当前默认对话排在首位；
  /// 仅在没有任何未归档对话时提供一个空白默认槽位。
  public var allChats: [BotChat] {
    let raw = chats ?? []
    if raw.isEmpty {
      return [
        BotChat(
          id: "main", kind: .main, sessionId: mainSessionId, title: "",
          archived: false, createdAt: createdAt, updatedAt: lastActivityAt ?? updatedAt)
      ]
    }
    var list = raw
    let legacyMainSession = legacyUnassignedMainSessionId(in: list)
    if !list.contains(where: { !$0.archived }) {
      let blank = BotChat(
        id: Self.unusedMainChatId(in: list), kind: .main, sessionId: legacyMainSession, title: "",
        archived: false, createdAt: createdAt, updatedAt: lastActivityAt ?? updatedAt)
      return [blank] + list
    }
    // 兼容旧主机：仅当 `mainSessionId` 尚未归属任何对话（含已归档）时，对齐到未归档空白 `main` 或补首项。
    if let legacyMainSession {
      if let idx = list.firstIndex(where: { !$0.archived && $0.kind == .main && ($0.sessionId?.isEmpty ?? true) }) {
        list[idx].sessionId = legacyMainSession
      } else if !list.contains(where: { !$0.archived && $0.kind == .main }) {
        list.insert(
          BotChat(
            id: Self.unusedMainChatId(in: list), kind: .main, sessionId: legacyMainSession, title: "",
            archived: false, createdAt: createdAt, updatedAt: lastActivityAt ?? updatedAt),
          at: 0)
      }
    }
    if let def = defaultChat, let idx = list.firstIndex(where: { $0.id == def.id }), idx > 0 {
      let head = list.remove(at: idx)
      list.insert(head, at: 0)
    }
    return list
  }

  /// 按 `chatId` 查找对话。
  public func chat(id chatId: String) -> BotChat? {
    allChats.first { $0.id == chatId }
  }

  /// What can be done with one of its chats. `sessionId` is the chat's session, which a chat whose
  /// first message is on its way has before the computer says so. The only open chat, with nothing
  /// said in it, is the empty place every Bot has, so there is nothing to do with it.
  public func choices(for chat: BotChat, sessionId: String?) -> BotChatChoices {
    // Of an external Bot's chats the title and the main one are the account's.
    if isExternal { return BotChatChoices(archive: !chat.archived && !isExternalMain(chat)) }
    let open = allChats.count { !$0.archived }
    if sessionId?.isEmpty ?? true, open <= 1 { return BotChatChoices() }
    return BotChatChoices(
      rename: true, makeMain: chat.isDefaultCandidate && !isDefaultChat(chat), archive: !chat.archived, delete: true)
  }

  /// 按 `sessionId` 查找所属对话。
  public func chat(forSessionId sessionId: String?) -> BotChat? {
    guard let sessionId, !sessionId.isEmpty else { return nil }
    return allChats.first { $0.sessionId == sessionId }
  }

  /// 计算某条对话允许的最高级别（外部渠道按入口 `maxLevel` 上限配置，缺省 `read`，可放开到 `full`；其余为 `full`）。
  public func chatCeiling(for chat: BotChat?) -> BotGrantLevel {
    guard let chat, chat.isOutsideGroup, let key = chat.channel?.channelKey else { return .full }
    return channels?[key]?.maxLevel ?? .read
  }

  /// 计算某条对话实际生效的权限级别（永不超过其 ceiling）。
  public func effectiveChatLevel(for chat: BotChat?) -> BotGrantLevel {
    let ceiling = chatCeiling(for: chat)
    let raw = chat?.level ?? (chat?.isOutsideGroup == true ? ceiling : chatLevel) ?? Self.defaultChatLevel
    return BotGrantLevel.minLevel(raw, ceiling)
  }

  /// 已知最近一次工作时间戳（综合 `lastWorkAt` 与 `lastActivityAt`）。
  public var lastWorkTimestamp: Double? {
    let persisted = (lastWorkAt ?? 0) > 0 ? lastWorkAt : nil
    let live = (lastActivityAt ?? 0) > 0 ? lastActivityAt : nil
    if let p = persisted, let l = live { return max(p, l) }
    return persisted ?? live
  }

  /// 是否满足 30 天闲置清理提示条件（与桌面端 `isBotIdleEligible` 规则完全一致）。
  public func isIdleEligible(now: Double, hasRoutine: Bool, isChannelDefault: Bool = false) -> Bool {
    // Its account lives on at the service, whether or not it is written to from here.
    if isExternal { return false }
    if activeCount > 0 || pendingHostCount > 0 { return false }
    if status == .running || status == .needsYou { return false }
    if hasRoutine || isChannelDefault { return false }
    if (webhooks?.isEmpty == false) { return false }
    if (channels?.values.contains { $0.enabled } == true) { return false }
    let lastWork = lastWorkTimestamp
    if let dismissed = idleDismissedAt, dismissed > 0, lastWork == nil || (lastWork ?? 0) <= dismissed {
      return false
    }
    guard let ref = lastWork ?? (createdAt > 0 ? createdAt : nil) else { return false }
    return now - ref >= Self.idleThresholdMs
  }

  /// The Bots of one computer that may be offered for cleanup. None while its routines have not been
  /// read (`routines` is nil), as a routine of any of them might be what still uses it.
  public static func idle(
    _ bots: [BotView], routines: [Routine]?, channels: [BotChannelView], now: Double
  ) -> [BotView] {
    guard let routines else { return [] }
    let routined = Set(routines.compactMap(\.botId))
    return bots.filter { bot in
      let serves = channels.contains { $0.config.defaultBotId == bot.id || $0.connection(for: bot.id) != nil }
      return bot.isIdleEligible(now: now, hasRoutine: routined.contains(bot.id), isChannelDefault: serves)
    }
  }

  /// 是否存在待主人处理的事项（含工单、待审群回帖、就地放行卡）。
  public var totalWaitingCount: Int {
    needsYouCount + (channelReplies?.count ?? 0) + (grantAsks?.count ?? 0)
  }

  /// Most recent activity timestamp, falling back to `updatedAt`.
  public var sortTimestamp: Double { lastActivityAt ?? updatedAt }

  /// Priority rank for Home ordering: needs-you first, then active/running, then idle, paused last.
  public var homePriority: Int {
    if needsYouCount > 0 || status == .needsYou { return 0 }
    if activeCount > 0 || status == .running { return 1 }
    if !paused { return 2 }
    return 3
  }

  /// Sorts Bots for Home's pinned contacts section: waiting for approval, active, then recent activity.
  public static func homeOrdered(_ bots: [BotView]) -> [BotView] {
    bots.sorted { a, b in
      if a.homePriority != b.homePriority { return a.homePriority < b.homePriority }
      if a.needsYouCount != b.needsYouCount { return a.needsYouCount > b.needsYouCount }
      if a.sortTimestamp != b.sortTimestamp { return a.sortTimestamp > b.sortTimestamp }
      return a.name.localizedStandardCompare(b.name) == .orderedAscending
    }
  }
}

/// Payload for creating a new Bot via `bots.create`.
public struct BotDraft: Codable, Hashable, Sendable {
  public var name: String
  public var handle: String?
  public var description: String?
  public var avatar: BotAvatar?
  public var agentId: String
  public var model: String?
  public var effort: String?
  public var grants: [BotGrant]?
  public var authorizedHosts: [BotAuthorizedHost]?
  public var unassignedTargetPolicy: BotUnassignedTargetPolicy?
  public var targetMode: BotTargetMode?
  public var targets: [BotTargetRef]?
  public var scope: PermissionScope?
  public var ownerPermissionMode: String?
  public var limits: BotLimits?
  public var channels: BotChannelsConfig?
  public var roleMarkdown: String?
  public var createdBy: BotCreatedBy?
  public var chatLevel: BotGrantLevel?
  public var showWorkInProjects: Bool?

  public init(
    name: String, handle: String? = nil, description: String? = nil, avatar: BotAvatar? = nil,
    agentId: String = "claude-code", model: String? = nil, effort: String? = nil,
    grants: [BotGrant]? = nil, authorizedHosts: [BotAuthorizedHost]? = nil,
    unassignedTargetPolicy: BotUnassignedTargetPolicy? = nil, targetMode: BotTargetMode? = nil,
    targets: [BotTargetRef]? = nil, scope: PermissionScope? = nil, ownerPermissionMode: String? = nil,
    limits: BotLimits? = nil, channels: BotChannelsConfig? = nil, roleMarkdown: String? = nil,
    createdBy: BotCreatedBy? = nil, chatLevel: BotGrantLevel? = nil, showWorkInProjects: Bool? = nil
  ) {
    self.name = name
    self.handle = handle
    self.description = description
    self.avatar = avatar
    self.agentId = agentId
    self.model = model
    self.effort = effort
    self.grants = grants
    self.authorizedHosts = authorizedHosts
    self.unassignedTargetPolicy = unassignedTargetPolicy
    self.targetMode = targetMode
    self.targets = targets
    self.scope = scope
    self.ownerPermissionMode = ownerPermissionMode
    self.limits = limits
    self.channels = channels
    self.roleMarkdown = roleMarkdown
    self.createdBy = createdBy
    self.chatLevel = chatLevel
    self.showWorkInProjects = showWorkInProjects
  }
}

/// Partial update payload for `bots.update` supporting explicit null clearing for model and effort.
public struct BotChanges: Codable, Hashable, Sendable {
  public var name: String?
  public var handle: String?
  public var description: String?
  public var avatar: BotAvatar?
  public var agentId: String?
  public var model: String?
  public var effort: String?
  /// When true, explicitly encodes `"model": null` to reset to the agent default.
  public var clearModel: Bool
  /// When true, explicitly encodes `"effort": null` to reset to the default effort level.
  public var clearEffort: Bool
  public var grants: [BotGrant]?
  public var authorizedHosts: [BotAuthorizedHost]?
  public var unassignedTargetPolicy: BotUnassignedTargetPolicy?
  public var targetMode: BotTargetMode?
  public var targets: [BotTargetRef]?
  public var scope: PermissionScope?
  public var ownerPermissionMode: String?
  public var limits: BotLimits?
  public var channels: BotChannelsConfig?
  public var roleMarkdown: String?
  public var expectedRoleHash: String?
  public var paused: Bool?
  public var chatLevel: BotGrantLevel?
  public var notify: BotNotify?
  public var collab: BotCollab?
  public var showWorkInProjects: Bool?

  enum CodingKeys: String, CodingKey {
    case name, handle, description, avatar, agentId, model, effort, grants, authorizedHosts, unassignedTargetPolicy,
      targetMode, targets, scope, ownerPermissionMode, limits, channels, roleMarkdown, expectedRoleHash, paused,
      chatLevel, notify,
      collab, showWorkInProjects
  }

  public init(
    name: String? = nil, handle: String? = nil, description: String? = nil, avatar: BotAvatar? = nil,
    agentId: String? = nil, model: String? = nil, effort: String? = nil, clearModel: Bool = false,
    clearEffort: Bool = false, grants: [BotGrant]? = nil, authorizedHosts: [BotAuthorizedHost]? = nil,
    unassignedTargetPolicy: BotUnassignedTargetPolicy? = nil, targetMode: BotTargetMode? = nil,
    targets: [BotTargetRef]? = nil, scope: PermissionScope? = nil, ownerPermissionMode: String? = nil,
    limits: BotLimits? = nil, channels: BotChannelsConfig? = nil, roleMarkdown: String? = nil,
    expectedRoleHash: String? = nil,
    paused: Bool? = nil, chatLevel: BotGrantLevel? = nil, notify: BotNotify? = nil, collab: BotCollab? = nil,
    showWorkInProjects: Bool? = nil
  ) {
    self.name = name
    self.handle = handle
    self.description = description
    self.avatar = avatar
    self.agentId = agentId
    self.model = model
    self.effort = effort
    self.clearModel = clearModel
    self.clearEffort = clearEffort
    self.grants = grants
    self.authorizedHosts = authorizedHosts
    self.unassignedTargetPolicy = unassignedTargetPolicy
    self.targetMode = targetMode
    self.targets = targets
    self.scope = scope
    self.ownerPermissionMode = ownerPermissionMode
    self.limits = limits
    self.channels = channels
    self.roleMarkdown = roleMarkdown
    self.expectedRoleHash = expectedRoleHash
    self.paused = paused
    self.chatLevel = chatLevel
    self.notify = notify
    self.collab = collab
    self.showWorkInProjects = showWorkInProjects
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    name = try c.decodeIfPresent(String.self, forKey: .name)
    handle = try c.decodeIfPresent(String.self, forKey: .handle)
    description = try c.decodeIfPresent(String.self, forKey: .description)
    avatar = try c.decodeIfPresent(BotAvatar.self, forKey: .avatar)
    agentId = try c.decodeIfPresent(String.self, forKey: .agentId)
    model = try c.decodeIfPresent(String.self, forKey: .model)
    effort = try c.decodeIfPresent(String.self, forKey: .effort)
    clearModel = (try? c.decodeNil(forKey: .model)) == true && model == nil
    clearEffort = (try? c.decodeNil(forKey: .effort)) == true && effort == nil
    grants = try? c.decodeIfPresent([BotGrant].self, forKey: .grants)
    authorizedHosts = try c.decodeIfPresent([BotAuthorizedHost].self, forKey: .authorizedHosts)
    unassignedTargetPolicy = try c.decodeIfPresent(BotUnassignedTargetPolicy.self, forKey: .unassignedTargetPolicy)
    targetMode = try c.decodeIfPresent(BotTargetMode.self, forKey: .targetMode)
    targets = try c.decodeIfPresent([BotTargetRef].self, forKey: .targets)
    scope = try c.decodeIfPresent(PermissionScope.self, forKey: .scope)
    ownerPermissionMode = try c.decodeIfPresent(String.self, forKey: .ownerPermissionMode)
    limits = try c.decodeIfPresent(BotLimits.self, forKey: .limits)
    channels = try c.decodeIfPresent(BotChannelsConfig.self, forKey: .channels)
    roleMarkdown = try c.decodeIfPresent(String.self, forKey: .roleMarkdown)
    expectedRoleHash = try c.decodeIfPresent(String.self, forKey: .expectedRoleHash)
    paused = try c.decodeIfPresent(Bool.self, forKey: .paused)
    chatLevel = try? c.decodeIfPresent(BotGrantLevel.self, forKey: .chatLevel)
    notify = try? c.decodeIfPresent(BotNotify.self, forKey: .notify)
    collab = try? c.decodeIfPresent(BotCollab.self, forKey: .collab)
    showWorkInProjects = try c.decodeIfPresent(Bool.self, forKey: .showWorkInProjects)
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encodeIfPresent(name, forKey: .name)
    try c.encodeIfPresent(handle, forKey: .handle)
    try c.encodeIfPresent(description, forKey: .description)
    try c.encodeIfPresent(avatar, forKey: .avatar)
    try c.encodeIfPresent(agentId, forKey: .agentId)
    if clearModel {
      try c.encodeNil(forKey: .model)
    } else {
      try c.encodeIfPresent(model, forKey: .model)
    }
    if clearEffort {
      try c.encodeNil(forKey: .effort)
    } else {
      try c.encodeIfPresent(effort, forKey: .effort)
    }
    try c.encodeIfPresent(grants, forKey: .grants)
    try c.encodeIfPresent(authorizedHosts, forKey: .authorizedHosts)
    try c.encodeIfPresent(unassignedTargetPolicy, forKey: .unassignedTargetPolicy)
    try c.encodeIfPresent(targetMode, forKey: .targetMode)
    try c.encodeIfPresent(targets, forKey: .targets)
    try c.encodeIfPresent(scope, forKey: .scope)
    try c.encodeIfPresent(ownerPermissionMode, forKey: .ownerPermissionMode)
    try c.encodeIfPresent(limits, forKey: .limits)
    try c.encodeIfPresent(channels, forKey: .channels)
    try c.encodeIfPresent(roleMarkdown, forKey: .roleMarkdown)
    try c.encodeIfPresent(expectedRoleHash, forKey: .expectedRoleHash)
    try c.encodeIfPresent(paused, forKey: .paused)
    try c.encodeIfPresent(chatLevel, forKey: .chatLevel)
    try c.encodeIfPresent(notify, forKey: .notify)
    try c.encodeIfPresent(collab, forKey: .collab)
    try c.encodeIfPresent(showWorkInProjects, forKey: .showWorkInProjects)
  }
}

/// 跨机目标电脑上的单个托管项目条目。
public struct BotHostProject: Codable, Hashable, Sendable, Identifiable {
  public var path: String
  public var name: String

  public var id: String { path }

  public init(path: String, name: String) {
    self.path = path
    self.name = name
  }
}

/// 跨机目标电脑上可用的 Agent 摘要。
public struct BotHostAgent: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var name: String
  public var ready: Bool
  public var mcp: Bool

  public init(id: String, name: String, ready: Bool = true, mcp: Bool = true) {
    self.id = id
    self.name = name
    self.ready = ready
    self.mcp = mcp
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    name = try c.decodeIfPresent(String.self, forKey: .name) ?? id
    ready = try c.decodeIfPresent(Bool.self, forKey: .ready) ?? false
    mcp = try c.decodeIfPresent(Bool.self, forKey: .mcp) ?? false
  }
}

/// 跨机目标电脑的实时负载快照。
public struct BotHostLoad: Codable, Hashable, Sendable {
  public var cpuPct: Double?
  public var memPct: Double?
  public var workingSessions: Int

  public init(cpuPct: Double? = nil, memPct: Double? = nil, workingSessions: Int = 0) {
    self.cpuPct = cpuPct
    self.memPct = memPct
    self.workingSessions = workingSessions
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    cpuPct = try c.decodeIfPresent(Double.self, forKey: .cpuPct)
    memPct = try c.decodeIfPresent(Double.self, forKey: .memPct)
    workingSessions = try c.decodeIfPresent(Int.self, forKey: .workingSessions) ?? 0
  }
}

/// 跨机目标主机与托管项目快照（对应 `bots.listTargets`）。
public struct BotHostTarget: Codable, Hashable, Sendable, Identifiable {
  /// 为 nil 表示 Bot 所在的本地主宿主机（Home Host）。
  public var hostId: String?
  public var name: String
  public var platform: String
  public var online: Bool
  /// JSON 键为 `self`，标识是否为当前主宿主机本身。
  public var isSelf: Bool
  public var projects: [BotHostProject]
  public var extraFolders: [BotAuthorizedFolder]?
  public var agents: [BotHostAgent]
  public var load: BotHostLoad?

  public var id: String { hostId ?? "__self__" }

  enum CodingKeys: String, CodingKey {
    case hostId, name, platform, online
    case isSelf = "self"
    case projects, extraFolders, agents, load
  }

  public init(
    hostId: String? = nil, name: String, platform: String = "darwin", online: Bool = true, isSelf: Bool = false,
    projects: [BotHostProject] = [], extraFolders: [BotAuthorizedFolder]? = nil,
    agents: [BotHostAgent] = [], load: BotHostLoad? = nil
  ) {
    self.hostId = hostId
    self.name = name
    self.platform = platform
    self.online = online
    self.isSelf = isSelf
    self.projects = projects
    self.extraFolders = extraFolders
    self.agents = agents
    self.load = load
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    hostId = try c.decodeIfPresent(String.self, forKey: .hostId)
    name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
    platform = try c.decodeIfPresent(String.self, forKey: .platform) ?? "darwin"
    online = try c.decodeIfPresent(Bool.self, forKey: .online) ?? false
    isSelf = try c.decodeIfPresent(Bool.self, forKey: .isSelf) ?? (hostId == nil)
    projects = try c.decodeIfPresent([BotHostProject].self, forKey: .projects) ?? []
    extraFolders = try? c.decodeIfPresent([BotAuthorizedFolder].self, forKey: .extraFolders)
    agents = try c.decodeIfPresent([BotHostAgent].self, forKey: .agents) ?? []
    load = try c.decodeIfPresent(BotHostLoad.self, forKey: .load)
  }
}

/// Bot 专属隔离工作域（`bots/<handle>/workspace`）中的单个文件或子目录条目。
public struct BotWorkspaceEntry: Codable, Hashable, Sendable, Identifiable {
  public enum Kind: String, Codable, Hashable, Sendable {
    case file
    case folder

    public init(from decoder: any Decoder) throws {
      let value = try decoder.singleValueContainer().decode(String.self)
      self = Kind(rawValue: value) ?? .file
    }
  }

  public var name: String
  public var path: String
  public var kind: Kind
  public var size: Int64
  public var itemCount: Int?
  public var updatedAt: Double

  public var id: String { path }

  public init(
    name: String, path: String, kind: Kind, size: Int64 = 0, itemCount: Int? = nil, updatedAt: Double = 0
  ) {
    self.name = name
    self.path = path
    self.kind = kind
    self.size = size
    self.itemCount = itemCount
    self.updatedAt = updatedAt
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    name = try c.decode(String.self, forKey: .name)
    path = try c.decode(String.self, forKey: .path)
    kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .file
    size = try c.decodeIfPresent(Int64.self, forKey: .size) ?? 0
    itemCount = try c.decodeIfPresent(Int.self, forKey: .itemCount)
    updatedAt = try c.decodeIfPresent(Double.self, forKey: .updatedAt) ?? 0
  }
}

/// `bots.workspaceList` 返回的 Bot 工作域目录列表快照。
public struct BotWorkspaceList: Codable, Hashable, Sendable {
  public var botId: String
  public var displayPath: String
  public var currentPath: String
  public var totalBytes: Int64
  public var entries: [BotWorkspaceEntry]

  public static func empty(botId: String, displayPath: String = "", currentPath: String = "") -> BotWorkspaceList {
    BotWorkspaceList(botId: botId, displayPath: displayPath, currentPath: currentPath, totalBytes: 0, entries: [])
  }

  public init(
    botId: String, displayPath: String, currentPath: String, totalBytes: Int64 = 0,
    entries: [BotWorkspaceEntry] = []
  ) {
    self.botId = botId
    self.displayPath = displayPath
    self.currentPath = currentPath
    self.totalBytes = totalBytes
    self.entries = entries
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    botId = try c.decodeIfPresent(String.self, forKey: .botId) ?? ""
    displayPath = try c.decodeIfPresent(String.self, forKey: .displayPath) ?? ""
    currentPath = try c.decodeIfPresent(String.self, forKey: .currentPath) ?? ""
    totalBytes = try c.decodeIfPresent(Int64.self, forKey: .totalBytes) ?? 0
    entries = try c.decodeIfPresent([BotWorkspaceEntry].self, forKey: .entries) ?? []
  }
}

/// File preview payload returned by `bots.workspaceRead`.
public struct BotWorkspaceFileContent: Codable, Hashable, Sendable {
  public var path: String
  public var content: String
  public var truncated: Bool
  public var size: Int64
  public var binary: Bool
  /// Absolute workspace root path on the host when available, used for binary/media file downloads.
  public var workspacePath: String?
  /// Structured media metadata for previewable binary media files.
  public var mediaFile: MediaFile?

  public init(
    path: String,
    content: String = "",
    truncated: Bool = false,
    size: Int64 = 0,
    binary: Bool = false,
    workspacePath: String? = nil,
    mediaFile: MediaFile? = nil
  ) {
    self.path = path
    self.content = content
    self.truncated = truncated
    self.size = size
    self.binary = binary
    self.workspacePath = workspacePath
    self.mediaFile = mediaFile
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    path = try c.decode(String.self, forKey: .path)
    content = try c.decodeIfPresent(String.self, forKey: .content) ?? ""
    truncated = try c.decodeIfPresent(Bool.self, forKey: .truncated) ?? false
    size = try c.decodeIfPresent(Int64.self, forKey: .size) ?? 0
    binary = try c.decodeIfPresent(Bool.self, forKey: .binary) ?? false
    workspacePath = try c.decodeIfPresent(String.self, forKey: .workspacePath)
    mediaFile = try? c.decodeIfPresent(MediaFile.self, forKey: .mediaFile)
  }
}

/// Lifecycle status of a Bot dispatch or offline pending work request.
public enum BotRequestStatus: Hashable, Sendable, Codable {
  case received
  case queued
  case waitingHost
  case running
  case waitingUser
  /// 等待用户审批超过 30 分钟后让出并发槽位，但审批卡片仍在等待回答。
  case approvalTimeout
  case delivered
  case failed
  case cancelled
  case expired
  case other(String)

  public var rawValue: String {
    switch self {
    case .received: "received"
    case .queued: "queued"
    case .waitingHost: "waiting_host"
    case .running: "running"
    case .waitingUser: "waiting_user"
    case .approvalTimeout: "approval_timeout"
    case .delivered: "delivered"
    case .failed: "failed"
    case .cancelled: "cancelled"
    case .expired: "expired"
    case .other(let value): value
    }
  }

  public init(rawValue: String) {
    switch rawValue {
    case "received": self = .received
    case "queued": self = .queued
    case "waiting_host": self = .waitingHost
    case "running": self = .running
    case "waiting_user": self = .waitingUser
    case "approval_timeout": self = .approvalTimeout
    case "delivered": self = .delivered
    case "failed": self = .failed
    case "cancelled": self = .cancelled
    case "expired": self = .expired
    default: self = .other(rawValue)
    }
  }

  public init(from decoder: any Decoder) throws {
    let value = try decoder.singleValueContainer().decode(String.self)
    self.init(rawValue: value)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(rawValue)
  }

  /// 是否占用 Bot 的一个并发工作槽位（仅 running 与 waiting_user 占槽）。
  public var holdsSlot: Bool {
    self == .running || self == .waitingUser
  }

  /// True while the request is actively executing or waiting for user approval.
  public var isWorking: Bool {
    switch self {
    case .received, .queued, .running, .waitingUser: true
    default: false
    }
  }

  /// True once the request has reached an end state.
  public var isTerminal: Bool {
    switch self {
    case .delivered, .failed, .cancelled, .expired: true
    default: false
    }
  }
}

/// Trigger origin for a Bot request or external work thread.
public enum BotRequestSourceKind: Hashable, Sendable, Codable {
  case main
  case mention
  case handoff
  case channel
  case routine
  case webhook
  case other(String)

  public var rawValue: String {
    switch self {
    case .main: "main"
    case .mention: "mention"
    case .handoff: "handoff"
    case .channel: "channel"
    case .routine: "routine"
    case .webhook: "webhook"
    case .other(let value): value
    }
  }

  public init(rawValue: String) {
    switch rawValue {
    case "main": self = .main
    case "mention": self = .mention
    case "handoff": self = .handoff
    case "channel": self = .channel
    case "routine": self = .routine
    case "webhook": self = .webhook
    default: self = .other(rawValue)
    }
  }

  public init(from decoder: any Decoder) throws {
    let value = try decoder.singleValueContainer().decode(String.self)
    self.init(rawValue: value)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(rawValue)
  }

  /// True when triggered by an external channel plugin, webhook, or scheduled routine rather than in-app chat.
  public var isExternal: Bool {
    switch self {
    case .channel, .routine, .webhook: true
    case .other(let value): !value.isEmpty
    default: false
    }
  }
}

/// Provenance metadata attached to a Bot request for UI badges and external reply routing.
public struct BotRequestSource: Codable, Hashable, Sendable {
  public var kind: BotRequestSourceKind
  public var sessionId: String?
  public var hostId: String?
  /// Global plugin channel key (`plugin:<pluginId>:<channelId>`) when `kind == .channel`.
  public var channelKey: String?
  /// Display title of the originating channel plugin.
  public var channelTitle: String?
  /// Short badge text (e.g. TG, FS, GH, API) supplied by the channel plugin.
  public var channelShortLabel: String?
  /// Platform delivery or callback identifier echoed back on reply.
  public var deliveryId: String?
  public var chatId: String?
  public var threadId: String?
  public var messageId: String?
  public var senderLabel: String?
  public var webhookId: String?
  public var webhookKey: String?
  public var handoffId: String?
  public var routineId: String?
  public var runId: String?
  public var asked: String?
  public var externalUrl: String?
  public var repliedAt: Double?

  public init(
    kind: BotRequestSourceKind, sessionId: String? = nil, hostId: String? = nil,
    channelKey: String? = nil, channelTitle: String? = nil, channelShortLabel: String? = nil,
    deliveryId: String? = nil, chatId: String? = nil, threadId: String? = nil, messageId: String? = nil,
    senderLabel: String? = nil, webhookId: String? = nil, webhookKey: String? = nil, handoffId: String? = nil,
    routineId: String? = nil, runId: String? = nil, asked: String? = nil, externalUrl: String? = nil,
    repliedAt: Double? = nil
  ) {
    self.kind = kind
    self.sessionId = sessionId
    self.hostId = hostId
    self.channelKey = channelKey
    self.channelTitle = channelTitle
    self.channelShortLabel = channelShortLabel
    self.deliveryId = deliveryId
    self.chatId = chatId
    self.threadId = threadId
    self.messageId = messageId
    self.senderLabel = senderLabel
    self.webhookId = webhookId
    self.webhookKey = webhookKey
    self.handoffId = handoffId
    self.routineId = routineId
    self.runId = runId
    self.asked = asked
    self.externalUrl = externalUrl
    self.repliedAt = repliedAt
  }

  /// Dynamic badge text for external channel requests: `channelShortLabel ?? channelTitle`.
  public var badgeLabel: String? {
    if let short = channelShortLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !short.isEmpty {
      return short
    }
    if let title = channelTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
      return title
    }
    return nil
  }
}

/// Single dispatched work session or offline pending item tracked in the Home Host ledger.
public struct BotRequest: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var botId: String
  public var title: String
  public var prompt: String
  public var source: BotRequestSource
  public var targetHostId: String?
  public var targetHostName: String
  public var targetPlatform: String
  public var projectPath: String
  public var projectName: String
  public var extraFolder: Bool?
  public var folderAccess: BotFolderAccess?
  public var workspace: Bool?
  public var parentRequestId: String?
  public var handedOff: Bool?
  public var handoffChain: [String]?
  public var handoffOrigin: String?
  public var agentId: String
  public var model: String?
  public var effort: String?
  public var scope: PermissionScope
  public var permissionMode: String?
  public var level: BotGrantLevel?
  public var worktree: Bool
  public var branch: String?
  public var sessionId: String?
  public var status: BotRequestStatus
  public var summary: String?
  public var error: String?
  public var dedupKey: String?
  public var createdAt: Double
  public var updatedAt: Double
  public var startedAt: Double?
  public var endedAt: Double?
  public var archivedAt: Double?
  public var workedMs: Double?
  public var waitingSince: Double?
  public var waitingUserSince: Double?
  public var askedAt: Double?
  public var releasedAt: Double?
  public var cutAt: Double?
  public var reconnectedAt: Double?
  public var interruptions: Int?
  public var taskId: String?
  public var attempt: Int?
  public var supersededBy: String?
  public var waitsFor: String?
  public var waitsForWriter: Bool?
  public var queuedSince: Double?
  public var queueAt: Double?
  public var inPlace: Bool?
  public var waitingTitle: String?
  public var escalatedEntryId: String?
  public var escalatedSessionId: String?
  public var delivery: BotDelivery?

  /// 排队顺序键：值越小越靠前（用户点击“提到前面”时会写入更小的 `queueAt`）。
  public var queueOrderKey: Double { queueAt ?? createdAt }

  /// 所属任务分组 ID（同一任务多次重试/复审共享首次尝试的 `id`）。
  public var groupTaskId: String { taskId ?? id }

  public init(
    id: String, botId: String, title: String, prompt: String = "",
    source: BotRequestSource = BotRequestSource(kind: .main), targetHostId: String? = nil,
    targetHostName: String = "", targetPlatform: String = "darwin", projectPath: String = "",
    projectName: String = "", extraFolder: Bool? = nil, folderAccess: BotFolderAccess? = nil,
    workspace: Bool? = nil, parentRequestId: String? = nil, handedOff: Bool? = nil,
    handoffChain: [String]? = nil, handoffOrigin: String? = nil,
    agentId: String = "claude-code", model: String? = nil, effort: String? = nil,
    scope: PermissionScope = .standard, permissionMode: String? = nil, level: BotGrantLevel? = nil,
    worktree: Bool = false, branch: String? = nil, sessionId: String? = nil,
    status: BotRequestStatus = .queued, summary: String? = nil, error: String? = nil, dedupKey: String? = nil,
    createdAt: Double = 0, updatedAt: Double = 0, startedAt: Double? = nil, endedAt: Double? = nil,
    archivedAt: Double? = nil, workedMs: Double? = nil, waitingSince: Double? = nil,
    waitingUserSince: Double? = nil, askedAt: Double? = nil, releasedAt: Double? = nil,
    cutAt: Double? = nil, reconnectedAt: Double? = nil, interruptions: Int? = nil,
    taskId: String? = nil, attempt: Int? = nil, supersededBy: String? = nil,
    waitsFor: String? = nil, waitsForWriter: Bool? = nil, queuedSince: Double? = nil,
    queueAt: Double? = nil, inPlace: Bool? = nil, waitingTitle: String? = nil,
    escalatedEntryId: String? = nil, escalatedSessionId: String? = nil, delivery: BotDelivery? = nil
  ) {
    self.id = id
    self.botId = botId
    self.title = title
    self.prompt = prompt
    self.source = source
    self.targetHostId = targetHostId
    self.targetHostName = targetHostName
    self.targetPlatform = targetPlatform
    self.projectPath = projectPath
    self.projectName = projectName
    self.extraFolder = extraFolder
    self.folderAccess = folderAccess
    self.workspace = workspace
    self.parentRequestId = parentRequestId
    self.handedOff = handedOff
    self.handoffChain = handoffChain
    self.handoffOrigin = handoffOrigin
    self.agentId = agentId
    self.model = model
    self.effort = effort
    self.scope = scope
    self.permissionMode = permissionMode
    self.level = level
    self.worktree = worktree
    self.branch = branch
    self.sessionId = sessionId
    self.status = status
    self.summary = summary
    self.error = error
    self.dedupKey = dedupKey
    self.createdAt = createdAt
    self.updatedAt = updatedAt
    self.startedAt = startedAt
    self.endedAt = endedAt
    self.archivedAt = archivedAt
    self.workedMs = workedMs
    self.waitingSince = waitingSince
    self.waitingUserSince = waitingUserSince
    self.askedAt = askedAt
    self.releasedAt = releasedAt
    self.cutAt = cutAt
    self.reconnectedAt = reconnectedAt
    self.interruptions = interruptions
    self.taskId = taskId
    self.attempt = attempt
    self.supersededBy = supersededBy
    self.waitsFor = waitsFor
    self.waitsForWriter = waitsForWriter
    self.queuedSince = queuedSince
    self.queueAt = queueAt
    self.inPlace = inPlace
    self.waitingTitle = waitingTitle
    self.escalatedEntryId = escalatedEntryId
    self.escalatedSessionId = escalatedSessionId
    self.delivery = delivery
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    botId = try c.decode(String.self, forKey: .botId)
    title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
    prompt = try c.decodeIfPresent(String.self, forKey: .prompt) ?? ""
    source = try c.decodeIfPresent(BotRequestSource.self, forKey: .source) ?? BotRequestSource(kind: .main)
    targetHostId = try c.decodeIfPresent(String.self, forKey: .targetHostId)
    targetHostName = try c.decodeIfPresent(String.self, forKey: .targetHostName) ?? ""
    targetPlatform = try c.decodeIfPresent(String.self, forKey: .targetPlatform) ?? "darwin"
    projectPath = try c.decodeIfPresent(String.self, forKey: .projectPath) ?? ""
    projectName = try c.decodeIfPresent(String.self, forKey: .projectName) ?? ""
    extraFolder = try c.decodeIfPresent(Bool.self, forKey: .extraFolder)
    folderAccess = try? c.decodeIfPresent(BotFolderAccess.self, forKey: .folderAccess)
    workspace = try c.decodeIfPresent(Bool.self, forKey: .workspace)
    parentRequestId = try c.decodeIfPresent(String.self, forKey: .parentRequestId)
    handedOff = try c.decodeIfPresent(Bool.self, forKey: .handedOff)
    handoffChain = try c.decodeIfPresent([String].self, forKey: .handoffChain)
    handoffOrigin = try c.decodeIfPresent(String.self, forKey: .handoffOrigin)
    agentId = try c.decodeIfPresent(String.self, forKey: .agentId) ?? "claude-code"
    model = try c.decodeIfPresent(String.self, forKey: .model)
    effort = try c.decodeIfPresent(String.self, forKey: .effort)
    scope = try c.decodeIfPresent(PermissionScope.self, forKey: .scope) ?? .standard
    permissionMode = try c.decodeIfPresent(String.self, forKey: .permissionMode)
    level = try? c.decodeIfPresent(BotGrantLevel.self, forKey: .level)
    worktree = try c.decodeIfPresent(Bool.self, forKey: .worktree) ?? false
    branch = try c.decodeIfPresent(String.self, forKey: .branch)
    sessionId = try c.decodeIfPresent(String.self, forKey: .sessionId)
    status = try c.decodeIfPresent(BotRequestStatus.self, forKey: .status) ?? .queued
    summary = try c.decodeIfPresent(String.self, forKey: .summary)
    error = try c.decodeIfPresent(String.self, forKey: .error)
    dedupKey = try c.decodeIfPresent(String.self, forKey: .dedupKey)
    createdAt = try c.decodeIfPresent(Double.self, forKey: .createdAt) ?? 0
    updatedAt = try c.decodeIfPresent(Double.self, forKey: .updatedAt) ?? 0
    startedAt = try c.decodeIfPresent(Double.self, forKey: .startedAt)
    endedAt = try c.decodeIfPresent(Double.self, forKey: .endedAt)
    archivedAt = try c.decodeIfPresent(Double.self, forKey: .archivedAt)
    workedMs = try c.decodeIfPresent(Double.self, forKey: .workedMs)
    waitingSince = try c.decodeIfPresent(Double.self, forKey: .waitingSince)
    waitingUserSince = try c.decodeIfPresent(Double.self, forKey: .waitingUserSince)
    askedAt = try c.decodeIfPresent(Double.self, forKey: .askedAt)
    releasedAt = try c.decodeIfPresent(Double.self, forKey: .releasedAt)
    cutAt = try c.decodeIfPresent(Double.self, forKey: .cutAt)
    reconnectedAt = try c.decodeIfPresent(Double.self, forKey: .reconnectedAt)
    interruptions = try c.decodeIfPresent(Int.self, forKey: .interruptions)
    taskId = try c.decodeIfPresent(String.self, forKey: .taskId)
    attempt = try c.decodeIfPresent(Int.self, forKey: .attempt)
    supersededBy = try c.decodeIfPresent(String.self, forKey: .supersededBy)
    waitsFor = try c.decodeIfPresent(String.self, forKey: .waitsFor)
    waitsForWriter = try c.decodeIfPresent(Bool.self, forKey: .waitsForWriter)
    queuedSince = try c.decodeIfPresent(Double.self, forKey: .queuedSince)
    queueAt = try c.decodeIfPresent(Double.self, forKey: .queueAt)
    inPlace = try c.decodeIfPresent(Bool.self, forKey: .inPlace)
    waitingTitle = try c.decodeIfPresent(String.self, forKey: .waitingTitle)
    escalatedEntryId = try c.decodeIfPresent(String.self, forKey: .escalatedEntryId)
    escalatedSessionId = try c.decodeIfPresent(String.self, forKey: .escalatedSessionId)
    delivery = try? c.decodeIfPresent(BotDelivery.self, forKey: .delivery)
  }

  /// 按同一任务将多次重试折叠：每个任务主行取最新一次尝试，历史尝试挂在 `earlier[latest.id]` 下。
  public static func groupedAttempts(_ requests: [BotRequest]) -> (rows: [BotRequest], earlier: [String: [BotRequest]])
  {
    var byTask: [String: [BotRequest]] = [:]
    for req in requests {
      byTask[req.groupTaskId, default: []].append(req)
    }
    var rows: [BotRequest] = []
    var earlier: [String: [BotRequest]] = [:]
    for req in requests {
      guard let group = byTask[req.groupTaskId] else { continue }
      let latest = group.first { $0.supersededBy == nil } ?? group.last!
      guard latest.id == req.id else { continue }
      rows.append(req)
      let rest = group.filter { $0.id != latest.id }.sorted { ($0.attempt ?? 1) > ($1.attempt ?? 1) }
      if !rest.isEmpty { earlier[req.id] = rest }
    }
    return (rows, earlier)
  }
}

/// Where a Bot's work session shows: with its Bot alone, or under its project too.
public enum BotWorkVisibility: String, Codable, Hashable, Sendable {
  case botPrivate = "bot_private"
  case project

  public init(from decoder: any Decoder) throws { try self.init(lenient: decoder, or: .botPrivate) }
}

/// Bot ownership metadata carried on `SessionSummary` and `SessionView`.
public struct BotSessionRef: Codable, Hashable, Sendable {
  public enum Role: String, Codable, Hashable, Sendable {
    case main
    case work

    public init(from decoder: any Decoder) throws {
      let value = try decoder.singleValueContainer().decode(String.self)
      self = Role(rawValue: value) ?? .work
    }
  }

  public var botId: String
  public var role: Role
  public var requestId: String?
  public var homeHostId: String?
  public var botName: String?
  public var botHandle: String?
  public var sourceKind: BotRequestSourceKind?
  /// Where a work session shows; nil follows the Bot's own setting.
  public var visibility: BotWorkVisibility?

  public init(
    botId: String, role: Role, requestId: String? = nil, homeHostId: String? = nil, botName: String? = nil,
    botHandle: String? = nil, sourceKind: BotRequestSourceKind? = nil, visibility: BotWorkVisibility? = nil
  ) {
    self.botId = botId
    self.role = role
    self.requestId = requestId
    self.homeHostId = homeHostId
    self.botName = botName
    self.botHandle = botHandle
    self.sourceKind = sourceKind
    self.visibility = visibility
  }
}

/// Response payload for `bots.list`.
public struct BotList: Codable, Hashable, Sendable {
  public var bots: [BotView]
  public var requests: [BotRequest]
  public var channels: [BotChannelView]

  public static let empty = BotList(bots: [], requests: [], channels: [])

  public init(bots: [BotView], requests: [BotRequest], channels: [BotChannelView] = []) {
    self.bots = bots
    self.requests = requests
    self.channels = channels
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    bots = try c.decodeIfPresent([BotView].self, forKey: .bots) ?? []
    requests = try c.decodeIfPresent([BotRequest].self, forKey: .requests) ?? []
    channels = try c.decodeIfPresent([BotChannelView].self, forKey: .channels) ?? []
  }
}

/// Result returned by `bots.sendMain`.
public struct BotSendMainResult: Codable, Hashable, Sendable {
  public var sessionId: String
  public var bot: BotView

  public init(sessionId: String, bot: BotView) {
    self.sessionId = sessionId
    self.bot = bot
  }
}

// MARK: Thread entries

/// Dispatch card inside a Bot's main conversation tracking a local or cross-computer work session.
public struct BotDispatchEntry: Codable, Hashable, Sendable {
  public var id: String
  public var requestId: String
  public var botId: String
  public var title: String
  public var targetHostId: String?
  public var targetHostName: String
  public var targetPlatform: String
  public var projectPath: String
  public var projectName: String
  public var agentId: String
  public var model: String?
  public var branch: String?
  public var scope: PermissionScope
  public var sessionId: String?
  public var status: BotRequestStatus
  public var sourceKind: BotRequestSourceKind?
  public var sourceLabel: String?
  public var repliedAt: Double?
  public var summary: String?
  public var error: String?
  public var after: String?

  public init(
    id: String, requestId: String, botId: String, title: String, targetHostId: String? = nil,
    targetHostName: String = "", targetPlatform: String = "darwin", projectPath: String = "",
    projectName: String = "", agentId: String = "claude-code", model: String? = nil, branch: String? = nil,
    scope: PermissionScope = .standard, sessionId: String? = nil, status: BotRequestStatus = .queued,
    sourceKind: BotRequestSourceKind? = nil, sourceLabel: String? = nil, repliedAt: Double? = nil,
    summary: String? = nil, error: String? = nil, after: String? = nil
  ) {
    self.id = id
    self.requestId = requestId
    self.botId = botId
    self.title = title
    self.targetHostId = targetHostId
    self.targetHostName = targetHostName
    self.targetPlatform = targetPlatform
    self.projectPath = projectPath
    self.projectName = projectName
    self.agentId = agentId
    self.model = model
    self.branch = branch
    self.scope = scope
    self.sessionId = sessionId
    self.status = status
    self.sourceKind = sourceKind
    self.sourceLabel = sourceLabel
    self.repliedAt = repliedAt
    self.summary = summary
    self.error = error
    self.after = after
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    requestId = try c.decode(String.self, forKey: .requestId)
    botId = try c.decode(String.self, forKey: .botId)
    title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
    targetHostId = try c.decodeIfPresent(String.self, forKey: .targetHostId)
    targetHostName = try c.decodeIfPresent(String.self, forKey: .targetHostName) ?? ""
    targetPlatform = try c.decodeIfPresent(String.self, forKey: .targetPlatform) ?? "darwin"
    projectPath = try c.decodeIfPresent(String.self, forKey: .projectPath) ?? ""
    projectName = try c.decodeIfPresent(String.self, forKey: .projectName) ?? ""
    agentId = try c.decodeIfPresent(String.self, forKey: .agentId) ?? "claude-code"
    model = try c.decodeIfPresent(String.self, forKey: .model)
    branch = try c.decodeIfPresent(String.self, forKey: .branch)
    scope = try c.decodeIfPresent(PermissionScope.self, forKey: .scope) ?? .standard
    sessionId = try c.decodeIfPresent(String.self, forKey: .sessionId)
    status = try c.decodeIfPresent(BotRequestStatus.self, forKey: .status) ?? .queued
    sourceKind = try c.decodeIfPresent(BotRequestSourceKind.self, forKey: .sourceKind)
    sourceLabel = try c.decodeIfPresent(String.self, forKey: .sourceLabel)
    repliedAt = try c.decodeIfPresent(Double.self, forKey: .repliedAt)
    summary = try c.decodeIfPresent(String.self, forKey: .summary)
    error = try c.decodeIfPresent(String.self, forKey: .error)
    after = try c.decodeIfPresent(String.self, forKey: .after)
  }
}

/// Inline row inside a normal session showing an @Bot handoff and its outcome summary.
public struct BotHandoffEntry: Codable, Hashable, Sendable {
  public enum Status: String, Codable, Hashable, Sendable {
    case sent
    case completed
    case failed

    public init(from decoder: any Decoder) throws {
      let value = try decoder.singleValueContainer().decode(String.self)
      self = Status(rawValue: value) ?? .sent
    }
  }

  public var id: String
  public var botId: String
  public var botName: String
  public var botHandle: String
  public var botSessionId: String?
  public var prompt: String
  public var status: Status
  public var summary: String?
  public var dispatches: [BotHandoffDispatchRef]?
  public var fromBot: Bool?
  public var title: String?
  public var endedAt: Double?
  public var after: String?

  public init(
    id: String, botId: String, botName: String, botHandle: String, botSessionId: String? = nil,
    prompt: String = "", status: Status = .sent, summary: String? = nil,
    dispatches: [BotHandoffDispatchRef]? = nil, fromBot: Bool? = nil, title: String? = nil,
    endedAt: Double? = nil, after: String? = nil
  ) {
    self.id = id
    self.botId = botId
    self.botName = botName
    self.botHandle = botHandle
    self.botSessionId = botSessionId
    self.prompt = prompt
    self.status = status
    self.summary = summary
    self.dispatches = dispatches
    self.fromBot = fromBot
    self.title = title
    self.endedAt = endedAt
    self.after = after
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    botId = try c.decode(String.self, forKey: .botId)
    botName = try c.decodeIfPresent(String.self, forKey: .botName) ?? ""
    botHandle = try c.decodeIfPresent(String.self, forKey: .botHandle) ?? ""
    botSessionId = try c.decodeIfPresent(String.self, forKey: .botSessionId)
    prompt = try c.decodeIfPresent(String.self, forKey: .prompt) ?? ""
    status = try c.decodeIfPresent(Status.self, forKey: .status) ?? .sent
    summary = try c.decodeIfPresent(String.self, forKey: .summary)
    dispatches = try? c.decodeIfPresent([BotHandoffDispatchRef].self, forKey: .dispatches)
    fromBot = try c.decodeIfPresent(Bool.self, forKey: .fromBot)
    title = try c.decodeIfPresent(String.self, forKey: .title)
    endedAt = try c.decodeIfPresent(Double.self, forKey: .endedAt)
    after = try c.decodeIfPresent(String.self, forKey: .after)
  }
}

/// Confirmation card proposed by an agent to create, update, or delete a Bot or edit ROLE.md.
public struct BotChangeEntry: Decodable, Hashable, Sendable {
  public enum Action: String, Codable, Hashable, Sendable {
    case create
    case update
    case delete
    case roleEdit = "role_edit"
  }

  public enum Decision: String, Hashable, Sendable {
    case confirm
    case decline
  }

  public struct CardFields: Codable, Hashable, Sendable {
    public var name: String
    public var handle: String
    public var description: String
    public var avatar: BotAvatar
    public var agentId: String
    public var model: String?
    public var effort: String?
    public var grants: [BotGrant]?
    public var authorizedHosts: [BotAuthorizedHost]?
    public var targets: [BotTargetRef]
    public var scope: PermissionScope
    public var limits: BotLimits
    public var roleMarkdown: String?
    public var keepSessions: Bool?

    public init(
      name: String, handle: String, description: String = "",
      avatar: BotAvatar = .preset(preset: .fox, palette: .fox), agentId: String = "claude-code",
      model: String? = nil, effort: String? = nil, grants: [BotGrant]? = nil,
      authorizedHosts: [BotAuthorizedHost]? = nil, targets: [BotTargetRef] = [],
      scope: PermissionScope = .standard, limits: BotLimits = .standard, roleMarkdown: String? = nil,
      keepSessions: Bool? = nil
    ) {
      self.name = name
      self.handle = handle
      self.description = description
      self.avatar = avatar
      self.agentId = agentId
      self.model = model
      self.effort = effort
      self.grants = grants
      self.authorizedHosts = authorizedHosts
      self.targets = targets
      self.scope = scope
      self.limits = limits
      self.roleMarkdown = roleMarkdown
      self.keepSessions = keepSessions
    }

    public init(from decoder: any Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
      handle = try c.decodeIfPresent(String.self, forKey: .handle) ?? ""
      description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
      avatar = try c.decodeIfPresent(BotAvatar.self, forKey: .avatar) ?? .preset(preset: .fox, palette: .fox)
      agentId = try c.decodeIfPresent(String.self, forKey: .agentId) ?? "claude-code"
      model = try c.decodeIfPresent(String.self, forKey: .model)
      effort = try c.decodeIfPresent(String.self, forKey: .effort)
      grants = try? c.decodeIfPresent([BotGrant].self, forKey: .grants)
      authorizedHosts = try? c.decodeIfPresent([BotAuthorizedHost].self, forKey: .authorizedHosts)
      targets = try c.decodeIfPresent([BotTargetRef].self, forKey: .targets) ?? []
      scope = try c.decodeIfPresent(PermissionScope.self, forKey: .scope) ?? .standard
      limits = try c.decodeIfPresent(BotLimits.self, forKey: .limits) ?? .standard
      roleMarkdown = try c.decodeIfPresent(String.self, forKey: .roleMarkdown)
      keepSessions = try c.decodeIfPresent(Bool.self, forKey: .keepSessions)
    }
  }

  public enum Outcome: Hashable, Sendable {
    case done(botId: String)
    case declined
    case expired
    case ended
    case failed(message: String)
  }

  public var id: String
  public var action: Action
  public var botId: String?
  public var bot: CardFields
  public var before: CardFields?
  public var sessions: Int?
  public var proposer: BotProposerInfo?
  public var expiresAt: Double
  public var outcome: Outcome?
  public var device: FromDevice?
  public var after: String?

  enum CodingKeys: String, CodingKey {
    case id, action, botId, bot, before, sessions, proposer, expiresAt, outcome, device, after
  }

  public init(
    id: String, action: Action, botId: String? = nil, bot: CardFields, before: CardFields? = nil,
    sessions: Int? = nil, proposer: BotProposerInfo? = nil, expiresAt: Double = 0,
    outcome: Outcome? = nil, device: FromDevice? = nil, after: String? = nil
  ) {
    self.id = id
    self.action = action
    self.botId = botId
    self.bot = bot
    self.before = before
    self.sessions = sessions
    self.proposer = proposer
    self.expiresAt = expiresAt
    self.outcome = outcome
    self.device = device
    self.after = after
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    action = try c.decode(Action.self, forKey: .action)
    botId = try c.decodeIfPresent(String.self, forKey: .botId)
    bot = try c.decode(CardFields.self, forKey: .bot)
    before = try c.decodeIfPresent(CardFields.self, forKey: .before)
    sessions = try c.decodeIfPresent(Int.self, forKey: .sessions)
    proposer = try? c.decodeIfPresent(BotProposerInfo.self, forKey: .proposer)
    expiresAt = try c.decodeIfPresent(Double.self, forKey: .expiresAt) ?? 0
    device = try c.decodeIfPresent(FromDevice.self, forKey: .device)
    after = try c.decodeIfPresent(String.self, forKey: .after)
    if let raw = try c.decodeIfPresent(JSONValue.self, forKey: .outcome), raw != .null {
      switch raw["kind"]?.stringValue {
      case "done":
        outcome = .done(botId: raw["botId"]?.stringValue ?? botId ?? "")
      case "declined":
        outcome = .declined
      case "expired":
        outcome = .expired
      case "ended":
        outcome = .ended
      case "failed":
        outcome = .failed(message: raw["message"]?.stringValue ?? "")
      default:
        outcome = nil
      }
    }
  }
}
