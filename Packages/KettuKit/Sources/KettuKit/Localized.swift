import Foundation

/// Text from the package's string catalog.
func t(_ key: String.LocalizationValue) -> String {
  String(localized: key, bundle: ShownLanguage.resources(of: .module), locale: ShownLanguage.locale)
}
