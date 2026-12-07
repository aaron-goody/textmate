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
(the commit summaries since the previous tag) and the appcast, and publishes the release.
The release is first created as a draft, so `latest` never points to a release without
its appcast.

## Making a release

From GitHub: **Actions → Release → Run workflow**, and choose which part of the version
to raise (patch, minor, major). It runs on a self-hosted runner labeled `release` and
builds `master`.

By hand, on a machine set up as below, with a clean checkout of a commit that is on
GitHub:

```sh
bin/release --bump patch            # or minor, major, or --version 2.1.0
bin/release --bump patch --no-publish   # everything but publishing; files end up in ~/build/textmate-release/_Release
```

Versions continue from the highest `vX.Y.Z` tag in the repository, including upstream’s
(`v2.0.23`), so the first release of the fork with `--bump minor` is 2.1.0.
`CFBundleShortVersionString` and `CFBundleVersion` are both the version (Sparkle compares
the latter). Local builds get the version of the latest tag on their branch, plus the
number of commits since then (`bin/app_version`).

## Setting up a release machine

Every step is checked by:

```sh
bin/release --check
```

Run it after each step; it says what is missing and how to fix it.

### 1. Build dependencies

As in the README: Xcode, Homebrew packages, Ruby 4.0.10 (asdf), submodules. Also
`brew install gh` and `gh auth login` to release by hand (the workflow uses its own token).

### 2. Developer ID certificate

The app is signed with a **Developer ID Application** certificate. Only the Account Holder
of the Apple Developer team can create one.

The easiest way: Xcode → Settings → Accounts → select the team → **Manage Certificates…**
→ **+** → **Developer ID Application**. This puts the certificate and its private key in
the login keychain.

(Alternatively on [developer.apple.com](https://developer.apple.com/account/resources/certificates/add):
create a Developer ID Application certificate from a certificate signing request made with
Keychain Access → Certificate Assistant → Request a Certificate From a Certificate Authority,
then double-click the downloaded `.cer`.)

For another machine, export the certificate *with its private key* from Keychain Access
(`.p12`) and import it there. If there is more than one Developer ID Application identity
in the keychain, set `TM_RELEASE_IDENTITY` to the one to use.

### 3. Notarization credentials

Create an app-specific password at [account.apple.com](https://account.apple.com) →
Sign-In and Security → App-Specific Passwords, then store it in the keychain under the
profile name `bin/release` uses:

```sh
xcrun notarytool store-credentials textmate-notary --apple-id «your Apple ID» --team-id «Team ID»
```

The Team ID is the 10 characters in parentheses in the certificate’s name. (An App Store
Connect API key works as well: `--key «AuthKey.p8» --key-id … --issuer …` instead of
`--apple-id`/`--team-id`.) Another profile name can be used with `TM_NOTARY_PROFILE`.

### 4. Sparkle key

Updates are signed with an EdDSA key whose public half is built into the app. Sparkle
keeps the private key in the login keychain, as a password item (Keychain Access →
login → Passwords: “Private key for signing Sparkle updates”, not under Keys); the
public key is derived from it. `bin/release --check` prints the path of
Sparkle’s tools, which it prepares in `~/build/textmate-release/_Embed/build_sparkle.work/bin`.

**First machine, once:** create the key and put the public key into the app:

```sh
~/build/textmate-release/_Embed/build_sparkle.work/bin/generate_keys --account ed25519
```

It prints the public key. Set it as `SPARKLE_PUBLIC_KEY` in
`Applications/TextMate/default.rave` and commit that. Then back up the private key and
keep it somewhere safe (a password manager), as installed copies only accept updates
signed with it:

```sh
~/build/textmate-release/_Embed/build_sparkle.work/bin/generate_keys --account ed25519 -x sparkle-private-key.txt
# store the file’s content safely, then delete the file
```

**Other machines:** import the same key:

```sh
~/build/textmate-release/_Embed/build_sparkle.work/bin/generate_keys --account ed25519 -f sparkle-private-key.txt
```

### 5. Keychain access

The first time `codesign` or Sparkle’s `sign_update` use a key, macOS asks for permission:
choose **Always Allow**. Running `bin/release --bump patch --no-publish` once by hand
gets these prompts out of the way, which matters for a runner, where nobody is there to
answer them.

## Self-hosted GitHub Actions runners

Two workflows use self-hosted Apple silicon runners:

- **CI** (`.github/workflows/ci.yml`): builds and runs `ninja test` on every push to
  `master`. Any runner.
- **Release** (`.github/workflows/release.yml`): runs `bin/release`, on demand. Only
  runners with the label `release`, i.e. machines set up as above.

To add a runner: on GitHub, **Settings → Actions → Runners → New self-hosted runner**,
macOS, ARM64, and follow the download and `config.sh` instructions shown there, adding
`--labels release` to `config.sh` on a release machine. Then install it as a service,
**from a shell where the build tools are on `PATH`** (Homebrew, asdf’s Ruby): the
service keeps the `PATH` it was installed with.

```sh
./svc.sh install
./svc.sh start
```

On macOS the service is a launch agent, so it runs while that user is logged in, with
access to the login keychain. Each runner builds in `~/build/textmate-ci-«runner name»`
and `~/build/textmate-release-«runner name»`, apart from a developer’s `~/build/textmate`.

**Security:** this repository is public and the runners are real Macs with signing keys.
The workflows never run for pull requests, but a pull request from a fork can add its own
workflow. Set **Settings → Actions → General → Approval for running fork pull request
workflows from contributors** to **Require approval for all external contributors**, and
never approve a run you have not read.

## Notes

- Prereleases are not offered as updates: `releases/latest` skips them. Sparkle channels
  could be added later if a beta channel is wanted.
- The bundle identifier is still `com.macromates.TextMate`: the fork replaces TextMate in
  place and keeps its preferences. Copies of upstream TextMate do not update to the fork
  (their updater asks api.textmate.org), the first install is a download from the
  releases page.
- Sparkle 2 needs macOS 12. On older systems the app runs but does not update itself.

[Sparkle]: https://sparkle-project.org/
