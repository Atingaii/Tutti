import KettuKit
import SwiftUI

/// The SSH servers agents on a computer may ask for: each with whether it answers, what to settle
/// first under the one that needs it, and what ran on them.
struct SshServersPage: View {
  let host: HostModel
  @State private var model: SshServersModel
  @State private var adding = false
  @State private var trusting: SshProbeResult?
  @State private var query = ""
  @State private var confirm: Confirmation?

  init(host: HostModel) {
    self.host = host
    _model = State(initialValue: SshServersModel(host: host))
  }

  var body: some View {
    Form {
      if model.unsupported {
        Section { NeedsNewerKettu(host: host, icon: .server) }
      } else if !model.loaded {
        Section { LoadingRow(host: host) }
      } else {
        Section {
          SetSwitch(
            Text("Let agents use SSH servers"),
            note: Text("Agents ask you before each connection, and every command goes in the audit log."),
            on: Binding(get: { model.snapshot.enabled }, set: { model.setEnabled($0) }))
        } footer: {
          if model.snapshot.plainTextSecrets {
            FormFootnoteMark { Text("\(host.displayName) has no keychain, so passwords and keys sit in a plain file.") }
          }
        }
        servers
        if !model.leases.isEmpty { inUse }
        if !model.forwards.isEmpty { ports }
        records
      }
    }
    .disabled(model.loaded && !host.state.isConnected)
    .formPage(Text("SSH servers"), computer: host)
    .toolbar {
      if !model.unsupported {
        ToolbarItem(placement: .topBarTrailing) {
          Button("Add server", image: .plus) { adding = true }
            .disabled(!host.state.isConnected || !model.loaded)
        }
      }
    }
    .refreshable {
      await model.load()
      await model.check(model.servers.map(\.id))
    }
    .task(id: host.state.isConnected) { await model.follow() }
    .drawer(isPresented: $adding) { SshAddDrawer(model: model) }
    .drawer(item: $trusting) { probe in SshKeyDrawer(model: model, probe: probe) }
    .confirmation($confirm)
    .failureAlert($model.failure)
  }

  // MARK: Servers

  private var servers: some View {
    let all = model.servers
    let shown = all.filter { server in
      query.isEmpty
        || "\(server.title) \(server.endpoint) \(server.groups.joined(separator: " "))"
          .localizedCaseInsensitiveContains(query)
    }
    return Section {
      if all.count > 12 {
        SearchField(prompt: Text("Search servers"), text: $query)
      }
      if all.isEmpty {
        SetAction {
          adding = true
        } row: {
          SetRow(
            Text("Add a server"),
            note: Text("Agents can then read its logs and run commands there, each time you say yes."),
            lead: .icon(.server), noteLines: nil
          ) {}
        }
      }
      ForEach(shown) { server in
        SshServerRow(model: model, server: server) { trusting = $0 }
      }
    } header: {
      SetHead(title: Text("Servers"), count: all.count) {
        if !all.isEmpty { tally(all).fontWeight(.regular) }
      }
    }
  }

  /// "5 ready, 1 needs you".
  private func tally(_ servers: [SshVaultServer]) -> Text {
    var ready = 0
    var waiting = 0
    for server in servers {
      let health = model.health(server)
      if case .ready = health { ready += 1 }
      if health.needsYou { waiting += 1 }
    }
    switch (ready, waiting) {
    case (0, 0): return Text(verbatim: "")
    case (_, 0): return Text("\(ready) ready")
    case (0, _): return Text("\(waiting) need you")
    default: return Text("\(Text("\(ready) ready")), \(Text("\(waiting) need you"))")
    }
  }

  // MARK: In use

  private var inUse: some View {
    Section {
      ForEach(model.leases) { lease in SshLeaseRow(model: model, lease: lease) }
    } header: {
      SetHead(title: Text("In use now"), count: model.leases.count) {
        SetHeadButton(title: Text("End all")) {
          confirm = Confirmation(
            title: String(localized: "End all SSH access?"),
            message: String(localized: "Agents on \(host.displayName) ask you again before the next connection."),
            action: String(localized: "End all")
          ) { model.endAll() }
        }
      }
    }
  }

  private var ports: some View {
    Section {
      ForEach(model.forwards) { forward in
        SetRow(
          Text(verbatim: forward.serverAlias),
          note: Text(
            verbatim: "\(forward.localHost):\(forward.localPort) → \(forward.remoteHost):\(forward.remotePort)"),
          lead: .icon(.link)
        ) {
          Button("Close") { model.close(forward) }.buttonStyle(.secondary(.small))
        }
      }
    } header: {
      SetHead(Text("Open ports"), count: model.forwards.count)
    }
  }

  // MARK: Records

  private var records: some View {
    Section {
      SetPush {
        SshAuditPage(model: model)
      } label: {
        let today = model.today()
        SetRow(
          Text("Audit log"), note: last, lead: .icon(.history), value: today > 0 ? Text("\(today) today") : nil)
      }
      SetPush {
        SshCredentialsPage(model: model)
      } label: {
        let count = model.snapshot.activeCredentials.count
        SetRow(
          Text("Sign-ins"), lead: .icon(.key), value: count == 0 ? Text("None") : Text(count, format: .number))
      }
    }
  }

  /// "Last: api-staging, 9:12".
  private var last: Text? {
    guard let record = model.records.first, let server = record.servers.first else { return nil }
    let date = Date(timeIntervalSince1970: record.timestamp / 1000)
    let time =
      Calendar.current.isDateInToday(date)
      ? date.formatted(date: .omitted, time: .shortened) : date.formatted(.dateTime.month(.abbreviated).day())
    return Text("Last: \(server), \(time)")
  }
}

/// A server in the list, with what needs settling under it.
private struct SshServerRow: View {
  let model: SshServersModel
  let server: SshVaultServer
  let settle: (SshProbeResult) -> Void

  var body: some View {
    let health = model.health(server)
    VStack(spacing: 8) {
      SetPush {
        SshServerPage(model: model, id: server.id)
      } label: {
        SetRow(
          Text(verbatim: server.title), note: line, tag: server.tier == .production ? Text("Production") : nil,
          lead: .icon(.server)
        ) {
          switch health {
          case .ready(let ms): SshDot(ms: ms)
          case .gitOnly: SetValue(text: Text("Git only"))
          case .unknown, .newKey, .changedKey, .failed: EmptyView()
          }
        }
      }
      if let problem = SshProblem(health) {
        HStack(spacing: 10) {
          problem.text
            .font(Typography.scaled(13.5, relativeTo: .footnote))
            .foregroundStyle(problem.serious ? Palette.danger : Palette.warning)
            .frame(maxWidth: .infinity, alignment: .leading)
          Button {
            Task { await look() }
          } label: {
            if model.checking.contains(server.id) {
              ProgressView().controlSize(.small)
            } else {
              problem.key ? Text("Look") : Text("Try again")
            }
          }
          .buttonStyle(.secondary(.small))
          .disabled(model.checking.contains(server.id))
        }
        .padding(.leading, 34)
      }
    }
  }

  /// "ops@10.0.8.31 · through api-staging".
  private var line: Text {
    guard let jump = server.jumpServerId.flatMap(model.server) else { return Text(verbatim: server.endpoint) }
    return Text("\(server.endpoint) · through \(jump.title)")
  }

  /// The key it answers with now, which the drawer then shows.
  private func look() async {
    guard let probe = await model.check([server.id]).first else { return }
    if probe.status == .newFingerprint || probe.status == .mismatch { settle(probe) }
  }
}

/// What a server waits for, in words.
struct SshProblem {
  let text: Text
  /// In red, for what may be an attack or keeps it from answering.
  let serious: Bool
  /// Whether it is about the server's key, which the owner settles.
  let key: Bool

  init?(_ health: SshServersModel.Health) {
    switch health {
    case .newKey:
      text = Text("You haven't trusted its key yet")
      serious = false
      key = true
    case .changedKey:
      text = Text("Its host key has changed")
      serious = true
      key = true
    case .failed(let why):
      text = Text(verbatim: why)
      serious = true
      key = false
    case .unknown, .ready, .gitOnly: return nil
    }
  }
}

/// A server that answers: a green dot and how fast.
struct SshDot: View {
  let ms: Int?

  var body: some View {
    HStack(spacing: 6) {
      Circle().fill(Palette.ok).frame(width: 7, height: 7)
      if let ms { Text("\(ms) ms").monospacedDigit() } else { Text("Ready") }
    }
  }
}

/// Access a session holds to servers now, with End.
struct SshLeaseRow: View {
  let model: SshServersModel
  let lease: SshAccessLease

  var body: some View {
    let session = model.host.summaries[lease.sessionId]
    SetRow(
      Text(verbatim: session?.title ?? lease.serverAliases.joined(separator: ", ")), note: line(named: session != nil),
      lead: session.map { .agent($0.agentId) } ?? .icon(.chat), noteLines: nil
    ) {
      Button("End") { model.end(lease) }.buttonStyle(.secondary(.small))
    }
  }

  private func line(named: Bool) -> Text {
    let access = lease.level == .exec ? Text("runs commands") : Text("only reads")
    let until =
      lease.expiresAt.map { at in
        Text("until \(Date(timeIntervalSince1970: at / 1000).formatted(date: .omitted, time: .shortened))")
      } ?? Text("for this session")
    guard named else { return Text("\(access) · \(until)") }
    return Text("\(Text(verbatim: lease.serverAliases.joined(separator: ", "))) · \(access) · \(until)")
  }
}

// MARK: Keys

/// A server's key to settle: its first one, or another one than was trusted, which stays blocked
/// unless the owner says otherwise.
struct SshKeyDrawer: View {
  let model: SshServersModel
  let probe: SshProbeResult
  /// The first key was refused, which leaves a server just being added out.
  var refused: (() -> Void)?
  var trusted: (() -> Void)?
  @Environment(\.putAway) private var putAway
  @State private var busy = false
  @State private var failure: String?

  private var changed: Bool { probe.status == .mismatch }

  var body: some View {
    let server = model.server(probe.serverId)
    VStack(spacing: 0) {
      SetDrawerBar(
        title: changed
          ? Text("\(server?.title ?? probe.alias)'s host key has changed")
          : Text("First time connecting to this server"),
        subtitle: Text(verbatim: server?.endpoint ?? "\(probe.username)@\(probe.host)"))
      SshKeyBody(model: model, probe: probe, busy: busy, failure: $failure) {
        refused?()
        putAway()
      } trust: {
        trust()
      }
    }
    .drawerHeight(.fit)
  }

  private func trust() {
    busy = true
    Task {
      defer { busy = false }
      do {
        try await model.trust(probe)
        trusted?()
        putAway()
        await model.check([probe.serverId])
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}

/// The fingerprints and the two answers, for a drawer of their own or a step of adding a server.
struct SshKeyBody: View {
  let model: SshServersModel
  let probe: SshProbeResult
  let busy: Bool
  @Binding var failure: String?
  let refuse: () -> Void
  let trust: () -> Void

  private var changed: Bool { probe.status == .mismatch }

  var body: some View {
    VStack(spacing: 0) {
      card.padding(.horizontal, 16)
      if !changed {
        SetNote(
          Text("On the server: \(Text(verbatim: command).font(Typography.mono(12, relativeTo: .footnote)))"))
      }
      HStack(spacing: 10) {
        Button(action: refuse) {
          Label(changed ? "Keep blocked" : "Don't trust", image: .close).labelStyle(SetAnswerLabel())
        }
        .setAnswer(yes: false)
        Button(action: trust) {
          if busy {
            ProgressView()
          } else {
            Label(changed ? "Trust new key" : "Trust", image: .check).labelStyle(SetAnswerLabel())
          }
        }
        .setAnswer(yes: true, quiet: changed)
      }
      .disabled(busy)
      .padding(16)
    }
    .failureAlert($failure)
  }

  private var card: some View {
    let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
    return VStack(alignment: .leading, spacing: 10) {
      (changed
        ? Text("It was reinstalled, or someone is in between. Nothing signs in until you decide.")
        : Text("Check that its fingerprint is the one you expect."))
        .font(Typography.scaled(14.5, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink)
        .fixedSize(horizontal: false, vertical: true)
      if changed {
        if let expected = probe.expectedFingerprint { key(trustedLine, nil, expected) }
        if let now = probe.fingerprint { key(Text("Now"), nil, now) }
      } else if let print = probe.fingerprint {
        key(nil, probe.algorithm, print)
      }
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background {
      if changed {
        shape.fill(Color(light: 0xDC3F3A, 0.06, dark: 0xE5534B, 0.12))
          .overlay { shape.strokeBorder(Color(light: 0xDC3F3A, 0.28, dark: 0xE5534B, 0.4), lineWidth: 0.75) }
      } else {
        Color.clear.raised(.card, in: shape)
      }
    }
  }

  private func key(_ title: Text?, _ algorithm: String?, _ fingerprint: String) -> some View {
    VStack(alignment: .leading, spacing: 1) {
      if let title { title.foregroundStyle(Palette.ink3) }
      Text(verbatim: [algorithm.map(Self.short), fingerprint].compactMap { $0 }.joined(separator: " "))
        .foregroundStyle(Palette.ink)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
    }
    .font(Typography.mono(13, relativeTo: .footnote))
  }

  /// "Trusted Nov 3".
  private var trustedLine: Text {
    guard let at = model.server(probe.serverId)?.hostKey?.verifiedAt, at > 0 else { return Text("Trusted before") }
    return Text("Trusted \(Date(timeIntervalSince1970: at / 1000).formatted(.dateTime.month(.abbreviated).day()))")
  }

  /// "ssh-ed25519" as "ED25519".
  private static func short(_ algorithm: String) -> String {
    let name = algorithm.lowercased()
    if name.contains("ed25519") { return "ED25519" }
    if name.contains("ecdsa") { return "ECDSA" }
    if name.contains("rsa") { return "RSA" }
    return algorithm
  }

  private var command: String {
    let name = Self.short(probe.algorithm ?? "ed25519").lowercased()
    return "ssh-keygen -lf /etc/ssh/ssh_host_\(name)_key.pub"
  }
}

/// An answer's mark and word side by side.
struct SetAnswerLabel: LabelStyle {
  func makeBody(configuration: Configuration) -> some View {
    HStack(spacing: 7) {
      configuration.icon.font(Typography.icon(17, .semibold))
      configuration.title
    }
  }
}

// MARK: Adding

/// Adding servers: one typed in and tried at once, or several from the computer's own SSH config.
private struct SshAddDrawer: View {
  let model: SshServersModel

  private enum Way { case typed, config }

  @Environment(\.putAway) private var putAway
  @State private var way = Way.typed
  @State private var found: [SshConfigCandidate]?
  @State private var unread: String?
  /// The key the server answered with, waiting for an answer.
  @State private var probe: SshProbeResult?
  @State private var made: SshServerForm.Made?
  @State private var trusting = false
  @State private var refusal: String?
  @State private var failure: String?

  private var host: HostModel { model.host }

  var body: some View {
    VStack(spacing: 0) {
      SetDrawerBar(
        title: probe == nil ? Text("Add server") : Text("First time connecting to this server"),
        subtitle: probe.map { Text(verbatim: "\($0.username)@\($0.host)\($0.port == 22 ? "" : ":\($0.port)")") })
      if let probe {
        ScrollView {
          SshKeyBody(model: model, probe: probe, busy: trusting, failure: $failure, refuse: refuse, trust: trust)
        }
      } else {
        Segmented(selection: $way, options: [.typed, .config], large: true) { option in
          switch option {
          case .typed: Text("Enter manually")
          case .config: found.map { Text("From SSH config · \($0.count)") } ?? Text("From SSH config")
          }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        switch way {
        case .typed:
          SshServerForm(model: model, made: $made, refusal: $refusal) { settle($0) }
        case .config:
          SshConfigPicks(model: model, found: found, unread: unread) { putAway() }
        }
      }
    }
    .drawerHeight(.full)
    .task {
      do {
        found = try await host.client.sshConfigHosts()
      } catch is CancellationError {
        return
      } catch {
        unread = error.localizedDescription
        found = []
      }
    }
  }

  /// What the first connection came to: its key to look at, in, or why not.
  private func settle(_ result: SshProbeResult?) {
    switch result?.status {
    case .newFingerprint, .mismatch: withAnimation(.snappy) { probe = result }
    case .verified, .gitOnly: putAway()
    case .authFailed: refusal = String(localized: "It refused the sign-in. Check the user and the password or key.")
    case .unreachable, .error, nil:
      refusal = result?.error ?? String(localized: "It can't be reached from \(host.displayName).")
    }
  }

  private func trust() {
    guard let probe else { return }
    trusting = true
    Task {
      defer { trusting = false }
      do {
        try await model.trust(probe)
        let next = await model.check([probe.serverId]).first
        withAnimation(.snappy) { self.probe = nil }
        settle(next)
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  /// A server whose first key is not trusted is not added.
  private func refuse() {
    if let made { Task { await made.undo(model) } }
    putAway()
  }
}

/// The hosts of the computer's `~/.ssh/config`, to pick from.
private struct SshConfigPicks: View {
  let model: SshServersModel
  let found: [SshConfigCandidate]?
  let unread: String?
  let done: () -> Void
  @State private var chosen: Set<String> = []
  @State private var adding = false
  @State private var failure: String?

  var body: some View {
    let list = found ?? []
    let free = list.filter { !$0.alreadyAdded }
    Form {
      if found == nil {
        Section { FormLoadingRow() }
      } else if list.isEmpty {
        Section {
          SetRow(
            unread == nil ? Text("No servers in ~/.ssh/config") : Text("~/.ssh/config could not be read"),
            note: unread.map { Text(verbatim: $0) } ?? Text("Add one by hand instead."), lead: .icon(.server),
            noteLines: nil
          ) {}
        }
      } else {
        Section {
          ForEach(list) { row($0) }
        } header: {
          SetHead(title: Text("In ~/.ssh/config"), count: list.count) {
            if !free.isEmpty {
              let all = chosen.count == free.count
              SetHeadButton(title: all ? Text("Select none") : Text("Select all")) {
                chosen = all ? [] : Set(free.map(\.id))
              }
            }
          }
        } footer: {
          FormFootnoteMark { Text("The keys stay where they are; Tutti only reads which one to use.") }
        }
      }
    }
    .deskForm()
    .contentMargins(.bottom, 80, for: .scrollContent)
    .overlay(alignment: .bottom) {
      if !free.isEmpty {
        SetPickBar(
          chosen: Text("\(chosen.count) selected"), action: chosen.isEmpty ? Text("Add") : Text("Add \(chosen.count)"),
          busy: adding, off: chosen.isEmpty, run: { add(list) })
      }
    }
    .ignoresSafeArea(.keyboard, edges: .bottom)
    .failureAlert($failure)
  }

  private func row(_ item: SshConfigCandidate) -> some View {
    let on = chosen.contains(item.id)
    return Button {
      if on { chosen.remove(item.id) } else { chosen.insert(item.id) }
    } label: {
      SetRow(Text(verbatim: item.alias), note: line(item), lead: .icon(.server)) {
        if item.alreadyAdded { SetValue(text: Text("Added")) } else { SetPick(on: on) }
      }
    }
    .disabled(item.alreadyAdded)
    .accessibilityAddTraits(on ? .isSelected : [])
  }

  private func line(_ item: SshConfigCandidate) -> Text {
    let user = item.username.isEmpty ? item.host : "\(item.username)@\(item.host)"
    let address = Text(verbatim: item.port == 22 ? user : "\(user):\(item.port)")
    if let jump = item.jumpAlias { return Text("\(address) · through \(jump)") }
    return item.gitOnly ? Text("\(address) · Git only") : address
  }

  private func add(_ list: [SshConfigCandidate]) {
    adding = true
    Task {
      defer { adding = false }
      do {
        _ = try await model.host.client.importSshServers(list.filter { chosen.contains($0.id) })
        let before = Set(model.servers.map(\.id))
        await model.load()
        await model.host.admin.refreshSshVault()
        let added = model.servers.map(\.id).filter { !before.contains($0) }
        done()
        await model.check(added)
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}
