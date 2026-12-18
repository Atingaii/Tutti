import KettuKit
import SwiftUI

/// How a project's new worktrees are named and prepared, as the desktop's Worktree settings: the
/// branch name template, the files copied, the setup command and whether the first message waits.
/// The setup command runs on the computer, so a device changes these only while its owner lets
/// paired devices use the terminal; otherwise the page only shows them.
struct WorktreeSettingsPage: View {
  let host: HostModel
  let project: Project
  @Environment(\.dismiss) private var dismiss
  @State private var loaded: ProjectWorktreeSettings?
  @State private var loadError: String?
  @State private var attempt = 0
  @State private var template = ""
  @State private var copy = ""
  @State private var setup = ""
  @State private var wait = true
  @State private var saving = false
  @State private var error: (field: Field?, message: String)?

  private enum Field { case branch, copy, setup }

  private var allowed: Bool { host.terminalAllowed }
  private var disabled: Bool { loaded == nil || !allowed || saving || !host.state.isConnected }

  var body: some View {
    Form {
      if let loadError {
        Section {
          VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: loadError).foregroundStyle(Palette.dangerStrong)
            Button("Retry") {
              self.loadError = nil
              attempt += 1
            }
            .buttonStyle(.secondary(.small))
          }
          .padding(.vertical, 4)
        }
      } else if loaded == nil {
        Section { FormLoadingRow() }
      } else {
        fields
      }
    }
    .formPage(Text("Worktree settings"), subtitle: Text(verbatim: project.name))
    .toolbar {
      if allowed && loaded != nil {
        ToolbarItem(placement: .confirmationAction) {
          if saving {
            ProgressView()
          } else {
            Button("Save", action: save)
              .disabled(disabled)
          }
        }
      }
    }
    .task(id: attempt) { await load() }
    .task { if host.info.sharedBy == nil { host.admin.start() } }
  }

  @ViewBuilder private var fields: some View {
    if !allowed {
      Section {
        Label {
          Text(
            "Only the owner of this host can change these from here, unless they let paired devices use its terminal."
          )
          .font(.subheadline)
        } icon: {
          Image(icon: .lock).foregroundStyle(.secondary)
        }
      }
    }
    if let git = host.admin.settings?.git {
      Section {
        NavigationLink {
          HostPathPage.worktreeLocation(host: host, root: git.worktreeRoot)
        } label: {
          LabeledContent {
            Text(verbatim: git.worktreeRoot.map(NewSessionView.shortPath) ?? String(localized: "Next to each project"))
              .lineLimit(1)
              .truncationMode(.head)
          } label: {
            Text("Worktree location")
          }
        }
        .disabled(host.info.sharedBy != nil)
      } header: {
        Text("Where worktrees live")
      } footer: {
        FormFootnoteMark {
          Text(
            "Here \(Text(verbatim: here(git.worktreeRoot)).font(Typography.mono(13, relativeTo: .footnote))). A setting of \(host.displayName), the same for every project."
          )
        }
      }
    }
    Section {
      TextField(ProjectWorktreeSettings.defaultTemplate, text: $template)
        .font(Typography.mono(16, relativeTo: .body))
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .disabled(disabled)
    } header: {
      Text("Branch name")
    } footer: {
      FormFootnoteMark {
        footer(.branch) {
          Text(
            "\(token("{slug}")) is a few words the model for lightweight tasks writes from the first message, \(token("{type}")) the kind of change and \(token("{issue}")) an issue number. The default is \(Text(verbatim: ProjectWorktreeSettings.defaultTemplate).font(Typography.mono(13, relativeTo: .footnote)))."
          )
        }
      }
    }
    Section {
      TextField("Files to copy", text: $copy, prompt: Text(verbatim: ".env"), axis: .vertical)
        .font(Typography.mono(15, relativeTo: .body))
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .lineLimit(2...6)
        .disabled(disabled)
    } header: {
      Text("Files to copy")
    } footer: {
      FormFootnoteMark {
        footer(.copy) {
          Text(
            "Paths in the project, one per line, copied into each new worktree. The project\u{2019}s \(Text(verbatim: ".worktreeinclude").font(Typography.mono(13, relativeTo: .footnote))) is read too."
          )
        }
      }
    }
    Section {
      TextField("Setup command", text: $setup, prompt: Text(verbatim: "pnpm install"), axis: .vertical)
        .font(Typography.mono(15, relativeTo: .body))
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .lineLimit(1...4)
        .disabled(disabled)
    } header: {
      Text("Setup command")
    } footer: {
      FormFootnoteMark {
        footer(.setup) {
          Text(
            "Runs on \(host.displayName) in each new worktree, for at most 10 minutes. Kept in Kettu, never read from the repository."
          )
        }
      }
    }
    Section {
      Toggle(isOn: $wait) {
        VStack(alignment: .leading, spacing: 1) {
          Text("First message waits for setup")
          Text("The agent starts once files are copied and the command has finished.")
            .font(Typography.facts).foregroundStyle(Palette.ink3)
        }
      }
      .toggleStyle(SoftToggleStyle())
      .disabled(disabled)
    } footer: {
      FormFootnoteMark {
        if let error, error.field == nil {
          Text(verbatim: error.message).foregroundStyle(Palette.dangerStrong)
        }
      }
    }
    Section {
      Label {
        Text(
          "When the last session in a worktree is archived, Tutti asks whether to remove it. Merged and clean, the branch can go too; unsaved changes are kept unless you choose otherwise. Worktrees you made yourself are never touched."
        )
        .foregroundStyle(Palette.ink2)
      } icon: {
        Image(icon: .info).foregroundStyle(Palette.ink3)
      }
      .padding(.vertical, 4)
    } header: {
      Text("Cleanup")
    }
  }

  private func token(_ name: String) -> Text {
    Text(verbatim: name).font(Typography.mono(13, relativeTo: .footnote)).foregroundStyle(Palette.primaryInk)
  }

  /// The folder this project's worktrees go in, as the host picks it.
  private func here(_ root: String?) -> String {
    if let root { return NewSessionView.shortPath(root) }
    let path = NewSessionView.shortPath(project.path)
    return path.hasSuffix("/") ? String(path.dropLast()) + "-worktrees" : path + "-worktrees"
  }

  /// A field's hint, or the host's reason for refusing it.
  @ViewBuilder private func footer(_ field: Field, hint: () -> Text) -> some View {
    if let error, error.field == field {
      Text(verbatim: error.message).foregroundStyle(Palette.dangerStrong)
    } else {
      hint()
    }
  }

  private func load() async {
    do {
      let settings = try await host.client.worktreeSettings(project.path)
      loaded = settings
      template = settings.branchTemplate
      copy = settings.copy.joined(separator: "\n")
      setup = settings.setup ?? ""
      wait = settings.waitForSetup
    } catch {
      loadError = error.localizedDescription
    }
  }

  private func save() {
    guard loaded != nil, !saving else { return }
    saving = true
    error = nil
    var seen: Set<String> = []
    let paths = copy.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty && seen.insert($0).inserted }
    let trimmedTemplate = template.trimmingCharacters(in: .whitespaces)
    let trimmedSetup = setup.trimmingCharacters(in: .whitespacesAndNewlines)
    let settings = ProjectWorktreeSettings(
      branchTemplate: trimmedTemplate.isEmpty ? ProjectWorktreeSettings.defaultTemplate : trimmedTemplate,
      copy: paths, setup: trimmedSetup.isEmpty ? nil : trimmedSetup, waitForSetup: wait)
    Task {
      defer { saving = false }
      do {
        try await host.client.setWorktreeSettings(project.path, settings)
        WorktreeChoice.shared.keep(template: settings.branchTemplate, host: host.id, project: project.path)
        dismiss()
      } catch let failure as HostRequestError {
        let message =
          failure.code == "forbidden"
          ? String(
            localized:
              "Only the owner of this host can change these from here, unless they let paired devices use its terminal."
          )
          : failure.message
        error = (failure.code == "invalid_params" ? Self.field(of: failure.message) : nil, message)
      } catch {
        self.error = (nil, error.localizedDescription)
      }
    }
  }

  /// Which field the host's `invalid_params` message is about, by the name it starts with.
  private static func field(of message: String) -> Field? {
    if message.hasPrefix("copy") { return .copy }
    if message.hasPrefix("setup") { return .setup }
    if message.hasPrefix("branch")
      || message.range(of: "branch|ref", options: [.regularExpression, .caseInsensitive]) != nil
    {
      return .branch
    }
    return nil
  }
}
