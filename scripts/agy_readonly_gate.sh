#!/usr/bin/env bash
# agy-cowork 唯讀閘門（PreToolUse hook）——bash 版，與 agy_readonly_gate.ps1 等價。
#
# 安裝位置：由 install_readonly_gate.py 複製到 ~/.gemini/config/ 並註冊進 hooks.json。
# 作用：在工具「執行之前」硬性阻擋，取代事後偵測。
#
# 為什麼需要：2026-09-03 於 Windows 實測確認 --sandbox 與 toolPermission 都擋不住
# 讀取類工具，view_file 可用絕對路徑讀出 WorkspaceRoot 之外的檔案；wrapper 的
# tool-event 偵測是事後的，偵測到時內容已經外洩。
#
# 為什麼用環境變數判斷而不是 workspacePaths：實測 PreToolUse payload 的
# workspacePaths 是空陣列，無法用來識別呼叫來源。
#
# 影響範圍：只有帶 AGY_COWORK_READONLY=1 的 session 會被擋；使用者互動使用 agy
# 不受影響。
#
# 注意（2026-09-04 雙平台實測）：macOS 的 agy 在 headless 模式下本來就會 auto-deny
# 讀檔工具，Windows 不會。但那是「headless 無法 prompt」的副作用，不是唯讀邊界——
# 加了 permissions.allow 或改用 --dangerously-skip-permissions 就破功，所以這道
# 閘門在 macOS 仍是必要的防禦深度，不是多餘。

# 必須把 stdin 讀完再回應，否則上游可能因 pipe 未排空而阻塞。
cat >/dev/null 2>&1 || true

if [ "${AGY_COWORK_READONLY:-}" = "1" ]; then
    printf '%s\n' '{"decision":"deny","reason":"agy-cowork read-only reviewer: tool use is blocked by policy"}'
else
    printf '%s\n' '{"decision":"allow"}'
fi
