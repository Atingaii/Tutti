# Tutti iPhone 和 iPad 客户端

[English](README.md)

使用原生 SwiftUI，支持 iOS 18 及以上版本。使用 Tutti 用户名和密码登录，或在系统浏览器授权 GitHub、Google 后回到应用输入一次性验证码。通过 [Tutti 网页端](https://tutti.sparkon.cn/?manage=1) 添加电脑，应用会同步电脑列表并使用设备专属的加密连接。

[GitHub Release](https://github.com/Atingaii/Tutti/releases/latest) 提供未签名 IPA 及对应源码。安装前请使用自己的 Apple 签名身份和描述文件进行签名。独立 IPA 仅含主应用，小组件、分享扩展和推送通知需要单独的 Apple 权限。请妥善保管签名材料。

在本机编译时，使用 Xcode 打开 Kettu.xcodeproj，选择 Kettu 方案，设置自己的开发团队与唯一的应用标识，仅配置团队支持的能力。保留上游工程的构建目标及 Swift 包名称。请参阅 [NOTICE](NOTICE)、[许可证](LICENSE) 和 [例外条款](LICENSE-EXCEPTION)。
