import KettuKit
import Observation
import SwiftUI

// Sessions under a session: the ones its agent started with the session tools, the ones the user
// started from it with New sub-session, and its harness's own sub-agents. What the thread draws of
// them, and what their own threads say that the session list does not.

extension HostModel {
  /// The unarchived sub-agents a session started, oldest first.
  func subagents(of sessionId: String) -> [SessionSummary] {
    SessionSubagents.directSubagents(of: sessionId, in: summaries)
  }

  /// The unarchived user-originated sub-sessions hanging under a session, in tree order.
  func childSessions(of sessionId: String) -> [SessionSummary] {
    SessionSubagents.childSessions(of: sessionId, in: summaries)
  }

  /// What hangs under a session, as on the desktop's sidebar: its sub-sessions at any depth, a
  /// sub-agent's included, and its own sub-agents; oldest first, archived ones left out.
  func subSessionList(of sessionId: String) -> [SessionSummary] {
    let children = Dictionary(grouping: summaries.values.filter { $0.parentId != nil && $0.archivedAt == nil }) {
      $0.parentId ?? ""
    }
    var seen: Set<String> = [sessionId]
    func below(_ id: String) -> [SessionSummary] {
      (children[id] ?? []).flatMap { child -> [SessionSummary] in
        guard seen.insert(child.id).inserted else { return [] }
        return child.origin == .subagent ? below(child.id) : [child] + below(child.id)
      }
    }
    let own = (children[sessionId] ?? []).filter { $0.origin == .subagent }
    return (below(sessionId) + own).sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
  }
}

extension SessionSummary {
  /// It waits for the user to answer a request.
  var needsAnswer: Bool { attention == .permission || permissionCount > 0 }
  var endedInError: Bool { attention == .error || status == .failed }
}

// MARK: What their threads say

/// What a sub-session's own thread says, read from its snapshot: the mode it runs in, the request
/// it waits on, who sent its first message, its tool calls, the start of its last reply and its plan.
struct SubSessionDetail {
  /// Who sent its first message: the user, or a session whose agent started it.
  enum Opener: Equatable {
    case user
    case session(String)
  }

  var mode: String?
  var ask: PendingAsk?
  /// Known once the snapshot reaches the thread's start.
  var opener: Opener?
  /// Known once the snapshot holds the whole thread.
  var tools: Int?
  var result: String?
  var plan: PlanEntry?
  var turnStartedAt: Double?

  init(thread: ThreadState, whole: Bool) {
    let entries = thread.entries
    mode = thread.session.config.first { $0.category == .mode }?.valueName
    turnStartedAt = thread.session.turnStartedAt
    ask = PendingAsk.latest(in: entries)
    if whole {
      tools = entries.count { if case .tool = $0 { true } else { false } }
      for entry in entries {
        guard case .user(let first) = entry else { continue }
        opener = first.from.map { .session($0.sessionId) } ?? .user
        break
      }
    }
    for entry in entries.reversed() {
      if result == nil, case .agent(let reply) = entry, !reply.markdown.isEmpty { result = reply.markdown }
      if plan == nil, case .plan(let found) = entry { plan = found }
    }
  }
}

/// The details of the sub-sessions a page or a card shows, each read again once its summary changes.
@Observable
final class SubSessionDetails {
  private(set) var details: [String: SubSessionDetail] = [:]
  @ObservationIgnored private var readAt: [String: String] = [:]

  subscript(_ id: String) -> SubSessionDetail? { details[id] }

  /// Changes whenever one of them or their host does.
  static func key(_ host: HostModel, _ summaries: [SessionSummary]) -> String {
    "\(host.state.isConnected)|" + summaries.map(key).joined(separator: ",")
  }

  private static func key(_ summary: SessionSummary) -> String {
    "\(summary.id)/\(summary.updatedAt)/\(summary.status.rawValue)/\(summary.permissionCount)"
  }

  func refresh(_ host: HostModel, _ summaries: [SessionSummary]) async {
    guard host.state.isConnected else { return }
    for summary in summaries {
      let key = Self.key(summary)
      guard readAt[summary.id] != key, !Task.isCancelled else { continue }
      guard let snapshot = try? await host.client.snapshot(summary.id),
        let thread = try? ThreadState(snapshot: snapshot)
      else { continue }
      readAt[summary.id] = key
      details[summary.id] = SubSessionDetail(thread: thread, whole: snapshot.older == nil)
    }
  }

  /// Hides a request answered here at once; the session's next summary says what still waits.
  func answered(_ id: String) {
    details[id]?.ask = nil
  }

  /// Puts back a request whose answer did not go, unless it was read again meanwhile.
  func putBack(_ id: String, _ ask: PendingAsk) {
    if details[id] != nil, details[id]?.ask == nil { details[id]?.ask = ask }
  }
}

extension PendingAsk {
  /// A plain permission, which Deny and Allow once answer where it shows; a question or a plan
  /// is answered on the session's page.
  var plainTool: ToolEntry? {
    guard case .tool(let tool) = self, tool.permission?.questions == nil, tool.permission?.plan == nil,
      tool.permission?.options.contains(where: { $0.kind == .allowOnce }) == true
    else { return nil }
    return tool
  }

  /// What it asks, in one line: the command or the file for a tool, the question, the plan.
  func line(_ host: HostModel, _ summary: SessionSummary) -> Text {
    switch self {
    case .tool(let tool) where plainTool != nil:
      let subject = Text(verbatim: Self.subject(tool, projectPath: summary.projectPath))
        .font(Typography.mono(14, relativeTo: .subheadline))
      return tool.kind == .execute ? Text("Run \(subject)?") : Text("\(Text(tool.permissionTitle)) \(subject)")
    case .tool(let tool):
      if let question = tool.permission?.questions?.first?.question { return Text(question) }
      if tool.permission?.plan != nil { return Text("Plan ready") }
      return Text(tool.question ?? tool.title)
    case .device(let access):
      return Text("\(host.agentName(summary.agentId)) wants to use \(Text(access.deviceName).fontWeight(.semibold))")
    case .settings(let change):
      return Text("Change \(change.items.count) settings on \(host.displayName)")
    case .routineChange(let change):
      let name = Text(verbatim: change.routine.name).fontWeight(.semibold)
      switch change.action {
      case .create: return Text("Create routine \(name)")
      case .update: return Text("Change routine \(name)")
      case .delete: return Text("Delete routine \(name)")
      case .run: return Text("Run routine \(name)")
      }
    case .surface(let access):
      return Text("\(host.agentName(summary.agentId)) wants to use \(Text(access.targetName).fontWeight(.semibold))")
    case .fileAccess(let access):
      return Text(verbatim: access.shortSummary)
    case .genui(let card):
      return Text(verbatim: card.title)
    case .decision(let entry):
      return Text(verbatim: entry.title.isEmpty ? String(localized: "Decision") : entry.title)
    }
  }

  /// The command it runs, or the file it touches, named within the project.
  private static func subject(_ tool: ToolEntry, projectPath: String) -> String {
    if tool.kind != .execute, let path = tool.locations.first?.path {
      let root = projectPath.hasSuffix("/") ? projectPath : projectPath + "/"
      return path.hasPrefix(root) ? String(path.dropFirst(root.count)) : path
    }
    return tool.rawInput ?? tool.title
  }
}

/// Answers a plain permission of a session that is not the one on screen, as Home does; `failed`
/// puts the request back when the answer does not go.
@MainActor
func answerElsewhere(
  _ host: HostModel, sessionId: String, tool: ToolEntry, allow: Bool, done: @escaping () -> Void,
  failed: @escaping () -> Void
) {
  guard let requestId = tool.permission?.requestId,
    let option = tool.permission?.options.first(where: { $0.kind == (allow ? .allowOnce : .rejectOnce) })
      ?? (allow ? nil : tool.permission?.options.first { !$0.kind.allows })
  else { return }
  Task {
    if option.kind.allows, !(await AppLock.mayAllow()) { return }
    done()
    do {
      try await host.client.respondToPermission(sessionId, requestId: requestId, optionId: option.id)
    } catch let error as HostRequestError where error.answeredAlready || error.code == "not_found" {
    } catch {
      failed()
      host.actionError = host.words(for: error)
    }
  }
}

// MARK: The cards in the thread

/// A session the thread's agent started: the Started card for one it started with the session
/// tools, the sub-agent's card for one of its harness's own.
struct ThreadSessionCard: View {
  let entry: SubagentEntry
  let host: HostModel

  var body: some View {
    let summary = host.summary(entry.sessionId)
    if entry.startedSession || summary.map({ $0.origin != .subagent }) == true {
      StartedSessionCard(sessionId: entry.sessionId, host: host)
    } else {
      SubagentCard(entry: entry, host: host)
    }
  }
}

/// "Started" and the session's title, its agent, its state and the mode it runs in; the card opens
/// it. While it waits, the card says Needs approval, and a plain permission comes into the card
/// with Deny and Allow once; a question or a plan is answered on its page.
struct StartedSessionCard: View {
  let sessionId: String
  let host: HostModel
  @Environment(AppModel.self) private var app
  @State private var details = SubSessionDetails()
  @State private var answered = 0

  var body: some View {
    let summary = host.summary(sessionId)
    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
    let ask = summary.flatMap { $0.needsAnswer && host.state.isConnected ? details[$0.id]?.ask : nil }
    VStack(alignment: .leading, spacing: 0) {
      Button(action: open) {
        heading(summary)
      }
      .buttonStyle(.plain)
      .disabled(summary == nil)
      if let summary, let ask {
        CardRule()
        request(summary, ask)
      }
    }
    .sessionCard(attention: summary?.needsAnswer == true, in: shape)
    .sensoryFeedback(.success, trigger: answered)
    .task(id: summary.map { SubSessionDetails.key(host, [$0]) }) {
      // Its thread is read only for the request it waits on, never for the mode alone.
      if let summary, summary.needsAnswer { await details.refresh(host, [summary]) }
    }
  }

  private func open() {
    app.open(.session(SessionRef(hostId: host.id, sessionId: sessionId)))
  }

  private func heading(_ summary: SessionSummary?) -> some View {
    HStack(spacing: 11) {
      SessionCardMark {
        if let summary {
          AgentMark(summary.agentId, size: 17)
        } else {
          Image(icon: .chat).font(Typography.icon(15)).foregroundStyle(Palette.iconInk)
        }
      }
      VStack(alignment: .leading, spacing: 2) {
        Group {
          if let summary {
            Text(
              "\(Text("Started").fontWeight(.regular).foregroundStyle(Palette.threadMuted)) \(Text(verbatim: summary.shownTitle))"
            )
          } else {
            Text("Started a session")
          }
        }
        .threadFont(15, .medium, relativeTo: .subheadline)
        .foregroundStyle(Palette.threadInk)
        .lineLimit(1)
        if let summary { state(summary) }
      }
      Spacer(minLength: 2)
      if summary != nil {
        Image(icon: .chevronRight).font(Typography.icon(16)).foregroundStyle(Palette.threadFaint)
      }
    }
    .padding(.leading, 12)
    .padding(.trailing, 10)
    .padding(.vertical, 10)
    .contentShape(Rectangle())
  }

  /// "Running · Codex · Read-only"; the mode only from a thread this device already holds.
  private func state(_ summary: SessionSummary) -> some View {
    let running = summary.status.isRunning || summary.status == .starting
    var parts = [host.agentName(summary.agentId)]
    if let mode = details[summary.id]?.mode ?? host.loadedThread(summary.id).flatMap(Self.mode) { parts.append(mode) }
    return HStack(spacing: 6) {
      if summary.needsAnswer {
        NeedsApprovalTag()
      } else {
        SubSessionStateMark(summary: summary, size: 11)
        (summary.endedInError
          ? Text("Failed").foregroundStyle(Palette.dangerStrong) : running ? Text("Running") : Text("Done"))
        Text(verbatim: "·")
      }
      Text(verbatim: parts.joined(separator: " · ")).lineLimit(1)
    }
    .threadFont(13, relativeTo: .footnote)
    .foregroundStyle(Palette.threadMuted)
  }

  private static func mode(_ thread: ThreadState) -> String? {
    thread.session.config.first { $0.category == .mode }?.valueName
  }

  /// What it waits on, with Deny and Allow once for a plain permission, else the way to its page.
  private func request(_ summary: SessionSummary, _ ask: PendingAsk) -> some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack(alignment: .firstTextBaseline, spacing: 7) {
        Image(icon: ask.icon).font(Typography.icon(15)).foregroundStyle(.secondary)
          .accessibilityHidden(true)
        ask.line(host, summary).threadFont(14.5, relativeTo: .subheadline).foregroundStyle(Palette.ink).lineLimit(2)
      }
      HStack(spacing: 7) {
        if let tool = ask.plainTool {
          Button {
            answer(summary, tool, allow: false)
          } label: {
            AnswerLabel(title: Text("Deny"), icon: .close, color: Palette.dangerStrong)
          }
          .buttonStyle(RequestButtonStyle(fill: true))
          Button {
            answer(summary, tool, allow: true)
          } label: {
            AnswerLabel(title: Text("Allow once"), icon: .check)
          }
          .buttonStyle(RequestButtonStyle(primary: true, fill: true))
        } else {
          Button(action: open) {
            AnswerLabel(title: Text("Answer"), icon: .message)
          }
          .buttonStyle(RequestButtonStyle(primary: true, fill: true))
        }
      }
      .disabled(!host.state.isConnected)
    }
    .padding(10)
  }

  private func answer(_ summary: SessionSummary, _ tool: ToolEntry, allow: Bool) {
    let ask = details[summary.id]?.ask
    answerElsewhere(host, sessionId: summary.id, tool: tool, allow: allow) {
      answered += 1
      details.answered(summary.id)
    } failed: {
      if let ask { details.putBack(summary.id, ask) }
    }
  }
}

extension PendingAsk {
  var icon: ImageResource {
    switch self {
    case .tool(let tool): tool.permission?.questions != nil ? .chatQuestion : tool.kindIcon
    case .device: .phone
    case .settings: .settings
    case .routineChange: .routines
    case .surface(let access): access.surface == .terminal ? .terminal : .browser
    case .fileAccess: .lock
    case .genui: .sliders
    case .decision: .layers
    }
  }
}

/// A sub-session's state as a small mark: the orange dot while it waits for the user, the dots
/// while it runs, a red mark once it failed and a green check when it is done.
struct SubSessionStateMark: View {
  let summary: SessionSummary
  var size: CGFloat = 11

  var body: some View {
    Group {
      if summary.needsAnswer {
        Circle().fill(Palette.attDot).frame(width: 7, height: 7)
      } else if summary.status.isRunning || summary.status == .starting {
        DotMatrix(phase: .chase, size: size)
      } else if summary.endedInError {
        Image(icon: .alertCircle).font(.system(size: size - 1))
          .foregroundStyle(Palette.dangerStrong)
      } else {
        Image(icon: .check).font(.system(size: size - 1)).foregroundStyle(Palette.ok)
      }
    }
    .frame(width: size + 3)
    .accessibilityHidden(true)
  }
}

extension View {
  /// A started session's or a sub-agent's card: white with the card's ring, an orange edge while it
  /// waits for the user.
  func sessionCard(attention: Bool, in shape: RoundedRectangle) -> some View {
    raised(.card, in: shape)
      .overlay {
        if attention { shape.strokeBorder(Palette.attDot.opacity(0.28), lineWidth: 1) }
      }
  }
}

/// The 30-point disc a session card's mark sits on.
struct SessionCardMark<Content: View>: View {
  @ViewBuilder let content: () -> Content

  var body: some View {
    content()
      .frame(width: 30, height: 30)
      .raised(.card, in: Circle())
      .accessibilityHidden(true)
  }
}

/// "Needs approval" on an orange tint, with its dot.
struct NeedsApprovalTag: View {
  var body: some View {
    HStack(spacing: 5) {
      Circle().fill(Palette.attDot).frame(width: 6, height: 6)
      Text("Needs approval").threadFont(11.5, .medium, relativeTo: .caption2)
    }
    .foregroundStyle(Palette.att)
    .padding(.leading, 6)
    .padding(.trailing, 7)
    .frame(height: 20)
    .background(Palette.attTint, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
  }
}
