"""resolve_model.py 的單元測試（不連網）。執行：python3 -m unittest discover -s tests -p 'test_*.py'"""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from resolve_model import ResolveError, parse_catalog, resolve  # noqa: E402

CATALOG = parse_catalog("""Fetching available models...
gemini-3.8-flash-high\tGemini 3.8 Flash (High)
gemini-4-neon-low\tGemini Neon (Low)
gemini-4-neon-medium\tGemini Neon (Medium)
gemini-4-neon-high\tGemini Neon (High)
gemini-4-carbon-medium\tGemini Carbon (Medium)
gemini-helium-medium\tGemini Helium (Medium)
gemini-4-hydrogen-low\tGemini Hydrogen (Low)
gemini-4-hydrogen-high\tGemini Hydrogen (High)
gemini-pro-orchestrator-neon\tOrchestrator (Neon)
claude-opus-5-5-high\tClaude Opus 5.5 (High)
claude-opus-5-10-high\tClaude Opus 5.10 (High)
""")


class Resolve(unittest.TestCase):
    def ok(self, expected, **kw):
        self.assertEqual(resolve(CATALOG, **kw)[0], expected)

    def err(self, cls, **kw):
        with self.assertRaises(ResolveError) as c:
            resolve(CATALOG, **kw)
        self.assertEqual(c.exception.cls, cls)

    def test_defaults(self):
        self.assertEqual(resolve(CATALOG), ("gemini-4-neon-medium", "medium", 600))
        self.ok("gemini-helium-medium", model="helium")
        self.ok("gemini-4-neon-high", effort="high")

    def test_case_and_space(self):
        self.ok("gemini-4-neon-high", model=" NEON ", effort="High")
        self.ok("gemini-4-neon-high", model="GEMINI-4-NEON-HIGH")

    def test_full_id(self):
        self.ok("gemini-4-neon-high", model="gemini-4-neon", effort="high")
        self.ok("gemini-3.8-flash-high", model="flash", effort="high")
        self.err("model-effort-mismatch", model="gemini-4-neon-high", effort="low")

    def test_version_compares_numerically(self):
        self.ok("claude-opus-5-10-high", model="opus", effort="high")

    def test_newest_version_only(self):
        # 最新版沒有的檔位要報錯，不能退回舊版本
        cat = dict(CATALOG, **parse_catalog("gemini-5-neon-low\tX"))
        self.assertEqual(resolve(cat, "neon", "low")[0], "gemini-5-neon-low")
        with self.assertRaises(ResolveError):
            resolve(cat, "neon", "high")

    def test_orchestrator_is_not_a_family(self):
        self.err("invalid-model", model="orchestrator")
        self.err("invalid-model", model="gemini-pro-orchestrator")

    def test_not_in_catalog(self):
        self.err("invalid-model", model="argon")
        self.err("invalid-model", model="gemini-4-argon-high")
        self.err("invalid-effort", model="carbon", effort="xhigh")
        self.err("invalid-effort", model="neon", effort="ultra")

    def test_timeout(self):
        self.assertEqual(resolve(CATALOG, "carbon")[2], 1200)
        self.assertEqual(resolve(CATALOG, "hydrogen", "low")[2], 120)


if __name__ == "__main__":
    unittest.main()
