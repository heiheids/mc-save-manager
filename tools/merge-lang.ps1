# 合并翻译分片，生成 lang/en-US.json 与 lang/zh-CN.json。
#
# 关键点：源码里的键是 Rust 字面量的**源码形式**（含 `\n`、`\"` 等转义），
# 而运行时传给 i18n::t() 的是**已转义后的真实字符**。所以写 JSON 前必须先把
# 源码形式的转义还原成真实字符，否则运行期查表会永远落空。
#
# 用法：pwsh -File tools/merge-lang.ps1

[CmdletBinding()]
param(
    [string]$KeyFile = 'i18n_keys.txt',
    [string]$OutEn = 'lang/en-US.json',
    [string]$OutZh = 'lang/zh-CN.json'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $root

function ConvertFrom-SourceLiteral([string]$s) {
    # 按 Rust 字符串字面量规则还原转义（只处理语言文件里会出现的几种）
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

$rawKeys = Get-Content -LiteralPath $KeyFile -Raw -Encoding utf8
# 显式按行拆分，避免依赖 Get-Content 的换行处理
$keys = @($rawKeys -split "`r?`n" | Where-Object { $_.Length -gt 0 })
Write-Host ("读取键 {0} 个" -f $keys.Count)
$en = [ordered]@{}
foreach ($part in Get-ChildItem -Filter 'i18n_part*.en.json' | Sort-Object Name) {
    $obj = Get-Content -LiteralPath $part.FullName -Raw -Encoding utf8 | ConvertFrom-Json
    foreach ($p in $obj.PSObject.Properties) {
        $en[(ConvertFrom-SourceLiteral $p.Name)] = ConvertFrom-SourceLiteral $p.Value
    }
}

# 人工修正：折跃门是末地折跃门（end gateway），不是下界传送门
if ($en.Contains('折跃门')) { $en['折跃门'] = 'End gateway' }
foreach ($k in @($en.Keys)) {
    if ($en[$k] -match '^nether portals?$' -and $k -match '折跃门') { $en[$k] = 'End gateway' }
}

$missing = @()
$zh = [ordered]@{}
foreach ($k in $keys) {
    $real = ConvertFrom-SourceLiteral $k
    $zh[$real] = $real
    if (-not $en.Contains($real)) { $missing += $k }
}

$enOut = [ordered]@{}
foreach ($k in $zh.Keys) {
    if ($en.Contains($k)) { $enOut[$k] = $en[$k] } else { $enOut[$k] = $k }
}

$jsonOpts = @{ Depth = 5 }
[System.IO.File]::WriteAllText((Join-Path $root $OutEn), ($enOut | ConvertTo-Json @jsonOpts), [System.Text.UTF8Encoding]::new($false))
[System.IO.File]::WriteAllText((Join-Path $root $OutZh), ($zh | ConvertTo-Json @jsonOpts), [System.Text.UTF8Encoding]::new($false))

$enCount = ([regex]::Matches((Get-Content -LiteralPath $OutEn -Raw), '(?m)^\s{2}"')).Count
Write-Host ("合并完成：键 {0} 个，补英文 {1} 个，缺英文 {2} 个" -f $zh.Count, ($enOut.Count - $missing.Count), $missing.Count)
if ($missing.Count -gt 0) { $missing | ForEach-Object { Write-Host "  缺英文：$_" } }

