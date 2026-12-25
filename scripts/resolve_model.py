#!/usr/bin/env python3
"""把 AGY_MODEL × AGY_EFFORT 解析成 agy 目錄裡實際存在的 model id。兩個 backend 共用這一支。

用法：resolve_model.py <agy 執行檔> [--model M] [--effort E]
輸出一行（tab 分隔），一律 exit 0：
  OK\t<model id>\t<effort>\t<預設逾時秒數>
  ERR\t<錯誤類別>\t<訊息>

- M 可以是家族名（neon、helium…，只有英文字母）或完整 id（gemini-4-neon，檔位字尾可省）。
  家族名挑目錄裡版本最大的那一個；那個版本沒有要求的檔位就報錯，不退回舊版本。
- **所有結果都要在目錄裡查得到才放行**：agy 對不認得的 id 會靜默改用別的模型，不報錯。
- 兩個都沒給：neon × medium。只給家族：medium。
- 沒有檔位字尾的 id（orchestrator 那類組合）不支援。
"""
import argparse
import re
import subprocess
import sys

DEFAULT_FAMILY = "neon"
DEFAULT_EFFORT = "medium"
EFFORTS = ("none", "minimal", "low", "medium", "high", "xhigh", "max")
ID_RE = re.compile(r"^([a-z][a-z0-9.-]*)-(%s)$" % "|".join(EFFORTS))
# 逾時是設計值：low／medium 依 slots.csv 實績（neon×medium 最長 450 秒），
# high 以上照 Artificial Analysis 的每任務時間比例放大。carbon 每一檔都慢，統一給到上限。
TIMEOUTS = {"none": 120, "minimal": 120, "low": 120, "medium": 600, "high": 900, "xhigh": 1200, "max": 1200}
SLOW_FAMILIES = {"carbon": 1200}


class ResolveError(Exception):
    def __init__(self, cls, msg):
        super().__init__(msg)
        self.cls = cls


def parse_catalog(text):
    """agy models 的輸出 → {完整 id: (去掉檔位的 base, effort)}；標題列等不像 id 的行略過。"""
    out = {}
    for line in text.splitlines():
        token = line.split()[0] if line.split() else ""
        m = ID_RE.match(token)
        if m:
            out[token] = (m.group(1), m.group(2))
    return out


def family_of(base):
    """gemini-4-neon → ("neon", (4,))；claude-opus-5-5 → ("opus", (5, 5))。

    去掉供應商名稱後剛好剩一個英文字才算家族：orchestrator 那類組合（多個字）不是。
    """
    words, version = [], []
    for part in base.split("-")[1:]:
        if re.fullmatch(r"\d+(\.\d+)*", part):
            version += [int(x) for x in part.split(".")]
        else:
            words.append(part)
    if len(words) != 1 or not words[0].isalpha():
        return None, ()
    return words[0], tuple(version)


def resolve(catalog, model="", effort=""):
    model, effort = model.strip().lower(), effort.strip().lower()
    if effort and effort not in EFFORTS:
        raise ResolveError("invalid-effort", "不合法的 effort '%s'（合法值：%s）" % (effort, "|".join(EFFORTS)))
    model = model or DEFAULT_FAMILY

    families = {}
    for base, _ in catalog.values():
        name, version = family_of(base)
        if name:
            families.setdefault(name, set()).add((version, base))

    if model.isalpha():
        if model not in families:
            raise ResolveError("invalid-model", "agy 目錄裡沒有 '%s' 家族（可用：%s）" % (
                model, "、".join(sorted(families))))
        base = max(families[model])[1]
    else:
        m = ID_RE.match(model)
        base, tier = (m.group(1), m.group(2)) if m else (model, "")
        if tier and effort and tier != effort:
            raise ResolveError("model-effort-mismatch", "model '%s' 的檔位是 '%s'，但 effort 給 '%s'；只傳其中一個" % (
                model, tier, effort))
        effort = effort or tier

    effort = effort or DEFAULT_EFFORT
    available = [e for e in EFFORTS if "%s-%s" % (base, e) in catalog]
    if not available:
        raise ResolveError("invalid-model", "agy 目錄裡沒有 '%s' 的任何檔位（可用家族：%s）" % (base, "、".join(sorted(families))))
    if effort not in available:
        raise ResolveError("invalid-effort", "'%s' 沒有 '%s' 檔位（可用：%s）" % (base, effort, "|".join(available)))
    timeout = SLOW_FAMILIES.get(family_of(base)[0], TIMEOUTS[effort])
    return "%s-%s" % (base, effort), effort, timeout


def load_catalog(agy):
    """取目錄；網路偶發失敗重試一次，仍失敗就報錯停下（不猜 id）。"""
    why = ""
    for _ in range(2):
        try:
            p = subprocess.run([agy, "models"], stdin=subprocess.DEVNULL, capture_output=True, timeout=30)
        except (OSError, subprocess.TimeoutExpired) as e:
            why = str(e)
            continue
        catalog = parse_catalog(p.stdout.decode("utf-8", "replace"))
        if p.returncode == 0 and catalog:
            return catalog
        why = "exit=%s %s" % (p.returncode, p.stderr.decode("utf-8", "replace").strip())
    raise ResolveError("model-catalog-unavailable", "agy models 取不到模型目錄：%s" % why)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("agy")
    ap.add_argument("--model", default="")
    ap.add_argument("--effort", default="")
    a = ap.parse_args()
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", newline="\n")
    try:
        print("OK\t%s\t%s\t%d" % resolve(load_catalog(a.agy), a.model, a.effort))
    except ResolveError as e:
        print("ERR\t%s\t%s" % (e.cls, re.sub(r"\s+", " ", str(e))))


if __name__ == "__main__":
    main()
