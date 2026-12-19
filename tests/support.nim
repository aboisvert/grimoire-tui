## Shared test helpers (mirrors grim's tests/support.nim).

import std/os

var tempDirSeq = 0

proc makeTempDir*(prefix: string): string =
  for _ in 0 .. 100:
    inc tempDirSeq
    let base = getTempDir() / (prefix & "-" & $getCurrentProcessId() & "-" & $tempDirSeq)
    if not dirExists(base):
      createDir(base)
      return base
  raise newException(ValueError, "could not create temp dir for " & prefix)

proc fakeGrimBin*(): string =
  ## Deterministic grim stand-in used by the unit/integration tests.
  currentSourcePath().parentDir() / "fakegrim.sh"

proc setupTempGrimHome*(): string =
  let home = makeTempDir("grim-ui-home")
  putEnv("GRIM_HOME", home)
  home

proc grimRepoBin*(): string =
  ## The real grim binary, for optional manual integration smoke checks.
  let candidate = getEnv("GRIM_BIN")
  if candidate.len > 0:
    candidate
  else:
    "/home/boisvert/nim/grimoire/grim"
