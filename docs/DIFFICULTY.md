# Difficulty presets

Each difficulty is one small text file: `game/difficulty/<id>.tres`. There are two ways to tune one.

- **In the game:** choose the difficulty, open **Tune** and go to **Difficulty**. Changes apply at once. **Save** writes your version to `game/tuning/difficulty_<id>.tres` (the user folder in a downloaded game), which is used instead of the shipped file. **Reset section** and **Save** go back to the shipped values.
- **For everyone:** edit the file in `game/difficulty/`, in Godot's inspector or a text editor. A setting that isn't in the file has its default from `game/scripts/race/difficulty_preset.gd`, which also explains each one. Delete your own saved version, or it hides the change.

| Setting | What it does |
| --- | --- |
| `opponent_level` | AI level it picks, 1 (Rookie) to 5 (Alien). Only in the file: in the game, change AI level. |
| `opponent_speed` | Share of racing speed the opponents may reach. 1 leaves them alone. |
| `steering_help` | How much the car steers itself. Your steering picks a place across the road. |
| `stay_on_track` | How firmly the car turns back at the edge of the road |
| `braking_help` | How much it slows for corners and for cars ahead |
| `corner_grip` | Grip braking help plans to use. Lower is slower through corners. |
| `top_speed` | Speed limit in km/h. 0 is none. |
| `auto_throttle_enabled` | 1 holds the throttle |
| `rescue_after` | Seconds lost before the car is put back on the road. 0 is never. |
| `extra_grip` | Extra tyre grip for the player. 0.1 is 10%. |
| `copv_refill` | Seconds in which the Roadster's COPVs refill themselves. 1 is almost endless gas, 0 refills only at the pad. |
| `fly_height` | Easy flying: Fly holds the Roadster level this many metres up, steering turns it and letting go lands it. 0 leaves the full flight controls. |
| `force_aids_enabled` | 1 keeps ABS and traction control on |
| `show_line_enabled` | 1 shows the racing line when a drive starts |

To add a difficulty, add its file and put its id in `DifficultyPreset.IDS`.

The help works on the circuit and drawn tracks, for each player's own car. It is off on the playground. Easy flying, extra grip and the COPV refill work everywhere. The opponents never get any of it, and Standard passes the driver's inputs through unchanged.

After changing a preset or `game/scripts/drive/driver_assist.gd`, run `tools/test.sh difficulty_test`. It drives whole races with no steering, random steering, full left, Boost held down and repeated flights.
