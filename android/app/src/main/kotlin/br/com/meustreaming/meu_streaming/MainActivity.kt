package br.com.meustreaming.meu_streaming

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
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
                        start(CastService::class.java, call.argument("title"), "Tocando em ${call.argument<String>("tv") ?: "sua TV"}")
                        result.success(null)
                    }
                    "downloadStart" -> {
                        start(DownloadService::class.java, call.argument("title"), "Baixando para assistir sem internet")
                        result.success(null)
                    }
                    "downloadStop" -> {
                        stop(DownloadService::class.java)
                        result.success(null)
                    }
                    "metered" -> result.success(
                        getSystemService(ConnectivityManager::class.java).isActiveNetworkMetered
                    )
                    "castStop" -> {
                        stop(CastService::class.java)
                        result.success(null)
                    }
                    "mirror" -> result.success(openMirroring())
                    else -> result.notImplemented()
                }
            }
    }

    private fun start(service: Class<out KeepAliveService>, title: String?, text: String) {
        askNotifications()
        val intent = Intent(this, service).putExtra("title", title).putExtra("text", text)
        try {
            startForegroundService(intent)
        } catch (_: IllegalStateException) {
            // Com o app em segundo plano o Android não deixa abrir um serviço novo;
            // se ele já estava ativo, continua.
        }
    }

    // Pede para o próprio serviço parar. Com stopService, parar logo depois de
    // iniciar chega antes do startForeground, e o Android derruba o app.
    private fun stop(service: Class<out KeepAliveService>) {
        try {
            startService(Intent(this, service).putExtra("stop", true))
        } catch (_: IllegalStateException) {
            // Em segundo plano e sem serviço ativo: não há o que parar.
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
