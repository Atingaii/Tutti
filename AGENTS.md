# AGENTS.md

Guidance for coding agents working in this repository. `CLAUDE.md` imports this file, so edit this one and keep a single source of truth.

## Project

Kettu for iOS & iPadOS is the native SwiftUI mobile companion for [Kettu](https://github.com/KettuAI/Kettu), targeting iOS 18+.

- **Structure**: `Kettu.xcodeproj` with the main `Kettu` app target, `KettuWidgets`, `KettuShare`, and `KettuNotifications` extensions, plus the local Swift package `Packages/KettuKit` (`KettuKit`, `KettuHighlight`, `KettuTerminal`).
- **Build & test**: See [docs/development.md](./docs/development.md) for Xcode setup, simulator pairing, asset generators, and TestFlight release steps, and [docs/performance.md](./docs/performance.md) for session benchmarks.
- **Core tests**: Run `swift test --package-path Packages/KettuKit` after protocol, cache, model, or highlighting changes.
- **Test scope**: Keep tests focused on core boundaries only: Noise/encryption, relay/direct transport, pairing/discovery, push/Live Activity, account OAuth/scope, app/terminal lock, diagnostics, GenUI/artifact/file-link security, protocol decoding, rewind, and thread state. Do not add unit tests for SwiftUI layout, animations, icons, scroll/focus plans, accessibility copy, or presentation helpers.
- **Formatting**: Run `swift format -i -r Kettu KettuWidgets KettuShare KettuNotifications Packages/KettuKit` before committing.

## Conventions

- **License & third-party code**: Licensed under [AGPL-3.0](./LICENSE) with the App Store and Apple platform SDK exception in [LICENSE-EXCEPTION](./LICENSE-EXCEPTION). Check third-party licenses before reusing code; do not pull in GPL/AGPL code from external projects without compatible exception terms.
- **Comments & commits**: Code comments, commit messages (Conventional Commits 1.0.0), and pull requests are in English, except localized user-facing copy and `README.zh-CN.md`.
- **Docs**: Keep `README.md` and `README.zh-CN.md` in sync; keep implementation docs in `docs/` up to date with code changes.
- **Signing & releases**: Never commit Apple Team IDs, provisioning profiles, certificates, or App Store Connect API keys. Uploading builds to TestFlight or the App Store is a maintainer gate.
