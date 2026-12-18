import KettuKit
import SwiftUI

/// Device-local input and sending settings: keyboard Return behavior and how messages are delivered
/// while an agent turn is already running.
struct InputSettingsView: View {
  @AppStorage(ComposerPreferences.returnToSendKey) private var returnToSend = false
  @AppStorage(RunningSendMode.storageKey) private var runningSendMode = RunningSendMode.queue

  var body: some View {
    let device = UIDevice.current.model
    Form {
      Section {
        Toggle(isOn: $returnToSend) {
          Label("Send with Return", image: .send)
        }
      } header: {
        Text("Keyboard")
      } footer: {
        FormFootnoteMark {
          Text(
            "When on, the keyboard's Return key becomes Send and submits your message. With a hardware keyboard, press Return to send and Shift+Return for a new line. When off, Return inserts a new line."
          )
        }
      }

      Section {
        ChoiceRow(
          title: Text("Queue"),
          note: Text("Waits in the queue until this turn ends."),
          on: runningSendMode == .queue
        ) {
          runningSendMode = .queue
        }
        ChoiceRow(
          title: Text("Send now"),
          note: Text("Sends into this turn right away when the agent supports it."),
          on: runningSendMode == .steer
        ) {
          runningSendMode = .steer
        }
      } header: {
        Text("While a turn is running")
      } footer: {
        FormFootnoteMark {
          Text(
            "Applies only on this \(device). Hold the Send button to choose the other action for a single message. Agents that cannot steer still queue."
          )
        }
      }
    }
    .formPage(Text("Input"))
  }
}

extension RunningSendMode {
  /// Localized short label shown in Settings rows and summaries.
  var name: LocalizedStringKey {
    switch self {
    case .queue: "Queue"
    case .steer: "Send now"
    }
  }
}
