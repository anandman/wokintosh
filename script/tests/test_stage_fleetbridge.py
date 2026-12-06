import importlib.util
import json
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


class RuntimeStagingTests(unittest.TestCase):
    def module(self):
        spec = importlib.util.spec_from_file_location("stage_fleetbridge", ROOT / "script/stage_fleetbridge.py")
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        return module

    def fixture(self, root):
        checkout = root / "Dependency checkout"
        (checkout / "collector").mkdir(parents=True)
        collector = b"#!/usr/bin/env python3\nCOLLECTOR_VERSION = '2.1.2'\n"
        (checkout / "collector/wokintosh_agent.py").write_bytes(collector)
        subprocess.run(["git", "init", "-q", str(checkout)], check=True)
        subprocess.run(["git", "-C", str(checkout), "add", "collector"], check=True)
        subprocess.run(["git", "-C", str(checkout), "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", "commit", "-qm", "fixture"], check=True)
        revision = subprocess.check_output(["git", "-C", str(checkout), "rev-parse", "HEAD"], text=True).strip()
        runtime = root / "fleetbridge"
        runtime.write_text("#!/bin/sh\nprintf 'FleetBridge 0.2.0 (protocol 1)\\n'\n")
        runtime.chmod(0o755)
        resource = root / "App.app/Contents/Resources/wokintosh_agent.py"
        resource.parent.mkdir(parents=True)
        resource.write_bytes(collector)
        destination = root / "App.app/Contents/Helpers/FleetBridge"
        return checkout, runtime, destination, revision, resource

    def test_stages_runtime_and_matching_collector_from_immutable_checkout_with_spaces(self):
        with tempfile.TemporaryDirectory() as path:
            module = self.module()
            args = self.fixture(Path(path))
            module.stage(*args)
            manifest = json.loads((args[2] / "manifest.json").read_text())
            self.assertEqual(manifest["sourceRevision"], args[3])
            self.assertEqual(manifest["version"], "0.2.0")
            self.assertEqual((args[2] / "wokintosh_agent.py").read_bytes(), args[4].read_bytes())
            self.assertTrue((args[2] / "fleetbridge").stat().st_mode & 0o100)

    def test_wrong_revision_or_collector_does_not_replace_existing_candidate(self):
        with tempfile.TemporaryDirectory() as path:
            module = self.module()
            args = list(self.fixture(Path(path)))
            module.stage(*args)
            original = (args[2] / "manifest.json").read_bytes()
            args[3] = "0" * 40
            with self.assertRaises(ValueError):
                module.stage(*args)
            self.assertEqual((args[2] / "manifest.json").read_bytes(), original)
            args[3] = json.loads(original)["sourceRevision"]
            args[4].write_bytes(b"wrong collector")
            with self.assertRaises(ValueError):
                module.stage(*args)
            self.assertEqual((args[2] / "manifest.json").read_bytes(), original)

    def test_refresh_after_signing_keeps_provenance_and_rejects_collector_changes(self):
        with tempfile.TemporaryDirectory() as path:
            module = self.module()
            args = self.fixture(Path(path))
            module.stage(*args)
            module.refresh_manifest(args[2])
            before = (args[2] / "manifest.json").read_bytes()
            (args[2] / "wokintosh_agent.py").write_bytes(b"changed")
            with self.assertRaises(ValueError):
                module.refresh_manifest(args[2])
            self.assertEqual((args[2] / "manifest.json").read_bytes(), before)

    def test_stages_sources_app_with_product_and_packager_from_the_checkout(self):
        with tempfile.TemporaryDirectory() as path:
            root = Path(path)
            checkout, _, _, _, _ = self.fixture(root)
            packager = checkout / "script/stage_sources_app.sh"
            packager.parent.mkdir()
            packager.write_text('''#!/bin/sh
set -eu
[ "$2" = --binary ]
[ ! -e "$1" ]
[ -f "$3" ]
mkdir -p "$1/Contents/MacOS"
cp "$3" "$1/Contents/MacOS/fleetbridge-sources"
''')
            packager.chmod(0o755)
            binary = root / "Built Products/fleetbridge-sources"
            binary.parent.mkdir()
            binary.write_bytes(b"source helper from the pinned checkout")
            destination = root / "Wokintosh.app/Contents/Helpers/FleetBridge Sources.app"
            self.module().stage_sources_app(checkout, binary, destination)
            self.assertEqual((destination / "Contents/MacOS/fleetbridge-sources").read_bytes(),
                             b"source helper from the pinned checkout")
            binary.write_bytes(b"updated source helper")
            self.module().stage_sources_app(checkout, binary, destination)
            self.assertEqual((destination / "Contents/MacOS/fleetbridge-sources").read_bytes(), b"updated source helper")
            binary.unlink()
            with self.assertRaises(subprocess.CalledProcessError):
                self.module().stage_sources_app(checkout, binary, destination)
            self.assertEqual((destination / "Contents/MacOS/fleetbridge-sources").read_bytes(), b"updated source helper")


if __name__ == "__main__":
    unittest.main()
