# What you need to take Idol Dance Battle from prototype to store

The question was: *"Could you create it? If not, what do I need?"* The answer is both. This
repository is a working prototype: the whole game runs on PC in demo mode or with a webcam, and
the Android camera plugin is written. Turning it into a game people download, pay for and
compete in still needs people, devices, music rights and a few months. This page lists what's
missing, in the order it matters.

## 1. What's done and what isn't

| Area | Done | Still needed |
| --- | --- | --- |
| Gameplay loop, 4 modes, scoring, choreography generator | ✅ Tested by unit tests and automated play-throughs | Tuning with real players (the thresholds are educated guesses) |
| Body tracking on Android | ✅ Plugin compiled; a debug APK of the game exports with it (target SDK 36, arm64) | Test on 3–5 real phones, measure frame rate and latency |
| Tempo detection for imported songs | ✅ Works on synthetic beats | Test with 50+ real pop/K-pop/J-pop songs and fix the misses |
| Art and audio | Clean placeholder look, 5 original demo songs | Real visual identity (logo, idol characters/avatars, stage effects), UI sound effects, more songs |
| Music catalogue | Bring-your-own-music import | Licensed or commissioned songs (see section 4) |
| Sharing | ✅ Creator mode: camera picture + LIVE CAMERA badge + game name; ✅ built-in screen recorder (Android 10+) | Test the recorder on 3–5 phones (sound capture, frame rate with the camera on) |
| Player-made dances | ✅ Dance Maker: own choreography per song, camera-captured poses and dances, dances from videos, dance files to share, tap tempo, card speed | "From video" (switched off for now): decide on music rights, then try it on real phones; sharing dances online |
| Online | Offline challenge codes | Accounts, leaderboards, server-side score checks |
| iOS | – | A second camera plugin (Apple Vision or MediaPipe for iOS). The game code is shared |
| Store release | Export preset ready (target SDK 36, camera permission, arm64, native code supports 16 KB pages) | Release keystore, store listing, privacy policy ([draft](PRIVACY_POLICY.md) to complete), Data safety form, age rating questionnaire |

## 2. The next four weeks (cheapest, most important)

1. **Run it on real phones.** Follow the README's Android section: `./gradlew assemble`, then
   export from Godot. Try a budget, a mid-range and a high-end Android phone. Turn on
   **Settings → Show performance info** (or tap the screen with three fingers) and write down the
   FPS, the tracking rate and the "phone pose model" time. Aim for tracking of 20/s or more. If a
   phone can't manage that, build with `poseModel=lite`. Also check that the skeleton keeps up
   with fast moves.
2. **Play-test with 10–20 people** of different heights and ages, in living rooms with normal
   lighting. Watch where they fail: is it framing (feet out of shot), the hints, timing, or a
   pose that is too hard? Tune `PERFECT_ANGLE`, `ZERO_ANGLE` and the grade thresholds.
3. **Film it.** A 30-second clip of real people battling, with the skeleton overlay, is worth more
   than any document when you talk to investors and when you post on TikTok (see the other docs).
4. **Keep the validators green**: `python3 tools/validate_project.py --godot … --tests --smoke`.

## 3. Team

A realistic small team for a soft launch. One person can cover several roles at the start.

| Role | Why | When |
| --- | --- | --- |
| Godot gameplay developer | Features, UI, polish, online modes | Now |
| Android / mobile ML developer | Camera plugin, performance on cheap phones, iOS plugin later | Now (part-time is fine) |
| 2D/UI artist + motion designer | Identity, idol avatars, stage effects, store art | Now |
| Choreographer / dancer | Designs poses that look great and feel like K-pop/J-pop routines; records official charts | Before beta |
| Producer / business developer | Music licensing, label and brand deals, publisher talks | Now |
| QA on many devices | Android fragmentation is the main technical risk | Beta |
| Community / content creator | TikTok/Shorts, Discord, creator partnerships | 3 months before launch |
| Lawyer (on demand) | Music contracts, privacy policy, prize-competition rules | Before beta and before any tournament |

**Rough size (my estimate, to be checked against local salaries):** 3–5 people for about 6–9
months to reach a soft launch in one or two countries. Multiply the person-months by your local
rates for the budget. Add test phones, music licences (the biggest unknown) and marketing.
Fixed costs that are known: the Google Play developer account is a one-time US$25 fee, and the
Apple Developer Program (for iOS) is US$99 a year.

## 4. Music licensing

This decides your business model more than anything else. Playing a song in a game, and letting
players share videos with it, needs rights to the **recording** (usually the label) and to the
**composition** (publishers/collecting societies), per country.

Options, from cheapest to most expensive:

1. **Bring your own music** (already built): players import songs from their own phone. You
   don't distribute any music. Get legal advice on sharing features, and don't let the game
   upload or broadcast the imported song. The built-in recorder already leaves the sound of
   imported songs out of its videos.
2. **Commissioned original idol-pop tracks**: you own them, they're cheap compared to hits, and
   they're safe for TikTok/Shorts and ads. An original "theme song" with a signature dance can
   become the game's identity.
3. **Indie and rising K-pop/J-pop artists**: many want exposure. Offer a "featured song + official
   dance challenge" slot. Labels already pay for dance-challenge promotion on social media, so
   pitch the game as a **promotion channel**, not just a licence buyer.
4. **Major-label hits**: big advances and revenue shares, negotiated per territory. Only
   realistic after you have traction or a publisher.

Until a song is licensed, it must not appear in the game, the store listing, trailers or ads.

**Streaming services don't solve this.** YouTube's developer policies forbid separating the audio
from a video (which the game would need to sync the dance), Spotify's developer policy forbids
games and syncing music to visual media, and YouTube Music has no public API. A licensed in-app
music service built for apps, or direct deals as above, are the legal routes.

### The Otomusu songs

[Otomusu's terms](https://otomusu.com/en/license/) (read on 23 December 2026) allow its music in games and
apps you sell, with no credit needed. They also allow videos on YouTube, TikTok and similar, monetized
ones included, so the built-in recorder keeps their sound; clips made by players aren't mentioned. They forbid sharing the files themselves, uploading the
songs to Spotify and similar, and registering them with Content ID. The songs are made with generative
AI tools, and the terms can change, so keep a dated copy of that page with your release.

### Ads and tips

The Watch Ads button plays a rewarded ad from Google AdMob and gives gold pose cards for 3 dances. **Debug
builds use Google's test IDs** (test ads, no income). **Release builds use the game's own AdMob IDs** (real
ads). Never watch or tap ads in a release build yourself: that can close the account.

Before a release build is published:

1. **AdMob account and rewarded ad unit**: done, the IDs are in `android_plugin/gradle.properties`. Check that the
   app in AdMob is an Android app with the package `com.idoldancebattle.game`.
2. **Consent message** in AdMob → Privacy & messaging (European regulations). Do this first: without a
   message, Google's library can allow ads in the EEA, the UK and Switzerland without asking for consent.
3. **Privacy policy** ([draft](PRIVACY_POLICY.md), [Spanish](PRIVACY_POLICY_ES.md)): fill in the brackets, have it
   checked, publish it on a web page, and link it in AdMob, the store and itch.io. Samsung Galaxy Store
   [also wants it shown inside the app](https://developer.samsung.com/galaxy-store/distribution-guide.html), so
   the game needs a link to it once it has an address.
4. **Decide about age.** The game doesn't ask how old the player is; every ad request is marked "teen" (not
   personalized) and rated PG or lower. Ask the lawyer if that is enough for the countries you publish in.
5. **Release key.** Create it and keep a backup (see [BUILD_FOR_ANDROID.md](BUILD_FOR_ANDROID.md)).
6. **Store listing** in a store AdMob supports, then link it in AdMob and wait for its review. itch.io isn't one:
   [an app that is only there gets limited ads](https://support.google.com/admob/answer/9989980?hl=en).
   Google Play, Samsung Galaxy Store, Amazon Appstore, OPPO, VIVO and Xiaomi GetApps are. The listing must
   say that the app contains ads and what data it shares.
7. **`app-ads.txt`** on your website, only if you publish on Google Play or the App Store: [apps listed
   only in other stores don't need it for now](https://support.google.com/admob/answer/14538460?hl=en).

Rules to keep in mind:

- **Keep the note's wording neutral.** Google's ad policies don't let apps ask people to view or click
  ads, and name "support us" as an example of forbidden wording, even next to rewarded ads. The
  note in the main menu only says that ads play if the player chooses to. Keep "support", "help"
  and "please" away from anything about ads, in every language.
- **Keep the reward.** Except for rewarded ads, [AdMob](https://support.google.com/admob/answer/48182) doesn't
  let apps ask people to view ads, so this button can't offer an ad without one.
- **Keep the offer honest.** The player must be told what they get before the ad, must get it (something
  inside the game, never money) and must be able to skip the ad. If you change the reward, change
  the offer's text in all six languages too.
- Read [AdMob's policy](https://support.google.com/admob/answer/48182) and
  [the rules for rewarded ads](https://support.google.com/admob/answer/7313578) first: breaking them can
  close the account.
- **Ask Google about the Ko-fi link.** Google Play's
  [Payments policy](https://support.google.com/googleplay/android-developer/answer/9858738) restricts
  leading players to other ways to pay. We found no clear statement about tips for the developer, so
  ask Play support, or leave the link out of the Play Store version.
- Ads shown to children have stricter rules, and the store's Data safety form must list what the ad library
  collects (see section 5).

## 5. Privacy, safety and minors

Dance games attract teenagers and kids, and the camera is involved, so get this right early:

- **Camera frames never leave the phone.** Tracking runs on the device, and only 16 body points
  reach the game. Face and finger points are discarded. Replays store points, not video. Videos picked in
  Dance Maker are read on the phone and never uploaded; exported dance files hold body points only. Say this
  plainly in the privacy policy and the store's Data safety form; it's a selling point.
- **The camera view is display-only.** Faint and Creator mode draw the camera picture on screen;
  the game doesn't save or upload it. The results screen's best-move photo stays in memory.
  The built-in recorder (or the phone's own) saves videos to the gallery only, so posting is the
  player's choice. It needs RECORD_AUDIO to capture the game's sound: say in the privacy policy
  and Data safety form that the microphone isn't used and nothing is uploaded. In the
  app and the store listing, remind players to get permission before recording or posting other
  people, and a parent's consent for children.
- **But disclose MediaPipe's usage statistics.** MediaPipe Tasks (0.10.35) reports to Google the
  app's package name and version, MediaPipe version, task type, and frame counts and latencies
  (no images, no landmarks), through Google's `datatransport` library. That library also adds the
  INTERNET and ACCESS_NETWORK_STATE permissions to the app. It can't simply be removed: MediaPipe
  always creates this logger and has no setting to turn it off, so deleting the library would
  crash tracking. Either list it in the privacy policy and Data safety form ("app info and
  performance" collected by a third-party SDK), or have the Android developer build MediaPipe
  from source without remote logging and test that on devices.
- **Disclose the ad library too.** Once a player chooses to watch an ad, Google's ad library can collect the
  IP address (approximate location), app interactions, diagnostics and device identifiers, for advertising,
  analytics and fraud prevention ([Google's
  list](https://developers.google.com/admob/android/next-gen/privacy/play-data-disclosure)). It never gets
  camera pictures or body points from the game. The privacy policy draft covers this; the store's form must
  say it as well, and that the app contains ads.
- Ask for the camera permission only when the player starts dancing, with a one-line reason.
- If you target children (under 13 in the US, under 13–16 in the EU depending on the country),
  the rules get much stricter (Google Play Families policy, COPPA, GDPR). Most dance games rate
  themselves 12+/13+ and avoid child-directed design and ads.
- Add a "clear the area around you" screen and a health notice. Make sure fast moves don't need
  jumping on hard floors (tier 3 poses are balances and kicks, not jumps).

## 6. E-sports requirements

E-sports is a strong long-term angle, but it needs things a casual game doesn't:

| Need | Why | Building block already here |
| --- | --- | --- |
| Server-side score verification | Challenge codes have a checksum, but a modified app could fake a score | Replays (pose stream + chart) can be re-judged on a server with the same code |
| Anti-cheat for the camera | Someone could play a video of a pro dancer in front of the camera, or inject a fake camera feed | Creator mode's LIVE CAMERA badge (shows viewers real play, but it isn't proof), liveness checks (random "wave" prompts), device attestation (Play Integrity API), suspicious-perfection flags |
| Device fairness | Cameras, frame rates and model speed differ between phones | Use the same pose model in ranked play, a minimum frame rate, and approved devices for tournaments |
| Fixed official charts | Generated charts are fair but players want learnable routines | `Choreography.to_dict()` lets a choreographer save handmade charts |
| Tournament tools | Brackets, referees, a spectator view, a broadcast overlay | Skeleton rendering is already separate from the camera image |
| Rules and legal | Prize competitions are regulated differently in each country, and age limits apply | – |

Recommended path: casual → weekly online challenges with leaderboards → community tournaments
→ sponsored events. Don't promise e-sports prize money before verification and anti-cheat exist.

## 7. Suggested timeline

| Phase | Length | Goal |
| --- | --- | --- |
| Prototype | Done | Game loop, scoring, tools, Android plugin source |
| Device alpha | 2–4 weeks | Runs at a stable frame rate on 3–5 phones, tuned with 10–20 testers, first video |
| Closed beta | 2–3 months | Art pass, 10–20 songs (original + indie), online leaderboards, 100–500 testers, retention data |
| Soft launch | 3–6 months | 1–2 countries, monetisation test, TikTok/Shorts content engine running |
| Global launch | after | iOS, licensed hits, ranked play, first tournaments |

## 8. Ways to make money (to test in the beta)

- Song packs and artist packs (licensed music)
- Cosmetics: idol outfits and avatars, stages, skeleton trails and effects
- Season pass with weekly dance challenges
- Brand and label partnerships: sponsored songs or challenges (the label promotes a new release
  through the game)
- Fitness subscription later (minutes danced, calories, streaks)
- Rewarded ads the player chooses to watch (test version built in). Avoid ads during dancing: they break the flow and the camera session
