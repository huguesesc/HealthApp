import pathlib
import subprocess
import sys
import tempfile
import unittest

from scripts import nell_ai_secret_check as scanner

class SecretScanTests(unittest.TestCase):
    def git(self, directory, *args):
        return subprocess.check_output(["git", "-C", str(directory), *args],
                                       stderr=subprocess.DEVNULL)

    def test_patterns_and_safe_text(self):
        token = b"sk-" + b"proj-" + b"A" * 40
        self.assertIn("openai-project", scanner.match_kinds(token))
        self.assertEqual(scanner.match_kinds(b"meal, training, or health notes"), [])
        self.assertIn("private-key", scanner.match_kinds(b"-----BEGIN " + b"PRIVATE KEY-----"))

    def test_deleted_credential_in_history_is_found_without_printing_it(self):
        with tempfile.TemporaryDirectory() as name:
            directory = pathlib.Path(name)
            self.git(directory, "init")
            self.git(directory, "config", "user.email", "test@example.invalid")
            self.git(directory, "config", "user.name", "Synthetic test")
            token = "sk-" + "proj-" + "A" * 40
            path = directory / "fixture.txt"
            path.write_text(token, encoding="utf-8")
            self.git(directory, "add", "fixture.txt")
            self.git(directory, "commit", "-m", "Synthetic credential fixture")
            path.write_text("removed", encoding="utf-8")
            self.git(directory, "commit", "-am", "Remove synthetic fixture")
            current = subprocess.run([sys.executable, scanner.__file__], cwd=directory,
                                     capture_output=True, text=True)
            self.assertEqual(current.returncode, 0)
            history = subprocess.run([sys.executable, scanner.__file__, "--history"],
                                     cwd=directory, capture_output=True, text=True)
            self.assertEqual(history.returncode, 1)
            self.assertIn("blob:", history.stdout)
            self.assertNotIn(token, history.stdout + history.stderr)

    def test_clean_history_passes(self):
        with tempfile.TemporaryDirectory() as name:
            directory = pathlib.Path(name)
            self.git(directory, "init")
            self.git(directory, "config", "user.email", "test@example.invalid")
            self.git(directory, "config", "user.name", "Synthetic test")
            (directory / "fixture.txt").write_text("ordinary text", encoding="utf-8")
            self.git(directory, "add", "fixture.txt")
            self.git(directory, "commit", "-m", "Clean fixture")
            result = subprocess.run([sys.executable, scanner.__file__, "--history"],
                                    cwd=directory, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stdout)
            self.assertIn("Reachable Git blobs", result.stdout)

if __name__ == "__main__":
    unittest.main()
