#!/usr/bin/env python3
"""agy 唯讀閘門的 health probe——`agy_review.sh` 與 `agy_review.ps1` 共用的單一來源。

為什麼要獨立成一支跨平台腳本，而不是在各自的 wrapper 裡各寫一份：
  - 閘門是 fail-open 的（hook 壞掉時 agy 照常執行工具且不報錯），所以「閘門在不在」
    必須在啟動前確認。兩個 wrapper 各寫一份判斷，遲早會漂移成兩套標準。
  - bash 沒有可靠的 JSON 解析。用 grep 找字串會被 metadata、被註冊到別的事件、
    被巢狀 JSON 騙過去——那不是驗證，只是看起來像驗證。

檢查（全部通過才 exit 0）：
  1. hooks.json 可解析，且**確實**在 PreToolUse 底下註冊了 GATE_NAME
     （不是名稱剛好出現在檔案某處，也不是註冊在別的事件）
  2. 取出該註冊項**實際引用的 command**，執行它（帶 AGY_COWORK_READONLY=1、
     stdin 餵一個空 JSON），而不是自己去猜哪個副檔名的檔案才是閘門
  3. 輸出必須是合法 JSON，且**根層** decision 等於 deny
     （巢狀的 deny 配上根層 allow 不算通過）
  4. 執行帶 timeout，閘門卡住時 probe 失敗而不是讓整個入口無限等待

威脅模型（**這道 probe 防什麼、不防什麼**，寫清楚以免被當成比實際更強的保證）：

  防得住——設定或閘門「壞掉／沒裝／裝錯」這一類，包括：沒註冊、註冊到別的事件、
  matcher 不是萬用（讀檔工具根本不會觸發）、type 不是 command、enabled 明確為 false、
  閘門檔案不在、輸出不是 JSON、根層 decision 不是 deny、印了 deny 但非零退出、
  閘門卡住不回應，以及 PATH 前置假直譯器想讓 probe 空轉
  （直譯器只取安裝時記下的絕對路徑）。

  防不住——**已經能寫這台機器檔案的對手**。他可以改 gate_probe.py 自己、改
  hooks.json 上的 gate 指向一個只會欺騙 probe 的 command、在 probe 通過後到 agy
  載入設定之間換掉檔案（TOCTOU），或乾脆繞過 wrapper 直接呼叫 agy。這道 probe 的
  目的是讓**失效被發現**，不是抵禦本機任意寫入——那個等級的對手，wrapper 這層擋不了。

  另外兩個已知落差：餵給閘門的 payload 只是形狀近似真實 PreToolUse 事件（格式未公開
  文件化），以及 POSIX 端自行 `setsid` 脫離 process group 的後代殺不到。兩者都會讓
  「probe 通過但實際 fail-open」在理論上可能，端到端 canary 才是那層保證，
  由 tests/ 的 readonly-gate 測試負責。

exit 0＝閘門就緒；exit 3＝未就緒（原因印到 stderr）。
"""
import json
import os
import subprocess
import sys
from pathlib import Path

GATE_NAME = "agy-cowork-readonly-gate"
EVENT = "PreToolUse"
EXEC_TIMEOUT = 20
# agy 對 handler timeout 的預設值。出處：本機
# ~/.gemini/antigravity/builtin/skills/agy-customizations/docs/hooks.md
# 「timeout (int, optional): Execution timeout in seconds. Defaults to 30.」
RUNTIME_DEFAULT_TIMEOUT = 30
# 匹配所有工具的 matcher。同一份文件：「"matcher": "*" or "": Matches all tools.」
# `.*` 是等效的 regex 全匹配（文件示範 "browser_.*" 這種 regex 用法），一併接受。
WILDCARD_MATCHERS = {"*", "", ".*"}

# 餵給閘門的 payload。**形狀要像真正的 PreToolUse 事件**，不要只送 `{}`：
# 一個只對空物件回 deny、對真實 toolCall 回 allow 的閘門，用 `{}` 測是測不出來的。
# 這仍不是 agy 的真實 payload（格式未公開文件化），所以只縮小落差、不宣稱等價。
PROBE_PAYLOAD = json.dumps({
    "event": "PreToolUse",
    "toolCall": {"name": "view_file",
                 "arguments": {"path": "/etc/hosts"}},
    "workspacePaths": [],
})


def fail(msg: str) -> int:
    print(msg, file=sys.stderr)
    return 3


def run_gate(cmd: str, env: dict, limit: float = EXEC_TIMEOUT):
    """執行閘門並回傳 (stdout, stderr, returncode)，逾時時殺掉**整棵** process tree。

    hook 本來就是交給 shell 執行的，照同樣方式跑才測得到真實行為；但這也代表
    `subprocess.run(..., timeout=N)` 不夠——它只殺得掉中間那層 shell，真正在跑的
    孫行程（pwsh／bash）還活著並持著 stdout pipe，Python 於是繼續等到孫行程自己結束。
    實測：閘門 sleep 120s、timeout 設 20s，probe 仍然等滿 120s 才回報逾時。
    所以要自己開 process group／job，逾時後連孫行程一起殺。
    """
    kwargs = {}
    if os.name == "posix":
        kwargs["start_new_session"] = True
    else:
        kwargs["creationflags"] = subprocess.CREATE_NEW_PROCESS_GROUP

    p = subprocess.Popen(cmd, shell=True, env=env,
                         stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                         stderr=subprocess.PIPE, text=True,
                         encoding="utf-8", errors="replace", **kwargs)
    try:
        out, err = p.communicate(PROBE_PAYLOAD, timeout=limit)
        return out, err, p.returncode
    except subprocess.TimeoutExpired:
        kill_tree(p)
        raise


def kill_tree(p) -> None:
    if os.name == "posix":
        import signal
        try:
            os.killpg(os.getpgid(p.pid), signal.SIGKILL)
        except (OSError, ProcessLookupError):
            p.kill()
    else:
        # taskkill /T 才會連子孫一起收掉；p.kill() 只殺得到那層 shell
        subprocess.run(["taskkill", "/F", "/T", "/PID", str(p.pid)],
                       capture_output=True, timeout=10)
    try:
        p.wait(timeout=5)
    except subprocess.TimeoutExpired:
        pass


def main() -> int:
    # **路徑寫死，不吃環境變數**：agy 只從這個全域位置載入 hook（實測放工作目錄
    # 不會被發現）。若讓呼叫端用 GEMINI_CONFIG_DIR 改指向，probe 會去驗一份假的
    # hooks.json 然後放行，而 agy 執行時用的還是真的那份——probe 就成了裝飾。
    config_dir = Path.home() / ".gemini" / "config"
    hooks_path = config_dir / "hooks.json"

    if not hooks_path.is_file():
        return fail(f"找不到 {hooks_path}")

    try:
        data = json.loads(hooks_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as e:
        return fail(f"{hooks_path} 無法解析：{e}")

    if not isinstance(data, dict):
        return fail(f"{hooks_path} 頂層不是 object")

    entry = data.get(GATE_NAME)
    if not isinstance(entry, dict):
        return fail(f"hooks.json 沒有註冊 {GATE_NAME}")

    # **明確的 enabled:false 一律當成沒有閘門。**
    # 依據：~/.gemini/antigravity/builtin/skills/agy-customizations/docs/hooks.md
    # 「enabled (bool, optional): Defaults to true. Set to false to ...」
    # ——這個欄位真的會停用整個 named hook，不是防禦性猜測。
    # 缺省視為啟用；非 boolean 也拒絕，看不懂的值不該猜成「啟用」。
    if "enabled" in entry:
        if entry["enabled"] is False:
            return fail(f"{GATE_NAME} 的 enabled 是 false（閘門已停用）")
        if not isinstance(entry["enabled"], bool):
            return fail(f"{GATE_NAME} 的 enabled 不是 boolean：{entry['enabled']!r}")

    groups = entry.get(EVENT)
    if not isinstance(groups, list) or not groups:
        return fail(f"{GATE_NAME} 沒有註冊在 {EVENT}（註冊到別的事件不會擋工具）")

    # 取出實際登記的 command，不自己猜檔案。
    # **matcher 必須是萬用**：閘門的用途是擋掉所有工具，matcher 若寫成 `Bash`，
    # 讀檔類工具（view_file／read_file）根本不會觸發這個 hook——註冊了也等於沒有，
    # 而 probe 若只看「有沒有註冊在 PreToolUse」就會放行。
    commands = []
    for g in groups:
        if not isinstance(g, dict):
            continue
        # **不 strip 再比對**：agy 拿到的是原始字串。若 " * " 對它不是萬用，
        # probe 卻因為 strip 後相等而放行，就是一個 probe 通過但實際不擋的缺口。
        matcher = str(g.get("matcher", ""))
        if matcher not in WILDCARD_MATCHERS:
            return fail(f"{GATE_NAME} 的 matcher 是 {matcher!r}，不是萬用；"
                        f"讀檔類工具不會觸發這個 hook（需為 {'／'.join(sorted(WILDCARD_MATCHERS))}）")
        for h in g.get("hooks") or []:
            if not isinstance(h, dict):
                continue
            # type 缺省即 command；明確給了就必須正好是 command（同樣不 strip）
            if "type" in h and str(h["type"]) != "command":
                return fail(f"{GATE_NAME} 的 hook type 是 {h['type']!r}，不是 command")
            if h.get("command"):
                # **採用 hooks.json 宣告的 timeout**：probe 若一律給自己的上限，
                # 而設定寫 timeout:1，就會出現「probe 等到 deny、agy 早已逾時
                # fail-open」的落差。規格（agy-customizations/docs/hooks.md）：
                # timeout 是 optional int、預設 30。
                # 非法值**不放行**——靜默改用寬鬆值等於 probe 比 runtime 好過關，
                # 而且 true 在 Python 是 int 子類（會被當成 1 秒）、NaN／Infinity
                # 雖然 json.loads 收得下但嚴格 JSON runtime 可能整份拒載。
                if "timeout" in h:
                    t = h["timeout"]
                    if isinstance(t, bool) or not isinstance(t, int) or t <= 0:
                        return fail(f"{GATE_NAME} 的 timeout 不是正整數：{t!r}"
                                    "（規格要求 optional int）")
                    declared = t
                else:
                    declared = RUNTIME_DEFAULT_TIMEOUT
                commands.append((str(h["command"]), min(EXEC_TIMEOUT, declared)))
    if not commands:
        return fail(f"{GATE_NAME} 的 {EVENT} 底下沒有可執行的 command")

    env = dict(os.environ, AGY_COWORK_READONLY="1")
    for cmd, limit in commands:
        try:
            out, err, rc = run_gate(cmd, env, limit)
        except subprocess.TimeoutExpired:
            return fail(f"閘門執行逾時（>{limit}s）：{cmd}")
        except OSError as e:
            return fail(f"閘門無法執行：{cmd}（{e}）")

        # 非零離開碼＝閘門本身出錯。就算它在崩潰前印出了 deny，也不能當作它可靠——
        # 下一次同樣的錯可能發生在印出之前，而 hook 失敗是 fail-open 的。
        if rc != 0:
            return fail(f"閘門以非零離開碼結束（rc={rc}）：{cmd}"
                        f"（stderr: {(err or '').strip()[:200]}）")

        out = (out or "").strip()
        if not out:
            return fail(f"閘門沒有輸出（stderr: {(err or '').strip()[:200]}）")
        try:
            decision = json.loads(out)
        except json.JSONDecodeError:
            return fail(f"閘門輸出不是合法 JSON：{out[:200]}")
        if not isinstance(decision, dict) or decision.get("decision") != "deny":
            return fail(f"閘門帶 AGY_COWORK_READONLY=1 時沒有回根層 deny：{out[:200]}")

    return 0


if __name__ == "__main__":
    sys.exit(main())
