# Build dependencies from Homebrew: `brew bundle` (bin/setup_machine runs it).
# Only headers (boost, sparsehash) and build tools come from here; TextMate
# does not link with any Homebrew library.

brew "boost"
brew "capnp"             # schema compiler; must match vendor/capnp (see its README)
brew "google-sparsehash"
brew "multimarkdown"
brew "ninja"
brew "ragel"

brew "gh"                # bin/release publishes releases, bin/setup_runner registers runners

# Ruby (runs bin/rave), version pinned in .tool-versions
brew "asdf"
brew "libyaml"           # needed to build Ruby’s psych extension
brew "openssl@3"
