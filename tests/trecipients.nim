import std/[unittest, strutils]
import grim_ui/recipients

const Sample = """
sec:u:255:22:AAAA:1700000000:::u:::scESC:::+::ed25519:::0:
fpr:::::::::1111111111111111111111111111111111111111:
uid:u::::::::Alex <alex@example.com>:::::::::0:
ssb:u:255:18:BBBB:::::e:::+::cv25519::
fpr:::::::::2222222222222222222222222222222222222222:
sec:-:255:22:CCCC:1700000000:1800000000:-:::scESC:::#::ed25519:::0:
fpr:::::::::3333333333333333333333333333333333333333:
uid:-::::::::Bob <bob@example.com>:::::::::0:
sec:e:255:22:DDDD:1600000000:1700000000::-:::scESC:::+::ed25519:::0:
fpr:::::::::4444444444444444444444444444444444444444:
uid:e::::::::Carol <carol@example.com>:::::::::0:
"""

test "colon output parses one recipient per secret key":
  let keys = parseSecretKeys(Sample)
  check keys.len == 3
  check keys[0].uid == "Alex <alex@example.com>"
  check keys[0].fingerprint == "1111111111111111111111111111111111111111"
  check keys[0].expiresAt == 0
  check keys[1].uid == "Bob <bob@example.com>"
  check keys[1].fingerprint == "3333333333333333333333333333333333333333"
  check keys[1].expiresAt == 1800000000'i64
  check keys[2].validity == "e"
  check keys[2].expiresAt == 1700000000'i64

test "expiry labels reflect date and gpg validity":
  let bob = parseSecretKeys(Sample)[1]
  check expiryLabel(bob, 1750000000.0) == "expires " & formatKeyDate(1800000000)
  check expiryLabel(bob, 1900000000.0) == "EXPIRED " & formatKeyDate(1800000000)
  let carol = parseSecretKeys(Sample)[2]
  check recipientExpired(carol)
  check expiryLabel(carol, 2000000000.0).startsWith("EXPIRED")

test "empty output yields no recipients":
  check parseSecretKeys("").len == 0