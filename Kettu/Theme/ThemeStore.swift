import Foundation
import KettuKit
import SwiftUI
import UIKit

/// Details about a chosen theme that failed to load, used to show the recovery banner.
struct BrokenThemeNotice: Hashable, Sendable {
  var id: String
  var name: String
  var reason: String
  var marketplace: ThemeMarketplaceSource?
}

/// Manages Kettu theme packages on this iPhone/iPad:
/// - Tracks this device's own chosen theme ID (`kettu` or an installed theme)
/// - Caches the chosen theme manifest and applicable package assets on disk for offline & cold start
/// - Applies mapped color tokens, clamped radii, bundled/package fonts, image backgrounds,
///   notification sounds, and single-mode color scheme pinning
/// - Recovers cleanly to the built-in Kettu palette when a chosen theme fails to load.
@Observable
@MainActor
final class ThemeStore {
  static let shared = ThemeStore()

  private static let legacySelectedIdKey = "kettu.theme.selectedId.v1"
  private static let legacyInstalledCacheKey = "kettu.theme.installedCache.v1"
  private static let legacySourceHostNameKey = "kettu.theme.sourceHostName.v1"

  private let cache: KettuThemeCache
  private let fontRegistrar = ThemeFontRegistrar()

  private(set) var selectedId: String
  private(set) var installed: [InstalledTheme] = []
  private(set) var failed: [FailedThemeEntry] = []
  private(set) var failedPlugins: [FailedPluginTheme] = []
  private(set) var activeSnapshot: InstalledTheme?
  private(set) var brokenActiveTheme: BrokenThemeNotice?
  private(set) var loadingThemes = false
  private(set) var installingListingId: String?
  private(set) var sourceHostId: String?
  private(set) var sourceHostName: String?
  private(set) var generation = 0
  private(set) var cachedAssets: [String: URL] = [:]
  private(set) var optionValuesByTheme: [String: [String: KettuThemeOptionValue]] = [:]

  @ObservationIgnored private var assetSyncTask: Task<Void, Never>?

  private init(cache: KettuThemeCache = KettuThemeCache(rootDirectory: KettuThemeCache.defaultDirectory())) {
    self.cache = cache
    var state = cache.load()

    // Migrate one-time from v1 UserDefaults storage when the file-based cache is empty.
    if state.selection.selectedId == KettuThemeConstants.builtinId,
      let legacyId = UserDefaults.standard.string(forKey: Self.legacySelectedIdKey),
      legacyId != KettuThemeConstants.builtinId
    {
      state.selection.selectedId = legacyId
      state.selection.sourceHostName = UserDefaults.standard.string(forKey: Self.legacySourceHostNameKey)
      if state.hostThemes.installed.isEmpty,
        let data = UserDefaults.standard.data(forKey: Self.legacyInstalledCacheKey),
        let legacyInstalled = try? JSONDecoder().decode([InstalledTheme].self, from: data)
      {
        state.hostThemes = HostThemes(installed: legacyInstalled)
        try? cache.saveHostThemes(state.hostThemes)
        if let active = legacyInstalled.first(where: { $0.id == legacyId }) {
          try? cache.saveThemeSnapshot(active)
          state.activeSnapshot = active
        }
      }
      try? cache.saveSelection(state.selection)
    }

    selectedId = state.selection.selectedId
    sourceHostId = state.selection.sourceHostId
    sourceHostName = state.selection.sourceHostName
    installed = state.hostThemes.installed
    failed = state.hostThemes.failed
    failedPlugins = state.hostThemes.failedPlugins
    activeSnapshot = state.activeSnapshot
    optionValuesByTheme = state.optionValuesByTheme

    if let cacheError = state.cacheError, selectedId != KettuThemeConstants.builtinId {
      brokenActiveTheme = BrokenThemeNotice(
        id: selectedId,
        name: selectedId,
        reason: cacheError,
        marketplace: nil)
    }

    applyCurrentSelection(crossFade: false)
  }

  /// Display name of the currently active theme (`"Tutti"` when built-in or broken).
  var activeThemeName: String {
    guard brokenActiveTheme == nil, let active = activeInstalledTheme else { return "Tutti" }
    return active.theme.name
  }

  /// The currently active installed theme definition, or nil when built-in Kettu is active.
  var activeInstalledTheme: InstalledTheme? {
    guard selectedId != KettuThemeConstants.builtinId, brokenActiveTheme == nil else { return nil }
    if let match = installed.first(where: { $0.id == selectedId }) { return match }
    if let snapshot = activeSnapshot, snapshot.id == selectedId { return snapshot }
    return nil
  }

  /// Color mode pinned by the active single-mode theme, or nil for dual-mode or built-in Kettu.
  var pinnedMode: KettuThemeMode? {
    activeInstalledTheme?.theme.pinnedMode
  }

  /// Computes the effective SwiftUI `ColorScheme` while preserving the user's own preference
  /// underneath so switching back to a dual-mode or built-in theme restores it automatically.
  func effectiveColorScheme(for userPreference: Appearance) -> ColorScheme? {
    let policy = KettuColorModePolicy(
      userPreference: userPreference.policyPreference,
      pinnedMode: pinnedMode)
    switch policy.effectiveOverride {
    case .light: return .light
    case .dark: return .dark
    case nil: return nil
    }
  }

  /// Computes the effective UIKit `UIUserInterfaceStyle` for windows like `LockCover`.
  func effectiveUserInterfaceStyle(for userPreference: Appearance) -> UIUserInterfaceStyle {
    let policy = KettuColorModePolicy(
      userPreference: userPreference.policyPreference,
      pinnedMode: pinnedMode)
    switch policy.effectiveOverride {
    case .light: return .light
    case .dark: return .dark
    case nil: return .unspecified
    }
  }

  /// Resolves which computer stores and fetches themes: the selected computer if online,
  /// otherwise the first owned online computer, otherwise any online computer.
  func targetHost(in app: AppModel) -> HostModel? {
    if let filterId = app.hostFilter,
      let preferred = app.hosts.first(where: { $0.id == filterId && $0.state.isConnected })
    {
      return preferred
    }
    if let ownedOnline = app.hosts.first(where: { $0.info.sharedBy == nil && $0.state.isConnected }) {
      return ownedOnline
    }
    return app.hosts.first(where: { $0.state.isConnected })
  }

  /// Finds an installed theme that came from a Marketplace listing ID.
  func installedTheme(forListingId listingId: String) -> InstalledTheme? {
    installed.first(where: { $0.marketplace?.listingId == listingId })
  }

  /// Returns stored option values for `themeId` (empty when using the theme's defaults).
  func optionValues(for themeId: String) -> [String: KettuThemeOptionValue] {
    optionValuesByTheme[themeId] ?? [:]
  }

  /// Returns resolved option values (stored values merged over theme defaults) for `installed`.
  func resolvedOptionValues(for installed: InstalledTheme) -> [String: KettuThemeOptionValue] {
    installed.theme.resolveOptionValues(stored: optionValuesByTheme[installed.id])
  }

  /// Returns the effective `KettuThemeDefinition` after applying this device's saved options.
  func effectiveDefinition(for installed: InstalledTheme) -> KettuThemeDefinition {
    installed.theme.applyingOptions(optionValuesByTheme[installed.id])
  }

  /// True when any option value for `installed` differs from the theme's declared defaults.
  func hasCustomOptions(for installed: InstalledTheme) -> Bool {
    guard !installed.theme.mobileVisibleOptions.isEmpty else { return false }
    let resolved = installed.theme.resolveOptionValues(stored: optionValuesByTheme[installed.id])
    let defaults = installed.theme.resolveOptionValues(stored: nil)
    return resolved != defaults
  }

  /// Updates one declarative theme option for `installed`, persists per-theme values on disk,
  /// and applies live immediately when `installed` is the active theme.
  func setOptionValue(
    _ value: KettuThemeOptionValue,
    optionId: String,
    for installed: InstalledTheme,
    host: HostModel? = nil
  ) {
    var next = optionValuesByTheme[installed.id] ?? [:]
    next[optionId] = value
    let normalized = installed.theme.resolveOptionValues(stored: next)
    let defaults = installed.theme.resolveOptionValues(stored: nil)
    if normalized == defaults {
      optionValuesByTheme.removeValue(forKey: installed.id)
    } else {
      optionValuesByTheme[installed.id] = normalized
    }
    try? cache.saveOptionValues(optionValuesByTheme)
    if selectedId == installed.id {
      applyCurrentSelection(crossFade: false)
      if let host, host.state.isConnected {
        syncActiveAssets(from: host)
      }
    } else {
      generation &+= 1
    }
  }

  /// Resets all customized options for `installed` back to the theme's declared defaults.
  func resetOptions(for installed: InstalledTheme, host: HostModel? = nil) {
    guard optionValuesByTheme.removeValue(forKey: installed.id) != nil else { return }
    try? cache.saveOptionValues(optionValuesByTheme)
    if selectedId == installed.id {
      applyCurrentSelection(crossFade: false)
      if let host, host.state.isConnected {
        syncActiveAssets(from: host)
      }
    } else {
      generation &+= 1
    }
  }

  /// Returns a cached local file URL for an active theme's package-relative asset path.
  func cachedAssetURL(for relativePath: String) -> URL? {
    guard let normalized = KettuThemePath.normalizeAssetPath(relativePath) else { return nil }
    return cachedAssets[normalized]
  }

  /// Resolves an active theme background for `region` and `mode` respecting accessibility flags.
  func resolvedBackground(
    for region: KettuThemeBackgroundRegion,
    mode: KettuThemeMode,
    reduceTransparency: Bool,
    reduceMotion: Bool
  ) -> KettuResolvedBackground? {
    guard let active = activeInstalledTheme else { return nil }
    let resolved = KettuThemeResolver.resolve(
      installed: active,
      mode: mode,
      optionValues: optionValuesByTheme[active.id],
      reduceTransparency: reduceTransparency,
      reduceMotion: reduceMotion)
    return resolved.backgrounds[region]
  }

  /// Applies a pushed `themes.changed` snapshot from `host` and downloads missing assets.
  func receive(_ hostThemes: HostThemes, from host: HostModel) {
    applyHostThemes(hostThemes, hostId: host.id, hostName: host.displayName)
    syncActiveAssets(from: host)
  }

  /// Fetches installed themes from `host`, updates the offline disk cache, and syncs active assets.
  func refresh(from host: HostModel?) async {
    guard let host, host.state.isConnected else { return }
    loadingThemes = true
    defer { loadingThemes = false }
    do {
      let result = try await host.client.hostThemes()
      applyHostThemes(result, hostId: host.id, hostName: host.displayName)
      await fetchMissingAssetsForActiveTheme(from: host)
    } catch {
      // Older hosts without `themes.get` keep the local offline cache intact.
    }
  }

  /// Selects a theme on this device (`kettu` or an installed theme ID) and live-updates the UI.
  func select(id: String, host: HostModel? = nil, crossFade: Bool = true) {
    if id == KettuThemeConstants.builtinId {
      selectedId = KettuThemeConstants.builtinId
      activeSnapshot = nil
      brokenActiveTheme = nil
      persistSelection()
      applyCurrentSelection(crossFade: crossFade)
      return
    }
    if let match = installed.first(where: { $0.id == id }) {
      selectedId = match.id
      activeSnapshot = match
      brokenActiveTheme = nil
      try? cache.saveThemeSnapshot(match)
      persistSelection()
      applyCurrentSelection(crossFade: crossFade)
      if let host, host.state.isConnected {
        syncActiveAssets(from: host)
      }
      return
    }
    if let snapshot = activeSnapshot, snapshot.id == id {
      selectedId = snapshot.id
      brokenActiveTheme = nil
      persistSelection()
      applyCurrentSelection(crossFade: crossFade)
      return
    }
    selectedId = KettuThemeConstants.builtinId
    brokenActiveTheme = nil
    persistSelection()
    applyCurrentSelection(crossFade: crossFade)
  }

  /// Installs or updates a theme from the Kettu Marketplace (`themes.installMarketplace`).
  @discardableResult
  func installMarketplace(
    listingId: String,
    on host: HostModel,
    update: Bool = false,
    use: Bool = true
  ) async throws -> ThemeInstallResponse {
    installingListingId = listingId
    defer { installingListingId = nil }
    let response = try await host.client.installMarketplaceTheme(
      listingId: listingId, update: update, use: use)
    if response.status == "installed", let installedId = response.id {
      await refresh(from: host)
      if use || response.show == true || selectedId == installedId {
        select(id: installedId, host: host, crossFade: true)
      }
    }
    return response
  }

  /// Installs a format 1 `.json` manifest or format 2 `.zip` theme package on `host`.
  @discardableResult
  func installFile(
    fileName: String,
    data: Data,
    on host: HostModel,
    activate: Bool = true
  ) async throws -> ThemeInstallResponse {
    let ext = (fileName as NSString).pathExtension.lowercased()
    let response: ThemeInstallResponse
    if ext == "zip" {
      guard data.count <= KettuThemeConstants.maxPackageBytes else {
        return ThemeInstallResponse(
          status: "failed", file: fileName, error: ThemeFileError(code: "too-large", file: fileName, line: 1))
      }
      response = try await host.client.addThemePackage(file: fileName, zipBase64: data.base64EncodedString())
    } else {
      guard data.count <= KettuThemeConstants.maxBytes else {
        return ThemeInstallResponse(
          status: "failed", file: fileName, error: ThemeFileError(code: "too-large", file: fileName, line: 1))
      }
      guard let text = String(data: data, encoding: .utf8) else {
        return ThemeInstallResponse(
          status: "failed", file: fileName, error: ThemeFileError(code: "not-json", file: fileName, line: 1))
      }
      response = try await host.client.addTheme(file: fileName, text: text)
    }
    if response.status == "installed", let installedId = response.id {
      await refresh(from: host)
      if activate || response.show == true {
        select(id: installedId, host: host, crossFade: true)
      }
    }
    return response
  }

  /// Confirms replacing an existing theme after a conflict response (`themes.replace`).
  @discardableResult
  func replaceConflict(token: String, on host: HostModel, activate: Bool = true) async throws -> ThemeInstallResponse {
    let response = try await host.client.replaceTheme(token: token)
    if response.status == "installed", let installedId = response.id {
      await refresh(from: host)
      if activate || response.show == true {
        select(id: installedId, host: host, crossFade: true)
      }
    }
    return response
  }

  /// Removes an installed theme from `host` (`themes.remove`) and cleans its offline cache.
  func remove(theme: InstalledTheme, on host: HostModel) async throws {
    try await host.client.removeTheme(id: theme.id)
    installed.removeAll { $0.id == theme.id }
    optionValuesByTheme.removeValue(forKey: theme.id)
    cache.removePackage(themeId: theme.id)
    try? cache.saveHostThemes(HostThemes(installed: installed, failed: failed, failedPlugins: failedPlugins))
    if selectedId == theme.id {
      select(id: KettuThemeConstants.builtinId, crossFade: true)
    }
  }

  /// Applies the current theme generation trait to all connected window scenes.
  func syncWindowScenes() {
    for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
      scene.traitOverrides[KettuThemeGenerationTrait.self] = generation
    }
  }

  /// Formats a `ThemeFileError` or `ThemeLoadFailure` into plain, user-facing English copy.
  static func describeFailure(_ failure: ThemeLoadFailure) -> String {
    switch failure.code {
    case "missing":
      return String(localized: "The theme files are missing on your computer.")
    case "unreadable":
      return String(localized: "The theme files could not be read.")
    case "invalid":
      if let err = failure.error {
        return describeError(err)
      }
      return String(localized: "The theme package is invalid.")
    default:
      return String(localized: "The theme could not be loaded.")
    }
  }

  static func describeError(_ error: ThemeFileError) -> String {
    switch error.code {
    case "too-large", "file-too-large":
      return String(localized: "This theme package is larger than Tutti allows.")
    case "not-json":
      return String(localized: "theme.json is not valid JSON.")
    case "not-theme", "not-package":
      return String(localized: "This file is not a valid Tutti theme package.")
    case "newer-format":
      return String(localized: "This theme requires a newer version of Tutti.")
    case "reserved-name":
      return String(localized: "A theme cannot be named Tutti.")
    case "missing-asset":
      if let asset = error.asset {
        return String(localized: "Missing package asset: \(asset)")
      }
      return String(localized: "A referenced package asset is missing.")
    case "invalid-font":
      return String(localized: "This theme includes an unsupported or invalid font file.")
    case "invalid-color":
      if let path = error.path {
        return String(localized: "Invalid color value at \(path).")
      }
      return String(localized: "This theme contains an invalid color value.")
    case "unreachable":
      return String(localized: "Your computer could not reach the Tutti Marketplace.")
    case "cloud-off":
      return String(localized: "Tutti services are turned off on your computer.")
    case "signed-out":
      return String(localized: "Sign in to your Tutti account on your computer to install themes.")
    case "not-found", "taken-down":
      return String(localized: "This theme is no longer available in the Marketplace.")
    case "mismatch":
      return String(localized: "The downloaded theme failed integrity verification.")
    default:
      if let path = error.path {
        return String(localized: "Invalid theme field at \(path).")
      }
      return String(localized: "Theme error: \(error.code)")
    }
  }

  // MARK: Private

  private func applyHostThemes(_ hostThemes: HostThemes, hostId: String, hostName: String) {
    let sameSourceHost = sourceHostId == nil || sourceHostId == hostId
    installed = hostThemes.installed
    failed = hostThemes.failed
    failedPlugins = hostThemes.failedPlugins
    sourceHostId = hostId
    sourceHostName = hostName
    try? cache.saveHostThemes(hostThemes)
    persistSelection()

    if selectedId != KettuThemeConstants.builtinId {
      if let match = installed.first(where: { $0.id == selectedId }) {
        activeSnapshot = match
        brokenActiveTheme = nil
        try? cache.saveThemeSnapshot(match)
      } else if let failedEntry = failed.first(where: { $0.id == selectedId }) {
        brokenActiveTheme = BrokenThemeNotice(
          id: failedEntry.id,
          name: activeSnapshot?.theme.name ?? failedEntry.id,
          reason: Self.describeFailure(failedEntry.failure),
          marketplace: failedEntry.marketplace ?? activeSnapshot?.marketplace)
      } else if let failedPlugin = failedPlugins.first(where: { $0.id == selectedId }) {
        brokenActiveTheme = BrokenThemeNotice(
          id: failedPlugin.id,
          name: activeSnapshot?.theme.name ?? failedPlugin.id,
          reason: Self.describeFailure(failedPlugin.failure),
          marketplace: nil)
      } else if sameSourceHost, activeSnapshot == nil {
        // Theme no longer exists on its source host and we have no local cached snapshot.
        selectedId = KettuThemeConstants.builtinId
        brokenActiveTheme = nil
        persistSelection()
      }
    }

    var keepIds = Set(installed.map(\.id))
    if selectedId != KettuThemeConstants.builtinId { keepIds.insert(selectedId) }
    optionValuesByTheme = optionValuesByTheme.filter { keepIds.contains($0.key) }
    cache.prunePackages(keeping: keepIds)
    applyCurrentSelection(crossFade: false)
  }

  private func persistSelection() {
    let record = KettuThemeSelectionRecord(
      selectedId: selectedId,
      sourceHostId: sourceHostId,
      sourceHostName: sourceHostName,
      updatedAt: Date().timeIntervalSince1970)
    try? cache.saveSelection(record)
    UserDefaults.standard.set(selectedId, forKey: Self.legacySelectedIdKey)
    if let sourceHostName {
      UserDefaults.standard.set(sourceHostName, forKey: Self.legacySourceHostNameKey)
    }
  }

  private func syncActiveAssets(from host: HostModel) {
    assetSyncTask?.cancel()
    assetSyncTask = Task { @MainActor [weak self] in
      await self?.fetchMissingAssetsForActiveTheme(from: host)
    }
  }

  private func fetchMissingAssetsForActiveTheme(from host: HostModel) async {
    guard host.state.isConnected, let active = activeInstalledTheme else { return }
    let needed = active.theme.applicableAssetPaths
    guard !needed.isEmpty else { return }

    var downloadedAny = false
    for assetPath in needed {
      guard !Task.isCancelled else { return }
      if cache.assetURL(themeId: active.id, relativePath: assetPath) != nil { continue }
      guard let classified = KettuThemePath.classifyAsset(assetPath) else { continue }
      do {
        guard let response = try await host.client.themeAsset(id: active.id, asset: assetPath),
          let data = response.decodedData,
          data.count <= KettuThemePath.maxBytes(for: classified.kind),
          KettuThemePath.validAssetMagic(kind: classified.kind, ext: classified.ext, data: data)
        else { continue }
        _ = try cache.saveAsset(data, themeId: active.id, relativePath: assetPath)
        downloadedAny = true
      } catch {
        // Skip unavailable assets cleanly; unresolved fonts/backgrounds/sounds fall back silently.
        continue
      }
    }

    if downloadedAny, selectedId == active.id {
      applyCurrentSelection(crossFade: false)
    }
  }

  private func applyCurrentSelection(crossFade: Bool) {
    let apply = {
      ThemeBackgroundImageCache.shared.clear()
      if let active = self.activeInstalledTheme {
        let optionValues = self.optionValuesByTheme[active.id]
        let lightResolved = KettuThemeResolver.resolve(installed: active, mode: .light, optionValues: optionValues)
        let darkResolved = KettuThemeResolver.resolve(installed: active, mode: .dark, optionValues: optionValues)
        Palette.applyThemeOverrides(
          light: Self.paletteMap(from: lightResolved.colors),
          dark: Self.paletteMap(from: darkResolved.colors),
          lightRadii: Self.paletteRadii(from: lightResolved.radii),
          darkRadii: Self.paletteRadii(from: darkResolved.radii))

        let assetPaths = active.theme.applicableAssetPaths
        let localAssets = self.cache.cachedAssets(themeId: active.id, paths: assetPaths)
        self.cachedAssets = localAssets
        self.fontRegistrar.apply(lightResolved.fonts, assetURLs: localAssets)
        ThemeSoundManager.shared.apply(
          themeId: active.id,
          sounds: lightResolved.sounds,
          assetURLs: localAssets)
      } else {
        Palette.clearThemeOverrides()
        self.cachedAssets = [:]
        self.fontRegistrar.clear()
        ThemeSoundManager.shared.clear()
      }
      self.generation &+= 1
      self.syncWindowScenes()
    }
    if crossFade {
      WindowCrossFade.run(apply)
    } else {
      apply()
    }
  }

  private static func paletteMap(from resolved: [String: ThemeColorRGBA]) -> [String: PaletteThemeOverrides.RGBA] {
    var result: [String: PaletteThemeOverrides.RGBA] = [:]
    result.reserveCapacity(resolved.count)
    for (token, rgba) in resolved {
      result[token] = PaletteThemeOverrides.RGBA(r: rgba.r, g: rgba.g, b: rgba.b, a: rgba.a)
    }
    return result
  }

  private static func paletteRadii(from radii: KettuResolvedRadii) -> PaletteThemeOverrides.Radii {
    PaletteThemeOverrides.Radii(
      hasCustomRadius: radii.hasCustomRadius,
      card: CGFloat(radii.card),
      banner: CGFloat(radii.banner),
      control: CGFloat(radii.control),
      pill: CGFloat(radii.pill),
      codeBlock: CGFloat(radii.codeBlock),
      composerCard: CGFloat(radii.composerCard),
      composerTray: CGFloat(radii.composerTray),
      messageUser: CGFloat(radii.messageUser),
      tile: CGFloat(radii.tile),
      modal: CGFloat(radii.modal))
  }
}

extension Appearance {
  var policyPreference: KettuColorModePreference {
    switch self {
    case .system: .system
    case .light: .light
    case .dark: .dark
    }
  }
}

/// Preview colors extracted for a built-in, installed, or Marketplace theme in one color mode.
struct ThemePreviewColors: Hashable, Sendable {
  var bg: Color
  var card: Color
  var subtle: Color
  var ink: Color
  var line: Color
  var accent: Color
  var bar: Color
  var edge: Color

  static func kettu(dark: Bool) -> ThemePreviewColors {
    ThemePreviewColors(
      bg: dark ? Color(hex: 0x141416) : .white,
      card: dark ? Color(hex: 0x212124) : .white,
      subtle: dark ? Color(hex: 0x2A2A2D) : Color(hex: 0xEEEEF0),
      ink: dark ? Color.white.opacity(0.86) : Color.black.opacity(0.78),
      line: dark ? Color.white.opacity(0.17) : Color.black.opacity(0.13),
      accent: Color(hex: 0xF2581B),
      bar: dark ? Color(red: 52 / 255, green: 52 / 255, blue: 56 / 255).opacity(0.9) : Color.white.opacity(0.85),
      edge: dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10))
  }

  static func from(colors raw: [String: String], dark: Bool) -> ThemePreviewColors {
    let base = kettu(dark: dark)
    func pick(_ keys: String...) -> Color? {
      for key in keys {
        if let css = raw[key], let rgba = ThemeColorRGBA.parseOrGradientFallback(css) {
          return Color(red: rgba.r, green: rgba.g, blue: rgba.b, opacity: rgba.a)
        }
      }
      return nil
    }
    let bg = pick("bg-app") ?? base.bg
    let card = pick("bg-surface") ?? bg
    let subtle = pick("bg-subtle", "bg-sidebar") ?? base.subtle
    let ink = pick("text-primary") ?? base.ink
    let line = pick("border-default") ?? base.line
    let accent = pick("primary-from", "attention-dot", "attention", "control-on") ?? base.accent
    let bar = pick("bg-raised", "bg-surface", "bg-selected") ?? base.bar
    let edge = pick("border-strong", "border-default") ?? base.edge
    return ThemePreviewColors(
      bg: bg, card: card, subtle: subtle, ink: ink, line: line, accent: accent, bar: bar, edge: edge)
  }

  static func from(
    installed: InstalledTheme?,
    optionValues: [String: KettuThemeOptionValue]? = nil,
    dark: Bool
  ) -> ThemePreviewColors {
    guard let installed else { return kettu(dark: dark) }
    let effective = installed.theme.applyingOptions(optionValues)
    let mode: KettuThemeMode = effective.pinnedMode ?? (dark ? .dark : .light)
    let resolved = effective.resolvedColors(for: mode)
    return from(colors: resolved, dark: mode == .dark)
  }

  static func from(summary: MarketThemeSummary?, dark: Bool) -> ThemePreviewColors {
    guard let summary else { return kettu(dark: dark) }
    let mode: KettuThemeMode = summary.pinnedMode ?? (dark ? .dark : .light)
    return from(colors: summary.previewColors(for: mode), dark: mode == .dark)
  }
}
