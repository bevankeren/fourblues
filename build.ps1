param(
    [switch]$VerifyOnly
)

$ErrorActionPreference = "Stop"
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$repoRoot  = Split-Path -Parent $MyInvocation.MyCommand.Path
$srcDir    = Join-Path $repoRoot "src"
$outFile   = Join-Path $repoRoot "main.lua"
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

if (-not (Test-Path $srcDir)) {
    throw "Source directory not found: $srcDir"
}

if (-not ("FourBluesLuaVerifier" -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.Collections.Generic;

public static class FourBluesLuaVerifier {
    private static readonly HashSet<string> ExprPrev = new HashSet<string> {
        "=", "(", ",", "{", "[", "and", "or", "not",
        "+", "-", "*", "/", "%", "..", "==", "~=", "<", ">", "<=", ">="
    };

    public static int[] Verify(string src, out string err) {
        err = null;
        int n = src.Length, i = 0;
        int openEnd = 0, closeEnd = 0, openRepeat = 0, closeUntil = 0;
        string prevTok = "";
        bool sawNewline = true;

        while (i < n) {
            char c = src[i];
            if (c == '\n') { sawNewline = true; i++; continue; }
            if (char.IsWhiteSpace(c)) { i++; continue; }

            // Comment
            if (c == '-' && i + 1 < n && src[i + 1] == '-') {
                if (i + 2 < n && src[i + 2] == '[') {
                    int eq = 0, k = i + 3;
                    while (k < n && src[k] == '=') { eq++; k++; }
                    if (k < n && src[k] == '[') {
                        string close = "]" + new string('=', eq) + "]";
                        int endIdx = src.IndexOf(close, k + 1, StringComparison.Ordinal);
                        if (endIdx < 0) { err = "Unclosed block comment at offset " + i; return null; }
                        i = endIdx + close.Length;
                        continue;
                    }
                }
                while (i < n && src[i] != '\n') i++;
                continue;
            }

            // Long string
            if (c == '[') {
                int eq = 0, k = i + 1;
                while (k < n && src[k] == '=') { eq++; k++; }
                if (k < n && src[k] == '[' && (eq > 0 || (i + 1 < n && src[i + 1] == '['))) {
                    string close = "]" + new string('=', eq) + "]";
                    int endIdx = src.IndexOf(close, k + 1, StringComparison.Ordinal);
                    if (endIdx < 0) { err = "Unclosed long string at offset " + i; return null; }
                    i = endIdx + close.Length;
                    prevTok = "\"\""; sawNewline = false;
                    continue;
                }
            }

            // Quoted string
            if (c == '"' || c == '\'') {
                char q = c; i++;
                while (i < n) {
                    if (src[i] == '\\') { i += 2; continue; }
                    if (src[i] == q) { i++; break; }
                    if (src[i] == '\n') { err = "Unclosed string literal near offset " + i; return null; }
                    i++;
                }
                prevTok = "\"\""; sawNewline = false;
                continue;
            }

            // Identifier / keyword
            if (char.IsLetter(c) || c == '_') {
                int s = i; i++;
                while (i < n && (char.IsLetterOrDigit(src[i]) || src[i] == '_')) i++;
                string tok = src.Substring(s, i - s);
                if (prevTok != "." && prevTok != ":") {
                    if (tok == "function" || tok == "do") openEnd++;
                    else if (tok == "if") {
                        bool isExpr = ExprPrev.Contains(prevTok) || (prevTok == "return" && !sawNewline);
                        if (!isExpr) openEnd++;
                    }
                    else if (tok == "end") closeEnd++;
                    else if (tok == "repeat") openRepeat++;
                    else if (tok == "until") closeUntil++;
                }
                prevTok = tok; sawNewline = false;
                continue;
            }

            // Numbers
            if (char.IsDigit(c)) {
                while (i < n && (char.IsLetterOrDigit(src[i]) || src[i] == '.' || src[i] == '_')) i++;
                prevTok = "0"; sawNewline = false;
                continue;
            }

            // Multi-char operators
            if (i + 1 < n) {
                string two = src.Substring(i, 2);
                if (two == "==" || two == "~=" || two == "<=" || two == ">=" || two == ".." || two == "::" || two == "->") {
                    prevTok = two; sawNewline = false; i += 2; continue;
                }
            }

            prevTok = c.ToString();
            sawNewline = false;
            i++;
        }

        if (openEnd != closeEnd) {
            err = string.Format("Lua block mismatch: Openers(function/do/if)={0} vs Closers(end)={1}", openEnd, closeEnd);
            return null;
        }
        if (openRepeat != closeUntil) {
            err = string.Format("Lua repeat/until mismatch: repeat={0} vs until={1}", openRepeat, closeUntil);
            return null;
        }
        return new int[] { openEnd, openRepeat };
    }
}
"@
}

$modules = Get-ChildItem -Path $srcDir -Filter "*.lua" | Sort-Object Name
if ($modules.Count -eq 0) {
    throw "No .lua modules found inside $srcDir"
}

$chunks = New-Object System.Collections.Generic.List[string]
foreach ($m in $modules) {
    $raw = [System.IO.File]::ReadAllText($m.FullName, [System.Text.Encoding]::UTF8)
    $norm = (($raw -replace "`r`n", "`n") -replace "`r", "`n").TrimEnd("`n")
    $lineCnt = ($norm -split "`n").Count
    $chunks.Add($norm)
    Write-Host ("  [+] {0,-28} ({1,5} lines)" -f $m.Name, $lineCnt)
}

$bundled = ($chunks -join "`n`n") + "`n"

if ($bundled -match "(?m)^(?:<{7}|={7}|>{7})(?:\s|$)") {
    throw "Merge conflict marker detected in bundled output!"
}

$verifyErr = $null
$counts = [FourBluesLuaVerifier]::Verify($bundled, [ref]$verifyErr)
if ($null -eq $counts) {
    throw $verifyErr
}

if (-not $VerifyOnly) {
    [System.IO.File]::WriteAllText($outFile, $bundled, $utf8NoBom)
}

$sw.Stop()
$finalLines = ($bundled -split "`n").Count
$bytes = [System.Text.Encoding]::UTF8.GetByteCount($bundled)
$uiText = [System.IO.File]::ReadAllText((Join-Path $srcDir "10_ui_builder.lua"), [System.Text.Encoding]::UTF8)
$tabCnt = ([regex]::Matches($uiText, "\bcat\w+:AddTab\(")).Count
$tglCnt = ([regex]::Matches($uiText, ":AddToggle\(")).Count
$ddMultiCnt = ([regex]::Matches($uiText, "\bbindMulti\(")).Count
$depCnt = ([regex]::Matches($uiText, ":AddDependencyBox\(")).Count

Write-Host ""
Write-Host ("BUILD OK -> main.lua ({0} modules | {1} lines | {2:N1} KB | {3} ms)" -f $modules.Count, $finalLines, ($bytes / 1024.0), $sw.ElapsedMilliseconds) -ForegroundColor Green
Write-Host ("  Block balance : {0} end-blocks, {1} repeat-blocks (delta = 0)" -f $counts[0], $counts[1])
Write-Host ("  UI footprint  : {0} sidebar tabs | {1} toggles | {2} multi-dropdowns | {3} depboxes" -f $tabCnt, $tglCnt, $ddMultiCnt, $depCnt)
