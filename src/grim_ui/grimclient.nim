## Thin wrapper around the grim binary. Most calls suspend the TUI only when
## grim may need the terminal (pinentry, inherited streams). Read-only JSON
## list/get runs with the TUI left on-screen.
## No crypto logic here.

import std/[os, osproc, strutils, json, streams]
import util

type
  GrimResult* = object
    code*: int
    stdout*: string
    stderr*: string
    ok*: bool

proc resolveGrimBin*(): string =
  ## GRIM_BIN -> PATH -> ./grim
  let fromEnv = getEnv("GRIM_BIN")
  if fromEnv.len > 0:
    return fromEnv
  let found = findExe("grim")
  if found.len > 0:
    return found
  "./grim"

proc cleanMessage*(r: GrimResult): string =
  ## Turn grim's stderr into a toast string.
  var s = r.stderr.strip()
  if s.startsWith("grim: "):
    s = s[6 ..^ 1]
  if s.len == 0:
    s = "grim exited with code " & $r.code
  s

proc runGrimProcess(args: openArray[string], stdinData: string,
                    inheritStreams: bool): GrimResult =
  result = GrimResult(code: -1, ok: false)
  let bin = resolveGrimBin()
  var argv: seq[string] = @[]
  for a in args:
    argv.add a
  try:
    if inheritStreams:
      let p = startProcess(bin, args = argv,
                           options = {poUsePath, poParentStreams})
      result.code = p.waitForExit()
    else:
      let p = startProcess(bin, args = argv, options = {poUsePath})
      if stdinData.len > 0:
        p.inputStream.write(stdinData)
        p.inputStream.flush()
      p.inputStream.close()
      result.stdout = p.outputStream.readAll()
      result.stderr = p.errorStream.readAll()
      result.code = p.waitForExit()
    result.ok = result.code == 0
  except OSError as e:
    result.code = -1
    result.stderr = "grim: " & e.msg

proc execGrim*(args: openArray[string], stdinData = "",
               inheritStreams = false, suspend = true): GrimResult =
  ## Run grim synchronously with an argv array, inheriting the environment.
  if suspend:
    withSuspendedTerminal:
      result = runGrimProcess(args, stdinData, inheritStreams)
  else:
    result = runGrimProcess(args, stdinData, inheritStreams)

proc execJson*(args: openArray[string], stdinData = "",
               suspend = true): tuple[res: GrimResult, node: JsonNode] =
  ## Execute grim and parse its JSON only when the exit code is 0.
  result.res = execGrim(args, stdinData, suspend = suspend)
  if not result.res.ok:
    return
  try:
    result.node = parseJson(result.res.stdout)
  except JsonParsingError as e:
    result.res.ok = false
    result.res.stderr = "grim: invalid JSON from grim (" & e.msg & ")"