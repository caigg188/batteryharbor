"""The device table is data, so its mistakes must fail the build rather than a device.

These drive the generator's own validation through its CLI. The first draft of the table cited
seven replay fixtures that did not exist -- the citations looked like evidence but pointed at
nothing, which is exactly the failure mode a review cannot catch by reading.
"""

import pathlib
import re
import shutil
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
GENERATOR = ROOT / "scripts" / "device_registry.py"


class DeviceRegistryGeneratorTests(unittest.TestCase):
    def setUp(self):
        self.tmp = pathlib.Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp, ignore_errors=True)
        shutil.copytree(ROOT / "Devices", self.tmp / "Devices")
        # Recreate the real test names, so a citation resolves exactly as it would in the
        # repository without copying the whole test target.
        names = []
        for source in (ROOT / "tests").rglob("*.swift"):
            names += re.findall(r"\bfunc (test[A-Za-z0-9_]*)", source.read_text(encoding="utf-8"))
        (self.tmp / "tests").mkdir()
        (self.tmp / "tests" / "Fixtures.swift").write_text(
            "\n".join(f"func {name}() {{}}" for name in names) + "\n")
        (self.tmp / "scripts").mkdir(exist_ok=True)
        shutil.copy(GENERATOR, self.tmp / "scripts" / "device_registry.py")
        (self.tmp / "Sources/BatteryHarborCore/Registry").mkdir(parents=True)

    def generator(self):
        return subprocess.run(["python3", str(self.tmp / "scripts" / "device_registry.py"), "--check"],
                              capture_output=True, text=True)

    def rewrite(self, name, old, new):
        target = self.tmp / "Devices" / name
        text = target.read_text()
        self.assertIn(old, text, f"{name} does not contain the text this test rewrites")
        target.write_text(text.replace(old, new, 1))

    def test_a_citation_to_a_missing_test_fails(self):
        self.rewrite("logitech.devices", "test:testLogitechBattery", "test:testImaginary")
        result = self.generator()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("testImaginary", result.stderr)
        self.assertIn("does not exist", result.stderr)

    def test_an_unknown_key_fails_with_a_suggestion(self):
        self.rewrite("logitech.devices", "MatchUsagePage", "MatchUsagePg")
        result = self.generator()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("unknown key", result.stderr)

    def test_a_rule_without_an_id_or_product_fails(self):
        self.rewrite("logitech.devices", "MatchUsb               = 046d:*\n", "")
        result = self.generator()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("match", result.stderr.lower())

    def test_a_peer_pointing_nowhere_fails(self):
        self.rewrite("asus.devices", "Peer                   = asus.omni.keyboard",
                     "Peer                   = asus.missing")
        result = self.generator()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("asus.missing", result.stderr)

    def test_two_rules_can_not_disagree_on_protocol_for_the_same_device(self):
        # A second record for an ID that already has one, with a different protocol: the
        # winner would be decided by tie-break order rather than evidence.
        duplicated = """
[compx.duplicate]
MatchUsb               = 3554:f508
Protocol               = qhw
Name                   = Duplicate
Category               = Mouse
Verified               = code:test
"""
        (self.tmp / "Devices" / "compx.devices").write_text(
            (self.tmp / "Devices" / "compx.devices").read_text() + duplicated)
        result = self.generator()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("ambiguous", result.stderr)


if __name__ == "__main__":
    unittest.main()