import Foundation
import Synchronization
import Testing

@testable import KettuKit

@Suite struct ProviderModelSyncStateTests {
  @Test func previewIdentityStaysStableAcrossRepeatedReads() {
    var state = ProviderModelSyncState()
    #expect(state.canStartSync)
    #expect(!state.isSyncing)
    #expect(state.preview == nil)

    let started = state.beginSync()
    #expect(started)
    #expect(state.isSyncing)
    #expect(!state.canStartSync)

    let result = ProviderSyncModelsResult(
      providerId: "prov_deepseek",
      upstreamCount: 3,
      added: [ProviderDiscoveredModel(id: "deepseek-v4", name: "DeepSeek V4")],
      missing: ["deepseek-legacy"],
      unchanged: ["deepseek-chat"]
    )
    let created = state.finishSync(with: result)
    #expect(created != nil)
    #expect(!state.isSyncing)
    #expect(!state.canStartSync)

    // Repeated reads simulate parent view body re-evaluations while the modal sheet is open.
    // The presented item's Identifiable id must remain identical so SwiftUI does not dismiss
    // and re-present the sheet in a loop.
    let expectedId = created?.id
    for _ in 0..<25 {
      #expect(state.preview?.id == expectedId)
      #expect(state.preview?.result == result)
    }
  }

  @Test func rejectsReEntrantSyncWhileInFlightOrPreviewPresented() {
    var state = ProviderModelSyncState()
    let startedFirst = state.beginSync()
    let startedWhileInFlight = state.beginSync()
    #expect(startedFirst)
    #expect(!startedWhileInFlight)

    let firstResult = ProviderSyncModelsResult(
      providerId: "prov_openai",
      upstreamCount: 2,
      added: [ProviderDiscoveredModel(id: "gpt-5")],
      missing: [],
      unchanged: ["gpt-4.1"]
    )
    let firstPreview = state.finishSync(with: firstResult)
    #expect(firstPreview != nil)

    // Starting another sync while the preview sheet is still open must be rejected and preserve
    // the active preview identity unchanged.
    #expect(!state.canStartSync)
    let startedWhilePresented = state.beginSync()
    #expect(!startedWhilePresented)
    #expect(!state.isSyncing)
    #expect(state.preview == firstPreview)
    #expect(state.preview?.id == firstPreview?.id)

    // Stray finishSync without an in-flight sync must not replace the active preview.
    let strayResult = ProviderSyncModelsResult(providerId: "prov_openai", upstreamCount: 99)
    let strayPreview = state.finishSync(with: strayResult)
    #expect(strayPreview == nil)
    #expect(state.preview == firstPreview)
  }

  @Test func dismissClearsPreviewAndAllowsFreshSubsequentSync() {
    var state = ProviderModelSyncState()
    let firstResult = ProviderSyncModelsResult(
      providerId: "prov_anthropic",
      upstreamCount: 1,
      added: [],
      missing: [],
      unchanged: ["claude-sonnet"]
    )

    let startedFirst = state.beginSync()
    #expect(startedFirst)
    let firstPreview = state.finishSync(with: firstResult)
    #expect(firstPreview != nil)

    // Binding dismissal sets preview to nil directly.
    state.preview = nil
    #expect(state.canStartSync)
    #expect(!state.isSyncing)

    let secondResult = ProviderSyncModelsResult(
      providerId: "prov_anthropic",
      upstreamCount: 2,
      added: [ProviderDiscoveredModel(id: "claude-opus")],
      missing: [],
      unchanged: ["claude-sonnet"]
    )
    let startedSecond = state.beginSync()
    #expect(startedSecond)
    let secondPreview = state.finishSync(with: secondResult)
    #expect(secondPreview != nil)
    #expect(secondPreview?.id != firstPreview?.id)
    #expect(state.preview == secondPreview)

    state.dismissPreview()
    #expect(state.preview == nil)
    #expect(state.canStartSync)
  }

  @Test func failureResetsSyncingWithoutPresentingSheet() {
    var state = ProviderModelSyncState()
    let started = state.beginSync()
    #expect(started)
    #expect(state.isSyncing)
    #expect(!state.canStartSync)

    state.failSync()
    #expect(!state.isSyncing)
    #expect(state.preview == nil)
    #expect(state.canStartSync)

    // Stray finish after failure does not open a sheet.
    let result = ProviderSyncModelsResult(providerId: "prov_1", upstreamCount: 1)
    let strayPreview = state.finishSync(with: result)
    #expect(strayPreview == nil)
    #expect(state.preview == nil)

    // Retrying works normally.
    let retried = state.beginSync()
    #expect(retried)
    let retryPreview = state.finishSync(with: result)
    #expect(retryPreview != nil)
    #expect(state.preview == retryPreview)
  }

  @Test func hostClientSyncFlowProducesSingleStablePreviewAndPreventsDuplicateRPC() async throws {
    let channel = SyncStubChannel(result: [
      "providerId": "prov_openrouter",
      "upstreamCount": 4,
      "added": [["id": "anthropic/claude-4", "name": "Claude 4"]],
      "missing": ["old-model"],
      "unchanged": ["openai/gpt-5", "google/gemini-3"],
    ])
    let client = HostClient(channel: channel)
    var state = ProviderModelSyncState()

    func triggerSync() async throws {
      guard state.beginSync() else { return }
      do {
        let syncResult = try await client.syncProviderModels("prov_openrouter")
        state.finishSync(with: syncResult)
      } catch {
        state.failSync()
        throw error
      }
    }

    try await triggerSync()
    let presented = try #require(state.preview)
    #expect(presented.result.providerId == "prov_openrouter")
    #expect(presented.result.upstreamCount == 4)
    #expect(presented.result.added.map(\.id) == ["anthropic/claude-4"])
    #expect(presented.result.missing == ["old-model"])
    #expect(presented.result.unchanged == ["openai/gpt-5", "google/gemini-3"])
    #expect(channel.requestCount == 1)

    // Repeated trigger while modal is still open must not send another RPC or alter preview id.
    try await triggerSync()
    #expect(channel.requestCount == 1)
    #expect(state.preview?.id == presented.id)

    // After dismissing the sheet, tapping Sync again sends a new RPC and presents a new preview.
    state.preview = nil
    try await triggerSync()
    #expect(channel.requestCount == 2)
    #expect(state.preview != nil)
    #expect(state.preview?.id != presented.id)
  }
}

private final class SyncStubChannel: HostChannel {
  private let result: JSONValue
  private let count = Mutex<Int>(0)

  init(result: JSONValue) {
    self.result = result
  }

  var requestCount: Int {
    count.withLock { $0 }
  }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    #expect(method == "providers.syncModels")
    count.withLock { $0 += 1 }
    return result
  }

  func messages() -> AsyncStream<ChannelMessage> {
    AsyncStream { $0.finish() }
  }
}
