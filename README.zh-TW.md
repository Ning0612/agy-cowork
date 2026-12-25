# agy-cowork

[English](README.md) | 繁體中文

[![Tests](https://github.com/Ning0612/agy-cowork/actions/workflows/tests.yml/badge.svg)](https://github.com/Ning0612/agy-cowork/actions/workflows/tests.yml)
[![Python](https://img.shields.io/badge/Python-3.9%2B-blue?logo=python&logoColor=white)](https://www.python.org/)
[![Platform](https://img.shields.io/badge/Platform-macOS%20%7C%20Linux%20%7C%20Windows-lightgrey)](#使用前要知道)
[![License](https://img.shields.io/badge/License-MIT-green)](LICENSE)

給 coding agent 用的 skill：請 agy CLI（Google Antigravity 的命令列工具，Gemini 家族）當**唯讀**的第二或第三視角協作者。
能讀 `SKILL.md`、能跑 bash 的 agent 都能用：你平常用的 agent 主導並做決定，agy 提供獨立的看法。
主導的 agent 用的是別家模型時最有用；也可以跟 [codex-cowork](https://github.com/Ning0612/codex-cowork) 這類審查者並跑，當第三視角。

它只看得到你貼進去的檔案，不能自己找檔，也不能改檔。可以直接指定模型與檔位
（`hydrogen`／`helium`／`neon`／`carbon` × `low`～`xhigh`）。

## 專案狀態

個人工具，為自己的日常審查而做，邊用邊維護；參數與輸出格式在版本之間可能會改。
獨立專案，與 Google 沒有關聯，也未經其背書。

## 需要什麼

- agy CLI，已登入，而且在 PATH 上（[Antigravity 文件](https://antigravity.google/docs/models)）
- `bash`；macOS、Linux 另要 GNU `timeout`（macOS：`brew install coreutils`）；Windows 另要 PowerShell 7（`pwsh`）
- Python 3.9 以上

## 安裝

### 讓 agent 幫你裝（建議）

把這段話貼給 Claude Code、Codex 或其他能跑指令的 agent：

```text
幫我安裝 agy-cowork 這個 agent skill：https://github.com/Ning0612/agy-cowork
裝到你自己的 skill 目錄（Claude Code 是 ~/.claude/skills/agy-cowork）：還沒有就 clone 過去，已經在就不要覆蓋。
然後讀裡面的 INSTALL.md，照步驟做。
改我的設定檔或安裝其他軟體之前，先說明會改什麼，等我同意；要我親自做的步驟就停下來等我。
```

它會照 [INSTALL.md](INSTALL.md)（英文，寫給 agent 看的）做，並用你的語言跟你說明。這個 skill 會裝一個 hook，貼之前建議先看過那份檔。

### 自己裝

這一頁的指令都用 Claude Code 的 skill 目錄。用別的 agent 時，把 `~/.claude/skills` 換成它載入 skill 的目錄。

```bash
git clone https://github.com/Ning0612/agy-cowork.git ~/.claude/skills/agy-cowork
python3 ~/.claude/skills/agy-cowork/scripts/install_readonly_gate.py
```

第一行也可以換成 `npx skills add Ning0612/agy-cowork -g -a claude-code`（[skills CLI](https://github.com/vercel-labs/skills)，`-a` 選 agent），
但它**不會裝閘門**，第二行還是要跑；而且用它重裝會清掉 `reviews/` 裡的紀錄。

不要用虛擬環境的 python 跑：安裝器會把這支的路徑記在 `~/.claude/.python-interpreter`，之後的檢查固定用它
（已有可用的紀錄就沿用）。家目錄的路徑不能含空白。Windows 在 Git Bash 裡跑，沒有 `python3` 就打 `python`。

安裝器裝的是**唯讀閘門**：在 `~/.gemini/config/hooks.json` 加一個 hook，從這個 skill 啟動 agy 時擋下所有工具呼叫，
你平常自己用 agy 不受影響。agy 的 `--sandbox` 擋不住讀檔，所以閘門沒裝好就一律不執行（exit 3），沒有略過的開關。
hook 本身壞掉時 agy 會照常執行工具而不報錯。每次執行都會先檢查閘門，但檢查過後才壞掉的情況抓不到。
移除：同一支腳本加 `--uninstall`。

## 使用

裝好後直接跟你的 agent 說「用 agy 看一下這兩個檔」。也可以自己跑：

```bash
AGY_MODEL=neon AGY_EFFORT=medium \
  bash ~/.claude/skills/agy-cowork/scripts/agy_review.sh '找出這個檔的邊界條件錯誤' "$PWD" "$PWD/a.py"
```

參數、模型選用表、怎麼讀結果見 [SKILL.md](SKILL.md)；報錯見 [references/troubleshooting.md](references/troubleshooting.md)。

## 使用前要知道

- **內容會送到模型供應商。** 憑證、不得離開本機的材料不要送。
- 閘門用放在 workspace 外的檔案驗證過，但沒有用「大量內容、誘導模型用工具」的情況做過壓力測試。
- 這個 skill 用你自己的登入執行原版 agy CLI，不讀取它的 token。2026-12 查證時，[Antigravity 條款](https://antigravity.google/terms)第 6 節
  允許從別的 agent 把它當工具呼叫；現行條款請自行確認。
- 完整輸出與每次呼叫的紀錄（`slots.csv`）留在 `reviews/`，裡面有你的程式碼片段，不進版控。
- 主要從 Claude Code 使用；其他 agent 應該也能用，但還沒逐一測過。
- 2026-12 用 agy 1.6.4 在 macOS、Windows 11 的 Git Bash＋PowerShell 7、WSL2 的 Ubuntu 24.04 測過，其他 Linux 發行版沒試過。

## 測試

```bash
bash tests/run_offline.sh                       # 用假的 agy：不用登入、不花額度、不碰你的設定（macOS、Linux 另需 jq，Windows 要有 pwsh）
pwsh -NoProfile -File tests/test_agy_review.ps1 # 只限 Windows：真的呼叫 agy（要先裝好閘門）
```

每次 push 到 `main` 和每個 pull request，GitHub Actions 都會在 Linux、macOS、Windows 跑 `run_offline.sh`。

`maintenance/` 是維護紀錄：介面陷阱與選型依據。使用時不需要看。

## 授權

[MIT](LICENSE)
