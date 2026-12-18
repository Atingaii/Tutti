import KettuKit
import SwiftUI

/// An API key for an agent, typed here and handed to the harness on the computer over the
/// encrypted connection. Nothing of it stays on this device: the fields live only while the sheet
/// is open and are emptied as it closes.
struct AgentKeySheet: View {
  let host: HostModel
  let agent: AgentStatus
  @Environment(\.dismiss) private var dismiss
  @State private var key = ""
  @State private var baseUrl = ""
  @State private var model = ""
  @State private var saving = false
  @State private var failure: String?

  private var harness: String { agent.harnessName ?? agent.name }
  /// The harness takes a base URL and a model with the key, as Claude Code does.
  private var providers: Bool { agent.apiKey?.providers == true }
  private var trimmed: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

  @State private var shown = false

  var body: some View {
    VStack(spacing: 0) {
      SheetHeader(
        title: Text("API key for \(agent.name)"), note: Text("\(harness) on \(host.displayName)"))
      Form {
        Section {
          if providers {
            row(Text("Base URL")) {
              field(TextField("Base URL", text: $baseUrl, prompt: Text(verbatim: "https://api.anthropic.com")))
                .keyboardType(.URL)
            }
          }
          row(Text("API key")) {
            HStack(spacing: 8) {
              Group {
                if shown {
                  field(TextField("API key", text: $key))
                } else {
                  field(SecureField("API key", text: $key))
                }
              }
              Button {
                shown.toggle()
              } label: {
                Image(icon: shown ? .eye : .eyeOff).font(Typography.icon(17)).foregroundStyle(Palette.faint)
              }
              .buttonStyle(.plain)
              .accessibilityLabel(shown ? "Hide the key" : "Show the key")
            }
          }
          if providers {
            row(Text("Model")) {
              field(TextField("Model", text: $model, prompt: Text("\(harness)’s default")))
            }
          }
        } footer: {
          FormFootnoteMark {
            VStack(alignment: .leading, spacing: 6) {
              Label {
                Text(
                  "Sent to \(host.displayName) over the encrypted channel and kept there. This \(UIDevice.current.model) keeps nothing."
                )
              } icon: {
                Image(icon: .lock)
              }
              note
            }
          }
        }
      }
      .deskForm()
      SheetFooter {
        Button("Cancel") { dismiss() }.buttonStyle(.secondary(.large, fill: true))
        Button("Save key", action: save)
          .buttonStyle(.primary(.large, fill: true))
          .containerRelativeFrame(.horizontal) { width, _ in width * 0.58 }
          .disabled(trimmed.isEmpty || saving)
      }
    }
    .background(Palette.desk.ignoresSafeArea())
    .failureAlert($failure)
    .interactiveDismissDisabled(saving)
    .onDisappear(perform: forget)
    .presentationDetents([.height(providers ? 440 : 380), .large])
    .kettuSheet(desk: true)
  }

  private func row(_ title: Text, @ViewBuilder content: () -> some View) -> some View {
    HStack(spacing: 12) {
      title.frame(width: 82, alignment: .leading)
      content()
    }
  }

  private func field(_ field: some View) -> some View {
    field
      .font(Typography.scaled(16, relativeTo: .body))
      .textInputAutocapitalization(.never)
      .autocorrectionDisabled()
      .privacySensitive()
  }

  /// What the key changes beyond this agent: the terminal's folder, or Codex's own login.
  @ViewBuilder private var note: some View {
    if agent.harnessKey == "codex" {
      Text(
        "Codex keeps the key through its own codex login. For another provider, set it up in this folder’s config.toml."
      )
    }
    if agent.isDefault == true, let command = agent.cli?.command {
      Text("This is the folder \(harness) uses in a terminal too, so your \(command) there also switches to this key.")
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
        dismiss()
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

  static func name(_ name: String) -> LocalizedStringKey {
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

/// An added agent's color: six dots in a row, the chosen one ringed, since a system menu draws
/// no colored dots.
struct AgentColorSection: View {
  let host: HostModel
  let agent: AgentStatus
  @Binding var failure: String?
  /// The dot chosen here, shown until the computer's settings say it.
  @State private var picked: String?

  var body: some View {
    let current = picked ?? host.agentColor(agent)
    Section {
      VStack(alignment: .leading, spacing: 12) {
        LabeledContent {
          if let current { Text(AgentDot.name(current)) }
        } label: {
          Label("Color", image: .paint)
        }
        HStack(spacing: 0) {
          ForEach(AgentStatus.colors, id: \.self) { color in
            Button {
              choose(color)
            } label: {
              Circle().fill(AgentDot.color(color)).frame(width: 28, height: 28)
                .overlay {
                  if color == current { Circle().stroke(AgentDot.color(color), lineWidth: 2).padding(-5) }
                }
                .frame(maxWidth: .infinity, minHeight: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(AgentDot.name(color)))
            .accessibilityAddTraits(color == current ? .isSelected : [])
          }
        }
      }
      .padding(.vertical, 4)
      .onChange(of: host.agentColor(agent)) { picked = nil }
    } footer: {
      FormFootnoteMark {
        Text("The dot on its mark, wherever its sessions show.")
      }
    }
  }

  private func choose(_ color: String) {
    let before = picked
    picked = color
    Task {
      do {
        try await host.client.setAgentColor(agent.id, color: color)
      } catch {
        picked = before
        failure = error.localizedDescription
      }
    }
  }
}
