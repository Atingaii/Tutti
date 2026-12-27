import KettuKit
import SwiftUI

/// Add a computer: the account's own to connect, one Kettu already runs on, by its code, a link or
/// the owner's relay, and one it does not run on yet. The account adds no device by itself: the
/// computer, or another device of its owner, confirms.
struct AddComputerPage: View {
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var discovery = ComputerDiscovery()

  var body: some View {
    Form {
      if app.account.isSignedIn { account }

      Section {
        Button {
          app.pairing = PairingStart()
        } label: {
          ChevronRow { Label("Scan the code it shows", image: .scan) }
        }
        Button {
          // iOS may refuse this read without asking: then the scanner opens, with its own Paste.
          app.pairing = PairingStart(link: UIPasteboard.general.string)
        } label: {
          ChevronRow { Label("Type a code or paste a link", image: .keyboard) }
        }
        NavigationLink(value: AppRoute.ownRelayDiscovery) {
          LabeledContent {
            if !app.ownRelayDiscoveries.isEmpty { Text(app.ownRelayDiscoveries.count, format: .number) }
          } label: {
            Label("Find it on your own relay", image: .relay)
          }
        }
      } header: {
        Text("Tutti is already on it")
      } footer: {
        FormFootnoteMark {
          Text("On that computer: Settings › Remote control › Add device.")
        }
      }

      Section {
        NavigationLink {
          OverSSHPage()
        } label: {
          TwoLineLabel(
            title: Text("Over SSH"), note: Text("Tutti installs itself there and connects back"), icon: .server)
        }
        ShareLink(item: Self.download) {
          ChevronRow {
            LabeledContent {
              Text(verbatim: "GitHub").fixedSize()
            } label: {
              Label("Send yourself the download link", image: .share)
            }
          }
        }
      } header: {
        Text("Tutti isn’t on it yet")
      }
    }
    .foregroundStyle(Palette.ink)
    .formPage(Text("Add a computer"))
    .refreshable { await discovery.read(app) }
    .onChange(of: app.addedComputers) { dismiss() }
    .pairsComputers(discovery)
  }

  private static let download = URL(string: "https://github.com/Atingaii/Tutti/releases/latest")!

  @ViewBuilder private var account: some View {
    let rows = discovery.account
    Section {
      if let rows {
        ForEach(rows) { computer in
          AccountComputerRow(
            computer: computer, waiting: waits(computer),
            connect: { discovery.pairing = computer.host },
            answer: { if case .added(let id) = computer.state { app.pairingRequests.bringForward(id) } })
        }
        if rows.isEmpty { empty.foregroundStyle(Palette.ink3) }
        if discovery.connectable.count >= 2 { ConnectAllRow(discovery: discovery) }
      } else if discovery.failed {
        HStack {
          Text("Couldn't load your computers.").foregroundStyle(Palette.ink3)
          Spacer()
          Button("Try again") { Task { await discovery.read(app) } }.buttonStyle(.secondary(.small))
        }
      } else {
        HStack(spacing: 10) {
          DotMatrix(phase: .fetch, size: 14, tint: Palette.ink3)
          Text("Looking for your computers…").foregroundStyle(Palette.ink3)
        }
        .font(Typography.scaled(15, relativeTo: .subheadline))
      }
    } header: {
      CountedHeader(title: Text("On your account"), count: rows?.count ?? 0)
    }
  }

  private func waits(_ computer: AccountComputer) -> Bool {
    if case .added(let id) = computer.state { app.pairingRequests.waits(on: id) } else { false }
  }

  @ViewBuilder private var empty: some View {
    if !app.account.relayOn {
      Text("Your other computers show up here while the Tutti relay is on for this \(UIDevice.current.model).")
    } else if discovery.relay == .unavailable {
      Text("Your other computers show up here once the relay answers.")
    } else {
      Text("No other computers yet.")
    }
  }
}

/// Adding a computer over SSH needs a computer's own ssh and keys, so this iPhone points there and
/// connects once the new computer signs in to the account.
struct OverSSHPage: View {
  var body: some View {
    Form {
      Section {
        VStack(alignment: .leading, spacing: 0) {
          MarkTile(size: .large, white: true) { Image(icon: .terminal).font(Typography.icon(26)) }
          Text("Add it from a computer")
            .font(Typography.scaled(22, .semibold, relativeTo: .title2))
            .foregroundStyle(Palette.ink)
            .padding(.top, 18)
          Text(
            "Tutti adds a computer over SSH with the ssh and keys of a computer you use. This \(UIDevice.current.model) has neither, and never asks for them."
          )
          .font(Typography.scaled(15.5, relativeTo: .callout))
          .foregroundStyle(Palette.ink2)
          .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .padding(.bottom, 4)
        .formBareRow()
      }

      Section {
        step(
          1,
          Text(
            "In Tutti on a computer, open \(Text("Settings › Hosts › Add host › SSH").fontWeight(.medium)) and add it there."
          ))
        step(2, Text("Sign that computer in to the same Tutti account."))
        step(
          3,
          Text(
            "It shows up here under \(Text("On your account").fontWeight(.medium)). Tap \(Text("Connect").fontWeight(.medium))."
          ))
      } footer: {
        FormFootnoteMark {
          Text("Tutti uses your ssh setup and never reads or stores your keys.")
        }
      }
    }
    .formPage(Text("Over SSH")).contentMargins(.top, 4, for: .scrollContent)
  }

  private func step(_ number: Int, _ text: Text) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 12) {
      Text(number, format: .number).font(Typography.scaled(12.5, .semibold, relativeTo: .caption)).monospacedDigit()
        .foregroundStyle(Palette.ink2)
        .frame(width: 22, height: 22)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
      text.font(Typography.scaled(15.5, relativeTo: .callout))
    }
    .padding(.vertical, 3)
  }
}
