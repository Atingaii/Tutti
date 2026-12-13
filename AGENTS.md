# AGENTS.md

Guidance for coding agents working in this repository. `CLAUDE.md` imports this file, so edit this one and keep a single source of truth.

## Project

Tutti for Android is the native Kotlin + Jetpack Compose + Material 3 mobile companion for [Tutti](https://tutti.sparkon.cn/), targeting Android 8.0 (API 26) and later.

- **Structure**: Multi-module Gradle project: `:kettu-kit` (pure JVM protocol, Noise_IK / IKpsk1 crypto, relay/direct transport, and domain model with JUnit 5 tests against shared protocol vectors), `:app` (Jetpack Compose + Material 3 application, widgets, notifications, share target), and `:macrobenchmark` (startup/session benchmarks and Baseline Profile generator). Keep `cn.sparkon.tutti` as `applicationId` and `minSdk = 26`.
- **Build & test**: See [docs/development.md](./docs/development.md) for setup, commands, offline demo mode, and release signing, and [docs/performance.md](./docs/performance.md) for macrobenchmarks and Baseline Profiles.
- **Verification**: Run `./gradlew :kettu-kit:test :app:testDebugUnitTest :app:assembleDebug :app:lintDebug` before submitting changes.
- **Cleanup**: After each run, remove temporary test data, build intermediates and duplicate staging copies. Keep only the latest verified local packages and reports per variant. Preserve the last working build if verification fails, along with signing material, user data, the SDK, dependencies and published releases.
- **Test scope**: Keep tests focused on core boundaries only: Noise/encryption, relay/direct transport, pairing/discovery, push, account OAuth/storage, protocol wire decoding/thread state, WebView/GenUI sandbox, diagnostic redaction, and security guards. Do not add unit tests for Compose UI layout, animations, haptics, icons, copy formatting, or cosmetic presentation helpers.
- **Generated assets**: Icons (`tools/icons/generate.mjs`), agent marks (`tools/agent-marks/generate.mjs`), and bilingual strings (`tools/l10n/generate.mjs`) generate Kotlin sources under `app/src/main/kotlin/sh/kettu/android/`. Re-run the generators rather than hand-editing generated tables.

## Conventions

- **License & third-party code**: Licensed under [AGPL-3.0](./LICENSE) with the store distribution and Android platform SDK exception in [LICENSE-EXCEPTION](./LICENSE-EXCEPTION). Check third-party licenses before reusing code; do not pull in GPL/AGPL code from external projects without compatible exception terms.
- **Comments & commits**: Code comments, commit messages (Conventional Commits 1.0.0), and pull requests are in English, except localized user-facing copy and `README.zh-CN.md`.
- **Docs**: Keep `README.md` and `README.zh-CN.md` in sync; keep implementation docs in `docs/` up to date with code changes.
- **Signing & releases**: Never commit keystores, keystore passwords, or signing credentials. Tagging `v*`, publishing GitHub Releases, Google Play, and update feeds are maintainer gates.
