## grim-ui entry point.

import std/os
import grim_ui/[app, cli]

proc printVersion() =
  stdout.writeLine("grim-ui " & Version)

proc wantsVersion(): bool =
  for a in commandLineParams():
    if a in ["-v", "--version", "version"]:
      return true
  false

when isMainModule:
  if wantsVersion():
    printVersion()
    quit 0
  app.run()
