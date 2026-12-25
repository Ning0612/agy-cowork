# agy 疑難排解

照症狀找條目；新的坑加在對應平台最後面，格式：症狀 → 根因 → 正確方式（可貼上執行）→ 已驗證於哪裡。

## 兩平台都會遇到

### agy 的唯讀閘門：sandbox 不是邊界，要靠 PreToolUse hook（2026-09-03）
- 症狀：以為 `--sandbox`／`toolPermission` 已經是唯讀邊界。**不是**——`view_file`
  可用絕對路徑讀出 workspace 外的檔案。
- 正確方式：`PreToolUse` hook 回 `{"decision":"deny"}` 事前阻擋。安裝（跨平台單一入口）：
  `python3 "$HOME/.claude/skills/agy-cowork/scripts/install_readonly_gate.py"`（bash 與 PowerShell 都能直接貼，Windows 改用 `python`；冪等，`--uninstall` 可移除）。
  `agy_review.sh` 入口自帶 health probe，未就緒 exit 3，**兩平台同一條規則**
  （判準是閘門在不在，不是平台名）。
- 兩件必須記住的事：**閘門是 fail-open 的**（hook 壞掉時 agy 照常執行工具且不報錯）；
  **probe 綠燈 ≠ 這次實跑受保護**（閘門只在 `AGY_COWORK_READONLY=1` 時回 deny，
  backend 漏設過那個變數）。
- 成因、平台差異、probe 的兩個陷阱、裝 hook 的三個官方文件錯誤：
  `../maintenance/interface-notes.md`
- 已驗證於：2026-09-03 正負對照；2026-09-04 雙平台重測。

### agy_review.sh 附件在 scratchpad → `class=scope-denied`（2026-09-16）
- 問題：附件放在 Claude Code 的 scratchpad（macOS 為 `/private/tmp/claude-<uid>/...`），
  workspace root 給家目錄，wrapper 回 `[AGY_ERROR] class=scope-denied 檔案不在 workspace root 內`
- 根因：wrapper 要求每個附件都在 workspace root 底下；scratchpad 不在使用者家目錄內
- 正確方式：附件改放到專案內不進 git 的目錄（例如 `<project>/tmp/`）再呼叫：
  `cp "$SP/excerpt.txt" <project>/tmp/ && AGY_MODEL=neon AGY_EFFORT=medium bash ~/.claude/skills/agy-cowork/scripts/agy_review.sh "<prompt>" <project> <project>/plan.md <project>/tmp/excerpt.txt`
- 已驗證於：2026-09-16 macOS，改路徑後 `[RESULT_STATUS] SUCCESS`
- 另一種做法（附件不必搬進專案）：workspace root 直接給附件所在的目錄，例如 scratchpad 底下自己建的子目錄 `"$SP/rev"`，附件全放在裡面；已驗證於 2026-10-29 macOS

## macOS

### `agy` 解析到 antigravity cask 的殘留 wrapper，互動測試正常、腳本一律失敗
- ⚠ **先確認再動**：有些機器的 `/opt/homebrew/bin/agy` 就是唯一而且正常的 agy。兩個條件都成立才照下面做：
  `/opt/homebrew/bin/agy --version` 跑不起來，而且 `~/.local/bin/agy --version` 正常
- 問題：`agy` 在互動 shell 跑得好好的，但腳本（或 `ssh host "指令"`）跑就失敗，
  stdout 全空、exit 126，呼叫端只看到「JSON 解析失敗」這種下游症狀。整整一個 session
  都以為「這台機器的 agy 壞了」——而真正的 agy 一直是好的。
- 根因：兩個獨立的 agy。**真的**是官方安裝器放的 `~/.local/bin/agy`；PATH 上還有一個
  `/opt/homebrew/bin/agy`，那是 antigravity cask 1.18.4 的 `agy.wrapper.sh`，內容只有
  `exec /Applications/Antigravity.app/Contents/Resources/app/bin/antigravity`——app 自動
  更新到 2.x 後那條路徑已不存在（新版 cask 也不再提供 agy 這個 artifact）。
  誰贏看 shell 模式：`~/.local/bin` 只寫在 `.zprofile`（**只有 login shell 讀**）與
  `.zshrc`（**只有互動 shell 讀**），所以 `zsh -lc` 拿到真的、`zsh -c`／`bash -c`／
  `bash -lc` 全部拿到死殼。而人手動測試永遠是互動 shell。
- 正確方式：`~/.zshenv`（**每一種** zsh 模式都讀）裡把 `~/.local/bin` 前置，並把死殼改名
  `mv /opt/homebrew/bin/agy /opt/homebrew/bin/agy.disabled`（還原就改回來）。
  只做 `.zshenv` 不夠——login bash 走 `/etc/profile` 的 `path_helper` 重建 PATH，會把
  繼承的順序洗掉，`bash -lc` 仍舊拿到死殼。
- 通則：**「哪個 shell 模式」本身就是變因**。手測用互動 shell、腳本跑非互動 shell，
  PATH 可以完全不同；重現不了對方的失敗時，先對齊 shell 模式再懷疑程式。
- 已驗證於：2026-09-05 macOS，修後 `zsh -c`／`bash -c`／`bash -lc`／`zsh -lc`
  四種模式全部解析到 `~/.local/bin/agy`，端到端實跑 SUCCESS

## Windows

### 直接呼叫 agy_review.ps1 的介面陷阱（2026-09-03）
- **多檔用 `-FilesCsv "a;b"`，不要用 `-Files a b`**——後者第二個檔會依位置綁到 `-FilesCsv`，
  拿到 `argument-conflict`（單檔沒事、兩檔必爆）。
- `-Model` 給家族名（例 `neon`）、`-Effort` 給檔位，兩個一起傳，由 `resolve_model.py` 對照 agy 目錄組出完整 id。
- 細節與根因：`../maintenance/interface-notes.md`「參數：…」各節
- 已驗證於：2026-09-03 真實 bug 評測

### 從 SSH 登入 Windows 跑：`model-catalog-unavailable`，`agy models` 說 Please sign in（2026-12-24）
- 症狀：桌面上 agy 明明登入了，從 SSH 跑同一個帳號卻回 `[AGY_ERROR] class=model-catalog-unavailable`
- 根因：SSH 登入的 session 拿不到桌面的登入狀態，推測是憑證存在 Windows 認證管理員（沒查證 agy 怎麼存）
- 正確方式：從 Windows 桌面的終端機跑。`scripts/gate_probe.py` 與 `tests/test_resolve_model.py` 不用登入，SSH 可以跑
- 已驗證於：2026-12-24，Windows 11、agy 1.6.4，同一台兩種登入方式對照
