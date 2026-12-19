import std/[os, osproc, streams, strutils, unittest]
import grim_ui/cli

test "Version matches grimoire_tui.nimble":
  let nimblePath = currentSourcePath().parentDir.parentDir /
                   "grimoire_tui.nimble"
  var nimbleVer = ""
  for line in readFile(nimblePath).splitLines():
    if line.startsWith("version"):
      nimbleVer = line.split('"')[1]
      break
  check nimbleVer.len > 0
  check Version == nimbleVer

test "grim-ui --version prints grim-ui and the version":
  let bin = currentSourcePath().parentDir.parentDir / "grim-ui"
  check fileExists(bin)
  let p = startProcess(bin, args = @["--version"], options = {poUsePath})
  var versionOut = ""
  var line = ""
  while p.outputStream.readLine(line):
    versionOut.add line
  check p.waitForExit() == 0
  check versionOut.strip() == "grim-ui " & Version