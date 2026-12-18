import SwiftUI

/// Face ID: requiring it to open Kettu and how long Kettu may be away before it asks again, then
/// the answers inside Kettu that ask for it too.
struct LockView: View {
  @Environment(AppModel.self) private var app: AppModel?
  @AppStorage(AppLock.unlockKey) private var openKettu = false
  @AppStorage(AppLock.delayKey) private var delay = 0
  @AppStorage(AppLock.allowKey) private var beforeAllowing = false
  @AppStorage(AppLock.fullAccessKey) private var beforeFullAccess = false

  var body: some View {
    Form {
      Section {
        Toggle(isOn: $openKettu) {
          Label(AppLock.requireToOpenTitle, image: AppLock.biometryIcon)
        }
      } footer: {
        FormFootnoteMark {
          Text(
            "While locked, Tutti hides your sessions, replies and artifacts, in the App Switcher too. Notifications still arrive and follow Show details on the Lock Screen. Sessions keep running on your computers."
          )
        }
      }

      if openKettu {
        Section {
          ForEach(AppLock.delays, id: \.self) { seconds in
            ChoiceRow(title: name(seconds), on: delay == seconds) { delay = seconds }
          }
        } header: {
          Text("Lock after")
        } footer: {
          FormFootnoteMark {
            Text("How long Tutti may be out of sight before it asks again.")
          }
        }
      }

      Section {
        Toggle(isOn: $beforeAllowing) {
          Label("Require it to allow a request", image: .shieldCheck)
        }
        Toggle(isOn: $beforeFullAccess) {
          Label("Require it to choose Full access", image: .shield)
        }
      } footer: {
        FormFootnoteMark {
          Text(AppLock.allowRequestsFooter)
        }
      }

      Section {
        LabeledContent {
          Pill("Always on", tone: .ok)
        } label: {
          TwoLineLabel(
            title: Text("Terminal lock"),
            note: Text("Locks after 5 minutes away from a terminal"),
            icon: .terminal)
        }
      } footer: {
        FormFootnoteMark {
          Text(AppLock.terminalLockFooter)
        }
      }
    }
    .formPage(Text(AppLock.biometryTitle))
    .kettuProtectedSurface()
    .animation(.easeInOut(duration: 0.25), value: openKettu)
    .onChange(of: openKettu) { _, enabled in app?.lock.setEnabled(enabled) }
  }

  private func name(_ seconds: Int) -> Text {
    switch seconds {
    case 0: Text("Immediately")
    case 60: Text("1 minute")
    default: Text("\(seconds / 60) minutes")
    }
  }
}
