# GPG passphrase / pinentry: options and decision record

**Date:** 2026-12-19
**Decision:** implement **Option A — universal suspend guard** first.
**Status:** A selected; B, C and D retained for later review.
**Related:** [DESIGN.md](DESIGN.md) §7

This document is self-contained so a later session can reopen the decision
without rediscovering the analysis.

---

## 1. Problem statement

`grim` runs gpg with `--batch`, so there is no conventional interactive gpg
prompt on grim's own stdin. But private-key decryption does **not** use
loopback mode:

| Source | Behavior |
|---|---|
| `grimoire/src/grimoire/gpg.nim:15-32` | `runGpg` → `startProcess(..., {poUsePath, poStdErrToStdOut})`; writes `stdinData`, then closes the input stream |
| `…/gpg.nim:86-91` | `decryptArmor` / `decryptGpgFile` → `runGpg(@["--batch","--quiet","--decrypt"], …)`, no `--pinentry-mode` |
| `…/gpg.nim:103-116` | symmetric encrypt/decrypt **do** use `--pinentry-mode loopback --passphrase-fd 0` |

Therefore, when a private key needs its passphrase, gpg contacts **gpg-agent**
over its socket and the agent chooses a pinentry program:

- **graphical** — `pinentry-gtk`, `pinentry-qt`, `pinentry-mac` → separate window
- **terminal** — `pinentry-curses` (full-screen curses dialog) or `pinentry-tty`
  → the same tty the TUI is using

The choice depends on gpg-agent configuration and environment (`DISPLAY`,
`WAYLAND_DISPLAY`, `GPG_TTY`). It is not under grim-ui's direct control.

Meanwhile, illwill's full-screen mode owns a lot of terminal state:

| illwill call | Effect |
|---|---|
| `enterFullScreen()` | `\e[?1049h` on `xterm-256color` (alt screen), `\e7\e[?47h` on `xterm-color` |
| `consoleInit()` → `nonblock(true)` | clears `ICANON` and `ECHO` on stdin, `VMIN = 0` |
| `enableMouse()` | SGR mouse-tracking escape sequences |
| `hideCursor()` | hides cursor |
| `illwillDeinit()` | exits alt screen, disables mouse, restores `ICANON`/`ECHO`, resets attributes, shows cursor |

Two programs trying to own one terminal is the root problem. This is a known
class of bug — see [opencode#13380], [Claude Code#22532], [Claude Code#30539].

---

## 2. Failure modes

1. **Display corruption.** `pinentry-curses` uses ncurses, which snapshots
   terminal modes at `initscr()` and restores them at `endwin()`. If the TUI is
   live, it snapshots raw/no-echo and the alt screen, then draws its dialog on
   top of our frame; characters mingle and the frame is destroyed.
2. **Input race (security).** illwill's `getKey()` calls `select()` on
   `STDIN_FILENO`; pinentry reads the same tty. If our loop wins a race,
   passphrase characters are consumed as TUI commands — `d` can delete a
   secret, `n` can open a form, `r` can reveal. A passphrase must never reach
   the TUI's key handler.
3. **`grim run` child streams.** It execs with `poParentStreams`, so the child
   inherits the terminal and can paint the alt screen regardless of GPG.

---

## 3. Which grim calls can trigger pinentry

Pubkey encryption (create/edit) needs no passphrase. But a vault using a
symmetric `--secret` must decrypt its external key file on **every** read and
write (`vaultSymmetricPassphrase` → `decryptGpgFile`). So the affected set is
wider than just "reveal":

| grim call | May need passphrase? |
|---|---|
| `vault list` / `vault get`, `item list`, `secret list` | no |
| `item get` without `--reveal` | no |
| `item get --reveal`, `secret get --reveal` | **yes** |
| `read`, `inject`, `run` | **yes** |
| `secret create` / `edit` in a symmetric vault | **yes** |
| `vault rotate-secret`, `vault edit` changing recipient | **yes** |
| `service-account create`, `account list` | no |

Conservative rule: metadata-only calls are the exception, not the rule.
Over-suspending costs a flicker; under-suspending risks leaking a passphrase
character into a command.

---

## 4. Options

### Option A — Universal suspend guard ✅ SELECTED

**How it works.** Wrap *every* grim invocation: hand the terminal back to the
shell before the call, run grim synchronously with inherited stdio and no key
polling, then take the terminal back.

```nim
# sketch — lives in grimclient.nim / util.nim
var suspended = false

template withSuspendedTerminal(body: untyped) =
  if not suspended:
    illwillDeinit()                 # exit alt screen, restore ICANON/ECHO, disable mouse
    suspended = true
  flushFile(stdout)
  when defined(posix):
    # drain keystrokes typed just before suspension so pinentry gets a clean queue
    discard tcFlush(cint(STDIN_FILENO), TCIFLUSH)
  try:
    body()                          # grim called synchronously; NO getKey() polling
  finally:
    if suspended:
      illwillInit(fullscreen = true, mouse = true)
      hideCursor()
      suspended = false
      # the alt screen is fresh; illwill's diff buffer is stale — force full redraw
      setDoubleBuffering(false)
      setDoubleBuffering(true)
      renderFullFrame()
      restartRevealCountdown()
```

Supporting requirements:

- `import posix, posix/termios` for `tcFlush` / `TCIFLUSH` (verified against the
  Nim 2.2.10 toolchain: `tcFlush(cint(STDIN_FILENO), TCIFLUSH)` compiles).
- Set `GPG_TTY` at startup from `tty` / `ttyname` when it is empty, so
  gpg-agent opens pinentry on *this* terminal rather than a stale one.
- The Ctrl-C hook checks `suspended` and skips `illwillDeinit()` (it would raise
  "not initialised"); the `finally` must re-init even if grim is killed.
- For `grim run`, suspension is mandatory regardless of GPG.

**Pros**

- Correct for graphical, curses, and tty pinentry — no detection needed.
- Closes the input race by construction: the TUI cannot read keys while grim
  runs.
- Gives pinentry a clean normal screen (alt screen already exited).
- No changes to grim; works with any future grim command automatically.

**Cons**

- Screen flash / scrollback churn on each call, including cheap metadata calls.
- No live spinner while grim runs (the screen has been handed over); show a
  short "working…" message *before* suspending if needed.
- Suspend/resume must be bulletproof; bugs here leave a broken terminal.

**Review trigger:** flicker becomes intolerable for frequent operations →
consider B.

---

### Option B — Selective guard

**How it works.** Classify calls. Metadata-only calls (`vault list`, `item
list`, `secret list`, `item get` without `--reveal`, `account list`) run on a
worker thread with a spinner. Everything else uses A's full suspend.

**Pros:** smooth navigation; no flash for the common browse path.
**Cons:** a classification mistake is a security mistake; a new grim command or
a change to an existing one can silently move a call into the unsafe bucket.
Needs an explicit allow-list plus tests that assert which path a call takes.

**Review trigger:** A's flicker is unacceptable and we can afford an audited
allow-list with regression tests.

---

### Option C — Own the passphrase (prime the gpg-agent cache)

**How it works.** Prompt once in a masked TUI input, then make gpg-agent cache
the passphrase so no pinentry appears at all. Two approaches:

- **C1 — loopback warm-up (no gpg config needed).** Generate a throwaway blob
  with `gpg --encrypt --recipient <our key>` (public-key op, no passphrase),
  then decrypt it with `--pinentry-mode loopback --passphrase-fd 0`, feeding the
  passphrase from the TUI. A successful loopback decrypt populates the agent's
  cache under the normal cache TTL.
- **C2 — `gpg-preset-passphrase`.** Get the keygrip with `gpg --with-keygrip
  --list-secret-keys`, then `gpg-preset-passphrase --preset <keygrip>` with the
  passphrase on stdin. Requires `allow-preset-passphrase` in `gpg-agent.conf`.

**Pros:** no pinentry, no terminal handoff, best UX, one cohesive masked prompt.
**Cons:** setup/keygrip handling; cache expiry needs re-prompt logic; multiple
keys; some policies disallow loopback; **A is still required as a fallback**.

**Review trigger:** users complain about the prompt appearing too often, or we
want a polished "Unlock GPG…" command.

---

### Option D — Extend grim with a passphrase FD

**How it works.** Add a contract to grim (env var such as
`GRIM_GPG_PASSPHRASE_FD`, or a global flag) consumed by `runGpg`: for
private-key decrypts, pass `--pinentry-mode loopback --passphrase-fd N`. grim-ui
creates a pipe, writes the masked-input passphrase, and lets the fd be inherited
by the grim process.

**Pros:** cleanest architecture; no terminal handoff, no pinentry, no flicker;
all grim callers benefit.
**Cons:** crosses the project boundary and changes grim's public/env contract;
fd lifetime and inheritance through `startProcess` need care; passphrase must be
zeroed; op-compatibility and security review required.

**Review trigger:** we deliberately decide grim-ui is a first-class grim
consumer and are willing to change grim.

---

## 5. Comparison

| Option | Safety | UX smoothness | Setup burden | No grim changes |
|---|---|---|---|---|
| **A — universal suspend** | 5 | 2 | 5 | 5 |
| B — selective guard | 4 | 4 | 5 | 5 |
| C — own the passphrase | 4 | 5 | 2 | 5 |
| D — passphrase FD in grim | 5 | 5 | 3 | 1 |

A wins on the property that matters most: it never has to guess which pinentry
the agent will choose, and it never lets the TUI read input during a decrypt.
B/C/D can be layered on top later; A remains the fallback for all of them.

---

## 6. What would make us revisit

- Navigation flicker from A is reported as unacceptable → add B with an
  audited allow-list and regression tests.
- Users want fewer passphrase prompts → add C (C1 first, C2 if they already
  use `gpg-preset-passphrase`).
- We decide to evolve grim for TUI consumers → evaluate D.
- Cross-platform testing shows suspend/resume is unreliable on Windows →
  re-evaluate A's implementation there (illwill's Windows path restores console
  modes rather than termios state).
- gpg-agent cache / pinentry behavior changes upstream → re-read section 1.

---

## 7. References

- [opencode#13380 — GPG pinentry-curses overlaps and breaks Terminal UI](https://github.com/anomalyco/opencode/issues/13380)
- [Claude Code#22532 — GPG signing prompt conflicts with TUI](https://github.com/anthropics/claude-code/issues/22532)
- [Claude Code#30539 — signing fails with terminal-based pinentry](https://github.com/anthropics/claude-code/issues/30539)
- [illwill source — `illwillInit` / `illwillDeinit`](https://github.com/johnnovak/illwill/blob/master/illwill.nim)
- grim's gpg layer: `grimoire/src/grimoire/gpg.nim`
- GnuPG: pinentry selection, `--pinentry-mode loopback`, `GPG_TTY`, gpg-agent cache TTL
