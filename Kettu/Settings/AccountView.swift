import AuthenticationServices
import KettuKit
import SwiftUI

/// The signed-in workspace account and the actions available on this device.
struct AccountView: View {
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @Environment(\.webAuthenticationSession) private var webAuthenticationSession
  @State private var signInFailure: SignInFailure?
  @State private var confirmingSwitch = false
  @State private var switching = false

  @State private var confirmingSignOut = false

  var body: some View {
    Form {
      if let account = app.account.account {
        Section {
          YouHead(
            name: Text(verbatim: account.profile.displayName),
            line: account.profile.name == nil ? nil : Text(verbatim: account.profile.email)
          ) { AccountAvatar(name: account.profile.displayName, url: account.profile.avatarURL, size: 76) }
          .formBareRow()
        }
        if let limits = PlanLimits(account: account) {
          Section {
            limit(Text("Devices"), Text(limits.devicesCount), limits.devicesFraction)
            limit(Text("Cloud storage"), Text(verbatim: limits.storageInPlanUnit), limits.storageFraction)
          }
        }
      }
      Section {
        Link(destination: app.account.manageURL) {
          SetRow(Text("Manage account"), lead: .icon(.external), value: Text(verbatim: "tutti.sparkon.cn"))
        }
        SetAction(chevron: false) {
          confirmingSwitch = true
        } row: {
          SetRow(Text("Switch account…"), lead: .icon(.swap)) {
            if switching { ProgressView().controlSize(.small) }
          }
        }
        .disabled(switching)
        SetDanger(title: Text("Sign out"), icon: .logout) { confirmingSignOut = true }
      }
    }
    .formPage(Text("Account"))
    .kettuProtectedSurface()
    .task { await app.account.refresh() }
    .refreshable { await app.account.refresh() }
    .onChange(of: app.account.isSignedIn) {
      if !app.account.isSignedIn && !switching && signInFailure == nil { dismiss() }
    }
    .signOutConfirmation(isPresented: $confirmingSignOut) { Task { await app.account.signOut() } }
    .alert(String(localized: "Switch Tutti account?"), isPresented: $confirmingSwitch) {
      Button("Cancel", role: .cancel) {}
      Button("Switch account") { switchAccount() }
    } message: {
      Text(
        "This \(UIDevice.current.model) will sign out of \(app.account.account?.profile.email ?? String(localized: "your current account")) and open sign-in for another account. Paired computers of this account are hidden until you sign back in."
      )
    }
    .signInFailureAlert($signInFailure, devicesURL: app.account.devicesURL) {
      if !app.account.isSignedIn { dismiss() }
    }
  }

  /// One of the plan's limits (`.lim`): its name, how much of it is used, and that as a bar.
  private func limit(_ title: Text, _ used: Text, _ fraction: Double) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        title.font(Typography.scaled(15, relativeTo: .subheadline)).foregroundStyle(Palette.ink)
          .frame(maxWidth: .infinity, alignment: .leading)
        used.font(Typography.scaled(15, .semibold, relativeTo: .subheadline)).foregroundStyle(Palette.ink)
          .monospacedDigit()
      }
      .lineLimit(1)
      SetPaceBar(
        fraction: fraction,
        tone: fraction >= 1 ? Palette.limitBad : fraction >= 0.9 ? Palette.limitWarn : Palette.limitOk)
    }
    .formRowInsets(EdgeInsets(top: 11, leading: 14, bottom: 13, trailing: 14))
    .accessibilityElement(children: .combine)
  }

  private func switchAccount() {
    switching = true
    Task {
      defer { switching = false }
      await app.account.signOut()
      let result = await app.account.signIn(using: webAuthenticationSession)
      if case .signedOut(_, let failed?) = result {
        signInFailure = failed
      } else if !app.account.isSignedIn {
        dismiss()
      }
    }
  }
}

extension AccountClient {
  /// "Kettu 0.2.1 · macOS", "Kettu daemon 0.2.1 · Linux".
  var kettuLine: String {
    let app: String =
      switch (kind, version) {
      case (.daemon, let version?): String(localized: "Tutti daemon \(version)")
      case (.web, _): String(localized: "Tutti on the web")
      case (_, let version?): String(localized: "Tutti \(version)")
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
