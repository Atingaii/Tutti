import KettuKit
import SwiftUI

/// A path on the host typed on this device, which has no file picker for the host: folders and
/// programs complete from the host as the text changes, and the host checks the path once more
/// when it is saved.
struct HostPathPage: View {
  enum Kind { case folder, program }
  struct ResetAction {
    let label: String
    let run: () async throws -> Void
  }

  let host: HostModel
  let title: String
  let kind: Kind
  let initial: String
  let note: String
  /// Clears the path, as "Use the one on PATH"; nil when there is nothing to clear.
  var reset: ResetAction?
  let save: (String) async throws -> Void
  @State private var typed = ""
  @State private var completion: PathCompletion?
  @State private var saving = false
  @State private var failure: String?
  @FocusState private var focused: Bool
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    Form {
      Section {
        TextField(kind == .folder ? "Folder" : "Program", text: $typed)
          .font(Typography.mono(15, relativeTo: .body))
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .keyboardType(.URL)
          .focused($focused)
          .submitLabel(.done)
          .onSubmit(commit)
      } footer: {
        FormFootnoteMark {
          if let status { status } else { Text(note) }
        }
      }
      if !entries.isEmpty {
        Section {
          ForEach(entries, id: \.path) { entry in
            Button {
              typed = entry.path
            } label: {
              HStack(spacing: 8) {
                Label {
                  Text(verbatim: entry.name).font(Typography.mono(14, relativeTo: .callout)).foregroundStyle(.primary)
                    .lineLimit(1)
                } icon: {
                  Image(icon: entry.folder ? .folder : .terminal)
                }
                Spacer(minLength: 0)
                if entry.folder {
                  Image(icon: .chevronRight).font(Typography.icon(16)).foregroundStyle(Palette.faint)
                }
              }
              .contentShape(Rectangle())
            }
          }
        } header: {
          Text("On \(host.displayName)")
        }
      }
      if let reset {
        Section {
          Button(reset.label) {
            Task {
              do {
                try await reset.run()
                dismiss()
              } catch {
                failure = error.localizedDescription
              }
            }
          }
        }
      }
    }
    .formPage(Text(verbatim: title))
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button("Save", action: commit).disabled(!canSave)
      }
    }
    .onAppear {
      if typed.isEmpty { typed = initial.isEmpty ? "~/" : initial }
      focused = true
    }
    .task(id: typed) {
      guard Self.isCompletable(typed) else {
        completion = nil
        return
      }
      try? await Task.sleep(for: .milliseconds(150))
      guard !Task.isCancelled else { return }
      completion = try? await host.client.completePath(typed)
    }
    .failureAlert($failure)
  }

  private struct Entry {
    let name: String
    let path: String
    let folder: Bool
  }

  private var separator: String { host.info.system == "Windows" ? "\\" : "/" }

  /// Folders to go into and, for a program, the files the host may run; dotted names once the
  /// typed part starts with a dot.
  private var entries: [Entry] {
    guard let completion else { return [] }
    let dotted = lastPart.hasPrefix(".")
    return completion.entries
      .filter { dotted || !$0.name.hasPrefix(".") }
      .filter { $0.kind == "folder" || (kind == .program && $0.executable) }
      .sorted { $0.kind == $1.kind ? $0.name < $1.name : $0.kind == "folder" }
      .prefix(100)
      .map { entry in
        let path = join(completion.folder, entry.name)
        return Entry(
          name: entry.name, path: entry.kind == "folder" ? path + separator : path, folder: entry.kind == "folder")
      }
  }

  private var lastPart: String {
    let separators: Set<Character> = separator == "\\" ? ["/", "\\"] : ["/"]
    return String(typed.reversed().prefix { !separators.contains($0) }.reversed())
  }

  private func join(_ folder: String, _ name: String) -> String {
    folder.hasSuffix("/") || folder.hasSuffix("\\") ? folder + name : folder + separator + name
  }

  /// The absolute path the text names, from the folder the host resolved its last part in.
  private var chosen: String? {
    guard let completion else { return nil }
    return lastPart.isEmpty ? completion.folder : join(completion.folder, lastPart)
  }

  private var canChoose: Bool {
    guard let exact = completion?.exact else { return false }
    return kind == .folder ? exact.kind == "folder" : exact.kind == "file" && exact.executable
  }

  private var canSave: Bool { canChoose && !saving && chosen != initial }

  private var status: Text? {
    guard let exact = completion?.exact else { return nil }
    switch kind {
    case .program:
      if exact.kind == "file" && exact.executable {
        return Text("\(Image(icon: .checkCircle)) A program \(host.info.name) can run")
          .foregroundStyle(Palette.ok)
      }
      return Text("Not a program \(host.info.name) can run")
    case .folder:
      return exact.kind == "folder"
        ? Text("\(Image(icon: .checkCircle)) A folder on \(host.info.name)").foregroundStyle(Palette.ok)
        : Text("Not a folder")
    }
  }

  private func commit() {
    guard canSave, let chosen else { return }
    saving = true
    Task {
      defer { saving = false }
      do {
        try await save(chosen)
        dismiss()
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  /// An absolute path or one from the home folder, which the host completes.
  static func isCompletable(_ text: String) -> Bool {
    text.hasPrefix("/") || text.hasPrefix("~")
      || text.range(of: #"^[A-Za-z]:[\\/]"#, options: .regularExpression) != nil
      || text.hasPrefix("\\\\")
  }
}
