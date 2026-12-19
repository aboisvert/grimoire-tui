## Read-only GPG key discovery for the vault-create recipient picker.
## This does not implement any vault logic; grim still creates the vault.

import std/[os, osproc, strutils, streams, times, parseutils]

type Recipient* = object
  uid*: string
  fingerprint*: string
  ## GPG validity flag from the `sec:` record (e.g. `-`, `e`, `u`).
  validity*: string
  ## Unix timestamp; `0` when the key has no expiration date.
  expiresAt*: int64

proc formatKeyDate*(ts: int64): string =
  if ts <= 0:
    return ""
  format(fromUnix(ts), "yyyy-MM-dd")

proc parseSecExpires(parts: seq[string]): int64 =
  if parts.len > 6 and parts[6].len > 0:
    var n: int64 = 0
    if parseBiggestInt(parts[6], n) == parts[6].len:
      return n
  0

proc expiryLabel*(r: Recipient, now: float = epochTime()): string =
  let timedOut = r.expiresAt > 0 and float(r.expiresAt) <= now
  if r.validity == "e" or timedOut:
    if r.expiresAt > 0:
      return "EXPIRED " & formatKeyDate(r.expiresAt)
    return "EXPIRED"
  if r.expiresAt > 0:
    return "expires " & formatKeyDate(r.expiresAt)
  "no expiry"

proc recipientExpired*(r: Recipient, now: float = epochTime()): bool =
  r.validity == "e" or (r.expiresAt > 0 and float(r.expiresAt) <= now)

proc formatRecipientLine*(r: Recipient, now: float = epochTime()): string =
  r.uid & " · " & expiryLabel(r, now) & " · " & r.fingerprint

proc parseSecretKeys*(colonOutput: string): seq[Recipient] =
  ## Parse `gpg --with-colons --list-secret-keys` output.
  result = @[]
  var uid = ""
  var fpr = ""
  var validity = ""
  var expiresAt: int64 = 0
  for line in colonOutput.splitLines():
    let parts = line.split(':')
    if parts.len == 0:
      continue
    case parts[0]
    of "sec":
      if fpr.len > 0:
        result.add Recipient(uid: if uid.len > 0: uid else: "(no uid)",
                             fingerprint: fpr,
                             validity: validity, expiresAt: expiresAt)
      uid = ""
      fpr = ""
      validity = if parts.len > 1: parts[1] else: ""
      expiresAt = parseSecExpires(parts)
    of "fpr":
      if fpr.len == 0 and parts.len > 9:
        fpr = parts[9]
    of "uid":
      if uid.len == 0 and parts.len > 9:
        uid = parts[9]
  if fpr.len > 0:
    result.add Recipient(uid: if uid.len > 0: uid else: "(no uid)",
                         fingerprint: fpr,
                         validity: validity, expiresAt: expiresAt)

proc listSecretRecipients*(): seq[Recipient] =
  let gpg = findExe("gpg")
  if gpg.len == 0:
    return @[]
  try:
    let p = startProcess(gpg,
                         args = @["--batch", "--with-colons",
                                  "--list-secret-keys"],
                         options = {poUsePath, poStdErrToStdOut})
    let output = p.outputStream.readAll()
    discard p.waitForExit()
    result = parseSecretKeys(output)
  except OSError:
    result = @[]