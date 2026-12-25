#!/usr/bin/env bash
# agy-cowork 的**唯一入口**。驗過唯讀閘門後，Windows 走 agy_review.ps1，
# 其餘平台走 agy_review_posix.sh。兩個 backend 的介面差異見 posix 檔頭的落差表。
set -euo pipefail

if [[ $# -lt 2 ]]; then
  printf 'usage: %s <prompt> <workspace-root> <file> [file ...]\n' "$0" >&2
  exit 2
fi

# ---------- 整次呼叫的總時限 ----------
# 第一件事就是把自己放進時限裡重跑一次：之後不管卡在閘門檢查、讀附件還是 agy，呼叫端都看得到 [AGY_ERROR]。
# 1530 秒：早於呼叫端的外層 1560 秒，晚於正常路徑的最壞情況（閘門約 45 秒＋backend 1435 秒）。
# AGY_ENTRY_SUPERVISED 只影響這個時限，不影響閘門。只認這幾個固定路徑，不搜尋 PATH：
# 搜尋本身可能卡在網路掛載目錄，也可能找到 Windows 同名但用途不同的 timeout.exe。都沒有就照舊直接跑。
if [[ -z "${AGY_ENTRY_SUPERVISED:-}" ]]; then
  for timeout_bin in /usr/bin/timeout /opt/homebrew/bin/gtimeout /usr/local/bin/gtimeout; do
    [[ -x "$timeout_bin" ]] || continue
    rc=0
    AGY_ENTRY_SUPERVISED=1 "$timeout_bin" -k 5 1530 bash "${BASH_SOURCE[0]}" "$@" || rc=$?
    if [[ "$rc" -eq 124 || "$rc" -eq 137 ]]; then
      printf '[LOGICAL_SLOT_ID] %s\n[AGY_ERROR] class=timeout stage=entry message=whole call exceeded 1530s\n' \
        "${AGY_LOGICAL_SLOT_ID:-unassigned}"
      exit 1
    fi
    exit "$rc"
  done
fi

# ---------- 唯讀閘門 health probe（兩平台同一條規則）----------
# agy 的唯讀保證**不是**靠 --sandbox／toolPermission，也不是靠「不給 --add-dir」——
# 2026-09-03 實測：view_file 可用絕對路徑讀出 workspace 外的檔案，canary 原樣外洩
# （見 references/troubleshooting.md）。真正的邊界是 PreToolUse hook 在工具執行前回
# {"decision":"deny"}，裝在 agy 的全域設定 ~/.gemini/config/hooks.json。
#
# 判準刻意是「閘門在不在」而不是「平台是不是 Windows」：
#   - 用平台名當判準，等於宣稱 Windows 天生安全——但閘門是 fail-open 的
#     （hook 壞掉時 agy 照常執行工具且不報錯，見 maintenance/interface-notes.md），
#     沒裝或裝壞的 Windows 一樣不安全，卻會被平台判準放行。
#   - 用閘門判準，兩平台套用完全相同的標準：有閘門就放行，沒有就擋。
#     macOS 目前被擋是因為它還沒有閘門實作，不是因為它是 macOS；
#     哪天補上等價實作，同一條規則自動讓它通過，不必改這裡。
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
GEMINI_CONFIG_DIR="${GEMINI_CONFIG_DIR:-$HOME/.gemini/config}"
GEMINI_HOOKS="$GEMINI_CONFIG_DIR/hooks.json"
GATE_NAME='agy-cowork-readonly-gate'

# probe 委派給 gate_probe.py——兩個 wrapper（.sh 與 .ps1）共用同一份判斷，
# 避免兩套標準漂移。bash 沒有可靠的 JSON 解析，用 grep 找字串會被 metadata、
# 被註冊到別的事件、被巢狀 JSON 騙過去，那不是驗證只是看起來像驗證。
# probe 的完整檢查項與已知限制見該檔的 docstring。
# 直譯器**只用安裝時記下的絕對路徑，沒有 PATH fallback**：
# PATH 前置一個假的 `python3`（--version 與 gate_probe.py 都回 0）就能讓 probe
# 「通過」而其實一行都沒驗。留 fallback 等於把那條路重新打開——只是要多一個
# 「record 剛好缺失或失效」的前提（新 clone、Python 升級、寫入中斷都會滿足它）。
# 安全檢查沒有 fallback：拿不到可信直譯器就拒絕啟動，要求重跑安裝器。
# 另：**存在不等於能跑**——Windows 的 Microsoft Store app execution alias 會讓
# 路徑看似有效，執行時卻只印出「Python was not found...」並失敗，所以要實跑驗證。
probe_py=''
interp_file="$HOME/.claude/.python-interpreter"
if [[ -f "$interp_file" ]]; then
  cand=$(head -n1 "$interp_file" | tr -d '\r\n')
  # 必須是絕對路徑的可執行檔且真的跑得動——相對路徑一樣會經過 PATH 解析
  case "$cand" in
    /*|[A-Za-z]:[\\/]*)
      if [[ -x "$cand" ]] && "$cand" --version >/dev/null 2>&1; then
        probe_py="$cand"
      fi
      ;;
  esac
fi

gate_why="拿不到可信的 python 直譯器（${interp_file} 缺失或無效）。
      安全檢查刻意不從 PATH 找——那條路可被假 python 攔截。
      請用系統的 python3 跑下方的安裝指令，它會補上。"
gate_ok=0
if [[ -n "$probe_py" ]]; then
  if gate_msg=$("$probe_py" "$script_dir/gate_probe.py" 2>&1); then
    gate_ok=1
  else
    gate_why="$gate_msg"
  fi
fi

if [[ "$gate_ok" -ne 1 ]]; then
  cat >&2 <<GATE
ERROR: agy-cowork 拒絕啟動——唯讀閘門未就緒。

原因：${gate_why}

probe 檢查：hooks.json 確實在 PreToolUse 註冊 ${GATE_NAME}、執行它實際登記的 command、
          輸出必須是根層 {"decision":"deny"}（帶 timeout）。

為什麼硬擋：agy 的 --sandbox／toolPermission 擋不住讀取類工具（2026-09-03 實測，
            view_file 可用絕對路徑讀出 workspace 外的檔案、canary 原樣外洩）。
            唯一有效的邊界是 PreToolUse 事前阻擋；閘門不在就沒有邊界，
            而事後偵測（num_turns）在偵測到時內容已經外洩，不是可接受的替代品。

安裝（跨平台，會依平台挑 .ps1 或 .sh 閘門）：
          python3 ${script_dir}/install_readonly_gate.py

裝好之前請改用別的審查者。
GATE
  exit 3
fi

prompt=$1
workspace=$2
shift 2
# 保留原始檔案參數：下方為 .ps1 組的 powershell_args 是那支腳本專屬的介面，
# POSIX backend 用的是位置參數，兩者不能共用。
orig_files=("$@")

if command -v cygpath >/dev/null 2>&1; then
  workspace=$(cygpath -w -- "$workspace")
fi

powershell_args=(
  -NoProfile
  -NonInteractive
  -File "$script_dir/agy_review.ps1"
  -Prompt "$prompt"
  -WorkspaceRoot "$workspace"
  -LogicalSlotId "${AGY_LOGICAL_SLOT_ID:-unassigned}"
)

# 逾時、模型、檔位都只在呼叫端明確指定時才傳，沒指定就讓 resolve_model.py 套預設值。
# 「有預設值」與「呼叫端指定了」是兩件事：這裡若填預設值，後端就分不出來（見 maintenance/interface-notes.md）。
if [[ -n "${AGY_TIMEOUT_SECONDS:-}" ]]; then
  powershell_args+=( -TimeoutSeconds "$AGY_TIMEOUT_SECONDS" )
fi

if [[ -n "${AGY_EFFORT:-}" ]]; then
  powershell_args+=( -Effort "$AGY_EFFORT" )
fi

if [[ -n "${AGY_MODEL:-}" ]]; then
  powershell_args+=( -Model "$AGY_MODEL" )
fi

# 規模上限（2026-09-03 起預設不設限，改由呼叫端判斷）。
# 這三個環境變數讓 Git Bash 路徑也能恢復把關；未設定即沿用 .ps1 的預設 0＝不設限。
if [[ -n "${AGY_MAX_FILES:-}" ]]; then
  powershell_args+=( -MaxFiles "$AGY_MAX_FILES" )
fi
if [[ -n "${AGY_MAX_CONTEXT_LINES:-}" ]]; then
  powershell_args+=( -MaxContextLines "$AGY_MAX_CONTEXT_LINES" )
fi
if [[ -n "${AGY_MAX_CONTEXT_BYTES:-}" ]]; then
  powershell_args+=( -MaxContextBytes "$AGY_MAX_CONTEXT_BYTES" )
fi

if [[ $# -gt 0 ]]; then
  files=()
  for file in "$@"; do
    if command -v cygpath >/dev/null 2>&1; then
      win_file=$(cygpath -w -- "$file")
    else
      win_file=$file
    fi
    if [[ "$win_file" == *';'* ]]; then
      printf 'file paths containing semicolons are not supported\n' >&2
      exit 2
    fi
    files+=("$win_file")
  done
  files_csv=$(IFS=';'; printf '%s' "${files[*]}")
  powershell_args+=( -FilesCsv "$files_csv" )
fi

# ---------- backend 分派 ----------
# 閘門已由上方 probe 驗過，這裡只選實作。剩餘落差表在 agy_review_posix.sh 檔頭。
#
# **判準是 OS，不是「PATH 上有沒有 pwsh」**。pwsh 在 macOS/Linux 也裝得起來
# （brew install powershell），而 .ps1 的路徑處理與 root containment 是照 Windows
# 寫的：POSIX 路徑會被判成 workspace 外而 scope-denied。原本的寫法會讓同一台 mac
# **只因為裝了 pwsh 就從「能跑」變成「每次都被拒絕」**，而症狀完全不指向 pwsh。
# 主判準是 `$OS`：Git Bash／MSYS2／Cygwin 都從 Windows 繼承 `OS=Windows_NT`，
# 而 `uname -s` 的字串隨 MSYS2 子環境變（MINGW64_NT／MSYS_NT／UCRT64_NT／CLANG64_NT…），
# 靠列舉遲早漏一個——漏掉的後果是在 Windows 上誤走 POSIX backend，而 workspace
# 已被 cygpath 轉成 `C:\...`，POSIX 的 realpath 隨即拒絕，症狀完全不指向分派。
is_windows=0
if [[ "${OS:-}" == "Windows_NT" ]]; then
  is_windows=1
else
  case "$(uname -s 2>/dev/null || printf 'unknown')" in
    MINGW*|MSYS*|CYGWIN*|UCRT*|CLANG*) is_windows=1 ;;
  esac
fi

case "$is_windows" in
  1)
    if command -v pwsh.exe >/dev/null 2>&1; then
      exec pwsh.exe "${powershell_args[@]}"
    elif command -v pwsh >/dev/null 2>&1; then
      exec pwsh "${powershell_args[@]}"
    fi
    ;;
  *)
    posix_backend="$script_dir/agy_review_posix.sh"
    if [[ -f "$posix_backend" ]]; then
      # 原始參數重新傳給 backend——上面組的 powershell_args 是 .ps1 的介面，不通用。
      # backend 會**再驗一次閘門**，不傳「已驗過」的旗標：那種旗標是公開環境變數，
      # 呼叫端自己帶著它就能繞過整道邊界，省下的 <1s 不值這條路。
      exec bash "$posix_backend" "$prompt" "$workspace" "${orig_files[@]+"${orig_files[@]}"}"
    fi
    ;;
esac

cat >&2 <<'BACKEND'
ERROR: agy-cowork 在本平台沒有可用的 backend。

閘門 probe 已通過，但既找不到 pwsh，也找不到 agy_review_posix.sh。
請改用別的審查者，並回報這個狀態——這代表安裝不完整。
BACKEND
exit 4
