import KettuKit
import SwiftUI

/// The proxy the host's agents and requests go through: the environment's, or one set here.
struct ProxyPage: View {
  let host: HostModel
  @State private var custom: Bool
  @State private var url: String
  @State private var noProxy: String
  @State private var failure: String?
  @Environment(\.dismiss) private var dismiss

  init(host: HostModel, proxy: HostSettings.Proxy) {
    self.host = host
    switch proxy {
    case .environment:
      _custom = State(initialValue: false)
      _url = State(initialValue: "")
      _noProxy = State(initialValue: "")
    case .custom(let url, let noProxy):
      _custom = State(initialValue: true)
      _url = State(initialValue: url)
      _noProxy = State(initialValue: noProxy)
    }
  }

  var body: some View {
    Form {
      Section {
        ChoiceRow(
          title: Text("None"), note: Text("Or the one \(host.displayName)'s environment sets"), on: !custom
        ) { custom = false }
        ChoiceRow(title: Text("A proxy"), on: custom) { custom = true }
      }
      if custom {
        Section {
          TextField("http://proxy.example.com:8080", text: $url)
            .font(Typography.mono(14.5, relativeTo: .body))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.URL)
        } header: {
          Text("Address")
        }
        Section {
          TextField("localhost, .internal", text: $noProxy)
            .font(Typography.mono(14.5, relativeTo: .body))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        } header: {
          Text("Not through the proxy")
        }
      }
    }
    .formPage(Text("Proxy"))
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button("Save", action: save).disabled(custom && url.trimmingCharacters(in: .whitespaces).isEmpty)
      }
    }
    .failureAlert($failure)
  }

  private func save() {
    let proxy: HostSettings.Proxy =
      custom
      ? .custom(url: url.trimmingCharacters(in: .whitespaces), noProxy: noProxy.trimmingCharacters(in: .whitespaces))
      : .environment
    Task {
      do {
        try await host.admin.update(HostSettingsPatch().proxy(proxy))
        dismiss()
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}
