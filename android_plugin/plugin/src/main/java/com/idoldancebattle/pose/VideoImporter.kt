package com.idoldancebattle.pose

import android.content.Context
import android.graphics.Bitmap
import android.graphics.ImageFormat
import android.graphics.Matrix
import android.media.AudioFormat
import android.media.Image
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import android.util.Log
import com.google.mediapipe.framework.image.BitmapImageBuilder
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Turns a dance video (MP4 and anything else the phone can play) into
 *  - a WAV file with the video's music, and
 *  - a file of pose packets (little-endian floats, IdolPosePlugin.PACKET_SIZE per frame).
 *
 * Everything happens on the phone. Times in the packets count from the first audio sample, so
 * bones and music stay in sync. Call [run] on a background thread.
 */
class VideoImporter(
    private val context: Context,
    private val uri: Uri,
    outDir: File,
    private val modelAsset: String,
    private val onProgress: (Float) -> Unit,
) {
    class Cancelled : Exception("Cancelled")

    companion object {
        private const val TAG = "IdolPoseVideo"
        const val FPS = 15
        const val MAX_SECONDS = 600L
        private const val MAX_SIDE = 640
        private const val TIMEOUT_US = 10_000L
        /** Share of the progress bar for the music; the rest is body tracking. */
        private const val AUDIO_SHARE = 0.08f
    }

    val wavFile = File(outDir, "video_music.wav")
    val trackFile = File(outDir, "video_bones.bin")
    var hasMusic = false
        private set
    var framesWithBody = 0
        private set

    @Volatile var cancelled = false

    private var audioStartUs = 0L
    private var lastProgress = -1f

    fun run() {
        hasMusic = extractMusic()
        trackBodies()
    }

    fun deleteFiles() {
        wavFile.delete()
        trackFile.delete()
    }

    private fun progress(value: Float) {
        if (cancelled) throw Cancelled()
        if (value - lastProgress >= 0.01f) {
            lastProgress = value
            onProgress(value.coerceIn(0f, 1f))
        }
    }

    /** Opens the video at its first audio or video track. */
    private fun open(kind: String): Pair<MediaExtractor, MediaFormat>? {
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(context, uri, null)
            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                if (format.getString(MediaFormat.KEY_MIME)?.startsWith(kind) == true) {
                    extractor.selectTrack(i)
                    return Pair(extractor, format)
                }
            }
        } catch (e: Exception) {
            extractor.release()
            throw e
        }
        extractor.release()
        return null
    }

    private fun durationUs(format: MediaFormat): Long =
        if (format.containsKey(MediaFormat.KEY_DURATION)) format.getLong(MediaFormat.KEY_DURATION) else 0L

    /**
     * Decodes one track, calling [onOutput] with every decoded buffer (index, info).
     * [onOutput] must release the buffer and return false to stop early.
     */
    private fun decode(extractor: MediaExtractor, codec: MediaCodec, onOutput: (Int, MediaCodec.BufferInfo) -> Boolean) {
        val info = MediaCodec.BufferInfo()
        var inputDone = false
        while (true) {
            if (cancelled) throw Cancelled()
            if (!inputDone) {
                val index = codec.dequeueInputBuffer(TIMEOUT_US)
                if (index >= 0) {
                    val size = extractor.readSampleData(codec.getInputBuffer(index)!!, 0)
                    if (size < 0) {
                        codec.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                        inputDone = true
                    } else {
                        codec.queueInputBuffer(index, 0, size, extractor.sampleTime, 0)
                        extractor.advance()
                    }
                }
            }
            val out = codec.dequeueOutputBuffer(info, TIMEOUT_US)
            if (out >= 0) {
                val last = info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                if (!onOutput(out, info) || last) return
            }
        }
    }

    // --- Music -----------------------------------------------------------------------

    /** Writes the music as 16-bit WAV. False if the video has no sound. */
    private fun extractMusic(): Boolean {
        val (extractor, format) = open("audio/") ?: return false
        var codec: MediaCodec? = null
        var bytes = 0L
        var rate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
        var channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
        var first = true
        try {
            codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            codec.configure(format, null, null, 0)
            codec.start()
            val decoder = codec
            val total = durationUs(format).coerceAtLeast(1L)
            BufferedOutputStream(FileOutputStream(wavFile), 1 shl 16).use { out ->
                out.write(ByteArray(44))  // Header, filled in at the end.
                var pcm = AudioFormat.ENCODING_PCM_16BIT
                decode(extractor, decoder) { index, info ->
                    if (info.size > 0) {
                        if (first) {
                            first = false
                            audioStartUs = info.presentationTimeUs
                            // The decoder knows the real format (HE-AAC doubles the rate, for example).
                            val f = decoder.outputFormat
                            rate = f.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                            channels = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                            if (f.containsKey(MediaFormat.KEY_PCM_ENCODING)) pcm = f.getInteger(MediaFormat.KEY_PCM_ENCODING)
                        }
                        val buf = decoder.getOutputBuffer(index)!!.order(ByteOrder.LITTLE_ENDIAN)
                        buf.position(info.offset)
                        buf.limit(info.offset + info.size)
                        val chunk = toStereo16(buf, channels, pcm == AudioFormat.ENCODING_PCM_FLOAT)
                        out.write(chunk)
                        bytes += chunk.size
                    }
                    decoder.releaseOutputBuffer(index, false)
                    progress(AUDIO_SHARE * info.presentationTimeUs / total)
                    info.presentationTimeUs < MAX_SECONDS * 1_000_000L
                }
            }
        } finally {
            release(codec)
            extractor.release()
        }
        if (bytes == 0L) {
            wavFile.delete()
            return false
        }
        writeWavHeader(bytes, rate, minOf(channels, 2))
        return true
    }

    /** Mono stays mono; more than two channels keep the front left and right. */
    private fun toStereo16(buf: ByteBuffer, channels: Int, isFloat: Boolean): ByteArray {
        val keep = minOf(channels, 2)
        val sampleBytes = if (isFloat) 4 else 2
        val frames = buf.remaining() / (sampleBytes * channels)
        val base = buf.position()
        val out = ByteBuffer.allocate(frames * keep * 2).order(ByteOrder.LITTLE_ENDIAN)
        for (f in 0 until frames) {
            for (c in 0 until keep) {
                val at = base + (f * channels + c) * sampleBytes
                out.putShort(if (isFloat) (buf.getFloat(at) * 32767f).toInt().coerceIn(-32768, 32767).toShort() else buf.getShort(at))
            }
        }
        return out.array()
    }

    private fun writeWavHeader(dataBytes: Long, rate: Int, channels: Int) {
        val h = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN)
        h.put("RIFF".toByteArray()).putInt((36 + dataBytes).toInt()).put("WAVE".toByteArray())
        h.put("fmt ".toByteArray()).putInt(16).putShort(1).putShort(channels.toShort())
        h.putInt(rate).putInt(rate * channels * 2).putShort((channels * 2).toShort()).putShort(16)
        h.put("data".toByteArray()).putInt(dataBytes.toInt())
        RandomAccessFile(wavFile, "rw").use { it.write(h.array()) }
    }

    // --- Bones -----------------------------------------------------------------------

    private fun trackBodies() {
        val (extractor, format) = open("video/") ?: throw IllegalStateException("That file has no picture")
        val total = durationUs(format).coerceIn(1L, MAX_SECONDS * 1_000_000L)
        val rotation = if (format.containsKey(MediaFormat.KEY_ROTATION)) format.getInteger(MediaFormat.KEY_ROTATION) else 0
        var codec: MediaCodec? = null
        val landmarker = PoseTracker.createLandmarker(context, modelAsset) { Log.i(TAG, it) }
            ?: throw IllegalStateException("The pose model didn't start")
        try {
            codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            format.setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible)
            codec.configure(format, null, null, 0)
            codec.start()
            val decoder = codec
            var nextUs = Long.MIN_VALUE
            var lastMs = -1L
            BufferedOutputStream(FileOutputStream(trackFile), 1 shl 16).use { out ->
                decode(extractor, decoder) { index, info ->
                    val pts = info.presentationTimeUs
                    val wanted = info.size > 0 && pts >= nextUs
                    val frame = if (wanted) decoder.getOutputImage(index)?.use { toUprightBitmap(it, rotation) } else null
                    decoder.releaseOutputBuffer(index, false)
                    if (frame != null) {
                        nextUs = pts + 1_000_000L / FPS - 5_000L  // Tolerate slightly uneven frame times.
                        val ms = maxOf(pts / 1000, lastMs + 1)
                        lastMs = ms
                        val result = landmarker.detectForVideo(BitmapImageBuilder(frame).build(), ms)
                        val packet = PoseTracker.toPacket(result, frame.width, frame.height, (pts - audioStartUs) / 1_000_000f)
                        if (result.landmarks().isNotEmpty()) framesWithBody++
                        val bytes = ByteBuffer.allocate(packet.size * 4).order(ByteOrder.LITTLE_ENDIAN)
                        packet.forEach { bytes.putFloat(it) }
                        out.write(bytes.array())
                    }
                    progress(AUDIO_SHARE + (1f - AUDIO_SHARE) * pts / total)
                    pts < MAX_SECONDS * 1_000_000L
                }
            }
        } finally {
            release(codec)
            landmarker.close()
            extractor.release()
        }
    }

    private fun release(codec: MediaCodec?) {
        try { codec?.stop() } catch (_: Exception) {}
        codec?.release()
    }

    /** Decoded YUV picture -> small upright RGB bitmap (at most [MAX_SIDE] pixels on the long side). */
    private fun toUprightBitmap(image: Image, rotation: Int): Bitmap {
        val crop = image.cropRect
        val step = maxOf(1, (maxOf(crop.width(), crop.height()) + MAX_SIDE - 1) / MAX_SIDE)
        val w = crop.width() / step
        val h = crop.height() / step
        val (yp, up, vp) = image.planes
        val yBuf = yp.buffer
        val uBuf = up.buffer
        val vBuf = vp.buffer
        val yStep = yp.pixelStride
        val uStep = up.pixelStride
        val vStep = vp.pixelStride
        // 10-bit video (HDR) stores each value in two bytes; the second holds the top 8 bits.
        val hi = if (image.format == ImageFormat.YCBCR_P010) 1 else 0
        val pixels = IntArray(w * h)
        for (row in 0 until h) {
            val sy = crop.top + row * step
            val yRow = sy * yp.rowStride
            val uRow = sy / 2 * up.rowStride
            val vRow = sy / 2 * vp.rowStride
            for (col in 0 until w) {
                val sx = crop.left + col * step
                val y = 1.164f * ((yBuf.get(yRow + sx * yStep + hi).toInt() and 0xFF) - 16)
                val u = (uBuf.get(uRow + sx / 2 * uStep + hi).toInt() and 0xFF) - 128
                val v = (vBuf.get(vRow + sx / 2 * vStep + hi).toInt() and 0xFF) - 128
                val r = (y + 1.596f * v).toInt().coerceIn(0, 255)
                val g = (y - 0.813f * v - 0.391f * u).toInt().coerceIn(0, 255)
                val b = (y + 2.018f * u).toInt().coerceIn(0, 255)
                pixels[row * w + col] = (0xFF shl 24) or (r shl 16) or (g shl 8) or b
            }
        }
        val bitmap = Bitmap.createBitmap(pixels, w, h, Bitmap.Config.ARGB_8888)
        if (rotation == 0) return bitmap
        return Bitmap.createBitmap(bitmap, 0, 0, w, h, Matrix().apply { postRotate(rotation.toFloat()) }, true)
    }
}
