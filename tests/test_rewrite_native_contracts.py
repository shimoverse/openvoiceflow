"""Run real Swift behavior contracts, not source spelling snapshots."""

import functools
import subprocess
import sys
from pathlib import Path

import pytest


@functools.lru_cache(maxsize=1)
def run_rewrite_contracts():
    if sys.platform != "darwin":
        pytest.skip("Native Swift contracts execute in macOS CI")
    root = Path(__file__).resolve().parents[1]
    for script in ("test-rewrite-contracts.sh", "test-delivery-contracts.sh"):
        # Let pytest capture the subprocess streams. Otherwise older Python
        # runners report only the shell exit code and hide the Swift assertion.
        subprocess.run(["bash", str(root / "native/scripts" / script)], cwd=root, check=True)


def test_native_rewrite_and_delivery_behavior():
    run_rewrite_contracts()
