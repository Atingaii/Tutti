import KettuKit
import SwiftUI

/// Follow iPhone and the two languages, each in its own name with the language's name under it, the
/// chosen one checked. A choice applies at once.
struct LanguageView: View {
  @Environment(AppModel.self) private var app

  var body: some View {
    Form {
      Section {
        row(.system)
        row(.english)
        row(.simplifiedChinese)
      } footer: {
        FormFootnoteMark {
          Text("Agents keep answering in the language you write to them.")
        }
      }

      if let settings = URL(string: UIApplication.openSettingsURLString) {
        Section {
          Link(destination: settings) {
            SetRow(Text("Language in iOS Settings"), lead: .icon(.settings)) {
              Image(icon: .external).font(Typography.icon(15)).foregroundStyle(Palette.faint)
            }
          }
        } footer: {
          FormFootnoteMark {
            Text("iOS keeps a language for each app too. Changing it there changes it here.")
          }
        }
      }
    }
    .formPage(Text("Language"), subtitle: Text("On this \(UIDevice.current.model)"))
  }

  private func row(_ choice: AppLanguage) -> some View {
    // A language already named in the interface's language needs no second line.
    let named = choice != .system && choice.languageName == choice.ownName
    let on = choice == app.language
    return SetAction(chevron: false) {
      app.language = choice
    } row: {
      SetRow(choice.title, note: named ? nil : Text(verbatim: choice.languageName)) {
        if on { Image(icon: .check).font(Typography.icon(17, .semibold)).foregroundStyle(Palette.control) }
      }
    }
    .accessibilityAddTraits(on ? .isSelected : [])
  }
}

extension AppLanguage {
  /// Languages are named in themselves, so each reads right whichever one is showing.
  var title: Text {
    switch self {
    case .system: Text("Follow \(UIDevice.current.model)")
    case .english: Text(verbatim: "English")
    case .simplifiedChinese: Text(verbatim: "简体中文")
    }
  }

  /// The language in its own name; nil for following the system.
  var ownName: String? {
    switch self {
    case .system: nil
    case .english: "English"
    case .simplifiedChinese: "简体中文"
    }
  }

  /// The language this choice shows.
  var localization: String {
    let system = AppLanguage.systemLanguages(in: .standard)
    return localization(from: Bundle.main.localizations, systemLanguages: system) ?? "en"
  }

  /// The shown language named in the interface's language: "English", "Chinese, Simplified".
  var languageName: String {
    ShownLanguage.locale.localizedString(forIdentifier: localization) ?? localization
  }

  /// Settings' value for the Language row: the shown language in its own name.
  var shownName: Text {
    switch self {
    case .system:
      let shown = localization
      return Text(verbatim: Locale(identifier: shown).localizedString(forIdentifier: shown) ?? shown)
    case .english, .simplifiedChinese: return title
    }
  }
}
