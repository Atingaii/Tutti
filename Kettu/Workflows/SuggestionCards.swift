import KettuKit
import Observation
import SwiftUI

/// What a tool a card names still needs before Start.
enum SuggestedToolState {
  /// Kept and on: nothing to say about it.
  case ready
  case connected
  case signIn
  case keys
  /// Start installs it.
  case atStart

  /// Start can go: what it needs is in place, or Start puts it there.
  var blocks: Bool { self == .signIn || self == .keys }
}

/// The workflow cards one session's agent left, as the host keeps them: read when the session
/// shows, and kept current from `workflows.suggestion` events and each connection while it does.
/// A host before the cards answers `unknown_method`, and the thread then draws the calls as it did.
@Observable
@MainActor
final class SuggestionCards {
  let host: HostModel
  let sessionId: String
  private(set) var cards: [String: KettuKit.WorkflowSuggestion] = [:]
  private(set) var loaded = false
  /// The host keeps no cards, so the thread reads the tool calls themselves.
  private(set) var unsupported = false
  /// What the host keeps of the Marketplace and its servers' sign-ins, read once a card names a
  /// tool, for what each tool still needs.
  private(set) var kept: MarketSettings?
  private(set) var connections: [String: MarketConnection] = [:]
  @ObservationIgnored private var followers = 0
  @ObservationIgnored private var following: Task<Void, Never>?

  /// 按 HostModel 弱键隔离并限制最近缓存会话数，避免永久持有已解绑主机与历史会话导致内存泄漏。
  private final class HostBucket {
    var bySession: [String: SuggestionCards] = [:]
    var order: [String] = []
  }

  private static let buckets = NSMapTable<HostModel, HostBucket>.weakToStrongObjects()
  private static let maxSessionsPerHost = 32

  /// The session's cards, the same for every view of it.
  static func of(_ host: HostModel, session sessionId: String) -> SuggestionCards {
    let bucket =
      buckets.object(forKey: host)
      ?? {
        let created = HostBucket()
        buckets.setObject(created, forKey: host)
        return created
      }()
    if let existing = bucket.bySession[sessionId] {
      bucket.order.removeAll { $0 == sessionId }
      bucket.order.append(sessionId)
      return existing
    }
    let cards = SuggestionCards(host: host, sessionId: sessionId)
    bucket.bySession[sessionId] = cards
    bucket.order.append(sessionId)
    while bucket.order.count > maxSessionsPerHost {
      let evicted = bucket.order.removeFirst()
      bucket.bySession.removeValue(forKey: evicted)
    }
    return cards
  }

  private init(host: HostModel, sessionId: String) {
    self.host = host
    self.sessionId = sessionId
  }

  func card(_ id: String) -> KettuKit.WorkflowSuggestion? { cards[id] }

  /// Keeps the cards current while the calling view shows.
  func follow() async {
    followers += 1
    if following == nil {
      following = Task { [weak self] in await self?.run() }
    }
    while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
    followers -= 1
    if followers == 0 {
      following?.cancel()
      following = nil
    }
  }

  private func run() async {
    let updates = host.updates()
    await load()
    for await update in updates {
      switch update {
      case .connected, .foreground: await load()
      case .event(let json):
        if let card = KettuKit.WorkflowSuggestion(event: json), card.sessionId == sessionId {
          receive(card)
        } else if let change = MarketConnectionChange(event: json) {
          connections[change.serverId] = change.connection
        } else if json["type"]?.stringValue == "settings.changed",
          let settings = try? (json["settings"]?["marketplace"] ?? .null).decode(as: MarketSettings.self)
        {
          kept = settings
        }
      default: break
      }
    }
  }

  func load() async {
    guard host.state.isConnected, !unsupported else { return }
    do {
      let list = try await host.client.workflowSuggestions(sessionId)
      cards = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
      await loadTools()
    } catch let error as HostRequestError where error.unknownMethod {
      unsupported = true
    } catch {
      // The cards read last stay; the next connection reads them again.
    }
    loaded = true
  }

  /// Reads what the waiting cards' tools stand on, the sign-ins only when one needs them.
  private func loadTools() async {
    let open = cards.values.filter { $0.answer == .waiting && !$0.tools.isEmpty }
    guard !open.isEmpty else { return }
    if let read = try? await host.client.marketplace() { kept = read }
    if open.contains(where: { $0.tools.contains { $0.setup == "sign-in" } }),
      let read = try? await host.client.marketConnections()
    {
      connections = read
    }
  }

  /// Takes the host's answer at once, before its event comes.
  func receive(_ card: KettuKit.WorkflowSuggestion) {
    let new = cards[card.id] == nil
    cards[card.id] = card
    if new { Task { await loadTools() } }
  }

  /// Answers a card. Start goes on as the session does: its values but the mode, which Kettu sets
  /// for every step.
  func answer(
    _ card: KettuKit.WorkflowSuggestion, _ reply: KettuKit.WorkflowSuggestion.Reply, session: SessionView?
  ) async throws {
    var options: [String: ConfigValue] = [:]
    if reply == .start {
      for option in session?.config ?? [] where option.category != .mode { options[option.id] = option.value }
    }
    receive(try await host.client.answerWorkflowSuggestion(card.id, reply: reply, options: options))
  }

  /// Where a tool the card names stands on the host: kept and on, and connected when it signs in.
  func state(of tool: KettuKit.WorkflowSuggestion.Tool) -> SuggestedToolState {
    let servers = kept?.mcp ?? []
    let skills = kept?.skills ?? []
    // Kept by the name agents know it by, else by its id, as the workflow names it.
    let server =
      tool.kind == "mcp" ? servers.first { $0.name == tool.ref } ?? servers.first { $0.id == tool.ref } : nil
    let skill = skills.first { $0.name == tool.ref } ?? skills.first { $0.id == tool.ref }
    let on = tool.kind == "mcp" ? server?.on == true : skill?.on == true
    var connected = false
    if let server, case .connected = connections[server.id] { connected = true }
    switch tool.setup {
    case "sign-in": return on && connected ? .connected : .signIn
    case "keys": return on ? .ready : .keys
    default: return on ? .ready : .atStart
    }
  }

  /// The card a tool call left: the id Kettu gave back with it, or the one its words name.
  static func cardId(of tool: ToolEntry) -> String? {
    if let id = tool.structured?["suggestion"]?["id"]?.stringValue { return id }
    let text = WorkflowCall.resultText(tool)
    // Asked of every step of the running turn, so the pattern runs only where it can match.
    guard text.contains("wfs-") else { return nil }
    return text.firstMatch(of: cardPattern).map { String($0.output) }
  }

  /// Built once: a regex literal is parsed again each time it is evaluated.
  private static let cardPattern = /\bwfs-[a-z2-7]{12}\b/

  /// The cards the dock holds, at their calls in the thread: waiting or stopped on a failed item, as
  /// the desktop counts them, and starting, which keeps its dock calm until the task started; none
  /// with a message of the user's after it.
  func waiting(in entries: [ThreadEntry]) -> [(tool: ToolEntry, card: KettuKit.WorkflowSuggestion)] {
    guard !cards.isEmpty else { return [] }
    var found: [(tool: ToolEntry, card: KettuKit.WorkflowSuggestion)] = []
    for entry in entries {
      switch entry {
      case .user:
        found.removeAll()
      case .tool(let tool):
        guard let id = Self.cardId(of: tool), let card = cards[id], card.purpose != .unknown else { continue }
        switch card.answer {
        case .waiting, .starting, .failed: found.append((tool, card))
        default: break
        }
      default:
        continue
      }
    }
    return found
  }

  /// The task a card of this session started, while it has not ended.
  var runningTask: TaskSummary? {
    startedTask.flatMap { $0.end == nil ? $0 : nil }
  }

  /// The task a card of this session started, the latest when there are several, ended or not.
  var startedTask: TaskSummary? {
    cards.values.compactMap { card -> TaskSummary? in
      if case .started(let taskId, _) = card.answer { host.tasks[taskId] } else { nil }
    }
    .max { $0.createdAt < $1.createdAt }
  }
}
