# AGENTS.md

Notes for agents working on this TextMate fork. Upstream (`textmate/textmate`) has been dormant since 2021; this fork is being modernized.

## Build
- Deps: `brew install boost capnp google-sparsehash multimarkdown ninja ragel`; `git submodule update --init --recursive`
- `local.rave` (gitignored) must point at /opt/homebrew: `add FLAGS "-I/opt/homebrew/include"` / `add LN_FLAGS "-L/opt/homebrew/lib"`
  - `./configure` only checks /usr/local when it writes `local.rave` itself, so create `local.rave` first.
- `./configure` once (runs `bin/rave`, Ruby; pinned to 4.0.10 via .tool-versions), then `ninja TextMate` (build) or `ninja TextMate/run` (build + relaunch)
- Output goes to `~/build/textmate/{release,debug}/`, not the repo. Clean with `ninja -t clean`.
- Build targets are declared in `*/default.rave`, not Xcode projects; editing those reruns rave on the next ninja call
- Never run two `ninja` processes at once in this checkout (e.g. parallel agents): they share `.ninja_log`/`.ninja_deps` and the build dir. Use a separate worktree + `-b` builddir instead.

## Tests
- `ninja test` builds and runs every suite; only suites whose binary changed or that last failed are rerun (`.passed` stamp files).
- `ninja «framework»/test` always runs one suite, e.g. `ninja buffer/test`. GUI suites (CxxTest) are `ninja «framework»/cxx_test` (layout, ns, OakAppKit).
- Declared per target in `default.rave`: `tests` = plain `void test_*()` functions in `tests/t_*.{cc,mm}`, turned into a runner by `bin/gen_test` (assert with `OAK_ASSERT*`, skip with `OAK_WARN` + return); `cxx_tests` = CxxTest suites in `tests/gui_*.mm`, generated with `python3 bin/CxxTest/bin/cxxtestgen`.
- Test binaries land in `~/build/textmate/release/_Test/«target»/`; run one directly with `-v` for a pass count. Run from the repo root.
- The release config uses ThinLTO, so test links are slow-ish; that is expected.
- Tests must not depend on the developer's environment: e.g. pin the git branch (`git -c init.defaultBranch=master init`), and ignore `com.apple.*` xattrs (macOS adds `com.apple.provenance` to new files).
- `ninja TextMate/check_arch` (or `bin/check_arch [--strict] path…`) audits Mach-O files: error if no arm64 slice (needs Rosetta), warning (error with `--strict`) if Intel/PPC slices are present. Goal: ship no Intel code — Apple is ending Rosetta.

## Known issues
- The built app links Homebrew's capnp dylibs from /opt/homebrew, so it is not self-contained.
- Builds are arm64-only (intentionally; no Intel support planned). Universal builds and notarization were configured in `local-orig.rave` (upstream author's Nix-based release setup).
- Bundles are not in this repo: the app downloads them from upstream's index (api.textmate.org) into `~/Library/Application Support/TextMate/Managed/Bundles`. Many bundle commands use `#!/usr/bin/env ruby18`, a Bundle Support shim that downloads an x86_64-only Ruby 1.8.7; several bundles also ship Intel-only helpers (CocoaDialog, tidy, pretty_plist, par, Ruby 1.8 C extensions).

## Code style
- C++/ObjC++: tabs, tab width 3; `*.h` are ObjC++
- One logical change per commit; summary line under 70 chars, then the reasoning
- xib changes: check the diff for unrelated Xcode churn before committing
