# Publishing Roadster Racing for Mac

## Automatic releases

After an engine update, check the published Linux and Windows downloads with [tools/player_check](../player_check/README.md).

The [Desktop workflow](../../.github/workflows/desktop.yml) runs on manual dispatch and on pushes to `main` that change something it ships. Its `paths` list names those files. Add any new build input to it. The build jobs produce test exports with an ad-hoc signature on Mac.

Linux and Windows build and publish together, and the Mac separately, because compiling its shaders can take an hour and needs an Apple silicon runner. If the Mac build fails or never gets a runner, the previous Mac download stays. The release notes name the commit that Linux and Windows came from and the one the Mac came from, so the two can differ for a while. Each side keeps the other's download and checksum, and never goes back to a commit older than its own. The `desktop` tag follows Linux and Windows when GitHub allows it, so it can lag behind. Later merges that ship nothing don't block it.

A newer run for the same branch or pull request cancels the older run's Linux and Windows [build](../../.github/workflows/desktop-build.yml), which then publishes nothing. A Mac build on `main` is never cancelled once it has started. While one runs, only the newest later build waits behind it, so the run of a skipped one shows its Mac build as cancelled. Publishing, signing and notarizing always complete, and publications wait for each other. Don't re-run the build jobs of an older run on main, because that cancels the newest build. Dispatch Desktop on main instead.

When enabled, [Sign Mac export](../../.github/workflows/sign-mac.yml) takes the tested Mac ZIP from the same run unless a newer one is already published. An installer must come from the tip of `main`, or from an earlier commit on `main` whose installer sources and signing scripts are unchanged since then, so merges that leave the installer alone don't skip signing. A GitHub-hosted Mac imports the signing identity into a temporary keychain. It signs the native library and app, submits them to Apple, staples the accepted ticket, verifies the repacked ZIP and removes the credentials. This job has read-only repository access. A separate Mac runner checks the signed artifact's ID and digest, team, bundle ID, signature, stapled ticket and Gatekeeper verdict before updating the download and checksums. Pull requests only build and test.

### One-time setup and rotation

1. In GitHub Settings → Environments, restrict `mac-signing` to the selected **branch** `main`. Keep tags and other branches out. Review changes to workflows and release scripts before merging. Anyone able to run their own workflow on main can access these credentials.
2. Use a dedicated [Developer ID Application certificate](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/) for team `P3X24UJSH2`. Export that identity and its matching private key as a password-protected PKCS#12 file. The local fallback identity can remain in the release Mac's Keychain.
3. Set these **environment secrets** using [GitHub's secret controls](https://docs.github.com/en/actions/how-tos/write-workflows/choose-what-workflows-do/use-secrets). For file inputs pipe single-line base64 from `openssl base64 -A -in "$FILE"` to `gh secret set NAME --env mac-signing --repo sidlakkoju/roadster-racing`. Keep credentials out of command arguments, logs and source control.

| Secret | Value |
| --- | --- |
| `MAC_CERTIFICATE_P12` | Base64 of the dedicated signing identity (.p12) |
| `MAC_CERTIFICATE_PASSWORD` | Password for that .p12 |
| `NOTARY_KEY_P8` | Base64 of the App Store Connect team API private key (.p8) |
| `NOTARY_KEY_ID` | API key ID |
| `NOTARY_ISSUER_ID` | Team API issuer UUID |

4. Set the **repository variable** `MACOS_SIGNING_ENABLED` to `true`. Run Desktop on main and check the Mac asset label and SHA256SUMS on the [desktop release](https://github.com/sidlakkoju/roadster-racing/releases/tag/desktop). No personal Mac needs to be online. Disable the variable before rotating credentials, then enable it after replacing the matching secrets.

A failed or disabled signing job leaves the previous Mac ZIP available. Check the submission ID with `xcrun notarytool log` for Apple rejections. Retry a failed job for the same main commit while its artifacts are available, or dispatch Desktop again on the latest main. A newer published build supersedes an older run. The workflow never submits an iOS build or publishes an installer.

## Manual fallback

Disable automated signing and wait for running releases to finish before promoting a ZIP manually.

On the release Mac, use a Developer ID Application identity for team P3X24UJSH2. This ZIP workflow does not need a Developer ID Installer certificate. Configure a notarytool keychain profile in NOTARY_PROFILE or use the existing team key in ~/.config/phone-racer/testflight. Keep the fallback signing key on the Mac.

1. Use a clean checkout at a commit on main that is newer than the Mac's in the desktop release's notes: `git fetch origin && git switch --detach <commit>`. Wait for the Desktop workflow for that commit to finish. Download its Mac artifact from the trusted main run into an empty directory. Check the run's repository, branch, commit and artifact digest. Never sign a pull request artifact.
2. Record the SHA-256 of the extracted ZIP. Run the following commands from the repository root with the ZIP path and digest set in the shell.

```sh
tools/desktop/notarize.sh "$ZIP" "$SHA256"
```

The script signs the native library before the bundle, enables the hardened runtime, requests a secure timestamp and waits for Apple. It staples the accepted ticket and checks the extracted final ZIP with codesign, stapler and Gatekeeper. If the submission is rejected, use the submission ID with xcrun notarytool log. Do not upload a failed build or reuse an older output.

3. After verification, with release write access and no concurrent desktop publication, replace the Mac asset and update the checksums. This command changes the public download.

```sh
GITHUB_SHA=$(git rev-parse HEAD) bash tools/desktop/publish.sh --mac-only "$(dirname "$ZIP")/notarized"
```

4. Download the published ZIP in Safari on another Mac. Check its SHA-256, extract it with Archive Utility and launch from Finder. Confirm that the game reaches the menu without a verification block. A routine first-open confirmation is expected. Keep Gatekeeper enabled.

## Desktop installers and maintenance

The installer and the per-user maintenance helper are the same Go program. Setup uses the public desktop release's exact platform ZIP, size and GitHub SHA-256 digest over HTTPS. This trusts GitHub and repository release permissions. On macOS the extracted bundle must also pass the project Developer ID requirement and Gatekeeper. Restrict release writes accordingly.

From tools/desktop/setup run `go test ./...`, `go vet ./...` and `python3 package.py` on each host. The Desktop installers workflow produces test artifacts only. A manual run on main with Mac signing enabled also creates a `notarized-Roadster-Setup-macOS.zip-*` artifact. Check the source commit and artifact digests and test each download on a clean machine before promoting it.

- Mac — use the notarized setup artifact. For manual signing, run `tools/desktop/notarize.sh --setup build/installers/Roadster-Setup-macOS.zip <verified-sha256>` on the release Mac and use its notarized output. Unzip and open Roadster Setup. The account needs write access to /Applications. A read-only translocated installer may need manual cleanup.
- Windows — sign the GUI EXE using the release publisher's Authenticode certificate and verify the signature. Setup installs in %LOCALAPPDATA%/Programs/Roadster Racing and creates a Start menu shortcut.
- Linux — extract the tarball and run Roadster Setup. Requires Zenity for dialogs and gio for Trash. Setup installs under ~/.local/share/roadster-racing and creates a desktop entry.

After the matching desktop game with maintenance support is live, publish approved artifacts under the separate GitHub release tag `installers`. Use exactly the names in package.py. Keep that release in draft until verified. Website links upgrade independently for each published asset. Removing an installer asset restores the manual ZIP link. Setup trashes only the running installer after success, never the enclosing downloaded archive or an arbitrary file.

For verification, launch from the installed location, open Settings → Game maintenance, and exercise update checking, repair and the automatic update toggle. Automatic updates are off by default. An enabled client checks once per launch, stages the full game and waits for the initiating process to quit. Repair refreshes the entire installation from a verified archive. Keep user files outside the managed installation directory. If registration fails, the helper attempts to restore the previous installation. After a power loss inspect sibling .roadster-backup-* directories before reinstalling. The helper itself is refreshed by rerunning setup.

## Download counts

`tools/desktop/downloads.sh` prints the downloads of each file. GitHub deletes a file's count when a build replaces it, so `publish.sh` keeps the replaced builds' total in a comment in the release notes.

[`tools/stats.sh`](../stats.sh) prints those totals and, below them, the site's page views, download clicks and browser game events from [GoatCounter](https://sidlakkoju.goatcounter.com). The two measure different things:

- **GitHub** counts every completed request for a file, including updates, bots and repeats. An installer also downloads a ZIP, so don't add installers to ZIPs.
- **GoatCounter** counts people who clicked a download button, about once each per 8 hours. Ad blockers hide some of them.

It needs a GoatCounter API key with only the "Read statistics" permission: create one under your username, **API**, and save it to `~/.config/goatcounter/token` (mode 600) or set `GOATCOUNTER_TOKEN`.
