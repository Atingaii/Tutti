import Foundation
import Observation
import Testing

@testable import KettuKit

struct TokenUnitTests {
  /// The right-hand side is what desktop's `Intl.NumberFormat('en-US', { notation: 'compact',
  /// maximumFractionDigits: 1 })` writes for the same number.
  @Test(
    arguments: [
      (0, "0"), (7, "7"), (999, "999"), (999.95, "1K"), (1000, "1K"), (1049, "1K"), (1050, "1.1K"),
      (99_950, "100K"), (123_456, "123.5K"), (999_949, "999.9K"), (999_950, "1M"), (1_000_000, "1M"),
      (9_760_000, "9.8M"), (999_950_000, "1B"), (1_600_000_000, "1.6B"), (1e12, "1T"), (1e15, "1000T"),
      (Double(Int.max), "9,223,372T"), (-1500, "-1.5K"),
    ] as [(Double, String)])
  func kmbMatchesDesktop(count: Double, expected: String) {
    #expect(TokenUnit.kmb.text(count) { _ in "locale" } == expected)
  }

  @Test func followingTheLanguageKeepsThePlacesOwnForm() {
    #expect(TokenUnit.locale.text(9_760_000) { "\(Int($0))" } == "9760000")
  }

  @Test func storeKeepsTheChoiceAndTellsReaders() throws {
    let suite = "token-unit-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = TokenUnitStore(defaults: defaults)

    defaults.set("furlongs", forKey: TokenUnit.storageKey)
    #expect(store.unit == .locale)

    nonisolated(unsafe) var told = false
    withObservationTracking {
      _ = store.unit
    } onChange: {
      told = true
    }
    store.unit = .kmb

    #expect(told)
    #expect(TokenUnitStore(defaults: defaults).unit == .kmb)
  }
}
