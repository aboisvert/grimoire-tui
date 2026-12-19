## Three-pane master-detail browse view.

import illwill
import ../layout, ../model, ../recipients, ../theme, ../widgets, ../util
import forms

type
  Pane* = enum
    vaultPane, itemPane, detailPane

  BrowseState* = object
    vaults*: seq[Vault]
    items*: seq[Item]
    selectedVault*: int
    selectedItem*: int
    activePane*: Pane
    detail*: Item
    reveal*: bool
    revealUntil*: float
    filterMode*: bool
    filterQuery*: string
    refScheme*: RefScheme
    defaultVault*: string
    mode*: UiMode
    action*: ActionKind
    bufs*: seq[string]
    labels*: seq[string]
    field*: int
    formError*: string
    recipients*: seq[Recipient]
    recipientIndex*: int
    recipientActive*: bool
    confirmMessage*: string
    status*: string

proc keyLegend(s: BrowseState): string =
  let nav = "j/k move · Tab pane · Enter/Esc open/back · / filter · : cmd · ? help · q quit"
  if s.activePane == vaultPane:
    "VAULT: c new · e edit · d delete · s default · r rotate · " & nav
  else:
    "ITEM: c new secret · C new item · e edit · d delete · r reveal · y ref · p copy · " & nav

proc renderBrowse*(tb: var TerminalBuffer, s: BrowseState) =
  let w = terminalWidth()
  let h = terminalHeight()
  tb.clear()

  if w < 24 or h < 8:
    tb.setForegroundColor(ErrorFg)
    tb.write(0, 0, "terminal too small (" & $w & "x" & $h & ")")
    tb.setForegroundColor(fgNone)
    return

  tb.setForegroundColor(TitleFg, bright = true)
  tb.write(1, 0, " grim-ui ")
  tb.setForegroundColor(fgNone)

  let query = if s.filterMode: s.filterQuery else: ""
  var vaultIdx: seq[int] = @[]
  for i, v in s.vaults:
    if fuzzyMatch(v.name, query) or fuzzyMatch(v.id, query):
      vaultIdx.add i
  var itemIdx: seq[int] = @[]
  for i, it in s.items:
    if fuzzyMatch(it.title, query) or fuzzyMatch(it.category, query):
      itemIdx.add i

  var vaultLines: seq[string] = @[]
  for i in vaultIdx:
    let v = s.vaults[i]
    let mark = if v.id == s.defaultVault: DefaultVaultMark & " " else: ""
    vaultLines.add mark & (if v.name.len > 0: v.name else: v.id)
  var itemLines: seq[string] = @[]
  for i in itemIdx:
    let it = s.items[i]
    itemLines.add it.title & "  " & it.category

  let selVault = vaultIdx.find(s.selectedVault)
  let selItem = itemIdx.find(s.selectedItem)

  let pr = paneRects(w, h)
  drawPane(tb, pr.vaults, "VAULTS (" & $vaultIdx.len & ")",
           vaultLines, if s.activePane == vaultPane: selVault else: -1)
  drawPane(tb, pr.items, "ITEMS (" & $itemIdx.len & ")",
           itemLines, if s.activePane == itemPane: selItem else: -1)

  if s.detail.id.len > 0 or s.detail.title.len > 0:
    drawDetail(tb, pr.detail, s.detail, s.reveal)
  else:
    tb.drawRect(pr.detail.x, pr.detail.y, pr.detail.x2, pr.detail.y2)
    tb.write(pr.detail.x + 1, pr.detail.y + 1, "Select an item")

  if s.filterMode:
    tb.setForegroundColor(HeaderFg, bright = true)
    tb.write(12, 0, "/ " & s.filterQuery & "_")
    tb.setForegroundColor(fgNone)

  let refHint = " next y: " & (if s.refScheme == grimRef: "op://" else: "grim://")
  drawFooter(tb, h - 2, w, keyLegend(s), s.status & refHint)
