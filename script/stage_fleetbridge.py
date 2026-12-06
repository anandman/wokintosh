#!/usr/bin/env python3
"""Build/stage FleetBridge only from this client's resolved immutable checkout."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import uuid


def digest(data):
    return hashlib.sha256(data).hexdigest()


def runtime_version(binary):
    output = subprocess.check_output([str(binary), "--version"], text=True, timeout=5).strip()
    match = re.fullmatch(r"FleetBridge (\d+\.\d+\.\d+) \(protocol (\d+)\)", output)
    if not match or match[2] != "1":
        raise ValueError("Incompatible FleetBridge runtime")
    return match[1], int(match[2])


def stage(checkout, binary, destination, revision, collector_resource, runtime_destination=None):
    checkout, binary, destination, collector_resource = map(Path, (checkout, binary, destination, collector_resource))
    if not re.fullmatch(r"[a-f0-9]{40,64}", revision):
        raise ValueError("An immutable FleetBridge revision is required")
    actual = subprocess.check_output(["git", "-C", str(checkout), "rev-parse", "HEAD"], text=True).strip()
    if actual != revision:
        raise ValueError("FleetBridge checkout does not match Package.resolved")
    collector = (checkout / "collector/wokintosh_agent.py").read_bytes()
    if collector != collector_resource.read_bytes():
        raise ValueError("App collector resource does not match the pinned FleetBridge checkout")
    version, protocol = runtime_version(binary)
    runtime = binary.read_bytes()
    manifest = dict(version=version, protocolVersion=protocol, runtimeSHA256=digest(runtime),
                    collectorSHA256=digest(collector), sourceRevision=revision)
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".fleetbridge-", dir=destination.parent) as temporary:
        candidate = Path(temporary) / "FleetBridge"
        candidate.mkdir()
        if runtime_destination is None:
            (candidate / "fleetbridge").write_bytes(runtime)
            (candidate / "fleetbridge").chmod(0o755)
        (candidate / "wokintosh_agent.py").write_bytes(collector)
        (candidate / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
        previous = destination.with_name(".previous-" + uuid.uuid4().hex)
        if destination.exists():
            destination.rename(previous)
        try:
            if runtime_destination is not None:
                target=Path(runtime_destination)
                target.parent.mkdir(parents=True,exist_ok=True)
                staged=target.with_name(".fleetbridge-"+uuid.uuid4().hex)
                staged.write_bytes(runtime);staged.chmod(0o755);staged.replace(target)
            candidate.rename(destination)
        except BaseException:
            if previous.exists():
                previous.rename(destination)
            raise
        if previous.exists():
            shutil.rmtree(previous)
    return destination


def refresh_manifest(directory, runtime=None):
    directory = Path(directory)
    path = directory / "manifest.json"
    manifest = json.loads(path.read_text())
    if digest((directory / "wokintosh_agent.py").read_bytes()) != manifest["collectorSHA256"]:
        raise ValueError("Collector changed after staging")
    runtime=Path(runtime) if runtime is not None else directory / "fleetbridge"
    version, protocol = runtime_version(runtime)
    if (version, protocol) != (manifest["version"], manifest["protocolVersion"]):
        raise ValueError("Runtime version changed after staging")
    manifest["runtimeSHA256"] = digest(runtime.read_bytes())
    path.write_text(json.dumps(manifest, indent=2) + "\n")


def resolved_checkout(root, scratch):
    resolved = json.loads((root / "Package.resolved").read_text())
    pins = [pin for pin in resolved["pins"] if pin["identity"] == "fleetbridge"]
    if len(pins) != 1:
        raise ValueError("Resolve the immutable FleetBridge dependency before packaging")
    tree = json.loads(subprocess.check_output(
        ["swift", "package", "--package-path", str(root), "--scratch-path", str(scratch), "show-dependencies", "--format", "json"], text=True))
    def find(node):
        if node.get("identity") == "fleetbridge":
            return node["path"]
        for child in node.get("dependencies", []):
            result = find(child)
            if result:
                return result
    checkout = find(tree)
    if not checkout:
        raise ValueError("Resolved FleetBridge checkout is missing")
    return Path(checkout), pins[0]["state"]["revision"]


def stage_sources_app(checkout, binary, destination, strip=False):
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".fleetbridge-sources-", dir=destination.parent) as temporary:
        candidate = Path(temporary) / destination.name
        command = [str(checkout / "script/stage_sources_app.sh"), str(candidate), "--binary", str(binary)]
        if strip:
            command.append("--strip")
        subprocess.run(command, stdout=subprocess.DEVNULL, check=True)
        staged_binary = candidate / "Contents/MacOS/fleetbridge-sources"
        if strip and str(Path.home()).encode() in staged_binary.read_bytes():
            raise ValueError("Distribution source helper still contains a developer-home path")
        previous = Path(temporary) / "Previous.app"
        if destination.exists():
            destination.rename(previous)
        try:
            candidate.rename(destination)
        except BaseException:
            if previous.exists():
                previous.rename(destination)
            raise


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--refresh-manifest", type=Path)
    parser.add_argument("--root", type=Path)
    parser.add_argument("--scratch", type=Path)
    parser.add_argument("--configuration", default="debug", choices=["debug", "release"])
    parser.add_argument("--destination", type=Path)
    parser.add_argument("--runtime", type=Path)
    parser.add_argument("--sources-app", type=Path)
    parser.add_argument("--collector-resource", type=Path)
    args = parser.parse_args()
    if args.refresh_manifest:
        refresh_manifest(args.refresh_manifest,args.runtime)
        return
    if not all((args.root, args.scratch, args.destination, args.collector_resource)):
        parser.error("root, scratch, destination and collector-resource are required")
    checkout, revision = resolved_checkout(args.root, args.scratch)
    runtime_build = args.scratch.parent / (args.scratch.name + "-fleetbridge-runtime")
    command = ["swift", "build", "--package-path", str(checkout), "--scratch-path", str(runtime_build), "-c", args.configuration]
    subprocess.run(command + ["--product", "fleetbridge"], check=True)
    products = Path(subprocess.check_output(command + ["--show-bin-path"], text=True).strip())
    print(stage(checkout, products / "fleetbridge", args.destination, revision, args.collector_resource,args.runtime))
    if args.sources_app:
        subprocess.run(command + ["--product", "fleetbridge-sources"], check=True)
        stage_sources_app(checkout, products / "fleetbridge-sources", args.sources_app, strip=args.configuration == "release")


if __name__ == "__main__":
    main()
