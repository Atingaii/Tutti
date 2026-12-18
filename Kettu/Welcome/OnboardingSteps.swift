import KettuKit
import SwiftUI

// The onboarding's steps under the stage, and the parts they share.

/// The stage's height for a step drawn `design` tall on a 6.3-inch iPhone, 874 pt high: the same
/// share on tall portrait screens, capped on compact-height and landscape viewports (such as
/// folded and unfolded iPhone Duo) so the title, copy, and primary CTA always stay visible.
func onboardingStageHeight(_ design: CGFloat, in proxy: GeometryProxy) -> CGFloat {
  let screen = proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom
  let width = proxy.size.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing
  let proportional = (screen * design / 874).rounded()
  guard screen < 760 || width > screen else { return proportional }
  let isLandscape = width > screen
  let maxShare = (screen * (isLandscape ? 0.44 : 0.50)).rounded()
  let roomCap = max(120, screen - 300)
  return min(proportional, maxShare, roomCap)
}

// MARK: Frame

/// A step under the stage: its progress, title and lead, its own content, scrolling when it must,
/// and its buttons at the bottom, within the thumb's reach.
struct OnboardingContent<Content: View, Actions: View>: View {
  var progress: (Int, Int)?
  let title: Text
  var lead: Text?
  @ViewBuilder var content: Content
  @ViewBuilder var actions: Actions

  var body: some View {
    VStack(spacing: 0) {
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          if let progress {
            OnboardingProgress(at: progress.0, count: progress.1).padding(.bottom, 14)
          }
          title
            .font(Typography.prose(31, relativeTo: .title))
            .tracking(-0.47)
            .foregroundStyle(Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
          if let lead {
            lead
              .font(Typography.scaled(16, relativeTo: .callout))
              .foregroundStyle(Palette.ink2)
              .lineSpacing(3.5)
              .fixedSize(horizontal: false, vertical: true)
              .padding(.top, 9)
          }
          content
        }
        .padding(.horizontal, 24)
        .padding(.top, 14)
        .padding(.bottom, 16)
        .frame(maxWidth: 560, alignment: .leading)
        .frame(maxWidth: .infinity)
      }
      .scrollBounceBehavior(.basedOnSize)
      VStack(spacing: 6) { actions }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .frame(maxWidth: 560)
    }
  }
}

extension OnboardingContent where Content == EmptyView {
  init(progress: (Int, Int)? = nil, title: Text, lead: Text? = nil, @ViewBuilder actions: () -> Actions) {
    self.init(progress: progress, title: title, lead: lead, content: { EmptyView() }, actions: actions)
  }
}

/// The steps as dots, the current one long and dark, with "2 of 4" beside them.
struct OnboardingProgress: View {
  let at: Int
  let count: Int

  var body: some View {
    HStack(spacing: 8) {
      HStack(spacing: 4) {
        ForEach(1...count, id: \.self) { index in
          Capsule()
            .fill(index == at ? Palette.ink : Palette.lineStrong)
            .frame(width: index == at ? 16 : 6, height: 6)
        }
      }
      .accessibilityHidden(true)
      Text("Onboarding step \(at) of \(count)").font(.system(size: 13).monospacedDigit()).foregroundStyle(Palette.ink3)
    }
  }
}

/// A button's title with a small icon after it, as Get started's chevron.
private struct TrailingSymbol: View {
  let title: Text
  let icon: ImageResource

  var body: some View {
    HStack(spacing: 6) {
      title
      Image(icon: icon).font(.system(size: 17)).accessibilityHidden(true)
    }
  }
}

/// A line of small print with its icon, under a button or a list.
struct OnboardingFine: View {
  let icon: ImageResource
  let text: Text

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 6) {
      Image(icon: icon).font(.system(size: 15)).accessibilityHidden(true)
      text.fixedSize(horizontal: false, vertical: true)
    }
    .font(.footnote)
    .foregroundStyle(.secondary)
    .frame(maxWidth: .infinity)
  }
}

/// A line icon on a small tile tinted in the color of the way it belongs to.
struct OnboardingPointIcon: View {
  enum Tone { case fox, snow, gray }
  let icon: ImageResource
  var tone: Tone = .gray
  var size: CGFloat = 24

  var body: some View {
    Image(icon: icon)
      .font(.system(size: size * 0.66))
      .foregroundStyle(tone == .fox ? OnboardingInk.foxIcon : tone == .snow ? OnboardingInk.snowIcon : Palette.ink2)
      .frame(width: size, height: size)
      .background(
        tone == .fox ? OnboardingInk.foxTile : tone == .snow ? OnboardingInk.snowTile : OnboardingInk.grayTile,
        in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
      )
      .accessibilityHidden(true)
  }
}

/// A numbered line of how to do something, with what goes at its end.
struct OnboardingNumbered<Trail: View>: View {
  let number: Int
  let text: Text
  @ViewBuilder var trail: Trail

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      Text(verbatim: "\(number)")
        .font(.footnote.weight(.semibold))
        .foregroundStyle(.secondary)
        .frame(width: 22, height: 22)
        .background(OnboardingInk.grayTile, in: Circle())
        .accessibilityHidden(true)
      text
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 0.5)
      Spacer(minLength: 4)
      trail
    }
  }
}

extension OnboardingNumbered where Trail == EmptyView {
  init(number: Int, text: Text) {
    self.init(number: number, text: text) { EmptyView() }
  }
}

/// A fact of Local, on its snow-blue tile.
private struct OnboardingFact: View {
  let icon: ImageResource
  let text: Text

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      OnboardingPointIcon(icon: icon, tone: .snow, size: 26)
      text
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 3)
    }
  }
}

/// The mark of the Kettu account: the app icon.
private struct OnboardingAppIcon: View {
  var size: CGFloat = 40

  var body: some View {
    AppIconChoice.current.preview
      .resizable()
      .frame(width: size, height: size)
      .clipShape(RoundedRectangle(cornerRadius: size / 4, style: .continuous))
  }
}

// MARK: Welcome

struct OnboardingWelcome: View {
  let start: () -> Void

  var body: some View {
    OnboardingContent(
      title: Text("Welcome to Tutti"),
      lead: Text("Claude Code, Codex and the other agents on your computers, wherever you are.")
    ) {
      Button(action: start) { TrailingSymbol(title: Text("Get started"), icon: .chevronRight) }
        .buttonStyle(.primary(.large, fill: true))
      OnboardingFine(icon: .shieldCheck, text: Text("Free and open source. Your code stays with you."))
        .padding(.top, 10)
    }
  }
}

// MARK: Choose

struct OnboardingChoose: View {
  let choice: OnboardingWay?
  let pick: (OnboardingWay) -> Void
  let next: () -> Void

  var body: some View {
    OnboardingContent(
      progress: (1, choice == .local ? 3 : 4), title: Text("How will you use Tutti?"),
      lead: Text("Your computers work the same either way. You can change this later in Settings.")
    ) {
      VStack(spacing: 12) {
        OnboardingOption(
          chosen: choice == .account, title: Text("With a Tutti account"), badge: Text("Free (price)"),
          detail: Text("Reach your computers from any network."),
          points: [
            (.globe, "Any network"), (.bell, "Notifications"), (.bolt, "One-tap pairing"),
            (.lock, "End-to-end encrypted"),
          ]
        ) {
          OnboardingAppIcon()
        } extra: {
          OnboardingSignInWays()
        } pick: {
          pick(.account)
        }
        OnboardingOption(
          chosen: choice == .local, title: Text("Local"), detail: Text("Nothing goes through Tutti's servers."),
          points: [
            (.wifi, "Same Wi-Fi or Tailscale"), (.scan, "Scan to pair"), (.user, "No account"),
            (.home, "Stays on your network"),
          ]
        ) {
          Tile(icon: .computer, tone: .blue)
        } extra: {
          EmptyView()
        } pick: {
          pick(.local)
        }
      }
      .padding(.top, 12)
    } actions: {
      Button("Continue", action: next).buttonStyle(.primary(.large, fill: true)).disabled(choice == nil)
    }
  }
}

/// One of the two ways, picked with a tap: its mark, name and line, a radio, and four points.
private struct OnboardingOption<Mark: View, Extra: View>: View {
  let chosen: Bool
  let title: Text
  var badge: Text?
  let detail: Text
  let points: [(ImageResource, LocalizedStringKey)]
  @ViewBuilder var mark: Mark
  @ViewBuilder var extra: Extra
  let pick: () -> Void

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
    Button(action: pick) {
      VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .top, spacing: 11) {
          mark.accessibilityHidden(true)
          VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 7) {
              title.font(.system(size: 16.5, weight: .semibold)).tracking(-0.25).foregroundStyle(Palette.ink)
              if let badge { Pill(badge, tone: .blue) }
            }
            detail.font(.system(size: 14)).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          OnboardingRadio(on: chosen).padding(.top, 2)
        }
        LazyVGrid(
          columns: [
            GridItem(.flexible(), spacing: 8, alignment: .leading), GridItem(.flexible(), alignment: .leading),
          ],
          spacing: 7
        ) {
          ForEach(Array(points.enumerated()), id: \.offset) { _, point in
            HStack(spacing: 7) {
              Image(icon: point.0).font(.system(size: 15)).foregroundStyle(Palette.iconInk).accessibilityHidden(true)
              Text(point.1)
                .font(.system(size: 13.5))
                .foregroundStyle(Palette.ink2)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            }
          }
        }
        .padding(.top, 11)
        extra
      }
      .padding(.horizontal, 14)
      .padding(.top, 13)
      .padding(.bottom, 14)
      .raised(.card, in: shape)
      .background { if chosen { shape.inset(by: -6.5).fill(Palette.controlTint) } }
      .overlay { if chosen { shape.strokeBorder(Palette.control, lineWidth: 1.5).padding(-1.5) } }
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(chosen ? .isSelected : [])
  }
}

/// The account's four ways to sign in, all on kettu.sh's page, under a hairline.
private struct OnboardingSignInWays: View {
  var body: some View {
    HStack(spacing: 5) {
      way(Text(verbatim: "Apple")) {
        HostIcon(HostInfo(id: "apple", name: "", kind: .laptop, system: "macOS"), size: 14)
      }
      Spacer(minLength: 0)
      way(Text(verbatim: "GitHub")) { Image(icon: .github).font(.system(size: 14)) }
      Spacer(minLength: 0)
      way(Text(verbatim: "Google")) { Image(icon: .google).font(.system(size: 14)) }
      Spacer(minLength: 0)
      way(Text("Email code")) { Image(icon: .mail).font(.system(size: 14)) }
    }
    .font(.system(size: 13.5, weight: .medium))
    .foregroundStyle(Palette.ink2)
    .lineLimit(1)
    .padding(.top, 11)
    .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
    .padding(.top, 12)
  }

  private func way<Icon: View>(_ name: Text, @ViewBuilder icon: () -> Icon) -> some View {
    HStack(spacing: 5) {
      icon().foregroundStyle(Palette.ink)
      name
    }
  }
}

/// The kit's radio: a ring, or the blue disc with a white dot.
private struct OnboardingRadio: View {
  let on: Bool

  var body: some View {
    ZStack {
      if on {
        Circle().fill(Palette.control)
        Circle().fill(.white).frame(width: 8, height: 8)
      } else {
        Circle().strokeBorder(Palette.lineStrong, lineWidth: 1.5)
      }
    }
    .frame(width: 20, height: 20)
  }
}

// MARK: Sign in

struct OnboardingSignIn: View {
  let progress: (Int, Int)
  let signIn: () -> Void
  @Environment(AppModel.self) private var app

  var body: some View {
    OnboardingContent(
      progress: progress, title: Text("Sign in to Tutti"),
      lead: Text("Email, GitHub, Google or Apple. It's free, and signing in the first time makes your account.")
    ) {
      Button(action: signIn) { TrailingSymbol(title: Text("Continue with kettu.sh"), icon: .external) }
        .buttonStyle(.primary(.large, fill: true))
        .disabled(app.account.isSigningIn)
      OnboardingFine(icon: .lock, text: Text("Opens kettu.sh in a secure sheet, then brings you back."))
        .padding(.top, 10)
    }
  }
}

/// The sign-in stopped at the plan's device limit and the website's page was closed without
/// freeing one. No prices and no upgrade in the app.
struct OnboardingDeviceLimit: View {
  let progress: (Int, Int)
  let signIn: () -> Void
  let useLocal: () -> Void
  @Environment(AppModel.self) private var app
  @Environment(\.openURL) private var openURL

  var body: some View {
    OnboardingContent(
      progress: progress, title: Text("All your devices are in use"),
      lead: Text("Your plan's devices are all signed in. Sign one out on kettu.sh, then try again.")
    ) {
      HStack(alignment: .top, spacing: 10) {
        Image(icon: .info)
          .font(.system(size: 15))
          .foregroundStyle(OnboardingInk.warn)
          .padding(.top, 1)
          .accessibilityHidden(true)
        Text("Signing out a device frees its place. Its computers stay paired, and it can sign in again later.")
          .font(.subheadline)
          .foregroundStyle(.primary.opacity(0.8))
          .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 0)
      }
      .padding(14)
      .background(OnboardingInk.warnFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
      .padding(.top, 18)
    } actions: {
      Button {
        openURL(app.account.devicesURL)
      } label: {
        TrailingSymbol(title: Text("Manage devices on kettu.sh"), icon: .external)
      }
      .buttonStyle(.primary(.large, fill: true))
      Button("Try again", action: signIn)
        .buttonStyle(.secondary(.large, fill: true))
        .disabled(app.account.isSigningIn)
      Button("Use Local instead", action: useLocal).buttonStyle(.ghost(.large, fill: true))
    }
  }
}

// MARK: Computers on the account

/// The computers signed in to the account, each paired once by its code, since only the computer
/// can let a device in. Without any, the install guide takes this step's place.
struct OnboardingComputers: View {
  let progress: (Int, Int)
  /// Opens the scanner, with a pasted link or none.
  let pair: (String?) -> Void
  let install: () -> Void
  /// The account has no computer yet.
  let none: () -> Void
  /// The account was signed out, as since the onboarding was left midway.
  let signedOut: () -> Void
  let next: () -> Void
  let skip: () -> Void
  @Environment(AppModel.self) private var app
  /// Every computer of the account with its state; nil until read.
  @State private var computers: [AccountComputer]?
  @State private var failed = false
  @State private var pairing: AccountHost?
  @State private var notAdded: AccountPairingAlert?

  var body: some View {
    OnboardingContent(progress: progress, title: Text("Add your computers"), lead: lead) {
      VStack(spacing: 0) {
        rows
        Button {
          pair(nil)
        } label: {
          OnboardingListRow(title: Text("Scan a pairing code"), note: Text("For a computer not on this account")) {
            Tile(icon: .scan)
          } trail: {
            Image(icon: .chevronRight).font(.system(size: 16)).foregroundStyle(Palette.faint)
          }
        }
        .buttonStyle(.plain)
        .onboardingSeparator(true)
        Button(action: install) {
          OnboardingListRow(title: Text("Get Tutti on another computer"), note: Text("Mac, Windows or Linux")) {
            Tile(icon: .download)
          } trail: {
            Image(icon: .chevronRight).font(.system(size: 16)).foregroundStyle(Palette.faint)
          }
        }
        .buttonStyle(.plain)
        .onboardingSeparator(true)
      }
      .padding(.horizontal, -4)
      .padding(.top, 14)
      .animation(.snappy, value: pairing?.relayId)
    } actions: {
      HStack(spacing: 10) {
        Button("Skip for now", action: skip).buttonStyle(.secondary(.large, fill: true))
        Button("Continue", action: next).buttonStyle(.primary(.large, fill: true)).disabled(app.hosts.isEmpty)
      }
    }
    .task { await load() }
    .onChange(of: app.hosts.count) { Task { await load() } }
    .accountPairingAlert($notAdded) { alert in
      Task {
        await load()
        pairing = computers?.compactMap(\.host).first { $0.name == alert.name }
      }
    }
  }

  private var lead: Text {
    let device = UIDevice.current.model
    if let email = app.account.account?.profile.email {
      return Text(
        "These are signed in to \(Text(verbatim: email).fontWeight(.semibold).foregroundStyle(.primary)). Pair the ones you want to reach from this \(device)."
      )
    }
    return Text("These are signed in to your account. Pair the ones you want to reach from this \(device).")
  }

  @ViewBuilder private var rows: some View {
    if let computers {
      ForEach(Array(computers.enumerated()), id: \.element.id) { index, computer in
        let host = computer.host
        VStack(spacing: 0) {
          OnboardingComputerRow(computer: computer, pairing: host != nil && pairing == host) {
            if let host { pairing = host }
          }
          if let host, pairing == host {
            OnboardingPairBox(host: host) { failure in
              pairing = nil
              if let failure { notAdded = AccountPairingAlert(name: host.name, failure: failure) }
            }
            .padding(.leading, 56)
            .padding(.trailing, 4)
            .padding(.top, -4)
            .padding(.bottom, 6)
            .transition(.opacity.combined(with: .move(edge: .top)))
          }
        }
        .onboardingSeparator(index > 0)
      }
    } else if failed {
      HStack {
        Text("Couldn't load your computers.").foregroundStyle(.secondary)
        Spacer()
        Button("Try again") { Task { await load() } }
          .buttonStyle(.secondary(.small, pill: true))
      }
      .padding(.horizontal, 4)
      .padding(.vertical, 9)
    } else {
      ProgressView().frame(maxWidth: .infinity, minHeight: 56)
    }
  }

  private func load() async {
    failed = false
    #if DEBUG
      if WelcomeGallery.isOn {
        let clients = (try? await app.account.clients()) ?? []
        let known = app.hosts.map { KnownHost(name: $0.info.name, publicKey: Data($0.id.utf8), addresses: []) }
        computers = AccountComputer.merge(listed: WelcomeGallery.listed, clients: clients, known: known)
        pairing = computers?.compactMap(\.host).first
        return
      }
    #endif
    guard let read = await app.accountComputers() else {
      if app.account.isSignedIn { failed = true } else { signedOut() }
      return
    }
    let first = computers == nil
    computers = read.rows
    if first && read.rows.isEmpty { none() }
  }
}

/// A computer of the account: its system on a tile, its name, its state and which Kettu it runs,
/// and Pair, or a green check once it is paired. One that cannot pair now is grayed and says why.
private struct OnboardingComputerRow: View {
  let computer: AccountComputer
  /// Its code shows under it.
  let pairing: Bool
  let pair: () -> Void

  var body: some View {
    let dimmed = computer.signal == .offline
    OnboardingListRow(
      title: Text(verbatim: computer.name), note: note, noteLines: computer.state == .remoteOff ? 4 : 1, dimmed: dimmed
    ) {
      MarkTile { HostIcon(computer.info, size: 20) }.opacity(dimmed ? 0.6 : 1)
    } trail: {
      switch computer.state {
      case .added:
        HStack(spacing: 4) {
          Image(icon: .check).font(.system(size: 16))
          Text("Paired").font(.system(size: 14.5, weight: .medium))
        }
        .foregroundStyle(Palette.success)
      case .connect where !pairing:
        Button("Pair", action: pair).buttonStyle(.secondary(.small))
      case .connect:
        EmptyView()
      case .remoteOff, .offline:
        Button("Pair") {}.buttonStyle(.secondary(.small)).disabled(true)
      }
    }
  }

  private var note: Text {
    let online = computer.signal == .online
    let dot = Text(Image(systemName: online ? "circle.fill" : "circle"))
      .font(.system(size: 7))
      .foregroundStyle(online ? Palette.online : Palette.faint)
      .baselineOffset(1)
    let kind = computer.client?.kind == .daemon ? Text("Tutti daemon") : Text("Tutti app")
    switch computer.state {
    case .connect, .added: return Text("\(dot) \(Text("Online")) · \(kind)")
    case .remoteOff: return Text("\(dot) \(AccountComputer.remoteOffNote)")
    case .offline: return Text("\(dot) \(computer.status(waiting: false))")
    }
  }
}

/// One of the account's computers being paired, in place under its row: the code it shows too,
/// then Codes match, after which the computer's owner adds this device there.
private struct OnboardingPairBox: View {
  let host: AccountHost
  /// The pairing ended without the computer: why, or nil when the user cancelled.
  let ended: (AccountPairingFailure?) -> Void
  @Environment(AppModel.self) private var app
  @State private var pairing: AccountPairing?
  @State private var step = AccountPairing.Step.connecting

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      code
      Group {
        switch step {
        case .compare(_, matched: true), .added:
          Text("Codes match.\nAdd this \(UIDevice.current.model) on \(host.name) or on another of your devices.")
        case .compare:
          Text(
            "Check that \(host.name), or another of your devices, shows this code, then add this \(UIDevice.current.model) there."
          )
        default:
          Text("A code shows here and on \(host.name) in a moment.")
        }
      }
      .font(.system(size: 13.5))
      .lineSpacing(2.5)
      .foregroundStyle(Palette.ink2)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.top, 8)
      HStack(spacing: 8) {
        Button("Cancel", action: cancel)
          .buttonStyle(.secondary(.small, fill: true))
        if !matched {
          Button {
            Task { await pairing?.match(true) }
          } label: {
            Label("Codes match", image: .check)
          }
          .buttonStyle(.primary(.small, fill: true))
          .disabled(!comparing)
        }
      }
      .padding(.top, 11)
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .animation(.easeInOut(duration: 0.25), value: step)
    .task { await run() }
  }

  private var comparing: Bool {
    if case .compare(_, false) = step { true } else { false }
  }

  private var matched: Bool {
    switch step {
    case .compare(_, true), .added: true
    default: false
    }
  }

  /// The code in two groups of three; dashes until it is there, gray once confirmed.
  private var code: some View {
    let digits: String =
      switch step {
      case .compare(let code, _): code
      default: "------"
      }
    return HStack(spacing: 12) {
      Text(verbatim: String(digits.prefix(3)))
      Text(verbatim: String(digits.suffix(3)))
    }
    .font(Typography.mono(30, relativeTo: .title, weight: .semibold))
    .kerning(1.5)
    .monospacedDigit()
    .foregroundStyle(comparing ? Palette.ink : Palette.faint)
    .contentTransition(.numericText())
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: digits.map(String.init).joined(separator: " ")))
  }

  private func run() async {
    #if DEBUG
      if WelcomeGallery.isOn {
        step = .compare(code: WelcomeGallery.code, matched: false)
        return
      }
    #endif
    let pairing = app.accountPairing(host)
    self.pairing = pairing
    for await next in pairing.steps() {
      step = next
      switch next {
      case .added(let known):
        app.added(known)
        ended(nil)
        return
      case .failed(let failure):
        ended(failure)
        return
      default: break
      }
    }
  }

  private func cancel() {
    Task { await pairing?.cancel() }
    ended(nil)
  }
}

/// A row of the onboarding's lists (`.olist .frow`): a tile, a name with a line under it, and what
/// goes at its end.
struct OnboardingListRow<Lead: View, Trail: View>: View {
  let title: Text
  var note: Text?
  var noteLines = 1
  var dimmed = false
  @ViewBuilder var lead: Lead
  @ViewBuilder var trail: Trail

  var body: some View {
    HStack(spacing: 12) {
      lead.accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 1) {
        title.font(.system(size: 16)).foregroundStyle(dimmed ? Palette.ink3 : Palette.ink).lineLimit(1)
        if let note {
          note.font(.system(size: 13)).foregroundStyle(Palette.ink3).lineLimit(noteLines)
            .fixedSize(horizontal: false, vertical: noteLines > 1)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      trail
    }
    .padding(.horizontal, 4)
    .padding(.vertical, 9)
    .frame(minHeight: 56)
    .contentShape(Rectangle())
  }
}

extension View {
  /// The hairline between the onboarding's list rows, from the text's edge.
  func onboardingSeparator(_ shown: Bool) -> some View {
    overlay(alignment: .top) {
      if shown { Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 56) }
    }
  }
}

// MARK: No computer yet

/// Getting Kettu on a computer: where to download it, then on the account's way it shows up by
/// itself, read every few seconds; on Local's, its code is scanned.
struct OnboardingInstall: View {
  let progress: (Int, Int)
  let way: OnboardingWay
  /// A computer signed in to the account since the step opened.
  let found: () -> Void
  /// The account was signed out, as since the onboarding was left midway.
  let signedOut: () -> Void
  let skip: () -> Void
  let scan: () -> Void
  @Environment(AppModel.self) private var app
  @State private var copied = false

  var body: some View {
    OnboardingContent(
      progress: progress, title: Text("Get Tutti on your computer"),
      lead: way == .account
        ? Text("Your agents run on your Mac, Windows or Linux computer. Install Tutti there and it shows up here.")
        : Text(
          "Your agents run on your Mac, Windows or Linux computer. Install Tutti there, then scan the code it shows.")
    ) {
      VStack(alignment: .leading, spacing: 14) {
        OnboardingNumbered(
          number: 1,
          text: Text(
            "On your computer, open \(Text(verbatim: "kettu.sh/download").foregroundStyle(.primary).fontWeight(.medium))"
          )
        ) {
          Button {
            UIPasteboard.general.url = app.account.downloadURL
            copied = true
          } label: {
            Image(icon: copied ? .check : .copy)
              .font(.system(size: 14))
              .foregroundStyle(copied ? AnyShapeStyle(Palette.ok) : AnyShapeStyle(.secondary))
              .frame(width: 32, height: 24)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel(copied ? Text("Copied") : Text("Copy link"))
        }
        if way == .account {
          OnboardingNumbered(number: 2, text: signInLine)
          OnboardingNumbered(number: 3, text: Text("It appears here by itself")) {
            ProgressView().controlSize(.small)
          }
        } else {
          OnboardingNumbered(
            number: 2,
            text: Text(
              "Install it, then open \(Text("Settings › Remote access").foregroundStyle(.primary).fontWeight(.medium))")
          )
          OnboardingNumbered(
            number: 3,
            text: Text(
              "Choose \(Text("Add device").foregroundStyle(.primary).fontWeight(.medium)) and scan the code it shows"))
        }
      }
      .padding(.top, 20)
    } actions: {
      ShareLink(item: app.account.downloadURL) {
        Label("Send the link to my computer", image: .share)
      }
      .buttonStyle(.primary(.large, fill: true))
      if way == .account {
        Button("Skip for now", action: skip).buttonStyle(.ghost(.large, fill: true))
      } else {
        Button("I've installed it", action: scan).buttonStyle(.ghost(.large, fill: true))
      }
    }
    .task {
      guard way == .account else { return }
      await watch()
    }
  }

  private var signInLine: Text {
    if let email = app.account.account?.profile.email {
      return Text("Install it and sign in as \(Text(verbatim: email).fontWeight(.semibold).foregroundStyle(.primary))")
    }
    return Text("Install it and sign in to the same account")
  }

  /// Reads the account's computers every few seconds until one more is there.
  private func watch() async {
    var known: Set<String>?
    while !Task.isCancelled {
      do {
        let ids = Set(try await app.account.clients().filter(\.isComputer).map(\.id))
        if let known, !ids.subtracting(known).isEmpty {
          found()
          return
        }
        known = known ?? ids
      } catch {
        if !app.account.isSignedIn {
          signedOut()
          return
        }
      }
      try? await Task.sleep(for: .seconds(4))
    }
  }
}

// MARK: Notifications

/// What the computers just paired notify this device about, one switch for all of them, and the
/// Live Activity, then iOS's permission. Not now still finishes the onboarding.
struct OnboardingNotifications: View {
  let progress: (Int, Int)
  let done: () -> Void
  @Environment(AppModel.self) private var app

  private static let kinds: [(NotificationKind, ImageResource, LocalizedStringKey, LocalizedStringKey)] = [
    (.permission, .hand, "Requests that wait for you", "Allow or deny from the notification"),
    (.turnEnded, .checkCircle, "Finished turns", "When you aren't watching the session"),
    (.errors, .alert, "Errors", "A turn or a routine failed"),
  ]

  var body: some View {
    @Bindable var notifications = NotificationsModel.shared
    let hosts = app.hosts.filter(HostNotificationChoices.offered(by:))
    OnboardingContent(
      progress: progress, title: Text("Know when you're needed"),
      lead: Text(
        "Your computers tell this \(UIDevice.current.model) when an agent waits for you, even with Kettu closed.")
    ) {
      VStack(spacing: 0) {
        ForEach(Array(Self.kinds.enumerated()), id: \.offset) { index, row in
          OnboardingListRow(title: Text(row.2), note: Text(row.3)) {
            Tile(icon: row.1)
          } trail: {
            Toggle(isOn: binding(row.0, hosts)) { Text(row.2) }
              .labelsHidden()
              .toggleStyle(.soft)
          }
          .disabled(hosts.allSatisfy { notifications.states[$0.id] == nil })
          .onboardingSeparator(index > 0)
        }
        OnboardingListRow(title: Text("Live Activity"), note: Text("Requests that wait, on the Lock Screen")) {
          Tile(icon: .phone)
        } trail: {
          Toggle(isOn: $notifications.liveActivity) { Text("Live Activity") }
            .labelsHidden()
            .toggleStyle(.soft)
        }
        .onboardingSeparator(true)
      }
      .padding(.horizontal, -4)
      .padding(.top, 14)
      if !hosts.isEmpty {
        Text(
          "For \(hosts.map(\.info.name).formatted(.list(type: .and))). Change it for each computer in Settings › Notifications."
        )
        .font(.system(size: 13))
        .lineSpacing(2)
        .foregroundStyle(Palette.ink3)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 8)
      }
      if !app.star.starred(app) {
        StarBlock().padding(.top, 14)
      }
    } actions: {
      switch notifications.authorization {
      case .notDetermined:
        Button {
          Task {
            await notifications.requestAuthorization()
            done()
          }
        } label: {
          Label("Turn on notifications", image: .bell)
        }
        .buttonStyle(.primary(.large, fill: true))
        Button("Not now", action: done).buttonStyle(.ghost(.large, fill: true))
      case .denied:
        OnboardingFine(icon: .bellOff, text: Text("Notifications for Tutti are off in iOS Settings."))
          .padding(.bottom, 8)
        Button("Done", action: done).buttonStyle(.primary(.large, fill: true))
      default:
        Button("Done", action: done).buttonStyle(.primary(.large, fill: true))
      }
    }
    .task { await notifications.refreshAuthorization() }
    .task { await app.star.refresh(app) }
  }

  /// On while every computer that said its choices has it on; a change goes to each of them.
  private func binding(_ kind: NotificationKind, _ hosts: [HostModel]) -> Binding<Bool> {
    let notifications = NotificationsModel.shared
    return Binding {
      let said = hosts.compactMap { notifications.states[$0.id]?.choices }
      return !said.isEmpty && said.allSatisfy { kind.isOn(in: $0) }
    } set: { on in
      for host in hosts where notifications.states[host.id] != nil {
        Task { try? await notifications.setChoices(kind.update(on), on: host) }
      }
    }
  }
}

// MARK: Local

/// Why Kettu asks for the local network, before iOS asks once without saying why.
struct OnboardingLocalNetwork: View {
  let progress: (Int, Int)
  let next: () -> Void

  var body: some View {
    OnboardingContent(
      progress: progress, title: Text("Find your computer on this network"),
      lead: Text(
        "Tutti talks to your computer directly, over this Wi-Fi or a VPN like Tailscale. iOS asks to allow that next.")
    ) {
      VStack(alignment: .leading, spacing: 12) {
        OnboardingFact(
          icon: .hand,
          text: Text("iOS asks only once. If you don't allow it, turn on Local Network in Settings › Tutti."))
        OnboardingFact(
          icon: .bellOff,
          text: Text(
            "Without an account there are no notifications; you see what needs you when you open Tutti."))
      }
      .padding(.top, 20)
    } actions: {
      Button("Continue", action: next).buttonStyle(.primary(.large, fill: true))
    }
  }
}

/// Where the computer shows its code, then the scanner, which also takes a pasted link.
struct OnboardingScan: View {
  let progress: (Int, Int)
  let scan: () -> Void
  let install: () -> Void

  var body: some View {
    OnboardingContent(progress: progress, title: Text("Scan the code on your computer")) {
      VStack(alignment: .leading, spacing: 14) {
        OnboardingNumbered(
          number: 1,
          text: Text(
            "In Kettu on your computer, open \(Text("Settings › Remote access").foregroundStyle(.primary).fontWeight(.medium))"
          ))
        OnboardingNumbered(
          number: 2,
          text: Text(
            "Choose \(Text("Add device").foregroundStyle(.primary).fontWeight(.medium)). On a server, run \(Text(verbatim: "kettu pair").font(Typography.code).foregroundStyle(.primary))"
          ))
        OnboardingNumbered(number: 3, text: Text("Scan the code it shows"))
      }
      .padding(.top, 18)
    } actions: {
      Button(action: scan) { Label("Scan code", image: .scan) }
        .buttonStyle(.primary(.large, fill: true))
      Button("No Tutti on your computer yet?", action: install).buttonStyle(.ghost(.large, fill: true))
    }
  }
}
