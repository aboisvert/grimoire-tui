import std/unittest
import grim_ui/recipients

const Sample = """
sec:u:255:22:AAAA::::u:::scESC:::+::ed25519:::0:
fpr:::::::::1111111111111111111111111111111111111111:
uid:u::::::::Alex <alex@example.com>:::::::::0:
ssb:u:255:18:BBBB:::::e:::+::cv25519::
fpr:::::::::2222222222222222222222222222222222222222:
sec:-:255:22:CCCC::::-:::scESC:::#::ed25519:::0:
fpr:::::::::3333333333333333333333333333333333333333:
uid:-::::::::Bob <bob@example.com>:::::::::0:
"""

test "colon output parses one recipient per secret key":
  let keys = parseSecretKeys(Sample)
  check keys.len == 2
  check keys[0].uid == "Alex <alex@example.com>"
  check keys[0].fingerprint == "1111111111111111111111111111111111111111"
  check keys[1].uid == "Bob <bob@example.com>"
  check keys[1].fingerprint == "3333333333333333333333333333333333333333"

test "empty output yields no recipients":
  check parseSecretKeys("").len == 0
