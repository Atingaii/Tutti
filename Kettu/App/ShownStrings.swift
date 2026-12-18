import KettuKit
import SwiftUI

// The interface's strings and formats in the shown language. These stand in for Foundation's own
// of the same name across the app, which read the language the app started in.

extension String {
  nonisolated init(localized key: String.LocalizationValue) {
    self.init(localized: key, bundle: ShownLanguage.resources(of: .main), locale: ShownLanguage.locale)
  }

  /// A resource made before the language changed, worded in the shown one.
  nonisolated init(shown resource: LocalizedStringResource) {
    self.init(localized: resource.shown)
  }
}

extension AttributedString {
  nonisolated init(localized key: String.LocalizationValue) {
    self.init(localized: key, bundle: ShownLanguage.resources(of: .main), locale: ShownLanguage.locale)
  }
}

extension LocalizedStringResource {
  nonisolated var shown: LocalizedStringResource {
    var resource = self
    resource.locale = ShownLanguage.locale
    return resource
  }
}

extension Date {
  nonisolated func formatted<Style: Foundation.FormatStyle>(_ style: Style) -> Style.FormatOutput
  where Style.FormatInput == Date {
    style.locale(ShownLanguage.locale).format(self)
  }

  nonisolated func formatted(date: Date.FormatStyle.DateStyle, time: Date.FormatStyle.TimeStyle) -> String {
    Date.FormatStyle(date: date, time: time, locale: ShownLanguage.locale).format(self)
  }
}

extension Duration {
  nonisolated func formatted<Style: FormatStyle>(_ style: Style) -> Style.FormatOutput
  where Style.FormatInput == Duration {
    style.locale(ShownLanguage.locale).format(self)
  }
}

extension Range where Bound == Date {
  nonisolated func formatted<Style: FormatStyle>(_ style: Style) -> Style.FormatOutput
  where Style.FormatInput == Range<Date> {
    style.locale(ShownLanguage.locale).format(self)
  }
}

extension Sequence {
  nonisolated func formatted<Style: FormatStyle>(_ style: Style) -> Style.FormatOutput where Style.FormatInput == Self {
    style.locale(ShownLanguage.locale).format(self)
  }
}

extension BinaryInteger {
  nonisolated func formatted<Style: FormatStyle>(_ style: Style) -> Style.FormatOutput where Style.FormatInput == Self {
    style.locale(ShownLanguage.locale).format(self)
  }
}

extension BinaryFloatingPoint {
  nonisolated func formatted<Style: FormatStyle>(_ style: Style) -> Style.FormatOutput where Style.FormatInput == Self {
    style.locale(ShownLanguage.locale).format(self)
  }
}
