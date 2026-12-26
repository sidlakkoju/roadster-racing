# Mac report for #383

**The old controller app copes with the new game's screen names. It doesn't get stuck, and I found nothing it loses.** Both app builds and the Swift tests pass. `metal_scene_test` was skipped, so it is still open.

Everything below ran in the iOS Simulator against a small stand-in game that sends `nav` and logs what the app sends back. No physical iPhone and no real game were involved.

## 1. #383 at 9bffa853

| Check | Result |
|---|---|
| `swift test` | 64 tests, 0 failures (9 in ScreensTests, 55 in the other bundle) |
| Debug Simulator build (arm64) | Succeeded, no errors |
| Unsigned generic iOS build | Succeeded, no errors |
| `metal_scene_test` | **Skipped.** The Mac's screen was locked, and Godot draws nothing while it is |

The only build warning was Xcode's own "Metadata extraction skipped, no AppIntents.framework dependency found".

## 2. The old app against the new names

This is TestFlight controller build 12, from 8bc587ac, the latest upload recorded on this Mac. Its `controller/` folder is identical to c6b8e14b. It ran on an iPhone SE (3rd gen), 13 mini and 18 Pro Max, with the same results on all three.

| `nav` | Showed | Main button | Shortcuts | Up, Down, Left, Right, main button, Back |
|---|---|---|---|---|
| `pair` | Menu pad | Select | None | One `menu_nav` each, panel `pair` |
| `phone` | Menu pad | Select | None | One `menu_nav` each, panel `phone` |
| `tuning_buttons` | Menu pad | Select | None | One `menu_nav` each, panel `tuning_buttons` |
| `confirm` | Menu pad | Select | None | One `menu_nav` each, panel `confirm` |
| `tuning` (control) | Menu pad | Save | Category, Reset | One `menu_nav` each, panel `tuning` |
| `car` (control) | Menu pad | Select | Settings, Lineup, Wheels, Tune | One `menu_nav` each, panel `car` |

The driving controls and a blank screen never appeared.

**Does it lose anything or get stuck? No.**

Tested:
- **`tuning` to `tuning_buttons` with Up held:** the repeats stop. At most one more arrived, 40 to 51 ms after the change, still named `tuning`. None carried the new name.
- **`tuning_buttons` to `tuning` with Down held:** the same, with at most one late repeat, 49 to 56 ms after the change.
- **Shortcuts:** they come back on `tuning` and on `car`.

Only read in the code, not run:
- The new game ignores a message whose panel isn't the current one, so the late repeat should do nothing.
- The old app never sends `held`. The new game uses it only to ignore repeats of Select, Back and shortcuts, and the old app repeats only arrows.

What the old app doesn't have until it is updated:
- the View and Reset section shortcuts in `tuning` (from the code, View can still be reached through the on-screen buttons), and Reset all in `layout`
- sliding between arrows, and swiping from the middle

## 3. Evidence

Pushed in c7fe6ae5:
- `app_before_se3_car.png`
- `app_before_18promax_car.png`
- `app_before_18promax_tuning.png`
- `app_before_18promax_pause.png` (with a Roadster)
- `app_before_13mini_layout.png`
- `app_pad.gif` (new pad, 247 KB)
- `app_pad_before.gif` (the same gesture on the old pad, 151 KB)

**New screenshots:** the five from 9bffa853 match the ones already here, so I didn't push them again. Four are pixel-identical. The 13 mini `layout` one has 28 faintly different pixels out of 2.5 million, which can't be seen.

**GIFs:** 900 px wide, about 12 fps, real speed, 18 Pro Max. The gesture is a tap on each side, a slide from left to right, a swipe down from the middle, a 2 s hold on Down, then Select. The recorder didn't draw touches, so **the blue dot was added afterwards** from the scripted gesture and the logged times.
- **New pad:** the slide sent `left`, then `right`. The swipe from the middle sent `down`.
- **Old pad:** the slide kept sending `left` under the right arrow. The swipe from the middle sent nothing.

Every requested image and GIF was captured. I looked at each still and at frames from both GIFs, and they show only the app.

## 4. Not checked

- `metal_scene_test`
- The old app with the real game
- A physical iPhone, including haptics and Wi-Fi

## 5. Cleanup

The temporary simulators, the stand-in game and the two build worktrees are gone, removed without force. The last worktree, used to push this file, is removed right after the push. Nothing was pushed outside this evidence branch, and there was no merge or TestFlight upload.
