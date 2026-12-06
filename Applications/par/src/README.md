# Par 1.53.0 (vendored)

Adam M. Costello’s paragraph reformatter, used by the Mail bundle’s
“Reformat Quoted Text” command. `Applications/par/default.rave` builds it and
`Applications/TextMate/default.rave` installs it as
`SharedSupport/Bundles/Mail.tmbundle/Support/bin/par`.

- Origin: http://www.nicemice.net/par/Par-1.53.0.tar.gz (released 2020-03-14,
  the latest release as of 2026-12)
- SHA-256 of the tarball: `c809c620eb82b589553ac54b9898c8da55196d262339d13c046f2be44ac47804`
- Contents: the tarball’s files, unmodified (only file modes normalized).
  `protoMakefile` is unused; rave compiles the `.c` files directly.
- License: see “Rights and Responsibilities” in `par.doc`: permission to do
  whatever you like with the files (modified versions must not be confused
  with the author’s), or alternatively the MIT License.

To run the upstream test suite against a built par (the two `he_IL` tests need
glibc’s `localedef` and fail on macOS):

    sh Applications/par/src/test-par ~/build/textmate/release/Applications/par/par
