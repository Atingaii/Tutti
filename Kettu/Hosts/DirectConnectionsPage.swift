import KettuKit
import SwiftUI

/// Reaching a computer without a relay: the port it listens on, the web client served there, and
/// the addresses devices try.
struct DirectConnectionsPage: View {
  let host: HostModel
  let editable: Bool
  @State private var editingPort = false
  @State private var draft = ""
  @State private var failure: String?

  private var admin: HostAdminModel { host.admin }

  var body: some View {
    Form {
      if let settings = admin.settings {
        let direct = settings.remote.direct
        Section {
          if editable {
            Button {
              draft = direct.port.map(String.init) ?? ""
              editingPort = true
            } label: {
              ChevronRow {
                Text("Port").foregroundStyle(Palette.ink)
                Spacer()
                Text(verbatim: direct.port.map(String.init) ?? "–").font(Typography.mono(14)).foregroundStyle(
                  Palette.ink2)
              }
            }
          } else {
            LabeledContent("Port") {
              Text(verbatim: direct.port.map(String.init) ?? "–").font(Typography.mono(14))
            }
          }
          SettingRow(
            title: Text("Web client on the local network"), note: Text("Opens Tutti in a browser at this port"),
            on: direct.webEnabled, editable: editable && (direct.enabled || !settings.remote.hasRelay)
          ) { on in
            Task {
              do { try await admin.update(HostSettingsPatch().directWeb(on)) } catch {
                failure = error.localizedDescription
              }
            }
          }
        } footer: {
          FormFootnoteMark {
            Text("Plain TCP, so a tunnel that only forwards HTTPS can't carry them.")
          }
        }
        AddressSections(host: host, own: direct.addresses, editable: editable)
      } else {
        Section { LoadingRow(host: host) }
      }
    }
    .formPage(Text("Direct connections"), computer: host)
    .alert(String(localized: "Direct port"), isPresented: $editingPort) {
      TextField("1024 – 65535", text: $draft).keyboardType(.numberPad)
      Button("Cancel", role: .cancel) {}
      Button("Save", action: savePort)
    } message: {
      Text("Choose a TCP port from 1024 to 65535 for direct connections on \(host.displayName).")
    }
    .failureAlert($failure)
  }

  private func savePort() {
    guard let value = Int(draft.trimmingCharacters(in: .whitespacesAndNewlines)), (1024...65535).contains(value)
    else {
      failure = String(localized: "Enter a port between 1024 and 65535.")
      return
    }
    Task {
      do { try await admin.update(HostSettingsPatch().directPort(value)) } catch {
        failure = error.localizedDescription
      }
    }
  }
}

/// The addresses the host found itself, after the owner's own, which devices are told first.
private func found(_ status: RemoteAccessStatus, own: [DirectAddress]) -> [DirectAddress] {
  guard case .listening(_, let addresses) = status.direct else { return [] }
  return addresses.filter { !own.contains($0) }
}

/// The addresses a host found itself and those its owner added, which devices are told first.
private struct AddressSections: View {
  let host: HostModel
  let own: [DirectAddress]
  var editable = false

  @State private var adding = false
  @State private var draftHost = ""
  @State private var draftPort = ""
  @State private var failure: String?

  private var currentOwn: [DirectAddress] {
    host.admin.settings?.remote.direct.addresses ?? own
  }

  var body: some View {
    let status = host.admin.remote
    Group {
      Section {
        if let status, case .listening = status.direct {
          let list = found(status, own: currentOwn)
          if list.isEmpty {
            Text("No private or VPN address found yet.").foregroundStyle(.secondary)
          }
          ForEach(list, id: \.self) { address in
            Text(verbatim: "\(address.host):\(address.port)").font(Typography.mono(14.5, relativeTo: .body))
              .textSelection(.enabled)
          }
        } else {
          Text("Shown once the port is listening.").foregroundStyle(.secondary)
        }
      } header: {
        Text("Found on \(host.displayName)")
      } footer: {
        FormFootnoteMark {
          Text("Private and VPN addresses found on \(host.displayName).")
        }
      }

      Section {
        if currentOwn.isEmpty {
          Text("None configured.").foregroundStyle(.secondary)
        }
        ForEach(currentOwn, id: \.self) { address in
          HStack {
            Text(verbatim: "\(address.host):\(address.port)")
              .font(Typography.mono(14.5, relativeTo: .body))
              .textSelection(.enabled)
            Spacer()
            if editable {
              Button(role: .destructive) {
                remove(address)
              } label: {
                Image(icon: .trash).font(Typography.icon(15)).foregroundStyle(Palette.dangerStrong)
              }
              .buttonStyle(.plain)
              .accessibilityLabel("Remove address")
            }
          }
        }
        if editable {
          Button {
            draftHost = ""
            draftPort = host.admin.settings?.remote.direct.port.map(String.init) ?? ""
            adding = true
          } label: {
            Label("Add an address…", image: .plus)
              .foregroundStyle(Palette.primaryInk)
              .fontWeight(.medium)
          }
          .labelStyle(TintedLabelStyle())
        }
      } header: {
        Text("Your own addresses")
      } footer: {
        FormFootnoteMark {
          Text(
            "Such as a public hostname or IP that forwards to \(host.displayName). Tried before auto-detected addresses."
          )
        }
      }
    }
    .alert(String(localized: "Add address"), isPresented: $adding) {
      TextField("Host or IP", text: $draftHost)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
      TextField("Port", text: $draftPort).keyboardType(.numberPad)
      Button("Cancel", role: .cancel) {}
      Button("Add") { addAddress() }
    } message: {
      Text("Enter the hostname or IP and TCP port devices should try for \(host.displayName).")
    }
    .failureAlert($failure)
  }

  private func addAddress() {
    let trimmedHost = draftHost.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedHost.isEmpty,
      let port = Int(draftPort.trimmingCharacters(in: .whitespacesAndNewlines)),
      (1...65535).contains(port)
    else {
      failure = String(localized: "Enter a valid host and port (1 – 65535).")
      return
    }
    var next = currentOwn
    let item = DirectAddress(host: trimmedHost, port: port)
    if !next.contains(item) { next.append(item) }
    save(next)
  }

  private func remove(_ item: DirectAddress) {
    let next = currentOwn.filter { $0 != item }
    save(next)
  }

  private func save(_ list: [DirectAddress]) {
    Task {
      do {
        try await host.admin.update(HostSettingsPatch().directAddresses(list))
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}
