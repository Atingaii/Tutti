import KettuKit
import SwiftUI

/// A switch of the host's settings: the title over what it does, and the switch, which writes
/// `patch` on the host.
struct HostSettingSwitch: View {
  let host: HostModel
  let title: String
  let detail: String
  let value: Bool
  let patch: (Bool) -> HostSettingsPatch
  @State private var failure: String?

  var body: some View {
    Toggle(
      isOn: Binding(
        get: { value },
        set: { on in
          Task {
            do { try await host.admin.update(patch(on)) } catch { failure = error.localizedDescription }
          }
        })
    ) {
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: title)
        Text(verbatim: detail).font(Typography.facts).foregroundStyle(Palette.ink3)
      }
    }
    .failureAlert($failure)
  }
}
