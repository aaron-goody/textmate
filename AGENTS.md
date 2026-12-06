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

## Bundles shipped in the app
- Bundles we maintain live in `Applications/TextMate/support/Bundles/` and are copied to `TextMate.app/Contents/SharedSupport/Bundles`: Bundle Support (provides `$TM_SUPPORT_PATH`) and upstream's mandatory + default bundles (Source, Text, C, Git, Ruby, …), vendored from `github.com/textmate/*.tmbundle` (base revisions in the "Vendor Bundle Support" / "Vendor TextMate’s default bundles" commits) and being ported off Ruby 1.8 and Intel-only binaries.
- `BundlesManager` treats bundles found in the app as built in (installed, never downloaded/updated/uninstalled). There is no DefaultBundles.tbz anymore.
- Ninja can't express `|` in paths: bundle item file names use `¦` instead (items are identified by UUID, not file name).
- Load order (`Frameworks/bundles/src/locations.cc`): user dir → Pristine Copy → app `SharedSupport` → `Managed` → `/Library`. First non-delta copy of a UUID wins, so the app's copies eclipse downloaded ones.
- Ruby in bundles: infrastructure scripts use `#!/usr/bin/env tmruby` (Bundle Support `bin/tmruby`, runs `$TM_BUNDLED_RUBY`, the Ruby embedded in the app). Commands that run the user's code use `${TM_RUBY:-ruby}`. `ruby18`/`ruby20` are compatibility shims forwarding to `tmruby` (ruby18 strips `-K`/`-U`).
- No native code in shipped bundles (no Ruby C extensions, no helper binaries we don't build ourselves) — signing + arm64-only.
- Tests: `ninja TextMate/ruby_test` (also part of `ninja test`) runs minitest files in `Applications/TextMate/tests/bundle_support/test_*.rb` (`helper.rb` sets `TM_SUPPORT_PATH` etc.). Run directly: `ruby -w bin/run_ruby_tests Applications/TextMate/tests/bundle_support/test_*.rb`. `test_load.rb` requires every lib under `ruby -w` and fails on any warning.
  - `tests/bundles/` covers every shipped bundle: `test_ruby_sources.rb` checks all Ruby (Support scripts + inline command scripts) compiles warning-free, uses no removed APIs, and no `ruby18`/`ruby20`; bundles not yet ported are skipped via `PENDING` in `tests/bundles/helper.rb`. Per-bundle behavior tests go in `tests/bundles/test_«bundle».rb`.
- Ruby 4 pitfalls seen so far: `ERB.new(str, 0, '-')` → `ERB.new(str, trim_mode: '-')`; `require 'cgi'` is gone (use `cgi/escape`); `Kernel#open("|cmd")` is gone (use `IO.popen([cmd, *args])`); string literals are "chilled" (mutating them or setting ivars on them warns — use `+''`); backtraces quote with `'…'` not `` `…' ``; byte-wise `each_byte` + `\xNN` regex string handling must become character-based.

## Known issues
- The built app links Homebrew's capnp dylibs from /opt/homebrew, so it is not self-contained.
- Builds are arm64-only (intentionally; no Intel support planned). Universal builds and notarization were configured in `local-orig.rave` (upstream author's Nix-based release setup).
- Bundles not shipped in the app are still downloaded from upstream's index (api.textmate.org) into `~/Library/Application Support/TextMate/Managed/Bundles`; many use `ruby18` and some ship Intel-only helpers. The owner ports their own bundles separately.

## Code style
- C++/ObjC++: tabs, tab width 3; `*.h` are ObjC++
- One logical change per commit; summary line under 70 chars, then the reasoning
- xib changes: check the diff for unrelated Xcode churn before committing
