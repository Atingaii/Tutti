# Tutti for Android

[Download Tutti 1.0.5](https://github.com/Atingaii/Tutti/releases/download/android-v1.0.5/Tutti-1.0.5.apk) · [SHA-256 checksums](https://github.com/Atingaii/Tutti/releases/download/android-v1.0.5/SHA256SUMS) · [简体中文](./README.zh-CN.md)

Use your Tutti account to reach your Linux computers from Android 8.0 or later. The app uses the original Android client's Kotlin and Jetpack Compose screens for conversations, files and terminals.

1. Sign in with the email or username and password you use on [Tutti Web](https://tutti.sparkon.cn/). You can also register or reset your password with an email code.
2. Open Computers. Your account's existing computers appear automatically. To add a new one, run the one-time command on that Linux machine. Keep the command private.
3. Open an online computer to work with its conversations. Files, agent credentials and session history stay on the computer. Allow a moment for the computer to reconnect after an update.

## App updates

You can check for updates on the sign-in screen or in **Settings → About**. Automatic checks run at most every six hours while the app is running. Turn them off to check manually. You can defer a release or skip it and still find it with a manual check. Tutti downloads the APK only when you ask, verifies its SHA-256 digest and waits for you to choose **Install**. Android may ask for permission to install apps from Tutti.

## Build

Use JDK 17 and Android SDK 36. Set ANDROID_HOME to the SDK directory and run `./gradlew :app:assembleRelease`. The unsigned APK is written to `app/build/outputs/apk/release/`. Sign your own builds with your own key. Android requires the same signing key for subsequent in-place updates.

The [corresponding source](https://github.com/Atingaii/Tutti/releases/download/android-v1.0.5/Tutti-1.0.5-source.tar.gz) includes the app, protocol library and Gradle wrapper. See [NOTICE](./NOTICE), [LICENSE](./LICENSE) and [LICENSE-EXCEPTION](./LICENSE-EXCEPTION) for attribution and terms.
