import AuthenticationServices
import KettuKit
import SwiftUI

/// The steps of a first launch.
enum OnboardingStep: String {
  case welcome, choose, signIn, deviceLimit, computers, install, notifications, localNetwork, scan

  /// The stage's height on a 6.3-inch iPhone.
  var stage: CGFloat {
    switch self {
    case .welcome: 540
    case .choose: 250
    case .computers: 180
    case .signIn: 450
    case .deviceLimit: 300
    case .install: 290
    case .notifications: 200
    case .localNetwork: 330
    case .scan: 320
    }
  }
}

/// How Kettu is used from this device: through a Kettu account, or Local, which reaches computers
/// only over the user's own network and sends nothing through Kettu's servers.
enum OnboardingWay: String {
  case account, local
}

/// A first launch, as the desktop app's onboarding: the paper snow stage on top, the step under it
/// and its buttons at the bottom. Steps change with the house blur-rise while the stage
/// cross-fades. Leaving midway comes back to the same step.
struct WelcomeView: View {
  @Environment(AppModel.self) private var app
  @Environment(\.webAuthenticationSession) private var webAuthenticationSession
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @AppStorage("onboardingSteps") private var savedSteps = ""
  @AppStorage("onboardingWay") private var savedWay = ""
  @State private var steps: [OnboardingStep] = [.welcome]
  @State private var way: OnboardingWay?
  /// The card chosen on the choice step, before Continue makes it the way.
  @State private var choice: OnboardingWay?
  @State private var forward = true
  @State private var failure: SignInFailure?
  @State private var pairing: PairingStart?
  @State private var restored = false

  private var step: OnboardingStep { steps.last ?? .welcome }
  private var previous: OnboardingStep? { steps.dropLast().last }

  var body: some View {
    GeometryReader { proxy in
      let stage = onboardingStageHeight(step.stage, in: proxy)
      ZStack(alignment: .top) {
        OnboardingInk.page
        stageView
          .frame(height: stage)
          .frame(maxWidth: .infinity)
          .clipped()
          .id(step)
          .transition(.opacity.animation(.easeInOut(duration: reduceMotion ? 0.25 : 0.4)))
        content
          .padding(.top, stage)
          .padding(.leading, proxy.safeAreaInsets.leading)
          .padding(.trailing, proxy.safeAreaInsets.trailing)
          .padding(.bottom, proxy.safeAreaInsets.bottom)
          .id(step)
          .transition(stepTransition)
      }
      .ignoresSafeArea(.container)
    }
    .overlay(alignment: .topLeading) {
      if steps.count > 1 {
        StartCornerButton(icon: .back, label: "Back", action: back)
          .padding(.leading, 16)
          .padding(.top, 2)
          .kettuClearsWindowControls()
          .transition(.opacity)
      }
    }
    .overlay(alignment: .topTrailing) {
      if step == .welcome {
        OnboardingLanguageButton()
          .padding(.trailing, 16)
          .padding(.top, 6)
          .transition(.opacity)
      }
    }
    .overlay(alignment: .leading) {
      // The system's swipe back, for a flow that changes its steps in place.
      if steps.count > 1 {
        Color.clear
          .frame(width: 20)
          .contentShape(Rectangle())
          .gesture(
            DragGesture(minimumDistance: 16).onEnded { drag in
              if drag.translation.width > 60 && abs(drag.translation.height) < 90 { back() }
            })
      }
    }
    .alert(
      "Couldn't sign in", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } }),
      presenting: failure
    ) { _ in
      Button("OK", role: .cancel) {}
    } message: { failure in
      Text(failure.notice)
    }
    .fullScreenCover(item: $pairing) { pairing in
      PairingView(app: app, link: pairing.link, onboarding: way ?? .local, close: pairingClosed)
    }
    .onOpenURL { app.openPairing($0) }
    .onChange(of: app.openedPairing?.id, initial: true) {
      // A link opened from another app takes the place of a pairing page already open.
      guard let request = app.openedPairing else { return }
      app.openedPairing = nil
      pairing = request
    }
    .onAppear(perform: restore)
    .onChange(of: steps) { savedSteps = steps.map(\.rawValue).joined(separator: ",") }
    .onChange(of: way) { savedWay = way?.rawValue ?? "" }
  }

  // MARK: Steps

  @ViewBuilder private var stageView: some View {
    switch step {
    case .welcome: OnboardingStage(design: 540) { WelcomePicture() }
    case .choose: OnboardingStage(design: 250) { ChoosePicture() }
    case .signIn: OnboardingStage(design: 450) { SignInPicture() }
    case .deviceLimit: OnboardingStage(design: 300) { DevicesPicture() }
    case .computers: OnboardingStage(design: 180) { ComputersPicture() }
    case .install: OnboardingStage(design: 290) { DownloadPicture() }
    case .notifications: OnboardingStage(design: 200, nearHill: false) { LockScreenPicture() }
    case .localNetwork: OnboardingStage(design: 330) { NetworkPicture() }
    case .scan: OnboardingStage(design: 320) { AddDevicePicture() }
    }
  }

  @ViewBuilder private var content: some View {
    switch step {
    case .welcome:
      OnboardingWelcome { go(.choose) }
    case .choose:
      OnboardingChoose(choice: choice, pick: pick, next: chosen)
    case .signIn:
      OnboardingSignIn(progress: progress(2), signIn: signIn)
    case .deviceLimit:
      OnboardingDeviceLimit(progress: progress(2), signIn: signIn, useLocal: useLocal)
    case .computers:
      OnboardingComputers(
        progress: progress(3), pair: { pairing = PairingStart(link: $0) }, install: { go(.install) },
        none: { replace(.install) }, signedOut: signInAgain, next: afterComputers, skip: finish)
    case .install:
      OnboardingInstall(
        progress: progress(3), way: way ?? .account, found: { previous == .computers ? back() : replace(.computers) },
        signedOut: signInAgain,
        skip: finish, scan: { previous == .scan ? back() : go(.scan) })
    case .notifications:
      OnboardingNotifications(progress: progress(4), done: finish)
    case .localNetwork:
      OnboardingLocalNetwork(progress: progress(2)) {
        app.markLocalNetworkNoteShown()
        go(.scan)
      }
    case .scan:
      OnboardingScan(progress: progress(3), scan: { pairing = PairingStart() }, install: { go(.install) })
    }
  }

  /// "2 of 4": the account has sign-in and notifications, Local neither.
  private func progress(_ at: Int) -> (Int, Int) {
    (at, way == .local ? 3 : 4)
  }

  private var stepTransition: AnyTransition {
    if reduceMotion { return .opacity.animation(.easeInOut(duration: 0.25)) }
    return .asymmetric(
      insertion: .modifier(
        active: OnboardingRise(amount: 1, up: forward), identity: OnboardingRise(amount: 0, up: forward)),
      removal: .opacity.animation(.easeOut(duration: 0.16)))
  }

  private var motion: Animation {
    reduceMotion ? .easeInOut(duration: 0.25) : .timingCurve(0.22, 1, 0.36, 1, duration: 0.42)
  }

  private func go(_ next: OnboardingStep) {
    forward = true
    withAnimation(motion) { steps.append(next) }
  }

  private func replace(_ next: OnboardingStep) {
    forward = true
    withAnimation(motion) { steps[steps.count - 1] = next }
  }

  private func back() {
    guard steps.count > 1 else { return }
    forward = false
    withAnimation(motion) { steps.removeLast() }
  }

  // MARK: What the steps do

  private func pick(_ way: OnboardingWay) {
    withAnimation(.easeInOut(duration: 0.45)) { choice = way }
  }

  private func chosen() {
    guard let choice else { return }
    way = choice
    switch choice {
    case .account:
      app.localMode = false
      if app.account.isSignedIn { finish() } else { go(.signIn) }
    case .local:
      app.localMode = true
      if app.account.isSignedIn { Task { await app.account.signOut() } }
      go(app.localNetworkNoteShown ? .scan : .localNetwork)
    }
  }

  /// Signs in through the website, then lists the account's computers, or says why it did not.
  /// Going back from the computers skips signing in, which is done.
  private func signIn() {
    Task {
      switch await app.account.signIn(using: webAuthenticationSession) {
      case .signedIn:
        app.localMode = false
        finish()
      case .signedOut(_, .deviceLimit?): if step != .deviceLimit { go(.deviceLimit) }
      case .signedOut(_, let failed?): failure = failed
      default: break
      }
    }
  }

  /// The account's steps after it was signed out, as while the onboarding was left midway.
  private func signInAgain() {
    forward = true
    withAnimation(motion) { steps = [.welcome, .choose, .signIn] }
  }

  private func useLocal() {
    choice = .local
    way = .local
    app.localMode = true
    forward = true
    withAnimation(motion) { steps = [.welcome, .choose, app.localNetworkNoteShown ? .scan : .localNetwork] }
  }

  /// Notifications only when a computer that can send them was paired.
  private func afterComputers() {
    if app.hosts.contains(where: HostNotificationChoices.offered(by:)) {
      go(.notifications)
    } else {
      finish()
    }
  }

  /// A computer added on the Local way, or from a link opened before any choice, ends the
  /// onboarding; on the account's way its row turns to Paired. Home takes the step's place before
  /// the pairing page slides away, so the step does not show again under it.
  private func pairingClosed() {
    if way != .account && !app.hosts.isEmpty { finish() }
    pairing = nil
  }

  private func finish() {
    savedSteps = ""
    savedWay = ""
    app.finishWelcome()
  }

  /// The step left last time, short of notifications, which need the computers paired then.
  private func restore() {
    guard !restored else { return }
    restored = true
    way = OnboardingWay(rawValue: savedWay)
    choice = way
    let saved = savedSteps.split(separator: ",").compactMap { OnboardingStep(rawValue: String($0)) }
    let kept = Array(saved.prefix { $0 != .notifications })
    if kept.first == .welcome, kept.count > 1 { steps = kept }
  }
}

/// The house blur-rise: the step's words and buttons rise 10 pt out of a soft blur, or settle from
/// above going back.
struct OnboardingRise: ViewModifier {
  let amount: Double
  let up: Bool

  func body(content: Content) -> some View {
    content
      .blur(radius: 5 * amount)
      .offset(y: (up ? 10 : -10) * amount)
      .opacity(1 - amount)
  }
}

/// The interface's language on the welcome step, as in Settings › Language.
private struct OnboardingLanguageButton: View {
  @Environment(AppModel.self) private var app

  var body: some View {
    Menu {
      Picker(selection: Binding(get: { app.language }, set: { app.language = $0 })) {
        ForEach(AppLanguage.allCases) { choice in
          choice.title.tag(choice)
        }
      } label: {
        Text("Language")
      }
    } label: {
      HStack(spacing: 5) {
        Image(icon: .language).font(.system(size: 18))
        app.language.shownName.font(.subheadline.weight(.medium))
        Image(icon: .chevronDown).font(.system(size: 14))
      }
      .foregroundStyle(Palette.ink)
      .padding(.horizontal, 14)
      .frame(height: 36)
      .kettuGlass(in: Capsule(), interactive: true)
    }
    .accessibilityLabel("Language")
  }
}
