import KettuKit
import SwiftUI

// Bot v2 路由标识符、面板/设置标签枚举，以及全模块复用的权限级别/状态中英文化文案与色板辅助。

/// 指向某台宿主机上某只 Bot 的任意一条对话（主对话、并行对话或渠道对话）。
struct BotChatRoute: Hashable, Codable {
  var hostId: String
  var botId: String
  /// 对话 ID（主对话通常为 `"main"`，并行/渠道对话为其 `BotChat.id`）。
  var chatId: String
  /// 若从只读工作会话点击「Tell <Bot>」跳转，携带预填引用文本。
  var draftQuote: String? = nil
}

/// 指向某只 Bot 的三段式工作面板（Tasks / Memory / Space）。
struct BotPanelRoute: Hashable, Codable {
  enum Tab: String, Hashable, Codable, CaseIterable, Identifiable {
    case tasks
    case memory
    case space

    var id: String { rawValue }

    var title: LocalizedStringKey {
      switch self {
      case .tasks: "Tasks"
      case .memory: "Memory"
      case .space: "Files"
      }
    }

    var icon: ImageResource {
      switch self {
      case .tasks: .taskDaily
      case .memory: .brain
      case .space: .folder
      }
    }
  }

  var hostId: String
  var botId: String
  var tab: Tab = .tasks
}

/// Destination pushed inside a Bot sidebar or sheet NavigationStack.
enum BotSidebarRoute: Hashable {
  case task(String)
  case doneIssues
  case workRecord
  case memoryEntry(String)
  case spaceFile(BotWorkspaceEntry)
}

/// 指向某只 Bot 的 4 栏配置中心（与桌面端 Bot v3 同源：大脑 / 授权 / 入口 / 系统）。
struct BotSettingsRoute: Hashable, Codable {
  enum Tab: String, Hashable, Codable, CaseIterable, Identifiable {
    case brain
    case access
    case triggers
    case system

    var id: String { rawValue }

    /// 兼容历史 5 标签持久化值，避免升级后旧导航路由解码失败。
    init(from decoder: any Decoder) throws {
      let raw = try decoder.singleValueContainer().decode(String.self)
      switch raw {
      case "brain", "role": self = .brain
      case "access", "resources": self = .access
      case "triggers", "collab", "entries": self = .triggers
      case "system", "advanced": self = .system
      default: self = .brain
      }
    }

    var title: LocalizedStringKey {
      switch self {
      case .brain: "Brain"
      case .access: "Access"
      case .triggers: "Triggers"
      case .system: "System"
      }
    }

    var icon: ImageResource {
      switch self {
      case .brain: .brain
      case .access: .shieldCheck
      case .triggers: .plug
      case .system: .sliders
      }
    }
  }

  var hostId: String
  var botId: String
  var tab: Tab = .brain
}

/// 指向推入式整页新建 Bot，支持从 `bot_change` 提议卡预填。
struct NewBotRoute: Hashable, Codable {
  struct Prefill: Hashable, Codable {
    var name: String
    var handle: String
    var description: String
    var avatar: BotAvatar
    var agentId: String
    var model: String?
    var effort: String?
    var grants: [BotGrant]
    var roleMarkdown: String
    var limits: BotLimits
    /// 若来自会话内提议卡片「Edit first」，创建成功后一并回填该卡片。
    var sourceSessionId: String?
    var sourceEntryId: String?
  }

  var hostId: String?
  var prefill: Prefill? = nil
}

// MARK: - Bot v2 共享文案与色彩语义

enum BotV2Labels {
  static func grantLevelTitle(_ level: BotGrantLevel) -> String {
    switch level {
    case .read: String(localized: "Read-only")
    case .write: String(localized: "Read & write")
    case .commands: String(localized: "Read, write & commands")
    case .full: String(localized: "Full access")
    }
  }

  static func grantLevelShort(_ level: BotGrantLevel) -> String {
    switch level {
    case .read: String(localized: "Read")
    case .write: String(localized: "Write")
    case .commands: String(localized: "Commands")
    case .full: String(localized: "Full access")
    }
  }

  static func grantLevelDescription(_ level: BotGrantLevel) -> String {
    switch level {
    case .read: String(localized: "Inspect files and git history without modifying anything.")
    case .write: String(localized: "Read and edit files without running shell commands.")
    case .commands: String(localized: "Edit files and run commands inside granted folders.")
    case .full: String(localized: "Run without routine permission prompts. Use with care.")
    }
  }

  static func sshLevelTitle(_ level: BotSshGrantLevel) -> String {
    switch level {
    case .read: String(localized: "Read-only")
    case .exec: String(localized: "Run commands")
    }
  }

  static func grantLevelColor(_ level: BotGrantLevel) -> (ink: Color, tint: Color) {
    switch level {
    case .read: (Palette.ink2, Palette.subtle)
    case .write: (Palette.info, Palette.infoTint)
    case .commands: (Palette.primaryInk, Palette.primaryBg)
    case .full: (Palette.att, Palette.attTint)
    }
  }

  static func sshLevelColor(_ level: BotSshGrantLevel) -> (ink: Color, tint: Color) {
    switch level {
    case .read: (Palette.ink2, Palette.subtle)
    case .exec: (Palette.att, Palette.attTint)
    }
  }

  static func deliveryStepTitle(_ step: BotDeliveryStep) -> String {
    switch step.kind {
    case .push:
      String(localized: "Push branch")
    case .pr:
      if let pr = step.pr {
        String(localized: "PR #\(pr)")
      } else {
        String(localized: "Open PR")
      }
    case .ci:
      if let passed = step.passed, let total = step.total {
        String(localized: "CI \(passed)/\(total)")
      } else {
        String(localized: "CI checks")
      }
    case .merge:
      if let into = step.into, !into.isEmpty {
        String(localized: "Merge → \(into)")
      } else {
        String(localized: "Merge")
      }
    case .cleanup:
      String(localized: "Clean up")
    }
  }

  static func requestStatusLabel(_ status: BotRequestStatus) -> (text: String, ink: Color, tint: Color) {
    switch status {
    case .waitingUser:
      (String(localized: "Needs you"), Palette.att, Palette.attTint)
    case .approvalTimeout:
      (String(localized: "Timed out"), Palette.att, Palette.attTint)
    case .running:
      (String(localized: "Running"), Palette.online, Palette.successTint)
    case .queued, .received:
      (String(localized: "Queued"), Palette.info, Palette.infoTint)
    case .waitingHost:
      (String(localized: "Offline"), Palette.warning, Palette.warningTint)
    case .delivered:
      (String(localized: "Done"), Palette.ink2, Palette.subtle)
    case .failed:
      (String(localized: "Failed"), Palette.danger, Palette.dangerTint)
    case .cancelled:
      (String(localized: "Cancelled"), Palette.ink3, Palette.subtle)
    case .expired:
      (String(localized: "Expired"), Palette.ink3, Palette.subtle)
    case .other(let raw):
      (raw, Palette.ink2, Palette.subtle)
    }
  }

  static func relativeTime(_ ms: Double?) -> String {
    guard let ms, ms > 0 else { return "" }
    let date = Date(timeIntervalSince1970: ms / 1000)
    return date.formatted(.relative(presentation: .named))
  }

  /// Compact timestamp for task rows: clock time today, "Yesterday", or short date.
  static func shortRowTime(_ ms: Double, now: Date = Date(), calendar: Calendar = .current) -> String {
    guard ms > 0 else { return "" }
    let date = Date(timeIntervalSince1970: ms / 1000)
    if calendar.isDate(date, inSameDayAs: now) {
      return date.formatted(date: .omitted, time: .shortened)
    }
    if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
      calendar.isDate(date, inSameDayAs: yesterday)
    {
      return String(localized: "Yesterday")
    }
    return date.formatted(.dateTime.month(.abbreviated).day())
  }

  /// Localized section header for a grouped day in the Last 7 days list.
  static func doneDayTitle(_ dayStartMs: Double, now: Date = Date(), calendar: Calendar = .current) -> String {
    let date = Date(timeIntervalSince1970: dayStartMs / 1000)
    if calendar.isDate(date, inSameDayAs: now) {
      return String(localized: "Today")
    }
    if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
      calendar.isDate(date, inSameDayAs: yesterday)
    {
      return String(localized: "Yesterday")
    }
    return date.formatted(.dateTime.month(.abbreviated).day())
  }

  /// Short localized label for one not-done failure reason bucket.
  static func notDoneCategoryTitle(_ category: BotNotDoneCategory) -> String {
    switch category {
    case .usageLimit: String(localized: "Usage limit")
    case .worktree: String(localized: "Worktree")
    case .auth: String(localized: "Auth")
    case .api: String(localized: "API error")
    case .timeout: String(localized: "Timed out")
    case .expired: String(localized: "Expired")
    case .failed: String(localized: "Failed")
    }
  }

  /// Compact summary string for the collapsed bottom dock bar (e.g. "Usage limit 2 · Worktree 2 · Timed out 1").
  static func notDoneDockSummary(_ requests: [BotRequest]) -> String? {
    let buckets = BotRequest.notDoneBuckets(requests, maxBuckets: 3)
    guard !buckets.isEmpty else { return nil }
    if buckets.count == 1, buckets[0].category == .failed {
      return requests.compactMap(\.oneLineError).first
    }
    return
      buckets
      .map { "\(notDoneCategoryTitle($0.category)) \($0.count)" }
      .joined(separator: " · ")
  }

  /// Concise single-line reason shown on not-done rows in the sheet and Last 7 days list.
  static func notDoneMetaLine(_ request: BotRequest) -> String {
    if request.status == .approvalTimeout {
      return String(localized: "Approval timed out · No answer in 30 min, slot released")
    }
    let err = request.oneLineError
    if request.status == .expired {
      return [String(localized: "Expired"), err].compactMap { $0 }.joined(separator: " · ")
    }
    if request.status == .cancelled {
      return [String(localized: "Stopped"), err].compactMap { $0 }.joined(separator: " · ")
    }
    var parts: [String] = [err ?? String(localized: "Failed")]
    if let attempt = request.attempt, attempt > 1 {
      let count = attempt - 1
      parts.append(String(localized: "retried ^[\(count) time](inflect: true)"))
    }
    return parts.joined(separator: " · ")
  }

  /// Single-line subtitle for the 1-item direct dock strip.
  static func notDoneSingleSubtitle(_ request: BotRequest) -> String {
    let reason: String =
      if request.status == .approvalTimeout {
        String(localized: "Approval timed out")
      } else if request.status == .expired {
        String(localized: "Expired")
      } else {
        request.oneLineError ?? String(localized: "Failed")
      }
    return String(localized: "Not done · \(reason)")
  }

  static func durationText(_ ms: Double?) -> String {
    guard let ms, ms > 0 else { return "" }
    let secs = Int(ms / 1000)
    if secs < 60 { return "\(secs)s" }
    let mins = secs / 60
    let rem = secs % 60
    if mins < 60 { return rem == 0 ? "\(mins)m" : "\(mins)m \(rem)s" }
    return "\(mins / 60)h \(mins % 60)m"
  }

  static func byteSizeText(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
  }

  static func exampleTitle(_ id: String) -> String {
    switch id {
    case "dev-manager": String(localized: "Dev Manager")
    case "pr-reviewer": String(localized: "PR Reviewer")
    case "ci-oncall": String(localized: "CI On-Call")
    default: id
    }
  }

  static func exampleDescription(_ id: String) -> String {
    switch id {
    case "dev-manager": String(localized: "Coordinates feature work, bug fixes, and pull requests across projects.")
    case "pr-reviewer": String(localized: "Reviews pull requests for correctness, edge cases, and regressions.")
    case "ci-oncall": String(localized: "Investigates failing CI runs, flaky tests, and build regressions.")
    default: ""
    }
  }

  static func exampleRoleMarkdown(_ id: String) -> String {
    switch id {
    case "dev-manager":
      """
      # Role
      Coordinate engineering tasks across my authorized repositories. Break down complex requests into isolated work sessions and summarize progress clearly.

      # Delivery
      After tests pass, push the branch and open a pull request targeting `dev`. Wait for review before merging.
      """
    case "pr-reviewer":
      """
      # Role
      Inspect diffs and pull requests with read-only discipline. Flag correctness bugs, concurrency issues, and missing tests concisely.
      """
    case "ci-oncall":
      """
      # Role
      Triage failed CI checks and broken builds. Reproduce failures locally, isolate root causes, and propose minimal fixes.
      """
    default:
      ""
    }
  }

  static func webhookCauseText(_ cause: BotWebhookCause?, fallback: String?) -> String {
    switch cause {
    case .noSecret: String(localized: "Secret not set")
    case .off: String(localized: "Webhook disabled")
    case .paused: String(localized: "Bot paused")
    case .isPrivate: String(localized: "Bot is private")
    case .grantGone: String(localized: "Project grant removed")
    case .startFailed: String(localized: "Failed to start work")
    case .queueFull: String(localized: "Queue is full")
    case .other, nil: fallback ?? String(localized: "Rejected")
    }
  }

  static func webhookAuthModeTitle(_ mode: BotWebhookAuthMode) -> String {
    switch mode {
    case .signature: String(localized: "HMAC signature")
    case .token: String(localized: "Static token")
    case .none: String(localized: "No auth (URL only)")
    }
  }

  static func webhookAuthModeShort(_ mode: BotWebhookAuthMode) -> String {
    switch mode {
    case .signature: String(localized: "HMAC")
    case .token: String(localized: "Token")
    case .none: String(localized: "No auth")
    }
  }

  static func webhookAuthModeDescription(_ mode: BotWebhookAuthMode) -> String {
    switch mode {
    case .signature:
      String(
        localized: "Requires Tutti HMAC-SHA256 timestamp signature, GitHub X-Hub-Signature-256, or Gitee signature.")
    case .token:
      String(
        localized:
          "Accepts X-Codeup-Token, X-Projex-Signature, X-Gitlab-Token, X-Gitee-Token, Authorization: Bearer, a custom header, or ?token= / ?secret= (also compatible with HMAC)."
      )
    case .none:
      String(
        localized:
          "Accepts requests without signature or secret verification. Anyone with this URL can trigger this Bot.")
    }
  }

  static func webhookAuthModeColor(_ mode: BotWebhookAuthMode) -> (ink: Color, tint: Color) {
    switch mode {
    case .signature: (Palette.ink2, Palette.subtle)
    case .token: (Palette.info, Palette.infoTint)
    case .none: (Palette.warning, Palette.warningTint)
    }
  }
}

/// Compact pill showing the active authentication mode on webhook rows and details.
struct BotWebhookAuthModePill: View {
  let mode: BotWebhookAuthMode

  var body: some View {
    let style = BotV2Labels.webhookAuthModeColor(mode)
    Text(verbatim: BotV2Labels.webhookAuthModeShort(mode))
      .font(Typography.scaled(10.5, .semibold, relativeTo: .caption2))
      .foregroundStyle(style.ink)
      .padding(.horizontal, 6)
      .padding(.vertical, 2.5)
      .background(style.tint, in: Capsule())
      .fixedSize()
  }
}

/// 权限级别紧凑胶囊标签（区分 Full access 橙色警示）。
struct BotGrantLevelPill: View {
  let level: BotGrantLevel
  var compact: Bool = false

  var body: some View {
    let style = BotV2Labels.grantLevelColor(level)
    Text(verbatim: compact ? BotV2Labels.grantLevelShort(level) : BotV2Labels.grantLevelTitle(level))
      .font(Typography.scaled(compact ? 10.5 : 11.5, .semibold, relativeTo: .caption2))
      .foregroundStyle(style.ink)
      .padding(.horizontal, compact ? 6 : 8)
      .padding(.vertical, compact ? 2.5 : 3.5)
      .background(style.tint, in: Capsule())
      .fixedSize()
  }
}

/// SSH 授权级别紧凑胶囊标签。
struct BotSshLevelPill: View {
  let level: BotSshGrantLevel

  var body: some View {
    let style = BotV2Labels.sshLevelColor(level)
    Text(verbatim: BotV2Labels.sshLevelTitle(level))
      .font(Typography.scaled(11, .semibold, relativeTo: .caption2))
      .foregroundStyle(style.ink)
      .padding(.horizontal, 7)
      .padding(.vertical, 3)
      .background(style.tint, in: Capsule())
      .fixedSize()
  }
}
