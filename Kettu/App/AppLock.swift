import Foundation
import KettuKit
import LocalAuthentication
import Observation
import SwiftUI
import UIKit

/// Face ID or the passcode when the user turned it on: before Kettu shows, before an answer that
/// allows an agent's request, and before choosing Full access in the composer.
@Observable
final class AppLock {
  static let unlockKey = "faceIDUnlock"
  static let allowKey = "faceIDBeforeAllowing"
  static let fullAccessKey = "faceIDBeforeFullAccess"
  /// How long Kettu may be out of sight before it locks, in seconds; 0 locks as it leaves.
  static let delayKey = "faceIDLockDelay"
  static let delays = [0, 60, 300, 900]

  typealias Cover = AppLockState.Cover
  typealias Outcome = AppLockState.ConfirmationOutcome

  enum IntentAuthorizationError: LocalizedError, Equatable {
    case locked

    var errorDescription: String? {
      switch self {
      case .locked:
        String(localized: "Tutti is locked. Unlock Tutti and try again.")
      }
    }
  }

  private var coordinator: MultiSceneAppLockState<ObjectIdentifier>
  private(set) var unlocking = false
  var failure: String?
  @ObservationIgnored private let window = LockCoverWindow()
  @ObservationIgnored nonisolated(unsafe) private var sceneObservers: [any NSObjectProtocol] = []

  init() {
    let enabled = UserDefaults.standard.bool(forKey: Self.unlockKey)
    var initialLocked = enabled
    #if DEBUG
      // A gallery shows the pages behind the lock, for pictures of them.
      if UserDefaults.standard.string(forKey: "KettuGallery") != nil { initialLocked = false }
    #endif
    coordinator = MultiSceneAppLockState(isEnabled: enabled, locked: initialLocked)
    observeScenes()
    reconcileConnectedScenes()
  }

  deinit {
    for observer in sceneObservers {
      NotificationCenter.default.removeObserver(observer)
    }
  }

  var locked: Bool { coordinator.lock.locked }

  /// Snapshot of the current lock state used by background App Intents to decide whether biometric
  /// confirmation is required.
  var currentState: AppLockState { coordinator.lock }

  /// Whether the user asked for Face ID before Kettu shows.
  var isOn: Bool { UserDefaults.standard.bool(forKey: Self.unlockKey) }

  private var delaySeconds: Int { UserDefaults.standard.integer(forKey: Self.delayKey) }

  /// What covers Kettu's main pages: the locked page while locked, or a blur in `.background`
  /// when App Lock is enabled so the App Switcher snapshot stays private.
  var cover: Cover {
    var current = coordinator.lock
    current.setEnabled(isOn)
    return current.cover
  }

  func showsMain(_ shows: Bool) {
    reconcileConnectedScenes()
    _ = coordinator.setEnabled(isOn)
    let update = coordinator.setGuardsMain(shows)
    apply(update)
  }

  /// Applies a change to the "Require Face ID to open Tutti" setting immediately.
  func setEnabled(_ enabled: Bool) {
    reconcileConnectedScenes()
    let update = coordinator.setEnabled(enabled)
    if !enabled { failure = nil }
    apply(update)
  }

  /// Reconciles scene lifecycle updates across all connected iPad/iPhone windows.
  ///
  /// When `UIWindowScene`s are connected, `UIScene` notifications provide authoritative per-scene
  /// transitions so closing or backgrounding one iPad window never drops covers on or falsely locks
  /// another remaining window.
  func sceneChanged(from old: ScenePhase, to new: ScenePhase) {
    let scenes = Self.connectedWindowScenes()
    if !scenes.isEmpty {
      reconcileConnectedScenes(scenes: scenes)
      return
    }
    let update = coordinator.fallbackSceneChanged(
      from: AppLockState.ScenePhase(old),
      to: AppLockState.ScenePhase(new),
      isEnabled: isOn,
      delaySeconds: delaySeconds
    )
    apply(update, scenes: scenes)
  }

  /// `automatic` as Kettu comes to the front, which asks only until the user has declined once, and
  /// only while still in front: locking the phone passes through active on its way to the
  /// background, and an ask from there fails at once and would count as declined.
  func unlock(automatic: Bool = false) async {
    _ = coordinator.setEnabled(isOn)
    guard coordinator.lock.canUnlock(automatic: automatic, unlocking: unlocking) else { return }
    unlocking = true
    defer { unlocking = false }
    switch await Self.confirm(reason: String(localized: "Unlock Tutti")) {
    case .confirmed:
      failure = nil
      let update = coordinator.didUnlock()
      apply(update)
    case .cancelled:
      failure = nil
      coordinator.didDeclineUnlock()
    case .failed(let message):
      failure = message
      coordinator.didDeclineUnlock()
    }
  }

  /// Whether "Require Face ID to open Kettu" may be turned off: requires biometric or device
  /// passcode confirmation first so App Lock cannot be disabled without authenticating.
  static func mayDisableUnlock(
    confirm: (String) async -> Outcome = AppLock.confirm(reason:)
  ) async -> Bool {
    let outcome = await confirm(String(localized: "Turn off App Lock"))
    return AppLockState.canDisable(confirmation: outcome)
  }

  /// Authorizes a background App Intent (`openAppWhenRun = false`) when App Lock is enabled.
  ///
  /// Reads `unlockKey` directly from `UserDefaults` so cold background wakes (where `app == nil`)
  /// still require biometric confirmation before accessing private snapshots or paired computers.
  static func authorizeBackgroundIntent(
    reason: String,
    defaults: UserDefaults = .standard,
    lockState: AppLockState? = NotificationsModel.shared.app?.lock.currentState,
    confirm: (String) async -> Outcome = AppLock.confirm(reason:)
  ) async throws {
    do {
      try await AppLockState.performBackgroundIntent(
        isEnabled: defaults.bool(forKey: unlockKey),
        state: lockState,
        confirm: { await confirm(reason) },
        action: {}
      )
    } catch AppLockState.IntentError.locked {
      throw IntentAuthorizationError.locked
    }
  }

  /// Whether an answer that allows a request may go: at once, unless the user asked for Face ID first.
  static func mayAllow() async -> Bool {
    guard UserDefaults.standard.bool(forKey: allowKey) else { return true }
    if case .confirmed = await confirm(reason: String(localized: "Allow the agent's request")) { return true }
    return false
  }

  /// Whether Full access may be chosen: at once, unless the user asked for Face ID first.
  static func mayChooseFullAccess() async -> Bool {
    guard UserDefaults.standard.bool(forKey: fullAccessKey) else { return true }
    if case .confirmed = await confirm(reason: String(localized: "Choose Full access")) { return true }
    return false
  }

  private func observeScenes() {
    let center = NotificationCenter.default
    let handlers: [(Notification.Name, @MainActor @Sendable (AppLock, UIWindowScene) -> Void)] = [
      (UIScene.willConnectNotification, { $0.handleSceneConnect($1) }),
      (UIScene.didDisconnectNotification, { $0.handleSceneDisconnect($1) }),
      (UIScene.willEnterForegroundNotification, { $0.handleScenePhase($1, phase: .inactive) }),
      (UIScene.didActivateNotification, { $0.handleScenePhase($1, phase: .active) }),
      (UIScene.willDeactivateNotification, { $0.handleScenePhase($1, phase: .inactive) }),
      (UIScene.didEnterBackgroundNotification, { $0.handleScenePhase($1, phase: .background) }),
    ]
    // Use `queue: nil` so UIKit scene notifications apply synchronously before App Switcher
    // snapshots are captured or a newly connected iPad window renders its first frame.
    sceneObservers = handlers.map { name, handle in
      center.addObserver(forName: name, object: nil, queue: nil) { [weak self] notification in
        guard let scene = notification.object as? UIWindowScene else { return }
        MainActor.assumeIsolated {
          guard let self else { return }
          handle(self, scene)
        }
      }
    }
  }

  private func handleSceneConnect(_ scene: UIWindowScene) {
    let update = coordinator.connect(
      scene: ObjectIdentifier(scene),
      phase: AppLockState.ScenePhase(scene.activationState),
      isEnabled: isOn,
      delaySeconds: delaySeconds
    )
    apply(update, scenes: Self.connectedWindowScenes(including: scene))
  }

  private func handleScenePhase(_ scene: UIWindowScene, phase: AppLockState.ScenePhase) {
    let update = coordinator.scenePhaseChanged(
      scene: ObjectIdentifier(scene),
      to: phase,
      isEnabled: isOn,
      delaySeconds: delaySeconds
    )
    apply(update, scenes: Self.connectedWindowScenes(including: scene))
  }

  private func handleSceneDisconnect(_ scene: UIWindowScene) {
    let id = ObjectIdentifier(scene)
    let update = coordinator.disconnect(
      scene: id,
      isEnabled: isOn,
      delaySeconds: delaySeconds
    )
    apply(update, scenes: Self.connectedWindowScenes(excluding: id))
  }

  private func reconcileConnectedScenes(scenes: [UIWindowScene]? = nil) {
    let liveScenes = scenes ?? Self.connectedWindowScenes()
    let map = Dictionary(
      uniqueKeysWithValues: liveScenes.map { (ObjectIdentifier($0), AppLockState.ScenePhase($0.activationState)) }
    )
    let update = coordinator.reconcile(
      connectedScenes: map,
      isEnabled: isOn,
      delaySeconds: delaySeconds
    )
    apply(update, scenes: liveScenes)
  }

  private func apply(
    _ update: MultiSceneAppLockState<ObjectIdentifier>.Update,
    scenes: [UIWindowScene]? = nil
  ) {
    window.apply(
      scenes: scenes ?? Self.connectedWindowScenes(),
      coversByScene: update.coversByScene,
      fallbackCover: coordinator.lock.cover,
      removedScenes: update.removedScenes,
      lock: self,
      animated: update.animated
    )
    if update.shouldAutoUnlock {
      Task { await unlock(automatic: true) }
    }
  }

  private static func connectedWindowScenes(
    including extra: UIWindowScene? = nil,
    excluding excludedID: ObjectIdentifier? = nil
  ) -> [UIWindowScene] {
    var scenes: [UIWindowScene] = []
    var seen: Set<ObjectIdentifier> = []
    for candidate in UIApplication.shared.connectedScenes {
      guard let scene = candidate as? UIWindowScene else { continue }
      let id = ObjectIdentifier(scene)
      guard id != excludedID, seen.insert(id).inserted else { continue }
      scenes.append(scene)
    }
    if let extra {
      let id = ObjectIdentifier(extra)
      if id != excludedID, seen.insert(id).inserted {
        scenes.append(extra)
      }
    }
    return scenes
  }

  /// The biometry currently configured on this device.
  static var biometry: LABiometryType {
    LAContext().biometryKindNow
  }

  /// Kit icon matching the device's configured biometry (`.face`, `.fingerprint`, or `.lock`).
  static var biometryIcon: ImageResource {
    biometryIcon(for: biometry)
  }

  static func biometryIcon(for kind: LABiometryType) -> ImageResource {
    switch kind {
    case .faceID: .face
    case .touchID: .fingerprint
    default: .lock
    }
  }

  /// SF Symbol matching the device's configured biometry (`faceid`, `touchid`, or `lock.fill`).
  static var biometrySystemImage: String {
    switch biometry {
    case .faceID: "faceid"
    case .touchID: "touchid"
    default: "lock.fill"
    }
  }

  /// Short localized setting label (`Face ID`, `Touch ID`, or `App lock`).
  static var biometryTitle: LocalizedStringKey {
    switch biometry {
    case .faceID: "Face ID"
    case .touchID: "Touch ID"
    default: "App lock"
    }
  }

  /// String form of `biometryTitle` for search indexing and non-View callers.
  static var biometryTitleString: String {
    switch biometry {
    case .faceID: String(localized: "Face ID")
    case .touchID: String(localized: "Touch ID")
    default: String(localized: "App lock")
    }
  }

  static var requireToOpenTitle: LocalizedStringKey {
    switch biometry {
    case .faceID: "Require Face ID to open Tutti"
    case .touchID: "Require Touch ID to open Tutti"
    default: "Require passcode to open Tutti"
    }
  }

  static var allowRequestsFooter: LocalizedStringKey {
    switch biometry {
    case .faceID:
      "Allowing asks for Face ID each time, here and on a notification, where only Deny shows until you unlock. Denying never asks."
    case .touchID:
      "Allowing asks for Touch ID each time, here and on a notification, where only Deny shows until you unlock. Denying never asks."
    default:
      "Allowing asks for your passcode each time, here and on a notification, where only Deny shows until you unlock. Denying never asks."
    }
  }

  static var terminalLockFooter: LocalizedStringKey {
    switch biometry {
    case .faceID:
      "Open terminals lock automatically after 5 minutes in the background and ask for Face ID or your passcode before typing again."
    case .touchID:
      "Open terminals lock automatically after 5 minutes in the background and ask for Touch ID or your passcode before typing again."
    default:
      "Open terminals lock automatically after 5 minutes in the background and ask for your passcode before typing again."
    }
  }

  static var settingsSearchDetail: String {
    switch biometry {
    case .faceID: String(localized: "Lock Tutti and open it with Face ID")
    case .touchID: String(localized: "Lock Tutti and open it with Touch ID")
    default: String(localized: "Lock Tutti and open it with your passcode")
    }
  }

  static func confirm(reason: String) async -> Outcome {
    let context = LAContext()
    var problem: NSError?
    guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &problem) else {
      // A phone with no passcode has no lock to ask for.
      if problem?.code == LAError.passcodeNotSet.rawValue { return .confirmed }
      return .failed(problem?.localizedDescription ?? "")
    }
    do {
      return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        ? .confirmed : .cancelled
    } catch let error as LAError
      where error.code == .userCancel || error.code == .appCancel || error.code == .systemCancel
    {
      return .cancelled
    } catch {
      return .failed(error.localizedDescription)
    }
  }
}

extension AppLockState.ScenePhase {
  init(_ phase: ScenePhase) {
    switch phase {
    case .active: self = .active
    case .inactive: self = .inactive
    case .background: self = .background
    @unknown default: self = .background
    }
  }

  init(_ activationState: UIScene.ActivationState) {
    switch activationState {
    case .foregroundActive: self = .active
    case .foregroundInactive, .unattached: self = .inactive
    case .background: self = .background
    @unknown default: self = .background
    }
  }
}

/// Kettu locked: the app's icon and "Tutti is locked", the biometry glyph on a glass disc at the
/// bottom as the only control, with one line under it. Face ID starts by itself as the app comes to
/// the front; tapping the glyph tries again, and iOS falls back to the passcode. The App Switcher
/// shows the same page while locked.
struct AppLockedView: View {
  let lock: AppLock
  @State private var biometry = LAContext().biometryKindNow

  var body: some View {
    GeometryReader { proxy in
      let compactHeight = proxy.size.height < 720
      VStack(spacing: 0) {
        Spacer(minLength: compactHeight ? 24 : 48)
        VStack(spacing: 0) {
          AppIconChoice.current.preview
            .resizable()
            .frame(width: 88, height: 88)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: Color(red: 180 / 255, green: 60 / 255, blue: 10 / 255).opacity(0.3), radius: 15, y: 14)
            .accessibilityHidden(true)
          Text("Tutti is locked")
            .font(.system(size: 22, weight: .semibold))
            .tracking(-0.44)
            .foregroundStyle(Palette.ink)
            .padding(.top, 20)
            .accessibilityAddTraits(.isHeader)
          if let failure = lock.failure {
            Text(failure)
              .font(.system(size: 13))
              .foregroundStyle(Palette.dangerStrong)
              .multilineTextAlignment(.center)
              .padding(.top, 12)
          }
        }
        .padding(.horizontal, 30)
        Spacer(minLength: compactHeight ? 24 : 48)
        VStack(spacing: 14) {
          Button {
            Task { await lock.unlock() }
          } label: {
            glyph
              .foregroundStyle(Palette.ink)
              .frame(width: 72, height: 72)
              .kettuGlass(in: Circle(), interactive: true)
              .contentShape(Circle())
          }
          // unlock() ignores a tap while biometry is already up, so the glyph stays at full ink.
          .buttonStyle(.plain)
          .accessibilityLabel(hint)
          Text(hint)
            .font(.system(size: 13))
            .foregroundStyle(Palette.ink3)
            .accessibilityHidden(true)
        }
        .padding(.bottom, compactHeight ? 28 : 56)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .listGround()
  }

  @ViewBuilder private var glyph: some View {
    switch biometry {
    case .faceID: Image(icon: .face).font(.system(size: 34))
    case .touchID: Image(systemName: "touchid").font(.system(size: 32, weight: .light))
    default: Image(icon: .lock).font(.system(size: 30))
    }
  }

  private var hint: LocalizedStringKey {
    switch biometry {
    case .faceID: "Tap to unlock with Face ID"
    case .touchID: "Tap to unlock with Touch ID"
    default: "Tap to unlock"
    }
  }
}

extension LAContext {
  /// The biometry this device has set up, read once the policy is checked.
  fileprivate var biometryKindNow: LABiometryType {
    _ = canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    return biometryType
  }
}
