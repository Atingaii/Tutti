import KettuKit
import SwiftUI

/// An agent's API key in a drawer of its own.
struct AgentKeyDrawer: View {
  let host: HostModel
  let agent: AgentStatus
  @Environment(\.putAway) private var putAway

  var body: some View {
    AgentKeyForm(host: host, agent: agent, done: putAway).drawerHeight(.fit)
  }
}

/// An API key for an agent, typed here and handed to the harness on the computer over the encrypted
/// connection. Nothing of it stays on this device: the fields live only while the form shows and are
/// emptied as it goes.
struct AgentKeyForm: View {
  let host: HostModel
  let agent: AgentStatus
  let done: () -> Void
  @State private var key = ""
  @State private var baseUrl = ""
  @State private var model = ""
  @State private var shown = false
  @State private var saving = false
  @State private var failure: String?

  private var harness: String { agent.harnessName ?? agent.name }
  /// The harness takes a base URL and a model with the key, as Claude Code does.
  private var providers: Bool { agent.apiKey?.providers == true }
  private var trimmed: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

  var body: some View {
    VStack(spacing: 0) {
      DrawerBar(title: Text("API key for \(agent.name)"))
      SetFieldCard {
        SetField(
          name: Text("API key"), prompt: Text(verbatim: "sk-…"), text: $key, secret: !shown, mono: true,
          keyboard: .asciiCapable
        ) { SecretEye(shown: $shown) }
        if providers {
          SetField(
            Text("Address"), prompt: Text(verbatim: "https://api.anthropic.com"), text: $baseUrl, mono: true,
            keyboard: .URL)
          SetField(Text("Model"), prompt: Text("\(harness)'s default"), text: $model, mono: true)
        }
      }
      .privacySensitive()
      SetNote(Text("Kept on \(host.displayName). This \(UIDevice.current.model) keeps no copy."))
      note
      Button(action: save) {
        if saving { ProgressView().controlSize(.small) } else { Text("Save key") }
      }
      .buttonStyle(.primary(.large, fill: true))
      .disabled(trimmed.isEmpty || saving)
      .padding(16)
    }
    .failureAlert($failure)
    .onDisappear(perform: forget)
  }

  /// What the key changes beyond this agent: the terminal's folder, or Codex's own login.
  @ViewBuilder private var note: some View {
    if agent.harnessKey == "codex" {
      SetNote(
        Text("Codex keeps it through its own login. For another provider, set it up in this folder's config.toml."))
    }
    if agent.isDefault == true, let command = agent.cli?.command {
      SetNote(Text("Your \(command) in a terminal on it uses this key too."))
    }
  }

  private func save() {
    saving = true
    let sent = (
      key: trimmed, baseUrl: baseUrl.trimmingCharacters(in: .whitespaces),
      model: model.trimmingCharacters(in: .whitespaces)
    )
    Task {
      defer { saving = false }
      do {
        try await host.client.setApiKey(
          agent.id, key: sent.key, baseUrl: providers ? sent.baseUrl : nil, model: providers ? sent.model : nil)
        forget()
        done()
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  private func forget() {
    key = ""
    baseUrl = ""
    model = ""
  }
}

/// Shows or hides what is typed in a secret field.
struct SecretEye: View {
  @Binding var shown: Bool

  var body: some View {
    Button {
      shown.toggle()
    } label: {
      Image(icon: shown ? .eye : .eyeOff).font(Typography.icon(18)).foregroundStyle(Palette.ink3)
        .frame(width: 44, height: 44).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .padding(.vertical, -10)
    .padding(.trailing, -12)
    .accessibilityLabel(shown ? "Hide it" : "Show it")
  }
}

// MARK: Color

/// The dots an added agent's mark can carry, in the desktop's values.
enum AgentDot {
  static func color(_ name: String) -> Color {
    switch name {
    case "teal": Color(light: 0x2F8F83, dark: 0x45A99A)
    case "violet": Color(light: 0x7A5CC0, dark: 0x9A80DC)
    case "amber": Color(light: 0xB07A12, dark: 0xD29A32)
    case "rose": Color(light: 0xC0466C, dark: 0xDA6489)
    case "green": Color(light: 0x4B8A39, dark: 0x6AAC55)
    default: Color(light: 0x66707E, dark: 0x8D96A4)
    }
  }

  static func name(_ name: String) -> LocalizedStringResource {
    switch name {
    case "teal": "Teal"
    case "violet": "Violet"
    case "amber": "Amber"
    case "rose": "Rose"
    case "green": "Green"
    default: "Slate"
    }
  }
}

extension HostModel {
  /// An added agent's dot as the computer's settings have it, so a choice shows at once: its own
  /// color, else one by its place in the list. Nil for a default agent and on a host from before
  /// colors.
  func agentColor(_ agent: AgentStatus) -> String? {
    guard agent.color != nil else { return nil }
    guard let added = admin.settings?.addedAgents, let index = added.firstIndex(where: { $0.id == agent.id }) else {
      return agent.color
    }
    return added[index].color ?? AgentStatus.colors[index % AgentStatus.colors.count]
  }
}

extension View {
  /// An added agent's dot at the mark's lower right.
  func agentDot(_ color: String?, size: CGFloat) -> some View {
    overlay(alignment: .bottomTrailing) {
      if let color {
        Circle().fill(AgentDot.color(color)).frame(width: size, height: size)
          .overlay(Circle().stroke(Palette.card, lineWidth: size / 5.5))
      }
    }
  }
}
