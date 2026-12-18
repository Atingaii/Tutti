import KettuKit
import SwiftUI

// OpenCode's model providers on its agent page: each connected one with how it signs in and its
// balance, which one is in use, and what a device can do from here (use, log out, add a key). A
// plan's sign-in opens a browser, so it stays on the computer.

/// How a provider signs in, as the desktop names each way.
enum ProviderText {
  static func method(_ type: String) -> String {
    switch type {
    case "key": String(localized: "API key")
    case "oauth": String(localized: "Sign in")
    case "command": String(localized: "Command")
    case "external": String(localized: "External sign-in")
    case "env": String(localized: "Environment")
    default: type
    }
  }

  static func methods(_ provider: AgentProvider) -> String {
    (provider.methods ?? []).map { method($0.type) }.joined(separator: " · ")
  }
}

/// The providers OpenCode has a credential for, Add provider last. The page presents the sheets
/// and the alert, which a section's rows would lose as they scroll away.
struct ProvidersSection: View {
  let host: HostModel
  let agent: AgentStatus
  @Binding var adding: Bool
  @Binding var keyFor: AgentProvider?
  @Binding var failure: String?
  @State private var pending: String?

  var body: some View {
    let connected = (agent.providers ?? []).filter { !($0.accounts ?? []).isEmpty }
    Section {
      if let error = agent.providersError {
        VStack(alignment: .leading, spacing: 4) {
          Text("Couldn’t read providers.").foregroundStyle(Palette.dangerStrong)
          Text(verbatim: error).font(Typography.facts).foregroundStyle(Palette.ink3)
        }
        Button("Try again") { act("refresh") { try await host.client.refreshAccount(agent.id) } }
      } else if connected.isEmpty {
        Text((agent.providers ?? []).isEmpty ? "OpenCode reported no providers." : "No provider is connected yet.")
          .font(Typography.facts).foregroundStyle(Palette.ink3)
      }
      ForEach(connected) { provider in row(provider) }
      Button {
        adding = true
      } label: {
        Label("Add provider", image: .plus)
      }
      .disabled((agent.providers ?? []).isEmpty)
    } header: {
      if connected.isEmpty {
        Text("Providers")
      } else {
        CountedHeader(title: Text("Providers"), count: connected.count)
      }
    } footer: {
      FormFootnoteMark {
        Text(
          "Hold a provider for Use and Log out. An API key goes to \(host.displayName), where OpenCode stores it. Signing in with a plan opens a browser, so it is done on the computer."
        )
      }
    }
  }

  private func row(_ provider: AgentProvider) -> some View {
    let accounts = provider.accounts ?? []
    let active = provider.activeAccount
    let shown = active ?? accounts.first
    let pickable = accounts.filter { $0.id != nil && $0.id != active?.id }
    // Only a plan's sign-in can bring back a credential that needs one, which is the computer's.
    let signInOnly = shown?.needsAuth == true && !provider.takesKey
    return HStack(spacing: 12) {
      Text(verbatim: String(provider.name.prefix(1)).uppercased())
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(.secondary)
        .frame(width: 30, height: 30)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: provider.name)
        line(provider, shown: shown, signInOnly: signInOnly).font(.subheadline).lineLimit(2)
      }
      Spacer(minLength: 8)
      if pending?.hasPrefix(provider.id + ":") == true {
        ProgressView().controlSize(.small)
      } else if active != nil && active?.needsAuth != true {
        Text("Active").font(.subheadline.weight(.medium)).foregroundStyle(Palette.ok)
      } else if shown?.needsAuth == true {
        if provider.takesKey { Button("Add key…") { keyFor = provider }.rowCapsule() }
      } else if let account = pickable.first, let id = account.id {
        Button("Use") { act("\(provider.id):use") { try await activate(provider, id) } }.rowCapsule()
      }
    }
    .opacity(signInOnly ? 0.55 : 1)
    .contextMenu {
      ForEach(accounts.filter { $0.id != nil }, id: \.id) { account in
        let id = account.id ?? ""
        let label = accounts.count > 1 ? account.label : nil
        if account.id != active?.id {
          Button {
            act("\(provider.id):use") { try await activate(provider, id) }
          } label: {
            if let label { Text("Use \(label)") } else { Text("Use") }
          }
        }
        Button(role: .destructive) {
          act("\(provider.id):logout") {
            try await host.client.logOutProvider(agent.id, providerId: provider.id, credentialId: id)
          }
        } label: {
          if let label { Text("Log out of \(label)") } else { Text("Log out") }
        }
      }
      if provider.takesKey {
        Button("Add key…") { keyFor = provider }
      }
    }
  }

  /// How it is connected and what is left with it, or what it needs and where.
  private func line(_ provider: AgentProvider, shown: AgentProvider.Account?, signInOnly: Bool) -> Text {
    if shown?.needsAuth == true {
      return signInOnly
        ? Text("Not connected · sign in on \(host.displayName)").foregroundStyle(.secondary)
        : Text("Needs sign-in").foregroundStyle(Palette.att)
    }
    var parts: [String] = []
    if let shown { parts.append(shown.label.isEmpty ? ProviderText.method(shown.method) : shown.label) }
    parts.append(String(localized: "Connected"))
    if let balance = provider.usage?.balances.first {
      let money = balance.amount.formatted(.currency(code: balance.currency))
      parts.append(String(localized: "\(money) left"))
    }
    return Text(verbatim: parts.joined(separator: " · ")).foregroundStyle(.secondary)
  }

  private func activate(_ provider: AgentProvider, _ credentialId: String) async throws {
    try await host.client.activateProvider(agent.id, providerId: provider.id, credentialId: credentialId)
  }

  private func act(_ key: String, _ action: @escaping () async throws -> Void) {
    pending = key
    Task {
      defer { pending = nil }
      do { try await action() } catch { failure = error.localizedDescription }
    }
  }
}

/// Every provider OpenCode knows, searched: one that takes an API key opens the key page, one
/// that signs in only with a plan is done on the computer.
struct AddProviderSheet: View {
  let host: HostModel
  let agent: AgentStatus
  @Environment(\.dismiss) private var dismiss
  @State private var query = ""

  private var shown: [AgentProvider] {
    let providers = agent.providers ?? []
    let wanted = query.trimmingCharacters(in: .whitespaces).lowercased()
    guard !wanted.isEmpty else { return providers }
    return providers.filter { provider in
      ([provider.name, provider.id] + (provider.methods ?? []).map { "\($0.type) \($0.label)" }
        + (provider.accounts ?? []).map(\.label))
        .joined(separator: " ").lowercased().contains(wanted)
    }
  }

  var body: some View {
    NavigationStack {
      List {
        Section {
          if shown.isEmpty {
            Text("No provider matches.").foregroundStyle(.secondary)
          }
          ForEach(shown) { provider in
            if provider.takesKey {
              NavigationLink {
                ProviderKeyPage(host: host, agent: agent, provider: provider) { dismiss() }
              } label: {
                label(provider)
              }
            } else {
              label(provider).opacity(0.55)
            }
          }
        } footer: {
          FormFootnoteMark {
            Text(
              "Search the providers OpenCode knows, then add an API key. OpenCode stores it on \(host.displayName); Kettu uses it only to read usage from that provider."
            )
          }
        }
      }
      .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search providers"))
      .formPage(Text("Add a provider"))
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel", image: .close) { dismiss() }
        }
      }
    }
  }

  private func label(_ provider: AgentProvider) -> some View {
    VStack(alignment: .leading, spacing: 1) {
      Text(verbatim: provider.name)
      Group {
        if !provider.takesKey {
          Text("Sign in on \(host.displayName)")
        } else if !(provider.accounts ?? []).isEmpty {
          Text(verbatim: "\(ProviderText.methods(provider)) · \(String(localized: "Connected"))")
        } else {
          Text(verbatim: ProviderText.methods(provider))
        }
      }
      .font(.subheadline)
      .foregroundStyle(.secondary)
    }
  }
}

/// A provider's API key, typed here and stored by OpenCode on the computer; this device keeps no
/// copy, and the field is emptied as the page closes.
struct ProviderKeyPage: View {
  let host: HostModel
  let agent: AgentStatus
  let provider: AgentProvider
  /// Closes what opened it once the key is saved; nil closes this page.
  var saved: (() -> Void)?
  @Environment(\.dismiss) private var dismiss
  @State private var key = ""
  @State private var saving = false
  @State private var failure: String?

  private var trimmed: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

  var body: some View {
    Form {
      Section {
        SecureField("API key", text: $key)
          .font(Typography.mono(15, relativeTo: .body))
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .privacySensitive()
      } footer: {
        FormFootnoteMark {
          Text(
            "OpenCode stores the key on \(host.displayName). Kettu uses it only to read usage from this provider, and this \(UIDevice.current.model) keeps no copy."
          )
        }
      }
    }
    .formPage(Text("API key for \(provider.name)"))
    .toolbar {
      if saved == nil {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel", image: .close) { dismiss() }
        }
      }
      ToolbarItem(placement: .confirmationAction) {
        Button("Save", image: .check, action: save)
          .disabled(trimmed.isEmpty || saving)
      }
    }
    .failureAlert($failure)
    .interactiveDismissDisabled(saving)
    .onDisappear { key = "" }
  }

  private func save() {
    saving = true
    let sent = trimmed
    Task {
      defer { saving = false }
      do {
        try await host.client.setProviderKey(agent.id, providerId: provider.id, key: sent)
        key = ""
        if let saved { saved() } else { dismiss() }
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}
