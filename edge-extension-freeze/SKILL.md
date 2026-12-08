---
name: edge-extension-freeze
description: 把 Microsoft Edge（也适用于 Chrome 等 Chromium 浏览器）里的某个扩展冻结在指定版本、不让它自动更新：从浏览器扩展目录复制出带 key 的副本，去掉 update_url，备份扩展数据，用开发者模式"加载解压缩的扩展"装回去，并读 Secure Preferences 核验 location=4。凡是用户说不想让某个 Edge/Chrome 扩展自动更新、想锁定/冻结/固定扩展版本、新版扩展不好用想退回旧版并保持住、装了旧版 crx 又被自动更新回去、问"解压加载"怎么做，都应使用本技能——即使用户只提到了某个扩展的名字（如浮图秀）而没说"冻结"。主要针对 Windows 上未加入域/MDM 的个人电脑。
---

# Edge 扩展冻结版本（解压加载）

## 先说结论

在没有加入域或 MDM 的个人 Windows 电脑上，**可靠的做法只有"解压加载"**：把扩展复制成一个普通文件夹，在开发者模式下用"加载解压缩的扩展"装回去。Chromium 的更新器会跳过这种扩展。

| 方法 | 结论 | 原因 |
|---|---|---|
| ExtensionSettings 策略 + `override_update_url` | ❌ 个人电脑上无效 | Edge 在非托管设备上会把条目改成 `[BLOCKED]<id>`，并提示"此设备并非由你的组织管理" |
| 拖入旧版 `.crx` 安装 | ❌ 会被更新回去 | 实测装好约 1 小时 47 分钟后就被升级了，`from_webstore` 也从 false 变成了 true |
| 直接解压 `.crx` 再加载 | ⚠️ ID 会变 | crx 里的 manifest 没有 `key`，ID 会按文件夹路径重新算，原数据读不到 |
| 启动参数 `--disable-background-networking` | ⚠️ 未实测 | 影响所有扩展和其它后台联网；从别的程序拉起 Edge 时不会带这个参数 |
| **从已安装目录复制，再解压加载** | ✅ 实测有效 | 已安装扩展的 manifest 里有 `key`，复制出来 ID 不变；位置变成 kUnpacked，更新器跳过 |

依据和原文摘录见 [references/evidence.md](references/evidence.md)。

## 代价（动手前告诉用户）

- **每次启动 Edge 都会弹开发者模式扩展提示**。微软官方明确不允许关闭这个提示。提醒用户不要点提示里的"关闭/停用"，否则扩展会被停用。
- **加载用的文件夹以后不能移动或改名**，Edge 每次启动都从这里读。所以要先让用户定好长期存放的位置，例如 `D:\Programs\BrowserExtensions`，不要放在"中转站"这类临时目录里。
- **删除商店版时，扩展数据可能被清掉**。要先让用户在扩展自己的设置页里导出设置，加载后再导入。不要指望靠原始数据文件恢复：降级时，新版写的数据旧版未必认得。
- 以后只能手动升级：换一个新版文件夹，重新加载即可。

## 操作步骤

脚本是 `scripts/freeze-extension.ps1`，兼容 Windows PowerShell 5.1，文件带 UTF-8 BOM。默认处理 Edge 的 `Default` 配置文件；Chrome 用 `-UserData "$env:LOCALAPPDATA\Google\Chrome\User Data"`。

1. **找到扩展**：
   ```powershell
   powershell -ExecutionPolicy Bypass -File scripts\freeze-extension.ps1 -List
   ```
   会列出 ID、版本、名称（已解析 `__MSG_xxx__`）、`HasKey` 和 `Location`。确认目标扩展当前的版本**就是用户想冻结的版本**。如果已经被更新了，先让用户装回想要的旧版（可以拖入旧版 crx），再立刻做下一步，因为大约两小时内就可能被更新回去。
2. **预览**（不改任何东西）：
   ```powershell
   powershell -ExecutionPolicy Bypass -File scripts\freeze-extension.ps1 -Id <扩展ID> -Dest D:\Programs\BrowserExtensions
   ```
   重点看三处：`manifest key` 应为"有"；`update_url` 会被删掉；要备份哪些数据目录。
3. **用户同意后执行**：同一条命令加 `-Apply`。脚本会做四件事：
   - 复制到 `<Dest>\<名称>-<版本>`；
   - 删掉副本里的 `update_url`（双保险：微软文档声称解压加载的扩展也会更新，删掉后就算 Edge 真去查也没有地址可查）；
   - 把扩展数据备份到 `<Dest>\_数据备份\…`；
   - 核对文件数、key 和版本。

   目标目录已存在时脚本会拒绝执行，不会覆盖。
4. **让用户在 Edge 里操作**（Edge 在 computer-use 里只有只读权限，只能由用户点）：
   1. 在扩展设置页**导出设置**；
   2. 打开 `edge://extensions`，**删除**商店版；
   3. 打开左侧"**开发人员模式**"，点"**加载解压缩的扩展**"，选第 3 步生成的文件夹；
   4. 到扩展设置页**导入设置**。
5. **核验**：
   ```powershell
   powershell -ExecutionPolicy Bypass -File scripts\freeze-extension.ps1 -Check -Id <扩展ID>
   ```
   应看到：`location : 4 解压加载`，路径指向新文件夹，版本正确，`update_url (无)`，`state 1`。原来 `Extensions\<ID>\` 下的商店版目录会被 Edge 自动清掉。
6. 过几天让用户再叫你跑一次 `-Check`，确认版本没有变。

## 判断"有没有被更新"的方法

不要凭"重启后版本没变"下结论。扩展的状态记在 `<User Data>\Default\Secure Preferences` 的 `extensions.settings.<ID>` 里：

| 字段 | 含义 |
|---|---|
| `location` | 1 = 普通安装（会自动更新），4 = 解压加载，10 = 外部组件 |
| `path` | 普通安装时是相对 `Extensions\` 的 `<ID>\<版本>_0`；解压加载时是绝对路径 |
| `from_webstore` | 只针对 Chrome 商店；从 Edge 商店装的也是 false |
| `last_update_time` / `first_install_time` | 1601-01-01 起的微秒数（`-Check` 已换算成本地时间） |
| `edge_last_update_check_time` | Edge 专有字段，最近一次检查更新的时间 |

Edge 启动后大约 1 分钟会检查一次所有扩展的更新。一次检查没装上新版**不代表以后不会更新**：本案例里，第一次检查没更新，约 1 小时 47 分钟后还是被更新了。

PowerShell 5.1 的 `ConvertFrom-Json` 解析 Preferences 会报错，因为里面有空键名和大小写重复的键。要用 `System.Web.Script.Serialization.JavaScriptSerializer`（脚本里已经这么做了），或者改用 Python。

## 用户常问

- **"重新加载"按钮会怎样？** 它会重新读这个文件夹里的文件，并重启扩展。不联网，不更新，ID 和设置都保留。已打开的网页里扩展可能暂时失效，刷新页面即可。
- **开发者模式下顶部的"更新"按钮呢？** 它会让其它商店扩展立刻检查更新；对解压加载的扩展，只相当于重新加载一次。
- **可以故意触发更新来测试吗？** 不建议。这个按钮会更新所有扩展，被测的扩展真被更新的话还得重新冻结。被动等几天再 `-Check` 就够了。
- **用户手上的 crx、源码有用吗？** crx 是签名原包，适合存档；要用来加载，必须补上 `key`（crx 头里的公钥就是已安装 manifest 里的 `key`）。"整理版"源码和发布版不一定一致，别拿来加载。

## 收尾和存档

- 一般没有需要清理的东西。`_数据备份` 只是保险：用户确认设置正常、又重新导出过设置以后，就可以不要了。
- 数据备份里的 `000003.log` 等文件是 LevelDB 数据本身，不是日志，别当垃圾删。
- 需要删除的东西一律先移到 `_待删除\`，让用户自己删。
