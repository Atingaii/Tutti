import Foundation

/// What sending a message does while a turn is already running on this device.
public enum RunningSendMode: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
  /// Adds the message to the queue until the running turn finishes.
  case queue
  /// Steers the message into the running turn right away when the agent supports steering.
  case steer

  public var id: String { rawValue }

  /// UserDefaults key for this device's running-turn send behavior.
  public static let storageKey = "runningSendMode"

  /// Reads the stored mode from `defaults`, falling back to `.queue` when absent or invalid.
  public static func current(in defaults: UserDefaults = .standard) -> RunningSendMode {
    defaults.string(forKey: storageKey).flatMap(Self.init(rawValue:)) ?? .queue
  }

  /// Resolves the active delivery mode for a running turn given the agent's steering capability.
  /// Agents that cannot steer always fall back to queueing rather than cancelling the turn.
  public func effectiveMode(supportsSteering: Bool) -> RunningSendMode {
    self == .steer && supportsSteering ? .steer : .queue
  }
}

/// Device-local input and sending preference keys and readers.
public enum ComposerPreferences {
  /// UserDefaults key for whether Return submits a message instead of inserting a newline.
  public static let returnToSendKey = "returnToSend"

  /// UserDefaults key for what sending does while a turn is running.
  public static let runningSendModeKey = RunningSendMode.storageKey

  /// UserDefaults key for whether a message started on an expired prompt cache brings a reminder
  /// (on by default).
  public static let cacheExpiryNoticeKey = "promptCacheExpiryNotice"

  /// UserDefaults key for whether a sharp drop in prompt cache hits is told after a turn (off by
  /// default).
  public static let cacheDropNoticeKey = "promptCacheDropNotice"

  /// Reads whether Return-to-send is enabled on this device (defaults to `false`).
  public static func returnToSend(in defaults: UserDefaults = .standard) -> Bool {
    defaults.bool(forKey: returnToSendKey)
  }
}

/// Hardware keyboard modifier flags relevant to Return-key handling in a composer.
public struct ReturnKeyModifiers: OptionSet, Hashable, Sendable {
  public let rawValue: Int

  public init(rawValue: Int) {
    self.rawValue = rawValue
  }

  public static let shift = Self(rawValue: 1 << 0)
  public static let alternate = Self(rawValue: 1 << 1)
  public static let command = Self(rawValue: 1 << 2)
  public static let control = Self(rawValue: 1 << 3)
}

/// Action resolved for a Return or Enter key press in a multi-line composer field.
public enum ReturnKeyAction: Equatable, Sendable {
  /// Pass the event through to UIKit without intervention (e.g. active IME composition or default newline).
  case passthrough
  /// Insert a literal newline without triggering submission.
  case insertNewline
  /// Submit the message without inserting a newline.
  case submit
}

/// Pure rules for soft and hardware Return-key handling in multi-line composers.
public enum ReturnKeyPolicy {
  /// Resolves how a hardware Return or Keypad Enter press should behave.
  ///
  /// - IME composition (`isComposing == true`) always passes through so candidates commit normally.
  /// - When `returnToSend` is on: plain Return and Cmd+Return submit; Shift+Return and Option+Return
  ///   insert a newline.
  /// - When `returnToSend` is off: Cmd+Return submits; plain Return and Shift+Return pass through to
  ///   insert a newline.
  public static func resolveHardwareReturn(
    returnToSend: Bool,
    hasSubmitHandler: Bool,
    isComposing: Bool,
    modifiers: ReturnKeyModifiers
  ) -> ReturnKeyAction {
    guard !isComposing, hasSubmitHandler else { return .passthrough }
    if modifiers.contains(.control) { return .passthrough }

    if modifiers == .command {
      return .submit
    }

    guard returnToSend else {
      return .passthrough
    }

    if modifiers.isEmpty {
      return .submit
    }

    if !modifiers.contains(.command),
      modifiers.contains(.shift) || modifiers.contains(.alternate)
    {
      return .insertNewline
    }

    return .passthrough
  }

  /// Returns `true` when a soft-keyboard Return key press should be intercepted as a submit action
  /// instead of inserting a newline.
  public static func shouldSubmitSoftReturn(
    returnToSend: Bool,
    hasSubmitHandler: Bool,
    isComposing: Bool,
    isPasting: Bool,
    isInsertingNewline: Bool,
    replacementText: String
  ) -> Bool {
    guard returnToSend, hasSubmitHandler, !isComposing, !isPasting, !isInsertingNewline else {
      return false
    }
    return replacementText == "\n"
  }
}
