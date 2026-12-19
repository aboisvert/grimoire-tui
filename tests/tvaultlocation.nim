import std/unittest
import grim_ui/util

test "vault location h means HOME/GRIM_HOME":
  check parseVaultLocation("h") == 1
  check parseVaultLocation("home") == 1
  check parseVaultLocation("") == 1

test "vault location c means current dir (.grimoire)":
  check parseVaultLocation("c") == 2
  check parseVaultLocation("current") == 2
  check parseVaultLocation("2") == 2

test "vault dir path is grim home plus vault id":
  let saved = activeGrimHome
  activeGrimHome = "/tmp/grim-ui-test-home"
  check vaultDirPath("personal") == "/tmp/grim-ui-test-home/personal"
  check vaultDirPath("") == ""
  activeGrimHome = saved
