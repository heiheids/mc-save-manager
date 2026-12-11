# 把 format!/println!/eprintln!/panic! 里的中文格式串改写成可翻译的形式。
#
# Rust 的格式串必须是字面量，所以不能写 format!(i18n::t("..."))。
# 这里做两件事：
#   format!("已删除 {} 个实体（{dim}）", a, b)
#     → i18n::tr_args("已删除 {} 个实体（{dim}）", &[&a, &b])
#   format!("已打开「{name}」({dim_count} 个维度)")
#     → i18n::tf("已打开「{name}」({dim_count} 个维度)",
#                &[("name", name.to_string()), ("dim_count", dim_count.to_string())])
#
# println! / eprintln! / panic! 改写成 println!("{}", <同上>) 形式。
#
# 用法：pwsh -File tools/migrate-format.ps1 -Path crates/app/src/panels.rs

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

function Split-TopLevel([string]$s) {
    $parts = @()
    $depth = 0
    $inStr = $false
    $esc = $false
    $cur = [System.Text.StringBuilder]::new()
    for ($i = 0; $i -lt $s.Length; $i++) {
        $c = $s[$i]
        if ($inStr) {
            [void]$cur.Append($c)
            if ($esc) { $esc = $false }
            elseif ($c -eq '\') { $esc = $true }
            elseif ($c -eq '"') { $inStr = $false }
            continue
        }
        switch ($c) {
            '"' { $inStr = $true; [void]$cur.Append($c); continue }
            '(' { $depth++; [void]$cur.Append($c); continue }
            '[' { $depth++; [void]$cur.Append($c); continue }
            '{' { $depth++; [void]$cur.Append($c); continue }
            ')' { $depth--; [void]$cur.Append($c); continue }
            ']' { $depth--; [void]$cur.Append($c); continue }
            '}' { $depth--; [void]$cur.Append($c); continue }
            ',' {
                if ($depth -eq 0) { $parts += $cur.ToString(); $cur.Clear() | Out-Null; continue }
                [void]$cur.Append($c); continue
            }
            default { [void]$cur.Append($c) }
        }
    }
    if ($cur.Length -gt 0) { $parts += $cur.ToString() }
    $parts
}

$macroRe = [regex]'(?<![A-Za-z0-9_])(format|println|eprintln|panic)!\s*\('
$calls = $macroRe.Matches($text)
$changed = 0
$skipped = @()

for ($ci = $calls.Count - 1; $ci -ge 0; $ci--) {
    $call = $calls[$ci]
    if ($call.Index -ge $cut) { continue }
    $macro = $call.Groups[1].Value
    $open = $call.Index + $call.Length - 1

    # 找匹配的右括号
    $depth = 0; $inStr = $false; $esc = $false; $closeIdx = -1
    for ($k = $open; $k -lt $text.Length; $k++) {
        $c = $text[$k]
        if ($inStr) {
            if ($esc) { $esc = $false }
            elseif ($c -eq '\') { $esc = $true }
            elseif ($c -eq '"') { $inStr = $false }
            continue
        }
        if ($c -eq '"') { $inStr = $true; continue }
        if ($c -eq '(') { $depth++ }
        elseif ($c -eq ')') { $depth--; if ($depth -eq 0) { $closeIdx = $k; break } }
    }
    if ($closeIdx -lt 0) { continue }

    $argsText = $text.Substring($open + 1, $closeIdx - $open - 1)
    $args = @(Split-TopLevel $argsText)
    if ($args.Count -eq 0) { continue }
    $first = $args[0].Trim()
    if (-not ($first.StartsWith('"') -and $first.EndsWith('"'))) { continue }
    if ($first -notmatch '[\u4e00-\u9fff]') { continue }
    if ($first -match '^\(\s*i18n::t') { continue }

    $lit = $first                    # 含引号的字面量原文
    $template = $lit.Substring(1, $lit.Length - 2)
    $rest = @()
    if ($args.Count -gt 1) { $rest = $args[1..($args.Count - 1)] | ForEach-Object { $_.Trim() } }

    # 按出现顺序解析占位符：命名式 {name} 或位置式 {} / {:?} / {:.2}
    $placeholders = @()
    $p = 0
    while ($p -lt $template.Length) {
        $c = $template[$p]
        if ($c -eq '{') {
            if ($p + 1 -lt $template.Length -and $template[$p + 1] -eq '{') { $p += 2; continue }
            $end = $template.IndexOf('}', $p)
            if ($end -lt 0) { break }
            $inner = $template.Substring($p + 1, $end - $p - 1)
            if ($inner -match '^[A-Za-z_][A-Za-z0-9_]*$') {
                $placeholders += [pscustomobject]@{ Kind = 'named'; Name = $inner; Spec = '' }
            } else {
                $spec = ''
                if ($inner.StartsWith(':')) { $spec = $inner }
                $placeholders += [pscustomobject]@{ Kind = 'pos'; Name = ''; Spec = $spec }
            }
            $p = $end + 1
            continue
        }
        $p++
    }

    $named = @($placeholders | Where-Object { $_.Kind -eq 'named' })
    $pos = @($placeholders | Where-Object { $_.Kind -eq 'pos' })

    if ($named.Count -gt 0 -and $pos.Count -gt 0) {
        $skipped += "命名与位置混合: $lit"
        continue
    }

    if ($named.Count -gt 0) {
        if ($rest.Count -gt 0) {
            $skipped += "命名+额外参数: $lit"
            continue
        }
        $pairs = ($named | ForEach-Object { "(`"$($_.Name)`", $($_.Name).to_string())" }) -join ', '
        $newExpr = "i18n::tf($lit, &[$pairs])"
    } else {
        if ($pos.Count -ne $rest.Count) {
            $skipped += "占位符 $($pos.Count) 个与参数 $($rest.Count) 个不匹配: $lit"
            continue
        }
        $argExprs = @()
        for ($ai = 0; $ai -lt $pos.Count; $ai++) {
            $spec = $pos[$ai].Spec
            if ($spec -ne '') {
                $argExprs += ('&format!("{' + $spec + '}", ' + $rest[$ai] + ')')
            } else {
                $argExprs += ('&(' + $rest[$ai] + ')')
            }
        }
        $argList = $argExprs -join ', '
        $newExpr = "i18n::tr_args($lit, &[$argList])"
    }

    switch ($macro) {
        'format' { $replacement = $newExpr }
        'println' { $replacement = 'println!("{}", ' + $newExpr + ')' }
        'eprintln' { $replacement = 'eprintln!("{}", ' + $newExpr + ')' }
        'panic' { $replacement = 'panic!("{}", ' + $newExpr + ')' }
    }

    if ($PSCmdlet.ShouldProcess($Path, "wrap $macro")) {
        $text = $text.Remove($call.Index, $closeIdx - $call.Index + 1).Insert($call.Index, $replacement)
        $changed++
    }
}

if ($PSCmdlet.ShouldProcess($Path, 'write')) {
    [System.IO.File]::WriteAllText($full, $text, [System.Text.UTF8Encoding]::new($false))
}
Write-Host ("{0}: 改写 {1} 处" -f (Split-Path -Leaf $full), $changed)
if ($skipped.Count -gt 0) {
    $skipped | Select-Object -Unique | ForEach-Object { Write-Host "  跳过：$_" }
}
