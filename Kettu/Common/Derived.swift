import Observation
import SwiftUI

/// A value worked out of observed ones that change far more often than it does, such as whether
/// anything waits for you out of every session's summary. It is worked out again once something it
/// read changed, and a view that reads it draws again only when it came out different.
@Observable
final class Derived<Value: Equatable> {
  private var kept: Value?
  @ObservationIgnored private var make: (() -> Value)?

  // Avoid Swift 6.3 inlining a back-deployed isolated deinit, as in ObservedValue.
  nonisolated deinit {}

  /// The value, which `make` works out; the first `make` given is the one kept. Asked for in the
  /// turn of the run loop something changed in, it is still the one before, and the view that asked
  /// is told of the new one on the next turn. Working it out here would make the view read all that
  /// `make` reads.
  func value(_ make: @escaping () -> Value) -> Value {
    if let kept { return kept }
    self.make = make
    let first = read(make)
    kept = first
    return first
  }

  private func read(_ make: () -> Value) -> Value {
    withObservationTracking(make) { [weak self] in
      // Told before the new value is there, on the main actor with everything the views read.
      MainActor.assumeIsolated {
        guard let self else { return }
        Task { self.refresh() }
      }
    }
  }

  private func refresh() {
    guard let make else { return }
    let next = read(make)
    if next != kept { kept = next }
  }
}

/// A page made without anything given to it, such as a tab's root. The tabs draw again for a dot on
/// one of them, and a page is not drawn again with them: the objects its state starts from are new
/// each time it is made, which SwiftUI takes for a change.
struct StandingPage<Page: View>: View, Equatable {
  @ViewBuilder let page: () -> Page

  var body: some View { page() }

  nonisolated static func == (_: Self, _: Self) -> Bool { true }
}
