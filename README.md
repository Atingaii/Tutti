# Tutti for Android

[Download Tutti 1.0.0](https://tutti.sparkon.cn/workspace/android/Tutti-1.0.0.apk) · [SHA-256 checksums](https://tutti.sparkon.cn/workspace/android/SHA256SUMS) · [简体中文](./README.zh-CN.md)

Use your Tutti account to reach your Linux computers from Android 8.0 or later. The app uses the original Android client's Kotlin and Jetpack Compose screens for conversations, files and terminals.

1. Sign in with the email or username and password you use on [Tutti Web](https://tutti.sparkon.cn/). You can also register or reset your password with an email code.
2. Open Computers. Your account's existing computers appear automatically. To add a new one, run the one-time command on that Linux machine. Keep the command private.
3. Open an online computer to work with its conversations. Files, agent credentials and session history stay on the computer. Allow a moment for the computer to reconnect after an update.

## Build

Use JDK 17 and Android SDK 36. Set ANDROID_HOME to the SDK directory and run `./gradlew :app:assembleRelease`. The unsigned APK is written to `app/build/outputs/apk/release/`. Sign your own builds with your own key. Android requires the same signing key for subsequent in-place updates.

The [corresponding source](https://tutti.sparkon.cn/workspace/android/Tutti-1.0.0-source.tar.gz) includes the app, protocol library and Gradle wrapper. See [NOTICE](./NOTICE), [LICENSE](./LICENSE) and [LICENSE-EXCEPTION](./LICENSE-EXCEPTION) for attribution and terms.
