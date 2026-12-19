import std/unittest
import grim_ui/util

test "vault location choice defaults to HOME/GRIM_HOME":
  check parseVaultLocation("") == 1
  check parseVaultLocation("1") == 1
  check parseVaultLocation("3") == 1

test "current dir aliases map to local .grimoire":
  check parseVaultLocation("2") == 2
  check parseVaultLocation("local") == 2
  check parseVaultLocation("current dir") == 2
