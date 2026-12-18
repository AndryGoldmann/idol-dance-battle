package com.idoldancebattle.pose

import android.util.Log
import org.godotengine.godot.Godot
import org.godotengine.godot.plugin.GodotPlugin
import org.godotengine.godot.plugin.SignalInfo
import org.godotengine.godot.plugin.UsedByGodot

/**
 * Godot singleton "IdolPose": full-body tracking from the phone camera.
 *
 * GDScript usage (see scripts/providers/android_pose_provider.gd):
 *   var p = Engine.get_singleton("IdolPose")
 *   p.startTracking(true, true)            # front camera, send preview frames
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
    }

    private val statusSignal = SignalInfo("tracking_status", String::class.java)
    private var tracker: PoseTracker? = null

    override fun getPluginName(): String = BuildConfig.GODOT_PLUGIN_NAME

    override fun getPluginSignals(): Set<SignalInfo> = setOf(statusSignal)

    /** Opens the camera and starts the pose model. Ask for CAMERA permission first. */
    @UsedByGodot
    fun startTracking(useFrontCamera: Boolean, sendPreview: Boolean) {
        val act = activity
        if (act == null) {
            emitStatus("Camera unavailable: no activity")
            return
        }
        act.runOnUiThread {
            tracker?.stop()
            tracker = PoseTracker(act, useFrontCamera, sendPreview, BuildConfig.POSE_MODEL_ASSET, ::emitStatus)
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

    /** Increments every time a new preview image is available. */
    @UsedByGodot
    fun getPreviewFrameId(): Int = tracker?.previewFrameId() ?: -1

    /** [width, height] of the preview image. */
    @UsedByGodot
    fun getPreviewSize(): IntArray = tracker?.previewSize() ?: IntArray(0)

    /** Small mirrored RGB8 camera image (width * height * 3 bytes) to draw behind the skeleton. */
    @UsedByGodot
    fun getPreviewFrame(): ByteArray = tracker?.previewFrame() ?: ByteArray(0)

    /** Average time (ms) from camera frame to pose; shown in the in-game performance overlay. */
    @UsedByGodot
    fun getProcessingMillis(): Float = tracker?.processingMillis ?: 0f

    override fun onMainPause() {
        tracker?.pause()
    }

    override fun onMainResume() {
        tracker?.resume()
    }

    override fun onMainDestroy() {
        tracker?.stop()
        tracker = null
    }

    private fun emitStatus(message: String) {
        Log.i(TAG, message)
        runOnRenderThread { emitSignal(statusSignal.name, message) }
    }
}
