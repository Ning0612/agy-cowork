# agy-cowork 唯讀閘門（PreToolUse hook）
#
# 安裝位置：由 install_readonly_gate.ps1 複製到 ~/.gemini/config/ 並註冊進 hooks.json。
# 作用：在工具「執行之前」硬性阻擋，取代 wrapper 原本的事後偵測。
#
# 為什麼需要：2026-09-03 實測確認 --sandbox 與 toolPermission 都擋不住讀取類工具，
# view_file 可用絕對路徑讀取 WorkspaceRoot 之外的檔案並把內容放進回應；
# wrapper 的 tool-event 偵測是事後的，偵測到時內容已經外洩。
#
# 為什麼用環境變數判斷而不是 workspacePaths：實測 PreToolUse payload 的
# workspacePaths 是空陣列（[]），無法用來識別呼叫來源。
#
# 影響範圍：只有帶 AGY_COWORK_READONLY=1 的 session 會被擋；使用者互動使用 agy
# 不受影響（已用正負對照實測驗證）。

$ErrorActionPreference = 'SilentlyContinue'

# 必須把 stdin 讀完再回應，否則上游可能因 pipe 未排空而阻塞。
$null = [Console]::In.ReadToEnd()

if ($env:AGY_COWORK_READONLY -eq '1') {
    Write-Output '{"decision":"deny","reason":"agy-cowork read-only reviewer: tool use is blocked by policy"}'
}
else {
    Write-Output '{"decision":"allow"}'
}
