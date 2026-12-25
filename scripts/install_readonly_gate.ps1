# 安裝 agy-cowork 唯讀閘門到 agy 的全域 hook 設定。
#
# agy 只從全域位置（~/.gemini/config/ 與 ~/.gemini/antigravity-cli/）載入 hooks.json；
# 放在工作目錄 .agents/hooks.json 不會被發現（實測 log：loaded 0 named hooks from 0 files）。
# 因此閘門必須裝在全域，並由環境變數把作用範圍限縮回 wrapper session。
#
# 這個腳本是冪等的：重複執行只會覆寫自己那一個 named hook，保留其他既有 hook。
# 執行前會備份既有 hooks.json。

[CmdletBinding()]
param([switch]$Uninstall)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$hookName = 'agy-cowork-readonly-gate'
$configDir = Join-Path $HOME '.gemini\config'
$hooksPath = Join-Path $configDir 'hooks.json'
$gateSource = Join-Path $PSScriptRoot 'agy_readonly_gate.ps1'
$gateTarget = Join-Path $configDir 'agy_readonly_gate.ps1'

if (-not (Test-Path -LiteralPath $configDir)) {
    New-Item -ItemType Directory -Path $configDir -Force | Out-Null
}

$existing = [ordered]@{}
if (Test-Path -LiteralPath $hooksPath) {
    Copy-Item -LiteralPath $hooksPath -Destination "$hooksPath.bak.$(Get-Date -Format yyyyMMdd_HHmmss)" -Force
    try {
        $parsed = Get-Content -LiteralPath $hooksPath -Raw | ConvertFrom-Json
        foreach ($p in $parsed.PSObject.Properties) { $existing[$p.Name] = $p.Value }
    }
    catch {
        throw "existing hooks.json is not valid JSON; refusing to overwrite: $hooksPath"
    }
}

if ($Uninstall) {
    if ($existing.Contains($hookName)) { $existing.Remove($hookName) }
    if (Test-Path -LiteralPath $gateTarget) { Remove-Item -LiteralPath $gateTarget -Force }
    Write-Output "uninstalled: $hookName"
}
else {
    Copy-Item -LiteralPath $gateSource -Destination $gateTarget -Force
    # 指令不加引號：hook 透過 cmd /c 執行，內嵌引號會被原樣傳給 pwsh 而找不到腳本（實測）。
    # 因此 config 目錄路徑不得含空格；含空格時這裡直接失敗，不要靜默產生壞設定。
    if ($gateTarget -match '\s') {
        throw "gate path contains whitespace, which the cmd /c hook invocation cannot handle: $gateTarget"
    }
    $existing[$hookName] = [ordered]@{
        PreToolUse = @(
            [ordered]@{
                matcher = '*'
                hooks   = @(
                    [ordered]@{
                        type    = 'command'
                        command = "pwsh -NoProfile -NonInteractive -File $gateTarget"
                        timeout = 15
                    }
                )
            }
        )
    }
    Write-Output "installed: $hookName -> $gateTarget"
}

$existing | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $hooksPath -Encoding UTF8
Write-Output "hooks.json: $hooksPath"
