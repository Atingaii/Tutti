import Foundation
import Testing

@testable import KettuKit

@Suite("BotFirstMessageState")
struct BotFirstMessageStateTests {
  private let mainTarget = BotFirstMessageTarget(hostId: "host-1", botId: "bot-1", chatId: "main")
  private let chatBTarget = BotFirstMessageTarget(hostId: "host-1", botId: "bot-1", chatId: "chat-b")
  private let chatCTarget = BotFirstMessageTarget(hostId: "host-1", botId: "bot-1", chatId: "chat-c")
  private let otherBotMain = BotFirstMessageTarget(hostId: "host-1", botId: "bot-2", chatId: "main")
  private let otherHostMain = BotFirstMessageTarget(hostId: "host-2", botId: "bot-1", chatId: "main")

  /// Async harness mirroring `BotChatView`'s `sendFirstMessage` / `switchToChat` / `startNewChat`
  /// MainActor task lifecycle with controllable suspended continuations for deterministic race tests.
  @MainActor
  private final class AsyncBotChatHarness {
    private(set) var state: BotFirstMessageState
    var draft = ""
    var attachmentToken = UUID()
    var putBackRecords: [[String]] = []
    var removedOrphanRecords: [[String]] = []
    var actionErrors: [String] = []

    private var sendContinuations: [Int: CheckedContinuation<String, any Error>] = [:]
    private var nextSendCallId = 0
    private var newChatContinuations: [Int: CheckedContinuation<String, any Error>] = [:]
    private var nextNewChatCallId = 0
    private var tasks: [Task<Void, Never>] = []

    init(initialTarget: BotFirstMessageTarget) {
      self.state = BotFirstMessageState(target: initialTarget)
    }

    var currentTarget: BotFirstMessageTarget { state.currentTarget }
    var isSending: Bool { state.isSending(for: currentTarget) }
    var sendError: String? { state.sendError(for: currentTarget) }
    var resolvedEmptySessionId: String? {
      state.resolvedSessionId(chatSessionId: nil, isDefaultChat: false, mainSessionId: nil, for: currentTarget)
    }

    func switchTo(_ next: BotFirstMessageTarget) {
      state.switchTarget(to: next)
      draft = ""
      attachmentToken = UUID()
    }

    @discardableResult
    func sendFirst(
      text: String,
      includeAttachments: Bool = true,
      attachmentRecords: [String] = []
    ) -> Int? {
      let target = currentTarget
      guard !state.isSending(for: target), let token = state.beginSend(for: target) else {
        return nil
      }
      let previousDraft = draft
      if includeAttachments {
        draft = ""
      }
      let capturedAttachmentToken = attachmentToken
      let shouldTakeAttachments = includeAttachments && !attachmentRecords.isEmpty
      nextSendCallId += 1
      let callId = nextSendCallId
      let task = Task { @MainActor in
        do {
          let sessionId = try await withCheckedThrowingContinuation { continuation in
            self.sendContinuations[callId] = continuation
          }
          self.state.completeSend(token, sessionId: sessionId)
        } catch {
          let message = error.localizedDescription
          if self.state.failSend(token, message: message) {
            if includeAttachments && self.draft.isEmpty {
              self.draft = previousDraft
            }
            if shouldTakeAttachments {
              if capturedAttachmentToken == self.attachmentToken {
                self.putBackRecords.append(attachmentRecords)
              } else {
                self.removedOrphanRecords.append(attachmentRecords)
              }
            }
          } else if !attachmentRecords.isEmpty {
            self.removedOrphanRecords.append(attachmentRecords)
          }
        }
      }
      tasks.append(task)
      return callId
    }

    @discardableResult
    func startNewChat() -> Int? {
      let target = BotNewChatTarget(hostId: currentTarget.hostId, botId: currentTarget.botId)
      guard let token = state.beginNewChat(for: target) else { return nil }
      nextNewChatCallId += 1
      let callId = nextNewChatCallId
      let task = Task { @MainActor in
        do {
          let newChatId = try await withCheckedThrowingContinuation { continuation in
            self.newChatContinuations[callId] = continuation
          }
          guard self.state.completeNewChat(token) else { return }
          self.switchTo(
            BotFirstMessageTarget(hostId: target.hostId, botId: target.botId, chatId: newChatId)
          )
        } catch {
          guard self.state.failNewChat(token) else { return }
          self.actionErrors.append(error.localizedDescription)
        }
      }
      tasks.append(task)
      return callId
    }

    func waitUntilSendSuspended(_ callId: Int) async {
      while sendContinuations[callId] == nil {
        await Task.yield()
      }
    }

    func waitUntilNewChatSuspended(_ callId: Int) async {
      while newChatContinuations[callId] == nil {
        await Task.yield()
      }
    }

    func finishSend(_ callId: Int, with result: Result<String, any Error>) async {
      await waitUntilSendSuspended(callId)
      let continuation = sendContinuations.removeValue(forKey: callId)!
      continuation.resume(with: result)
      await Task.yield()
      await Task.yield()
    }

    func finishNewChat(_ callId: Int, with result: Result<String, any Error>) async {
      await waitUntilNewChatSuspended(callId)
      let continuation = newChatContinuations.removeValue(forKey: callId)!
      continuation.resume(with: result)
      await Task.yield()
      await Task.yield()
    }

    func drain() async {
      for task in tasks {
        await task.value
      }
      tasks.removeAll()
    }
  }

  private struct TestFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
  }

  @Test func currentFirstSendSucceedsAndTokenIsSingleUse() {
    var state = BotFirstMessageState(target: mainTarget)
    let token = state.beginSend(for: mainTarget)
    #expect(token != nil)
    #expect(state.isSending(for: mainTarget))
    #expect(state.activeSessionId(for: mainTarget) == nil)

    // Duplicate send on the same chat while in flight is rejected without mutating the token.
    let duplicate = state.beginSend(for: mainTarget)
    #expect(duplicate == nil)
    #expect(state.inFlightSend == token)

    let completed = state.completeSend(token!, sessionId: "sess-main")
    #expect(completed)
    #expect(!state.isSending(for: mainTarget))
    #expect(state.activeSessionId(for: mainTarget) == "sess-main")
    #expect(
      state.resolvedSessionId(chatSessionId: nil, isDefaultChat: true, mainSessionId: nil, for: mainTarget)
        == "sess-main"
    )
    #expect(state.sendError(for: mainTarget) == nil)

    // Replaying the same token is a no-op.
    let replaySuccess = state.completeSend(token!, sessionId: "sess-other")
    let replayFailure = state.failSend(token!, message: "Late error")
    #expect(!replaySuccess)
    #expect(!replayFailure)
    #expect(state.activeSessionId(for: mainTarget) == "sess-main")
    #expect(state.sendError(for: mainTarget) == nil)
  }

  @Test func completeSendIgnoresEmptySessionIdFallback() {
    var state = BotFirstMessageState(target: mainTarget)
    let token = state.beginSend(for: mainTarget)!
    let completed = state.completeSend(token, sessionId: "")
    #expect(completed)
    #expect(!state.isSending(for: mainTarget))
    #expect(state.activeSessionId(for: mainTarget) == nil)
  }

  @Test func currentFirstSendFailureRecordsErrorAndNextSendClearsIt() {
    var state = BotFirstMessageState(target: mainTarget)
    let first = state.beginSend(for: mainTarget)!
    let failed = state.failSend(first, message: "Offline")
    #expect(failed)
    #expect(!state.isSending(for: mainTarget))
    #expect(state.sendError(for: mainTarget) == "Offline")
    #expect(state.activeSessionId(for: mainTarget) == nil)

    // Suppressed failure (nil message) clears sending state without recording an error banner.
    let silent = state.beginSend(for: mainTarget)!
    let silentFailed = state.failSend(silent, message: nil)
    #expect(silentFailed)
    #expect(!state.isSending(for: mainTarget))
    #expect(state.sendError(for: mainTarget) == nil)

    let retry = state.beginSend(for: mainTarget)!
    #expect(retry.generation > silent.generation)
    #expect(state.isSending(for: mainTarget))
    #expect(state.sendError(for: mainTarget) == nil)
    let retryCompleted = state.completeSend(retry, sessionId: "sess-retry")
    #expect(retryCompleted)
    #expect(state.activeSessionId(for: mainTarget) == "sess-retry")
  }

  @Test func staleSuccessAfterSwitchingToAnotherEmptyChatDoesNotPolluteNewChat() {
    var state = BotFirstMessageState(target: mainTarget)
    let tokenA = state.beginSend(for: mainTarget)!
    #expect(state.isSending(for: mainTarget))

    // User switches to empty chat B while chat A's send is still in flight.
    state.switchTarget(to: chatBTarget)
    #expect(!state.isSending(for: chatBTarget))
    #expect(state.activeSessionId(for: chatBTarget) == nil)

    // Chat A's send returns late with a newly created session ID.
    let staleApplied = state.completeSend(tokenA, sessionId: "sess-a")
    #expect(!staleApplied)
    #expect(state.activeSessionId(for: chatBTarget) == nil)
    #expect(
      state.resolvedSessionId(chatSessionId: nil, isDefaultChat: false, mainSessionId: nil, for: chatBTarget) == nil
    )
    #expect(!state.isSending(for: chatBTarget))
    #expect(state.sendError(for: chatBTarget) == nil)
  }

  @Test func staleFailureAfterSwitchingToAnotherEmptyChatDoesNotPolluteNewChat() {
    var state = BotFirstMessageState(target: mainTarget)
    let tokenA = state.beginSend(for: mainTarget)!

    state.switchTarget(to: chatBTarget)
    let staleFailed = state.failSend(tokenA, message: "Request timed out")
    #expect(!staleFailed)
    #expect(state.sendError(for: chatBTarget) == nil)
    #expect(state.activeSessionId(for: chatBTarget) == nil)
    #expect(!state.isSending(for: chatBTarget))
  }

  @Test func switchingAwayAndBackInvalidatesEarlierRequestEvenForSameChatId() {
    var state = BotFirstMessageState(target: chatBTarget)
    let firstToken = state.beginSend(for: chatBTarget)!

    // Switch away to chat C and immediately switch back to chat B.
    state.switchTarget(to: chatCTarget)
    state.switchTarget(to: chatBTarget)
    #expect(!state.isSending(for: chatBTarget))

    // Stale failure from before leaving chat B must not inject an old error or restore the old draft.
    let staleFailure = state.failSend(firstToken, message: "Stale error")
    #expect(!staleFailure)
    #expect(state.sendError(for: chatBTarget) == nil)

    // Stale success from before leaving chat B must not populate activeSessionId either.
    let staleSuccess = state.completeSend(firstToken, sessionId: "sess-stale")
    #expect(!staleSuccess)
    #expect(state.activeSessionId(for: chatBTarget) == nil)
  }

  @Test func switchAwayBackAndResendRejectsStaleRequestInBothArrivalOrders() {
    // Order 1: stale request R1 finishes BEFORE newer request R2 on the same chat.
    do {
      var state = BotFirstMessageState(target: chatBTarget)
      let r1 = state.beginSend(for: chatBTarget)!
      state.switchTarget(to: chatCTarget)
      state.switchTarget(to: chatBTarget)
      let r2 = state.beginSend(for: chatBTarget)!
      #expect(r2.generation > r1.generation)

      // R1 fails early -> must not clear R2's sending state or write R1's error.
      let r1Failed = state.failSend(r1, message: "Old timeout")
      #expect(!r1Failed)
      #expect(state.isSending(for: chatBTarget))
      #expect(state.sendError(for: chatBTarget) == nil)

      // R1 succeeding early must also be rejected while R2 is still active.
      let r1Completed = state.completeSend(r1, sessionId: "sess-r1")
      #expect(!r1Completed)
      #expect(state.isSending(for: chatBTarget))
      #expect(state.activeSessionId(for: chatBTarget) == nil)

      // R2 succeeds and binds cleanly.
      let r2Completed = state.completeSend(r2, sessionId: "sess-r2")
      #expect(r2Completed)
      #expect(!state.isSending(for: chatBTarget))
      #expect(state.activeSessionId(for: chatBTarget) == "sess-r2")
    }

    // Order 2: newer request R2 finishes BEFORE stale request R1 arrives.
    do {
      var state = BotFirstMessageState(target: chatBTarget)
      let r1 = state.beginSend(for: chatBTarget)!
      state.switchTarget(to: chatCTarget)
      state.switchTarget(to: chatBTarget)
      let r2 = state.beginSend(for: chatBTarget)!

      let r2Completed = state.completeSend(r2, sessionId: "sess-r2")
      #expect(r2Completed)
      #expect(state.activeSessionId(for: chatBTarget) == "sess-r2")

      // Late R1 failure or success must not clobber R2's session or error state.
      let r1Failed = state.failSend(r1, message: "Late R1 failure")
      let r1Completed = state.completeSend(r1, sessionId: "sess-r1")
      #expect(!r1Failed)
      #expect(!r1Completed)
      #expect(state.activeSessionId(for: chatBTarget) == "sess-r2")
      #expect(state.sendError(for: chatBTarget) == nil)
    }
  }

  @Test func concurrentSendsAcrossTwoEmptyChatsRemainIsolated() {
    var state = BotFirstMessageState(target: mainTarget)
    let sendA = state.beginSend(for: mainTarget)!

    state.switchTarget(to: chatBTarget)
    let sendB = state.beginSend(for: chatBTarget)!
    #expect(state.isSending(for: chatBTarget))

    // Chat A's request returns first (success or error) and must not disturb Chat B's in-flight send.
    let aCompleted = state.completeSend(sendA, sessionId: "sess-a")
    let aFailed = state.failSend(sendA, message: "Err A")
    #expect(!aCompleted)
    #expect(!aFailed)
    #expect(state.isSending(for: chatBTarget))
    #expect(state.activeSessionId(for: chatBTarget) == nil)
    #expect(state.sendError(for: chatBTarget) == nil)

    // Chat B's request finishes and applies exclusively to Chat B.
    let bCompleted = state.completeSend(sendB, sessionId: "sess-b")
    #expect(bCompleted)
    #expect(!state.isSending(for: chatBTarget))
    #expect(state.activeSessionId(for: chatBTarget) == "sess-b")
  }

  @Test func switchingBotOrHostInvalidatesInFlightSendEvenWithSameChatId() {
    // Same chatId ("main") on another Bot.
    var botSwitch = BotFirstMessageState(target: mainTarget)
    let botToken = botSwitch.beginSend(for: mainTarget)!
    botSwitch.switchTarget(to: otherBotMain)
    let botCompleted = botSwitch.completeSend(botToken, sessionId: "sess-bot-1")
    let botFailed = botSwitch.failSend(botToken, message: "Bot 1 error")
    #expect(!botCompleted)
    #expect(!botFailed)
    #expect(botSwitch.activeSessionId(for: otherBotMain) == nil)
    #expect(botSwitch.sendError(for: otherBotMain) == nil)

    // Same botId and chatId ("main") on another Host.
    var hostSwitch = BotFirstMessageState(target: mainTarget)
    let hostToken = hostSwitch.beginSend(for: mainTarget)!
    hostSwitch.switchTarget(to: otherHostMain)
    let hostCompleted = hostSwitch.completeSend(hostToken, sessionId: "sess-host-1")
    let hostFailed = hostSwitch.failSend(hostToken, message: "Host 1 error")
    #expect(!hostCompleted)
    #expect(!hostFailed)
    #expect(hostSwitch.activeSessionId(for: otherHostMain) == nil)
    #expect(hostSwitch.sendError(for: otherHostMain) == nil)
  }

  @Test func targetScopedReadersNeverLeakAcrossTargetsBeforeOnChangeRuns() {
    var state = BotFirstMessageState(target: mainTarget)
    let token = state.beginSend(for: mainTarget)!
    // Before switchTarget runs (e.g., SwiftUI body pass right after botId/hostId/chatId changes),
    // readers for another target must already return false / nil.
    #expect(state.isSending(for: mainTarget))
    #expect(!state.isSending(for: chatBTarget))
    #expect(!state.isSending(for: otherBotMain))
    #expect(!state.isSending(for: otherHostMain))

    let completed = state.completeSend(token, sessionId: "sess-main")
    #expect(completed)
    #expect(state.activeSessionId(for: mainTarget) == "sess-main")
    #expect(state.activeSessionId(for: chatBTarget) == nil)
    #expect(state.activeSessionId(for: otherBotMain) == nil)
    #expect(state.activeSessionId(for: otherHostMain) == nil)
    #expect(
      state.resolvedSessionId(chatSessionId: nil, isDefaultChat: false, mainSessionId: nil, for: chatBTarget) == nil
    )

    // Same isolation holds for sendError.
    let retry = state.beginSend(for: mainTarget)!
    let failed = state.failSend(retry, message: "Main failed")
    #expect(failed)
    #expect(state.sendError(for: mainTarget) == "Main failed")
    #expect(state.sendError(for: chatBTarget) == nil)
    #expect(state.sendError(for: otherBotMain) == nil)
    #expect(state.sendError(for: otherHostMain) == nil)
  }

  @Test func syncTargetIsNoOpForSameTargetAndInvalidatesOnPassiveFallback() {
    var state = BotFirstMessageState(target: chatBTarget)
    let sendToken = state.beginSend(for: chatBTarget)!
    let newChatToken = state.beginNewChat(for: BotNewChatTarget(hostId: "host-1", botId: "bot-1"))!

    // No-op when resolved target did not change.
    state.syncTarget(to: chatBTarget)
    #expect(state.inFlightSend == sendToken)
    #expect(state.inFlightNewChat == newChatToken)

    // Passive chat fallback on the same Bot invalidates the chat-specific send but keeps same-Bot newChat.
    state.syncTarget(to: mainTarget)
    let staleSend = state.completeSend(sendToken, sessionId: "sess-b")
    #expect(!staleSend)
    #expect(state.inFlightNewChat == newChatToken)

    // Passive Bot/Host change invalidates newChat too.
    state.syncTarget(to: otherBotMain)
    let staleNewChat = state.completeNewChat(newChatToken)
    #expect(!staleNewChat)
  }

  @Test func newChatReusingSameEmptyChatIdStillInvalidatesInFlightSend() {
    // Host `bots.newChat` may reuse an existing empty chat ID if no session was created yet.
    var state = BotFirstMessageState(target: chatBTarget)
    let staleSend = state.beginSend(for: chatBTarget)!
    let newChat = state.beginNewChat(for: BotNewChatTarget(hostId: "host-1", botId: "bot-1"))!

    let completedNewChat = state.completeNewChat(newChat)
    #expect(completedNewChat)
    state.switchTarget(to: chatBTarget)

    let staleSuccess = state.completeSend(staleSend, sessionId: "sess-stale")
    let staleFailure = state.failSend(staleSend, message: "Stale error")
    #expect(!staleSuccess)
    #expect(!staleFailure)
    #expect(state.activeSessionId(for: chatBTarget) == nil)
    #expect(state.sendError(for: chatBTarget) == nil)
  }

  @Test func newChatRaceConditionsRespectSwitchesResendsAndBotChanges() {
    let bot1 = BotNewChatTarget(hostId: "host-1", botId: "bot-1")
    let bot2 = BotNewChatTarget(hostId: "host-1", botId: "bot-2")

    // 1. Send R1 then tap New Chat: R1 completing early must NOT cancel the user's pending New Chat.
    do {
      var state = BotFirstMessageState(target: mainTarget)
      let send = state.beginSend(for: mainTarget)!
      let newChat = state.beginNewChat(for: bot1)!
      // Duplicate New Chat tap while in flight is deduped.
      let duplicateNewChat = state.beginNewChat(for: bot1)
      #expect(duplicateNewChat == nil)
      let sendCompleted = state.completeSend(send, sessionId: "sess-main")
      #expect(sendCompleted)
      #expect(state.isCreatingChat(for: bot1))
      let newChatCompleted = state.completeNewChat(newChat)
      #expect(newChatCompleted)
      #expect(!state.isCreatingChat(for: bot1))
    }

    // 2. Tap New Chat then manually switch to Chat C before newBotChat returns -> stale New Chat ignored.
    do {
      var state = BotFirstMessageState(target: mainTarget)
      let newChat = state.beginNewChat(for: bot1)!
      state.switchTarget(to: chatCTarget)
      let completed = state.completeNewChat(newChat)
      let failed = state.failNewChat(newChat)
      #expect(!completed)
      #expect(!failed)
    }

    // 3. Tap New Chat then start sending a message in the current chat -> stale New Chat must not yank view away.
    do {
      var state = BotFirstMessageState(target: mainTarget)
      let newChat = state.beginNewChat(for: bot1)!
      _ = state.beginSend(for: mainTarget)!
      let completed = state.completeNewChat(newChat)
      let failed = state.failNewChat(newChat)
      #expect(!completed)
      #expect(!failed)
    }

    // 4. Tap New Chat on Bot 1, switch to Bot 2, tap New Chat on Bot 2 -> Bot 1's response must not affect Bot 2.
    do {
      var state = BotFirstMessageState(target: mainTarget)
      let bot1NewChat = state.beginNewChat(for: bot1)!
      state.switchTarget(to: otherBotMain)
      let bot2NewChat = state.beginNewChat(for: bot2)!
      let bot1Completed = state.completeNewChat(bot1NewChat)
      let bot1Failed = state.failNewChat(bot1NewChat)
      #expect(!bot1Completed)
      #expect(!bot1Failed)
      #expect(state.isCreatingChat(for: bot2))
      let bot2Completed = state.completeNewChat(bot2NewChat)
      #expect(bot2Completed)
      #expect(!state.isCreatingChat(for: bot2))
    }
  }

  @Test @MainActor func asyncSwitchToEmptyChatBlocksLateSuccessAndFailurePollution() async {
    let harness = AsyncBotChatHarness(initialTarget: mainTarget)
    harness.draft = "Hello from chat A"

    let callA = harness.sendFirst(text: "Hello from chat A", attachmentRecords: ["att-a1"])!
    await harness.waitUntilSendSuspended(callA)
    #expect(harness.isSending)
    #expect(harness.draft.isEmpty)

    // Switch to empty chat B while chat A's send is still in flight.
    harness.switchTo(chatBTarget)
    #expect(!harness.isSending)
    #expect(harness.draft.isEmpty)

    // Chat A fails late -> must NOT restore chat A's draft, show error, or put back into B's attachments,
    // and must clean up chat A's orphaned attachment records on the host.
    await harness.finishSend(callA, with: .failure(TestFailure(message: "Connection reset")))
    await harness.drain()

    #expect(harness.currentTarget == chatBTarget)
    #expect(harness.draft.isEmpty)
    #expect(harness.sendError == nil)
    #expect(harness.resolvedEmptySessionId == nil)
    #expect(harness.putBackRecords.isEmpty)
    #expect(harness.removedOrphanRecords == [["att-a1"]])
  }

  @Test @MainActor func asyncNewChatSwitchBlocksLateSuccessFromPreviousChat() async {
    let harness = AsyncBotChatHarness(initialTarget: mainTarget)
    harness.draft = "First message in main"

    let sendMain = harness.sendFirst(text: "First message in main")!
    await harness.waitUntilSendSuspended(sendMain)

    let newChat = harness.startNewChat()!
    await harness.waitUntilNewChatSuspended(newChat)

    // bots.newChat resolves first and switches to empty chat-b.
    await harness.finishNewChat(newChat, with: .success("chat-b"))
    #expect(harness.currentTarget == chatBTarget)
    #expect(!harness.isSending)
    #expect(harness.resolvedEmptySessionId == nil)

    // Old main send succeeds late -> chat-b must remain empty and unpolluted.
    await harness.finishSend(sendMain, with: .success("sess-main-1"))
    await harness.drain()

    #expect(harness.currentTarget == chatBTarget)
    #expect(harness.resolvedEmptySessionId == nil)
    #expect(harness.sendError == nil)
    #expect(!harness.isSending)
  }

  @Test @MainActor func asyncRoundTripResendKeepsNewerRequestIntactWhenOlderFails() async {
    let harness = AsyncBotChatHarness(initialTarget: chatBTarget)
    harness.draft = "Attempt 1"

    let call1 = harness.sendFirst(text: "Attempt 1", attachmentRecords: ["att-1"])!
    await harness.waitUntilSendSuspended(call1)

    // Switch away to chat C and back to chat B, then send Attempt 2.
    harness.switchTo(chatCTarget)
    harness.switchTo(chatBTarget)
    harness.draft = "Attempt 2"

    let call2 = harness.sendFirst(text: "Attempt 2", attachmentRecords: ["att-2"])!
    await harness.waitUntilSendSuspended(call2)
    #expect(harness.isSending)

    // Stale Attempt 1 fails while Attempt 2 is still in flight.
    await harness.finishSend(call1, with: .failure(TestFailure(message: "Attempt 1 failed")))
    #expect(harness.isSending)
    #expect(harness.draft.isEmpty)
    #expect(harness.sendError == nil)
    #expect(harness.putBackRecords.isEmpty)
    #expect(harness.removedOrphanRecords == [["att-1"]])

    // Attempt 2 succeeds cleanly.
    await harness.finishSend(call2, with: .success("sess-b-2"))
    await harness.drain()

    #expect(!harness.isSending)
    #expect(harness.resolvedEmptySessionId == "sess-b-2")
    #expect(harness.sendError == nil)
  }

  // MARK: - BotChatResolution & HostCache New-Chat Race Guards

  @Test func explicitNewChatMissingFromStaleSnapshotDoesNotFallBackToDefaultChat() {
    let populatedMain = BotChat(
      id: "main", kind: .main, sessionId: "sess-main", title: "Main", archived: false, createdAt: 1, updatedAt: 100
    )
    let staleBot = BotView(
      id: "bot-1", name: "Dev", handle: "dev",
      mainSessionId: "sess-main",
      defaultChatId: "main",
      chats: [populatedMain],
      updatedAt: 100
    )
    let state = BotFirstMessageState(target: chatBTarget)

    // Newly created chat "chat-b" is absent from a stale Bot snapshot -> must remain empty on
    // "chat-b" (sessionId == nil) instead of hijacking onto defaultChat's "sess-main".
    let resolution = BotChatResolution.resolve(
      bot: staleBot,
      hostId: "host-1",
      requestedChatId: "chat-b",
      allowDefaultFallback: false,
      firstSendState: state
    )
    #expect(resolution.chat == nil)
    #expect(resolution.effectiveChatId == "chat-b")
    #expect(!resolution.isDefaultChat)
    #expect(resolution.sessionId == nil)

    // Once the first message succeeds on "chat-b", its scoped activeSessionId resolves cleanly.
    var sentState = state
    let token = sentState.beginSend(for: chatBTarget)!
    let completed = sentState.completeSend(token, sessionId: "sess-b")
    #expect(completed)
    let afterSend = BotChatResolution.resolve(
      bot: staleBot,
      hostId: "host-1",
      requestedChatId: "chat-b",
      allowDefaultFallback: false,
      firstSendState: sentState
    )
    #expect(afterSend.effectiveChatId == "chat-b")
    #expect(afterSend.sessionId == "sess-b")
  }

  @Test func legacyMainAndRemotelyDeletedPopulatedChatsStillFallBackToDefaultChat() {
    let activeDefault = BotChat(
      id: "chat-2", kind: .user, sessionId: "sess-2", title: "Active", archived: false, createdAt: 2, updatedAt: 200
    )
    let bot = BotView(
      id: "bot-1", name: "Dev", handle: "dev",
      mainSessionId: "sess-2",
      defaultChatId: "chat-2",
      chats: [activeDefault],
      updatedAt: 200
    )

    // Legacy "main" alias falls back to the dynamic default chat when "main" no longer exists.
    let mainAlias = BotChatResolution.resolve(
      bot: bot,
      hostId: "host-1",
      requestedChatId: "main",
      allowDefaultFallback: false,
      firstSendState: BotFirstMessageState(target: mainTarget)
    )
    #expect(mainAlias.chat?.id == "chat-2")
    #expect(mainAlias.effectiveChatId == "chat-2")
    #expect(mainAlias.isDefaultChat)
    #expect(mainAlias.sessionId == "sess-2")

    // A previously-seen populated non-"main" chat deleted remotely falls back when allowed.
    let deletedPopulated = BotChatResolution.resolve(
      bot: bot,
      hostId: "host-1",
      requestedChatId: "chat-deleted",
      allowDefaultFallback: true,
      firstSendState: BotFirstMessageState(
        target: BotFirstMessageTarget(hostId: "host-1", botId: "bot-1", chatId: "chat-deleted")
      )
    )
    #expect(deletedPopulated.chat?.id == "chat-2")
    #expect(deletedPopulated.effectiveChatId == "chat-2")
    #expect(deletedPopulated.sessionId == "sess-2")
  }

  @Test func emptyNewDefaultChatNeverInheritsStaleOrArchivedMainSessionId() {
    // 1. New empty `.user` chat promoted to defaultChat while stale `mainSessionId` lingers.
    let emptyNew = BotChat(
      id: "chat-new", kind: .user, sessionId: nil, title: "", archived: false, createdAt: 10, updatedAt: 200
    )
    let archivedMain = BotChat(
      id: "main", kind: .main, sessionId: "sess-archived", title: "Old", archived: true, createdAt: 1, updatedAt: 50
    )
    let botWithEmptyDefault = BotView(
      id: "bot-1", name: "Dev", handle: "dev",
      mainSessionId: "sess-archived",
      defaultChatId: "chat-new",
      chats: [archivedMain, emptyNew],
      updatedAt: 200
    )
    let emptyTarget = BotFirstMessageTarget(hostId: "host-1", botId: "bot-1", chatId: "chat-new")
    let res1 = BotChatResolution.resolve(
      bot: botWithEmptyDefault,
      hostId: "host-1",
      requestedChatId: "chat-new",
      allowDefaultFallback: false,
      firstSendState: BotFirstMessageState(target: emptyTarget)
    )
    #expect(res1.chat?.id == "chat-new")
    #expect(res1.isDefaultChat)
    #expect(res1.sessionId == nil)

    // 2. Empty `.user` default chat with an orphaned stale `mainSessionId` not present in `chats`.
    let botOrphanMain = BotView(
      id: "bot-1", name: "Dev", handle: "dev",
      mainSessionId: "sess-stale",
      defaultChatId: "chat-new",
      chats: [emptyNew],
      updatedAt: 200
    )
    let res2 = BotChatResolution.resolve(
      bot: botOrphanMain,
      hostId: "host-1",
      requestedChatId: "chat-new",
      allowDefaultFallback: false,
      firstSendState: BotFirstMessageState(target: emptyTarget)
    )
    #expect(res2.chat?.id == "chat-new")
    #expect(res2.isDefaultChat)
    #expect(res2.sessionId == nil)

    // 3. All chats archived while `mainSessionId` still points to the archived chat:
    // opening the blank default slot must stay empty (not resurrect `sess-archived`), while
    // explicitly opening archived "main" from Archived Chats still opens the archived session.
    let allArchived = BotView(
      id: "bot-1", name: "Dev", handle: "dev",
      mainSessionId: "sess-archived",
      defaultChatId: nil,
      chats: [archivedMain],
      updatedAt: 200
    )
    let blankDefaultId = allArchived.defaultChat!.id
    let blankTarget = BotFirstMessageTarget(hostId: "host-1", botId: "bot-1", chatId: blankDefaultId)
    let res3 = BotChatResolution.resolve(
      bot: allArchived,
      hostId: "host-1",
      requestedChatId: blankDefaultId,
      allowDefaultFallback: false,
      firstSendState: BotFirstMessageState(target: blankTarget)
    )
    #expect(res3.chat?.archived == false)
    #expect(res3.isDefaultChat)
    #expect(res3.sessionId == nil)

    let archivedExplicit = BotChatResolution.resolve(
      bot: allArchived,
      hostId: "host-1",
      requestedChatId: "main",
      allowDefaultFallback: false,
      firstSendState: BotFirstMessageState(target: mainTarget)
    )
    #expect(archivedExplicit.chat?.archived == true)
    #expect(archivedExplicit.sessionId == "sess-archived")

    // 4. Legacy pre-multi-chat host (`chats == nil`) still resolves `mainSessionId`.
    let legacyHostBot = BotView(
      id: "bot-1", name: "Dev", handle: "dev",
      mainSessionId: "sess-legacy",
      chats: nil,
      updatedAt: 100
    )
    let res4 = BotChatResolution.resolve(
      bot: legacyHostBot,
      hostId: "host-1",
      requestedChatId: "main",
      allowDefaultFallback: false,
      firstSendState: BotFirstMessageState(target: mainTarget)
    )
    #expect(res4.chat?.id == "main")
    #expect(res4.isDefaultChat)
    #expect(res4.sessionId == "sess-legacy")
  }

  @Test func hostCachePreservesNewlyCreatedBotChatAcrossStaleEventsAndInFlightReloads() {
    let existingMain = BotChat(
      id: "main", kind: .main, sessionId: "sess-main", title: "Main", archived: false, createdAt: 1, updatedAt: 100
    )
    let createdChat = BotChat(
      id: "chat-new", kind: .user, sessionId: nil, title: "", archived: false, createdAt: 105, updatedAt: 105
    )
    let preCreateBot = BotView(
      id: "bot-1", name: "Dev", handle: "dev",
      mainSessionId: "sess-main",
      defaultChatId: "main",
      chats: [existingMain],
      updatedAt: 100,
      unread: true
    )
    let postCreateBot = BotView(
      id: "bot-1", name: "Dev", handle: "dev",
      mainSessionId: "sess-main",
      defaultChatId: "main",
      chats: [existingMain, createdChat],
      updatedAt: 105,
      unread: false
    )

    var cache = HostCache()
    cache.load(bots: BotList(bots: [preCreateBot], requests: [], channels: []))

    // Start an in-flight `bots.list` reload and `bots.get` BEFORE `newBotChat` returns.
    let preReloadEpoch = cache.botMutationEpoch

    // `bots.newChat` returns and records the newly created empty chat.
    cache.applyNewBotChat(BotNewChatResult(chatId: "chat-new", bot: postCreateBot))
    #expect(cache.bots["bot-1"]?.chat(id: "chat-new") != nil)
    #expect(cache.bots["bot-1"]?.chat(id: "chat-new")?.sessionId == nil)

    // Stale `bot.changed` event from before `newBotChat` arrives (with updated metadata like activeCount = 2)
    // and omits "chat-new": cache must keep "chat-new" while applying the event's metadata.
    var staleEventBot = preCreateBot
    staleEventBot.activeCount = 2
    staleEventBot.unread = false
    cache.apply(.botChanged(staleEventBot))
    #expect(cache.bots["bot-1"]?.activeCount == 2)
    #expect(cache.bots["bot-1"]?.chat(id: "chat-new") != nil)

    // Matching `bot.changed` arrives with "chat-new" still empty.
    cache.apply(.botChanged(postCreateBot))
    #expect(cache.bots["bot-1"]?.chat(id: "chat-new") != nil)

    // Earlier in-flight `bots.list` reload (started at preReloadEpoch) finishes late without "chat-new":
    // cache must STILL preserve "chat-new".
    cache.load(bots: BotList(bots: [preCreateBot], requests: [], channels: []), startedAtEpoch: preReloadEpoch)
    #expect(cache.bots["bot-1"]?.chat(id: "chat-new") != nil)

    // Earlier in-flight `bots.get` (started at preReloadEpoch) finishes late without "chat-new":
    // cache must STILL preserve "chat-new".
    cache.applyBotSnapshot(preCreateBot, startedAtEpoch: preReloadEpoch)
    #expect(cache.bots["bot-1"]?.chat(id: "chat-new") != nil)

    // A fresh `bots.list` started AFTER `applyNewBotChat` that omits "chat-new" legitimately clears it.
    let postCreateEpoch = cache.botMutationEpoch
    cache.load(bots: BotList(bots: [preCreateBot], requests: [], channels: []), startedAtEpoch: postCreateEpoch)
    #expect(cache.bots["bot-1"]?.chat(id: "chat-new") == nil)
  }

  @Test func hostCacheSynthesizesMissingNewChatAndAcceptsNewerRemovalOrLocalMutation() {
    let existingMain = BotChat(
      id: "main", kind: .main, sessionId: "sess-main", title: "Main", archived: false, createdAt: 1, updatedAt: 100
    )
    // Host returns chatId "chat-synth" even though `result.bot.chats` omitted it.
    let partialResultBot = BotView(
      id: "bot-1", name: "Dev", handle: "dev",
      mainSessionId: "sess-main",
      defaultChatId: "main",
      chats: [existingMain],
      updatedAt: 110
    )

    var cache = HostCache()
    cache.applyNewBotChat(BotNewChatResult(chatId: "chat-synth", bot: partialResultBot))
    #expect(cache.bots["bot-1"]?.chat(id: "chat-synth") != nil)
    #expect(cache.bots["bot-1"]?.chat(id: "chat-synth")?.sessionId == nil)

    // Strictly newer `bot.changed` event (updatedAt: 120 > 110) omitting "chat-synth" removes it.
    var newerBot = partialResultBot
    newerBot.updatedAt = 120
    cache.apply(.botChanged(newerBot))
    #expect(cache.bots["bot-1"]?.chat(id: "chat-synth") == nil)

    // Authoritative local mutation (e.g., archiving/closing empty chat) clears the pending guard immediately.
    cache.applyNewBotChat(BotNewChatResult(chatId: "chat-close", bot: newerBot))
    #expect(cache.bots["bot-1"]?.chat(id: "chat-close") != nil)
    cache.applyBotMutation(newerBot)
    #expect(cache.bots["bot-1"]?.chat(id: "chat-close") == nil)
  }
}
