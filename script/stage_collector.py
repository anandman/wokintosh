#!/usr/bin/env python3
"""Stage the canonical collector from the resolved Swift package's resource."""
from pathlib import Path
import sys


def stage(products, destination):
    bundle = Path(products) / "CommandoreCore_CollectorResources.bundle"
    source = bundle / "Contents/Resources/wokintosh_agent.py"
    if not source.is_file():
        source = bundle / "wokintosh_agent.py"
    # Read first: a missing dependency must never replace an existing candidate.
    data = source.read_bytes()
    target = Path(destination)
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_bytes(data)
    target.chmod(0o644)
    return target


if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit("Usage: stage_collector.py BUILD_PRODUCTS DESTINATION")
    try:
        print(stage(*sys.argv[1:]))
    except OSError as error:
        raise SystemExit("Could not stage the collector dependency: " + str(error))
