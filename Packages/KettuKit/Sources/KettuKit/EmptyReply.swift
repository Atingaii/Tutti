import Foundation

/// A turn that ended normally though the agent gave nothing: no words, no tool call and nothing
/// else to show for it. The rule is `src/shared/empty-reply.ts` of KettuAI/Kettu, read off the
/// thread; anything that may count as an answer, or cannot be told, is no empty reply.
///
/// `entries` is the whole thread, or one turn of its rows: nothing before the turn's message or
/// past the next one is read.
public enum EmptyReply {
  /// The message whose turn ended at the `turn_end` entry `endId` with an empty reply; nil for any
  /// other turn, and for one whose message is not loaded.
  public static func prompt<Entries: BidirectionalCollection<ThreadEntry>>(
    endingAt endId: String, in entries: Entries
  ) -> UserEntry? {
    // From the latest, where the turn asked about most often is.
    guard let at = entries.lastIndex(where: { $0.id == endId }),
      case .turnEnd(let end) = entries[at], end.stopReason == .endTurn, !end.reasonUnknown
    else { return nil }
    var found: UserEntry?
    var index = at
    while found == nil, index != entries.startIndex {
      entries.formIndex(before: &index)
      // A round background work set off ends after the turn's own end, so it finds that end here.
      if case .user(let user) = entries[index], isPrompt(user) {
        found = user
      } else if !saysNothing(entries[index]) {
        return nil
      }
    }
    guard let prompt = found, prompt.approval != true, prompt.shown != true, !isCommand(prompt) else { return nil }
    // The agent went on by itself after the end, as when its background work was over.
    for entry in entries[entries.index(after: at)...] {
      switch entry {
      case .user(let user) where isPrompt(user): return prompt
      case .turnEnd, .git, .botChannelReply: continue
      case .notice(let notice) where notice.backgroundEnded != true: continue
      default: return nil
      }
    }
    return prompt
  }

  /// The message Retry sends again for the empty reply that ended at `endId`: only the user's own
  /// of the thread's latest turn, since an older one would go out of its order. Given one turn of
  /// the rows, the caller says whether it is the latest.
  public static func retryPrompt<Entries: BidirectionalCollection<ThreadEntry>>(
    endingAt endId: String, in entries: Entries, origin: SessionOrigin?
  ) -> UserEntry? {
    guard allowsRetry(origin), let prompt = prompt(endingAt: endId, in: entries),
      // An answer to a channel's message goes back to its chat, which one sent from here would not.
      prompt.from == nil, prompt.kettu != true, prompt.steered != true, prompt.channel == nil, !prompt.channelUnread
    else { return nil }
    for entry in entries.reversed() {
      if entry.id == endId { return prompt }
      switch entry {
      case .user: return nil
      // A failure after the turn has a retry of its own.
      case .notice(let notice) where notice.severity == .error: return nil
      default: continue
      }
    }
    return nil
  }

  /// A sub-agent's session and a Bot's work are not the user's to send into again.
  public static func allowsRetry(_ origin: SessionOrigin?) -> Bool {
    origin != .subagent && origin != .botWork
  }

  /// A message that began a turn. Another session's message is an entry of its own kind on the
  /// host, which is none.
  private static func isPrompt(_ user: UserEntry) -> Bool {
    user.steered != true && !user.sessionMessage
  }

  /// Whether an entry inside a turn says nothing of what the agent did or answered.
  private static func saysNothing(_ entry: ThreadEntry) -> Bool {
    switch entry {
    case .thought: true
    // Kettu's own line about where a reply went, which may come once the next turn has started.
    case .botChannelReply: true
    case .agent(let agent):
      agent.attachments.isEmpty && agent.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    // About the session's setup, which can come at the start of any turn.
    case .notice(let notice): notice.configWarning != nil || notice.restarted == true || notice.runsOn != nil
    default: false
    }
  }

  /// A command's turn often ends with no reply, as `/compact` does.
  private static func isCommand(_ prompt: UserEntry) -> Bool {
    for part in prompt.content {
      switch part {
      case .command: return true
      case .text(let text): return text.prefixMatch(of: /\s*\/[^\s\/]+(?=\s|$)/) != nil
      case .ref: continue
      }
    }
    return false
  }
}
