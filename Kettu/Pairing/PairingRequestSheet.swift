import KettuKit
import LocalAuthentication
import SwiftUI

/// Remote approval sheet when a device of the owner's account asks to join one or more paired
/// hosts. Approving requires Face ID, Touch ID, or the device passcode.
struct PairingRequestSheet: View {
  let card: PairingRequests.Card
  @Environment(AppModel.self) private var app
  @State private var name: String
  @State private var submitting = false
  @State private var submittingAdd = false
  @State private var error: String?
  @State private var biometry = AppLock.biometry
  @FocusState private var editingName: Bool

  init(card: PairingRequests.Card) {
    self.card = card
    _name = State(initialValue: card.device.name)
  }

  private var hosts: [HostModel] { card.requests.compactMap { app.host($0.hostId) } }
  private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var nameScalarCount: Int { trimmedName.unicodeScalars.count }
  private var isNameTooLong: Bool { nameScalarCount > maxDeviceName }
  private var isNameValid: Bool {
    !trimmedName.isEmpty && !isNameTooLong && normalizedDeviceName(trimmedName) != nil
  }
  private var canAllow: Bool { !submitting && card.confirmed && isNameValid }

  private var inlineError: String? {
    if let error { return error }
    if isNameTooLong { return String(localized: "Device name must be 64 characters or fewer.") }
    return nil
  }

  var body: some View {
    ScrollView(.vertical, showsIndicators: false) {
      VStack(spacing: 0) {
        mark.padding(.top, 22)

        title
          .font(Typography.scaled(19, .semibold, relativeTo: .title3))
          .foregroundStyle(Palette.ink)
          .multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, 24)
          .padding(.top, 12)

        HStack(spacing: 6) {
          Text(verbatim: about).lineLimit(1)
          Text(verbatim: "·")
          RequestCountdown(endsAt: card.endsAt)
        }
        .font(Typography.scaled(13.5, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
        .padding(.top, 4)
        .padding(.horizontal, 24)

        PairCodeDigits(code: card.code, dim: !card.confirmed, size: 40)
          .padding(.top, 16)
          .padding(.horizontal, 20)

        confirmationHint
          .padding(.top, 10)
          .padding(.horizontal, 24)

        oneWayNotice
          .padding(.top, 12)
          .padding(.horizontal, 16)

        detailsCard
          .padding(.top, 12)
          .padding(.horizontal, 16)

        if let inlineError {
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(icon: .alertCircle).font(Typography.icon(14))
            Text(verbatim: inlineError)
          }
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(Palette.danger)
          .frame(maxWidth: .infinity, alignment: .leading)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, 20)
          .padding(.top, 10)
        }
      }
      .frame(maxWidth: .infinity)
      .padding(.bottom, 12)
    }
    .scrollBounceBehavior(.basedOnSize)
    .scrollDismissesKeyboard(.interactively)
    .safeAreaInset(edge: .bottom, spacing: 0) {
      footer
    }
    .kettuProtectedSurface()
    .interactiveDismissDisabled(submitting)
    .animation(.easeInOut(duration: 0.25), value: card.confirmed)
    .animation(.easeInOut(duration: 0.2), value: inlineError)
    .onChange(of: card.id) {
      name = card.device.name
      error = nil
      submitting = false
      submittingAdd = false
      editingName = false
    }
    .onChange(of: name) {
      if error != nil { error = nil }
    }
    .task(id: card.endsAt) {
      let left = card.endsAt / 1000 - Date.now.timeIntervalSince1970
      if left > 0 { try? await Task.sleep(for: .seconds(left)) }
      app.pairingRequests.expire()
    }
  }

  @ViewBuilder private var confirmationHint: some View {
    if !card.confirmed {
      HStack(spacing: 7) {
        DotMatrix(phase: .think, size: 12, tint: Palette.ink3)
        Text("Waiting for \(card.device.name) to confirm the code")
      }
      .font(Typography.scaled(13.5, relativeTo: .footnote))
      .foregroundStyle(Palette.ink3)
      .multilineTextAlignment(.center)
      .fixedSize(horizontal: false, vertical: true)
    } else {
      Text("Add it only if \(card.device.name) shows this code and it is yours.")
        .font(Typography.scaled(13.5, relativeTo: .footnote))
        .foregroundStyle(Palette.ink2)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private var oneWayNotice: some View {
    Banner(tone: .blue, icon: .shieldCheck) {
      if hosts.count == 1, let host = hosts.first {
        Text(
          "\(Text("One-way authorization:").fontWeight(.semibold)) Allowing only lets \(card.device.name) control \(host.displayName), never the reverse."
        )
      } else {
        Text(
          "\(Text("One-way authorization:").fontWeight(.semibold)) Allowing only lets \(card.device.name) control these computers, never the reverse."
        )
      }
    }
  }

  private var detailsCard: some View {
    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
    return VStack(spacing: 0) {
      HStack(spacing: 10) {
        (hosts.count > 1 ? Text("Target computers") : Text("Target computer"))
          .font(Typography.scaled(14, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink3)
          .fixedSize()
        Spacer(minLength: 8)
        if hosts.count == 1, let host = hosts.first {
          HStack(spacing: 6) {
            HostIcon(host.info, size: 14, relativeTo: .subheadline)
              .foregroundStyle(Palette.ink2)
            Text(verbatim: host.displayName)
              .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
              .truncationMode(.middle)
          }
        } else {
          Text(verbatim: hosts.map(\.displayName).formatted(.list(type: .and)))
            .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
            .truncationMode(.middle)
        }
      }
      .padding(.horizontal, 14)
      .frame(minHeight: 44)

      Rectangle()
        .fill(Palette.line)
        .frame(height: 0.5)
        .padding(.leading, 14)

      HStack(spacing: 10) {
        Text("Requesting device")
          .font(Typography.scaled(14, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink3)
          .fixedSize()
        TextField(String(localized: "Device name"), text: $name)
          .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink)
          .multilineTextAlignment(.trailing)
          .textInputAutocapitalization(.words)
          .autocorrectionDisabled()
          .submitLabel(.done)
          .focused($editingName)
          .disabled(submitting)
        if isNameTooLong {
          Text(verbatim: "\(nameScalarCount)/\(maxDeviceName)")
            .font(Typography.scaled(12, .medium, relativeTo: .caption))
            .monospacedDigit()
            .foregroundStyle(Palette.danger)
            .fixedSize()
        }
      }
      .padding(.horizontal, 14)
      .frame(minHeight: 44)
    }
    .background(Palette.subtle, in: shape)
    .overlay(shape.strokeBorder(Palette.lineSubtle, lineWidth: 0.5))
  }

  private var footer: some View {
    VStack(spacing: 10) {
      HStack(spacing: 10) {
        Button {
          submit(add: false)
        } label: {
          HStack(spacing: 6) {
            if submitting && !submittingAdd {
              DotMatrix(phase: .chase, size: 14, tint: Palette.denyInk)
            } else {
              Image(icon: .close).font(Typography.icon(16))
            }
            Text("Decline")
              .minimumScaleFactor(0.85)
          }
        }
        .buttonStyle(KettuButtonStyle(kind: .deny, size: .large, fill: true))
        .frame(minWidth: 108)
        .disabled(submitting)

        Button {
          submit(add: true)
        } label: {
          HStack(spacing: 6) {
            if submitting && submittingAdd {
              DotMatrix(phase: .chase, size: 14, tint: Palette.allowInk)
            } else {
              Image(icon: biometricIcon).font(Typography.icon(17))
            }
            Text("Allow")
              .minimumScaleFactor(0.85)
          }
        }
        .buttonStyle(KettuButtonStyle(kind: .allow, size: .large, fill: true))
        .disabled(!canAllow)
      }

      Button {
        app.pairingRequests.dismiss(card)
      } label: {
        Text("Later")
      }
      .buttonStyle(.quiet(.regular, fill: true))
      .disabled(submitting)

      HStack(spacing: 5) {
        RequestCountdown(endsAt: card.endsAt, verbose: true)
        Text(verbatim: "·")
        Text(biometricFootnote)
      }
      .font(Typography.scaled(12.5, relativeTo: .caption))
      .foregroundStyle(Palette.ink3)
      .lineLimit(1)
      .minimumScaleFactor(0.85)
    }
    .padding(.horizontal, 16)
    .padding(.top, 12)
    .padding(.bottom, 16)
    .background(Palette.card)
  }

  private var biometricIcon: ImageResource {
    switch biometry {
    case .faceID: .face
    case .touchID: .fingerprint
    default: .lock
    }
  }

  private var biometricFootnote: LocalizedStringKey {
    switch biometry {
    case .faceID: "Requires Face ID or passcode"
    case .touchID: "Requires Touch ID or passcode"
    default: "Requires device passcode"
    }
  }

  private func submit(add: Bool) {
    guard !submitting else { return }
    let cardId = card.id
    editingName = false
    error = nil
    submitting = true
    submittingAdd = add
    Task {
      defer {
        submitting = false
        submittingAdd = false
      }
      if let failure = await app.pairingRequests.answer(card, add: add, name: name), card.id == cardId {
        error = failure
      }
    }
  }

  @ViewBuilder private var mark: some View {
    if hosts.count > 1 {
      HStack(spacing: -10) {
        ForEach(hosts.prefix(4)) { host in
          MarkTile(size: .regular) { HostIcon(host.info, size: 20).foregroundStyle(Palette.ink2) }
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Palette.card, lineWidth: 2))
        }
      }
    } else if let host = hosts.first {
      MarkTile(size: .large) { HostIcon(host.info, size: 26).foregroundStyle(Palette.ink2) }
    }
  }

  private var title: Text {
    let device = card.device.name
    if hosts.count == 1, let host = hosts.first {
      return Text("Allow \(device) to connect to \(host.displayName)?")
    }
    let names = hosts.map(\.displayName).formatted(.list(type: .and))
    return Text("Allow \(device) to connect to \(names)?")
  }

  /// "iPhone 17 · iOS 26.1 · asked 9:14".
  private var about: String {
    let device = card.device
    let asked = Date(timeIntervalSince1970: card.startedAt / 1000).formatted(date: .omitted, time: .shortened)
    let platform = DevicePlatform.name(device.platform)
    let parts = [device.model.isEmpty ? nil : device.model, platform.isEmpty ? nil : platform]
    return (parts.compactMap { $0 } + [String(localized: "asked \(asked)")]).joined(separator: " · ")
  }
}

/// The six digits in two groups of three on a gray block, gray while they cannot be confirmed yet;
/// dashes until they are there.
struct PairCodeDigits: View {
  let code: String?
  var dim = false
  var size: CGFloat = 44

  var body: some View {
    let digits = code ?? "------"
    HStack(spacing: size * 0.36) {
      Text(verbatim: String(digits.prefix(3)))
      Text(verbatim: String(digits.suffix(3)))
    }
    .font(Typography.mono(size, relativeTo: .largeTitle).weight(.semibold))
    .kerning(size * 0.04)
    .foregroundStyle(dim || code == nil ? Palette.faint : Palette.ink)
    .contentTransition(.numericText())
    .frame(maxWidth: .infinity)
    .padding(.vertical, size * 0.45)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: digits.map(String.init).joined(separator: " ")))
  }
}

/// How long a request has left, as "1:42" or "Expires in 1:42".
struct RequestCountdown: View {
  /// This iPhone's milliseconds since 1970.
  let endsAt: Double
  var verbose = false

  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { context in
      let left = max(0, endsAt / 1000 - context.date.timeIntervalSince1970)
      let formatted = Duration.seconds(left).formatted(.time(pattern: .minuteSecond))
      Group {
        if verbose {
          Text("Expires in \(formatted)")
        } else {
          Text(verbatim: formatted)
        }
      }
      .monospacedDigit()
      .accessibilityLabel(Text("Expires in \(formatted)"))
    }
  }
}

extension View {
  /// The sheet of the request in front, over every page, while any waits.
  func pairingRequestSheet(_ requests: PairingRequests) -> some View {
    sheet(
      item: Binding(
        get: { requests.front },
        set: { next in
          if next == nil, let front = requests.front { requests.dismiss(front) }
        })
    ) { card in
      PairingRequestSheet(card: card)
        .presentationDetents([.fraction(0.88), .large])
        .kettuSheet()
    }
  }
}
