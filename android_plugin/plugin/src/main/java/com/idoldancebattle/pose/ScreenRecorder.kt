package com.idoldancebattle.pose

import android.annotation.SuppressLint
import android.content.ContentValues
import android.content.Context
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioPlaybackCaptureConfiguration
import android.media.AudioRecord
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.MediaMuxer
import android.media.projection.MediaProjection
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.Process
import android.provider.MediaStore
import android.util.Log
import androidx.annotation.RequiresApi

/**
 * Records the game screen (VirtualDisplay -> H.264) and the game's own sound
 * (AudioPlaybackCapture -> AAC) into an MP4 in Movies/Idol Dance Battle.
 * Android 10+ only. The microphone is never recorded, and neither is the sound of other apps.
 */
@RequiresApi(Build.VERSION_CODES.Q)
class ScreenRecorder(
    private val context: Context,
    private val projection: MediaProjection,
    private val width: Int,
    private val height: Int,
    private val dpi: Int,
    private val name: String,
    private val withAudio: Boolean,
    /** Called if Android ends the capture (e.g. the player taps "Stop sharing"). */
    private val onProjectionStopped: () -> Unit = {},
) {
    companion object {
        private const val TAG = "IdolPoseRecorder"
        const val FOLDER = "Movies/Idol Dance Battle"
        private const val VIDEO_BITRATE = 6_000_000
        private const val FPS = 30
        private const val SAMPLE_RATE = 44_100
        private const val CHANNELS = 2
        private const val AUDIO_BITRATE = 128_000
        private const val TIMEOUT_US = 10_000L
    }

    /** True when sound is being recorded too (false if playback capture was unavailable). */
    var hasAudio = false
        private set

    private val muxLock = Object()
    private var uri: Uri? = null
    private var pfd: ParcelFileDescriptor? = null
    private var muxer: MediaMuxer? = null
    private var muxerStarted = false
    private var expectedTracks = 1
    private var addedTracks = 0
    private var videoTrack = -1
    private var audioTrack = -1
    private var wroteVideo = false

    private var videoCodec: MediaCodec? = null
    private var audioCodec: MediaCodec? = null
    private var audioRecord: AudioRecord? = null
    private var display: VirtualDisplay? = null
    private var videoThread: Thread? = null
    private var audioThread: Thread? = null
    @Volatile private var stopping = false

    private val projectionCallback = object : MediaProjection.Callback() {
        override fun onStop() {
            if (!stopping) onProjectionStopped()
        }
    }

    /** Throws on failure (the caller reports it and calls [release]). */
    fun start() {
        val values = ContentValues().apply {
            put(MediaStore.Video.Media.DISPLAY_NAME, "$name.mp4")
            put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
            put(MediaStore.Video.Media.RELATIVE_PATH, FOLDER)
            put(MediaStore.Video.Media.IS_PENDING, 1)
        }
        val resolver = context.contentResolver
        uri = resolver.insert(MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY), values)
            ?: throw IllegalStateException("Couldn't create the video file")
        pfd = resolver.openFileDescriptor(uri!!, "rw") ?: throw IllegalStateException("Couldn't open the video file")
        muxer = MediaMuxer(pfd!!.fileDescriptor, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)

        if (withAudio) hasAudio = setUpAudio()
        expectedTracks = if (hasAudio) 2 else 1

        val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
            setInteger(MediaFormat.KEY_BIT_RATE, VIDEO_BITRATE)
            setInteger(MediaFormat.KEY_FRAME_RATE, FPS)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
            // Keep producing frames when the screen doesn't change.
            setLong(MediaFormat.KEY_REPEAT_PREVIOUS_FRAME_AFTER, 1_000_000L / FPS)
        }
        val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        val surface = codec.createInputSurface()
        codec.start()
        videoCodec = codec
        // Android 14+ requires a callback before createVirtualDisplay.
        projection.registerCallback(projectionCallback, Handler(Looper.getMainLooper()))
        display = projection.createVirtualDisplay("IdolDanceBattle", width, height, dpi,
            DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR, surface, null, null)

        videoThread = Thread({ drainVideo() }, "IdolRecVideo").also { it.start() }
        if (hasAudio) audioThread = Thread({ pumpAudio() }, "IdolRecAudio").also { it.start() }
    }

    @SuppressLint("MissingPermission")  // The plugin checks RECORD_AUDIO before asking for this.
    private fun setUpAudio(): Boolean {
        return try {
            // This game only: without the uid, music from other apps in the background is recorded too.
            val config = AudioPlaybackCaptureConfiguration.Builder(projection)
                .addMatchingUid(Process.myUid())
                .addMatchingUsage(AudioAttributes.USAGE_MEDIA)
                .addMatchingUsage(AudioAttributes.USAGE_GAME)
                .addMatchingUsage(AudioAttributes.USAGE_UNKNOWN)
                .build()
            val minBuf = AudioRecord.getMinBufferSize(SAMPLE_RATE, AudioFormat.CHANNEL_IN_STEREO, AudioFormat.ENCODING_PCM_16BIT)
            val record = AudioRecord.Builder()
                .setAudioFormat(AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setSampleRate(SAMPLE_RATE)
                    .setChannelMask(AudioFormat.CHANNEL_IN_STEREO)
                    .build())
                .setBufferSizeInBytes(maxOf(minBuf * 2, 8192))
                .setAudioPlaybackCaptureConfig(config)
                .build()
            if (record.state != AudioRecord.STATE_INITIALIZED) {
                record.release()
                return false
            }
            val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, SAMPLE_RATE, CHANNELS).apply {
                setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
                setInteger(MediaFormat.KEY_BIT_RATE, AUDIO_BITRATE)
                setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 16384)
            }
            val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
            codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            codec.start()
            record.startRecording()
            audioRecord = record
            audioCodec = codec
            true
        } catch (e: Exception) {
            Log.w(TAG, "No sound in the recording: ${e.message}")
            audioRecord?.release()
            audioRecord = null
            false
        }
    }

    private fun drainVideo() {
        val codec = videoCodec ?: return
        val info = MediaCodec.BufferInfo()
        var eosSent = false
        while (true) {
            if (stopping && !eosSent) {
                try { codec.signalEndOfInputStream() } catch (e: Exception) { break }
                eosSent = true
            }
            if (!drainOnce(codec, info, isVideo = true)) break
        }
    }

    private fun pumpAudio() {
        val codec = audioCodec ?: return
        val record = audioRecord ?: return
        val info = MediaCodec.BufferInfo()
        val bytesPerFrame = 2 * CHANNELS
        var frames = 0L
        val startUs = System.nanoTime() / 1000
        var eosSent = false
        while (true) {
            if (!eosSent) {
                val inIndex = codec.dequeueInputBuffer(TIMEOUT_US)
                if (inIndex >= 0) {
                    val buf = codec.getInputBuffer(inIndex)!!
                    buf.clear()
                    val pts = startUs + frames * 1_000_000L / SAMPLE_RATE
                    if (stopping) {
                        codec.queueInputBuffer(inIndex, 0, 0, pts, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                        eosSent = true
                    } else {
                        val read = record.read(buf, minOf(buf.capacity(), 4096))
                        val size = maxOf(read, 0)
                        codec.queueInputBuffer(inIndex, 0, size, pts, 0)
                        frames += size / bytesPerFrame
                    }
                }
            }
            if (!drainOnce(codec, info, isVideo = false)) break
        }
    }

    /** Moves encoded output to the muxer. False once the end of the stream was reached. */
    private fun drainOnce(codec: MediaCodec, info: MediaCodec.BufferInfo, isVideo: Boolean): Boolean {
        val index = codec.dequeueOutputBuffer(info, TIMEOUT_US)
        if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
            synchronized(muxLock) {
                val track = muxer!!.addTrack(codec.outputFormat)
                if (isVideo) videoTrack = track else audioTrack = track
                addedTracks++
                if (addedTracks == expectedTracks) {
                    muxer!!.start()
                    muxerStarted = true
                }
            }
            return true
        }
        if (index < 0) return true
        val data = codec.getOutputBuffer(index)
        val isConfig = info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0
        if (data != null && info.size > 0 && !isConfig) {
            synchronized(muxLock) {
                val key = info.flags and MediaCodec.BUFFER_FLAG_KEY_FRAME != 0
                // Samples that arrive before both tracks are ready are dropped; video restarts on a key frame.
                if (muxerStarted && (!isVideo || wroteVideo || key)) {
                    data.position(info.offset)
                    data.limit(info.offset + info.size)
                    muxer!!.writeSampleData(if (isVideo) videoTrack else audioTrack, data, info)
                    if (isVideo) wroteVideo = true
                }
            }
        }
        codec.releaseOutputBuffer(index, false)
        return info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM == 0
    }

    /** Finishes the file. Returns where it was saved, or null if nothing was recorded. */
    fun stop(): String? {
        stopping = true
        videoThread?.join(3000)
        audioThread?.join(3000)
        val ok = synchronized(muxLock) { muxerStarted && wroteVideo }
        release(keepFile = ok)
        return if (ok) "$FOLDER/$name.mp4" else null
    }

    /** Frees everything. Deletes the file unless [keepFile]. */
    fun release(keepFile: Boolean = false) {
        stopping = true
        try { display?.release() } catch (_: Exception) {}
        display = null
        try { projection.unregisterCallback(projectionCallback) } catch (_: Exception) {}
        try { projection.stop() } catch (_: Exception) {}
        try { audioRecord?.stop() } catch (_: Exception) {}
        audioRecord?.release()
        audioRecord = null
        for (codec in listOf(videoCodec, audioCodec)) {
            try { codec?.stop() } catch (_: Exception) {}
            codec?.release()
        }
        videoCodec = null
        audioCodec = null
        synchronized(muxLock) {
            try { if (muxerStarted) muxer?.stop() } catch (e: Exception) { Log.w(TAG, "Muxer stop: ${e.message}") }
            muxer?.release()
            muxer = null
            muxerStarted = false
        }
        try { pfd?.close() } catch (_: Exception) {}
        pfd = null
        val u = uri ?: return
        uri = null
        val resolver = context.contentResolver
        if (keepFile) {
            resolver.update(u, ContentValues().apply { put(MediaStore.Video.Media.IS_PENDING, 0) }, null, null)
        } else {
            resolver.delete(u, null, null)
        }
    }
}
