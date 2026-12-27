import KettuKit
import SwiftUI

/// A name to type and save on the host, as for the computer or a device.
struct NameEditPage: View {
  let title: String
  let initial: String
  let note: String
  /// The most characters it may have, checked as an agent's name; nil shortens it as a device's name.
  var maxLength: Int? = nil
  let save: (String) async throws -> Void
  @State private var name = ""
  @State private var saving = false
  @State private var failure: String?
  @FocusState private var focused: Bool
  @Environment(\.dismiss) private var dismiss

  private var cleaned: String? {
    if let maxLength {
      return normalizedAgentName(name, maxLength: maxLength)
    }
    return normalizedDeviceName(name)
  }

  private var tooLong: Bool {
    guard let maxLength else { return false }
    return isAgentNameTooLong(name, maxLength: maxLength)
  }

  var body: some View {
    Form {
      Section {
        TextField("Name", text: $name)
          .focused($focused)
          .submitLabel(.done)
          .onSubmit(commit)
      } footer: {
        FormFootnoteMark {
          if let maxLength, tooLong {
            Group {
              if maxLength == maxAgentName {
                Text("At most 40 characters.")
              } else {
                Text("At most \(maxLength) characters.")
              }
            }
            .foregroundStyle(Palette.danger)
          }
          Text(note)
        }
      }
    }
    .formPage(Text(verbatim: title))
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        Button("Cancel") { dismiss() }
      }
      ToolbarItem(placement: .confirmationAction) {
        Button("Save", action: commit).disabled(cleaned == nil || cleaned == initial || saving)
      }
    }
    .onAppear {
      name = initial
      focused = true
    }
    .failureAlert($failure)
  }

  private func commit() {
    guard let cleaned, cleaned != initial, !saving else { return }
    saving = true
    Task {
      defer { saving = false }
      do {
        try await save(cleaned)
        dismiss()
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}
