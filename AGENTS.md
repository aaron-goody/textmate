# AGENTS.md

Notes for agents working on this TextMate fork. Upstream (`textmate/textmate`) has been dormant since 2021; this fork is being modernized.

## Build
- Deps: `brew install boost capnp google-sparsehash multimarkdown ninja ragel`; `git submodule update --init --recursive`
- `local.rave` (gitignored) must point at /opt/homebrew: `add FLAGS "-I/opt/homebrew/include"` / `add LN_FLAGS "-L/opt/homebrew/lib"`
  - `./configure` only checks /usr/local when it writes `local.rave` itself, so create `local.rave` first.
- `./configure` once (runs `bin/rave`, Ruby; pinned via .tool-versions), then `ninja TextMate` (build) or `ninja TextMate/run` (build + relaunch)
- Output goes to `~/build/textmate/{release,debug}/`, not the repo. Clean with `ninja -t clean`.
- Build targets are declared in `*/default.rave`, not Xcode projects; editing those reruns rave on the next ninja call
- Tests (CxxTest, `Frameworks/*/tests/t_*.{cc,mm}`) are declared but `bin/rave` doesn't generate targets for them; there's currently no way to run them

## Known issues
- The built app links Homebrew's capnp dylibs from /opt/homebrew, so it is not self-contained.
- Builds are arm64-only; universal builds and notarization were configured in `local-orig.rave` (upstream author's Nix-based release setup).

## Code style
- C++/ObjC++: tabs, tab width 3; `*.h` are ObjC++
- One logical change per commit; summary line under 70 chars, then the reasoning
- xib changes: check the diff for unrelated Xcode churn before committing
