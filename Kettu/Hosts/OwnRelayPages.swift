import KettuKit
import SwiftUI

/// What the owner's own relay form opens with: add/edit mode on multi-relay hosts or legacy
/// single-relay replacement, plus initial fields and focus.
struct OwnRelayForm: Identifiable {
  enum Mode: Equatable {
    case legacyUse
    case multiAdd
    case multiEdit(id: String)
  }

  enum Focus { case name, address, key }

  let id = UUID()
  var mode: Mode = .legacyUse
  var name: String = ""
  var url: String
  var pin: String?
  var focus: Focus
}

/// The owner's own relay in use, as the host reports it: its name, how the host's connection to
/// it is doing with the round trip and the relay's version, and an optional Change action.
struct OwnRelayRow: View {
  let report: OwnRelayReport
  let link: RelayLink?
  var change: (() -> Void)? = nil

  var body: some View {
    Group {
      if let change {
        Button(action: change) { row }
      } else {
        row
      }
    }
    .accessibilityElement(children: .combine)
  }

  private var row: some View {
    HStack(spacing: 10) {
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: report.name.flatMap { $0.isEmpty ? nil : $0 } ?? OwnRelay.name(report.url))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        HStack(spacing: 5) {
          Circle().fill(color).frame(width: 7, height: 7)
          Text(verbatim: line).lineLimit(2)
        }
        .font(Typography.facts)
        .foregroundStyle(color == Palette.ok ? Palette.ink3 : color)
      }
      Spacer(minLength: 8)
      if change != nil {
        Text("Change").foregroundStyle(Palette.primaryInk).fontWeight(.medium)
      }
    }
  }

  private var connected: Bool { link?.state == "connected" }

  private var color: Color {
    switch link?.state {
    case "connected": Palette.ok
    case "connecting", nil: TaskInk.amberText
    default: Palette.dangerStrong
    }
  }

  /// "Connected · 24 ms · relay 0.1.0", or what is wrong.
  private var line: String {
    switch link?.state {
    case "connected":
      return [
        String(localized: "Connected"), report.rtt.map { String(localized: "\(String($0)) ms") },
        report.version.map { String(localized: "relay \($0)") },
      ].compactMap { $0 }.joined(separator: " · ")
    case "connecting", nil: return String(localized: "Connecting…")
    case "conflict": return String(localized: "Another copy of Tutti signs in as this computer.")
    default:
      switch link?.error {
      case "unauthorized", "forbidden": return String(localized: "The relay refused the access key")
      default: return String(localized: "Can't reach \(OwnRelay.name(report.url))")
      }
    }
  }
}

/// Filling in the owner's own relay: its address or the link it printed, and its access key. The
/// host checks the relay itself and switches only once it passes; the key goes to the host over
/// the encrypted channel, and this device keeps nothing of it.
struct OwnRelayPage: View {
  let host: HostModel
  let form: OwnRelayForm
  @Environment(\.dismiss) private var dismiss
  @State private var name = ""
  @State private var address = ""
  @State private var key = ""
  /// The pin of the relay's certificate, from the link the relay printed or kept on the host, and
  /// the relay it belongs to.
  @State private var pin: String?
  @State private var pinFor = ""
  @State private var showsKey = false
  @State private var checking = false
  @State private var problem: OwnRelayProblem?
  @State private var failure: String?
  @FocusState private var focused: OwnRelayForm.Focus?

  private var isMultiRelay: Bool { form.mode != .legacyUse }

  private var isEditingExisting: Bool {
    if case .multiEdit = form.mode { return true }
    return false
  }

  /// The relay kept on the host, whose key the host keeps while the field is left empty.
  private var kept: Bool { !form.url.isEmpty && Relay.origin(of: address) == form.url }

  private var activePin: String? {
    guard let origin = Relay.origin(of: address) else { return nil }
    return pinFor == origin ? pin : nil
  }

  var body: some View {
    Form {
      if isMultiRelay {
        Section {
          TextField(text: $name, prompt: Text("e.g. Home NAS, Office VPS")) {
            Text("Display name")
          }
          .focused($focused, equals: .name)
          .onChange(of: name) { _, _ in
            if problem == .invalidName { problem = nil }
          }
        } header: {
          Text("Display name (optional)")
        } footer: {
          FormFootnoteMark {
            if let problem, problem == .invalidName { problemText(problem) }
          }
        }
      }
      Section {
        TextField(text: $address, prompt: Text(verbatim: "https://relay.example.com")) {
          Text("Address, or the link the relay printed")
        }
        .font(Typography.mono(15))
        .keyboardType(.URL)
        .textContentType(.URL)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .focused($focused, equals: .address)
        .onChange(of: address) { old, text in
          problem = nil
          if text.contains("#") || text.count > old.count + 1 { split(text) }
        }
        if let activePin {
          LabeledContent {
            HStack(spacing: 6) {
              Text(verbatim: "\(activePin.prefix(10))…")
                .font(Typography.mono(12, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
              Pill("Cert pinned", tone: .blue)
            }
          } label: {
            Text("Certificate")
          }
        }
      } header: {
        Text("Address, or the link the relay printed")
      } footer: {
        FormFootnoteMark {
          if let problem, problem.isAddress { problemText(problem) }
        }
      }
      Section {
        HStack {
          Group {
            if showsKey {
              TextField(text: $key, prompt: keyPrompt) { Text("Access key") }
            } else {
              SecureField(text: $key, prompt: keyPrompt) { Text("Access key") }
            }
          }
          .font(Typography.mono(15))
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .focused($focused, equals: .key)
          Button {
            showsKey.toggle()
          } label: {
            Image(icon: showsKey ? .eyeOff : .eye).foregroundStyle(Palette.ink3)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(showsKey ? Text("Hide the key") : Text("Show the key"))
        }
      } header: {
        Text("Access key")
      } footer: {
        FormFootnoteMark {
          if let problem, !problem.isAddress && problem != .invalidName { problemText(problem) }
          Text(
            "Sent to \(host.displayName) over the encrypted channel and kept only there. This \(model) doesn't keep it."
          )
        }
      }
      Section {
        Button {
          use()
        } label: {
          HStack(spacing: 8) {
            if checking { DotMatrix(phase: .chase, size: 14, tint: Palette.primaryInk) }
            Text(submitLabel)
          }
          .frame(maxWidth: .infinity)
        }
        .buttonStyle(.primary(.large, fill: true))
        .disabled(!ready || checking)
        .formBareRow()
      } footer: {
        FormFootnoteMark {
          Text("\(host.displayName) tests connectivity and verifies the access key before saving.")
            .frame(maxWidth: .infinity, alignment: .center)
            .multilineTextAlignment(.center)
        }
      }
    }
    .formPage(pageTitle, computer: host)
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        Button(role: .cancel) {
          dismiss()
        } label: {
          Image(icon: .close)
        }
        .accessibilityLabel(Text("Cancel"))
      }
    }
    .interactiveDismissDisabled(checking)
    .failureAlert($failure)
    .onAppear {
      name = form.name
      address = form.url
      pin = form.pin
      pinFor = form.url
      focused = form.focus
    }
  }

  private var pageTitle: Text {
    switch form.mode {
    case .legacyUse: Text("Your own relay")
    case .multiAdd: Text("Add self-hosted relay")
    case .multiEdit: Text("Edit self-hosted relay")
    }
  }

  private var submitLabel: LocalizedStringKey {
    switch form.mode {
    case .legacyUse: "Use this relay"
    case .multiAdd: "Test & add relay"
    case .multiEdit: "Test & save"
    }
  }

  private var model: String { UIDevice.current.model }

  private var keyPrompt: Text {
    kept ? Text("Keep the key \(host.displayName) has") : Text(verbatim: "krk_…")
  }

  /// An address that may be the owner's relay, and a key unless the host keeps one for it.
  private var ready: Bool {
    guard let link = OwnRelay.parse(address), OwnRelay.problem(link.url) == nil else { return false }
    if isMultiRelay {
      let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmedName.isEmpty && Relay.normalizedOwnRelayName(trimmedName) == nil { return false }
    }
    return OwnRelay.isAccessKey(key) || link.key != nil || (key.isEmpty && kept)
  }

  /// A pasted link fills in the key and the pin, and leaves the address alone; a link typed out is
  /// read the same way when it is used.
  private func split(_ text: String) {
    guard let link = OwnRelay.parse(text), link.key != nil || link.pin != nil else { return }
    address = link.url
    if let key = link.key { self.key = key }
    pin = link.pin
    pinFor = link.url
  }

  private func keptPin(_ url: String) -> String? { pinFor == url ? pin : nil }

  private func use() {
    guard let link = OwnRelay.parse(address) else { return }
    if let local = OwnRelay.problem(link.url) {
      problem = OwnRelayProblem(rawValue: local.rawValue)
      return
    }
    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    if isMultiRelay && !trimmedName.isEmpty && Relay.normalizedOwnRelayName(trimmedName) == nil {
      problem = .invalidName
      return
    }
    let normalizedName: String? = trimmedName.isEmpty ? nil : Relay.normalizedOwnRelayName(trimmedName)
    checking = true
    problem = nil
    let given = key.isEmpty ? link.key : key
    let resolvedPin = link.pin ?? keptPin(link.url)
    Task {
      defer { checking = false }
      do {
        let check: OwnRelayCheck
        switch form.mode {
        case .legacyUse:
          check = try await host.admin.useOwnRelay(url: link.url, key: given, pin: resolvedPin)
        case .multiAdd:
          check = try await host.admin.addOwnRelay(
            url: link.url, key: given, pin: resolvedPin, name: normalizedName)
        case .multiEdit(let entryId):
          check = try await host.admin.updateOwnRelay(
            id: entryId,
            name: .some(normalizedName),
            url: link.url,
            key: given.map { .some($0) },
            pin: .some(resolvedPin))
        }
        switch check {
        case .ok:
          key = ""
          dismiss()
        case .failed(let why):
          problem = why
        }
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  private func problemText(_ problem: OwnRelayProblem) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 5) {
      Image(icon: .alert).font(Typography.icon(13)).foregroundStyle(Palette.dangerStrong)
      Text(verbatim: problem.text(host: host.displayName)).foregroundStyle(Palette.dangerStrong)
    }
    .font(Typography.facts)
  }
}

extension OwnRelayProblem {
  /// The problem is the address's, shown under it; the others under the name or key.
  var isAddress: Bool {
    switch self {
    case .address, .kettu, .http, .unreachable, .certificate, .notKettu, .protocol, .noAccessKey,
      .duplicate, .limitReached:
      true
    case .key, .keyRefused, .notFound, .invalidName, .other:
      false
    }
  }

  func text(host: String) -> String {
    switch self {
    case .address: String(localized: "Not a relay address. Use https:// and the relay's name or IP address.")
    case .kettu: String(localized: "That's the Tutti relay. Enable Official Relay or Community Pool instead.")
    case .http: String(localized: "Use https. Plain http works only for a relay on \(host) itself.")
    case .key: String(localized: "Enter the access key the relay printed.")
    case .unreachable: String(localized: "\(host) got no answer at this address.")
    case .certificate:
      String(localized: "The relay's certificate isn't valid, or isn't the one in its link. Paste the link it printed.")
    case .notKettu: String(localized: "This address isn't a Tutti relay.")
    case .protocol: String(localized: "This relay speaks another protocol. Update kettu-relay.")
    case .noAccessKey: String(localized: "This relay takes no access key. Is it the Tutti relay?")
    case .keyRefused: String(localized: "The relay refused this access key.")
    case .duplicate: String(localized: "This self-hosted relay is already configured on \(host).")
    case .limitReached:
      String(localized: "Limit reached. Up to 8 self-hosted relays can be saved and 5 enabled at once.")
    case .notFound: String(localized: "This self-hosted relay was already removed on \(host).")
    case .invalidName: String(localized: "Display name must be 1–64 characters with no control characters.")
    case .other: String(localized: "\(host) couldn't use this relay.")
    }
  }
}
