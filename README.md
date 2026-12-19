# grim-ui

A full-screen console UI for [grim](../grimoire). It never reimplements vault
or crypto logic: every operation shells out to the `grim` binary, which remains
the single source of truth.

Status: **first implementation (pass 1 — skeleton + browse)**. See
[`docs/DESIGN.md`](docs/DESIGN.md) for the full design and
[`docs/IMPLEMENTATION_PLAN.md`](docs/IMPLEMENTATION_PLAN.md) for the task plan.

## Requirements

- Nim ≥ 2.2.12 (the same constraint as grim)
- [`atlas`](https://github.com/nim-lang/atlas) for dependency management
- A working `grim` binary (`GRIM_BIN` → `PATH` → `./grim`)
- gpg / gpg-agent (used by grim)

## Setup

Dependencies are managed with atlas, not `nimble install`:

```bash
atlas init
atlas use https://github.com/johnnovak/illwill
atlas install
atlas pin          # commit atlas.lock; deps/ is gitignored
```

Build and run:

```bash
nimble build               # emits ./grim-ui (namedBin maps grim_ui -> grim-ui)
grim-ui --version          # prints grim-ui and the version (also -v, version)
GRIM_BIN=/path/to/grim ./grim-ui
just build                 # optional release build into dist/ via the Justfile
```

Release versioning mirrors [grim](../grimoire): `grimoire_tui.nimble` and
`src/grim_ui/cli.nim` stay in sync (`just check-version`; `just bump-version
X.Y.Z` updates both).

## Keys

Keys are context-aware: navigation is global, actions follow the focused pane.
The status legend and `?` help change with the pane. `n` is reserved/unbound.
Inside a form, `Tab`/`Down` and `Up` move across fields and the `[OK]` /
`[Cancel]` buttons; only `Enter` on `[OK]` submits (a failed command keeps the
form open and shows the error inside the dialog). Confirm dialogs use the same
`[Yes]` / `[Cancel]` pattern (`Y` still accepts).

Global:

| Key | Action |
|---|---|
| `j/k`, `↑/↓` | move selection |
| `g/G` | top / bottom |
| `Tab` / `Shift-Tab` | cycle panes forward / backward |
| `Enter` / `Esc` | open / go back |
| `/` | live filter |
| `:` | command palette |
| `?` | context-aware help |
| `q`, `Ctrl-C` | quit and restore the terminal |

VAULTS pane:

| Key | Action |
|---|---|
| `c` | create vault (asks for location) |
| `e` | edit vault |
| `d` | delete vault and its items (confirm → `--force`) |
| `s` | set default vault (`grim vault use`) |
| `r` | re-encrypt vault (`grim vault rotate-secret`; new symmetric key for all items) |

ITEMS / DETAIL panes (same item context):

| Key | Action |
|---|---|
| `c` | create secret (masked form) |
| `C` | create op-style item (JSON form) |
| `e` | edit selected item / secret |
| `d` | delete selected item / secret (confirm → `--force`) |
| `r` | reveal concealed values (~10 s) |
| `y` | copy reference — cycles `grim://` → `op://` (starts with `grim://`) |
| `p` | copy plaintext (only while revealed) |

Palette commands: `help`, `quit`, `filter`, `reveal`, `copy [value]`,
`secret create|edit`, `item create|edit`,
`vault create|edit|delete|re-encrypt`, `service account`, `run <command>`,
`read <ref>`, `inject -i <file> -o <file>`, `account`.

On first run, if grim reports no vaults, grim-ui opens the vault-create form
immediately. Cancelling it leaves a hint in the status bar; press `c` in the
VAULTS pane to create one later.

The `vault create` recipient field offers a pick list of secret GPG keys
(read-only `gpg --list-secret-keys`): with that field focused, `Enter` opens the
list, `Up`/`Down` move, and `Enter` selects the key's fingerprint. Each row
shows expiry (`expires YYYY-MM-DD`, `no expiry`, or `EXPIRED …`). Typing in the
field still accepts a custom recipient (email/key id/fingerprint).

`vault create` also asks for a **Location**: `h` (pre-selected) uses grim's
normal resolution (`GRIM_HOME`, else nearest `.grimoire`, else `~/.grimoire`);
`c` creates `./.grimoire` in the current directory and switches grim-ui to that
home for subsequent operations. Typing in the location field replaces the
current choice. A description is applied with a follow-up `grim vault edit`,
because `grim vault create --format json` has no `--description` flag.
`run` splits the command on whitespace into an argv array (no shell parsing, no
quoting support yet). `read` will not display or copy plaintext unless a reveal
is active.

Mouse: click a pane to select it and an item to open it; scroll moves the
active list. Mouse reporting is suspended while a text field is open so pointer
movement cannot insert escape-sequence fragments into the field.

## Mouse and terminal copy

grim-ui runs on the terminal **alternate screen**. By default it does **not**
enable mouse reporting, so you can drag to select on-screen text and copy with
your terminal as usual (keyboard navigation is always available).

Click/scroll pane navigation is opt-in:

```bash
export GRIM_UI_MOUSE=1
./grim-ui
```

With capture enabled, the app receives mouse events instead of the terminal. Many
emulators still allow **Shift+drag** to select text; otherwise unset
`GRIM_UI_MOUSE` to copy normally.

## Security model

- Concealed values are never drawn without an explicit, timed `r` reveal.
- Every grim call is wrapped in the **universal suspend guard**: illwill is
  deinitialised, pending input is flushed with `tcFlush`, grim runs synchronously
  with inherited stdio and no key polling, then illwill is re-initialised with a
  full redraw. This hands a clean terminal to gpg pinentry and closes the input
  race. See `docs/gpg-passphrase-options.md`.
- `GPG_TTY` is set at startup when unset.

## Tests

```bash
nimble test
# or individually:
nim c -r --hints:off --path:src tests/tgrimclient.nim
nim c -r --hints:off --path:src tests/tfilter.nim
nim c -r --hints:off --path:src tests/tintegration.nim
```
