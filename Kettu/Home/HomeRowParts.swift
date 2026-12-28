import KettuKit
import SwiftUI

/// The measures of Home's list. Nothing a finger can tap is under 44, a Bot stands clearly above a
/// session, and the names line up in two columns: 50 for computers and projects, 76 for Bots and
/// sessions.
enum HomeSize {
  static let bot: CGFloat = 68
  static let face: CGFloat = 48
  static let row: CGFloat = 44
  static let part: CGFloat = 36
  static let edge: CGFloat = 16
  /// A project's or a computer's mark, 24 wide.
  static let mark: CGFloat = 24
  /// Where the sessions of a project start.
  static let session: CGFloat = 50
  /// Where the work sessions under a Bot's row in a project start: at the Bot's name.
  static let work: CGFloat = 77
  /// Where a Bot's chats start.
  static let chat: CGFloat = 66
}

/// The one mark at a row's end.
enum HomeRowEnd: Equatable {
  case none
  case waits
  case runs(live: Bool, step: String?)
  case limitWait(String, spoken: String)
  case limitStopped
  case failed(Bool)
  case done
  case unread
  case time(String)
  case pull(PullRequestRef, unread: Bool)

  @MainActor
  static func of(_ node: HomeNode, run: RunLine?, rolledUp: Bool = true) -> HomeRowEnd {
    let waits = rolledUp ? node.needsYou : (node.ownWaits || node.askingSubagent != nil)
    if waits { return .waits }
    if let task = node.task, task.status == .running {
      return task.error ? .failed(false) : .time(task.at.map { "\($0)/\(task.steps.count)" } ?? "")
    }
    let runs = rolledUp ? (HomeGroup(node) == .running) : (node.ownRuns || node.allSubagents.contains(where: \.working))
    if runs {
      return .runs(live: node.host.state.isConnected, step: run?.plan.map { "\($0.number)/\($0.total)" })
    }
    if let session = node.session, let limitState = limitEnd(for: session, host: node.host) {
      return limitState
    }
    switch node.session.flatMap(RowEnding.init) {
    case .limit?: return .failed(true)
    case .failed?: return .failed(false)
    default: break
    }
    let unseen = rolledUp ? node.core.hasUnread : node.unseen
    if let pull = node.session?.pr { return .pull(pull, unread: unseen) }
    if unseen { return .unread }
    return node.updatedAt > 0 ? .time(RelativeTime.brief(node.host.clock.local(node.updatedAt))) : .none
  }

  @MainActor
  static func of(_ child: HomeChild, host: HostModel, run: RunLine?) -> HomeRowEnd {
    if child.waits { return .waits }
    if case .step(let step, _) = child.kind, step.state == .needsYou { return .waits }
    if child.running {
      return .runs(live: host.state.isConnected, step: run?.plan.map { "\($0.number)/\($0.total)" })
    }
    if let session = child.session, let limitState = limitEnd(for: session, host: host) {
      return limitState
    }
    switch child.session.flatMap(RowEnding.init) {
    case .limit?: return .failed(true)
    case .failed?: return .failed(false)
    default: break
    }
    if case .step(let step, let session) = child.kind {
      switch step.state {
      case .error: return .failed(false)
      case .done:
        if session?.attention == .unread { return .unread }
        return .done
      default: break
      }
    }
    let unseen = child.session?.attention == .unread
    if let pull = child.session?.pr { return .pull(pull, unread: unseen) }
    if unseen { return .unread }
    return child.updatedAt > 0 ? .time(RelativeTime.brief(host.clock.local(child.updatedAt))) : .none
  }

  /// Quota-exhausted wait/stop badge for hosts reporting `lastTurn.continuesAt` (number or null).
  /// Older hosts omit `continuesAt` (`continueSchedule == nil`), returning nil to keep "Limit".
  @MainActor
  static func limitEnd(for session: SessionSummary, host: HostModel) -> HomeRowEnd? {
    guard !session.working,
      session.status == .ready || session.status == .closed,
      let turn = session.lastTurn,
      turn.isQuotaLimit,
      let schedule = turn.continueSchedule
    else { return nil }

    let now = Date.now.timeIntervalSince1970 * 1000
    switch schedule {
    case .at(let ms):
      let localMs = host.clock.local(ms)
      guard localMs > now else { return nil }
      let isToday = Calendar.current.isDateInToday(UsageFormat.date(localMs))
      let display: String =
        if isToday {
          String(localized: "Continues \(UsageFormat.clock(localMs))")
        } else {
          String(localized: "Continues on \(UsageFormat.resetShort(localMs))")
        }
      let fullTime = UsageFormat.reset(localMs)
      let spoken: String =
        if let by = turn.continuesBy, by != session.agentId {
          String(localized: "\(host.agentName(by)) continues at \(fullTime)")
        } else {
          String(localized: "Continues at \(fullTime)")
        }
      return .limitWait(display, spoken: spoken)
    case .stopped:
      let resetsAt = turn.limit?.resetsAt ?? turn.retryAt
      if let resetsAt, host.clock.local(resetsAt) <= now { return nil }
      return .limitStopped
    }
  }
}

struct HomeRowEndView: View {
  let end: HomeRowEnd

  init(_ end: HomeRowEnd) { self.end = end }

  var body: some View {
    Group {
      switch end {
      case .none: EmptyView()
      case .waits: WaitDot(size: 9, still: true).frame(width: 18).accessibilityLabel("Needs you")
      case .runs(let live, let step):
        HStack(spacing: 6) {
          if let step { Text(verbatim: step).foregroundStyle(Palette.ink3) }
          DotMatrix(phase: .chase, size: 14, tint: Palette.attDot, live: live).frame(width: 18)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Running")
      case .limitWait(let text, let spoken):
        Text(verbatim: text)
          .foregroundStyle(Palette.ink2)
          .accessibilityLabel(Text(verbatim: spoken))
      case .limitStopped:
        Text(LocalizedStringResource("atLimit.home.stopped", defaultValue: "Stopped"))
          .fontWeight(.medium)
          .foregroundStyle(Palette.warning)
      case .failed(let limited):
        Text(limited ? "Limit" : "Failed").fontWeight(.medium).foregroundStyle(Palette.danger)
      case .done:
        Image(icon: .check)
          .font(Typography.icon(13, .semibold))
          .foregroundStyle(Palette.success)
          .frame(width: 18)
          .accessibilityLabel("Done")
      case .unread: unread
      case .time(let text): Text(verbatim: text).foregroundStyle(Palette.ink3)
      case .pull(let pull, let unseen):
        HStack(spacing: 6) {
          HStack(spacing: 3) {
            Image(icon: .pr).font(Typography.icon(15))
            Text(verbatim: String(pull.number))
          }
          .foregroundStyle(Self.color(pull.state))
          .accessibilityElement(children: .ignore)
          .accessibilityLabel("Pull request #\(String(pull.number))")
          if unseen { unread }
        }
      }
    }
    .font(Typography.scaled(15, relativeTo: .subheadline))
    .monospacedDigit()
    .lineLimit(1)
    .fixedSize()
  }

  private var unread: some View {
    Circle().fill(Palette.control).frame(width: 8, height: 8).frame(width: 18).accessibilityLabel("Unread")
  }

  static func color(_ state: String) -> Color {
    switch state {
    case "merged": Palette.ghMerged
    case "closed": Palette.ghClosed
    case "draft": Palette.ghDraft
    default: Palette.ghOpen
    }
  }
}

extension RelativeTime {
  /// The shortest a row can say it: "Now", "4m", "3h", "2d", then the day.
  static func brief(_ ms: Double, now: Date = .now) -> String {
    guard ms.isFinite else { return "" }
    let date = Date(timeIntervalSince1970: ms / 1000)
    let seconds = now.timeIntervalSince(date)
    guard seconds.isFinite else { return "" }
    if seconds < 60 { return String(localized: "Now") }
    if seconds < 3600 { return String(localized: "\(Int(seconds / 60))m") }
    if seconds < 86_400 { return String(localized: "\(Int(seconds / 3600))h") }
    if seconds < 7 * 86_400 { return String(localized: "\(Int(seconds / 86_400))d") }
    return date.formatted(.dateTime.month(.abbreviated).day())
  }
}

/// A row of Home: its height, its indent, dimmed while its computer is away, and the wash under it
/// when it is the one open beside the list.
struct HomeRowFrame: ViewModifier {
  var height = HomeSize.row
  var leading = HomeSize.edge
  var dim = false
  var selected = false

  func body(content: Content) -> some View {
    content
      .frame(maxWidth: .infinity, alignment: .leading)
      .frame(minHeight: height)
      .padding(.leading, leading)
      .padding(.trailing, HomeSize.edge)
      .grayscale(dim ? 1 : 0)
      .opacity(dim ? 0.62 : 1)
      .background {
        if selected {
          RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.selected).padding(.horizontal, 6)
        }
      }
      .contentShape(Rectangle())
  }
}

extension View {
  func homeRow(
    _ height: CGFloat = HomeSize.row, leading: CGFloat = HomeSize.edge, dim: Bool = false, selected: Bool = false
  ) -> some View {
    modifier(HomeRowFrame(height: height, leading: leading, dim: dim, selected: selected))
  }
}

/// A computer's heading, which stays at the top while its rows scroll. A tap folds the computer
/// away, and then it says what waits and what runs there.
struct HomeComputerHeader: View {
  let host: HostModel
  let folded: Bool
  let first: Bool
  let waiting: Int
  let running: Int
  /// Its state stands in a row of its own under the heading, which then folds nothing.
  var stateBelow = false
  /// True when the enclosing section header attaches a native `UIContextMenuInteraction`.
  var hasHeaderContextMenu = false
  let toggle: () -> Void
  @Environment(AppModel.self) private var app

  var body: some View {
    HStack(spacing: 0) {
      Button(action: toggle) {
        HStack(spacing: 10) {
          HostIcon(host.info, size: 18, relativeTo: .callout).frame(width: HomeSize.mark)
          Text(verbatim: host.displayName).font(Typography.scaled(16, .semibold, relativeTo: .callout)).lineLimit(1)
          Spacer(minLength: 8)
          if folded {
            counts
            Image(icon: .chevronRight).font(Typography.icon(13)).foregroundStyle(Palette.faint).frame(width: 18)
          } else if !stateBelow {
            way
          }
        }
        .foregroundStyle(host.isOffline ? Palette.ink3 : Palette.ink)
        .frame(minHeight: HomeSize.row)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityElement(children: .combine)
      .accessibilityAddTraits(.isHeader)
      .accessibilityHint(
        stateBelow
          ? Text(verbatim: "") : folded ? Text("Double-tap to expand") : Text("Double-tap to collapse"))
      if !folded, host.state.isConnected {
        PopButton(items: { HomeAdd.items(on: host, app: app, named: true) }) {
          Image(icon: .plus).font(Typography.icon(17)).foregroundStyle(Palette.ink3)
            .frame(width: 44, height: HomeSize.row).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.trailing, -13)
        .accessibilityLabel("Add to \(host.displayName)")
      }
    }
    .padding(.horizontal, HomeSize.edge)
    .contextMenu(
      hasHeaderContextMenu
        ? nil
        : ContextMenu {
          Button {
            app.pickComputer(host.id)
          } label: {
            Label("Show only \(host.displayName)", image: .filter)
          }
          Button {
            app.open(.host(host.id))
          } label: {
            Label("Open \(host.displayName)", image: .laptop)
          }
        }
    )
    .overlay(alignment: .top) {
      if !first { Palette.line.frame(height: 0.5).padding(.horizontal, HomeSize.edge) }
    }
    .padding(.top, first ? 0 : 6)
  }

  private var counts: some View {
    HStack(spacing: 5) {
      if waiting > 0 {
        WaitDot(size: 9, still: true).frame(width: 18)
        Text(waiting, format: .number)
      }
      if running > 0 {
        DotMatrix(phase: .chase, size: 14, tint: Palette.attDot, live: host.state.isConnected).frame(width: 18)
          .padding(.leading, waiting > 0 ? 6 : 0)
        Text(running, format: .number)
      }
    }
    .font(Typography.scaled(15, relativeTo: .subheadline)).monospacedDigit().foregroundStyle(Palette.ink2)
    .padding(.trailing, 6)
  }

  private var way: some View {
    HStack(spacing: 5) {
      if host.signal.isBusy {
        ProgressView().controlSize(.mini)
      } else if !host.isOffline || host.needsKettuUpdate {
        ComputerDot(host: host, size: 6)
      }
      Text(verbatim: host.compactHeaderConnection())
        .foregroundStyle(host.needsKettuUpdate ? Palette.warning : Palette.ink3)
        .lineLimit(1)
    }
    .font(Typography.scaled(15, relativeTo: .subheadline))
  }
}

/// Home's Pinned section heading: matches `HomeComputerHeader` in by-computer mode and
/// `HomePartHeader` in flat / single-computer mode, with item count and fold state.
struct HomePinnedHeader: View {
  let count: Int
  let folded: Bool
  let byComputer: Bool
  let waiting: Int
  let running: Int
  let toggle: () -> Void

  var body: some View {
    Button(action: toggle) {
      HStack(spacing: byComputer ? 10 : 8) {
        if byComputer {
          Image(icon: .pin).font(Typography.icon(18)).frame(width: HomeSize.mark)
          Text("Pinned").font(Typography.scaled(16, .semibold, relativeTo: .callout))
        } else {
          Text("Pinned").font(Typography.scaled(15, .medium, relativeTo: .subheadline))
        }
        Text(count, format: .number)
          .font(Typography.scaled(15, relativeTo: .subheadline))
          .monospacedDigit()
          .foregroundStyle(Palette.faint)
        Spacer(minLength: 8)
        if folded {
          HStack(spacing: 5) {
            if waiting > 0 {
              WaitDot(size: 9, still: true).frame(width: 18)
              Text(waiting, format: .number)
            }
            if running > 0 {
              DotMatrix(phase: .chase, size: 14, tint: Palette.attDot, live: true).frame(width: 18)
                .padding(.leading, waiting > 0 ? 6 : 0)
              Text(running, format: .number)
            }
          }
          .font(Typography.scaled(15, relativeTo: .subheadline)).monospacedDigit().foregroundStyle(Palette.ink2)
          .padding(.trailing, 6)
          Image(icon: .chevronRight).font(Typography.icon(13)).foregroundStyle(Palette.faint).frame(width: 18)
        }
      }
      .foregroundStyle(byComputer ? Palette.ink : Palette.ink3)
      .frame(minHeight: byComputer ? HomeSize.row : HomeSize.part)
      .padding(.horizontal, HomeSize.edge)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isHeader)
    .accessibilityHint(folded ? Text("Double-tap to expand") : Text("Double-tap to collapse"))
  }
}

/// A part's heading in a list without computer headings, such as Bots or Projects, with what adds
/// to it on the computer shown, or on one of several.
struct HomePartHeader: View {
  let title: Text
  var count: Int? = nil
  var hosts: [HostModel] = []
  var add: (HostModel) -> Void = { _ in }

  var body: some View {
    HStack(spacing: 8) {
      title.font(Typography.scaled(15, .medium, relativeTo: .subheadline)).foregroundStyle(Palette.ink3)
        .accessibilityAddTraits(.isHeader)
      if let count, count > 0 {
        Text(count, format: .number)
          .font(Typography.scaled(15, relativeTo: .subheadline))
          .monospacedDigit()
          .foregroundStyle(Palette.faint)
      }
      Spacer(minLength: 8)
      if !hosts.isEmpty {
        PopButton(
          items: {
            hosts.map { host in
              .row(host.displayName, art: HostIcon(host.info, size: 16, relativeTo: .callout)) { add(host) }
            }
          },
          primary: hosts.count == 1 ? { add(hosts[0]) } : nil
        ) {
          Image(icon: .plus).font(Typography.icon(17)).foregroundStyle(Palette.ink3)
            .frame(width: 44, height: HomeSize.part).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.trailing, -13)
        .accessibilityLabel(Text("Add"))
      }
    }
    .frame(minHeight: HomeSize.part)
    .padding(.horizontal, HomeSize.edge)
  }
}

/// What a computer's plus offers.
enum HomeAdd {
  static func items(on host: HostModel, app: AppModel, named: Bool) -> [PopItem] {
    var items: [PopItem] = named ? [.head(String(localized: "On \(host.displayName)"))] : []
    items.append(
      .row(String(localized: "New Bot…"), icon: .bot) { app.open(.newBot(NewBotRoute(hostId: host.id))) })
    items.append(
      .row(String(localized: "Open project…"), icon: .folderAdd) {
        app.addingProject = AddProjectTarget(hostId: host.id)
      })
    return items
  }
}

/// Opening a project on a computer, over the page in front.
struct AddProjectTarget: Identifiable, Hashable {
  let hostId: String
  var id: String { hostId }
}

/// A line above the list that says what is in the way or what the list is narrowed to.
struct HomeNotice: View {
  let icon: ImageResource
  let text: Text
  var note: Text?
  var button: (title: Text, action: () -> Void)?
  /// What the button asked for is under way.
  var busy = false
  var lines = 1

  var body: some View {
    HStack(spacing: 10) {
      Image(icon: icon).font(Typography.icon(18)).frame(width: HomeSize.mark)
      text.font(Typography.scaled(15, .medium, relativeTo: .subheadline)).lineLimit(lines)
      Spacer(minLength: 8)
      if let note { note.font(Typography.facts).foregroundStyle(Palette.ink3) }
      if let button {
        Button(action: button.action) { button.title }.buttonStyle(.secondary(.small))
          .opacity(busy ? 0 : 1)
          .disabled(busy)
          .overlay { if busy { ProgressView().controlSize(.small).accessibilityHidden(true) } }
      }
    }
    .lineLimit(1)
    .foregroundStyle(Palette.ink2)
    .homeRow()
  }
}

/// A computer that could not be reached and whose lists this device never had: its heading, and
/// under it how it stands, in the picker's words, with Retry.
struct HomeMissedComputer: View {
  let host: HostModel
  let first: Bool

  var body: some View {
    HomeComputerHeader(host: host, folded: false, first: first, waiting: 0, running: 0, stateBelow: true) {}
      .plainRow()
    HomeNotice(
      icon: .wifiOff, text: Text(verbatim: host.pickerConnection()), button: (Text("Retry"), { host.retry() }),
      lines: 4
    )
    .plainRow()
  }
}

/// Which of a connected computer's lists could not be read, with Retry.
struct ListGapNotice: View {
  let host: HostModel
  let missing: String
  /// Says which computer it is, where the place does not.
  var named = false

  /// Nil when nothing is missing, or nothing of the `lists` asked about.
  init?(_ host: HostModel, of lists: Set<HostList> = Set(HostList.allCases), named: Bool = false) {
    guard let missing = host.missing(of: lists) else { return nil }
    self.host = host
    self.missing = missing
    self.named = named
  }

  var body: some View {
    HomeNotice(
      icon: .alert,
      text: named ? Text("Couldn't load \(missing) from \(host.displayName)") : Text("Couldn't load \(missing)"),
      button: (Text("Retry"), { host.retry() }), busy: host.readingLists, lines: 4)
  }
}

extension HostModel {
  /// The lists this connection could not read, as they stand in "Couldn't load …".
  func missing(of lists: Set<HostList> = Set(HostList.allCases)) -> String? {
    guard state.isConnected, !gaps.isEmpty else { return nil }
    // The whole ones first, so "some" is only of what follows it.
    let names = [HostListGap.whole, .part].flatMap { gap in
      HostList.allCases.filter { list in
        // Without the agents, their options are no loss of their own.
        lists.contains(list) && gaps[list] == gap && !(list == .agentOptions && gaps[.agents] == .whole)
      }.map { $0.name(gap) }
    }
    return names.isEmpty ? nil : names.formatted(.list(type: .and))
  }
}

extension HostList {
  fileprivate func name(_ gap: HostListGap) -> String {
    switch (self, gap) {
    case (.sessions, .whole): String(localized: "sessions")
    case (.sessions, .part): String(localized: "some sessions")
    case (.projects, .whole): String(localized: "projects")
    case (.projects, .part): String(localized: "some projects")
    case (.agents, .whole): String(localized: "agents")
    case (.agents, .part): String(localized: "some agents")
    case (.agentOptions, .whole): String(localized: "agent options")
    case (.agentOptions, .part): String(localized: "some agent options")
    case (.tasks, .whole): String(localized: "tasks")
    case (.tasks, .part): String(localized: "some tasks")
    case (.bots, _): String(localized: "Bots")
    }
  }
}
