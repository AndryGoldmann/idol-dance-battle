package com.idoldancebattle.pose

import android.app.Activity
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
 * Has its own LifecycleOwner so the camera can be paused/resumed independently of the activity.
 */
class PoseTracker(
    private val activity: Activity,
    private val useFrontCamera: Boolean,
    private val sendPreview: Boolean,
    private val modelAsset: String,
    private val onStatus: (String) -> Unit,
) : LifecycleOwner {

    companion object {
        private const val PREVIEW_WIDTH = 180
        private const val MIN_CONFIDENCE = 0.5f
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

    private val previewLock = Any()
    private var previewBytes = ByteArray(0)
    private var previewWidth = 0
    private var previewHeight = 0

    @Volatile private var previewId = 0
    @Volatile private var running = false

    /** Call on the main thread. */
    fun start() {
        lifecycleRegistry.currentState = Lifecycle.State.CREATED
        running = true
        executor.execute { createLandmarker() }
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

    fun previewSize(): IntArray = synchronized(previewLock) { intArrayOf(previewWidth, previewHeight) }

    fun previewFrame(): ByteArray = synchronized(previewLock) { previewBytes }

    private fun createLandmarker() {
        // GPU is much faster on most phones; fall back to CPU if the driver refuses.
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
                landmarker = PoseLandmarker.createFromOptions(activity, options)
                onStatus("Pose model ready ($delegate)")
                return
            } catch (e: Exception) {
                onStatus("Pose model failed on $delegate: ${e.message}")
            }
        }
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
            publish(result, upright.width, upright.height)
            val took = (SystemClock.elapsedRealtimeNanos() - started) / 1_000_000f
            processingMillis = if (processingMillis == 0f) took else processingMillis * 0.9f + took * 0.1f
        } catch (e: Exception) {
            onStatus("Pose detection error: ${e.message}")
        }
        if (sendPreview && frameCount++ % 2 == 0) {
            makePreview(upright)
        }
    }

    private fun publish(result: PoseLandmarkerResult, width: Int, height: Int) {
        val out = FloatArray(IdolPosePlugin.PACKET_SIZE)
        out[0] = (SystemClock.elapsedRealtimeNanos() - startNanos) / 1_000_000_000f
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
        latest.set(out)
    }

    private fun makePreview(upright: Bitmap) {
        val w = PREVIEW_WIDTH
        val h = (PREVIEW_WIDTH * upright.height.toFloat() / upright.width).toInt().coerceAtLeast(1)
        val matrix = Matrix().apply {
            postScale(-w.toFloat() / upright.width, h.toFloat() / upright.height)  // Mirror + downscale.
            postTranslate(w.toFloat(), 0f)
        }
        val small = Bitmap.createBitmap(upright, 0, 0, upright.width, upright.height, matrix, true)
        val pixels = IntArray(small.width * small.height)
        small.getPixels(pixels, 0, small.width, 0, 0, small.width, small.height)
        val rgb = ByteArray(pixels.size * 3)
        for (i in pixels.indices) {
            val p = pixels[i]
            rgb[i * 3] = (p shr 16 and 0xFF).toByte()
            rgb[i * 3 + 1] = (p shr 8 and 0xFF).toByte()
            rgb[i * 3 + 2] = (p and 0xFF).toByte()
        }
        synchronized(previewLock) {
            previewBytes = rgb
            previewWidth = small.width
            previewHeight = small.height
        }
        previewId++
    }
}
