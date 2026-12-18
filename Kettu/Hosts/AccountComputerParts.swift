import KettuKit
import SwiftUI

extension AccountComputer {
  /// As a computer's mark draws it: by the platform the relay names, else by the account's client.
  var info: HostInfo {
    if let platform {
      return AccountHost(relayId: id, publicKey: Data(), name: name, platform: platform, relays: []).info
    }
    return client?.hostInfo ?? HostInfo(id: id, name: name, kind: .desktop)
  }

  var signal: HostSignal {
    switch state {
    case .connect, .added: .online
    case .remoteOff, .offline: .offline
    }
  }

  /// "Online · macOS"、"Online · macOS · relay.example.com"、"Added"、"Remote access is off" 等。
  func status(waiting: Bool, now: Date = .now) -> Text {
    switch state {
    case .connect(let host):
      let relayName = host.ownRelayOrigin.map(OwnRelay.name)
      return Text(
        verbatim: [String(localized: "Online"), info.system, relayName].compactMap { $0 }.joined(separator: " · "))
    case .added:
      return waiting ? Text("Waiting for you").foregroundStyle(Palette.att) : Text("Added")
    case .remoteOff:
      return Text("Remote access is off")
    case .offline(let seen?):
      return Text("Offline · last seen \(seen.formatted(.relative(presentation: .named, unitsStyle: .wide)))")
    case .offline(nil):
      return Text("Offline")
    }
  }

  /// What to do on the computer itself, for one that is on but not listed.
  static var remoteOffNote: Text {
    Text(
      "Remote access is off on it, or it is hidden from this account's devices. Turn it on in its Settings › Remote access."
    )
  }
}

/// One of the account's computers in Add a computer: its mark, name and state, and its next step at
/// the end: Connect, Answer for a request that waits on it, or nothing.
struct AccountComputerRow: View {
  let computer: AccountComputer
  let waiting: Bool
  let connect: () -> Void
  let answer: () -> Void

  var body: some View {
    let away = computer.signal == .offline
    HStack(alignment: computer.state == .remoteOff ? .top : .center, spacing: 12) {
      MarkTile { HostIcon(computer.info, size: 20) }.opacity(away ? 0.45 : 1)
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: computer.name)
          .font(Typography.scaled(16.5, .medium, relativeTo: .callout))
          .foregroundStyle(away ? Palette.ink2 : Palette.ink)
          .lineLimit(1)
        HStack(spacing: 6) {
          if case .added = computer.state, !waiting {
            Image(icon: .check).font(Typography.icon(14)).foregroundStyle(Palette.success)
          } else {
            ConnectionMark(signal: computer.signal, size: 8)
          }
          computer.status(waiting: waiting).lineLimit(1)
        }
        .font(Typography.scaled(14, relativeTo: .footnote))
        .foregroundStyle(away ? Palette.ink3 : Palette.ink2)
        if computer.state == .remoteOff {
          AccountComputer.remoteOffNote
            .font(Typography.scaled(13.5, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 2)
        }
      }
      Spacer(minLength: 4)
      switch computer.state {
      case .connect:
        Button("Connect", action: connect).buttonStyle(.primary(.regular))
      case .added where waiting:
        Button("Answer", action: answer).buttonStyle(.secondary(.regular))
      default:
        EmptyView()
      }
    }
    .padding(.vertical, 2)
  }
}

/// Connecting several of the account's computers at once: each pairs on its own, and the code
/// shown is worked out from all of them, so one Codes match confirms them all. Under it each
/// computer shows its own code too, for confirming where only that computer's code shows.
@Observable
final class GroupPairingModel {
  struct Member: Identifiable {
    let host: AccountHost
    let pairing: AccountPairing
    var step = AccountPairing.Step.connecting
    var transcript: DiscoveryTranscript?
    var id: String { host.relayId }

    var code: String? {
      if case .compare(let code, _) = step { code } else { nil }
    }
    var matched: Bool {
      switch step {
      case .compare(_, true), .added: true
      default: false
      }
    }
    var ended: Bool {
      switch step {
      case .added, .failed: true
      default: false
      }
    }
  }

  let group: PairGroup
  private(set) var members: [Member]
  @ObservationIgnored private weak var app: AppModel?
  @ObservationIgnored private var tasks: [Task<Void, Never>] = []
  /// A gallery's group, whose steps are drawn and never run.
  @ObservationIgnored private var staged = false

  init?(hosts: [AccountHost], app: AppModel) {
    guard let group = PairGroup(hosts: hosts.map(\.relayId)) else { return nil }
    self.group = group
    self.app = app
    // In the group's order, which the code is worked out in.
    members = group.hosts.compactMap { id in
      hosts.first { $0.relayId == id }.map { Member(host: $0, pairing: app.accountPairing($0, group: group)) }
    }
  }

  #if DEBUG
    convenience init?(
      gallery hosts: [AccountHost], app: AppModel, steps: [AccountPairing.Step], transcripts: [DiscoveryTranscript]
    ) {
      self.init(hosts: hosts, app: app)
      staged = true
      for (index, host) in hosts.enumerated() {
        update(host.relayId) {
          $0.step = steps[index]
          $0.transcript = transcripts[index]
        }
      }
    }
  #endif

  /// The code of every exchange, once each has its own.
  var code: String? {
    let parts = members.compactMap { member in member.transcript.map { (relayId: member.id, transcript: $0) } }
    guard parts.count == members.count else { return nil }
    return Discovery.groupCode(parts)
  }

  /// Whether the group's Codes match still has a computer to confirm.
  var canMatchAll: Bool { code != nil && members.contains { !$0.matched && !$0.ended } }
  var allEnded: Bool { members.allSatisfy(\.ended) }

  func start() {
    guard tasks.isEmpty, !staged else { return }
    for member in members {
      let pairing = member.pairing
      let id = member.id
      tasks.append(
        Task { [weak self] in
          for await step in pairing.steps() {
            guard let self else { return }
            let transcript = await pairing.transcript
            self.update(id) {
              $0.step = step
              if let transcript { $0.transcript = transcript }
            }
            if case .added(let known) = step { self.app?.added(known) }
          }
        })
    }
  }

  private func update(_ id: String, _ change: (inout Member) -> Void) {
    guard let index = members.firstIndex(where: { $0.id == id }) else { return }
    change(&members[index])
  }

  /// The user saw the group's code on a computer or another device: every exchange is confirmed.
  func matchAll() {
    for member in members where !member.matched && !member.ended {
      Task { await member.pairing.match(true) }
    }
  }

  func match(_ member: Member) {
    Task { await member.pairing.match(true) }
  }

  func cancel() {
    for member in members where !member.ended { Task { await member.pairing.cancel() } }
    tasks.forEach { $0.cancel() }
  }
}

/// The sheet of a group: the code for all of them with Codes match, then each computer with its
/// own code, its own Codes match and how it is going.
struct GroupPairSheet: View {
  @State var model: GroupPairingModel
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      Form {
        Section {
          VStack(spacing: 12) {
            PairCodeDigits(code: model.code, dim: !model.canMatchAll)
            Text(
              "Check that the computers, or another of your devices, show this code. One Codes match confirms them all."
            )
            .font(Typography.scaled(14, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink2)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            if model.members.contains(where: { $0.host.info.kind == .server }) {
              Text(
                "Headless server? Approve on a paired Tutti desktop or phone, or run kettu requests and kettu requests add in its terminal."
              )
              .font(Typography.scaled(13, relativeTo: .footnote))
              .foregroundStyle(Palette.ink3)
              .multilineTextAlignment(.center)
              .fixedSize(horizontal: false, vertical: true)
            }
            Button {
              model.matchAll()
            } label: {
              Label("Codes match", image: .check)
            }
            .buttonStyle(.primary(.large, fill: true))
            .disabled(!model.canMatchAll)
          }
          .padding(.vertical, 6)
          .formBareRow()
        }
        Section {
          ForEach(model.members) { member in
            GroupMemberRow(member: member) { model.match(member) }
          }
        } header: {
          Text("Each computer")
        } footer: {
          FormFootnoteMark {
            Text("A computer's own window shows only its own code; confirm with that one there.")
          }
        }
      }
      .formPage(Text("Connect ^[\(model.members.count) computer](inflect: true)"), density: .compact)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(model.allEnded ? "Done" : "Cancel") {
            model.cancel()
            dismiss()
          }
        }
      }
    }
    .interactiveDismissDisabled(!model.allEnded)
    .task { model.start() }
  }
}

private struct GroupMemberRow: View {
  let member: GroupPairingModel.Member
  let match: () -> Void

  var body: some View {
    HStack(spacing: 12) {
      MarkTile { HostIcon(member.host.info, size: 20) }
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: member.host.name)
          .font(Typography.scaled(16, .medium, relativeTo: .callout))
          .lineLimit(1)
        if let code = member.code, !member.matched {
          // Its own code, to compare where only this computer's shows.
          Text(verbatim: "\(code.prefix(3)) \(code.suffix(3))")
            .font(Typography.mono(15, relativeTo: .callout).weight(.semibold))
            .foregroundStyle(Palette.ink2)
        } else {
          state
            .font(Typography.scaled(13.5, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .lineLimit(2)
        }
      }
      Spacer(minLength: 4)
      if member.code != nil, !member.matched {
        Button("Codes match", action: match).buttonStyle(.secondary(.small)).fixedSize()
      }
    }
    .padding(.vertical, 2)
  }

  private var state: Text {
    switch member.step {
    case .connecting: Text("Connecting…")
    // Before it is matched, its row shows its code instead.
    case .compare: Text("Waiting to be added there or on another of your devices")
    case .added: Text("Added").foregroundStyle(Palette.success)
    case .failed(let failure):
      AccountPairingAlert(name: member.host.name, failure: failure, ownRelayOrigin: member.host.ownRelayOrigin)
        .title.foregroundStyle(Palette.danger)
    }
  }
}

extension GroupPairingModel: Identifiable {
  var id: String { group.id }
}
