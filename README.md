# Idol Dance Battle

A full-body dance battle game for Android phones, built with **Godot 4.8**. You prop the phone
up, step back, and dance to the built-in songs (or audio files you have the rights to use). The
camera tracks your **arms, legs and feet** (no fingers, no face), the screen shows which pose to hit next and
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
| Android camera tracking plugin (CameraX + MediaPipe Pose, body landmarks only) | Done; the game installs and plays on a real phone (Samsung SM-A165M, Android 16) |
| PC webcam bridge (for development without a phone) | Done (`tools/pose_bridge.py`) |
| Creator mode: full camera picture, LIVE CAMERA badge and game logo, for screen-recorded TikTok/Shorts videos | Done; checked on PC with the bridge's test picture |
| Dance Maker: your own choreography for any song (library poses or poses captured with the camera, tap tempo, card speed) | Done, unit-tested, checked on PC |
| Dance files: import/export a dance's bones and cards (`.dance.json`), and put it on any song | Done, unit-tested |
| Dance from a video: bones + music out of an `.mp4` | PC tool (`tools/video_to_dance.py`) tested. The Android button (**From video**) is **switched off** for now and has not yet run on a real phone |
| Six languages: English, Spanish, Portuguese, Traditional Chinese (Taiwan), Japanese, Korean | Done; every screen checked in every language. Translations still need a read by native speakers |
| Delete imported songs (Song select → Delete song) | Done, unit-tested |
| **Watch Ads** button and tip link in the main menu | Plays a rewarded ad from Google AdMob for gold pose cards: a test ad in debug builds (works on a real phone), a real one in release builds. No release build published yet |
| Pose card size and speed settings | Done, unit-tested |
| Built-in screen recorder (Android 10+, saved to Movies/Idol Dance Battle; game sound only for songs with cleared rights) | Compiled into the plugin and the APK. **Not yet run on a real phone** |
| Validators for the project, scenes, scripts, camera plugin, bones, screen layout and the finished APK + CI | Done, self-tested |
| Original demo song (`assets/music/neon_hearts_128bpm.ogg`, generated, royalty-free) | Done |
| Three K-pop songs by Otomusu | Done; [download them into the project](#songs-by-otomusu) before building |

The docs folder answers the business questions:

- [docs/WHAT_YOU_NEED.md](docs/WHAT_YOU_NEED.md): what's still needed to ship (team, costs, music licensing, privacy, e-sports)
- [docs/PRIVACY_POLICY.md](docs/PRIVACY_POLICY.md): draft privacy policy ([Spanish](docs/PRIVACY_POLICY_ES.md))
- [docs/BUILD_FOR_ANDROID.md](docs/BUILD_FOR_ANDROID.md): step-by-step guide to building the game on a PC and installing it on an Android phone
- [docs/BUILD_ON_ANDROID.md](docs/BUILD_ON_ANDROID.md): step-by-step guide to building the game on an Android phone or tablet with Godot's Android app (no computer)
- [docs/INVESTOR_PITCH.md](docs/INVESTOR_PITCH.md): how to get stakeholders' attention and make the investment case
- [docs/MARKETING_SHORTS_TIKTOK.md](docs/MARKETING_SHORTS_TIKTOK.md): YouTube Shorts and TikTok plan
- [docs/GAME_DESIGN.md](docs/GAME_DESIGN.md): rules, scoring and modes
- [docs/VALIDATION.md](docs/VALIDATION.md): every check the validators run

## Differences with similars

Unlike **Just Dance Now**, **Idol Dance Battle** offers a more flexible alternative. You don't need a smart TV, and you can add audio files you have the rights to use. 
More differences in several important ways:

| Area | Just Dance Now | Idol Dance Battle |
|---|---|---|
| Controller | One phone held in the hand; uses motion and touch | Android/PC camera tracks the whole body: arms, legs, and feet |
| What it measures | Hand motion accuracy | Bone angles, timing, holds, limb accuracy, and combinations |
| Display | One shared screen/TV plus individual controller phones | Phone or PC acts as the game screen and camera device |
| Music | Official Ubisoft-licensed song catalogue | Built-in original and licensed tracks, plus audio files you have the rights to use |
| Choreography | Fixed, professionally choreographed routines | Generated charts plus custom Dance Maker choreography |
| Battle modes | Shared-party/phone-session scoring | Solo, CPU battle, local pass-the-phone battle, and challenge codes |
| Setup | Browser-based; no app download for the main experience | Godot Android app or PC demo |
| Monetization | Songs, subscriptions, or time-based access depending on availability | Nothing is charged today. Song packs with revenue share are planned for testing in the beta |
| Recording | Social/content sharing depends on the platform/device | Built-in Android screen recorder and Creator mode |

Just Dance Now is generally closer to a party rhythm game than to a body-tracking battle. Idol Dance Battle is currently the more customizable alternative, but it is also only a prototype and requires substantially more camera setup and testing.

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

## Languages

The game starts in the phone's language if it has it, otherwise in English. Change it in
**Settings → Language**. All texts are in [data/translations.json](data/translations.json): the
English text, then its translations. After editing it, run `python3 tools/validate_languages.py`; if it
reports missing characters, run `python3 tools/build_fonts.py` (the small Chinese, Japanese and
Korean fonts in `assets/fonts/` are cut from Google's Noto Sans, SIL Open Font License).

## Songs by Otomusu

| Song | Length | Tempo |
|---|---|---|
| The Neon Practice Room | 2:56 | 125 BPM |
| High-Fives Before the Stage | 2:38 | 124 BPM |
| Neon Lip Sync | 2:38 | 125 BPM |

Music: [Otomusu](https://otomusu.com/). Its [terms](https://otomusu.com/en/license/) allow the songs inside
games, also commercial ones, but not sharing the files themselves. So they are **not in this
repository**. To put them in your build, open the project in Godot (PC or phone) and choose
**Project → Tools → Download the Otomusu songs**, once per project folder. Without them the game
works and just doesn't list them. Don't upload the files to GitHub (`.gitignore` already skips them).

## Deleting songs

In **Solo Dance** (or any mode's song list), select a song you imported and tap **Delete song**. It
removes the game's copy, the dance you made for it and the list entry. Your own music file isn't
touched. The songs marked ★ come with the game and can't be deleted.

## Ads and tips

The main menu has a **Watch Ads** button, a short note and a link to
[ko-fi.com/andrygoldmann](https://ko-fi.com/andrygoldmann).

On Android, **Watch Ads** offers a rewarded video from Google AdMob: watch it to the end and your next 3
finished dances have **gold pose cards** (looks only, no extra points). Close it early and there is no
reward. Nothing is loaded or sent to the ad service before the player taps **Watch the ad** or **Ad
privacy choices**. Where the law requires consent (such as the EEA and the UK), Google's form appears first.

- **Debug builds show test ads, release builds real ones.** Both sets of IDs are in
  `android_plugin/gradle.properties`. Test only with debug builds: watching or tapping your own real ads can
  close the AdMob account. `validate_camera.py` (C012) fails if a test build has real IDs. See
  [docs/WHAT_YOU_NEED.md](docs/WHAT_YOU_NEED.md#ads-and-tips) before publishing a release build.
- All requests ask for non-personalized ads with Google's teen protections, rated PG or lower, and the app
  gives up the advertising ID permission.
- Ads can only appear from that button: `validate_scripts.py` (A011) fails if any other part of the game
  tries to show one.
- In debug builds, **Ad privacy choices** acts as if the phone were in Europe, so you can see the consent form.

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

To record, turn on **Settings → Record a video of my dance** (Android 10 and newer). When a song
starts, Android asks "Start recording?" (it asks every time; that's an Android rule). The game
records the screen and its own sound (never the microphone) until a few seconds into the results
screen, then saves the video to **Movies/Idol Dance Battle** in your gallery. A notification with
a **Stop** button shows while it records. You can also use the phone's own screen recorder
(Quick Settings → **Screen record**, with media sound). The game never uploads anything: posting
the video is up to you. Mind the
music rules in [docs/MARKETING_SHORTS_TIKTOK.md](docs/MARKETING_SHORTS_TIKTOK.md): commercial
songs get videos muted or claimed, while the built-in demo song is free to use in your videos.

### Which songs are recorded with sound

| Song | Video from the built-in recorder |
|---|---|
| Built-in songs (★) with `"record_sound": true` in [data/songs.json](data/songs.json): Neon Hearts and the Otomusu songs | Picture and sound |
| Songs you import | Picture only, no sound |

With recording on, the song list says so before you dance an imported song, and the results screen
says it again. To clear a new built-in song, add its `"license"` and `"record_sound": true`; a song without
that line is recorded silently. Only do it when you have written permission for videos and clips.
This rule covers the built-in recorder only: the phone's own screen recorder can still record any song.

![Creator mode: settings, dance stage and results](docs/images/creator_mode.png)

*The pictures above come from the PC webcam bridge's test picture, which is why the badge reads
TEST CAMERA. With a real camera it turns red and reads LIVE CAMERA.*

The other camera views are **Faint** (the default: a small, see-through picture behind the
skeleton) and **Off** (skeleton only).

## Dance Maker (make your own choreography)

**Main menu → Dance Maker** lets you build the dance for any song, including songs you imported:

1. Pick the song. Set its **Tempo (BPM)** and **First beat at** with the big − / + buttons (hold
   to go faster, or tap the number to type it). Or press **Play** and hit **Tap beat** along with
   the music a few times to measure them.
2. Move along the song with **Prev / Next** (every beat, half beats, every 2 or 4 beats) or the
   slider, and tap a pose picture to put it on that beat. While the song plays, tapping a pose
   places it on the nearest beat, so you can "play" your choreography live.
3. **Capture one pose**: after a 3-second countdown the camera records your own pose and adds it to
   the list as "My move 1", "My move 2"... It's scored like any other pose.
4. **Record my dance**: the song plays from the top while the camera records your whole dance; the
   game turns it into pose cards on the beats.
5. **Card speed** sets how fast the pose cards travel (and how early you see them).
6. **Save**, then **Dance it!** (or pick the song in Solo, VS CPU or Local Battle and turn on
   **Dance my Dance Maker chart**). Charts are saved on the phone, one per song.

### Import and export dances (bone tracking files)

- **Export dance** saves the pose cards *and* the recorded bones as one `name.dance.json` file.
  Send it to a friend or copy it to another device.
- **Import dance** puts such a file on the song that's open, your own imported music included. On
  the same song it plays 1:1; on another song the moves follow that song's beat.
- The music is never inside the file: everyone adds their own copy of a song.
- **Auto cards** makes the cards again from the recorded bones, using the beat step you chose.
  **Flip L/R** swaps left and right.

### Get a dance from an .mp4 video

- **On Android: From video (switched off for now).** The button is hidden because it copies the music
  out of any video, which doesn't fit a game with licensed music. To bring it back, set `ENABLED` to
  `true` in `scripts/platform/video_importer.gd`. How it works: pick a video of **one dancer, seen
  from head to toe**. The game reads the bones and the music, detects the tempo, adds the music as a
  new song and makes the pose cards. It can take a few minutes; keep the game open. Videos can be up
  to 10 minutes long.
- **On a PC:**
  ```bash
  pip install mediapipe opencv-python        # and install ffmpeg for the music
  python3 tools/video_to_dance.py my_dance.mp4
  ```
  It writes `my_dance.dance.json` and `my_dance.ogg`. Import the music in **Solo Dance → Import**,
  pick it in Dance Maker, then use **Import dance**.
- If the moves come out mirrored (many practice videos are flipped already), tap **Flip L/R**.
- Everything is processed on your device; the video isn't uploaded. Use videos you made or have
  permission to use: the choreography and the music in someone else's video belong to them.
- Fast spins, dark videos, cuts between cameras and several dancers confuse body tracking. Check
  the result with **Play** and fix single cards by hand.

Challenge codes only work with generated charts, so Dance Maker charts don't get one.

<img src="docs/images/dance_maker.png" alt="Dance Maker" width="360">

The pose cards' size and speed for every song are in **Settings → Pose card size / Pose card
speed** (a Dance Maker chart's own card speed wins over the setting).

### Why there's no "play from a YouTube link" or Spotify / YouTube Music option

- **YouTube links:** YouTube's developer policies don't allow apps to separate or extract the
  audio from a video. The game needs the audio itself (to detect the tempo and keep the cards in
  sync), so playing a link would mean doing exactly that. The only allowed way, the official
  embedded YouTube player, shows the video and gives the game no access to the sound.
- **Spotify:** Spotify's developer policy forbids games and syncing music to visual media. A
  dance game is both, so a Spotify connection would get the app's access revoked.
- **YouTube Music** has no public developer API at all.
- And connecting a streaming account doesn't license the music for a game anyway: that still
  takes deals with the labels and publishers (see
  [docs/WHAT_YOU_NEED.md](docs/WHAT_YOU_NEED.md#4-music-licensing)).

Safe options: import music files you own, use the built-in demo song, commission original songs,
or license songs (or a licensed in-app music service) for the game.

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
python3 tools/validate_scripts.py                     # code that would break inside the APK
python3 tools/validate_camera.py                      # game <-> camera plugin contract
python3 tools/validate_languages.py                   # translations, placeholders, fonts
python3 tools/validate_bones.py --godot /path/to/godot     # bone glitch tests
python3 tools/validate_screens.py --godot /path/to/godot   # every screen, size and language
python3 -m unittest discover -s tools/tests           # the validators' own tests
```

After exporting, check the finished APK too: add `--apk IdolDanceBattle.apk` to `validate_scripts.py`,
`validate_camera.py` and `validate_bones.py` (the last one runs the glitch tests on the scripts
inside the APK).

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
dropped when you leave. The built-in recorder only runs when you turn it on, asks Android's
permission every time, records the screen and the game's own sound (the RECORD_AUDIO permission
is needed for that, but the microphone is never used), and saves to your gallery without
uploading anything.
Two Google libraries in the app do send data to Google.

**Ads:** if the player chooses to watch an ad or opens the ad privacy choices, Google's ad library can
collect the IP address, taps and video views, crash and performance data, and device identifiers
([Google's list](https://developers.google.com/admob/android/next-gen/privacy/play-data-disclosure)). It
isn't started before that.

**Body tracking:** **MediaPipe Tasks (the pose library)
sends anonymous usage statistics to Google**: the app's package name and version, MediaPipe
version, task type, and frame counts and latencies. No images or landmarks are included. This
comes with Google's `datatransport` library, which also adds the INTERNET and ACCESS_NETWORK_STATE
permissions. Disclose both in your privacy policy (draft: [docs/PRIVACY_POLICY.md](docs/PRIVACY_POLICY.md)) and Play Data safety form, or plan to build
MediaPipe without it (see [docs/WHAT_YOU_NEED.md](docs/WHAT_YOU_NEED.md#5-privacy-safety-and-minors)).

## Licences to keep in mind

Godot (MIT), MediaPipe and its pose models (Apache 2.0), CameraX/AndroidX (Apache 2.0). The
demo track is an original song generated by `tools/generate_demo_track.py`, with no samples or
third-party audio. **Commercial songs are different**: shipping K-pop/J-pop hits needs licences from
the labels and publishers. See
[docs/WHAT_YOU_NEED.md](docs/WHAT_YOU_NEED.md#music-licensing).
