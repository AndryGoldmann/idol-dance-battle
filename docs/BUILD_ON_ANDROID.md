# How to build Idol Dance Battle on an Android phone or tablet (no computer)

This guide shows how to build the game **on an Android device**, using Godot's own Android
app, and then dance with **that device's camera**. You don't need a computer or programming
skills. Follow the steps in order.

> **Before you start**
>
> - Godot calls its Android app "early access", and building Android apps on Android (with
>   Gradle) has only been possible since Godot 4.6. These steps follow the official Godot 4.8
>   documentation and the source code of the two apps. The phone's camera has been tested with
>   this project on a real mid-range phone (see "Tested on" below). The full build on the phone
>   has not yet been confirmed end to end. If you get stuck, the computer route in
>   [BUILD_FOR_ANDROID.md](BUILD_FOR_ANDROID.md) is the fully tested one.
> - **The Play button inside the Godot app won't use your camera.** The body tracking is an
>   Android plugin that only goes into the **exported app**. Inside Godot, the game runs with
>   the demo dancer. To dance with the camera, export the app (Part 3) and install it.

## What you need

- [ ] An Android phone or tablet with **Android 7.0 or newer** and a 64-bit processor (almost
      every device from 2017 onwards; Chromebooks that run Android apps work too)
- [ ] **6 GB of RAM or more** (8 GB is safer): the build tool can use more than 4 GB of memory.
      Close other apps before building: the tested phone had about 3 GB of its 7.6 GB free with
      apps open
- [ ] **At least 6 GB of free storage**
- [ ] **Wi-Fi**: the first build downloads about 2 GB in total
- [ ] A **charger**: building is heavy work, so keep the device plugged in
- [ ] A camera on the device (the game uses the front, selfie camera by default)
- [ ] Optional: a Bluetooth keyboard and mouse, or a stylus. Godot's editor is designed for big
      screens, so a tablet, or a phone turned sideways, is much easier to use

**Tested on:** Samsung SM-A165M, MediaTek Helio G99 (8 cores), 7.6 GB RAM, Android 16 (API 36),
front camera 1080×1920 at 58 frames per second. Its camera worked without problems. A mid-range
phone like this meets the requirements above.

The camera plugin is already built and included in the project, so you don't have to compile
anything yourself.

### Words used in this guide

| Word | What it means |
| --- | --- |
| **Godot app** | The Godot game engine's editor as an Android app. You open the project and export the game with it |
| **GABE** | "Godot Android Build Environment", a free helper app from the Godot team. Godot calls it in the background to put the Android app together (with a tool called Gradle) |
| **Export templates** | Extra Godot files needed to make apps |
| **APK** | The app file that installs the game, about 100 MB |

---

## Part 1: Install the two apps (only once)

### Step 1. Install the Godot Editor app

1. Install Godot's official editor app from the
   [Google Play Store](https://play.google.com/store/apps/details?id=org.godotengine.editor.v4),
   or download the APK from <https://godotengine.org/download/android/>.
2. Open it. When it asks for **All files access**, allow it. (If you missed it: **Android
   Settings → Apps →** the Godot app **→ Permissions → Files → Allow management of all
   files**.) Without it, Godot can't open the project folder.
3. Check the version shown at the bottom of Godot's project list. This project is made for
   **Godot 4.8**. A newer Godot usually opens it fine, but everyone on the team should use the
   same version. To get exactly 4.8, uninstall the Play Store version and install
   `Godot_v4.8-stable_android_editor.apk` from
   <https://github.com/godotengine/godot/releases/tag/4.8-stable>.

### Step 2. Install GABE and its build tools

1. Install **Godot Android Build Environment** from the
   [Google Play Store](https://play.google.com/store/apps/details?id=org.godotengine.godot_gradle_build_environment),
   or download the APK (`gabe-android.apk`) from
   <https://github.com/godotengine/android-editor-buildenv-app/releases>.
2. Open it (its icon says **GABE**) and **allow notifications**. GABE needs them: during a
   build it shows a notification you must tap to give it access to the project folder.
3. In the bottom bar, open the **Rootfs** tab and tap **Install Rootfs**. It downloads about
   250 MB and unpacks it ("This may take several minutes"). Wait until it says
   **"Rootfs appears to be installed!"**.

That's all for GABE. You don't need to open it again: Godot uses it in the background.

---

## Part 2: Get the project and open it

### Step 3. Download the project

1. In the device's browser, open <https://github.com/AndryGoldmann/idol-dance-battle>.
2. Tap **Code → Download ZIP**. The file `idol-dance-battle-main.zip` is saved in
   **Downloads**.

(If you use git: install the [Termux](https://termux.dev/en/) app, run `termux-setup-storage`
once, then `pkg install git` and
`git clone https://github.com/AndryGoldmann/idol-dance-battle.git ~/storage/shared/Documents/idol-dance-battle`.
If git complains about "dubious ownership", run `git config --global --add safe.directory '*'`.)

### Step 4. Open the project in Godot

1. In Godot's project list, tap **Import**.
2. Choose the downloaded **`idol-dance-battle-main.zip`**. Godot can open ZIP files directly.
   (If you used git, choose the `project.godot` file in the project folder instead.)
3. For **Project Installation Path**, pick a folder in **Documents**, for example
   `Documents/idol-dance-battle`. Keep **Edit Now** ticked and confirm.
4. The first import takes a few minutes on a phone. Wait until the editor is ready.

If you prefer, you can unzip the file with the **Files** app first (tap the ZIP, then
**Extract**), move the folder to **Documents**, and import its `project.godot`.

### Step 5. Download Godot's export templates

1. In the top menu, tap **Editor → Manage Export Templates…**.
2. Tap **Download and Install** and wait (about 1 GB, so use Wi-Fi). Then close the window.

### Download the Otomusu songs (once per project folder)

In Godot, open the **Project** menu → **Tools** → **Download the Otomusu songs**. Wait for the
message that lists three songs as "downloaded". You need internet for this.

If you skip it, the game still works, but those three songs aren't in its list.

### Optional: try the game inside Godot

Tap the **Play** button (the triangle at the top right). The game starts with the **demo
dancer**, so you can check that everything opened correctly. Your camera isn't used here (see
"Before you start"). Tap the **Stop** button (the square) to return to the editor.

---

## Part 3: Build the app (every time you want a new APK)

### Step 6. Add the Android build template (once per project folder)

1. Tap **Project → Setup Android Build…** and follow the dialog. If the export templates are
   missing, it offers to download them.
2. A new `android` folder appears in the project. That's normal.

Do this again after updating the Godot app. Godot tells you when it's needed.

### Step 7. Export the APK

1. Tap **Project → Export…**.
2. Select the **Android** preset on the left. It's already set up for this game (Gradle build,
   camera permission, 64-bit, target API 36), so **don't change its settings**.
3. Tap **Export Project…**. Keep the suggested file name (`build/IdolDanceBattle.apk`, inside
   the project folder). If you change it, **keep it inside the project folder**: GABE can only
   reach that folder. Keep **Export With Debug** ticked, then confirm.
4. **Watch for GABE's notification: "Directory access required: Tap to grant access to the
   project directory".** Pull down the notification shade, tap it, and allow access to the
   project folder (select the project folder, then **Use this folder → Allow**). The build
   can't continue until you do this.
5. Wait, and keep Godot open. **The first build takes a long time** on a phone: it downloads
   the build tools and the libraries the camera plugin needs (CameraX and MediaPipe, several
   hundred MB). Later builds reuse those downloads and are much faster.

### Step 8. Install the game

When the export finishes, **Godot opens Android's installer by itself**.

1. If Android asks, allow **Install unknown apps** for the Godot app (or go to **Android
   Settings → Apps → Special app access → Install unknown apps →** the Godot app **→ Allow**).
2. Tap **Install**.

If the installer doesn't appear, open the **Files** app, go to the project folder, open
`build/IdolDanceBattle.apk` and install it from there.

---

## Part 4: Dance with the camera

1. **Close the Godot app**, so the game has all the memory and processor to itself.
2. Open **Idol Dance Battle** (its own icon in your app list) and **allow camera access**.
3. Lean the device against something at about hip height, step back **2–3 metres**, and check
   that your **whole body, including your feet**, is on screen.
4. To record videos for TikTok or YouTube Shorts: **Settings → Camera view → Creator mode**,
   then use the device's screen recorder (see the README's "Recording videos" section).

---

## After you change something

1. Make your change in Godot, then repeat **Step 7** and **Step 8**. The new version installs
   over the old one and keeps your settings.
2. Optional but recommended: run the project checks in **Termux** before sharing your change.
   They need only Python and take a few seconds:

   ```bash
   pkg install python
   cd ~/storage/shared/Documents/idol-dance-battle
   python tools/validate_project.py --no-engine
   ```

   The deeper checks (engine, unit tests, automated play-through) run automatically on GitHub
   every time a change is pushed. See [VALIDATION.md](VALIDATION.md).

---

## If something goes wrong

| What you see | What to do |
| --- | --- |
| Godot can't see the project folder or the ZIP | Give Godot **All files access** (step 1). On "Android Go" devices this permission doesn't exist: keep the project in **Documents** or **Downloads** |
| "Rootfs isn't installed. Install it in the Godot Gradle Build Environment app." | Do step 2 |
| The export seems stuck and nothing happens | Look for GABE's **"Directory access required"** notification and tap it (step 7). If it never appears, allow notifications for GABE in Android Settings |
| "Android build template is missing" | Do step 6 |
| The build stops or fails partway | Usually not enough memory or storage. Close other apps, restart the device, free up storage, check Wi-Fi and try again. If it keeps failing: in GABE, open the **Projects** tab, tap **Delete project cache**, and try once more. If it still fails, build on a computer ([BUILD_FOR_ANDROID.md](BUILD_FOR_ANDROID.md)) |
| "App not installed" | Uninstall the old copy of the game first. A copy built on another device or computer is signed with a different key and can't be replaced |
| The demo dancer plays instead of you, or Settings says "Pose plugin not found" | You're running the game with Godot's **Play** button. Export and install the app instead (Part 3). In an exported app, this means **Gradle Build** was off in the Android export preset |
| Random letters appear while typing in Godot (Samsung keyboard) | A known bug: use the [Gboard](https://play.google.com/store/apps/details?id=com.google.android.inputmethod.latin) keyboard instead |
| Godot is slow or closes by itself | Close other apps, keep the device plugged in, and restart Godot. Large-screen devices work best |

---

## Google Play release builds

Release builds for Google Play need a private release key, and its password must never be saved
in the project (the export settings file is shared on GitHub). Making and protecting that key is
much easier on a computer, so do release builds there: see "Later: a release build for Google
Play" in [BUILD_FOR_ANDROID.md](BUILD_FOR_ANDROID.md). That guide also covers Google Play's
16 KB memory-page rule for the game's native libraries.
