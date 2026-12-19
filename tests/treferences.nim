import std/unittest
import grim_ui/util

test "grim:// references are title-scoped and URL-encoded":
  check makeGrimRef("Alpha", "API key") == "grim://Alpha/API%20key/value"
  check makeGrimRef("My Vault", "db/pass") == "grim://My%20Vault/db%2Fpass/value"

test "reveal scheme cycling starts at grim://":
  var scheme = grimRef
  check $scheme == "grimRef"
  scheme = opRef
  check $scheme == "opRef"
