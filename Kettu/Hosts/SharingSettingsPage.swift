import KettuKit
import SwiftUI

/// Sharing on a host, as the desktop's Settings › Sharing: publishing to Kettu with the host's
/// Kettu account and its storage, the pages the host published, and the owner's own Cloudflare
/// account, whose token goes to the host and is kept only there.
struct SharingSettingsPage: View {
  let host: HostModel
  @State private var artifacts: [String: ArtifactSummary] = [:]
  @State private var failure: String?

  private var admin: HostAdminModel { host.admin }

  var body: some View {
    Form {
      if admin.details?.sharing == false {
        ContentUnavailableView {
          Label("Sharing needs the desktop app", image: .share)
        } description: {
          Text("Tutti\u{2019}s desktop app publishes artifacts, and \(host.displayName) runs Tutti without it.")
        }
        .formBareRow()
      } else if let status = admin.sharing {
        if host.cloudEnabled { kettu(status) }
        published(status)
        CloudflareSection(host: host, account: status.cloudflare)
      } else {
        Section { LoadingRow(host: host) }
      }
    }
    .formPage(Text("Sharing"))
    .failureAlert($failure)
    .task {
      admin.start()
      await admin.refreshSharing()
      if let list = try? await host.client.artifacts() {
        artifacts = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
      }
    }
  }

  private func kettu(_ status: SharingStatus) -> some View {
    Section {
      Toggle(
        isOn: Binding(
          get: { status.auto?.enabled ?? false },
          set: { on in
            Task {
              do {
                try await admin.setAutoPublish(on)
              } catch let error as SharingFailure {
                failure = ShareSheet.failureText(error)
              } catch {
                failure = error.localizedDescription
              }
            }
          })
      ) {
        VStack(alignment: .leading, spacing: 1) {
          Text("Publish new artifacts privately")
          Text("To kettu.page, following each new version").font(Typography.facts).foregroundStyle(Palette.ink3)
        }
      }
      .disabled(status.auto == nil || !host.state.isConnected)
      LabeledContent {
        if let account = status.kettu.account {
          Text(verbatim: account.email).lineLimit(1).truncationMode(.middle)
        } else {
          Text("Not signed in")
        }
      } label: {
        Label("Tutti account", image: .user)
      }
      if let storage = status.kettu.storage, storage.limit > 0 {
        StorageBar(
          line: PlanLimits.storageLine(used: Int64(storage.used), limit: Int64(storage.limit)),
          fraction: storage.used / storage.limit)
      }
    } header: {
      Text(verbatim: "Tutti")
    } footer: {
      FormFootnoteMark {
        if status.kettu.account == nil {
          Text("Sign in to a Tutti account on \(host.displayName) to publish artifacts to Tutti.")
        } else {
          Text("Artifacts publish to Tutti with the Tutti account \(host.displayName) is signed in to.")
        }
      }
    }
  }

  @ViewBuilder private func published(_ status: SharingStatus) -> some View {
    Section {
      if status.published.isEmpty {
        Text("Nothing is published yet.").foregroundStyle(.secondary)
      } else {
        ForEach(status.published) { page in
          PublishedPageRow(host: host, page: page, artifact: artifacts[page.id], status: status)
        }
      }
    } header: {
      CountedHeader(title: Text("Published"), count: status.published.count)
    }
  }
}

/// One published page: its artifact, the version it shows and where, and a menu to copy its link,
/// open it, or unpublish it.
private struct PublishedPageRow: View {
  let host: HostModel
  let page: PublishedArtifact
  let artifact: ArtifactSummary?
  let status: SharingStatus
  @State private var asking = false
  @State private var busy = false
  @State private var failure: String?
  @Environment(AppModel.self) private var app
  @Environment(\.openURL) private var openURL

  private var title: String { artifact?.title ?? page.shortURL }

  /// Only the account that published a page can change it, and pages on Kettu stay read-only
  /// while the host has Kettu cloud turned off.
  private var changeable: Bool {
    if page.target == .kettu && !host.cloudEnabled { return false }
    let owner = page.target == .kettu ? status.kettu.account != nil : status.cloudflare != nil
    return owner && !page.otherAccount
  }

  var body: some View {
    HStack(spacing: 12) {
      Image(icon: artifact?.kind.symbol ?? .copy)
        .font(Typography.icon(17))
        .foregroundStyle(.secondary)
        .frame(width: 26)
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: title).lineLimit(1)
        Text(verbatim: line).font(Typography.facts).foregroundStyle(Palette.ink3).lineLimit(1)
        if page.otherAccount {
          Text("Another account").font(.caption.weight(.medium)).foregroundStyle(Palette.att)
        }
      }
      Spacer(minLength: 4)
      if busy {
        ProgressView().controlSize(.small)
      } else {
        menu
      }
    }
    .alert(String(localized: "Unpublish \u{201C}\(title)\u{201D}?"), isPresented: $asking) {
      Button("Cancel", role: .cancel) {}
      Button("Unpublish", role: .destructive, action: unpublish)
    } message: {
      Text("Its link stops working for everyone who has it. The artifact stays here.")
    }
    .failureAlert($failure)
  }

  private var menu: some View {
    PopButton(items: {
      [
        .row(String(localized: "Copy link"), icon: .link) {
          if let code = page.code {
            SensitiveClipboard.copy(String(localized: "\(page.url)\nAccess code: \(code)"))
            app.toast = Toast(
              message: String(localized: "Copied · clears in 60s"),
              action: String(localized: "OK"),
              seconds: 3.0
            ) {}
          } else {
            UIPasteboard.general.string = page.url
          }
        },
        .row(String(localized: "Open in Safari"), icon: .browser) {
          Task {
            let own = page.target == .kettu && changeable ? try? await host.client.openSharedLink(page.id) : nil
            if let url = own ?? URL(string: page.url) { openURL(url) }
          }
        },
        .line,
        .row(String(localized: "Unpublish\u{2026}"), icon: .eyeOff, danger: true, disabled: !host.state.isConnected) {
          // One that another account published says so instead of asking.
          if changeable { asking = true } else { failure = whyNot }
        },
      ]
    }) {
      RoundIcon(icon: .more, size: 30)
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text("More"))
  }

  /// "Version 4 · 2 hours ago · Kettu".
  private var line: String {
    let ago = Date(timeIntervalSince1970: host.clock.local(page.publishedAt) / 1000).formatted(
      .relative(presentation: .named))
    let place = page.target == .cloudflare ? "Cloudflare" : "Tutti"
    return String(localized: "Version \(page.version) · \(ago) · \(place)")
  }

  private var whyNot: String {
    if page.target == .cloudflare {
      return String(localized: "Published with another Cloudflare account. Connect that account to change it.")
    }
    if !host.cloudEnabled {
      return String(localized: "Tutti cloud is off on \(host.displayName), so pages on Tutti cannot be changed here.")
    }
    if status.kettu.account == nil {
      return String(localized: "Sign in to Tutti with the account that published it to change it.")
    }
    if let email = page.accountEmail {
      return String(localized: "Published with \(email). Sign in with that account to change it.")
    }
    return String(localized: "Published with another Tutti account. Sign in with that account to change it.")
  }

  private func unpublish() {
    busy = true
    Task {
      do {
        try await host.admin.unpublish(page.id)
      } catch let error as SharingFailure {
        failure = ShareSheet.failureText(error)
      } catch {
        failure = error.localizedDescription
      }
      busy = false
    }
  }
}

/// The owner's own Cloudflare account: connected with Remove, or a field for its API token. The
/// token lives only in this view's state until the host has it.
private struct CloudflareSection: View {
  let host: HostModel
  let account: SharingStatus.Cloudflare?
  @State private var token = ""
  @State private var checking = false
  @State private var refusal: SharingFailure?
  @State private var accounts: [CloudflareAccountChoice]?
  @State private var chosen: String?
  @State private var removing = false
  @State private var failure: String?

  private static let tokensURL = URL(
    string:
      "https://dash.cloudflare.com/profile/api-tokens?permissionGroupKeys=%5B%7B%22key%22%3A%22workers_scripts%22%2C%22type%22%3A%22edit%22%7D%5D&accountId=%2A&zoneId=all&name=Tutti"
  )!
  private static let dashboardURL = URL(string: "https://dash.cloudflare.com/")!

  var body: some View {
    Section {
      if let account {
        LabeledContent {
          Text("Connected").foregroundStyle(Palette.ok)
        } label: {
          Label {
            VStack(alignment: .leading, spacing: 1) {
              Text(verbatim: "\(account.subdomain).workers.dev").lineLimit(1)
              Text(verbatim: Self.masked(account.accountId)).font(Typography.facts).foregroundStyle(Palette.ink3)
            }
          } icon: {
            Image(icon: .cloud)
          }
        }
        Button("Remove", role: .destructive) { removing = true }
          .disabled(!host.state.isConnected)
      } else {
        SecureField("Paste the token", text: $token)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .disabled(checking)
          .onChange(of: token) {
            refusal = nil
            accounts = nil
            chosen = nil
          }
        if let accounts {
          Picker(selection: $chosen) {
            ForEach(accounts) { choice in
              VStack(alignment: .leading) {
                Text(verbatim: choice.name)
                Text(
                  verbatim: choice.subdomain.map { "\($0).workers.dev" }
                    ?? String(localized: "No workers.dev subdomain"))
              }
              .tag(Optional(choice.id))
            }
          } label: {
            Text("Account")
          }
          .pickerStyle(.navigationLink)
        }
        OutLink(title: Text("Create a token with Workers Scripts Edit"), icon: .key, url: Self.tokensURL)
        Button {
          connect()
        } label: {
          HStack(spacing: 8) {
            Text(checking ? "Checking\u{2026}" : "Connect")
            if checking { ProgressView().controlSize(.small) }
          }
        }
        .disabled(
          token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || checking || !host.state.isConnected
            || (accounts != nil && chosen == nil))
      }
    } header: {
      Text("Your own Cloudflare account")
    } footer: {
      FormFootnoteMark {
        footer
      }
    }
    .alert("Remove the Cloudflare account?", isPresented: $removing) {
      Button("Cancel", role: .cancel) {}
      Button("Remove", role: .destructive, action: remove)
    } message: {
      Text("Tutti forgets the token. Published pages stay online; unpublishing them needs the account again.")
    }
    .failureAlert($failure)
    // Leaving the page drops a token that was typed and not sent.
    .onDisappear { token = "" }
  }

  @ViewBuilder private var footer: some View {
    if let account {
      if account.plainText {
        Text("This system has no keyring, so the token is stored without the system\u{2019}s encryption.")
      } else {
        Text("The token is kept encrypted by the system, only on \(host.displayName).")
      }
    } else if let refusal {
      VStack(alignment: .leading, spacing: 4) {
        Text(verbatim: Self.text(refusal)).foregroundStyle(Palette.danger)
        if refusal.reason == "no_subdomain" {
          Link("Choose a subdomain in Cloudflare", destination: Self.dashboardURL)
        }
      }
    } else if accounts != nil {
      Text("This token reaches more than one account. Choose the one to publish with.")
    } else {
      Text(
        "The token is sent to \(host.displayName) and kept encrypted by its system, only there. This iPhone keeps no copy."
      )
    }
  }

  private func connect() {
    let secret = token.trimmingCharacters(in: .whitespacesAndNewlines)
    // Cloudflare would refuse a token no header can carry, so it never leaves this device.
    guard HostClient.isCloudflareToken(secret) else {
      refusal = SharingFailure(reason: "invalid_token", message: nil)
      return
    }
    checking = true
    refusal = nil
    Task {
      do {
        if let choices = try await host.admin.connectCloudflare(token: secret, accountId: chosen) {
          accounts = choices
        } else {
          token = ""
          accounts = nil
          chosen = nil
        }
      } catch let error as SharingFailure {
        refusal = error
      } catch {
        failure = error.localizedDescription
      }
      checking = false
    }
  }

  private func remove() {
    Task {
      do { try await host.admin.removeCloudflare() } catch { failure = error.localizedDescription }
    }
  }

  private static func text(_ failure: SharingFailure) -> String {
    switch failure.reason {
    case "invalid_token":
      String(
        localized: "Cloudflare refused the API token. Check that it has Workers Scripts Edit and hasn\u{2019}t expired."
      )
    default: ShareSheet.failureText(failure)
    }
  }

  /// "a81f…29c0": an account ID is not secret, but the row needs only to tell accounts apart.
  private static func masked(_ id: String) -> String {
    id.count > 8 ? "\(id.prefix(4))\u{2026}\(id.suffix(4))" : id
  }
}
