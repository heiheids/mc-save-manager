# v3：把宏里的中文格式串换成 tr! / i18n::tf。
#
# 为什么不再解析参数：Rust 的格式串必须是字面量，但参数可以原样保留。
# 所以对“位置式占位符”的调用，只把宏名换掉：
#     format!("已删除 {} 个块", n)   →   tr!("已删除 {} 个块", n)
# 对“命名占位符”且没有额外参数的调用，换成 tf：
#     format!("已打开「{name}」")     →   i18n::tf("已打开「{name}」", &[("name", name.to_string())])
# println!/eprintln!/panic! 用 println!("{}", ...) 包一层保留换行。
#
# 命名与位置混用的调用直接跳过，留给人工处理（脚本会列出来）。
#
# 用法：pwsh -File tools/migrate-format2.ps1 -Path crates/app/src/panels.rs

[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(Mandatory = $true)][string]$Path
)

$ErrorActionPreference = 'Stop'
$full = (Resolve-Path -LiteralPath $Path).Path
$text = Get-Content -LiteralPath $full -Raw

$cut = $text.Length
$testIdx = $text.IndexOf('#[cfg(test)]')
if ($testIdx -ge 0) { $cut = $testIdx }

# 找宏调用的右括号：跳过字符串与嵌套括号
function Find-CloseParen([string]$s, [int]$open) {
    $depth = 0; $inStr = $false; $esc = $false
    for ($k = $open; $k -lt $s.Length; $k++) {
        $c = $s[$k]
        if ($inStr) {
            if ($esc) { $esc = $false }
            elseif ($c -eq '\') { $esc = $true }
            elseif ($c -eq '"') { $inStr = $false }
            continue
        }
        if ($c -eq '"') { $inStr = $true; continue }
        if ($c -eq '(') { $depth++ }
        elseif ($c -eq ')') { $depth--; if ($depth -eq 0) { return $k } }
    }
    -1
}

# 模板里的占位符种类
function Get-PlaceholderKinds([string]$tpl) {
    $named = 0; $pos = 0
    $p = 0
    while ($p -lt $tpl.Length) {
        if ($tpl[$p] -eq '{') {
            if ($p + 1 -lt $tpl.Length -and $tpl[$p + 1] -eq '{') { $p += 2; continue }
            $end = $tpl.IndexOf('}', $p)
            if ($end -lt 0) { break }
            $inner = $tpl.Substring($p + 1, $end - $p - 1)
            if ($inner -match '^[A-Za-z_][A-Za-z0-9_]*$') { $named++ } else { $pos++ }
            $p = $end + 1
            continue
        }
        $p++
    }
    [pscustomobject]@{ Named = $named; Pos = $pos }
}

$macroRe = [regex]'(?<![A-Za-z0-9_])(format|println|eprintln|panic)!\s*\('
$calls = $macroRe.Matches($text)
$changed = 0
$skipped = @()
$needTr = $false

for ($ci = $calls.Count - 1; $ci -ge 0; $ci--) {
    $call = $calls[$ci]
    if ($call.Index -ge $cut) { continue }
    $macro = $call.Groups[1].Value
    $open = $call.Index + $call.Length - 1
    $closeIdx = Find-CloseParen $text $open
    if ($closeIdx -lt 0) { continue }

    $after = $open + 1
    while ($after -lt $text.Length -and [char]::IsWhiteSpace($text[$after])) { $after++ }
    if ($after -ge $text.Length -or $text[$after] -ne '"') { continue }

    # 字面量范围
    $j = $after + 1; $esc = $false
    while ($j -lt $text.Length) {
        $ch = $text[$j]
        if ($esc) { $esc = $false; $j++; continue }
        if ($ch -eq '\') { $esc = $true; $j++; continue }
        if ($ch -eq '"') { break }
        $j++
    }
    if ($j -ge $text.Length) { continue }
    $lit = $text.Substring($after, $j - $after + 1)
    if ($lit -notmatch '[\u4e00-\u9fff]') { continue }
    $beforeLit = $text.Substring([Math]::Max(0, $after - 12), [Math]::Min(12, $after))
    if ($beforeLit -match 'i18n::(t|tf|tr_args)\(\s*$') { continue }

    $tpl = $lit.Substring(1, $lit.Length - 2)
    $kinds = Get-PlaceholderKinds $tpl
    $trailing = $text.Substring($j + 1, $closeIdx - $j - 1).Trim()

    if ($kinds.Named -gt 0 -and $kinds.Pos -gt 0) {
        $skipped += "命名+位置混合: $lit"
        continue
    }

    if ($kinds.Named -gt 0) {
        if ($trailing.Length -gt 0 -and $trailing -ne ',') {
            $skipped += "命名+额外参数: $lit"
            continue
        }
        $names = [regex]::Matches($tpl, '\{(?<n>[A-Za-z_][A-Za-z0-9_]*)\}') | ForEach-Object { $_.Groups['n'].Value } | Select-Object -Unique
        $pairs = ($names | ForEach-Object { "(`"$_`", $_.to_string())" }) -join ', '
        $expr = "i18n::tf($lit, &[$pairs])"
    } else {
        $expr = "tr!($lit" + $trailing + ")"
        $needTr = $true
    }

    switch ($macro) {
        'format' { $replacement = $expr }
        'println' { $replacement = 'println!("{}", ' + $expr + ')'; $needTr = $true }
        'eprintln' { $replacement = 'eprintln!("{}", ' + $expr + ')'; $needTr = $true }
        'panic' { $replacement = 'panic!("{}", ' + $expr + ')'; $needTr = $true }
    }

    if ($PSCmdlet.ShouldProcess($Path, "wrap $macro")) {
        $text = $text.Remove($call.Index, $closeIdx - $call.Index + 1).Insert($call.Index, $replacement)
        $changed++
    }
}

# 需要 tr! 时确保导入（二进制 crate 根模块已在作用域内）
if ($changed -gt 0 -and $needTr) {
    $isRoot = $text -match '(?m)^mod (i18n|panels|jobs|map_view|cache|export|html_export|theme|lang);'
    if (-not $isRoot -and -not ($text -match 'use crate::tr;')) {
        $useIdx = $text.IndexOf("use ")
        if ($useIdx -ge 0) { $text = $text.Insert($useIdx, "use crate::tr;`n") }
    }
}

if ($PSCmdlet.ShouldProcess($Path, 'write')) {
    [System.IO.File]::WriteAllText($full, $text, [System.Text.UTF8Encoding]::new($false))
}
Write-Host ("{0}: 改写 {1} 处" -f (Split-Path -Leaf $full), $changed)
$skipped | Select-Object -Unique | ForEach-Object { Write-Host "  跳过：$_" }
