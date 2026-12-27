import Foundation
import Testing

@testable import KettuKit

@Suite struct CompactNowTests {
  @Test func sendsStandaloneCompactPrompt() async throws {
    let channel = CallRecorder()
    let client = HostClient(channel: channel)

    try await CompactNow.send(sessionId: "s1", client: client, requestId: "req-1")

    #expect(channel.requests.count == 1)
    let call = try #require(channel.last)
    #expect(call.method == "sessions.prompt")
    #expect(call.params["sessionId"] == .string("s1"))
    #expect(call.params["requestId"] == .string("req-1"))
    #expect(call.params["content"] == .array([.object(["type": .string("text"), "text": .string("/compact")])]))
  }

  @Test func propagatesPromptErrors() async throws {
    let channel = CallRecorder(
      errors: ["sessions.prompt": HostRequestError(code: "busy", message: "Turn in progress")])
    let client = HostClient(channel: channel)

    do {
      try await CompactNow.send(sessionId: "s1", client: client, requestId: "req-2")
      Issue.record("Expected error to propagate")
    } catch let error as HostRequestError {
      #expect(error.code == "busy")
      #expect(error.message == "Turn in progress")
    }
  }

  @Test func blocksOfflineRunningQueueEditAndUnsupportedStates() {
    #expect(
      CompactNow.check(
        isConnected: true, isCached: false, isActivelyRunning: false, isWaitingBackground: false,
        isRewinding: false, isPuttingBack: false, isEditingQueue: false, hasCompactCommand: true) == nil)
    #expect(
      CompactNow.check(
        isConnected: false, isCached: false, isActivelyRunning: false, isWaitingBackground: false,
        isRewinding: false, isPuttingBack: false, isEditingQueue: false, hasCompactCommand: true) == .offline)
    #expect(
      CompactNow.check(
        isConnected: true, isCached: true, isActivelyRunning: false, isWaitingBackground: false,
        isRewinding: false, isPuttingBack: false, isEditingQueue: false, hasCompactCommand: true) == .offline)
    #expect(
      CompactNow.check(
        isConnected: true, isCached: false, isActivelyRunning: true, isWaitingBackground: false,
        isRewinding: false, isPuttingBack: false, isEditingQueue: false, hasCompactCommand: true) == .running)
    #expect(
      CompactNow.check(
        isConnected: true, isCached: false, isActivelyRunning: false, isWaitingBackground: true,
        isRewinding: false, isPuttingBack: false, isEditingQueue: false, hasCompactCommand: true) == .running)
    #expect(
      CompactNow.check(
        isConnected: true, isCached: false, isActivelyRunning: false, isWaitingBackground: false,
        isRewinding: false, isPuttingBack: false, isEditingQueue: true, hasCompactCommand: true) == .editingQueue)
    #expect(
      CompactNow.check(
        isConnected: true, isCached: false, isActivelyRunning: false, isWaitingBackground: false,
        isRewinding: false, isPuttingBack: false, isEditingQueue: false, hasCompactCommand: false) == .unsupported)
  }
}
