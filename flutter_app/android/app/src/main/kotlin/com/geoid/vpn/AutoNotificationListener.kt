package com.geoid.vpn

import android.service.notification.NotificationListenerService

/**
 * Escucha de notificaciones vacia.
 *
 * Android exige ser un NotificationListenerService habilitado para poder
 * consultar las sesiones multimedia activas de otras apps. GeoiD solo usa
 * ese permiso para saber si YouTube Music sigue reproduciendo en segundo
 * plano; no lee, guarda ni muestra notificaciones.
 */
class AutoNotificationListener : NotificationListenerService()
