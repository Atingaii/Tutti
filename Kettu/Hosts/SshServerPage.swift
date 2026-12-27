import KettuKit
import SwiftUI

/// One server: whether it answers, who can use it, how it is reached, and what ran on it.
struct SshServerPage: View {
  let model: SshServersModel
  let id: String
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var trusting: SshProbeResult?
  @State private var typing: Field?
  @State private var signingIn = false
  @State private var opening = false
  @State private var confirm: Confirmation?
  @State private var failure: String?

  private enum Field: String, Identifiable {
    case address, port, user, name, groups, note
    var id: String { rawValue }
  }

  private var host: HostModel { model.host }

  var body: some View {
    @Bindable var model = model
    Group {
      if let server = model.server(id) {
        Form {
          Section {
            SetHero(
              title: Text(verbatim: server.title), tag: server.tier == .production ? Text("Production") : nil,
              line: line(server)
            ) {
              Image(icon: .server).font(Typography.icon(25)).foregroundStyle(Palette.iconInk)
            } end: {
              Button {
                Task { await check() }
              } label: {
                if model.checking.contains(id) { ProgressView().controlSize(.small) } else { Text("Check") }
              }
              .buttonStyle(.secondary(.small))
              .disabled(model.checking.contains(id))
            }
            if let problem = SshProblem(model.health(server)) {
              Banner(tone: problem.serious ? .bad : .warn, icon: .alertCircle) {
                HStack {
                  problem.text.frame(maxWidth: .infinity, alignment: .leading)
                  if problem.key {
                    Button("Look") { Task { await check() } }
                      .buttonStyle(.secondary(.small)).disabled(model.checking.contains(id))
                  }
                }
              }
              .formBareRow()
            }
          }
          use(server)
          connection(server)
          records(server)
          Section { SetDanger(title: Text("Remove server…")) { askRemove(server) } }
        }
        .toolbar { ToolbarItem(placement: .topBarTrailing) { SetMore { menu(server) } } }
      } else {
        ContentUnavailableView("This server is gone", image: .server)
      }
    }
    .disabled(!host.state.isConnected)
    .heroPage(Text(verbatim: model.server(id)?.title ?? "")) {
      Image(icon: .server).font(Typography.icon(18)).foregroundStyle(Palette.iconInk)
    }
    .drawer(item: $trusting) { probe in SshKeyDrawer(model: model, probe: probe) }
    .drawer(item: $typing) { field in
      if let server = model.server(id) { editor(server, field) }
    }
    .drawer(isPresented: $signingIn) {
      if let server = model.server(id) { SshSignInDrawer(model: model, server: server) }
    }
    .confirmation($confirm)
    .failureAlert($failure)
  }

  private func line(_ server: SshVaultServer) -> Text {
    let address = Text(verbatim: server.endpoint)
    if case .ready(let ms?) = model.health(server) { return Text("\(address) · \(ms) ms") }
    return address
  }

  private func menu(_ server: SshVaultServer) -> [PopItem] {
    [
      .row(String(localized: "Rename"), icon: .rename) { typing = .name },
      .row(String(localized: "Groups"), icon: .tag, value: server.groups.isEmpty ? nil : "\(server.groups.count)") {
        typing = .groups
      },
      .row(String(localized: "What it is for"), icon: .note) { typing = .note },
      .line,
      .row(String(localized: "Copy address"), icon: .copy) { UIPasteboard.general.string = server.endpoint },
    ]
  }

  // MARK: Who can use it

  @ViewBuilder private func use(_ server: SshVaultServer) -> some View {
    let bots = host.bots.compactMap { bot -> (BotView, BotSshGrantLevel)? in
      for case .ssh(let serverId, _, let level) in bot.effectiveGrants where serverId == id { return (bot, level) }
      return nil
    }
    let held = model.leases.filter { $0.serverIds.contains(id) }
    Section {
      SetRow(
        Text("Agents"),
        note: model.snapshot.enabled
          ? Text("They ask before each connection") : Text("SSH servers are off for agents"),
        lead: .icon(.command), value: model.snapshot.enabled ? Text("Ask") : Text("Off"))
      ForEach(held) { SshLeaseRow(model: model, lease: $0) }
      ForEach(bots, id: \.0.id) { bot, level in
        SetLink(.botSettings(BotSettingsRoute(hostId: host.id, botId: bot.id))) {
          SetRow(
            Text(verbatim: bot.name),
            note: level == .exec ? Text("Bot · runs any command") : Text("Bot · only reads"),
            lead: .view(
              BotAvatarView(avatar: bot.avatar, size: 24, host: host, botId: bot.id, fallbackName: bot.name)),
            value: level == .exec ? Text("Full access") : Text("Read-only"))
        }
      }
    } header: {
      Text("Who can use it")
    } footer: {
      FormFootnoteMark { Text("A Bot only gets a server you add on its own page.") }
    }
  }

  // MARK: Connection

  private func connection(_ server: SshVaultServer) -> some View {
    Section {
      typed(.address, Text("Address"), server.host)
      typed(.port, Text("Port"), String(server.port))
      typed(.user, Text("User"), server.username)
      SetAction {
        signingIn = true
      } row: {
        SetRow(Text("Signs in with"), value: signIn(server))
      }
      SetMenu(
        Text("Jump host"),
        value: server.jumpServerId.flatMap(model.server).map { Text(verbatim: $0.title) } ?? Text("None")
      ) {
        SshJump.items(model, chosen: server.jumpServerId, except: id) { jump in
          change(server) { $0.jumpServerId = jump }
        }
      }
      SetSwitch(
        Text("Production"), note: Text("Marks it wherever it shows"),
        on: Binding(
          get: { server.tier == .production },
          set: { on in change(server) { $0.tier = on ? .production : .standard } }))
      if let key = server.hostKey {
        SetRow(
          Text("Host key"), note: Text(verbatim: key.fingerprint).font(Typography.mono(12, relativeTo: .caption)),
          noteLines: nil
        ) {}
        .textSelection(.enabled)
      }
    } header: {
      Text("Connection")
    }
  }

  private func typed(_ field: Field, _ title: Text, _ value: String) -> some View {
    SetAction {
      typing = field
    } row: {
      SetRow(title, value: Text(verbatim: value), monoValue: true)
    }
  }

  private func signIn(_ server: SshVaultServer) -> Text {
    if server.signIn == "ssh_config" { return Text(verbatim: "~/.ssh/config") }
    return model.credential(server).map { Text(verbatim: $0.summary) } ?? Text("Nothing yet")
  }

  @ViewBuilder private func editor(_ server: SshVaultServer, _ field: Field) -> some View {
    switch field {
    case .address:
      TextDrawer(
        title: Text("Address"), prompt: "server.example.com", initial: server.host,
        note: Text("Its key is checked again at the next connection."), mono: true
      ) { text in try await model.change(server) { $0.host = text } }
    case .port:
      TextDrawer(title: Text("Port"), prompt: "22", initial: String(server.port), note: nil, limit: 5, mono: true) {
        text in
        guard let port = Int(text), (1...65535).contains(port) else {
          throw SshFieldError(text: String(localized: "A port is a number from 1 to 65535."))
        }
        try await model.change(server) { $0.port = port }
      }
    case .user:
      TextDrawer(title: Text("User"), prompt: "root", initial: server.username, note: nil, mono: true) { text in
        try await model.change(server) { $0.username = text }
      }
    case .name:
      TextDrawer(
        title: Text("Rename"), prompt: server.alias, initial: server.title,
        note: Text("Agents call it \(Text(verbatim: server.alias))."), limit: 80
      ) { text in try await model.change(server) { $0.name = text } }
    case .groups:
      TextDrawer(
        title: Text("Groups"), prompt: "web, eu", initial: server.groups.joined(separator: ", "),
        note: Text("Separate them with commas. An agent can ask for a whole group.")
      ) { text in
        let groups = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        try await model.change(server) { $0.groups = groups }
      }
    case .note:
      TextDrawer(
        title: Text("What it is for"), prompt: "", initial: server.note, note: Text("Agents read it too."), limit: 500
      ) { text in try await model.change(server) { $0.note = text } }
    }
  }

  // MARK: Records

  private func records(_ server: SshVaultServer) -> some View {
    Section {
      if let command = Self.command(server, jump: server.jumpServerId.flatMap(model.server)), let project = home {
        SetAction {
          openTerminal(command, in: project)
        } row: {
          SetRow(Text("Open a terminal on it"), lead: .icon(.terminal)) {
            if opening { ProgressView().controlSize(.small) }
          }
        }
        .disabled(opening)
      }
      SetPush {
        SshAuditPage(model: model, server: server.alias)
      } label: {
        let today = model.today(on: server.alias)
        SetRow(Text("What ran here"), lead: .icon(.history), value: today > 0 ? Text("\(today) today") : nil)
      }
    }
  }

  /// The project a terminal opens in, the one used last.
  private var home: Project? { host.info.sharedBy == nil ? host.projects.first : nil }

  /// `ssh` as the computer's own shell runs it; nil for an address a shell could read as more.
  private static func command(_ server: SshVaultServer, jump: SshVaultServer?) -> String? {
    func plain(_ text: String) -> Bool {
      !text.isEmpty && !text.hasPrefix("-")
        && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._-:".contains($0)) }
    }
    func whole(_ server: SshVaultServer) -> Bool { plain(server.host) && plain(server.username) }
    guard whole(server) else { return nil }
    var parts = ["ssh"]
    if server.port != 22 { parts += ["-p", String(server.port)] }
    if let jump {
      guard whole(jump) else { return nil }
      parts += ["-J", "\(jump.username)@\(jump.host)" + (jump.port == 22 ? "" : ":\(jump.port)")]
    }
    return (parts + ["\(server.username)@\(server.host)"]).joined(separator: " ")
  }

  private func openTerminal(_ command: String, in project: Project) {
    opening = true
    Task {
      defer { opening = false }
      do {
        _ = try await TerminalClient(channel: host.terminalChannel).create(
          projectPath: project.path, cols: 80, rows: 24, command: TerminalCommand(text: command, run: true))
        app.open(.projectTerminal(hostId: host.id, path: project.path, repo: project.isRepository))
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  // MARK: Actions

  private func check() async {
    guard let probe = await model.check([id]).first else { return }
    if probe.status == .newFingerprint || probe.status == .mismatch { trusting = probe }
  }

  private func change(_ server: SshVaultServer, _ edit: @escaping (inout SshServerUpsertInput) -> Void) {
    Task {
      do { try await model.change(server, edit) } catch { failure = error.localizedDescription }
    }
  }

  private func askRemove(_ server: SshVaultServer) {
    confirm = Confirmation(
      title: String(localized: "Remove \(server.title)?"),
      message: String(
        localized: "Agents and Bots on \(host.displayName) lose it. Nothing changes on the server itself."),
      action: String(localized: "Remove")
    ) {
      Task {
        do {
          try await model.remove([server.id])
          dismiss()
        } catch {
          failure = error.localizedDescription
        }
      }
    }
  }
}

/// Why something typed for a server can't be saved.
struct SshFieldError: LocalizedError {
  let text: String
  var errorDescription: String? { text }
}

/// Another way to sign in to a server.
private struct SshSignInDrawer: View {
  let model: SshServersModel
  let server: SshVaultServer
  @Environment(\.putAway) private var putAway
  @State private var signIn = SshSignIn()
  @State private var saving = false
  @State private var failure: String?

  var body: some View {
    VStack(spacing: 0) {
      SetDrawerBar(title: Text("Sign in with"), subtitle: Text(verbatim: server.endpoint))
      SshSignInFields(model: model, signIn: $signIn)
      Button {
        save()
      } label: {
        if saving { ProgressView().controlSize(.small) } else { Text("Save") }
      }
      .buttonStyle(.primary(.large, fill: true))
      .disabled(!signIn.ready || saving || signIn.kept == server.credentialId && signIn.kept != nil)
      .padding(16)
    }
    .drawerHeight(.fit)
    .failureAlert($failure)
    .onAppear {
      if let kept = server.credentialId, model.credential(server) != nil { signIn.kept = kept }
    }
  }

  private func save() {
    saving = true
    Task {
      defer { saving = false }
      do {
        let saved = try await signIn.save(on: model.host, name: server.title, replacing: nil)
        try await model.change(server) { $0.credentialId = saved.id }
        putAway()
        await model.check([server.id])
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}

// MARK: Sign-ins

/// The keys and passwords the computer keeps for servers, each used by one or several.
struct SshCredentialsPage: View {
  let model: SshServersModel
  @State private var editing: SshCredentialMeta?
  @State private var adding = false

  var body: some View {
    let list = model.snapshot.activeCredentials
    Form {
      Section {
        if list.isEmpty {
          SetAction {
            adding = true
          } row: {
            SetRow(
              Text("Add a sign-in"), note: Text("A key, a password or an SSH agent several servers can share."),
              lead: .icon(.key), noteLines: nil
            ) {}
          }
        }
        ForEach(list) { item in
          SetAction {
            editing = item
          } row: {
            let used = model.servers.count { $0.credentialId == item.id }
            SetRow(
              Text(verbatim: item.name), note: Text("\(item.summary) · ^[\(used) server](inflect: true)"),
              lead: .icon(item.icon)
            ) {}
          }
        }
      } footer: {
        FormFootnoteMark {
          model.snapshot.plainTextSecrets
            ? Text("\(model.host.displayName) has no keychain, so passwords and keys sit in a plain file.")
            : Text("Kept in \(model.host.displayName)'s keychain. Agents never see them.")
        }
      }
    }
    .disabled(!model.host.state.isConnected)
    .formPage(Text("Sign-ins"), computer: model.host)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button("Add a sign-in", image: .plus) { adding = true }.disabled(!model.host.state.isConnected)
      }
    }
    .drawer(isPresented: $adding) { SshCredentialDrawer(model: model, existing: nil) }
    .drawer(item: $editing) { SshCredentialDrawer(model: model, existing: $0) }
  }
}

/// A sign-in's name and what it is; what is saved already never comes back, so its fields start
/// empty.
private struct SshCredentialDrawer: View {
  let model: SshServersModel
  let existing: SshCredentialMeta?
  @Environment(\.putAway) private var putAway
  @State private var name = ""
  @State private var signIn = SshSignIn()
  @State private var saving = false
  @State private var confirm: Confirmation?
  @State private var failure: String?

  private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

  var body: some View {
    VStack(spacing: 0) {
      DrawerBar(title: existing.map { Text(verbatim: $0.name) } ?? Text("Add a sign-in"))
      ScrollView {
        VStack(spacing: 0) {
          SetFieldCard {
            SetField(Text("Name"), prompt: Text("Deploy key"), text: $name)
          }
          SetGroupTitle(existing == nil ? Text("Sign in with") : Text("Replace it with"))
          SshSignInFields(model: model, signIn: $signIn, offersKept: false)
          HStack(spacing: 10) {
            if let existing {
              Button("Delete") { askRemove(existing) }.buttonStyle(.danger(.large, fill: true))
            }
            Button {
              save()
            } label: {
              if saving { ProgressView().controlSize(.small) } else { Text("Save") }
            }
            .buttonStyle(.primary(.large, fill: true))
            .disabled(!ready)
          }
          .disabled(saving)
          .padding(16)
        }
      }
      .scrollDismissesKeyboard(.interactively)
    }
    .drawerHeight(.half(520, tall: 720))
    .confirmation($confirm)
    .failureAlert($failure)
    .onAppear {
      guard let existing else { return }
      name = existing.name
      switch existing.authType {
      case .managedPassword: signIn.kind = .password
      case .managedKey:
        signIn.kind = .key
        signIn.fromFile = false
      case .keyFile:
        signIn.kind = .key
        signIn.keyFile = existing.keyFilePath ?? ""
      case .sshAgent:
        signIn.kind = .agent
        signIn.provider = existing.agentProvider ?? .system
        signIn.socket = existing.agentSocketPath ?? ""
      }
    }
  }

  /// A rename alone keeps what is saved; a new one needs all of it.
  private var ready: Bool {
    guard !trimmed.isEmpty else { return false }
    return signIn.ready || (existing != nil && trimmed != existing?.name)
  }

  private func save() {
    saving = true
    Task {
      defer { saving = false }
      do {
        if let existing, !signIn.ready {
          _ = try await model.host.client.upsertSshCredential(
            SshCredentialUpsertInput(id: existing.id, name: trimmed, authType: existing.authType))
        } else {
          _ = try await signIn.save(on: model.host, name: trimmed, replacing: existing?.id)
        }
        await model.load()
        await model.host.admin.refreshSshVault()
        putAway()
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  private func askRemove(_ item: SshCredentialMeta) {
    let used = model.servers.count { $0.credentialId == item.id }
    confirm = Confirmation(
      title: String(localized: "Delete \(item.name)?"),
      message: used == 0
        ? String(localized: "No server uses it.")
        : String(counted: "^[\(used) server](inflect: true) can't sign in until you give another one."),
      action: String(localized: "Delete")
    ) {
      Task {
        do {
          model.take(try await model.host.client.deleteSshCredential(item.id))
          putAway()
        } catch {
          failure = error.localizedDescription
        }
      }
    }
  }
}
