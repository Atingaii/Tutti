import KettuKit
import SwiftUI

/// The ports of a computer its devices opened to themselves: who may, those open now, and what
/// listens there.
struct PortTunnelsPage: View {
  let host: HostModel
  @State private var ports: [DiscoveredLoopbackPort]?
  @State private var reading = false
  @State private var failure: String?

  private var admin: HostAdminModel { host.admin }

  var body: some View {
    Form {
      if let settings = admin.settings {
        let allowed = settings.remote.allowUserForwards ?? true
        Section {
          SettingRow(
            title: Text("Allow port tunnels"), note: Text("Devices reach what listens on this computer"), on: allowed,
            editable: host.isMine
          ) { on in
            run { try await admin.update(HostSettingsPatch().allowUserForwards(on)) }
          }
          SettingRow(
            title: Text("Its local network too"), note: Text("Other machines it can reach"),
            on: allowed && settings.remote.allowLanForwards == true, editable: host.isMine && allowed
          ) { on in
            run { try await admin.update(HostSettingsPatch().allowLanForwards(on)) }
          }
        }
        let open = admin.forwards?.activeTunnels ?? []
        if !open.isEmpty {
          Section {
            ForEach(open) { tunnel in
              LabeledContent {
                Text(verbatim: tunnel.deviceName).lineLimit(1)
              } label: {
                Text(verbatim: "\(tunnel.host):\(tunnel.port)")
                  .font(Typography.mono(14, relativeTo: .callout)).lineLimit(1)
              }
            }
            if host.isMine {
              Button(role: .destructive) {
                run { try await admin.disconnectAllForwards() }
              } label: {
                Label("Close all tunnels", image: .unlink)
              }
              .labelStyle(DangerLabelStyle())
            }
          } header: {
            CountedHeader(title: Text("Open now"), count: open.count)
          }
        }
        if allowed {
          Section {
            if let ports {
              if ports.isEmpty { Text("Nothing listens there now.").foregroundStyle(Palette.ink3) }
              ForEach(ports) { port in
                LabeledContent {
                  Text(verbatim: port.process ?? "").lineLimit(1)
                } label: {
                  Text(verbatim: "\(port.host):\(port.port)").font(Typography.mono(14, relativeTo: .callout))
                }
              }
            } else if reading {
              FormLoadingRow()
            }
          } header: {
            Text("Listening on \(host.displayName)")
          } footer: {
            FormFootnoteMark { Text("Open one from a session, or from Tutti on another computer.") }
          }
        }
      } else {
        Section { LoadingRow(host: host) }
      }
    }
    .formPage(Text("Port tunnels"), computer: host)
    .task(id: host.state.isConnected) { await read() }
    .refreshable { await read() }
    .failureAlert($failure)
  }

  private func read() async {
    guard host.state.isConnected else { return }
    reading = true
    defer { reading = false }
    await admin.refreshForwardsAndInbox()
    guard admin.settings?.remote.allowUserForwards != false else { return }
    do { ports = try await admin.listLoopbackPorts() } catch { ports = ports ?? [] }
  }

  private func run(_ action: @escaping () async throws -> Void) {
    Task {
      do { try await action() } catch { failure = error.localizedDescription }
    }
  }
}

/// The files devices sent to a computer: where they land, how much room there is, and the latest.
struct FileInboxPage: View {
  let host: HostModel

  var body: some View {
    Form {
      if let inbox = host.admin.inbox {
        Section {
          NavigationLink(value: AppRoute.hostFiles(host.id, path: inbox.resolvedDir)) {
            LabeledContent {
              Text(verbatim: NewSessionView.shortPath(inbox.resolvedDir)).lineLimit(1).truncationMode(.head)
            } label: {
              Label("Folder", image: .folder)
            }
          }
          if let free = inbox.freeBytes {
            LabeledContent {
              Text(verbatim: FilePreview.bytes(free))
            } label: {
              Label("Free there", image: .hardDrive)
            }
          }
        }
        Section {
          if inbox.recent.isEmpty { Text("Nothing was sent yet.").foregroundStyle(Palette.ink3) }
          ForEach(inbox.recent) { item in
            LabeledContent {
              Text(verbatim: FilePreview.bytes(item.sizeBytes)).monospacedDigit()
            } label: {
              TwoLineLabel(
                title: Text(verbatim: item.filename),
                note: Text(
                  verbatim:
                    "\(item.deviceName) · \(HostModel.seen(Date(timeIntervalSince1970: item.receivedAt / 1000)))"
                ), icon: .file
              )
              .lineLimit(1)
              .truncationMode(.middle)
            }
          }
        } header: {
          Text("Latest")
        }
      } else {
        Section { LoadingRow(host: host) }
      }
    }
    .formPage(Text("Sent files"), computer: host)
    .task { await host.admin.refreshForwardsAndInbox() }
  }
}
