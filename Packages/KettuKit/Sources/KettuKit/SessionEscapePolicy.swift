import Foundation

/// What pressing `esc` on a hardware keyboard does in a session screen.
public enum SessionEscapeAction: Equatable, Sendable {
  /// Dismiss the topmost non-dimmed presented controller (such as an iPad popover).
  case dismissPresented
  /// Close the in-window `PopMenu`.
  case closePopMenu
  /// Close the sent-message history list shown in place of the composer.
  case closeHistory
  /// Close the in-thread find bar.
  case closeFind
  /// Close the open session drawer.
  case closeDrawer
  /// Decline or deny the waiting request without cancelling the running turn.
  case denyWaitingRequest
  /// Stop the running turn when no request is waiting.
  case stopTurn
  /// Leave `esc` unhandled (for example, a non-dismissible cover or an active draft while waiting).
  case ignore
}

/// Pure decision policy for hardware-keyboard `esc` in a session screen.
public enum SessionEscapePolicy {
  public struct State: Equatable, Sendable {
    /// Current session status (`nil` before the session loads).
    public var status: SessionStatus?
    /// A presented sheet, popover, or alert currently lies over the window.
    public var hasPresentedCover: Bool
    /// Whether the topmost presented controller allows interactive dismissal.
    public var canDismissPresented: Bool
    /// Whether an in-window `PopMenu` is open.
    public var isPopMenuOpen: Bool
    /// Whether the composer's sent-message history list is open.
    public var isHistoryOpen: Bool
    /// Whether the in-thread find bar is open.
    public var isFinding: Bool
    /// Whether a session drawer (outline, audio, plugin, etc.) is open.
    public var hasDrawer: Bool
    /// Whether a blocking request is currently waiting for the user.
    public var hasWaitingRequest: Bool
    /// Whether that waiting request can be declined right now (connected, addressable, not watch-only).
    public var canDenyWaitingRequest: Bool
    /// Whether the user is actively typing a non-empty draft in the composer.
    public var hasActiveComposerDraft: Bool

    public init(
      status: SessionStatus?,
      hasPresentedCover: Bool = false,
      canDismissPresented: Bool = false,
      isPopMenuOpen: Bool = false,
      isHistoryOpen: Bool = false,
      isFinding: Bool = false,
      hasDrawer: Bool = false,
      hasWaitingRequest: Bool = false,
      canDenyWaitingRequest: Bool = false,
      hasActiveComposerDraft: Bool = false
    ) {
      self.status = status
      self.hasPresentedCover = hasPresentedCover
      self.canDismissPresented = canDismissPresented
      self.isPopMenuOpen = isPopMenuOpen
      self.isHistoryOpen = isHistoryOpen
      self.isFinding = isFinding
      self.hasDrawer = hasDrawer
      self.hasWaitingRequest = hasWaitingRequest
      self.canDenyWaitingRequest = canDenyWaitingRequest
      self.hasActiveComposerDraft = hasActiveComposerDraft
    }
  }

  /// Whether the session screen should register the hardware-keyboard `esc` shortcut.
  /// Disabled while dimmed by a modal sheet/alert or while neither a turn nor a waiting request is active,
  /// so UIKit and SwiftUI handle `esc` natively.
  public static func isShortcutEnabled(
    isActiveScreen: Bool,
    isDimmed: Bool,
    status: SessionStatus?,
    hasWaitingRequest: Bool
  ) -> Bool {
    guard isActiveScreen, !isDimmed else { return false }
    return status?.isRunning == true || hasWaitingRequest
  }

  /// Resolves what `esc` does for the current session screen state.
  public static func resolve(_ state: State) -> SessionEscapeAction {
    if state.hasPresentedCover {
      return state.canDismissPresented ? .dismissPresented : .ignore
    }
    if state.isPopMenuOpen { return .closePopMenu }
    if state.isHistoryOpen { return .closeHistory }
    if state.isFinding { return .closeFind }
    if state.hasDrawer { return .closeDrawer }

    let waiting = state.hasWaitingRequest || state.status == .awaitingPermission
    if waiting {
      guard !state.hasActiveComposerDraft, state.canDenyWaitingRequest else { return .ignore }
      return .denyWaitingRequest
    }

    if state.status == .running {
      return .stopTurn
    }
    return .ignore
  }

  /// Picks the reject/decline option for a permission, plan, or MCP elicitation request when `esc` is pressed.
  public static func declineOption(
    in options: [PendingPermission.Option],
    preferNote: Bool = false
  ) -> PendingPermission.Option? {
    if preferNote, let note = options.first(where: { $0.note == true }) {
      return note
    }
    return options.first { $0.kind == .rejectOnce }
      ?? options.first { !$0.kind.allows }
  }
}
