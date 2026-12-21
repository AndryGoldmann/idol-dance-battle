package com.idoldancebattle.pose

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.IBinder
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.IntentCompat

/**
 * Foreground service that owns the screen recording. Android requires a running
 * "mediaProjection" foreground service (with a visible notification) while the screen is captured.
 */
class RecorderService : Service() {

    companion object {
        private const val TAG = "IdolPoseRecorder"
        const val ACTION_START = "com.idoldancebattle.pose.RECORD_START"
        const val ACTION_STOP = "com.idoldancebattle.pose.RECORD_STOP"
        const val EXTRA_RESULT_CODE = "result_code"
        const val EXTRA_RESULT_DATA = "result_data"
        const val EXTRA_WIDTH = "width"
        const val EXTRA_HEIGHT = "height"
        const val EXTRA_DPI = "dpi"
        const val EXTRA_NAME = "name"
        const val EXTRA_AUDIO = "audio"
        private const val CHANNEL_ID = "idol_recorder"
        private const val NOTIFICATION_ID = 7302

        /** (state, detail): "recording", "saved", "error". Called from any thread. */
        @Volatile var listener: ((String, String) -> Unit)? = null
        @Volatile var running = false
            private set
    }

    private var recorder: ScreenRecorder? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START -> begin(intent)
            ACTION_STOP -> finish()
        }
        return START_NOT_STICKY
    }

    private fun begin(intent: Intent) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || recorder != null) return
        // Must be in the foreground before the projection is created (Android 14+).
        ServiceCompat.startForeground(this, NOTIFICATION_ID, buildNotification(),
            ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
        val data = IntentCompat.getParcelableExtra(intent, EXTRA_RESULT_DATA, Intent::class.java)
        val code = intent.getIntExtra(EXTRA_RESULT_CODE, 0)
        val mpm = getSystemService(MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
        val projection = data?.let { mpm.getMediaProjection(code, it) }
        if (projection == null) {
            report("error", "Android didn't allow screen recording")
            shutDown()
            return
        }
        val rec = ScreenRecorder(this, projection,
            intent.getIntExtra(EXTRA_WIDTH, 720), intent.getIntExtra(EXTRA_HEIGHT, 1280),
            intent.getIntExtra(EXTRA_DPI, 320), intent.getStringExtra(EXTRA_NAME) ?: "IdolDanceBattle",
            intent.getBooleanExtra(EXTRA_AUDIO, true)) {
            startService(Intent(this, RecorderService::class.java).setAction(ACTION_STOP))
        }
        try {
            rec.start()
            recorder = rec
            running = true
            report("recording", if (rec.hasAudio) "" else "no sound")
        } catch (e: Exception) {
            Log.e(TAG, "Recording failed to start", e)
            rec.release()
            report("error", e.message ?: "Recording failed to start")
            shutDown()
        }
    }

    private fun finish() {
        val rec = recorder
        recorder = null
        running = false
        if (rec != null) {
            val saved = try { rec.stop() } catch (e: Exception) { Log.e(TAG, "Stop failed", e); null }
            if (saved != null) report("saved", saved) else report("error", "Nothing was recorded")
        }
        shutDown()
    }

    private fun shutDown() {
        running = false
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        if (recorder != null) finish()
        super.onDestroy()
    }

    private fun report(state: String, detail: String) {
        Log.i(TAG, "$state $detail")
        listener?.invoke(state, detail)
    }

    private fun buildNotification(): Notification {
        val nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            nm.createNotificationChannel(NotificationChannel(CHANNEL_ID, "Dance recording", NotificationManager.IMPORTANCE_LOW))
        }
        val stop = PendingIntent.getService(this, 0, Intent(this, RecorderService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.presence_video_online)
            .setContentTitle("Recording your dance")
            .setContentText("Saved to Movies/Idol Dance Battle when the song ends.")
            .setOngoing(true)
            .addAction(0, "Stop", stop)
            .build()
    }
}
