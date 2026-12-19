## Small immediate-mode widgets built on illwill primitives.

import std/strutils
import illwill
import layout, model, theme, util

proc clipped*(s: string, width: int): string =
  if width <= 0:
    return ""
  if s.len <= width:
    s & " ".repeat(width - s.len)
  else:
    s[0 ..< width]

proc drawPaneFrame*(tb: var TerminalBuffer, r: Rect, active: bool) =
  if r.w < 3 or r.h < 3:
    return
  if active:
    tb.setForegroundColor(ActivePaneFg, bright = true)
    tb.drawRect(r.x, r.y, r.x2, r.y2, doubleStyle = true)
  else:
    tb.drawRect(r.x, r.y, r.x2, r.y2)
  tb.setForegroundColor(fgNone)

proc drawPane*(tb: var TerminalBuffer, r: Rect, title: string,
               lines: seq[string], selected: int, active = false) =
  if r.w < 3 or r.h < 3:
    return
  drawPaneFrame(tb, r, active)
  tb.setForegroundColor(HeaderFg, bright = true)
  tb.write(r.x + 1, r.y, " " & title & " ")
  tb.setForegroundColor(fgNone)
  let ir = innerRect(r)
  var row = 0
  for line in lines:
    if row >= ir.h:
      break
    if row == selected:
      tb.setForegroundColor(SelectedFg)
      tb.setBackgroundColor(SelectedBg)
    tb.write(ir.x, ir.y + row, clipped(line, ir.w))
    tb.setForegroundColor(fgNone)
    tb.setBackgroundColor(bgNone)
    inc row

proc drawDetail*(tb: var TerminalBuffer, r: Rect, item: Item,
                 reveal: bool, active = false) =
  if r.w < 3 or r.h < 3:
    return
  drawPaneFrame(tb, r, active)
  tb.setForegroundColor(HeaderFg, bright = true)
  tb.write(r.x + 1, r.y, " DETAIL ")
  tb.setForegroundColor(fgNone)
  let ir = innerRect(r)
  var rows: seq[tuple[text: string, secret: bool]] = @[]
  rows.add ("Title: " & item.title, false)
  rows.add ("Vault: " & item.vaultName, false)
  let vaultId =
    if item.vaultId.len > 0: item.vaultId else: item.vaultName
  let vpath = vaultDirPath(vaultId)
  if vpath.len > 0:
    rows.add ("Path: " & vpath, false)
  rows.add ("Category: " & item.category, false)
  let vaultRef =
    if item.vaultName.len > 0: item.vaultName else: item.vaultId
  if vaultRef.len > 0 and item.title.len > 0:
    rows.add ("ref: " & makeGrimRef(vaultRef, item.title), false)
  for f in item.fields:
    if f.concealed and not reveal:
      rows.add (f.label & ": •••••• [r]", true)
    else:
      rows.add (f.label & ": " & f.value, false)
    if f.reference.len > 0:
      rows.add ("ref: " & f.reference, false)
  if item.updatedAt.len > 0:
    rows.add ("updated: " & item.updatedAt, false)

  var row = 0
  for entry in rows:
    if row >= ir.h:
      break
    if entry.secret:
      tb.setForegroundColor(SecretFg)
    tb.write(ir.x, ir.y + row, clipped(entry.text, ir.w))
    if entry.secret:
      tb.setForegroundColor(fgNone)
    inc row

proc drawFooter*(tb: var TerminalBuffer, y, width: int,
                 keyLegend, status: string) =
  if width <= 0 or y < 0:
    return
  tb.setForegroundColor(StatusFg)
  tb.write(0, y, clipped(keyLegend, width))
  tb.setForegroundColor(fgNone)
  tb.write(0, y + 1, clipped(status, width))
