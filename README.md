# Roadster Racing

A racing simulator you can steer with your iPhone. Race AI opponents, draw your own tracks, and fly a Roadster on its cold-gas jets.

**[Play in your browser](https://sidlakkoju.github.io/roadster-racing/play/)** · [Website](https://sidlakkoju.github.io/roadster-racing/) · Download for [Windows](https://github.com/sidlakkoju/roadster-racing/releases/download/desktop/Roadster-Racing-Windows-x86_64.zip), [macOS 14+](https://github.com/sidlakkoju/roadster-racing/releases/download/desktop/Roadster-Racing-macOS.zip) or [Linux](https://github.com/sidlakkoju/roadster-racing/releases/download/desktop/Roadster-Racing-Linux-x86_64.zip)

![A white Roadster on the start straight at sunset, with a grey one passing it](docs/images/race.jpg)

| Draw a track and race on it | Drive in the rain | Or from the cockpit |
| --- | --- | --- |
| ![Aerial view of a drawn track in the menu](docs/images/drawn-track.jpg) | ![A Roadster on a wet start straight, with spray from the cars ahead](docs/images/rain.jpg) | ![The Roadster's cockpit in the rain](docs/images/cockpit.jpg) |

## What's in it

- **Your phone as the wheel.** Tilt to steer and feel the road through haptics. It connects over USB, Wi-Fi or Bluetooth.
- **Three cars:** a Roadster, a Porsche 911 GT3 RS and a boxy Classic.
- **Up to 11 AI opponents** at five skill levels. They drive the same car as you, with no catch-up help.
- **Five difficulties,** from Kids, where you only steer, to Expert. [Easy to tune](docs/DIFFICULTY.md).
- **Any track you can draw.** Sketch a loop and the game builds the circuit, scenery and racing line.
- **Rocket jets.** Boost, hover and flip the Roadster.
- **Split screen** for up to four phones on one computer.
- **Live tuning, 30 seconds of rewind and ray tracing.**

## Playing

After downloading, extract the whole ZIP and run the game from that folder. The [release page](https://github.com/sidlakkoju/roadster-racing/releases/tag/desktop) has notes and checksums.

| Key | Action |
| --- | --- |
| WASD or arrows | drive |
| L | start a race |
| C | change camera |
| Backspace (hold) | rewind |
| Space, J (hold) | Roadster: boost, fly |
| P | pause |

[How to play](docs/PLAYING.md) has every key, the phone controls, flying and stunts. The iPhone controller isn't in the App Store yet, so you have to [build it on a Mac](docs/BUILDING.md#phone-controller).

## Running from source

You need Rust, Zsh and [Godot 4.8](https://godotengine.org/download/archive/4.8-stable/).

```bash
git clone https://github.com/sidlakkoju/roadster-racing.git
cd roadster-racing
tools/play.sh
```

[Building](docs/BUILDING.md) covers iPhone, iPad, web and desktop packages.

## How it's made

The game runs in Godot. Car physics, the AI and engine sound are written in Rust, and the phone controller in SwiftUI.

| Folder | What's inside |
| --- | --- |
| `game/` | the Godot game |
| `sim/` | physics, AI, tracks and sound, in Rust |
| `controller/` | the iPhone controller |
| `art/` | Blender models and build scripts |
| `tools/` | build, test and tuning scripts |
| `web/signal/` | server that pairs a phone with the web version |
| `docs/` | guides and design notes |

Design notes: [tracks](docs/TRACKS.md), [drawn tracks](docs/SKETCH_TRACKS.md), [AI tuning](docs/AI_TUNING.md), [phone connections](docs/CONTROLLER_LINKS.md), [graphics](docs/GRAPHICS_MAX_SPEC.md), [scenery](docs/ENVIRONMENT_PLAN.md), GT3 RS [data](docs/cars/GT3RS_PLAN.md) and [aero](docs/cars/GT3RS_AERO.md), and [open ideas](docs/PLAN.md).

## Contributing

Changes go through pull requests. Start with [CONTRIBUTING.md](CONTRIBUTING.md).

## Credits

Third-party models, textures and sounds are listed in [CREDITS.md](CREDITS.md).
