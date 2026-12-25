# agy 介面陷阱與根因（維護用）

> 使用 skill 時不需要看。要改 wrapper、升級 agy CLI、或懷疑某個行為是不是回歸時，看這裡。
> 照症狀查處理方式看 `../references/troubleshooting.md`；這裡放成因與實測結果。只留現在還成立的，改版經過看 git 歷史。

## 傳輸：命令列長度上限

- Windows `CreateProcess` 命令列上限約 32767 字元，把大內容當參數傳會得到 `檔名或副檔名太長`，行程根本沒啟動。與模型的 context window 無關。
- 所以 Windows 後端用 `--print=`（空值）＋ stdin 送 stream-json，實測 123 KB／2799 行。`--print` 後面接的東西會被當成 prompt，必須寫成 `--print=`。
  ```
  {"event":"user","message":{"content":"..."}}
  ```
  缺 `event` → `stream input message is missing the "event" field`；`message` 用 `{"text":...}` → `stream input "user" message has no content`。
- POSIX 後端仍走命令列參數，超過系統上限時在送出前報 `payload-too-large`。

## 參數：`-Files` 在 `pwsh -File` 下會誤綁

`-Files a b` 的第二個路徑依位置綁到 `-FilesCsv`，觸發 `argument-conflict`。單檔沒事、兩檔必爆。
`agy_review.sh` 用的是 `-FilesCsv`，只有直接呼叫 `.ps1` 的人會中。

## 參數：模型與檔位由 `resolve_model.py` 解析

agy 的 model id 內嵌檔位（`gemini-4-neon-low/…/-xhigh`），跟 `--effort` 不一致時 agy 回 `invalid model selection ... conflicts`。
舊版 agy 對不認得的 id 會**靜默改用別的模型**（1.6.3 起改成報錯）；`stream-json` 的 `init.model` 只是把 `--model` 原樣抄回來，
**不能證明實際跑了哪個模型**，沒傳 `--model` 時連這個欄位都沒有。所以兩個後端都先呼叫 `scripts/resolve_model.py`：

- 收家族名（`neon`）或完整 id，加上檔位，對照 `agy models` 的即時目錄，輸出目錄裡確實存在的 id 與預設逾時。
  目錄讀不到就停下（`model-catalog-unavailable`），不猜。
- 家族名取最新版本；那一版沒有要求的檔位就報錯，不退回舊版。
- 完整 id 的檔位與 `AGY_EFFORT` 衝突時報 `model-effort-mismatch`；檔位一律先轉小寫。

## 參數：有預設值 ≠ 呼叫端指定了

入口若寫 `-TimeoutSeconds "${AGY_TIMEOUT_SECONDS:-30}"`，後端看到的永遠是「呼叫端指定了」，就不會依檔位套自己的預設。
正確寫法是只在真的指定時才傳：`if [[ -n "${VAR:-}" ]]; then args+=( -Param "$VAR" ); fi`。
這種錯直呼後端的測試看不到，所以有一條**經入口**的 `entry-timeout-dispatch`；新增入口參數時比照。

## 編碼：兩個方向都要明設

- **stdin**：`ProcessStartInfo.StandardInputEncoding` 不設會沿用 host 的 `Console.InputEncoding`。
- **stdout**：wrapper 自身若不設 `[Console]::OutputEncoding`，被當子行程重導向時會落到系統碼頁
  （正體中文 Windows 為 950），非 ASCII 在寫出當下就變成 U+FFFD。review 檔正常、只有 stdout 壞掉，很難察覺。

## 「內容不夠」的標記

前言要求模型在內容不足以判斷時，第一行輸出 `INSUFFICIENT_CONTENT: <缺什麼>`，wrapper 偵測到就報 `insufficient-content`、exit 1。
沒有這個標記的話，agy 回的是 `status=SUCCESS`，呼叫端會把「我判斷不了」當成審完了。

- 只認行首（前面可以有清單編號或 markdown 符號），句子中間提到、用 `>` 引用、標記與冒號分在兩行都不算。前言與偵測樣式兩個後端各一份，要一起改。
- POSIX 端不能寫成 `printf | grep -q`：長回覆會因為 SIGPIPE＋`pipefail` 漏抓。
- 條件只能寫「內容不夠」，不要寫題材。曾經寫「涉及安全、資料遷移或並發就說要換人審」，內容完整的審查也全部要求換人。

## Hook：三個與官方文件不符的地方

唯讀閘門靠 `PreToolUse` hook。文件（`~/.gemini/antigravity/builtin/skills/agy-customizations/docs/hooks.md`）與實測不同：

1. **工作目錄的 `.agents/hooks.json` 不會被發現。** 只有全域 `~/.gemini/config/` 與 `~/.gemini/antigravity-cli/` 會載入。
2. **hook 的工作目錄不是 hooks.json 所在目錄**，必須寫絕對路徑。Windows 上 hook 經 `cmd /c` 執行，引號會被原樣傳給被呼叫者，
   所以**路徑不能含空格**（加引號反而壞掉）。
3. **payload 的 `workspacePaths` 是空陣列**，不能用來識別呼叫來源，改用環境變數 `AGY_COWORK_READONLY`。

診斷入口：`~/.gemini/antigravity-cli/cli.log` 會記錄載入了幾個 hook，以及 hook 指令的 stderr。

## 唯讀閘門

- **為什麼 sandbox 不夠**：`--sandbox`／`toolPermission` 都不管讀取類工具，`view_file` 可用絕對路徑讀出 workspace 外的檔案。
  真正的邊界是 hook 在工具執行前回 `{"decision":"deny"}`。
- **閘門是 fail-open 的**：hook 壞掉時 agy 照常執行工具且不報錯。所以入口每次先跑 `gate_probe.py`，測試再用 `readonly-gate-unit` 把關。
- **「probe 綠燈」與「這次實跑受保護」是兩件事**：閘門只在 `AGY_COWORK_READONLY=1` 時回 deny，後端必須帶著那個變數啟動 agy。
- **macOS 的 headless 會自動拒絕工具**，那是副作用不是邊界，取決於執行環境，不能當成不需要閘門的理由。
- **probe 找閘門檔時副檔名要寫死成清單**，不能用 `agy_readonly_gate.*`：備份與暫存殘留會被當成閘門存在。
- **被拒絕的工具嘗試仍會記成 `tool` step**，該次呼叫會以 `tool-use-detected` 失敗。這不是閘門失效，review 檔裡會有 `blocked by policy`。

## 改 wrapper 時不能破壞的約束

- **Windows 後端用 `ProcessStartInfo.ArgumentList` 傳參，不做 shell 字串串接**，也不經 `Invoke-Expression` 或 `cmd.exe`：參數裡有使用者的路徑與 prompt。
- **只接受 workspace root 內的檔案，且拒絕 reparse point**（junction／symlink）。**不使用 `--add-dir` 擴大工作區。**
- 規模上限（`MaxFiles`／`MaxContextLines`／`MaxContextBytes`）預設 0＝不設限，由呼叫端判斷。這不是安全邊界，安全邊界是上一條加閘門。

## slots.csv 的鎖

同一批材料常同時送幾份，會同時寫 `slots.csv`，所以有鎖：

- **鎖內不得有提早 return**，失敗只能記旗標，否則留下孤兒鎖。
- **一定要有 stale 偵測**（Windows 比對 `LastWriteTime`，POSIX 用 `find -mmin +0`）：行程被強制結束時清理路徑不會執行，
  孤兒鎖的症狀是「每次都變慢」而不是報錯。Windows 另外用 `FileOptions::DeleteOnClose`。
- **拿不到鎖就不寫，並印 `[SLOT_LOG_SKIPPED]`**。照樣寫的話，那一列可能跟著舊檔被封存走，或與新表頭錯位。
- 表頭跟程式不同時，舊檔改名成 `slots.old-format.<時間>.csv` 再開新檔。
- 測試：`.ps1` 的 `slots-stale-lock-reclaimed`、`slots-held-lock-skips`，`.sh` 的 `slot-archive` 一組。

## 逾時分三層

1. `--print-timeout`：agy 自己停。值取檔位預設或 `AGY_TIMEOUT_SECONDS`，再依剩餘時間縮短（後端啟動起算 1400 秒）。
2. 後端的 watchdog：多給 30 秒寬限，專管 agy 行程。
3. 入口的總時限 1530 秒：`agy_review.sh` 第一件事就把自己放進 GNU timeout 裡，閘門檢查、讀附件卡住也印得出
   `[AGY_ERROR] class=timeout stage=entry`（這層沒有 slot 紀錄）。呼叫端的外層是 1560 秒。

第三層要放在最前面：只補前兩層的話，永遠還有更前面的步驟可以卡住。

## `--print-timeout` 到期不算失敗

- 到期時 agy 照樣回 `status=SUCCESS`，`response` 是當下的半成品（空字串或截斷的文字）。exit code 不能用來判斷：1.6.3 的 `stream-json` 是 0，`json` 是 3。
- 訊號有兩個，任一成立就算逾時：stderr 一行 `[agy] print timeout after Ns with turn in progress; returning partial output`
  （樣式須含秒數與 `returning partial output`），或 JSON 的 `finished_reason: "print_timeout"`（1.6.3 起）。
- **半成品不得出現在下游會擷取的任何位置**：不印 REVIEW START/END，POSIX 的 review 檔改寫成頂層 `wrapper_class=timeout`、原始輸出放 `agy_raw`；
  改寫失敗就刪檔或清空並印 `[REVIEW_FILE_REMOVED]`，都做不到就印 `[REVIEW_FILE_UNSAFE]` 且不輸出 `review_file:`。
- **工具事件的分類優先於 timeout 與 nonzero-exit**：它是閘門可能失效的訊號，不能被蓋掉。
- watchdog 的 exit 124／137 **不一定是逾時**：agy 自己 exit 124、OOM 的 137 看起來一樣。耗時達 `timeout+30` 秒才歸 timeout，否則記 nonzero-exit。
- `status=ERROR`、`exceeded the output token limit` 是另一回事（thinking 吃滿輸出上限），記為 `result-error`。
- 測試：`tests/test_agy_review_posix.sh`（假 agy）。重現：`AGY_TIMEOUT_SECONDS=5` 跑任一 neon×medium 請求。

**還沒做的（Windows）**：
- 逾時偵測的程式兩平台都有，但 `.ps1` 沒有對應的測試，也沒在 Windows 用真的 agy 觸發過。
- 寫 stdin 的 `Flush()`／`Close()` 與讀輸出的 `ReadToEndAsync().GetResult()` 沒有獨立時限，agy 停止讀取、或子行程一直握著輸出時後端可能卡住，
  要等入口的 1530 秒才收尾；直接呼叫 `.ps1`、或找不到 GNU timeout 時連這層都沒有。推論，沒有重現過。

## 其他

- `--agent <不存在的名稱>` 會被**靜默忽略**，照常回答，不報錯。
- PowerShell 的 `-match` 預設大小寫不敏感，斷言「必須是小寫」要用 `-cmatch`／`-cnotmatch`。
- 安全相關的測試都要用突變驗證會紅：拿掉對應那行程式碼或卸載閘門，確認測試真的失敗。
