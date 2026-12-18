import KettuKit
import SwiftUI

/// The computers kept for another Kettu account than the one signed in now: listed, not dialed,
/// and back in Computers once that account is signed in again.
struct OtherAccountHostsPage: View {
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    Form {
      Section {
        ForEach(app.otherAccountHosts) { host in
          NavigationLink(value: AppRoute.host(host.id)) {
            HStack(spacing: 12) {
              MarkTile(size: .regular) { HostIcon(host.info, size: 20) }.opacity(0.45)
              VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: host.displayName)
                  .font(Typography.scaled(16.5, .medium, relativeTo: .callout))
                  .foregroundStyle(Palette.ink2)
                  .lineLimit(1)
                Text("Another Tutti account")
                  .font(Typography.scaled(13.5, relativeTo: .footnote))
                  .foregroundStyle(Palette.ink3)
                  .lineLimit(1)
              }
            }
            .padding(.vertical, 2)
          }
        }
      } footer: {
        FormFootnoteMark {
          if let email = app.account.account?.profile.email {
            Text(
              "This \(UIDevice.current.model) is signed in to \(Text(verbatim: email).fontWeight(.medium)). These computers belong to another account: sign in with it and they come back."
            )
          } else {
            Text("These computers belong to another account: sign in with it and they come back.")
          }
        }
      }
      Section {
        NavigationLink(value: AppRoute.you(.account)) {
          Label("Tutti account", image: .user)
        }
        .labelStyle(TintedLabelStyle())
      }
    }
    .formPage(Text("Another account"), density: .compact)
    // The last of them came back, as when its computer signed in to this account again.
    .onChange(of: app.otherAccountHosts.isEmpty) { if app.otherAccountHosts.isEmpty { dismiss() } }
  }
}

/// A computer that belongs to another Kettu account than this iPhone's: it says so, with signing in
/// to that account as the way on, or removing it from this iPhone.
struct HostOtherAccountView: View {
  let host: HostModel
  @Environment(AppModel.self) private var app
  @State private var confirmRemove = false

  var body: some View {
    let model = UIDevice.current.model
    VStack(spacing: 0) {
      StartCenterHead(
        title: Text("\(host.displayName) belongs to another Kettu account"),
        detail: Text(
          "Sign in with that account to use it. What this \(model) saved of it stays here until then.")
      ) {
        ComputerMark(info: host.info, online: false, size: 64)
          .overlay(alignment: .bottomTrailing) {
            Image(icon: .userWarning)
              .font(Typography.icon(20))
              .foregroundStyle(Palette.warning)
              .padding(3)
              .background(Palette.app, in: Circle())
              .offset(x: 4, y: 4)
          }
      }
      VStack(spacing: 4) {
        Button {
          app.open(.you(.account))
        } label: {
          Label("Tutti account", image: .user)
        }
        .buttonStyle(.primary(.large, fill: true))
        Button("Remove from this \(model)") { confirmRemove = true }
          .buttonStyle(.startText)
      }
      .frame(maxWidth: 280)
      .padding(.top, 28)
    }
    .padding(.horizontal, 8)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .formPage(Text(verbatim: host.displayName))
    .alert(Text("Remove \(host.displayName) from this \(model)?"), isPresented: $confirmRemove) {
      Button("Cancel", role: .cancel) {}
      Button("Remove", role: .destructive) {
        app.popToRoot()
        app.remove(host)
      }
    } message: {
      Text("Its saved sessions leave this \(model). Signing in with its account no longer brings it back.")
    }
  }
}
