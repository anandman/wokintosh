from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


class CollectorStagingTests(unittest.TestCase):
    def test_stages_macos_bundle_contents_resource_layout(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            products = root / "Products"
            resource = products / "CommandoreCore_CollectorResources.bundle/Contents/Resources/wokintosh_agent.py"
            resource.parent.mkdir(parents=True)
            resource.write_bytes(b"macOS bundle collector")
            target = root / "App.app/Contents/Resources/wokintosh_agent.py"
            result = subprocess.run(
                [sys.executable, str(ROOT / "script/stage_collector.py"), str(products), str(target)],
                capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(target.read_bytes(), b"macOS bundle collector")

    def test_stages_dependency_resource_into_an_app_with_spaces(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            products = root / "Build Products"
            resource = products / "CommandoreCore_CollectorResources.bundle/wokintosh_agent.py"
            resource.parent.mkdir(parents=True)
            resource.write_bytes(b"#!/usr/bin/env python3\nprint('fixture')\n")
            target = root / "A Test App.app/Contents/Resources/wokintosh_agent.py"
            result = subprocess.run(
                [sys.executable, str(ROOT / "script/stage_collector.py"), str(products), str(target)],
                capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(target.read_bytes(), b"#!/usr/bin/env python3\nprint('fixture')\n")

    def test_missing_dependency_resource_fails_without_replacing_existing_app_resource(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            target = root / "wokintosh_agent.py"
            target.write_bytes(b"existing candidate")
            result = subprocess.run(
                [sys.executable, str(ROOT / "script/stage_collector.py"), str(root / "missing"), str(target)],
                capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(target.read_bytes(), b"existing candidate")


if __name__ == "__main__":
    unittest.main()
