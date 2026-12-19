## Read-only GPG key discovery for the vault-create recipient picker.
## This does not implement any vault logic; grim still creates the vault.

import std/[os, osproc, strutils, streams]

type Recipient* = object
  uid*: string
  fingerprint*: string

proc parseSecretKeys*(colonOutput: string): seq[Recipient] =
  ## Parse `gpg --with-colons --list-secret-keys` output.
  result = @[]
  var uid = ""
  var fpr = ""
  for line in colonOutput.splitLines():
    let parts = line.split(':')
    if parts.len == 0:
      continue
    case parts[0]
    of "sec":
      if fpr.len > 0:
        result.add Recipient(uid: if uid.len > 0: uid else: "(no uid)",
                             fingerprint: fpr)
      uid = ""
      fpr = ""
    of "fpr":
      if fpr.len == 0 and parts.len > 9:
        fpr = parts[9]
    of "uid":
      if uid.len == 0 and parts.len > 9:
        uid = parts[9]
  if fpr.len > 0:
    result.add Recipient(uid: if uid.len > 0: uid else: "(no uid)",
                         fingerprint: fpr)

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
