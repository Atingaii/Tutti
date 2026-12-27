import KettuKit
import SwiftUI
import UserNotifications

/// Notifications on this device: what they are about, set on every computer at once; which computers
/// send them; and how they show here. One computer's own choices are on its page, a tap away.
struct YouNotificationsView: View {
  @Environment(AppModel.self) private var app
  @Environment(ThemeStore.self) private var themes
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var themeSounds = ThemeSoundManager.shared
  @State private var failure: String?

  var body: some View {
    let notifications = NotificationsModel.shared
    let denied = notifications.authorization == .denied
    Form {
      if denied {
        off
      } else if notifications.authorization == .notDetermined {
        Section {
          SetRow(
            Text("iOS notifications"), note: Text("Off until iOS asks you once"), lead: .icon(.bell)
          ) {
            Button("Turn on") { Task { await notifications.requestAuthorization() } }
              .buttonStyle(.primary(.small))
          }
        }
      }
      if app.localMode {
        Section {
          Banner(tone: .blue, icon: .info) {
            Text(
              "In Local, your computers can't send notifications, which go through Tutti's push service. Sign in to Tutti under You › Account to get them."
            )
          }
          .formBareRow()
        }
      }
      kinds
      from
      how(denied: denied)
      if !denied, notifications.authorization != .notDetermined,
        let url = URL(string: UIApplication.openNotificationSettingsURLString)
      {
        Section {
          Link(destination: url) {
            SetRow(Text("Banners and sounds"), lead: .icon(.settings)) {
              HStack(spacing: 6) {
                SetValue(text: Text("iOS Settings"))
                Image(icon: .external).font(Typography.icon(15)).foregroundStyle(Palette.faint)
              }
            }
          }
        }
      }
    }
    .formPage(Text("Notifications"), subtitle: Text("On this \(UIDevice.current.model)"))
    .task { await notifications.refreshAuthorization() }
    .failureAlert($failure)
  }

  private var off: some View {
    Section {
      Banner(tone: .fox, icon: .bellOff) {
        VStack(alignment: .leading, spacing: 0) {
          Text("Notifications are off for Tutti").fontWeight(.semibold)
          Text(
            "Your computers can't tell this \(UIDevice.current.model) when an agent needs you. Turn them on in iOS Settings."
          )
          if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
            Link(destination: url) {
              HStack(spacing: 5) {
                Text("Open iOS Settings")
                Image(icon: .external).font(Typography.icon(13))
              }
            }
            .buttonStyle(.secondary(.small))
            .padding(.top, 10)
          }
        }
        .lineSpacing(2)
      }
      .formBareRow()
    } footer: {
      FormFootnoteMark {
        Text("Your choices are kept. They apply once iOS lets Tutti notify you.")
      }
    }
  }

  // MARK: What they are about

  /// The computers whose choices are known, those that send nothing left out unless all of them do.
  private var senders: [HostModel] {
    let known = app.hosts.filter { NotificationsModel.shared.states[$0.id] != nil }
    let on = known.filter { sends($0) }
    return on.isEmpty ? known : on
  }

  private func choices(_ host: HostModel) -> NotificationChoices? { NotificationsModel.shared.states[host.id]?.choices }

  private func sends(_ host: HostModel) -> Bool {
    guard let choices = choices(host) else { return false }
    return NotificationKind.offered(choices).contains { $0.isOn(in: choices) }
  }

  @ViewBuilder private var kinds: some View {
    let senders = senders
    if !senders.isEmpty {
      let order: [NotificationKind] = [
        .permission, .turnEnded, .errors, .routines, .tasks, .planLimits, .updates,
      ]
      let offered = (order + NotificationKind.allCases.filter { !order.contains($0) }).filter { kind in
        senders.contains { choices($0).map { NotificationKind.offered($0).contains(kind) } ?? false }
      }
      let editable = senders.contains { $0.state == .connected }
      Section {
        ForEach(offered) { kind in
          SetSwitch(
            Text(kind.title), note: note(kind, senders), lead: .icon(kind.icon),
            on: Binding {
              senders.contains { choices($0).map { kind.isOn(in: $0) } ?? false }
            } set: { on in
              change(senders) { choices in
                guard NotificationKind.offered(choices).contains(kind) else { return nil }
                return kind.update(on)
              }
            }
          )
          .disabled(!editable)
        }
      } header: {
        Text("Notify me")
      }
    }
  }

  /// Where a kind comes from when the computers do not agree, or what one about approvals can do.
  private func note(_ kind: NotificationKind, _ senders: [HostModel]) -> Text? {
    let able = senders.filter { choices($0).map { NotificationKind.offered($0).contains(kind) } ?? false }
    let on = able.filter { choices($0).map { kind.isOn(in: $0) } ?? false }
    if !on.isEmpty, on.count < senders.count {
      return Text("Only from \(on.map(\.displayName).formatted(.list(type: .and)))")
    }
    return kind == .permission ? Text("Answer from the Lock Screen") : nil
  }

  // MARK: Where they come from

  @ViewBuilder private var from: some View {
    if !app.hosts.isEmpty {
      Section {
        ForEach(app.hosts) { host in
          FromRow(
            host: host, on: sends(host), known: choices(host) != nil,
            open: { app.open(.manage(host.id, .notifications)) }
          ) { on in
            turn(host, on: on)
          }
        }
      } header: {
        Text("From")
      }
    }
  }

  /// A computer turned off stops every kind; turned on again it sends what it sent before, or what
  /// the other computers send.
  private func turn(_ host: HostModel, on: Bool) {
    guard let choices = choices(host) else { return }
    let offered = NotificationKind.offered(choices)
    let key = "notifications.from.\(host.id)"
    var kinds: Set<String> = []
    if on {
      let before = UserDefaults.standard.stringArray(forKey: key) ?? []
      let others = app.hosts.filter { $0.id != host.id && sends($0) }.compactMap { self.choices($0) }
      kinds =
        !before.isEmpty
        ? Set(before)
        : !others.isEmpty
          ? Set(offered.filter { kind in others.contains { kind.isOn(in: $0) } }.map(\.key))
          : [NotificationKind.permission.key, NotificationKind.turnEnded.key, NotificationKind.errors.key]
    } else {
      UserDefaults.standard.set(offered.filter { $0.isOn(in: choices) }.map(\.key), forKey: key)
    }
    change([host]) { _ in
      offered.reduce(into: NotificationsUpdate()) { $1.set(kinds.contains($1.key), in: &$0) }
    }
  }

  // MARK: How they show

  private func how(denied: Bool) -> some View {
    @Bindable var notifications = NotificationsModel.shared
    let _ = themeSounds.revision
    let _ = themes.generation
    let watchers = senders.filter { !notifications.screenless.contains($0.id) }
    return Section {
      SetSwitch(
        Text("Live Activity while working"), note: Text("Lock Screen and Dynamic Island"),
        on: $notifications.liveActivity)
      if notifications.liveActivity {
        SetMenu(
          Text("It shows"),
          value: notifications.liveActivityProgress ? Text("Everything") : Text("Only what needs you")
        ) {
          [
            .row(String(localized: "Everything"), icon: .activity, on: notifications.liveActivityProgress) {
              notifications.liveActivityProgress = true
            },
            .row(String(localized: "Only what needs you"), icon: .bell, on: !notifications.liveActivityProgress) {
              notifications.liveActivityProgress = false
            },
          ]
        }
        if UIDevice.current.userInterfaceIdiom == .phone { islandMotion }
        SetSwitch(
          Text("Sound when it changes"), note: Text("Silent while an agent is only working"),
          on: $notifications.liveActivitySound)
      }
      SetSwitch(
        Text("Show what it says"), note: notifications.showDetails ? nil : Text("Only which computer needs you"),
        on: $notifications.showDetails
      )
      .disabled(denied)
      SetLink(.you(.notificationSounds)) {
        SetRow(
          Text("Sound"),
          value: Text(
            verbatim: notifications.soundsSummary(
              themeName: themes.activeThemeName, hasThemeSounds: themeSounds.hasAnyActiveThemeSound)))
      }
      if !watchers.isEmpty {
        SetSwitch(
          Text("Hold them while I'm at a computer"), note: note(.onlyAway, watchers),
          on: Binding {
            watchers.contains { choices($0)?.onlyAway ?? false }
          } set: { on in
            change(watchers) { _ in NotificationKind.onlyAway.update(on) }
          }
        )
        .disabled(!watchers.contains { $0.state == .connected })
      }
    } header: {
      Text("How")
    }
  }

  /// How the closed island moves. iOS's own Reduce Motion goes first.
  private var islandMotion: some View {
    let notifications = NotificationsModel.shared
    return SetMenu(
      Text("Dynamic Island motion"),
      note: reduceMotion ? Text("Still while Reduce Motion is on") : Text("Smoother uses more battery"),
      value: Text(notifications.islandMotion.name)
    ) {
      IslandMotion.allCases.map { motion in
        .row(String(localized: motion.name), on: motion == notifications.islandMotion) {
          notifications.islandMotion = motion
        }
      }
    }
  }

  /// Sends each connected computer its change; one that is away keeps what it has.
  private func change(_ hosts: [HostModel], _ update: @escaping (NotificationChoices) -> NotificationsUpdate?) {
    Task {
      do {
        for host in hosts where host.state == .connected {
          guard let choices = choices(host), let update = update(choices) else { continue }
          try await NotificationsModel.shared.setChoices(update, on: host)
        }
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}

extension IslandMotion {
  fileprivate var name: LocalizedStringResource {
    switch self {
    case .still: "Still"
    case .gentle: "Gentle"
    case .balanced: "Balanced"
    case .smooth: "Smooth"
    case .smoothest: "Smoothest"
    }
  }
}

/// A computer that notifies this device: its words open what it sends, its switch turns all of it off.
private struct FromRow: View {
  let host: HostModel
  let on: Bool
  let known: Bool
  let open: () -> Void
  let turn: (Bool) -> Void

  var body: some View {
    HStack(spacing: 12) {
      Button(action: open) {
        SetLabel(
          title: Text(verbatim: host.displayName), note: note,
          lead: .view(HostIcon(host.info, size: 20, relativeTo: .callout)), noteTone: signedOut ? Palette.att : nil
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityHint("Shows what it sends")
      if known {
        Toggle(isOn: Binding(get: { on }, set: { turn($0) })) { Text(verbatim: host.displayName) }
          .labelsHidden()
          .disabled(host.state != .connected)
      }
    }
  }

  private var signedOut: Bool {
    host.state == .connected && NotificationsModel.shared.states[host.id]?.signedIn == false
  }

  private var note: Text? {
    if !host.state.isConnected { return Text("Offline") }
    if signedOut { return Text("Not signed in to a Tutti account") }
    guard known else {
      return host.state == .connected && !host.features.contains(Push.feature)
        ? Text("Needs a newer Tutti") : Text("Not read yet")
    }
    let muted = NotificationsModel.shared.states[host.id]?.choices.muted.count ?? 0
    return muted > 0 ? Text("\(muted) sessions muted") : nil
  }
}

extension NotificationKind {
  /// The kind's name where this device keeps which ones a computer sent.
  fileprivate var key: String { String(describing: self) }

  fileprivate func set(_ on: Bool, in update: inout NotificationsUpdate) {
    switch self {
    case .permission: update.permission = on
    case .turnEnded: update.turnEnded = on
    case .routines: update.routines = on
    case .errors: update.errors = on
    case .updates: update.updates = on
    case .planLimits: update.planLimits = on
    case .tasks: update.tasks = on
    case .devices: update.device = on
    case .onlyAway: update.onlyAway = on
    }
  }
}
