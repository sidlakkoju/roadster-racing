# Contributing

Several people and agents work on this repo at the same time, so every change goes through a pull request. **Nobody pushes to `main`.**

## Workflow

1. **Start from the latest `main`.**

   ```bash
   git fetch origin
   git switch -c <your-name>/<short-topic> origin/main
   ```

   Name the branch after yourself (or your agent) and the change, for example `claude/night-mode-fog` or `sid/linux-build`.

2. **Work in your own checkout.** If another agent might be working in the same clone, use a separate worktree so you don't change each other's files, builds or index:

   ```bash
   git worktree add ../phone-racer-<topic> -b <your-name>/<topic> origin/main
   ```

   A new worktree has no native library or Godot import cache yet. Run `tools/setup_worktree.sh` in it first, and again after a rebase. It builds the library and imports the assets, reusing what other checkouts already built, so it usually takes seconds.

   Put builds, captures, exports, test profiles and extra checkouts in `logs/` or in a folder from `tools/scratch.sh new <topic>`, never in `/tmp`. On Linux `/tmp` is usually RAM, and what you leave there takes memory from everyone until it is deleted. Remove your folder when you finish. `tools/scratch.sh list` shows what is taking space, and `tools/scratch.sh clean` deletes scratch folders idle for three days.

3. **Keep one change per branch.** Small, focused PRs merge quickly and rarely conflict. Don't mix a refactor, a feature and a fix in one PR.

4. **Check your change before opening the PR.**
   - `tools/build_native.sh` builds with no new warnings if you touched `sim/`.
   - The Rust tests pass if you touched `sim/`. `car_parity` and `line_parity` compare the car and the racing line with recordings, so a deliberate change to either needs new recordings or limits. While editing, use the `fast` profile. It gives the same results as `release`, but rebuilding after an edit takes seconds of processor time instead of minutes:

     ```bash
     cd sim
     cargo test --profile fast --no-fail-fast
     # The library for the game: .dylib on a Mac
     cargo build --profile fast -p racer_godot && install -m 755 target/fast/libracer_godot.so ../game/bin/
     ```

     Finish with `tools/build_native.sh`, and use its `release` build for frame rates and timing.
   - The headless tests pass. `tools/test.sh` runs the standard three side by side and sets `PHONE_RACER_PORT=0`, without which a test takes the phone's UDP port from a running game:

     ```bash
     tools/test.sh                    # garage_test, rewind_test and menu_test
     tools/test.sh --also rims_test   # those plus the ones that cover your change
     ```

   - Run any other test under `game/tests/` that covers what you changed.
   - For a visual change, capture images of the result. See [Visual changes need images](#visual-changes-need-images).
   - Start anything heavy through `tools/heavy.py`, which waits until the computer has room, so several agents don't run it out of memory. The build scripts already do. Give the memory it needs at its peak: about 6 GB for a rendered capture, 4 for a Rust build, 3 for a first import and 1 for a headless test.

     ```bash
     tools/heavy.py --gb 6 godot --path game --script res://tests/env_shots.gd
     ```

     Exit code 75 means there was no room and nothing ran. Try again later.

   Wait for a build, a server or a background job with `tools/wait_for.sh` (`pid`, `cmd`, `file`, `log` or `url`), which returns as soon as it is ready and always ends. Don't loop on `until ! pgrep -f build_web.sh`: the loop's own command line matches the pattern, so it never finishes.

5. **Open a pull request** against `main` with `gh pr create`. Say what changed, why, and how you tested it, including anything you could not test (for example, on a real iPhone). A visual PR must include its images in the description.

6. **Merge it yourself** once it is ready:
   - A visual PR is only ready once its description shows the images.
   - Rebase onto the current `main` first (`git fetch origin && git rebase origin/main`), rerun the checks, and push with `git push --force-with-lease`.
   - Squash-merge and delete the branch: `gh pr merge --squash --delete-branch`.
   - If a change is risky, large, or changes behaviour the owner cares about (the car's handling, AI tuning, the phone protocol), leave the PR open for review instead of merging it.

7. **Update [TestFlight](#testflight) after merging an iOS change.** Publish each affected app from the confirmed squash commit before cleaning up.

8. **Clean up your temporary worktree after the PR merges.** Run the merge by PR number from the main checkout so the temporary checkout stays on its topic branch. A squash merge can leave the original commits outside the history of `main`, so verify the exact PR head on GitHub.

   From the main checkout, inspect the worktree you created for this PR:

   ```bash
   git worktree list
   gh pr view <number> --json state,baseRefName,headRefName,headRefOid
   git -C <path> branch --show-current
   git -C <path> rev-parse HEAD
   git -C <path> status --short --ignored
   ```

   Godot may rewrite tracked `.import` files or create untracked `.uid` files during tests. Review the diff and undo only incidental changes you know your own run generated, then check status again.

   Remove it with `git worktree remove <path>` only if the PR is `MERGED` into `main`, the branch and commit both match, and the checkout is idle and clean. Git also deletes ignored files. Check that they are all disposable build outputs or caches. Preserve local assets, tuning, captures and other work. If anything is uncertain, locked or still in use, leave the worktree in place and report why. Never force removal or clean up someone else's checkout.

## TestFlight

When you merge a PR that changes what ships on iOS, upload the affected app using the Mac configured for team `P3X24UJSH2`. Use the SHA of the **squash commit on main**. Verify the PR number and changes on that commit, especially if another merge has landed since.

- For Roadster Racing, run `tools/ios/testflight.sh game <merge-sha> --upload`. Include shared gameplay, rendering, native simulation, assets and iOS packaging changes.
- For Roadster Racing Controller, run `tools/ios/testflight.sh controller <merge-sha> --upload`. Include changes to its generated models and catalog.
- Run both when both apps change. Skip web-only, desktop-only, test-only, documentation and workflow changes that leave the apps unchanged.

The script stages tracked files from that commit, includes the main checkout's optional HD sky and ground, and builds a Release archive without touching a paired device. The controller also needs XcodeGen and Blender. The first game upload after an engine change also compiles [the engine](docs/BUILDING.md#the-ios-engine), which takes about 20 minutes. Omit `--upload` for a local archive only. Xcode handles signing and build numbering. Archives stay in Xcode Organizer.

For unattended uploads, keep the Mac awake with the user logged in. The script uses an App Store Connect team key for both Xcode steps when `~/.config/phone-racer/testflight/` exists. Keep exactly one `AuthKey_<ID>.p8` file and a plain text `issuer-id` containing the issuer UUID there. Restrict the directory to mode 700 and files to 600. Keep the key out of Git, logs and build artifacts. Local code signing still needs access to the signing identity.

Without that directory, the script uses the signed-in Xcode account. If this fallback reports keychain error `-25308`, unlock the Mac. If the upload was interrupted after it started, check Organizer and App Store Connect before retrying. Repeating the command reuses the archive and skips a recorded successful upload.

Report the app, version and build number, or the specific blocker. Apple processes the build after accepting it. Builds are eligible for external testing, but the script only uploads them. Leave tester groups, Beta App Review and App Store releases unchanged unless the owner asks.

## Visual changes need images

Any PR that changes how the game looks must attach images in its description as evidence that the change is right. That includes models, materials, textures, lighting, shaders, cameras, graphics settings and UI. A description of the change is not enough, and a Blender render is not enough for a model change: the evidence must come from the game.

**What to capture:**

- **The views the change affects,** rendered by the game: the chase camera, the cockpit, the menu, or a close-up.
- **Before and after,** from the same camera position, when you change something that already exists.
- **Each sky preset that matters** (sunny, golden, night) for lighting, material or emission changes.
- **Several frames in a row,** or a short clip, for anything that moves, animates or might flicker. One still frame cannot show these.
- **A caption under each image** saying what to look at.

Capture from a real window. Godot renders nothing with `--headless`, and nothing while the display is asleep or locked. The screenshot scripts in `game/tests/` (`*_shots.gd`, `*_screenshots.gd`) show how to place a camera and save a frame. `tools/play.sh <branch>` launches a branch to check by eye.

Run a capture script with `tools/capture.sh`:

```bash
OUT=$PWD/shots ONLY=start_chase tools/capture.sh res://tests/env_shots.gd
SIZE=2560x1440 tools/capture.sh /abs/path/to/capture.gd --rendering-method mobile
```

On Linux it runs the game on the real GPU inside a virtual KWin session, so it works while the desktop is locked or the display is off. It uses KWin's Xwayland, which avoids an intermittent [Wayland shutdown hang](https://github.com/godotengine/godot/issues/123059) after the final frame. The capture script can live outside the repo.

Don't wrap a capture in a long `timeout` of your own. A script error stops a capture script before its `quit()`, and the game then renders until the timeout. `tools/capture.sh` stops the run within seconds of that, prints the error and exits non-zero. It also ends a run that hangs while closing.

**Need clean settings and saves?** On Linux, run the test or capture through `tools/isolated.sh`. It gives the game an empty user folder, keeps the compiled shaders and cleans up after itself. Don't use `XDG_DATA_HOME=$(mktemp -d)`: Godot then compiles every shader again on all cores and leaves about 140 MB behind in `/tmp`.

```bash
tools/isolated.sh tools/capture.sh res://tests/menu_shots.gd
PHONE_RACER_PORT=0 tools/isolated.sh godot --headless --fixed-fps 120 --path game --script res://tests/menu_test.gd
```

**How to attach images.** `gh` cannot upload images, so push them to a branch named `evidence/<your-branch>` that is never merged:

```bash
tools/evidence.sh shots/*.png
```

It leaves your checkout alone, keeps the images already on that branch, and prints a Markdown link for each file. Paste those into the PR description with a caption.

Keep the evidence branch after merging, so the links keep working.

**If you can't capture images** by any of these means, say so in the PR and leave it open for review. Don't merge a visual change you haven't seen.

## Rules

- **Never push, force-push or commit directly to `main`.**
- **Only touch your own branches.** Don't push to, rebase or merge another agent's branch or PR. If you depend on one, wait for it to merge, or say so in your PR.
- **Resolve conflicts on your branch** by rebasing onto `main`. Never fix them by reverting someone else's merged work.
- **Don't commit generated or personal files:** `game/bin/` libraries, `game/tuning/*.tres` (the owner's saved tuning), the high-resolution sky and ground textures in `game/env/hd/sky/`, `game/env/hd/surfaces/` and `art/env/source/`, and `logs/`.
- **Keep the phone protocol compatible both ways.** The phone and the game are updated separately. See [the notes](docs/AGENT_NOTES.md#phone).

[docs/AGENT_NOTES.md](docs/AGENT_NOTES.md) covers other things the code doesn't tell you. Read it before your first change.
