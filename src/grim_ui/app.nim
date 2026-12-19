## Application state machine and main loop.

import std/[times, json, strutils, os]
import illwill
import grimclient, layout, model, recipients, util
import views/[browse, forms]

var
  gState: BrowseState
  gTb: TerminalBuffer
  gWidth = 0
  gHeight = 0
  gDiscoveryOk = false
  sigintRequested = false
  sgrBuf: seq[int] = @[]

proc ctrlCHook() {.noconv.} =
  sigintRequested = true

proc cleanExit*() {.noreturn.} =
  ## Restore the terminal unless grim currently owns it (guard's finally re-inits).
  if not gSuspended and gIllwillActive:
    illwillDeinit()
  quit(0)

proc termSize(): tuple[w, h: int] =
  let w = terminalWidth()
  let h = terminalHeight()
  ((if w <= 0: 80 else: w), (if h <= 0: 24 else: h))

proc renderCurrent() =
  renderBrowse(gTb, gState)
  case gState.mode
  of browse:
    discard
  of form:
    let labels = if gState.labels.len > 0: gState.labels else: @["Value"]
    let bufs = if gState.bufs.len > 0: gState.bufs else: @[""]
    let masked = case gState.action
      of createSecret, editSecret, rotateSecret: @[1]
      of createItem: @[3]
      of editItem: @[2]
      else: @[]
    drawForm(gTb, formActionTitle(gState.action), labels, bufs, gState.field,
             masked,
             gState.formError, gState.buttonFocus)
  of recipientPicker:
    drawRecipientPicker(gTb, gState.recipients, gState.recipientIndex)
  of confirm:
    drawConfirm(gTb, gState.confirmMessage, gState.buttonFocus)
  of palette:
    drawPalette(gTb, gState.bufs[0])
  of help:
    drawHelp(gTb, gState.activePane == vaultPane)
  gTb.display()

proc setStatus(r: GrimResult) =
  if r.ok:
    gState.status = "last: ok (" & $r.code & ")"
  else:
    gState.status = "last: " & cleanMessage(r) & " (" & $r.code & ")"

proc currentVaultId(): string =
  if gState.selectedVault >= 0 and gState.selectedVault < gState.vaults.len:
    gState.vaults[gState.selectedVault].id
  else:
    ""

proc currentVaultName(): string =
  if gState.selectedVault >= 0 and gState.selectedVault < gState.vaults.len:
    let v = gState.vaults[gState.selectedVault]
    if v.name.len > 0: v.name else: v.id
  else:
    ""

proc clearReveal() =
  gState.reveal = false
  gState.revealUntil = 0
  gState.detail = Item()

proc loadDetail(doReveal: bool) =
  if gState.selectedItem < 0 or gState.selectedItem >= gState.items.len:
    clearReveal()
    return
  let it = gState.items[gState.selectedItem]
  var vid = it.vaultId
  if vid.len == 0:
    vid = currentVaultId()
  if vid.len == 0:
    gState.status = "no vault selected"
    return
  var args = @["item", "get", it.id, "--vault", vid, "--format", "json"]
  if doReveal:
    args.add "--reveal"
  let (r, node) = execJson(args, suspend = doReveal)
  if not r.ok:
    setStatus(r)
    return
  gState.detail = parseItemDetail(node)
  gState.reveal = doReveal
  gState.revealUntil = if doReveal: epochTime() + 10.0 else: 0
  setStatus(r)

proc ensureVaultSelection() =
  if gState.vaults.len == 0:
    gState.selectedVault = -1
  elif gState.vaults.len == 1:
    gState.selectedVault = 0
  elif gState.selectedVault < 0 or gState.selectedVault >= gState.vaults.len:
    gState.selectedVault = 0

proc ensureDetailLoaded(doReveal = false)
proc ensureItemSelection() =
  if gState.items.len == 0:
    gState.selectedItem = -1
    return
  if gState.selectedItem < 0 or gState.selectedItem >= gState.items.len:
    gState.selectedItem = 0
  if gState.selectedItem >= 0:
    ensureDetailLoaded()

proc markItemsStale() =
  gState.items = @[]
  gState.itemsVaultId = ""
  gState.selectedItem = -1
  clearReveal()

proc loadItems() =
  gState.items = @[]
  clearReveal()
  gState.itemsVaultId = ""
  if gState.selectedVault < 0 or gState.selectedVault >= gState.vaults.len:
    return
  let vid = gState.vaults[gState.selectedVault].id
  let (r, node) = execJson(@["item", "list", "--format", "json",
                            "--vault", vid], suspend = false)
  if not r.ok:
    setStatus(r)
    return
  gState.items = parseItemList(node)
  gState.itemsVaultId = vid
  setStatus(r)
  ensureItemSelection()

proc ensureItemsForVault() =
  let vid = currentVaultId()
  if vid.len == 0:
    markItemsStale()
    return
  if gState.itemsVaultId != vid:
    loadItems()
  else:
    ensureItemSelection()

proc ensureDetailLoaded(doReveal = false) =
  if gState.selectedItem < 0 or gState.selectedItem >= gState.items.len:
    clearReveal()
    return
  let it = gState.items[gState.selectedItem]
  if not doReveal and gState.detail.id == it.id:
    return
  loadDetail(doReveal)

proc itemSelectionChanged() =
  clearReveal()

proc loadVaults() =
  gState.defaultVault = defaultVault()
  let (r, node) = execJson(@["vault", "list", "--format", "json"],
                           suspend = false)
  gDiscoveryOk = r.ok
  if not r.ok:
    setStatus(r)
    return
  gState.vaults = @[]
  for id in parseVaultList(node):
    let (gr, gn) = execJson(@["vault", "get", id, "--format", "json"],
                            suspend = false)
    var v = parseVaultGet(gn, id)
    if not gr.ok:
      v.name = id
      setStatus(gr)
    gState.vaults.add v
  setStatus(r)
  ensureVaultSelection()
  if gState.vaults.len > 0:
    loadItems()

proc filterQueryActive(): string =
  if gState.filterMode: gState.filterQuery else: ""

proc visibleVaults(): seq[int] =
  let q = filterQueryActive()
  for i, v in gState.vaults:
    if fuzzyMatch(v.name, q) or fuzzyMatch(v.id, q):
      result.add i

proc visibleItems(): seq[int] =
  let q = filterQueryActive()
  for i, it in gState.items:
    if fuzzyMatch(it.title, q) or fuzzyMatch(it.category, q):
      result.add i

proc stepVisible(current, delta: int, vis: seq[int]): int =
  if vis.len == 0:
    return current
  let pos = vis.find(current)
  if pos < 0:
    return vis[0]
  vis[(pos + delta + vis.len) mod vis.len]

proc lastVisible(vis: seq[int]): int =
  if vis.len > 0: vis[vis.len - 1] else: -1

proc isShiftTab(): bool =
  ## illwill does not map ESC [ Z; peek for it after an Escape keypress.
  if getKeyWithTimeout(10) == Key.LeftBracket:
    return getKeyWithTimeout(10) == Key.Z
  false

proc cyclePane(backwards: bool) =
  clearReveal()
  gState.activePane = if backwards:
    case gState.activePane
    of vaultPane: detailPane
    of itemPane: vaultPane
    of detailPane: itemPane
  else:
    case gState.activePane
    of vaultPane: itemPane
    of itemPane: detailPane
    of detailPane: vaultPane
  if gState.activePane == itemPane:
    ensureItemsForVault()
  elif gState.activePane == detailPane:
    ensureItemsForVault()
    ensureDetailLoaded()

proc applyMouse(x, y: int, scroll, scrollUp, leftClick: bool) =
  let pr = paneRects(gWidth, gHeight)
  if scroll:
    let dir = if scrollUp: -1 else: 1
    clearReveal()
    case gState.activePane
    of vaultPane:
      gState.selectedVault = stepVisible(gState.selectedVault, dir, visibleVaults())
      markItemsStale()
    of itemPane:
      gState.selectedItem = stepVisible(gState.selectedItem, dir, visibleItems())
      itemSelectionChanged()
    of detailPane:
      gState.selectedItem = stepVisible(gState.selectedItem, dir, visibleItems())
      itemSelectionChanged()
      ensureDetailLoaded()
    return
  if not leftClick:
    return
  if y >= pr.vaults.y and y <= pr.vaults.y2:
    gState.activePane = vaultPane
    let idx = y - pr.vaults.y - 1
    let vis = visibleVaults()
    if idx >= 0 and idx < vis.len:
      clearReveal()
      gState.selectedVault = vis[idx]
      markItemsStale()
  elif y >= pr.items.y and y <= pr.items.y2:
    gState.activePane = itemPane
    ensureItemsForVault()
    let idx = y - pr.items.y - 1
    let vis = visibleItems()
    if idx >= 0 and idx < vis.len:
      clearReveal()
      gState.selectedItem = vis[idx]
      itemSelectionChanged()
      if gState.activePane == detailPane:
        ensureDetailLoaded()
  elif y >= pr.detail.y and y <= pr.detail.y2:
    gState.activePane = detailPane

proc handleMouse() =
  let m = getMouse()
  applyMouse(m.x, m.y, m.scroll, m.scrollDir == sdUp,
             m.action == mbaPressed and m.button == mbLeft)

proc consumeSgrMouse(key: Key): bool =
  ## POSIX illwill swallows ESC [ < but leaves `button;x;yM` in the stream.
  ## Collect those bytes and turn them into a real mouse action.
  when defined(posix):
    var code = -1
    if key >= Key.Zero and key <= Key.Nine:
      code = ord(key)
    elif key == Key.Semicolon:
      code = ord(';')
    if code >= 0:
      sgrBuf.add code
      if sgrBuf.len > 24:
        sgrBuf.setLen(0)
      return true
    if (key == Key.M or key == Key.ShiftM) and sgrBuf.len > 0:
      var raw = ""
      for c in sgrBuf:
        raw.add char(c)
      sgrBuf.setLen(0)
      let parts = raw.split(';')
      if parts.len >= 3:
        let bits = parseInt(parts[0])
        let x = parseInt(parts[1]) - 1
        let y = parseInt(parts[2]) - 1
        let scroll = (bits and 64) != 0
        let scrollUp = (bits and 1) == 0
        let leftClick = (bits and 3) == 0 and (bits and 32) == 0
        applyMouse(x, y, scroll, scrollUp, key == Key.ShiftM and leftClick)
      return true
    if sgrBuf.len > 0:
      sgrBuf.setLen(0)
  false

proc copyReference() =
  var refText = ""
  case gState.refScheme
  of grimRef:
    if gState.detail.title.len == 0:
      loadDetail(false)
    let vault = if gState.detail.vaultName.len > 0:
                  gState.detail.vaultName
                else:
                  currentVaultName()
    let title = if gState.detail.title.len > 0:
                  gState.detail.title
                else:
                  if gState.selectedItem >= 0 and
                      gState.selectedItem < gState.items.len:
                    gState.items[gState.selectedItem].title
                  else: ""
    if vault.len == 0 or title.len == 0:
      gState.status = "select an item first"
      return
    refText = makeGrimRef(vault, title)
  of opRef:
    if gState.detail.title.len == 0:
      loadDetail(false)
    for f in gState.detail.fields:
      if f.reference.len > 0:
        refText = f.reference
        break
    if refText.len == 0:
      gState.status = "no op:// reference for this item"
      return
  if copyToClipboard(refText):
    gState.status = "copied " & $gState.refScheme & " ref"
    gState.refScheme = if gState.refScheme == grimRef: opRef else: grimRef
  else:
    gState.status = "no clipboard tool (wl-copy / xclip / pbcopy)"

proc copyPlaintext() =
  if not gState.reveal:
    gState.status = "reveal first (r)"
    return
  var value = ""
  for f in gState.detail.fields:
    if f.value.len > 0:
      value = f.value
      break
  if value.len == 0:
    gState.status = "nothing revealed to copy"
  elif copyToClipboard(value):
    gState.status = "copied revealed value"
  else:
    gState.status = "no clipboard tool (wl-copy / xclip / pbcopy)"

proc selectedSecretTitle(): string =
  if gState.selectedItem >= 0 and gState.selectedItem < gState.items.len:
    gState.items[gState.selectedItem].title
  else:
    ""

proc selectedItem(): Item =
  if gState.selectedItem >= 0 and gState.selectedItem < gState.items.len:
    gState.items[gState.selectedItem]
  else:
    Item()

proc drainModalKeys() =
  ## Drop key repeat when a modal opens (e.g. `d` must not dismiss confirm).
  flushStdin()
  while getKeyWithTimeout(0) != Key.None:
    discard

proc openForm(action: ActionKind, labels: seq[string], bufs: seq[string]) =
  gState.mode = form
  gState.action = action
  gState.field = 0
  gState.buttonFocus = -1
  gState.labels = labels
  gState.bufs = bufs
  gState.formError = ""
  drainModalKeys()

proc cancelForm() =
  gState.mode = browse
  for i in 0 ..< gState.bufs.len:
    gState.bufs[i] = ""
  gState.formError = ""
  gState.buttonFocus = -1
  if gState.vaults.len == 0:
    gState.status = "no vaults — press c in VAULTS to create one"

proc formFocusDown() =
  if gState.buttonFocus >= 0:
    if gState.buttonFocus == 0:
      gState.buttonFocus = 1
    else:
      gState.buttonFocus = -1
      gState.field = 0
  elif gState.bufs.len == 0:
    gState.buttonFocus = 0
  elif gState.field + 1 < gState.bufs.len:
    inc gState.field
  else:
    gState.buttonFocus = 0

proc formFocusUp() =
  if gState.buttonFocus >= 0:
    if gState.buttonFocus == 1:
      gState.buttonFocus = 0
    else:
      gState.buttonFocus = -1
      if gState.bufs.len > 0:
        gState.field = gState.bufs.len - 1
  elif gState.field > 0:
    dec gState.field
  else:
    gState.buttonFocus = 1

proc openSecretForm(action: ActionKind) =
  openForm(action, @["Title", "Value"],
           @[if action == editSecret: selectedSecretTitle() else: "", ""])

proc openVaultCreateForm() =
  let keys = listSecretRecipients()
  var initial = getEnv("GRIM_GPG_RECIPIENT")
  var idx = -1
  if initial.len == 0 and keys.len > 0:
    initial = keys[0].fingerprint
    idx = 0
  for i, k in keys:
    if initial.len > 0 and (k.fingerprint == initial or k.uid == initial):
      idx = i
  openForm(createVault,
           @["Vault id", "GPG recipient (pick or type)",
             "Description (applied after create)",
             "Location (h=HOME/GRIM_HOME, c=current dir)"],
           @["", initial, "", "h"])
  gState.recipients = keys
  gState.recipientIndex = if idx >= 0: idx else: 0
  gState.recipientActive = idx >= 0

proc openVaultEditForm() =
  var v = Vault()
  if gState.selectedVault >= 0 and gState.selectedVault < gState.vaults.len:
    v = gState.vaults[gState.selectedVault]
  openForm(editVault,
           @["Vault id", "Description", "GPG recipient (blank = keep)",
             "Secret id (blank = keep)"],
           @[v.id, v.description, "", ""])

proc openVaultRotateForm() =
  openForm(rotateSecret, @["New secret id", "Value (blank = generate)"],
           @["", ""])

proc askDeleteVault() =
  if gState.selectedVault < 0 or gState.selectedVault >= gState.vaults.len:
    gState.status = "select a vault first"
    return
  gState.confirmMessage = "Delete vault " &
    gState.vaults[gState.selectedVault].id & " and all its items?"
  gState.action = deleteVault
  gState.buttonFocus = 0
  gState.mode = confirm
  drainModalKeys()

proc formFail(msg: string) =
  gState.formError = msg
  gState.status = "form error: " & msg

proc submitForm() =
  var ok = false
  let vid = currentVaultId()
  case gState.action
  of createSecret, editSecret:
    if gState.bufs[0].len == 0:
      formFail("title required")
      return
    if vid.len == 0:
      formFail("no vault selected")
      return
    let verb = if gState.action == createSecret: "create" else: "edit"
    let r = execGrim(@["secret", verb, gState.bufs[0], "--vault", vid,
                       "--stdin"], gState.bufs[1])
    setStatus(r)
    ok = r.ok
    if not r.ok:
      formFail(cleanMessage(r))
    else:
      loadItems()
      gState.status = gState.status & " (saved)"
  of createItem:
    if vid.len == 0 or gState.bufs[0].len == 0:
      formFail("vault and title required")
      return
    var fields = newJArray()
    fields.add(%*{"id": gState.bufs[2], "type": "CONCEALED",
                   "value": gState.bufs[3]})
    let tpl = $(%*{"title": gState.bufs[0], "category": gState.bufs[1],
                    "fields": fields})
    let r = execGrim(@["item", "create", "-", "--format", "json",
                       "--vault", vid], tpl)
    setStatus(r)
    ok = r.ok
    if not r.ok:
      formFail(cleanMessage(r))
    else:
      loadItems()
      gState.status = gState.status & " (item created)"
  of editItem:
    let it = selectedItem()
    if it.id.len == 0 or vid.len == 0:
      formFail("select an item first")
      return
    let (dr, _) = execJson(@["item", "get", it.id, "--vault", vid,
                             "--format", "json", "--reveal"])
    if not dr.ok:
      setStatus(dr)
      formFail(cleanMessage(dr))
      return
    var node = parseJson(dr.stdout)
    node["title"] = %gState.bufs[0]
    if node.hasKey("fields") and node["fields"].kind == JArray:
      for f in node["fields"]:
        if f.kind == JObject and f.getS("id") == gState.bufs[1]:
          f["value"] = %gState.bufs[2]
          f.delete("reference")
    let r = execGrim(@["item", "edit", it.id, "--vault", vid,
                       "--format", "json"], $node)
    setStatus(r)
    ok = r.ok
    if not r.ok:
      formFail(cleanMessage(r))
    else:
      loadItems()
      gState.status = gState.status & " (item updated)"
  of createVault:
    if gState.bufs[0].len == 0:
      formFail("vault id required")
      return
    var args = @["vault", "create", gState.bufs[0], "--format", "json"]
    if gState.bufs[1].len > 0:
      args.add "--gpg-recipient"
      args.add gState.bufs[1]
    # grim's `vault create --format json` mode has no --description flag;
    # apply the description with a separate `vault edit` after creation.
    let location = parseVaultLocation(gState.bufs[3])
    let savedHome = activeGrimHome
    if location == 2:
      let localHome = getCurrentDir() / ".grimoire"
      createDir(localHome)
      setFilePermissions(localHome, {fpUserRead, fpUserWrite, fpUserExec})
      activeGrimHome = localHome
      applyActiveGrimHome()
    let r = execGrim(args)
    if not r.ok:
      activeGrimHome = savedHome
      applyActiveGrimHome()
    setStatus(r)
    ok = r.ok
    if not r.ok:
      formFail(cleanMessage(r))
    else:
      if gState.bufs[2].len > 0:
        let er = execGrim(@["vault", "edit", gState.bufs[0],
                            "--description", gState.bufs[2]])
        if not er.ok:
          setStatus(er)
      loadVaults()
      gState.status = gState.status & " (vault created in " &
                      (if location == 2: "current dir" else: "HOME/GRIM_HOME") & ")"
  of editVault:
    if gState.bufs[0].len == 0:
      formFail("vault id required")
      return
    var args = @["vault", "edit", gState.bufs[0]]
    if gState.bufs[1].len > 0:
      args.add "--description"
      args.add gState.bufs[1]
    if gState.bufs[2].len > 0:
      args.add "--gpg-recipient"
      args.add gState.bufs[2]
    if gState.bufs[3].len > 0:
      args.add "--secret"
      args.add gState.bufs[3]
    let r = execGrim(args)
    setStatus(r)
    ok = r.ok
    if not r.ok:
      formFail(cleanMessage(r))
    else:
      loadVaults()
      gState.status = gState.status & " (vault updated)"
  of rotateSecret:
    if gState.bufs[0].len == 0 or vid.len == 0:
      formFail("secret id and vault required")
      return
    let r = execGrim(@["vault", "rotate-secret", gState.bufs[0],
                       "--vault", vid, "--stdin"], gState.bufs[1])
    setStatus(r)
    ok = r.ok
    if not r.ok:
      formFail(cleanMessage(r))
  of serviceAccount:
    if gState.bufs[0].len == 0 or gState.bufs[1].len == 0:
      formFail("name and grant required")
      return
    var args = @["service-account", "create", gState.bufs[0],
                 "--vault", gState.bufs[1], "--raw"]
    if gState.bufs[2].len > 0:
      args.add "--expires-in"
      args.add gState.bufs[2]
    let r = execGrim(args)
    ok = r.ok
    if r.ok:
      if copyToClipboard(r.stdout.strip()):
        gState.status = "token created and copied"
      else:
        gState.status = "token created; no clipboard tool available"
    else:
      setStatus(r)
      formFail(cleanMessage(r))
  of runCommand:
    let words = gState.bufs[0].splitWhitespace()
    if words.len == 0:
      formFail("command required")
      return
    var args = @["run", "--"]
    for word in words:
      args.add word
    let r = execGrim(args, inheritStreams = true)
    ok = r.code >= 0
    gState.status = "child exit: " & $r.code
    if not ok:
      formFail(cleanMessage(r))
  else:
    discard
  if ok:
    # Zero every form buffer: values and tokens must not linger in memory.
    for i in 0 ..< gState.bufs.len:
      gState.bufs[i] = ""
    gState.formError = ""
    gState.mode = browse
  # On failure the form stays open with the error shown inside it.

proc askDeleteSecret() =
  let title = selectedSecretTitle()
  if title.len == 0:
    gState.status = "select a secret first"
    return
  gState.confirmMessage = "Delete secret " & title & "?"
  gState.action = deleteSecret
  gState.buttonFocus = 0
  gState.mode = confirm
  drainModalKeys()

proc runConfirmed() =
  if gState.action == deleteVault:
    let vid = currentVaultId()
    if vid.len > 0:
      let r = execGrim(@["vault", "delete", vid, "--force"])
      setStatus(r)
      if r.ok:
        gState.selectedVault = 0
        gState.selectedItem = -1
        loadVaults()
  elif gState.action == deleteSecret:
    let title = selectedSecretTitle()
    let vid = currentVaultId()
    if title.len > 0 and vid.len > 0:
      let r = execGrim(@["secret", "delete", title, "--vault", vid, "--force"])
      setStatus(r)
      if r.ok:
        loadItems()
  gState.mode = browse
  gState.action = none

proc runPalette() =
  let raw = gState.bufs[0].strip()
  let parts = raw.splitWhitespace()
  gState.bufs[0] = ""
  gState.mode = browse
  if parts.len == 0:
    return
  case parts[0]
  of "help":
    gState.mode = help
  of "q", "quit":
    cleanExit()
  of "filter":
    gState.filterMode = true
    gState.filterQuery = ""
  of "reveal":
    loadDetail(true)
  of "copy":
    if parts.len > 1 and parts[1] == "value":
      copyPlaintext()
    else:
      copyReference()
  of "secret":
    if parts.len > 1 and parts[1] == "create":
      openSecretForm(createSecret)
    elif parts.len > 1 and parts[1] == "edit":
      openSecretForm(editSecret)
    else:
      gState.status = "usage: secret create|edit"
  of "item":
    if parts.len > 1 and parts[1] == "create":
      openForm(createItem, @["Title", "Category", "Field id", "Value"],
               @["", "LOGIN", "password", ""])
    elif parts.len > 1 and parts[1] == "edit":
      openForm(editItem, @["Title", "Field id", "New value"],
               @[selectedItem().title, "password", ""])
    else:
      gState.status = "usage: item create|edit"
  of "vault":
    if parts.len > 1 and parts[1] == "create":
      openVaultCreateForm()
    elif parts.len > 1 and parts[1] == "edit":
      openVaultEditForm()
    elif parts.len > 1 and parts[1] == "delete":
      askDeleteVault()
    elif parts.len > 1 and (parts[1] == "re-encrypt" or parts[1] == "rotate"):
      openVaultRotateForm()
    else:
      gState.status = "usage: vault create|edit|delete|re-encrypt"
  of "service", "service-account":
    openForm(serviceAccount, @["Name", "Grant (vault:caps)", "Expires in"],
             @["", currentVaultId() & ":read_items", ""])
  of "run":
    let cmd = if raw.len > 3: raw[3 ..^ 1].strip() else: ""
    openForm(runCommand, @["Command (whitespace-separated argv)"], @[cmd])
  of "read":
    if parts.len < 2:
      gState.status = "usage: read <op:// or grim:// reference>"
      return
    let r = execGrim(@["read", parts[1]])
    if not r.ok:
      setStatus(r)
    elif gState.reveal:
      if copyToClipboard(r.stdout.strip()):
        gState.status = "read value copied"
      else:
        gState.status = "read ok; no clipboard tool available"
    else:
      gState.status = "read ok (value concealed; r to reveal before copy)"
  of "inject":
    # inject -i <file> -o <file>; write only to the user-named output file.
    var args = @["inject"]
    var i = 1
    while i < parts.len:
      if (parts[i] == "-i" or parts[i] == "-o") and i + 1 < parts.len:
        args.add parts[i]
        args.add parts[i + 1]
        inc i
      inc i
    if args.len < 5:
      gState.status = "usage: inject -i <file> -o <file>"
      return
    let r = execGrim(args)
    setStatus(r)
    if r.ok:
      gState.status = "injected to " & args[^1]
  of "account":
    let (r, node) = execJson(@["account", "list", "--format", "json"],
                             suspend = false)
    if r.ok:
      gState.status = "account: " & node.getS("name") & " (" &
                      node.getS("id") & ")"
    else:
      setStatus(r)
  else:
    gState.status = "unknown command: " & parts[0]

proc run*() =
  setupGpgTty()
  applyActiveGrimHome()
  setControlCHook(ctrlCHook)
  illwillInit(fullscreen = true, mouse = mouseCaptureEnabled())
  hideCursor()
  gIllwillActive = true
  let initialSize = termSize()
  gWidth = initialSize.w
  gHeight = initialSize.h
  gTb = newTerminalBuffer(gWidth, gHeight)
  afterResume = proc() = renderCurrent()

  gState = BrowseState(selectedVault: 0, selectedItem: -1,
                       activePane: vaultPane, refScheme: grimRef,
                       mode: browse, action: none, field: 0, buttonFocus: -1,
                       bufs: @[""], labels: @[])
  loadVaults()
  if gDiscoveryOk and gState.vaults.len == 0:
    openVaultCreateForm()
    gState.status = "no vaults yet — create the first one"

  while true:
    if sigintRequested:
      cleanExit()
    let inTextEntry = gState.mode in {form, palette, confirm,
                                      recipientPicker} or gState.filterMode
    if inTextEntry != textEntryActive:
      setTextEntry(inTextEntry)
    if gState.reveal and epochTime() >= gState.revealUntil:
      clearReveal()
    let sz = termSize()
    if sz.w != gWidth or sz.h != gHeight:
      gWidth = sz.w
      gHeight = sz.h
      gTb = newTerminalBuffer(gWidth, gHeight)
    renderCurrent()

    let key = getKeyWithTimeout(60)

    when defined(posix):
      if mouseCaptureEnabled() and not textEntryActive and
          consumeSgrMouse(key):
        continue

    if gState.mode == help:
      case key
      of Key.Escape, Key.Enter, Key.Space, Key.Q, Key.QuestionMark:
        gState.mode = browse
      else:
        discard
      continue

    if gState.mode == palette:
      case key
      of Key.Escape:
        gState.mode = browse
        gState.bufs[0] = ""
      of Key.Enter:
        runPalette()
      of Key.Backspace:
        if gState.bufs[0].len > 0:
          gState.bufs[0].setLen(gState.bufs[0].len - 1)
      else:
        if ord(key) >= 32 and ord(key) <= 126:
          gState.bufs[0].add char(ord(key))
      continue

    if gState.mode == recipientPicker:
      case key
      of Key.Up:
        if gState.recipients.len > 0:
          gState.recipientIndex =
            (gState.recipientIndex - 1 + gState.recipients.len) mod
            gState.recipients.len
      of Key.Down:
        if gState.recipients.len > 0:
          gState.recipientIndex =
            (gState.recipientIndex + 1) mod gState.recipients.len
      of Key.Enter:
        if gState.recipients.len > 0:
          gState.bufs[1] = gState.recipients[gState.recipientIndex].fingerprint
          gState.recipientActive = true
        gState.mode = form
        gState.field = 2
      of Key.Escape:
        gState.mode = form
      else:
        discard
      continue

    if gState.mode == form:
      case key
      of Key.Escape:
        cancelForm()
      of Key.Tab, Key.Down:
        formFocusDown()
      of Key.Up:
        formFocusUp()
      of Key.Left:
        if gState.buttonFocus >= 0:
          gState.buttonFocus = 0
      of Key.Right:
        if gState.buttonFocus >= 0:
          gState.buttonFocus = 1
      of Key.Enter:
        if gState.buttonFocus == 0:
          submitForm()
        elif gState.buttonFocus == 1:
          cancelForm()
        elif gState.action == createVault and gState.field == 1:
          gState.mode = recipientPicker
        else:
          formFocusDown()
      of Key.Backspace:
        if gState.buttonFocus == -1 and gState.field < gState.bufs.len and
            gState.bufs[gState.field].len > 0:
          gState.bufs[gState.field].setLen(gState.bufs[gState.field].len - 1)
      else:
        if gState.buttonFocus == -1 and ord(key) >= 32 and ord(key) <= 126 and
            gState.field < gState.bufs.len:
          if gState.action == createVault and gState.field == 3:
            # Location is a single-choice field: typing replaces the default.
            gState.bufs[3] = $char(ord(key))
          else:
            gState.bufs[gState.field].add char(ord(key))
            if gState.action == createVault and gState.field == 1:
              gState.recipientActive = false
      continue

    if gState.mode == confirm:
      case key
      of Key.Up, Key.Left:
        gState.buttonFocus = 0
      of Key.Down, Key.Right:
        gState.buttonFocus = 1
      of Key.Enter:
        if gState.buttonFocus == 0:
          runConfirmed()
        else:
          gState.mode = browse
          gState.action = none
      of Key.Y:
        runConfirmed()
      of Key.Escape, Key.N:
        gState.mode = browse
        gState.action = none
      of Key.D:
        ## Same physical key as delete (`d`); ignore repeat after opening confirm.
        discard
      else:
        discard
      continue

    if gState.filterMode:
      case key
      of Key.Escape:
        gState.filterMode = false
        gState.filterQuery = ""
      of Key.Backspace:
        if gState.filterQuery.len > 0:
          gState.filterQuery.setLen(gState.filterQuery.len - 1)
      of Key.Enter:
        gState.filterMode = false
      else:
        if ord(key) >= 32 and ord(key) <= 126:
          gState.filterQuery.add char(ord(key))
      continue

    case key
    of Key.Q, Key.CtrlC:
      cleanExit()
    of Key.J, Key.Down:
      clearReveal()
      case gState.activePane
      of vaultPane:
        gState.selectedVault = stepVisible(gState.selectedVault, 1, visibleVaults())
        markItemsStale()
      of itemPane:
        gState.selectedItem = stepVisible(gState.selectedItem, 1, visibleItems())
        itemSelectionChanged()
      of detailPane:
        gState.selectedItem = stepVisible(gState.selectedItem, 1, visibleItems())
        itemSelectionChanged()
        ensureDetailLoaded()
    of Key.K, Key.Up:
      clearReveal()
      case gState.activePane
      of vaultPane:
        gState.selectedVault = stepVisible(gState.selectedVault, -1, visibleVaults())
        markItemsStale()
      of itemPane:
        gState.selectedItem = stepVisible(gState.selectedItem, -1, visibleItems())
        itemSelectionChanged()
      of detailPane:
        gState.selectedItem = stepVisible(gState.selectedItem, -1, visibleItems())
        itemSelectionChanged()
        ensureDetailLoaded()
    of Key.G:
      clearReveal()
      case gState.activePane
      of vaultPane:
        gState.selectedVault = lastVisible(visibleVaults())
        markItemsStale()
      of itemPane:
        gState.selectedItem = lastVisible(visibleItems())
        itemSelectionChanged()
      of detailPane:
        gState.selectedItem = lastVisible(visibleItems())
        itemSelectionChanged()
        ensureDetailLoaded()
    of Key.Tab:
      cyclePane(false)
    of Key.Mouse:
      if mouseCaptureEnabled():
        handleMouse()
    of Key.Enter:
      clearReveal()
      case gState.activePane
      of vaultPane:
        gState.activePane = itemPane
        ensureItemsForVault()
      of itemPane:
        if gState.selectedItem >= 0:
          gState.activePane = detailPane
          ensureDetailLoaded()
      of detailPane:
        discard
    of Key.Escape:
      if isShiftTab():
        cyclePane(true)
      else:
        clearReveal()
        case gState.activePane
        of vaultPane: discard
        of itemPane: gState.activePane = vaultPane
        of detailPane: gState.activePane = itemPane
    of Key.Slash:
      gState.filterMode = true
      gState.filterQuery = ""
    of Key.C, Key.ShiftC:
      # c = create everywhere: vault here, secret in the item panes.
      # C = create vault here, op-style item in the item panes.
      if gState.activePane == vaultPane:
        openVaultCreateForm()
      elif key == Key.ShiftC:
        openForm(createItem, @["Title", "Category", "Field id", "Value"],
                 @["", "LOGIN", "password", ""])
      else:
        openSecretForm(createSecret)
    of Key.E:
      if gState.activePane == vaultPane:
        openVaultEditForm()
      else:
        openSecretForm(editSecret)
    of Key.D:
      if gState.activePane == vaultPane:
        askDeleteVault()
      else:
        askDeleteSecret()
    of Key.R:
      if gState.activePane == vaultPane:
        openVaultRotateForm()
      else:
        loadDetail(true)
    of Key.Y:
      if gState.activePane == vaultPane:
        gState.status = "copy ref works in ITEMS/DETAIL"
      else:
        copyReference()
    of Key.P:
      if gState.activePane == vaultPane:
        gState.status = "copy value works in ITEMS/DETAIL"
      else:
        copyPlaintext()
    of Key.S:
      if gState.activePane != vaultPane:
        gState.status = "Tab to VAULTS to set the default vault"
      else:
        let vid = currentVaultId()
        if vid.len == 0:
          gState.status = "no vault selected"
        else:
          let r = execGrim(@["vault", "use", vid])
          setStatus(r)
    of Key.Colon:
      gState.mode = palette
      gState.bufs = @[""]
    of Key.QuestionMark:
      gState.mode = help
    else:
      discard
