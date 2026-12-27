import KettuKit
import Observation
import SwiftUI

/// A request waiting in a session: a tool's permission, a question or a plan to approve, an
/// agent's first use of a mobile device, a change to Kettu's settings, or a use of a terminal or
/// tab the user opened.
enum PendingAsk {
  case tool(ToolEntry)
  case device(DeviceAccessEntry)
  case settings(SettingsChangeEntry)
  case routineChange(RoutineChangeEntry)
  case surface(SurfaceAccessEntry)
  case fileAccess(FileAccessEntry)
  case genui(GenUiEntry)
  case decision(DecisionEntry)

  /// The request in a thread's entries that waits, the latest first.
  static func latest(in entries: [ThreadEntry]) -> PendingAsk? {
    for entry in entries.reversed() {
      switch entry {
      case .tool(let tool) where tool.permission != nil && tool.permissionResult == nil: return .tool(tool)
      case .botWorkRequest(let work) where work.waits: return .tool(work.syntheticToolEntry)
      case .deviceAccess(let access) where access.decision == nil: return .device(access)
      case .settingsChange(let change) where change.asked && change.outcome == nil: return .settings(change)
      case .routineChange(let change) where change.outcome == nil: return .routineChange(change)
      case .surfaceAccess(let access) where access.decision == nil: return .surface(access)
      case .fileAccess(let access) where access.isWaitingTool: return .fileAccess(access)
      case .genui(let card) where card.status == .waiting: return .genui(card)
      case .decision(let entry) where entry.isBlockingWaiting: return .decision(entry)
      default: continue
      }
    }
    return nil
  }
}

/// A session whose request Home shows, with what changes when the request may have.
struct AskSource {
  let host: HostModel
  let sessionId: String
  let changedAt: Double
}

/// The requests waiting on Home and Overview Inbox, read for each waiting session, since the
/// session list says only how many there are.
@Observable
final class PendingAsks {
  /// Every waiting (non-calm) request of a session in thread order.
  private var allAsks: [SessionRef: [OpenRequest]] = [:]
  /// Per-entry waiting start timestamps (ms) from hosts that report `askedAt`.
  private var entryTimes: [SessionRef: [String: Double]] = [:]
  /// Latest waiting start timestamp per session, for fallback when an entry has none.
  private var times: [SessionRef: Double] = [:]
  /// Workflow suggestions waiting in each session.
  private var allSuggestions: [SessionRef: [KettuKit.WorkflowSuggestion]] = [:]

  /// Reads each waiting session again only once its key changed.
  @ObservationIgnored private let reader = RequestReader<SessionRef, Waiting>()
  /// Moves on as a page that shows the requests comes up, which reads them all again.
  private var visits = 0
  /// What a card hid as it was answered, until the requests are read again, to put back if the
  /// answer fails. Observed, so the request bar and Inbox drop a request the moment it is answered.
  private var hidden: [SessionRef: (asks: [OpenRequest], suggestions: [KettuKit.WorkflowSuggestion])] = [:]
  /// Per-entry optimistic hides so answering one request keeps sibling requests in the same session.
  private var hiddenEntries: [SessionRef: Set<String>] = [:]
  /// Why the last answer on a session's card or Inbox row failed, keyed by session and entry id.
  private var failures: [SessionRef: [String: String]] = [:]

  /// The requests answered on this device a moment ago, by their own ids, or their session's.
  @ObservationIgnored private var own = OwnAnswers()

  /// What is picked and written so far for the questions and plans on the card.
  @ObservationIgnored let drafts = RequestDrafts()

  /// All visible waiting requests for a session, excluding optimistically hidden entries.
  func asks(for host: HostModel, _ sessionId: String) -> [OpenRequest] {
    guard host.state.isConnected else { return [] }
    let ref = SessionRef(hostId: host.id, sessionId: sessionId)
    let hiddenIds = hiddenEntries[ref] ?? []
    return (allAsks[ref] ?? []).filter { !hiddenIds.contains($0.id) }
  }

  /// Returns one waiting request for a session; matches `entryId` when specified.
  func ask(_ host: HostModel, _ sessionId: String, entryId: String? = nil) -> OpenRequest? {
    let visible = asks(for: host, sessionId)
    if let entryId {
      return visible.first { $0.id == entryId }
    }
    return visible.first
  }

  /// When a session or a specific request entry began to wait, from hosts that say.
  func askedAt(_ host: HostModel, _ sessionId: String, entryId: String? = nil) -> Double? {
    let ref = SessionRef(hostId: host.id, sessionId: sessionId)
    if let entryId, let map = entryTimes[ref] {
      if let exact = map[entryId] { return exact }
      // `sshExec` / `sshRollout` append `:exec` / `:rollout` to the underlying entry id.
      if let base = entryId.split(separator: ":", maxSplits: 1).first.map(String.init), let time = map[base] {
        return time
      }
    }
    return times[ref]
  }

  /// All waiting workflow suggestions in a session.
  func suggestions(for host: HostModel, _ sessionId: String) -> [KettuKit.WorkflowSuggestion] {
    guard host.state.isConnected else { return [] }
    let ref = SessionRef(hostId: host.id, sessionId: sessionId)
    let hiddenIds = hiddenEntries[ref] ?? []
    return (allSuggestions[ref] ?? []).filter { !hiddenIds.contains($0.id) }
  }

  /// A workflow suggestion that waits in the session, from hosts that list them.
  func suggestion(_ host: HostModel, _ sessionId: String, id: String? = nil) -> KettuKit.WorkflowSuggestion? {
    let list = suggestions(for: host, sessionId)
    if let id { return list.first { $0.id == id } }
    return list.last
  }

  /// Changes whenever a waiting session or its host does, so the requests are read again.
  func key(_ sources: [AskSource]) -> String {
    sources.map { "\($0.host.id)/\($0.sessionId)/\(key($0))" }.joined(separator: ",")
  }

  private func key(_ source: AskSource) -> String {
    let key = source.host.requestRounds.key(
      source.sessionId, changedAt: source.changedAt, connected: source.host.state.isConnected)
    return "\(key)/\(visits)"
  }

  /// A page that shows the requests came up: they are read again, and what is shown stays meanwhile.
  func cameUp() { visits += 1 }

  /// Reads the requests of the sessions that changed since they were last read, a few at a time,
  /// and lets go of those of sessions that no longer wait.
  func refresh(_ sources: [AskSource]) async {
    let hosts = Dictionary(sources.map { (Self.ref($0), $0.host) }, uniquingKeysWith: { first, _ in first })
    await reader.refresh(
      sources.map { .init(place: Self.ref($0), key: key($0), connected: $0.host.state.isConnected) },
      read: { ref in
        guard let host = hosts[ref] else { return nil }
        return await Self.waiting(host, ref.sessionId)
      },
      take: { ref, result in
        switch result {
        case .read(let read): set(ref, read)
        case .nothing: set(ref, nil)
        case .failed:
          // What is shown stays, unless all of it was answered: the session's row then says that it
          // waits, without what for.
          let hiddenIds = hiddenEntries[ref] ?? []
          let left =
            (allAsks[ref] ?? []).contains { !hiddenIds.contains($0.id) }
            || (allSuggestions[ref] ?? []).contains { !hiddenIds.contains($0.id) }
          if !left { set(ref, nil) }
        }
      })
  }

  private static func ref(_ source: AskSource) -> SessionRef {
    SessionRef(hostId: source.host.id, sessionId: source.sessionId)
  }

  /// What a session's requests read as; nil when it no longer waits or could not be read.
  private func set(_ ref: SessionRef, _ read: Waiting?) {
    let list = read.map { OpenRequest.waiting(in: $0.entries).filter { !$0.calm } } ?? []
    let next: [OpenRequest]? = list.isEmpty ? nil : list
    if allAsks[ref] != next { allAsks[ref] = next }
    let nextEntryTimes = read?.entryTimes.isEmpty == false ? read?.entryTimes : nil
    if entryTimes[ref] != nextEntryTimes { entryTimes[ref] = nextEntryTimes }
    if times[ref] != read?.askedAt { times[ref] = read?.askedAt }
    let nextSuggestions = read?.suggestions.isEmpty == false ? read?.suggestions : nil
    if allSuggestions[ref] != nextSuggestions { allSuggestions[ref] = nextSuggestions }
    if hidden[ref] != nil { hidden[ref] = nil }
    if hiddenEntries[ref] != nil { hiddenEntries[ref] = nil }
    if let existingFailures = failures[ref] {
      let alive = Set(list.map(\.id))
      let kept = existingFailures.filter { alive.contains($0.key) }
      failures[ref] = kept.isEmpty ? nil : kept
    }
  }

  /// The session or entry was answered here and stays hidden until its session is read again.
  func answeredHere(_ host: HostModel, _ sessionId: String, entryId: String? = nil) -> Bool {
    let ref = SessionRef(hostId: host.id, sessionId: sessionId)
    if let entryId {
      return hiddenEntries[ref]?.contains(entryId) == true || hidden[ref] != nil
    }
    return hidden[ref] != nil
  }

  /// Whether an item that just went from a list was answered on this device. `itemId` and the items
  /// listed `now` may carry what they ask for after a tab, as `NeedItem.answersId` does: one still
  /// listed that asks for something else gave way by itself.
  func answeredHere(itemId: String, now items: [String] = []) -> Bool {
    let item = { (id: String) in id.prefix { $0 != "\t" } }
    let gone = item(itemId)
    if items.contains(where: { item($0) == gone }) { return false }
    let now = Date.now.timeIntervalSinceReferenceDate
    return gone.split(separator: "/").contains { own.has(String($0), at: now) }
  }

  /// A task's step was answered on this device.
  func answeredTask(_ taskId: String) { own.note(taskId, at: Date.now.timeIntervalSinceReferenceDate) }

  /// Hides the request at once; the session's next summary says what is still waiting.
  func answered(_ host: HostModel, _ sessionId: String, entryId: String? = nil) {
    own.note(entryId ?? sessionId, at: Date.now.timeIntervalSinceReferenceDate)
    let ref = SessionRef(hostId: host.id, sessionId: sessionId)
    reader.answered(ref)
    if let entryId {
      var ids = hiddenEntries[ref] ?? []
      ids.insert(entryId)
      hiddenEntries[ref] = ids
      failures[ref]?.removeValue(forKey: entryId)
      let remainingAsks = (allAsks[ref] ?? []).filter { !ids.contains($0.id) }
      let remainingSuggestions = (allSuggestions[ref] ?? []).filter { !ids.contains($0.id) }
      if remainingAsks.isEmpty && remainingSuggestions.isEmpty {
        hidden[ref] = (allAsks[ref] ?? [], allSuggestions[ref] ?? [])
      }
      return
    }
    hidden[ref] = (allAsks[ref] ?? [], allSuggestions[ref] ?? [])
    failures[ref] = nil
    allAsks[ref] = nil
    allSuggestions[ref] = nil
  }

  /// The answer did not go: the request it hid comes back at once, with why on its card or row.
  func answerFailed(_ host: HostModel, _ sessionId: String, entryId: String? = nil, _ words: String?) {
    own.forget(entryId ?? sessionId)
    // A read that ended while the answer was under way was not taken.
    host.requestsMayDiffer(sessionId)
    let ref = SessionRef(hostId: host.id, sessionId: sessionId)
    if let entryId {
      if var ids = hiddenEntries[ref] {
        ids.remove(entryId)
        hiddenEntries[ref] = ids.isEmpty ? nil : ids
      }
      if let kept = hidden.removeValue(forKey: ref), (allAsks[ref] ?? []).isEmpty,
        (allSuggestions[ref] ?? []).isEmpty
      {
        if !kept.asks.isEmpty { allAsks[ref] = kept.asks }
        if !kept.suggestions.isEmpty { allSuggestions[ref] = kept.suggestions }
      }
      if let words, let id = ask(host, sessionId, entryId: entryId)?.id ?? (entryId.isEmpty ? nil : entryId) {
        var map = failures[ref] ?? [:]
        map[id] = words
        failures[ref] = map
      }
      return
    }
    // Requests read again meanwhile say what waits better than what was hidden.
    if let kept = hidden.removeValue(forKey: ref), (allAsks[ref] ?? []).isEmpty,
      (allSuggestions[ref] ?? []).isEmpty
    {
      if !kept.asks.isEmpty { allAsks[ref] = kept.asks }
      if !kept.suggestions.isEmpty { allSuggestions[ref] = kept.suggestions }
    }
    if let words, let id = ask(host, sessionId)?.id {
      var map = failures[ref] ?? [:]
      map[id] = words
      failures[ref] = map
    }
  }

  /// Why answering the request the session's card or Inbox row shows failed, until answered again.
  func failure(_ host: HostModel, _ sessionId: String, entryId: String? = nil) -> String? {
    let ref = SessionRef(hostId: host.id, sessionId: sessionId)
    guard let id = ask(host, sessionId, entryId: entryId)?.id else { return nil }
    return failures[ref]?[id]
  }

  /// Answers a session's request on a card: it hides at once and comes back, with why, if the
  /// answer fails.
  func answerer(
    _ host: HostModel, _ sessionId: String, entryId: String? = nil, sent: @escaping @MainActor () -> Void = {}
  ) -> RequestAnswerer {
    RequestAnswerer(
      host: host, sessionId: sessionId,
      failed: { [weak self] in self?.answerFailed(host, sessionId, entryId: entryId, $0) },
      sent: { [weak self] in
        self?.answered(host, sessionId, entryId: entryId)
        sent()
      },
      gone: { [weak self] in
        // It was handled elsewhere, so what comes up in its place gets its pause.
        self?.own.forget(entryId ?? sessionId)
        host.app?.sayRequestsGone()
      })
  }

  private typealias Waiting = (
    entries: [ThreadEntry],
    entryTimes: [String: Double],
    askedAt: Double?,
    suggestions: [KettuKit.WorkflowSuggestion]
  )

  /// The session's entries that wait for an answer, when each began to wait and any waiting
  /// workflow suggestions; or its latest page on a host without a call for them.
  private static func waiting(_ host: HostModel, _ sessionId: String) async -> Waiting? {
    if host.reportsRunState {
      guard let read = try? await host.client.requests(sessionId) else { return nil }
      let entries: [ThreadEntry] = read.entries.map { ThreadEntry(json: $0) }
      let suggestions = read.suggestions ?? []
      let entryTimes = read.askedAt ?? [:]
      var times: [Double] = entries.compactMap { entry in entryTimes[entry.id] }
      times += suggestions.map(\.createdAt)
      return (entries, entryTimes, times.max(), suggestions)
    }
    guard let snapshot = try? await host.client.snapshot(sessionId),
      let thread = try? await ThreadState.reading(snapshot)
    else { return nil }
    return (thread.entries, [:], nil, [])
  }
}

/// The whole of the tasks Home shows more than a summary of: what one in Needs you waits for, and
/// the rounds of one whose steps hang open. Read again whenever the task's summary changes.
@Observable
final class TaskViews {
  private var views: [TaskRef: TaskView] = [:]

  func view(_ host: HostModel, _ taskId: String) -> TaskView? {
    views[TaskRef(hostId: host.id, taskId: taskId)]
  }

  func key(_ nodes: [HomeNode]) -> String {
    nodes.compactMap { node in
      node.task.map { "\(node.host.id)/\($0.id)/\($0.updatedAt)/\(node.host.state.isConnected)" }
    }
    .joined(separator: ",")
  }

  func refresh(_ nodes: [HomeNode]) async {
    var found: [TaskRef: TaskView] = [:]
    for node in nodes {
      guard let task = node.task else { continue }
      let ref = TaskRef(hostId: node.host.id, taskId: task.id)
      if node.host.state.isConnected, let view = try? await node.host.client.task(task.id) {
        found[ref] = view
      } else if let kept = views[ref] {
        found[ref] = kept
      }
    }
    views = found
  }
}
