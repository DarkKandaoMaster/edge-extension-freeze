# 依据与实测记录

访问日期 2026-10-12 至 10-14。环境：Edge 129（Win11 家庭版，未加入域或 MDM）。

## 网上资料

| 编号 | 来源 | 要点 | 原文摘录 |
|---|---|---|---|
| S1 | [Chromium `extensions/common/manifest.h`](https://raw.githubusercontent.com/chromium/chromium/main/extensions/common/manifest.h) | 只有 kInternal 和外部位置会自动更新，kUnpacked、kCommandLine 不在其中 | "Only internal and external extensions can be autoupdated." |
| S2 | [Chromium `extension_updater.cc`](https://raw.githubusercontent.com/chromium/chromium/main/chrome/browser/extensions/updater/extension_updater.cc) | 更新器把不可自动更新位置的扩展剔除 | "Remove extensions that aren't in an autoupdatable location." |
| S3 | [Edge 文档 Extension hosting](https://learn.microsoft.com/en-us/microsoft-edge/extensions-chromium/publish/hosting-and-updating)（2026-08-12 更新） | **与 S1、S2 矛盾**：声称"解压目录 + 开发者模式"也会定期检查更新、自动更新 | 这一页改写自 Google 文档，所以保留 `update_url` 删除这道双保险 |
| S4 | [Microsoft 支持：Developer mode extension notification](https://support.microsoft.com/en-us/edge/developer-mode-extension-notification) | 开发者模式扩展提示不允许关闭 | "we don't allow dismissing the notification" |
| S5 | [Chrome 文档 Manifest - key](https://developer.chrome.com/docs/extensions/reference/manifest/key) | `key` 决定扩展 ID | "This value maintains the unique ID of an extension" |
| S6 | [Edge 文档 Sideload an extension](https://learn.microsoft.com/en-us/microsoft-edge/extensions-chromium/getting-started/extension-sideloading) | 加载解压缩扩展、重新加载的官方步骤 | — |
| S7 | [Chromium `extensions/common/file_util.cc`](https://raw.githubusercontent.com/chromium/chromium/main/extensions/common/file_util.cc) | 以下划线开头的目录（如 `_metadata`）只警告，不阻止加载 | "We only warn, and do not block the loading" |

注意：Edge 在上游 Chromium 之上加过自己的限制，比如在非托管设备上拦截 ExtensionSettings。所以上游源码只能作为推断依据，最终以本机实测为准。

## 本机实测（浮图秀，ID `mgpdnhlllbpncjpgokgfogidhoegebod`）

1. 本机已安装的 19 个扩展，`manifest.json` 里都有 `key` 和 `update_url`。Edge 安装时会把 `key` 写进去。
2. 拿用户的 `浮图秀 4.90.2.crx` 和已安装目录比对：
   - 461 个文件里，代码全部一致；不同的 24 个都是 png 图标、`messages.json` 和 `manifest.json`，应该是 Edge 安装时重新写过。
   - crx 的 manifest **没有 `key`**。
   - crx 头里的签名公钥和已安装 manifest 的 `key` 完全相同，用它算出的 ID 就是 `mgpdnhlllbpncjpgokgfogidhoegebod`。
3. 10-12 10:28 用户拖 crx 装回 4.90.2，当时 `location=1`、`from_webstore=false`。11:01 有一次检查（`edge_last_update_check_time`），没有更新。**12:15 被更新到 4.93.2**，之后 `from_webstore=true`。
4. 10-14 16:47 用复制出的副本（有 `key`，已删 `update_url`）解压加载。`location=4`，`path` 是绝对路径，ID 不变，Edge 自动清掉了原来的商店版目录。
5. 加载后，Edge 会在副本的 `_metadata\generated_indexed_rulesets\` 里重新生成 DNR 规则缓存，并去掉 `computed_hashes.json`、`verified_contents.json`。不影响使用。
6. ExtensionSettings 策略那条路的失败记录，见 `D:\Release\DarkKandaoMaster-Scripts\Other-Scripts\Edge 禁止扩展自动更新 调研记录.md`。
