#!/usr/bin/env bash
# agy_review_posix.sh 的結果分類測試（macOS）。用假的 agy 模擬各種回傳，不打真的模型。
#
# 為什麼要有這支：agy 1.2.x 的 `--print-timeout` 到期時回 status=SUCCESS、
# duration_seconds=0、usage 全 0，只在 stderr 留一行 "print timeout ... returning partial output"。
# wrapper 若只看 JSON，會把「逾時時還在 thinking」記成 empty-output，
# 更糟的是把「逾時時已吐一半」的截斷回應當成 SUCCESS（2026-09-30 實測）。
#
# 腳本整包複製到暫存目錄再跑：SKILL_DIR 由腳本位置推導，這樣 reviews/ 與 slots.csv
# 寫進暫存目錄，不污染真實的實績紀錄。唯讀閘門 probe 照常跑真的（本機要已安裝閘門）。
#
# watchdog-sigkill 一案要真的等 watchdog（1+30 秒 SIGTERM 被忽略，再 5 秒 SIGKILL），約 40 秒。
#
# 執行：bash ~/.claude/skills/agy-cowork/tests/test_agy_review_posix.sh
set -u

command -v jq >/dev/null 2>&1 || { echo "FAIL 需要 jq（brew install jq）"; exit 1; }

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TMP=$(mktemp -d) || { echo "FAIL mktemp -d"; exit 1; }
[ -n "$TMP" ] && [ -d "$TMP" ] || { echo "FAIL mktemp -d returned '$TMP'"; exit 1; }
trap 'chmod -R u+w "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT
mkdir -p "$TMP/skill" "$TMP/bin" "$TMP/ws"
cp -R "$HERE/../scripts" "$TMP/skill/scripts"
printf 'def f(x):\n    return x + 1\n' > "$TMP/ws/a.py"
SLOTS="$TMP/skill/reviews/slots.csv"

# 假 agy：--version 回版本；models 回固定目錄；--print 依 FAKE_AGY_CASE 輸出 JSON 與 stderr
cat > "$TMP/bin/agy" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "--version" ]; then echo "1.2.14"; exit 0; fi
if [ "${1:-}" = "models" ]; then
    [ -n "${FAKE_AGY_HANG_MODELS:-}" ] && sleep 6
    [ -n "${FAKE_AGY_NO_CATALOG:-}" ] && { echo "network down" >&2; exit 1; }
    echo "Fetching available models..."
    for m in gemini-4-neon gemini-helium gemini-4-hydrogen; do
        for e in low medium high xhigh; do printf '%s-%s\tX\n' "$m" "$e"; done
    done
    for e in low medium high; do printf 'gemini-4-carbon-%s\tX\n' "$e"; done
    printf 'gemini-pro-orchestrator-neon\tOrchestrator (Neon)\n'
    exit 0
fi
# 從參數取出 wrapper 傳的 --print-timeout，讓 stderr 那行與實際值一致
PT=unknown; FM=none; FE=none
while [ $# -gt 0 ]; do
    [ "$1" = "--print-timeout" ] && PT="$2"
    [ "$1" = "--model" ] && FM="$2"
    [ "$1" = "--effort" ] && FE="$2"
    shift
done
TO_LINE="[agy] print timeout after ${PT} with turn in progress; returning partial output"
ZERO='"duration_seconds":0,"usage":{"input_tokens":0,"output_tokens":0,"thinking_tokens":0,"cache_read_tokens":0,"total_tokens":0}'
case "${FAKE_AGY_CASE:-}" in
    timeout-partial)
        printf '%s' '{"conversation_id":"x","status":"SUCCESS","response":"### Critical\n- HALF_A_REVI","num_turns":1,'"$ZERO"'}'
        echo "$TO_LINE" >&2 ;;
    timeout-json-only)
        # stderr 字樣改版時，仍要靠 JSON 的 finished_reason 認出逾時（agy 1.6.3 起有這個欄位）
        printf '%s' '{"conversation_id":"x","status":"SUCCESS","response":"JSON_PARTIAL","num_turns":1,'"$ZERO"',"finished_reason":"print_timeout"}' ;;
    timeout-empty)
        printf '%s' '{"conversation_id":"x","status":"SUCCESS","response":"","num_turns":1,'"$ZERO"'}'
        echo "$TO_LINE" >&2 ;;
    timeout-tooluse)
        printf '%s' '{"conversation_id":"x","status":"SUCCESS","response":"TOOL_PARTIAL_TOKEN","num_turns":2,'"$ZERO"'}'
        echo "$TO_LINE" >&2 ;;
    quarantine-fail)
        # 讓 wrapper 改寫 review 檔必然失敗：stdout 寫完後把 review 檔設成唯讀
        printf '%s' '{"conversation_id":"x","status":"SUCCESS","response":"QFAIL_PARTIAL","num_turns":1,'"$ZERO"'}'
        echo "$TO_LINE" >&2
        chmod 444 "$FAKE_REVIEW_DIR"/agy_review_*.json ;;
    fast-124)
        exit 124 ;;
    tooluse-nonzero)
        printf '%s' '{"conversation_id":"x","status":"SUCCESS","response":"TOOL_NZ_TOKEN","num_turns":3,'"$ZERO"'}'
        echo "$TO_LINE" >&2; exit 3 ;;
    quarantine-unsafe)
        # 檔案唯讀、目錄也唯讀：既刪不掉也清不掉
        printf '%s' '{"conversation_id":"x","status":"SUCCESS","response":"UNSAFE_PARTIAL","num_turns":1,'"$ZERO"'}'
        echo "$TO_LINE" >&2
        chmod 444 "$FAKE_REVIEW_DIR"/agy_review_*.json
        chmod 555 "$FAKE_REVIEW_DIR" ;;
    timeout-nonzero)
        printf '%s' '{"conversation_id":"x","status":"SUCCESS","response":"x","num_turns":1,'"$ZERO"'}'
        echo "$TO_LINE" >&2; exit 2 ;;
    timeout-badjson)
        printf '%s' '{"conversation_id":"x","status":"SUCC'
        echo "$TO_LINE" >&2 ;;
    other-stderr)
        printf '%s' '{"conversation_id":"x","status":"SUCCESS","response":"Looks fine.","duration_seconds":2,"num_turns":1,"usage":{}}'
        echo "[agy] warning: print timeout after is configurable" >&2 ;;
    echo-model)
        # 回報 wrapper 實際傳給 agy 的 --model／--effort，驗推導結果真的送出去了
        printf '%s' '{"conversation_id":"x","status":"SUCCESS","response":"MODEL_ARG='"$FM"' EFFORT_ARG='"$FE"'","duration_seconds":1,"num_turns":1,"usage":{}}' ;;
    insufficient)
        printf '%s' '{"conversation_id":"x","status":"SUCCESS","response":"INSUFFICIENT_CONTENT: missing file b.py","duration_seconds":1,"num_turns":1,"usage":{}}' ;;
    insufficient-bold)
        printf '%s' '{"conversation_id":"x","status":"SUCCESS","response":"I looked at it.\n\n1. **INSUFFICIENT_CONTENT：** missing file b.py","duration_seconds":1,"num_turns":1,"usage":{}}' ;;
    insufficient-long)
        printf '{"conversation_id":"x","status":"SUCCESS","response":"INSUFFICIENT_CONTENT: missing file b.py\\n%s","duration_seconds":1,"num_turns":1,"usage":{}}' "$(head -c 200000 /dev/zero | tr '\0' a)" ;;
    insufficient-quote)
        printf '%s' '{"conversation_id":"x","status":"SUCCESS","response":"> INSUFFICIENT_CONTENT: quoted from the file\n\nNo issues found.","duration_seconds":1,"num_turns":1,"usage":{}}' ;;
    insufficient-split)
        printf '%s' '{"conversation_id":"x","status":"SUCCESS","response":"INSUFFICIENT_CONTENT\n: is the marker name. No issues found.","duration_seconds":1,"num_turns":1,"usage":{}}' ;;
    insufficient-mention)
        printf '%s' '{"conversation_id":"x","status":"SUCCESS","response":"I did not need the INSUFFICIENT_CONTENT: marker. No issues found.","duration_seconds":1,"num_turns":1,"usage":{}}' ;;
    ok)
        printf '%s' '{"conversation_id":"x","status":"SUCCESS","response":"No issues found.","duration_seconds":12.3,"num_turns":1,"usage":{"input_tokens":100,"output_tokens":20,"thinking_tokens":10,"cache_read_tokens":0,"total_tokens":120}}' ;;
    empty)
        printf '%s' '{"conversation_id":"x","status":"SUCCESS","response":"","duration_seconds":3.1,"num_turns":1,"usage":{"input_tokens":100,"output_tokens":0,"thinking_tokens":0,"cache_read_tokens":0,"total_tokens":100}}' ;;
    fast-sigkill)
        kill -9 $$ ;;
    watchdog-sigkill)
        trap '' TERM
        while :; do sleep 1; done ;;
esac
exit 0
EOF
chmod +x "$TMP/bin/agy"

PASS=0; FAIL=0
ok()  { PASS=$((PASS + 1)); echo "PASS $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/    /' | tail -15; }

OUT=""
run() {  # $1=label $2=fake case，其餘為額外環境變數
    local label="$1" case_="$2"; shift 2
    OUT=$(env PATH="$TMP/bin:$PATH" FAKE_AGY_CASE="$case_" FAKE_REVIEW_DIR="$TMP/skill/reviews" "$@" \
          AGY_LOGICAL_SLOT_ID="test-$label" \
          bash "$TMP/skill/scripts/agy_review_posix.sh" "Review this." "$TMP/ws" "$TMP/ws/a.py" 2>&1)
    RC=$?
}
expect() {  # $1=label $2=case $3=exit $4=必須出現的樣式
    run "$1" "$2"
    if [ "$RC" -eq "$3" ] && printf '%s' "$OUT" | grep -qE -- "$4"; then ok "$1"
    else bad "$1 (exit=$RC, want $3 and /$4/)" "$OUT"; fi
}
slot_is() {  # $1=label $2=outcome $3=error_class
    if grep -qE ",test-$1,$2,$3," "$SLOTS" 2>/dev/null; then ok "slot-$1"
    else bad "slot-$1 (want $2,$3)" "$(cat "$SLOTS" 2>/dev/null)"; fi
}

# --- print-timeout：一律 class=timeout，不得採信半成品
expect timeout-partial timeout-partial 1 '\[AGY_ERROR\] class=timeout'
slot_is timeout-partial failed timeout
# 半成品不得出現在下游會擷取的位置：stdout 與 review_file 頂層
if printf '%s' "$OUT" | grep -q 'HALF_A_REVI\|REVIEW START'; then bad "timeout-partial-withheld" "$OUT"
else ok "timeout-partial-withheld"; fi
RF=$(printf '%s' "$OUT" | sed -n 's/^review_file: //p' | tail -1)
if [ -n "$RF" ] && [ "$(jq -r '.wrapper_class // empty' "$RF" 2>/dev/null)" = "timeout" ] \
   && [ "$(jq -r '.status // empty' "$RF" 2>/dev/null)" = "" ] \
   && [ "$(jq -r '.agy_raw.status // empty' "$RF" 2>/dev/null)" = "SUCCESS" ]; then
    ok "timeout-partial-review-file-quarantined"
else bad "timeout-partial-review-file-quarantined" "$(cat "$RF" 2>/dev/null)"; fi

expect timeout-empty timeout-empty 1 '\[AGY_ERROR\] class=timeout'
slot_is timeout-empty failed timeout
# 沒指定模型與檔位＝neon × medium，預設逾時 600 秒，且確實傳給 agy
expect timeout-default-600s timeout-empty 1 'print-timeout 600s reached'

expect timeout-json-only timeout-json-only 1 '\[AGY_ERROR\] class=timeout'
expect timeout-nonzero timeout-nonzero 1 '\[AGY_ERROR\] class=timeout'
slot_is timeout-nonzero failed timeout
expect timeout-badjson timeout-badjson 1 '\[AGY_ERROR\] class=timeout'
slot_is timeout-badjson failed timeout

# 工具事件是閘門可能失效的安全訊號，同時逾時也不得被降級成 timeout；但半成品一樣不得輸出
expect timeout-tooluse timeout-tooluse 1 '\[AGY_ERROR\] class=tool-use-detected'
slot_is timeout-tooluse failed tool-use-detected
RF=$(printf '%s' "$OUT" | sed -n 's/^review_file: //p' | tail -1)
if printf '%s' "$OUT" | grep -q 'TOOL_PARTIAL_TOKEN\|REVIEW START'; then bad "timeout-tooluse-withheld" "$OUT"
elif [ "$(jq -r '.wrapper_class // empty' "$RF" 2>/dev/null)" != "tool-use-detected" ] \
     || [ -n "$(jq -r '.status // empty' "$RF" 2>/dev/null)" ]; then bad "timeout-tooluse-withheld" "$(cat "$RF" 2>/dev/null)"
else ok "timeout-tooluse-withheld"; fi

# 改寫 review 檔失敗時 fail-closed：檔案被移除（或清空），不留頂層 SUCCESS 的截斷輸出
expect quarantine-fail quarantine-fail 1 '\[AGY_ERROR\] class=timeout'
RF=$(printf '%s' "$OUT" | sed -n 's/^review_file: //p' | tail -1)
if printf '%s' "$OUT" | grep -q 'REVIEW_FILE_REMOVED' && { [ ! -e "$RF" ] || [ ! -s "$RF" ]; }; then
    ok "quarantine-fail-closed"
else bad "quarantine-fail-closed" "$OUT"; fi

# 刪不掉也清不掉：不得公布路徑（沒有 review_file: 行），並明講 UNSAFE
expect quarantine-unsafe quarantine-unsafe 1 '\[REVIEW_FILE_UNSAFE\]'
if printf '%s' "$OUT" | grep -q '^review_file:\|UNSAFE_PARTIAL\|REVIEW START'; then bad "quarantine-unsafe-no-path" "$OUT"
else ok "quarantine-unsafe-no-path"; fi
chmod u+w "$TMP/skill/reviews" "$TMP/skill/reviews"/agy_review_*.json 2>/dev/null
# 非零結束但 JSON 顯示工具事件：安全訊號優先於 nonzero-exit／timeout，半成品不得輸出
expect tooluse-nonzero tooluse-nonzero 1 '\[AGY_ERROR\] class=tool-use-detected'
slot_is tooluse-nonzero failed tool-use-detected
if printf '%s' "$OUT" | grep -q 'TOOL_NZ_TOKEN\|REVIEW START'; then bad "tooluse-nonzero-withheld" "$OUT"
else ok "tooluse-nonzero-withheld"; fi

# 樣式不能太寬：沒有秒數與 returning partial output 的 stderr 不算逾時
expect other-stderr other-stderr 0 '\[RESULT_STATUS\] SUCCESS'
slot_is other-stderr success ""

# --- 非逾時的基準
expect ok ok 0 '\[RESULT_STATUS\] SUCCESS'
slot_is ok success ""
expect empty empty 1 '\[AGY_ERROR\] class=empty-output'
slot_is empty failed empty-output

# --- model × effort：斷言看假 agy 回報的實際參數，不只看 wrapper 自己印的 [MODEL_REQUESTED]——
# 兩者不一致就是解析結果沒送出去。解析規則的細節由 test_resolve_model.py 測。
run_model() {  # $1=label，其餘為環境變數
    local label="$1"; shift
    OUT=$(env PATH="$TMP/bin:$PATH" FAKE_AGY_CASE=echo-model FAKE_REVIEW_DIR="$TMP/skill/reviews" \
          AGY_LOGICAL_SLOT_ID="test-$label" "$@" \
          bash "$TMP/skill/scripts/agy_review_posix.sh" "Review this." "$TMP/ws" "$TMP/ws/a.py" 2>&1)
    RC=$?
}
expect_model() {  # $1=label $2=model $3=effort $4=逾時秒數，其餘為環境變數
    local label="$1" m="$2" e="$3" t="$4"; shift 4
    run_model "$label" "$@"
    if [ "$RC" -eq 0 ] && printf '%s' "$OUT" | grep -qF "MODEL_ARG=$m EFFORT_ARG=$e" \
       && printf '%s' "$OUT" | grep -qxF "[MODEL_REQUESTED] $m" \
       && printf '%s' "$OUT" | grep -qxF "[TIMEOUT_SECONDS] $t"; then ok "$label"
    else bad "$label (exit=$RC, want $m/$e/$t)" "$OUT"; fi
}
expect_denied() {  # $1=label $2=error class，其餘為環境變數；必須在送出前就擋下
    local label="$1" cls="$2"; shift 2
    run_model "$label" "$@"
    if [ "$RC" -eq 1 ] && printf '%s' "$OUT" | grep -q "\[AGY_ERROR\] class=$cls " \
       && ! printf '%s' "$OUT" | grep -q 'MODEL_ARG='; then ok "$label"
    else bad "$label (exit=$RC, want $cls)" "$OUT"; fi
}
expect_model model-default gemini-4-neon-medium medium 600
expect_model model-family-effort gemini-helium-xhigh xhigh 1200 AGY_MODEL=Helium AGY_EFFORT=XHigh
expect_model model-carbon-timeout gemini-4-carbon-low low 1200 AGY_MODEL=carbon AGY_EFFORT=low
expect_model model-full-id gemini-4-neon-high high 900 AGY_MODEL=gemini-4-neon-high
expect_model model-explicit-timeout gemini-4-hydrogen-low low 200 AGY_MODEL=hydrogen AGY_EFFORT=low AGY_TIMEOUT_SECONDS=200
expect_denied model-effort-conflict model-effort-mismatch AGY_MODEL=gemini-4-hydrogen-high AGY_EFFORT=low
expect_denied model-unknown invalid-model AGY_MODEL=argon
expect_denied model-no-such-effort invalid-effort AGY_MODEL=carbon AGY_EFFORT=xhigh
expect_denied model-no-catalog model-catalog-unavailable FAKE_AGY_NO_CATALOG=1
# 逾時只收 1–1400；超長數字不得溢位成很小的值
expect_model timeout-leading-zero gemini-4-neon-medium medium 90 AGY_TIMEOUT_SECONDS=090
for v in 0 1401 18446744073709551617 10s; do
    expect_denied "timeout-invalid-$v" invalid-timeout AGY_TIMEOUT_SECONDS="$v"
done

# --- 模型說「給的內容不夠判斷」不算審完：exit 1、不印 REVIEW 區塊，review 檔頂層不得是 SUCCESS
expect insufficient insufficient 1 'class=insufficient-content'
RF=$(printf '%s' "$OUT" | sed -n 's/^review_file: //p' | tail -1)
if ! printf '%s' "$OUT" | grep -q 'REVIEW START' \
   && [ "$(jq -r '.wrapper_class // empty' "$RF" 2>/dev/null)" = "insufficient-content" ] \
   && [ -z "$(jq -r '.status // empty' "$RF" 2>/dev/null)" ]; then ok "insufficient-withheld"
else bad "insufficient-withheld" "$OUT"; fi
slot_is insufficient failed insufficient-content
expect insufficient-bold insufficient-bold 1 'class=insufficient-content'
# 回覆很長時也要抓得到（printf | grep -q 在 pipefail 下會漏）
expect insufficient-long insufficient-long 1 'class=insufficient-content'
# 句子中間提到、引用、標記與冒號分在兩行，都不算
expect insufficient-mention insufficient-mention 0 '\[RESULT_STATUS\] SUCCESS'
expect insufficient-quote insufficient-quote 0 '\[RESULT_STATUS\] SUCCESS'
expect insufficient-split insufficient-split 0 '\[RESULT_STATUS\] SUCCESS'

# --- 超過 ARG_MAX 的 payload 要在送出前報錯，不能變成看不懂的 exec 失敗
head -c 1200000 /dev/zero | tr '\0' 'a' > "$TMP/ws/big.txt"
OUT=$(env PATH="$TMP/bin:$PATH" FAKE_AGY_CASE=ok AGY_LOGICAL_SLOT_ID=test-big \
      bash "$TMP/skill/scripts/agy_review_posix.sh" "Review this." "$TMP/ws" "$TMP/ws/big.txt" 2>&1); RC=$?
if [ "$RC" -eq 1 ] && printf '%s' "$OUT" | grep -q 'class=payload-too-large'; then ok "payload-too-large"
else bad "payload-too-large (exit=$RC)" "$(printf '%s' "$OUT" | cut -c1-300)"; fi

# --- SIGKILL：只有耗時達 watchdog 上限才算 timeout，外部 kill（OOM 等）照實記 nonzero-exit
expect fast-sigkill fast-sigkill 1 '\[AGY_ERROR\] class=nonzero-exit.*SIGKILL'
slot_is fast-sigkill failed nonzero-exit
# agy 自己快速 exit 124 不是 watchdog 逾時
expect fast-124 fast-124 1 '\[AGY_ERROR\] class=nonzero-exit message=agy exited with code 124'
slot_is fast-124 failed nonzero-exit
run watchdog-sigkill watchdog-sigkill AGY_TIMEOUT_SECONDS=1
if [ "$RC" -eq 1 ] && printf '%s' "$OUT" | grep -qE '\[AGY_ERROR\] class=timeout.*exit 137'; then ok "watchdog-sigkill"
else bad "watchdog-sigkill (exit=$RC)" "$OUT"; fi
slot_is watchdog-sigkill failed timeout

# --- 舊表頭的 slots.csv：能改名就封存；改不了名就不追加，舊檔不得混進新格式的列
printf 'old,header\n1,2\n' > "$SLOTS"
expect slot-archive ok 0 'RESULT_STATUS. SUCCESS'
if ls "$TMP/skill/reviews"/slots.old-format.*.csv >/dev/null 2>&1; then ok "slot-archived"; else bad "slot-archived"; fi
slot_is slot-archive success ""
printf 'old,header\n1,2\n' > "$SLOTS"
cat > "$TMP/bin/mv" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod +x "$TMP/bin/mv"
expect slot-archive-fails ok 0 'SLOT_LOG_SKIPPED. reason=header-mismatch'
rm -f "$TMP/bin/mv"
if [ "$(wc -l < "$SLOTS" | tr -d ' ')" = "2" ]; then ok "slot-old-file-untouched"; else bad "slot-old-file-untouched" "$(cat "$SLOTS")"; fi

# --- 經入口：正常時照原樣傳回；前置卡死時由入口的總時限收尾，仍要有 [AGY_ERROR]
run_entry() {
    OUT=$(env PATH="$TMP/bin:$PATH" FAKE_AGY_CASE=ok AGY_LOGICAL_SLOT_ID=test-entry "$@" \
          bash "$TMP/skill/scripts/agy_review.sh" "Review this." "$TMP/ws" "$TMP/ws/a.py" 2>&1); RC=$?
}
run_entry
if [ "$RC" -eq 0 ] && printf '%s' "$OUT" | grep -q 'RESULT_STATUS. SUCCESS'; then ok "entry-ok"; else bad "entry-ok (exit=$RC)" "$OUT"; fi
# 已經拿掉的參數：舊的呼叫端還在傳，要直接忽略
run_entry AGY_RISK_TIER=T9 AGY_MODE=Both AGY_ROUTE_RULE=AGY-L9
if [ "$RC" -eq 0 ] && printf '%s' "$OUT" | grep -q 'RESULT_STATUS. SUCCESS'; then ok "entry-removed-params-ignored"; else bad "entry-removed-params-ignored (exit=$RC)" "$OUT"; fi
run_entry AGY_MODEL=argon
if [ "$RC" -eq 1 ] && printf '%s' "$OUT" | grep -q 'class=invalid-model'; then ok "entry-error-passthrough"; else bad "entry-error-passthrough (exit=$RC)" "$OUT"; fi
sed 's/-k 5 1530 /-k 1 2 /' "$TMP/skill/scripts/agy_review.sh" > "$TMP/short-entry.sh"
cp "$TMP/short-entry.sh" "$TMP/skill/scripts/agy_review.sh"
run_entry FAKE_AGY_HANG_MODELS=1
if [ "$RC" -eq 1 ] && printf '%s' "$OUT" | grep -q '\[AGY_ERROR\] class=timeout stage=entry'; then ok "entry-overall-timeout"
else bad "entry-overall-timeout (exit=$RC)" "$OUT"; fi

# 時限要涵蓋閘門檢查：把 gate_probe.py 換成會卡住的版本
cp "$TMP/skill/scripts/gate_probe.py" "$TMP/gate_probe.bak"
printf 'import time\ntime.sleep(6)\n' > "$TMP/skill/scripts/gate_probe.py"
run_entry
if [ "$RC" -eq 1 ] && printf '%s' "$OUT" | grep -q '\[AGY_ERROR\] class=timeout stage=entry'; then ok "entry-gate-hang"
else bad "entry-gate-hang (exit=$RC)" "$OUT"; fi
cp "$TMP/gate_probe.bak" "$TMP/skill/scripts/gate_probe.py"

# --- 剩餘時間：前置花太久時縮短 agy 的逾時，不讓呼叫端的外層 timeout 先到
sed 's/_LEFT=$((1400 - SECONDS))/_LEFT=$((100 - SECONDS))/' "$TMP/skill/scripts/agy_review_posix.sh" > "$TMP/short.sh"
cp "$TMP/short.sh" "$TMP/skill/scripts/agy_review_posix.sh"
run time-budget ok SECONDS=9999
T_USED=$(printf '%s' "$OUT" | sed -n 's/^\[TIMEOUT_SECONDS\] //p')
if [ "$RC" -eq 0 ] && [ "${T_USED:-0}" -gt 0 ] && [ "$T_USED" -le 100 ]; then ok "time-budget"
else bad "time-budget (timeout=$T_USED)" "$OUT"; fi
sed 's/_LEFT=$((100 - SECONDS))/_LEFT=$((0 - SECONDS))/' "$TMP/short.sh" > "$TMP/skill/scripts/agy_review_posix.sh"
expect time-budget-exhausted ok 1 '\[AGY_ERROR\] class=preflight-timeout'

echo "---- $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
