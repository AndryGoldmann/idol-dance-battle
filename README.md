# Idol Dance Battle

A full-body dance battle game for Android phones, built with **Godot 4.8**. You prop the phone
up, step back, and dance to pop, K-pop or J-pop (or any song you import). The camera tracks
your **arms, legs and feet** (no fingers, no face), the screen shows which pose to hit next and
how to fix each limb, and you score points against the CPU, friends, or a challenge code.
Think dance-mat games, but your whole body is the controller.

![Gameplay](docs/images/gameplay.png)
![Menus](docs/images/menus.png)

## What is in this repository

| Part | Status |
| --- | --- |
| Game (menus, dance stage, results, 4 modes) | Playable on PC in demo mode, verified with automated play-throughs |
| Pose scoring (bone angles, per-limb feedback, timing windows, combos, grades) | Done, unit-tested |
| Choreography generator (any song → fair, repeatable dance chart, 3 difficulties) | Done, unit-tested |
| Beat/tempo detection for imported songs | Done, unit-tested on synthetic tracks; needs testing on real music |
| Battle modes: Solo, VS CPU idol, Local battle (2–4 players, pass the phone), Challenge codes | Done |
| Android camera tracking plugin (CameraX + MediaPipe Pose, body landmarks only) | Compiled, and packaged into a debug APK of the game (target SDK 36, arm64). **Not yet run on a real phone** |
| PC webcam bridge (for development without a phone) | Done (`tools/pose_bridge.py`) |
| Creator mode: full camera picture, LIVE CAMERA badge and game logo, for screen-recorded TikTok/Shorts videos | Done; checked on PC with the bridge's test picture. **Not yet run on a real phone** |
| Project validators (`validate_project.py`, `validate_scenes.py`) + CI | Done, self-tested |
| Original demo song (`assets/music/neon_hearts_128bpm.ogg`, generated, royalty-free) | Done |

The docs folder answers the business questions:

- [docs/WHAT_YOU_NEED.md](docs/WHAT_YOU_NEED.md): what's still needed to ship (team, costs, music licensing, privacy, e-sports)
- [docs/BUILD_FOR_ANDROID.md](docs/BUILD_FOR_ANDROID.md): step-by-step guide to building the game on a PC and installing it on an Android phone
- [docs/BUILD_ON_ANDROID.md](docs/BUILD_ON_ANDROID.md): step-by-step guide to building the game on an Android phone or tablet with Godot's Android app (no computer)
- [docs/INVESTOR_PITCH.md](docs/INVESTOR_PITCH.md): how to get stakeholders' attention and make the investment case
- [docs/MARKETING_SHORTS_TIKTOK.md](docs/MARKETING_SHORTS_TIKTOK.md): YouTube Shorts and TikTok plan
- [docs/GAME_DESIGN.md](docs/GAME_DESIGN.md): rules, scoring and modes
- [docs/VALIDATION.md](docs/VALIDATION.md): every check the validators run

## Differences with similars

Unlike **Just Dance Go**, **Idol Dance Battle** offers a more flexible alternative. Connecting to a SmartTV won't be mandatory and you can use any music you want to add. 

## Quick start (PC, no phone needed)

1. Install [Godot 4.8](https://godotengine.org/download) (standard build, not .NET).
2. Open `project.godot` in Godot and press **F5**.
3. Without a camera the game runs in **demo mode**: a virtual dancer plays for you, so you can
   try every screen and mode.

To dance yourself with a PC webcam:

```bash
pip install mediapipe opencv-python
python3 tools/pose_bridge.py --show      # webcam → body tracking → game (UDP port 4242)
```

Leave **Settings → Body tracking** on *Auto*: the game switches from demo to your webcam as soon
as the bridge sends data. `python3 tools/pose_bridge.py --fake` sends a synthetic dancer if you
only want to test the connection. The bridge also sends the webcam picture for the camera view
(UDP port 4243, this computer only); `--preview-size 0` turns that off.

## Recording videos (Creator mode)

So that viewers can see you're really playing, turn on **Settings → Camera view → Creator mode**.
While you dance, the stage shows:

- your **full-colour camera picture** with the skeleton and target pose drawn over your body,
- a red **LIVE CAMERA** badge with a pulsing dot. It only appears while a real camera is sending
  fresh pictures. The demo dancer shows DEMO DANCER, and the PC bridge's `--fake` test picture
  shows TEST CAMERA, so a recording can't pass either off as real play,
- the **IDOL DANCE BATTLE** name, so viewers know which game it is.

On the results screen you get a **photo of your best move** next to your grade, plus "Danced live
on camera!" if a real camera was live for at least 90% of the song.

To record, use the phone's own screen recorder (on most Android phones: swipe down to Quick
Settings → **Screen record**, and choose to record media sound so the song is included). Then
trim the video and post it. The game itself never saves or uploads the camera picture. Mind the
music rules in [docs/MARKETING_SHORTS_TIKTOK.md](docs/MARKETING_SHORTS_TIKTOK.md): commercial
songs get videos muted or claimed, while the built-in demo song is free to use in your videos.

![Creator mode: settings, dance stage and results](docs/images/creator_mode.png)

*The pictures above come from the PC webcam bridge's test picture, which is why the badge reads
TEST CAMERA. With a real camera it turns red and reads LIVE CAMERA.*

The other camera views are **Faint** (the default: a small, see-through picture behind the
skeleton) and **Off** (skeleton only).

## Building for Android

**New to this? Follow [docs/BUILD_FOR_ANDROID.md](docs/BUILD_FOR_ANDROID.md)**: a step-by-step
guide from installing the tools to playing on your phone, with fixes for common errors. No
computer? [docs/BUILD_ON_ANDROID.md](docs/BUILD_ON_ANDROID.md) shows how to build on the phone
itself with Godot's Android app. The short version for developers:

You need a computer with Godot 4.8, **JDK 17+** and the **Android SDK** (installing Android
Studio is the easiest way to get it).

1. **The camera plugin is already built**: `addons/idol_pose/bin/IdolPose-*.aar` (CameraX +
   MediaPipe + the pose model). Rebuild it only after changing the Kotlin code in `android_plugin/`:
   ```bash
   cd android_plugin
   ./gradlew assemble          # Windows: gradlew.bat assemble
   ```
   This copies fresh `IdolPose-debug.aar` / `IdolPose-release.aar` into `addons/idol_pose/bin/`.
2. In Godot: **Project → Setup Android Build…**. Godot 4.8 can download Java and the Android SDK
   for you there; or set the Java SDK and Android SDK paths yourself in **Editor → Editor
   Settings → Export → Android**.
3. **Project → Export → Android**. The preset is ready: Gradle build on, camera permission on,
   arm64, target SDK 36 (required by Google Play for new apps and updates since 31 Aug 2026).
   Create a release keystore for store builds, and keep the keystore and its passwords out of
   git (use the `GODOT_ANDROID_KEYSTORE_RELEASE_*` environment variables).
4. Install the APK on a phone, allow camera access, prop the phone up about 2–3 m away, and check
   that the calibration screen shows your whole body.

`gradle.properties` → `poseModel=lite|full|heavy` picks the speed/accuracy trade-off.
`full` is the default; use `lite` on low-end phones.

## Checking the project (do this before every commit)

```bash
python3 tools/validate_project.py                     # static checks, ~1 s, no Godot needed
python3 tools/validate_project.py --godot /path/to/godot --tests --smoke   # + engine, unit tests, play-through
python3 -m unittest discover -s tools/tests           # the validators' own tests
```

The same checks run on GitHub for every push (`.github/workflows/validate.yml`). See
[docs/VALIDATION.md](docs/VALIDATION.md) for the full list of checks and how to add your own rules.

Other useful commands:

```bash
godot --headless --path . -s res://tests/run_tests.gd                 # unit tests only
godot --headless --path . -- --smoke-test --smoke-speed=8             # automated play-through
godot --path . -s res://tools/capture_screens.gd -- --out=/abs/dir    # menu screenshots
godot --path . -- --smoke-test --capture-dir=/abs/dir                 # gameplay screenshots
```

## How it works (short version)

1. **Camera → 16 body points.** MediaPipe Pose finds 33 landmarks; we keep only shoulders,
   elbows, wrists, hips, knees, ankles, heels and toes. Face and finger points are discarded on
   the device and never reach the game. The same list is used by the Android plugin, the PC
   bridge and the game; a validator check fails if the three lists ever differ.
2. **Points → 11 bone angles** (torso, upper arms, forearms, thighs, shins, feet), smoothed with
   a One Euro filter. Angles don't depend on height, distance or phone position.
3. **Angles → score.** Each move in the chart is a target pose. Each limb is compared within
   18° (full marks) to 75° (zero), and the worst limb counts for half, so one wrong arm costs the
   PERFECT. Timing windows, combos and grades follow rhythm-game conventions.
4. **Song → chart.** For an imported song, the game listens to the first seconds, detects the
   tempo and generates a choreography from a seed. The same song, difficulty and seed always
   give the same dance, which is what makes battles and challenge codes fair.

## Project layout

```
autoload/            GameState (modes, songs, settings, sessions), PoseService (picks the camera source)
scenes/              main menu, song select, battle setup, settings, dance stage, results
scripts/core/        body model, pose matching, judge, chart generator, beat detector, challenge codes
scripts/providers/   pose sources: Android camera, UDP webcam bridge, simulated dancer
scripts/ui/          skeleton drawing, move lane, stage lights
data/                poses.json (21 base poses + mirrors), songs.json (built-in songs)
addons/idol_pose/    Godot export plugin that adds the Android AAR + dependencies
android_plugin/      Kotlin source of the camera/pose plugin (Gradle project)
tests/               GDScript unit tests (run inside Godot)
tools/               validators, engine check, PC webcam bridge, demo-track generator, screenshots
```

## Privacy note

Camera images and body points stay on the phone. The camera view (Faint or Creator mode) only
draws the picture on screen; the best-move photo on the results screen is kept in memory and
dropped when you leave. Screen recordings are made by the phone's recorder, not by the game.
However, **MediaPipe Tasks (the pose library)
sends anonymous usage statistics to Google**: the app's package name and version, MediaPipe
version, task type, and frame counts and latencies. No images or landmarks are included. This
comes with Google's `datatransport` library, which also adds the INTERNET permission. Disclose it
in your privacy policy and Play Data safety form, or plan to build MediaPipe without it (see
[docs/WHAT_YOU_NEED.md](docs/WHAT_YOU_NEED.md#5-privacy-safety-and-minors)).

## Licences to keep in mind

Godot (MIT), MediaPipe and its pose models (Apache 2.0), CameraX/AndroidX (Apache 2.0). The
demo track is generated by `tools/generate_demo_track.py` and is fair-use. **Commercial songs are
not**: shipping K-pop/J-pop hits needs licences from the labels and publishers. See
[docs/WHAT_YOU_NEED.md](docs/WHAT_YOU_NEED.md#music-licensing).
