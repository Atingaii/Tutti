import KettuKit
import SwiftUI

/// The services an account can be connected from, on the page of a new Bot.
struct ExternalProviderRows: View {
  let hostId: String?

  var body: some View {
    ForEach([ExternalProvider.muse, .cue, .dots], id: \.self) { provider in
      NavigationLink(value: AppRoute.externalConnect(hostId: hostId, provider)) {
        LabeledContent {
          Text(kind(provider))
        } label: {
          HStack(spacing: 12) {
            ExternalTile(provider: provider, size: 34)
            BotRowText(Text(verbatim: provider.name), note: Text(can(provider)))
          }
        }
      }
    }
  }

  private func kind(_ provider: ExternalProvider) -> LocalizedStringKey {
    switch provider {
    case .muse: "Unofficial"
    case .cue: "Official API"
    case .dots: "Experimental"
    }
  }

  private func can(_ provider: ExternalProvider) -> LocalizedStringKey {
    switch provider {
    case .muse: "Go on with your chats, or start new ones"
    case .cue: "Go on with your chats there"
    case .dots: "One chat, text only"
    }
  }
}

/// Connects the user's account at a service as a Bot: on which computer, how one signs in and what
/// that means, then how the sign-in goes. The Bot opens as soon as it is there.
struct ExternalConnectPage: View {
  let provider: ExternalProvider

  @Environment(AppModel.self) private var app
  @State private var home: String
  @State private var name: String?
  @State private var color: ExternalColor?
  @State private var key = ""
  @State private var options: ExternalConnectOptions?
  @State private var unreadable: String?
  @State private var starting = false
  @State private var failure: String?
  @FocusState private var naming: Bool

  init(hostId: String?, provider: ExternalProvider) {
    self.provider = provider
    _home = State(initialValue: hostId ?? "")
  }

  private var host: HostModel? {
    app.host(home) ?? app.hosts.first { $0.state.isConnected } ?? app.hosts.first
  }

  private var target: ExternalSignIns.Target { .init(provider: provider) }

  var body: some View {
    if let host {
      let phase = host.externalSignIns.phase(target)
      page(host, phase)
        .task(id: "\(host.id)/\(host.state.isConnected)") { await read(host) }
        .onChange(of: phase, initial: true) { was, now in react(to: now, first: was == now, on: host) }
    } else {
      BotMissing()
    }
  }

  @ViewBuilder private func page(_ host: HostModel, _ phase: ExternalConnectState.Phase?) -> some View {
    switch phase {
    case .duplicate(let botId): duplicate(botId, on: host)
    case .preparing, .waiting, .checking: progress(phase ?? .checking, on: host)
    // The Bot opens in a moment.
    case .connected: progress(.checking, on: host)
    case .failed, .cancelled, nil: form(host, phase)
    }
  }

  // MARK: The form

  private func accounts(on host: HostModel) -> [BotView] {
    host.bots.filter { $0.external?.provider == provider }
  }

  private func form(_ host: HostModel, _ phase: ExternalConnectState.Phase?) -> some View {
    let accounts = accounts(on: host)
    let another = !accounts.isEmpty
    let ground = another ? color ?? freeColor(accounts) : nil
    let signIn = ExternalSignInForm(provider: provider, host: host, options: options)
    let title = another ? Text("Add another \(provider.name)") : Text(verbatim: provider.name)
    let go = { connect(host, name: another ? name ?? freeName(on: host) : nil, color: ground) }
    return Form {
      Section {
        VStack(spacing: 0) {
          ShrinkingHeadRoom(name: title)
          Group {
            another
              ? Text("^[\(accounts.count) account](inflect: true) connected") : Text(verbatim: provider.accountWords)
          }
          .font(Typography.scaled(14.5, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink2)
          .padding(.top, 3)
        }
        .padding(.top, -48)
        .padding(.bottom, -4)
        .formBareRow()
      }
      if another {
        Section {
          HStack(spacing: 16) {
            Text("Name").foregroundStyle(Palette.ink)
            TextField(
              "Name", text: Binding(get: { name ?? freeName(on: host) }, set: { name = $0 }),
              prompt: Text(verbatim: freeName(on: host)).foregroundStyle(Palette.faint)
            )
            .multilineTextAlignment(.trailing)
            .font(Typography.scaled(15, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink2)
            .focused($naming)
            .submitLabel(.done)
          }
          HStack(spacing: 16) {
            Text("Color").foregroundStyle(Palette.ink).frame(maxWidth: .infinity, alignment: .leading)
            ExternalSwatches(color: Binding(get: { ground }, set: { color = $0 }), optional: false)
          }
        } footer: {
          FormFootnoteMark { Text("To tell your accounts apart; you can change them later.") }
        }
      }
      Section {
        homeRow(host)
        if provider != .cue { ExternalSignInRow(form: signIn, another: another) }
        if provider == .muse, !another, signIn.obstacle == nil { programRow }
        if provider == .dots, signIn.obstacle == nil {
          row(.chat, "Chats", note: Text("Only one, and it takes text only"))
        }
      } footer: {
        if let obstacle = unreadable ?? signIn.obstacle {
          FormFootnoteMark { Text(verbatim: obstacle) }
        }
      }
      if provider == .cue {
        Section {
          ExternalKeyField(key: $key) {
            if !starting, signIn.ready(key: key) { go() }
          }
        } header: {
          Text(verbatim: "Manus API key")
        } footer: {
          FormFootnoteMark { ExternalKeyNote(computer: host.displayName) }
        }
      }
      if signIn.obstacle == nil, let risk {
        Section { Banner(tone: .warn) { risk }.formBareRow() }
      }
      if let words = failure ?? failed(phase, on: host) {
        Section { Banner(tone: .bad) { Text(verbatim: words) }.formBareRow() }
      }
    }
    .formPage(Text(verbatim: ""))
    .contentMargins(.top, 0, for: .scrollContent)
    .shrinkingHead(title) { ExternalTile(provider: provider, color: ground, size: 76) }
    .scrollDismissesKeyboard(.interactively)
    .kettuAnchoredBottomBar(ignoresKeyboardOnContent: false) {
      if signIn.obstacle == nil, unreadable == nil {
        Button(action: go) {
          provider == .muse ? Text("Sign in on \(host.displayName)") : Text("Connect")
        }
        .buttonStyle(.primary(.large, fill: true))
        .disabled(starting || !signIn.ready(key: key))
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
      }
    }
  }

  private func homeRow(_ host: HostModel) -> some View {
    BotChoiceRow(
      title: Text("Connect on"), art: AnyView(HostIcon(host.info, size: 20).foregroundStyle(Palette.iconInk)),
      value: host.displayName
    ) {
      app.hosts.map { other in
        .row(
          other.displayName, art: HostIcon(other.info, size: 18).foregroundStyle(Palette.iconInk),
          on: other.id == host.id, disabled: !other.state.isConnected
        ) {
          guard other.id != host.id else { return }
          home = other.id
          options = nil
          unreadable = nil
          failure = nil
          name = nil
          color = nil
        }
      }
    }
  }

  private var programRow: some View {
    let version = options?.muse?.version ?? ""
    let note =
      options?.muse?.installed == false
      ? Text("mused \(version), open source (MIT), a 4 MB download at sign-in")
      : Text("mused \(version), open source (MIT)")
    return row(.plug, "Connector", note: note)
  }

  private func row(_ icon: ImageResource, _ title: LocalizedStringKey, note: Text) -> some View {
    HStack(spacing: 12) {
      Image(icon: icon).font(Typography.icon(19)).foregroundStyle(Palette.iconInk).frame(width: 22)
      BotRowText(Text(title), note: note)
    }
    .accessibilityElement(children: .combine)
  }

  /// What connecting means for the account, where the service does not offer the connection itself.
  private var risk: Text? {
    switch provider {
    case .muse:
      Text(
        "**Muse does not provide this connection, and it may break Muse’s terms.** It may stop working when Muse changes, and your account may be restricted or disabled. By tapping the button below you accept this."
      )
    case .dots:
      Text(
        "**This is experimental. OpenAI does not provide this connection, and it may break OpenAI’s terms.** It may stop working at any time, and your account may be restricted or disabled. By tapping Connect you accept this."
      )
    case .cue: nil
    }
  }

  private func failed(_ phase: ExternalConnectState.Phase?, on host: HostModel) -> String? {
    guard case .failed(let reason, let message) = phase else { return nil }
    return reason.words(provider, computer: host.displayName, message: message)
  }

  private func freeName(on host: HostModel) -> String { provider.botName(taken: host.bots.map(\.name)) }

  /// The first color no other account of the service has.
  private func freeColor(_ accounts: [BotView]) -> ExternalColor {
    let taken = Set(accounts.compactMap { $0.external?.color })
    return ExternalColor.allCases.first { !taken.contains($0) } ?? .teal
  }

  // MARK: The sign-in

  private func progress(_ phase: ExternalConnectState.Phase, on host: HostModel) -> some View {
    centered {
      ExternalSignInProgress(provider: provider, phase: phase, computer: host.displayName)
    }
    .safeAreaInset(edge: .bottom) {
      VStack(spacing: 10) {
        Button("Cancel") { host.externalSignIns.cancel(target, on: host.client) }
          .buttonStyle(.secondary(.large, fill: true))
        if phase == .waiting {
          Text("Leaving this page does not stop it. It holds for 10 minutes.")
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
        }
      }
      .multilineTextAlignment(.center)
      .padding(.horizontal, 16)
      .padding(.bottom, 10)
    }
  }

  private func duplicate(_ botId: String, on host: HostModel) -> some View {
    let known = host.bot(botId)?.name ?? provider.name
    return centered {
      VStack(spacing: 0) {
        ExternalTile(provider: provider, color: host.bot(botId)?.external?.color, size: 76)
        Text("This account is already connected")
          .font(Typography.scaled(20, .semibold, relativeTo: .title3))
          .foregroundStyle(Palette.ink)
          .padding(.top, 22)
        Text("It is “\(known)” on Home.")
          .font(Typography.scaled(15, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink2)
          .padding(.top, 8)
        Button("Open \(known)") {
          host.externalSignIns.forget(target)
          app.openNew(BotRef(hostId: host.id, botId: botId))
        }
        .buttonStyle(.primary(.large))
        .padding(.top, 20)
      }
      .multilineTextAlignment(.center)
      .padding(.horizontal, 32)
    }
  }

  private func centered(@ViewBuilder content: () -> some View) -> some View {
    VStack(spacing: 0) {
      Spacer(minLength: 0)
      content()
      Spacer(minLength: 0)
      // Stands a little over the middle, where the eye looks first.
      Spacer(minLength: 0)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Palette.desk.ignoresSafeArea())
    .kettuNavigationTitle(Text("Connect \(provider.name)"), ground: Palette.desk)
    .navigationBarTitleDisplayMode(.inline)
  }

  private func read(_ host: HostModel) async {
    guard host.state.isConnected else { return }
    await host.externalSignIns.refresh(target, on: host.client)
    do {
      options = try await host.client.externalOptions(provider)
      unreadable = nil
    } catch let error as HostRequestError where error.isMethodUnavailable {
      unreadable = String(
        localized: "Tutti on \(host.displayName) is too old. Update it to connect an account there.")
    } catch is CancellationError {
    } catch {
      unreadable = host.words(for: error)
    }
  }

  private func connect(_ host: HostModel, name: String?, color: ExternalColor?) {
    naming = false
    starting = true
    failure = nil
    let named = name?.trimmingCharacters(in: .whitespacesAndNewlines)
    Task {
      defer { starting = false }
      do {
        try await host.externalSignIns.start(
          ExternalConnectRequest(
            provider: provider, name: named?.isEmpty == false ? named : nil, color: color,
            apiKey: provider == .cue ? key.trimmingCharacters(in: .whitespacesAndNewlines) : nil),
          on: host.client)
      } catch {
        failure = host.words(for: error)
      }
    }
  }

  /// Opens the Bot once it is connected. One that ended while the page was away is only put aside:
  /// its Bot is on Home.
  private func react(to phase: ExternalConnectState.Phase?, first: Bool, on host: HostModel) {
    guard let phase, phase.isOver else { return }
    if first {
      if case .failed = phase { return }
      return host.externalSignIns.forget(target)
    }
    guard case .connected(let botId) = phase else {
      if phase == .cancelled { host.externalSignIns.forget(target) }
      return
    }
    Task {
      // The Bot itself may come a moment later.
      for _ in 0..<20 where host.bot(botId) == nil { try? await Task.sleep(for: .milliseconds(150)) }
      if host.bot(botId) == nil { await host.refreshBots() }
      host.externalSignIns.forget(target)
      app.openNew(BotRef(hostId: host.id, botId: botId))
    }
  }
}
