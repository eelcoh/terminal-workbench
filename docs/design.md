# Design step (v0.4)

The owner's verdict on the first polish pass: nicer, but not half as polished
and subtle as Rex. The owner particularly likes Rex's minimal design on the Mac:
not too much chrome, not too many frames (2026-11-08). The plan has three stages.

1. **Groundwork**:
   - one file of design values that every component reads;
   - a gallery of every component and surface, which the UI test can
     screenshot;
   - a screenshot inventory beside Rex doing the same tasks.
2. **Design**: a designer, or the owner with Claude, works from that inventory.
   They change the values and the components, and watch the gallery update.
3. **Judging**: each round goes into daily use for a few days before the next.

## Design values

`spikes/qt-input/Design.qml` is a QML singleton (`import Band.Design`) with:
- **type sizes:** caption 11, small 12, body 13, control 14, heading 16, title
  20, display 28;
- **spacing steps:** 2, 4, 6, 8, 12, 16, 20, 24;
- **corner radii:** 4, 6, 8, 12;
- **line widths:** 1 and 2;
- **timings:** a 120 ms fade and a 220 ms move.

Colors stay with the terminal theme (`UiThemes`, passed down as `tones`): the
chrome takes its colors from whatever theme the terminal uses. That is the main
constraint for any design.

Before this, the QML used 12 type sizes, 10 radii and about 14 spacing values.
The first pass (2026-11-08) moved every literal type size, radius, border width,
timing and spacing property to the nearest step, without redesigning anything:
- dialog titles were 18 or 22 and are now all 20;
- headings of 15–17 are now 16;
- spacing of 3 and 5 is now 4, 10 is now 12, 14 is now 16, and 18 is now 20;
- dialog radii of 10 are now 12.

Dots, badges and pills keep a radius of half their size. Positions and sizes
inside layouts (`x`, `y`, widths) still use numbers of their own; they move to
the spacing steps as the designer touches each surface.

## Gallery

Commands → **Design gallery** opens `Gallery.qml` over the main area; Escape or
Close leaves it. It shows the shared components under three terminal themes:
the workspace's own, Workbench Dawn (light) and Dracula (saturated):
- the type steps with their roles;
- buttons: normal, hover, pressed, focus, selected, disabled, primary, primary
  with focus, and icon-only;
- a popup surface with menu items: normal, hover, focus, checked, disabled;
- key chips, the accent, ready and waiting marks, the radii and the spacing
  steps.

Below the columns, **Band in place** puts the window's own parts together
under each theme with sample workspaces and terminals: the top bar
(`TopBar.qml`), the sidebar rows (`SidebarWorkspace.qml`, `SidebarPane.qml`)
and pane headers (`PaneHeader.qml`), focused and not, with an agent needing
input, uncommitted changes and a terminal's own colors. The window uses the
same components, so the gallery shows what Band shows.

Hover, pressed and focus are shown without a pointer through a `preview`
property on `ChromeButton` and `ChromeMenuItem`. The columns sit side by side
when they fit, at least 340 px each, and below each other otherwise. The UI
test opens it from Commands and saves `design-gallery.png`.

## Following Rex

- On macOS the application menu is in the system menu bar, not behind a button
  in the top bar ([minimal chrome](minimal-chrome.md)).
- In the sidebar the caret that opens a workspace's panes sits on the right of
  its name, before the remove button, so the names line up with the left edge.
- One bar at the top: the system title bar folds into Band's top bar by default
  (`integrated-title-bar`), which keeps the pane strip.
- Fewer layers in the sidebar: no panel title (Keyboard shortcuts live in the
  menus, the command menu and their chord); workspaces as small bold section headers,
  all open until closed (the current one in full color, the others muted, the
  count and activity dots only while closed, the dots right after the name);
  the caret and remove button only on hover or keyboard focus, with the hover
  background across the whole header; and each terminal on one line, the
  folder and branch muted after the name (two lines until 2026-11-11).
- One sidebar view: workspaces with their panes. No rail (owner, 2026-11-12;
  a 44 px icon column on the left before that): kind icons at the panel's top
  filter it (Shells, Apps, Hosts, Agents; one at a time; the shown one again
  clears it), and the sidebar toggle at the top bar's left is All panes: it
  clears the filters, or shows and hides the sidebar, and carries the count
  of agents that need input. The pin sits at the panel's foot, on the right. Saved hosts (connect and remove on hover) follow with the hosts
  filter; an agent row's details button shows on hover. The "new" actions sit
  at the foot as a row of small icons, each the kind's glyph with a plus,
  their names and chords in the tooltip (owner, 2026-11-12; a column of text
  actions before that).
- On macOS every type step is a pixel smaller.
- Commands is a search field over a list, high in the window: no title, key
  legend or Done button (Escape or a click outside closes it), the context in
  the field's placeholder, and one-line rows (owner, 2026-11-12): the title,
  then muted after it the reason a command is unavailable or the highlighted
  row's detail, and the shortcut as plain glyphs ("⌘⇧P", "Super+Alt+→").
  Menus and tooltips show shortcuts the same way; Welcome's keys page and
  Keyboard shortcuts keep the key chips.
- Add applications follows: the search heads it, with the app count and
  Sources beside it; no subtitle, key legend or Done.
- Appearance, New workspace, Rename, the folder and host dialogs follow the
  window's tones (they had a fixed dark palette), and every dialog puts its
  decision on the right with the main action last and highlighted; focus
  still starts on Cancel in confirmations.
- Settings in cards (owner, 2026-11-12): Configuration, Terminal text and
  Shortcut settings group their rows on soft rounded panels with hairlines
  between them, under a heading (`SettingsCard`, `SettingsRow`).
- Panes are one panel in the workspace's terminal background with a hairline
  border and the header blended in; no frame marks focus (an accent frame
  until 2026-11-11). The focused pane's name is in full color, the others
  muted, and its hairline is a little brighter, tinted toward the accent, with
  a faint glow just inside (owner, 2026-11-12; a thin accent line along the
  top of the header before that); the cursor, the dim and the sidebar show
  the rest.

### First round from the inventory (2026-11-11)

The owner's Rex and Mac screenshots in the inventory led to four changes that
leave the layout alone:
- Text buttons are pills: a soft wash of the foreground at rest, deeper on
  hover, the accent for the main action. The top bar's Overview stays bare
  text (`quiet`).
- The current row (and any selected choice) is a soft pill with a thin
  outline instead of an accent fill.
- Sidebar panes take one line.
- Panes lose the accent frame and the separate header strip (above).

The top bar stays (owner, 2026-11-12). Folding it into the pinned sidebar's
top row, as Rex does, was tried and reverted: the owner prefers the top bar
with the pane markers in the middle. Not everything of Rex is better.

The sidebar's foot as small icons, one-line command rows with plain key
glyphs, settings in cards and no rail followed (owner, 2026-11-12), to be
judged in use like the rest; any of them can be reverted, as the top-bar fold
was. That leaves no layout item from the first round open.

Rex's sidebar is a level shallower than Band's (owner, 2026-11-11): its rows
are sessions (about a Band workspace; a stacked icon when one holds several
panes), under group headers ("Base", "Onboarding"), and panes are not listed.
Band lists each pane under its workspace, and keeps that (owner,
2026-11-11): Rex's local sessions are what Band's workspaces already are, and
Band runs one session per machine. The identifier Band needs is the machine,
not the session: a small muted machine header ("This Mac", a host with its
reachability mark) above that machine's workspaces, shown only once more than
one machine is involved, which arrives with the remote runtime
([evaluation](remote-runtime.md)). Plain host panes stay in the local
workspaces.

### Second round from a Mac screenshot (2026-11-12)

Five changes from the owner's screenshot of Band on the Mac, built there but
not yet looked at in the running app or the gallery, and not run through the
UI test (Linux only):
- Terminal text starts 16 px inside the pane (12 before) and keeps at least
  8 px below the last line; the header's icon and the top bar's workspace
  name sit on the same left edges as the text and the pane.
- A sidebar row's detail gives way a whole part at a time: "folder · branch"
  drops the branch before the folder is cut short.
- Rows and icon buttons are rounded rectangles like fields, and the current
  one is a wash without an outline (a pill with an outline before). Text
  buttons stay pills; a selected choice among them keeps its outline.
- Search and filter fields (`ContextSearch`) are a soft wash without a border;
  the accent line appears with keyboard focus.
- A third text tone, `faint` (half way between background and foreground),
  for sidebar details, a workspace's branch and the place in an unfocused
  pane's header; the pane's name is medium weight.

### Third round (2026-11-13)

The owner installed the second round on the Mac and kept it. Five more, built
and packaged there (the bundle check loads the client); not yet looked at in
the running app, and not run through the UI test (Linux only):
- A host pane whose place only repeats its name ("syros syros") shows the
  name alone, in the header and the sidebar.
- The focused pane's hairline is a quarter of the way to the accent (0.4
  before): with the rest softer it had become the hardest line in the window.
- The sidebar's kind filters, "new" icons and pin sit 18 px in (14 before),
  their glyphs on the rows' left edge.
- Small state changes fade over 120 ms (`Design.fade`, zero under reduced
  motion): a button's hover, press and selection, a search field's wash, the
  focused pane's hairline and name, the pane actions, and the top bar's
  markers. The dim fades in on the pane left behind and clears at once on the
  pane taking focus.
- Floating surfaces (menus, dialogs, the command menu, tooltips) cast a soft
  shadow (`SurfaceShadow`: stacked translucent rounded rectangles, no effects
  module).

Seen on the Mac afterwards (owner: it works). Unpinning the sidebar made it
blink away and back, the drawer fading in where the pinned panel had been;
it now opens in place and only the scrim fades in.

### Native chrome on macOS: the system material (2026-11-13)

The owner doubts a Qt client can reach the best Mac experience and asked
about a separate native client. Before that, native chrome inside the Qt
client: the first piece is the system's sidebar material
(`NSVisualEffectView`, behind-window blending) under the top bar and the
pinned sidebar, added by the macOS adapter (`bandSetWindowMaterial` in
`native/macos/window_title.mm`). The window is transparent on macOS, Band
paints the main area opaque (`windowFill`), and the top bar and sidebar are
their theme color at 50% (`Design.materialTint`; 72% at first, hardly visible) over the material, which
follows the terminal theme's light or dark. AppKit makes it opaque under
Reduce Transparency. Linux is unchanged: its adapter reports no material and
the window keeps its opaque color.

The owner saw it in the running window on 2026-11-13 and kept it at 50%.
Open points: the cost of behind-window blending while terminals repaint is
unmeasured. It reaches into AppKit's frame view to place the material under
Qt's view, which AppKit does not promise to keep working.

Added on 2026-11-14, built and packaged on the Mac but not yet seen in a
running window:

- The unpinned sidebar drawer shows the material too. The material lies under
  the whole Qt view, so the main area and the scrim must not paint where the
  drawer is: `WindowCutout` (`spikes/qt-input/window_cutout.cpp`) clears that
  rectangle, a transparent rectangle drawn without blending. A separate small
  window confirmed on the Mac (Metal) that it removes opaque, translucent and
  clipped items below it and leaves the ones above. It relies on the scene
  graph's depth buffer, the default renderer's behavior rather than a
  documented promise. It is only shown while the material is on, so Linux
  never draws it.
- `window-material = false` in `[view]` or `[macos.view]` paints the top bar
  and sidebar opaque again, live: the adapter hides its material view and
  Band fills the whole window. Settings shows the state on macOS.
- Menus are the system's on macOS: `ChromeMenu` asks Qt for a native popup
  (`Popup.Native`, an `NSMenu`), so the pane menu has the system's shape,
  animation and keyboard handling. A native item shows its text, check mark
  and enabled state only: the key hints and Band's tones are gone there, as
  in the menu bar. Linux keeps the drawn menu. Unverified: that closing a
  native menu still returns focus to the terminal (`onClosed`).
- Icons are SF Symbols on macOS: `bandSystemSymbol`
  (`native/macos/system_symbol.mm`) maps Band's icon names to system symbols
  and draws them in the icon's color; `ChromeIcon` uses that image when there
  is one. Names without a symbol keep Band's drawing ("filter-off" and the
  Linux window buttons), and the "-add" icons keep Band's small plus beside
  the system symbol. All icons were rendered to one image on the Mac and
  looked right there; in the running window they are unseen. Linux has no
  symbol set and draws as before.

### The accent means focus and selection only (2026-11-14)

The accent also marked uncommitted changes (the dot in a pane header, a
sidebar pane row and a collapsed workspace row) and a working agent's sidebar
icon, so one color carried three meanings. Now:

- accent: the focused pane, the selected row or marker, keyboard focus, the
  main action, text selection and drop targets;
- `waiting` (amber): something needs you; `ready` (green): an agent is done;
- `changed` (a new tone, the muted text color): uncommitted changes;
- a working agent's icon is the plain foreground, a step brighter than a
  shell's muted icon.

The gallery shows the fourth tone. Built and packaged on the Mac; unseen in a
running window and on Linux.

### The top bar's markers are a small map of the strip (2026-11-14)

The markers were equal pills, the focused one wider. Now a marker's width is
its pane's share of the window (a third 13 px, a half 16, two thirds 19, full
24, in the same 28 px slot), so the row reads as the strip in small. The
focused marker is the accent and a little taller. A pane that needs input is
amber and one whose agent is ready is green, on screen or not; the others are
muted on screen and fainter off it, as before. The focused marker keeps the
small amber dot when it needs input, since its own color is the accent.

The gallery's top bar shows the four widths and three states. Built and
packaged on the Mac; unseen in a running window and on Linux.

### The app icon (2026-11-14)

Band had no icon of its own. The owner chose "the strip" from four sketches
(the strip, a prompt on a band, stacked bands, a letter B): panes side by
side that run past both edges of a near-black tile, the focused one amber
with a prompt, the same picture as the top bar's markers. Amber is the
brand color for now; inside the app the accent still comes from the terminal
theme, and amber there means "needs input", which the owner has not yet
weighed. See [packaging](packaging.md#the-app-icon) for how it is made and
shipped. Since 2026-11-15 the icon is inside the app too: 40 px before the
name in About and 44 px at the right of the welcome's heading, where no step
gains height. Both read one picture, `band-icon.png`, which
`scripts/make-icon.py` draws with the rest. Built and packaged on the Mac;
unseen in a running window and on Linux.

### Two tones: the ground and the panes (2026-11-15)

After Herdr's native Mac app and Claude's desktop app, which the owner showed
as examples: both have one ground tone for the whole window and one lighter
tone for content, with almost no lines. Band's strip lay on the terminal
background, the same color as the panes, so only the hairline set a pane
apart, while the top bar and sidebar were a step darker. Now the ground under
the strip is the top bar's and sidebar's tone (`groundColor`, the `sidebar`
tone: on dark themes 30% toward black, on light ones the surface), and the
panes are cards a step lighter on it. Over the system material the bar and
sidebar stay translucent and the ground is the same tone, opaque.

Left as they were: the focused pane's mark (the tinted hairline and glow the
owner settled on 2026-11-12/13; Herdr's is a full accent outline) and the
title bar, which has been folded into the top bar by default since before
this step. Built and packaged on the Mac; unseen in a running window and on
Linux.

### A quieter sidebar (2026-11-15)

The owner found the sidebar busy beside Herdr's, which has a heading with a
plus and nothing else. Band's had three rows of controls around the list:
four kind filters with a badge, an always-present search field, and three
"new" icons with the pin at the foot — nine icons and a field. Now:
- One row heads the panel: search, the kind filter, and a plus at the right.
- The search field shows only while in use (opened by the button or the
  agents filter, focused, or holding text) and leaves when it loses focus
  empty.
- The four kind icons are one filter button with a menu (All panes, Shells,
  Apps, Hosts, Agents). At rest it is a funnel; a chosen kind shows as that
  kind's icon, selected. Choosing a kind takes two clicks instead of one. The
  waiting badge left the sidebar: the top bar's toggle carries it, and the
  Agents item names the count.
- The three "new" icons are one plus with a menu (New workspace…, Add
  applications…, New host pane…) with their chords.
- The pin is alone at the foot.
- A pane's row names one kind of place: the repository, or outside one the
  folder (owner, 2026-11-15, on seeing a path on one row, a repository on
  the next and nothing on a third). The branch is in the pane header and
  the tooltip. A first version left the place out for panes in their
  workspace's own folder; that was the "nothing". Host panes keep their
  destination.

- A running app's icon is muted like a shell's, as in its pane header (it
  was green, the "ready" tone, for every running app); a stopped app stays
  in the waiting tone. Color in the sidebar is now only an agent's state, a
  stopped app and uncommitted changes.

The SF Symbols are drawn at regular weight (medium before): the owner found
Band's icons heavy beside Claude's desktop app.

New icons: "search" and "filter" (SF Symbols `magnifyingglass` and
`line.3.horizontal.decrease` on macOS). Built and packaged on the Mac; unseen
in a running window. The Linux UI test was adapted to the menus but has not
been run.

### The AppKit trial, now the Mac client (2026-11-15)

The trial below convinced the owner the same day: the macOS client becomes
native ([roadmap](roadmap.md)). Its code moved to `native/macos/client`, one
file per part, with a CMake build; `just mac-client` opens it,
`just mac-client-test` runs its self-test (attach, keys, UTF-8 output, a
double-click selection, copy, paste and text input on a disposable `/bin/sh`,
its window behind the others). What follows is the trial as it went; where
it says `just appkit-trial`, read `just mac-client`.

Herdr's native Mac app raised the question of what AppKit would give Band
beside Qt. `just appkit-trial` built and opened a time-boxed answer,
`native/macos/appkit-spike/main.mm` (about 560 lines of Objective-C++, no
dependency beyond the Command Line Tools): a native window with a unified
toolbar, a source-list sidebar and a sideways-scrolling strip of pane cards.
Its terminals are real. Each pane starts a disposable `band-session` runtime,
attaches over the session socket with the existing frames, parses with
libghostty-vt and draws the grid with Core Text; keys go through
libghostty-vt's encoder. The runtime, the protocol and the VT library needed
no change, which is the first finding: the client boundary holds for a second
client.

Checked from the trial's own snapshot (`--snapshot FILE`, which also types a
command through the key path): the shells' prompts, typed input and its
output, colors, bold, UTF-8 and line wrap, the grid following the view's
size, the focused card's outline, and that quitting stops the runtimes and
removes their sockets. The snapshot cannot show the sidebar's material or the
toolbar; those, scrolling and resizing by hand are for the owner to look at.

Second step, the same day: `just appkit-trial --state ~/.local/state/band`
shows the saved workspaces. The trial reads the catalog through the session
service's read-only `catalog.read`, lists every workspace with its panes in
the sidebar, and puts the chosen workspace in the strip. Panes attach the
ordinary way with a snapshot (`ATS1` on the control endpoint, as the Qt
client does), never the takeover: a terminal the Band window has shows "Open
in another window". It starts, stops and recovers nothing and never writes
the catalog; quitting closes its sockets, which detaches. New panes exist
only in the disposable run. Checked: the snapshot attach on disposable
runtimes, and against the real state folder with Band open, where every pane
was politely refused. The owner then closed Band and used the trial on
their own workspaces (2026-11-15): attaching, typing and switching
workspaces all went well. Pane names are the catalog's ("Shell 2"), not the
running program, which the Qt client takes from the runtime's facts.

Third step, the same day: the input a day's use needs.
- Selection: the pointer's cell goes to libghostty-vt's selection gesture,
  which owns anchors, double-click words and triple-click lines, as in the
  Qt client; selected cells are drawn in a selection color.
- Copy and paste (Command+C, Command+V, the Edit menu): the selection as
  plain text, and paste through libghostty-vt's encoder (bracketed when the
  program asked for it).
- Text input through `NSTextInputClient`: control and editing keys go
  straight to the key encoder, everything else through the system's text
  input, so dead keys and input methods compose; a composition is drawn
  underlined at the cursor.
- Scrollback: vertical scrolling moves the viewport; sideways scrolling
  stays the strip's. Typing returns to the live screen.
- A held key repeats, the terminal default (owner, 2026-11-15): macOS's
  press-and-hold accent menu is off for the trial, as the Qt client already
  behaves; accents come from dead keys.

Checked from the snapshot run, which stays behind other windows and uses a
pasteboard of its own: a double click selects a word, copy and paste put it
at the prompt, and composed text ("é") arrives through `insertText`. Not
checked: a real dead key or input method, dragging a selection, the
scrollback by trackpad, and paste from the general clipboard; those are for
the owner's hands. The trial is about 960 lines now.

The client's second step (2026-11-15): the owner's look. `Settings.c` is a
C bridge to the shared headers in `spikes/qt-input/core`, so the Mac client
reads `config.conf` with the Qt client's own parser: the terminal theme
(bundled by name, or a file in `themes/`) and `[font]` (JetBrains Mono and
Fira Code from the checkout's `fonts/`, or an installed family; a missing
one gives the system's monospaced font). A workspace's own theme comes from
the snapshot the Qt client's Appearance saved
(`qt/workspace-appearance/ID.json`), read only. The theme colors the
terminal, selection and cursor; the card's line and header text are steps
between its background and foreground and the focus line is its cursor
color, as in the Qt client; the ground under the cards is 30% toward black
(the surface tone on light themes), and the window turns light or dark with
the theme. Checked in snapshots with the owner's config (an amber theme, the
configured font) and the first saved workspace (its own Cathode Amber), and
in the self-test (a theme text, and a config's theme and font through the
bridge). Not seen: a light theme, and the sidebar beside a themed strip.

The client's third step (2026-11-15): pane identity. A `Pane` follows its
runtime's context (`CTX2`) and agent (`WAT4`) subscriptions on the control
endpoint and presents them as the Qt client does: the program leads, the
place follows (repository and branch in the header, the repository or
outside one the folder in the sidebar), a dot marks uncommitted changes, and
an agent's state stands at the header's right. The self-test waits for the
shell's name and folder and for the folder after a `cd`. The owner looked
at it on their own workspaces, sidebar included: it looks good.

The sidebar stays the system's own while the panes take their theme (owner,
2026-11-15): no tint, no theme colors in the source list. An agent's state
there uses the system's orange and green.

The client's fourth step (2026-11-15): management. `SessionService` sends
the service one JSON request per connection and names back the runtime and
folder the service was started with (from `health`), as the service
requires of a changing request. The window keeps no catalog of its own: a
change is asked, and the catalog in the answer replaces the list, with the
panes that remain keeping their card, attachment and facts. File has New
Pane (Command+T), New Workspace… (Shift+Command+N, a folder chooser), Close
Pane… (Command+W) and Close Workspace…; closing a running pane or a
workspace asks first. A pane without a terminal says why and offers the one
thing to do: Start New Shell when its runtime stopped, Move Here when
another window has it. `just mac-client-test` now also starts a session
service on a temporary state folder and drives new, close, a stopped shell,
Move Here and workspaces against it; it leaves no process or file behind.
The owner then used it on their own workspaces (2026-11-15): all good.

The client's fifth step, begun (2026-11-15): Band's commands and keys. The
bridge hands over the shared command list (ID, title, description) and the
chords `config.conf` resolves to, including `modifiers` and the
`[macos.shortcuts]` layer. The Mac handles keys where it handles menu keys:
each command the client runs is a menu item with the owner's chord as its
key equivalent, so a chord never reaches the terminal, and an unbound
command is simply a menu item without a key. Commands (Command+Option+P by
default) is a panel in the system's menu material over the window: typing
narrows by words, arrows move, Return runs, Escape closes. It lists only
what the client can run now, and leaves out what does not apply (Start new
shell without a stopped pane). Width is a pane's share of the strip (cycle:
half, two thirds, one third; full), text size is the window's zoom over the
configured size; neither is saved yet. Close Pane keeps Command+W unless the
owner bound that chord. The self-test covers the defaults, a config with
`modifiers = Command` and an explicit binding, the menu key and symbols of a
chord, the Commands filter, and running focus, width and text-size commands.
Not seen: the menus and the panel in a window, and a real key press.

Still not in the trial, so proven by nothing here: mouse reporting to
programs, search, themes and per-terminal colors, config, creating, moving
or closing anything, recovering stopped shells, agent state, pane names
from the running program, accessibility of terminal content, and
performance under heavy output (every refresh redraws the whole grid). A
native Mac client would also mean a second client beside the Qt one that
Linux keeps, each feature built twice. The trial is not built by
`just check` or the package and ships nowhere.

## Still to do in stage 1

- The owner's look at the changes since 2026-11-13 in a running window (the
  system material, native menus, SF Symbols, the accent, the markers and the
  icon), on the Mac and on Linux.
- The inventory was filled and reviewed on 2026-11-11 (the first round above).
  `just design-inventory` writes `.local/artifacts/inventory/index.html`,
  Band's UI test screenshots per task beside Rex (`rex/<task>.png`) and Band
  on the Mac (`macos/<task>.png`), dropped into that folder by hand. Running
  it again is only useful to set the current state beside Rex; its Band
  column comes from the Linux UI test and shows nothing Mac-specific.
