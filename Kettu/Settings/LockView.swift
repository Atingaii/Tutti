import SwiftUI

/// Face ID: requiring it to open Kettu and how long Kettu may be away before it asks again, then
/// the answers inside Kettu that ask for it too.
struct LockView: View {
  @Environment(AppModel.self) private var app: AppModel?
  @AppStorage(AppLock.unlockKey) private var openKettu = false
  @AppStorage(AppLock.delayKey) private var delay = 0
  @AppStorage(AppLock.allowKey) private var beforeAllowing = false
  @AppStorage(AppLock.fullAccessKey) private var beforeFullAccess = false
  @State private var confirmingDisable = false

  private var openKettuBinding: Binding<Bool> {
    Binding(
      get: { openKettu },
      set: { enabled in
        guard app?.lock.locked != true else { return }
        if enabled {
          openKettu = true
          app?.lock.setEnabled(true)
        } else {
          guard !confirmingDisable else { return }
          confirmingDisable = true
          Task {
            defer { confirmingDisable = false }
            guard await AppLock.mayDisableUnlock() else { return }
            openKettu = false
            app?.lock.setEnabled(false)
          }
        }
      }
    )
  }

  var body: some View {
    Form {
      Section {
        SetSwitch(Text(AppLock.requireToOpenTitle), lead: .icon(AppLock.biometryIcon), on: openKettuBinding)
      } footer: {
        FormFootnoteMark {
          Text(
            "While locked, Tutti hides your sessions, replies and artifacts, in the App Switcher too. Notifications still arrive and follow Show what it says. Sessions keep running on your computers."
          )
        }
      }

      if openKettu {
        Section {
          ForEach(AppLock.delays, id: \.self) { seconds in
            let on = delay == seconds
            SetAction(chevron: false) {
              delay = seconds
            } row: {
              SetRow(name(seconds)) {
                if on {
                  Image(icon: .check).font(Typography.icon(17, .semibold)).foregroundStyle(Palette.control)
                }
              }
            }
            .accessibilityAddTraits(on ? .isSelected : [])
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
        SetSwitch(Text("Require it to allow a request"), lead: .icon(.shieldCheck), on: $beforeAllowing)
        SetSwitch(Text("Require it to choose Full access"), lead: .icon(.shield), on: $beforeFullAccess)
      } footer: {
        FormFootnoteMark {
          Text(AppLock.allowRequestsFooter)
        }
      }

      Section {
        SetRow(
          Text("Terminal lock"), note: Text("After 5 minutes away from a terminal"), lead: .icon(.terminal)
        ) {
          Pill("Always on", tone: .ok)
        }
      } footer: {
        FormFootnoteMark {
          Text(AppLock.terminalLockFooter)
        }
      }
    }
    .disabled(app?.lock.locked == true)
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
