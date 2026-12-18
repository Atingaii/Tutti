import AuthenticationServices
import KettuKit
import SwiftUI

/// Waiting for the computer: displays the deterministic 6-digit verification code derived from
/// the IKpsk1 handshake once connected so the user can compare it with the host before approving.
struct ConfirmOnComputerView: View {
  let model: PairingModel
  let cancel: () -> Void

  private var connecting: Bool {
    if case .connecting = model.step { true } else { false }
  }

  private var verificationCode: String? {
    if case .confirming(let code) = model.step { code } else { nil }
  }

  var body: some View {
    StartPage(floating: true) {
      VStack(spacing: 0) {
        StartCenterHead(
          title: Text("Confirm on your computer"),
          detail: verificationCode != nil
            ? Text(
              "Check that Kettu on your computer shows the same 6-digit code before adding this \(UIDevice.current.model)."
            )
            : Text(
              "Connecting to your computer. A 6-digit verification code will appear once connected."
            )
        ) {
          Bubble(size: 56) {
            Image(icon: .computer).font(Typography.icon(22)).foregroundStyle(Palette.ink)
          }
        }
        PairCodeDigits(code: verificationCode)
          .padding(.horizontal, 24)
          .padding(.top, 24)
        if verificationCode != nil {
          Text("Only tap Add on your computer if the codes match. If they differ, cancel now.")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 28)
            .padding(.top, 12)
        }
        HStack(spacing: 8) {
          ProgressView().controlSize(.small)
          Text(connecting ? "Connecting to your computer…" : "Waiting for your computer")
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .padding(.top, 16)
        VStack(alignment: .leading, spacing: 12) {
          StartFact(
            icon: UIDevice.current.userInterfaceIdiom == .pad ? .tablet : .phone,
            name: Text("This \(UIDevice.current.model)"), value: Text(verbatim: model.app.deviceName))
          if let code = model.code {
            StartFact(icon: .relay, name: Text("Connection"), value: reach(code))
          }
          StartFact(icon: .lock, name: Text("Encryption"), value: Text("End-to-end"))
        }
        .padding(.horizontal, 24)
        .padding(.top, 32)
      }
      .padding(.top, 44)
      .animation(.easeInOut(duration: 0.25), value: verificationCode)
    } actions: {
      Button("Cancel", action: cancel).buttonStyle(.secondary(.large, fill: true))
    }
  }

  /// How the code reaches its computer: its addresses on the local network, the relay, or either.
  private func reach(_ code: PairingCode) -> Text {
    guard let relay = code.relay else { return Text("Local network") }
    let main = model.app.account.services.relay
    let officialOrigins = model.app.account.regionStatus.snapshot.officialOrigins
    if relay.isOwn(main: main, officialOrigins: officialOrigins),
      let own = relay.ownEndpoint(main: main, officialOrigins: officialOrigins)
    {
      let name = OwnRelay.name(own.url)
      return code.addresses.isEmpty ? Text("Own relay · \(name)") : Text("Local network or \(name)")
    }
    let officialLabel: String = {
      if let origin = relay.urls.first(where: { officialOrigins.contains($0) || $0 == main }),
        let region = model.app.account.regionStatus.regionLabel(origin, main: main)
      {
        return String(localized: "Official relay · \(region)")
      }
      return String(localized: "Official relay")
    }()
    if let own = relay.ownEndpoint(main: main, officialOrigins: officialOrigins), code.addresses.isEmpty {
      return Text("\(officialLabel) and \(OwnRelay.name(own.url))")
    }
    return code.addresses.isEmpty ? Text(verbatim: officialLabel) : Text("Local network or \(officialLabel)")
  }
}

/// Why pairing did not finish, in place of the waiting page, and the next step: try the same code
/// again, scan a new one, or sign in for a code that reaches its computer only through the relay.
struct PairingFailureView: View {
  let model: PairingModel
  let error: PairingError
  let close: () -> Void
  @Environment(\.webAuthenticationSession) private var webAuthenticationSession
  @Environment(\.openURL) private var openURL

  private var device: String { UIDevice.current.model }

  var body: some View {
    StartPage(floating: true) {
      VStack(spacing: 0) {
        StartCenterHead(title: title, detail: tag) {
          Bubble(size: 56) {
            Image(icon: icon).font(Typography.icon(26)).foregroundStyle(warn ? Palette.warning : Palette.dangerStrong)
          }
        }
        Group {
          if error == .unreachable {
            VStack(alignment: .leading, spacing: 4) {
              bullet(Text("Not on the local network or VPN"))
              bullet(Text("Remote access is off on the computer"))
              bullet(Text("Local network was denied for Tutti"))
            }
          } else {
            detail.multilineTextAlignment(.center)
          }
        }
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 44)
        .padding(.top, 22)
      }
      .padding(.top, 44)
    } actions: {
      actions
    }
    .overlay(alignment: .topLeading) {
      StartCornerButton(icon: .close, label: "Close", action: close)
        .padding(.leading, 20)
        .padding(.top, 4)
    }
  }

  private func bullet(_ text: Text) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 7) {
      Text(verbatim: "•")
      text
    }
  }

  private var warn: Bool {
    switch error {
    case .unreachable, .dropped, .signedOut, .wrongAccount, .closing(.otherAccount), .deviceLimit: true
    case .codeNotValid, .closing: false
    }
  }

  private var icon: ImageResource {
    switch error {
    case .unreachable, .dropped: .wifiOff
    case .codeNotValid: .clock
    case .closing(.rejected): .close
    case .signedOut, .wrongAccount, .closing(.otherAccount): .user
    case .deviceLimit: .alert
    case .closing: .alert
    }
  }

  private var tag: Text {
    switch error {
    case .unreachable: Text("No connection in 15 s")
    case .codeNotValid: Text("Code expired or used")
    case .closing(.rejected): Text("Not added")
    case .closing(.otherAccount): Text("Another account")
    case .closing: Text("Connection ended")
    case .dropped: Text("Connection dropped")
    case .signedOut: Text("Needs the relay")
    case .wrongAccount: Text("Another account")
    case .deviceLimit: Text("Device limit reached")
    }
  }

  private var title: Text {
    switch error {
    case .unreachable: Text("Couldn't reach the computer")
    case .codeNotValid: Text("This code no longer works")
    case .closing(.rejected): Text("Your computer didn't add this \(device)")
    case .closing(.otherAccount): Text("This computer belongs to another Tutti account")
    case .closing(let reason): Text(reason.notice)
    case .dropped: Text("The connection dropped")
    case .signedOut: Text("Sign in to Tutti first")
    case .wrongAccount: Text("Sign in with your computer's Tutti account")
    case .deviceLimit: Text("Device limit reached")
    }
  }

  private var detail: Text {
    switch error {
    case .unreachable: Text(verbatim: "")
    case .codeNotValid:
      Text("Codes last 5 minutes and work for one device. Show a new one on the computer.")
    case .closing(.rejected):
      Text("Its owner tapped Don't add, or the request timed out after 2 minutes.")
    case .closing(.otherAccount):
      if let email = model.app.account.account?.profile.email {
        Text(
          "Sign in with that account to use it. This \(device) is signed in to \(Text(verbatim: email).fontWeight(.medium)); switching signs it out first."
        )
      } else {
        Text("Sign in with that account to use it.")
      }
    case .closing: Text("Open Add device on your computer for a new code, then scan it.")
    case .dropped: Text("It ended before your computer answered. Try again while Add device is still open.")
    case .signedOut:
      Text(
        "This code reaches your computer only through the Official relay. Sign in with the account your computer uses.")
    case .wrongAccount:
      Text("The relay connects this \(device) only while it is signed in to the same Kettu account as the computer.")
    case .deviceLimit(let devices, let maxDevices):
      if let devices, let maxDevices {
        Text(
          "Your plan allows up to \(maxDevices) signed-in devices (\(devices) used). Sign out an unused device or upgrade your plan to add this host."
        )
      } else {
        Text(
          "Your Tutti account has reached its signed-in device limit. Sign out an unused device or upgrade your plan to add this host."
        )
      }
    }
  }

  @ViewBuilder private var actions: some View {
    switch error {
    case .unreachable:
      Button("Try again", action: model.retry).buttonStyle(.primary(.large, fill: true))
      Button("Open Settings") {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
      }
      .buttonStyle(.secondary(.large, fill: true))
    case .dropped:
      Button("Try again", action: model.retry).buttonStyle(.primary(.large, fill: true))
      Button("Scan again", action: model.scanAgain).buttonStyle(.secondary(.large, fill: true))
    case .signedOut:
      Button("Sign in to Tutti") { model.signIn(using: webAuthenticationSession) }
        .buttonStyle(.primary(.large, fill: true))
        .disabled(model.app.account.isSigningIn)
      Button("Scan again", action: model.scanAgain).buttonStyle(.secondary(.large, fill: true))
    case .closing(.otherAccount):
      Button("Sign in with that account") { model.switchAccount(using: webAuthenticationSession) }
        .buttonStyle(.primary(.large, fill: true))
        .disabled(model.app.account.isSigningIn)
      Button("Scan again", action: model.scanAgain).buttonStyle(.secondary(.large, fill: true))
    case .deviceLimit:
      Button("Manage devices on kettu.sh") {
        openURL(model.app.account.devicesURL)
      }
      .buttonStyle(.primary(.large, fill: true))
      Button("Scan again", action: model.scanAgain).buttonStyle(.secondary(.large, fill: true))
    case .codeNotValid, .closing, .wrongAccount:
      Button("Scan again", action: model.scanAgain).buttonStyle(.primary(.large, fill: true))
    }
  }
}
