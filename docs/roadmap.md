# Roadmap

Band is a terminal with niri-style scrolling workspaces for macOS
and for Linux desktops that don't run niri. Agent status is one feature, not the
product's focus (owner, 2026-10-23). The history of every slice so far is in the
[status log](status-log.md); this page is the plan.

## Decisions (2026-10-22)

- **Qt Quick is the production client.** It renders better than the Raylib viewer
  on Mac and on external displays. The Raylib/Ghostling viewer was removed once
  Qt reached parity (2026-10-23). *Revised 2026-11-15 for macOS; see below.*
- **Shipped runtime code is binaries only.** Users must not need Python. Python
  may remain for development, tests and build tooling.
- **New non-UI code is Rust.** The Qt client stays C++/QML and should stay thin:
  presentation and input, with runtime facts coming from the Rust side.
- **Release numbering:** v0.1 daily driver, v0.2 apps and the sidebar, v0.3
  SSH hosts and worktrees (revised 2026-10-23).

## Decision (2026-11-15): a native client on macOS

After a one-day AppKit trial ([design step](design.md)) the owner decided:
the macOS client becomes native AppKit, written in Objective-C++
(`native/macos/client`); Linux keeps the Qt client. The runtime, the session
service, libghostty-vt and the toolkit-free C headers in
`clients/shared` (config, themes, shortcuts, commands, search) stay
shared, so `config.conf`, themes and keys mean the same on both. What is
built twice is what one sees and touches. Until the native client covers
daily use, the installed Band on the Mac remains the Qt client, and the Qt
client keeps building on macOS.

Steps, in order:
1. [x] The trial becomes the client: its own folder, a CMake build
   (`just mac-client`), and a self-test (`just mac-client-test`) on a
   disposable shell. It shows saved workspaces, attaches without taking over,
   selects, copies, pastes, takes text through the system's input and scrolls
   back. It cannot yet create, close or move anything.
2. [ ] The owner's look and settings: themes, per-workspace and
   per-terminal colors, font and `config.conf` through the shared headers.
   *Done (2026-11-15):* `config.conf`'s terminal theme and `[font]` through
   a C bridge to the shared headers (`Settings.c`), each workspace's own
   theme as the Qt client's Appearance saved it, the card and ground tones
   derived from the theme as in the Qt client, and a light or dark window
   with it. *Open:* per-terminal colors, a host's theme, font zoom,
   following a changed `config.conf` without a restart, and an Appearance
   of its own (it only reads what the Qt client saved).
3. [ ] Pane identity from the runtime: the running program, folder,
   repository and branch, uncommitted changes, agent state.
   *Done (2026-11-15):* every pane follows its runtime's `CTX2` and `WAT4`
   subscriptions (no attachment needed, so panes another window has are
   described too). The pane header shows kind, program, place and changes,
   with an agent's state at the right; the sidebar shows program, changes
   and the repository or folder, the icon tinted for an agent that needs
   input or is ready. *Open:* an app pane shows its ID, not its name, and a
   host pane is not recognised (both need the app and host definitions,
   step 5); no fallback to `WAT3`/`CTX1` for older runtimes; an agent's
   state is untested against a real agent.
4. [ ] Management through the session service: new, close and move for
   panes and workspaces, and starting stopped shells.
   *Done (2026-11-15):* New Pane, Close Pane, New Workspace (a folder
   chooser) and Close Workspace, each a request to the service whose answer,
   the new catalog, is what the window then shows; closing asks first. A
   stopped pane offers Start New Shell, a pane another window has offers
   Move Here (the runtime's takeover, only on that click). The window reads
   the catalog again when it comes to the front. AppKit can now start the
   local service and open an empty catalog. It can rename panes and
   workspaces and move a pane to the end of a workspace while preserving
   attachment. A self-test uses a temporary service to exercise pane
   management. AppKit can change the workspace folder for future shells
   locally and over SSH. *Open:* direct reordering and starting all stopped
   shells at once.
5. [ ] By order of use: shortcuts and Commands, search, mouse reporting,
   apps, hosts, Overview, settings, the welcome.
   *Done (2026-11-15):* Band's command list and the owner's keys reach the
   Mac client through the bridge. The menus (Band, File, Edit, View, Go)
   carry the commands it runs with those keys, and Commands is a native
   panel over the window (a search field, the commands with description
   and keys). It runs: new terminal and workspace, previous and next
   terminal and workspace, start a new shell, stop a terminal, a workspace
   or all, copy, paste, the five width commands, the three text-size
   commands and the next or previous agent needing input. AppKit also
   supports literal scrollback search, a searchable overview of the active
   session, and mouse reporting with Shift reserved for local selection and
   scrollback.
   *Open:* Appearance, key forwarding,
   shortcut settings and help, text settings, apps, host configuration,
   restoring pane widths and text size, and the welcome.
6. [ ] A `Band.app` without Qt, CI for it, accessibility of terminal
   content, and then the switch on the Mac.

## Now: consolidate

- [x] Record the toolkit decision and retire the Raylib viewer.
- [x] Replace the prose roadmap with this page.
- [x] Choose the product name (owner, 2026-10-23): **Band**, Dutch for tape or
  belt, after the scrolling strip. Renamed throughout with packaging (step 5):
  app ID `io.github.eelcoh.Band`, `band-*` binaries, `BAND_*` variables and
  `~/.config/band` / `~/.local/state/band`, migrated from `terminal-workbench`.
- [x] Define the v0.1 Qt parity list against `just spike` (step 4 below).

## v0.1: daily driver on both platforms

Goal: the owner uses Band as their only terminal for a week on Linux and Mac,
installed from a release artifact on a machine without Python.

1. **One Rust daemon.** Move the session authority into `band-session`:
   - [x] `band-session service` replaces the Python server: catalog,
     creation, close, move, recovery, lifecycle, health and shutdown, still on
     protocol 1. The Qt client is unchanged, and the Python tests check the Rust
     server over its socket.
   - [x] Opening a window starts the service from the Rust binary (step 3).
   - [x] The Python copies are retired (2026-10-23): the old Python server and
     catalog, `session_shutdown.py`, `terminal_lifecycle.py` and
     `config_paths.py` are deleted. Their catalog, lifecycle and preference
     checks are Rust unit tests; the crash-journal, shutdown and recovery tests
     drive the Rust service. `band-session config-path [--prepare | --init]`
     backs `just config-path` and `just config-init`. `window_slots.py` and the
     development launcher `toolkit-ui.py` remain as development tooling.
2. [x] **Binary agent integration.** `band-codex`, `band-claude`, `band-copilot`,
   `band-pi` and `band-agent-hook` are symlinks to `band-session`, which picks
   the launcher or hook observer from the name it is invoked through
   (`band-session agent …` / `agent-hook …` also work). Agent hooks no longer
   need `python3`. `agent_status.py` and `agent_watch.py` remain developer
   diagnostics behind `just agent-status` / `just agent-watch`.
3. [x] **Native launch.** `band-session open` opens installed windows:
   user state and preferences (including the macOS migration), the window-slot
   lease, service startup, the launch config and the desktop log. The payload
   launcher, Linux desktop entry and Mac bootstrap use it. The Qt client already
   uses Qt's folder dialog.
   Preview management (`--check`, `--status`, `--activate`, `--paths`,
   `--install-desktop-entry`) and the development launcher `toolkit-ui.py` still
   use Python; they are reworked with packaging in step 5.
4. [x] **Qt parity and spike removal.** `spikes/ghostling`, its Raylib patches,
   launcher and spike-only tests are deleted (2026-10-23). The C headers the Qt
   client shared with it moved to `spikes/qt-input/core/`, and the runtime build
   no longer goes through the spike (`scripts/build-runtime.py`). The
   viewer-only TSV projections are no longer written. Design notes that still
   describe the viewer remain as history. Parity gaps closed first (2026-10-22):
   - [x] Mouse reporting to terminal applications (press/release/motion/wheel),
     with Shift to select locally.
   - [x] Double-click word and triple-click line selection, using VT gestures.
   - Unseen-output marks on unfocused terminals: not needed (owner, 2026-10-22).
   - Drag a pane edge to resize: not needed; Qt keeps presets, cycle and full
     width (owner, 2026-10-22).
   - [x] Per-terminal colors with "Use workspace" (Mac review passed 2026-10-23).
     They change only that terminal's content; the pane frame keeps the workspace
     palette. A swatch after the title marks the terminal and reopens the picker,
     and workspace Appearance says how many terminals keep their own colors.
   - A terminal scrollbar: not needed (owner, 2026-10-22).
   Selection drags do not autoscroll at the edge.
5. [x] **Packaging** (2026-10-23; `just package` confirmed on Mac 2026-10-24).
   `just package` builds a zipped, ad-hoc signed `Band.app` with Qt and the
   runtime inside it, or a Linux tar.gz using the system Qt with
   `band --install-desktop-entry` (optionally through Distrobox). The rename to Band landed with it. Preview
   staging, activation and inventory tooling are removed. Flatpak or AppImage,
   signing and notarization come later; the app icon followed on 2026-11-14.
   See [packaging](packaging.md).
6. [x] **macOS CI** (first green run 2026-10-31). `.github/workflows/macos.yml`
   (checkout and the Ghostty clone use the `SSH_PRIVATE_KEY` secret): `just check`,
   offscreen Qt client tests and `just package` on Apple Silicon, with `Band.app`
   as a downloadable artifact. Every check runs after a failure, and failure logs
   are kept as an artifact. `.github/workflows/linux.yml` (2026-10-31) does the
   same in a Fedora 44 container as an unprivileged user and uploads the tested
   Linux archive.
   The owner opened the CI-built `Band.app` on macOS 26 (2026-11-01). A browser
   download is quarantined: Gatekeeper refuses the ad-hoc signed app, and a
   translocated copy failed with a bare `Invalid argument`. The launcher now
   explains translocation, launch errors name their stage and path, and the
   bundle checks itself on its own Qt plugins (496 files instead of 706 after
   pruning unused Qt Quick styles). `just package-install` and `just install-ci`
   install without quarantine ([packaging](packaging.md#install)). A Mac reboot
   left every shell stopped, as designed; Commands → **Start all stopped shells**
   restarts them in one step.
   Installed windows now run the service, runtimes and agent launchers from a
   Band-owned copy of each build, so replacing or deleting the install is safe
   for running shells and a new build takes over the service
   ([install updates](install-updates.md)). Tested on Linux; a native Mac run
   from the copy is pending.
   The manual checklist for input, IME, displays and trackpad stays in
   [the macOS build guide](macos-build.md#native-checks).
7. [x] **Eight-by-eight ceiling removed** (2026-10-25). A window holds up to
   64 workspaces and 256 terminals in any split; moves no longer check room. The
   bounds keep a worst-case catalog and health reply inside the service message
   limit, now 1 MiB on every side. Position markers in the top bar show a window
   around the selected terminal when they do not all fit. The limits are unit
   tested on catalog data; the UI test runs fifteen live terminals and a ninth in
   one workspace. The marker window and a window with hundreds of live terminals
   have not been exercised yet.

Exit criteria: release artifacts for both platforms, no Python on the user path,
detach/reattach and agent status working from an installed build, and a week of
daily use with no lost sessions.

## v0.2: apps and the sidebar

Goal: TUIs such as lazygit and btop live next to the strip and are one key away.

- **One panel per rail icon.** The drawer's Workspaces/Agents switch goes away.
  Each icon on the left rail owns one panel; clicking it opens that panel, and
  clicking the active icon closes it. Pinning keeps working as now. Fixed icons,
  top to bottom: Workspaces, Apps, Hosts (v0.3) and Agents, which appears only
  once an agent has been seen and keeps its waiting badge.
- **App definitions** in the dotfile: name, command and a working directory
  that defaults to the workspace folder.
- **Apps are strip panes** (revised 2026-11-06; [apps](apps.md)). No side
  panel or dock: an app is an ordinary pane in its workspace. What makes it
  first-class is **Add applications**, a catalog of TUIs (curated, plus
  awesome-tuis entries Homebrew installs) with installed checks, installs in a
  visible pane through Homebrew, the system package manager or COPR, and a
  Sources view that can set up Homebrew.
- **Two ways to navigate** (owner, 2026-11-07): typed lists across workspaces
  (Agents, Apps; Shells if needed) and the Workspaces panel grouped by
  workspace, where only the current workspace lists its panes. Sized for about
  10 panes in a workspace and 50 in all; a flat typed list with search and
  closed workspaces keep 50 readable. Hundreds are not a goal.
- An app pane is an ordinary runtime terminal, so it survives detach and
  restart. When the program exits normally, its pane closes; after a failure
  it stays with its last lines.
- Running apps belong to their workspace (owner, 2026-11-05).

## Polish (after v0.2; notes 2026-11-07)

Rex shows how far polish can carry this kind of app; Band's edge is apps, the
scrolling strip and Linux. [Polish notes](polish.md) list what to learn, in
order: pane identity (kind icon, process and folder), key chips, one accent
and selection style, actions on the focused pane, a first-run flow in a pane
(with picking apps), a sidebar filter, and window chrome last. A first pass of
items 1–7 shipped on 2026-11-07 (the integrated title bar opt-in). The owner's
verdict: nicer, but not half as polished and subtle as Rex; it needs a real
designer's eye, planned as a design step in v0.4.

## v0.3: SSH hosts and worktrees

- **Hosts panel.** Saved SSH hosts. A host pane is a runtime terminal running
  `ssh`. *Done (2026-11-07/08):* `[host.ID]` and New host… (Band's own list,
  `~/.ssh/config` suggestions), Connect, the Hosts panel with open panes and
  reachability; host panes come back stopped after a restart and connect
  again by hand. [SSH hosts](hosts.md).
- **A colour theme per host.** *Done:* the `theme` field, also in New host…. A host can be pinned to a terminal theme, so every
  pane on that host is recognisable at a glance. It uses the existing
  per-terminal colours; an explicit per-terminal choice still wins.
- **Worktrees** in the Workspaces panel: create or pick a Git worktree and open a
  workspace on it, with the worktree shown per workspace. *Done (2026-11-07):* in New
  workspace, a folder inside a repository lists its worktrees and takes a branch
  for a new one (`git worktree add`, beside the main checkout); the workspace
  row shows a linked worktree's branch ([workspace
  folders](workspace-directories.md)).
- **Uncommitted changes.** Mark a pane's caption and its workspace in the
  Workspaces panel when the working tree has changes that are not committed.
  Today the runtime reads only small Git metadata files (HEAD, gitfile,
  commondir) and never starts `git`. Dirty state needs either a rate-limited,
  off-thread `git status --porcelain` per repository (shared by panes in the
  same worktree, run on directory change and after commands) or reading the
  index itself; the first is the likely choice. *Done (2026-11-07):* the context worker
  runs `git status --porcelain` with fsmonitor off, a two-second limit and
  backoff, published through a CTX2 subscription; an accent dot marks pane
  headers, sidebar pane rows and workspace rows ([terminal
  context](terminal-context.md)). Since 2026-11-08 panes of one worktree share
  the result, and an index change or a finished command checks early.
- AppKit opens Linux sessions in host-labelled windows and manages their
  OpenSSH forwards. It follows catalog change notifications and automatically
  reattaches after a dropped connection. The acceptance test covers both
  edits from the Linux side and recovery of the same live shell. Older
  services use polling. A host level in the sidebar and remote support
  in the Qt client remain open. [Remote runtime](remote-runtime.md)
- For hosts where sshd cannot reach the state directory, AppKit can also
  start a native `band-session ssh-relay` command over SSH. The probe has
  been tested against the running Band service on syros. [Relay setup](remote-runtime.md#managed-appkit-session)

## v0.4: a design step

A designer's pass over the whole client rather than more engineering polish
(owner, 2026-11-07): type scale, spacing and density, color and contrast per
theme, icons, motion, the window chrome on both platforms, and the welcome.
Starts from the first polish pass ([polish notes](polish.md)) and Rex as the
reference for subtlety; the result is a small design system the QML follows.
The owner likes Rex's minimal Mac design: little chrome, few frames. Plan and
status: [design step](design.md). Stage 1 started 2026-11-08 with one file of
design values that every component reads.

**The rail becomes a filter** (owner, 2026-11-09). The sidebar is always
workspace-centric: workspaces with their panes. The rail icons stop opening
separate panels and instead filter that one view by kind — apps, hosts, shells
(and agents) — so the Apps, Hosts and Agents panels fold into the Workspaces
view. This revises the v0.2 "one panel per rail icon" decision. *Done
(2026-11-09):* filters combined at first, then one at a time (owner, 2026-11-09; the shown kind again clears it); the rail is All panes (clears the filters, or
hides the sidebar when nothing is filtered), then Shells, Apps, Hosts and
Agents (always shown now, not only once an agent was seen). New workspace…, Add applications… (Super+Alt+A) and New host pane…
(Super+Alt+L) sit at the foot of the sidebar. A kind filter keeps the
workspaces it empties, dimmed with a count of 0 (the owner was not sure;
easy to drop). The agents filter had a Needs input toggle, dropped as redundant with the waiting color (owner, 2026-11-09). The saved hosts left
the hosts filter (owner, 2026-11-09): New host pane… chooses one, or Add
host… adds one.

## Later

- After a reboot or quit, Rex vs Band (owner, 2026-11-11): Rex starts its
  previous shells again by itself, but its app, SSH and agent panes are gone.
  Band keeps every pane in its place (shells, apps, host panes, agents) and
  starts nothing by itself: shells show as stopped with the reason, Commands →
  Start all stopped shells restarts them in one step, apps offer Start again
  and host panes Connect again. Worth weighing: starting stopped plain shells
  automatically when the session service comes back after a reboot (new
  processes in the same folders; nothing resumes), while apps, host panes and
  agents still wait to be started, as they may cost money, prompt or connect.
- Agent oversight, if it still earns its place: generic signals for agents
  without hooks (bell, OSC 9/777, title changes, idleness) behind a small adapter
  interface, desktop notifications, time in each state, "new agent in a new
  worktree", and the open Claude/Copilot lifecycle edges.
- Band-provided configuration for catalog apps, such as themes for lazygit and
  btop matching Band's, after Omarchy (apps slice 11, moved here by the owner,
  2026-11-08). It writes into other programs' config folders, so it needs its
  own design: opt-in, backups and undo.
- Home-built applications in the catalog (owner, 2026-11-08): adding programs
  of one's own from Add applications rather than only through config.conf,
  with a description, and building and updating them from a checkout or a
  Git repository ([apps](apps.md#open)).
- System-installed terminal fonts (owner, 2026-11-09, after the design step):
  `[font] family` takes any installed monospaced font, Terminal text settings
  lists them under the bundled JetBrains Mono and Fira Code, and a missing or
  proportional family falls back to JetBrains Mono with a notice instead of
  rejecting the config. *Done (2026-11-09):* the config keeps any other family
  by name, the client checks it is installed and monospaced, and Terminal text
  has a search over installed monospaced fonts, each shown in its own face.
- Plugins with versioned capabilities and crash isolation
  ([notes](status-log.md#plugins-long-horizon)).
- Signing, notarization and updates.
- Complex-script shaping and screen-reader access to terminal content.

## Release gates (all releases)

- Native macOS and Linux (X11 and Wayland) validation, recorded separately.
- No lost sessions across window close, client crash or service restart.
- Real-agent validation with honest fallback states.
- Predictable keyboard routing, including forwarding intercepted chords.
- Configuration outside the install, with malformed settings keeping a usable app.
