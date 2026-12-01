"""Verify that AppKit starts a host pane through the session service."""

import os
from pathlib import Path
import shlex
import subprocess
import sys
from tempfile import TemporaryDirectory


app, runtime = (Path(arg).resolve() for arg in sys.argv[1:])
with TemporaryDirectory(prefix="band-mac-host-") as directory:
    fixture = Path(directory)
    config = fixture / "config.conf"
    config.write_text(
        "band-config-v1\n"
        "[host.fixture]\nname = Fallback fixture\ndestination = configured\n"
        "[host.platform]\nname = Platform fixture\ndestination = platform\n"
        "[macos.host.platform]\ndestination = mac-override\n"
    )
    arguments = fixture / "ssh-arguments"
    ssh = fixture / "ssh"
    ssh.write_text(
        "#!/bin/sh\n"
        f"printf '%s\\n' \"$@\" > {shlex.quote(str(arguments))}\n"
        "printf '\\nBAND_HOST_READY\\n'\n"
        "while IFS= read -r line; do :; done\n"
    )
    shell = fixture / "band-fixture-shell"
    shell.write_text(
        "#!/bin/sh\n"
        f"export PATH={shlex.quote(str(fixture))}:\"$PATH\"\n"
        "exec /bin/sh \"$@\"\n"
    )
    for program in (ssh, shell):
        program.chmod(0o700)

    environment = dict(os.environ, SHELL=str(shell), BAND_TEST_HOST_CONFIG=str(config))
    subprocess.run([app, runtime, "--service-test"], env=environment, check=True, timeout=30)
    flags, separator, destination, command = arguments.read_text().splitlines()
    assert (flags, separator, destination) == ("-t", "--", "fixture-host")
    assert shlex.split(command) == ["cd", "~/folder with 'quotes' and $cash", "&&", "exec", "$SHELL", "-l"]
