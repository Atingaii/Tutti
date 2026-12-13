# Tutti Browser Connector

[下载扩展 / Download ZIP](https://github.com/Atingaii/Tutti/releases/latest/download/Tutti-Browser-Connector.zip)

## 安装和使用

1. 在电脑上启动 Tutti 0.1.0 或更新版本，将上面的 ZIP 解压到一个固定目录。
2. 在 Chrome 中打开 `chrome://extensions`，或在 Edge 中打开 `edge://extensions`。开启开发者模式，选择「加载已解压的扩展程序」，选中包含 `manifest.json` 的目录。
3. 打开 Tutti 的「设置 → 浏览器」，点击「重新检测」。在普通会话中选择桌面扩展。打开需要共享的网页，点击扩展图标，选择「共享当前标签页」。如果还没有打开会话，扩展会等待绑定。
4. 需要时可在扩展中接管操作、断开调试或停止共享。更新扩展时，用新文件替换原目录的内容并在扩展管理页点「重新加载」。

扩展需要标签页、分组、调试和本地通信权限。它会把普通网页的标签信息发给本机 Tutti，智能体可以读取并操作授权的网页。建议保持默认隔离设置，仅共享可信且不含敏感内容的网页。无需使用扩展时，可继续使用内置浏览器。

## Installation and use

1. Start Tutti Desktop 0.1.0 or later and unzip the download to a permanent folder.
2. Visit `chrome://extensions` in Chrome or `edge://extensions` in Edge. Enable Developer mode, choose **Load unpacked**, and select the folder containing `manifest.json`.
3. In Tutti, open **Settings → Browser** and recheck the connection. Choose the extension in a regular chat. On the desired website, open the extension and choose **Share this tab**. Without a chat, the share waits for one.
4. Use the popup to take control, disconnect the debugger or stop sharing. To update, replace the folder contents and click **Reload** on the extensions page.

The extension uses tabs, tab groups, debugging and native messaging. It sends ordinary tab metadata to your local Tutti app. Agents can read and interact with authorized pages. Keep tab isolation enabled and share only trusted pages without sensitive information. The built-in browser works independently.
