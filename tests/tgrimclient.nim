import std/[unittest, os, json]
import grim_ui/[grimclient, model, util]

const FakeGrim = currentSourcePath().parentDir() / "fakegrim.sh"

putEnv("GRIM_BIN", FakeGrim)

test "binary resolution honours GRIM_BIN":
  check resolveGrimBin() == FakeGrim

test "argv passthrough and successful JSON discovery":
  let (r, node) = execJson(@["vault", "list", "--format", "json"])
  check r.ok
  check r.code == 0
  check parseVaultList(node) == @["a", "b"]

test "an empty vault list yields no vaults (first-run case)":
  check parseVaultList(parseJson("[]")).len == 0

test "vault get metadata shape":
  let (r, node) = execJson(@["vault", "get", "a", "--format", "json"])
  check r.ok
  let v = parseVaultGet(node, "a")
  check v.id == "a"
  check v.name == "Vault a"
  check v.secret == "s1"
  check v.gpgRecipient == "ABC"

test "item list summary shape":
  let (r, node) = execJson(@["item", "list", "--format", "json", "--vault", "a"])
  check r.ok
  let items = parseItemList(node)
  check items.len == 1
  check items[0].id == "i1"
  check items[0].vaultId == "a"

test "item get concealed by default, revealed on request":
  let (r1, n1) = execJson(@["item", "get", "i1", "--vault", "a", "--format", "json"])
  check r1.ok
  let plain = parseItemDetail(n1)
  check plain.fields[0].concealed
  check plain.fields[0].value == ""
  check plain.fields[0].reference == "op://Alpha/API%20key/password"

  let (r2, n2) = execJson(@["item", "get", "i1", "--vault", "a", "--format", "json", "--reveal"])
  check r2.ok
  let revealed = parseItemDetail(n2)
  check revealed.fields[0].value == "sekrit"

test "exit codes 1 and 2 map to toast messages":
  let r1 = execGrim(@["boom", "boom"])
  check not r1.ok
  check r1.code == 1
  check cleanMessage(r1) == "something failed"
  let r2 = execGrim(@["usage", "bad"])
  check not r2.ok
  check r2.code == 2
  check cleanMessage(r2) == "unknown option: --bad"

test "guard is inert on stdout when illwill was never initialised":
  check not gIllwillActive
  check not gSuspended
