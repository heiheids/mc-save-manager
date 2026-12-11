# 第三批人工翻译：混合占位符改造后新增的模板。
#
# 这些模板是在把 format! 改成 i18n::tf 时产生的，键里含真实换行，
# 不适合交给按行处理的翻译批次，所以在此集中维护。
#
# 用法：pwsh -File tools/merge-lang3.ps1

[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $root

$pairs = [ordered]@{
    "[{dim}] 保存失败: {e}" = "[{dim}] Save failed: {e}"
    "{dim} 太大（{width}×{height} 像素），请分区域导出" = "{dim} is too large ({width}×{height} px); please export it in parts"
    "{shown} … +{more} 种" = "{shown} … +{more} more"
    "`n  区块 ({cx}, {cz})   折跃门 @ ({gx}, {gz})" = "`n  Chunk ({cx}, {cz})   gateway @ ({gx}, {gz})"
    "`n… 还有 {} 处" = "`n… and {} more locations"
    "`n… 还有 {} 个" = "`n… and {} more"
    "=== Minecraft 存档管理器 崩溃报告 ===`n" = "=== Minecraft Save Manager Crash Report ===`n"
    "版本: {}`n" = "Version: {}`n"
    "成功 {ok} 个，失败 {failed}: {errors}" = "Succeeded: {ok}, failed: {failed}: {errors}"
    "第 {index} 处: {e}" = "Location {index}: {e}"
    "点击右上角「打开新存档」`n选择包含 level.dat 的文件夹" = "Click ""Open New Save"" in the top-right corner`nSelect the folder that contains level.dat"
    "跟随系统" = "Follow system"
    "勾选后可框选多个区域，每个区域独立保留；`n                                 左键或右键单击空白处，取消上一个选区" = "Tick to select multiple regions, each kept independently;`n                                 click empty space with either mouse button to drop the last selection"
    "将把剪贴板中的 {count} 个区块粘贴到 {dim}，覆盖原有区块。`n`n操作前会自动备份。" = "Will paste {count} chunks from the clipboard into {dim}, overwriting existing chunks.`n`nThe save is backed up automatically before the operation."
    "将把左侧表单的修改写入 level.dat。`n原文件会先备份为 level.dat_old。" = "Will write the changes from the left form into level.dat.`nThe original file is backed up as level.dat_old first."
    "将从 {dim} 删除 {count} 个匹配的实体。`n`n操作前会自动备份。" = "Will delete {count} matching entities from {dim}.`n`nThe save is backed up automatically before the operation."
    "区块 ({a},{b}) → ({c},{d})  ·  {count} 区块" = "Chunks ({a},{b}) → ({c},{d})  ·  {count} chunks"
    "区块数与头部不符: 头部 {header} 个，实际 {n} 个" = "Chunk count does not match header: header says {header}, actual {n}"
    "扫描完成：{n} 个区块（{full} 个完整，{incomplete} 个未生成），{region_count} 个已加载片区" = "Scan complete: {n} chunks ({full} full, {incomplete} unfinished), {region_count} loaded regions"
    "删除 {selections} 个选区，共 {total_chunks} 个区块（会先自动备份）" = "Delete {selections} selections, {total_chunks} chunks in total (automatic backup first)"
    "时间戳: {}`n" = "Timestamp: {}`n"
    "缩略图尺寸不对: {len} != {TILE_BYTES}" = "Thumbnail size mismatch: {len} != {TILE_BYTES}"
    "位置: {}:{}:{}`n" = "Location: {}:{}:{}`n"
    "已撤销：{label}（还原 {n} 个文件）" = "Undone: {label} ({n} files restored)"
    "已导出 {} 个维度、{} 个区块 → {}`n缓存复用 {} 个，读盘 {} 个" = "Exported {} dimensions, {} chunks → {}`nCache reused {}, read from disk {}"
    "已导出 {chunks} 个区块 → {path}（{kb} KB）" = "Exported {chunks} chunks → {path} ({kb} KB)"
    "已删除 {removed} 个区块（共请求 {requested}），备份在 {backup}" = "Deleted {removed} chunks (requested {requested}), backup at {backup}"
    "已删除 {removed} 个实体（{dimension}），清空 {emptied} 个区块" = "Deleted {removed} entities ({dimension}), emptied {emptied} chunks"
    "已粘贴 {chunks} 个区块（{block_entities} 方块实体 / {entities} 实体）到 ({target_x},{target_z})，备份在 {backup}" = "Pasted {chunks} chunks ({block_entities} block entities / {entities} entities) to ({target_x},{target_z}), backup at {backup}"
    "将删除 {dim} 的 {count} 个区块，共 {selections} 处选区。`n范围：`n{lines}`n`n区块内的方块、方块实体、实体与 POI 都会一并清除。`n`n操作前会自动备份，之后可用工具栏的「撤销」还原。" = "Will delete {count} chunks in {dim}, across {selections} selections.`nRanges:`n{lines}`n`nBlocks, block entities, entities and POI inside those chunks are removed as well.`n`nThe save is backed up automatically first; the toolbar Undo restores it."
    "语言" = "Language"
    "正式版`n作者：黑山大叔" = "Release`nAuthor: Heishan Dashu"
}

$en = [ordered]@{}
$base = Get-Content -LiteralPath 'lang/en-US.json' -Raw -Encoding utf8 | ConvertFrom-Json
foreach ($p in $base.PSObject.Properties) { $en[$p.Name] = $p.Value }
$before = $en.Count
foreach ($k in $pairs.Keys) {
    if (-not $en.Contains($k)) { $en[$k] = $pairs[$k] }
}

$zh = [ordered]@{}
foreach ($k in $en.Keys) { $zh[$k] = $k }

$jsonOpts = @{ Depth = 5 }
[System.IO.File]::WriteAllText((Join-Path $root 'lang/en-US.json'), ($en | ConvertTo-Json @jsonOpts), [System.Text.UTF8Encoding]::new($false))
[System.IO.File]::WriteAllText((Join-Path $root 'lang/zh-CN.json'), ($zh | ConvertTo-Json @jsonOpts), [System.Text.UTF8Encoding]::new($false))

Write-Host ("合并完成：原有 {0} 条，新增 {1} 条，现在 {2} 条" -f $before, ($en.Count - $before), $en.Count)

