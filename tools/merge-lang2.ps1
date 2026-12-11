# 把新增翻译批次合并进 lang/en-US.json，并按英文键集合重建 lang/zh-CN.json。
#
# 与 merge-lang.ps1 的区别：以**现有英文文件为基线**增量合并，而不是从零重生成。
# 输入：i18n_new1.en.json、i18n_new2.en.json（键为源码形态，值含 \n 等转义）
# 输出：lang/en-US.json、lang/zh-CN.json（键为运行时真实字符）
#
# 用法：pwsh -File tools/merge-lang2.ps1

[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $root

function ConvertFrom-SourceLiteral([string]$s) {
    $sb = [System.Text.StringBuilder]::new()
    $i = 0
    while ($i -lt $s.Length) {
        $c = $s[$i]
        if ($c -eq '\' -and ($i + 1) -lt $s.Length) {
            $n = $s[$i + 1]
            switch ($n) {
                'n' { [void]$sb.Append("`n"); $i += 2; continue }
                't' { [void]$sb.Append("`t"); $i += 2; continue }
                'r' { [void]$sb.Append("`r"); $i += 2; continue }
                '"' { [void]$sb.Append('"'); $i += 2; continue }
                '\' { [void]$sb.Append('\'); $i += 2; continue }
                default { [void]$sb.Append($c); $i += 1; continue }
            }
        }
        [void]$sb.Append($c)
        $i += 1
    }
    $sb.ToString()
}

$en = [ordered]@{}
$base = Get-Content -LiteralPath 'lang/en-US.json' -Raw -Encoding utf8 | ConvertFrom-Json
foreach ($p in $base.PSObject.Properties) { $en[$p.Name] = $p.Value }
Write-Host ("基线英文 {0} 条" -f $en.Count)

$added = 0
foreach ($part in Get-ChildItem -Filter 'i18n_new*.en.json' | Sort-Object Name) {
    $obj = Get-Content -LiteralPath $part.FullName -Raw -Encoding utf8 | ConvertFrom-Json
    foreach ($p in $obj.PSObject.Properties) {
        $k = ConvertFrom-SourceLiteral $p.Name
        $v = ConvertFrom-SourceLiteral $p.Value
        if (-not $en.Contains($k)) { $en[$k] = $v; $added++ }
    }
}

# 两条多行模板（源码里用 `\` 续行，翻译批次无法按行处理，这里人工补齐）
$manual = [ordered]@{
    ("当前维度共 {total} 个区块。区块多时会自动降低贴图精度，" + "`n" + "8 万区块大约需要几十秒。") =
        ("This dimension has {total} chunks. Textures are downscaled automatically when there are many chunks;" + "`n" + "80,000 chunks take about a minute.")
    ("将删除 {dim} 区块 ({chunk_x}, {chunk_z}) 内的 {count} 个实体。" + "`n" + "该区块的方块与地形不受影响。`n`n操作前会自动备份。") =
        ("Will delete {count} entities inside chunk ({chunk_x}, {chunk_z}) of {dim}." + "`n" + "The chunk's blocks and terrain are not affected.`n`nThe save is backed up automatically before the operation.")
}
foreach ($k in $manual.Keys) {
    if (-not $en.Contains($k)) { $en[$k] = $manual[$k]; $added++ }
}

# 中文表：键 → 自身
$zh = [ordered]@{}
foreach ($k in $en.Keys) { $zh[$k] = $k }

$jsonOpts = @{ Depth = 5 }
[System.IO.File]::WriteAllText((Join-Path $root 'lang/en-US.json'), ($en | ConvertTo-Json @jsonOpts), [System.Text.UTF8Encoding]::new($false))
[System.IO.File]::WriteAllText((Join-Path $root 'lang/zh-CN.json'), ($zh | ConvertTo-Json @jsonOpts), [System.Text.UTF8Encoding]::new($false))

Write-Host ("合并完成：新增 {0} 条，英文总计 {1} 条，中文总计 {2} 条" -f $added, $en.Count, $zh.Count)
