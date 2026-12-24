"""The `miao` search without ripgrep reads its query as plain text."""

import os
import subprocess
import tempfile
import unittest
from pathlib import Path

CLI = Path(__file__).resolve().parent / "miaoyan"


class SearchFallback(unittest.TestCase):
    def search(self, library: str, query: str) -> subprocess.CompletedProcess:
        # The system folders alone, so an installed rg is not found.
        env = {"PATH": "/usr/bin:/bin", "HOME": library, "MIAOYAN_PATH": library}
        self.assertFalse(any(os.path.exists(f"{folder}/rg") for folder in ("/usr/bin", "/bin")))
        return subprocess.run(["/bin/bash", str(CLI), "search", query], env=env, capture_output=True, text=True)

    def test_a_query_is_text_and_not_a_pattern(self):
        with tempfile.TemporaryDirectory() as library:
            Path(library, "a.md").write_text("version 1.2\nversion 1x2\n- [x] done\n", encoding="utf-8")
            self.assertEqual(self.search(library, "1.2").stdout, "a.md:1:version 1.2\n")
            self.assertEqual(self.search(library, "[x]").stdout, "a.md:3:- [x] done\n")
            self.assertEqual(self.search(library, "1y2").returncode, 1)


if __name__ == "__main__":
    unittest.main()
