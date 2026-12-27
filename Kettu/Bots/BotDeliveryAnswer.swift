import KettuKit
import SwiftUI

/// The user's answer on a Bot's delivery, the same from its card in the chat and from its task's
/// page. A discard takes the worktree and its branch along, so one that would lose work first
/// shows what, as Remove worktree does.
@MainActor @Observable
final class BotDeliveryAnswer {
  /// The work the delivery is of.
  struct Work {
    var requestId: String
    var sessionId: String?
    var branch: String?
    var summary: String
  }

  /// A discard that waits for the user to see what it loses.
  var question: WorktreeQuestion?
  var failure: String?
  private(set) var busy = false

  /// `target` is the computer the work is on; nil when this device has not paired it. When what
  /// the worktree holds cannot be read there, the discard goes out without it, and the host then
  /// keeps a worktree that holds work.
  func send(_ action: BotDeliveryAction, on work: Work, host: HostModel, target: HostModel?) {
    guard !busy else { return }
    busy = true
    Task {
      defer { busy = false }
      if action == .discard, let target, let sessionId = work.sessionId,
        let inspected = await Self.losses(sessionId, on: target)
      {
        question = discard(work, session: sessionId, inspected: inspected, host: host, target: target)
        return
      }
      do {
        _ = try await host.botDeliveryAction(requestId: work.requestId, action: action)
      } catch {
        failure = host.words(for: error)
      }
    }
  }

  /// What a discard would lose; nil when that is nothing, when it cannot be read, and from an older
  /// host, which cannot say.
  private static func losses(_ sessionId: String, on target: HostModel) async -> WorktreeInspection? {
    guard target.state.isConnected, let inspected = try? await target.client.inspectWorktree(sessionId),
      inspected.saysWhatIsLost, inspected.isAtStake
    else { return nil }
    return inspected
  }

  private func discard(
    _ work: Work, session: String, inspected: WorktreeInspection, host: HostModel, target: HostModel
  ) -> WorktreeQuestion {
    let worktree = target.summaries[session]?.worktree
    return WorktreeQuestion(
      title: Text("Discard \u{201C}\(work.summary)\u{201D}?"),
      note: Text("Its worktree and branch are deleted."),
      path: worktree?.path, branch: worktree?.branch ?? work.branch, base: worktree?.base,
      dropsBranch: true, confirm: Text("Discard"), host: target,
      removal: WorktreeRemoval(inspected: inspected) {
        try await target.client.inspectWorktree(session)
      } remove: { shown in
        let request = try await host.botDeliveryAction(requestId: work.requestId, action: .discard, inspected: shown)
        // The answer is about the request; where the commits went is on its session.
        let left = request.delivery?.cleanedAt == nil ? nil : try? await target.client.session(session)
        return WorktreeRemoved(
          text: String(localized: "Discarded · worktree cleaned up"), saved: left?.worktree?.saved ?? [])
      }
    ) { _ in }
  }
}

extension View {
  /// Shows what a delivery's answer asks and why it failed. The question goes away when the
  /// delivery was settled elsewhere, or the user went on in the chat.
  func deliveryAnswer(_ answer: BotDeliveryAnswer, delivery: BotDelivery?) -> some View {
    @Bindable var answer = answer
    let settled = delivery.map { $0.isMerged || $0.cleanedAt != nil || $0.choice == .discard || $0.isPassed } ?? false
    return
      self
      .drawer(item: $answer.question) { WorktreeRemovalSheet(question: $0) }
      .failureAlert($answer.failure)
      .onChange(of: settled) { _, settled in
        guard settled, let removal = answer.question?.removal, !removal.removing, removal.removed == nil else { return }
        answer.question = nil
      }
  }
}
