# 把界面里的中文字符串字面量迁移为 i18n::t("原文") 形式。
#
# 这是迁移工具，不是运行时依赖。规则：
# - 只处理字符串字面量（含中文），不碰注释
# - 跳过测试模块（`#[cfg(test)]` 之后完全不处理）
# - 跳过 format! / println! / write! 等宏的格式串（需要人工改写为 tr! 或 tf）
# - 跳过后面紧跟 `=>` 的字面量（match 模式不可用函数调用）
#
# 用法：pwsh -File tools/migrate-strings.ps1 -Path crates/app/src/panels.rs [-WhatIf]

[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(Mandatory = $true)][string]$Path
)

$ErrorActionPreference = 'Stop'
$full = (Resolve-Path -LiteralPath $Path).Path
$text = Get-Content -LiteralPath $full -Raw
if ($null -eq $text) { throw "读不到文件：$Path" }

# 测试模块之后不处理
$cut = $text.Length
$testIdx = $text.IndexOf('#[cfg(test)]')
if ($testIdx -ge 0) { $cut = $testIdx }

$macroRe = '(format|println|eprintln|write|writeln|panic|debug_assert|assert|assert_eq|assert_ne|print)!\s*\(\s*$'
# 注意：不能用 $matches 作变量名，它是 PowerShell 的自动变量（-match 会覆盖它）
$lits = [regex]::Matches($text, '"[^"\r\n]*[\u4e00-\u9fff][^"\r\n]*"')
$changed = 0

# 从后往前替换，避免索引错位
for ($i = $lits.Count - 1; $i -ge 0; $i--) {
    $m = $lits[$i]
    if ($m.Index -ge $cut) { continue }

    $before = $text.Substring([Math]::Max(0, $m.Index - 60), [Math]::Min(60, $m.Index))
    if ($before -match $macroRe) { continue }

    $afterIdx = $m.Index + $m.Length
    $tailLen = [Math]::Min(20, $text.Length - $afterIdx)
    $after = $text.Substring($afterIdx, $tailLen)
    if ($after -match '^\s*=>') { continue }

    $replacement = 'i18n::t(' + $m.Value + ')'
    $text = $text.Remove($m.Index, $m.Length).Insert($m.Index, $replacement)
    $changed++
}

# 确保有 use crate::i18n;（或 use super::i18n;）
$hasImport = $text -match 'use\s+(crate|super)::i18n;'
if ($changed -gt 0 -and -not $hasImport -and -not ($text -match '^mod i18n;')) {
    # 插到第一条 use 之前
    $useIdx = $text.IndexOf("use ")
    if ($useIdx -ge 0) {
        $text = $text.Insert($useIdx, "use crate::i18n;`n")
    }
}

if ($PSCmdlet.ShouldProcess($Path, "迁移 $changed 处")) {
    [System.IO.File]::WriteAllText($full, $text, [System.Text.UTF8Encoding]::new($false))
}
Write-Host ("{0}: 迁移 {1} 处" -f (Split-Path -Leaf $full), $changed)

