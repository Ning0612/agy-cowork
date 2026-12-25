"""install_readonly_gate.py 記錄直譯器的測試（用假的家目錄，不碰真的設定）。執行：python3 tests/test_install_gate.py"""
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import install_readonly_gate as gate  # noqa: E402

record_interpreter = gate.record_interpreter


class Record(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        env = mock.patch.dict(os.environ, HOME=self.tmp.name, USERPROFILE=self.tmp.name)
        env.start()
        self.addCleanup(env.stop)
        prefix = mock.patch.object(sys, "prefix", sys.base_prefix)
        prefix.start()
        self.addCleanup(prefix.stop)
        self.record = Path(self.tmp.name) / ".claude" / ".python-interpreter"

    def read(self):
        return self.record.read_text(encoding="utf-8").strip()

    def write(self, text):
        self.record.parent.mkdir(exist_ok=True)
        self.record.write_text(text + "\n", encoding="utf-8")

    def test_first_install_records_current(self):
        record_interpreter()
        self.assertEqual(self.read(), sys.executable)

    def test_venv_refused(self):
        with mock.patch.object(sys, "prefix", "/some/venv"), self.assertRaises(SystemExit):
            record_interpreter()
        self.assertFalse(self.record.exists())

    def test_working_record_kept(self):
        other = Path(self.tmp.name) / "otherpython"
        try:
            other.symlink_to(sys.executable)
        except OSError:
            self.skipTest("這台不能建 symlink")
        self.write(str(other))
        record_interpreter()
        self.assertEqual(self.read(), str(other))

    def test_broken_record_replaced(self):
        for bad in ("python3", str(Path(self.tmp.name) / "gone"), ""):
            with self.subTest(bad=bad):
                self.write(bad)
                record_interpreter()
                self.assertEqual(self.read(), sys.executable)


class SaveHooks(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.dir = Path(self.tmp.name) / "config"
        self.dir.mkdir()
        self.path = self.dir / "hooks.json"
        patch = mock.patch.multiple(gate, CONFIG_DIR=self.dir, HOOKS_PATH=self.path)
        patch.start()
        self.addCleanup(patch.stop)

    @unittest.skipIf(sys.platform == "win32", "Windows 不看 POSIX 權限位元")
    def test_private_after_write(self):
        self.path.write_text("{}", encoding="utf-8")
        self.path.chmod(0o660)
        gate.save_hooks({"a": 1})
        for p in (self.path, *self.dir.glob("hooks.json.bak.*")):
            self.assertEqual(p.stat().st_mode & 0o777, 0o600, p.name)

    def test_symlink_kept(self):
        real = Path(self.tmp.name) / "dotfiles.json"
        real.write_text("{}", encoding="utf-8")
        try:
            self.path.symlink_to(real)
        except OSError:
            self.skipTest("這台不能建 symlink")
        # 模組載入時就把連結解析成目標；這裡照做一次
        with mock.patch.object(gate, "HOOKS_PATH", self.path.resolve()):
            gate.save_hooks({"a": 1})
        self.assertTrue(self.path.is_symlink())
        self.assertEqual(json.loads(real.read_text(encoding="utf-8")), {"a": 1})

    def test_windows_command_unquoted(self):
        with mock.patch.object(sys, "platform", "win32"):
            self.assertNotIn('"', gate.build_command(Path("C:/x/gate.ps1")))


if __name__ == "__main__":
    unittest.main()
