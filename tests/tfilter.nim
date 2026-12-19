import std/unittest
import grim_ui/util

test "empty query matches everything":
  check fuzzyMatch("API key", "")
  check fuzzyMatch("", "")

test "substring and subsequence matching":
  check fuzzyMatch("API key", "api")
  check fuzzyMatch("db-password", "dbp")
  check not fuzzyMatch("db-password", "xyz")

test "matching is case-insensitive":
  check fuzzyMatch("Automation", "autom")
