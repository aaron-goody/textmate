# TextMate (Aaron's version)

A fork of [textmate/textmate](https://github.com/textmate/textmate)

TextMate seems to be abandoned and MacroMates currently 404s, so I decided to fork TextMate and modernize it a bit.

My most important goals:

- Removing Intel-specific code to get ahead of Rosetta being removed from macOS
- Moving the built-in bundles from Ruby 1.8 to a Ruby 4 embedded in TextMate (and keeping it up to date)
- Generally modernizing things that need modernization.
- Deciding how to handle things like the repository of bundles and other parts of TextMate that point to the original TextMate's version of these repositories (like auto-updates)

Secondarily to that, I'm hoping to add pet features that I've long wish TextMate had!

Making these changes using Claude Code with close supervision and direction. If software maintained with the help of AI isn't for you, maybe pass on this one! I've been a long time TextMate user and I hate the idea of seeing it die on the vine.

## Download

**[Download the latest release](https://github.com/aaron-goody/textmate/releases/latest)** (`TextMate-X.Y.Z.zip` under Assets; for Apple silicon Macs).

Builds of this fork are on [its GitHub releases](https://github.com/aaron-goody/textmate/releases). They are signed with a Developer ID, notarized, and update themselves (via [Sparkle][]). How releases are made is described in [RELEASING.md](RELEASING.md).

The official TextMate is on [its GitHub releases](https://github.com/textmate/textmate/releases).

## Feedback

For this fork, feel free to open up a GitHub issue or PR. 

## Screenshot

![textmate](https://raw.github.com/textmate/textmate/gh-pages/images/screenshot.png)

# Building

TextMate builds on Apple Silicon only (arm64; there are no Intel builds).

## Setup

To build TextMate, you need:

 * [Xcode][] with Icon Composer (Xcode 26 or later) — `actool` and `ictool` build the app and document icons
 * [Ruby][] 4.0.10 — runs `bin/rave`, the build file generator (pinned in `.tool-versions`)
 * [boost][]            — portable C++ source libraries
 * [Cap’n Proto][capnp] — serialization schema compiler (the library itself is in `vendor/capnp`)
 * [multimarkdown][]    — marked-up plain text compiler
 * [ninja][]            — build system similar to `make`
 * [ragel][]            — state machine compiler
 * [sparsehash][]       — a cache friendly `hash_map`

Clone the repository including its submodules, install the libraries and tools with [Homebrew][] (they are listed in `Brewfile`), and build:

```sh
git clone --recursive https://github.com/aaron-goody/textmate.git
cd textmate
brew bundle
./configure && ninja TextMate/run
```

Or let `bin/setup_machine` do the setup: it checks Xcode, installs the `Brewfile`, Ruby (with asdf) and the submodules, and says what else is missing.

The `./configure` script checks that all dependencies can be found, writes `local.rave` with the path to Homebrew’s headers (only headers and build tools come from Homebrew, the app does not link with its libraries), and then calls `bin/rave` to bootstrap a `build.ninja` file with default config set to `release` and default target set to `TextMate`.

The first build also builds the Ruby that is embedded in TextMate for bundle commands, with OpenSSL and libyaml (see `bin/build_ruby`), and fetches [Sparkle][] (see `bin/build_sparkle`). It downloads their source, so it needs network access and takes a minute or two longer.

Local builds are signed ad hoc, versioned after the latest tag (e.g. `2.1.0.12` is 12 commits after `v2.1.0`, see `bin/app_version`), and do not update themselves.

## Building from within TextMate

You should install the [Ninja][NinjaBundle] bundle which can be installed via _Preferences_ → _Bundles_.

After this you can press ⌘B to build from within TextMate. In case you haven't already you also need to set up the `PATH` variable either in _Preferences_ → _Variables_ or `~/.tm_properties` so it can find `ninja` and related tools; an example could be `$PATH:/opt/homebrew/bin`.

The default target (set in `.tm_properties`) is `TextMate/run`. This will relaunch TextMate but when called from within TextMate, a dialog will appear before the current instance is killed. As there is full session restore, it is safe to relaunch even with unsaved changes.

If the current file is a test file then the target to build is changed to build the library to which the test belongs (this is done by setting `TM_NINJA_TARGET` in the `.tm_properties` file found in the root of the source tree).

Similarly, if the current file belongs to an application target (other than `TextMate.app`) then `TM_NINJA_TARGET` is set to build and run this application.

## Build Targets

For the `TextMate.app` application there are two symbolic build targets:

```sh
ninja TextMate      # Build and sign TextMate
ninja TextMate/run  # Build, sign, and (re)launch TextMate
```

To run the tests and checks:

```sh
ninja test                # Build and run every test suite
ninja buffer/test         # Run one framework’s tests, here buffer’s
ninja TextMate/check_arch # Check that every executable is arm64 (no Intel code)
ninja TextMate/check_ruby # Check that the embedded Ruby is self-contained and signed
```

The build output goes to `~/build/textmate`, not the repository. To clean everything run:

```sh
ninja -t clean
```

Or simply delete `~/build/textmate`.

# Legal

The source for TextMate is released under the GNU General Public License as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version.

TextMate is a trademark of Allan Odgaard.

[boost]:         https://www.boost.org/
[ninja]:         https://ninja-build.org/
[multimarkdown]: https://fletcher.github.io/MultiMarkdown-6/
[ragel]:         https://www.colm.net/open-source/ragel/
[capnp]:         https://capnproto.org/
[Sparkle]:       https://sparkle-project.org/
[Homebrew]:      https://brew.sh/
[Xcode]:         https://developer.apple.com/xcode/
[Ruby]:          https://www.ruby-lang.org/
[NinjaBundle]:   https://github.com/textmate/ninja.tmbundle
[sparsehash]:    https://github.com/sparsehash/sparsehash
