import KettuKit
import SwiftUI

extension SignInFailure {
  /// Why the sign-in did not finish, with what to do next.
  var notice: String {
    switch self {
    case .network: String(localized: "Couldn't reach Tutti. Check your connection and try again.")
    case .service: String(localized: "Tutti couldn't finish signing you in. Try again.")
    case .disabled: String(localized: "Contact the Tutti administrator to restore this account.")
    case .deviceLimit:
      String(
        localized:
          "Your plan's devices are all signed in. Sign one out on tutti.sparkon.cn, then sign in again."
      )
    case .local: String(localized: "The sign-in page couldn't open. Try again.")
    }
  }
}

extension View {
  /// Shows why signing in failed, with a link to manage devices when the plan limit is reached.
  func signInFailureAlert(
    _ failure: Binding<SignInFailure?>, devicesURL: URL, onDismiss: (() -> Void)? = nil
  ) -> some View {
    alert(
      "Couldn't sign in",
      isPresented: Binding(
        get: { failure.wrappedValue != nil },
        set: { shown in
          if !shown, failure.wrappedValue != nil {
            failure.wrappedValue = nil
            onDismiss?()
          }
        }),
      presenting: failure.wrappedValue
    ) { shown in
      if shown == .deviceLimit { Link("Manage devices on tutti.sparkon.cn", destination: devicesURL) }
      Button("OK", role: .cancel) {}
    } message: { shown in
      Text(shown.notice)
    }
  }
}

extension SignedOutReason {
  /// Why the app is signed out although nobody signed it out here.
  var notice: String {
    let device = UIDevice.current.model
    return switch self {
    case .accountPage: String(localized: "This \(device) was signed out on the Tutti website.")
    case .admin: String(localized: "The Tutti support team ended the sign-in on this \(device).")
    case .disabled: String(localized: "Contact the Tutti administrator to restore this account.")
    case .reused, .expired, .invalid: String(localized: "Your sign-in ended. Sign in again.")
    }
  }
}

extension RelayProblem {
  /// Why the relay did not reach a host, accounting for dual-relay hosts vs own-only hosts.
  func notice(ownRelay: String?, usesKettu: Bool = false) -> String {
    if !usesKettu, let ownRelay {
      let name = OwnRelay.name(ownRelay)
      return self == .hostOffline
        ? String(localized: "This computer isn't connected to \(name)") : String(localized: "Can't reach \(name)")
    }
    return notice
  }

  /// Why the Kettu relay did not reach a host, with what to do next.
  var notice: String {
    switch self {
    case .hostOffline: String(localized: "This computer isn't signed in to the relay")
    case .unreachable: String(localized: "Can't reach the relay")
    case .wrongAccount: String(localized: "Sign in with the Tutti account this computer uses")
    case .signedOut: String(localized: "Sign in to Tutti to reach this computer anywhere")
    }
  }
}

extension HostReach {
  /// Privacy-safe fallback label for a reach value when no `RelayRegionStatus` is in scope;
  /// uses the explicit `own` flag and never exposes raw official relay hostnames or IP addresses.
  var label: String? {
    switch self {
    case .direct(let address):
      return String(localized: "Direct · \(address.host)")
    case .relay(let origin, _, _, true):
      return String(localized: "Own relay · \(OwnRelay.name(origin))")
    case .relay(_, let region?, let regionNames, false):
      if RelayRegionStatus.isSafeRegionLabel(region) {
        let safeNames = regionNames.filter { RelayRegionStatus.isSafeRegionLabel($0.value) }
        let lang = ShownLanguage.code ?? Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first
        let localized = RelayRegions.localizedName(fallback: region, names: safeNames, language: lang)
        return String(localized: "Official relay · \(localized)")
      }
      return String(localized: "Official relay")
    case .relay(_, nil, _, false):
      return String(localized: "Official relay")
    case .missed:
      return nil
    }
  }
}

extension AccountClient {
  /// Which Kettu app it is: "Tutti for Mac", "Tutti daemon".
  var appName: String {
    switch kind {
    case .desktop:
      switch system {
      case .macOS: String(localized: "Tutti for Mac")
      case .windows: String(localized: "Tutti for Windows")
      default: String(localized: "Tutti for Linux")
      }
    case .daemon: String(localized: "Tutti daemon")
    case .ios: String(localized: "Tutti for iOS")
    case .android: String(localized: "Tutti for Android")
    case .harmonyos: String(localized: "Tutti for HarmonyOS")
    case .web: String(localized: "Tutti on the web")
    case nil: os
    }
  }

  /// The computer's system, from the release it named; nil for a phone or a browser.
  var system: HostSystem? {
    guard isComputer else { return nil }
    return HostSystem(os) ?? .linux
  }

  /// The client as a host's icon draws it.
  var hostInfo: HostInfo {
    HostInfo(id: id, name: name, kind: kind == .daemon ? .server : .desktop, system: system?.name)
  }

  /// When it last used the account: "Active now" within the service's five minutes, else how long ago.
  func activity(now: Date = .now) -> String? {
    guard let lastUsedAt else { return nil }
    if now.timeIntervalSince(lastUsedAt) < 5 * 60 { return String(localized: "Active now") }
    let ago = lastUsedAt.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated))
    return String(localized: "Active \(ago)")
  }
}
