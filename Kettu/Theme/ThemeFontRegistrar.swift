import CoreText
import Foundation
import KettuKit
import UIKit

/// Registers and unregisters package-bundled theme fonts with CoreText at process scope,
/// falling back silently to built-in faces when a font file is invalid or unsupported on iOS.
@MainActor
final class ThemeFontRegistrar {
  private var registeredURLs: [URL] = []
  private var registeredFamiliesByAsset: [String: String] = [:]

  /// Registers all CoreText-supported local font files for `fonts` and updates `Typography`.
  func apply(_ fonts: KettuResolvedFonts, assetURLs: [String: URL]) {
    unregisterAll()

    var customFamilyMap: [String: String] = [:]

    func registerCustomAssets(family: String, paths: [String]) -> String? {
      if let existing = customFamilyMap[family] { return existing }
      var resolvedFamilyName: String?
      for path in paths {
        guard let url = assetURLs[path], KettuThemePath.isCoreTextRegisterableFont(path) else { continue }
        guard let extractedFamily = registerFont(at: url) else { continue }
        registeredFamiliesByAsset[path] = extractedFamily
        if resolvedFamilyName == nil { resolvedFamilyName = extractedFamily }
      }
      if let resolvedFamilyName {
        customFamilyMap[family] = resolvedFamilyName
      }
      return resolvedFamilyName
    }

    func familyFor(_ choice: KettuResolvedFontChoice, isProse: Bool = false) -> String? {
      switch choice {
      case .builtInDefault:
        return nil
      case .system:
        return isProse ? "__system__" : nil
      case .bundled(let familyName):
        return familyName
      case .custom(let family, let paths):
        return registerCustomAssets(family: family, paths: paths)
      }
    }

    Typography.applyThemeFonts(
      ui: familyFor(fonts.ui),
      prose: familyFor(fonts.prose, isProse: true),
      code: familyFor(fonts.code),
      heading: familyFor(fonts.heading))
  }

  func clear() {
    unregisterAll()
    Typography.clearThemeFonts()
  }

  private func registerFont(at url: URL) -> String? {
    guard FileManager.default.fileExists(atPath: url.path) else { return nil }
    guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
      let first = descriptors.first
    else { return nil }

    var error: Unmanaged<CFError>?
    let ok = CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
    if !ok {
      // Allow already-registered fonts for this process; silently skip genuinely invalid files.
      let cfErr = error?.takeRetainedValue()
      let alreadyRegistered =
        cfErr.map { CFErrorGetCode($0) == CTFontManagerError.alreadyRegistered.rawValue } ?? false
      if !alreadyRegistered { return nil }
    } else {
      registeredURLs.append(url)
    }

    if let family = CTFontDescriptorCopyAttribute(first, kCTFontFamilyNameAttribute) as? String, !family.isEmpty {
      return family
    }
    if let postScript = CTFontDescriptorCopyAttribute(first, kCTFontNameAttribute) as? String, !postScript.isEmpty {
      return postScript
    }
    return nil
  }

  private func unregisterAll() {
    for url in registeredURLs {
      CTFontManagerUnregisterFontsForURL(url as CFURL, .process, nil)
    }
    registeredURLs.removeAll()
    registeredFamiliesByAsset.removeAll()
  }
}
