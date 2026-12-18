import Foundation
import Testing

@testable import KettuKit

@Suite struct MarketThemeSummaryTests {
  @Test func decodesFullMarketThemeSummaryAndListingImage() throws {
    let json = #"""
      {
        "state": "listed",
        "listing": {
          "id": "theme-solar-dusk",
          "handle": "kettu",
          "slug": "solar-dusk",
          "name": "Solar Dusk",
          "kind": "theme",
          "description": "Warm twilight palette with bundled serif prose.",
          "visibility": "public",
          "version": "1.2.0",
          "versions": ["1.2.0"],
          "installs": 1420,
          "updatedAt": "2026-04-01T00:00:00Z",
          "mine": false,
          "official": true,
          "theme": {
            "modes": ["light", "dark"],
            "preview": {
              "light": {
                "bg-app": "#fdf6e3",
                "bg-surface": "#eee8d5",
                "text-primary": "#073642",
                "primary-from": "#cb4b16"
              },
              "dark": {
                "bg-app": "#002b36",
                "bg-surface": "#073642",
                "text-primary": "#eee8d5",
                "primary-from": "#dc322f"
              }
            },
            "image": {
              "url": "https://cdn.example.com/themes/solar-dusk.png",
              "sha256": "deadbeef",
              "type": "image/png"
            },
            "parts": ["colors", "fonts", "shape", "background", "sounds", "css", "future-part"],
            "contrast": { "light": 2, "dark": 1 },
            "css": true
          }
        },
        "themeImage": "data:image/png;base64,iVBORw0KGgo="
      }
      """#

    let decoded = try JSONDecoder().decode(CommunityListing.self, from: Data(json.utf8))
    guard case .listed(let listing, _, _) = decoded else {
      Issue.record("Expected listed CommunityListing")
      return
    }
    #expect(listing.kind == "theme")
    #expect(listing.resolvedThemeImage == "data:image/png;base64,iVBORw0KGgo=")

    let summary = try #require(listing.theme)
    #expect(summary.modes == [KettuThemeMode.light, KettuThemeMode.dark])
    #expect(summary.pinnedMode == nil)
    #expect(summary.image?.url == "https://cdn.example.com/themes/solar-dusk.png")
    #expect(summary.image?.sha256 == "deadbeef")
    #expect(summary.parts == [MarketThemePart.colors, .fonts, .shape, .background, .sounds, .css])
    #expect(summary.lightContrastIssues == 2)
    #expect(summary.darkContrastIssues == 1)
    #expect(summary.totalContrastIssues == 3)
    #expect(summary.css == true)
    #expect(summary.previewColors(for: .light)["bg-app"] == "#fdf6e3")
    #expect(summary.previewColors(for: .dark)["bg-app"] == "#002b36")
  }

  @Test func decodesSingleModeThemeSummaryAndResilientCommunityItem() throws {
    let json = #"""
      {
        "id": "theme-midnight",
        "handle": "maker",
        "slug": "midnight-only",
        "name": "Midnight Only",
        "kind": "theme",
        "description": "Dark-only workspace theme.",
        "visibility": "public",
        "version": "1.0.0",
        "installs": 88,
        "updatedAt": "2026-04-01T00:00:00Z",
        "official": false,
        "theme": {
          "modes": ["dark", "unknown-mode"],
          "preview": {
            "dark": { "bg-app": "#0d1117", "attention": "#58a6ff" }
          },
          "parts": ["colors", "icons"],
          "css": false
        },
        "themeImage": null
      }
      """#

    let item = try JSONDecoder().decode(CommunityItem.self, from: Data(json.utf8))
    let summary = try #require(item.theme)
    #expect(summary.modes == [.dark])
    #expect(summary.pinnedMode == .dark)
    #expect(summary.totalContrastIssues == 0)
    #expect(summary.css == false)
    // Single-mode dark theme falls back to dark preview even when asked for light.
    #expect(summary.previewColors(for: .light)["bg-app"] == "#0d1117")
    #expect(MarketThemePart.css.isDesktopOnlyOnIOS == true)
    #expect(MarketThemePart.icons.isDesktopOnlyOnIOS == true)
    #expect(MarketThemePart.colors.isDesktopOnlyOnIOS == false)
  }
}

@Suite struct ThemePackageParsingTests {
  private static func validPNGData() -> Data {
    Data([
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
      0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
      0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    ])
  }

  private static func validTTFData() -> Data {
    Data([0x00, 0x01, 0x00, 0x00, 0x00, 0x0C, 0x00, 0x80])
  }

  private static func validWOFF2Data() -> Data {
    Data("wOF2\u{0000}\u{0001}\u{0000}\u{0000}".utf8)
  }

  private static func validWAVData() -> Data {
    Data("RIFF\u{0024}\u{0000}\u{0000}\u{0000}WAVEfmt ".utf8)
  }

  @Test func parsesFormat1ManifestAndRejectsMissingVariant() throws {
    let validV1 = #"""
      {
        "kettuTheme": 1,
        "name": "Nord Classic",
        "author": "Arctic",
        "version": "1.0.0",
        "fonts": { "ui": "system", "code": "jetbrains-mono" },
        "light": {
          "colors": { "bg-app": "#eceff4", "text-primary": "#2e3440", "attention": "#5e81ac" }
        },
        "dark": {
          "colors": { "bg-app": "#2e3440", "text-primary": "#eceff4", "attention": "#88c0d0" }
        },
        "futureTopField": true
      }
      """#

    let parsed = try KettuThemeManifestParser.parseManifest(validV1).get()
    #expect(parsed.format == 1)
    #expect(parsed.theme.name == "Nord Classic")
    #expect(parsed.theme.supportedModes == [.light, .dark])
    #expect(parsed.theme.pinnedMode == nil)
    #expect(parsed.ignored.contains("futureTopField"))

    let singleModeV1 = #"""
      {
        "kettuTheme": 1,
        "name": "Incomplete V1",
        "dark": { "colors": { "bg-app": "#111111" } }
      }
      """#
    let singleResult = KettuThemeManifestParser.parseManifest(singleModeV1)
    guard case .failure(let err) = singleResult else {
      Issue.record("Expected missing-variant failure for format 1 theme without light mode")
      return
    }
    #expect(err.code == "missing-variant")
  }

  @Test func rejectsNewerFormatReservedNameAndInvalidColor() {
    let newer = ##"{"kettuTheme": 3, "name": "Future", "dark": {"colors": {"bg-app": "#111"}}}"##
    if case .failure(let err) = KettuThemeManifestParser.parseManifest(newer) {
      #expect(err.code == "newer-format")
    } else {
      Issue.record("Expected newer-format error")
    }

    let reserved = ##"{"kettuTheme": 2, "name": "Kettu", "dark": {"colors": {"bg-app": "#111"}}}"##
    if case .failure(let err) = KettuThemeManifestParser.parseManifest(reserved) {
      #expect(err.code == "reserved-name")
    } else {
      Issue.record("Expected reserved-name error")
    }

    let badColor = #"{"kettuTheme": 2, "name": "BadColor", "dark": {"colors": {"bg-app": "not-a-color"}}}"#
    if case .failure(let err) = KettuThemeManifestParser.parseManifest(badColor) {
      #expect(err.code == "invalid-color")
      #expect(err.path == "dark.colors.bg-app")
    } else {
      Issue.record("Expected invalid-color error")
    }
  }

  @Test func validatesFormat2PackageWithDesktopPartsAndClamping() throws {
    let manifest = #"""
      {
        "kettuTheme": 2,
        "name": "Obsidian Studio",
        "author": "Kettu",
        "version": "2.1.0",
        "license": "MIT",
        "description": "Single-mode dark package with custom assets.",
        "fonts": {
          "ui": "DisplaySans",
          "prose": "source-serif-4",
          "code": "WebOnlyMono",
          "faces": [
            { "family": "DisplaySans", "src": "assets/fonts/display.ttf", "weight": 500 },
            { "family": "WebOnlyMono", "src": "assets/fonts/mono.woff2", "weight": "400 700" }
          ]
        },
        "tokens": {
          "radius": 999,
          "radius-card": "20px",
          "composer-radius": -4,
          "unknown-desktop-token": 42
        },
        "backgrounds": {
          "window": {
            "src": "assets/bg/dusk.png",
            "fit": "cover",
            "position": "top center",
            "opacity": 1.8,
            "blur": 120,
            "overlay": "#0b1020",
            "overlayOpacity": 0.45
          },
          "thread": {
            "src": "assets/bg/loop.mp4",
            "fit": "cover"
          }
        },
        "window": { "material": "vibrancy", "opacity": 0.85 },
        "icons": { "files": { "swift": "assets/icons/swift.svg" } },
        "sounds": {
          "approval": "assets/sounds/ping.wav",
          "turnEnded": "assets/sounds/done.ogg"
        },
        "dark": {
          "colors": {
            "bg-app": "linear-gradient(135deg, #101820, #203040)",
            "bg-surface": "#18222c",
            "attention": "#f59e0b",
            "syntax-keyword": "#7dd3fc",
            "ansi-red": "#ef4444",
            "brand-fox": "#00ff00"
          }
        }
      }
      """#

    // Note: "top center" is not in positionKeywords; use "center" to test valid position.
    let fixedManifest = manifest.replacingOccurrences(of: "top center", with: "top left")
    let files: [KettuThemePackageFile] = [
      .init(path: "theme.json", data: Data(fixedManifest.utf8)),
      .init(path: "theme.css", data: Data(":root { --custom-desktop: 1; }".utf8)),
      .init(path: "assets/fonts/display.ttf", data: Self.validTTFData()),
      .init(path: "assets/fonts/mono.woff2", data: Self.validWOFF2Data()),
      .init(path: "assets/bg/dusk.png", data: Self.validPNGData()),
      .init(path: "assets/bg/loop.mp4", data: Data([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70])),
      .init(path: "assets/icons/swift.svg", data: Data("<svg></svg>".utf8)),
      .init(path: "assets/sounds/ping.wav", data: Self.validWAVData()),
      .init(path: "assets/sounds/done.ogg", data: Data("OggS\u{0000}\u{0002}\u{0000}\u{0000}".utf8)),
    ]

    let pkg = try KettuThemeManifestParser.validatePackage(files).get()
    #expect(pkg.format == 2)
    #expect(pkg.hasCss == true)
    #expect(pkg.theme.pinnedMode == .dark)
    #expect(pkg.theme.supportedModes == [.dark])
    #expect(pkg.ignored.contains("tokens.unknown-desktop-token"))
    // Brand tokens are unknown/protected and recorded as ignored rather than kept in colors.
    #expect(pkg.ignored.contains("dark.colors.brand-fox"))
    #expect(pkg.theme.dark?.colors["brand-fox"] == nil)
    // Tokens are clamped to spec bounds.
    #expect(pkg.theme.tokens?["radius"]?.pixelLength == 24)
    #expect(pkg.theme.tokens?["radius-card"]?.pixelLength == 20)
    #expect(pkg.theme.tokens?["composer-radius"]?.pixelLength == 0)
    // Background opacity & blur are clamped.
    #expect(pkg.theme.backgrounds?["window"]?.opacity == 1)
    #expect(pkg.theme.backgrounds?["window"]?.blur == 64)
    // Assets cataloged cleanly.
    #expect(pkg.assets["assets/bg/dusk.png"] == .image)
    #expect(pkg.assets["assets/fonts/display.ttf"] == .font)
    #expect(pkg.assets["assets/fonts/mono.woff2"] == .font)
    #expect(pkg.assets["assets/sounds/ping.wav"] == .audio)
    #expect(pkg.theme.derivedParts(hasCss: pkg.hasCss).contains(.css))
    #expect(pkg.theme.derivedParts(hasCss: pkg.hasCss).contains(.icons))
    #expect(pkg.theme.derivedParts(hasCss: pkg.hasCss).contains(.background))
    #expect(pkg.theme.derivedParts(hasCss: pkg.hasCss).contains(.sounds))
  }

  @Test func rejectsUnsafePathsMissingAssetsAndInvalidFontMagic() {
    let manifest = #"""
      {
        "kettuTheme": 2,
        "name": "Missing Asset",
        "backgrounds": { "window": { "src": "assets/bg/missing.png" } },
        "dark": { "colors": { "bg-app": "#121212" } }
      }
      """#
    let missingRes = KettuThemeManifestParser.validatePackage([
      .init(path: "theme.json", data: Data(manifest.utf8))
    ])
    if case .failure(let err) = missingRes {
      #expect(err.code == "missing-asset")
      #expect(err.asset == "assets/bg/missing.png")
    } else {
      Issue.record("Expected missing-asset error")
    }

    let unsafeRes = KettuThemeManifestParser.validatePackage([
      .init(path: "theme.json", data: Data(manifest.utf8)),
      .init(path: "../escape.png", data: Self.validPNGData()),
    ])
    if case .failure(let err) = unsafeRes {
      #expect(err.code == "unsafe-path")
    } else {
      Issue.record("Expected unsafe-path error")
    }

    let fontManifest = #"""
      {
        "kettuTheme": 2,
        "name": "Bad Font",
        "fonts": {
          "ui": "Broken",
          "faces": [{ "family": "Broken", "src": "assets/fonts/broken.ttf" }]
        },
        "dark": { "colors": { "bg-app": "#121212" } }
      }
      """#
    let badFontRes = KettuThemeManifestParser.validatePackage([
      .init(path: "theme.json", data: Data(fontManifest.utf8)),
      .init(path: "assets/fonts/broken.ttf", data: Data("not-a-ttf-file".utf8)),
    ])
    if case .failure(let err) = badFontRes {
      #expect(err.code == "invalid-font")
    } else {
      Issue.record("Expected invalid-font error")
    }

    #expect(KettuThemePath.normalizeAssetPath("../assets/bg.png") == nil)
    #expect(KettuThemePath.normalizeAssetPath("https://example.com/bg.png") == nil)
    #expect(KettuThemePath.normalizeAssetPath("assets/con.png") == nil)
    #expect(KettuThemePath.normalizeAssetPath("./assets/bg/hero.png") == "assets/bg/hero.png")
  }
}

@Suite struct ThemeResolutionAndPolicyTests {
  @Test func resolvesColorsRadiiFontsBackgroundsSoundsAndFallbacks() throws {
    let manifest = #"""
      {
        "kettuTheme": 2,
        "name": "Studio Theme",
        "fonts": {
          "ui": "DisplaySans",
          "prose": "source-serif-4",
          "code": "WoffOnly",
          "heading": "system",
          "faces": [
            { "family": "DisplaySans", "src": "assets/fonts/display.ttf" },
            { "family": "WoffOnly", "src": "assets/fonts/code.woff2" }
          ]
        },
        "tokens": {
          "radius": 0,
          "radius-card": 14,
          "composer-radius": 20
        },
        "backgrounds": {
          "window": {
            "src": "assets/bg/base.png",
            "fit": "cover",
            "opacity": 0.6,
            "blur": 8,
            "overlay": "#000000",
            "overlayOpacity": 0.3
          },
          "thread": {
            "src": "assets/bg/video.mp4"
          }
        },
        "sounds": {
          "approval": "assets/sounds/ping.wav",
          "turnEnded": "assets/sounds/unsupported.ogg",
          "error": "assets/sounds/error.m4a"
        },
        "dark": {
          "colors": {
            "bg-app": "linear-gradient(90deg, #112233 0%, #445566 100%)",
            "bg-surface": "#1c2430",
            "attention": "#ff9900",
            "syntax-keyword": "#7dd3fc",
            "ansi-green": "#22c55e"
          },
          "backgrounds": {
            "composer": {
              "src": "assets/bg/composer.webp",
              "fit": "tile",
              "opacity": 0.5
            }
          }
        }
      }
      """#
    let parsed = try KettuThemeManifestParser.parseManifest(manifest).get()
    let installed = InstalledTheme(id: "studio-theme", theme: parsed.theme)

    let resolved = KettuThemeResolver.resolve(
      installed: installed,
      mode: .light,
      reduceTransparency: false,
      reduceMotion: true)

    // Single-mode theme pins dark even when light is requested.
    #expect(resolved.pinnedMode == .dark)

    // Gradient bg-app falls back to first stop #112233; bg-raised falls back to bg-surface.
    let bgApp = try #require(resolved.colors["bg-app"])
    #expect(abs(bgApp.r - 0x11 / 255.0) < 0.002)
    #expect(abs(bgApp.g - 0x22 / 255.0) < 0.002)
    #expect(abs(bgApp.b - 0x33 / 255.0) < 0.002)
    #expect(resolved.colors["bg-raised"] == resolved.colors["bg-surface"])
    #expect(resolved.colors["control-on"] == resolved.colors["attention"])
    #expect(resolved.colors["syntax-keyword"] != nil)
    #expect(resolved.colors["ansi-green"] != nil)
    // Unmapped tokens stay absent so iOS Palette falls back cleanly to built-in values.
    #expect(resolved.colors["danger"] == nil)

    // Radii: base radius 0 makes un-overridden radii 0 while explicit overrides apply.
    #expect(resolved.radii.hasCustomRadius == true)
    #expect(resolved.radii.card == 14)
    #expect(resolved.radii.composerCard == 20)
    #expect(resolved.radii.composerTray == 26)
    #expect(resolved.radii.control == 0)
    #expect(resolved.radii.codeBlock == 0)

    // Fonts: TTF custom face resolves, Source Serif 4 resolves bundled, WOFF2 falls back silently.
    #expect(resolved.fonts.ui == .custom(familyName: "DisplaySans", assetPaths: ["assets/fonts/display.ttf"]))
    #expect(resolved.fonts.prose == .bundled(familyName: "Source Serif 4"))
    #expect(resolved.fonts.code == .builtInDefault)
    #expect(resolved.fonts.heading == .system)

    // Backgrounds: image regions resolve, video skipped, reduceMotion sets staticOnly.
    #expect(resolved.backgrounds[.thread] == nil)
    let windowBg = try #require(resolved.backgrounds[.window])
    #expect(windowBg.assetPath == "assets/bg/base.png")
    #expect(windowBg.opacity == 0.6)
    #expect(windowBg.blur == 8)
    #expect(windowBg.staticOnly == true)
    let composerBg = try #require(resolved.backgrounds[.composer])
    #expect(composerBg.fit == .tile)

    // Reduce Transparency suppresses all theme backgrounds cleanly.
    let reduced = KettuThemeResolver.resolve(
      installed: installed,
      mode: .dark,
      reduceTransparency: true,
      reduceMotion: false)
    #expect(reduced.backgrounds.isEmpty)

    // Sounds: wav and m4a kept, desktop-only ogg dropped silently.
    #expect(resolved.sounds[.approval] == "assets/sounds/ping.wav")
    #expect(resolved.sounds[.error] == "assets/sounds/error.m4a")
    #expect(resolved.sounds[.turnEnded] == nil)

    // Built-in / nil resolves cleanly to defaults.
    #expect(KettuThemeResolver.resolve(installed: nil, mode: .dark) == .builtIn)
    #expect(KettuResolvedRadii.resolve(from: [:]) == .builtIn)
  }

  @Test func singleModePinningRestoresUserColorModePreference() {
    // Dark-only theme overrides System and Light preferences.
    let pinnedDarkFromSystem = KettuColorModePolicy(userPreference: .system, pinnedMode: .dark)
    #expect(pinnedDarkFromSystem.isPinned == true)
    #expect(pinnedDarkFromSystem.effectiveOverride == .dark)
    #expect(pinnedDarkFromSystem.resolvedMode(systemIsDark: false) == .dark)

    let pinnedLightFromDark = KettuColorModePolicy(userPreference: .dark, pinnedMode: .light)
    #expect(pinnedLightFromDark.effectiveOverride == .light)
    #expect(pinnedLightFromDark.resolvedMode(systemIsDark: true) == .light)

    // Switching back to a dual-mode or built-in theme restores the user's saved choice.
    let restoredSystem = KettuColorModePolicy(userPreference: .system, pinnedMode: nil)
    #expect(restoredSystem.isPinned == false)
    #expect(restoredSystem.effectiveOverride == nil)
    #expect(restoredSystem.resolvedMode(systemIsDark: false) == .light)
    #expect(restoredSystem.resolvedMode(systemIsDark: true) == .dark)

    let restoredLight = KettuColorModePolicy(userPreference: .light, pinnedMode: nil)
    #expect(restoredLight.effectiveOverride == .light)
    #expect(restoredLight.resolvedMode(systemIsDark: true) == .light)
  }

  @Test func notificationSoundSnapshotMapsScenariosAndProtectsSecurityNotices() {
    let snapshot = ThemeNotificationSoundsSnapshot(
      themeId: "studio-theme",
      files: [
        "approval": "theme-studio-approval.wav",
        "turnEnded": "theme-studio-turn.caf",
        "error": "../escape.wav",
      ])
    #expect(snapshot.soundFilename(for: .permission) == "theme-studio-approval.wav")
    #expect(snapshot.soundFilename(for: .turnEnded) == "theme-studio-turn.caf")
    #expect(snapshot.soundFilename(for: .routineEnded) == "theme-studio-turn.caf")
    // Invalid traversal path rejected cleanly.
    #expect(snapshot.soundFilename(for: .error) == nil)
    // Security/pairing notices never use custom theme sounds.
    #expect(snapshot.soundFilename(for: .deviceRequest) == nil)
    #expect(snapshot.soundFilename(for: .deviceJoined) == nil)
    #expect(snapshot.soundFilename(for: .planLimit) == nil)
  }
}

private final class ThemeTestChannel: HostChannel {
  private let results: [String: JSONValue]

  init(_ results: [String: JSONValue] = [:]) {
    self.results = results
  }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    results[method] ?? .null
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

@Suite struct ThemeOfflineCacheAndProtocolTests {
  @Test func persistsSelectionThemesAssetsAndDetectsCorruptCache() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("kettu-theme-cache-test-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let cache = KettuThemeCache(rootDirectory: tempDir)

    // Cold empty cache falls back to built-in Kettu cleanly.
    let empty = cache.load()
    #expect(empty.selection.selectedId == KettuThemeConstants.builtinId)
    #expect(empty.resolvedActiveTheme == nil)
    #expect(empty.cacheError == nil)

    // Save a theme package snapshot, selection, host themes, and an asset on disk.
    let themeDef = KettuThemeDefinition(
      format: 2,
      name: "Twilight",
      author: "Kettu",
      version: "1.0.0",
      backgrounds: ["window": KettuThemeBackground(src: "assets/bg/twilight.png")],
      light: nil,
      dark: KettuThemeVariant(colors: ["bg-app": "#0f172a"]))
    let installed = InstalledTheme(
      id: "twilight",
      theme: themeDef,
      marketplace: ThemeMarketplaceSource(listingId: "listing-twilight", version: "1.0.0"),
      hasCss: false,
      assets: ["assets/bg/twilight.png"])

    try cache.saveSelection(
      KettuThemeSelectionRecord(
        selectedId: "twilight",
        sourceHostId: "host-1",
        sourceHostName: "Studio Mac",
        updatedAt: 1000))
    try cache.saveHostThemes(HostThemes(installed: [installed]))
    try cache.saveThemeSnapshot(installed)
    let bgBytes = Data([0x89, 0x50, 0x4E, 0x47])
    let savedURL = try cache.saveAsset(bgBytes, themeId: "twilight", relativePath: "assets/bg/twilight.png")
    #expect(FileManager.default.fileExists(atPath: savedURL.path))

    // Reject path traversal when caching assets.
    #expect(throws: ThemeFileError.self) {
      try cache.saveAsset(bgBytes, themeId: "twilight", relativePath: "../outside.png")
    }
    #expect(cache.assetURL(themeId: "twilight", relativePath: "../outside.png") == nil)

    // Reload from a fresh cache instance (offline cold launch).
    let reloaded = KettuThemeCache(rootDirectory: tempDir).load()
    #expect(reloaded.selection.selectedId == "twilight")
    #expect(reloaded.selection.sourceHostName == "Studio Mac")
    #expect(reloaded.resolvedActiveTheme?.theme.name == "Twilight")
    #expect(reloaded.resolvedActiveTheme?.theme.pinnedMode == .dark)
    #expect(reloaded.cacheError == nil)
    let cachedAssets = cache.cachedAssets(themeId: "twilight", paths: ["assets/bg/twilight.png"])
    #expect(cachedAssets["assets/bg/twilight.png"] != nil)

    // Pruning removes unused theme folders while preserving active ones.
    let stale = InstalledTheme(
      id: "old-theme",
      theme: KettuThemeDefinition(name: "Old", light: nil, dark: KettuThemeVariant(colors: ["bg-app": "#000"])))
    try cache.saveThemeSnapshot(stale)
    cache.prunePackages(keeping: ["twilight"])
    let staleDir = tempDir.appendingPathComponent("packages/old-theme", isDirectory: true)
    #expect(!FileManager.default.fileExists(atPath: staleDir.path))
    #expect(cache.assetURL(themeId: "twilight", relativePath: "assets/bg/twilight.png") != nil)

    // Corrupted cached snapshot reports cacheError instead of crashing.
    let corruptURL = tempDir.appendingPathComponent("packages/twilight/installed-theme.json")
    try Data("{ not-json".utf8).write(to: corruptURL)
    let broken = KettuThemeCache(rootDirectory: tempDir).load()
    #expect(broken.activeSnapshot == nil)
    #expect(broken.cacheError != nil)
  }

  @Test func decodesThemeRPCsAndThemesChangedEvent() async throws {
    let channel = ThemeTestChannel([
      "themes.installMarketplace": [
        "status": "installed",
        "id": "solar-dusk",
        "name": "Solar Dusk",
        "show": true,
        "ignored": [],
      ],
      "themes.add": [
        "status": "conflict",
        "token": "replace-tok-1",
        "name": "Solar Dusk",
        "installedName": "Solar Dusk",
      ],
      "themes.asset": [
        "mimeType": "image/png",
        "dataBase64": "iVBORw0KGgo=",
      ],
    ])
    let client = HostClient(channel: channel)

    let marketInstall = try await client.installMarketplaceTheme(
      listingId: "listing-solar", update: false, use: true)
    #expect(marketInstall.status == "installed")
    #expect(marketInstall.id == "solar-dusk")

    let zipAdd = try await client.addThemePackage(file: "solar.zip", zipBase64: "UEsDBAoAAAAA")
    #expect(zipAdd.status == "conflict")
    #expect(zipAdd.token == "replace-tok-1")

    let fetchedAsset = try await client.themeAsset(id: "solar-dusk", asset: "assets/bg.png")
    let asset = try #require(fetchedAsset)
    #expect(asset.mimeType == "image/png")
    #expect(asset.decodedData == Data(base64Encoded: "iVBORw0KGgo="))

    let eventJSON: JSONValue = [
      "type": "themes.changed",
      "themes": [
        "installed": [
          [
            "id": "solar-dusk",
            "marketplace": ["listingId": "listing-solar", "version": "1.2.0"],
            "hasCss": true,
            "assets": ["assets/bg.png"],
            "theme": [
              "kettuTheme": 2,
              "name": "Solar Dusk",
              "dark": ["colors": ["bg-app": "#111827"]],
            ],
            "ignored": [],
          ]
        ],
        "failed": [],
        "failedPlugins": [
          [
            "id": "broken-plugin-theme",
            "plugin": ["id": "plugin-a", "title": "Plugin A"],
            "failure": ["code": "missing"],
          ]
        ],
      ],
    ]
    let decodedEvent = try #require(HostAdminEvent(json: eventJSON))
    guard case .themesChanged(let hostThemes) = decodedEvent else {
      Issue.record("Expected themesChanged event")
      return
    }
    #expect(hostThemes.installed.count == 1)
    #expect(hostThemes.installed[0].marketplace?.listingId == "listing-solar")
    #expect(hostThemes.installed[0].hasCss == true)
    #expect(hostThemes.failedPlugins.count == 1)
    #expect(hostThemes.failedPlugins[0].plugin.id == "plugin-a")
  }
}
