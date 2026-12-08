<#
.SYNOPSIS
  把 Edge（或 Chrome）里已安装的某个扩展冻结在当前版本：复制成可"解压加载"的目录、去掉 update_url、备份扩展数据；并能检查冻结后的状态。

.EXAMPLE
  # 列出所有扩展（ID、版本、名称、安装位置）
  powershell -ExecutionPolicy Bypass -File freeze-extension.ps1 -List

  # 预览冻结（不改任何东西）
  powershell -ExecutionPolicy Bypass -File freeze-extension.ps1 -Id mgpdnhlllbpncjpgokgfogidhoegebod

  # 执行冻结
  powershell -ExecutionPolicy Bypass -File freeze-extension.ps1 -Id mgpdnhlllbpncjpgokgfogidhoegebod -Dest D:\Programs\BrowserExtensions -Apply

  # 检查冻结后的状态（location 应为 4 = 解压加载）
  powershell -ExecutionPolicy Bypass -File freeze-extension.ps1 -Check -Id mgpdnhlllbpncjpgokgfogidhoegebod
#>
param(
    [string]$Id,
    [string]$Name,
    [string]$Dest = 'D:\Programs\BrowserExtensions',
    [string]$UserData = "$env:LOCALAPPDATA\Microsoft\Edge\User Data",
    [string]$ProfileName = 'Default',
    [string]$BackupDir,
    [switch]$List,
    [switch]$Check,
    [switch]$Apply
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Web.Extensions
$script:Json = New-Object System.Web.Script.Serialization.JavaScriptSerializer
$script:Json.MaxJsonLength = [int]::MaxValue

$Profile_ = Join-Path $UserData $ProfileName
$ExtRoot = Join-Path $Profile_ 'Extensions'

# Chromium mojom::ManifestLocation
$LocationNames = @{
    0 = '无效'; 1 = '普通安装(kInternal，会自动更新)'; 2 = '外部 pref'; 3 = '外部注册表'
    4 = '解压加载(kUnpacked，不会自动更新)'; 5 = '内置组件'; 6 = '外部 pref 下载'
    7 = '策略下载'; 8 = '命令行加载'; 9 = '策略强制安装'; 10 = '外部组件'
}

function Read-JsonFile([string]$Path) {
    # JavaScriptSerializer 能处理空键名和大小写重复的键，PS 5.1 的 ConvertFrom-Json 会在 Preferences 上报错
    $text = [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8)
    return $script:Json.DeserializeObject($text)
}

function Get-DictValue($Dict, [string]$Key) {
    if ($null -eq $Dict) { return $null }
    foreach ($k in $Dict.Keys) { if ($k -ieq $Key) { return $Dict[$k] } }
    return $null
}

function Convert-ChromeTime($Value) {
    if (-not $Value) { return '-' }
    # Chromium 时间：1601-01-01 起的微秒数
    return [DateTime]::FromFileTimeUtc([int64]$Value * 10).ToLocalTime().ToString('yyyy-MM-dd HH:mm:ss')
}

function Resolve-ExtName([string]$Dir, $Manifest) {
    $n = [string](Get-DictValue $Manifest 'name')
    if ($n -notmatch '^__MSG_(.+)__$') { return $n }
    $key = $Matches[1]
    $locales = @()
    $def = [string](Get-DictValue $Manifest 'default_locale')
    foreach ($l in @('zh_CN', $def, 'en')) { if ($l) { $locales += $l } }
    foreach ($l in $locales) {
        $f = Join-Path $Dir "_locales\$l\messages.json"
        if (Test-Path -LiteralPath $f) {
            $msg = Get-DictValue (Read-JsonFile $f) $key
            if ($msg) { return [string](Get-DictValue $msg 'message') }
        }
    }
    return $n
}

function Get-ExtSettings {
    # 扩展的安装信息在 Secure Preferences 里，旧版本在 Preferences 里
    $result = @{}
    foreach ($fn in @('Preferences', 'Secure Preferences')) {
        $p = Join-Path $Profile_ $fn
        if (-not (Test-Path -LiteralPath $p)) { continue }
        $settings = Get-DictValue (Get-DictValue (Read-JsonFile $p) 'extensions') 'settings'
        if ($settings) { foreach ($k in $settings.Keys) { $result[$k] = $settings[$k] } }
    }
    return $result
}

function Get-InstalledExtensions {
    $settings = Get-ExtSettings
    $list = @()
    if (-not (Test-Path -LiteralPath $ExtRoot)) { return $list }
    foreach ($idDir in Get-ChildItem -LiteralPath $ExtRoot -Directory) {
        if ($idDir.Name -notmatch '^[a-p]{32}$') { continue }
        $verDir = Get-ChildItem -LiteralPath $idDir.FullName -Directory | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if (-not $verDir) { continue }
        $mf = Join-Path $verDir.FullName 'manifest.json'
        if (-not (Test-Path -LiteralPath $mf)) { continue }
        $m = Read-JsonFile $mf
        $s = $settings[$idDir.Name]
        $list += [pscustomobject]@{
            Id         = $idDir.Name
            Version    = [string](Get-DictValue $m 'version')
            Name       = Resolve-ExtName $verDir.FullName $m
            Dir        = $verDir.FullName
            HasKey     = [bool](Get-DictValue $m 'key')
            UpdateUrl  = [string](Get-DictValue $m 'update_url')
            Location   = if ($s) { Get-DictValue $s 'location' } else { $null }
            Webstore   = if ($s) { Get-DictValue $s 'from_webstore' } else { $null }
        }
    }
    return $list
}

function Find-Target {
    $all = @(Get-InstalledExtensions)
    if ($Id) { $hit = @($all | Where-Object { $_.Id -eq $Id }) }
    elseif ($Name) { $hit = @($all | Where-Object { $_.Name -like "*$Name*" }) }
    else { throw '请用 -Id 或 -Name 指定扩展，或先用 -List 查看。' }
    if ($hit.Count -eq 0) { throw "在 $ExtRoot 下没找到这个扩展。如果它已经是解压加载的，用 -Check 查看状态。" }
    if ($hit.Count -gt 1) { $hit | Format-Table Id, Version, Name -AutoSize | Out-Host; throw '匹配到多个扩展，请改用 -Id。' }
    return $hit[0]
}

function Remove-UpdateUrl([string]$ManifestPath) {
    $text = [IO.File]::ReadAllText($ManifestPath, [Text.Encoding]::UTF8)
    $pat1 = ',\s*"update_url"\s*:\s*"[^"]*"'          # 不是第一个键
    $pat2 = '"update_url"\s*:\s*"[^"]*"\s*,'          # 是第一个键
    if ($text -match $pat1) { $text = [regex]::Replace($text, $pat1, '', 1) }
    elseif ($text -match $pat2) { $text = [regex]::Replace($text, $pat2, '', 1) }
    else { return $false }
    $m = $script:Json.DeserializeObject($text)    # 改完必须仍是合法 JSON
    if (Get-DictValue $m 'update_url') { throw 'update_url 没删干净' }
    [IO.File]::WriteAllText($ManifestPath, $text, (New-Object Text.UTF8Encoding $false))
    return $true
}

# ---------------- -List ----------------
if ($List) {
    Get-InstalledExtensions | Sort-Object Name | Format-Table Id, Version, Name, HasKey, Location, Webstore -AutoSize | Out-String -Width 220 | Out-Host
    Write-Host "Location：1=普通安装（会自动更新），4=解压加载，10=外部组件。HasKey=False 的扩展复制出来加载后 ID 会变。"
    return
}

# ---------------- -Check ----------------
if ($Check) {
    if (-not $Id) { throw '-Check 需要 -Id。' }
    $s = (Get-ExtSettings)[$Id]
    if (-not $s) { throw "配置文件里没有扩展 $Id（Edge 可能还没保存，关掉 Edge 再查）。" }
    $path = [string](Get-DictValue $s 'path')
    $full = if ([IO.Path]::IsPathRooted($path)) { $path } else { Join-Path $ExtRoot $path }
    $ver = '-'
    $mf = Join-Path $full 'manifest.json'
    if (Test-Path -LiteralPath $mf) {
        $m = Read-JsonFile $mf
        $ver = [string](Get-DictValue $m 'version')
        $upd = [string](Get-DictValue $m 'update_url')
    }
    $loc = Get-DictValue $s 'location'
    Write-Host "扩展 ID       : $Id"
    Write-Host "加载路径      : $full"
    Write-Host "目录是否存在  : $(Test-Path -LiteralPath $mf)"
    Write-Host "版本          : $ver"
    Write-Host "manifest 里的 update_url : $(if ($upd) { $upd } else { '(无)' })"
    Write-Host "location      : $loc  $($LocationNames[[int]$loc])"
    Write-Host "from_webstore : $(Get-DictValue $s 'from_webstore')"
    Write-Host "state         : $(Get-DictValue $s 'state')  (1=启用)   disable_reasons: $(Get-DictValue $s 'disable_reasons')"
    Write-Host "首次安装      : $(Convert-ChromeTime (Get-DictValue $s 'first_install_time'))"
    Write-Host "最近更新      : $(Convert-ChromeTime (Get-DictValue $s 'last_update_time'))"
    Write-Host "最近检查更新  : $(Convert-ChromeTime (Get-DictValue $s 'edge_last_update_check_time'))  (Edge 专有字段；解压加载的扩展通常没有)"
    return
}

# ---------------- 冻结（默认预览，-Apply 执行） ----------------
$t = Find-Target
$safeName = ($t.Name -replace '[\\/:*?"<>|]', '_').Trim()
if (-not $safeName) { $safeName = $t.Id }
$target = Join-Path $Dest "$safeName-$($t.Version)"
if (-not $BackupDir) { $BackupDir = Join-Path $Dest ("_数据备份\$safeName-$($t.Version)-" + (Get-Date -Format 'yyyyMMdd-HHmm')) }
$dataDirs = @('Local Extension Settings', 'Sync Extension Settings', 'Managed Extension Settings', 'DNR Extension Rules') |
    ForEach-Object { Join-Path $Profile_ "$_\$($t.Id)" }
$dataDirs += Join-Path $Profile_ "IndexedDB\chrome-extension_$($t.Id)_0.indexeddb.leveldb"
$dataDirs = @($dataDirs | Where-Object { Test-Path -LiteralPath $_ })

Write-Host "扩展         : $($t.Name)  $($t.Version)  ($($t.Id))"
Write-Host "当前安装位置 : $($t.Location)  $($LocationNames[[int]$t.Location])"
Write-Host "源目录       : $($t.Dir)"
Write-Host "复制到       : $target"
Write-Host "manifest key : $(if ($t.HasKey) { '有，加载后 ID 不变' } else { '没有！加载后 ID 会变，原数据读不到，只能靠扩展自带的导入/导出' })"
Write-Host "update_url   : $(if ($t.UpdateUrl) { "$($t.UpdateUrl) → 副本里删掉" } else { '(无)' })"
Write-Host "数据备份到   : $BackupDir"
$dataDirs | ForEach-Object { Write-Host "    $_" }

if ($t.Location -eq 4) { Write-Host '这个扩展已经是解压加载的，不需要再冻结。' -ForegroundColor Yellow; return }
if (Test-Path -LiteralPath $target) { throw "目标已存在：$target。请换 -Dest，或先把旧目录移到 _待删除\。" }
if (-not $Apply) { Write-Host "`n以上为预览，未做任何修改。确认后加 -Apply 执行。" -ForegroundColor Cyan; return }

if (Get-Process msedge -ErrorAction SilentlyContinue) {
    Write-Host '提示：Edge 正在运行。复制扩展文件没问题；数据备份可能不是最新，介意的话关掉 Edge 再运行。' -ForegroundColor Yellow
}
New-Item -ItemType Directory -Force -Path $Dest | Out-Null
Copy-Item -LiteralPath $t.Dir -Destination $target -Recurse
$removed = Remove-UpdateUrl (Join-Path $target 'manifest.json')
New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null
foreach ($d in $dataDirs) { Copy-Item -LiteralPath $d -Destination (Join-Path $BackupDir (Split-Path (Split-Path $d -Parent) -Leaf)) -Recurse }

$srcCount = (Get-ChildItem -LiteralPath $t.Dir -Recurse -File -Force).Count
$dstCount = (Get-ChildItem -LiteralPath $target -Recurse -File -Force).Count
$m = Read-JsonFile (Join-Path $target 'manifest.json')
Write-Host "`n完成：复制 $dstCount/$srcCount 个文件；update_url $(if ($removed) { '已删除' } else { '原本就没有' })；key $(if (Get-DictValue $m 'key') { '保留' } else { '缺失' })；版本 $(Get-DictValue $m 'version')。" -ForegroundColor Green
Write-Host "接下来让用户：先在扩展设置页导出设置 → edge://extensions 删除商店版 → 打开开发人员模式 → 加载解压缩的扩展，选 $target → 导入设置 → 运行 -Check 确认 location=4。"
