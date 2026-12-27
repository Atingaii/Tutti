import KettuKit
import SwiftUI

/// Conversation and input on this device: what the keyboard's Return does, what sending does while an
/// agent is still working, and what the composer says about the prompt cache.
struct InputSettingsView: View {
  @AppStorage(ComposerPreferences.returnToSendKey) private var returnToSend = false
  @AppStorage(RunningSendMode.storageKey) private var running = RunningSendMode.queue
  @AppStorage(ComposerPreferences.cacheExpiryNoticeKey) private var tellsExpiredCache = true
  @AppStorage(ComposerPreferences.cacheDropNoticeKey) private var tellsCacheDrop = false

  var body: some View {
    Form {
      Section {
        SetMenu(Text("Return key"), value: returnToSend ? Text("Sends") : Text("New line")) {
          [
            .row(String(localized: "New line"), icon: .keyboard, on: !returnToSend) { returnToSend = false },
            .row(String(localized: "Sends"), icon: .send, on: returnToSend) { returnToSend = true },
          ]
        }
        SetMenu(Text("Send while it works"), note: Text(running.note), value: Text(running.name)) {
          [RunningSendMode.queue, .steer].map { mode in
            .row(String(localized: mode.name), icon: mode == .queue ? .clock : .send, on: running == mode) {
              running = mode
            }
          }
        }
      } header: {
        Text("Typing")
      } footer: {
        FormFootnoteMark {
          Text(
            "Hold Send to do the other for one message. On a keyboard, Shift and Return always start a new line."
          )
        }
      }
      Section {
        SetSwitch(
          Text("Expiration reminder"), note: Text("When you start a message after it expired"),
          on: $tellsExpiredCache)
        SetSwitch(
          Text("Hit drop notice"), note: Text("After a turn that read much less from it"),
          on: $tellsCacheDrop)
      } header: {
        Text("Prompt cache")
      } footer: {
        FormFootnoteMark {
          Text("Shown in a row over the message box. Session info always has the cache's status.")
        }
      }
    }
    .formPage(Text("Conversation and input"), subtitle: Text("On this \(UIDevice.current.model)"))
  }
}

extension RunningSendMode {
  /// Its short name in settings.
  var name: LocalizedStringResource {
    switch self {
    case .queue: "Queue"
    case .steer: "Send now"
    }
  }

  fileprivate var note: LocalizedStringResource {
    switch self {
    case .queue: "Your message waits until it is done"
    case .steer: "Your message goes in at the next step"
    }
  }
}
