import KettuKit
import SwiftUI

/// Pairing with one of the account's computers: both screens show the same six-digit code, this
/// iPhone's user confirms it, and the computer or another paired device adds it. Once added, the
/// computer joins the list and the drawer closes.
struct AccountPairSheet: View {
  let host: AccountHost
  /// The pairing ended without the computer: why, or nil when the user cancelled.
  let ended: (AccountPairingFailure?) -> Void
  @Environment(AppModel.self) private var app
  @Environment(\.putAway) private var putAway
  @State private var pairing: AccountPairing?
  @State private var step = AccountPairing.Step.connecting

  var body: some View {
    VStack(spacing: 0) {
      MarkTile(size: .large) { HostIcon(host.info, size: 26).foregroundStyle(Palette.ink2) }
        .padding(.top, 26)
      Text("Connect to \(host.name)")
        .font(Typography.scaled(19, .semibold, relativeTo: .title3))
        .foregroundStyle(Palette.ink)
        .multilineTextAlignment(.center)
        .padding(.top, 12)
      if let origin = host.ownRelayOrigin {
        Text("\(Text(verbatim: host.info.system ?? host.platform)) · through \(Text(verbatim: OwnRelay.name(origin)))")
          .font(Typography.scaled(14, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink3)
          .padding(.top, 3)
      } else {
        Text("\(Text(verbatim: host.info.system ?? host.platform)) · Official relay")
          .font(Typography.scaled(14, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink3)
          .padding(.top, 3)
      }

      code.padding(.top, 18).padding(.horizontal, 20)

      switch step {
      case .compare(_, matched: true), .added:
        DotMatrix(phase: .think, size: 16, tint: Palette.ink3).padding(.top, 18)
        Text("Codes match.\nAdd this \(UIDevice.current.model) on \(host.name) or on another of your devices.")
          .font(Typography.scaled(16, .medium, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
          .multilineTextAlignment(.center)
          .padding(.horizontal, 24)
          .padding(.top, 10)
        Text("This \(UIDevice.current.model) connects as soon as it is added there.")
          .font(Typography.scaled(14, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink3)
          .multilineTextAlignment(.center)
          .padding(.horizontal, 24)
          .padding(.top, 4)
        if host.info.kind == .server {
          Text(
            "Headless server? Approve on a paired Tutti desktop or phone, or run kettu requests and kettu requests add in its terminal."
          )
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .multilineTextAlignment(.center)
          .padding(.horizontal, 24)
          .padding(.top, 8)
        }
        Spacer(minLength: 16)
        Button("Cancel", action: cancel)
          .buttonStyle(.secondary(.large, fill: true))
          .padding(.horizontal, 16)
          .padding(.bottom, 16)
      default:
        if case .compare = step {
          Text("Check that \(host.name), or another of your devices, shows the same code.")
            .font(Typography.scaled(16, .medium, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
            .padding(.top, 18)
          Text("If it differs, cancel: another computer may be answering.")
            .font(Typography.scaled(14, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink3)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
            .padding(.top, 4)
          if host.info.kind == .server {
            Text(
              "Headless server? Approve on a paired Tutti desktop or phone, or run kettu requests and kettu requests add in its terminal."
            )
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
            .padding(.top, 8)
          }
        } else {
          Text("A code shows here and on \(host.name) in a moment.")
            .font(Typography.scaled(14, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink3)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
            .padding(.top, 18)
        }
        Spacer(minLength: 16)
        HStack(spacing: 10) {
          Button("Cancel", action: cancel)
            .buttonStyle(.secondary(.large, fill: true))
            .frame(minWidth: 100)
          Button {
            Task { await pairing?.match(true) }
          } label: {
            Label("Codes match", image: .check)
              .minimumScaleFactor(0.85)
          }
          .buttonStyle(.primary(.large, fill: true))
          .disabled(!comparing)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
      }
    }
    .frame(maxWidth: .infinity)
    .kettuProtectedSurface()
    .drawerHeight(.fit, fill: Palette.card)
    .animation(.easeInOut(duration: 0.25), value: step)
    .task { await run() }
    .onDisappear { Task { await pairing?.cancel() } }
  }

  private var comparing: Bool {
    if case .compare(_, false) = step { true } else { false }
  }

  /// The code in two groups of three, gray once confirmed; dashes until it is there.
  private var code: some View {
    let digits: String =
      switch step {
      case .compare(let code, _): code
      default: "------"
      }
    let matched = if case .compare(_, true) = step { true } else { false }
    return HStack(spacing: 16) {
      Text(verbatim: String(digits.prefix(3)))
      Text(verbatim: String(digits.suffix(3)))
    }
    .font(Typography.mono(44, relativeTo: .largeTitle).weight(.semibold))
    .kerning(1.8)
    .foregroundStyle(matched || !comparing ? Palette.faint : Palette.ink)
    .contentTransition(.numericText())
    .frame(maxWidth: .infinity)
    .padding(.vertical, 20)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: digits.map(String.init).joined(separator: " ")))
  }

  private func run() async {
    let pairing = app.accountPairing(host)
    self.pairing = pairing
    for await next in pairing.steps() {
      step = next
      switch next {
      case .added(let known):
        app.added(known)
        putAway()
        return
      case .failed(let failure):
        putAway()
        ended(failure)
        return
      default: break
      }
    }
  }

  private func cancel() {
    Task { await pairing?.cancel() }
    putAway()
    ended(nil)
  }
}

extension AccountHost {
  /// As a computer's mark draws it: its system by the platform the relay names.
  var info: HostInfo {
    let named = DevicePlatform.name(platform)
    let system = named.isEmpty ? nil : named
    let kind: HostInfo.Kind = DevicePlatform.family(platform) == .linux ? .server : .desktop
    return HostInfo(id: relayId, name: name, kind: kind, system: system)
  }
}

/// Why pairing with one of the account's computers did not add this device, as the desktop says it.
struct AccountPairingAlert {
  let name: String
  let failure: AccountPairingFailure
  /// 若来源于自建中继，则携带该自建中继源地址以区分弹窗错误文案。
  var ownRelayOrigin: String? = nil

  var title: Text {
    let model = UIDevice.current.model
    return switch failure {
    case .rejected: Text("\(name) did not add this \(model).")
    case .void: Text("\(name) did not add this \(model).")
    case .otherAccount: Text("\(name) belongs to another Tutti account")
    default: Text("Couldn't pair with \(name)")
    }
  }

  var message: Text {
    let model = UIDevice.current.model
    return switch failure {
    case .rejected: Text("Its owner chose Don't add.")
    case .void: Text("The request ended before \(name) added this \(model): it expired or was closed there.")
    case .signedOut: Text("Sign in to your Tutti account to pair with \(name).")
    case .busy, .coolingDown: Text("\(name) is answering another request. Try again in a moment.")
    case .updateClient: Text("Update Tutti on this \(model) to pair with \(name).")
    case .updateHost: Text("Update Tutti on \(name) to pair with this \(model).")
    case .notSaved: Text("This \(model) couldn't save the pairing.")
    case .otherAccount: Text("Sign in with that account to use it.")
    case .wrongAccount, .hostOffline, .unreachable:
      if let origin = ownRelayOrigin {
        Text(
          "Couldn't reach \(name) through \(OwnRelay.name(origin)). Check that it is on and connected to your relay, then try again."
        )
      } else {
        Text("Couldn't reach \(name) through the Official relay. Check that it is on and signed in, then try again.")
      }
    }
  }
}

extension View {
  /// The alert after a pairing within the account did not add this device, with Try again.
  func accountPairingAlert(_ shown: Binding<AccountPairingAlert?>, retry: @escaping (AccountPairingAlert) -> Void)
    -> some View
  {
    alert(
      shown.wrappedValue?.title ?? Text(verbatim: ""),
      isPresented: Binding(get: { shown.wrappedValue != nil }, set: { if !$0 { shown.wrappedValue = nil } }),
      presenting: shown.wrappedValue
    ) { alert in
      Button("Try again") { retry(alert) }
      Button("OK", role: .cancel) {}
    } message: { alert in
      alert.message
    }
  }
}
