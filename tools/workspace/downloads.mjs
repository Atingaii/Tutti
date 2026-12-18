// Generate the download section from the published tag, including its own pinned checksums.
const [tag] = process.argv.slice(2)
if (!/^v\d+\.\d+\.\d+$/.test(tag ?? '')) throw new Error('Expected a Tutti release tag')
const version = tag.slice(1)
const origin = 'https://tutti.sparkon.cn'
const base = 'https://github.com/Atingaii/Tutti'
const asset = (label, file) => `[${label}](${base}/releases/download/${tag}/${file})`
const packageName = 'Tutti-' + version
const rows = [
  ['Web', `[打开 Tutti · Open Tutti](${origin}/)`],
  [
    'Linux · x64 / ARM64',
    `[在网页的「账号与电脑 → 添加电脑」生成安装命令 · Add a computer](${origin}/?manage)`,
  ],
  ['Mac · Apple 芯片', asset('ARM64 DMG', packageName + '-arm64.dmg')],
  ['Mac · Intel', asset('x64 DMG', packageName + '-x64.dmg')],
  ['Windows · Intel / AMD', asset('x64 EXE', packageName + '-x64-setup.exe')],
  ['Windows · ARM', asset('ARM64 EXE', packageName + '-arm64-setup.exe')],
  ['Android 8.0+', asset('APK', packageName + '.apk')],
  ...(process.argv.includes('--ios')
    ? [
        [
          'iPhone / iPad · iOS 18+',
          asset('IPA（需自行签名 · Re-sign required）', packageName + '.ipa') +
            ' · ' +
            asset('iOS 源码 · iOS source', packageName + '-ios-source.tar.gz'),
        ],
      ]
    : []),
  [
    'Chrome / Edge',
    asset('扩展 ZIP · Extension', 'Tutti-Browser-Connector.zip') +
      ` · [安装指南 · Guide](${base}/blob/${tag}/browser-extension/README.md)`,
  ],
]
console.log(`## 下载 Tutti ${version} · Downloads

| 设备 · Platform | 安装包或入口 · Installer or access |
| --- | --- |
${rows.map(([platform, link]) => `| ${platform} | ${link} |`).join('\n')}

${asset('Android 源码 · Android source', packageName + '-source.tar.gz')} · ${asset('SHA-256 校验值 · Checksums', 'SHA256SUMS')}
`)
