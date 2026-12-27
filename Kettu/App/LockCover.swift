import KettuKit
import SwiftUI
import UIKit

/// Manages one lock cover `UIWindow` per connected `UIWindowScene` over all of Kettu (sheets and
/// alerts included) when the user asked for Face ID: a lightweight blur while in the background,
/// and the locked page lazily mounted only while locked.
final class LockCoverWindow {
  private var covers: [ObjectIdentifier: SceneCover] = [:]

  /// Reconciles cover windows across every connected `UIWindowScene`, detaching any removed or
  /// disconnected scenes and covering every remaining or newly connected scene.
  func apply(
    scenes: [UIWindowScene],
    coversByScene: [ObjectIdentifier: AppLock.Cover],
    fallbackCover: AppLock.Cover,
    removedScenes: Set<ObjectIdentifier> = [],
    lock: AppLock,
    animated: Bool
  ) {
    for id in removedScenes {
      covers.removeValue(forKey: id)?.tearDown()
    }

    let liveScenes = scenes.filter { !removedScenes.contains(ObjectIdentifier($0)) }
    let liveIDs = Set(liveScenes.map(ObjectIdentifier.init))
    for id in Array(covers.keys) where !liveIDs.contains(id) {
      covers.removeValue(forKey: id)?.tearDown()
    }

    for scene in liveScenes {
      let id = ObjectIdentifier(scene)
      if let existing = covers[id], existing.window.windowScene !== scene {
        existing.tearDown()
        covers.removeValue(forKey: id)
      }
      let target = coversByScene[id] ?? fallbackCover
      if target == .clear && covers[id] == nil { continue }
      let entry =
        covers[id]
        ?? {
          let created = SceneCover(scene: scene)
          covers[id] = created
          return created
        }()
      entry.show(target, lock: lock, animated: animated)
    }
  }

  /// Detaches and removes the cover window owned by a disconnected scene.
  func removeScene(_ scene: UIWindowScene) {
    covers.removeValue(forKey: ObjectIdentifier(scene))?.tearDown()
  }

  /// Convenience helper that applies a uniform cover across all currently connected window scenes.
  func show(_ cover: AppLock.Cover, lock: AppLock, animated: Bool) {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let map = Dictionary(uniqueKeysWithValues: scenes.map { (ObjectIdentifier($0), cover) })
    apply(scenes: scenes, coversByScene: map, fallbackCover: cover, lock: lock, animated: animated)
  }
}

/// Cover `UIWindow` attached to a single `UIWindowScene`.
private final class SceneCover {
  let window: UIWindow
  private let root: UIViewController
  private let blur = UIVisualEffectView(effect: nil)
  private var blurBadge: UIHostingController<RecentsIconBadge>?
  private var page: UIHostingController<LockedPage>?
  private var animator: UIViewPropertyAnimator?
  private var shown = AppLock.Cover.clear
  private var hasShown = false

  init(scene: UIWindowScene) {
    let window = UIWindow(windowScene: scene)
    // Above alerts too, which hold Kettu's words as well.
    window.windowLevel = .alert + 1
    window.backgroundColor = .clear
    let root = UIViewController()
    root.view.backgroundColor = .clear
    blur.frame = root.view.bounds
    blur.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    root.view.addSubview(blur)
    window.rootViewController = root
    self.window = window
    self.root = root
  }

  /// Unlocking fades the locked page out over 0.25 s; entering the background or locking applies
  /// immediately so the App Switcher snapshot is fully covered, and clearing a background blur on
  /// return to the foreground hides the window immediately without a lingering white veil.
  func show(_ cover: AppLock.Cover, lock: AppLock, animated: Bool) {
    if hasShown && cover == shown {
      if cover != .clear {
        window.overrideUserInterfaceStyle = Self.style
        window.isHidden = false
      }
      return
    }
    let previous = shown
    let first = !hasShown
    hasShown = true
    let shouldAnimate =
      !first && AppLockState.shouldAnimateCoverChange(from: previous, to: cover, allowAnimation: animated)
    shown = cover
    animator?.stopAnimation(true)
    animator = nil
    if cover == .locked {
      _ = ensurePage(in: root, lock: lock)
      // The keyboard's window sits above Kettu's, so it goes instead of floating over the page.
      window.windowScene?.windows.forEach { $0.endEditing(true) }
    } else if cover == .blurred {
      _ = ensureBlurBadge(in: root)
    }
    window.overrideUserInterfaceStyle = Self.style
    window.isUserInteractionEnabled = cover == .locked
    root.view.accessibilityViewIsModal = cover == .locked
    window.isHidden = false
    let page = self.page
    let blurBadge = self.blurBadge
    let change = { [blur, blurBadge, page] in
      blur.effect = cover == .clear ? nil : UIBlurEffect(style: .systemMaterial)
      blurBadge?.view.alpha = cover == .blurred ? 1 : 0
      page?.view.alpha = cover == .locked ? 1 : 0
    }
    guard shouldAnimate else {
      UIView.performWithoutAnimation(change)
      window.isHidden = cover == .clear
      if cover != .clear {
        window.layoutIfNeeded()
      }
      return
    }
    let animator = UIViewPropertyAnimator(duration: 0.25, curve: .easeInOut, animations: change)
    animator.addCompletion { [weak self] position in
      guard let self, position == .end, self.shown == .clear else { return }
      self.window.isHidden = true
    }
    animator.startAnimation()
    self.animator = animator
  }

  func tearDown() {
    animator?.stopAnimation(true)
    animator = nil
    window.isUserInteractionEnabled = false
    root.view.accessibilityViewIsModal = false
    window.isHidden = true
    window.rootViewController = nil
    window.windowScene = nil
  }

  private func ensurePage(in root: UIViewController, lock: AppLock) -> UIHostingController<LockedPage> {
    if let page {
      page.rootView = LockedPage(lock: lock)
      return page
    }
    let page = UIHostingController(rootView: LockedPage(lock: lock))
    page.view.backgroundColor = .clear
    page.view.alpha = 0
    root.addChild(page)
    page.view.frame = root.view.bounds
    page.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    root.view.addSubview(page.view)
    page.didMove(toParent: root)
    self.page = page
    return page
  }

  private func ensureBlurBadge(in root: UIViewController) -> UIHostingController<RecentsIconBadge> {
    if let blurBadge {
      blurBadge.rootView = RecentsIconBadge()
      return blurBadge
    }
    let badge = UIHostingController(rootView: RecentsIconBadge())
    badge.view.backgroundColor = .clear
    badge.view.alpha = 0
    badge.view.isUserInteractionEnabled = false
    root.addChild(badge)
    badge.view.frame = root.view.bounds
    badge.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    if let pageView = page?.view {
      root.view.insertSubview(badge.view, belowSubview: pageView)
    } else {
      root.view.addSubview(badge.view)
    }
    badge.didMove(toParent: root)
    self.blurBadge = badge
    return badge
  }

  private static var style: UIUserInterfaceStyle {
    let preference = Appearance(rawValue: UserDefaults.standard.string(forKey: "appearance") ?? "") ?? .system
    return ThemeStore.shared.effectiveUserInterfaceStyle(for: preference)
  }
}

/// The locked page in the language Kettu shows, as its own window draws it.
/// Protected from theme overrides so lock and biometric prompts always stay legible.
private struct LockedPage: View {
  let lock: AppLock

  var body: some View {
    AppLockedView(lock: lock)
      .environment(\.locale, ShownLanguage.locale)
      .kettuProtectedSurface()
      .tint(Palette.control)
      .foregroundStyle(Palette.ink, Palette.ink2, Palette.ink3)
  }
}

/// Centered app icon shown over the multitasking blur in App Switcher when App Lock is enabled.
private struct RecentsIconBadge: View {
  var body: some View {
    AppIconChoice.current.preview
      .resizable()
      .frame(width: 72, height: 72)
      .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
      .shadow(color: Color(red: 180 / 255, green: 60 / 255, blue: 10 / 255).opacity(0.32), radius: 12, y: 10)
      .accessibilityHidden(true)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}
