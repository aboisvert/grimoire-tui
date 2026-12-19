## Terminal suspension guard (Option A), GPG_TTY setup, filtering, references,
## clipboard, and read-only default-vault discovery.

import std/[os, osproc, strutils, uri, streams]
import illwill

when defined(posix):
  import posix, posix/termios

var gIllwillActive* = false
  ## Set by app.nim after illwillInit; tests leave it false (headless).
var textEntryActive* = false
  ## True while a form/palette/confirm/filter owns the keyboard.
var gSuspended* = false
  ## True while grim owns the terminal. The Ctrl-C hook checks this.
var afterResume*: proc() = proc() = discard
  ## Full-redraw callback installed by app.nim.

var initialGrimHome* = getEnv("GRIM_HOME")
  ## GRIM_HOME as it was when the TUI started.
var activeGrimHome* = initialGrimHome
  ## Empty means grim's own resolution (nearest .grimoire, else ~/.grimoire).

proc applyActiveGrimHome*() =
  ## Make the selected grim home visible to every spawned grim process.
  if activeGrimHome.len > 0:
    putEnv("GRIM_HOME", activeGrimHome)
  else:
    delEnv("GRIM_HOME")

proc mouseCaptureEnabled*(): bool =
  ## When false (default), the terminal keeps normal drag-to-select/copy.
  ## Set `GRIM_UI_MOUSE=1` for grim-ui click/scroll pane navigation.
  case getEnv("GRIM_UI_MOUSE").strip().toLowerAscii()
  of "1", "true", "yes", "on":
    true
  else:
    false

proc setMouseReporting*(enabled: bool) =
  ## Turn SGR mouse reports off while a text field owns the keyboard.
  ## illwill's POSIX parser consumes ESC [ < but drops the remaining bytes,
  ## so those bytes would otherwise land in the active input buffer.
  when defined(posix):
    if enabled:
      stdout.write("\e[?1002h\e[?1003h\e[?1006h")
    else:
      stdout.write("\e[?1002l\e[?1003l\e[?1006l")
    flushFile(stdout)
    if not enabled:
      # Discard mouse reports already queued before the field opened.
      discard tcFlush(cint(STDIN_FILENO), TCIFLUSH)

proc setTextEntry*(active: bool) =
  ## Update text-entry state and re-apply mouse reporting after any guard
  ## resume (illwillInit re-enables mouse reporting on its own).
  textEntryActive = active
  setMouseReporting(mouseCaptureEnabled() and not active)

proc flushStdin*() =
  ## Discard bytes already queued on stdin (POSIX only).
  when defined(posix):
    discard tcFlush(cint(STDIN_FILENO), TCIFLUSH)

proc parseVaultLocation*(s: string): int =
  ## h = HOME / GRIM_HOME, c = current directory (./.grimoire).
  ## "2" is kept as a legacy alias; anything else means "h".
  case s.strip().toLowerAscii()
  of "c", "current", "local", "2": 2
  else: 1

proc setupGpgTty*() =
  ## Point gpg-agent at this terminal when the caller did not set GPG_TTY.
  when defined(posix):
    if getEnv("GPG_TTY").len == 0:
      let name = ttyname(cint(STDIN_FILENO))
      if name != nil:
        putEnv("GPG_TTY", $name)

proc suspendTerminal*() =
  ## Hand the terminal back to grim/shell before a synchronous grim call.
  if gIllwillActive and not gSuspended:
    illwillDeinit()
    gSuspended = true
  flushFile(stdout)
  when defined(posix):
    # Drain keys typed just before suspension so pinentry gets a clean queue.
    discard tcFlush(cint(STDIN_FILENO), TCIFLUSH)

proc resumeTerminal*() =
  ## Re-take the terminal and force a full redraw (the alt screen is fresh).
  if gSuspended:
    illwillInit(fullscreen = true, mouse = mouseCaptureEnabled())
    hideCursor()
    gSuspended = false
    setDoubleBuffering(false)
    setDoubleBuffering(true)
    setMouseReporting(mouseCaptureEnabled() and not textEntryActive)
    afterResume()

template withSuspendedTerminal*(body: untyped) =
  suspendTerminal()
  try:
    body
  finally:
    resumeTerminal()

proc fuzzyMatch*(text, query: string): bool =
  ## Simple case-insensitive subsequence match for the live filter bar.
  if query.len == 0:
    return true
  var qi = 0
  for c in text:
    if qi < query.len and toLowerAscii(c) == toLowerAscii(query[qi]):
      inc qi
  qi == query.len

type RefScheme* = enum
  grimRef, opRef

proc makeGrimRef*(vault, title: string): string =
  ## grim:// is secret-title-scoped; /value addresses its single value field.
  "grim://" & encodeUrl(vault, usePlus = false) & "/" &
    encodeUrl(title, usePlus = false) & "/value"

proc copyToClipboard*(text: string): bool =
  ## Auto-detect wl-copy / xclip / pbcopy; never writes plaintext to disk.
  let candidates: seq[tuple[cmd: string, args: seq[string]]] = @[
    ("wl-copy", @[]),
    ("xclip", @["-selection", "clipboard"]),
    ("pbcopy", @[])]
  for candidate in candidates:
    let exe = findExe(candidate.cmd)
    if exe.len == 0:
      continue
    try:
      let p = startProcess(exe, args = candidate.args, options = {poUsePath})
      p.inputStream.write(text)
      p.inputStream.flush()
      p.inputStream.close()
      if p.waitForExit() == 0:
        return true
    except OSError:
      discard
  false

proc grimHome*(): string =
  ## Read-only mirror of grim's home resolution for the default-vault marker.
  let fromEnv = getEnv("GRIM_HOME")
  if fromEnv.len > 0:
    return fromEnv
  var dir = getCurrentDir()
  while true:
    let candidate = dir / ".grimoire"
    if dirExists(candidate):
      return candidate
    let parent = dir.parentDir()
    if parent.len == 0 or parent == dir:
      break
    dir = parent
  getHomeDir() / ".grimoire"

proc grimHomeForDisplay*(): string =
  ## Grim home grim-ui uses for spawned processes and on-disk path display.
  if activeGrimHome.len > 0:
    absolutePath(activeGrimHome)
  else:
    absolutePath(grimHome())

proc vaultDirPath*(vaultId: string): string =
  ## Absolute vault directory (`<GRIM_HOME>/<vault-id>` per grim's store).
  if vaultId.len == 0:
    return ""
  absolutePath(grimHomeForDisplay() / vaultId)

proc defaultVault*(): string =
  ## GRIM_VAULT override, else `default.vault` from config.properties.
  let fromEnv = getEnv("GRIM_VAULT")
  if fromEnv.len > 0:
    return fromEnv
  let cfg = grimHome() / "config.properties"
  if fileExists(cfg):
    for rawLine in readFile(cfg).splitLines():
      let line = rawLine.strip()
      if line.startsWith("default.vault="):
        return line[14 ..^ 1].strip()
  ""
