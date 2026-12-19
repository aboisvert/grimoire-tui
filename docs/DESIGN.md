# grimoire-tui — design

`grimoire-tui` is a sister project to [grimoire](../grimoire). It provides a
full-screen, text-oriented UI (invoked as **`grim-ui`**) for the `grim` CLI.
It does **not** reimplement any crypto or vault logic: every operation goes
through the `grim` binary, which remains the single source of truth.

Status: **design**. Implementation proceeds in the passes listed at the end.

---

## 1. Library decision

### Recommended: [illwill](https://github.com/johnnovak/illwill)

| Library | Type | Activity | Verdict |
|---|---|---|---|
| **illwill** | pure Nim, no deps | commit May 2026 | **recommended** |
| [illwillWidgets](https://github.com/enthus1ast/illwillWidgets) | widgets on illwill | small community add-on | optional layer |
| [nim-notcurses](https://github.com/michaelsbradleyjr/nim-notcurses) | native C wrapper | API marked experimental | overkill |
| ncurses bindings | native C wrapper | low-level | dated UX |

Why illwill:

- `nimble install illwill`; WTFPL license; no terminfo database and no native
  libraries. This matches grim's dependency-light, local-first character.
- Actively maintained (latest commit `db080b4`, 2026-05-15).
- Cross-platform (Linux, macOS, Windows), UTF-8 box drawing, colors,
  double-buffered virtual terminal buffers, non-blocking keyboard including
  special keys and combinations, mouse support with modifiers, full-screen
  mode that restores the terminal on exit (POSIX), SIGTSTP/SIGCONT handling.
- Immediate-mode rendering: rebuild a frame from application state, then diff
  it to the terminal. This is a natural fit for a state-driven dashboard.

Approach: use illwill's box-drawing and color primitives directly and build a
small internal widget kit (pane, list, modal, status bar, masked input). This
keeps full control over aesthetics and over security-sensitive behavior such as
masked entry and timed reveal. Do not take a dependency on illwillWidgets in
the first pass; revisit only if it saves real work.

Integration constraint: the TUI supplies secret values to grim with
`--value` / `--stdin`. It must never rely on grim's interactive prompt
(`grim secret create` on a TTY calls `stty -echo` and `readLine`).

> grim already invokes gpg with `--batch` everywhere (`src/grimoire/gpg.nim`),
> and uses `--pinentry-mode loopback --passphrase-fd 0` for symmetric keys, so
> there is no ordinary interactive gpg prompt on grim's own stdin. The
> gpg-agent / pinentry path is a separate concern — see section 7.

---

## 2. Screen layout

Full screen, three panes, a title bar, and a contextual key legend plus status
line at the bottom:

```
┌─ grim-ui ────────────────────────────────────────────────┐
│ VAULTS (3)   │ ITEMS (12)              │ DETAIL           │
│ ▸ Automation★│ ▸ API key     LOGIN     │ Title: API key   │
│   Personal   │ ▸ db-pass     PASSWORD  │ Vault: Automation│
│   Work       │ ▸ wifi        PASSWORD  │ user: alice      │
│              │ ▸ ssh-key     SSH_KEY   │ pass: •••••• [r]  │
│              │                         │ ref: op://Auto/… │
├──────────────┴─────────────────────────┴──────────────────┤
│ j/k move · Tab pane · / filter · : cmd · ? help · q quit  │
│ Automation vault · local account · last: ok (0)           │
└────────────────────────────────────────────────────────────┘
```

`★` marks the default vault. Category drives the icon. The detail pane shows
field labels and values, a `reference` line, and timestamps. Concealed values
render as `••••••` with a `[r] reveal` hint.

Overlays (modal layer above the frame):

- live filter bar above the active list
- command palette (`:`)
- forms: create/edit secret, create/edit vault, rotate secret, service account
- confirmation dialog for destructive actions
- help (`?`)
- transient toast for the last grim result / error

---

## 3. Modes and navigation

Modes: `browse` (default), `filter`, `palette`, `form`, `confirm`, `help`.
`Esc` pops one layer; `q` / `Ctrl-C` quits with terminal restore.

Keys are **context-aware**: navigation is global, action keys follow the
focused pane. The status-bar legend and `?` help change with the pane. Overlays
(`filter`, `palette`, `form`, `confirm`, `help`) capture keys until closed.

Global (any pane):

| Key | Action |
|---|---|
| `j/k`, `↑/↓` | move selection in active pane |
| `g/G` | top / bottom |
| `Tab` / `Shift-Tab` | cycle panes forward / backward |
| `Enter` / `Esc` | drill into vault / open item detail; go back |
| `/` | filter active list (live substring / fuzzy match) |
| `:` | command palette (escape hatch for every command) |
| `?` | context-aware help |
| `q`, `Ctrl-C` | quit, restore terminal, clear revealed values |

VAULTS pane (acts on the selected vault):

| Key | Action |
|---|---|
| `c` | create vault (asks for HOME/GRIM_HOME vs current dir) |
| `e` | edit vault metadata / encryption |
| `d` | delete vault and its items (in-app confirm → `--force`) |
| `s` | set default vault (`grim vault use`) |
| `r` | re-encrypt vault (`grim vault rotate-secret`) |

ITEMS and DETAIL panes (share one item context):

| Key | Action |
|---|---|
| `c` | create secret (masked form → `grim secret create`) |
| `C` | create op-style item (JSON form → `grim item create -`) |
| `e` | edit selected item / secret |
| `d` | delete selected item / secret (in-app confirm → `--force`) |
| `r` | reveal concealed fields (timed ~10 s) |
| `y` | copy reference — cycles `grim://` then `op://` (never reveals) |
| `p` | copy plaintext value (requires active reveal) |

`n` is reserved/unbound.

Mouse (illwill `mouse=true`): click to select pane/item, click buttons in
modals; scroll to move lists.

---

## 4. How grim-ui talks to grim

```
Keyboard / mouse → illwill event loop → app state → render frame → terminal
                                      ↓
                          GrimClient.exec(args array)
                                      ↓
                                   grim binary
                              ↙          ↘
                    vaults/items/*.json   gpg --batch → gpg-agent
                                      ↓
                            JSON on stdout → app state
```

A thin `grimclient.nim` wraps `osproc.startProcess`:

- pass arguments as an **array** (never a shell string);
- capture stdout and stderr; check the exit code before parsing JSON;
- exit `0` = success, `1` = `grim: ...` runtime error (show as toast),
  `2` = usage error, other = child exit code from `grim run`;
- inherit the environment so `GRIM_HOME`, `GRIM_VAULT`,
  `OP_SERVICE_ACCOUNT_TOKEN`, `GRIM_BIN`, etc. keep working;
- locate the binary via `GRIM_BIN`, `PATH`, then `./grim`.

Command mapping:

| UI action | grim call |
|---|---|
| load vaults | `grim vault list --format json` (+ `vault get` for metadata) |
| load items | `grim item list --format json [--vault id]` |
| item detail | `grim item get <id> --vault <id> --format json` (no reveal) |
| reveal | same call with `--reveal` — held in memory only |
| create / edit secret | `grim secret create/edit <title> --vault <id> --value <val>` |
| delete secret | `grim secret delete <title> --vault <id> --force` (after in-app confirm) |
| vault create/use/edit/rotate | corresponding `grim vault ...` commands |
| reference | `grim read <ref>`, `grim inject -i ... -o ...` |
| run | `grim run [--env-file ...] -- <command>` |
| service account | `grim service-account create ... --raw` |
| account | `grim account list --format json` |

**Every grim call is wrapped in the terminal-suspension guard (option A,
section 7): `illwillDeinit()` → drain pending input → run grim synchronously
with inherited stdio → re-init and force a full redraw.** No `getKey()` polling
happens while grim runs, which is what closes the input race. Metadata-only
calls may be exempted later under option B. `grim run` must always suspend
because it execs a child with inherited streams.

---

## 5. Security model

- **Conceal by default.** Concealed field values are never drawn unless reveal
  is active. `value` / `value_enc` from grim JSON are only read when needed.
- **Timed, scoped reveal.** 10-second countdown in the status bar; auto-clear
  on pane change, modal open, focus loss, or quit. Clear in-memory plaintext
  on conceal and on exit.
- **No leakage paths.** Args are passed as arrays (no shell), nothing is
  logged, the TUI never writes plaintext to disk. Clipboard plaintext requires
  an active reveal; copying a `op://` reference never reveals anything.
- **Safe deletes.** In-app confirmation first; `--force` is passed to grim
  only after the user confirms. grim's own TTY confirmation prompt is never
  used.
- **Clean exit.** `setControlCHook` plus `illwillDeinit()` + `showCursor()`
  restore the terminal on Ctrl-C and normal exit. The hook must tolerate being
  invoked while the terminal is suspended (section 7).

---

## 6. Project layout and build

```
grimoire-tui/
  docs/DESIGN.md
  grimoire-tui.nimble       # version, requires nim >= 2.2.12, requires illwill
  config.nims               # switch("path", thisDir/"src"), like grim
  src/
    grim_ui.nim             # entry point
    grim_ui/
      app.nim               # state machine, main loop
      theme.nim             # colors, glyphs, box style
      layout.nim            # rect math, panes, rendering helpers
      widgets.nim           # pane, list, modal, input, masked input, statusbar
      grimclient.nim        # shell out to grim, parse JSON, errors, suspend guard
      model.nim             # Vault, Item, Field types
      views/
        browse.nim          # three-pane master-detail
        forms.nim           # vault/secret/rotate/service-account forms
        palette.nim         # command palette
        help.nim            # keybinding/help overlay
      util.nim              # clipboard, fuzzy filter, timed reveal, terminal guard
  tests/
    tgrimclient.nim
    tfilter.nim
  README.md
```

`nimble build` emits `grim-ui` via `namedBin = {"grim_ui": "grim-ui"}.toTable`,
mirroring grim's `grimoire` → `grim` mapping (Nim module names cannot contain
hyphens). Requires Nim ≥ 2.2.12 to match grim; the only new dependency is
illwill. No native libraries are required.

---

## 7. Open design decision: GPG passphrase / pinentry

This is the one genuinely hard integration problem. The full analysis, all
four options, the decision record, and the triggers for revisiting it live in
[gpg-passphrase-options.md](gpg-passphrase-options.md).

Facts established from the code:

- `grim` runs gpg with `--batch` (`gpg.nim`), so there is no conventional
  interactive gpg prompt on grim's own stdin. Symmetric operations use
  `--pinentry-mode loopback --passphrase-fd 0`.
- Private-key decryption (`decryptArmor`, `decryptGpgFile`) does **not** use
  loopback. It relies on gpg-agent, which selects a `pinentry` program
  (graphical, `pinentry-curses`, or `pinentry-tty`).
- illwill's full-screen mode uses the alternate screen (`\e[?1049h`), disables
  `ICANON`/`ECHO` on stdin, enables SGR mouse reporting, and hides the cursor;
  `illwillDeinit()` reverses all of that.

Failure modes when a terminal pinentry fires while the TUI is live:

1. **Display corruption** — two programs own the screen / terminal modes.
2. **Input race** — both read the same tty. Passphrase characters can be
   consumed by the TUI's `getKey()` loop and interpreted as commands (a `d`
   could trigger delete). This is both a UX bug and a security issue.
3. **`grim run` child** — child processes inherit the terminal and can scribble
   on the alternate screen.

This is a known class of bug (see opencode#13380 and the equivalent Claude Code
issues). Candidate mitigations:

- **A — universal suspend guard (baseline).** Before a grim call that might
  decrypt: `illwillDeinit()` → drain pending input (`tcflush`) → run grim
  synchronously with inherited stdio → re-init illwill and force a full redraw.
  Correct for graphical, curses, and tty pinentry; costs a screen flash.
- **B — selective guard.** Same as A, but only for calls classified as
  decrypting; metadata-only calls run in a worker thread with a spinner.
  Lower jank, higher classification risk.
- **C — own the passphrase.** Prompt in a masked TUI modal and prime the
  gpg-agent cache (loopback decrypt of a throwaway blob, or
  `gpg-preset-passphrase` with `allow-preset-passphrase`), so pinentry never
  appears. Best UX; needs setup / keygrip handling and a fallback.
- **D — extend grim** with a passphrase-FD hook (e.g. `GRIM_GPG_PASSPHRASE_FD`)
  so all private-key decrypts use loopback with a TUI-supplied fd. Cleanest
  architecture, but crosses the project boundary and changes grim.

**Decision: implement A first.** It is the correctness baseline: it never has
to guess which pinentry the agent will choose, and it never lets the TUI read
input during a decrypt. B, C and D can be layered on top later, with A as the
fallback. See [gpg-passphrase-options.md](gpg-passphrase-options.md) for the
full trade-offs and review triggers.

---

## 8. Implementation passes

1. **Skeleton** — illwill init/deinit, three-pane frame, vault list via grim,
   help and quit; universal terminal-suspend guard in `grimclient.nim`.
2. **Browse** — item list + concealed detail, filter, navigation, theming,
   timed reveal; every grim call goes through the guard.
3. **Actions** — create/edit/delete secret, vault use/create, read and copy
   reference, service accounts.
4. **Polish** — modals, command palette, mouse, error toasts, pinentry fast
   path if chosen, tests, README.
