import KettuKit
import SwiftUI
import UIKit

/// 外部触发来源的紧凑徽标（如 TG / FS / GH / RT），完全由插件元数据动态驱动。
struct BotSourceBadge: View {
  let kind: BotRequestSourceKind
  /// 插件提供的简标或标题（`source.channelShortLabel ?? source.channelTitle`）。
  var label: String? = nil
  var compact: Bool = false

  var body: some View {
    let text = resolvedText
    let style = resolvedStyle(for: text)
    Text(text)
      .font(Typography.scaled(compact ? 10 : 10.5, .bold, relativeTo: .caption2))
      .foregroundStyle(style.ink)
      .padding(.horizontal, compact ? 5 : 5.5)
      .frame(minHeight: compact ? 18 : 20)
      .background(style.tint, in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
      .fixedSize()
  }

  private var resolvedText: String {
    if let label = label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
      return label
    }
    switch kind {
    case .channel: return String(localized: "Channel")
    case .routine: return String(localized: "RT")
    case .webhook: return String(localized: "Hook")
    case .handoff: return String(localized: "Handoff")
    case .mention: return String(localized: "Mention")
    case .main: return String(localized: "Chat")
    case .other(let value): return value.isEmpty ? String(localized: "Channel") : value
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

/// 极简灰底微点渠道标签（帧 01 / 02 / 03：`● TG`、`● FS`），克制低噪且语义清晰。
struct BotChannelMicroTag: View {
  let channel: BotChannelView

  var body: some View {
    let label = channel.badgeLabel(locale: WorkflowLocale.code)
    HStack(spacing: 3.5) {
      Circle()
        .fill(dotColor)
        .frame(width: 5, height: 5)
      Text(verbatim: label)
        .lineLimit(1)
    }
    .font(Typography.scaled(10, .semibold, relativeTo: .caption2))
    .foregroundStyle(Palette.ink2)
    .padding(.horizontal, 5.5)
    .frame(height: 18)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    .fixedSize()
  }

  private var dotColor: Color {
    if !channel.missingRequiredSettings.isEmpty { return Palette.warning }
    switch channel.state {
    case .connected: return Palette.online
    case .connecting, .reconnecting: return Palette.warning
    case .error: return Palette.dangerStrong
    case .off: return Palette.disabled
    }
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
    text
      .font(Typography.scaled(10, .semibold, relativeTo: .caption2))
      .foregroundStyle(Palette.ink2)
      .lineLimit(1)
      .padding(.horizontal, 5.5)
      .frame(height: 18)
      .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
      .fixedSize()
  }
}

/// 渠道插件图标块（34pt 列表行 / 40pt 抽屉头部），优先解码插件自带位图，否则回退为语义色简标。
struct BotPluginIconTile: View {
  let channel: BotChannelView
  var size: CGFloat = 34
  var cornerRadius: CGFloat = 9

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    let locale = WorkflowLocale.code
    Group {
      if let image = PluginIcon.image(from: channel.pluginIcon) {
        Image(uiImage: image)
          .resizable()
          .interpolation(.high)
          .scaledToFill()
      } else {
        let style = BotChannelTone.style(for: channel.channelKey)
        let label = String(channel.badgeLabel(locale: locale).prefix(2)).uppercased()
        ZStack {
          style.tint
          if label.isEmpty {
            Image(icon: .plug)
              .font(.system(size: size * 0.46, weight: .medium))
              .foregroundStyle(style.ink)
          } else {
            Text(verbatim: label)
              .font(.system(size: size * 0.36, weight: .bold, design: .rounded))
              .foregroundStyle(style.ink)
              .minimumScaleFactor(0.7)
              .lineLimit(1)
          }
        }
      }
    }
    .frame(width: size, height: size)
    .clipShape(shape)
    .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.5))
    .accessibilityHidden(true)
  }
}

/// 兼容旧调用的渠道胶囊组件。
struct BotChannelPill: View {
  let channel: BotChannelView
  var showDot: Bool = false
  var compact: Bool = false

  var body: some View {
    if compact {
      BotChannelMicroTag(channel: channel)
    } else {
      let label = channel.badgeLabel(locale: WorkflowLocale.code)
      let style =
        channel.state == .error
        ? (ink: Palette.danger, tint: Palette.dangerTint)
        : BotChannelTone.style(for: channel.channelKey)
      HStack(spacing: 4) {
        if showDot {
          Circle().fill(dotColor).frame(width: 6, height: 6)
        }
        Text(verbatim: label).lineLimit(1)
      }
      .font(Typography.scaled(11, .semibold, relativeTo: .caption2))
      .foregroundStyle(style.ink)
      .padding(.horizontal, 7)
      .padding(.vertical, 2.5)
      .background(style.tint, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
      .fixedSize()
    }
  }

  private var dotColor: Color {
    switch channel.state {
    case .connected: Palette.online
    case .connecting, .reconnecting: Palette.warning
    case .error: Palette.dangerStrong
    case .off: Palette.faint
    }
  }
}

/// 派发请求状态徽标。
struct BotRequestStatusPill: View {
  let status: BotRequestStatus

  var body: some View {
    Pill(label, tone: tone)
  }

  private var label: LocalizedStringKey {
    switch status {
    case .waitingUser: "Needs approval"
    case .approvalTimeout: "Timed out"
    case .running: "Running"
    case .received, .queued: "Queued"
    case .waitingHost: "Waiting host"
    case .delivered: "Done"
    case .failed: "Failed"
    case .cancelled: "Cancelled"
    case .expired: "Expired"
    case .other(let value): LocalizedStringKey(value)
    }
  }

  private var tone: Tone {
    switch status {
    case .waitingUser, .approvalTimeout: .fox
    case .running, .received, .queued: .blue
    case .waitingHost: .warn
    case .delivered: .ok
    case .failed: .bad
    case .cancelled, .expired, .other: .neutral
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
      Text(verbatim: displayHandle)
        .font(Typography.scaled(11, .semibold, relativeTo: .caption2))
        .foregroundStyle(Palette.ink2)
        .lineLimit(1)
        .truncationMode(.tail)
        .frame(maxWidth: compact ? 68 : nil, alignment: .leading)
      if !compact, let source = ref.sourceKind, source.isExternal {
        BotSourceBadge(kind: source, label: sourceLabel, compact: true)
      }
    }
    .padding(.horizontal, 5)
    .padding(.vertical, 1.5)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    .fixedSize()
  }

  private var displayHandle: String {
    if let handle = ref.botHandle, !handle.isEmpty { return "@\(handle)" }
    if let name = ref.botName, !name.isEmpty { return name }
    if let bot { return bot.handle.isEmpty ? bot.name : "@\(bot.handle)" }
    return String(localized: "Bot")
  }
}

// MARK: - 预设模板与起手建议

/// 首次引导空态与新建表单共享的 Bot 预设模板。
struct BotStarterTemplate: Identifiable, Hashable {
  let id: String
  let name: String
  let handle: String
  let description: String
  let avatar: BotAvatar
  let scope: PermissionScope
  let limits: BotLimits
  let roleMarkdown: String

  static let presets: [BotStarterTemplate] = [
    BotStarterTemplate(
      id: "dev-manager",
      name: String(localized: "Dev Manager"),
      handle: "dev",
      description: String(localized: "Dispatches features, bug fixes & release tasks"),
      avatar: .preset(preset: .architect, palette: .fox),
      scope: PermissionScope(level: .commands, web: true),
      limits: .standard,
      roleMarkdown: """
        # Dev Manager
        - Break incoming requests into focused project sessions and report concise progress.
        - Keep drafts, checklists, and summaries inside your Bot workspace.
        - Pause for user approval before destructive changes or releases.
        """
    ),
    BotStarterTemplate(
      id: "pr-reviewer",
      name: String(localized: "PR Reviewer"),
      handle: "reviewer",
      description: String(localized: "Reviews diffs for security, races & edge cases"),
      avatar: .preset(preset: .owl, palette: .indigo),
      scope: PermissionScope(level: .read, web: false),
      limits: .standard,
      roleMarkdown: """
        # PR Reviewer
        - Inspect pull requests strictly in read-only mode.
        - Prioritize correctness, concurrency hazards, security risks, and missing tests.
        - Return crisp, actionable review notes with exact file paths.
        """
    ),
    BotStarterTemplate(
      id: "ci-oncall",
      name: String(localized: "CI On-Call"),
      handle: "oncall",
      description: String(localized: "Monitors failed builds & prepares minimal fixes"),
      avatar: .preset(preset: .sentinel, palette: .amber),
      scope: PermissionScope(level: .edit, web: true),
      limits: .standard,
      roleMarkdown: """
        # CI On-Call
        - Triage failing builds and flaky tests across managed repositories.
        - Isolate root causes and propose minimal, verified fixes without unrelated refactors.
        """
    ),
  ]
}

// MARK: - 通用显示辅助方法

/// 统一格式化 Bot 状态副标题、受管项目、权限上限、文件大小与渠道标签。
enum BotDisplay {
  /// 返回当前 Bot 已启用的渠道插件列表。
  static func activeChannels(for bot: BotView, allChannels: [BotChannelView]) -> [BotChannelView] {
    allChannels.filter { bot.binding(for: $0.channelKey)?.enabled == true }
  }

  /// 生成联系人行第 2 行的最新状态摘要（优先待审批 > 运行中 > 等主机 > 最新完成 > 暂停 > 描述）。
  static func contactSubtitle(for bot: BotView, requests: [BotRequest]) -> (
    prefix: String?, text: String, attention: Bool
  ) {
    let sorted = requests.filter { $0.archivedAt == nil }.sorted { $0.updatedAt > $1.updatedAt }
    if let waiting = sorted.first(where: { $0.status == .waitingUser }) {
      let detail = waiting.projectName.isEmpty ? waiting.title : "\(waiting.projectName) · \(waiting.title)"
      return (String(localized: "Needs approval"), detail, true)
    }
    if let running = sorted.first(where: { $0.status.isWorking }) {
      let detail = running.projectName.isEmpty ? running.title : "\(running.projectName) · \(running.title)"
      return (String(localized: "Working"), detail, false)
    }
    if let pending = sorted.first(where: { $0.status == .waitingHost }) {
      return (
        String(localized: "Waiting host"),
        pending.targetHostName.isEmpty ? pending.title : "\(pending.targetHostName) · \(pending.title)",
        false
      )
    }
    if let latest = sorted.first {
      if let summary = latest.summary, !summary.isEmpty {
        return (nil, summary, false)
      }
      if latest.status == .failed, let error = latest.error, !error.isEmpty {
        return (String(localized: "Failed"), error, true)
      }
      if !latest.title.isEmpty {
        return (nil, latest.title, false)
      }
    }
    if bot.paused {
      return (nil, String(localized: "Paused"), false)
    }
    if !bot.description.isEmpty {
      return (nil, bot.description, false)
    }
    if !bot.handle.isEmpty {
      return (nil, "@\(bot.handle)", false)
    }
    return (nil, String(localized: "Ready"), false)
  }

  /// Builds line 3's managed projects summary (e.g. `MacBook Pro` with `habit-tracker, habits-ios` or `Any project`).
  @MainActor
  static func managedProjectsSummary(for bot: BotView, host: HostModel) -> (
    hostName: String, projectsText: String, isAny: Bool
  ) {
    let hostName = host.displayName
    guard !bot.targets.isEmpty else {
      return (hostName, String(localized: "Any project"), true)
    }
    var seen: Set<String> = []
    var names: [String] = []
    for target in bot.targets {
      let name = targetDisplayName(target)
      guard !name.isEmpty, seen.insert(name).inserted else { continue }
      names.append(name)
    }
    if names.isEmpty {
      return (hostName, String(localized: "Any project"), true)
    }
    let limit = 3
    if names.count > limit {
      let head = names.prefix(limit).joined(separator: ", ")
      return (hostName, "\(head) +\(names.count - limit)", false)
    }
    return (hostName, names.joined(separator: ", "), false)
  }

  /// 单个 `BotTargetRef` 的友好项目名称。
  static func targetDisplayName(_ target: BotTargetRef) -> String {
    if let name = target.projectName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
      return name
    }
    let last = SessionLocationInfo.lastPathComponent(target.projectPath)
    return last.isEmpty ? target.projectPath : last
  }

  /// 通用中英友好计数格式化（避免 `String(localized:)` 不解析 `inflect` 语法导致字面量漏出）。
  static func pluralized(_ count: Int, singular: String, plural: String) -> String {
    count == 1 ? "1 \(singular)" : "\(count) \(plural)"
  }

  /// Compact workspace label shown in the Bot chat composer tray (`<Bot>'s workspace`).
  static func projectsChipText(for bot: BotView) -> String {
    String(localized: "\(bot.name)’s workspace")
  }

  /// Extracts the first readable sentence from `ROLE.md`, falling back to `bot.description`.
  static func roleFirstSentence(for bot: BotView) -> String {
    let lines = bot.roleMarkdown.components(separatedBy: .newlines)
    for raw in lines {
      let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmed.isEmpty { continue }
      // Skip bare markdown headings like `# Role` when a body line follows.
      if trimmed.hasPrefix("#") {
        let headingBody = trimmed.replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression)
          .trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = headingBody.lowercased()
        if lower == "role" || lower == "delivery" || lower == bot.name.lowercased() {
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
    return bot.description.trimmingCharacters(in: .whitespacesAndNewlines)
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
    let entry = host.agentOptions.first { $0.agentId == bot.agentId }
    let choices = entry?.config.first { $0.category == .model && !$0.isBoolean }?.choices ?? []
    return choices.first { $0.value == model }?.name ?? model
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

  /// Single-line Bot status phrase used in the A·V profile header and panel navigation subtitle.
  @MainActor
  static func statusSubtitle(
    for bot: BotView, host: HostModel, waitingCount: Int, activeCount: Int
  ) -> String {
    if !host.state.isConnected {
      return String(localized: "Offline · \(host.displayName)")
    }
    if bot.paused {
      return String(localized: "Paused · \(host.displayName)")
    }
    if waitingCount > 0 {
      return String(localized: "Waiting for you · \(host.displayName)")
    }
    if activeCount > 0 {
      return String(localized: "Working on \(activeCount) · \(host.displayName)")
    }
    return String(localized: "Idle · \(host.displayName)")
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

  /// 对话页顶栏副标题（帧 05 / 06 / 07）：有审批标橙、有运行报活、否则展示宿主机与受管项目数。
  @MainActor
  static func headerSubtitle(for bot: BotView, host: HostModel, waitingCount: Int) -> (text: String, attention: Bool) {
    if bot.paused {
      return (String(localized: "Paused · \(host.displayName)"), false)
    }
    if waitingCount > 0 {
      return (String(localized: "\(waitingCount) waiting for approval · \(host.displayName)"), true)
    }
    if bot.activeCount > 0 {
      return (String(localized: "\(bot.activeCount) active · \(host.displayName)"), false)
    }
    return ("\(host.displayName) · \(projectsChipText(for: bot))", false)
  }

  /// 保留旧调用兼容的顶栏状态文案。
  static func headerStatus(for bot: BotView, channels: [BotChannelView]) -> String {
    var parts: [String] = []
    if bot.paused {
      parts.append(String(localized: "Paused"))
    } else if bot.needsYouCount > 0 {
      parts.append(String(localized: "\(bot.needsYouCount) waiting"))
    } else if bot.activeCount > 0 {
      parts.append(String(localized: "\(bot.activeCount) running"))
    } else {
      parts.append(String(localized: "Idle"))
    }
    let locale = WorkflowLocale.code
    let connected = channels.filter { $0.state == .connected }.map { $0.badgeLabel(locale: locale) }
    if !connected.isEmpty {
      parts.append(String(localized: "\(connected.joined(separator: " / ")) connected"))
    }
    return parts.joined(separator: " · ")
  }

  /// 为首次对话空态生成 3 条结合当前 Bot 项目与渠道的起手建议。
  @MainActor
  static func starterSuggestions(for bot: BotView, host: HostModel, channels: [BotChannelView]) -> [(
    icon: ImageResource, text: String
  )] {
    let firstProject = bot.targets.first.map(targetDisplayName)
    let firstChannel = channels.first?.shownTitle(locale: WorkflowLocale.code)
    let first: String
    if let firstProject {
      first = String(localized: "Triage open issues and recent changes in \(firstProject)")
    } else {
      first = String(localized: "Summarize active work across \(host.displayName)")
    }
    let second: String
    if let firstProject {
      second = String(localized: "Run tests on \(firstProject) on \(host.displayName) & report")
    } else {
      second = String(localized: "Check build health across my projects on \(host.displayName)")
    }
    let third: String
    if let firstChannel {
      third = String(localized: "Summarize today's \(firstChannel) tasks")
    } else {
      third = String(localized: "Review what is pending and suggest next steps")
    }
    return [(.sparkles, first), (.bolt, second), (.plug, third)]
  }

  /// 回复策略值转本地化标签。
  static func replyModeLabel(_ mode: String) -> String {
    switch mode {
    case "review_first": String(localized: "Review before posting")
    case "auto": String(localized: "Post automatically")
    case "kettu_only": String(localized: "Keep in Tutti")
    case "summary": String(localized: "Summary only")
    case "full": String(localized: "Full reply")
    default: mode
    }
  }

  /// 渠道连接状态转本地化标签。
  static func channelStateLabel(_ state: BotChannelConnectionState) -> String {
    switch state {
    case .connected: String(localized: "Connected")
    case .connecting: String(localized: "Connecting…")
    case .reconnecting: String(localized: "Reconnecting…")
    case .error: String(localized: "Connection error")
    case .off: String(localized: "Off")
    }
  }

  /// Human-readable permission ceiling label used in compact rows and badges.
  static func permissionCeilingLabel(_ level: PermissionScope.Level) -> String {
    switch level {
    case .read: String(localized: "Read only")
    case .edit: String(localized: "Edit")
    case .commands: String(localized: "Edit & run")
    }
  }

  /// Full permission ceiling title shown in quick dispatch and guardrail cards.
  static func permissionCeilingTitle(_ level: PermissionScope.Level) -> String {
    switch level {
    case .read: String(localized: "Read only")
    case .edit: String(localized: "Edit project files")
    case .commands: String(localized: "Edit & run commands")
    }
  }

  /// Concise boundary description for a Bot's permission ceiling level.
  static func permissionCeilingDetail(_ level: PermissionScope.Level) -> String {
    switch level {
    case .read:
      String(localized: "Inspect code, diffs, and logs without modifying project files.")
    case .edit:
      String(localized: "Modify files inside authorized projects; shell commands stay disabled.")
    case .commands:
      String(localized: "Edit files and run builds or tests; sensitive actions still ask for approval.")
    }
  }

  /// 3-segment permission ceiling label for editor controls.
  static func permissionSegmentLabel(_ level: PermissionScope.Level) -> String {
    switch level {
    case .read: String(localized: "Read")
    case .edit: String(localized: "Edit")
    case .commands: String(localized: "Edit & run")
    }
  }

  /// 格式化工作域文件字节大小（如 `4.2 KB`）。
  static func formatBytes(_ bytes: Int64) -> String {
    let formatter = ByteCountFormatter()
    formatter.countStyle = .file
    formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB]
    return formatter.string(fromByteCount: max(0, bytes))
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
