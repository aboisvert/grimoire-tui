## End-to-end client checks against a deterministic fake grim binary.

import std/[unittest, os, strutils]
import grim_ui/[grimclient, model]
import support

putEnv("GRIM_BIN", fakeGrimBin())

test "full discovery sequence through the guard":
  let (vr, vnode) = execJson(@["vault", "list", "--format", "json"])
  check vr.ok
  let vaults = parseVaultList(vnode)
  check vaults == @["a", "b"]
  for id in vaults:
    let (r, node) = execJson(@["vault", "get", id, "--format", "json"])
    check r.ok
    check parseVaultGet(node, id).id == id

test "discover then reveal an item":
  let (lr, lnode) = execJson(@["item", "list", "--format", "json", "--vault", "a"])
  check lr.ok
  let items = parseItemList(lnode)
  check items.len == 1
  let (dr, dnode) = execJson(@["item", "get", items[0].id, "--vault", "a",
                               "--format", "json", "--reveal"])
  check dr.ok
  let detail = parseItemDetail(dnode)
  check detail.fields[0].value == "sekrit"
  check detail.fields[0].reference.startsWith("op://")

test "grim run propagates the child exit code":
  let r = execGrim(@["run", "--", "sh", "-c", "exit 7"], inheritStreams = true)
  check r.code == 7
