import KettuKit
import SwiftUI

// What can be done to a whole computer, from its chip's long press, its page's menu and Advanced:
// a new session on it, its screen, its name, reaching it again and removing it from this device.

/// A question about a computer: its new name, or whether to remove it.
struct ComputerAsk: Identifiable {
  enum Kind { case rename, remove }

  let host: HostModel
  let kind: Kind

  var id: String { "\(host.id):\(kind)" }
}

/// The system menu of a computer's chip.
struct ComputerMenu: View {
  let host: HostModel
  @Binding var asking: ComputerAsk?
  @Environment(AppModel.self) private var app

  var body: some View {
    ForEach(Array(host.wholeActions(app: app, ask: { asking = $0 }).enumerated()), id: \.offset) { _, action in
      Button(role: action.danger ? .destructive : nil, action: action.run) {
        Label(action.name, image: action.icon)
      }
    }
  }
}

/// One thing to do to a computer.
struct ComputerAction {
  let name: String
  let icon: ImageResource
  var danger = false
  let run: @MainActor () -> Void
}

extension HostModel {
  var isMine: Bool { info.sharedBy == nil }

  /// The computer allows remote control, which is turned on there, so its screen can be opened, or
  /// its system's permissions seen to first. Until then nothing of it shows here.
  var offersScreen: Bool {
    guard isMine, !remoteDesktopUnsupported, let status = remoteDesktopStatus else { return false }
    return status.supported && status.installed && status.enabled
  }

  func wholeActions(app: AppModel, ask: @escaping (ComputerAsk) -> Void) -> [ComputerAction] {
    let online = state.isConnected
    var list: [ComputerAction] = []
    if online {
      list.append(
        ComputerAction(name: String(localized: "New session here"), icon: .newSession) {
          app.startNewSession(NewSessionTarget(hostId: self.id))
        })
      if offersScreen, remoteDesktopStatus?.isReadyToConnect == true {
        list.append(
          ComputerAction(name: String(localized: "Screen"), icon: .cursor) {
            app.remoteDesktop = RemoteDesktopTarget(hostId: self.id)
          })
      }
      if isMine, admin.settings != nil {
        list.append(
          ComputerAction(name: String(localized: "Rename…"), icon: .rename) {
            ask(ComputerAsk(host: self, kind: .rename))
          })
      }
    } else if remote != nil {
      list.append(ComputerAction(name: String(localized: "Try again"), icon: .refresh) { self.retry() })
    }
    list.append(
      ComputerAction(
        name: String(localized: "Remove from this \(UIDevice.current.model)…"), icon: .unlink, danger: true
      ) { ask(ComputerAsk(host: self, kind: .remove)) })
    return list
  }
}

extension View {
  /// Shows the question set: the name's sheet, or the alert before a computer is removed.
  func computerAsks(_ asking: Binding<ComputerAsk?>) -> some View { modifier(ComputerAsks(asking: asking)) }
}

private struct ComputerAsks: ViewModifier {
  @Binding var asking: ComputerAsk?
  @Environment(AppModel.self) private var app

  func body(content: Content) -> some View {
    let model = UIDevice.current.model
    content
      .sheet(item: only(.rename)) { ask in
        let host = ask.host
        NavigationStack {
          NameEditPage(
            title: String(localized: "Rename"), initial: host.admin.remote?.hostName ?? host.info.name,
            note: String(localized: "Every device of yours shows this name for the computer.")
          ) { name in
            try await host.admin.update(HostSettingsPatch().hostName(name))
          }
        }
        .kettuSheet(desk: true)
      }
      .alert(
        Text("Remove \(asking?.host.displayName ?? "") from this \(model)?"),
        isPresented: Binding(get: { asking?.kind == .remove }, set: { if !$0 { asking = nil } }),
        presenting: asking?.host
      ) { host in
        Button("Cancel", role: .cancel) {}
        Button("Remove", role: .destructive) {
          app.popToRoot()
          app.remove(host)
        }
      } message: { host in
        Text(
          "Its sessions and copies leave this \(model), and \(host.displayName) turns it away the next time it connects. Sessions keep running there; you can pair again any time."
        )
      }
  }

  private func only(_ kind: ComputerAsk.Kind) -> Binding<ComputerAsk?> {
    Binding(get: { asking?.kind == kind ? asking : nil }, set: { if $0 == nil { asking = nil } })
  }
}
