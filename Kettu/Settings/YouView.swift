import AuthenticationServices
import KettuKit
import SwiftUI
import UserNotifications

/// The pages under You, each a route so You, Search and a gallery reach them the same way.
enum YouPage: Hashable {
  case account, name, notifications, notificationSounds, lock, input, appearance, appIcon, storage, connection, help,
    whatsNew, about, acknowledgements

  @MainActor @ViewBuilder var view: some View {
    switch self {
    case .account: AccountView()
    case .name: DeviceNameSettingView()
    case .notifications: YouNotificationsView()
    case .notificationSounds: NotificationSoundsView()
    case .lock: LockView()
    case .input: InputSettingsView()
    case .appearance: AppearanceView()
    case .appIcon: AppIconView()
    case .storage: StorageView()
    case .connection: ConnectionView()
    case .help: HelpView()
    case .whatsNew: WhatsNewView()
    case .about: AboutView()
    case .acknowledgements: AcknowledgementsView()
    }
  }
}

/// You, from the account's picture: the account and what is this device's own, each a tap away. What
/// is a computer's sits on that computer's page.
struct YouView: View {
  /// Opens a page beside this one in a split layout instead of over it.
  var onOpenRoute: ((AppRoute) -> Void)? = nil
  @Environment(AppModel.self) private var app
  @Environment(\.webAuthenticationSession) private var webAuthenticationSession
  @AppStorage(AppLock.unlockKey) private var faceID = false
  @State private var failure: SignInFailure?
  /// What this device keeps that its computers hold too, once measured.
  @State private var stored: Int64?
  @State private var themes = ThemeStore.shared

  var body: some View {
    let account = app.account.account
    Form {
      if let account { signedIn(account) } else { signedOut }
      if app.star.shown(app) {
        Section {
          StarCard().formBareRow().transition(.opacity)
        } footer: {
          FormFootnoteMark { app.star.cardViaText(app) }
        }
      }
      device
      Section {
        row(.you(.help), Text("Help and feedback"), .help)
        row(.phoneReport(crash: false), Text("Report a problem"), .bug)
        row(.you(.whatsNew), Text("What's new"), .sparkles)
        row(.you(.about), Text("About Tutti"), .info)
      } header: {
        Text("Help")
      }
    }
    .formPage(Text(verbatim: ""))
    .shrinkingHead(
      account.map { Text(verbatim: $0.profile.displayName) } ?? Text("Tutti without an account"), look: .you
    ) {
      if let account {
        AccountAvatar(name: account.profile.displayName, url: account.profile.avatarURL, size: 76)
      } else {
        Image(.appIconPreviewKettu).resizable().frame(width: 76, height: 76)
          .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
      }
    }
    .animation(.easeInOut(duration: 0.3), value: app.star.shown(app))
    .task(id: app.hosts.filter(\.state.isConnected).map(\.id)) { await app.star.refresh(app) }
    .task { await app.account.refresh() }
    .task { await NotificationsModel.shared.refreshAuthorization() }
    .task { stored = await StoredPart.total(app) }
    .signInFailureAlert($failure, devicesURL: app.account.devicesURL)
  }

  @ViewBuilder private func signedIn(_ account: SignedInAccount) -> some View {
    Section {
      Button {
        open(.you(.account))
      } label: {
        head(
          Text(verbatim: account.profile.displayName),
          account.profile.name == nil ? nil : Text(verbatim: account.profile.email))
      }
      .buttonStyle(.plain)
      .formBareRow()
    }
    Section {
      row(.you(.account), Text("Account"), .user, devices(account))
    }
  }

  /// The picture and the name lie over the page, which shrinks them into the bar.
  private func head(_ name: Text, _ line: Text?) -> some View {
    VStack(spacing: 2) {
      ShrinkingHeadRoom(name: name, look: .you)
      line?
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink3)
        .multilineTextAlignment(.center)
    }
    .frame(maxWidth: .infinity)
    .padding(.horizontal, 24)
    .padding(.bottom, 6)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }

  @ViewBuilder private var signedOut: some View {
    Section {
      head(Text("Tutti without an account"), Text("Works with the computers you pair")).formBareRow()
    }
    Section {
      SetRow(Text("Find your computers by themselves"), lead: .icon(.link)) {}
      SetRow(Text("Reach them from anywhere"), lead: .icon(.cloud)) {}
      SetRow(Text("Notifications when the app is closed"), lead: .icon(.bell)) {}
    }
    Section {
      Button(action: signIn) {
        if app.account.isSigningIn { ProgressView().controlSize(.small) } else { Text("Sign in or create one") }
      }
      .buttonStyle(.primary(.large, fill: true))
      .disabled(app.account.isSigningIn)
      .formBareRow()
    }
  }

  private var device: some View {
    Section {
      row(
        .you(.notifications), Text("Notifications"), .bell,
        NotificationsModel.shared.authorization.isAllowed ? Text("On") : Text("Off"))
      row(.you(.appearance), Text("Appearance"), .appearance, Text(verbatim: themes.activeThemeName))
      row(.you(.input), Text("Conversation and input"), .chat)
      row(.language, Text("Language"), .language, app.language.shownName)
      row(.you(.lock), Text("App lock"), AppLock.biometryIcon, faceID ? Text(AppLock.biometryTitle) : Text("Off"))
      row(
        .you(.storage), Text("Storage"), .database, stored.map { Text(verbatim: StoredPart.bytes($0)) })
      row(.you(.connection), Text("Relay"), .relay, relay)
      row(
        .you(.name), Text("Name"), UIDevice.current.userInterfaceIdiom == .pad ? .tablet : .phone,
        Text(verbatim: app.deviceName))
    } header: {
      Text("This \(UIDevice.current.model)")
    }
  }

  /// "3 of 5 devices".
  private func devices(_ account: SignedInAccount) -> Text? {
    PlanLimits(account: account).map { Text($0.devicesLine) }
  }

  /// Which relay this device uses now.
  private var relay: Text {
    let main = app.account.services.relay
    func name(_ origin: String) -> String {
      let known = RelayRegionStatus.reachFallback(for: origin, in: app.hosts)
      return app.account.regionStatus.name(
        origin, main: main, fallbackRegion: known.region, fallbackNames: known.names)
    }
    switch RelayUse(app: app).summary {
    case .signedOut: return Text("Needs an account")
    case .off: return Text("Off")
    case .kettu(let origins), .both(let origins, _):
      return origins.first.map { Text(verbatim: name($0)) } ?? Text("Connected")
    case .own(let origins): return origins.first.map { Text(verbatim: OwnRelay.name($0)) } ?? Text("Connected")
    case .unreachable: return Text("Can't reach")
    case .standby: return Text("Not in use")
    }
  }

  // MARK: Rows

  private func open(_ route: AppRoute) {
    if let onOpenRoute {
      onOpenRoute(route)
    } else {
      app.open(route)
    }
  }

  /// Beside its page a row is a plain button, marked while its page shows, since nothing is pushed
  /// over it.
  @ViewBuilder private func row(_ route: AppRoute, _ title: Text, _ icon: ImageResource, _ value: Text? = nil)
    -> some View
  {
    let content = SetRow(title, lead: .icon(icon), value: value)
    if onOpenRoute != nil {
      let on = app.selection == nil && app.paths[.home]?.first == route
      Button {
        open(route)
      } label: {
        content
      }
      .formRowFill(on ? Palette.controlTint : .clear)
      .accessibilityAddTraits(on ? .isSelected : [])
    } else {
      SetLink(route) { content }
    }
  }

  private func signIn() {
    Task {
      if case .signedOut(_, let failed?) = await app.account.signIn(using: webAuthenticationSession) {
        failure = failed
      }
    }
  }
}

/// A picture, a name and a line under it, centered at a page's top (`.meh`).
struct YouHead<Picture: View>: View {
  let name: Text
  var line: Text?
  @ViewBuilder var picture: Picture

  var body: some View {
    VStack(spacing: 0) {
      picture
      name
        .font(Typography.scaled(22, .bold, relativeTo: .title2))
        .tracking(-0.45)
        .foregroundStyle(Palette.ink)
        .multilineTextAlignment(.center)
        .padding(.top, 12)
      if let line {
        line
          .font(Typography.scaled(15, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink3)
          .multilineTextAlignment(.center)
          .padding(.top, 2)
      }
    }
    .frame(maxWidth: .infinity)
    .padding(.horizontal, 24)
    .padding(.bottom, 6)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }
}

extension UNAuthorizationStatus {
  /// Whether iOS lets Kettu show notifications.
  var isAllowed: Bool {
    switch self {
    case .authorized, .provisional, .ephemeral: true
    default: false
    }
  }
}

/// The account's two limits, devices and cloud storage, as the account service sends them. The app
/// shows them without naming the plan they come from.
struct PlanLimits {
  let plan: AccountPlan
  let usage: AccountUsage

  init?(account: SignedInAccount) {
    guard let plan = account.plan, let usage = account.usage else { return nil }
    self.plan = plan
    self.usage = usage
  }

  var storageFraction: Double { Double(usage.storageBytes) / Double(max(plan.storageBytes, 1)) }
  var devicesFraction: Double {
    guard let maxDevices = plan.maxDevices else { return usage.devices > 0 ? 0.12 : 0 }
    return Double(usage.devices) / Double(max(maxDevices, 1))
  }

  /// "3 of 5 devices", or "3 of ∞ devices" when unlimited.
  var devicesLine: LocalizedStringKey {
    if let maxDevices = plan.maxDevices {
      return "\(usage.devices) of \(maxDevices) devices"
    }
    return "\(usage.devices) of ∞ devices"
  }
  /// "3 of 5", "3 / 5" in Chinese; "3 of ∞" / "3 / ∞" when unlimited.
  var devicesCount: LocalizedStringKey {
    "\(String(usage.devices)) of \(plan.maxDevices.map(String.init) ?? "∞")"
  }

  /// "0.2 of 1 GB": what is used in the plan's own unit, as the limit bars say it.
  var storageInPlanUnit: String {
    let limit = plan.storageBytes
    let (unit, scale): (String, Double) =
      limit >= 1 << 40 ? ("TB", Double(1 << 40)) : limit >= 1 << 30 ? ("GB", Double(1 << 30)) : ("MB", Double(1 << 20))
    func figure(_ bytes: Int64) -> String {
      (Double(bytes) / scale).formatted(.number.precision(.fractionLength(0...1)))
    }
    return String(localized: "\(figure(usage.storageBytes)) of \(figure(limit)) \(unit)")
  }

  /// "1.2 of 10 GB", the unit said once when both share it.
  var storageLine: String { Self.storageLine(used: usage.storageBytes, limit: plan.storageBytes) }

  static func storageLine(used: Int64, limit: Int64) -> String {
    let used = bytes(used)
    let limit = bytes(limit)
    let unit = limit.split(separator: " ").last.map(String.init) ?? ""
    let shown = !unit.isEmpty && used.hasSuffix(" " + unit) ? String(used.dropLast(unit.count + 1)) : used
    return String(localized: "\(shown) of \(limit)")
  }

  /// Bytes as the plan names them, in binary units: 1 GB for 1 GiB.
  static func bytes(_ count: Int64) -> String {
    count.formatted(.byteCount(style: .memory, allowedUnits: [.mb, .gb, .tb], spellsOutZero: false))
  }
}

extension View {
  /// Asks before signing out, which ends reaching hosts through the relay.
  func signOutConfirmation(isPresented: Binding<Bool>, signOut: @escaping () -> Void) -> some View {
    confirmationDialog("Sign out of Tutti?", isPresented: isPresented, titleVisibility: .visible) {
      Button("Sign out", role: .destructive, action: signOut)
    } message: {
      Text("Hosts reached through the relay stay on this \(UIDevice.current.model) and connect again once you sign in.")
    }
  }
}

/// This device's name on its computers, suggested from the account's name. The connected ones that
/// call it by the name before follow the change; a name given on one computer's page stays.
struct DeviceNameSettingView: View {
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var name = ""
  @FocusState private var focused: Bool

  private var cleaned: String? { normalizedDeviceName(name) }

  var body: some View {
    Form {
      Section {
        TextField(app.suggestedDeviceName, text: $name)
          .font(Typography.body)
          .foregroundStyle(Palette.ink)
          .focused($focused)
          .submitLabel(.done)
          .onSubmit(save)
      } footer: {
        FormFootnoteMark {
          let away = app.hosts.filter { !$0.state.isConnected }.map(\.displayName)
          if away.isEmpty {
            Text("Your computers show this name. One you named this device on by itself keeps that name.")
          } else {
            Text(
              "Your connected computers show this name. \(away.formatted(.list(type: .and))) keeps the old one: change it on that computer's page once it is back."
            )
          }
        }
      }
    }
    .formPage(Text("Name"), subtitle: Text("On this \(UIDevice.current.model)"))
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button("Save", action: save).disabled(cleaned == nil || cleaned == app.deviceName)
      }
    }
    .onAppear {
      name = app.deviceName
      focused = true
    }
  }

  private func save() {
    guard let cleaned else { return }
    let before = app.deviceName
    app.chosenDeviceName = cleaned == app.suggestedDeviceName ? nil : cleaned
    for host in app.hosts where host.state.isConnected && host.deviceName == before {
      Task { try? await host.rename(cleaned) }
    }
    dismiss()
  }
}
