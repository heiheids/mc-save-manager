# 打包发布：程序 + 完整源码 + 中英文说明 + 技术说明，合成一个 zip。
#
# 命名规则（约定.md 第 6 节）：<模组名>-<目标API>-<版本号>
# 产物固定落在 工程备份/ 下。
#
# 用法：
#   pwsh -File tools/package-release.ps1
#   pwsh -File tools/package-release.ps1 -SkipBuild

[CmdletBinding()]
param(
    [switch]$SkipBuild,
    [string]$Exe = 'target/release/mcworld-app.exe',
    [string]$GameVersion = 'MC26.4'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $root

$cargoToml = Get-Content -LiteralPath 'Cargo.toml' -Raw
$m = [regex]::Match($cargoToml, '(?m)^version\s*=\s*"([^"]+)"')
if (-not $m.Success) { throw 'Cargo.toml 里找不到 workspace 版本号' }
$version = $m.Groups[1].Value

$name = "MinecraftSaveManager-$GameVersion-$version"
$outDir = Join-Path $root '工程备份'
if (-not (Test-Path -LiteralPath $outDir)) { New-Item -ItemType Directory -Path $outDir | Out-Null }
$zipPath = Join-Path $outDir "$name.zip"

# 资源对象（图标 / 版本信息 / 清单）由 icon.ico + Cargo.toml 版本号生成。
# 每次打包前重新生成，避免 exe 里嵌的是旧版本号或漏掉图标。
$node = Get-Command node -ErrorAction SilentlyContinue
if ($node) {
    & $node.Source '.ci/make_rsrc_obj.js' 'crates/app/assets/icon.ico' 'crates/app/assets/icon_obj.obj' | Out-Null
    if ($LASTEXITCODE -ne 0) { throw '生成资源对象失败' }
} else {
    Write-Warning '未找到 node，跳过资源对象重生成（exe 可能缺少图标/版本信息）'
}

if (-not $SkipBuild) {
    Write-Host '正在构建 release…'
    cargo build -p mcworld-app --release
    if ($LASTEXITCODE -ne 0) { throw 'cargo build 失败，终止打包' }
}

# 构建后自检：没有版本信息就说明资源对象没链进去（图标也会是空的）。
$vi = (Get-Item -LiteralPath (Join-Path $root $Exe)).VersionInfo
if ([string]::IsNullOrWhiteSpace($vi.FileVersion)) {
    throw 'exe 缺少版本信息与图标资源，请检查 assets/icon_obj.obj 是否生成并被链接'
}
$exePath = Join-Path $root $Exe
if (-not (Test-Path -LiteralPath $exePath)) { throw "找不到可执行文件：$Exe" }

$stage = Join-Path $env:TEMP "mcsm-pack-$version"
if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
New-Item -ItemType Directory -Path $stage | Out-Null

# ---- 1. 程序与语言文件 ----
$exeName = "MinecraftSaveManager-$GameVersion-$version.exe"
Copy-Item -LiteralPath $exePath -Destination (Join-Path $stage $exeName)
Copy-Item -LiteralPath 'lang' -Destination (Join-Path $stage 'lang') -Recurse
# 默认配置：跟随系统语言
Set-Content -LiteralPath (Join-Path $stage 'config.json') -Encoding utf8 -Value "{`n  `"language`": `"auto`"`n}"

# ---- 2. 源码 ----
$excludeDirs = @('target', '.git', '工程备份', '地图缓存', 'backups', '.build')
$srcStage = Join-Path $stage 'source'
New-Item -ItemType Directory -Path $srcStage | Out-Null
Get-ChildItem -LiteralPath $root -Force | Where-Object {
    $excludeDirs -notcontains $_.Name -and $_.Name -notmatch '\.log$' -and
    $_.Name -notmatch '^i18n_(part|new|keys)' -and $_.Name -notmatch '^ui_strings'
} | ForEach-Object {
    Copy-Item -LiteralPath $_.FullName -Destination $srcStage -Recurse -Force
}

# ---- 3. 说明文档 ----
$zh = @"
Minecraft 存档管理器（$name）
================================================

版本：$version
适配：Minecraft Java 1.21.1 ～ 26.4（含 26.4 正式版，DataVersion 5136）
平台：Windows x64

一、这是什么
  一个不依赖游戏运行的 Minecraft 存档编辑器。直接读写 .mca 区块文件，
  可以浏览地图、删除/复制/粘贴区块、修改 level.dat、导出结构与全图网页。

二、快速开始
  1. 解压本压缩包到任意目录（建议路径不含空格与中文以外的特殊符号）。
  2. 双击 $exeName 启动。
  3. 点击右上角「打开新存档」，选择包含 level.dat 的存档文件夹
     （通常在 .minecraft/saves/<存档名>）。
  4. 地图会在后台逐步加载，底部状态栏显示进度。

三、语言切换
  程序支持简体中文与英文：
  - 默认「跟随系统语言」；
  - 工具栏右侧「语言」菜单可手动切换，选择会写入同目录的 config.json；
  - 也可以直接编辑 config.json：
        { "language": "auto" }   // auto / zh / en

四、安全说明
  - 每次写操作前自动备份到存档目录下的 backups/，可用工具栏「撤销」还原。
  - 删除区块前会扫描末地折跃门并提示，默认跳过含折跃门的区块。
  - 程序不联网、不写注册表、不创建开机自启项。

五、目录内容
  $exeName     主程序
  lang/                    中英文语言文件（zh-CN.json / en-US.json）
  config.json              语言等配置
  source/                  完整源码（cargo build 可重新编译）
  README.md                项目说明
  约定.md                  工程约定
  技术说明.txt             实现细节与适配说明

六、反馈
  源码与更新：https://github.com/heiheids/mc-save-manager
"@
Set-Content -LiteralPath (Join-Path $stage '说明-中文.txt') -Encoding utf8 -Value $zh

$en = @"
Minecraft Save Manager ($name)
================================================

Version : $version
Target  : Minecraft Java 1.21.1 through 26.4 (including the 26.4 release, DataVersion 5136)
Platform: Windows x64

1. What this is
  A Minecraft save editor that works without the game running. It reads and writes
  Anvil .mca region files directly: browse the map, delete / copy / paste chunks,
  edit level.dat, and export structures or a full-map web page.

2. Quick start
  1. Extract this archive anywhere you like.
  2. Double-click $exeName.
  3. Click "Open New Save" in the top-right corner and select the save folder
     that contains level.dat (usually .minecraft/saves/<world>).
  4. The map loads in the background; the status bar shows progress.

3. Language
  Simplified Chinese and English are built in:
  - defaults to "Follow system";
  - the "Language" menu in the toolbar switches manually and writes config.json;
  - or edit config.json directly:
        { "language": "auto" }   // auto / zh / en

4. Safety
  - Every write is preceded by an automatic backup under backups/ in the save folder;
    the toolbar "Undo" restores the previous operation.
  - Before deleting chunks the program scans for end gateways and skips them by default.
  - No network access, no registry writes, no autostart entries.

5. Contents
  $exeName     main executable
  lang/                    language files (zh-CN.json / en-US.json)
  config.json              language and other settings
  source/                  full source code (rebuild with cargo build)
  README.md                project readme
  技术说明.txt             technical notes (Chinese)

6. Links
  Source and releases: https://github.com/heiheids/mc-save-manager
"@
Set-Content -LiteralPath (Join-Path $stage '说明-English.txt') -Encoding utf8 -Value $en

$tech = @"
技术说明（$name）
================================================

一、版本适配结论
  目标环境：Minecraft Java 26.4 正式版（Java 25）
  实测存档：DataVersion 5136，三维度（主世界 / 下界 / 末地）
  - 维度布局：dimensions/<namespace>/<path>（26.1+ 起），已兼容；
  - 区块状态键：26.4 起为小写 status，1.21.1–26.3 为大写 Status，读取时两者都认；
  - 区块调色板：26.x 的 palette 项是空字符串键的复合物，解析已兼容；
  - level.dat：26.3+ 的分散式结构（difficulty_settings / spawn.pos /
    players/data/<uuid>.dat）已支持。

二、实测验证
  - 版本名与 DataVersion 解析正确（26.4 / 5136）。
  - 主世界 5046、末地 2907、下界 2652 个区块全部可扫描。
  - 抽样地表覆盖率 100%。
  - 方块配色覆盖率 100%：本轮补齐 121 种 26.4 存档中缺失的方块配色
    （深板岩矿、陶瓦、铜系、紫水晶、珊瑚、床、凝灰岩、下界砖等）。

三、多语言实现
  - 界面文案统一走 crates/app/src/i18n.rs：
      i18n::t("原文")            静态文本
      i18n::tf("模板 {name}", …) 命名占位符
      tr!("模板 {}", 值)         位置占位符（宏，内部调用 tr_args）
  - 语言文件 lang/zh-CN.json、lang/en-US.json，键为中文原文，共 421 条；
  - 程序内嵌同一份语言文件作为兜底，文件丢失也能运行；
  - 语言来源优先级：config.json 手动选择 > 环境变量 MCSM_LANG > 系统 UI 语言。

四、工程结构
  crates/core/   存档内核（NBT、Anvil、区块、世界、编辑、备份、导出格式）
  crates/app/    界面（主状态、面板、地图视图、后台任务、i18n、主题）
  crates/app/src/i18n.rs   多语言
  crates/app/src/panels.rs 顶栏 / 工具栏 / 侧栏 / 状态栏 / 对话框
  tools/         备份、i18n 合并、打包脚本
  约定.md        工程约定（模块化、依赖、备份、版本、打包规则）

五、构建
  Rust 1.80+，Windows 下：
      cargo build --release
  产物：target/release/mcworld-app.exe

六、已知限制
  - 仅 Windows 实测；
  - 地图为全量扫描，超大存档首次加载需数十秒（有缩略图缓存）；
  - .litematic / .schem 目前只支持导出。
"@
Set-Content -LiteralPath (Join-Path $stage '技术说明.txt') -Encoding utf8 -Value $tech

Copy-Item -LiteralPath 'README.md' -Destination (Join-Path $stage 'README.md')
Copy-Item -LiteralPath '约定.md' -Destination (Join-Path $stage '约定.md')

# ---- 4. 压缩 ----
if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force }
Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $zipPath -CompressionLevel Optimal

$sizeMb = [math]::Round((Get-Item -LiteralPath $zipPath).Length / 1MB, 1)
$record = Join-Path $outDir '操作记录.txt'
Add-Content -LiteralPath $record -Encoding utf8 -Value (
    "[{0}] 打包发布：{1}（{2} MB）" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), (Split-Path -Leaf $zipPath), $sizeMb
)
Remove-Item -LiteralPath $stage -Recurse -Force

Write-Host ("打包完成：{0}（{1} MB）" -f (Split-Path -Leaf $zipPath), $sizeMb)


