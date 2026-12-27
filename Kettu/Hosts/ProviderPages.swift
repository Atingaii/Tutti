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

/// The providers OpenCode has a credential for, Add provider in the head. The page presents the
/// drawers and the alert, which a section's rows would lose as they scroll away.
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
        SetRow(Text("Couldn't read its providers"), note: Text(verbatim: error), noteTone: Palette.danger) {
          Button("Try again") { act("refresh") { try await host.client.refreshAccount(agent.id) } }
            .buttonStyle(.secondary(.small))
        }
      } else if connected.isEmpty {
        SetRow(
          (agent.providers ?? []).isEmpty ? Text("OpenCode reported no providers") : Text("No provider signed in yet"),
          lead: .icon(.plug))
      }
      ForEach(connected) { provider in row(provider) }
      if host.admin.settings?.supportsAtLimit == true {
        AtLimitSummaryRow(host: host, agent: agent)
      }
    } header: {
      SetHead(title: Text("Signed in to"), count: connected.isEmpty ? nil : connected.count) {
        SetHeadButton(title: Text("Add provider")) { adding = true }
          .disabled((agent.providers ?? []).isEmpty || !host.state.isConnected)
      }
    } footer: {
      FormFootnoteMark { Text("OpenCode keeps the keys on \(host.displayName).") }
    }
  }

  private func row(_ provider: AgentProvider) -> some View {
    let accounts = provider.accounts ?? []
    let active = provider.activeAccount
    let shown = active ?? accounts.first
    let expired = shown?.needsAuth == true
    return SetRow(
      Text(verbatim: provider.name), note: line(provider, shown: shown),
      lead: .view(ProviderInitial(name: provider.name)),
      noteTone: expired ? Palette.att : nil
    ) {
      HStack(spacing: 4) {
        if pending?.hasPrefix(provider.id + ":") == true { ProgressView().controlSize(.small) }
        if expired && provider.takesKey {
          Button("Add key") { keyFor = provider }.buttonStyle(.primary(.small))
        } else if let balance = provider.usage?.balances.first {
          Text(balance.amount, format: .currency(code: balance.currency))
        }
        PopButton {
          menu(provider, accounts: accounts, active: active)
        } label: {
          Image(icon: .more).font(Typography.icon(18)).foregroundStyle(Palette.ink3)
            .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, -8)
        .padding(.trailing, -10)
        .accessibilityLabel(Text("More for \(provider.name)"))
      }
    }
  }

  private func menu(_ provider: AgentProvider, accounts: [AgentProvider.Account], active: AgentProvider.Account?)
    -> [PopItem]
  {
    let known = accounts.filter { $0.id != nil }
    let several = known.count > 1
    var items = known.map { account in
      PopItem.row(
        several || !account.label.isEmpty ? account.label : String(localized: "Use it"), icon: .user,
        on: account.id == active?.id
      ) {
        guard let id = account.id, id != active?.id else { return }
        act("\(provider.id):use") {
          try await host.client.activateProvider(agent.id, providerId: provider.id, credentialId: id)
        }
      }
    }
    if provider.takesKey {
      items.append(.row(String(localized: "Add a key…"), icon: .key) { keyFor = provider })
    }
    if !known.isEmpty { items.append(.line) }
    items += known.map { account in
      .row(
        several ? String(localized: "Sign out of \(account.label)") : String(localized: "Sign out"), icon: .logout,
        danger: true
      ) {
        act("\(provider.id):logout") {
          try await host.client.logOutProvider(agent.id, providerId: provider.id, credentialId: account.id ?? "")
        }
      }
    }
    return items
  }

  /// How it is signed in, or what it needs and where.
  private func line(_ provider: AgentProvider, shown: AgentProvider.Account?) -> Text? {
    if shown?.needsAuth == true {
      return provider.takesKey
        ? Text("Needs a new key") : Text("Signed out. Sign in on \(host.displayName)")
    }
    guard let shown else { return nil }
    return Text(verbatim: shown.label.isEmpty ? ProviderText.method(shown.method) : shown.label)
  }

  private func act(_ key: String, _ action: @escaping () async throws -> Void) {
    pending = key
    Task {
      defer { pending = nil }
      do { try await action() } catch { failure = error.localizedDescription }
    }
  }
}

/// A provider without a mark of its own: its initial on a small tile.
struct ProviderInitial: View {
  let name: String
  var size: CGFloat = 21

  var body: some View {
    Text(verbatim: String(name.prefix(1)).uppercased())
      .font(.system(size: size * 0.6, weight: .semibold))
      .foregroundStyle(Palette.ink2)
      .frame(width: size, height: size)
      .background(Palette.subtle, in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
      .accessibilityHidden(true)
  }
}

/// Every provider OpenCode knows, searched: one that takes an API key asks for it in place, one that
/// signs in only with a plan is done on the computer.
struct AddAgentProviderDrawer: View {
  let host: HostModel
  let agent: AgentStatus
  @Environment(\.putAway) private var putAway
  @State private var query = ""
  @State private var chosen: AgentProvider?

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
    VStack(spacing: 0) {
      if let chosen {
        ProviderKeyForm(host: host, agent: agent, provider: chosen)
        Spacer(minLength: 0)
      } else {
        DrawerBar(title: Text("Add a provider"))
        SearchField(prompt: Text("Search providers"), text: $query, desk: true).padding(.horizontal, 16)
        Form {
          Section {
            if shown.isEmpty { Text("No provider matches.").foregroundStyle(Palette.ink3) }
            ForEach(shown) { provider in
              let connected = !(provider.accounts ?? []).isEmpty
              if provider.takesKey {
                SetAction {
                  withAnimation(.snappy) { chosen = provider }
                } row: {
                  SetRow(
                    Text(verbatim: provider.name), note: Text(verbatim: ProviderText.methods(provider)),
                    lead: .view(ProviderInitial(name: provider.name)), value: connected ? Text("Signed in") : nil)
                }
              } else {
                SetRow(
                  Text(verbatim: provider.name), note: Text("Sign in on \(host.displayName)"),
                  lead: .view(ProviderInitial(name: provider.name)), value: connected ? Text("Signed in") : nil
                )
                .opacity(0.6)
              }
            }
          }
        }
        .deskForm()
      }
    }
    .drawerHeight(.full)
  }
}

/// A provider's API key in a drawer of its own.
struct ProviderKeyDrawer: View {
  let host: HostModel
  let agent: AgentStatus
  let provider: AgentProvider

  var body: some View {
    ProviderKeyForm(host: host, agent: agent, provider: provider).drawerHeight(.fit)
  }
}

/// A provider's API key, typed here and stored by OpenCode on the computer; this device keeps no
/// copy, and the field is emptied as the form goes.
private struct ProviderKeyForm: View {
  let host: HostModel
  let agent: AgentStatus
  let provider: AgentProvider
  @Environment(\.putAway) private var putAway
  @State private var key = ""
  @State private var shown = false
  @State private var saving = false
  @State private var failure: String?

  private var trimmed: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

  var body: some View {
    VStack(spacing: 0) {
      DrawerBar(title: Text(verbatim: provider.name))
      SetFieldCard {
        SetField(
          name: Text("API key"), prompt: Text(verbatim: "sk-…"), text: $key, secret: !shown, mono: true,
          keyboard: .asciiCapable
        ) { SecretEye(shown: $shown) }
      }
      .privacySensitive()
      SetNote(Text("OpenCode keeps it on \(host.displayName). This \(UIDevice.current.model) keeps no copy."))
      Button(action: save) {
        if saving { ProgressView().controlSize(.small) } else { Text("Save key") }
      }
      .buttonStyle(.primary(.large, fill: true))
      .disabled(trimmed.isEmpty || saving)
      .padding(16)
    }
    .failureAlert($failure)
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
        putAway()
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}
