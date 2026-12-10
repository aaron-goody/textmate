# Releasing

Releases are GitHub releases of this repository, tagged `vX.Y.Z`. Each one has two assets:

- `TextMate-X.Y.Z.zip`: the app, signed with a Developer ID, notarized and stapled.
- `appcast.xml`: the [Sparkle][] feed. Installed copies read it from
  `https://github.com/aaron-goody/textmate/releases/latest/download/appcast.xml`
  (`SUFeedURL`), which always serves the appcast of the latest release, and verify the
  archive with the EdDSA public key in their Info.plist (`SUPublicEDKey`).

`bin/release` does all of it: it works out the version, builds and tests in its own build
directory, verifies the app (arm64 only, no libraries from outside the app and the system,
signature), notarizes and staples it, signs the archive for Sparkle, writes release notes
(your own notes, if given, above the commit summaries since the previous tag) and the appcast, and publishes the release.
The release is first created as a draft, so `latest` never points to a release without
its appcast.

## Making a release

From GitHub: **Actions → Release → Run workflow**, and choose which part of the version
to raise (patch, minor, major). It runs on a self-hosted runner labeled `release` and
builds `master`.

Release notes always list the commits since the previous release. To say more, give
Markdown in the optional **notes** field; it goes above the list, both on the GitHub
release and in Sparkle’s update window. The field is a single line, so for longer notes
start the release from a terminal, which keeps the file’s newlines:

```sh
gh workflow run release.yml -f bump=minor -F notes=@notes.md
```

By hand, on a machine set up as below, with a clean checkout of a commit that is on
GitHub:

```sh
bin/release --bump patch            # or minor, major, or --version 2.1.0
bin/release --bump patch --notes-file notes.md   # your notes above the commit list
bin/release --bump patch --no-publish   # everything but publishing; files end up in ~/build/textmate-release/_Release
```

Versions continue from the highest `vX.Y.Z` tag in the repository, including upstream’s
(`v2.0.23`), so the first release of the fork with `--bump minor` is 2.1.0.
`CFBundleShortVersionString` and `CFBundleVersion` are both the version (Sparkle compares
the latter). Local builds get the version of the latest tag on their branch, plus the
number of commits since then (`bin/app_version`).

## Setting up a release machine

Release machines are disposable: everything on them is set up by two scripts from this
repository, except for a few secrets that are kept outside of any machine.

### What to keep safe

| Secret | On a machine | Keep a backup as | If it is lost |
|---|---|---|---|
| **Sparkle private key** | login keychain → Passwords: “Private key for signing Sparkle updates” | the file from `generate_keys -x` (below), in a password manager | **Irreplaceable.** Installed copies only accept updates signed with it; everyone would have to download the next version by hand. |
| **Developer ID certificate** with its private key | login keychain → My Certificates | a `.p12` exported from Keychain Access (right-click → Export…) and its password, in a password manager | Create a new one (below). Apple cannot give you the private key again. |
| App-specific password for notarization | keychain (notarytool profile `textmate-notary`) | nothing: make a new one for each machine | Make a new one. |
| GitHub login | keychain (`gh`) | nothing | `gh auth login` |

### A new machine

1. Log in to macOS as the user who will run releases, install [Xcode][] (26 or later) and
   open it once, and install [Homebrew][] (add its `shellenv` line to `~/.zprofile` as
   the installer says).
2. Clone the repository and log in to GitHub:

   ```sh
   brew install gh && gh auth login
   gh repo clone aaron-goody/textmate -- --recursive && cd textmate
   ```

3. Put the backups of the Developer ID certificate (`.p12`) and the Sparkle key on the
   machine, then:

   ```sh
   bin/setup_machine --release --certificate «developer-id.p12» --sparkle-key «sparkle-private-key.txt»
   ```

   It checks Xcode, installs the `Brewfile`, Ruby (asdf, `.tool-versions`) and the
   submodules, imports both secrets, asks for the Apple ID and an app-specific password
   for notarization ([account.apple.com](https://account.apple.com) → Sign-In and Security
   → App-Specific Passwords), and ends with `bin/release --check`. Whatever it cannot do
   itself (sudo, logins) it prints; do that and run it again. Delete the secret files
   afterwards.
4. Make a release without publishing it, by hand:

   ```sh
   bin/release --bump patch --no-publish
   ```

   The first time `codesign`, `notarytool` and Sparkle’s `sign_update` use a keychain item,
   macOS asks: choose **Always Allow**. A runner cannot answer these prompts, so this has
   to happen once by hand. Nothing is tagged or published.
5. Make the machine a runner (see below):

   ```sh
   bin/setup_runner --release
   ```

6. Check it: **Actions → Release → Run workflow → check** runs `bin/release --check` on the runner, releasing nothing; **Actions → CI → Run workflow** builds and tests.

**Before wiping a machine:** `bin/setup_runner --remove` unregisters its runner. (If it is
forgotten, GitHub removes an offline runner after 14 days, and a new machine of the same
name replaces it.)

### What a release machine has

For reference, everything the steps above change:

- Xcode, selected with `xcode-select`, license accepted.
- Homebrew and the packages in `Brewfile`; `~/.zprofile` puts Homebrew and asdf’s shims on
  `PATH`; asdf’s Ruby (`.tool-versions`).
- Keychain: the GitHub CLI’s token, the Developer ID identity, the notarytool profile
  `textmate-notary`, the Sparkle key (account `ed25519`), and the “Always Allow” answers.
- `~/actions-runner` (the runner and its `_work` checkouts) and its launch agent
  `~/Library/LaunchAgents/actions.runner.«owner»-«repo».«name».plist`, logs in
  `~/Library/Logs/actions.runner.*`.
- Build directories, all disposable: `~/build/textmate-release` (by hand; also holds
  Sparkle’s tools and finished releases in `_Release`), `~/build/textmate-release-«runner»`
  and `~/build/textmate-ci-«runner»` (runner jobs).

## Creating the secrets (once)

These were made when the fork started releasing; they are here in case one has to be
replaced. `bin/release --check` says which ones a machine is missing.

### Developer ID certificate

Only the **Account Holder** of an Apple Developer team can create one. Xcode’s
“This operation can only be performed by the Account Holder” usually means another team
is selected in Xcode → Settings → Accounts (e.g. one where you are an Admin): pick the
team whose role is Account Holder.

1. Keychain Access → Certificate Assistant → **Request a Certificate From a Certificate
   Authority…**: your email, a common name such as “TextMate Developer ID”, **Saved to
   disk**. This also creates the private key in the login keychain.
2. [developer.apple.com](https://developer.apple.com/account/resources/certificates/add) →
   Certificates → **+** → **Developer ID Application** (G2 Sub-CA), upload the request,
   download the `.cer`.
3. Install it. If double-clicking fails (error -25294):
   `security import developerID_application.cer -k ~/Library/Keychains/login.keychain-db`
4. Check with `security find-identity -v -p codesigning`, then export the `.p12` backup.

(Xcode → Settings → Accounts → Manage Certificates… → **+** → Developer ID Application
does all of it in one go, when it works.) With more than one Developer ID Application
identity in the keychain, set `TM_RELEASE_IDENTITY` to the one to use.

### Notarization credentials

```sh
xcrun notarytool store-credentials textmate-notary --apple-id «Apple ID» --team-id «Team ID»
```

The Team ID is the 10 characters in parentheses in the certificate’s name. An App Store
Connect API key works too (`--key «AuthKey.p8» --key-id … --issuer …`). Another profile
name can be used with `TM_NOTARY_PROFILE`.

### Sparkle key

Updates are signed with an EdDSA key whose public half is built into the app
(`SPARKLE_PUBLIC_KEY` in `Applications/TextMate/default.rave`). Sparkle keeps the private
key in the login keychain as a password item (Keychain Access → login → Passwords:
“Private key for signing Sparkle updates”, not under Keys); the public key is derived from
it. Its tools are in `~/build/textmate-release/_Embed/build_sparkle.work/bin` once
`bin/release --check` or `bin/setup_machine --release` has run.

```sh
tools=~/build/textmate-release/_Embed/build_sparkle.work/bin
$tools/generate_keys --account ed25519                       # create (or show) the key; prints the public key
$tools/generate_keys --account ed25519 -x sparkle-private-key.txt   # back it up
$tools/generate_keys --account ed25519 -f sparkle-private-key.txt   # import a backup
```

A new key needs a new `SPARKLE_PUBLIC_KEY`, and copies with the old one never update
again: only ever create it once.

## Self-hosted GitHub Actions runners

Two workflows use self-hosted Apple silicon runners:

- **CI** (`.github/workflows/ci.yml`): builds and runs `ninja test` on every push to
  `master`. Any runner.
- **Release** (`.github/workflows/release.yml`): runs `bin/release`, on demand. Only
  runners with the label `release`, i.e. machines set up as above.

`bin/setup_runner [--release]` sets one up (see its `--help`); running it again updates the
runner to the latest version and repairs the service, without interrupting a running job
unless something changed. It:

- applies the repository’s Actions settings (below);
- downloads the latest runner for macOS arm64 into `~/actions-runner`, checked against
  GitHub’s SHA-256, and registers it under the Mac’s name with the labels `self-hosted`,
  `macOS`, `ARM64` (and `release`);
- installs it as a launch agent with a fixed `PATH` (asdf’s shims, Homebrew, the system),
  so jobs use the same tools as `bin/setup_machine` installs.

A launch agent runs while its user is logged in, with access to the login keychain. After
a restart nobody is logged in, so the runner is offline until someone logs in; for a
machine that should come back by itself, turn on automatic login (System Settings → Users
& Groups; not available with FileVault on).

Each runner builds in `~/build/textmate-ci-«runner name»` and
`~/build/textmate-release-«runner name»`, apart from a developer’s `~/build/textmate`.

**Security:** this repository is public and the runners are real Macs with signing keys.
The workflows never run for pull requests, but a pull request from a fork can add its own
workflow. `bin/setup_runner` therefore sets (also alone: `bin/setup_runner --repo-settings`):

- fork pull request workflows need approval for **all external contributors**: never
  approve a run you have not read;
- only actions made by GitHub may run (`actions/checkout`);
- the workflow token is read-only unless a workflow asks for more (`release.yml` asks for
  `contents: write`) and cannot approve pull requests.

## Notes

- Prereleases are not offered as updates: `releases/latest` skips them. Sparkle channels
  could be added later if a beta channel is wanted.
- The bundle identifier is still `com.macromates.TextMate`: the fork replaces TextMate in
  place and keeps its preferences. Copies of upstream TextMate do not update to the fork
  (their updater asks api.textmate.org), the first install is a download from the
  releases page.
- Sparkle 2 needs macOS 12. On older systems the app runs but does not update itself.

[Sparkle]: https://sparkle-project.org/
[Xcode]: https://developer.apple.com/xcode/
[Homebrew]: https://brew.sh/
