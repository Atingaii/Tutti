import Foundation

/// Pure formatting, visibility guard, and optimistic suppression rules for the composer's
/// next-message suggestion (`session.suggestion`).
public enum PromptSuggestion {
  /// Maximum number of visual lines a preview suggestion may occupy in the mobile composer.
  public static let maxPreviewLines = 3

  /// Collapses runs of whitespace and newlines into single spaces so multi-line guesses wrap
  /// cleanly without pushing the trailing inline accept button out of bounds.
  public static func previewText(_ raw: String?) -> String? {
    guard let raw else { return nil }
    var out = ""
    out.reserveCapacity(raw.count)
    var sawSpace = false
    for scalar in raw.unicodeScalars {
      if CharacterSet.whitespacesAndNewlines.contains(scalar) {
        if !out.isEmpty { sawSpace = true }
      } else {
        if sawSpace {
          out.append(" ")
          sawSpace = false
        }
        out.unicodeScalars.append(scalar)
      }
    }
    return out.isEmpty ? nil : out
  }

  /// Returns the raw suggestion text ready to insert into the draft, or nil when blank.
  public static func acceptedText(_ raw: String?) -> String? {
    guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    return raw
  }

  /// Inputs used to decide whether the empty composer should display a next-message suggestion.
  public struct VisibilityInput: Equatable, Sendable {
    public var isConnected: Bool
    public var status: SessionStatus
    public var isActivelyRunning: Bool
    public var origin: SessionOrigin
    public var hasWaitingPermission: Bool
    public var hasLimitReached: Bool
    public var isSwitchingAgent: Bool
    public var isRewound: Bool
    public var hasRunningTask: Bool
    public var hasDraftText: Bool
    public var hasAttachments: Bool
    public var hasComments: Bool
    public var isHistoryOpen: Bool
    public var isBrowsingHistory: Bool
    public var isPickerOpen: Bool

    public init(
      isConnected: Bool,
      status: SessionStatus,
      isActivelyRunning: Bool,
      origin: SessionOrigin,
      hasWaitingPermission: Bool = false,
      hasLimitReached: Bool = false,
      isSwitchingAgent: Bool = false,
      isRewound: Bool = false,
      hasRunningTask: Bool = false,
      hasDraftText: Bool = false,
      hasAttachments: Bool = false,
      hasComments: Bool = false,
      isHistoryOpen: Bool = false,
      isBrowsingHistory: Bool = false,
      isPickerOpen: Bool = false
    ) {
      self.isConnected = isConnected
      self.status = status
      self.isActivelyRunning = isActivelyRunning
      self.origin = origin
      self.hasWaitingPermission = hasWaitingPermission
      self.hasLimitReached = hasLimitReached
      self.isSwitchingAgent = isSwitchingAgent
      self.isRewound = isRewound
      self.hasRunningTask = hasRunningTask
      self.hasDraftText = hasDraftText
      self.hasAttachments = hasAttachments
      self.hasComments = hasComments
      self.isHistoryOpen = isHistoryOpen
      self.isBrowsingHistory = isBrowsingHistory
      self.isPickerOpen = isPickerOpen
    }
  }

  /// Mirrors the desktop composer's idle-placeholder guard: a suggestion only appears when the
  /// session is idle (or waiting on background work), connected, and nothing else owns the input.
  public static func canDisplay(_ input: VisibilityInput) -> Bool {
    guard input.isConnected else { return false }
    guard !input.isActivelyRunning else { return false }
    guard input.status != .starting, input.status != .awaitingPermission, input.status != .authRequired else {
      return false
    }
    guard input.origin != .task, input.origin != .subagent, input.origin != .botWork else { return false }
    guard !input.hasWaitingPermission, !input.hasLimitReached, !input.isSwitchingAgent, !input.isRewound,
      !input.hasRunningTask
    else { return false }
    guard !input.hasDraftText, !input.hasAttachments, !input.hasComments, !input.isHistoryOpen,
      !input.isBrowsingHistory, !input.isPickerOpen
    else { return false }
    return true
  }
}

/// Tracks client-side dismissal and optimistic suppression while a send is in flight, mirroring
/// desktop `threads.ts` suggestion holds so failed sends can restore an unsuperseded suggestion.
public struct PromptSuggestionState: Equatable, Sendable {
  public struct HoldToken: Hashable, Sendable {
    fileprivate let id: UInt64
  }

  private struct Hold: Equatable, Sendable {
    let id: UInt64
    let clearedSuggestion: String?
    var superseded: Bool
  }

  private var nextId: UInt64 = 1
  private var dismissedSuggestion: String?
  private var lastObservedSuggestion: String?
  private var holds: [Hold] = []

  public init() {}

  /// Updates tracking from the latest host session state. Leaving idle or receiving a different
  /// suggestion supersedes active send holds and clears a stale dismissal.
  public mutating func observe(suggestion raw: String?, isActivelyRunning: Bool) {
    let normalized = PromptSuggestion.acceptedText(raw)
    if normalized != lastObservedSuggestion {
      if dismissedSuggestion != nil, normalized != dismissedSuggestion {
        dismissedSuggestion = nil
      }
      for index in holds.indices {
        if normalized != holds[index].clearedSuggestion {
          holds[index].superseded = true
        }
      }
      lastObservedSuggestion = normalized
    }
    if isActivelyRunning {
      for index in holds.indices {
        holds[index].superseded = true
      }
    }
  }

  /// Hides the current suggestion on this device until the host emits a new one.
  public mutating func dismiss(current raw: String?) {
    dismissedSuggestion = PromptSuggestion.acceptedText(raw)
  }

  /// Optimistically hides the current suggestion when a send begins.
  public mutating func beginSend(current raw: String?) -> HoldToken {
    let token = HoldToken(id: nextId)
    nextId &+= 1
    holds.append(Hold(id: token.id, clearedSuggestion: PromptSuggestion.acceptedText(raw), superseded: false))
    return token
  }

  /// Releases a send hold. If the send failed before the host superseded the suggestion, the
  /// suggestion becomes visible again; if it succeeded, it stays hidden until a fresh suggestion
  /// arrives from the host.
  public mutating func endSend(_ token: HoldToken, failed: Bool) {
    guard let index = holds.firstIndex(where: { $0.id == token.id }) else { return }
    let hold = holds.remove(at: index)
    if !failed, !hold.superseded, let cleared = hold.clearedSuggestion {
      // Keep the just-sent turn's suggestion hidden until the host clears or replaces it.
      dismissedSuggestion = cleared
    }
  }

  /// Returns the suggestion eligible to display, or nil when dismissed or suppressed in flight.
  public func visible(from raw: String?) -> String? {
    guard let text = PromptSuggestion.acceptedText(raw) else { return nil }
    if !holds.isEmpty { return nil }
    if dismissedSuggestion == text { return nil }
    return text
  }
}
