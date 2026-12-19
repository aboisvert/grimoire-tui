## Modal form, confirmation, palette, and help overlays.

import std/strutils
import illwill
import ../widgets

type
  UiMode* = enum
    browse, form, confirm, palette, help
  ActionKind* = enum
    none, createSecret, editSecret, deleteSecret,
    createItem, editItem, createVault, editVault, deleteVault, rotateSecret,
    serviceAccount, runCommand

proc drawModal*(tb: var TerminalBuffer, title: string,
                lines: seq[string], error = "") =
  let w = terminalWidth()
  let h = terminalHeight()
  let boxW = min(78, max(20, w - 4))
  let boxH = min(h - 2, lines.len + 4)
  let x = max(0, (w - boxW) div 2)
  let y = max(0, (h - boxH) div 2)
  tb.setBackgroundColor(bgBlack)
  tb.drawRect(x, y, x + boxW - 1, y + boxH - 1)
  tb.setForegroundColor(fgYellow, bright = true)
  tb.write(x + 1, y, " " & title & " ")
  tb.setForegroundColor(fgNone)
  var row = 0
  for line in lines:
    if row < boxH - 2:
      tb.write(x + 1, y + 1 + row, clipped(line, boxW - 2))
    inc row
  if error.len > 0 and row < boxH - 1:
    tb.setForegroundColor(fgRed, bright = true)
    tb.write(x + 1, y + 1 + row, clipped("Error: " & error, boxW - 2))
    tb.setForegroundColor(fgNone)
  tb.setBackgroundColor(bgNone)

proc drawForm*(tb: var TerminalBuffer, title: string,
               labels: seq[string], bufs: seq[string],
               field: int, masked: seq[int], error = "") =
  var lines: seq[string] = @[]
  for i, label in labels:
    let shown = if i in masked: repeat("*", bufs[i].len) else: bufs[i]
    lines.add (if i == field: "> " else: "  ") & label & ":  " & shown
  lines.add ""
  lines.add "Tab/Up/Down field · Enter submit · Esc cancel"
  drawModal(tb, title, lines, error)

proc drawConfirm*(tb: var TerminalBuffer, message: string) =
  drawModal(tb, "Confirm", @[message, "", "y / Enter confirm · n / Esc cancel"])

proc drawPalette*(tb: var TerminalBuffer, buffer: string) =
  drawModal(tb, "Command", @["> " & buffer & "_", "",
    "e.g. item create · item edit · vault create · vault rotate",
    "service account · run <cmd> · account · help · q"])

const GlobalHelpLines* = @[
  "j/k, Up/Down  move selection",
  "g/G           top / bottom",
  "Tab/Shift-Tab cycle panes forward / back",
  "Enter/Esc     open / go back",
  "/             live filter",
  ":             command palette",
  "?             this help",
  "q, Ctrl-C     quit and restore terminal"]

const VaultHelpLines* = @[
  "c             create vault (asks for location)",
  "e             edit vault",
  "d             delete vault (confirm)",
  "s             set default vault (grim vault use)",
  "r             rotate vault secret",
  "Enter         open vault's items"]

const ItemHelpLines* = @[
  "c             create secret (masked form)",
  "C             create op-style item (JSON form)",
  "e             edit selected item/secret",
  "d             delete selected (confirm)",
  "r             reveal values (~10s)",
  "y             copy reference (grim:// then op://)",
  "p             copy plaintext (only during reveal)",
  "Enter         open item detail"]

proc drawHelp*(tb: var TerminalBuffer, vaultPane: bool) =
  var lines = GlobalHelpLines
  for line in (if vaultPane: VaultHelpLines else: ItemHelpLines):
    lines.add line
  drawModal(tb, if vaultPane: "Help - VAULTS" else: "Help - ITEMS/DETAIL", lines)
