import ActivityKit
import AppIntents
import Foundation
import KettuKit

/// Bridges interactive Live Activity buttons to the main app process so widget extensions never
/// open network connections directly.
enum LiveAnswers {
  nonisolated(unsafe) static var answer: (@MainActor (PushNotice, Bool) async -> Void)?
  /// Callback for quick option selection (single-select question index or permission optionId).
  nonisolated(unsafe) static var answerOption: (@MainActor (PushNotice, String, Bool, Bool) async -> Void)?
  /// Callback for explicitly dismissing the current Live Activity and recording its dismiss key.
  nonisolated(unsafe) static var dismiss: (@MainActor (String?) async -> Void)?

  /// The request as the intents carry it.
  nonisolated static func encode(_ notice: PushNotice) -> String {
    (try? JSONEncoder().encode(notice)).map { String(decoding: $0, as: UTF8.self) } ?? ""
  }

  @MainActor static func perform(_ text: String, allow: Bool) async {
    guard let notice = try? JSONDecoder().decode(PushNotice.self, from: Data(text.utf8)) else { return }
    await answer?(notice, allow)
  }

  @MainActor static func performOption(_ text: String, optionId: String, isQuestion: Bool, allows: Bool) async {
    guard let notice = try? JSONDecoder().decode(PushNotice.self, from: Data(text.utf8)) else { return }
    await answerOption?(notice, optionId, isQuestion, allows)
  }

  @MainActor static func performDismiss(_ dismissKey: String?) async {
    if let dismiss {
      await dismiss(dismissKey)
      return
    }
    // Cold-launch fallback before AppDelegate wires hooks: record dismissKey and end directly.
    if let folder = AppGroup.container {
      let file = AppGroupFile.liveActivity(in: folder)
      var snapshot = file.read() ?? LocalActivitySnapshot()
      if let dismissKey, !dismissKey.isEmpty {
        snapshot.markDismissed(dismissKey)
      }
      snapshot.entries.removeAll()
      snapshot.previous.removeAll()
      try? file.write(snapshot)
    }
    for activity in Activity<WaitingRequestsAttributes>.activities {
      await activity.end(nil, dismissalPolicy: .immediate)
    }
  }
}

/// Allow once, from the Live Activity; iOS unlocks the phone for it first.
struct AllowRequestIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Allow once"
  static let isDiscoverable = false
  static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

  @Parameter(title: "Request") var request: String

  init() {}

  init(_ notice: PushNotice) {
    request = LiveAnswers.encode(notice)
  }

  func perform() async throws -> some IntentResult {
    await LiveAnswers.perform(request, allow: true)
    return .result()
  }
}

/// Deny, from the Live Activity, without unlocking the phone.
struct DenyRequestIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Deny"
  static let isDiscoverable = false

  @Parameter(title: "Request") var request: String

  init() {}

  init(_ notice: PushNotice) {
    request = LiveAnswers.encode(notice)
  }

  func perform() async throws -> some IntentResult {
    await LiveAnswers.perform(request, allow: false)
    return .result()
  }
}

/// Submits a single-select question option from the Live Activity or Lock Screen without opening the app.
struct AnswerQuestionOptionIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Answer question"
  static let isDiscoverable = false
  static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

  @Parameter(title: "Request") var request: String
  @Parameter(title: "Option") var optionId: String

  init() {}

  init(_ notice: PushNotice, optionId: String) {
    self.request = LiveAnswers.encode(notice)
    self.optionId = optionId
  }

  func perform() async throws -> some IntentResult {
    await LiveAnswers.performOption(request, optionId: optionId, isQuestion: true, allows: false)
    return .result()
  }
}

/// Submits an allowing permission option (Allow once / Always allow); requires unlocking the phone.
struct AnswerPermissionOptionIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Answer permission"
  static let isDiscoverable = false
  static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

  @Parameter(title: "Request") var request: String
  @Parameter(title: "Option") var optionId: String
  @Parameter(title: "Allows") var allows: Bool

  init() {}

  init(_ notice: PushNotice, optionId: String, allows: Bool) {
    self.request = LiveAnswers.encode(notice)
    self.optionId = optionId
    self.allows = allows
  }

  func perform() async throws -> some IntentResult {
    await LiveAnswers.performOption(request, optionId: optionId, isQuestion: false, allows: allows)
    return .result()
  }
}

/// Submits a denying permission option from 3-way quick options without requiring phone unlock.
struct DenyPermissionOptionIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Deny permission"
  static let isDiscoverable = false

  @Parameter(title: "Request") var request: String
  @Parameter(title: "Option") var optionId: String

  init() {}

  init(_ notice: PushNotice, optionId: String) {
    self.request = LiveAnswers.encode(notice)
    self.optionId = optionId
  }

  func perform() async throws -> some IntentResult {
    await LiveAnswers.performOption(request, optionId: optionId, isQuestion: false, allows: false)
    return .result()
  }
}

/// Immediately dismisses the current Live Activity (used on error, ended, limit, and sync-paused states)
/// without unlocking the phone.
struct DismissActivityIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Dismiss Live Activity"
  static let isDiscoverable = false

  @Parameter(title: "Dismiss key", default: "") var dismissKey: String

  init() {}

  init(dismissKey: String? = nil) {
    self.dismissKey = dismissKey ?? ""
  }

  func perform() async throws -> some IntentResult {
    await LiveAnswers.performDismiss(dismissKey.isEmpty ? nil : dismissKey)
    return .result()
  }
}
