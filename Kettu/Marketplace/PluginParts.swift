import KettuKit
import SwiftUI

// What a Kettu plugin is drawn with: the tags of what its package holds, the rows of "In this
// plugin", a permission's row and the tile it wears.

extension PluginTag.Kind {
  var icon: ImageResource {
    switch self {
    case .skill: .sparkles
    case .server: .mcp
    case .command: .slash
    case .role: .user
    case .workflow: .flow
    case .theme: .paint
    case .template: .layers
    case .script: .code
    }
  }
}

extension PluginTag {
  /// "3 Skills", the one server's name, or "Script".
  @MainActor var label: Text {
    switch kind {
    case .skill: Text("^[\(count) Skill](inflect: true)")
    case .server: name.map { Text(verbatim: $0) } ?? Text("^[\(count) MCP server](inflect: true)")
    case .command: Text("^[\(count) command](inflect: true)")
    case .role: Text("^[\(count) role](inflect: true)")
    case .workflow: Text("^[\(count) Workflow](inflect: true)")
    case .theme: Text("^[\(count) theme](inflect: true)")
    case .template: Text("^[\(count) template](inflect: true)")
    case .script: Text("Script")
    }
  }
}

/// One small tag of what a package holds; the script's is amber.
struct PluginTagChip: View {
  let tag: PluginTag

  var body: some View {
    let script = tag.kind == .script
    HStack(spacing: 3) {
      Image(icon: tag.kind.icon).font(Typography.icon(11))
      tag.label.lineLimit(1)
    }
    .font(Typography.tag)
    .foregroundStyle(script ? Palette.warning : Palette.ink2)
    .padding(.horizontal, 6)
    .frame(minHeight: 20)
    .background(
      script ? Palette.warningTint : Palette.subtle, in: RoundedRectangle(cornerRadius: 6, style: .continuous)
    )
    .fixedSize()
  }
}

/// The tags under a plugin's line, wrapping. With `limit`, a card keeps the script's tag and the
/// first kinds that fit beside it.
struct PluginTags: View {
  let tags: [PluginTag]
  var limit: Int?

  private var shown: [PluginTag] {
    guard let limit, tags.count > limit else { return tags }
    let script = tags.filter { $0.kind == .script }
    return Array(tags.filter { $0.kind != .script }.prefix(max(limit - script.count, 0))) + script
  }

  var body: some View {
    if !tags.isEmpty {
      MarketFlow(spacing: 5) {
        ForEach(shown) { PluginTagChip(tag: $0) }
      }
    }
  }
}

/// One line of a sheet or page: its icon, what it is and a sentence under it.
struct PluginLine: View {
  let icon: ImageResource
  let title: Text
  var note: Text?
  /// The item's kind, small after its name.
  var kind: Text?
  var high = false

  var body: some View {
    Label {
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          title.foregroundStyle(high ? Palette.danger : Palette.ink)
          if let kind { kind.font(Typography.tag).foregroundStyle(Palette.ink3) }
          if high { Pill(Text("High"), tone: .bad) }
        }
        if let note {
          note.font(Typography.facts).foregroundStyle(Palette.ink3).fixedSize(horizontal: false, vertical: true)
        }
      }
    } icon: {
      Image(icon: icon).foregroundStyle(high ? Palette.danger : Palette.ink2)
    }
  }
}

// MARK: Permissions

extension PluginPermission {
  @MainActor var title: Text {
    switch kind {
    case .sessionsSummary: Text("See sessions")
    case .tools: Text("Give agents tools")
    case .promptAttach: Text("Attach to messages")
    case .requestsCheck: Text("Check permission requests")
    case .sessionsContent: Text("Read conversations")
    case .requestsAnswer: Text("Relay answers")
    case .sessionsStart: Text("Start sessions and send messages")
    case .botsBridge: Text("Bridge bot channels")
    case .networkCustom: Text("Connect to custom servers")
    case .kettuConnector: Text("Use Tutti connector")
    case .network: Text("Network")
    case .other: Text(verbatim: raw)
    }
  }

  @MainActor var detail: Text {
    switch kind {
    case .sessionsSummary:
      Text("See each session's title, project, agent, state and what it is doing, but not what was said in it.")
    case .tools:
      Text("Add tools to Tutti's tool service. An agent asks you before it calls one, as it does for any tool.")
    case .promptAttach: Text("Add text to a message before it is sent. What it adds shows on the message.")
    case .requestsCheck:
      Text("Look at an agent's permission request first and deny it or leave it to you. It can never allow one.")
    case .sessionsContent: Text("Read everything said in your sessions.")
    case .requestsAnswer:
      Text(
        "Pass on your answer to a permission request given somewhere else, such as a chat app. It can allow once or deny, never always allow."
      )
    case .sessionsStart: Text("Start sessions and send messages to them, with agents that work in Auto mode at most.")
    case .botsBridge:
      Text("Deliver messages from external chat apps to your Tutti Bots and relay replies back.")
    case .networkCustom:
      Text("Connect over https to server addresses you configure in this plugin's settings.")
    case .kettuConnector:
      Text("Connect this plugin's bridge service with your Tutti account.")
    case .network:
      subdomains
        ? Text("Connect to any subdomain of \(domain ?? "") over https.")
        : Text("Connect to \(domain ?? "") over https.")
    case .other: Text("This version of Tutti does not know this permission.")
    }
  }

  var icon: ImageResource {
    if kind == .network || kind == .networkCustom { return .globe }
    return risk == .high ? .shield : .info
  }
}

/// A permission as the consent lists it; a high one in red with its tag.
struct PluginPermissionLine: View {
  let permission: PluginPermission

  var body: some View {
    PluginLine(
      icon: permission.icon, title: permission.title, note: permission.detail, high: permission.risk == .high)
  }
}

// MARK: What a package holds

/// One row of "In this plugin": what an item is, and a sentence about it.
struct PluginItemRow: Hashable, Identifiable {
  var kind: PluginTag.Kind
  var title: String
  var line: String?
  /// For an MCP server: where it connects, or what it runs.
  var runs: Runs?

  enum Runs: Hashable {
    case url(String)
    case command(String)
  }

  var id: String { "\(kind.rawValue):\(title)" }

  /// The rows of a package's contents, in the order its page lists them.
  static func rows(of contents: PluginContents) -> [PluginItemRow] {
    var rows: [PluginItemRow] = []
    for skill in contents.skills {
      rows.append(PluginItemRow(kind: .skill, title: skill.name, line: skill.description.nonEmpty))
    }
    for server in contents.servers {
      rows.append(
        PluginItemRow(
          kind: .server, title: server.name, line: nil,
          runs: server.isRemote ? .url(server.place) : .command(server.runs)))
    }
    let groups: [(PluginTag.Kind, [PluginItem])] = [
      (.command, contents.commands), (.role, contents.roles), (.workflow, contents.workflows),
      (.theme, contents.themes), (.template, contents.templates),
    ]
    for (kind, items) in groups {
      for item in items {
        rows.append(
          PluginItemRow(
            kind: kind, title: kind == .command ? "/\(item.name)" : (item.title ?? item.name),
            line: item.description.nonEmpty))
      }
    }
    return rows
  }

  /// The rows of a listing not downloaded yet: names only, as its publisher check gave them.
  static func rows(adds: [MarketPublishEntry.Adds]?) -> [PluginItemRow] {
    let kinds: [(String, PluginTag.Kind)] = [
      ("skills", .skill), ("servers", .server), ("commands", .command), ("roles", .role),
      ("workflows", .workflow), ("themes", .theme), ("templates", .template),
    ]
    var rows: [PluginItemRow] = []
    for (label, kind) in kinds {
      for group in adds ?? [] where group.label == label {
        for name in group.items {
          rows.append(PluginItemRow(kind: kind, title: kind == .command ? "/\(name)" : name))
        }
      }
    }
    return rows
  }
}

extension String {
  fileprivate var nonEmpty: String? { isEmpty ? nil : self }
}

extension PluginTag.Kind {
  /// What an item of this kind is called on a plugin's page.
  @MainActor var itemName: Text {
    switch self {
    case .skill: Text("Skill")
    case .server: Text("MCP server")
    case .command: Text("Command")
    case .role: Text("Role")
    case .workflow: Text("Workflow")
    case .theme: Text("Theme")
    case .template: Text("Template")
    case .script: Text("Script")
    }
  }
}

/// "In this plugin": a row for each item the package holds.
struct PluginItemsSection: View {
  let rows: [PluginItemRow]

  var body: some View {
    if !rows.isEmpty {
      Section("In this plugin") {
        ForEach(rows) { row in
          PluginLine(icon: row.kind.icon, title: title(row), note: note(row), kind: row.kind.itemName)
        }
      }
    }
  }

  @MainActor private func title(_ row: PluginItemRow) -> Text {
    row.kind == .command
      ? Text(verbatim: row.title).font(Typography.mono(15, relativeTo: .body)).foregroundStyle(Palette.primaryInk)
      : Text(verbatim: row.title)
  }

  @MainActor private func note(_ row: PluginItemRow) -> Text? {
    switch row.runs {
    case .url(let host)?: Text("Connects to \(host)")
    case .command(let line)?: Text("Runs \(line)")
    case nil: row.line.map { Text(verbatim: $0) }
    }
  }
}

// MARK: Its tile

extension MarketTileArt {
  /// 已安装或待审插件的图标瓷砖：支持 data URL、远程图片 URL、已知品牌与优雅首字母/拼图兜底。
  static func kettuPlugin(name: String, title: String? = nil, icon: String?) -> MarketTileArt {
    if let image = PluginIcon.image(from: icon) { return .logo(image) }
    let hue = MarketHue.of(name)
    let letter = MarketTileArt.monogram(from: title ?? name)
    if let icon, MarketRemoteIconStore.isRemoteURL(icon) {
      return .remote(url: icon, fallbackIcon: .puzzle, hue: hue, monogram: letter)
    }
    if let mark = BrandMark.named(name) { return .mark(mark) }
    return .tinted(.puzzle, hue)
  }
}

/// 市场云端图标异步加载与内存缓存中心（支持去重并发下载、容量受限与安全位图校验）。
@MainActor
final class MarketRemoteIconStore {
  static let shared = MarketRemoteIconStore()

  private let cache: NSCache<NSString, UIImage> = {
    let cache = NSCache<NSString, UIImage>()
    cache.countLimit = 128
    cache.totalCostLimit = 16 * 1024 * 1024
    return cache
  }()
  private var inFlight: [String: Task<UIImage?, Never>] = [:]
  private var failed: Set<String> = []
  private let session: URLSession = {
    let config = URLSessionConfiguration.default
    config.requestCachePolicy = .returnCacheDataElseLoad
    config.timeoutIntervalForRequest = 10
    config.timeoutIntervalForResource = 15
    config.urlCache = URLCache(memoryCapacity: 8 * 1024 * 1024, diskCapacity: 32 * 1024 * 1024)
    return URLSession(configuration: config)
  }()

  private init() {}

  /// 判断地址是否为合法的远程图标 URL（仅允许 http/https，并排除 .svg 文本矢量）。
  nonisolated static func isRemoteURL(_ raw: String) -> Bool {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
      scheme == "https" || scheme == "http", url.host != nil
    else { return false }
    return !url.pathExtension.lowercased().hasPrefix("svg")
  }

  /// 同步读取内存缓存中的已解码位图，命中后可直接无闪烁绘制。
  func cached(for urlString: String) -> UIImage? {
    cache.object(forKey: urlString as NSString)
  }

  /// 异步拉取并解码远程图标；同一地址的并发请求自动合并，失败地址记录防抖。
  func load(_ urlString: String) async -> UIImage? {
    let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
    if let hit = cache.object(forKey: trimmed as NSString) { return hit }
    if failed.contains(trimmed) { return nil }
    guard Self.isRemoteURL(trimmed), let url = URL(string: trimmed) else { return nil }

    if let running = inFlight[trimmed] {
      return await running.value
    }

    let urlSession = session
    let task = Task<UIImage?, Never> {
      var request = URLRequest(url: url)
      request.setValue("image/png,image/webp,image/jpeg,image/*;q=0.8", forHTTPHeaderField: "Accept")
      guard let (data, response) = try? await urlSession.data(for: request) else { return nil }
      if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) { return nil }
      if let mime = response.mimeType?.lowercased(), mime.contains("svg") || mime.hasPrefix("text/") { return nil }
      guard !data.isEmpty, data.count <= 2 * 1024 * 1024 else { return nil }
      return UIImage(data: data)
    }
    inFlight[trimmed] = task
    let image = await task.value
    inFlight[trimmed] = nil

    if let image {
      let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
      cache.setObject(image, forKey: trimmed as NSString, cost: max(1, cost))
    } else {
      failed.insert(trimmed)
    }
    return image
  }
}

enum PluginIcon {
  /// 缓存已解码的插件位图图标，避免列表滚动或视图重算时重复执行 Base64 与图片解码。
  private static let cache: NSCache<NSString, UIImage> = {
    let cache = NSCache<NSString, UIImage>()
    cache.countLimit = 48
    cache.totalCostLimit = 8 * 1024 * 1024
    return cache
  }()

  /// A package's icon from its data URL; nil for none or for one UIKit cannot draw, such as SVG.
  static func image(from dataURL: String?) -> UIImage? {
    guard let dataURL, dataURL.hasPrefix("data:image/"), !dataURL.hasPrefix("data:image/svg") else { return nil }
    let key = dataURL as NSString
    if let cached = cache.object(forKey: key) { return cached }
    guard let comma = dataURL.firstIndex(of: ","),
      let data = Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...])),
      let image = UIImage(data: data)
    else { return nil }
    let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
    cache.setObject(image, forKey: key, cost: max(1, cost))
    return image
  }
}
