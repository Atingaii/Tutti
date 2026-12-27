import Foundation
import Observation

/// How compact token counts are abbreviated, matching desktop's `usage.tokenUnit`.
public enum TokenUnit: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
  /// In the language's own units: 万 and 亿 in Chinese.
  case locale
  /// Always K, M and B.
  case kmb

  public var id: String { rawValue }

  /// UserDefaults key for this device's token unit, in the App Group so the widgets read it too.
  public static let storageKey = "tokenUnit"

  /// Resolves a stored raw value, falling back to `.locale` when absent or unrecognized.
  public static func resolve(_ rawValue: String?) -> TokenUnit {
    rawValue.flatMap(Self.init(rawValue:)) ?? .locale
  }

  /// A token count in this unit. `followingLanguage` is how the calling place writes it under
  /// `.locale`, which differs in precision from place to place.
  public func text(_ count: Double, followingLanguage: (Double) -> String) -> String {
    switch self {
    case .locale: followingLanguage(count)
    case .kmb: Self.abbreviated(count)
    }
  }

  /// Desktop's K / M / B form: `en-US` compact notation with at most one decimal, halves rounded
  /// up as `Intl.NumberFormat` does.
  private static func abbreviated(_ count: Double) -> String {
    count.formatted(
      .number.notation(.compactName).precision(.fractionLength(0...1))
        .rounded(rule: .toNearestOrAwayFromZero).locale(Locale(identifier: "en_US")))
  }
}

/// This device's token unit. Reading `unit` while a view's body runs makes that view follow a
/// change, so pages already open redraw.
public final class TokenUnitStore: Observable, @unchecked Sendable {
  public static let shared = TokenUnitStore(defaults: UserDefaults(suiteName: AppGroup.id) ?? .standard)

  /// UserDefaults is safe from any thread, and it is the only state here.
  private let defaults: UserDefaults
  private let registrar = ObservationRegistrar()

  public init(defaults: UserDefaults) {
    self.defaults = defaults
  }

  public var unit: TokenUnit {
    get {
      registrar.access(self, keyPath: \.unit)
      return TokenUnit.resolve(defaults.string(forKey: TokenUnit.storageKey))
    }
    set {
      registrar.withMutation(of: self, keyPath: \.unit) {
        defaults.set(newValue.rawValue, forKey: TokenUnit.storageKey)
      }
    }
  }
}
