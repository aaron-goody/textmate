# AGENTS.md

Notes for agents working on this TextMate fork. Upstream (`textmate/textmate`) has been dormant since 2021; this fork is being modernized.

## Build
- Deps: `Brewfile` (`brew bundle`; keep it in sync with what the build needs); `git submodule update --init --recursive`. `bin/setup_machine` sets up a whole machine (idempotent: Xcode checks, Brewfile, asdf Ruby, submodules, gh; `--release` adds the keychain secrets).
- `local.rave` (gitignored) points at Homebrew's headers: `add FLAGS "-I/opt/homebrew/include"`; `./configure` writes it (using `brew --prefix`) if missing. No `-L`: nothing may link with Homebrew's libraries (the app must run without Homebrew; `bin/release` checks). Only headers (boost, sparsehash) and tools (capnp, ragel, multimarkdown, ninja) come from there.
- Cap'n Proto's runtime (kj + capnp, lite mode: `-DCAPNP_LITE=1` for all targets) is compiled from source in `vendor/capnp` (target `capnp`, required by `plist` and `encoding`); `.capnp` schemas are still compiled by Homebrew's `capnp`, whose version must match the vendored copy (1.5.0; see `vendor/capnp/README.md`), else the generated code fails to compile.
- `prelude none` in a target drops the precompiled prelude (`Shared/PCH/prelude.*`, force-included everywhere), for third-party code: it defines macros such as `FAR`.
- Version: `bin/app_version` (captured by `Applications/TextMate/default.rave`) gives `$TEXTMATE_VERSION` if set, else the latest `vX.Y.Z` tag on HEAD plus commits since as a 4th component (`2.1.0.12`); used for both `CFBundleShortVersionString` and `CFBundleVersion`. Captured when rave runs, so it goes stale until a `.rave` file changes.
- Signing identity: `CS_IDENTITY` is `$TM_CS_IDENTITY` or ad-hoc (`-`); `set CS_IDENTITY` in `local.rave` overrides it.
- `./configure` once (runs `bin/rave`, Ruby; pinned to 4.0.10 via .tool-versions), then `ninja TextMate` (build) or `ninja TextMate/run` (build + relaunch)
- Output goes to `~/build/textmate/{release,debug}/`, not the repo. Clean with `ninja -t clean`.
- Build targets are declared in `*/default.rave`, not Xcode projects; editing those reruns rave on the next ninja call
- Never run two `ninja` processes at once in this checkout (e.g. parallel agents): they share `.ninja_log`/`.ninja_deps` and the build dir. Use a separate worktree + `-b` builddir instead.
- The first `ninja TextMate` also builds the embedded Ruby (about 1–2 minutes, needs network access for the source tarballs) and fetches Sparkle; see "Embedded Ruby" and "Software update".

## Embedded Ruby
- TextMate.app contains its own Ruby in `Contents/SharedSupport/Ruby` (`bin/ruby`, `lib/ruby/…`, about 38 MB) for bundle commands; `TM_BUNDLED_RUBY` (`Applications/TextMate/resources/Default.tmProperties`) points at it.
- `bin/build_ruby «dest» «workdir»` builds it: Ruby, OpenSSL and libyaml from release tarballs pinned by SHA-256, in an empty environment (no Homebrew, no asdf). OpenSSL and libyaml are linked statically into their extensions; zlib and libffi are the system's. Root certificates come from macOS (`/etc/ssl/cert.pem`). No YJIT/ZJIT. The tree is relocatable (`--enable-load-relative`) and pruned (no headers, docs, `rbs`/`debug`/`typeprof`; only `ruby` and `gem` in `bin`).
- To update a version: change `*_VERSION` and `*_SHA256` at the top of `bin/build_ruby` (checksums from the project's release announcement), run `ninja TextMate` and `ninja TextMate/check_ruby`. A new Ruby minor version changes paths such as `lib/ruby/4.0.0`, nothing in the repo hardcodes them.
- Build integration is the `embed bin/build_ruby "SharedSupport/Ruby" "bin/ruby"` line in `Applications/TextMate/default.rave` (documented at `Target.embedded` in `bin/rave`): the script's output goes to `«builddir»/_Embed/build_ruby` (shared by debug and release; downloads and `build.log` in `build_ruby.work` next to it), then `bin/embed_tree` copies it into the app and signs each Mach-O file before the app is signed. Ninja reruns the script only when `bin/build_ruby` changes, and the script itself does nothing if its content (not just its mtime) is what the tree was built from. Force a rebuild by deleting `«builddir»/_Embed`.
- Signing: everything gets the hardened runtime. With the ad-hoc identity (`CS_IDENTITY "-"`) `ruby` also gets the `disable-library-validation` entitlement, because ad-hoc signatures have no Team ID and library validation would reject Ruby's own extensions; with a real identity it gets no entitlements. Gems with native extensions that a user compiles are therefore not loadable in a properly signed build — by design, see "No native code" below.
- Gems: RubyGems is patched via `rubygems/defaults/operating_system.rb` (written by `bin/build_ruby`) to use `~/Library/Application Support/TextMate/Ruby/«abi»` instead of `~/.gem`, and to install there by default, so nothing writes into the signed app bundle.
- `ninja TextMate/check_ruby` (`bin/check_ruby path/to/TextMate.app`, also part of `ninja test`) verifies all of the above on the built app: linkage (system libraries only), signatures, running from a copy in another location through `tmruby` with a hostile Ruby environment.

## Software update (Sparkle)
- Sparkle 2 updates the app from GitHub releases. `bin/build_sparkle` (an `embed` like `build_ruby`) takes the official release archive pinned by SHA-256, thins it to arm64, drops XPC services (non-sandboxed app), headers and signatures; `embed_tree` puts it in `Contents/Frameworks` and signs it. Sparkle's CLI tools (`sign_update`, `generate_keys`) stay in `«builddir»/_Embed/build_sparkle.work/bin`. Update: change version + SHA-256 in `bin/build_sparkle` (digest from `gh release view -R sparkle-project/Sparkle --json assets «version»`).
- `bin/embed_tree` signs loose Mach-O files first, then bundles (`.framework`, `.app`, `.xpc`, …) innermost first, so nested bundles are sealed.
- Sparkle is not linked: `Frameworks/SoftwareUpdate/src/SoftwareUpdate.mm` loads it with `NSBundle` and talks to `SPUStandardUpdaterController` through protocols declaring the few methods used; never reference Sparkle classes directly (link error). It stays disabled when Info.plist has no `SUFeedURL`/`SUPublicEDKey` (rave variables `SPARKLE_FEED_URL`/`SPARKLE_PUBLIC_KEY` in `Applications/TextMate/default.rave`) or Sparkle cannot load (e.g. macOS 11; Sparkle needs 12).
- `OakDownloadManager` in the same framework is unrelated: bundle downloads (BundlesManager), still against api.textmate.org with the DSA keys in `TMSigningKeys`.

## Releases
- `bin/release --bump patch|minor|major` (or `--version X.Y.Z`; `--no-publish`, `--skip-notarize` for testing; `--check` to verify a machine): builds in `~/build/textmate-release` with `TEXTMATE_VERSION`/`TM_CS_IDENTITY` set, runs `ninja test`, checks arch/linkage/signature, notarizes (`notarytool`, keychain profile `textmate-notary`) and staples, zips, signs with Sparkle's key (keychain), writes `appcast.xml` + notes, publishes a GitHub release `vX.Y.Z` (draft first). Human setup and runner docs: `RELEASING.md`.
- CI: `.github/workflows/ci.yml` (push to master → build + `ninja test`) and `release.yml` (manual; runner label `release`), both on self-hosted macOS ARM64 runners with their own builddirs (`~/build/textmate-{ci,release}-«runner»`, via `bin/rave -b … -o …/build.ninja` and `ninja -f`). Never add `pull_request` triggers: public repo + self-hosted runners with signing keys.
- rave's own `notarize` command (altool, used by `local-orig.rave`) is obsolete; `bin/release` notarizes instead.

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
- `tmruby` hides `RUBYOPT`, `GEM_HOME`, `GEM_PATH`, `BUNDLE_GEMFILE` etc. from the embedded Ruby (saved as `TMRUBY_ORIG_*`); `private/tmruby/tmruby_env.rb`, loaded via tmruby's own `RUBYOPT`, puts them back into `ENV` at startup, so the user's Ruby launched from a `tmruby` script still gets them. `RUBYLIB` is kept: bundles find their libraries through it (`bash_init.sh` adds Bundle Support's `lib`).
- Available to `tmruby` scripts: the standard library and the default/bundled gems (json, yaml, openssl, net/http, rexml, csv, ostruct, base64, logger, minitest, …). Not available: gems from the user's Ruby.
- No native code in shipped bundles (no Ruby C extensions, no helper binaries we don't build ourselves) — signing + arm64-only.
  - Helpers we build: `find_app` (Bundle Support), `cmark-gfm` (Bundle Support; vendored release in `Applications/cmark-gfm/vendor`, hand-written CMake headers in `include/`, see its README) and `par` (Mail's Reformat Quoted Text; vendored source in `Applications/par/src`) are rave targets placed into the bundles with `files @target …` in `Applications/TextMate/default.rave`. They are not in the source tree, so tests find them through `TM_BUILD_DIR` (set by `ninja`), `$TM_PAR`/`$TM_CMARK`, or `~/build/textmate/*/Applications/«target»/«target»` (`ninja par cmark-gfm`), else skip.
- No Perl in shipped bundles (macOS's system Perl is deprecated; `test_no_perl.rb` checks): one-liners use sed (`LC_ALL=C` so non-UTF-8 text doesn't fail), bash or `"$TM_SUPPORT_PATH/bin/tmruby" -e`.
- Markdown: Bundle Support's `bin/markdown_to_html` runs cmark-gfm (CommonMark + GitHub's tables, strikethrough, autolinks, task lists, footnotes; raw HTML passes through; `--smart` for curly quotes). Used by Markdown Preview (`lib/tm/markdown.rb`, which still honors `TM_MARKDOWN` and the pre/post filters), Help commands (`lib/markdown_to_help.rb`) and the Markdown bundle. Call it by full path: `shared/bin` comes last on `PATH`.
- Tests: `ninja TextMate/ruby_test` (also part of `ninja test`) runs minitest files in `Applications/TextMate/tests/bundle_support/test_*.rb` (`helper.rb` sets `TM_SUPPORT_PATH` etc.). Run directly: `ruby -w bin/run_ruby_tests Applications/TextMate/tests/bundle_support/test_*.rb`. `test_load.rb` requires every lib under `ruby -w` and fails on any warning.
  - `tests/bundles/` covers every shipped bundle: `test_ruby_sources.rb` checks all Ruby (Support scripts + inline command scripts) compiles warning-free, uses no removed APIs, and no `ruby18`/`ruby20`; all shipped bundles pass; a newly vendored bundle can be listed in `PENDING` (`tests/bundles/helper.rb`) to skip it until ported. Per-bundle behavior tests go in `tests/bundles/test_«bundle».rb`.
- Ruby 4 pitfalls seen so far: `ERB.new(str, 0, '-')` → `ERB.new(str, trim_mode: '-')`; `require 'cgi'` is gone (use `cgi/escape`); `Kernel#open("|cmd")` is gone (use `IO.popen([cmd, *args])`); string literals are "chilled" (mutating them or setting ivars on them warns — use `+''`); backtraces quote with `'…'` not `` `…' ``; byte-wise `each_byte` + `\xNN` regex string handling must become character-based.

## Known issues
- Ninja re-signs the standalone tools (mate, tm_query, …) and therefore the app on every run, even when nothing changed, so `ninja test` always reruns `check_ruby`.
- Builds are arm64-only (intentionally; no Intel support planned). Universal builds and notarization were configured in `local-orig.rave` (upstream author's Nix-based release setup, superseded by `bin/release`).
- Bundles not shipped in the app are still downloaded from upstream's index (api.textmate.org) into `~/Library/Application Support/TextMate/Managed/Bundles`; many use `ruby18` and some ship Intel-only helpers. The owner ports their own bundles separately.

## Code style
- C++/ObjC++: tabs, tab width 3; `*.h` are ObjC++
- One logical change per commit; summary line under 70 chars, then the reasoning
- xib changes: check the diff for unrelated Xcode churn before committing
- Views are built against the current SDK, so since macOS 14 they don’t clip to their bounds and `drawRect:` can get a dirty rect larger than the view: never fill `aRect` as is, intersect it with `self.bounds` first (a 1pt divider once covered the whole gutter this way).
