"""The `miao` search without ripgrep reads its query as plain text."""

import os
import subprocess
import tempfile
import unittest
import urllib.parse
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

    def test_titles_and_linked_folders_are_found_in_any_case_and_conflict_copies_are_not(self):
        with tempfile.TemporaryDirectory() as root:
            library = Path(root, "library")
            for folder in (library / ".miaoyan-conflicts", library / "Trash", Path(root, "elsewhere")):
                folder.mkdir(parents=True)
                (folder / "copy.md").write_text("Budget\n", encoding="utf-8")
            (library / "linked").symlink_to(Path(root, "elsewhere"))
            (library / "Budget 2026.md").write_text("numbers\n", encoding="utf-8")
            self.assertEqual(self.search(str(library), "budget").stdout, "Budget 2026.md\nlinked/copy.md:1:Budget\n")

    def test_a_title_is_encoded_without_python(self):
        text = "预算 a/b'\"\\&?#%~._-é"
        source = CLI.read_text("utf-8")
        body = source[source.index("urlencode() {") : source.index("# Every note, linked")]
        done = subprocess.run(["/bin/bash", "-c", body + '\nurlencode "$1"', "x", text], capture_output=True, text=True)
        self.assertEqual(done.stdout.strip(), urllib.parse.quote(text, safe=""))


if __name__ == "__main__":
    unittest.main()
