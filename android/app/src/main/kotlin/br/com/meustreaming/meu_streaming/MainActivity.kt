package br.com.meustreaming.meu_streaming

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "meu_streaming/native")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "castStart" -> {
                        askNotifications()
                        val intent = Intent(this, CastService::class.java)
                            .putExtra("title", call.argument<String>("title"))
                            .putExtra("tv", call.argument<String>("tv"))
                        try {
                            startForegroundService(intent)
                        } catch (_: IllegalStateException) {
                            // Próximo episódio com o app em segundo plano: o serviço já está ativo.
                        }
                        result.success(null)
                    }
                    "castStop" -> {
                        stopService(Intent(this, CastService::class.java))
                        result.success(null)
                    }
                    "mirror" -> result.success(openMirroring())
                    else -> result.notImplemented()
                }
            }
    }

    private fun askNotifications() {
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1)
        }
    }

    // Cada fabricante usa um nome: Samsung tem o Smart View, os outros o "Transmitir".
    private fun openMirroring(): Boolean {
        for (action in listOf(
            "com.samsung.wfd.LAUNCH_WFD_PICKER_DLG",
            "android.settings.CAST_SETTINGS",
            "android.settings.WIFI_DISPLAY_SETTINGS",
        )) {
            try {
                startActivity(Intent(action))
                return true
            } catch (_: ActivityNotFoundException) {
            } catch (_: SecurityException) {
            }
        }
        return false
    }
}
