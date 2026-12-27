import Foundation

/// Identifiable modal payload for a `ProviderSyncModelsResult` presented in a sheet.
///
/// Captures a single stable `id` when created so SwiftUI `.sheet(item:)` keeps the same
/// presentation across parent view re-evaluations instead of dismissing and re-presenting the
/// sheet in a loop.
public struct ProviderModelSyncPreview: Identifiable, Equatable, Hashable, Sendable {
  public let id: UUID
  public let result: ProviderSyncModelsResult

  public init(id: UUID = UUID(), result: ProviderSyncModelsResult) {
    self.id = id
    self.result = result
  }
}

/// Coordinates the `providers.syncModels` request and modal sheet presentation state for a single
/// provider detail screen.
///
/// Storing `preview` directly (rather than wrapping a non-`Identifiable` result in a fresh
/// `UUID`-backed box inside a computed `Binding` getter) guarantees a stable sheet identity across
/// view re-renders and blocks duplicate sync requests while a sync is in flight or a preview sheet
/// is already open.
public struct ProviderModelSyncState: Equatable, Sendable {
  /// True while a `providers.syncModels` request is in flight.
  public private(set) var isSyncing: Bool

  /// Active sync preview presented by `.sheet(item:)`.
  public var preview: ProviderModelSyncPreview?

  public init(isSyncing: Bool = false, preview: ProviderModelSyncPreview? = nil) {
    self.isSyncing = isSyncing
    self.preview = preview
  }

  /// Whether a new `providers.syncModels` request can be started.
  public var canStartSync: Bool {
    !isSyncing && preview == nil
  }

  /// Attempts to start a model sync. Returns `false` if a sync is already in flight or a preview
  /// sheet is currently presented.
  @discardableResult
  public mutating func beginSync() -> Bool {
    guard canStartSync else { return false }
    isSyncing = true
    return true
  }

  /// Completes an in-flight sync and creates a single stable `ProviderModelSyncPreview` for sheet
  /// presentation. Returns `nil` if no sync was in flight.
  @discardableResult
  public mutating func finishSync(
    with result: ProviderSyncModelsResult,
    previewId: UUID = UUID()
  ) -> ProviderModelSyncPreview? {
    guard isSyncing else { return nil }
    isSyncing = false
    let created = ProviderModelSyncPreview(id: previewId, result: result)
    preview = created
    return created
  }

  /// Ends an in-flight sync after failure or cancellation without presenting a sheet.
  public mutating func failSync() {
    isSyncing = false
  }

  /// Clears the currently presented preview when the sheet is dismissed.
  public mutating func dismissPreview() {
    preview = nil
  }
}
