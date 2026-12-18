import Foundation
import KettuKit
import Observation
import SwiftUI

/// Outcome tone for completed rows on the Done tab.
enum InboxDoneOutcomeTone: Hashable, Sendable {
  case ok
  case danger
  case info
  case mute
}

/// Locally recorded completion of a blocking (`Needs you`) item answered during this app session
/// so the Done tab immediately shows answered permissions, questions, plans, and decisions alongside
/// host-persisted `agentInbox` completed items.
struct DoneBlockingRecord: Identifiable, Hashable, Sendable {
  let id: String
  let hostId: String
  let sessionId: String?
  let taskId: String?
  let botId: String?
  let agentId: String?
  let agentName: String
  let title: String
  let taskTitle: String
  let projectName: String
  let branch: String?
  let context: String?
  let tagLabel: String
  let tagTone: AgentInboxTone
  let outcomeLabel: String
  let outcomeTone: InboxDoneOutcomeTone
  let answeredAt: Double
}

/// Unified entry displayed on the Done tab: either a host-persisted `AgentInboxItem` (`status == .done`)
/// or a locally answered blocking request (`DoneBlockingRecord`).
enum InboxDoneEntry: Identifiable, Hashable {
  case message(ScopedAgentInboxItem)
  case blocking(DoneBlockingRecord)

  var id: String {
    switch self {
    case .message(let scoped): "msg:\(scoped.id)"
    case .blocking(let record): "blk:\(record.id)"
    }
  }

  var hostId: String {
    switch self {
    case .message(let scoped): scoped.hostId
    case .blocking(let record): record.hostId
    }
  }

  var doneAt: Double {
    switch self {
    case .message(let scoped): scoped.item.doneAt
    case .blocking(let record): record.answeredAt
    }
  }
}

/// Multi-host reactive store for non-blocking `agentInbox` messages plus local Inbox state
/// (blocking item `Later` deferral order, local `seen` tracking for blocking rows, and locally
/// answered blocking records shown in the Done tab).
@Observable
@MainActor
final class AgentInboxStore {
  private(set) var state = AgentInboxReducerState()
  /// Blocking item ids deferred via `Later`, mapped to deferral epoch ms.
  private(set) var deferredBlockingAt: [String: Double] = [:]
  /// Blocking item ids already opened/viewed in the reading detail page on this device.
  private(set) var seenBlockingIds: Set<String> = []
  /// Blocking items answered during this app session, shown in Done tab beside `agentInbox` done items.
  private(set) var doneBlocking: [DoneBlockingRecord] = []
  /// Per-message inline error when an RPC (`answer`, `archive`, `later`, `reopen`) fails.
  private(set) var errors: [String: String] = [:]

  /// Hosts currently syncing `agentInbox.list`, avoiding redundant duplicate calls.
  @ObservationIgnored private var loadingHosts: Set<String> = []

  // MARK: - Queries

  func openMessages(nowMs: Double = Date.now.timeIntervalSince1970 * 1000) -> [ScopedAgentInboxItem] {
    state.openItems(nowMs: nowMs)
  }

  func doneMessages() -> [ScopedAgentInboxItem] {
    state.doneItems()
  }

  var unreadOpenMessagesCount: Int {
    state.unreadOpenCount
  }

  func item(hostId: String, itemId: String) -> ScopedAgentInboxItem? {
    state.items["\(hostId)/\(itemId)"]
  }

  func doneBlockingRecord(id: String) -> DoneBlockingRecord? {
    doneBlocking.first { $0.id == id }
  }

  /// All Done entries (both `agentInbox` done messages and locally answered blocking items),
  /// sorted newest first and bucketed into calendar days (`Today`, `Yesterday`, earlier days).
  func doneDaySections(now: Date = .now, calendar: Calendar = .current) -> [InboxDoneDaySection<InboxDoneEntry>] {
    let entries: [InboxDoneEntry] =
      state.doneItems().map(InboxDoneEntry.message) + doneBlocking.map(InboxDoneEntry.blocking)
    return InboxOrdering.groupDoneByDay(
      entries,
      doneAt: \.doneAt,
      id: \.id,
      now: now,
      calendar: calendar
    )
  }

  /// Blocking items ordered with non-deferred newest first and `Later`-deferred items at the end.
  func orderedBlocking(_ items: [NeedItem]) -> [NeedItem] {
    InboxOrdering.orderBlocking(items, id: \.id, askedAt: \.askedAt, deferredAt: deferredBlockingAt)
  }

  func isBlockingUnread(_ item: NeedItem) -> Bool {
    !seenBlockingIds.contains(item.id)
  }

  func error(for scopedId: String) -> String? {
    errors[scopedId]
  }

  // MARK: - Sync & Live Events

  func applyList(hostId: String, items: [AgentInboxItem]) {
    state.applyList(hostId: hostId, items: items)
  }

  func applyEvent(hostId: String, event: AgentInboxChangedEvent) {
    state.applyEvent(hostId: hostId, event: event)
  }

  func removeHost(_ hostId: String) {
    state.removeHost(hostId)
    doneBlocking.removeAll { $0.hostId == hostId }
    deferredBlockingAt = deferredBlockingAt.filter { !$0.key.hasPrefix("\(hostId)/") }
    seenBlockingIds = seenBlockingIds.filter { !$0.hasPrefix("\(hostId)/") }
    errors = errors.filter { !$0.key.hasPrefix("\(hostId)/") }
  }

  /// Refreshes `agentInbox.list` across all connected hosts concurrently.
  /// Older hosts that do not support `agentInbox.list` degrade silently to empty lists.
  func refresh(hosts: [HostModel]) async {
    let connected = hosts.filter { $0.state.isConnected && !loadingHosts.contains($0.id) }
    guard !connected.isEmpty else { return }
    for host in connected { loadingHosts.insert(host.id) }
    defer {
      for host in connected { loadingHosts.remove(host.id) }
    }
    await withTaskGroup(of: (String, [AgentInboxItem]?).self) { group in
      for host in connected {
        let hostId = host.id
        let client = host.client
        group.addTask {
          let items = try? await client.agentInboxList(status: .all)
          return (hostId, items)
        }
      }
      for await (hostId, items) in group {
        if let items {
          state.applyList(hostId: hostId, items: items)
        }
      }
    }
  }

  // MARK: - Blocking Item Local Helpers

  func markBlockingSeen(_ itemId: String) {
    seenBlockingIds.insert(itemId)
  }

  func deferBlocking(_ itemId: String) {
    deferredBlockingAt[itemId] = Date.now.timeIntervalSince1970 * 1000
  }

  func recordDoneBlocking(_ record: DoneBlockingRecord) {
    deferredBlockingAt.removeValue(forKey: record.id)
    doneBlocking.removeAll { $0.id == record.id }
    doneBlocking.insert(record, at: 0)
    if doneBlocking.count > 200 {
      doneBlocking = Array(doneBlocking.prefix(200))
    }
  }

  /// Prunes deferred/seen ids that are no longer active waiting items.
  func pruneBlocking(activeIds: Set<String>) {
    if !deferredBlockingAt.isEmpty {
      deferredBlockingAt = deferredBlockingAt.filter { activeIds.contains($0.key) }
    }
    if seenBlockingIds.count > 200 {
      seenBlockingIds = seenBlockingIds.filter { activeIds.contains($0) }
    }
  }

  // MARK: - Non-Blocking Message Actions

  func markRead(host: HostModel, item: AgentInboxItem, unread: Bool = false) {
    guard item.unread != unread else { return }
    let key = "\(host.id)/\(item.id)"
    var optimistic = item
    optimistic.unread = unread
    state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: optimistic))
    guard host.state.isConnected else { return }
    Task { @MainActor in
      do {
        let updated = try await host.client.agentInboxMarkRead(id: item.id, unread: unread)
        state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: updated))
      } catch let err as HostRequestError where err.isUnsupportedMethod || err.code == "not_found" {
      } catch {
        errors[key] = host.words(for: error)
      }
    }
  }

  func markAllRead(hosts: [HostModel]) {
    let affected = state.markAllRead()
    guard !affected.isEmpty else { return }
    let hostsById = Dictionary(uniqueKeysWithValues: hosts.map { ($0.id, $0) })
    Task { @MainActor in
      await withTaskGroup(of: Void.self) { group in
        for hostId in affected {
          guard let host = hostsById[hostId], host.state.isConnected else { continue }
          group.addTask {
            _ = try? await host.client.agentInboxMarkAllRead()
          }
        }
      }
    }
  }

  /// Submits an answer immediately (no 1.2s undo hold on mobile). Returns true on success.
  @discardableResult
  func answer(
    host: HostModel,
    item: AgentInboxItem,
    answer: AgentInboxAnswer,
    label: String? = nil
  ) async -> Bool {
    let key = "\(host.id)/\(item.id)"
    errors[key] = nil
    let previous = item
    var optimistic = item
    optimistic.status = .done
    optimistic.unread = false
    optimistic.laterAt = nil
    optimistic.done = AgentInboxDone(
      answer: answer,
      at: Date.now.timeIntervalSince1970 * 1000,
      label: label
    )
    state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: optimistic))
    do {
      let updated = try await host.client.agentInboxAnswer(id: item.id, answer: answer, label: label)
      state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: updated))
      return true
    } catch let err as HostRequestError where err.answeredAlready || err.code == "not_found" {
      return true
    } catch {
      state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: previous))
      errors[key] = host.words(for: error)
      return false
    }
  }

  /// Archives an open message immediately without notifying the session.
  @discardableResult
  func archive(host: HostModel, item: AgentInboxItem) async -> Bool {
    let key = "\(host.id)/\(item.id)"
    errors[key] = nil
    let previous = item
    var optimistic = item
    optimistic.status = .done
    optimistic.unread = false
    optimistic.laterAt = nil
    optimistic.done = AgentInboxDone(
      answer: .archive,
      at: Date.now.timeIntervalSince1970 * 1000,
      label: String(localized: "Archived")
    )
    state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: optimistic))
    do {
      let updated = try await host.client.agentInboxArchive(id: item.id)
      state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: updated))
      return true
    } catch let err as HostRequestError where err.answeredAlready || err.code == "not_found" {
      return true
    } catch {
      state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: previous))
      errors[key] = host.words(for: error)
      return false
    }
  }

  /// Defers an open message to the end of the Messages list via `agentInbox.later`.
  @discardableResult
  func later(host: HostModel, item: AgentInboxItem) async -> Bool {
    let key = "\(host.id)/\(item.id)"
    errors[key] = nil
    let previous = item
    var optimistic = item
    optimistic.unread = false
    optimistic.laterAt = Date.now.timeIntervalSince1970 * 1000 + 60 * 60_000
    state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: optimistic))
    do {
      let updated = try await host.client.agentInboxLater(id: item.id)
      state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: updated))
      return true
    } catch let err as HostRequestError where err.code == "not_found" {
      return true
    } catch {
      state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: previous))
      errors[key] = host.words(for: error)
      return false
    }
  }

  /// Reopens a completed message back to the Open Messages list via `agentInbox.reopen`.
  @discardableResult
  func reopen(host: HostModel, item: AgentInboxItem) async -> Bool {
    let key = "\(host.id)/\(item.id)"
    errors[key] = nil
    let previous = item
    var optimistic = item
    optimistic.status = .open
    optimistic.done = nil
    optimistic.laterAt = nil
    state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: optimistic))
    do {
      let updated = try await host.client.agentInboxReopen(id: item.id)
      state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: updated))
      return true
    } catch {
      state.applyEvent(hostId: host.id, event: AgentInboxChangedEvent(item: previous))
      errors[key] = host.words(for: error)
      return false
    }
  }

  #if DEBUG
    func seedDoneBlockingForGallery(_ records: [DoneBlockingRecord]) {
      doneBlocking = records
    }
  #endif
}
