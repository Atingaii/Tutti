import KettuKit
import SwiftUI

/// What stands where the answers appear while no request is shown: a composer, most of the time.
struct AnswersPlace {
  /// The page it is on. Another page starts afresh.
  let page: String
  /// Whether the page is the one in front of the user.
  let onScreen: Bool
  /// Whether the page shows what the computer has now, so a request that comes is a new one.
  let live: Bool
  /// Whether the composer has the keyboard.
  let writing: Bool
  let keyboard: KeyboardInsetObserver
}

extension View {
  /// Holds the answers in this view back for a moment when they have only just come up, unless the
  /// user turned to them or answered the request before them here.
  /// `id` is the request shown, `chosen` the one the user last turned to, `answeredHere` tells
  /// whether a request that went was answered on this device, and `says` is read out once the
  /// answers work. With a `place`, they wait longer when a message was being written.
  func holdsAnswers(
    _ id: String?, chosen: String? = nil, place: AnswersPlace? = nil, answeredHere: @escaping (String) -> Bool,
    says: @escaping () -> String?
  ) -> some View {
    modifier(HoldsAnswers(id: id, chosen: chosen, place: place, answeredHere: answeredHere, says: says))
  }

  /// The same for cards under one another, each with its answers, by their `answersId` from the top.
  func holdsAnswers(ofCards ids: [String], asks: PendingAsks) -> some View {
    holdsAnswers(
      ids.isEmpty ? nil : ids.joined(separator: "\n"),
      answeredHere: { old in
        AnswerPause.stands(old.split(separator: "\n").map(String.init), ids) {
          asks.answeredHere(itemId: $0, now: ids)
        }
      }, says: { nil })
  }

  /// Holds the answers in a drawer back while it comes up: it slides under the finger that opened
  /// it, and a second tap there must not answer.
  func holdsAnswersWhileOpening() -> some View { modifier(HoldsAnswersWhileOpening(always: true)) }

  /// Holds a card's answers back as it comes up, where nothing around it does with `holdsAnswers`.
  func holdsNewAnswers() -> some View { modifier(HoldsAnswersWhileOpening(always: false)) }
}

extension EnvironmentValues {
  /// `holdsAnswers` around this view says when its answers work.
  @Entry fileprivate var answersAreHeld = false
}

private struct HoldsAnswersWhileOpening: ViewModifier {
  let always: Bool
  @Environment(\.answersAreHeld) private var answersAreHeld
  @State private var isOpen = false

  func body(content: Content) -> some View {
    content
      .disabled(!isOpen && (always || !answersAreHeld))
      .task {
        guard !isOpen else { return }
        try? await Task.sleep(for: AnswerPause.slide + AnswerPause.length)
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.15)) { isOpen = true }
      }
  }
}

/// Disabled, a button drops a tap or a key instead of keeping it; scrolling and swiping go on.
struct HoldsAnswers: ViewModifier {
  let id: String?
  let chosen: String?
  let place: AnswersPlace?
  let answeredHere: (String) -> Bool
  let says: () -> String?
  @Environment(\.scenePhase) private var scenePhase
  @State private var pause = AnswerPause()
  @State private var page: String?
  /// A message was being written when the request came whose answers wait.
  @State private var wasWriting = false

  private struct Shown: Equatable {
    let id: String?
    let page: String?
    let onScreen: Bool
    let inUse: Bool
  }

  /// What the wait belongs to: it starts anew when one of these changes.
  private struct Wait: Equatable {
    let id: String?
    let page: String?
    let onScreen: Bool
  }

  private var shown: Shown {
    Shown(
      id: id, page: place?.page, onScreen: place.map { $0.onScreen && scenePhase != .background } ?? true,
      inUse: place.map { $0.live || $0.writing } ?? false)
  }

  func body(content: Content) -> some View {
    let shown = shown
    let held = (page == shown.page ? pause : AnswerPause()).holds(id, chosen: chosen, answeredHere: answeredHere)
    content
      .environment(\.answersAreHeld, true)
      .disabled(held)
      .onChange(of: shown, initial: true) { old, new in
        if page != new.page {
          page = new.page
          pause.leave()
        }
        guard new.onScreen else { return pause.leave() }
        if new.id != nil {
          if !held {
            pause.settle(new.id)
            wasWriting = false
          } else if new.id != pause.settled {
            pause.pass()
            if old.id != new.id, place?.writing == true { wasWriting = true }
          }
        } else if new.inUse {
          pause.standEmpty()
          wasWriting = false
        }
        // With nothing shown and no place it is settled below, since the next one may come right after.
      }
      .task(id: Wait(id: id, page: shown.page, onScreen: shown.onScreen)) {
        guard shown.onScreen, place == nil || id != nil, pause.settled != id else { return }
        let writing = wasWriting || place?.writing == true
        if writing, let keyboard = place?.keyboard {
          // Up to a point, so that the answers never stay held.
          for _ in 0..<40 where keyboard.isVisible && !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
          }
        }
        try? await Task.sleep(for: pause.wait(writing: writing))
        guard !Task.isCancelled, pause.settled != id, place == nil || pause.holds(id) else { return }
        let opening = pause.isOpening
        // Only this fades: the turn to the new request keeps the page's own animation.
        withAnimation(.easeOut(duration: 0.15)) { pause.settle(id) }
        wasWriting = false
        // A page that opens is read out by itself.
        if id != nil, !opening, let words = says() { AccessibilityNotification.Announcement(words).post() }
      }
  }
}

extension OpenRequest {
  /// What it asks for, to be read out.
  func spoken(folder: String?) -> String {
    if case .permission(let tool) = self {
      let subject = AskedSubject(tool, folder: folder)
      return subject.isMissing ? subject.missingWords : subject.line
    }
    return String(localized: "Request")
  }
}
