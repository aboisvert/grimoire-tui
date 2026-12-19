## Typed view over grim's JSON output. No crypto/vault logic lives here.

import std/json

proc getS*(node: JsonNode, key: string): string =
  if node != nil and node.kind == JObject and node.hasKey(key) and
      node[key].kind == JString:
    node[key].getStr()
  else:
    ""

type
  Vault* = object
    id*: string
    name*: string
    description*: string
    gpgRecipient*: string
    created*: string
    updated*: string
    secret*: string

  Field* = object
    id*: string
    label*: string
    kind*: string
    value*: string
    reference*: string
    concealed*: bool

  Item* = object
    id*: string
    title*: string
    category*: string
    vaultId*: string
    vaultName*: string
    createdAt*: string
    updatedAt*: string
    fields*: seq[Field]

proc parseVaultList*(node: JsonNode): seq[string] =
  result = @[]
  if node == nil or node.kind != JArray:
    return
  for v in node:
    let id = v.getS("id")
    if id.len > 0:
      result.add id

proc parseVaultGet*(node: JsonNode, fallbackId: string): Vault =
  result = Vault(id: fallbackId)
  if node == nil or node.kind != JObject:
    return
  result.id = if node.getS("id").len > 0: node.getS("id") else: fallbackId
  result.name = node.getS("name")
  if result.name.len == 0:
    result.name = result.id
  result.description = node.getS("description")
  result.gpgRecipient = node.getS("gpg_recipient")
  result.created = node.getS("created")
  result.updated = node.getS("updated")
  result.secret = node.getS("secret")

proc parseItemSummary*(node: JsonNode): Item =
  result = Item()
  if node == nil or node.kind != JObject:
    return
  result.id = node.getS("id")
  result.title = node.getS("title")
  result.category = node.getS("category")
  result.createdAt = node.getS("created_at")
  result.updatedAt = node.getS("updated_at")
  let v = node["vault"]
  if v != nil and v.kind == JObject:
    result.vaultId = v.getS("id")
    result.vaultName = v.getS("name")

proc parseItemList*(node: JsonNode): seq[Item] =
  result = @[]
  if node == nil or node.kind != JArray:
    return
  for it in node:
    result.add parseItemSummary(it)

proc parseItemDetail*(node: JsonNode): Item =
  result = parseItemSummary(node)
  if node == nil or node.kind != JObject:
    return
  let fs = node["fields"]
  if fs == nil or fs.kind != JArray:
    return
  for f in fs:
    if f.kind != JObject:
      continue
    var fld = Field(
      id: f.getS("id"),
      label: f.getS("label"),
      kind: f.getS("type"),
      reference: f.getS("reference"),
      concealed: f.hasKey("value_enc") or f.getS("type") == "CONCEALED" or
                  f.getS("purpose") == "PASSWORD")
    if fld.label.len == 0:
      fld.label = fld.id
    if f.hasKey("value") and f["value"].kind == JString:
      fld.value = f["value"].getStr()
    result.fields.add fld
