#!/usr/bin/env bash
# 離線測試一次跑完：不呼叫模型、不用登入、不碰你的設定（家目錄換成用完即刪的暫存目錄）。
# macOS、Linux、Windows（Git Bash）都用這支；CI 跑的也是它。
#
#   bash tests/run_offline.sh
#
# 用 PYTHON=<路徑> 指定直譯器；預設找 python3，再找 python。
set -uo pipefail

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) WINDOWS=1 ;; *) WINDOWS=0 ;; esac

# 清掉繼承來的設定：GIT_DIR 之類會讓測試裡的 git 寫到真的 repo，其餘會改變被測腳本的行為
for v in $(compgen -e | grep -E '^(GIT_|CODEX_|AGY_|XDG_CONFIG_HOME$)'); do unset "$v"; done

# 要真的跑得起來（Windows 的 python3 可能只是 Store 的空殼）、版本夠新、不是虛擬環境（安裝器不收）
PY=""
for c in "${PYTHON:-}" python3 python; do
    [ -n "$c" ] || continue
    if p="$("$c" -c 'import sys
if sys.version_info < (3, 9) or sys.prefix != sys.base_prefix: sys.exit(1)
print(sys.executable)' 2>/dev/null | tr -d '\r')" && [ -n "$p" ]; then PY="$p"; break; fi
done
[ -n "$PY" ] || { echo "ERROR: 找不到 python 3.9 以上（虛擬環境不算）；可以用 PYTHON=<路徑> 指定" >&2; exit 2; }

B="$(mktemp -d "${TMPDIR:-/tmp}/agy_offline.XXXXXX")" && B="$(cd "$B" && pwd -P)" && [ -n "$B" ] || exit 2
trap 'chmod -R u+rwx "$B" 2>/dev/null; rm -rf "$B" || echo "沒清乾淨：$B" >&2' EXIT
mkdir -p "$B/home" "$B/tmp" "$B/skill" || exit 2
# 只複製程式與測試：測試會在 skill 目錄裡寫紀錄，不能寫進真的那份
cp -R "$SKILL_DIR/scripts" "$SKILL_DIR/tests" "$B/skill/" || exit 2
export HOME="$B/home" TMPDIR="$B/tmp" PYTHONUTF8=1
if [ "$WINDOWS" = 1 ]; then
    USERPROFILE="$(cygpath -w "$HOME")" && TEMP="$(cygpath -w "$TMPDIR")" && [ -n "$USERPROFILE" ] && [ -n "$TEMP" ] || exit 2
    TMP="$TEMP"; export USERPROFILE TEMP TMP
fi

FAILED=""
run() {   # $1=名稱 $2=預期的 exit code；其餘是指令
    local name="$1" want="$2" rc start=$SECONDS; shift 2
    echo "===== ${name}"
    "$@" < /dev/null; rc=$?
    echo "===== ${name}：exit ${rc}（預期 ${want}），$((SECONDS - start)) 秒"
    [ "$rc" = "$want" ] || FAILED="${FAILED} ${name}"
}

S="$B/skill/scripts"; T="$B/skill/tests"
run install-gate      0 "$PY" "$S/install_readonly_gate.py"
run probe-gate        0 "$PY" "$S/gate_probe.py"
run test-install-gate 0 "$PY" "$T/test_install_gate.py"
run resolve-model     0 "$PY" "$T/test_resolve_model.py"
if [ "$WINDOWS" = 1 ]; then
    # 那支測試本來要用真的 agy；這裡把假的放在 PATH 最前面。假的不會呼叫工具，
    # 所以 readonly-gate-e2e 會略過，閘門由 probe-gate 與 readonly-gate-unit 驗
    # PATH 最後再放一個壞的：wrapper 必須只用第一個
    mkdir "$B/bin" "$B/bin2" && cp "$T/fake_agy.py" "$B/bin/" || exit 2
    printf '@"%s" "%%~dp0fake_agy.py" %%*\r\n' "$PY" > "$B/bin/agy.cmd" || exit 2
    printf '@exit /b 9\r\n' > "$B/bin2/agy.cmd" || exit 2
    export PATH="$B/bin:$PATH:$B/bin2" AGY_TEST_FAKE=1
    # 先確認排第一的真的是假的，免得誤用你裝的 agy 去呼叫模型
    first="$(pwsh -NoProfile -NonInteractive -Command '@(Get-Command agy -CommandType Application)[0].Source' | tr -d '\r')"
    [ "$first" = "$(cygpath -w "$B/bin/agy.cmd")" ] || { echo "ERROR: 假的 agy 沒排在第一個：$first" >&2; exit 2; }
    run review-ps1 0 pwsh -NoProfile -NonInteractive -File "$(cygpath -w "$T/test_agy_review.ps1")"
else
    run review-posix  0 bash "$T/test_agy_review_posix.sh"
fi

[ -z "$FAILED" ] || { echo "失敗：${FAILED}"; exit 1; }
echo "離線測試全部通過"
