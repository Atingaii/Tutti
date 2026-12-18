# Tutti 安卓版

[下载 Tutti 0.1.123](https://github.com/Atingaii/Tutti/releases/download/v0.1.123/Tutti-0.1.123.apk) · [SHA-256 校验值](https://github.com/Atingaii/Tutti/releases/download/v0.1.123/SHA256SUMS) · [English](./README.md)

在 Android 8.0 或更高版本上，通过 Tutti 账号连接 Linux 电脑。会话、文件和终端沿用原版安卓客户端的 Kotlin 和 Jetpack Compose 界面。

1. 使用邮箱或用户名和密码登录，也可以选择 GitHub 或 Google。已有账号可在 [Tutti 网页版](https://tutti.sparkon.cn/?manage)的 **设置 → 账号与电脑 → 登录方式** 中绑定。Google 原生登录不可用时，可选择通过浏览器登录。
2. 打开「电脑」，已有电脑会自动出现。添加新电脑时，在对应的 Linux 电脑上运行一次性命令。请勿将命令发给他人。
3. 打开在线电脑，继续处理这台电脑上的会话。文件、智能体凭据和会话记录保留在各自的电脑上。更新后请稍等片刻，电脑会重新连接。

## 应用更新

可在登录页或 **设置 → 关于** 手动检查更新。应用运行时默认每 6 小时检查一次，可关闭自动检查。你可以稍后处理或跳过某个版本，手动检查仍能找到它。点击「下载更新」后，Tutti 会校验安装包的 SHA-256，等你点击「立即安装」才打开系统安装程序。安卓可能会要求你允许来自 Tutti 的安装。

## 构建

使用 JDK 17 和 Android SDK 36。将 ANDROID_HOME 指向 SDK 目录，运行 `./gradlew :app:assembleRelease`。未签名的安装包生成在 `app/build/outputs/apk/release/`。自行构建时请使用自己的签名密钥，后续覆盖安装需要使用相同的密钥。

[对应源码](https://github.com/Atingaii/Tutti/releases/download/v0.1.123/Tutti-0.1.123-source.tar.gz)包含应用、协议库和 Gradle Wrapper。署名与许可条款见 [NOTICE](./NOTICE)、[LICENSE](./LICENSE) 和 [LICENSE-EXCEPTION](./LICENSE-EXCEPTION)。
