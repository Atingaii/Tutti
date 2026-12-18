import Foundation

// Installing from the Kettu Marketplace, as the host speaks it (`src/shared/market-community.ts`):
// its directory, a listing's page, where what came from it stands, and an MCP bundle's two steps.
// Skills and servers from it are kept like any other, by the id `kettu:<listing>`.

/// Who sees a listing: everyone, only its publisher's computers, or nobody new.
public typealias ListingVisibility = MarketPublishEntry.Visibility

/// The ids of what came from the Kettu Marketplace.
public enum CommunityIds {
  private static let prefix = "kettu:"

  /// The id a skill or server from the listing is kept by.
  public static func kept(_ listingId: String) -> String { prefix + listingId }

  /// The listing a kept skill's or server's id names; nil for any other source.
  public static func listing(of id: String) -> String? {
    guard id.hasPrefix(prefix) else { return nil }
    let rest = String(id.dropFirst(prefix.count))
    return rest.wholeMatch(of: /[a-z2-7]{10}/) != nil ? rest : nil
  }
}

/// 发现目录排序方式：热门、最新或官方优先。
public enum MarketDirectorySort: String, Hashable, Sendable, Codable, CaseIterable {
  case popular
  case recent
  case official
}

/// 云端版本附带的图标元数据（由服务端校验并存储，支持 PNG/WebP/JPEG）。
public struct MarketIcon: Hashable, Sendable, Codable {
  public var url: String
  public var sha256: String?
  public var type: String?

  public init(url: String, sha256: String? = nil, type: String? = nil) {
    self.url = url
    self.sha256 = sha256
    self.type = type
  }
}

/// 单语言条目文案覆盖（标题与简介）。
public struct MarketLocalizedText: Hashable, Sendable, Codable {
  public var name: String?
  public var title: String?
  public var description: String?

  public init(name: String? = nil, title: String? = nil, description: String? = nil) {
    self.name = name
    self.title = title
    self.description = description
  }
}

/// 条目多语言元数据：既兼容语言代码列表（如 `["en", "zh-CN"]`），也兼容按语言键映射的双语标题简介对象。
public enum MarketLocales: Hashable, Sendable, Codable {
  case codes([String])
  case texts([String: MarketLocalizedText])

  public init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let list = try? container.decode([String].self) {
      self = .codes(list)
    } else if let map = try? container.decode([String: MarketLocalizedText].self) {
      self = .texts(map)
    } else if let raw = try? container.decode([String: String].self) {
      self = .texts(raw.mapValues { MarketLocalizedText(name: $0) })
    } else {
      self = .codes([])
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .codes(let list): try container.encode(list)
    case .texts(let map): try container.encode(map)
    }
  }

  /// 支持的语言标签列表。
  public var codes: [String] {
    switch self {
    case .codes(let list): list
    case .texts(let map): Array(map.keys).sorted()
    }
  }

  /// 按当前界面语言优先挑选本地化条目（支持 `zh-Hans-CN` 匹配 `zh-CN` 与 `zh`）。
  private func pick(locale: String) -> MarketLocalizedText? {
    guard case .texts(let map) = self else { return nil }
    let normalized = locale.replacingOccurrences(of: "_", with: "-")
    if let exact = map[normalized] ?? map[locale] { return exact }
    let lower = normalized.lowercased()
    let short = lower.split(separator: "-").first.map(String.init) ?? lower
    if let matched = map.first(where: { $0.key.lowercased() == lower })?.value { return matched }
    if short == "zh", lower.contains("hans") || lower.contains("cn") || lower == "zh",
      let zh = map["zh-CN"] ?? map["zh-Hans"] ?? map["zh"]
    {
      return zh
    }
    if let prefix = map.first(where: {
      let key = $0.key.replacingOccurrences(of: "_", with: "-").lowercased()
      return key == short || key.hasPrefix(short + "-")
    })?.value {
      return prefix
    }
    return map["en"]
  }

  /// 按当前界面语言优先挑选本地化名称。
  public func localizedName(locale: String) -> String? {
    let picked = pick(locale: locale)
    return picked?.name ?? picked?.title
  }

  /// 按当前界面语言优先挑选本地化简介。
  public func localizedDescription(locale: String) -> String? {
    pick(locale: locale)?.description
  }
}

/// 解码兼容字符串（data URL / https URL）与 `MarketIcon` 对象的图标地址。
enum MarketIconDecoder {
  static func decodeString<K: CodingKey>(from c: KeyedDecodingContainer<K>, forKey key: K) -> String? {
    if let text = try? c.decodeIfPresent(String.self, forKey: key), !text.isEmpty { return text }
    if let obj = try? c.decodeIfPresent(MarketIcon.self, forKey: key), !obj.url.isEmpty { return obj.url }
    return nil
  }

  static func decodeIcon<K: CodingKey>(from c: KeyedDecodingContainer<K>, forKey key: K) -> MarketIcon? {
    if let obj = try? c.decodeIfPresent(MarketIcon.self, forKey: key) { return obj }
    if let text = try? c.decodeIfPresent(String.self, forKey: key), !text.isEmpty {
      return MarketIcon(url: text)
    }
    return nil
  }

  /// 解码兼容字符串（如 `"sandbox"` / `"tier2"`）与数字（`1` / `2` / `3`）的运行档位。
  static func decodeRuntimeTier<K: CodingKey>(from c: KeyedDecodingContainer<K>, forKey key: K) -> String? {
    if let text = try? c.decodeIfPresent(String.self, forKey: key), !text.isEmpty { return text }
    if let number = try? c.decodeIfPresent(Int.self, forKey: key) { return "tier\(number)" }
    return nil
  }
}

/// 目录中“社区”或“仅自己”分组的一行条目。
public struct CommunityItem: Hashable, Sendable, Codable, Identifiable {
  public var id: String
  public var handle: String
  public var slug: String
  public var name: String
  /// `skill`、`workflow`、`agent-plugin` 或 `mcp-server`；旧宿主可能仍会返回历史 `plugin`。
  public var kind: String
  public var harness: String?
  public var description: String
  public var visibility: ListingVisibility
  public var version: String?
  /// 仅自己可见的条目不对外计安装数，此时为 nil。
  public var installs: Int?
  public var updatedAt: String
  /// 是否由 Kettu 官方发布者发布；旧宿主省略该字段时为 nil。
  public var official: Bool?
  /// Workflow 按顺序排列的步骤名及等待人工确认的步骤名。
  public var steps: [String]?
  public var waits: [String]?
  /// 插件版本包含的能力摘要；仅插件条目携带。
  public var adds: [MarketPublishEntry.Adds]?
  /// 插件图标（宿主校验缓存后的 data URL 或云端图标地址）；旧宿主可能省略。
  public var icon: String?
  /// 能力场景分类（如 `docs-office`、`frontend-design` 等）；旧宿主省略时为 nil。
  public var category: String?
  /// 检索与筛选标签；旧宿主省略时为 nil。
  public var tags: [String]?
  /// 多语言支持信息或双语标题简介；旧宿主省略时为 nil。
  public var locales: MarketLocales?
  /// Optional runtime tier reported by the service.
  public var runtimeTier: String?
  /// Theme summary for `theme` listings so cards render without downloading packages.
  public var theme: MarketThemeSummary?
  /// Host-verified theme preview image as a data URL.
  public var themeImage: String?

  enum CodingKeys: String, CodingKey {
    case id, handle, slug, name, kind, harness, description, visibility, version, installs, updatedAt, official, steps,
      waits, adds, icon, category, tags, locales, runtimeTier, theme, themeImage
  }

  public init(
    id: String, handle: String, slug: String, name: String, kind: String, harness: String? = nil, description: String,
    visibility: ListingVisibility, version: String? = nil, installs: Int? = nil, updatedAt: String,
    official: Bool? = nil, steps: [String]? = nil, waits: [String]? = nil, adds: [MarketPublishEntry.Adds]? = nil,
    icon: String? = nil, category: String? = nil, tags: [String]? = nil, locales: MarketLocales? = nil,
    runtimeTier: String? = nil, theme: MarketThemeSummary? = nil, themeImage: String? = nil
  ) {
    self.id = id
    self.handle = handle
    self.slug = slug
    self.name = name
    self.kind = kind
    self.harness = harness
    self.description = description
    self.visibility = visibility
    self.version = version
    self.installs = installs
    self.updatedAt = updatedAt
    self.official = official
    self.steps = steps
    self.waits = waits
    self.adds = adds
    self.icon = icon
    self.category = category
    self.tags = tags
    self.locales = locales
    self.runtimeTier = runtimeTier
    self.theme = theme
    self.themeImage = themeImage
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    handle = try c.decode(String.self, forKey: .handle)
    slug = try c.decode(String.self, forKey: .slug)
    name = try c.decode(String.self, forKey: .name)
    kind = try c.decode(String.self, forKey: .kind)
    harness = try c.decodeIfPresent(String.self, forKey: .harness)
    description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
    visibility = try c.decode(ListingVisibility.self, forKey: .visibility)
    version = try c.decodeIfPresent(String.self, forKey: .version)
    installs = try c.decodeIfPresent(Int.self, forKey: .installs)
    updatedAt = try c.decode(String.self, forKey: .updatedAt)
    official = try c.decodeIfPresent(Bool.self, forKey: .official)
    steps = try c.decodeIfPresent([String].self, forKey: .steps)
    waits = try c.decodeIfPresent([String].self, forKey: .waits)
    adds = try c.decodeIfPresent([MarketPublishEntry.Adds].self, forKey: .adds)
    icon = MarketIconDecoder.decodeString(from: c, forKey: .icon)
    category = try c.decodeIfPresent(String.self, forKey: .category)
    tags = try c.decodeIfPresent([String].self, forKey: .tags)
    locales = try? c.decodeIfPresent(MarketLocales.self, forKey: .locales)
    runtimeTier = MarketIconDecoder.decodeRuntimeTier(from: c, forKey: .runtimeTier)
    theme = try? c.decodeIfPresent(MarketThemeSummary.self, forKey: .theme)
    themeImage = MarketIconDecoder.decodeString(from: c, forKey: .themeImage)
  }

  /// 按当前界面语言返回展示标题，缺省回退原始名称。
  public func shownName(locale: String) -> String {
    locales?.localizedName(locale: locale)?.nilIfBlank ?? name
  }

  /// 按当前界面语言返回展示简介，缺省回退原始简介。
  public func shownDescription(locale: String) -> String {
    locales?.localizedDescription(locale: locale)?.nilIfBlank ?? description
  }
}

/// 社区目录分页响应，首页附带当前账号私有条目。
public struct CommunityDirectory: Hashable, Sendable, Codable {
  /// 宿主是否已登录 Kettu 账号且开启云服务；未登录时仍可只读返回公开目录 `items`。
  public var signedIn: Bool
  /// 公开目录条目。
  public var items: [CommunityItem]
  /// 下一页分页游标；尾页为 nil。
  public var next: String?
  public var yours: [CommunityItem]
  public var error: String?
}

/// 公开或当前账号可见的条目详情。
public struct MarketListing: Hashable, Sendable, Codable, Identifiable {
  public var id: String
  public var handle: String
  public var slug: String
  public var name: String
  public var kind: String
  public var harness: String?
  public var description: String
  public var about: String?
  public var visibility: ListingVisibility
  public var version: String
  public var versions: [String]
  public var adds: [MarketPublishEntry.Adds]?
  public var installs: Int
  public var updatedAt: String
  /// 是否为当前账号发布。
  public var mine: Bool
  /// 是否由 Kettu 官方发布者发布；旧宿主省略时为 nil。
  public var official: Bool?
  /// 服务端存储的图标元数据；旧宿主省略时为 nil。
  public var icon: MarketIcon?
  /// 宿主预校验并缓存的 data URL 图标（来自 `CommunityListing` 顶层 `icon`）。
  public var iconDataURL: String?
  /// 能力场景分类。
  public var category: String?
  /// 标签列表。
  public var tags: [String]?
  /// 多语言信息或双语标题简介。
  public var locales: MarketLocales?
  /// Optional runtime tier reported by the service.
  public var runtimeTier: String?
  /// Theme summary for `theme` listings.
  public var theme: MarketThemeSummary?
  /// Host-verified preview image data URL merged from top-level `CommunityListing.themeImage`.
  public var themeImageDataURL: String?

  /// Prefers host-verified icon data URL over raw icon metadata URL.
  public var resolvedIcon: String? { iconDataURL ?? icon?.url }
  /// Prefers host-verified theme preview image data URL over summary image URL.
  public var resolvedThemeImage: String? { themeImageDataURL ?? theme?.image?.url }

  enum CodingKeys: String, CodingKey {
    case id, handle, slug, name, kind, harness, description, about, visibility, version, versions, adds, installs,
      updatedAt, mine, official, icon, category, tags, locales, runtimeTier, theme
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    handle = try c.decode(String.self, forKey: .handle)
    slug = try c.decode(String.self, forKey: .slug)
    name = try c.decode(String.self, forKey: .name)
    kind = try c.decode(String.self, forKey: .kind)
    harness = try c.decodeIfPresent(String.self, forKey: .harness)
    description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
    about = try c.decodeIfPresent(String.self, forKey: .about)
    visibility = try c.decode(ListingVisibility.self, forKey: .visibility)
    version = try c.decode(String.self, forKey: .version)
    versions = try c.decodeIfPresent([String].self, forKey: .versions) ?? []
    adds = try c.decodeIfPresent([MarketPublishEntry.Adds].self, forKey: .adds)
    installs = try c.decodeIfPresent(Int.self, forKey: .installs) ?? 0
    updatedAt = try c.decode(String.self, forKey: .updatedAt)
    mine = try c.decodeIfPresent(Bool.self, forKey: .mine) ?? false
    official = try c.decodeIfPresent(Bool.self, forKey: .official)
    icon = MarketIconDecoder.decodeIcon(from: c, forKey: .icon)
    iconDataURL = nil
    category = try c.decodeIfPresent(String.self, forKey: .category)
    tags = try c.decodeIfPresent([String].self, forKey: .tags)
    locales = try? c.decodeIfPresent(MarketLocales.self, forKey: .locales)
    runtimeTier = MarketIconDecoder.decodeRuntimeTier(from: c, forKey: .runtimeTier)
    theme = try? c.decodeIfPresent(MarketThemeSummary.self, forKey: .theme)
    themeImageDataURL = nil
  }

  /// 按当前界面语言返回展示标题。
  public func shownName(locale: String) -> String {
    locales?.localizedName(locale: locale)?.nilIfBlank ?? name
  }

  /// 按当前界面语言返回展示简介。
  public func shownDescription(locale: String) -> String {
    locales?.localizedDescription(locale: locale)?.nilIfBlank ?? description
  }
}

private extension String {
  var nilIfBlank: String? {
    let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }
}

/// An MCP bundle (`.mcpb`) a server listing installs from: its own uploaded file, or an https
/// package its `server.json` names.
public enum BundleRef: Hashable, Sendable, Decodable {
  case upload(size: Int)
  case url(String)

  private enum Keys: String, CodingKey { case from, size, url }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    switch try c.decode(String.self, forKey: .from) {
    case "url": self = .url(try c.decode(String.self, forKey: .url))
    default: self = .upload(size: try c.decodeIfPresent(Int.self, forKey: .size) ?? 0)
    }
  }
}

/// A listing's page: what the service says of it, or that it is gone.
public enum CommunityListing: Hashable, Sendable, Decodable {
  /// `server` is an MCP server's spec as it would be installed, nil when Kettu cannot run it;
  /// `bundle` is its MCP bundle, installed in two steps.
  case listed(MarketListing, server: CatalogServer?, bundle: BundleRef?)
  case takenDown
  /// Deleted, never there, or another account's Only me listing.
  case gone

  private enum Keys: String, CodingKey { case state, listing, server, bundle, icon, themeImage }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    switch try c.decode(String.self, forKey: .state) {
    case "listed":
      var listing = try c.decode(MarketListing.self, forKey: .listing)
      // Merge host-verified data URLs from top-level fields while preserving tuple compatibility.
      if let topIcon = MarketIconDecoder.decodeString(from: c, forKey: .icon) {
        listing.iconDataURL = topIcon
      }
      if let topThemeImage = MarketIconDecoder.decodeString(from: c, forKey: .themeImage) {
        listing.themeImageDataURL = topThemeImage
      }
      self = .listed(
        listing,
        server: try c.decodeIfPresent(CatalogServer.self, forKey: .server),
        bundle: try c.decodeIfPresent(BundleRef.self, forKey: .bundle))
    case "taken-down": self = .takenDown
    default: self = .gone
    }
  }
}

/// Where an installed item stands with its listing.
public enum CommunityStanding: Hashable, Sendable, Decodable {
  case listed(current: String, versions: [String], unlisted: Bool)
  case takenDown
  case gone
  case unknown(String)

  private enum Keys: String, CodingKey { case state, current, versions, error }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    switch try c.decode(String.self, forKey: .state) {
    case let state where state == "listed" || state == "unlisted":
      self = .listed(
        current: try c.decode(String.self, forKey: .current),
        versions: try c.decodeIfPresent([String].self, forKey: .versions) ?? [], unlisted: state == "unlisted")
    case "taken-down": self = .takenDown
    case "gone": self = .gone
    default: self = .unknown(try c.decodeIfPresent(String.self, forKey: .error) ?? "")
    }
  }

  /// The version to update to from `installed`: the listing's current one when it is newer, or
  /// when the installed one was withdrawn, which moves its installs even to a lower one.
  public func update(from installed: String?) -> String? {
    guard case .listed(let current, let versions, _) = self, let installed, installed != current else { return nil }
    return MarketVersion.compare(current, installed) > 0 || !versions.contains(installed) ? current : nil
  }
}

public struct CommunityInstalled: Hashable, Sendable, Decodable {
  /// By listing id, for everything installed from the Kettu Marketplace but plugins, which the
  /// host reports in its own list.
  public var standings: [String: CommunityStanding]

  public init(standings: [String: CommunityStanding] = [:]) {
    self.standings = standings
  }

  private enum Keys: String, CodingKey { case standings }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    standings = try c.decodeIfPresent([String: CommunityStanding].self, forKey: .standings) ?? [:]
  }
}

/// A value a bundle asks for, from its manifest's `user_config`, in the manifest's order.
public struct BundleInput: Hashable, Sendable, Codable {
  public var key: String
  public var title: String
  public var description: String?
  /// `string`, `number`, `boolean`, `directory` or `file`.
  public var type: String
  public var secret: Bool
  public var required: Bool
  public var multiple: Bool
  public var `default`: String?
  public var min: Double?
  public var max: Double?
  /// The environment variable it fills, kept in the host's key store; nil when it fills none.
  public var env: String?
  /// Whether it is written into the stored arguments; never for a secret.
  public var args: Bool
}

/// A bundle unpacked on the host and checked, waiting for Install; nothing of it has run.
public struct BundlePlan: Hashable, Sendable, Codable {
  /// Names the unpacked folder for commit or cancel; nil when it cannot install.
  public var token: String?
  public var name: String
  public var version: String
  /// `node`, `python`, `uv` or `binary`.
  public var type: String
  /// What will run, without any value the user fills in.
  public var runs: String
  public var inputs: [BundleInput]
  /// Why it cannot run on this host.
  public var blocked: String?
  /// The values the arguments were given last time, by key, for an update.
  public var previous: [String: String]?

  /// The values for the host's arguments and for the key store, from the form's values by key.
  public func split(_ values: [String: String]) -> (args: [String: String], env: [String: String]) {
    var args: [String: String] = [:]
    var env: [String: String] = [:]
    for input in inputs {
      let value = values[input.key]?.trimmingCharacters(in: .whitespaces) ?? ""
      if let name = input.env, !value.isEmpty { env[name] = value }
      if input.args { args[input.key] = value }
    }
    return (args, env)
  }
}

/// Semantic versions, ordered as the host orders them.
public enum MarketVersion {
  private static func parts(_ version: String) -> (Int, Int, Int, String?)? {
    guard
      let match = version.wholeMatch(
        of: /(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?/),
      let a = Int(match.1), let b = Int(match.2), let c = Int(match.3)
    else { return nil }
    return (a, b, c, match.4.map { String($0.dropFirst()) })
  }

  /// Below zero when `a` comes first; a pre-release comes before its release.
  public static func compare(_ a: String, _ b: String) -> Int {
    guard let x = parts(a), let y = parts(b) else { return a < b ? -1 : a == b ? 0 : 1 }
    for (p, q) in [(x.0, y.0), (x.1, y.1), (x.2, y.2)] where p != q { return p - q }
    switch (x.3, y.3) {
    case (nil, nil): return 0
    case (nil, _): return 1
    case (_, nil): return -1
    case (let p?, let q?):
      switch p.compare(q, options: .numeric) {
      case .orderedAscending: return -1
      case .orderedDescending: return 1
      case .orderedSame: return 0
      }
    }
  }
}

/// A workflow listing's flow as its current version's file reads; nil with why when the file is
/// missing or the workflow format refuses it.
public struct CommunityWorkflow: Decodable, Hashable, Sendable {
  public var version: String
  public var workflow: Workflow?
  public var problem: String?
}
