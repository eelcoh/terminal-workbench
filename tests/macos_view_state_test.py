"""Verify that an AppKit process restores the local view saved by its predecessor."""

import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory


app, runtime = (Path(arg).resolve() for arg in sys.argv[1:])
with TemporaryDirectory(prefix="band-mac-view-") as directory:
    for phase in ("save", "restore"):
        environment = dict(os.environ, BAND_TEST_SSH_RESTORE_STATE=directory, BAND_TEST_VIEW_RESTORE_PHASE=phase)
        subprocess.run([app, runtime, "--service-test"], env=environment, check=True, timeout=30)
