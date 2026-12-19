## Colors and glyphs for the grim-ui frame.

import illwill

const
  TitleFg* = fgCyan
  ActivePaneFg* = fgCyan
  HeaderFg* = fgYellow
  SelectedFg* = fgBlack
  SelectedBg* = bgWhite
  SecretFg* = fgMagenta
  StatusFg* = fgGreen
  ErrorFg* = fgRed

  DefaultVaultMark* = "*"

proc selectedStyle*(tb: var TerminalBuffer) =
  tb.setForegroundColor(fgBlack, bright = false)
  tb.setBackgroundColor(bgWhite)
