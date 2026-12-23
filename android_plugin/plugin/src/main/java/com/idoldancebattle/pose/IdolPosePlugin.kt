package com.idoldancebattle.pose

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.media.projection.MediaProjectionManager
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import android.util.Log
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import java.io.File
import org.godotengine.godot.Godot
import org.godotengine.godot.plugin.GodotPlugin
import org.godotengine.godot.plugin.SignalInfo
import org.godotengine.godot.plugin.UsedByGodot
import org.json.JSONObject

/**
 * Godot singleton "IdolPose": full-body tracking from the phone camera.
 *
 * GDScript usage (see scripts/providers/android_pose_provider.gd):
 *   var p = Engine.get_singleton("IdolPose")
 *   p.startTracking(true, 480)             # front camera, 480 px wide camera image (0 = none)
 *   var packet: PackedFloat32Array = p.getLatestPose()
 *
 * Pose packet layout (50 floats): [t_seconds, aspect, (x, y, visibility) x 16 joints].
 * x/y are normalised to the upright image, x is mirrored ("mirror view").
 * Only body joints are sent: face and finger landmarks are discarded here.
 */
class IdolPosePlugin(godot: Godot) : GodotPlugin(godot) {

    companion object {
        private const val TAG = "IdolPose"

        /**
         * MediaPipe Pose landmark indices kept by the game, in Body.Joint order.
         * Body only: shoulders, elbows, wrists, hips, knees, ankles, heels, toes.
         * Must match MEDIAPIPE_INDEX in scripts/core/body.gd and BODY_LANDMARKS in
         * tools/pose_bridge.py (tools/validate_project.py checks this).
         */
        val BODY_LANDMARKS = intArrayOf(11, 12, 13, 14, 15, 16, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32)
        const val PACKET_HEADER = 2
        val PACKET_SIZE = PACKET_HEADER + BODY_LANDMARKS.size * 3

        private const val REQUEST_CAPTURE = 7301
        private const val REQUEST_AUDIO = 7303
        /** Recordings are scaled so the short side is at most this (keeps files small, encoders happy). */
        private const val RECORD_SHORT_SIDE = 720
    }

    private val statusSignal = SignalInfo("tracking_status", String::class.java)
    private val recorderSignal = SignalInfo("recorder_status", String::class.java, String::class.java)
    private var tracker: PoseTracker? = null
    private var pendingName = ""
    private var pendingAudio = true

    override fun getPluginName(): String = BuildConfig.GODOT_PLUGIN_NAME

    override fun getPluginSignals(): Set<SignalInfo> = setOf(statusSignal, recorderSignal, videoSignal, adSignal)

    // --- Dance videos ------------------------------------------------------------------

    private val videoSignal = SignalInfo("video_import", String::class.java, String::class.java)
    private var importer: VideoImporter? = null

    /**
     * Reads the bones and the music from a video (content:// address or file path) into outDir.
     * Results arrive as the "video_import" signal: "progress" (0..1), "done" (JSON with "bones",
     * "music" ("" if silent) and "frames"), "cancelled" or "error" (why).
     */
    @UsedByGodot
    fun importVideo(source: String, outDir: String) {
        val act = activity
        if (act == null || importer != null) {
            emitVideo("error", "The video importer is busy. Try again in a moment.")
            return
        }
        val uri = if (source.startsWith("content://")) Uri.parse(source) else Uri.fromFile(File(source))
        val job = VideoImporter(act.applicationContext, uri, File(outDir).also { it.mkdirs() }, BuildConfig.POSE_MODEL_ASSET) {
            emitVideo("progress", it.toString())
        }
        importer = job
        act.runOnUiThread { tracker?.pause() }  // The live camera would only slow the import down.
        Thread({
            var state = "done"
            val detail = try {
                job.run()
                JSONObject()
                    .put("bones", job.trackFile.absolutePath)
                    .put("music", if (job.hasMusic) job.wavFile.absolutePath else "")
                    .put("frames", job.framesWithBody)
                    .toString()
            } catch (e: VideoImporter.Cancelled) {
                job.deleteFiles()
                state = "cancelled"
                ""
            } catch (e: Throwable) {  // Includes OutOfMemoryError: tell the player instead of crashing.
                Log.e(TAG, "Video import failed", e)
                job.deleteFiles()
                state = "error"
                e.message ?: "This phone can't read that video"
            }
            importer = null  // Before the signal, so the game can start the next one right away.
            act.runOnUiThread { if (inForeground) tracker?.resume() }
            emitVideo(state, detail)
        }, "IdolVideoImport").start()
    }

    @UsedByGodot
    fun cancelVideoImport() {
        importer?.cancelled = true
    }

    /** File name the player sees for a content:// address ("" if unknown). */
    @UsedByGodot
    fun getDisplayName(source: String): String {
        val act = activity ?: return ""
        return try {
            act.contentResolver.query(Uri.parse(source), arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                if (it.moveToFirst()) it.getString(0) else null
            } ?: ""
        } catch (e: Exception) {
            ""
        }
    }

    private fun emitVideo(state: String, detail: String) {
        runOnRenderThread { emitSignal(videoSignal.name, state, detail) }
    }

    // --- Screen recorder (Android 10+) -------------------------------------------------

    @UsedByGodot
    fun isRecorderSupported(): Boolean = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q

    @UsedByGodot
    fun isRecording(): Boolean = RecorderService.running

    /**
     * Asks Android for permission to record the screen (every time: Android requires it), then
     * records into Movies/Idol Dance Battle/<name>.mp4. withAudio records the game's own sound.
     * Results arrive as the "recorder_status" signal: recording / saved / cancelled / error.
     */
    @UsedByGodot
    fun startRecording(name: String, withAudio: Boolean) {
        val act = activity ?: return
        if (!isRecorderSupported() || RecorderService.running) return
        pendingName = name
        pendingAudio = withAudio
        RecorderService.listener = { state, detail -> emitRecorder(state, detail) }
        act.runOnUiThread {
            val granted = ContextCompat.checkSelfPermission(act, Manifest.permission.RECORD_AUDIO) ==
                PackageManager.PERMISSION_GRANTED
            if (withAudio && !granted) {
                // Needed to capture the game's own sound (not the microphone).
                ActivityCompat.requestPermissions(act, arrayOf(Manifest.permission.RECORD_AUDIO), REQUEST_AUDIO)
            } else {
                askToCapture(act)
            }
        }
    }

    @UsedByGodot
    fun stopRecording() {
        val act = activity ?: return
        if (RecorderService.running) {
            act.startService(Intent(act, RecorderService::class.java).setAction(RecorderService.ACTION_STOP))
        }
    }

    private fun askToCapture(act: Activity) {
        val mpm = act.getSystemService(Activity.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
        act.startActivityForResult(mpm.createScreenCaptureIntent(), REQUEST_CAPTURE)
    }

    override fun onMainRequestPermissionsResult(requestCode: Int, permissions: Array<String>?, grantResults: IntArray?) {
        if (requestCode != REQUEST_AUDIO) return
        val act = activity ?: return
        pendingAudio = grantResults?.firstOrNull() == PackageManager.PERMISSION_GRANTED
        askToCapture(act)
    }

    override fun onMainActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != REQUEST_CAPTURE) return
        val act = activity ?: return
        if (resultCode != Activity.RESULT_OK || data == null) {
            emitRecorder("cancelled", "")
            return
        }
        val metrics = act.resources.displayMetrics
        val shortSide = minOf(metrics.widthPixels, metrics.heightPixels)
        val scale = minOf(1f, RECORD_SHORT_SIDE.toFloat() / shortSide)
        // Encoders want sizes in multiples of 16.
        val w = maxOf(16, (metrics.widthPixels * scale).toInt() / 16 * 16)
        val h = maxOf(16, (metrics.heightPixels * scale).toInt() / 16 * 16)
        val intent = Intent(act, RecorderService::class.java)
            .setAction(RecorderService.ACTION_START)
            .putExtra(RecorderService.EXTRA_RESULT_CODE, resultCode)
            .putExtra(RecorderService.EXTRA_RESULT_DATA, data)
            .putExtra(RecorderService.EXTRA_WIDTH, w)
            .putExtra(RecorderService.EXTRA_HEIGHT, h)
            .putExtra(RecorderService.EXTRA_DPI, metrics.densityDpi)
            .putExtra(RecorderService.EXTRA_NAME, pendingName)
            .putExtra(RecorderService.EXTRA_AUDIO, pendingAudio)
        ContextCompat.startForegroundService(act, intent)
    }

    private fun emitRecorder(state: String, detail: String) {
        Log.i(TAG, "recorder: $state $detail")
        runOnRenderThread { emitSignal(recorderSignal.name, state, detail) }
    }

    // --- Rewarded ads ------------------------------------------------------------------

    private val adSignal = SignalInfo("ad_status", String::class.java, String::class.java)
    private var ads: AdPlayer? = null

    /**
     * Shows one rewarded ad, after the consent prompt where the law requires one. Call it only when
     * the player has agreed to watch an ad. Results arrive as the "ad_status" signal (see AdPlayer).
     */
    @UsedByGodot
    fun showRewardedAd() = withAds { it.show() }

    /** Stops waiting for an ad that is still loading. */
    @UsedByGodot
    fun cancelAd() {
        activity?.runOnUiThread { ads?.cancel() }
    }

    /** Opens the ad privacy choices (consent), where the law gives the player any. */
    @UsedByGodot
    fun showAdPrivacyChoices() = withAds { it.showPrivacyChoices() }

    private fun withAds(action: (AdPlayer) -> Unit) {
        val act = activity ?: return emitAd("unavailable", "no activity")
        act.runOnUiThread { action(ads ?: AdPlayer(act, ::emitAd).also { ads = it }) }
    }

    private fun emitAd(state: String, detail: String) {
        Log.i(TAG, "ad: $state $detail")
        runOnRenderThread { emitSignal(adSignal.name, state, detail) }
    }

    /**
     * Opens the camera and starts the pose model. Ask for CAMERA permission first.
     * previewWidth: width of the camera image the game wants to draw (0 = no image).
     */
    @UsedByGodot
    fun startTracking(useFrontCamera: Boolean, previewWidth: Int) {
        val act = activity
        if (act == null) {
            emitStatus("Camera unavailable: no activity")
            return
        }
        act.runOnUiThread {
            tracker?.stop()
            tracker = PoseTracker(act, useFrontCamera, previewWidth, BuildConfig.POSE_MODEL_ASSET, ::emitStatus)
                .also { it.start() }
        }
    }

    @UsedByGodot
    fun stopTracking() {
        activity?.runOnUiThread {
            tracker?.stop()
            tracker = null
        }
    }

    /** Newest pose packet (see class doc), or an empty array before the first detection. */
    @UsedByGodot
    fun getLatestPose(): FloatArray = tracker?.latestPose() ?: FloatArray(0)

    @UsedByGodot
    fun isTracking(): Boolean = tracker?.isRunning() == true

    /** Changes the camera image width without restarting the camera (0 = stop sending images). */
    @UsedByGodot
    fun setPreviewWidth(width: Int) {
        tracker?.previewWidth = width.coerceAtLeast(0)
    }

    /** Increments every time a new preview image is available. */
    @UsedByGodot
    fun getPreviewFrameId(): Int = tracker?.previewFrameId() ?: -1

    /**
     * Newest camera image: RGBA8 (width * height * 4 bytes), upright, NOT mirrored.
     * Shown on screen only; it is never saved or sent anywhere. Call before getPreviewSize().
     */
    @UsedByGodot
    fun getPreviewFrame(): ByteArray = tracker?.previewFrame() ?: ByteArray(0)

    /** [width, height] of the image last returned by getPreviewFrame(). */
    @UsedByGodot
    fun getPreviewSize(): IntArray = tracker?.previewSize() ?: IntArray(0)

    /** Average time (ms) from camera frame to pose; shown in the in-game performance overlay. */
    @UsedByGodot
    fun getProcessingMillis(): Float = tracker?.processingMillis ?: 0f

    @Volatile private var inForeground = true

    override fun onMainPause() {
        inForeground = false
        ads?.inForeground = false
        tracker?.pause()
    }

    override fun onMainResume() {
        inForeground = true
        ads?.inForeground = true
        if (importer == null) tracker?.resume()
    }

    override fun onMainDestroy() {
        tracker?.stop()
        tracker = null
        cancelVideoImport()
        ads?.cancel()
        ads = null
        activity?.let { stopRecording() }
        RecorderService.listener = null
    }

    private fun emitStatus(message: String) {
        Log.i(TAG, message)
        runOnRenderThread { emitSignal(statusSignal.name, message) }
    }
}
