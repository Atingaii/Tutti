# Tutti for iPhone and iPad

[简体中文](README.zh-CN.md)

Native SwiftUI client for iOS 18 and later. Sign in to Tutti with your username and password, or authorize GitHub or Google in your browser and enter the one-time code in the app. Add computers in [Tutti Web](https://tutti.sparkon.cn/?manage=1). The app retrieves the computer list and uses device-specific encrypted connections.

The [GitHub release](https://github.com/Atingaii/Tutti/releases/latest) contains an unsigned IPA for personal signing and matching source. Use your own Apple signing identity and provisioning profile before installation. The standalone IPA contains the main app only. Widgets, the share extension and push notifications require separate Apple entitlements. Keep signing material private.

For a local device build, open Kettu.xcodeproj in Xcode, select the Kettu scheme, choose your own team and unique bundle identifiers, and configure only the capabilities your team supports. The upstream target and Swift package names are preserved. See [NOTICE](NOTICE), [LICENSE](LICENSE) and [LICENSE-EXCEPTION](LICENSE-EXCEPTION).
