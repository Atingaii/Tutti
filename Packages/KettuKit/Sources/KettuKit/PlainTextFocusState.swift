import Foundation

/// Tracks desired and active focus for a UIKit-backed text view across SwiftUI updates and
/// window attach/detach cycles, such as pushing and popping views in a navigation stack.
///
/// Focus requested before the view first enters a window (for example when a reply box or sheet
/// opens focused) is preserved until it attaches. Once a view that has already been on screen
/// detaches from its window, pending focus is cleared so returning to the screen never re-claims
/// the keyboard during a navigation pop transition.
public struct PlainTextFocusState: Equatable, Sendable {
  /// Side effects the UIKit text view and SwiftUI binding should apply after a state transition.
  public struct Effect: Equatable, Sendable {
    /// Whether the UIKit text view should resign first responder.
    public var shouldResign: Bool
    /// Whether the UIKit text view should become first responder (after any active transition).
    public var shouldFocus: Bool
    /// Whether the SwiftUI `isFocused` binding should be reset to `false`.
    public var shouldClearBinding: Bool

    public init(shouldResign: Bool = false, shouldFocus: Bool = false, shouldClearBinding: Bool = false) {
      self.shouldResign = shouldResign
      self.shouldFocus = shouldFocus
      self.shouldClearBinding = shouldClearBinding
    }
  }

  public private(set) var hasEnteredWindow = false
  public private(set) var inWindow = false
  public private(set) var wantsFocus = false
  public private(set) var isFirstResponder = false

  public init() {}

  /// Whether the UIKit responder state differs from the desired in-window focus state.
  public var needsFocusSettling: Bool {
    isFirstResponder != (wantsFocus && inWindow)
  }

  /// Applies SwiftUI's latest `isFocused` and `isEnabled` values during `updateUIView`.
  @discardableResult
  public mutating func update(isFocused: Bool, isEnabled: Bool) -> Effect {
    if !inWindow && hasEnteredWindow {
      // The view was detached after being shown (for example covered by a pushed screen).
      // Never let a stale `isFocused = true` re-arm focus for when the screen pops back.
      wantsFocus = false
      return Effect(shouldResign: isFirstResponder, shouldClearBinding: isFocused)
    }
    wantsFocus = isFocused && isEnabled
    return Effect(
      shouldResign: !wantsFocus && isFirstResponder,
      shouldFocus: wantsFocus && inWindow && !isFirstResponder
    )
  }

  /// Records `UIView.willMove(toWindow:)`.
  @discardableResult
  public mutating func willMove(toWindow hasNextWindow: Bool) -> Effect {
    guard inWindow, !hasNextWindow else { return Effect() }
    inWindow = false
    let hadFocus = wantsFocus || isFirstResponder
    wantsFocus = false
    return Effect(shouldResign: isFirstResponder, shouldClearBinding: hadFocus)
  }

  /// Records `UIView.didMoveToWindow()`.
  @discardableResult
  public mutating func didMoveToWindow(hasWindow: Bool) -> Effect {
    if hasWindow {
      hasEnteredWindow = true
      inWindow = true
      return Effect(shouldFocus: wantsFocus && !isFirstResponder)
    }
    inWindow = false
    if hasEnteredWindow { wantsFocus = false }
    return Effect()
  }

  /// Records `UITextViewDelegate.textViewDidBeginEditing(_:)`.
  public mutating func didBeginEditing() {
    isFirstResponder = true
    wantsFocus = true
  }

  /// Records `UITextViewDelegate.textViewDidEndEditing(_:)`.
  public mutating func didEndEditing() {
    isFirstResponder = false
    wantsFocus = false
  }
}
