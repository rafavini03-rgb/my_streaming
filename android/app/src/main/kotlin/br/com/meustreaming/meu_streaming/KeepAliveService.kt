package br.com.meustreaming.meu_streaming

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

/** Ativo enquanto a TV recebe o vídeo do celular. */
class CastService : KeepAliveService(1, "cast", "Transmissão para a TV", ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)

/** Ativo enquanto um vídeo é baixado para o aparelho. */
class DownloadService : KeepAliveService(2, "download", "Downloads", ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC) {
    // O Android 15 limita este tipo a 6 horas por dia e exige parar; o app retoma depois.
    override fun onTimeout(startId: Int, fgsType: Int) = stopSelf()
}

/** Mantém o app acordado, com Wi-Fi ativo, mesmo com a tela apagada. */
abstract class KeepAliveService(
    private val noteId: Int,
    private val channelId: String,
    private val channelName: String,
    private val type: Int,
) : Service() {
    private var wake: PowerManager.WakeLock? = null
    private var wifi: WifiManager.WifiLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.getBooleanExtra("stop", false) == true) {
            stopSelf()
            return START_NOT_STICKY
        }
        val channel = NotificationChannel(channelId, channelName, NotificationManager.IMPORTANCE_LOW)
        getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        val open = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val note = Notification.Builder(this, channelId)
            .setSmallIcon(R.drawable.ic_cast)
            .setContentTitle(intent?.getStringExtra("title") ?: "Meu Streaming")
            .setContentText(intent?.getStringExtra("text"))
            .setContentIntent(open)
            .setOngoing(true)
            .build()
        try {
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(noteId, note, type)
            } else {
                startForeground(noteId, note)
            }
        } catch (_: IllegalStateException) {
            // Limite diário do Android 15: segue só enquanto o app está aberto.
            stopSelf()
            return START_NOT_STICKY
        }
        if (wake == null) {
            wake = getSystemService(PowerManager::class.java)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "meustreaming:$channelId").apply { acquire(12 * 60 * 60 * 1000L) }
            @Suppress("DEPRECATION")
            wifi = applicationContext.getSystemService(WifiManager::class.java)
                .createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "meustreaming:$channelId").apply { acquire() }
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        wake?.takeIf { it.isHeld }?.release()
        wifi?.takeIf { it.isHeld }?.release()
        super.onDestroy()
    }
}
