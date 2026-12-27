# Checking the PC players

For engine updates and other changes that could stop the Linux or Windows download from launching, updating or quitting. Every launch uses the exported game exactly as shipped, plus an `override.cfg` that loads [probe.gd](probe.gd). Profiles are separate, so your own saves are never touched.

The Linux side needs `bwrap`, `kwin_wayland`, `dbus-run-session`, `gdb` and a Vulkan GPU. The Windows player also needs an unpacked [GE-Proton](https://github.com/GloriousEggroll/proton-ge-custom/releases). The game runs in a virtual display, without a network.

Run anything here through `tools/heavy.py --gb 8`, and put the output in `logs/`.

## One launch

```sh
export PROTON=/path/to/GE-Proton    # Windows player only
tools/heavy.py --gb 8 tools/player_check/check_player.py one <player.zip> logs/check garage,close --label cold --profile old
```

It prints one line of JSON: exit code, whether it hung, seconds to the garage and to quit, peak memory, shaders rebuilt and errors. The steps, such as `race` and `track`, are listed in [probe.gd](probe.gd). Reuse `--profile` to launch again on the same cache.

If the game doesn't exit, its log and stacks are saved before it's stopped. For the Windows player, read them with `unwind_wine.py <out>/<label>/hung.wine.pickle`.

## Before merging: old against new

`check_player.py <suite> <old.zip> <out> <new.zip>` compares two **Windows** players:

| Suite | What it checks |
| --- | --- |
| `caches` | Cold starts, updating and going back, and whether both engines write the same shader cache |
| `quits`, `loading` | Closing at the garage, or while loading |
| `tracks` | Track changes |
| `settings` | A setting changed just before closing is kept |
| `race` | 12-car races |

**A hang on quit can depend on the number of processor threads.** `WINE_CPU_TOPOLOGY=4:0,1,2,3` shows the Windows player four. Repeat it at least 10 times on both versions: one clean run proves nothing.

**On real Windows,** once this workflow is on `main`, start [Windows player checks](../../.github/workflows/windows-player.yml) by hand with the IDs of two Desktop runs, no more than two days old. It runs on software graphics, so its frame times mean nothing and it doesn't test a real graphics driver.

## After merging: the published downloads

First launch the **previous** release once for each system, as above, to get the cache that players have. Once the Desktop run on `main` has published:

```sh
tools/heavy.py --gb 8 tools/player_check/check_release.py <merge commit> <engine commit> <Desktop run ID> logs/release \
  --linux-cache logs/check-linux/old --windows-cache logs/check-windows/old
```

It checks the release notes, the checksums and that the files are the ones that run built. Then it launches both on copies of those caches. It exits 1 if anything is wrong. If the engine update changes shaders on purpose, "no shaders rebuilt" fails as expected.

It doesn't cover the Mac download, a real Windows PC or Windows graphics drivers.
