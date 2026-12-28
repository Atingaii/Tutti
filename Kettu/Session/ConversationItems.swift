import KettuKit
import SwiftUI

/// The thread as the conversation draws it: runs of tool calls and thoughts, edits included, fold
/// into one work line; requests waiting for the user and the ones answered stand alone; plans show
/// in the top bar instead. A finished turn gets the card of the files it changed and its closing line with
/// Copy and Fork. Entries that draw nothing get no item, so no row of the conversation's list is
/// empty.
///
/// Held by reference, since the list holds a copy of all of them while the next one is made.
indirect enum ConversationItem: Identifiable, Equatable {
  case user(UserEntry)
  case agent(AgentEntry)
  /// A part of a long reply, a row of its own: the list lays out only the parts on screen, and a
  /// reply being written redraws only its last part.
  case replyPart(ReplyPart)
  case work(id: String, steps: [WorkStep])
  case permission(ToolEntry)
  case answered(ToolEntry)
  /// An agent's suggestion to start a task, or a workflow it wrote, as their cards.
  case workflowSuggestion(ToolEntry)
  case workflowCreated(ToolEntry)
  case subagent(SubagentEntry)
  case notice(NoticeEntry)
  /// Over what an external Bot's assistant sent while nobody asked.
  case proactive(id: String, at: Double?)
  /// Work that assistant set going beside the conversation.
  case subtask(ToolEntry, ExternalSubtask)
  /// How a turn ended other than on its own, in place of its closing line; on the right under the
  /// message when nothing came between.
  case turnEnd(TurnEndEntry, afterUser: Bool)
  /// Under a turn that ended normally with nothing, keyed by its `turn_end`. `retryable` says the
  /// turn itself allows Retry, which shows only while no later message starts another.
  case emptyReply(endId: String, promptId: String, retryable: Bool)
  case git(GitEntry)
  case artifact(ArtifactEntry)
  case compaction(CompactionEntry)
  case deviceAccess(DeviceAccessEntry)
  case projectMcp(ProjectMcpEntry)
  /// An agent's card that adds or switches a library MCP server, then its line.
  case mcpChange(McpChangeEntry)
  case extensionChange(ExtensionChangeEntry)
  /// Bot dispatch card, @Bot handoff row, and Bot self-management confirmation card.
  case botDispatch(BotDispatchEntry)
  case botHandoff(BotHandoffEntry)
  case botChange(BotChangeEntry)
  case botTargetAccess(BotTargetAccessEntry)
  case botSshAccess(BotSshAccessEntry)
  case botWorkRequest(BotWorkRequestEntry)
  case botChannelReply(BotChannelReplyEntry)
  case botReceipt(BotReceiptEntry)
  case botNotice(BotNoticeEntry)
  case botEvent(BotEventEntry)
  case botDelivery(BotDeliveryEntry)
  /// An agent's card that creates, updates, deletes, or runs a routine, then its line.
  case routineChange(RoutineChangeEntry)
  /// 普通会话的托管 SSH 访问申请、命令执行审批与主机指纹阻断卡片。
  case sshAccess(SshAccessEntry)
  case sshExec(SshExecEntry)
  case sshAlert(SshAlertEntry)
  case genui(GenUiEntry)
  case decision(DecisionEntry)
  case remoteDelegation(RemoteDelegationEntry)
  case fileAccess(FileAccessEntry)
  case takeover(TakeoverEntry)
  case hostRequest(HostRequestEntry)
  /// A proposed write to global memory; a project write is a step of the work around it.
  case memory(MemoryWriteEntry)
  case controlAsk(ControlAskEntry)
  case controlNote(ControlNoteEntry)
  case projectHooks(ProjectHooksEntry)
  case problemReport(ProblemReportEntry)
  case marketPublish(MarketPublishEntry)
  /// A settings change or a use of the user's terminal or tab: a card while it waits in the dock,
  /// then a line.
  case settingsChange(SettingsChangeEntry)
  case surfaceAccess(SurfaceAccessEntry)
  /// An MCP server's request once it no longer waits.
  case elicitation(ToolEntry, AskedElicitation)
  /// A workflow step's report or pick, as Kettu checked it.
  case stepCheck(ToolEntry, StepCheck)
  /// A task this conversation started, back once it ended.
  case taskDelivery(TaskDeliveryEntry)
  /// A plugin denied a permission request, which the agent was told.
  case pluginDenial(PluginDenialEntry)
  /// The files a finished turn changed.
  case changes(id: String, files: [FileChange])
  /// A finished turn's closing line: when its last reply came, how long it took, Copy and Fork.
  case turnFooter(id: String, reply: AgentEntry, durationMs: Double)
  case unsupported(id: String, kind: String)

  /// Only an independent prompt starts a turn. A steer or recovery marker continues the same work.
  var isUser: Bool {
    guard case .user(let e) = self else { return false }
    return e.approval != true && e.steered != true && e.kettuEvent?.isKettuDivider != true
  }

  var id: String {
    switch self {
    case .user(let e): e.id
    case .agent(let e): e.id
    case .replyPart(let part): part.id
    case .work(let id, _): id
    case .permission(let e), .answered(let e): e.id
    case .workflowSuggestion(let e), .workflowCreated(let e): e.id
    case .subagent(let e): e.id
    case .notice(let e): e.id
    case .proactive(let id, _): id
    case .subtask(let e, _): e.id
    case .turnEnd(let e, _): e.id
    case .emptyReply(let endId, _, _): "emptyReply:" + endId
    case .git(let e): e.id
    case .artifact(let e): e.id
    case .compaction(let e): e.id
    case .deviceAccess(let e): e.id
    case .projectMcp(let e): e.id
    case .mcpChange(let e): e.id
    case .extensionChange(let e): e.id
    case .botDispatch(let e): e.id
    case .botHandoff(let e): e.id
    case .botChange(let e): e.id
    case .botTargetAccess(let e): e.id
    case .botSshAccess(let e): e.id
    case .botWorkRequest(let e): e.id
    case .botChannelReply(let e): e.id
    case .botReceipt(let e): e.id
    case .botNotice(let e): e.id
    case .botEvent(let e): e.id
    case .botDelivery(let e): e.id
    case .routineChange(let e): e.id
    case .sshAccess(let e): e.id
    case .sshExec(let e): e.id
    case .sshAlert(let e): e.id
    case .genui(let e): e.id
    case .decision(let e): e.id
    case .remoteDelegation(let e): e.id
    case .fileAccess(let e): e.id
    case .takeover(let e): e.id
    case .hostRequest(let e): e.id
    case .memory(let e): e.id
    case .controlAsk(let e): e.id
    case .controlNote(let e): e.id
    case .projectHooks(let e): e.id
    case .problemReport(let e): e.id
    case .marketPublish(let e): e.id
    case .settingsChange(let e): e.id
    case .surfaceAccess(let e): e.id
    case .elicitation(let e, _): e.id
    case .stepCheck(let e, _): e.id
    case .taskDelivery(let e): e.id
    case .pluginDenial(let e): e.id
    case .changes(let id, _): id
    case .turnFooter(let id, _, _): id
    case .unsupported(let id, _): id
    }
  }

  /// The rows of entries in order. A turn's rows come from its entries alone, so the rows of a
  /// thread are those of its turns, each from a message of the user's to the next, one after another.
  static func build(_ entries: ArraySlice<ThreadEntry>, runState: TurnRunState = .idle) -> [ConversationItem] {
    let allowsClosing = TurnSettlement.allowsClosingItems(in: entries, runState: runState)
    var items: [ConversationItem] = []
    var work: [WorkStep] = []
    func flush() {
      if let first = work.first { items.append(.work(id: "work:" + first.id, steps: work)) }
      work = []
    }
    for entry in entries {
      switch entry {
      case .tool(let tool):
        if tool.unanswered != nil {
          flush()
          items.append(.answered(tool))
        } else if tool.permission != nil {
          flush()
          items.append(.permission(tool))
        } else if let card = WorkflowCall.of(tool) {
          flush()
          items.append(card == .suggestion ? .workflowSuggestion(tool) : .workflowCreated(tool))
        } else if let asked = tool.elicitation {
          flush()
          items.append(.elicitation(tool, asked))
        } else if case .answered = tool.permissionResult {
          flush()
          items.append(.answered(tool))
        } else if let check = StepCheck.of(tool) {
          flush()
          items.append(.stepCheck(tool, check))
        } else if let subtask = tool.subtask {
          flush()
          items.append(.subtask(tool, subtask))
        } else {
          work.append(.tool(tool))
        }
        continue
      case .thought(let thought):
        work.append(.thought(thought))
        continue
      case .memory(let memory) where memory.status == .written || memory.status == .undone:
        work.append(.memory(memory))
        continue
      case .plan:
        continue
      default:
        flush()
      }
      switch entry {
      // Kettu's answer for a card the thread already shows draws nothing.
      case .user(let e) where e.approval == true: break
      case .user(let e): items.append(.user(e))
      case .agent(let e):
        // Once for several in a row.
        if e.proactive == true, items.last?.reply?.proactive != true {
          items.append(.proactive(id: "proactive:" + e.id, at: e.at))
        }
        items.append(contentsOf: reply(e))
      case .subagent(let e): items.append(.subagent(e))
      case .notice(let e): items.append(.notice(e))
      case .turnEnd(let e):
        // The latest turn stays open while its background work runs, and can go on with a reply.
        if runState != .waitingBackground, let prompt = EmptyReply.prompt(endingAt: e.id, in: entries) {
          let retryable = EmptyReply.retryPrompt(endingAt: e.id, in: entries, origin: nil) != nil
          items.append(.emptyReply(endId: e.id, promptId: prompt.id, retryable: retryable))
        }
        if allowsClosing {
          endTurn(e, &items)
        } else if e.stopReason != .endTurn {
          // 异常停止（如取消、触达上限）仍保留事件行，但整轮任务结束前不提前展示文件改动卡片。
          let afterUser = if case .user = items.last { true } else { false }
          items.append(.turnEnd(e, afterUser: afterUser))
        }
      case .git(let e):
        if GitLine.draws(e) { items.append(.git(e)) }
      case .artifact(let e): items.append(.artifact(e))
      case .compaction(let e):
        // Compactions in a row read as one divider: the latest stands for them all.
        if case .compaction = items.last { items.removeLast() }
        items.append(.compaction(e))
      case .deviceAccess(let e): items.append(.deviceAccess(e))
      case .projectMcp(let e): items.append(.projectMcp(e))
      case .takeover(let e): items.append(.takeover(e))
      case .hostRequest(let e): items.append(.hostRequest(e))
      case .memory(let e): items.append(.memory(e))
      case .controlAsk(let e): items.append(.controlAsk(e))
      case .controlNote(let e): items.append(.controlNote(e))
      case .projectHooks(let e): items.append(.projectHooks(e))
      case .problemReport(let e): items.append(.problemReport(e))
      case .marketPublish(let e): items.append(.marketPublish(e))
      case .settingsChange(let e): items.append(.settingsChange(e))
      case .surfaceAccess(let e): items.append(.surfaceAccess(e))
      case .taskDelivery(let e): items.append(.taskDelivery(e))
      case .pluginDenial(let e): items.append(.pluginDenial(e))
      case .mcpChange(let e): items.append(.mcpChange(e))
      case .extensionChange(let e): items.append(.extensionChange(e))
      case .botDispatch(let e): items.append(.botDispatch(e))
      case .botHandoff(let e): items.append(.botHandoff(e))
      case .botChange(let e): items.append(.botChange(e))
      case .botTargetAccess(let e): items.append(.botTargetAccess(e))
      case .botSshAccess(let e): items.append(.botSshAccess(e))
      case .botWorkRequest(let e): items.append(.botWorkRequest(e))
      case .botChannelReply(let e): items.append(.botChannelReply(e))
      case .botReceipt(let e): items.append(.botReceipt(e))
      case .botNotice(let e): items.append(.botNotice(e))
      case .botEvent(let e): items.append(.botEvent(e))
      case .botDelivery(let e): items.append(.botDelivery(e))
      case .routineChange(let e): items.append(.routineChange(e))
      case .sshAccess(let e): items.append(.sshAccess(e))
      case .sshExec(let e): items.append(.sshExec(e))
      case .sshAlert(let e): items.append(.sshAlert(e))
      case .genui(let e): items.append(.genui(e))
      case .decision(let e): items.append(.decision(e))
      case .remoteDelegation(let e): items.append(.remoteDelegation(e))
      case .fileAccess(let e):
        if e.source == .fallback && !e.isActiveFallback {
          break
        }
        if e.isSettledTool && Self.hasAdjacentFileAccessTool(for: e, in: entries) {
          break
        }
        items.append(.fileAccess(e))
      case .unsupported(let id, let kind): items.append(.unsupported(id: id, kind: kind))
      case .tool, .thought, .plan: break
      }
    }
    flush()
    return items
  }

  /// Closes a turn: the card of what it changed, after the reply that follows its last step and
  /// before any git line, then how it stopped and its closing line. As on the desktop there is one
  /// card and one closing line per message, at its last turn end: a turn that starts with no new
  /// message, as after a background task, takes over those an earlier one left.
  private static func endTurn(_ end: TurnEndEntry, _ items: inout [ConversationItem]) {
    let start = items.lastIndex(where: \.isUser).map { $0 + 1 } ?? 0
    // The closing line says how long the agent worked for the message, every turn of it.
    var earlierMs = 0.0
    if items[start...].contains(where: \.closesTurn) {
      for case .turnFooter(_, _, let ms) in items[start...] { earlierMs += ms }
      items = Array(items[..<start]) + items[start...].filter { !$0.closesTurn }
    }
    let tools = items[start...].flatMap { item -> [ToolEntry] in
      switch item {
      case .work(_, let steps): steps.compactMap(\.tool)
      case .permission(let tool), .answered(let tool): [tool]
      default: []
      }
    }
    let files = FileChange.collect(tools)
    if !files.isEmpty {
      var at = items.count
      if let lastStep = items[start...].lastIndex(where: \.isStep) {
        let after = lastStep + 1
        if let reply = items[after...].lastIndex(where: \.isReply) { at = reply + 1 }
        if let git = items[after..<at].firstIndex(where: \.isGit) { at = git }
      }
      items.insert(.changes(id: "changes:" + end.id, files: files), at: at)
    }
    if end.stopReason != .endTurn {
      let afterUser = if case .user = items.last { true } else { false }
      items.append(.turnEnd(end, afterUser: afterUser))
    } else if let reply = items[start...].last(where: \.isReply)?.reply {
      items.append(.turnFooter(id: "footer:" + end.id, reply: reply, durationMs: earlierMs + end.durationMs))
    }
  }

  private var isStep: Bool {
    switch self {
    case .work, .permission, .answered, .stepCheck: true
    default: false
    }
  }

  /// The card and the closing line a turn end adds.
  private var closesTurn: Bool {
    switch self {
    case .changes, .turnFooter: true
    default: false
    }
  }

  private var isReply: Bool {
    switch self {
    case .agent: true
    case .replyPart(let part): part.reply != nil
    default: false
    }
  }

  /// The whole reply of an agent's message or of its last part.
  private var reply: AgentEntry? {
    switch self {
    case .agent(let reply): reply
    case .replyPart(let part): part.reply
    default: nil
    }
  }

  /// The entry the item draws, a reply's for each of its parts.
  var entryId: String { if case .replyPart(let part) = self { part.entryId } else { id } }

  /// A reply long enough to parse in parts, as one item per part; otherwise as it is.
  private static func reply(_ entry: AgentEntry) -> [ConversationItem] {
    let key = entry.id as NSString
    let known = split.object(forKey: key)
    if let known, known.entry == entry { return known.items }
    // The items are built again on each update of the turn: a finished reply's parts stay as they
    // were, and one being written keeps the parts it finished.
    let items = parts(of: entry, after: known?.items ?? [])
    // The reply's text, and the parts' copy of it.
    split.setObject(Split(entry: entry, items: items), forKey: key, cost: entry.markdown.utf8.count * 2)
    return items
  }

  private final class Split {
    let entry: AgentEntry
    let items: [ConversationItem]

    init(entry: AgentEntry, items: [ConversationItem]) {
      self.entry = entry
      self.items = items
    }
  }

  /// Replies split in parts, by id, up to 4 MB of their text; once full, the cache lets some go
  /// rather than all at once.
  private static let split: NSCache<NSString, Split> = {
    let cache = NSCache<NSString, Split>()
    cache.countLimit = 200
    cache.totalCostLimit = 4 * 1024 * 1024
    return cache
  }()

  /// Lets go of what the rows' caches keep, as under memory pressure.
  static func trimMemory() {
    split.removeAllObjects()
    FileChange.trimMemory()
    ToolCallDetails.trimMemory()
    CompactDiff.trimMemory()
  }

  private static func parts(of entry: AgentEntry, after earlier: [ConversationItem]) -> [ConversationItem] {
    let parts = MarkdownBlock.parts(entry.markdown)
    guard parts.count > 1 else { return [.agent(entry)] }
    var items: [ConversationItem] = []
    var follows: MarkdownBlock.Kind?
    var formulas = 0
    var media = Set<String>()
    for (index, text) in parts.enumerated() {
      let last = index == parts.count - 1
      let markdown = String(text)
      // A finished part as it was, with what the part after it held of the parts above.
      if !last, index + 1 < earlier.count, case .replyPart(let was) = earlier[index],
        was.reply == nil, was.markdown == markdown, was.follows == follows, was.formulasBefore == formulas,
        was.mediaBefore == media, case .replyPart(let next) = earlier[index + 1]
      {
        items.append(earlier[index])
        follows = next.follows
        formulas = next.formulasBefore
        media = next.mediaBefore
        continue
      }
      let part = ReplyPart(
        id: index == 0 ? entry.id : "\(entry.id)#\(index + 1)", entryId: entry.id, markdown: markdown,
        follows: follows, formulasBefore: formulas, mediaBefore: media, reply: last ? entry : nil)
      items.append(.replyPart(part))
      if !last {
        // Parsed for what the part after it needs, and kept only once its row draws it, so a long
        // thread does not keep the parts of every reply it never showed.
        let blocks = MarkdownBlock.text(markdown, keep: false)
        follows = blocks.last?.kind
        formulas += blocks.count(where: \.isFormula)
        media.formUnion(MarkdownText.mediaFiles(blocks))
      }
    }
    return items
  }
  private var isGit: Bool { if case .git = self { true } else { false } }

  /// Matches desktop `hasMatchingToolRow` so settled `request_file_access` entries don't duplicate
  /// an already-rendered `request_file_access` tool row in the same turn.
  private static func hasAdjacentFileAccessTool(
    for target: FileAccessEntry, in entries: ArraySlice<ThreadEntry>
  ) -> Bool {
    guard let idx = entries.firstIndex(where: { $0.id == target.id }) else { return false }
    func isFileAccessTool(_ entry: ThreadEntry) -> Bool {
      guard case .tool(let tool) = entry else { return false }
      return tool.title.contains(FileAccessPathClassifier.toolName)
    }
    var back = idx
    while back > entries.startIndex {
      back = entries.index(before: back)
      if case .user = entries[back] { break }
      if isFileAccessTool(entries[back]) { return true }
    }
    var forward = entries.index(after: idx)
    while forward < entries.endIndex {
      if case .user = entries[forward] { break }
      if isFileAccessTool(entries[forward]) { return true }
      forward = entries.index(after: forward)
    }
    return false
  }
}

/// A part of a long reply as its row draws it.
struct ReplyPart: Equatable {
  /// The reply's id for its first part, which a jump to the reply lands on; then `#2`, `#3`...
  let id: String
  let entryId: String
  let markdown: String
  /// The last block of the part above, which sets the space above this one.
  let follows: MarkdownBlock.Kind?
  /// Formulas on lines of their own in the parts above.
  let formulasBefore: Int
  /// The media files the parts above named, which show under the first part to name them.
  let mediaBefore: Set<String>
  /// The whole reply, on its last part, which carries the reply's attachments and whether it is
  /// still being written.
  let reply: AgentEntry?

  var isFirst: Bool { id == entryId }
}

/// A step of a work line: a tool call, a thought or a write to the project's memory, which fold
/// in with the calls around them.
enum WorkStep: Hashable, Identifiable {
  case tool(ToolEntry)
  case thought(ThoughtEntry)
  case memory(MemoryWriteEntry)

  var id: String {
    switch self {
    case .tool(let tool): tool.id
    case .thought(let thought): thought.id
    case .memory(let memory): memory.id
    }
  }

  var tool: ToolEntry? { if case .tool(let tool) = self { tool } else { nil } }
  var memory: MemoryWriteEntry? { if case .memory(let memory) = self { memory } else { nil } }

  var isActive: Bool {
    switch self {
    case .tool(let tool): tool.isActive
    case .thought(let thought): thought.streaming
    case .memory: false
    }
  }

  var failed: Bool { tool?.status == .failed }

  var kindIcon: ImageResource {
    switch self {
    case .tool(let tool): tool.kindIcon
    case .thought, .memory: .brain
    }
  }
}

extension ThoughtEntry {
  /// Its heading: the leading bold text, else the first sentence of its first line, as plain text.
  /// A full stop ends the sentence only before a space, so `tasks.md` stays whole.
  var title: String? {
    let text = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
    var first: Substring
    if let bold = SafeTextParsers.leadingBoldText(in: text) {
      first = bold
    } else {
      first = text.prefix { $0 != "\n" }
      let end = first.indices.first { at in
        if "\u{3002}\u{FF01}\u{FF1F}".contains(first[at]) { return true }
        guard ".!?".contains(first[at]) else { return false }
        let next = first.index(after: at)
        return next == first.endIndex || first[next].isWhitespace
      }
      if let end { first = first[...end] }
    }
    let plain = first.filter { !"*_`#>".contains($0) }.trimmingCharacters(in: .whitespaces)
    return plain.isEmpty ? nil : plain
  }
}

/// One file a turn changed: its diffs in the order they were made and the lines they add and
/// remove.
struct FileChange: Hashable, Identifiable {
  struct Edit: Hashable {
    var oldStart: Int?
    var newStart: Int?
    var oldText: String?
    var newText: String

    init(oldText: String?, newText: String, oldStart: Int? = nil, newStart: Int? = nil) {
      self.oldStart = oldStart
      self.newStart = newStart
      self.oldText = oldText
      self.newText = newText
    }
  }

  let path: String
  var edits: [Edit]
  var added: Int
  var removed: Int
  /// The steps whose diffs of the file the host sent as digests, read whole when the file opens.
  var digested: [String] = []

  var id: String { path }

  static func collect(_ tools: [ToolEntry]) -> [FileChange] {
    var files: [FileChange] = []
    func add(_ path: String, _ newEdits: [Edit], added: Int, removed: Int, digestOf tool: String?) {
      let index =
        files.firstIndex { $0.path == path }
        ?? {
          files.append(FileChange(path: path, edits: [], added: 0, removed: 0))
          return files.count - 1
        }()
      files[index].edits.append(contentsOf: newEdits)
      if let tool { files[index].digested.append(tool) }
      files[index].added += added
      files[index].removed += removed
    }
    for tool in tools where tool.status == .completed {
      for (index, content) in tool.content.enumerated() {
        switch content {
        case .diff(let diff):
          var totalAdded = 0
          var totalRemoved = 0
          var collectedEdits: [Edit] = []
          for (segIndex, seg) in diff.segments.enumerated() {
            let counts = lineCounts("\(tool.id)#\(index)#\(segIndex)", old: seg.oldText, new: seg.newText)
            totalAdded += counts.added
            totalRemoved += counts.removed
            collectedEdits.append(
              Edit(oldText: seg.oldText, newText: seg.newText, oldStart: seg.oldStart, newStart: seg.newStart))
          }
          add(diff.path, collectedEdits, added: totalAdded, removed: totalRemoved, digestOf: nil)
        case .digest(let digest) where digest.of == .diff:
          guard let path = digest.path else { continue }
          add(path, [], added: digest.added ?? 0, removed: digest.removed ?? 0, digestOf: tool.id)
        default:
          continue
        }
      }
    }
    return files.filter { $0.added + $0.removed > 0 || !$0.digested.isEmpty }
  }

  /// A diff's lines added and removed, counted once: every turn's card is built again on each
  /// update of the thread.
  private static func lineCounts(_ key: String, old: String?, new: String) -> (added: Int, removed: Int) {
    let texts = Counted.Texts(old: old, new: new)
    if let known = counted[key], known.texts == texts { return (known.added, known.removed) }
    let diff = LineDiff(old: old, new: new, context: 0)
    if counted.count >= 4000 { counted = [:] }
    counted[key] = Counted(texts: texts, added: diff.insertions, removed: diff.deletions)
    return (diff.insertions, diff.deletions)
  }

  /// A diff's counts by the hashes and lengths of its texts, so the texts outlive no thread.
  private struct Counted {
    struct Texts: Equatable {
      let old: Int?
      let oldLength: Int
      let new: Int
      let newLength: Int

      init(old: String?, new: String) {
        self.old = old?.hashValue
        oldLength = old?.utf8.count ?? 0
        self.new = new.hashValue
        newLength = new.utf8.count
      }
    }

    let texts: Texts
    let added: Int
    let removed: Int
  }

  private static var counted: [String: Counted] = [:]

  static func trimMemory() {
    counted = [:]
  }
}

extension ToolEntry {
  var isEdit: Bool {
    (toolKind == .edit || toolKind == .delete || toolKind == .move)
      && content.contains {
        switch $0 {
        case .diff: true
        case .digest(let digest): digest.of == .diff
        default: false
        }
      }
  }

  /// The tool's kind, as its row and the work line count it.
  var kind: Kind { toolKind }

  /// It changed files: an edit, a deletion or a move.
  var changesFiles: Bool { toolKind == .edit || toolKind == .delete || toolKind == .move }

  var isActive: Bool { status == .pending || status == .inProgress }

  /// 缓存每条工具调用的增删行统计，避免 StepLine.body 每次重绘重新在主线程执行 Myers difference(from:)。
  private static var diffCountCache: [String: (contentCount: Int, added: Int, removed: Int)] = [:]

  /// Lines added and removed across the entry's diffs.
  var diffCounts: (added: Int, removed: Int) {
    if let cached = Self.diffCountCache[id], cached.contentCount == content.count {
      return (cached.added, cached.removed)
    }
    var added = 0
    var removed = 0
    for item in content {
      switch item {
      case .diff(let diff):
        let counts = diff.lineCounts
        added += counts.added
        removed += counts.removed
      case .digest(let digest) where digest.of == .diff:
        added += digest.added ?? 0
        removed += digest.removed ?? 0
      default:
        continue
      }
    }
    if Self.diffCountCache.count > 512 { Self.diffCountCache.removeAll(keepingCapacity: true) }
    Self.diffCountCache[id] = (content.count, added, removed)
    return (added, removed)
  }

  var path: String? { locations.first?.path }
}

/// "Read 3 files, ran 4 commands", and with a step still going, "Edited 2 files, running 1
/// command"; failed steps are counted on their own.
enum WorkSummary {
  struct Parts {
    var done: String
    var running: String?
    var failed: Int
  }

  static func text(_ tools: [ToolEntry]) -> String {
    let parts = parts(tools, memory: [])
    var all = [parts.done, parts.running ?? "", parts.failed > 0 ? failedText(parts.failed) : ""]
    all.removeAll(where: \.isEmpty)
    return capitalized(all.joined(separator: ", "))
  }

  static func parts(_ tools: [ToolEntry], memory: [MemoryWriteEntry]) -> Parts {
    let done = tools.filter { !$0.isActive && $0.status != .failed }
    let active = tools.filter(\.isActive)
    var parts: [String] = []
    let count = { (kind: ToolEntry.Kind) in done.filter { $0.kind == kind }.count }
    let edited = done.filter(\.changesFiles).count
    if edited > 0 { parts.append(phrase("edited", edited, "edited ^[\(edited) file](inflect: true)")) }
    if count(.read) > 0 { parts.append(phrase("read", count(.read), "read ^[\(count(.read)) file](inflect: true)")) }
    if count(.search) > 0 {
      parts.append(phrase("searched", count(.search), "searched ^[\(count(.search)) time](inflect: true)"))
    }
    if count(.execute) > 0 {
      parts.append(phrase("ran", count(.execute), "ran ^[\(count(.execute)) command](inflect: true)"))
    }
    if count(.fetch) > 0 {
      parts.append(phrase("fetched", count(.fetch), "fetched ^[\(count(.fetch)) page](inflect: true)"))
    }
    let others = done.count - edited - [ToolEntry.Kind.read, .search, .execute, .fetch].map(count).reduce(0, +)
    if others > 0 { parts.append(phrase("used", others, "used ^[\(others) tool](inflect: true)")) }
    let remembered = memory.count { $0.action == .remember }
    let updated = memory.count { $0.action == .update }
    let forgot = memory.count { $0.action == .forget }
    if remembered > 0 {
      parts.append(phrase("remembered", remembered, "remembered ^[\(remembered) memory](inflect: true)"))
    }
    if updated > 0 { parts.append(phrase("updated", updated, "updated ^[\(updated) memory](inflect: true)")) }
    if forgot > 0 { parts.append(phrase("forgot", forgot, "forgot ^[\(forgot) memory](inflect: true)")) }
    var running: String?
    if let first = active.first {
      let same = active.filter { $0.kind == first.kind }.count
      running = Self.running(first, count: same)
    }
    var doneText = parts.joined(separator: ", ")
    if doneText.isEmpty && running == nil && !tools.isEmpty && tools.allSatisfy({ $0.status == .failed }) {
      doneText = phrase("steps", tools.count, "ran ^[\(tools.count) step](inflect: true)")
    }
    return Parts(done: doneText, running: running, failed: tools.count { $0.status == .failed })
  }

  static func failedText(_ count: Int) -> String { String(localized: "\(count) failed") }

  static func capitalized(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

  /// A phrase whose noun agrees with its number, made once: agreeing takes a parse of its Markdown
  /// and the language's grammar, and every run of steps that scrolls by has a few of them.
  private static func phrase(
    _ name: String, _ count: Int, _ value: @autoclosure () -> String.LocalizationValue
  ) -> String {
    let key = "\(name) \(count)"
    if let known = phrases[key] { return known }
    let made = String(AttributedString(localized: value()).characters)
    if phrases.count >= 512 { phrases = [:] }
    phrases[key] = made
    return made
  }

  private static var phrases: [String: String] = [:]

  /// What a step still going does: "running 1 command", "reading files", "editing files".
  static func running(_ tool: ToolEntry, count: Int = 1) -> String { running(tool.kind, count: count) }

  static func running(_ kind: ToolEntry.Kind, count: Int = 1) -> String {
    switch kind {
    case .execute: phrase("running", count, "running ^[\(count) command](inflect: true)")
    case .read: String(localized: "reading files")
    case .edit, .delete, .move: String(localized: "editing files")
    case .search: String(localized: "searching")
    case .fetch: String(localized: "fetching pages")
    default: String(localized: "working")
    }
  }
}
