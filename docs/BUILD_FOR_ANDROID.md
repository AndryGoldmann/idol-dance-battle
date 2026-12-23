# How to build Idol Dance Battle for Android (step by step)

This guide takes you from "nothing installed" to "the game running on my phone". You don't need
to know programming. Follow the steps in order.

No computer? See [BUILD_ON_ANDROID.md](BUILD_ON_ANDROID.md) to build on an Android phone or
tablet with Godot's Android app.

**What you get at the end:** an **APK** file (an Android app installer, about 100 MB) that you
install on your phone.

**How long it takes:** about 1–2 hours the first time, mostly waiting for downloads. After that,
a new build takes 1–2 minutes.

## What you need

- [ ] A computer with Windows 10/11, macOS or Linux, and **at least 15 GB of free disk space**
- [ ] An internet connection (the first build downloads a lot)
- [ ] An Android phone with **Android 7.0 or newer** and a 64-bit processor (almost every phone
      from 2017 onwards)
      A mid-range phone is enough: a Samsung SM-A165M (MediaTek Helio G99, 7.6 GB RAM, Android 16)
      has had its camera tested with this game
- [ ] A USB cable for the phone (optional, but it makes installing easier)

You **don't** need to build the camera plugin: it's already built and included in the project
(`addons/idol_pose/bin/`).

### Words used in this guide

| Word | What it means |
| --- | --- |
| **Godot** | The game engine the game is made with. You open the project in it and export the app |
| **Export templates** | Extra Godot files needed to make apps for phones and other systems |
| **JDK (Java)** | A tool Android needs to build apps. You only install it; you never use it directly |
| **Android SDK** | Google's Android building tools. Android Studio installs them for you |
| **Gradle** | The program that puts the Android app together. Godot runs it for you |
| **APK** | The app file you install on the phone |

---

## Part 1: Install the tools (only once)

### Step 1. Download the project

On the GitHub page of the project, click **Code → Download ZIP**, then unzip it. (If you use
git: `git clone https://github.com/AndryGoldmann/idol-dance-battle.git`.)

Put the folder somewhere with a **short path and no special characters**, for example
`C:\Games\idol-dance-battle` on Windows. Long paths or accented letters can break the Android
build.

### Step 2. Install Godot 4.8

1. Go to <https://godotengine.org/download> and download **Godot 4.8, the standard version**
   (not the .NET version).
2. Unzip it and start Godot. There's nothing else to install.

### Step 3. Install Godot's export templates

1. In Godot's project list, click **Import**, choose the `project.godot` file in the project
   folder, and open it. The first import takes a minute.
2. In the top menu, click **Editor → Manage Export Templates…**.
3. Click **Download and Install**. Wait until it finishes (it's about 1 GB), then close the window.

> **Shortcut, new in Godot 4.8:** click **Project → Setup Android Build…** and follow the
> dialogs. Godot downloads and installs Java and the Android SDK for you (in its own folder)
> and adds the Android build template to the project. If that finishes without errors, **skip
> steps 4–7 and go to step 8**. If it fails (for example behind a company firewall), or you'd
> rather use Android Studio, do steps 4–7 by hand.

### Step 4. Install Java (JDK 17)

1. Go to <https://adoptium.net> and download **Temurin 17 (LTS)**. Make sure it's the **JDK**,
   not the JRE.
2. Install it with the default options.
3. Write down the folder it was installed in. It usually looks like this:

   | System | Typical JDK folder |
   | --- | --- |
   | Windows | `C:\Program Files\Eclipse Adoptium\jdk-17.0.xx-hotspot` |
   | macOS | `/Library/Java/JavaVirtualMachines/temurin-17.jdk/Contents/Home` |
   | Linux (`sudo apt install openjdk-17-jdk`) | `/usr/lib/jvm/java-17-openjdk-amd64` |

JDK 21 works too: the test APK of this project was built with it.

### Step 5. Install Android Studio (to get the Android SDK)

Android Studio is the easiest way to get Google's Android tools. You'll only use it once, to
download them.

1. Download it from <https://developer.android.com/studio> and install it. In the setup wizard,
   choose **Standard** and accept the licences.
2. On the welcome screen, click **More Actions → SDK Manager**.
3. In the **SDK Platforms** tab, tick **Android 16.0 ("Baklava")**, which is **API level 36**.
4. In the **SDK Tools** tab, tick **Show Package Details** (bottom right), then tick:
   - **Android SDK Build-Tools 36 → 36.1.0**
   - **Android SDK Command-line Tools (latest)**
   - **Android SDK Platform-Tools**
   - Optional: **NDK (Side by side) → 29.0.14206865**. Without it the build prints a harmless
     "unable to strip" warning.
5. Click **Apply** and wait for the downloads.
6. Write down the **Android SDK Location** shown at the top of the SDK Manager window:

   | System | Typical SDK folder |
   | --- | --- |
   | Windows | `C:\Users\<your name>\AppData\Local\Android\Sdk` |
   | macOS | `/Users/<your name>/Library/Android/sdk` |
   | Linux | `/home/<your name>/Android/Sdk` |

If a version in step 4 isn't listed, don't worry: the first build downloads missing pieces
by itself, as long as the licences were accepted.

### Step 6. Tell Godot where Java and the SDK are

1. In Godot, open **Editor → Editor Settings…**.
2. In the list on the left, go to **Export → Android**.
3. Set **Java SDK Path** to the JDK folder from step 4.
4. Set **Android SDK Path** to the SDK folder from step 5.
5. Close the window and **restart Godot**. On restart, Godot creates a "debug key" by itself.
   It signs your test builds, so you don't need to do anything else.

Tip: if both paths are already filled in, Godot found them by itself (from the `JAVA_HOME` and
`ANDROID_HOME` environment variables). Just check that they point to the right folders.

---

## Part 2: Build the app (every time you want a new APK)

### Step 7. Install the Android build template (once per project folder)

This game uses a camera plugin, so Godot must build the app with Gradle, and Gradle needs a
template inside the project.

1. In Godot, click **Project → Setup Android Build…** and follow the dialog.
2. A new `android` folder appears in the project. It's normal, and git ignores it.

Do this again if you download the project into a new folder or update Godot. Godot tells you
when it's needed.

### Download the Otomusu songs (once per project folder)

In Godot, open the **Project** menu → **Tools** → **Download the Otomusu songs**. Wait for the
message that lists three songs as "downloaded". You need internet for this.

If you skip it, the game still works, but those three songs aren't in its list.

### Step 8. Export the APK

1. Click **Project → Export…**.
2. On the left, select the **Android** preset. It's already set up for this game (Gradle build,
   camera permission, 64-bit, target API 36), so **don't change its settings**.
3. Click **Export Project…** at the bottom.
4. Choose where to save it and a file name, for example `idol-dance-battle.apk`.
5. Keep **Export With Debug** ticked, then click **Save**. Without it you get a release build with **real
   ads**, and watching your own real ads can close your AdMob account.
6. Wait. **The first export can take 10 minutes or more**, because Gradle downloads its tools.
   Later exports take 1–2 minutes.

When it's done, you have the APK file, about 100 MB.

---

## Part 3: Install it on your phone

### Option A: with a USB cable (recommended)

1. **Turn on Developer options** on the phone: open **Settings → About phone** and tap
   **Build number** 7 times. (On some brands it's under **Software information**.)
2. Open **Settings → System → Developer options** (on Samsung: **Settings → Developer
   options**) and turn on **USB debugging**.
3. Connect the phone to the computer. On the phone, tap **Allow** when it asks
   "Allow USB debugging?".
4. Install the APK with one of these:
   - **From Godot:** with the phone connected, click the **Remote Deploy** button in the top
     right of the Godot editor and choose your phone. Godot builds the app, installs it and
     starts it.
   - **From a terminal:** run `adb install -r` followed by the APK path. `adb` is in the SDK's
     `platform-tools` folder:

     ```bash
     # Windows (Command Prompt)
     "%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe" install -r C:\Games\idol-dance-battle.apk
     # macOS
     ~/Library/Android/sdk/platform-tools/adb install -r ~/Desktop/idol-dance-battle.apk
     # Linux
     ~/Android/Sdk/platform-tools/adb install -r ~/idol-dance-battle.apk
     ```

### Option B: without a cable

1. Copy the APK to the phone, for example with Google Drive or by connecting the phone as a
   USB drive.
2. On the phone, open the APK in the **Files** app.
3. Android asks to allow installing apps from this source: allow it, then tap **Install**.

### First launch

1. Open **Idol Dance Battle** and **allow camera access**.
2. Lean the phone against something at about hip height, step back **2–3 metres**, and check
   that your **whole body, including your feet**, is on screen.
3. To record videos for TikTok or YouTube Shorts, turn on **Settings → Camera view →
   Creator mode** and use the phone's screen recorder.

---

## If something goes wrong

| What you see | What to do |
| --- | --- |
| "Android build template is missing" | Do step 7 |
| "Java SDK path must be configured" or "Invalid Java SDK path" | Check step 6. The path must point to the **JDK** folder (the one that contains `bin`), not to a JRE |
| "Android SDK path must be configured" or "Invalid Android SDK path" | Check step 6. Use the exact **Android SDK Location** from Android Studio |
| "Debug keystore" error | Restart Godot after setting the Java path (step 6). It creates the debug key on start |
| The Gradle build fails | Make sure you're online and the project path is short (step 1). Scroll up in the error window to the **first** red line: it usually names a missing SDK piece. Install it in the SDK Manager (step 5) |
| "SDK licences not accepted" | Open the SDK Manager in Android Studio and install the listed packages (that accepts the licences), or run `sdkmanager --licenses` from the SDK's `cmdline-tools/latest/bin` folder |
| "App not installed" on the phone | Uninstall any older copy of the game first (a copy signed with a different key can't be replaced), and check the phone has free space |
| The game starts, but Settings says "Pose plugin not found" | The app was built without Gradle. In **Project → Export → Android**, make sure **Gradle Build → Use Gradle Build** is on, and that **Project → Project Settings → Plugins → IdolPose** is enabled |
| Body tracking is slow on an older phone | A developer can switch to the lighter pose model: set `poseModel=lite` in `android_plugin/gradle.properties` and rebuild the plugin (see the README) |

---

## Later: a release build for Google Play

> A release build shows **real ads**. Don't watch or tap them yourself. First finish the list in
> [WHAT_YOU_NEED.md](WHAT_YOU_NEED.md#ads-and-tips).

Test builds are signed with the automatic debug key. Google Play needs your own **release key**
and an **AAB** file instead of an APK.

1. **Create a release key once** (`keytool` is in the JDK's `bin` folder):

   ```bash
   keytool -genkeypair -v -keystore idol-release.keystore -alias idol -keyalg RSA -keysize 2048 -validity 10000
   ```

   **Back up this file and its password somewhere safe.** If you lose it, you can't publish
   updates with the same key. **Never put it in git** (`.gitignore` already blocks
   `*.keystore` files).
2. **Give Godot the key without saving the password in the project.** `export_presets.cfg` is
   committed to git, so don't type the password into the export window. Set these environment
   variables on your computer instead:
   - `GODOT_ANDROID_KEYSTORE_RELEASE_PATH`: full path to `idol-release.keystore`
   - `GODOT_ANDROID_KEYSTORE_RELEASE_USER`: `idol` (the alias)
   - `GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD`: your password
3. In **Project → Export → Android**, set **Gradle Build → Export Format** to **Export AAB**, and
   raise **Version → Code** by 1 for every upload (Play rejects a code it has already seen).
4. Click **Export Project…**, **untick Export With Debug**, and save the `.aab` file.
5. Upload it in the Google Play Console. The store checklist (privacy policy, Data safety form,
   age rating) is in [WHAT_YOU_NEED.md](WHAT_YOU_NEED.md).

---

## For developers: the same build from the command line

After steps 2–6 have been done once on the computer, these commands build without opening the
editor (useful for automation):

```bash
godot --headless --path . --install-android-build-template --export-debug "Android" builds/idol-dance-battle-debug.apk
godot --headless --path . --export-release "Android" builds/idol-dance-battle.aab
```

The release command needs the release key variables and **Export Format** set to **Export AAB**
(release steps 2 and 3). Godot refuses a file name that doesn't match the format: `.apk` for
APK, `.aab` for AAB.

Rebuild the camera plugin only if you change its Kotlin code in `android_plugin/`. The README's
"Building for Android" section shows how. Before committing changes, run the checks in
[VALIDATION.md](VALIDATION.md).

**16 KB memory pages.** Google Play only accepts apps whose native code (the
`lib/arm64-v8a/*.so` files in the APK) supports 16 KB memory pages. With Godot 4.8 and
MediaPipe 0.10.35 it all does. If you update MediaPipe or add a plugin with native code, check
an exported APK again with `python3 tools/validate_camera.py --apk your.apk`: warning C011 names
every library that isn't 16 KB aligned. Android Studio's **Build → Analyze APK…** flags them
too. `zipalign -c -P 16 -v 4` from build-tools 35+ only checks where the files sit inside the
APK, so it can pass even when a library isn't aligned.
