import KettuKit
import SwiftUI

/// What the owner's own relay form opens with.
struct OwnRelayForm: Identifiable {
  enum Focus { case address, key }

  let id = UUID()
  var url: String
  var pin: String?
  var focus: Focus
}

/// Filling in the owner's own relay: its address or the link it printed, and its access key. The
/// host checks the relay itself and switches only once it passes; the key goes to the host over
/// the encrypted channel, and this device keeps nothing of it.
struct OwnRelayPage: View {
  let host: HostModel
  let form: OwnRelayForm
  @Environment(\.dismiss) private var dismiss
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

  /// The relay kept on the host, whose key the host keeps while the field is left empty.
  private var kept: Bool { !form.url.isEmpty && OwnRelay.parse(address)?.url == form.url }

  private var activePin: String? {
    guard let origin = OwnRelay.parse(address)?.url else { return nil }
    return pinFor == origin ? pin : nil
  }

  var body: some View {
    Form {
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
          handleAddressChange(old: old, new: text)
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
          .onChange(of: key) { old, text in
            handleKeyChange(old: old, new: text)
          }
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
          if let problem, !problem.isAddress { problemText(problem) }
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
            Text("Use this relay")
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
    .formPage(Text("Your own relay"), computer: host)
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
      address = form.url
      pin = form.pin
      pinFor = form.url
      focused = form.focus
    }
  }

  private var model: String { UIDevice.current.model }

  private var keyPrompt: Text {
    kept ? Text("Keep the key \(host.displayName) has") : Text(verbatim: "krk_…")
  }

  /// An address that may be the owner's relay, and a key unless the host keeps one for it.
  private var ready: Bool {
    guard let link = OwnRelay.parse(address), OwnRelay.problem(link.url) == nil else { return false }
    let cleanedKey = OwnRelay.sanitizeAccessKey(key)
    return OwnRelay.isAccessKey(cleanedKey) || link.key != nil || (cleanedKey.isEmpty && kept)
  }

  /// A pasted link fills in the key and the pin, and leaves the address alone; a link typed out is
  /// read the same way when it is used.
  private func handleAddressChange(old: String, new text: String) {
    let pasted = text.count > old.count + 1
    let hasNewline = text.contains(where: \.isNewline)
    guard text.contains("#") || hasNewline || pasted else {
      if OwnRelay.parse(old)?.url != text { problem = nil }
      return
    }
    switch OwnRelay.parseLink(text) {
    case .success(let link):
      let local = OwnRelay.problem(link.url)
      if link.key != nil || link.pin != nil || hasNewline {
        if address != link.url { address = link.url }
        if let parsedKey = link.key { self.key = parsedKey }
        if link.key != nil || link.pin != nil {
          pin = link.pin
          pinFor = link.url
        }
      }
      problem = local.flatMap { OwnRelayProblem(rawValue: $0.rawValue) }
    case .failure(let error):
      guard pasted else {
        problem = nil
        return
      }
      switch error {
      case .invalidAddress: problem = .address
      case .invalidKey: problem = .key
      case .invalidPin: problem = .certificate
      }
    }
  }

  /// Strips terminal line wraps and whitespace pasted into the access key field and surfaces
  /// validation errors on malformed pastes without nagging during single-character typing.
  private func handleKeyChange(old: String, new text: String) {
    let cleaned = OwnRelay.sanitizeAccessKey(text)
    let pasted = text.count > old.count + 1
    if cleaned != text {
      key = cleaned
    }
    if cleaned.isEmpty || OwnRelay.isAccessKey(cleaned) {
      if problem == .key || problem == .keyRefused { problem = nil }
    } else if pasted {
      problem = .key
    } else if cleaned == text, OwnRelay.sanitizeAccessKey(old) != cleaned {
      if problem == .key || problem == .keyRefused { problem = nil }
    }
  }

  private func keptPin(_ url: String) -> String? { pinFor == url ? pin : nil }

  private func use() {
    let link: OwnRelay.Link
    switch OwnRelay.parseLink(address) {
    case .success(let parsed):
      link = parsed
    case .failure(let error):
      switch error {
      case .invalidAddress: problem = .address
      case .invalidKey: problem = .key
      case .invalidPin: problem = .certificate
      }
      return
    }
    if let local = OwnRelay.problem(link.url) {
      problem = OwnRelayProblem(rawValue: local.rawValue)
      return
    }
    let cleanedKey = OwnRelay.sanitizeAccessKey(key)
    let given = cleanedKey.isEmpty ? link.key : cleanedKey
    if let given, !OwnRelay.isAccessKey(given) {
      problem = .key
      return
    }
    checking = true
    problem = nil
    let resolvedPin = link.pin ?? keptPin(link.url)
    Task {
      defer { checking = false }
      do {
        let check = try await host.admin.useOwnRelay(url: link.url, key: given, pin: resolvedPin)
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
