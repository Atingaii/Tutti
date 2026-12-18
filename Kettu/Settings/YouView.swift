import AuthenticationServices
import KettuKit
import SwiftUI
import UserNotifications

/// The pages under You, each a route so You, Search and a gallery reach them the same way.
enum YouPage: Hashable {
  case account, name, notifications, lock, input, appearance, appIcon, storage, connection, help, whatsNew, about,
    acknowledgements

  @MainActor @ViewBuilder var view: some View {
    switch self {
    case .account: AccountView()
    case .name: DeviceNameSettingView()
    case .notifications: YouNotificationsView()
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

/// You, from the account's picture: the account, the computers and what is on them, this iPhone's
/// own settings, the connection and About, each a tap away.
struct YouView: View {
  /// Optional route handler used by the iPad sidebar to open pages directly in the detail column
  /// instead of pushing onto a local navigation stack.
  var onOpenRoute: ((AppRoute) -> Void)? = nil
  @Environment(AppModel.self) private var app
  @Environment(\.webAuthenticationSession) private var webAuthenticationSession
  @AppStorage(AppLock.unlockKey) private var faceID = false
  @AppStorage(RunningSendMode.storageKey) private var runningSendMode = RunningSendMode.queue
  @AppStorage("appearance") private var appearance = Appearance.system
  @AppStorage(PlanLimitDisplayMode.storageKey) private var planLimitDisplayMode = PlanLimitDisplayMode.used
  @State private var icon = AppIconChoice.current
  @State private var failure: SignInFailure?
  @State private var confirmingSignOut = false
  /// The routines turned on across the connected computers, once they answered.
  @State private var routinesOn: Int?
  /// Marketplace plugin updates waiting across the connected computers.
  @State private var marketplaceUpdates: Int = 0
  /// What this iPhone keeps that its computers hold too, once measured.
  @State private var stored: Int64?
  @State private var themes = ThemeStore.shared

  /// Which hosts are online, so what they hold is read again as one connects.
  private var online: [String] { app.hosts.filter { $0.state.isConnected }.map(\.id) }

  var body: some View {
    let account = app.account.account
    let device = UIDevice.current.model
    Form {
      Section {
        if let account {
          routeRow(.you(.account), chevron: false) {
            YouAccountCard(account: account)
          }
          .formRowInsets(EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14))
        } else {
          Button(action: signIn) {
            SignInCard()
          }
          .disabled(app.account.isSigningIn)
          .formRowInsets(EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14))
        }
        if app.star.shown(app) {
          StarCard().padding(.top, 14).formBareRow().transition(.opacity)
        }
      } footer: {
        if app.star.shown(app) {
          FormFootnoteMark { app.star.cardViaText(app) }
        }
      }

      Section("Computers") {
        ForEach(app.hosts) { computer($0) }
        routeRow(.addComputer) {
          Label("Add a computer…", image: .plus)
        }
      }

      Section("On your computers") {
        routeRow(.bots(hostId: nil)) {
          LabeledContent {
            let needs = botsNeedsAttention
            if needs > 0 {
              HStack(spacing: 6) {
                Pill(Text("\(needs) needs you"), tone: .fox)
                Text(app.totalBotCount, format: .number).monospacedDigit()
              }
            } else if app.totalBotCount > 0 {
              CountBadge(count: app.totalBotCount, blue: true)
            }
          } label: {
            Label("Bots", image: .bot)
          }
        }
        if let host = marketHost {
          routeRow(.marketplace(hostId: host.id, tab: .all)) {
            LabeledContent {
              if marketplaceUpdates > 0 {
                Pill(Text("^[\(marketplaceUpdates) update](inflect: true)"), tone: .blue)
              }
            } label: {
              Label("Marketplace", image: .marketplace)
            }
          }
          routeRow(.routines(hostId: nil)) {
            LabeledContent {
              if let routinesOn { Text("\(routinesOn) on") }
            } label: {
              Label("Routines", image: .routines)
            }
          }
          routeRow(.usage(hostId: nil)) {
            LabeledContent {
              TimelineView(.periodic(from: .now, by: 60)) { context in
                if let fullest = YouUsage.fullest(
                  app, now: context.date.timeIntervalSince1970 * 1000, mode: planLimitDisplayMode)
                {
                  HStack(spacing: 5) {
                    LimitRing(
                      window: fullest.window, size: 15, showRemaining: planLimitDisplayMode.showsRemaining)
                    Text(verbatim: fullest.line)
                  }
                }
              }
            } label: {
              Label("Usage", image: .usage)
            }
          }
        }
      }

      Section {
        routeRow(.you(.name)) {
          LabeledContent {
            Text(verbatim: app.deviceName)
          } label: {
            Label("Name", image: UIDevice.current.userInterfaceIdiom == .pad ? .tablet : .phone)
          }
        }
        routeRow(.you(.notifications)) {
          LabeledContent {
            NotificationsModel.shared.authorization.isAllowed ? Text("On") : Text("Off")
          } label: {
            Label("Notifications", image: .bell)
          }
        }
        routeRow(.you(.lock)) {
          LabeledContent {
            faceID ? Text("On") : Text("Off")
          } label: {
            Label(AppLock.biometryTitle, image: AppLock.biometryIcon)
          }
        }
        routeRow(.you(.input)) {
          LabeledContent {
            Text(runningSendMode.name)
          } label: {
            Label("Input", image: .keyboard)
          }
        }
        routeRow(.you(.appearance)) {
          LabeledContent {
            let modeLabel =
              themes.pinnedMode.map {
                $0 == .dark ? String(localized: "Dark") : String(localized: "Light")
              } ?? appearance.name
            Text(verbatim: "\(themes.activeThemeName), \(modeLabel)")
          } label: {
            Label("Appearance", image: .appearance)
          }
        }
        routeRow(.language) {
          LabeledContent {
            app.language.shownName
          } label: {
            Label("Language", image: .language)
          }
        }
        routeRow(.you(.appIcon)) {
          LabeledContent {
            AppIconValue(choice: icon)
          } label: {
            Label("App icon", image: .apps)
          }
        }
        routeRow(.you(.storage)) {
          LabeledContent {
            if let stored { Text(verbatim: StoredPart.bytes(stored)) }
          } label: {
            Label("Storage", image: .database)
          }
        }
      } header: {
        Text("This \(device)")
      }

      let relayUse = RelayUse(app: app)
      Section {
        routeRow(.you(.connection)) {
          LabeledContent {
            relayValue(for: relayUse)
              .lineLimit(1)
          } label: {
            Label("Relay", image: .relay)
          }
        }
      } header: {
        Text("Connection")
      } footer: {
        if account == nil {
          FormFootnoteMark {
            if relayUse.hasOwnRelay {
              Text(
                "Without an account this \(device) uses your computers' own relays or your own network, and gets no notifications."
              )
            } else {
              Text(
                "Without an account this \(device) reaches your computers on your own network or VPN only, and gets no notifications."
              )
            }
          }
        }
      }

      Section("About") {
        routeRow(.you(.help)) {
          Label("Help", image: .help)
        }
        routeRow(.you(.whatsNew)) {
          Label("What's new", image: .sparkles)
        }
        routeRow(.phoneReport(crash: false)) {
          Label("Report a problem", image: .bug)
        }
        routeRow(.you(.about)) {
          LabeledContent {
            Text(verbatim: AboutView.version)
          } label: {
            Label("About Tutti", image: .info)
          }
        }
      }

      if account != nil {
        Section {
          DestructiveRow(title: Text("Sign out")) { confirmingSignOut = true }
            .fontWeight(.medium)
            .signOutConfirmation(isPresented: $confirmingSignOut) { Task { await app.account.signOut() } }
        }
      }
    }
    .formPage(Text("You"))
    .animation(.easeInOut(duration: 0.3), value: app.star.shown(app))
    .task { await app.account.refresh() }
    .task { await NotificationsModel.shared.refreshAuthorization() }
    .task(id: online) { await app.star.refresh(app) }
    .task(id: online) { await countRoutines() }
    .task(id: online) { await countMarketplaceUpdates() }
    .task(id: online) { await themes.refresh(from: themes.targetHost(in: app)) }
    .task { stored = await StoredPart.total(app) }
    .onAppear { icon = AppIconChoice.current }
    .alert(
      "Couldn't sign in", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } }),
      presenting: failure
    ) { failure in
      if failure == .deviceLimit { Link("Manage devices on tutti.sparkon.cn", destination: app.account.devicesURL) }
      Button("OK", role: .cancel) {}
    } message: { failure in
      Text(failure.notice)
    }
  }

  /// The computer the Marketplace opens on: the one chosen on Home's top bar, else the first
  /// online, else the first; nil without any.
  private var marketHost: HostModel? {
    app.hostFilter.flatMap { app.host($0) } ?? app.hosts.first(where: \.state.isConnected) ?? app.hosts.first
  }

  /// Uses a direct button when hosted in the iPad sidebar so selecting a route opens it in the
  /// detail column without pushing and popping a proxy destination inside the sidebar stack.
  @ViewBuilder
  private func routeRow<Content: View>(
    _ route: AppRoute, chevron: Bool = true, @ViewBuilder label: () -> Content
  ) -> some View {
    if let onOpenRoute {
      Button {
        onOpenRoute(route)
      } label: {
        if chevron {
          ChevronRow { label() }
        } else {
          label().contentShape(Rectangle())
        }
      }
      .foregroundStyle(Palette.ink)
    } else if chevron {
      NavigationLink(value: route, label: label)
    } else {
      NavigationLink(value: route, label: label)
        .navigationLinkIndicatorVisibility(.hidden)
    }
  }

  /// One computer: its system's logo and name, then how it is reached with its mark (never truncated).
  private func computer(_ host: HostModel) -> some View {
    routeRow(.host(host.id)) {
      HStack(spacing: 12) {
        Label {
          Text(verbatim: host.displayName)
            .lineLimit(1)
            .truncationMode(.middle)
        } icon: {
          HostIcon(host.info, size: 19, relativeTo: .callout)
        }
        Spacer(minLength: 8)
        HStack(spacing: 6) {
          ConnectionMark(signal: host.signal, size: 8)
          Text(verbatim: connection(host))
        }
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink2)
        .lineLimit(1)
        .layoutPriority(1)
      }
    }
  }

  /// How a computer is reached, with localized official relay region names and no offline timestamp.
  private func connection(_ host: HostModel) -> String {
    let main = app.account.services.relay
    switch (host.signal, host.reach) {
    case (.offline, _): return String(localized: "Offline")
    case (.online, .direct?): return String(localized: "Local network")
    case (.online, .relay(let origin, _, _, true)?):
      return String(localized: "Own relay · \(OwnRelay.name(origin))")
    case (.online, .relay(let origin, let region, let regionNames, false)?):
      if let label = app.account.regionStatus.regionLabel(
        origin, main: main, fallbackRegion: region, fallbackNames: regionNames)
      {
        return String(localized: "Official relay · \(label)")
      }
      return String(localized: "Official relay")
    default: return host.homeConnection
    }
  }

  /// Displays current relay usage summary: official region + latency, own relay host, mixed, or inactive states.
  private func relayValue(for use: RelayUse) -> Text {
    let main = app.account.services.relay
    switch use.summary {
    case .signedOut: return Text("Needs an account")
    case .off: return Text("Off")
    case .kettu(let origins):
      guard let origin = origins.first else { return Text("Connected") }
      let fallback = RelayRegionStatus.reachFallback(for: origin, in: app.hosts)
      let name = app.account.regionStatus.name(
        origin, main: main, fallbackRegion: fallback.region, fallbackNames: fallback.names)
      if let time = app.account.regionStatus.roundTrip(origin) { return Text(verbatim: "\(name) · \(time)") }
      return Text(verbatim: name)
    case .own(let origins):
      guard let origin = origins.first else { return Text("Connected") }
      let name = OwnRelay.name(origin)
      if origins.count > 1 { return Text(verbatim: "\(name) +\(origins.count - 1)") }
      return Text(verbatim: name)
    case .both(let kettu, let own):
      guard let origin = kettu.first else { return Text("Connected") }
      let fallback = RelayRegionStatus.reachFallback(for: origin, in: app.hosts)
      let name = app.account.regionStatus.name(
        origin, main: main, fallbackRegion: fallback.region, fallbackNames: fallback.names)
      if let ownOrigin = own.first {
        return Text(verbatim: "\(name) + \(OwnRelay.name(ownOrigin))")
      }
      return Text("\(name) · own relay")
    case .unreachable: return Text("Can't reach")
    case .standby: return Text("Not in use")
    }
  }

  private var botsNeedsAttention: Int {
    app.hosts.reduce(0) { $0 + $1.bots.count { $0.unread } }
  }

  private func countRoutines() async {
    var count: Int?
    for host in app.hosts where host.state.isConnected {
      guard let routines = try? await host.client.routines().routines else { continue }
      count = (count ?? 0) + routines.count { $0.state == .on }
    }
    routinesOn = count
  }

  private func countMarketplaceUpdates() async {
    var updates = 0
    for host in app.hosts where host.state.isConnected {
      if let plugins = try? await host.client.plugins() {
        updates += plugins.count { $0.held != nil }
      }
    }
    marketplaceUpdates = updates
  }

  private func signIn() {
    Task {
      if case .signedOut(_, let failed?) = await app.account.signIn(using: webAuthenticationSession) {
        failure = failed
      }
    }
  }
}

/// The fullest week among the plans of the computers' agents, for You's Usage row.
enum YouUsage {
  struct Fullest {
    var window: CardWindow
    /// "72% of Claude Max's week", or in left mode, "28% left of Claude Max's week".
    var line: String
  }

  @MainActor static func fullest(
    _ app: AppModel, now: Double, mode: PlanLimitDisplayMode = .used
  ) -> Fullest? {
    let cards = PlanCard.cards(app.hosts, readings: app.planReadings).cards
    let week = 7 * 86_400_000.0
    func pick(_ window: (PlanCard) -> CardWindow?) -> (PlanCard, CardWindow)? {
      cards.compactMap { card in window(card).map { (card, $0) } }
        .max { a, b in a.1.reached != b.1.reached ? !a.1.reached : a.1.percent < b.1.percent }
    }
    guard
      let (card, window) = pick({ $0.limits.tightest(now: now, length: week) })
        ?? pick({ $0.limits.tightest(now: now) })
    else { return nil }
    let share = UsageFormat.wholePercent(Double(window.shownPercent(in: mode)))
    let plan = card.plan ?? card.name
    let line: String
    if mode == .left {
      line =
        window.limit.length == week
        ? String(localized: "\(share) left of \(plan)'s week")
        : String(localized: "\(share) left of \(plan)'s \(window.limit.windowName)")
    } else {
      line =
        window.limit.length == week
        ? String(localized: "\(share) of \(plan)'s week")
        : String(localized: "\(share) of \(plan)'s \(window.limit.windowName)")
    }
    return Fullest(window: window, line: line)
  }
}

/// The account at the top of You (`.acct`): its picture, name with the plan, and email, then the
/// plan's two limits as small bars.
private struct YouAccountCard: View {
  let account: SignedInAccount

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 12) {
        AccountAvatar(name: account.profile.displayName, url: account.profile.avatarURL, size: 56)
        VStack(alignment: .leading, spacing: 1) {
          HStack(spacing: 8) {
            Text(verbatim: account.profile.displayName)
              .font(Typography.scaled(18, .semibold, relativeTo: .headline))
              .lineLimit(1)
            if let plan = account.plan { Pill(Text(verbatim: plan.name)) }
          }
          if account.profile.name != nil {
            Text(verbatim: account.profile.email)
              .font(Typography.scaled(14, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
          }
        }
        Spacer(minLength: 4)
        Image(icon: .chevronRight).font(Typography.icon(14, .semibold)).foregroundStyle(Palette.faint)
      }
      if let limits = PlanLimits(account: account) {
        HStack(alignment: .top, spacing: 16) {
          AccountLimitBar(title: Text("Devices"), value: Text(limits.devicesCount), fraction: limits.devicesFraction)
          AccountLimitBar(
            title: Text("Cloud storage"), value: Text(verbatim: limits.storageInPlanUnit),
            fraction: limits.storageFraction)
        }
      }
    }
    .accessibilityElement(children: .combine)
  }
}

/// One of the plan's limits as a label, its count and a bar (`.lim-h`, `.bar`); `large` is the
/// account page's one-column size.
struct AccountLimitBar: View {
  let title: Text
  let value: Text
  let fraction: Double
  var large = false

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        title.foregroundStyle(large ? Palette.ink : Palette.ink3)
          .allowsTightening(true)
          .frame(maxWidth: .infinity, alignment: .leading)
        value.monospacedDigit()
          .fontWeight(large ? .regular : .medium)
          .foregroundStyle(large ? Palette.ink2 : Palette.ink)
      }
      .font(Typography.scaled(large ? 14.5 : 12.5, relativeTo: .footnote))
      .lineLimit(1)
      GeometryReader { geo in
        Capsule().fill(Palette.ringTrack)
          .overlay(alignment: .leading) {
            Capsule().fill(color).frame(width: geo.size.width * min(max(fraction, 0), 1))
          }
      }
      .frame(height: 6)
    }
    .frame(maxWidth: .infinity)
    .accessibilityElement(children: .combine)
  }

  private var color: Color {
    fraction >= 1 ? Palette.limitBad : fraction >= 0.9 ? Palette.limitWarn : Palette.limitOk
  }
}

/// The account card while signed out: the fox, Sign in to Kettu and what it brings.
private struct SignInCard: View {
  var body: some View {
    HStack(spacing: 12) {
      FoxMark(size: 52)
      VStack(alignment: .leading, spacing: 2) {
        Text("Sign in to Tutti")
          .font(Typography.scaled(18, .semibold, relativeTo: .headline))
          .foregroundStyle(Palette.ink)
        Text("Reach your computers from any network, and hear from them when an agent needs you.")
          .font(Typography.scaled(14, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink3)
          .lineSpacing(1.5)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 4)
      Image(icon: .chevronRight).font(Typography.icon(14, .semibold)).foregroundStyle(Palette.faint)
    }
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }
}

/// The chosen app icon at a row's end: its picture and name.
struct AppIconValue: View {
  let choice: AppIconChoice

  var body: some View {
    HStack(spacing: 6) {
      choice.preview.resizable().frame(width: 22, height: 22)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        // The Ink icon is nearly the dark card's color, so it gets an edge there.
        .overlay(
          RoundedRectangle(cornerRadius: 6, style: .continuous)
            .strokeBorder(Color(light: 0x000000, 0, dark: 0xFFFFFF, 0.16), lineWidth: 0.5))
      Text(verbatim: choice.name)
    }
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

/// The plan's two limits, devices and cloud storage, as the account service sends them.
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

/// This device's name on the hosts it pairs with from now on, suggested from the account's name.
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
          .focused($focused)
          .submitLabel(.done)
          .onSubmit(save)
      } footer: {
        FormFootnoteMark {
          Text(
            "Computers you pair with from now on show this name. To change it on a computer this \(UIDevice.current.model) already reaches, open that computer's page."
          )
        }
      }
    }
    .formPage(Text("Name"))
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
    app.chosenDeviceName = cleaned == app.suggestedDeviceName ? nil : cleaned
    dismiss()
  }
}
