import 'package:flutter/foundation.dart';

import '../i18n.dart';
import '../theme.dart';
import 'nativo.dart';

/// Preferencias de la app: idioma y tema.
class Ajustes {
  static const String _zona = 'ajustes';

  static final ValueNotifier<bool> oscuro = ValueNotifier(true);

  /// Bloqueo de anuncios (DNS propio): activado por defecto.
  static final ValueNotifier<bool> bloqueo = ValueNotifier(true);

  /// VPN automatica por aplicacion (solo Android): desactivada por defecto.
  static final ValueNotifier<bool> autoVpn = ValueNotifier(false);

  /// null = seguir el idioma del sistema.
  static String? idioma;

  static Future<void> cargar() async {
    idioma = await Nativo.leer(_zona, 'idioma');
    final tema = await Nativo.leer(_zona, 'tema');

    final bloqueoGuardado = await Nativo.leer(_zona, 'bloquearAnuncios');
    bloqueo.value = bloqueoGuardado == null
        ? true
        : bloqueoGuardado == 'true';

    oscuro.value = tema != 'claro';
    GeoidColors.oscuro = oscuro.value;
    I18n.fijar(idioma);

    if (esAndroid) {
      try {
        final estado = await Nativo.autoVpnEstado();
        autoVpn.value = estado['activado'] == true;
      } catch (_) {
        autoVpn.value = false;
      }
    }
  }

  static Future<void> ponerIdioma(String? codigo) async {
    idioma = (codigo == null || codigo.isEmpty) ? null : codigo;
    I18n.fijar(idioma);
    await Nativo.guardar(_zona, 'idioma', idioma);
  }

  static Future<void> ponerOscuro(bool valor) async {
    oscuro.value = valor;
    GeoidColors.oscuro = valor;
    await Nativo.guardar(_zona, 'tema', valor ? 'oscuro' : 'claro');
  }

  static Future<void> ponerBloqueo(bool valor) async {
    bloqueo.value = valor;
    await Nativo.guardar(_zona, 'bloquearAnuncios', '$valor');
  }
}
