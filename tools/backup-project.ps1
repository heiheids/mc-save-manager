# 源码备份：把工程源码打成 zip，并记录本次即将进行的操作。
#
# 用法（在工程根目录或任意目录均可）：
#   pwsh -File tools/backup-project.ps1 -Note "给 i18n 增加英文语言文件"
#
# 产物：
#   工程备份/源码快照_<yyyyMMdd-HHmmss>.zip
#   工程备份/操作记录.txt（追加一行）
#
# 约定见根目录 约定.md 第 5 节：改文件前必须先备份，备份失败必须中止。

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Note
)

$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot
$backupDir = Join-Path $root '工程备份'
if (-not (Test-Path -LiteralPath $backupDir)) {
    New-Item -ItemType Directory -Path $backupDir | Out-Null
}

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$zipPath = Join-Path $backupDir "源码快照_$stamp.zip"

# 只备份源码与工程资料；排除体积大且可再生的目录。
$excludeDirs = @('target', '.git', '工程备份', '地图缓存', 'backups', '.build')
$excludeFiles = @('*.log')

$items = Get-ChildItem -LiteralPath $root -Force | Where-Object {
    $excludeDirs -notcontains $_.Name -and $_.Name -notmatch '\.log$'
}
if (-not $items) {
    throw "工程根目录为空，拒绝生成空备份：$root"
}

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) "mcsm-backup-$stamp"
New-Item -ItemType Directory -Path $tmp | Out-Null
try {
    foreach ($item in $items) {
        if ($item.PSIsContainer) {
            Copy-Item -LiteralPath $item.FullName -Destination $tmp -Recurse -Force
        } else {
            Copy-Item -LiteralPath $item.FullName -Destination $tmp -Force
        }
    }
    if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force }
    Compress-Archive -Path (Join-Path $tmp '*') -DestinationPath $zipPath -CompressionLevel Optimal
} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

$record = Join-Path $backupDir '操作记录.txt'
$line = "[{0}] 即将进行：{1}  ->  {2}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Note, (Split-Path -Leaf $zipPath)
Add-Content -LiteralPath $record -Value $line -Encoding utf8

$sizeKb = [math]::Round((Get-Item -LiteralPath $zipPath).Length / 1KB, 1)
Write-Host ("备份完成：{0}（{1} KB）" -f (Split-Path -Leaf $zipPath), $sizeKb)
