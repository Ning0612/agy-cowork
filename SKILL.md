---
name: agy-cowork
description: >
  用 agy CLI（Gemini 家族）做唯讀審查，當你的第二或第三視角協作者；任何能跑 bash 的 agent 都能用。可以直接指定模型與 effort（hydrogen／helium／neon／carbon × low..xhigh）。
  適用：跨檔找 bug、找矛盾、找遺漏；單一明確問題的快查（語法、單一函式修復、短文件一致性）；
  已經有別的審查者時多一雙不同的眼睛；使用者點名「用 agy／gemini／neon／carbon…看一下」。
  前提是已經知道要看哪幾個檔並能整份貼入：它的工具被事前阻擋，不能自己找檔，也不能寫檔。
  A read-only second or third pair of eyes from the agy CLI (Gemini family), for any agent that can run bash, on files you already know and attach in full: bugs, contradictions, omissions,
  or one quick question, e.g. "have agy / gemini look at this file". It cannot search for files or write any.
---

# AGY Cowork

agy 只審查、不改檔，而且**只看得到你貼進去的內容**。決策、修改與最後結論由呼叫者負責。

**定位**：主導的 agent（Claude Code、Codex、Gemini CLI……）是第一視角。單獨跑時 agy 是第二視角；已經有另一個審查者時，它是第三視角。
審查者的模型跟主導的不同家時最有用；主導的本來就是 Gemini 時，盲點相近，優先找別家的審查者。

| 要查什麼 | 看哪裡 |
|---|---|
| prompt 怎麼寫 | [references/prompts.md](references/prompts.md) |
| 報錯、閘門沒裝好、附件被拒 | [references/troubleshooting.md](references/troubleshooting.md) |

## 呼叫

```bash
ROOT=/path/to/workspace   # 絕對路徑
PROMPT='...'              # 寫法見 references/prompts.md
AGY_MODEL=neon AGY_EFFORT=medium \
  bash ~/.claude/skills/agy-cowork/scripts/agy_review.sh "$PROMPT" "$ROOT" "$ROOT/a.py" "$ROOT/b.py"
```

- 指令以裝在 `~/.claude/skills/` 為例，裝在別處就把路徑換成這份 SKILL.md 所在的目錄。
- **背景執行，外層 timeout 設 1560000 ms（26 分鐘）**：腳本自己的逾時依檔位是 120／600／900／1200 秒（low／medium／high／xhigh，
  carbon 一律 1200），外層較短會先把它砍掉。要改用 `AGY_TIMEOUT_SECONDS`（1–1400）。
- **至少附一個檔案，而且都要在 workspace root 底下**，diff 與節錄先存成檔案再傳。附件在 scratchpad 就把 root 設成放附件的那個子目錄。
- 檔案數沒有上限，但整包建議 ≤ 100 KB：200 KB 級的材料曾經 20 分鐘還沒審完，拆成幾份送。
- 選填標記 `AGY_LOGICAL_SLOT_ID=<自訂編號>`，寫進 `reviews/slots.csv`；同一批材料也送別的審查者時用同一個編號，事後才對得起來。

## model × effort 指定

| 審查情境 | AGY_MODEL | AGY_EFFORT |
|---|---|---|
| 單一明確問題的快查 | `hydrogen` | `medium` |
| **一般情況**：跨檔審查 | `neon` | `medium`（兩個都不寫就是這個組合） |
| 高風險、協定／狀態機／並發、規則文件互相牴觸 | `neon` | `high` |
| 多要一份不同的意見，或 Gemini 額度吃緊 | `helium` | `high` |
| 使用者指定要 carbon | `carbon` | 使用者指定，未指定用 `medium` |

- **只寫家族名**，腳本從 `agy models` 挑最新版本，實際名稱印在 `[MODEL_REQUESTED]`。目錄裡沒有的模型或檔位會報錯停下。
  要釘版本才寫完整名稱（例 `gemini-4-neon-high`）。
- 效果不足時逐級升：`neon medium → high → xhigh`。**carbon 只在使用者指定時用**。
- **helium 的指摘要逐條核對原文才能採用**：第三方測試裡它的幻覺率高於 hydrogen 與 neon（比的是 xhigh），而且 low、medium 比 high 更高。
- `opus`／`sonnet` 叫得動，但主導的 agent 是 Claude 時同一家族、盲點相同；只在使用者指定時用。
- 選型依據與本機實測：`maintenance/benchmarks.md`。

## 能力界線

- 分流看「需不需要它自己去找檔」，不看規模：需要探索、需要 repo 級脈絡、還不確定該看哪些檔，就不要用它；大檔案本身不是問題。
- 唯讀靠 `PreToolUse` 閘門事前阻擋，不是 `--sandbox`。閘門在大 payload 加上題目誘發工具使用時守不守得住，還沒做過壓力測試。
- 每次呼叫在 `reviews/slots.csv` 追加一列（模型、檔位、材料大小、耗時、結果），供事後校準。

## 讀結果

- 成功＝exit 0 且有 `[RESULT_STATUS] SUCCESS`。以 `review_file:` 指的檔為準。
- 失敗＝exit 1 加一行 `[AGY_ERROR] class=<類別>`。**不可採信，這次等於沒有審到**。
  - `scope-denied`、`invalid-model`、`invalid-effort`、`model-effort-mismatch`、`invalid-timeout`、`payload-too-large`：呼叫寫錯，agy 沒啟動，改好重送。
  - `insufficient-content`：它說給的內容不足以判斷，原文在 review 檔裡。補齊再送或換別的審查者，由呼叫者決定。
  - `tool-use-detected`：它試圖用工具。review 檔裡有 `blocked by policy` 就代表閘門有擋下。
- exit 3＝唯讀閘門沒裝好，是安裝問題：用系統的 python 跑 `python3 ~/.claude/skills/agy-cowork/scripts/install_readonly_gate.py`。
  閘門壞掉時 agy 會照常執行工具而不報錯，所以沒有略過檢查的開關，也不要繞過。
- exit 2＝入口參數寫錯（少了 prompt 或 root、檔名含分號）；exit 4＝這個平台沒有可用的後端（Windows 沒裝 `pwsh`）。
- 內容會送到模型供應商：憑證、私人資料、不得離開本機的材料一律不傳。

維護用的內容（介面陷阱、選型依據）在 `maintenance/`，使用時不需要看。
