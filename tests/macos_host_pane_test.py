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
        "[app.fixture-app]\nname = Fixture app\ncommand = printf BAND_APP_LINUX\ndirectory = Fixture app\n"
        "[macos.app.fixture-app]\n"
        "command = printf '\\nBAND_APP_READY:%s\\n' \"${PWD##*/}\"; while IFS= read -r line; do :; done\n"
        "[app.lazygit]\nname = Custom Git\ncommand = printf BAND_CUSTOM_GIT\n"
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
        f"export PATH={shlex.quote(str(fixture))}:/usr/bin:/bin:/usr/sbin:/sbin\n"
        "exec /bin/sh \"$@\"\n"
    )
    for program in (ssh, shell):
        program.chmod(0o700)

    # The catalog PATH differs from the runtime shell's PATH and contains
    # spaces and an apostrophe to exercise the generated command.
    catalog_bin = fixture / "catalog's bin"
    catalog_bin.mkdir()
    btop = catalog_bin / "btop"
    btop.write_text("#!/bin/sh\nprintf '\\nBAND_CATALOG_READY\\n'\nwhile IFS= read -r line; do :; done\n")
    btop.chmod(0o700)
    lazygit = catalog_bin / "lazygit"
    lazygit.write_text("#!/bin/sh\nexit 0\n")
    lazygit.chmod(0o700)
    search_path = str(catalog_bin) + os.pathsep + os.environ.get("PATH", "")
    environment = dict(os.environ, SHELL=str(shell), PATH=search_path, BAND_TEST_HOST_CONFIG=str(config))
    subprocess.run([app, runtime, "--service-test"], env=environment, check=True, timeout=30)
    flags, separator, destination, command = arguments.read_text().splitlines()
    assert (flags, separator, destination) == ("-t", "--", "fixture-host")
    assert shlex.split(command) == ["cd", "~/folder with 'quotes' and $cash", "&&", "exec", "$SHELL", "-l"]
