import KettuKit
import SwiftUI

/// Signing an agent in from this device: on its own page when the computer can hand it over, on the
/// computer's screen, or with an API key. Nothing of the account stays here. While adding an
/// account, its name comes first and the account is made once a way is picked.
struct AgentSignInDrawer: View {
  let host: HostModel
  let agent: AgentStatus
  var adding = false
  @Environment(AppModel.self) private var app
  @Environment(\.putAway) private var putAway
  @Environment(\.openURL) private var openURL
  @State private var name = ""
  @State private var step = Step.ways
  @State private var made: AgentStatus?
  @State private var page: URL?
  @State private var code = ""
  @State private var signing: Task<Void, Never>?
  @State private var busy = false
  @State private var failure: String?
  @FocusState private var naming: Bool

  private enum Step { case ways, page, key }

  private var target: AgentStatus { made ?? agent }
  private var harness: String { agent.harnessName ?? agent.name }
  private var antigravity: Bool { AgentMark.harness(agent.id) == "antigravity" }
  /// The sign-in whose page may open here; one that shows a code first, since nothing has to come
  /// back to the computer's own address.
  private var delegated: AgentStatus.AuthMethod? {
    let methods = (agent.authMethods ?? []).filter { $0.delegated == true && $0.type != "terminal" }
    return methods.first { $0.id.contains("device") } ?? methods.first
  }
  private var command: String? {
    agent.authMethods?.first { $0.type == "terminal" && $0.command?.isEmpty == false }?.command
  }
  private var named: Bool { !adding || !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
  private var onMac: Bool { DevicePlatform.hostOS(host.info.system ?? "") == .macOS }
  private var screenReady: Bool {
    host.info.sharedBy == nil && host.remoteDesktopStatus?.isReadyToConnect == true
  }

  var body: some View {
    VStack(spacing: 0) {
      switch step {
      case .ways: ways
      case .page: signInPage
      case .key: AgentKeyForm(host: host, agent: target) { putAway() }
      }
    }
    .drawerHeight(.fit)
    .failureAlert($failure, title: "Couldn't sign in")
    .onDisappear(perform: stop)
  }

  private var head: some View {
    HStack(alignment: .top, spacing: 12) {
      AgentMark(agent.id, size: 28)
      VStack(alignment: .leading, spacing: 2) {
        (adding ? Text("Add an account to \(harness)") : Text("Sign in to \(harness)"))
          .font(Typography.scaled(18, .semibold, relativeTo: .headline)).foregroundStyle(Palette.ink)
          .accessibilityAddTraits(.isHeader)
        Text("on \(host.displayName)").font(Typography.facts).foregroundStyle(Palette.ink3)
      }
      Spacer(minLength: 8)
      GlassButton(.close, label: "Close", action: putAway)
    }
    .padding(.horizontal, 20)
    .padding(.top, 20)
    .padding(.bottom, 14)
  }

  // MARK: The ways

  private var ways: some View {
    VStack(spacing: 0) {
      head
      if adding {
        SetFieldCard { SetField(Text("Name"), prompt: Text("Work"), text: $name).focused($naming) }
          .padding(.bottom, 14)
      }
      SetFieldCard {
        if delegated != nil || antigravity {
          way(
            .phone, Text("Sign in on this \(UIDevice.current.model)"),
            onMac
              ? Text("The page opens here; the sign-in stays on the Mac")
              : Text("The page opens here; the sign-in stays on the computer"), perform: openHere)
        }
        if screenReady {
          way(
            .cursor, onMac ? Text("Open the Mac's screen") : Text("Open the computer's screen"),
            Text("Sign in there yourself")
          ) {
            try await make()
            putAway()
            app.remoteDesktop = RemoteDesktopTarget(hostId: host.id)
          }
        }
        if agent.apiKey != nil {
          way(
            .key, Text("Use an API key"), onMac ? Text("Kept in the Mac's keychain") : Text("Kept on the computer")
          ) {
            try await make()
            withAnimation(.snappy) { step = .key }
          }
        }
        if let command {
          way(.copy, Text("Copy the command"), Text(verbatim: command), mono: true) {
            try await make()
            UIPasteboard.general.string = command
            putAway()
          }
        }
        if adding && delegated == nil && !antigravity && !screenReady && command == nil {
          way(.computer, Text("On the computer"), Text("Added here, signed in on \(host.displayName)")) {
            try await make()
            putAway()
          }
        }
      }
      .disabled(busy)
      if !adding && delegated == nil && !antigravity && !screenReady && agent.apiKey == nil && command == nil {
        SetNote(Text("\(harness) signs in on \(host.displayName), where it opens a browser."))
      }
      SetNote(Text("This \(UIDevice.current.model) never keeps your agents' accounts or keys."))
        .padding(.bottom, 20)
    }
  }

  private func way(
    _ icon: ImageResource, _ title: Text, _ note: Text, mono: Bool = false,
    perform: @escaping () async throws -> Void
  ) -> some View {
    Button {
      guard named else {
        naming = true
        return
      }
      busy = true
      Task {
        defer { busy = false }
        do { try await perform() } catch { failure = error.localizedDescription }
      }
    } label: {
      HStack(spacing: 12) {
        Image(icon: icon).font(Typography.icon(20)).foregroundStyle(Palette.iconInk).frame(width: 24)
        VStack(alignment: .leading, spacing: 1) {
          title.font(Typography.body).foregroundStyle(Palette.ink)
          note.font(mono ? Typography.mono(12.5, relativeTo: .footnote) : Typography.facts)
            .foregroundStyle(Palette.ink3).lineLimit(2)
        }
        .multilineTextAlignment(.leading)
        Spacer(minLength: 8)
        SetChevron()
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  /// Makes the account being added, once.
  private func make() async throws {
    guard adding, made == nil else { return }
    let id = try await host.client.addAgent(
      harnessId: AgentMark.harness(agent.id), name: name.trimmingCharacters(in: .whitespacesAndNewlines), folder: nil)
    await host.refreshAgents()
    made = host.agents.first { $0.id == id }
  }

  // MARK: The page here

  private var signInPage: some View {
    VStack(spacing: 0) {
      head
      if let page {
        if antigravity {
          SetFieldCard { SetField(Text("Code"), prompt: Text("From the page"), text: $code, mono: true) }
          SetNote(Text("Sign in on the page, then paste the code it ends on."))
        } else {
          SetNote(Text("Sign in on the page. This closes by itself once \(host.displayName) has the account."))
        }
        HStack(spacing: 10) {
          Button("Open the page") { openURL(page) }
            .buttonStyle(antigravity ? .secondary(.large, fill: true) : .primary(.large, fill: true))
          if antigravity {
            Button("Finish", action: finish)
              .buttonStyle(.primary(.large, fill: true))
              .disabled(busy || code.trimmingCharacters(in: .whitespaces).isEmpty)
          }
        }
        .padding(16)
      } else {
        HStack(spacing: 10) {
          DotMatrix(phase: .think, size: 16, tint: Palette.ink3)
          Text("Waiting for \(harness)'s page…").font(Typography.body).foregroundStyle(Palette.ink2)
        }
        .frame(maxWidth: .infinity, minHeight: 90)
        .padding(.bottom, 20)
      }
    }
  }

  private func openHere() async throws {
    try await make()
    let id = target.id
    if antigravity {
      page = try await host.client.startAntigravitySignIn(id)
      withAnimation(.snappy) { step = .page }
      if let page { openURL(page) }
      return
    }
    guard let method = delegated else { return }
    withAnimation(.snappy) { step = .page }
    let updates = host.updates()
    signing = Task {
      let links = Task {
        for await update in updates {
          guard case .event(let json) = update, json["type"]?.stringValue == "agents.signInLink",
            json["agentId"]?.stringValue == id, let url = json["url"]?.stringValue.flatMap(URL.init(string:))
          else { continue }
          withAnimation(.snappy) { page = url }
          openURL(url)
        }
      }
      defer { links.cancel() }
      do {
        try await host.client.signIn(id, method: method.id)
        await host.refreshAgents()
        signing = nil
        putAway()
      } catch {
        guard !Task.isCancelled else { return }
        withAnimation(.snappy) { step = .ways }
        page = nil
        failure = error.localizedDescription
      }
    }
  }

  private func finish() {
    busy = true
    let typed = code.trimmingCharacters(in: .whitespacesAndNewlines)
    Task {
      defer { busy = false }
      do {
        try await host.client.finishAntigravitySignIn(target.id, code: typed)
        page = nil
        await host.refreshAgents()
        putAway()
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  /// A drawer put away mid-way stops the sign-in on the computer too.
  private func stop() {
    let id = target.id
    if let signing {
      signing.cancel()
      Task { try? await host.client.cancelSignIn(id) }
    } else if antigravity, page != nil {
      Task { try? await host.client.cancelAntigravitySignIn(id) }
    }
    code = ""
  }
}
