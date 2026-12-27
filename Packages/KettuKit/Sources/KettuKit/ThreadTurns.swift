import Foundation

/// 回合渲染时所感知的运行态，用于控制中途 `turn_end` 是否允许提前展示收尾块。
public enum TurnRunState: Equatable, Sendable {
  /// 非最新回合或会话已停止（ready / closed / failed / starting / auth_required）。
  case idle
  /// 底层 prompt 仍挂起等待后台任务，但主回合已空闲停下（`status == .running && waitingBackground == true`）。
  case waitingBackground
  /// 主回合正在活跃执行或等待审批（`(status == .running && waitingBackground != true) || status == .awaitingPermission`）。
  case running
}

/// 回合结算判定：决定某个用户回合是否已真正结束、允许展示文件改动卡片与 `Worked for` 收尾栏。
///
/// 同一条用户消息下，宿主可能因后台任务等待或阶段性唤醒在回合中途写入 `turn_end`，随后继续执行
/// 新步骤或新回复。本判定保证：
/// - 只要最新回合仍在活跃运行（`.running`），绝不提前展示文件改动卡片与 `Worked for` 收尾栏；
/// - 若最后一条 `turn_end` 之后仍存在进行中或流式输出条目，同样视为未结束；
/// - 若会话处于后台空闲等待态（`.waitingBackground`）且最后一条 `turn_end` 之后已出现新的工作或回复
///   但尚未收到新的 `turn_end`，同样延后展示，待整轮任务真正结束后统一在末尾汇总。
public enum TurnSettlement {
  /// 返回给定用户回合是否允许渲染文件改动卡片与 `Worked for` 收尾栏。
  public static func allowsClosingItems(
    in entries: ArraySlice<ThreadEntry>,
    runState: TurnRunState
  ) -> Bool {
    if runState == .running { return false }
    guard let lastEndIndex = entries.lastIndex(where: isTurnEnd) else { return false }
    let afterEnd = entries[entries.index(after: lastEndIndex)...]
    if afterEnd.contains(where: isOngoingActivity) { return false }
    if runState == .waitingBackground, afterEnd.contains(where: isContinuationActivity) {
      return false
    }
    return true
  }

  private static func isTurnEnd(_ entry: ThreadEntry) -> Bool {
    if case .turnEnd = entry { return true }
    return false
  }

  /// 在 `turn_end` 之后仍处于进行中、待审批或流式输出状态的条目。
  private static func isOngoingActivity(_ entry: ThreadEntry) -> Bool {
    switch entry {
    case .tool(let tool):
      return tool.status == .pending || tool.status == .inProgress || tool.permission != nil
    case .thought(let thought):
      return thought.streaming
    case .agent(let agent):
      return agent.streaming
    case .sshAccess(let access):
      return access.outcome == nil
    case .sshExec(let exec):
      return exec.phase != .settled
    default:
      return false
    }
  }

  /// 在 `turn_end` 之后开启的新工作步骤或新回复。
  private static func isContinuationActivity(_ entry: ThreadEntry) -> Bool {
    switch entry {
    case .tool, .thought, .agent, .subagent, .compaction:
      return true
    case .memory(let memory):
      return memory.layer == .project
    default:
      return false
    }
  }
}

/// A thread's entries in order, split into turns at the entries that start one, with the rows and
/// the facts made of each turn kept until one of its entries changes: a batch that changes the
/// running turn makes that turn again, not the whole thread. The first turns can wait for their
/// rows, read for their facts alone.
public struct ThreadTurns<Row, Facts> {
  public struct Turn {
    /// Where the turn's entries lie in `entries`, and its rows in `rows`, where none are while the
    /// turn waits for them.
    public fileprivate(set) var entries: Range<Int>
    public fileprivate(set) var rows: Range<Int>
    public let facts: Facts
  }

  public private(set) var entries: [ThreadEntry] = []
  public private(set) var rows: [Row] = []
  public private(set) var turns: [Turn] = []
  /// How many of the first turns wait for their rows, which `makeRows` makes.
  public private(set) var waiting = 0
  /// 最后一个回合当前构建时所使用的运行状态；变化时仅重建末尾回合。
  public private(set) var lastTurnRunState: TurnRunState = .idle
  /// Each entry's place in `entries`, by its id.
  private var places: [String: Int] = [:]
  private let starts: (ThreadEntry) -> Bool
  private let make: (ArraySlice<ThreadEntry>, TurnRunState) -> (rows: [Row], facts: Facts)
  private let facts: ((ArraySlice<ThreadEntry>) -> Facts)?

  /// `starts` says whether an entry starts a turn; the first entry always does. `make` makes a
  /// turn's rows and facts from its entries alone, and `facts` its facts alone, for a turn that
  /// waits for its rows.
  public init(
    starts: @escaping (ThreadEntry) -> Bool, make: @escaping (ArraySlice<ThreadEntry>) -> (rows: [Row], facts: Facts),
    facts: ((ArraySlice<ThreadEntry>) -> Facts)? = nil
  ) {
    self.starts = starts
    self.make = { entries, _ in make(entries) }
    self.facts = facts
  }

  /// 支持感知回合运行态的构造器：仅最后一个回合会收到 `lastTurnRunState`，更早的历史回合固定为 `.idle`。
  public init(
    starts: @escaping (ThreadEntry) -> Bool,
    make: @escaping (ArraySlice<ThreadEntry>, TurnRunState) -> (rows: [Row], facts: Facts),
    facts: ((ArraySlice<ThreadEntry>) -> Facts)? = nil
  ) {
    self.starts = starts
    self.make = make
    self.facts = facts
  }

  /// Reads the thread's entries again as a whole, as after a snapshot or an earlier page: a turn
  /// whose entries are as they were keeps its rows and facts. With `rowsForLast`, only the turns
  /// that hold that many of the latest entries get their rows, and those before them wait; without
  /// it, every turn gets them. False when no entry changed and no row was made.
  @discardableResult
  public mutating func read(
    _ thread: ThreadState?, rowsForLast latest: Int? = nil, lastTurnRunState: TurnRunState = .idle
  ) -> Bool {
    let next = thread?.entries ?? []
    if next == entries {
      var changed = false
      if latest == nil, waiting > 0 {
        makeRows()
        changed = true
      }
      if lastTurnRunState != self.lastTurnRunState {
        self.lastTurnRunState = lastTurnRunState
        if !turns.isEmpty, turns.count > waiting {
          remake(turns.count - 1)
          changed = true
        }
      }
      return changed
    }
    let previousRunState = self.lastTurnRunState
    let previousCount = turns.count
    var kept: [String: (turn: Turn, rows: Bool, runState: TurnRunState)] = [:]
    for (index, turn) in turns.enumerated() {
      let state = runState(forTurn: index, count: previousCount, lastState: previousRunState)
      kept[entries[turn.entries.lowerBound].id] = (turn, index >= waiting, state)
    }
    let before = (entries: entries, rows: rows)
    entries = next
    places = Dictionary(next.indices.map { (next[$0].id, $0) }, uniquingKeysWith: { _, last in last })
    rows = []
    turns = []
    waiting = 0
    self.lastTurnRunState = lastTurnRunState
    let ranges = split(from: 0)
    var firstWithRows = 0
    if let latest, facts != nil {
      let start = max(0, next.count - latest)
      firstWithRows = ranges.lastIndex { $0.lowerBound <= start } ?? 0
    }
    for (index, range) in ranges.enumerated() {
      let targetState = runState(forTurn: index, count: ranges.count, lastState: lastTurnRunState)
      let was = kept[next[range.lowerBound].id].flatMap { was in
        was.turn.entries.count == range.count && before.entries[was.turn.entries].elementsEqual(next[range])
          ? was : nil
      }
      if index < firstWithRows, let facts {
        turns.append(Turn(entries: range, rows: 0..<0, facts: was?.turn.facts ?? facts(next[range])))
        waiting += 1
      } else if let was, was.rows, was.runState == targetState {
        append(range, rows: before.rows[was.turn.rows], facts: was.turn.facts)
      } else {
        let made = make(next[range], targetState)
        append(range, rows: made.rows[...], facts: made.facts)
      }
    }
    return true
  }

  /// Makes the rows of the latest `count` turns still waiting for them, all of them by default, and
  /// puts them before the rows there.
  public mutating func makeRows(turns count: Int = .max) {
    let first = waiting - min(count, waiting)
    guard first < waiting else { return }
    var made: [Row] = []
    for index in first..<waiting {
      let turn = turns[index]
      let state = runState(forTurn: index, count: turns.count, lastState: lastTurnRunState)
      let result = make(entries[turn.entries], state)
      turns[index] = Turn(entries: turn.entries, rows: made.count..<made.count + result.rows.count, facts: result.facts)
      made += result.rows
    }
    rows.insert(contentsOf: made, at: 0)
    for index in waiting..<turns.count {
      turns[index].rows = turns[index].rows.lowerBound + made.count..<turns[index].rows.upperBound + made.count
    }
    waiting = first
  }

  /// Takes the entries a batch changed, by id, and those it added at the end of the thread, and
  /// makes again only the turns they are in without forcing earlier waiting turns to build rows.
  /// False when no entry changed and no turn was updated.
  @discardableResult
  public mutating func update(
    _ thread: ThreadState, changed ids: some Sequence<String>, lastTurnRunState: TurnRunState = .idle
  ) -> Bool {
    let count = entries.count
    let preservedLatest: Int? =
      waiting > 0 && waiting <= turns.count
      ? max(1, count - turns[waiting - 1].entries.upperBound)
      : nil
    guard thread.order.count >= count else {
      return read(thread, rowsForLast: preservedLatest, lastTurnRunState: lastTurnRunState)
    }
    // The first turn split again from its start to the end, and the turns made again in place.
    var from: Int?
    var remade: Set<Int> = []
    var changed = false
    for id in ids {
      guard let at = places[id], at < count else { continue }
      guard let entry = thread.byId[id] else {
        return read(thread, rowsForLast: preservedLatest, lastTurnRunState: lastTurnRunState)
      }
      guard entry != entries[at] else { continue }
      changed = true
      let turn = turnIndex(at)
      // A turn that starts or stops here moves where the one before it ends.
      if starts(entry) != starts(entries[at]) {
        from = min(from ?? turn, max(0, turn - 1))
      } else {
        remade.insert(turn)
      }
      entries[at] = entry
    }
    if thread.order.count > count {
      for id in thread.order[count...] {
        guard let entry = thread.byId[id] else {
          return read(thread, rowsForLast: preservedLatest, lastTurnRunState: lastTurnRunState)
        }
        places[id] = entries.count
        entries.append(entry)
      }
      changed = true
      // The last turn takes the new entries, which may start turns of their own.
      from = min(from ?? max(0, turns.count - 1), max(0, turns.count - 1))
    }
    let runStateChanged = lastTurnRunState != self.lastTurnRunState
    self.lastTurnRunState = lastTurnRunState
    if runStateChanged, !turns.isEmpty, turns.count > waiting {
      remade.insert(turns.count - 1)
      changed = true
    }
    guard changed else { return false }
    let end = from ?? turns.count
    for index in remade.sorted() where index < end { remake(index) }
    if let from {
      if from < waiting { waiting = from }
      resplit(from)
    }
    return true
  }

  /// Makes a turn again over the same entries, moving the rows of the turns after it. A waiting
  /// turn refreshes only its facts so streaming patches never force eager historical row builds.
  private mutating func remake(_ index: Int) {
    let turn = turns[index]
    if index < waiting, let facts {
      turns[index] = Turn(entries: turn.entries, rows: 0..<0, facts: facts(entries[turn.entries]))
      return
    }
    let state = runState(forTurn: index, count: turns.count, lastState: lastTurnRunState)
    let made = make(entries[turn.entries], state)
    rows.replaceSubrange(turn.rows, with: made.rows)
    let moved = made.rows.count - turn.rows.count
    turns[index] = Turn(
      entries: turn.entries, rows: turn.rows.lowerBound..<turn.rows.lowerBound + made.rows.count, facts: made.facts)
    guard moved != 0 else { return }
    for later in turns.indices.dropFirst(index + 1) {
      turns[later].rows = turns[later].rows.lowerBound + moved..<turns[later].rows.upperBound + moved
    }
  }

  /// Splits the entries again from the start of turn `index` to the end, making each turn there.
  private mutating func resplit(_ index: Int) {
    let start = index < turns.count ? turns[index].entries.lowerBound : 0
    let rowStart = index < turns.count ? turns[index].rows.lowerBound : 0
    turns.removeSubrange(min(index, turns.count)...)
    rows.removeSubrange(rowStart...)
    let ranges = split(from: start)
    for (offset, range) in ranges.enumerated() {
      let state = offset == ranges.count - 1 ? lastTurnRunState : .idle
      let made = make(entries[range], state)
      append(range, rows: made.rows[...], facts: made.facts)
    }
  }

  private func runState(forTurn index: Int, count: Int, lastState: TurnRunState) -> TurnRunState {
    index == count - 1 ? lastState : .idle
  }

  private mutating func append(_ range: Range<Int>, rows made: ArraySlice<Row>, facts: Facts) {
    let first = rows.count
    rows.append(contentsOf: made)
    turns.append(Turn(entries: range, rows: first..<rows.count, facts: facts))
  }

  /// The turns from `start` to the end of the entries, each from an entry that starts one.
  private func split(from start: Int) -> [Range<Int>] {
    guard start < entries.count else { return [] }
    var ranges: [Range<Int>] = []
    var first = start
    for at in entries.indices.dropFirst(start + 1) where starts(entries[at]) {
      ranges.append(first..<at)
      first = at
    }
    ranges.append(first..<entries.count)
    return ranges
  }

  /// The turn holding the entry at `at`.
  private func turnIndex(_ at: Int) -> Int {
    var low = 0
    var high = turns.count - 1
    while low < high {
      let middle = (low + high + 1) / 2
      if turns[middle].entries.lowerBound <= at { low = middle } else { high = middle - 1 }
    }
    return low
  }
}
