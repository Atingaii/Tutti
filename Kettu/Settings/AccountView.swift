import AuthenticationServices
import KettuKit
import SwiftUI

/// The Kettu account: who it is, changed on kettu.sh; the plan with its two limits; every app
/// signed in to it, with a visible Sign out button and confirmation; switching accounts; and
/// deleting the account on kettu.sh. The app sells nothing and links to no purchase.
struct AccountView: View {
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @Environment(\.webAuthenticationSession) private var webAuthenticationSession
  @State private var clients: [AccountClient]?
  @State private var failed = false
  @State private var problem: String?
  @State private var signingOutClient: AccountClient?
  @State private var confirmingSwitch = false
  @State private var switching = false

  var body: some View {
    Form {
      if let account = app.account.account {
        Section {
          profile(account).formBareRow()
        } footer: {
          FormFootnoteMark {
            Text("Your name, photo and email are changed on kettu.sh.")
              .frame(maxWidth: .infinity, alignment: .center)
              .multilineTextAlignment(.center)
          }
        }
        if let plan = account.plan {
          Section {
            if let limits = PlanLimits(account: account) {
              VStack(spacing: 12) {
                AccountLimitBar(
                  title: Text("Devices"), value: Text(limits.devicesCount), fraction: limits.devicesFraction,
                  large: true)
                AccountLimitBar(
                  title: Text("Cloud storage"), value: Text(verbatim: limits.storageInPlanUnit),
                  fraction: limits.storageFraction, large: true)
              }
              .formRowInsets(EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14))
            }
          } header: {
            Text(LocalizedStringResource("Subscription plan", defaultValue: "Plan"))
            Spacer(minLength: 8)
            Pill(Text(verbatim: plan.name))
          } footer: {
            FormFootnoteMark {
              Text("Every app signed in to your account counts as a device, your computers included.")
            }
          }
        }
      }
      Section {
        devices
      } header: {
        Text("Signed in on")
      } footer: {
        FormFootnoteMark {
          Text("A computer you sign out stays paired and still works on your local network.")
        }
      }
      Section {
        Button {
          confirmingSwitch = true
        } label: {
          HStack {
            Label("Switch account…", image: .swap).foregroundStyle(Palette.ink)
            Spacer()
            if switching { ProgressView().controlSize(.small) }
          }
        }
        .disabled(switching)

        Link(destination: app.account.manageURL) {
          LabeledContent {
            Image(icon: .external).font(Typography.icon(15)).foregroundStyle(Palette.faint)
          } label: {
            Label("Delete account…", image: .trash).labelStyle(DangerLabelStyle())
          }
        }
      } footer: {
        FormFootnoteMark {
          Text(
            "Switching signs out of this account first. Delete account opens kettu.sh, where you can export your data.")
        }
      }
    }
    .formPage(Text("Account"))
    .kettuProtectedSurface()
    .task {
      await app.account.refresh()
      await load()
    }
    .refreshable {
      await app.account.refresh()
      await load()
    }
    .onChange(of: app.account.isSignedIn) { if !app.account.isSignedIn && !switching { dismiss() } }
    .alert(
      signingOutClient.map { String(localized: "Sign out \($0.name)?") } ?? "",
      isPresented: Binding(get: { signingOutClient != nil }, set: { if !$0 { signingOutClient = nil } }),
      presenting: signingOutClient
    ) { client in
      Button("Cancel", role: .cancel) {}
      Button("Sign out", role: .destructive) { signOut(client) }
    } message: { client in
      if client.isComputer {
        Text(
          "\(client.name) will disconnect from the official Kettu relay and stop sending notifications. It stays paired on your local network."
        )
      } else {
        Text("\(client.name) will be signed out of your Kettu account and lose relay access until signed in again.")
      }
    }
    .alert(String(localized: "Switch Tutti account?"), isPresented: $confirmingSwitch) {
      Button("Cancel", role: .cancel) {}
      Button("Switch account") { switchAccount() }
    } message: {
      Text(
        "This \(UIDevice.current.model) will sign out of \(app.account.account?.profile.email ?? String(localized: "your current account")) and open sign-in for another account. Paired computers of this account are hidden until you sign back in."
      )
    }
    .alert(
      "Couldn't sign out the device", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(problem ?? "")
    }
  }

  /// The picture, name and email (`.hero`), and where they change.
  private func profile(_ account: SignedInAccount) -> some View {
    VStack(spacing: 0) {
      AccountAvatar(name: account.profile.displayName, url: account.profile.avatarURL, size: 76)
      Text(verbatim: account.profile.displayName)
        .font(Typography.scaled(21, .semibold, relativeTo: .title3))
        .tracking(-0.4)
        .lineLimit(1)
        .padding(.top, 10)
      if account.profile.name != nil {
        Text(verbatim: account.profile.email)
          .font(Typography.scaled(14.5, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
          .padding(.top, 1)
      }
      Link(destination: app.account.manageURL) {
        HStack(spacing: 5) {
          Text("Change on kettu.sh")
          Image(icon: .external).font(Typography.icon(13))
        }
      }
      .buttonStyle(.secondary(.small))
      .padding(.top, 12)
      .accessibilityLabel("Change name, photo and email on kettu.sh")
    }
    .padding(.top, 10)
    .padding(.horizontal, 24)
  }

  @ViewBuilder private var devices: some View {
    if let clients {
      ForEach(clients) { client in
        DeviceRow(client: client) {
          signingOutClient = client
        }
      }
    } else if failed {
      HStack {
        Text("Couldn't load the devices.").foregroundStyle(Palette.ink3)
        Spacer()
        Button("Try again") { Task { await load() } }
      }
    } else {
      FormLoadingRow()
    }
  }

  private func load() async {
    do {
      clients = try await app.account.clients()
      failed = false
    } catch {
      if clients == nil { failed = true }
    }
  }

  private func signOut(_ client: AccountClient) {
    withAnimation { clients?.removeAll { $0.id == client.id } }
    Task {
      do {
        try await app.account.signOutClient(client.id)
      } catch {
        problem = error.localizedDescription
      }
      await load()
      await app.account.refresh()
    }
  }

  private func switchAccount() {
    switching = true
    Task {
      defer { switching = false }
      await app.account.signOut()
      let result = await app.account.signIn(using: webAuthenticationSession)
      if case .signedOut(_, let failed?) = result {
        problem = failed.notice
        dismiss()
      } else if app.account.isSignedIn {
        await load()
      } else {
        dismiss()
      }
    }
  }
}

/// An app signed in to the account: its system or device, its name, which Kettu with its system,
/// and when it was last active; other devices show a visible Sign out button.
private struct DeviceRow: View {
  let client: AccountClient
  let onSignOut: () -> Void

  var body: some View {
    HStack(spacing: 8) {
      TwoLineLabelView(title: Text(verbatim: client.name), note: Text(verbatim: subtitle)) {
        if client.isComputer {
          HostIcon(client.hostInfo, size: 19, relativeTo: .callout)
        } else {
          Image(icon: client.kind == .web ? .globe : client.isTablet ? .tablet : .phone)
        }
      }
      Spacer(minLength: 8)
      if client.current {
        Pill(Text("This \(UIDevice.current.model)"))
      } else {
        Button("Sign out", action: onSignOut)
          .buttonStyle(.danger(.small))
      }
    }
  }

  private var subtitle: String {
    if !client.current, let seen = client.lastSeen() {
      return "\(client.kettuLine) · \(seen)"
    }
    return client.kettuLine
  }
}

/// A row's label with a second line, led by any mark.
private struct TwoLineLabelView<Icon: View>: View {
  let title: Text
  let note: Text
  @ViewBuilder var icon: Icon

  var body: some View {
    Label {
      VStack(alignment: .leading, spacing: 1) {
        title.lineLimit(1)
        note.font(Typography.facts).foregroundStyle(Palette.ink3).lineLimit(1)
      }
    } icon: {
      icon
    }
  }
}

extension AccountClient {
  /// "Tutti 0.2.1 · macOS", "Tutti daemon 0.2.1 · Linux".
  var kettuLine: String {
    let app: String =
      switch (kind, version) {
      case (.daemon, let version?): String(localized: "Kettu daemon \(version)")
      case (.web, _): String(localized: "Tutti on the web")
      case (_, let version?): String(localized: "Kettu \(version)")
      default: appName
      }
    let formattedOS = DevicePlatform.name(os)
    return formattedOS.isEmpty ? app : "\(app) · \(formattedOS)"
  }

  var isTablet: Bool {
    DevicePlatform.name(os).lowercased().hasPrefix("ipados") || name.localizedCaseInsensitiveContains("iPad")
  }

  /// When it last used the account, as a row's end says it: Now, a time today, Yesterday, a day.
  func lastSeen(now: Date = .now, calendar: Calendar = .current) -> String? {
    guard let lastUsedAt else { return nil }
    if now.timeIntervalSince(lastUsedAt) < 5 * 60 { return String(localized: "Now") }
    if calendar.isDate(lastUsedAt, inSameDayAs: now) { return lastUsedAt.formatted(date: .omitted, time: .shortened) }
    if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
      calendar.isDate(lastUsedAt, inSameDayAs: yesterday)
    {
      return String(localized: "Yesterday")
    }
    return lastUsedAt.formatted(.dateTime.month(.abbreviated).day())
  }
}

/// Cloud storage as one bar of what is used.
struct StorageBar: View {
  /// "1.2 of 10 GB".
  let line: String
  let fraction: Double

  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      LabeledContent {
        Text(verbatim: line).monospacedDigit()
      } label: {
        Label("Cloud storage", image: .cloud)
      }
      GeometryReader { geo in
        Capsule().fill(Palette.ringTrack)
          .overlay(alignment: .leading) {
            Capsule().fill(Palette.limitOk).frame(width: geo.size.width * min(max(fraction, 0), 1))
          }
      }
      .frame(height: 6)
      .accessibilityHidden(true)
    }
    .padding(.vertical, 4)
    .accessibilityElement(children: .combine)
  }
}
