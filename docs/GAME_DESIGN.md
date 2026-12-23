# Game design: Idol Dance Battle

## Pitch in one line

A rhythm game where your whole body is the controller: hit the idol poses on the beat in front
of your phone's camera, and beat the CPU, your friends, or anyone who sends you a challenge code.

## A round, step by step

1. **Pick a song**: a built-in track, or any song file on the phone (*Import music file…*).
2. **Calibrate (a couple of seconds)**: prop the phone up, step back until the whole skeleton shows, and stand
   still. The game measures the camera's tilt so a crooked phone doesn't cost points. Hints
   such as "Step back: we can't see your feet" guide the player.
3. **Listen (imported songs only, 6–16 s)**: the game detects the tempo while the song plays,
   then builds the choreography.
4. **Dance**: pose cards slide from right to left into the **NOW** circle. Cards never cover each
   other: where moves come faster than the card speed setting leaves room for (Hard's bursts),
   they slide faster for that moment and still reach NOW on the beat. A translucent
   "ghost" of the next pose is drawn over your own skeleton about 1.6 s ahead, and each limb is
   coloured green → yellow → red by how close it is. The worst limb gets a text tip ("Raise
   left arm", "Right leg wider") and an arrow.
5. **Results**: grade S–D, counts, max combo, the limb to practise, the battle outcome, and a
   challenge code to share.

## What is tracked

Only 16 body points: shoulders, elbows, wrists, hips, knees, ankles, heels and toes. They become
11 bones: torso, upper arms, forearms, thighs, shins and feet. **Face and finger points are
discarded on the device** (they're not needed for dancing, and leaving them out makes privacy
easier). A validator check stops anyone adding them back by accident.

## Scoring

| Rule | Value |
| --- | --- |
| Bone accuracy | Full marks within 18°, smooth fall-off to zero at 75° |
| Pose accuracy | Weighted average of the bones the pose uses (forearms and feet weigh less), blended 50/50 with the **worst limb**, so one wrong arm costs the PERFECT |
| Timing window | From 0.5 s before to 0.3 s after the beat; full marks within ±0.12 s |
| Holds | The pose must be kept for 2 beats: half best moment, half average over the hold |
| Grades | PERFECT ≥ 82%, GREAT ≥ 64%, GOOD ≥ 42%, else MISS |
| Points | 1000 / 700 / 400 / 0, plus up to +50% combo bonus (reached at a 20-move combo) |
| Letter | S ≥ 90%, A ≥ 80%, B ≥ 65%, C ≥ 50% of the maximum score, else D |

Angles make the score independent of the player's height, distance from the phone and position
in the frame. A child and an adult doing the same pose score the same.

## Choreography

- 21 hand-designed base poses in `data/poses.json`, plus their mirror images (left/right
  swapped). Tier 1 is arms only, tier 2 adds lunges, squats and leans, and tier 3 adds kicks,
  knee lifts and balances.
- **Easy**: a pose every ~1.7 s, arm poses only. **Normal**: twice as often, with lunges and
  holds. **Hard**: double-time bursts inside each phrase and all tiers.
- Charts are built in 4-move phrases that repeat mirrored, with "chorus" repeats, so they feel
  like choreography rather than random poses, and the next pose is always within reach.
- **Deterministic**: song + difficulty + seed always give the same chart. That's the basis of
  fair battles, challenge codes and (later) online leaderboards.
- Imported songs: the tempo is detected on the device (bass-weighted onset detection +
  autocorrelation). When the detector isn't confident it falls back to 120 BPM. The player can
  correct the audio delay in Settings.

## Modes

| Mode | How it works |
| --- | --- |
| Solo Dance | Practise any song, any difficulty |
| VS CPU Idol | A virtual idol dances the same chart beside you. Skill 0–100% in Settings (default 60%, an A-grade dancer). Lower skill means later moves, wrong limbs and blanks. It's never random between attempts: it's the same rival every time |
| Local Battle | 2–4 players pass the phone and dance the same chart in turn. Highest score wins, with a standings table at the end |
| Challenge Code | Your result becomes a code such as `IDB-24T6-7N5N-…`. A friend who has the same song enters it and dances the exact same chart against your score. The code holds the song fingerprint, tempo, difficulty, seed and score, with a checksum against typos (it isn't tamper-proof: ranked play needs a server). Easy to paste in a TikTok caption |

## Fairness and e-sports readiness (already in the design)

- Same chart for everyone (seeded generator, song fingerprint check).
- Replays are recorded (pose stream at 15 fps + chart + result, compressed) so a disputed score
  can be re-judged. Server-side verification is a later step.
- Scoring is based on angles, so it doesn't depend on body size or room size.
- Camera tilt calibration: a slightly crooked phone doesn't cost points.
- **Creator mode** shows the player's camera picture behind the skeleton with a LIVE CAMERA badge
  that only appears while a real camera sends fresh pictures (never for the demo dancer or a test
  picture). It makes recorded videos believable. It isn't anti-cheat: a modified app or a fake
  camera feed could still fool it (see the e-sports requirements).

What's still needed for real competition is in
[WHAT_YOU_NEED.md](WHAT_YOU_NEED.md#e-sports-requirements).

## Ideas for the next versions (not built)

- Online challenge rooms and weekly leaderboards per song
- Handmade "official" choreography for licensed songs, recorded with a real dancer (Dance Maker,
  already built, is the tool for it; dances can be shared as `.dance.json` files)
- Two players at once on one camera (MediaPipe can track several people; scoring needs a split view)
- Trimming the built-in recorder's video to the best 15 s, with the challenge code on screen
  (the recorder itself is built: Settings → Record a video of my dance, Android 10+)
- Calories and streaks (fitness angle), costume/stage unlocks (monetisation)
