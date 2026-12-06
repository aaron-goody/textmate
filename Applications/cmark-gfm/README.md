# cmark-gfm 0.29.0.gfm.14 (vendored)

GitHub’s fork of the CommonMark reference implementation (cmark), adding the
GitHub Flavored Markdown extensions: tables, strikethrough, autolinks, task
lists, tagfilter and footnotes. It replaces John Gruber’s Markdown.pl and
SmartyPants.pl (Perl) in the bundles shipped with TextMate: Markdown Preview,
the Help commands and the Markdown bundle run it through Bundle Support’s
`shared/bin/markdown_to_html`.

`Applications/cmark-gfm/default.rave` builds the `cmark-gfm` executable and
`Applications/TextMate/default.rave` installs it as
`SharedSupport/Bundles/Bundle Support.tmbundle/Support/shared/bin/cmark-gfm`.

- Origin: https://github.com/github/cmark-gfm/archive/refs/tags/0.29.0.gfm.14.tar.gz
  (released 2026-11-18, the latest release as of 2026-12)
- SHA-256 of the tarball: `1c1acf50c5e9939e170b6e017ec06fcf94abeb383670b819d091a285b7ba11fe`
- Contents of `vendor/`: the tarball’s files, unmodified, except that the
  dotfiles (`.github/`, `.gitignore`, `.travis.yml`, `.editorconfig`) were
  left out and file modes were normalized. The CMake and Make files are
  unused; rave compiles `vendor/src/*.c` and `vendor/extensions/*.c` directly.
- `include/` holds the three headers CMake generates upstream, written by hand:
  `config.h` (from `src/config.h.in`, everything clang on macOS has turned on),
  `cmark-gfm_version.h` (from `src/cmark-gfm_version.h.in`; update it with the
  version numbers in `vendor/CMakeLists.txt`) and `cmark-gfm_export.h` (empty
  export macros, as for CMake’s static library).
- License: BSD-2-Clause (John MacFarlane) for cmark itself, MIT for the parts
  derived from houdini, GitHub’s buffer code and utf8proc; see `vendor/COPYING`,
  which also covers the spec (CC-BY-SA, `test/` only) and the test scripts.
  The shipped binary contains only BSD/MIT code.

Why cmark-gfm rather than commonmark/cmark: both are maintained (cmark 0.31.2,
2026-02; cmark-gfm 0.29.0.gfm.14, 2026-11, security fixes) and BSD-licensed.
cmark-gfm follows CommonMark spec 0.29 rather than 0.31, but has the tables,
strikethrough, autolinks and task lists that people expect from “Markdown” today
(and that Markdown.pl never had).

To update: download the new tarball, replace `vendor/` (leaving out the dotfiles),
update `include/cmark-gfm_version.h`, diff `src/config.h.in` against
`include/config.h`, and check whether new `.c` files appeared outside
`src/` and `extensions/`.

To run the upstream test suites against a built cmark-gfm (Python 3; one
footnote example in `extensions.txt` fails with the 0.29.0.gfm.14 tarball as
released, also when built with CMake-like flags):

    C=~/build/textmate/release/Applications/cmark-gfm/cmark-gfm
    cd Applications/cmark-gfm/vendor
    python3 test/spec_tests.py --no-normalize --spec test/spec.txt --program "$C"
    python3 test/spec_tests.py --no-normalize --spec test/smart_punct.txt --program "$C --smart"
    python3 test/spec_tests.py --no-normalize --spec test/regression.txt --program "$C"
    python3 test/spec_tests.py --no-normalize --spec test/extensions.txt --program "$C" \
      --extensions "table strikethrough autolink tagfilter footnotes tasklist"
    python3 test/pathological_tests.py --program "$C"
