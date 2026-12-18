import KettuKit
import SwiftUI

/// What a host just added notifies this device about, chosen on the spot with the defaults on.
/// Kettu explains them here before iOS asks for permission, so its prompt makes sense.
struct HostNotificationChoices: View {
  let host: HostModel

  /// A host that cannot push has nothing to choose; one still connecting is asked when it can.
  static func offered(by host: HostModel) -> Bool {
    host.state != .connected || host.features.contains(Push.feature)
  }

  private static let kinds: [NotificationKind] = [.permission, .turnEnded, .errors, .routines]

  var body: some View {
    let state = NotificationsModel.shared.states[host.id]
    let choices = state?.choices ?? NotificationChoices()
    VStack(spacing: 0) {
      ForEach(Self.kinds, id: \.self) { kind in
        Row(title: Text(kind.title), note: Self.detail(kind)) {
          Bubble { Image(icon: kind.icon).font(Typography.icon(16)).foregroundStyle(Palette.iconInk) }
            .accessibilityHidden(true)
        } trail: {
          Toggle(isOn: binding(kind, choices)) { Text(kind.title) }
            .labelsHidden()
            .toggleStyle(.soft)
        }
      }
    }
    .disabled(state == nil)
  }

  /// The first page's shorter lines, said of the moment rather than of the setting.
  private static func detail(_ kind: NotificationKind) -> Text? {
    switch kind {
    case .permission: Text("When a session waits for your answer")
    case .turnEnded: Text("When you are away")
    case .errors: Text("When a turn or a Routine fails")
    case .routines, .updates, .planLimits, .tasks, .devices, .onlyAway: nil
    }
  }

  private func binding(_ kind: NotificationKind, _ choices: NotificationChoices) -> Binding<Bool> {
    Binding {
      kind.isOn(in: choices)
    } set: { on in
      Task { try? await NotificationsModel.shared.setChoices(kind.update(on), on: host) }
    }
  }
}
