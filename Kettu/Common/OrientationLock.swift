import UIKit

/// Manages dynamic interface orientations on compact iPhones: standard pages stay portrait,
/// explicit viewers (Artifacts, video) temporarily unlock landscape, and unfolded dual-screen
/// phones (`iPhone Duo` inner display) or iPads rotate freely in every orientation.
@MainActor
enum OrientationLock {
  /// Minimum shortest-side length (pt) that identifies a tablet-class or unfolded dual-screen canvas
  /// (e.g. iPhone Duo inner screen at 669×951 pt vs folded 466×678 pt and standard iPhones ≤440 pt).
  private static let freeRotationMinSide: CGFloat = 600

  /// Active viewer tokens that explicitly unlock landscape on compact portrait-locked phones.
  private static var landscapeTokens: Set<UUID> = []

  /// Interface orientations permitted on compact portrait-locked phone displays.
  static var allowed: UIInterfaceOrientationMask {
    landscapeTokens.isEmpty ? .portrait : .allButUpsideDown
  }

  /// True when `window` (or the active scene) is on iPad or an unfolded regular-canvas phone
  /// such as iPhone Duo's inner display, where all orientations should remain enabled.
  static func supportsFreeRotation(in window: UIWindow? = nil) -> Bool {
    if UIDevice.current.userInterfaceIdiom == .pad { return true }
    let targetWindow = window ?? activeScene?.windows.first(where: \.isKeyWindow) ?? activeScene?.windows.first
    if let traits = targetWindow?.traitCollection,
      traits.horizontalSizeClass == .regular && traits.verticalSizeClass == .regular
    {
      return true
    }
    let bounds =
      targetWindow?.windowScene?.screen.fixedCoordinateSpace.bounds
      ?? targetWindow?.windowScene?.coordinateSpace.bounds
      ?? targetWindow?.bounds
      ?? .zero
    return min(bounds.width, bounds.height) >= freeRotationMinSide
  }

  /// Resolved orientation mask returned from `UIApplicationDelegate`.
  static func supportedOrientations(for window: UIWindow?) -> UIInterfaceOrientationMask {
    supportsFreeRotation(in: window) ? .all : allowed
  }

  /// Re-evaluates supported orientations after a fold/unfold or size-class transition.
  static func refreshSupportedOrientations() {
    notifyOrientationUpdate()
  }

  /// Whether the active scene is currently in a landscape orientation.
  static var isLandscape: Bool {
    activeScene?.effectiveGeometry.interfaceOrientation.isLandscape ?? false
  }

  /// Unlocks landscape rotation while a viewer holds `token`.
  static func allowLandscape(_ token: UUID) {
    let wasEmpty = landscapeTokens.isEmpty
    landscapeTokens.insert(token)
    if wasEmpty { notifyOrientationUpdate() }
  }

  /// Revokes landscape permission for `token` and restores portrait on portrait-locked phones.
  static func disallowLandscape(_ token: UUID) {
    landscapeTokens.remove(token)
    guard landscapeTokens.isEmpty else { return }
    notifyOrientationUpdate()
    if !supportsFreeRotation(), isLandscape {
      request(.portrait)
    }
  }

  /// Manually toggles landscape/portrait on portrait-locked phones inside landscape-enabled viewers.
  static func toggleOrientation() {
    guard !supportsFreeRotation(), !landscapeTokens.isEmpty else { return }
    request(isLandscape ? .portrait : .landscapeRight)
  }

  private static var activeScene: UIWindowScene? {
    UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
      ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
  }

  private static func notifyOrientationUpdate() {
    guard let scene = activeScene else { return }
    for window in scene.windows {
      window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
    }
  }

  private static func request(_ mask: UIInterfaceOrientationMask) {
    guard let scene = activeScene else { return }
    scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
  }
}
