package com.idoldancebattle.pose

import android.app.Activity
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Matrix
import android.os.SystemClock
import android.util.Size
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.resolutionselector.AspectRatioStrategy
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import com.google.mediapipe.framework.image.BitmapImageBuilder
import com.google.mediapipe.tasks.core.BaseOptions
import com.google.mediapipe.tasks.core.Delegate
import com.google.mediapipe.tasks.vision.core.RunningMode
import com.google.mediapipe.tasks.vision.poselandmarker.PoseLandmarker
import com.google.mediapipe.tasks.vision.poselandmarker.PoseLandmarkerResult
import java.nio.ByteBuffer
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicReference

/**
 * Camera + pose model pipeline. Runs on its own thread; Godot polls the newest result.
 *
 * Frames come from CameraX ImageAnalysis (640x480, newest frame only), are rotated upright,
 * then MediaPipe Pose Landmarker (VIDEO mode, one person) finds the body. The image is NOT
 * mirrored before detection so MediaPipe's left/right labels stay anatomically correct; the
 * x coordinate is mirrored afterwards so the player's left appears on screen left.
 *
 * Optionally it also hands the camera image to the game ("camera view"): RGBA8, upright and NOT
 * mirrored (the game flips it when drawing), scaled down to the width the game asked for.
 * Wide frames (Creator mode) are sent every camera frame; small ones every other frame.
 *
 * Has its own LifecycleOwner so the camera can be paused/resumed independently of the activity.
 */
class PoseTracker(
    private val activity: Activity,
    private val useFrontCamera: Boolean,
    previewWidth: Int,
    private val modelAsset: String,
    private val onStatus: (String) -> Unit,
) : LifecycleOwner {

    companion object {
        private const val MIN_CONFIDENCE = 0.5f

        /** Requested widths at or above this are sent every frame (smooth video for recordings). */
        private const val FULL_RATE_WIDTH = 360

        /** Frames are written into a small pool instead of a new 1 MB array per frame. */
        private const val POOL_SIZE = 3

        /** The pose model for one person. GPU is much faster on most phones; falls back to CPU. */
        fun createLandmarker(context: Context, modelAsset: String, onStatus: (String) -> Unit): PoseLandmarker? {
            for (delegate in listOf(Delegate.GPU, Delegate.CPU)) {
                try {
                    val base = BaseOptions.builder()
                        .setModelAssetPath(modelAsset)
                        .setDelegate(delegate)
                        .build()
                    val options = PoseLandmarker.PoseLandmarkerOptions.builder()
                        .setBaseOptions(base)
                        .setRunningMode(RunningMode.VIDEO)
                        .setNumPoses(1)
                        .setMinPoseDetectionConfidence(MIN_CONFIDENCE)
                        .setMinPosePresenceConfidence(MIN_CONFIDENCE)
                        .setMinTrackingConfidence(MIN_CONFIDENCE)
                        .build()
                    val landmarker = PoseLandmarker.createFromOptions(context, options)
                    onStatus("Pose model ready ($delegate)")
                    return landmarker
                } catch (e: Exception) {
                    onStatus("Pose model failed on $delegate: ${e.message}")
                }
            }
            return null
        }

        /** Pose packet for the game. The ONLY place where x is mirrored (camera and video alike). */
        fun toPacket(result: PoseLandmarkerResult, width: Int, height: Int, seconds: Float): FloatArray {
            val out = FloatArray(IdolPosePlugin.PACKET_SIZE)
            out[0] = seconds
            out[1] = width.toFloat() / height.toFloat()
            val people = result.landmarks()
            if (people.isNotEmpty()) {
                val landmarks = people[0]
                IdolPosePlugin.BODY_LANDMARKS.forEachIndexed { joint, index ->
                    val lm = landmarks[index]
                    val base = IdolPosePlugin.PACKET_HEADER + joint * 3
                    out[base] = 1f - lm.x()  // Mirror view.
                    out[base + 1] = lm.y()
                    out[base + 2] = lm.visibility().orElse(0f)
                }
            }
            // With nobody in view every visibility stays 0, so the game shows "step into view".
            return out
        }
    }

    private val lifecycleRegistry = LifecycleRegistry(this)
    override val lifecycle: Lifecycle get() = lifecycleRegistry

    private val executor: ExecutorService = Executors.newSingleThreadExecutor()
    private var landmarker: PoseLandmarker? = null
    private var cameraProvider: ProcessCameraProvider? = null
    private val latest = AtomicReference(FloatArray(0))
    private val startNanos = SystemClock.elapsedRealtimeNanos()
    private var lastTimestampMs = 0L
    private var frameCount = 0

    /** Width of the camera image the game wants; 0 = none. Changeable while running. */
    @Volatile var previewWidth: Int = previewWidth.coerceAtLeast(0)

    // Pool slots. "current" is the newest finished frame; "lent" is the one last returned to
    // Godot (it may still be copying it). The camera thread only writes a slot that is neither,
    // and only the camera thread changes "current", so a frame is never overwritten mid-read.
    private val previewLock = Any()
    private val slotBytes = Array(POOL_SIZE) { ByteArray(0) }
    private val slotWidth = IntArray(POOL_SIZE)
    private val slotHeight = IntArray(POOL_SIZE)
    private var currentSlot = -1
    private var lentSlot = -1

    @Volatile private var previewId = 0
    @Volatile private var running = false

    /** Call on the main thread. */
    fun start() {
        lifecycleRegistry.currentState = Lifecycle.State.CREATED
        running = true
        executor.execute { landmarker = createLandmarker(activity, modelAsset, onStatus) }
        val future = ProcessCameraProvider.getInstance(activity)
        future.addListener({
            try {
                cameraProvider = future.get()
                bindCamera()
            } catch (e: Exception) {
                onStatus("Camera error: ${e.message}")
            }
        }, ContextCompat.getMainExecutor(activity))
    }

    /** Call on the main thread. */
    fun stop() {
        running = false
        if (lifecycleRegistry.currentState != Lifecycle.State.INITIALIZED) {
            lifecycleRegistry.currentState = Lifecycle.State.DESTROYED
        }
        cameraProvider?.unbindAll()
        executor.execute {
            landmarker?.close()
            landmarker = null
        }
        executor.shutdown()
    }

    fun pause() {
        if (running) lifecycleRegistry.currentState = Lifecycle.State.CREATED
    }

    fun resume() {
        if (running && cameraProvider != null) lifecycleRegistry.currentState = Lifecycle.State.RESUMED
    }

    fun isRunning(): Boolean = running

    fun latestPose(): FloatArray = latest.get()

    fun previewFrameId(): Int = previewId

    /** Newest camera image (RGBA8, width * height * 4 bytes), or empty before the first one. */
    fun previewFrame(): ByteArray = synchronized(previewLock) {
        lentSlot = currentSlot
        if (currentSlot < 0) ByteArray(0) else slotBytes[currentSlot]
    }

    /** [width, height] of the image last returned by [previewFrame]. */
    fun previewSize(): IntArray = synchronized(previewLock) {
        if (lentSlot < 0) IntArray(0) else intArrayOf(slotWidth[lentSlot], slotHeight[lentSlot])
    }

    private fun bindCamera() {
        val provider = cameraProvider ?: return
        val selector = if (useFrontCamera) CameraSelector.DEFAULT_FRONT_CAMERA else CameraSelector.DEFAULT_BACK_CAMERA
        if (!provider.hasCamera(selector)) {
            onStatus("This phone has no ${if (useFrontCamera) "front" else "back"} camera")
            return
        }
        val resolution = ResolutionSelector.Builder()
            .setAspectRatioStrategy(AspectRatioStrategy.RATIO_4_3_FALLBACK_AUTO_STRATEGY)
            .setResolutionStrategy(
                ResolutionStrategy(Size(640, 480), ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER)
            )
            .build()
        val analysis = ImageAnalysis.Builder()
            .setResolutionSelector(resolution)
            .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
            .setOutputImageFormat(ImageAnalysis.OUTPUT_IMAGE_FORMAT_RGBA_8888)
            .build()
        analysis.setAnalyzer(executor, ::analyze)
        provider.unbindAll()
        provider.bindToLifecycle(this, selector, analysis)
        lifecycleRegistry.currentState = Lifecycle.State.RESUMED
        onStatus("Camera on: step back until your whole body is visible")
    }

    /** Milliseconds from camera frame to published pose (convert + rotate + inference), smoothed. */
    @Volatile
    var processingMillis = 0f
        private set

    private fun analyze(image: ImageProxy) {
        val model = landmarker
        if (model == null || !running) {
            image.close()
            return
        }
        val started = SystemClock.elapsedRealtimeNanos()
        val rotation = image.imageInfo.rotationDegrees
        val raw = image.toBitmap()  // Handles row stride padding.
        image.close()
        val upright = if (rotation != 0) {
            Bitmap.createBitmap(raw, 0, 0, raw.width, raw.height, Matrix().apply { postRotate(rotation.toFloat()) }, true)
        } else {
            raw
        }
        var ts = SystemClock.uptimeMillis()
        if (ts <= lastTimestampMs) ts = lastTimestampMs + 1  // MediaPipe needs increasing timestamps.
        lastTimestampMs = ts
        try {
            val result = model.detectForVideo(BitmapImageBuilder(upright).build(), ts)
            latest.set(toPacket(result, upright.width, upright.height,
                (SystemClock.elapsedRealtimeNanos() - startNanos) / 1_000_000_000f))
            val took = (SystemClock.elapsedRealtimeNanos() - started) / 1_000_000f
            processingMillis = if (processingMillis == 0f) took else processingMillis * 0.9f + took * 0.1f
        } catch (e: Exception) {
            onStatus("Pose detection error: ${e.message}")
        }
        val wanted = previewWidth
        if (wanted > 0 && (wanted >= FULL_RATE_WIDTH || frameCount++ % 2 == 0)) {
            makePreview(upright, wanted)
        }
    }

    private fun makePreview(upright: Bitmap, wanted: Int) {
        var frame = if (upright.width > wanted) {
            val h = (wanted * upright.height.toFloat() / upright.width).toInt().coerceAtLeast(1)
            Bitmap.createScaledBitmap(upright, wanted, h, true)
        } else {
            upright
        }
        if (frame.config != Bitmap.Config.ARGB_8888) frame = frame.copy(Bitmap.Config.ARGB_8888, false)
        val size = frame.width * frame.height * 4
        val slot = synchronized(previewLock) {
            (0 until POOL_SIZE).first { it != currentSlot && it != lentSlot }
        }
        if (slotBytes[slot].size != size) slotBytes[slot] = ByteArray(size)
        // ARGB_8888 bitmaps are stored as R, G, B, A bytes: exactly Godot's FORMAT_RGBA8.
        frame.copyPixelsToBuffer(ByteBuffer.wrap(slotBytes[slot]))
        synchronized(previewLock) {
            slotWidth[slot] = frame.width
            slotHeight[slot] = frame.height
            currentSlot = slot
        }
        previewId++
    }
}
