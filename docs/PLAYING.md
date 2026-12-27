# How to play

- [Keys](#keys)
- [Phone controller](#phone-controller)
- [Playing on an iPhone or iPad](#playing-on-an-iphone-or-ipad)
- [Difficulty](#difficulty)
- [Garage and tuning](#garage-and-tuning)
- [Moving parts on the cars](#moving-parts-on-the-cars)
- [Roadster Rocket](#roadster-rocket): jets, flight and stunts
- [Rain](#rain)
- [Split screen](#split-screen)
- [Settings and HUD layout](#settings-and-hud-layout)

## Keys

| Key | Phone | Action |
| --- | --- | --- |
| WASD / arrows | tilt, pedals | drive |
| L | flag button | start a race (Esc ends it) |
| H | flag menu | AI hot lap |
| C | View | next camera: Dynamic Chase, Chase, Far chase, hood, cockpit, bumper |
| Q (hold) | Look back (hold) | look behind |
| mouse drag, scroll | Look around, pinch | look around and zoom |
| X | Reset view | reset the camera |
| V | road button | racing line |
| P | Pause | pause |
| Backspace (hold) | Hold to rewind | rewind up to 30 s |
| R / T | | reset the car / go to the track |
| [ ] \ | binoculars | watch the next or previous car, back to yours |
| O | binoculars menu | show what the AI is planning |
| M / F1 | | map overview / standings and detailed HUD |
| I | | open the Roadster's display |
| Tab | Tune | tuning panel |
| Space (hold) | Boost (hold) | Roadster: rear jets |
| J (hold) | Fly (hold) | Roadster: lift off |
| U, K, Y, F | | Roadster: [stunts](#stunts) |
| F2 / F3 | | Roadster: Flight lab / next tab |
| F4 | | split screen test panel |

Click any visible part of a car to work it: doors, trunk, wing, fans, headlights and more. On a touchscreen, choose **Pause → Look around** first. Stopping in a pit garage opens tuning. Stopping the Roadster on the blue pad in the pit lane for five seconds refills its COPVs.

## Phone controller

**Pair:** choose **Pair phone** in the game and scan the QR code with the Roadster Racing Controller app. One scan sets up every connection. The app uses the fastest one that works and switches by itself.

| Connection | Notes |
| --- | --- |
| USB | The least delay. On Linux, install `usbmuxd` and tap **Trust** on the phone once. |
| Wi-Fi | Both on the same network. 5 GHz or 6 GHz is faster than 2.4 GHz. |
| Direct Wi-Fi | Mac only. Needs no shared network. |
| Bluetooth | Linux and the exported Mac app. The most delay. |

On Linux, let the phone through your firewall on UDP port 47800, for example `ufw allow from 192.168.0.0/24 to any port 47800 proto udp`.

**Menus:** use the arrows on the phone, **Select** and **Back**. Up and down move through a list. Left and right change a value or move along a row. An amber frame shows where you are. The whole arrow pad takes your thumb, so you don't have to look at the phone: press a side, slide to another side without lifting, or swipe from the middle. Hold an arrow to keep moving. Everything on a screen can be reached with the arrows, and the smaller buttons in the middle are shortcuts. On a keyboard, the arrows, Enter and Esc do the same. To draw a track, go to **Draw** on the track screen, press **Select** and draw a closed loop on the phone. Select a drawn track to rename or delete it.

**"Another controller is playing":** close the controller app on the other phone or Simulator. The web version takes one controller.

**Input delay:** turn on diagnostics in the app's settings to see it for each connection.

## Playing on an iPhone or iPad

- **Steer** by tilting the phone like a wheel. It re-centres at each race countdown, or with **Re-centre** in the pause menu.
- **Brake** with the left side of the screen and **throttle** with the right. Touch anywhere in the zone, then slide up for more. Lift to release.
- **Middle of the screen:** tap for the next camera, hold to look back.
- **Rewind:** a button appears for 5 seconds after a spin, a crash or leaving the track. It's also in the pause menu.
- **Paused:** drag to look around, pinch to zoom, double-tap to reset the view.
- **Settings** has the graphics quality and a 60 or 120 FPS choice.

## Difficulty

Choose it on the **Mode** screen. It sets the AI level, which you can still change below it, and how much the car helps you on the circuit.

| Difficulty | Opponents | Help |
| --- | --- | --- |
| Kids | slowed Rookies | Just steer. The car holds the throttle, brakes, follows the road and goes back on it if it gets lost. It has more grip, a 160 km/h limit and COPVs that refill in 10 seconds. Hold **Fly** to hover along the road, steer as usual and let go to land. |
| Easy | slightly slowed Rookies | Helps with steering and braking, keeps ABS and traction control on and shows the racing line. Flying is the same as in Kids. |
| Standard | Pro | none |
| Hard | Expert | none |
| Expert | Alien | none |

In split screen everyone shares the difficulty. To change what a difficulty does, see [Difficulty presets](DIFFICULTY.md).

## Racing a ghost

Free drive can put a see-through car on the track to race. It can't touch you. Set **Ghost** on the **Mode** screen, or in **Settings** while a free drive is paused:

- **My best** (blue) replays your best lap of this session on the track. Each car has its own, and so do rain and dry. Hot laps and race laps count too.
- **Next AI** (purple) is the slowest AI level that beats your best lap, so it moves up as you get faster. Before your first lap it is Rookie. Once you beat Alien, it is your own best lap.

The ghost starts each lap when you cross the line. The timer shows the gap to it at the same place on the track. There is no ghost in split screen.

## Garage and tuning

- **Lineup** (G) shows the cars side by side. **Rims** (R) changes the wheels, and on the Roadster also the brake calipers. In the Roadster's wheel view, C changes the caliper colour, B takes the wheel off to show the brake and Space shows the whole car. None of this affects handling. The game remembers your choices for each car.
- **Tune** (T) opens the car in 3D. Click a part or pick a setting to change it. **Save** keeps the tune for next time. **Done** or Esc applies it for this session only.
- **Settings → Steering sensitivity** changes how far you tilt the phone for the same steering.

## Moving parts on the cars

**GT3 RS:** with **Active aero** on **Auto**, the front flaps and rear wing flatten on fast straights, add grip in corners and brake with the air. Picking a fixed position turns Auto off. The change affects drag and grip.

**Roadster:** press **I**, or click the centre screen in the cockpit, to open its display. Driving pauses while it's open.

- **Home:** doors, trunk, wing, fans and lights.
- **Vehicle:** aero presets, exterior lights and a powertrain cutaway.
- **Listen** plays three synth tracks. **Navigate** shows the circuit.
- **Track Mode:** live telemetry, and **Setup** for aero, brake bias, ABS and traction control.

## Roadster Rocket

The Roadster has cold-gas jets that run on compressed nitrogen. They work in races, hot laps and free drive.

- **Boost** (Space) pushes the car forward for as long as you hold it.
- **Fly** (J) lifts it off. Release to coast. With the flight controls neutral, the car levels itself and slows down near the ground.
- **R** resets the car and refills the tanks. Thrust drops once they are less than half full.

Leave space for landing: a late release or low tanks can still mean a hard one. Fly, Boost or any flight control overrides the landing help.

In the air, hold a control to keep rotating and let go to stop. Pick how the phone steers in flight under **Settings → Flight** in the mobile game, or **More → Settings → Roadster flight controls** in the controller:

| Mode | How it works |
| --- | --- |
| Stick · Absolute (default) | Bank the phone to roll. A stick beside the throttle controls pitch and yaw. |
| Stick · Relative | The same stick. The way you hold the phone at takeoff is level. |
| Full IMU | Tilt, turn and bank the phone for all three axes. |
| Keyboard | W/S pitch, A/D roll, Q/E yaw. |

### Stunts

Choose **Free Drive** on the **Roadster playground**. Hold Shift with the key to line up, let the car settle, release Shift and press the key again.

| Key | Stunt |
| --- | --- |
| U | jump over the five parked cars |
| K | kickflip over them |
| Y | climb the ramp and roll out of the overhang |
| F | launch to 60 mph on four rear jets |

The jump, kickflip and launch also work from a standstill on any level ground with enough room, without Shift. The jump, kickflip and ramp need the tanks at least 95% full. Leave the fans on Auto or On for the ramp. Braking cancels a run-up.

### Flight lab

On desktop, press **F2** in the Roadster to see what the jets are doing, and **F3** to change tab.

- **Thrusters:** the force from each nozzle. Click one to see how it turns the car.
- **Feedback:** height, lift and rotation. Hold Backspace to rewind and P to resume.
- **Tune:** change lift, rotation and landing help while you fly.
- **Pressure:** how thrust falls as the tanks empty.

## Rain

Pick **Rain** under **Lighting** in Settings. Brake earlier and be gentle on the throttle. Wet asphalt has 82% of its dry grip and painted kerbs have 70% of what dry asphalt has. The AI and the racing line adjust too.

For the best view, switch to the cockpit and watch the drops and the wiper. There is also a separate [desktop rain demo](BUILDING.md#rain-demo).

## Split screen

On desktop, up to four phones can share one computer, each with its own car.

1. Pair the first phone.
2. Click **Phone** at the top of the menu, or pause, and choose **Add a player**.
3. Scan the same code with the next phone.

**Choosing cars:** on the **Car** screen everyone gets their own part of the screen and picks a car, paint, rims and brakes with their own phone's arrows. Press **Select** on **Ready** when you are done, and **Back** to change your mind. Once everyone is ready, player 1 picks the track and mode. Each player's choices are kept for next time. Two players in the same car share its tuning, which player 1 sets with **Tune**. To change cars later, go back to **Car** in the menu.

New players join a free drive at once and a race at its next start. **Settings → Split screen** sets the layout. Rewind is off while several people play. **F4** opens a panel to try layouts without phones.

## Settings and HUD layout

**Graphics (desktop):** **Auto** aims for 60 FPS: it lowers quality during a race that keeps missing it, and raises quality, up to Ultra RT, in the garage after a race with room to spare. Pick a preset to keep it fixed. If Auto stays under 60 at Low, lower the resolution. For a sharper picture without a higher preset, set **3D resolution** to **Native** (on RTX cards, **Upscaling** to **Native TAA**).

| Option | What you need |
| --- | --- |
| Ultra RT | A Vulkan graphics card with ray tracing. Adds ray-traced reflections. |
| Path | The same, and a lot more power. Light bounces several times; thin highlights can shimmer. **Auto** never picks it. |
| DLSS | An NVIDIA RTX card on Linux or Windows |
| Metal ray tracing | A Mac, iPhone or iPad that supports it. On by default; pauses in Low Power Mode or when hot. |

**HUD:** choose **Pause → Edit layout**. Drag a display to move it and drag its corner or use − / + to resize it. On touchscreens you can also move the pedals and buttons, and drag the top or bottom of a pedal bar to change where full input or zero begins. **Save** keeps your changes and **Reset all** restores the original layout. To arrange the extra free-drive displays on desktop, turn on F1 before pausing.
