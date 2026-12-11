import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


class UpdateManifestTest(unittest.TestCase):
    def test_refreshes_release_notes_url_alongside_the_download_url(self):
        repo = Path(__file__).resolve().parents[2]
        release_root = "https://github.com/caigg188/batteryharbor/releases"
        with tempfile.TemporaryDirectory() as directory:
            manifest = Path(directory) / "stable.json"
            manifest.write_text(json.dumps({"notes": {"url": f"{release_root}/tag/v0.9.4"}}))
            archive = Path(directory) / "BatteryHarbor-0.9.5.zip"
            archive.write_bytes(b"fixture")
            subprocess.run([
                sys.executable, str(repo / "scripts/update_update_manifest.py"),
                "--channel", "stable", "--version", "0.9.5", "--build", "35",
                "--zip", str(archive), "--manifest", str(manifest), "--notes-title", "0.9.5",
            ], check=True, capture_output=True)
            updated = json.loads(manifest.read_text())

        self.assertEqual(updated["notes"]["url"], f"{release_root}/tag/v0.9.5")
        self.assertEqual(updated["download"]["url"], f"{release_root}/download/v0.9.5/{archive.name}")
