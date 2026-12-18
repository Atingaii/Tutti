import Foundation
import Observation

@Observable
@MainActor
private final class DisclosureOverrideCell {
  var value: Bool?

  init(_ value: Bool? = nil) {
    self.value = value
  }
}

/// Stores per-row expand/collapse overrides for tool steps and multi-step work groups inside a
/// session, isolating Swift Observation tracking to each individual row ID so toggling one row
/// never invalidates sibling rows in the conversation list.
@MainActor
public final class SessionDisclosureStore {
  private var toolCells: [String: DisclosureOverrideCell] = [:]
  private var workCells: [String: DisclosureOverrideCell] = [:]

  public init() {}

  /// Returns whether a tool or thought step is expanded, subscribing only to `entryId`.
  public func isToolExpanded(_ entryId: String, defaultOpen: Bool) -> Bool {
    toolCell(for: entryId).value ?? defaultOpen
  }

  /// Toggles and remembers the expanded state for a single tool or thought step.
  public func toggleToolExpanded(_ entryId: String, defaultOpen: Bool) {
    let cell = toolCell(for: entryId)
    cell.value = !(cell.value ?? defaultOpen)
  }

  /// Returns whether a multi-step work group is expanded, subscribing only to `workId`.
  public func isWorkExpanded(_ workId: String) -> Bool {
    workCell(for: workId).value ?? false
  }

  /// Toggles and remembers the expanded state for a single multi-step work group.
  public func toggleWorkExpanded(_ workId: String) {
    let cell = workCell(for: workId)
    cell.value = !(cell.value ?? false)
  }

  private func toolCell(for entryId: String) -> DisclosureOverrideCell {
    if let existing = toolCells[entryId] { return existing }
    let created = DisclosureOverrideCell()
    toolCells[entryId] = created
    return created
  }

  private func workCell(for workId: String) -> DisclosureOverrideCell {
    if let existing = workCells[workId] { return existing }
    let created = DisclosureOverrideCell()
    workCells[workId] = created
    return created
  }
}
