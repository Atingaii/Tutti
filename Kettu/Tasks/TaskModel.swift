import KettuKit
import Observation
import SwiftUI

/// A task as its page shows it: the full view read from the host, kept current by `task.changed`
/// and read again after a reconnect or a return to the foreground; its step sessions read into
/// the host's lists, which leave them out.
@Observable
final class TaskPageModel {
  let host: HostModel
  let taskId: String
  private(set) var view: TaskView?
  /// Why the view could not be read, until a later read works.
  private(set) var failure: String?
  /// The host removed the task while the page showed it.
  private(set) var removed = false
  /// A request that answers with the task's view is on its way.
  private(set) var busy = false
  var actionError: String?

  init(host: HostModel, taskId: String) {
    self.host = host
    self.taskId = taskId
  }

  /// The task's row, which the list keeps current, else the view's.
  var summary: TaskSummary? { host.tasks[taskId] ?? view?.summary }

  /// Reads the task, then follows its events and the connection while the page shows.
  func start() async {
    let events = host.events()
    let updates = host.updates()
    await read()
    async let changes: Void = follow(events)
    async let connection: Void = follow(updates)
    _ = await (changes, connection)
  }

  private func follow(_ events: AsyncStream<JSONValue>) async {
    for await json in events { receive(json) }
  }

  private func follow(_ updates: AsyncStream<HostUpdate>) async {
    for await update in updates {
      switch update {
      case .connected, .resumed, .foreground: await read()
      case .event: break
      }
    }
  }

  func read() async {
    guard host.state.isConnected else { return }
    do {
      view = try await host.client.task(taskId)
      failure = nil
      await host.loadTaskSessions(taskId)
    } catch let error as HostRequestError where error.code == "not_found" {
      removed = true
    } catch {
      if view == nil { failure = error.localizedDescription }
    }
  }

  private func receive(_ json: JSONValue) {
    switch json["type"]?.stringValue {
    case "task.changed":
      guard let next = try? (json["task"] ?? .null).decode(as: TaskView.self), next.id == taskId else { return }
      let started = Set(next.rounds.compactMap(\.sessionId)).subtracting(view?.rounds.compactMap(\.sessionId) ?? [])
      view = next
      // A step that started has a session the lists do not have yet.
      if !started.isEmpty { Task { await host.loadTaskSessions(taskId) } }
    case "task.removed":
      if json["taskId"]?.stringValue == taskId { removed = true }
    default: break
    }
  }

  /// Runs a request that answers with the task's view and shows that view; false when it failed,
  /// with why in `actionError`.
  @discardableResult
  func run(_ request: @escaping (HostClient) async throws -> TaskView) async -> Bool {
    busy = true
    defer { busy = false }
    do {
      view = try await request(host.client)
      return true
    } catch {
      actionError = host.words(for: error)
      return false
    }
  }

  func update(title: String? = nil, pinned: Bool? = nil, archived: Bool? = nil, unread: Bool? = nil) async {
    let id = taskId
    await run { try await $0.updateTask(id, title: title, pinned: pinned, archived: archived, unread: unread) }
  }

  func cancel() async {
    let id = taskId
    await run { try await $0.cancelTask(id) }
  }

  /// Deletes an ended task with its steps' sessions; true once it is gone.
  func delete() async -> Bool {
    do {
      try await host.client.deleteTask(taskId)
      removed = true
      return true
    } catch {
      actionError = host.words(for: error)
      return false
    }
  }

  /// Who does a step for this task only; nil goes back to Auto.
  func pin(_ stepId: String, _ pick: StepPick?) async -> Bool {
    let id = taskId
    return await run { try await $0.pinStep(taskId: id, stepId: stepId, pick: pick) }
  }

  func review(_ roundId: String, approve: Bool, note: String?) async -> Bool {
    let id = taskId
    return await run { try await $0.reviewRound(taskId: id, roundId: roundId, approve: approve, note: note) }
  }

  func answer(_ roundId: String, outcome: String, note: String?) async -> Bool {
    let id = taskId
    return await run { try await $0.answerStep(taskId: id, roundId: roundId, outcome: outcome, note: note) }
  }

  func retry(_ stepId: String, note: String?) async -> Bool {
    let id = taskId
    return await run { try await $0.retryStep(taskId: id, stepId: stepId, note: note) }
  }

  func addNote(_ text: String) async -> Bool {
    let id = taskId
    return await run { try await $0.addTaskNote(id, text: text) }
  }
}

extension String {
  /// The text a note field holds, or nil when it holds only spaces.
  var noteValue: String? {
    let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }
}
