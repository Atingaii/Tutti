# Development

How to build, test and ship the app: `Kettu.xcodeproj`, the app in `Kettu`, its extensions `KettuWidgets`, `KettuShare` and `KettuNotifications`, and `Packages/KettuKit`. What the app does is in the [README](../README.md). Commands run from the repository's root.

## Building

Xcode 26 or later, for iOS 18 or later (with native Liquid Glass on iOS 26+ and frosted fallbacks on iOS 18).

- Open `Kettu.xcodeproj` and run the `Kettu` scheme on an iPhone or iPad simulator; a host is added by pairing (below).
- `swift test --package-path Packages/KettuKit` runs the core tests, and only the core gets tests: the Noise handshakes against the hosts' test vectors, the channel and pairing codes against what the hosts' own code wrote, the relay's ids, messages and refusals against the hosts' relay vectors, the notifications' envelopes, signatures and contents against the hosts' push vectors, `RemoteChannel`, pairing included, the host's signing key kept from its notifications state, its moves to a clearly faster path and the relay standby that takes the session over, against a host in the same process, directly and through relays in the same process, the ranking of a host's paths by their round trips and recent failures, the Kettu account's sign-in, PKCE, token refresh, keychain item, list of signed-in clients and relay token against an account service in the same process, the relay's signed region list, certificate pins, the ranking of a host's regions by the whole path and the daily round trip report against the hosts' relay vectors, the owner's host-level requests and their results in the shapes the hosts read and write them, the known hosts, the thread state, and the mobile devices' events and flow control, with their H.264 and HEVC records and frames as VideoToolbox's own encoders write them.
- `tools/bench.sh` runs the session benches on a simulator; [Performance](performance.md) says what they measure, with the signposts, the MetricKit reports and the baseline.
- `swift format -i -r Kettu KettuWidgets KettuShare KettuNotifications Packages/KettuKit` formats the code; run it before a commit, since CI does not check formatting. CI runs only on pull requests: the core tests, then a build of the app.
- The app embeds three extensions: `KettuWidgets`, the plan limit widgets for the Home Screen and the Lock Screen and the Live Activity of the requests that wait, `KettuShare`, the share extension, and `KettuNotifications`, the notification service extension that opens what hosts send. They share the App Group `group.sh.kettu.ios` with the app, and the widgets and the notification extension share its keychain group, `$(AppIdentifierPrefix)sh.kettu.ios`, where they read the device key the app made; the app has the Push Notifications capability too, and Associated Domains for `applinks:kettu.sh` (below). A signed build needs a team that can register all of these; automatic signing does, adding Associated Domains to the App ID the first time, with the team given on the command line (`DEVELOPMENT_TEAM=…`) or in Xcode, never committed. A few files in `Kettu/Theme` are members of the extensions too.

The app is SwiftUI. `Packages/KettuKit` holds what does not draw: the session model and its patches, the typed host client over the `HostChannel` interface, the owner's host-level calls among it (settings, remote access and devices, updates, problem reports), `RemoteChannel`, which pairs with a host from its code and reaches it over its direct addresses and through the Kettu relay with the hosts' encrypted channel (`Remote/`), the Kettu account, which signs in through the website, keeps its refresh token in the keychain and lists and signs out the account's clients (`Account/`), the notifications hosts seal to this device and the Live Activity's attributes (`Push/`), and what the app and its extensions pass through the App Group's container (`AppGroup/`): the widgets' snapshot of plan limits, the share extension's choices, the shares waiting for a draft, and the hosts' signing keys, which the extensions check notifications with. The app writes all but the shares as its hosts change, and the extensions never reach a host.

## Shared parts

Every screen draws with the same parts, which take the desktop's values; a screen keeps no colors, sizes or controls of its own.

- `Kettu/Theme`: `Palette`, the color tokens for light and dark, named as the desktop names them (`app`, `desk`, `card`, `subtle`, `ink`, `ink2`, `ink3`, `faint`, `line`, `control`, `primaryBg`, `fox`, `att`, `success`, `warning`, `danger`, the limit, chart and GitHub colors and the rest); `Typography`, the type scale, all of it following Dynamic Type; `Shadows`, the hairline rings and lifts of cards, controls and popovers; `Icons.xcassets`, the icons, always drawn with `Image(icon:)` from `IconImage.swift` (below).
- `Kettu/Common/Controls.swift`: `KettuButtonStyle` with its kinds (`.primary` the blue tint, `.secondary`, `.danger`, `.ghost`, `.quiet`, and `.ink` only for Stop and the first run's Continue) and sizes, `GlassButton`, `AccountAvatar`, `SendButton`. `SoftSwitch.swift` is the switch, the default toggle style.
- `Kettu/Common/KitParts.swift`: `Pill`, `KindTag`, `FilterChip`, `Tile`, `Segmented`, `Banner`, `kitCard`, `TabHello`, `SearchField`.
- `Kettu/Common/StatusMarks.swift`, also a member of the widgets: one drawing per state, `ProgressRing`, `LimitRing` and `PlanRings`, `PlanProgressRing`, `ContextPie`, `WaitDot`, `DoneCheck`, `CountBadge`, `UnreadDot`; the nine-dot matrix is `DotMatrix`, the Workflow ring `TaskRing`, a computer's connection `ConnectionMark`.
- `Kettu/Common/ListParts.swift` and `FormParts.swift`: rows, section titles, the white card with its hairline and the form pages; `Compat.swift` iOS 26 / iOS 18 compatibility wrappers for Liquid Glass, navigation subtitles, toolbar spacers and safe-area bars; `MenuCard.swift` the menus on glass; `SheetParts.swift` sheet headers, footers and the answer dock; `ToastView.swift` the toast.
- `Kettu/Main/TabTopBar.swift`: the four tabs' top bar, with the account, the computer scope and the tab's actions; `ComputerPicker.swift` is the scope's sheet, opened by a tap, and its system menu, opened by a long press.

A Debug build launched with `-KettuGallery YES` (`xcrun simctl launch <simulator> sh.kettu.ios -KettuGallery YES`) opens a page of every part instead of the app, to compare with the design; it is not in a Release build.

## Icons

The icons are the desktop's set, Hugeicons, drawn at the desktop's 1.8 stroke and kept as custom SF Symbols in `Kettu/Theme/Icons.xcassets`, so they take a color, follow the text size and work in the extensions too. Draw one with `Image(icon: .name)` (`Kettu/Theme/IconImage.swift`), never `Image(.name)`: it is hidden from VoiceOver, which would otherwise read the asset's name, so a button whose label is only an icon needs `.accessibilityLabel`, and an icon that means something on its own takes `Image(icon: .name, label: Text("…"))`. In a `Label` with a title, `Label("…", image: .name)` is fine; in a system menu, which tints template images with the accent, `Image(icon: .name, tint:)` and `Image(host:tint:)` draw in one fixed color; only what belongs to the system, such as Face ID or the status bar, stays an SF Symbol. To add one, put `"name": "HugeiconsExportName"` in `tools/icons/icons.json` (or `{ "icon": "…", "fill": true }` for a filled one) and write the catalog again from a checkout of the public repository with its dependencies installed:

```sh
node tools/icons/generate.mjs <path to the Kettu checkout>
```

It writes every symbol at the small, medium and large scales, the names `Image(icon:)` looks them up by, `Kettu/Theme/IconNames.swift`, and the gallery's list of icons, `Kettu/Common/KitGalleryIcons.swift`.

## Agent marks

`AgentMark` draws each harness's mark as the desktop does, from `Kettu/Theme/AgentMarkArt.swift`: every mark of the desktop's set, in full color and in one color, as layers of SVG path data with their transforms, colors, gradients, strokes, blur and clip, each with the source and license of its artwork. A harness the desktop has no mark for shows its initial on a tile. After the desktop adds or changes a mark, write the file again from a checkout of the public repository with its dependencies installed:

```sh
node tools/agent-marks/generate.mjs <path to the Kettu checkout>
```

It renders each mark's component, takes the brand colors from the desktop's tokens in light and dark, turns any text into outlines with the Mac's fonts (`tools/agent-marks/text.swift`) and formats the file. The gallery (`-KettuGallery YES`) shows every mark.

## Notifications

From protocol 4 a host whose welcome offers `push` takes this device's APNs token, its Live Activity tokens and its choices over the channel, with `notifications.get` and `notifications.set`, and posts each notification to the project's push gateway sealed to the device's key and signed with its own. The app sends its token with each host's choices on every connection, the sandbox's for a build signed for development and production's for one signed for distribution, as the embedded provisioning profile says; `KettuNotifications` opens each envelope with the device key and shows the host's title and body, or the fallback text the push names (`push.fallback.title`, `push.fallback.body`, and for a Live Activity `push.activity.title`, `push.activity.body`, all in the app's string catalog). Answers from a notification run in the app in the background, on a connection of its own.

The simulator gets a real sandbox token, but Apple delivers to it only pushes signed with the project's key, so test with simulated pushes, built as the gateway builds them from a host's request, and `xcrun simctl push <simulator> sh.kettu.ios <payload.json>`. Simulated pushes skip the notification service extension, so a notification shows the fallback text unless its payload is what the extension would have shown, and `simctl` refuses Live Activity pushes, whose views show only once the app starts an activity itself.

## Pairing links

A pairing link, `https://kettu.sh/pair#…`, opens the app on an iPhone that has it, as a universal link: the app is associated with `kettu.sh`, and the website serves `/.well-known/apple-app-site-association` there naming the app's team and bundle id and the `/pair` path. The app opens the pairing page with the code from the link's fragment, from the welcome page or the tabs, and after Face ID when the app is locked. Apple reads the website's file through its CDN when the app is installed, so a build signed by a team other than the one the file names opens the links in Safari, which goes on to the hosted web client's pairing page. The simulator does the same without a live association, so it pairs by pasting the link.

## Pairing a simulator with a host

The simulator has no camera, so it pairs from the code's link:

1. On the host, turn on remote access: in the desktop app, **Settings › Remote access**, then **Add device**, and **Copy** the link; with the daemon, `kettu pair` prints it.
2. Put the link on the simulator's clipboard: `xcrun simctl pbcopy booted <<< 'https://kettu.sh/pair#…'`.
3. In the app, tap **Connect on this network only** on the welcome page, or **Add a computer** in Settings, then **Paste**, and confirm on the host.

The simulator shares the Mac's network, so a host on the same Mac is reached at the addresses its code carries.

## Signing in and the relay against local services

A Debug build reaches the account service and the relay named by a launch argument or the environment instead of the project's: `-KettuAccountURL http://localhost:<port>` (or `KETTU_ACCOUNT_URL`), the origin that serves `/signin/app/` and `/api/`, and `-KettuRelayURL http://localhost:<port>` (or `KETTU_RELAY_URL`), the main relay. A local relay signs its region list with a key of its own, which the app takes from `-KettuRegionKeys <id>=<base64url public key>` (or `KETTU_REGION_KEYS`), only when the relay is not the project's. Start your local services (such as a local [`KettuAI/relay`](https://github.com/KettuAI/relay) instance), then launch with `xcrun simctl launch <simulator> sh.kettu.ios -KettuAccountURL … -KettuRelayURL … -KettuRegionKeys …`. A Release build always uses the project's services.

## Channel fixtures

`Packages/KettuKit/Tests/KettuKitTests/Resources/channel-fixtures.json` holds frames and the IK and IKpsk1 handshakes written by the hosts' own code, `pairing-codes.json` the pairing codes their `encodePairing` writes, with and without relays, and texts their `decodePairing` refuses, `discovery-vectors.json` the handshake, commitment and confirmation codes of the hosts' pairing within one account, `relay-vectors.json` and `push-vectors.json` are copies of the hosts' relay and push vectors, and `noise-vectors.json` is the hosts' copy of cacophony's test vectors. After the hosts' channel, pairing codes, pairing within one account, relay or push vectors change, write the fixtures again from a checkout of the public repository, with Node.js 24 or later:

```sh
node --experimental-transform-types --import ./tools/channel-fixtures/register.mjs \
  tools/channel-fixtures/generate.mjs <path to the Kettu checkout>
```

## Page runtime

`Kettu/Resources/page-runtime.js` is the hosts' artifact page runtime, which gives a page `kettu.use`, bundled into one script that the app puts first in each HTML file of an artifact it serves. Its first line names the commit it was built from. After the hosts' runtime changes, build it again from a checkout of the public repository with its dependencies installed:

```sh
node tools/page-runtime/generate.mjs <path to the Kettu checkout>
```

## Uploading to TestFlight

A build goes to TestFlight only when the maintainer says so. It needs the app's record in App Store Connect for `sh.kettu.ios`, and Xcode signed in with an account of the team that may upload builds (App Manager or Admin).

```sh
xcodebuild -project Kettu.xcodeproj -scheme Kettu -configuration Release \
  -destination 'generic/platform=iOS' -archivePath build/Kettu.xcarchive \
  -allowProvisioningUpdates DEVELOPMENT_TEAM=<team id> archive
xcodebuild -exportArchive -archivePath build/Kettu.xcarchive -exportPath build/export \
  -exportOptionsPlist tools/ExportOptions.plist -allowProvisioningUpdates
```

- The export signs the archive for distribution, creating the Apple Distribution certificate and the App Store profiles the first time, and uploads it.
- The project keeps build number 1: the export (`manageAppVersionAndBuildNumber`) numbers the uploaded build past the last one App Store Connect has, so an upload changes nothing in the project. `MARKETING_VERSION` is the release's version.
- The app target sets `INFOPLIST_KEY_ITSAppUsesNonExemptEncryption = NO`, so App Store Connect does not ask about export compliance for each build: the channel's encryption is CryptoKit's alone (Curve25519, AES-GCM and SHA-256), which needs no documentation. Revisit it if the app ever carries cryptography of its own.
- App Store Connect refuses a build whose binaries use a required-reason API (user defaults, file timestamps, system boot time, disk space, active keyboards) that their bundle's `PrivacyInfo.xcprivacy` leaves out. The app and each extension carry their own; when code starts using one of these APIs, declare it in the manifest of every bundle whose binary uses it, KettuKit's code included.

Then send the build to the public group, which waits until App Store Connect has processed it, sets its What to Test, adds it to the group and submits it for Beta App Review:

```sh
node tools/testflight.mjs --notes en-US=<file> --notes zh-Hans=<file>
```

- It signs in with an App Store Connect API key, the newest key file in `~/.appstoreconnect/private_keys`. An individual key (Generate API Key on your profile in App Store Connect, saved as `ApiKey_<key id>.p8`) needs nothing else; a team key (`AuthKey_<key id>.p8`) also needs `ASC_ISSUER_ID`.
- It takes the newest build of the project's `MARKETING_VERSION` that the group does not have yet; `--build`, `--version` and `--group` pick another, and `--dry-run` only reports what it would change.
- A build of a version Beta App Review approved reaches testers within minutes; the first build of a new version waits for the review.
