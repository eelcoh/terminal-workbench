# Build and run on macOS

This builds the Qt client and Rust runtime from a checkout. Linux test results do
not establish Mac behavior; record Mac results separately.

## Prerequisites

Install Apple's Command Line Tools if they are not installed, and finish their
installer before building:

```sh
xcode-select --install
```

Full Xcode is not needed. The runtime build asks Ghostty for the plain VT
library only; its xcframework needs `xcodebuild` from full Xcode, and the
Command Line Tools stub of it fails.

With [Homebrew](https://docs.brew.sh/Installation) available:

```sh
brew install cmake ninja just python gh qt
```

Use Qt 6.8 or newer; set `CMAKE_PREFIX_PATH` to its prefix if CMake cannot find
it. Python 3.11 or newer is needed for development scripts and tests, not by
opening an installed preview. The Python that macOS ships is 3.9 and fails
`tests/attention_smoke.py`. Instead of Homebrew's Python,
[mise](https://mise.jdx.dev) can supply it: the repository's `mise.toml` names
the version, `mise install` fetches it, and from a shell without mise
activation `mise exec -- just check` runs the checks with it.

Install Rust through rustup if it is missing. One Homebrew option is:

```sh
brew install rustup
export PATH="$(brew --prefix rustup)/bin:$PATH"
rustup toolchain install stable --profile minimal --component rustfmt --component clippy
```

Homebrew's [rustup formula](https://formulae.brew.sh/formula/rustup) is keg-only;
keep its bin directory in your shell's PATH when using this installation. An
existing rustup installation can be used instead. The repository's
`rust-toolchain.toml` selects stable and its required components.

## Clone

Configure a GitHub SSH key on the Mac, then clone into a short local path,
for example `~/Code/terminal-workbench`. GitHub CLI can help configure access:

```sh
gh auth login --git-protocol ssh
git clone git@github.com:eelcoh/terminal-workbench.git
cd terminal-workbench
```

A short checkout path matters because development session Unix sockets live inside
`.local/sessions`, and macOS Unix socket paths have a small fixed limit. The
repository does not contain Linux sessions, user settings or downloaded dependencies.
New terminal socket filenames use 16-character IDs, so the absolute session directory
must fit 81 UTF-8 bytes (plus `/`, the ID, and `.sock` within 103 bytes). Existing
terminal IDs and socket paths are preserved; older 32-character IDs need more room.

## Install the pinned Zig compiler locally

The pinned Ghostty revision requires Zig 0.16.0. A newer package-manager version
is not a substitute. If `zig version` already reports `0.16.0`, skip this section.

If Zig 0.16.0 is already installed in ZVM's default location and
`.local/tools/zig` is absent, link that version into this checkout. The link
scopes the compiler choice to Band's build and lets your shell keep the Zig
version it uses for other projects.

```sh
"$HOME/.zvm/0.16.0/zig" version
mkdir -p .local/tools
ln -s "$HOME/.zvm/0.16.0" .local/tools/zig
```

For a standalone install, run these commands from the repository directory.
The checksums come from the [official Zig download index](https://ziglang.org/download/index.json).

```sh
case "$(uname -m)" in
  arm64)
    wb_zig_arch=aarch64
    wb_zig_sha=b23d70deaa879b5c2d486ed3316f7eaa53e84acf6fc9cc747de152450d401489
    ;;
  x86_64)
    wb_zig_arch=x86_64
    wb_zig_sha=0387557ed1877bc6a2e1802c8391953baddba76081876301c522f52977b52ba7
    ;;
  *) echo "Unsupported Mac architecture"; return 1 ;;
esac
mkdir -p .local/tools
wb_zig_name="zig-${wb_zig_arch}-macos-0.16.0"
wb_zig_archive=".local/tools/${wb_zig_name}.tar.xz"
curl --fail --location "https://ziglang.org/download/0.16.0/${wb_zig_name}.tar.xz" -o "$wb_zig_archive"
printf '%s  %s\n' "$wb_zig_sha" "$wb_zig_archive" | shasum -a 256 -c -
```

Continue only if the checksum reports `OK`:

```sh
tar -xf "$wb_zig_archive" -C .local/tools
".local/tools/$wb_zig_name/zig" version
```

The build wrapper discovers this repo-local Zig automatically; no PATH export is
needed for later builds. On Apple Silicon, use a native terminal/toolchain
consistently; do not mix Rosetta and native build caches.

## Build and run

```sh
just toolkit-workbench
```

This prepares the pinned libghostty-vt with Zig, builds `band-session` and
the Qt client, and opens your saved development workspaces from `.local/sessions`.
Closing the window detaches; shells keep running. The first build clones the
pinned Ghostty revision over SSH, so the Mac needs a working GitHub SSH key
(`ssh -T git@github.com`). No installed Ghostty app is required.

`scripts/build-runtime.py` finds Zig 0.16.0 in the native
`.local/tools/zig-ARCH-macos-0.16.0` directory, `.local/tools/zig`, or PATH. For
another installation, use `ZIG=/absolute/path/to/zig just toolkit-workbench`. An
explicit override must be valid; it never silently selects another compiler.

To build an installable `Band.app` (zipped in `dist/`):

```sh
just package
```

Unzip it and move `Band.app` to `/Applications`. A downloaded copy (for example
the CI artifact) is quarantined; clear that with `xattr -dr com.apple.quarantine
/Applications/Band.app` before the first open (see [the packaging guide](packaging.md#install)).
A copy built locally is not quarantined. Close older preview windows first.

The native client that will replace the Qt client on the Mac
([roadmap](roadmap.md)) builds with the Command Line Tools alone, no Qt:

```sh
just mac-client                                # three disposable shells
just mac-client --state ~/.local/state/band    # your saved workspaces; close Band first
just mac-client-test                           # its self-test
```

The AppKit client can also open an existing Band session on Linux with
[`just mac-client --ssh HOST DIR`](remote-runtime.md#managed-appkit-session).
Use **Edit → Find in Terminal** to search the focused pane’s retained
output and scrollback. Search is literal and case-sensitive.
Use **Go → Open Overview** to find a workspace or terminal in the current
session. Search matches names, folders, programs and agent status.
Use **Edit → Change project folder** to set where new shells for the
workspace start. In an SSH session, enter a path on the Linux host.
Terminal applications that enable mouse reporting receive clicks, drags and
vertical wheel input. Hold Shift to select text or scroll through history.

On macOS, `just package-install` installs **Band Preview.app** in
`~/Applications`. Open that app for **File → Open SSH Session…**.
`just package-install --qt` installs the Qt **Band.app**.
`just package` still builds the Qt release archive for CI.
Reopening the same local Band session restores its last workspace and focused
pane, pane widths and terminal text zoom. This includes SSH workspaces in
that window. When a pane is still attached elsewhere, its existing viewer
keeps input.

Use **File → New Host Pane** or Commands to open an SSH terminal in the
current workspace. On the Mac, the chooser reads Band's saved hosts and
`[host.ID]` from `config.conf`. It also accepts an SSH alias, hostname or
`user@host` directly. For a Linux workspace, the SSH process starts on that
workspace's host and uses its SSH settings.

Use **File → Add Applications** or Commands to open terminal apps defined in
`[app.ID]` sections of `config.conf`. The chooser uses the macOS or Linux
overrides for the current workspace's host. Picking an app already in the
workspace focuses its existing pane. For a local workspace, the chooser
also offers Band’s curated apps found on the app's PATH or in standard
Homebrew and MacPorts locations.

Use **View → Change Appearance** to select a built-in terminal theme for the
current workspace. Band Preview saves this choice on the Mac, including for
SSH workspaces in that window. **Use Workspace Default** restores the
configured or inherited theme.

When macOS asks for local network access, allow **Band Preview** to reach
SSH hosts on your network. The setting is under **System Settings →
Privacy & Security → Local Network**.

Updating source does not update already running runtime processes. Close the
window and start new terminals to exercise runtime changes.

## Native checks

```sh
just check
just toolkit-search-test
just toolkit-scroll-test
just toolkit-shortcuts-test
just toolkit-workspace-appearance-test
```

The graphical `toolkit-*-gui-test` and `toolkit-ui-test` recipes use Xvfb,
xdotool or a nested Wayland compositor and are Linux-only. On the Mac check by
hand: shell input and Ctrl-C, a full-screen editor, resizing, selection and
scrollback, Command+C/V, mouse reporting in a mouse-enabled app, Overview, IME
composition, trackpad scrolling, and Close/reopen to the same shell.

## Diagnostics

The installed app logs to `launch.log` and `service.log` in
`~/.local/state/band/`; development runs use
`.local/sessions`. Shell runtime logs are `TERMINAL-ID.log` in the same
directory. Do not delete sockets to diagnose a failure: the logs name the
failing socket, and existing sessions are preserved.

After a reboot, `just recover-sessions` starts fresh shells for saved terminals
whose sockets have no listener, keeping their names, IDs and appearance. It only
removes owned, dead socket files.

## CI

`.github/workflows/macos.yml` runs on every push to `main`, on pull requests
and on demand, on GitHub's Apple Silicon runner: `just check`, the offscreen Qt
client tests, then `just package`. The zipped `Band.app` is uploaded as the
`Band-macos-arm64` workflow artifact (kept 14 days). Graphical input, IME,
displays and trackpad still need the manual checks above.

Git operations stay on SSH, so the workflow needs the repository secret
`SSH_PRIVATE_KEY`: a private key, without a passphrase, whose public half is
registered with GitHub. A deploy key on this repository is not enough, because
the build also clones `ghostty-org/ghostty`; use a key on an account (ideally a
separate machine account with no write access to anything):

```sh
ssh-keygen -t ed25519 -N '' -C band-ci -f band-ci
gh secret set SSH_PRIVATE_KEY < band-ci   # then add band-ci.pub to that account's SSH keys
rm band-ci
```

Pull requests from forks get no secrets, so their runs stop at checkout.

