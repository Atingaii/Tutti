import KettuKit
import SwiftUI
import UIKit

/// Caps a badge's width to `maxWidth` without stretching shorter labels up to the cap,
/// while still shrinking cleanly when the parent proposes less than `maxWidth`.
private struct BotBadgeMaxWidthLayout: Layout {
  let maxWidth: CGFloat

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    guard let child = subviews.first else { return .zero }
    let cap = GeometrySafety.nonNegativeFinite(maxWidth)
    let cappedWidth = GeometrySafety.cappedDimension(proposal.width, max: cap)
    let size = child.sizeThatFits(
      ProposedViewSize(width: cappedWidth, height: GeometrySafety.proposalWidth(proposal.height))
    )
    return CGSize(
      width: GeometrySafety.clamped(size.width, min: 0, max: cap),
      height: GeometrySafety.nonNegativeFinite(size.height)
    )
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    guard let child = subviews.first else { return }
    child.place(
      at: CGPoint(x: bounds.midX, y: bounds.midY),
      anchor: .center,
      proposal: ProposedViewSize(
        width: GeometrySafety.nonNegativeFinite(bounds.width),
        height: GeometrySafety.nonNegativeFinite(bounds.height)
      )
    )
  }
}

/// 外部触发来源的紧凑徽标（如 TG / FS / GH / RT），完全由插件元数据动态驱动。
struct BotSourceBadge: View {
  let kind: BotRequestSourceKind
  /// 插件提供的简标或标题（`source.channelShortLabel ?? source.channelTitle`）。
  var label: String? = nil
  var compact: Bool = false
  var maxWidth: CGFloat? = nil

  var body: some View {
    let text = resolvedText
    let style = resolvedStyle(for: text)
    BotBadgeMaxWidthLayout(maxWidth: maxWidth ?? (compact ? 160 : 200)) {
      Text(verbatim: text)
        .font(Typography.scaled(compact ? 10 : 10.5, .bold, relativeTo: .caption2))
        .foregroundStyle(style.ink)
        .lineLimit(1)
        .truncationMode(.tail)
        .padding(.horizontal, compact ? 5 : 5.5)
        .frame(minHeight: compact ? 18 : 20)
        .background(style.tint, in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private var resolvedText: String {
    if let normalized = BotNoticeDisplay.singleLineText(label) {
      return normalized
    }
    switch kind {
    case .channel: return String(localized: "Channel")
    case .routine: return String(localized: "RT")
    case .webhook: return String(localized: "Hook")
    case .handoff: return String(localized: "Handoff")
    case .mention: return String(localized: "Mention")
    case .main: return String(localized: "Chat")
    case .other(let value):
      return BotNoticeDisplay.singleLineText(value) ?? String(localized: "Channel")
    }
  }

  private func resolvedStyle(for text: String) -> (ink: Color, tint: Color) {
    switch kind {
    case .routine, .webhook:
      return (Palette.warning, Palette.warningTint)
    case .channel, .other:
      return BotChannelTone.style(for: text)
    case .handoff, .mention, .main:
      return (Palette.info, Palette.infoTint)
    }
  }
}

/// 基于渠道标识生成稳定的语义色板，不硬编码任何第三方平台名称。
enum BotChannelTone {
  private static let styles: [(ink: Color, tint: Color)] = [
    (Color(light: 0x4338CA, dark: 0xA5B4FC), Color(light: 0xEEF2FF, dark: 0x1E2247)),
    (Color(light: 0x0369A1, dark: 0x7DD3FC), Color(light: 0xE0F2FE, dark: 0x163142)),
    (Color(light: 0x0F766E, dark: 0x5EEAD4), Color(light: 0xCCFBF1, dark: 0x133534)),
    (Color(light: 0x9A3412, dark: 0xFDBA74), Color(light: 0xFFEDD5, dark: 0x3A2416)),
    (Color(light: 0x6D28D9, dark: 0xC4B5FD), Color(light: 0xEDE9FE, dark: 0x2B2046)),
    (Color(light: 0x15803D, dark: 0x86EFAC), Color(light: 0xDCFCE7, dark: 0x153421)),
  ]

  static func style(for key: String) -> (ink: Color, tint: Color) {
    let normalized = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !normalized.isEmpty else { return (Palette.info, Palette.infoTint) }
    var hash: UInt64 = 5381
    for byte in normalized.utf8 {
      hash = ((hash &<< 5) &+ hash) &+ UInt64(byte)
    }
    return styles[Int(hash % UInt64(styles.count))]
  }
}

/// 轻巧中性小标签（如 `Default`、`Home`、`Edit & run`、`2 active`）。
struct BotMiniTag: View {
  let text: Text

  init(_ key: LocalizedStringKey) {
    self.text = Text(key)
  }

  init(verbatim string: String) {
    self.text = Text(verbatim: string)
  }

  var body: some View {
    BotBadgeMaxWidthLayout(maxWidth: 180) {
      text
        .font(Typography.scaled(10, .semibold, relativeTo: .caption2))
        .foregroundStyle(Palette.ink2)
        .lineLimit(1)
        .truncationMode(.tail)
        .padding(.horizontal, 5.5)
        .frame(height: 18)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}

/// A channel's picture: the plugin's own, else the mark of the place it reaches.
struct BotPluginIconTile: View {
  let channel: BotChannelView
  var size: CGFloat = 34
  var cornerRadius: CGFloat = 9

  var body: some View {
    if BotChannelBrand(key: channel.channelKey) == nil, let image = PluginIcon.image(from: channel.pluginIcon) {
      let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
      Image(uiImage: image)
        .resizable()
        .interpolation(.high)
        .scaledToFill()
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.5))
        .accessibilityHidden(true)
    } else {
      BotChannelMark(key: channel.channelKey, size: size)
    }
  }
}

/// Compact Bot origin badge shown on project `bot_work` rows, archived rows, and NeedsYouCard.
struct BotOriginBadge: View {
  let ref: BotSessionRef
  var bot: BotView? = nil
  var botHost: HostModel? = nil
  var sourceLabel: String? = nil
  var compact: Bool = false

  var body: some View {
    BotBadgeMaxWidthLayout(maxWidth: compact ? 110 : 180) {
      HStack(spacing: compact ? 3 : 4) {
        if let bot {
          BotAvatarView(
            avatar: bot.avatar,
            size: compact ? 14 : 15,
            host: botHost,
            botId: bot.id,
            fallbackName: bot.name,
            showStatusDot: false
          )
        } else {
          Image(icon: .bot)
            .font(Typography.icon(11))
            .foregroundStyle(Palette.ink3)
        }
        BotBadgeMaxWidthLayout(maxWidth: compact ? 68 : 100) {
          Text(verbatim: displayHandle)
            .font(Typography.scaled(11, .semibold, relativeTo: .caption2))
            .foregroundStyle(Palette.ink2)
            .lineLimit(1)
            .truncationMode(.tail)
        }
        if !compact, let source = ref.sourceKind, source.isExternal {
          BotSourceBadge(kind: source, label: sourceLabel, compact: true, maxWidth: 64)
        }
      }
      .padding(.horizontal, 5)
      .padding(.vertical, 1.5)
      .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
      .fixedSize(horizontal: false, vertical: true)
    }
  }

  private var displayHandle: String {
    if let handle = ref.botHandle, !handle.isEmpty { return "@\(handle)" }
    if let name = ref.botName, !name.isEmpty { return name }
    if let bot { return bot.handle.isEmpty ? bot.name : "@\(bot.handle)" }
    return String(localized: "Bot")
  }
}

// MARK: - 预设模板与起手建议

// MARK: - 通用显示辅助方法

/// 统一格式化 Bot 状态副标题、受管项目、权限上限、文件大小与渠道标签。
enum BotDisplay {
  /// 返回当前 Bot 已启用的渠道插件列表。
  static func activeChannels(for bot: BotView, allChannels: [BotChannelView]) -> [BotChannelView] {
    allChannels.filter { bot.binding(for: $0.channelKey)?.enabled == true }
  }

  /// Compact workspace label shown in the Bot chat composer tray (`<Bot>'s workspace`).
  static func projectsChipText(for bot: BotView) -> String {
    String(localized: "\(bot.name)’s workspace")
  }

  /// Extracts the first readable sentence from `ROLE.md`, falling back to `bot.description`.
  static func roleFirstSentence(for bot: BotView) -> String {
    roleFirstSentence(bot.roleMarkdown, name: bot.name)
      ?? bot.description.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// The first sentence of a role, past its headings; nil when it has none.
  static func roleFirstSentence(_ role: String, name: String) -> String? {
    let lines = role.components(separatedBy: .newlines)
    for raw in lines {
      let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmed.isEmpty { continue }
      // Skip bare markdown headings like `# Role` when a body line follows.
      if trimmed.hasPrefix("#") {
        let headingBody = trimmed.replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression)
          .trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = headingBody.lowercased()
        if lower == "role" || lower == "delivery" || lower == name.lowercased() {
          continue
        }
        if !headingBody.isEmpty { return firstSentence(of: headingBody) }
        continue
      }
      let cleaned =
        trimmed
        .replacingOccurrences(of: #"^[-*+]\s+"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: "**", with: "")
        .replacingOccurrences(of: "`", with: "")
        .trimmingCharacters(in: .whitespacesAndNewlines)
      if !cleaned.isEmpty {
        return firstSentence(of: cleaned)
      }
    }
    return nil
  }

  private static func firstSentence(of text: String) -> String {
    if let range = text.range(of: #"[.!?。！？](?:\s|$)"#, options: .regularExpression) {
      let sentence = String(text[..<range.upperBound]).trimmingCharacters(in: .whitespacesAndNewlines)
      if !sentence.isEmpty { return sentence }
    }
    return text
  }

  /// Human-readable model name for a Bot (falls back to agent name when default).
  @MainActor
  static func modelDisplayName(for bot: BotView, on host: HostModel) -> String {
    guard let model = bot.model, !model.isEmpty else {
      return host.agentName(bot.agentId)
    }
    return host.modelTitle(model, agentId: bot.agentId).words
  }

  /// Human-readable reasoning effort label for a Bot (`nil` when model default).
  @MainActor
  static func effortDisplayName(for bot: BotView, on host: HostModel) -> String? {
    guard let effort = bot.effort, !effort.isEmpty else { return nil }
    let entry = host.agentOptions.first { $0.agentId == bot.agentId }
    let modelOpt = entry?.config.first { $0.category == .model && !$0.isBoolean }
    let selectedModel = (bot.model?.isEmpty == false ? bot.model : nil) ?? modelOpt?.stringValue
    if let stop = entry?.effortOption(for: selectedModel)?.effortStops.first(where: { $0.value == effort }) {
      return stop.name
    }
    return effort.prefix(1).uppercased() + effort.dropFirst()
  }

  /// Combines `host.botTargets` with locally cached `app.hosts` so local and paired remote hosts
  /// stay inspectable even before `bots.listTargets` finishes or on older host builds.
  @MainActor
  static func allDiscoveredTargets(for host: HostModel, app: AppModel) -> [BotHostTarget] {
    var result: [BotHostTarget] = []
    var seen: Set<String> = []

    for target in host.botTargets {
      let normalizedId: String? =
        (target.isSelf || target.hostId == nil || target.hostId == host.id) ? nil : target.hostId
      let key = normalizedId ?? "__self__"
      guard seen.insert(key).inserted else { continue }
      var projects = target.projects
      if projects.isEmpty, normalizedId == nil {
        projects = host.projects.filter { !$0.missing }.map { BotHostProject(path: $0.path, name: $0.name) }
      } else if projects.isEmpty, let remoteId = normalizedId, let peer = app.host(remoteId) {
        projects = peer.projects.filter { !$0.missing }.map { BotHostProject(path: $0.path, name: $0.name) }
      }
      var agents = target.agents
      if agents.isEmpty, normalizedId == nil {
        agents = host.agents.menuAgents.map { BotHostAgent(id: $0.id, name: $0.name, ready: true, mcp: true) }
      }
      result.append(
        BotHostTarget(
          hostId: normalizedId,
          name: target.name.isEmpty
            ? (normalizedId == nil ? host.displayName : (app.host(normalizedId!)?.displayName ?? normalizedId!))
            : target.name,
          platform: target.platform,
          online: target.online,
          isSelf: normalizedId == nil,
          projects: projects,
          agents: agents,
          load: target.load
        )
      )
    }

    if !seen.contains("__self__") {
      seen.insert("__self__")
      result.insert(
        BotHostTarget(
          hostId: nil,
          name: host.displayName,
          platform: host.info.system ?? "darwin",
          online: host.state.isConnected,
          isSelf: true,
          projects: host.projects.filter { !$0.missing }.map { BotHostProject(path: $0.path, name: $0.name) },
          agents: host.agents.menuAgents.map { BotHostAgent(id: $0.id, name: $0.name, ready: true, mcp: true) }
        ),
        at: 0
      )
    }

    for peer in app.hosts where peer.id != host.id {
      guard seen.insert(peer.id).inserted else { continue }
      let peerProjects = peer.projects.filter { !$0.missing }.map { BotHostProject(path: $0.path, name: $0.name) }
      let peerAgents = peer.agents.menuAgents.map { BotHostAgent(id: $0.id, name: $0.name, ready: true, mcp: true) }
      result.append(
        BotHostTarget(
          hostId: peer.id,
          name: peer.displayName,
          platform: peer.info.system ?? "linux",
          online: peer.state.isConnected,
          isSelf: false,
          projects: peerProjects,
          agents: peerAgents
        )
      )
    }

    return result
  }

  /// Human-readable permission ceiling label used in compact rows and badges.
  static func permissionCeilingLabel(_ level: PermissionScope.Level) -> String {
    switch level {
    case .read: String(localized: "Read only")
    case .edit: String(localized: "Edit")
    case .commands: String(localized: "Edit & run")
    }
  }

  /// 将显示名称规整为合法的小写 `@handle`（对齐 host 端 `slugifyBotHandle`）。
  static func slugifyHandle(_ input: String) -> String {
    let lower = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    var result = ""
    var previousDash = false
    for scalar in lower.unicodeScalars {
      if (scalar >= "a" && scalar <= "z") || (scalar >= "0" && scalar <= "9") || scalar == "_" {
        result.unicodeScalars.append(scalar)
        previousDash = false
      } else if !previousDash && !result.isEmpty {
        result.append("-")
        previousDash = true
      }
      if result.count >= 32 { break }
    }
    while result.hasSuffix("-") { result.removeLast() }
    while result.hasPrefix("-") || result.hasPrefix("_") { result.removeFirst() }
    return result.isEmpty ? "bot" : result
  }

  /// 校验 handle 字符输入（仅允许小写字母、数字、`-` 与 `_`，最多 32 字符）。
  static func sanitizeHandleInput(_ input: String) -> String {
    let stripped = input.hasPrefix("@") ? String(input.dropFirst()) : input
    var out = ""
    for ch in stripped.lowercased() {
      if ch.isASCII && (ch.isLetter || ch.isNumber || ch == "-" || ch == "_") {
        out.append(ch)
      }
      if out.count >= 32 { break }
    }
    return out
  }

  /// 路径前缀缩写（`/Users/foo/...` → `~/...`）。
  static func compactPath(_ path: String) -> String {
    if path.hasPrefix("/Users/") {
      let parts = path.split(separator: "/", maxSplits: 2, omittingEmptySubsequences: true)
      if parts.count == 3 {
        return "~/\(parts[2])"
      }
    }
    return path
  }
}
