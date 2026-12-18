import Foundation
import os

/// The language chosen for the app, kept where iOS keeps its own per-app language: `AppleLanguages`
/// in the app's defaults domain, which is read at launch. Following the system means no entry there.
public enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
  case system
  case english = "en"
  case simplifiedChinese = "zh-Hans"

  public var id: String { rawValue }

  static let key = "AppleLanguages"

  /// The choice stored in `domain` alone, so the phone's own language list reads as following the system.
  public static func stored(in defaults: UserDefaults, domain: String) -> AppLanguage {
    guard let languages = defaults.persistentDomain(forName: domain)?[key] as? [String], let first = languages.first
    else { return .system }
    let supported = [english.rawValue, simplifiedChinese.rawValue]
    let match = Bundle.preferredLocalizations(from: supported, forPreferences: [first]).first ?? english.rawValue
    return AppLanguage(rawValue: match) ?? .english
  }

  /// The phone's own language list. Meaningful while following the system: the app's domain then has
  /// no entry, so the lookup falls through to the system-wide one.
  public static func systemLanguages(in defaults: UserDefaults) -> [String] {
    defaults.stringArray(forKey: key) ?? Locale.preferredLanguages
  }

  public func store(in defaults: UserDefaults) {
    switch self {
    case .system: defaults.removeObject(forKey: Self.key)
    case .english, .simplifiedChinese: defaults.set([rawValue], forKey: Self.key)
    }
  }

  /// Which of `localizations` the app shows with this choice, given the phone's `systemLanguages`.
  public func localization(from localizations: [String], systemLanguages: [String]) -> String? {
    let preferences = self == .system ? systemLanguages : [rawValue]
    return Bundle.preferredLocalizations(from: localizations, forPreferences: preferences).first
  }
}

/// The language the interface shows now. A bundle picks its language when the app starts, so a
/// language chosen later is read from its own resources instead, and dates and counts are worded
/// in it; nothing waits for the next launch.
public enum ShownLanguage {
  private struct State {
    var code: String?
    var locale = Locale.current
    var bundles: [String: Bundle] = [:]
  }

  private static let state = OSAllocatedUnfairLock(initialState: State())

  /// The localization shown, as `zh-Hans`; nil while it is the one the app started in.
  public static var code: String? { state.withLock { $0.code } }

  /// The shown language with the phone's own region, calendar and clock.
  public static var locale: Locale { state.withLock { $0.locale } }

  /// Shows `code`, one of `main`'s localizations.
  public static func show(_ code: String, in main: Bundle = .main) {
    let launched = main.preferredLocalizations.first
    state.withLock { state in
      state.bundles = [:]
      guard code != launched else {
        state.code = nil
        state.locale = .current
        return
      }
      state.code = code
      var parts = Locale.Components(locale: .current)
      var language = Locale.Language.Components(identifier: code)
      language.region = Locale.current.region
      parts.languageComponents = language
      state.locale = Locale(components: parts)
    }
  }

  /// `bundle`'s resources in the shown language, or `bundle` itself while it already shows it.
  public static func resources(of bundle: Bundle) -> Bundle {
    state.withLock { state in
      guard let code = state.code else { return bundle }
      if let found = state.bundles[bundle.bundlePath] { return found }
      let match = Bundle.preferredLocalizations(from: bundle.localizations, forPreferences: [code]).first
      let found = match.flatMap { bundle.path(forResource: $0, ofType: "lproj") }.flatMap(Bundle.init(path:)) ?? bundle
      state.bundles[bundle.bundlePath] = found
      return found
    }
  }
}
