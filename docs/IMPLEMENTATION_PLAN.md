# grimoire-tui — implementation plan (first pass)

Status: **planning only**. No implementation code has been written and grim has not been modified.
Scope: a runnable `grim-ui` that shells out to `grim` for every operation, following the four passes in `DESIGN.md` §8 and the Option A decision in `gpg-passphrase-options.md`.
Additional requirement from the user: **both `op://` and `grim://` references must be supported** (see T6).

---

## 1. Verified assumptions — docs vs. grim's actual CLI/source

All citations are from `/home/boisvert/nim/grimoire` at the current checkout. "Match" means the design is correct; "Corrected" means the design needs a change.

### Build / packaging

| Design claim | Verdict | Evidence |
|---|---|---|
| `namedBin = {"grim_ui": "grim-ui"}.toTable`, entry `src/grim_ui.nim`, Nim ≥ 2.2.12 | **Match** | `grimoire.nimble:10-11` has `bin = @["grimoire"]`, `namedBin = {"grimoire": "grim"}.toTable`; `grimoire.nimble:13` has `requires "nim >= 2.2.12"`. The same mapping with `grim_ui` → `grim-ui` is correct because Nim identifiers cannot contain a hyphen. |
| `config.nims` switches the path to `src` | **Match** | `config.nims:8-9`: `import std/os` then `switch("path", joinPath(thisDir(), "src"))`. Tests additionally need `tests/config.nims:1`: `switch("path", "$projectDir/../src")` (mirroring grim). |
| Only new dependency is illwill, no native libs | **Match as a decision** | grim's own deps are `checksums`, `regex` (`grimoire.nimble:14-15`); adding `requires "illwill"` to the new package is the only new one. illwill is pure Nim. |
| Dependency management via **`atlas`** (new user requirement) | **New requirement — overrides `nimble install illwill`** | `atlas` 0.14.2 is installed at `~/.nimble/bin/atlas` ("Nim Package Cloner", Andreas Rumpf). `atlas init` creates the workspace and `deps/atlas.config` (`atlas.nim:161-173` in `~/.nimble/pkgs2/atlas-0.14.2-…/atlas.nim`); `atlas use <url\|pkgname>` patches the Nimble file and installs (`atlas.nim:549-564`); `atlas install` installs from the Nimble file (`:540-544`); `atlas pin` writes `atlas.lock` (`:593-596`); `atlas env <nimversion>` sets up a Nim virtual environment (`:603-605`). A working local example is `/home/boisvert/nim/sigils`: `nim.cfg:1-12` contains an Atlas section (`--noNimblePath`, `--path:"deps/…"`), `deps/atlas.config` exists, and `.gitignore` excludes `deps/`. `atlas search illwill` currently fails here with a GitHub-search parse error, so add illwill by its explicit URL from DESIGN §1. |

### CLI surface (all DESIGN §4 mappings checked)

| DESIGN mapping | Verdict | Evidence / correction |
|---|---|---|
| `grim vault list --format json` | **Match, shape corrected** | `commands.nim:12-39`. JSON is an array of **only** `{"id","name"}` (`:38`). `description`/`updated` exist only in human format (`:46,50-56`). DESIGN's "+ `vault get` for metadata" is therefore required, not optional. |
| `grim vault get <id> --format json` | **Match** | `commands.nim:58-91`: `{id, description, gpg_recipient, created, updated}` plus `secret` only when set (`:89-90`). |
| `grim item list --format json [--vault id]` | **Match, with constraint** | `opcmd.nim:98-137`; `--format json` is mandatory — `skipFormatFlag` (`opcmd.nim:10-14`) rejects anything else, despite `cli.nim:51` omitting the flag in help text. Summary shape from `items.nim:114-127`: `{id, title, category, vault:{id,name}, version?, created_at?, updated_at?}`. |
| `grim item get <id> --vault <id> --format json` and same with `--reveal` | **Match** | `opcmd.nim:139-210`; `--vault` is required for single get (`:203-204`). Without `--reveal`, concealed `value`/`value_enc` are stripped and an `op://` `reference` is added (`items.nim:136-154`); with `--reveal` fields are decrypted (`items.nim:136-138`). This confirms the design's "read `value`/`value_enc` only when needed". |
| `grim secret create/edit <title> --vault <id> --value <val>` | **Match, with safer alternative** | `commands.nim:439-539`; flags are `--value <text>` / `--stdin` (`cli.nim:163-176`). On a TTY, create/edit call the interactive `readSecretPrompt` with `stty -echo` and confirmation (`commands.nim:482`, `cli.nim:136-161`) — the TUI must always pass `--value` or `--stdin`. Empty values are rejected (`cli.nim:175-176`), create fails if the title exists (`commands.nim:483-484`), edit upserts (`:539`). Prefer `--stdin`: `--value` exposes the secret in the process argv. |
| `grim secret delete <title> --vault <id> --force` | **Match** | `commands.nim:541-575`; without `--force` grim prompts `Delete secret <id>? [y/N]` on a TTY and refuses on non-TTY (`:568-574`). In-app confirm then `--force` is correct. |
| `grim vault use/create/edit/rotate` | **Match, signatures corrected** | `use <id>` (`commands.nim:339-342`); `create` human mode **requires** `--gpg-recipient`, JSON mode makes it optional (`commands.nim:117-156`, `opcmd.nim:35-96`); `rotate-secret <newSecretId> [--vault] [--value|--stdin]` has a **positional** new secret id (`commands.nim:249-309`). |
| `grim read <ref>`, `grim inject -i -o` | **Match** | `commands.nim:577-599` (`--no-newline` also exists) and `:601-630` (short flags `-i`/`-o` parsed as `"i"`/`"o"`). |
| `grim run [--env-file ...] -- <command>` | **Match** | `commands.nim:650-698`; `--` is required (`:655`, `:674-675`); child is started with `{poUsePath, poParentStreams}` and its exit code is returned via `quit(code)` (`:693-698`). |
| `grim service-account create ... --raw` | **Match** | `opcmd.nim:292-342`; the raw `ops_…` token is printed once to stdout (`:342`) — treat it as plaintext/reveal-only. Cannot run with `OP_SERVICE_ACCOUNT_TOKEN` set (`:334-335`). |
| `grim account list --format json` | **Match, shape corrected** | `opcmd.nim:16-33`. Returns a JSON **object** (`{"id","name","email"}` from `auth.nim:67-78`), not an array. |

### Exit codes, errors, environment

| DESIGN claim | Verdict | Evidence |
|---|---|---|
| 0 / 1 / 2 / child code mapping; `grim: ...` stderr | **Match** | `USAGE.md:22-31`; `grimoire.nim:4-12` (`UsageError` → `quit(2)`, `CatchableError` → `quit(1)`, both prefixed `grim: `); child code from `commands.nim:698`. |
| Inherit environment; `GRIM_HOME`, `GRIM_VAULT`, `OP_SERVICE_ACCOUNT_TOKEN` | **Match** | `store.nim:40` (GRIM_HOME), `store.nim:202` (GRIM_VAULT), `secretshome.nim:29` (SECRETS_HOME), `opcmd.nim:334` / `auth.nim:129` (OP_SERVICE_ACCOUNT_TOKEN). **No `GRIM_BIN` reference exists in grim's source** — it is a TUI-side resolution variable, as the design intends. |

### GPG / pinentry decision record

| Claim | Verdict | Evidence |
|---|---|---|
| gpg runs with `--batch` everywhere; loopback only for symmetric keys | **Match** | `gpg.nim:15-32` (`runGpg`, `{poUsePath, poStdErrToStdOut}`, stdinData written then closed); `--batch` at `:50,71,80,87,91,103,114,131`; `decryptArmor`/`decryptGpgFile` at `:86-91` have **no** `--pinentry-mode`; symmetric encrypt/decrypt at `:103-105` and `:114-116` use `--pinentry-mode loopback --passphrase-fd 0`. |
| A symmetric vault re-decrypts its external key on every read/write | **Match, with nuance** | `items.nim:65-75` routes every field encrypt/decrypt through `vaultSymmetricPassphrase`, which caches **per grim process** (`secretshome.nim:93-101`). Each separate `grim-ui` call is a new process, so the key file is decrypted again on each TUI operation. |
| Option A's `tcFlush(cint(STDIN_FILENO), TCIFLUSH)` compiles | **Match (per decision record)** | `gpg-passphrase-options.md:125-126` states it was verified against the Nim 2.2.10 toolchain. Re-verify on 2.2.12 during T2. |

### Reference schemes (user clarification: support both)

| Fact | Evidence |
|---|---|
| grim **generates** `op://` references; format is `op://<vault-name>/<item-title>/<field-id>` with URL-encoded parts | `items.nim:107-112` (`fieldReference`), added to concealed fields when not revealing at `items.nim:149-152`. |
| grim **parses and resolves** both `op://` and `grim://` | `reference.nim:19-34` (`parseGrimRef`), `:36-49` (`parseOpRef`), `:51-64` (`refPlaintext`); `grim read` dispatches both at `commands.nim:596`. |
| `grim://` is **secret-title-scoped**: `grim://<vault>/<secret>[/value]`, no field level | `reference.nim:19-34`: strips `/value`, requires exactly one `/` after the vault, rejects further `/` or spaces in the secret part. So a field-specific `grim://` is **not expressible**; only PASSWORD-secret values map cleanly. Minor doc inconsistency: the usage error at `commands.nim:595` mentions only `grim://`. |

### Things that could not be fully verified / need care

- **`op://` reference from field metadata:** the exact `label` vs `id` used for a field comes from the item template; the shipped code uses `field["id"]` (`items.nim:150`). The TUI should copy grim's own `reference` string verbatim rather than rebuild it.
- **Default-vault `★` marker:** **not exposed by any grim CLI command.** `vault list --format json` is id/name only; `vault get` has no default flag; `account list` is id/name/email. The value lives in `<GRIM_HOME>/config.properties` as `default.vault` (`store.nim:77-88`). Showing `★` therefore requires a decision (open question Q1).
- **Batch `item get -`** writes each document with `stdout.write formatJson(...)` and no separator (`opcmd.nim:201`); the TUI must avoid batch mode and issue single-item gets.
- `readValueInput` reads piped stdin when non-TTY (`cli.nim:171-172`) — the suspend guard must not leave stdin connected to the terminal when supplying `--stdin`, or the value read could block.
- Terminal behaviour (alt screen, pinentry, Ctrl-C mid-suspend) **cannot be verified in this session** (`tty` reports `not a tty`). It needs human smoke checks in a real terminal.

---

## 2. Task breakdown

Conventions: `nimble build` is run from `/home/boisvert/nim/grimoire-tui`. Test commands are copied from grim's `nimble test` style. `GRIM_BIN=/home/boisvert/nim/grimoire/grim` is the smoke-test grim; use a throwaway `GRIM_HOME`/`SECRETS_HOME` under `/tmp/opencode/` for all mutating smoke checks.

### T1 — Bootstrap, toolchain, and skeleton frame (Pass 1)
- **Goal:** a buildable project that emits `grim-ui` and shows a full-screen three-pane frame with help/quit and terminal restore.
- **Files:** `grimoire-tui.nimble`, `config.nims`, `tests/config.nims`, `.gitignore`, `nim.cfg` + `deps/atlas.config` + `atlas.lock` (all atlas-generated), `src/grim_ui.nim`, `src/grim_ui/app.nim`, `src/grim_ui/theme.nim`, `src/grim_ui/layout.nim`, `src/grim_ui/widgets.nim` (stubs), `README.md` (stub).
- **Notes:** create `grimoire-tui.nimble` first (`bin = @["grim_ui"]`, `namedBin = {"grim_ui": "grim-ui"}.toTable`, `requires "nim >= 2.2.12"`, `requires "illwill"`), then set up dependencies **with atlas, not `nimble install`**: `atlas init` → `atlas use https://github.com/johnnovak/illwill` (patches the Nimble file and clones into `deps/`) → `atlas install` → `atlas pin` (commits `atlas.lock`). Atlas writes an Atlas section into `nim.cfg` (`--noNimblePath`, `--path:"deps/illwill…"`, see `/home/boisvert/nim/sigils/nim.cfg:1-12`), so `nimble build` still works. Mirror `grim/.gitignore` by ignoring `deps/`, `nimble.paths`, `nimbledeps`. Root `config.nims` copies grim's `switch("path", ...)`; `tests/config.nims` copies grim's `$projectDir/../src`. Init with `illwillInit(fullscreen = true, mouse = true)`, `hideCursor()`; install a Ctrl-C hook that calls `illwillDeinit()` + `showCursor()` then quits; `q` quits via the same clean path. No grim calls yet.
- **Dependencies:** environment preflight (Nim ≥ 2.2.12 and atlas present) must be satisfied first.
- **Acceptance:** `nimble build` succeeds and creates an executable named `grim-ui`; `atlas changed` reports no drift from `atlas.lock`; in a real terminal the panes render and both `q` and Ctrl-C restore the original screen/cursor and shell prompt.
- **Verification:** `nim --version` (must print ≥ 2.2.12), `atlas --version`, `atlas init`, `atlas use https://github.com/johnnovak/illwill`, `atlas install`, `atlas pin`, `atlas changed`, `nimble build`, `ls -l grim-ui`, manual: `./grim-ui` then `q`, then `stty -a` to confirm echo/icanon restored.

### T2 — grimclient + universal suspend guard (Pass 1)
- **Goal:** one `GrimClient.exec` path for every grim invocation, with Option A suspension and testable exit/JSON handling.
- **Files:** `src/grim_ui/grimclient.nim`, `src/grim_ui/util.nim` (guard/GPG_TTY helpers), `tests/tgrimclient.nim`.
- **Notes:** implement `withSuspendedTerminal` exactly as the decision record (`gpg-passphrase-options.md:97-121`): guard with `var suspended = false`, `illwillDeinit()`, `flushFile(stdout)`, `when defined(posix): discard tcFlush(cint(STDIN_FILENO), TCIFLUSH)`, run the body with **no `getKey()` polling**, and in `finally` `illwillInit(fullscreen = true, mouse = true); hideCursor(); suspended = false; setDoubleBuffering(false); setDoubleBuffering(true); renderFullFrame()`. Import `posix, posix/termios`. Set `GPG_TTY` from `ttyname`/`tty` at startup if empty. Resolve binary: `getEnv("GRIM_BIN")` → `findExe("grim")` → `./grim`; pass args as `seq[string]`, never a shell string; inherit env. For normal calls use `startProcess(bin, args, options = {poUsePath})` with captured stdout/stderr **separately** (do not use `poStdErrToStdOut` — it would corrupt JSON), write `--stdin` values to `p.inputStream`, then `waitForExit`. For `grim run` only, use `{poUsePath, poParentStreams}` and propagate the child exit code without parsing. Map exit 0/1/2/other and strip the `grim: ` prefix into a toast result. Keep illwill calls behind injectable proc vars so headless unit tests can run without a TTY.
- **Dependencies:** T1.
- **Acceptance:** tests assert argv passthrough, JSON parsing, exit-code mapping, that every call enters/leaves the guard, and that `grim run` uses inherited streams and returns the child code; no plaintext is logged.
- **Verification:** `nim c -r --hints:off --path:src tests/tgrimclient.nim`; manual with `GRIM_BIN=/home/boisvert/nim/grimoire/grim ./grim-ui`, then confirm the screen is restored after a call.

### T3 — Vault discovery and the browse shell (Pass 1)
- **Goal:** real vault list in the left pane, real three-pane frame, key legend and status line.
- **Files:** `src/grim_ui/model.nim`, `src/grim_ui/views/browse.nim`, `src/grim_ui/layout.nim`, `src/grim_ui/widgets.nim`, `src/grim_ui/app.nim`.
- **Notes:** call `vault list --format json` (array of `{id,name}`) then `vault get <id> --format json` for each vault (each via the guard, sequentially). Normalize `created`/`updated` in `model.nim`. `j/k`, `g/G`, `Tab`/`Shift-Tab`, `Enter`/`Esc`, `?`, `q`. Leave the `★` default marker unimplemented pending Q1. Status line shows `last: ok (0)` or the toast.
- **Dependencies:** T1, T2.
- **Acceptance:** with the smoke grim, the VAULTS pane lists the same ids as `grim vault list --format json`; navigation works; every grim call suspends/resumes.
- **Verification:** `nimble build`; `cd /home/boisvert/nim/grimoire && ./grim vault list --format json` for ground truth; manual `GRIM_BIN=/home/boisvert/nim/grimoire/grim ./grim-ui`.

### T4 — Item list, concealed detail, timed reveal (Pass 2)
- **Goal:** ITEMS and DETAIL panes populated from grim; concealed values hidden by default; `r` reveals for ~10 s.
- **Files:** `src/grim_ui/views/browse.nim`, `src/grim_ui/model.nim`, `src/grim_ui/util.nim`, `src/grim_ui/widgets.nim`, `src/grim_ui/app.nim`.
- **Notes:** `item list --format json [--vault id]` → summaries; `item get <id> --vault <id> --format json` (no reveal) → detail with concealed fields stripped and `reference` present; `r` re-calls with `--reveal`, holding plaintext in memory only. Render `••••••` and `[r]`. Auto-clear reveal on pane change, modal open, focus loss, quit; zero the in-memory buffer on conceal and exit. All calls through the guard.
- **Dependencies:** T3.
- **Acceptance:** no concealed value is drawn without an active reveal; reveal expires after ~10 s and is cleared by navigation; `--reveal` calls are the only source of plaintext.
- **Verification:** `nimble build`; ground truth `./grim item list --format json`, `./grim item get <id> --vault <id> --format json` and with `--reveal`; manual reveal/timeout/navigation smoke.

### T5 — Filter, navigation polish, theming (Pass 2)
- **Goal:** live filter bar and smooth keyboard/mouse navigation.
- **Files:** `src/grim_ui/util.nim` (fuzzy filter), `tests/tfilter.nim`, `src/grim_ui/views/browse.nim`, `src/grim_ui/theme.nim`, `src/grim_ui/app.nim`.
- **Notes:** `/` enters filter mode; substring/fuzzy match over active list; `Esc` pops the layer; `g/G`, `Tab`, scroll and click via illwill `mouse = true`; category drives the icon; theme holds colors/glyphs.
- **Dependencies:** T4.
- **Acceptance:** filter tests pass; filter updates the active list live; mouse selection works in a real terminal.
- **Verification:** `nim c -r --hints:off --path:src tests/tfilter.nim`; `nimble build`; manual `/` + typing smoke.

### T6 — Reference copy: both `op://` and `grim://` (Pass 3)
- **Goal:** copy references without revealing; support **both** schemes.
- **Files:** `src/grim_ui/views/browse.nim`, `src/grim_ui/app.nim`, `src/grim_ui/util.nim` (clipboard helpers), `tests/tgrimclient.nim` (reference fixtures).
- **Notes:** `y` copies the `op://` string **verbatim from grim's `reference` field** (`items.nim:107-112,149-152`) — never synthesize or reveal. Add `Y` (proposed; confirm in Q2) to copy `grim://<vault>/<title>/value` for PASSWORD-category secrets, URL-encoding parts; `grim://` is title-scoped (`reference.nim:19-34`), so for non-PASSWORD items fall back to `op://` with a toast explaining the limitation. Any TUI field that accepts a reference must parse and forward both schemes; `grim read` already resolves both (`commands.nim:596`). `c` copies plaintext only during an active reveal. Clipboard via `wl-copy`/`xclip -selection clipboard`/`pbcopy` detected at runtime; never log or write plaintext to disk.
- **Dependencies:** T4 (shares `util.nim`/`browse.nim` with T5 — sequence after T5).
- **Acceptance:** `y` copies an `op://` value with no reveal; `Y` copies a working `grim://` value for a PASSWORD secret; both resolve via `grim read`; `c` is refused when nothing is revealed.
- **Verification:** manual: copy with `y`/`Y`, then `xclip -o` (or platform equivalent) and `./grim read '<copied-ref>'` from the grim repo with the same `GRIM_HOME`.

### T7 — Secret actions: create / edit / delete (Pass 3)
- **Goal:** `n`/`e`/`d` forms with masked input and safe deletes.
- **Files:** `src/grim_ui/views/forms.nim`, `src/grim_ui/widgets.nim`, `src/grim_ui/app.nim`.
- **Notes:** `secret create <id> --vault <id> --stdin` (preferred over `--value` to avoid argv exposure), `secret edit <id> --vault <id> --stdin`, `secret delete <id> --vault <id> --force` only after an in-app confirm. Masked value input; reject empty values locally (`cli.nim:175-176`); surface "already exists" from create (`commands.nim:483-484`). Never use grim's TTY prompt/confirmation.
- **Dependencies:** T2, T4, T6.
- **Acceptance:** create/edit round-trip through `grim secret get --reveal`; delete requires in-app confirmation and passes `--force`; no grim interactive prompt appears.
- **Verification:** `nimble build`; manual in a throwaway `GRIM_HOME`: `./grim secret create smoke --vault <id> --value x` / `./grim read 'grim://<vault>/smoke'`.

### T8 — Vault / rotate / service-account / account actions (Pass 3)
- **Goal:** complete the action set from DESIGN §8 pass 3.
- **Files:** `src/grim_ui/views/forms.nim`, `src/grim_ui/model.nim`, `src/grim_ui/app.nim`.
- **Notes:** `vault use <id>`; `vault create` (human mode needs `--gpg-recipient`; JSON mode optional); `vault edit`; `vault rotate-secret <newSecretId> [--vault] [--stdin]`; `service-account create <name> --vault <grant> --raw` (mask the `ops_…` token like plaintext); `account list --format json` is an **object**, not an array. Destructive actions get in-app confirmation before `--force`.
- **Dependencies:** T7 (shared `forms.nim` writer).
- **Acceptance:** each action succeeds against a temp grim home; tokens/plaintext never drawn or logged; account JSON parsed as an object.
- **Verification:** `nimble build`; manual: `./grim account list --format json`, `./grim vault rotate-secret <new> --vault <id> --value x` ground truth; smoke the same actions in the TUI with temp `GRIM_HOME`/`SECRETS_HOME`/`GNUPGHOME`.

### T9 — Commands, palette, help, and `grim run` (Passes 3–4)
- **Goal:** `:` palette, `?` help, `read`/`inject`/`run` commands.
- **Files:** `src/grim_ui/views/palette.nim`, `src/grim_ui/views/help.nim` (new files), `src/grim_ui/app.nim`, `src/grim_ui/grimclient.nim`, `src/grim_ui/widgets.nim`.
- **Notes:** `read <ref>` prints plaintext — display only under active reveal / copy, never log; `inject -i <file> -o <file>` writes only the user-chosen output file; `run [--env-file] -- <cmd>` uses the mandatory-suspend, inherited-stream path and surfaces the child exit code in the status line. Palette/help overlays follow §2/§3 key legends.
- **Dependencies:** T2, T4. The two new view files can be built in parallel with T5/T6 (disjoint scope); wiring into `app.nim` must happen after those lanes land.
- **Acceptance:** `grim run -- sh -c 'exit 7'` shows `last: 7`; palette and help open/close with `:`/`?` and `Esc`; no key polling occurs while the child runs.
- **Verification:** `nimble build`; manual `cd /home/boisvert/nim/grimoire && ./grim run -- sh -c 'exit 7'; echo $?` (expect 7) and the same via the TUI status line.

### T10 — Robustness, tests, docs, final reconciliation (Pass 4)
- **Goal:** bulletproof terminal restore, error toasts, resize handling, and a documented handoff.
- **Files:** `src/grim_ui/app.nim`, `src/grim_ui/layout.nim`, `src/grim_ui/widgets.nim`, `src/grim_ui/grimclient.nim`, `tests/tgrimclient.nim`, `tests/tfilter.nim`, `README.md`, `grimoire-tui.nimble` (`nimble test` task mirroring grim's `grimoire.nimble:17-24`).
- **Notes:** toast mapping for exit 0/1/2/other and `grim: …`; `suspended`-aware Ctrl-C hook; `finally` re-init on every error path; clamp layout to a minimum size with a "terminal too small" message; full redraw after resize; add regression fixtures for the exact JSON shapes in §1; README documents setup, `GRIM_BIN`, and the Option A trade-off.
- **Dependencies:** T1–T9.
- **Acceptance:** full suite green; killing grim mid-suspend restores the terminal; no plaintext appears in any log or on disk.
- **Verification:** `nimble build`; `nim c -r --hints:off --path:src tests/tgrimclient.nim`; `nim c -r --hints:off --path:src tests/tfilter.nim`; `nimble test`; manual `kill -INT` during a slow grim call in a real terminal, then `stty -a`.

---

## 3. Dependency graph / execution order

```
preflight (Nim 2.2.12 + illwill + grim binary)
   └─ T1  (bootstrap / skeleton)
        └─ T2  (grimclient + suspend guard)
             └─ T3  (vault browse shell)
                  └─ T4  (items + reveal)
                       ├─ T5  (filter/theme)      ─┐
                       │                           ├─ sequential: both write util.nim / browse.nim
                       └─ T6  (refs op:// + grim://)┘
                            └─ T7  (secret actions)
                                 └─ T8  (vault/rotate/service-account/account)
   T9a (new files: views/help.nim, views/palette.nim)  ← can run in parallel with T5/T6/T7/T8
        └─ T9b (wire palette/help/run into app.nim + grimclient.nim) after those lanes
             └─ T10 (robustness + tests + docs + final suite)
```

- **Strictly sequential:** T1 → T2 → T3 → T4, then T5 → T6 → T7 → T8 (shared `util.nim`, `browse.nim`, `forms.nim`, `app.nim` writers).
- **Safe parallel lanes:** (a) T9's `views/help.nim` / `views/palette.nim` are new files and can be built while T5–T8 run; (b) test files `tests/tfilter.nim` (T5 only) and `tests/tgrimclient.nim` (T2/T6/T10 only) have disjoint owners; (c) README drafting can proceed as long as only one writer owns it (T10).
- **No two tasks write the same file concurrently.** `app.nim` is the main integration point and is owned by the sequential backbone; T9's integration step is scheduled last.

---

## 4. Acceptance checklist — DESIGN.md requirement → task

| DESIGN requirement | Task | Status |
|---|---|---|
| §1 illwill only new dep, no native libs; **deps managed by atlas** | T1 | planned |
| §2 three panes, title bar, key legend, status line | T1, T3 | planned |
| §2 overlays: filter, palette, forms, confirm, help, toast | T5, T7, T8, T9, T10 | planned |
| §3 modes browse/filter/palette/form/confirm/help, Esc/q/Ctrl-C | T1, T3, T5, T9 | planned |
| §3 all keybindings j/k, g/G, Tab, Enter/Esc, `/`, `r`, `y`, `c`, n/e/d, s, `:`, `?`, q/Ctrl-C | T3–T9 | planned |
| §3 mouse click/scroll | T5 | planned |
| §4 args array, no shell string | T2 | planned |
| §4 exit 0/1/2/other, `grim: …` → toast | T2, T10 | planned |
| §4 inherit env; GRIM_BIN → PATH → ./grim | T2 | planned |
| §4 command mapping table | T2, T3, T4, T6, T7, T8, T9 | planned (corrected shapes in §1) |
| §4 universal Option A guard on EVERY call; no getKey() while grim runs | T2 (enforced in T3–T9) | planned |
| §4 `grim run` always suspends | T2, T9 | planned |
| §5 conceal by default; masked input; no interactive grim prompt | T4, T7 | planned |
| §5 pass values via `--value`/`--stdin` | T7, T8 | planned (prefer `--stdin`) |
| §5 timed ~10 s reveal, clear on nav/focus loss/quit | T4 | planned |
| §5 `y` copies ref without reveal; `c` only during reveal | T6 | planned |
| §5 in-app confirm before `--force` | T7, T8 | planned |
| §5 no logging / disk writes of plaintext | T2, T4, T6, T7, T8, T10 | planned |
| §5 clean exit / Ctrl-C hook tolerant of suspension | T1, T2, T10 | planned |
| §6 layout and `nimble build` → `grim-ui`, namedBin, Nim ≥ 2.2.12 | T1 | planned |
| §7 set `GPG_TTY` at startup | T2 | planned |
| §8 pass 1 runnable | T1–T3 | planned |
| §8 pass 2 browse/filter/reveal | T4–T5 | planned |
| §8 pass 3 actions | T6–T9 | planned |
| §8 pass 4 modals/palette/mouse/toasts/tests/README | T9–T10 | planned |
| User: support both `op://` and `grim://` | T6 | planned |
| Option **B** (selective guard) | — | **deferred** — trigger: A's flicker unacceptable + audited allow-list (`gpg-passphrase-options.md:148-149,164-165`) |
| Option **C** (own the passphrase / prime agent cache) | — | **deferred** — trigger: users want fewer prompts (`:187-188`) |
| Option **D** (passphrase FD in grim) | — | **out of scope** — requires changing grim; trigger: we decide grim-ui is a first-class consumer (`:206-207`). Raise as Q6 if it becomes necessary. |
| Default-vault `★` marker | Q1 | **blocked on human decision** |

---

## 5. Risks and mitigations

| Risk | Mitigation |
|---|---|
| Terminal not restored after crash / Ctrl-C / kill mid-call | `try/finally` in `withSuspendedTerminal`; `suspended` flag makes the Ctrl-C hook skip `illwillDeinit()` while suspended; re-init + `showCursor()` on every exit path. Manual `stty -a` check in T10. |
| Stale illwill diff buffer after alt-screen reset | `setDoubleBuffering(false); setDoubleBuffering(true); renderFullFrame()` in the `finally` (decision record `:116-119`). |
| GPG_TTY / pinentry edge cases | Set `GPG_TTY` from `ttyname` at startup when empty; graphical pinentry works because the alt screen is exited; curses/tty pinentry uses `/dev/tty` and a clean canonical terminal; `grim run` child gets inherited streams and mandatory suspension. B/C/D remain fallback work with A as baseline. |
| Exact JSON shapes drift / mismatch | Encode the shapes from §1 as fixtures in `tests/tgrimclient.nim`; parse defensively with `hasKey`; account list is an object, vault list is id/name only, timestamps differ (`created` vs `created_at`), concealed fields swap `value_enc`→`value`. Avoid `item get -` batch mode. |
| `--stdin` value vs inherited tty | Use a pipe for grim's stdin when supplying values (`startProcess` inputStream); never rely on grim's TTY prompt. Pinentry talks to gpg-agent over its socket / GPG_TTY, not grim's stdin. |
| stdout/stderr pipe deadlock | Keep normal-call outputs small; read both streams explicitly; reserve `poParentStreams` for `grim run` only. Do not use `poStdErrToStdOut` for JSON calls. |
| `--value` exposes secret in argv | Default to `--stdin`; if `--value` is used, document the caveat. |
| Terminal resize / too-small terminal | Clamp rect math in `layout.nim`, render a "terminal too small" message below a minimum size, full redraw on resize. |
| Error paths while suspended | No `quit()` inside the suspended body; always return a result code through the `finally`; `finally` must re-init even if grim is killed. |
| Windows differences | `tcFlush` is POSIX-only → wrap in `when defined(posix)`; `GRIM_BIN` resolution must try `grim.exe`; illwill's Windows restore path uses console modes, not termios; clipboard commands differ. Defer Windows smoke checks, revisit A per `gpg-passphrase-options.md:233-235`. |
| Headless tests cannot call illwill | Inject init/deinit/render procs in `grimclient.nim`/`util.nim`; tests use a fake grim script via `GRIM_BIN`. |
| Test toolchain mismatch | Local Nim is 2.2.10; upgrade to 2.2.12 (or use the `nimlang/nim:2.2.12` image from grim's `Justfile:4`) before T1. |

---

## 6. Environment preflight

| Check | Observed | Action before T1 |
|---|---|---|
| `nim --version` | **Nim 2.2.10** (2026-04-24) | **Blocker:** install/upgrade to Nim ≥ 2.2.12 (grim requires it at `grimoire.nimble:13`; grim's release builds use `nimlang/nim:2.2.12`, `Justfile:4`). Decision Q4: local upgrade, Docker toolchain, or `atlas env 2.2.12`. |
| `nimble --version` | 0.22.2 | OK — used for the build and the `nimble test` task, **not** for dependency installation. |
| `atlas` | **Present**: `/home/boisvert/.nimble/bin/atlas`, v0.14.2 ("Nim Package Cloner") | Use atlas for dependency management (T1 workflow below). |
| `atlas search illwill` | Fails here: `[Error] (github search) error searching github: input(1, 1) Error: { expected ` | Add illwill by explicit URL instead: `atlas use https://github.com/johnnovak/illwill`. |
| illwill installed globally | **No** (`~/.nimble/pkgs/illwill*` absent, not in `nimble list -i`) | Do **not** install globally — atlas clones it into the project's `deps/` directory. |
| `.nimble` in sister project | **Absent** — `nimble dump` fails with "Could not find a file with a .nimble extension" | Expected; T1 creates `grimoire-tui.nimble`. |
| `./grim` in grim repo | Present: `/home/boisvert/nim/grimoire/grim`, executable, ELF x86-64, built 2026-12-18 | OK; use as `GRIM_BIN` smoke target. |
| `gpg` | Used by grim; tests in grim generate keys with `GNUPGHOME` (`tests/support.nim:19-67`) | Verify `command -v gpg` in the smoke environment before mutating tests. |
| Current session `tty` | `not a tty` | Terminal-dependent checks must be done by a human in a real terminal. |
| `contextbridge` | Available at `/home/linuxbrew/.linuxbrew/bin/contextbridge` | Used to review this plan. |
| Repo instructions | No `AGENTS.md`/`CLAUDE.md` in either repo; grim has `.tool-versions` = `just 1.59.0` | No repo-specific overrides beyond the design docs. |

**Must be available before T1:** Nim ≥ 2.2.12 and `atlas` 0.14.2 (both already present except the Nim version). illwill is **not** preinstalled and should be added through atlas during T1 (`atlas init` → `atlas use https://github.com/johnnovak/illwill` → `atlas install` → `atlas pin`), which generates `deps/atlas.config`, a `nim.cfg` Atlas section, and `atlas.lock`. Commit `atlas.lock`; gitignore `deps/`, `nimble.paths`, `nimbledeps` (mirroring `grim/.gitignore`). Optionally prepare a throwaway `GRIM_HOME`/`SECRETS_HOME`/`GNUPGHOME` under `/tmp/opencode/` for smoke tests.

---

## 7. Rough estimates and start here

| Task | Size | Rough hours |
|---|---|---|
| T1 bootstrap (incl. atlas setup) | S | 1.5–2.5 |
| T2 grimclient + guard | M | 3–4 |
| T3 vault browse shell | M | 2–3 |
| T4 items + reveal | M | 3–4 |
| T5 filter/theme | S–M | 2 |
| T6 both reference schemes | S–M | 2 |
| T7 secret actions | M | 3 |
| T8 vault/service-account actions | M | 3 |
| T9 palette/help/run | M | 3 |
| T10 robustness/tests/docs | S–M | 2–3 |
| **Total** | | **~25–30 h** (Pass 1 ≈ 6–9 h) |

**Start here:** the preflight actions that unblock everything — obtain Nim ≥ 2.2.12 (local upgrade, Docker, or `atlas env 2.2.12`) and confirm `atlas` is available. Then **T1** (bootstrap/skeleton, including `atlas init` / `atlas use https://github.com/johnnovak/illwill` / `atlas install` / `atlas pin`), immediately followed by **T2** (the suspend guard), because every later task depends on that guard being correct. Do not begin T2 until the terminal-restore contract in §5 is understood and testable.

---

## 8. Open questions needing a human decision

- **Q1 — Default-vault `★` marker.** No grim command exposes the default vault; it lives in `<GRIM_HOME>/config.properties` (`store.nim:77-88`). Options: (a) read that one config value read-only in the TUI (small deviation from "all operations via grim", no plaintext involved), (b) derive from `GRIM_VAULT` only and drop `★` when unset, (c) drop the marker from the UI. **Recommend (a)** with a clear comment that it is metadata-only.
- **Q2 — `grim://` copy keybinding.** Proposed `y` = `op://` (per DESIGN) and `Y` = `grim://` for PASSWORD secrets, with `op://` fallback for field-level references. Confirm the key and the fallback behaviour.
- **Q3 — Clipboard mechanism.** `wl-copy` / `xclip -selection clipboard` / `pbcopy` auto-detect, or a single configurable command? Confirm whether clipboard plaintext (not disk) is acceptable for `c` during reveal.
- **Q4 — Nim toolchain.** Upgrade the local Nim 2.2.10 to ≥ 2.2.12, use grim's `nimlang/nim:2.2.12` Docker image, or use `atlas env 2.2.12` / `--autoenv` (since atlas is now the dependency manager)? This still needs a human choice; implementation should pick the least invasive option that works and record it.
- **Q5 — General item forms.** DESIGN §2 lists forms for secret/vault/rotate/service-account only. `item create/edit` require a JSON template on stdin (`opcmd.nim:212-290`); should those item-level forms be in scope for pass 3, or deferred?
- **Q6 — Any requirement to change grim (Option D)?** Currently out of scope per the decision record. If flag-based/loopback passphrase support becomes mandatory, that is a separate project-boundary decision — do not fold it into this plan silently.
- **Q7 — Test strictness.** Should `tests/tgrimclient.nim` stay hermetic (fake `GRIM_BIN` script only), or may it also run optional integration cases against real grim/gpg (like grim's own `tests/tintegration.nim`)? Recommend hermetic by default.

---

## Assumptions I could not verify

- Terminal behaviour (alt-screen handoff, pinentry-curses/tty, Ctrl-C mid-suspend, resize) — this session has no TTY; needs human smoke checks.
- That `tcFlush(cint(STDIN_FILENO), TCIFLUSH)` compiles on Nim 2.2.12 (it was verified on 2.2.10 per the decision record; 2.2.12 is not installed here).
- The exact `label` used for non-concealed fields in `item get` JSON, and whether real-world item templates always populate `id` for concealed fields (the code falls back to `"field"` at `items.nim:150`).
- Whether graphical/pinentry behaviour in the user's gpg-agent configuration will produce flicker severe enough to trigger Option B — unknown until Option A is exercised in practice.
- Windows behaviour entirely untested; POSIX-only code paths are assumed for the first implementation.
- The exact atlas workflow was **not executed** during planning (no project files were created): `atlas init`/`use`/`install`/`pin` behaviour is inferred from `atlas.nim:161-173,524-564,593-596` and the working `sigils` example, not from a run against `grimoire-tui`. The generated `nim.cfg` path for illwill (`deps/illwill` vs `deps/illwill/src`) will be known only after `atlas use`.
- `atlas env 2.2.12` was not exercised; whether it can resolve the local Nim 2.2.10 blocker is unverified.

---

## Implementation notes — Pass 1 completed (corrections found while building)

These are confirmed by execution, not inference; they supersede the planning-time assumptions above.

- **Package filename:** `grimoire-tui.nimble` is **invalid** — nimble rejects hyphens in package names (`Error: grimoire-tui is an invalid package name: cannot contain '-'`). The package file is `grimoire_tui.nimble` (underscore); the emitted binary is still `grim-ui` via `namedBin`. T1 is updated accordingly.
- **Toolchain (Q4 resolved for now):** local Nim 2.2.10 was below the requirement; `~/.nimble/nimbinaries/nim-2.4.4/bin` provides Nim 2.4.4 (nimble 0.28.1), which satisfies `nim >= 2.2.12`. Prefix `PATH` with it for builds/tests. No Docker or `atlas env` was needed.
- **Atlas workflow:** `atlas init` → `atlas use https://github.com/johnnovak/illwill` → `atlas install` → `atlas pin` succeeded. Selected illwill 0.4.1 at commit `99a120f7f69868b94f5d35ce7e21dd12535de70c`; `atlas.lock` is committed. Generated `nim.cfg`: `--noNimblePath` + `--path:"deps/illwill"`. `atlas search illwill` failed with a GitHub-search parse error, so the explicit URL is required.
- **Project structure mirrored from grim:** added `Justfile` (version/build/build-linux/test/version-sources/check-version/bump-version/preflight/release), `tests/support.nim`, `tests/tintegration.nim`, and extended the `nimble test` task. `README.md` written.
- **Terminal size:** `terminalWidth()`/`terminalHeight()` can return `-1` under a pty without a window size; `app.nim` clamps to 80×24 and recreates the buffer on resize.
- **Pass 1 status:** `nimble build` emits `grim-ui`; `nimble test` passes all three test files; a `script(1)` pty smoke against real grim with a throwaway `GRIM_HOME` renders the frame and exits cleanly on `q` (alt screen and cursor restored). T1–T3 are done. T4–T10 remain per the task breakdown.
- **T5 done:** `/` filter mode with live fuzzy/substring matching over vaults and items; `Esc`/`Enter` closes it; navigation steps through the filtered subset.
- **T6 done per the Q&A decision:** `y` cycles references starting with `grim://<vault>/<item>/value`, then the verbatim `op://` reference, with the next scheme in the status bar; `c` copies plaintext only during an active reveal. Clipboard auto-detects `wl-copy` → `xclip -selection clipboard` → `pbcopy`. `default.vault` is read read-only from `<GRIM_HOME>/config.properties` with a `GRIM_VAULT` override and shown as `★`. Added `tests/treferences.nim`.
- **T7 done:** masked `n`/`e` secret forms, `--stdin` value delivery (no grim TTY prompt), `d` in-app confirmation before `--force`, and `s` → `grim vault use`. Added `views/forms.nim`.
- **Verified after each slice:** `nimble build`, `nimble test` (15 checks across four test files), `atlas changed` (no drift), and a `script(1)` pty smoke of form open/cancel/quit.
- **T8 done:** generic masked forms now cover `item create`/`item edit` (JSON template on stdin per Q5), `vault create`/`vault rotate-secret`, and `service-account create --raw` (token copied to clipboard, never displayed/logged). `item edit` fetches `--reveal` internally, rewrites the field value, and zeroes all form buffers after submission. `account list --format json` is available from the palette.
- **T9 done:** `:` palette with `help`, `quit`, `filter`, `reveal`, `copy [value]`, `secret create|edit`, `item create|edit`, `vault create|rotate`, `service account`, `run`, `account`; `?` help overlay. `run` uses the mandatory-suspend inherited-stream path and shows the child exit code. Known limitation: `run` splits its command on whitespace only (no shell quoting) — deliberate, to keep argv arrays and avoid a shell.
- **T10 done for this milestone:** toast mapping for exit 0/1/2/other and `grim: …`, `suspended`-aware Ctrl-C hook, `finally` re-init, resize handling, small-terminal message, README, Justfile, three test suites plus `treferences.nim`, and `nimble test`. Terminal-restore under a real pinentry and Windows remain unverified (see open questions/risks).
- **Verification:** `nimble build`, `nimble test` (15 checks), `atlas changed`, and a `script(1)` pty smoke of help → palette → `run sh` → child output → clean quit all pass.
- **Final gaps closed (on request):** mouse click/scroll via `Key.Mouse`/`getMouse()` (click selects pane/item, scroll moves the active list); `Shift-Tab` backward pane cycling by peeking for `ESC [ Z` after `Escape` (illwill has no ShiftTab key); palette `read <ref>` (copies only during an active reveal, never displays plaintext) and `inject -i <file> -o <file>` (writes only to the user-named output file). Added to README. A pty smoke sending mouse, Shift-Tab, `read`, `inject`, and `q` events exits cleanly with no exceptions.
- **Vault location prompt (on request):** `vault create` has a 4th field, `Location (h=HOME/GRIM_HOME, c=current dir)`, pre-selected to `h` = grim's normal resolution (`1`/`2` remain accepted as legacy aliases). The field behaves as a single choice: typing replaces the selection. `c` creates `./.grimoire` (mode 0700) in the current directory, sets `GRIM_HOME` to it for the creation call, and makes it the TUI's active home so vault/item reloads use it; a failed creation restores the previous home. Added `parseVaultLocation` + `tests/tvaultlocation.nim`. Verified with a pty smoke using fake grim: `c` recorded `GRIM_HOME=<cwd>/.grimoire` and created the directory; `h` left `GRIM_HOME` unset.
- **GPG recipient picker:** `vault create` now offers a vertical pick list built from a read-only `gpg --batch --with-colons --list-secret-keys` call (`src/grim_ui/recipients.nim`, `tests/trecipients.nim`), showing `uid — fingerprint`. With the recipient field focused, `Enter` opens the overlay, `Up`/`Down` move, `Enter` selects the fingerprint and advances to the next field, `Esc` cancels; typing in the field keeps free-text entry. The first secret key (or `GRIM_GPG_RECIPIENT` when it matches a listed key) is pre-filled. This is key discovery only — grim still performs vault creation.
- **Vault create fixes:** grim's `vault create --format json` does **not** accept `--description` (only human mode does), so the description is now applied by a follow-up `grim vault edit <id> --description ...` after successful creation. Mouse reporting is re-applied after every guard resume via `setTextEntry`, so an `illwillInit` during a failed form submit cannot re-enable mouse reports while a field is active.
- **Form failure handling and field navigation:** a failed grim command no longer closes a form; the form stays open and shows `Error: <grim: message stripped>` inside the dialog (`formError` in `BrowseState`, rendered by `drawForm`). Validation failures use the same path. Successful submits still close the form and zero all buffers. `Up`/`Down` now move between form fields alongside `Tab`/`Down`.
- **Mouse/text-field leak fix:** illwill's POSIX parser consumes the `ESC [ <` prefix of an SGR mouse report and drops the remaining `button;x;yM` bytes, which were then treated as ordinary keystrokes and typed into the active field. grim-ui now emits `?1002l/?1003l/?1006l` and flushes pending input whenever a text-entry mode (form/palette/confirm/filter) opens, and re-enables reporting on exit. On POSIX it also reconstructs SGR reports from those residual bytes so browse-mode mouse clicks/scroll genuinely work. Verified by a pty trace: form opens with reporting disabled, typed characters land in the buffer and render, and no ANSI fragments appear in fields.
- **First-run prompt (on request):** after startup discovery, if `vault list --format json` succeeds but returns an empty array, grim-ui opens the vault-create form immediately with status "no vaults yet — create the first one". A failed discovery does not trigger the prompt (the error toast is shown instead). Cancelling the form leaves a "press c in VAULTS" hint. Added an empty-list parse test and a pty smoke that confirmed the form opens with its Location field before any key is pressed.
- **Context-aware key map (on request; replaces DESIGN §3's global table):** navigation (`j/k`, `g/G`, `Tab`/`Shift-Tab`, `Enter`/`Esc`, `/`, `:`, `?`, `q`) stays global; action keys follow the pane. VAULTS: `c` create, `e` edit, `d` delete (confirm), `s` set default, `r` rotate. ITEMS/DETAIL share one item context: `c` create secret, `C` create op-style item, `e` edit, `d` delete (confirm), `r` reveal, `y` copy ref, `p` copy plaintext. `n` is reserved/unbound; plaintext copy moved from `c` to `p`. Added vault edit/delete forms and confirm handling. Status legend and `?` help are now pane-specific. DESIGN.md §3 and README were rewritten to this map.

---

## Decisions from interactive Q&A (resolved Q1, Q2, Q3, Q5, Q7)

- **Q1 — Default vault marker:** **read it.** Read `default.vault` from `<GRIM_HOME>/config.properties` (read-only) with a `GRIM_VAULT` override, and show `★` on the matching vault. Documented deviation from "all operations via grim"; no plaintext is read or written.
- **Q2 — Reference copy:** **`y` cycles, grim:// is the default.** First `y` copies `grim://<vault>/<item title>/value`, next `y` copies the `op://` reference, then back. The active scheme is shown in the status bar. `op://` is copied verbatim from grim's `reference` field; for field-level references with no grim:// equivalent the toast explains the fallback. No reveal.
- **Q3 — Clipboard:** **auto-detect** `wl-copy` (Wayland), `xclip -selection clipboard` (X11), then `pbcopy` (macOS); toast if none is available. Plaintext clipboard writes only during an active reveal (`c`).
- **Q4 — Nim toolchain:** locally resolved for now with Nim 2.4.4 from `~/.nimble/nimbinaries` (see implementation notes); revisit if a different toolchain is wanted.
- **Q5 — Item forms:** **include general `item create/edit` in pass 3** alongside the secret/vault/rotate/service-account forms, using a JSON item template on stdin (`opcmd.nim:212-290`).
- **Q7 — Tests:** **hermetic by default.** Unit/integration tests use the fake `GRIM_BIN` script only; real grim/gpg smoke remains a documented manual/opt-in step.
- **Q6 — Changing grim (Option D):** still **out of scope** per the approved decision record; no new decision needed.
