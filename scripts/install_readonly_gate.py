#!/usr/bin/env python3
"""把 agy-cowork 唯讀閘門裝進 agy 的全域 hook 設定——**兩平台共用的單一入口**。

取代原本只有 Windows 的 install_readonly_gate.ps1。用 Python 寫是因為這支腳本的
工作幾乎全是 JSON 讀改寫，而那正是 PowerShell 版踩過雷的地方（引號、路徑空格）。

agy 只從全域位置載入 hooks（實測放工作目錄 `.agents/hooks.json` 不會被發現，
log 顯示 `loaded 0 named hooks from 0 files`），所以閘門必須裝在全域，
再由環境變數把作用範圍限縮回 wrapper 啟動的 session。

冪等：重複執行只覆寫自己那一個 named hook，其他 hook 原樣保留。
執行前會備份既有 hooks.json。

用法：
    python3 install_readonly_gate.py            # 安裝／更新
    python3 install_readonly_gate.py --uninstall
    python3 install_readonly_gate.py --check    # 只報告狀態，不改動
"""
import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HOOK_NAME = "agy-cowork-readonly-gate"
EVENT = "PreToolUse"
SCRIPT_DIR = Path(__file__).resolve().parent
CONFIG_DIR = Path.home() / ".gemini" / "config"
# hooks.json 是連結時（dotfiles 管理工具常這樣做）改它指的那個檔，連結留著。
# 一開始就固定目標：讀、備份、寫入都是同一個檔，中途連結被改指向也不會蓋到別的檔。
HOOKS_PATH = (CONFIG_DIR / "hooks.json").resolve()


MIN_PY_CHECK = "import sys; sys.exit(sys.version_info < (3, 9))"


def record_interpreter() -> None:
    """還沒有直譯器紀錄時，記下使用者拿來跑安裝的這一支；已有而且能用（3.9 以上）的就不動。

    只在安裝時寫：這是使用者親手指定的，不是從 PATH 猜的。閘門與 probe 之後都只認這個絕對路徑。
    """
    record = os.path.join(os.path.expanduser("~"), ".claude", ".python-interpreter")
    try:
        with open(record, encoding="utf-8") as fh:
            cand = fh.readline().strip()
        if os.path.isabs(cand) and subprocess.run(
                [cand, "-c", MIN_PY_CHECK], capture_output=True, timeout=30).returncode == 0:
            return
    except (OSError, ValueError, subprocess.SubprocessError):
        pass
    if sys.version_info < (3, 9):
        raise SystemExit("ERROR: 需要 Python 3.9 以上，目前是 %s" % sys.version.split()[0])
    if sys.prefix != sys.base_prefix:
        raise SystemExit("ERROR: 請用系統的 python 執行安裝，不要用虛擬環境的（環境刪掉後閘門就跑不起來）")
    if not sys.executable:
        raise SystemExit("ERROR: 查不到目前這支 python 的路徑")
    os.makedirs(os.path.dirname(record), exist_ok=True)
    tmp = "%s.%d.tmp" % (record, os.getpid())
    with open(tmp, "w", encoding="utf-8") as fh:
        fh.write(sys.executable + "\n")
    os.replace(tmp, record)
    print("已記下 python 直譯器：%s（%s）" % (sys.executable, record))


def gate_source() -> Path:
    """依平台選閘門腳本。兩者行為等價，差別只在直譯器。"""
    name = "agy_readonly_gate.ps1" if sys.platform == "win32" else "agy_readonly_gate.sh"
    p = SCRIPT_DIR / name
    if not p.is_file():
        sys.exit(f"ERROR: 找不到閘門腳本 {p}")
    return p


def build_command(target: Path) -> str:
    # Windows 不加引號：agy 經 cmd /c 執行，引號會原樣傳給 pwsh 而找不到腳本
    # （maintenance/interface-notes.md「Hook」）。路徑含空白時 main() 會先拒絕。
    if sys.platform == "win32":
        return f'pwsh -NoProfile -NonInteractive -File {target}'
    return f'bash "{target}"'


def load_hooks() -> dict:
    if not HOOKS_PATH.is_file():
        return {}
    try:
        data = json.loads(HOOKS_PATH.read_text(encoding="utf-8"))
    except json.JSONDecodeError as e:
        sys.exit(f"ERROR: 既有 hooks.json 不是合法 JSON，拒絕覆寫：{HOOKS_PATH}（{e}）")
    if not isinstance(data, dict):
        sys.exit(f"ERROR: 既有 hooks.json 頂層不是 object，拒絕覆寫：{HOOKS_PATH}")
    return data


def _copy_private(src, dst) -> None:
    """備份一律只給本人讀寫（0600），不會比原檔寬。"""
    with open(src, "rb") as fh:
        content = fh.read()
    with os.fdopen(os.open(dst, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as fh:
        fh.write(content)


def _free_name(path: Path) -> Path:
    """同一秒內連跑兩次時，備份檔名不能撞在一起。"""
    n, candidate = 0, path
    while candidate.exists():
        n += 1
        candidate = path.with_name(f"{path.name}_{n}")
    return candidate


def save_hooks(data: dict) -> None:
    path = HOOKS_PATH
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.is_file():
        stamp = time.strftime("%Y%m%d_%H%M%S")
        _copy_private(path, _free_name(path.with_name(f"{path.name}.bak.{stamp}")))
    # mkstemp 建出來就是 0600（只給本人讀寫），不會比原檔寬
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=".hooks.json.", suffix=".tmp")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write(json.dumps(data, indent=2, ensure_ascii=False) + "\n")
        os.replace(tmp, path)
    except BaseException:
        os.unlink(tmp)
        raise


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--uninstall", action="store_true")
    ap.add_argument("--check", action="store_true")
    args = ap.parse_args()

    data = load_hooks()

    if args.check:
        entry = data.get(HOOK_NAME)
        if not isinstance(entry, dict) or not entry.get(EVENT):
            print(f"NOT INSTALLED: {HOOKS_PATH} 沒有 {HOOK_NAME} 的 {EVENT} 註冊")
            return 1
        print(f"INSTALLED: {HOOK_NAME}")
        print(f"  hooks.json: {HOOKS_PATH}")
        for g in entry[EVENT]:
            for h in g.get("hooks", []):
                print(f"  matcher={g.get('matcher')!r} command={h.get('command')}")
        print("  （這只看註冊；閘門是否真的會 deny 由 gate_probe.py 驗）")
        return 0

    if args.uninstall:
        if HOOK_NAME not in data:
            print(f"未安裝，無需移除：{HOOK_NAME}")
            return 0
        data.pop(HOOK_NAME)
        save_hooks(data)
        target = CONFIG_DIR / gate_source().name
        if target.is_file():
            target.unlink()
        print(f"uninstalled: {HOOK_NAME}")
        return 0

    src = gate_source()
    target = CONFIG_DIR / src.name
    if len(str(target).split()) != 1 or (sys.platform == "win32" and set(str(target)) & set("&|<>^%!")):
        sys.exit(f"ERROR: 閘門路徑含空白或 cmd 的特殊字元，hook 的執行方式無法處理：{target}")

    record_interpreter()
    CONFIG_DIR.mkdir(parents=True, exist_ok=True)
    shutil.copy2(src, target)
    if sys.platform != "win32":
        target.chmod(0o755)

    # 只覆寫自己這一個 named hook，其他原樣保留
    data[HOOK_NAME] = {
        EVENT: [{
            "matcher": "*",
            "hooks": [{
                "type": "command",
                "command": build_command(target),
                "timeout": 15,
            }],
        }]
    }
    save_hooks(data)
    print(f"installed: {HOOK_NAME} -> {target}")
    print(f"hooks.json: {HOOKS_PATH}")
    print("下一步：跑 gate_probe.py 確認閘門真的會 deny（註冊成功不等於有效）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
