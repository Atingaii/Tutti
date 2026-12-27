import KettuKit
import Observation
import SwiftUI

/// Sends the answers to one session's requests, wherever they are answered: the session's dock or
/// a card on Home. An answer that allows waits for Face ID first when the user asked for it. One to
/// a request that is gone has the session's requests read again; a list, where the row just goes,
/// says so too, while on the session's page the entry's update shows it.
struct RequestAnswerer {
  let host: HostModel
  let sessionId: String
  /// Optional fallback target used when an older host rejects direct `bot_work` approval with `restricted`.
  var fallbackHost: HostModel? = nil
  var fallbackSessionId: String? = nil
  /// Invoked when direct submission fails with `restricted` and either no fallback exists or fallback fails.
  var onRestricted: (@MainActor () -> Void)? = nil
  /// Says what went wrong, in `FailureWords`, where the answer was given: on Home's card or the
  /// session's page; nil for a failure that needs no word.
  var failed: @MainActor (String?) -> Void
  /// Right after an answer is sent, so a card can hide the request at once.
  var sent: @MainActor () -> Void = {}
  /// The request was answered on another device or withdrawn before this answer came.
  var gone: @MainActor () -> Void = {}

  init(
    host: HostModel, sessionId: String, fallbackHost: HostModel? = nil, fallbackSessionId: String? = nil,
    failed: (@MainActor (String?) -> Void)? = nil,
    sent: @escaping @MainActor () -> Void = {},
    gone: @escaping @MainActor () -> Void = {},
    onRestricted: (@MainActor () -> Void)? = nil
  ) {
    self.host = host
    self.sessionId = sessionId
    self.fallbackHost = fallbackHost
    self.fallbackSessionId = fallbackSessionId
    self.onRestricted = onRestricted
    self.failed = failed ?? { [host] in host.actionError = $0 }
    self.sent = sent
    self.gone = gone
  }

  private func send(allows: Bool, _ call: @escaping (HostClient, String) async throws -> Void) {
    Task { @MainActor in
      if allows, !(await AppLock.mayAllow()) { return }
      sent()
      do {
        try await call(host.client, sessionId)
      } catch let error as HostRequestError where error.answeredAlready || error.code == "not_found" {
        host.requestsMayDiffer(sessionId)
        gone()
      } catch let error as HostRequestError where BotWorkApprovalRouting.shouldFallback(from: error) {
        if let fallbackHost, let fallbackSessionId {
          do {
            try await call(fallbackHost.client, fallbackSessionId)
            return
          } catch let fbError as HostRequestError where fbError.answeredAlready || fbError.code == "not_found" {
            fallbackHost.requestsMayDiffer(fallbackSessionId)
            gone()
            return
          } catch {
            if let onRestricted {
              onRestricted()
            } else {
              failed(fallbackHost.words(for: error))
            }
            return
          }
        }
        if let onRestricted {
          onRestricted()
        } else {
          failed(host.words(for: error))
        }
      } catch {
        failed(host.words(for: error))
      }
    }
  }

  func permission(_ requestId: String, _ option: PendingPermission.Option, note: String? = nil) {
    send(allows: option.kind.allows) {
      try await $0.respondToPermission($1, requestId: requestId, optionId: option.id, note: note)
    }
  }

  func questions(_ requestId: String, _ answers: [QuestionAnswer]) {
    send(allows: false) { try await $0.respondToQuestions($1, requestId: requestId, answers: answers) }
  }

  func form(_ requestId: String, values: [String: FormValue]) {
    send(allows: true) { try await $0.respondWithValues($1, requestId: requestId, values: values) }
  }

  func settings(_ entryId: String, _ decision: SettingsChangeEntry.Decision) {
    send(allows: decision == .change) {
      try await $0.answerSettingsChange($1, entryId: entryId, decision: decision)
    }
  }

  func surface(_ entryId: String, _ choice: SurfaceAccessEntry.Choice) {
    send(allows: choice == .allow) { try await $0.answerSurfaceAccess($1, entryId: entryId, choice: choice) }
  }

  func device(_ entryId: String, _ choice: DeviceAccessEntry.Choice) {
    send(allows: choice != .deny) { try await $0.answerDeviceAccess($1, entryId: entryId, choice: choice) }
  }

  func projectMcp(_ entryId: String, _ choice: ProjectMcpEntry.Choice) {
    send(allows: choice != .skip) { try await $0.answerProjectMcp($1, entryId: entryId, choice: choice) }
  }

  func mcpChange(_ entryId: String, _ decision: McpChangeEntry.Decision) {
    send(allows: decision == .confirm) { try await $0.answerMcpChange($1, entryId: entryId, decision: decision) }
  }

  func extensionChange(_ entryId: String, _ decision: ExtensionChangeEntry.Decision) {
    send(allows: decision == .confirm) { try await $0.answerExtensionChange($1, entryId: entryId, decision: decision) }
  }

  func botChange(_ entryId: String, decision: BotChangeEntry.Decision, keepSessions: Bool? = nil) {
    send(allows: decision == .confirm) {
      try await $0.answerBotChange($1, entryId: entryId, decision: decision, keepSessions: keepSessions)
    }
  }

  func botTargetAccess(
    _ entryId: String, decision: BotTargetAccessDecision,
    projectMode: BotHostProjectMode? = nil, projectPaths: [String]? = nil, level: BotGrantLevel? = nil,
    registerProject: Bool? = nil
  ) {
    send(allows: decision != .decline) {
      try await $0.answerBotTargetAccess(
        $1, entryId: entryId, decision: decision,
        projectMode: projectMode, projectPaths: projectPaths, level: level,
        registerProject: registerProject)
    }
  }

  func botSshAccess(_ entryId: String, decision: BotSshAccessDecision, level: BotSshGrantLevel? = nil) {
    send(allows: decision != .decline) {
      try await $0.answerBotSshAccess($1, entryId: entryId, decision: decision, level: level)
    }
  }

  /// 回答普通会话的托管 SSH 访问租约申请。
  func sshAccess(_ entryId: String, decision: SshAccessDecision, durationMinutes: Int? = nil) {
    send(allows: decision != .deny) {
      try await $0.answerSshAccess(
        $1, entryId: entryId, decision: decision, durationMinutes: decision == .deny ? nil : durationMinutes)
    }
  }

  /// 回答普通会话的托管 SSH 命令执行审批。
  func sshExec(
    _ entryId: String, decision: SshExecDecision, canary: Bool? = nil, canaryAlias: String? = nil
  ) {
    send(allows: decision == .run) {
      try await $0.answerSshExec(
        $1, entryId: entryId, decision: decision,
        canary: decision == .deny ? nil : canary,
        canaryAlias: decision == .deny ? nil : canaryAlias)
    }
  }

  /// 回答普通会话的托管 SSH 试跑后推开审批。
  func sshRollout(_ entryId: String, decision: SshRolloutDecision) {
    send(allows: decision == .continue) {
      try await $0.answerSshRollout($1, entryId: entryId, decision: decision)
    }
  }

  func routineChange(_ entryId: String, decision: RoutineChangeEntry.Decision) {
    send(allows: decision == .confirm) {
      try await $0.answerRoutineChange($1, entryId: entryId, decision: decision)
    }
  }

  func projectHooks(_ entryId: String, _ choice: ProjectHooksEntry.Choice) {
    send(allows: choice != .skip) { try await $0.answerProjectHooks($1, entryId: entryId, choice: choice) }
  }

  func memory(_ entryId: String, remember: Bool) {
    send(allows: false) { try await $0.answerMemory($1, entryId: entryId, remember: remember) }
  }

  func control(_ entryId: String, _ outcome: ControlAskEntry.Answer) {
    send(allows: false) { try await $0.answerControlAsk($1, entryId: entryId, outcome: outcome) }
  }

  func app(_ entryId: String, _ choice: HostRequestEntry.AppChoice) {
    send(allows: choice != .deny) { try await $0.answerComputerApp($1, entryId: entryId, choice: choice) }
  }

  func site(_ entryId: String, _ choice: HostRequestEntry.SiteChoice) {
    send(allows: choice != .deny) { try await $0.answerBrowserOrigin($1, entryId: entryId, choice: choice) }
  }

  func declineSetup(_ entryId: String) {
    send(allows: false) { try await $0.declineComputerSetup($1, entryId: entryId) }
  }

  func declineFileAccess(_ entryId: String) {
    send(allows: false) { try await $0.declineFileAccess($1, entryId: entryId) }
  }

  func dismissFileAccessFallback(_ entryId: String) {
    send(allows: false) { try await $0.dismissFileAccessFallback($1, entryId: entryId) }
  }

  /// Submits a visual decision choice (`decisions.answer`); enforces Face ID when picking an option.
  func decision(_ entryId: String, kind: DecisionAnswerKind, optionId: String?, note: String?) {
    send(allows: kind == .pick) {
      _ = try await $0.answerDecision($1, entryId: entryId, kind: kind, optionId: optionId, note: note)
    }
  }

  /// Undoes the latest decision answer (`decisions.undo`).
  func undoDecision(_ entryId: String) {
    send(allows: false) {
      _ = try await $0.undoDecision($1, entryId: entryId)
    }
  }
}

/// 提问草稿的可观察包装器：底层状态统一复用 `KettuKit.QuestionDraftState`，
/// 确保会话流卡片、首页待处理卡片与单元测试遵循完全一致的作答逻辑。
@Observable
final class QuestionDraft {
  private var state: QuestionDraftState
  /// 供首页卡片或兜底 dock 切换到纯输入框模式时使用。
  var writing = false

  init(questions: [PendingQuestion]) {
    self.state = QuestionDraftState(questions: questions)
  }

  var questions: [PendingQuestion] { state.questions }

  var index: Int {
    get { state.index }
    set { state.go(to: newValue) }
  }

  var choices: [Int: Set<Int>] {
    get { state.choices }
    set { state.choices = newValue }
  }

  var texts: [Int: String] {
    get { state.texts }
    set { state.texts = newValue }
  }

  var current: Int { state.current }
  var isLast: Bool { state.isLast }
  var canGoBack: Bool { state.canGoBack }
  var currentQuestion: PendingQuestion? { state.currentQuestion }
  var givenCount: Int { state.givenCount }
  var anyGiven: Bool { state.anyGiven }
  var answers: [QuestionAnswer] { state.answers }

  func given(_ question: Int) -> Bool { state.given(question) }
  func go(to step: Int) { state.go(to: step) }
  func toggle(_ offset: Int, at question: Int? = nil) { state.toggle(offset, at: question) }
  func setText(_ text: String, at question: Int? = nil) { state.setText(text, at: question) }
  func skip(_ question: Int? = nil) { state.skip(question) }

  /// 返回某道题当前已选/已填的摘要文案。
  func answerText(_ question: Int) -> String? {
    state.answerText(question, answeredLabel: String(localized: "Answered"))
  }

  /// 多题步骤条的短标题：优先使用题目的 `header`，为空时回退到题号。
  func stepTitle(at step: Int) -> String {
    guard questions.indices.contains(step) else { return "" }
    return QuestionDraftState.stepTitle(for: questions[step], fallback: String(localized: "Question \(step + 1)"))
  }

  /// 单题卡片中与题干不同的辅助分组标题。
  func headerNote(at step: Int) -> String? {
    guard questions.indices.contains(step) else { return nil }
    return QuestionDraftState.headerNote(for: questions[step])
  }

  /// 拆分 `"选项名 (Recommended)"` 的文本与推荐标记。
  static func split(_ label: String) -> (String, Bool) {
    let result = QuestionDraftState.splitOptionLabel(label)
    return (result.label, result.recommended)
  }
}

/// The drafts of the asks open on a screen, one per request, so the thread's card and the dock
/// share them and paging away keeps what was picked.
@Observable
final class RequestDrafts {
  @ObservationIgnored private var questions: [String: QuestionDraft] = [:]
  /// What Keep planning… says should change, per plan.
  var planNotes: [String: String] = [:]
  /// The mode a plan starts building in, per plan.
  var planModes: [String: String] = [:]
  /// 普通会话 SSH 访问申请在流内卡片与底部 Dock 间共享的已选授权时长（分钟；0 表示本次会话）。
  var sshAccessDurations: [String: Int] = [:]
  /// 普通会话 SSH 命令审批共享的试跑开关状态。
  var sshExecCanaryEnabled: [String: Bool] = [:]
  /// 普通会话 SSH 命令审批共享的试跑服务器别名。
  var sshExecCanaryAlias: [String: String] = [:]
  /// Selected option id per visual decision entry, synced across thread card, dock, and compare sheet.
  var decisionSelection: [String: String] = [:]
  /// Optional note per visual decision entry.
  var decisionNotes: [String: String] = [:]
  /// Selected grant level per Bot target access request when downgraded in the dock.
  var botTargetLevels: [String: BotGrantLevel] = [:]

  /// Resolves the currently selected option id for a visual decision entry.
  func decisionOption(for entry: DecisionEntry) -> String {
    if let picked = decisionSelection[entry.id], entry.options.contains(where: { $0.id == picked }) {
      return picked
    }
    return entry.defaultOptionId ?? ""
  }

  /// Resolves the chosen Bot grant level (never exceeding the requested level).
  func botTargetLevel(for entry: BotTargetAccessEntry) -> BotGrantLevel {
    if let picked = botTargetLevels[entry.id], BotGrantLevel.upTo(entry.requestedLevel).contains(picked) {
      return picked
    }
    return entry.requestedLevel
  }

  /// 读取某条 SSH 访问申请当前选中的授权时长，未修改过时回落到条目默认值。
  func sshAccessDuration(for entry: SshAccessEntry) -> Int {
    SshLeaseDuration.normalized(sshAccessDurations[entry.id] ?? entry.defaultDurationMinutes)
  }

  /// 读取某条 SSH 命令审批当前是否开启单台试跑，未修改过时回落到条目默认值。
  func sshExecCanary(for entry: SshExecEntry) -> Bool {
    guard entry.supportsCanary else { return false }
    return sshExecCanaryEnabled[entry.id] ?? entry.defaultCanary
  }

  /// 读取某条 SSH 命令审批当前选中的试跑服务器别名，确保始终落在目标列表中。
  func sshExecCanaryTarget(for entry: SshExecEntry) -> String {
    if let picked = sshExecCanaryAlias[entry.id], entry.targets.contains(where: { $0.alias == picked }) {
      return picked
    }
    if entry.targets.contains(where: { $0.alias == entry.canaryTargetAlias }) {
      return entry.canaryTargetAlias
    }
    return entry.resolvedCanaryAlias
  }

  func questions(_ tool: ToolEntry) -> QuestionDraft {
    if let draft = questions[tool.id] { return draft }
    let draft = QuestionDraft(questions: tool.permission?.questions ?? [])
    questions[tool.id] = draft
    return draft
  }

  func existing(_ toolId: String) -> QuestionDraft? { questions[toolId] }

  /// The modes a plan can start building in. Full access is never offered from a plan.
  static func buildModes(_ tool: ToolEntry) -> [PendingPermission.Option] {
    (tool.permission?.options ?? []).filter { option in
      let words = "\(option.id) \(option.name)".lowercased()
      return option.note != true && !words.contains("bypass") && !words.contains("full access")
    }
  }

  /// The mode a plan starts building in: the one picked, else the agent's preferred one.
  func planMode(_ tool: ToolEntry) -> PendingPermission.Option? {
    let modes = Self.buildModes(tool)
    return modes.first { $0.id == planModes[tool.id] } ?? modes.first { $0.preferred == true } ?? modes.first
  }
}
