package com.geoid.vpn

import android.app.AppOpsManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.session.MediaSessionManager
import android.media.session.PlaybackState
import android.net.VpnService
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.provider.Settings
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat

/**
 * VPN automatica por aplicacion.
 *
 * Vigila que aplicacion esta en primer plano (UsageStats) y si YouTube Music
 * sigue reproduciendo en segundo plano (sesion multimedia). Conecta la VPN
 * cuando la app en primer plano es una de las que usan la VPN (las que NO
 * estan marcadas como "sin VPN") y la desconecta al salir.
 *
 * Es opcional: solo funciona si el usuario lo activa en Ajustes y concede
 * "Acceso de uso" y (para el audio en segundo plano) "Acceso a notificaciones".
 */
class AutoVpnService : Service() {

    companion object {
        private const val TAG = "GeoidAuto"
        private const val ZONA = "auto_vpn"
        private const val CLAVE = "activado"
        private const val CANAL = "auto_vpn"
        private const val NOTIF_ID = 2
        private const val INTERVALO_MS = 500L
        private const val ESPERA_APAGADO_MS = 1500L
        private const val ESPERA_REINTENTO_MS = 6000L
        private const val YT_MUSIC = "com.google.android.youtube.tvmusic"

        fun activado(context: Context): Boolean =
            context.getSharedPreferences(ZONA, Context.MODE_PRIVATE)
                .getBoolean(CLAVE, false)

        fun poner(context: Context, valor: Boolean) {
            context.getSharedPreferences(ZONA, Context.MODE_PRIVATE)
                .edit().putBoolean(CLAVE, valor).apply()
        }

        /**
         * Mantener la VPN lista mientras se ve la pantalla de inicio.
         *
         * Activado por defecto: si se corta tambien en Inicio, YouTube puede
         * intentar cargar antes de que el tunel termine de levantarse y
         * mostrar "No se puede conectar a la red" al abrirse en frio.
         */
        fun mantenerEnInicio(context: Context): Boolean =
            context.getSharedPreferences(ZONA, Context.MODE_PRIVATE)
                .getBoolean("enInicio", true)

        fun ponerEnInicio(context: Context, valor: Boolean) {
            context.getSharedPreferences(ZONA, Context.MODE_PRIVATE)
                .edit().putBoolean("enInicio", valor).apply()
        }

        /** Arranca o para el vigilante segun este activado el modo automatico. */
        fun sincronizar(context: Context) {
            val intencion = Intent(context, AutoVpnService::class.java)
            if (activado(context)) {
                try {
                    ContextCompat.startForegroundService(context, intencion)
                } catch (e: Exception) {
                    Log.w(TAG, "no se pudo iniciar el vigilante", e)
                }
            } else {
                try {
                    context.stopService(intencion)
                } catch (e: Exception) {
                    Log.w(TAG, "no se pudo parar el vigilante", e)
                }
            }
        }

        /** Acceso de uso: permite saber que aplicacion esta en primer plano. */
        fun permisoUso(context: Context): Boolean {
            return try {
                val ops = context.getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
                val modo = if (Build.VERSION.SDK_INT >= 29) {
                    ops.unsafeCheckOpNoThrow(
                        AppOpsManager.OPSTR_GET_USAGE_STATS,
                        android.os.Process.myUid(),
                        context.packageName
                    )
                } else {
                    @Suppress("DEPRECATION")
                    ops.checkOpNoThrow(
                        AppOpsManager.OPSTR_GET_USAGE_STATS,
                        android.os.Process.myUid(),
                        context.packageName
                    )
                }
                modo == AppOpsManager.MODE_ALLOWED
            } catch (e: Exception) {
                false
            }
        }

        /** Acceso a notificaciones: solo se usa para consultar la sesion multimedia. */
        fun permisoNotificaciones(context: Context): Boolean {
            return try {
                val plano = Settings.Secure.getString(
                    context.contentResolver,
                    "enabled_notification_listeners"
                ) ?: return false
                val propio = ComponentName(context, AutoNotificationListener::class.java)
                plano.split(":").any { texto ->
                    val componente = ComponentName.unflattenFromString(texto)
                    componente != null &&
                        componente.packageName == propio.packageName &&
                        componente.className == propio.className
                }
            } catch (e: Exception) {
                false
            }
        }
    }

    private val manejador = Handler(Looper.getMainLooper())

    private var ultimoPaquete: String? = null
    private var ultimoEventoConsultado = 0L

    private var paqueteEvaluado: String? = null
    private var paqueteEsDeVpn: Boolean = false

    private var deseado: Boolean? = null
    private var desdeCambioDeseo = 0L
    private var ultimoIntentoConectar = 0L
    private var pantallaApagada = false
    private var receptorRegistrado = false
    private var inicializado = false

    /** Paquete del lanzador de inicio real del equipo. */
    private val paqueteInicio: String? by lazy {
        try {
            val intencion = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
            packageManager.resolveActivity(
                intencion,
                android.content.pm.PackageManager.MATCH_DEFAULT_ONLY
            )?.activityInfo?.packageName
        } catch (e: Exception) {
            null
        }
    }

    private fun esInicio(paquete: String): Boolean {
        if (paquete == paqueteInicio) return true
        return paquete == "com.google.android.apps.tv.launcherx" ||
            paquete == "com.google.android.tvlauncher" ||
            paquete == "com.google.android.leanbacklauncher"
    }

    private val receptorPantalla = object : BroadcastReceiver() {
        override fun onReceive(contexto: Context?, intencion: Intent?) {
            when (intencion?.action) {
                Intent.ACTION_SCREEN_OFF -> pantallaApagada = true
                Intent.ACTION_SCREEN_ON -> pantallaApagada = false
            }
            evaluar()
        }
    }

    private val latido = object : Runnable {
        override fun run() {
            try {
                evaluar()
            } catch (e: Exception) {
                Log.w(TAG, "fallo en el vigilante", e)
            }
            manejador.postDelayed(this, INTERVALO_MS)
        }
    }

    override fun onCreate() {
        super.onCreate()
        crearCanal()
        startForeground(NOTIF_ID, construirNotificacion())
        pantallaApagada = !(getSystemService(PowerManager::class.java)?.isInteractive ?: true)
        registrarPantalla()
        ultimoEventoConsultado = System.currentTimeMillis() - 60000L
        latido.run()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!activado(this)) {
            stopSelf()
            return START_NOT_STICKY
        }
        startForeground(NOTIF_ID, construirNotificacion())
        return START_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        manejador.removeCallbacks(latido)
        if (receptorRegistrado) {
            try {
                unregisterReceiver(receptorPantalla)
            } catch (e: Exception) {
            }
            receptorRegistrado = false
        }
        super.onDestroy()
    }

    private fun registrarPantalla() {
        if (receptorRegistrado) return
        val filtro = IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(Intent.ACTION_SCREEN_ON)
        }
        if (Build.VERSION.SDK_INT >= 33) {
            registerReceiver(receptorPantalla, filtro, RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(receptorPantalla, filtro)
        }
        receptorRegistrado = true
    }

    /** Decision principal: llamada cada 500 ms y al apagar/encender pantalla. */
    private fun evaluar() {
        if (!activado(this)) return

        leerEventos()
        val frente = if (pantallaApagada) null else ultimoPaquete

        // Mientras el usuario esta dentro de GeoiD no se toca la VPN:
        // alli manda el boton manual y el selector de aplicaciones.
        if (frente == packageName) {
            deseado = null
            return
        }

        val quiere = (frente != null && usaVpn(frente)) ||
            (frente != null && esInicio(frente) && mantenerEnInicio(this)) ||
            ytMusicSonando()
        val ahora = SystemClock.elapsedRealtime()
        if (deseado == null || deseado != quiere) {
            deseado = quiere
            desdeCambioDeseo = ahora
        }

        val conectada = Estado.activo
        if (quiere) {
            // Conectar al momento; si falla, no martillear al servicio.
            if (!conectada && ahora - ultimoIntentoConectar >= ESPERA_REINTENTO_MS) {
                ultimoIntentoConectar = ahora
                val pendiente = try {
                    VpnService.prepare(this)
                } catch (e: Exception) {
                    null
                }
                if (pendiente == null) {
                    ControlVpn.conectar(this)
                } else {
                    Log.w(TAG, "falta el permiso de VPN; abre GeoiD y conecta una vez")
                }
            }
        } else {
            // Esperar a que la salida sea estable: evita microcortes al
            // cambiar entre apps o al aparecer un dialogo del sistema.
            if (conectada && ahora - desdeCambioDeseo >= ESPERA_APAGADO_MS) {
                ControlVpn.desconectar(this)
                ultimoIntentoConectar = 0L
            }
        }
    }

    /** Ultima actividad reanudada segun UsageStats. */
    private fun leerEventos() {
        if (!permisoUso(this)) return
        val usm = getSystemService(UsageStatsManager::class.java) ?: return
        val ahora = System.currentTimeMillis()
        try {
            if (!inicializado) {
                // Primer barrido (o tras conceder el permiso): miramos hacia
                // atras para saber que app ya estaba en primer plano cuando
                // arranco el servicio (p. ej. tras reiniciar o actualizar).
                procesarEventos(usm, ahora - 24L * 3600L * 1000L, ahora)
                inicializado = true
            } else {
                val desde = if (ultimoEventoConsultado <= 0L) {
                    ahora - 60000L
                } else {
                    maxOf(ultimoEventoConsultado - 1000L, ahora - 60000L)
                }
                procesarEventos(usm, desde, ahora)
            }
            ultimoEventoConsultado = ahora
        } catch (e: Exception) {
            Log.w(TAG, "no se pudieron leer los eventos de uso", e)
        }
    }

    private fun procesarEventos(usm: UsageStatsManager, desde: Long, hasta: Long) {
        val eventos = usm.queryEvents(desde, hasta) ?: return
        val evento = UsageEvents.Event()
        while (eventos.hasNextEvent()) {
            eventos.getNextEvent(evento)
            // ACTIVITY_RESUMED == MOVE_TO_FOREGROUND == 1 en todas las versiones.
            if (evento.eventType == UsageEvents.Event.ACTIVITY_RESUMED) {
                val paquete = evento.packageName
                if (!paquete.isNullOrEmpty()) ultimoPaquete = paquete
            }
        }
    }

    /**
     * Una app "usa la VPN" si aparece en la lista de Aplicaciones de GeoiD y
     * NO esta marcada como "sin VPN". La lista se guarda en las preferencias
     * "apps" del mismo proceso (zona que comparte el selector de Flutter).
     */
    private fun usaVpn(paquete: String): Boolean {
        if (paquete == packageName) return false
        if (paquete != paqueteEvaluado) {
            paqueteEvaluado = paquete
            paqueteEsDeVpn = calcularUsaVpn(paquete)
        }
        return paqueteEsDeVpn
    }

    private fun calcularUsaVpn(paquete: String): Boolean {
        val excluidas = getSharedPreferences("apps", MODE_PRIVATE)
            .getString("seleccion", "").orEmpty()
            .split(",")
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .toSet()
        if (paquete in excluidas) return false
        return tieneLanzador(paquete)
    }

    /** Solo apps que el usuario puede abrir desde el lanzador. */
    private fun tieneLanzador(paquete: String): Boolean {
        return try {
            val pm = packageManager
            val normal = Intent(Intent.ACTION_MAIN)
                .addCategory(Intent.CATEGORY_LAUNCHER)
                .setPackage(paquete)
            val tv = Intent(Intent.ACTION_MAIN)
                .addCategory(Intent.CATEGORY_LEANBACK_LAUNCHER)
                .setPackage(paquete)
            pm.queryIntentActivities(normal, 0).isNotEmpty() ||
                pm.queryIntentActivities(tv, 0).isNotEmpty()
        } catch (e: Exception) {
            false
        }
    }

    /** ¿YouTube Music esta reproduciendo, aunque no este en primer plano? */
    private fun ytMusicSonando(): Boolean {
        return try {
            val msm = getSystemService(MediaSessionManager::class.java) ?: return false
            val oyente = ComponentName(this, AutoNotificationListener::class.java)
            val sesiones = msm.getActiveSessions(oyente)
            sesiones.any {
                it.packageName == YT_MUSIC &&
                    it.playbackState?.state == PlaybackState.STATE_PLAYING
            }
        } catch (e: SecurityException) {
            // Falta "Acceso a notificaciones": solo no se detecta el audio.
            false
        } catch (e: Exception) {
            false
        }
    }

    private fun crearCanal() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = getSystemService(NotificationManager::class.java) ?: return
        val canal = NotificationChannel(
            CANAL,
            getString(R.string.auto_canal_nombre),
            NotificationManager.IMPORTANCE_LOW
        )
        canal.description = getString(R.string.auto_canal_desc)
        nm.createNotificationChannel(canal)
    }

    private fun construirNotificacion(): Notification {
        val abrir = PendingIntent.getActivity(
            this,
            1,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        return NotificationCompat.Builder(this, CANAL)
            .setContentTitle(getString(R.string.app_name))
            .setContentText(getString(R.string.auto_notificacion_texto))
            .setSmallIcon(android.R.drawable.ic_lock_lock)
            .setOngoing(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setContentIntent(abrir)
            .build()
    }
}
