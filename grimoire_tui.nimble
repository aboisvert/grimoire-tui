# Package

version       = "0.1.0"
author        = "Alex Boisvert"
description   = "Full-screen TUI for grim (grim-ui)"
license       = "MIT"
srcDir        = "src"
# Nim identifiers cannot contain hyphens; namedBin gives us the `grim-ui` binary.
bin           = @["grim_ui"]
namedBin      = {"grim_ui": "grim-ui"}.toTable

requires "nim >= 2.2.12"
requires "illwill"

task test, "Run tests":
  exec "nimble build"
  exec "nim c -r --hints:off --path:src tests/tgrimclient.nim"
  exec "nim c -r --hints:off --path:src tests/tfilter.nim"
  exec "nim c -r --hints:off --path:src tests/tintegration.nim"
  exec "nim c -r --hints:off --path:src tests/treferences.nim"
  exec "nim c -r --hints:off --path:src tests/tvaultlocation.nim"
  exec "nim c -r --hints:off --path:src tests/trecipients.nim"
  exec "nim c -r --hints:off --path:src tests/tversion.nim"
