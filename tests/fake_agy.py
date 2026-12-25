"""假的 agy，給 run_offline.sh 在 Windows 上跑 test_agy_review.ps1 用。不連線、不呼叫工具。

只實作 agy_review.ps1 用到的部分：--version、models、stream-json 的一問一答。
"""
import json
import sys

args = sys.argv[1:]
sys.stdout.reconfigure(encoding="utf-8", newline="\n")

if "--version" in args:
    print("0.0.0-fake")
elif args[:1] == ["models"]:
    print("Fetching available models...")
    for family in ("gemini-4-neon", "gemini-helium", "gemini-4-hydrogen"):
        for effort in ("low", "medium", "high", "xhigh"):
            print(f"{family}-{effort}\tX")
else:
    # 照位元組讀再解 UTF-8：wrapper 若用錯編碼送出，下面找不到中文，測試就會紅
    prompt = json.loads(sys.stdin.buffer.readline().decode("utf-8"))["message"]["content"]
    reply = "OK"
    if "AGY_SMOKE_OK" in prompt:
        reply = "AGY_SMOKE_OK"
    elif "中文正體" in prompt:
        reply = prompt[prompt.index("中文正體"):].splitlines()[0]
    elif "FAKE_REPLY_INSUFFICIENT_PLAIN" in prompt:
        reply = "INSUFFICIENT_CONTENT: missing file b.py"
    elif "FAKE_REPLY_INSUFFICIENT_BOLD" in prompt:
        reply = "I looked at it.\n\n1. **INSUFFICIENT_CONTENT：** missing file b.py"
    elif "FAKE_REPLY_INSUFFICIENT_LONG" in prompt:
        reply = "INSUFFICIENT_CONTENT: missing file b.py\n" + "a" * 200000
    elif "FAKE_REPLY_INSUFFICIENT_QUOTE" in prompt:
        reply = "> INSUFFICIENT_CONTENT: quoted from the file\n\nNo issues found."
    elif "FAKE_REPLY_INSUFFICIENT_SPLIT" in prompt:
        reply = "INSUFFICIENT_CONTENT\n: is the marker name. No issues found."
    elif "FAKE_REPLY_INSUFFICIENT_MENTION" in prompt:
        reply = "I did not need the INSUFFICIENT_CONTENT: marker. No issues found."
    # 真的 agy 也是把 --model 原樣抄在 init 事件裡
    model = args[args.index("--model") + 1] if "--model" in args else None
    print(json.dumps({"event": "init", **({"model": model} if model else {})}))
    print(json.dumps({"event": "result", "result": {"status": "SUCCESS", "response": reply}}, ensure_ascii=False))
