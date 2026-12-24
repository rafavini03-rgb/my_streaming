package br.com.meustreaming.meu_streaming

import android.app.Activity
import android.os.Bundle

/** Aberta pelo navegador depois do login com Google: só traz o app de volta para a frente. */
class ReturnActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // O mesmo que tocar no ícone: volta para o app já aberto, sem criar outro.
        packageManager.getLaunchIntentForPackage(packageName)?.let(::startActivity)
        finish()
    }
}
