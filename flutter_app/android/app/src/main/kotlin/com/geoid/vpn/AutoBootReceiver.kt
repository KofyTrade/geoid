package com.geoid.vpn

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** Rearranca el vigilante automatico tras reiniciar el equipo o actualizar la app. */
class AutoBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context?, intent: Intent?) {
        val ctx = context ?: return
        when (intent?.action) {
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED -> {
                if (AutoVpnService.activado(ctx)) AutoVpnService.sincronizar(ctx)
            }
        }
    }
}
