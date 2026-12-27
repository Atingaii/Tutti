import KettuKit
import SwiftUI

// Signing in at an external Bot's service. The computer does it; this device starts it, follows it
// and says what is left to do there.

/// The sign-ins started here on one computer, and how each goes. They go on at the computer when
/// their page is left, so they are kept here rather than with the page.
@MainActor @Observable
final class ExternalSignIns {
  /// What a sign-in is for: a new Bot of a service, or one that has to sign in again.
  struct Target: Hashable {
    var provider: ExternalProvider
    var botId: String?
  }

  private var attempts: [Target: String] = [:]
  private var states: [String: ExternalConnectState] = [:]

  /// How the last sign-in for `target` goes; nil without one.
  func phase(_ target: Target) -> ExternalConnectState.Phase? {
    attempts[target].map { states[$0]?.phase ?? .preparing(percent: nil) }
  }

  /// Takes in what the computer tells, which may come before the answer that names the sign-in. One
  /// that is over stays over.
  func hear(_ state: ExternalConnectState) {
    if states[state.connectId]?.phase.isOver != true { states[state.connectId] = state }
  }

  func start(_ request: ExternalConnectRequest, on client: HostClient) async throws {
    let target = Target(provider: request.provider, botId: request.botId)
    attempts[target] = try await client.connectExternal(request)
    await refresh(target, on: client)
  }

  /// Asks how it goes, for what was missed while the computer was out of reach.
  func refresh(_ target: Target, on client: HostClient) async {
    guard let id = attempts[target], states[id]?.phase.isOver != true else { return }
    do {
      if let state = try await client.externalConnectState(id) {
        hear(state)
      } else if attempts[target] == id {
        // The computer started anew and knows nothing of it.
        attempts[target] = nil
      }
    } catch {}
  }

  func cancel(_ target: Target, on client: HostClient) {
    guard let id = attempts[target] else { return }
    attempts[target] = nil
    Task { try? await client.cancelExternalConnect(id) }
  }

  /// Forgets one that is over.
  func forget(_ target: Target) { attempts[target] = nil }
}

extension ExternalConnectFailure {
  /// Why it failed and what to do about it.
  func words(_ provider: ExternalProvider, computer: String, message: String) -> String {
    switch self {
    case .signedOut: String(localized: "You were not signed in. Try again.")
    case .wrongKey: String(localized: "This key does not work. Check that you copied all of it.")
    case .otherAccount:
      String(localized: "That is a different account. To connect it, add it from New Bot.")
    case .noBrowser:
      String(localized: "No browser that can be used was found on \(computer). Install Chrome or Edge there first.")
    case .noCodex: String(localized: "Codex is not installed on \(computer). Install it, then connect.")
    case .noDot: String(localized: "This ChatGPT account has no dots yet. Open it in ChatGPT first.")
    case .notForComputer: String(localized: "\(provider.name) cannot be connected on \(computer) yet.")
    case .unreachable:
      String(
        localized:
          "\(provider.name) did not answer. Try again in a moment, and check the network of \(computer) if it still fails."
      )
    case .failed:
      message.isEmpty
        ? String(localized: "Not connected. Try again.") : String(localized: "Not connected: \(message)")
    }
  }
}

extension ExternalProvider {
  /// "Your Muse account", as the pages about it say whose it is.
  var accountWords: String {
    self == .dots ? String(localized: "Your ChatGPT account") : String(localized: "Your \(name) account")
  }
}

/// What the user has to do for a sign-in with what the computer has for it, and the button that
/// starts it. The page that connects an account and the drawer that signs in again share it.
struct ExternalSignInForm {
  let provider: ExternalProvider
  let host: HostModel
  let options: ExternalConnectOptions?

  /// What keeps the sign-in from being started here; nil when it can be.
  var obstacle: String? {
    switch provider {
    case .muse where options?.muse?.available == false:
      String(localized: "\(provider.name) cannot be connected on \(host.displayName) yet.")
    case .dots where options?.dots?.codex == .missing:
      String(localized: "Codex is not installed on \(host.displayName). Install it, then connect.")
    case .dots where options?.dots?.codex == .signedOut:
      String(
        localized:
          "ChatGPT’s sign-in page only opens on \(host.displayName). Connect it in Tutti there, and dots shows up here."
      )
    default: nil
    }
  }

  func ready(key: String) -> Bool {
    guard host.state.isConnected, options != nil, obstacle == nil else { return false }
    return provider != .cue || !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }
}

/// Where one signs in, and whether the computer has a sign-in to go by.
struct ExternalSignInRow: View {
  let form: ExternalSignInForm
  /// Another account of the service is connected already.
  var another = false
  var icon = true

  var body: some View {
    let codex = form.options?.dots?.codex
    HStack(spacing: 12) {
      if icon {
        Image(icon: .signIn).font(Typography.icon(19)).foregroundStyle(Palette.iconInk).frame(width: 22)
      }
      BotRowText(Text("Sign-in"), note: Text(verbatim: note(codex)))
        .frame(maxWidth: .infinity, alignment: .leading)
      if form.provider == .dots {
        switch codex {
        case .signedIn: Text("Signed in").foregroundStyle(Palette.success)
        case .signedOut: Text("Not signed in").foregroundStyle(Palette.att)
        case .missing: Text("Not installed").foregroundStyle(Palette.att)
        case nil: DotMatrix(phase: .chase, size: 14, tint: Palette.ink3)
        }
      }
    }
    .accessibilityElement(children: .combine)
  }

  private func note(_ codex: ExternalConnectOptions.Dots.Codex?) -> String {
    let computer = form.host.displayName
    guard form.provider == .dots else {
      return another
        ? String(localized: "A window opens on \(computer); sign in with another account there")
        : String(localized: "A window opens on \(computer), where you finish it")
    }
    switch codex {
    case .signedOut: return String(localized: "Codex on \(computer) is not signed in")
    case .missing: return String(localized: "Codex is not on \(computer)")
    case .signedIn, nil: return String(localized: "Uses the ChatGPT sign-in of Codex on \(computer)")
    }
  }
}

/// The key cue is signed in to with, typed or pasted.
struct ExternalKeyField: View {
  @Binding var key: String
  /// Return on the keyboard, which lies over the page's own button.
  let submit: () -> Void

  var body: some View {
    HStack(spacing: 10) {
      SecureField("Manus API key", text: $key, prompt: Text("Paste the key").foregroundStyle(Palette.faint))
        .font(Typography.mono(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink)
        // Any other kind has iOS offer to save the key as a password.
        .textContentType(.oneTimeCode)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .submitLabel(.go)
        .onSubmit(submit)
      PasteButton(payloadType: String.self) { texts in
        let text = texts.first ?? ""
        Task { @MainActor in key = text.trimmingCharacters(in: .whitespacesAndNewlines) }
      }
      .labelStyle(.titleOnly)
      .buttonBorderShape(.capsule)
      .controlSize(.small)
    }
    .kettuProtectedSurface()
  }
}

/// Where the key is kept, and where to make one.
struct ExternalKeyNote: View {
  let computer: String

  var body: some View {
    Text("Kept in the keychain of \(computer). [Create one at Manus](https://manus.im/app#settings/developers)")
      .tint(Palette.primaryInk)
  }
}

/// A sign-in under way: what the user does at the computer, or that the computer is at it.
struct ExternalSignInProgress: View {
  let provider: ExternalProvider
  let phase: ExternalConnectState.Phase
  let computer: String

  var body: some View {
    VStack(spacing: 0) {
      if phase == .waiting {
        Image(icon: .laptop).font(Typography.icon(58)).foregroundStyle(Palette.iconInk).frame(height: 62)
      } else {
        ExternalTile(provider: provider, size: 76)
      }
      title
        .font(Typography.scaled(20, .semibold, relativeTo: .title3))
        .foregroundStyle(Palette.ink)
        .padding(.top, 22)
      note
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink2)
        .lineSpacing(3)
        .padding(.top, 8)
      DotMatrix(phase: .chase, size: 20, tint: Palette.ink)
        .padding(.top, 24)
    }
    .multilineTextAlignment(.center)
    .padding(.horizontal, 32)
    .frame(maxWidth: .infinity)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.updatesFrequently)
  }

  private var title: Text {
    switch phase {
    case .waiting: Text("Sign in to \(provider.name) on \(computer)")
    case .preparing: Text("Getting ready")
    default: Text("Checking the account")
    }
  }

  private var note: Text {
    switch phase {
    case .waiting: Text("The sign-in window is open on that computer.\nThis goes on by itself once you signed in.")
    case .preparing(let percent?): Text("\(Int(percent.rounded()))% downloaded")
    default: Text("This takes a moment.")
    }
  }
}

// MARK: - In the chat

/// Under a chat's header: what keeps an external Bot from taking messages, and what to do about it.
struct ExternalStateBar: View {
  let host: HostModel
  let bot: BotView

  @State private var signingIn = false

  var body: some View {
    VStack(spacing: 0) {
      if host.state.isConnected { line }
    }
    .drawer(isPresented: $signingIn) { ExternalSignInDrawer(host: host, bot: bot) }
  }

  @ViewBuilder private var line: some View {
    if bot.paused {
      row(Text("Messages from this time arrive once you resume")) {
        Button {
          host.setBotPaused(bot.id, paused: false)
        } label: {
          Label("Resume", image: .play).labelStyle(.titleAndIcon)
        }
      }
    } else if bot.externalTrouble == .signedOut {
      row(Text("The sign-in to \(bot.name) ran out; your chats are still here")) {
        Button("Sign in again") { signingIn = true }
      }
    } else if bot.externalTrouble == .unreachable {
      row(Text("\(bot.name) cannot be reached; trying again by itself")) {
        Button("Try now") { host.retryExternal(bot.id) }
      }
    }
  }

  private func row(_ words: Text, @ViewBuilder action: () -> some View) -> some View {
    HStack(spacing: 12) {
      words.fixedSize(horizontal: false, vertical: true)
      action().buttonStyle(.secondary(.small)).fixedSize()
    }
    .font(Typography.scaled(13.5, relativeTo: .footnote))
    .foregroundStyle(Palette.ink3)
    .padding(.horizontal, 16)
    .padding(.bottom, 10)
    .frame(maxWidth: .infinity)
    .background(Palette.app)
  }
}

/// Signs in again at the service of a Bot that is there, with the same account.
struct ExternalSignInDrawer: View {
  let host: HostModel
  let bot: BotView

  @Environment(AppModel.self) private var app
  @Environment(\.putAway) private var putAway
  @State private var options: ExternalConnectOptions?
  @State private var key = ""
  @State private var starting = false
  @State private var failure: String?

  private var provider: ExternalProvider { bot.external?.provider ?? .muse }
  private var target: ExternalSignIns.Target { .init(provider: provider, botId: bot.id) }
  private var phase: ExternalConnectState.Phase? { host.externalSignIns.phase(target) }
  private var form: ExternalSignInForm { .init(provider: provider, host: host, options: options) }
  /// The sign-in still holds, and only its key is to be another.
  private var changesKey: Bool { provider == .cue && bot.externalTrouble != .signedOut }

  var body: some View {
    VStack(spacing: 0) {
      DrawerBar(title: changesKey ? Text("Change key") : Text("Sign in to \(bot.name) again"))
      VStack(spacing: 0) {
        if let phase, !phase.isOver {
          ExternalSignInProgress(provider: provider, phase: phase, computer: host.displayName)
            .padding(.vertical, 26)
          Button("Cancel") { host.externalSignIns.cancel(target, on: host.client) }
            .buttonStyle(.secondary(.large, fill: true))
        } else {
          fields
        }
      }
      .padding(.horizontal, 16)
      .padding(.bottom, 16)
    }
    .drawerHeight(.fit)
    .task(id: host.state.isConnected) {
      guard host.state.isConnected else { return }
      await host.externalSignIns.refresh(target, on: host.client)
      options = try? await host.client.externalOptions(provider)
    }
    .onChange(of: phase, initial: true) { _, phase in
      switch phase {
      case .connected:
        host.externalSignIns.forget(target)
        app.toast = Toast(
          message: String(localized: "Signed in to \(bot.name) again"), action: String(localized: "OK")
        ) {}
        putAway()
      case .cancelled: host.externalSignIns.forget(target)
      default: break
      }
    }
    .onDisappear { if phase?.isOver == true { host.externalSignIns.forget(target) } }
  }

  @ViewBuilder private var fields: some View {
    VStack(alignment: .leading, spacing: 10) {
      Group {
        if provider == .cue {
          ExternalKeyField(key: $key) { if !starting, form.ready(key: key) { start() } }
        } else {
          ExternalSignInRow(form: form, icon: false)
        }
      }
      .font(Typography.scaled(16, relativeTo: .callout))
      .padding(.horizontal, 14)
      .padding(.vertical, 11)
      .frame(minHeight: 50)
      .kitCard(padding: nil)
      Group {
        if let obstacle = form.obstacle {
          Text(verbatim: obstacle)
        } else if provider == .cue {
          Text("Still the same \(provider.name) account; your chats are still here.")
          ExternalKeyNote(computer: host.displayName)
        } else {
          Text(
            "Still the same \(provider == .dots ? provider.appName : provider.name) account; your chats are still here."
          )
        }
      }
      .font(Typography.scaled(13.5, relativeTo: .footnote))
      .foregroundStyle(Palette.ink3)
      .padding(.horizontal, 4)
      if let words = failure ?? failed {
        Banner(tone: .bad) { Text(verbatim: words) }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.top, 10)
    if form.obstacle == nil {
      Button(action: start) {
        if provider == .muse {
          Text("Sign in on \(host.displayName)")
        } else if changesKey {
          Text("Change key")
        } else {
          Text("Sign in again")
        }
      }
      .buttonStyle(.primary(.large, fill: true))
      .disabled(starting || !form.ready(key: key))
      .padding(.top, 18)
    }
  }

  private var failed: String? {
    switch phase {
    case .failed(let reason, let message): reason.words(provider, computer: host.displayName, message: message)
    case .duplicate: ExternalConnectFailure.otherAccount.words(provider, computer: host.displayName, message: "")
    default: nil
    }
  }

  private func start() {
    starting = true
    failure = nil
    Task {
      defer { starting = false }
      do {
        try await host.externalSignIns.start(
          ExternalConnectRequest(
            provider: provider, botId: bot.id,
            apiKey: provider == .cue ? key.trimmingCharacters(in: .whitespacesAndNewlines) : nil),
          on: host.client)
      } catch {
        failure = host.words(for: error)
      }
    }
  }
}
