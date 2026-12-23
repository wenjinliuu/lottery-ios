import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


class APIConfigTests(unittest.TestCase):
    def run_generator(self, key="", team=""):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        (root / "Scripts").mkdir()
        (root / "LotteryWallet/Data/V2").mkdir(parents=True)
        script = Path(__file__).resolve().parents[1] / "Scripts/write-api-config.py"
        shutil.copyfile(script, root / "Scripts/write-api-config.py")
        env = {**os.environ, "APP_RUNTIME_API_KEY": key, "DEVELOPMENT_TEAM": team}
        result = subprocess.run([sys.executable, str(root / "Scripts/write-api-config.py")],
                                env=env, capture_output=True, text=True)
        return result, root / "LotteryWallet/Data/V2/GeneratedLotteryReadKey.swift"

    def test_archive_without_key_is_blocked(self):
        result, target = self.run_generator(team="TESTTEAM")
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(target.exists())
        self.assertIn("LOTTERY_READ_API_KEY", result.stderr)

    def test_test_build_without_key_can_use_fallback(self):
        result, target = self.run_generator()
        self.assertEqual(result.returncode, 0)
        self.assertIn("static let value: String? = nil", target.read_text())

    def test_archive_key_is_embedded_but_not_logged(self):
        key = "unit-test-only-read-key-not-for-production"
        result, target = self.run_generator(key=key, team="TESTTEAM")
        self.assertEqual(result.returncode, 0)
        self.assertIn(key, target.read_text())
        self.assertNotIn(key, result.stdout + result.stderr)
        self.assertEqual(target.stat().st_mode & 0o777, 0o600)

    def test_invalid_header_characters_and_short_keys_are_rejected(self):
        for key in ["short", "a" * 32 + "\nInjected: header", "a" * 129]:
            result, target = self.run_generator(key=key)
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse(target.exists())

    def test_copied_secret_whitespace_is_normalized(self):
        key = "unit-test-only-read-key-not-for-production"
        result, target = self.run_generator(key=" \n" + key + "\n", team="TESTTEAM")
        self.assertEqual(result.returncode, 0)
        self.assertIn('static let value: String? = "' + key + '"', target.read_text())
        self.assertNotIn(key, result.stdout + result.stderr)


class ReleaseHygieneTests(unittest.TestCase):
    """确保 Release 编译产物不含任何调试开关、示例假数据、启动参数分支或描述文件读取。"""

    @staticmethod
    def _release_lines(source: str) -> list[tuple[int, str]]:
        """剥离 #if DEBUG（含 && ...）分支，只保留 Release 构建真正编译的代码行。"""
        stack: list[tuple[bool, bool]] = []  # (is_debug_if, active_in_release)
        kept: list[tuple[int, str]] = []
        for lineno, raw in enumerate(source.splitlines(), 1):
            stripped = raw.strip()
            if stripped.startswith("#if "):
                cond = stripped[4:].strip()
                is_debug = "DEBUG" in cond
                parent_active = all(active for _, active in stack)
                stack.append((is_debug, parent_active and not is_debug))
                continue
            if stripped.startswith("#else"):
                is_debug, _ = stack.pop()
                parent_active = all(active for _, active in stack)
                stack.append((is_debug, parent_active and is_debug))
                continue
            if stripped.startswith("#endif"):
                stack.pop()
                continue
            if all(active for _, active in stack):
                # 去掉整行注释，避免文档注释里的说明触发误报
                if stripped.startswith("//"):
                    continue
                kept.append((lineno, raw))
        return kept

    def test_release_sources_contain_no_debug_demo_or_profile_hooks(self):
        root = Path(__file__).resolve().parents[1]
        forbidden = [
            "ProcessInfo",
            "embedded.mobileprovision",
            "mobileprovision",
            "DemoDataset",
            "--demo-data",
            "--store-",
            "DEMO_SCAN_",
            "JAR_PREVIEW_HITS",
            "debugVision",
            "识别调试图",
            "ScanDebugOverlay",
            "随机填充",
            "fillRandomSelection",
            "randomDigits",
            "StoreKit",
            "WKWebView",
            "SFSafariViewController",
            "beian.miit.gov.cn",
            "沪ICP备",
            "icpFiling",
            "icpLookupURL",
        ]
        hits: list[str] = []
        for folder in ("LotteryWallet", "DrawNotificationService"):
            for swift_file in sorted((root / folder).rglob("*.swift")):
                rel = swift_file.relative_to(root)
                for lineno, line in self._release_lines(swift_file.read_text(encoding="utf-8")):
                    code_part = line.split("//", 1)[0]
                    for token in forbidden:
                        if token in code_part:
                            hits.append(f"{rel}:{lineno}: contains '{token}'")
        self.assertEqual(hits, [], "Release build leaked forbidden tokens:\n" + "\n".join(hits))
