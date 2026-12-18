import KettuKit
import Observation
import SwiftUI

/// The requests waiting for the user on every paired computer, whatever the computer scope: what
/// the bar over the tab bar and its sheet show, and what Home counts. Kept once for the whole app,
/// so every tab root reads the same ones.
@Observable
final class RequestStore {
  /// What each waiting session asks, read from its host.
  let asks = PendingAsks()
  /// What the tasks that wait for the user wait for.
  let views = TaskViews()
  /// Every computer's routines, for their runs that wait: a run's session is listed nowhere else.
  let routines = RoutinesStore()
  /// The sheet that answers them is open.
  var sheet = false
  /// Optional target item id to open the sheet on (e.g. tapped from Overview Inbox).
  var initialItemId: String?
  /// Optional Inbox filter applied to the sheet's paging order while opened from Inbox.
  var sheetFilter: InboxRequestCategory?
  /// How much room the bar takes at the bottom of a tab root, for what sits above it there.
  var barHeight: CGFloat = 0

  /// Opens the request sheet, optionally focused on one item and scoped to the active Inbox filter.
  func openSheet(on itemId: String? = nil, filter: InboxRequestCategory? = nil) {
    initialItemId = itemId
    sheetFilter = filter
    sheet = true
  }

  /// Every waiting request, newest first: below Home's parents that need the user, waiting Bot
  /// sessions, and routines' runs that wait, on `hosts` or every computer.
  func items(in app: AppModel, on hosts: [HostModel]? = nil) -> [NeedItem] {
    all(in: app, on: hosts ?? app.hosts).filter { item in
      guard case .task = item.kind else {
        return !asks.answeredHere(item.host, item.sessionId ?? "", entryId: item.entryId ?? item.suggestionId)
      }
      return true
    }
  }

  /// Items shown by `RequestSheet`, preserving Inbox order and active category filter if set.
  func sheetItems(in app: AppModel) -> [NeedItem] {
    let list = items(in: app)
    guard let filter = sheetFilter, filter != .all else { return list }
    return list.filter { $0.inboxKind(asks).matches(filter) }
  }

  private func all(in app: AppModel, on hosts: [HostModel]) -> [NeedItem] {
    let needsYou = hosts.flatMap(\.homeGroups.needsYou)
    // Bot work sessions are read-only; escalated requests are answered on the host's bot_main chat.
    let botWaiting = hosts.flatMap { host in host.waitingBotMainSessions.map { (host: host, summary: $0) } }
    let runs = RoutineNeeds.items(waitingRuns(on: hosts), asks: asks) { [weak app] ref in
      app?.open(.routineRun(ref))
    }
    return (NeedItem.items(needsYou, botWaiting: botWaiting, asks: asks) + runs).sorted { a, b in
      a.askedAt != b.askedAt ? a.askedAt > b.askedAt : a.id < b.id
    }
  }

  private func waitingRuns(on hosts: [HostModel]) -> [RoutineNeeds.Waiting] {
    RoutineNeeds.waiting(
      hosts.flatMap { host in (routines.lists[host.id]?.routines ?? []).map { (host, $0) } })
  }

  /// The view of the task a request waits on.
  func view(_ item: NeedItem) -> TaskView? {
    if case .task(let task) = item.kind { return views.view(item.host, task.id) }
    return nil
  }

  /// The sessions whose requests are read, answered ones too, so they come back once the host says
  /// they still wait.
  func sources(in app: AppModel) -> [AskSource] {
    let hosts = app.hosts
    var seen: Set<SessionRef> = []
    var sessions: [AskSource] = []

    func add(_ host: HostModel, _ summary: SessionSummary) {
      let ref = SessionRef(hostId: host.id, sessionId: summary.id)
      guard seen.insert(ref).inserted else { return }
      sessions.append(AskSource(host: host, sessionId: summary.id, changedAt: summary.updatedAt))
    }

    for node in hosts.flatMap(\.homeGroups.needsYou) {
      if case .session(let summary) = node.kind, summary.waits { add(node.host, summary) }
      for agent in node.subagents where agent.waits { add(node.host, agent) }
      for child in node.children {
        if let asking = child.asking { add(node.host, asking) }
      }
    }
    for host in hosts {
      for summary in host.waitingBotMainSessions { add(host, summary) }
    }
    for source in RoutineNeeds.sources(waitingRuns(on: hosts)) {
      let ref = SessionRef(hostId: source.host.id, sessionId: source.sessionId)
      if seen.insert(ref).inserted { sessions.append(source) }
    }
    return sessions
  }

  /// Takes the bar's measured room, ignoring the fractions a redraw jitters by.
  func room(_ height: CGFloat) {
    let height = GeometrySafety.nonNegativeFinite(height)
    if abs(height - barHeight) > 0.5 { barHeight = height }
  }

  /// The tasks that wait for the user, whose views say what for.
  func tasks(on hosts: [HostModel]) -> [HomeNode] {
    hosts.flatMap(\.homeGroups.needsYou).filter { $0.isTask && $0.ownWaits }
  }
}

extension AppModel {
  /// A tab's root is in front, with no page pushed over it, where the request bar shows.
  var tabRootInFront: Bool {
    if regular { return selection == nil && (paths[.sessions]?.isEmpty ?? true) }
    return paths[.sessions]?.isEmpty ?? true
  }

  /// Inbox list or detail page is currently in front, so waiting requests stay refreshed.
  var isOverviewInFront: Bool {
    let top: AppRoute? = (regular && selection != nil) ? nil : paths[.sessions]?.last
    switch top {
    case .overview, .inboxDetail: return true
    default: return false
    }
  }

  /// Changes whenever the visible route or split selection changes, used to dismiss RequestSheet on navigation.
  var navigationMarker: String {
    let activePath = paths[.sessions] ?? []
    let sel = selection.map { "\($0.hostId)/\($0.sessionId)" } ?? ""
    return "\(section)|\(sel)|\(activePath.count)|\(activePath.last.map { "\($0)" } ?? "")"
  }
}

/// Reads the waiting requests while the bar, Overview, or request sheet is on screen, and lets
/// them be while a session or another page is in front, so they do not hold up what was opened.
/// Routines are followed while Kettu is in front, since their runs start waiting on their own.
struct RequestReads: ViewModifier {
  @Environment(AppModel.self) private var app
  @Environment(\.scenePhase) private var phase

  func body(content: Content) -> some View {
    let store = app.requests
    let active = phase == .active
    let reading = active && (app.tabRootInFront || app.isOverviewInFront || store.sheet)
    let sources = reading ? store.sources(in: app) : []
    let tasks = reading ? store.tasks(on: app.hosts) : []
    let connected = active ? app.hosts.filter { $0.state.isConnected } : []
    content
      .task(id: reading ? store.asks.key(sources) : nil) {
        if reading { await store.asks.refresh(sources) }
      }
      .task(id: reading ? store.views.key(tasks) : nil) {
        if reading { await store.views.refresh(tasks) }
      }
      .task(id: connected.map(\.id).joined(separator: ",")) {
        await withTaskGroup(of: Void.self) { group in
          for host in connected {
            group.addTask { await store.routines.load(host) }
            group.addTask { await store.routines.follow(host) }
          }
        }
      }
  }
}
