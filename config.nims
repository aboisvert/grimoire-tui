# begin Nimble config (version 2)
when withDir(thisDir(), system.fileExists("nimble.paths")):
  include "nimble.paths"
# end Nimble config

# Dependencies are installed by atlas into ./deps and injected via nim.cfg;
# this adds our own src directory to the import path.
import std/os
switch("path", joinPath(thisDir(), "src"))
