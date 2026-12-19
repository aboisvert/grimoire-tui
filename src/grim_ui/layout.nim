## Rect math and pane geometry for the three-pane frame.

type
  Rect* = object
    x*, y*, w*, h*: int

proc rect*(x, y, w, h: int): Rect =
  Rect(x: x, y: y, w: w, h: h)

proc x2*(r: Rect): int = r.x + r.w - 1
proc y2*(r: Rect): int = r.y + r.h - 1

proc paneRects*(width, height: int): tuple[vaults, items, detail: Rect] =
  ## Frame: title row, pane rows, separator + key legend + status rows.
  let top = 1
  let bottomRows = 3
  let paneH = max(1, height - top - bottomRows)
  let sepY = top + paneH
  let col1 = max(12, width div 5)
  let col2 = max(20, (width - col1) div 2)
  result.vaults = rect(0, top, col1, paneH)
  result.items = rect(col1, top, col2, paneH)
  result.detail = rect(col1 + col2, top, max(1, width - col1 - col2), paneH)

proc innerRect*(r: Rect): Rect =
  rect(r.x + 1, r.y + 1, max(0, r.w - 2), max(0, r.h - 2))
