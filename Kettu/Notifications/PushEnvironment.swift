import Foundation
import KettuKit

extension ApnsEnvironment {
  /// The APNs service this build's token belongs to, as its signature decides: the sandbox for a
  /// build signed for development, which carries its provisioning profile and says so there, and
  /// production for one signed for distribution. The App Store and TestFlight strip the profile.
  static let current: ApnsEnvironment = {
    #if targetEnvironment(simulator)
      return .sandbox
    #else
      guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
        let data = try? Data(contentsOf: url)
      else { return .production }
      // The profile is a signed message around a property list.
      guard let start = data.range(of: Data("<?xml".utf8)), let end = data.range(of: Data("</plist>".utf8)),
        let plist = try? PropertyListSerialization.propertyList(
          from: data[start.lowerBound..<end.upperBound], format: nil) as? [String: Any],
        let entitlements = plist["Entitlements"] as? [String: Any]
      else { return .production }
      return entitlements["aps-environment"] as? String == "development" ? .sandbox : .production
    #endif
  }()
}
