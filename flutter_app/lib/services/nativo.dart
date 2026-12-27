import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'tun_windows.dart';

/// Aplicacion instalada en el telefono.
class AppInstalada {
  final String paquete;
  final String nombre;
  final bool sistema;

  AppInstalada(this.paquete, this.nombre, this.sistema);

  factory AppInstalada.desde(dynamic datos) {
    final mapa = Map<String, dynamic>.from(datos as Map);
    return AppInstalada(
      mapa['paquete'] as String? ?? '',
      mapa['nombre'] as String? ?? '',
      mapa['sistema'] as bool? ?? false,
    );
  }

  String get inicial => nombre.isEmpty ? '?' : nombre.substring(0, 1).toUpperCase();
}

bool get esAndroid => Platform.isAndroid;

/// Guardado en fichero para escritorio (Windows, Linux, macOS).
class _PrefsArchivo {
  static Map<String, Map<String, String>>? _cache;

  static Directory get _carpeta {
    final base = Platform.environment['APPDATA'] ??
        Platform.environment['XDG_CONFIG_HOME'] ??
        Platform.environment['HOME'] ??
        Directory.current.path;
    return Directory('$base${Platform.pathSeparator}GeoiD-vpn');
  }

  static File get _fichero => File(
      '${_carpeta.path}${Platform.pathSeparator}ajustes.json');

  static Map<String, Map<String, String>> _leer() {
    if (_cache != null) return _cache!;
    try {
      if (_fichero.existsSync()) {
        final datos = jsonDecode(_fichero.readAsStringSync()) as Map<String, dynamic>;
        _cache = datos.map((zona, valores) => MapEntry(
              zona,
              Map<String, String>.from(valores as Map),
            ));
      } else {
        _cache = {};
      }
    } catch (_) {
      _cache = {};
    }
    return _cache!;
  }

  static void _guardar() {
    try {
      _carpeta.createSync(recursive: true);
      _fichero.writeAsStringSync(jsonEncode(_cache));
    } catch (_) {
      // sin permisos: se pierde el cambio, no se rompe la app
    }
  }

  static String? leer(String zona, String clave) => _leer()[zona]?[clave];

  static void escribir(String zona, String clave, String? valor) {
    final datos = _leer();
    datos.putIfAbsent(zona, () => <String, String>{});
    if (valor == null) {
      datos[zona]!.remove(clave);
    } else {
      datos[zona]![clave] = valor;
    }
    _guardar();
  }
}

/// Puente con el codigo nativo. En Android habla con Kotlin; en escritorio
/// usa un fichero de ajustes y el tunel todavia no esta disponible.
class Nativo {
  static const MethodChannel _canal = MethodChannel('geoid/nativo');
  static const EventChannel _estado = EventChannel('geoid/estado');

  /// Version real del binario: la inyecta el CI al compilar (--dart-define).
  static const String _versionCompilada =
      String.fromEnvironment('APP_VERSION', defaultValue: '0.0.0');

  static String _versionEscritorio = _versionCompilada;

  static Future<String> version() async {
    if (!esAndroid) return _versionEscritorio;
    final v = await _canal.invokeMethod<String>('version');
    return v ?? '0';
  }

  static Future<String?> leer(String nombre, String clave) async {
    if (!esAndroid) return _PrefsArchivo.leer(nombre, clave);
    return _canal.invokeMethod<String>('prefsLeer', {
      'nombre': nombre,
      'clave': clave,
    });
  }

  static Future<void> guardar(String nombre, String clave, String? valor) async {
    if (!esAndroid) {
      _PrefsArchivo.escribir(nombre, clave, valor);
      return;
    }
    await _canal.invokeMethod('prefsGuardar', {
      'nombre': nombre,
      'clave': clave,
      'valor': valor,
    });
  }

  /// Arquitectura del telefono (arm64-v8a, armeabi-v7a, x86_64...).
  static void Function(bool)? _callbackVpn;
  static void Function()? _callbackArchivo;
  static bool _escuchando = false;

  /// Un unico receptor para todos los avisos nativos.
  static void _escuchar() {
    if (_escuchando || !esAndroid) return;
    _escuchando = true;
    _canal.setMethodCallHandler((llamada) async {
      switch (llamada.method) {
        case 'vpnConcedida':
          _callbackVpn?.call(llamada.arguments as bool? ?? false);
          break;
        case 'nuevoArchivo':
          _callbackArchivo?.call();
          break;
      }
      return null;
    });
  }

  /// Escucha la respuesta del dialogo de permiso de VPN.
  static void alConcederVpn(void Function(bool concedido) callback) {
    _callbackVpn = callback;
    _escuchar();
  }

  /// Avisa cuando llega un archivo mientras la app ya esta abierta.
  static void alRecibirArchivo(void Function() callback) {
    _callbackArchivo = callback;
    _escuchar();
  }

  /// Abre un enlace fuera de la app (Telegram, navegador...).
  static Future<void> abrirEnlace(String url) async {
    if (esAndroid) {
      try {
        await _canal.invokeMethod('abrirEnlace', {'url': url});
        return;
      } catch (_) {
        // se intenta por el navegador
      }
    }
    try {
      if (Platform.isWindows) {
        await Process.run('cmd', ['/c', 'start', '', url], runInShell: true);
      } else if (Platform.isMacOS) {
        await Process.run('open', [url]);
      } else if (Platform.isLinux) {
        await Process.run('xdg-open', [url]);
      }
    } catch (_) {}
  }

  /// Texto del .conf con el que han abierto la app (o null).
  static Future<String?> archivoEntrante() async {
    if (!esAndroid) return null;
    try {
      return await _canal.invokeMethod<String>('archivoEntrante');
    } catch (_) {
      return null;
    }
  }

  static Future<String> abi() async {
    if (!esAndroid) return '';
    try {
      return await _canal.invokeMethod<String>('abi') ?? '';
    } catch (_) {
      return '';
    }
  }

  static Future<List<AppInstalada>> aplicaciones() async {
    if (!esAndroid) return [];
    final lista = await _canal.invokeMethod<List<dynamic>>('listarApps');
    return (lista ?? []).map(AppInstalada.desde).toList();
  }

  static Future<String?> elegirArchivo() async {
    if (Platform.isWindows) return _abrirDialogoWindows();
    if (!esAndroid) return _leerConfDelPortapapeles();
    return _canal.invokeMethod<String>('elegirArchivo');
  }

  /// Selector de archivos nativo en Windows (dialogo clasico de Windows).
  static Future<String?> _abrirDialogoWindows() async {
    const guion = r'''
Add-Type -AssemblyName System.Windows.Forms
$d = New-Object System.Windows.Forms.OpenFileDialog
$d.Title = 'Elegir configuracion'
$d.Filter = 'Configuracion (*.conf)|*.conf|Todos los archivos (*.*)|*.*'
if ($d.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { Write-Output $d.FileName }
''';
    try {
      final resultado = await Process.run(
        'powershell',
        ['-NoProfile', '-STA', '-Command', guion],
      );
      final ruta = (resultado.stdout as String).trim();
      if (ruta.isEmpty) return null;
      final archivo = File(ruta);
      if (!await archivo.exists()) return null;
      return await archivo.readAsString();
    } catch (_) {
      return null;
    }
  }

  static Future<bool> prepararVpn() async {
    if (Platform.isWindows) return TunWindows.disponible;
    if (!esAndroid) return false;
    final listo = await _canal.invokeMethod<bool>('prepararVpn');
    return listo ?? false;
  }

  static Future<void> conectar({
    required String conf,
    required int mtu,
    String? dns,
    required List<String> apps,
    required bool filtrar,
  }) async {
    if (Platform.isWindows) {
      await TunWindows.conectar(conf, mtu);
      return;
    }
    if (!esAndroid) {
      throw UnsupportedError('escritorio');
    }
    await _canal.invokeMethod('conectar', {
      'conf': conf,
      'mtu': mtu,
      'dns': dns,
      'apps': apps,
      'filtrar': filtrar,
    });
  }

  static Future<void> desconectar() async {
    if (Platform.isWindows) return TunWindows.desconectar();
    if (!esAndroid) return;
    await _canal.invokeMethod('desconectar');
  }

  /// Estado de la VPN automatica por aplicacion.
  static Future<Map<String, dynamic>> autoVpnEstado() async {
    if (!esAndroid) {
      return {
        'activado': false,
        'permisoUso': false,
        'permisoNotificaciones': false,
      };
    }
    try {
      final r = await _canal.invokeMethod<dynamic>('autoVpnEstado');
      if (r is Map) return Map<String, dynamic>.from(r);
    } catch (_) {}
    return {
      'activado': false,
      'permisoUso': false,
      'permisoNotificaciones': false,
    };
  }

  /// Activa o desactiva la VPN automatica por aplicacion.
  static Future<Map<String, dynamic>> autoVpnActivar(bool valor) async {
    if (!esAndroid) {
      return {
        'activado': false,
        'permisoUso': false,
        'permisoNotificaciones': false,
      };
    }
    try {
      final r = await _canal.invokeMethod<dynamic>(
        'autoVpnActivar',
        {'activado': valor},
      );
      if (r is Map) return Map<String, dynamic>.from(r);
    } catch (_) {}
    return {
      'activado': false,
      'permisoUso': false,
      'permisoNotificaciones': false,
    };
  }

  static Future<void> autoVpnAbrirAjustesUso() async {
    if (!esAndroid) return;
    try {
      await _canal.invokeMethod('autoVpnAbrirAjustesUso');
    } catch (_) {}
  }

  /// Mantener (o no) la VPN lista mientras se ve la pantalla de inicio.
  static Future<Map<String, dynamic>> autoVpnEnInicio(bool valor) async {
    if (!esAndroid) {
      return {
        'activado': false,
        'permisoUso': false,
        'permisoNotificaciones': false,
        'enInicio': false,
      };
    }
    try {
      final r = await _canal.invokeMethod<dynamic>(
        'autoVpnEnInicio',
        {'valor': valor},
      );
      if (r is Map) return Map<String, dynamic>.from(r);
    } catch (_) {}
    return {
      'activado': false,
      'permisoUso': false,
      'permisoNotificaciones': false,
      'enInicio': valor,
    };
  }

  static Future<void> autoVpnAbrirAjustesNotificaciones() async {
    if (!esAndroid) return;
    try {
      await _canal.invokeMethod('autoVpnAbrirAjustesNotificaciones');
    } catch (_) {}
  }

  static Future<String> stats() async {
    if (Platform.isWindows) {
      return '${TunWindows.rxBytes};${TunWindows.txBytes}';
    }
    if (!esAndroid) return '';
    final crudo = await _canal.invokeMethod<String>('stats');
    return crudo ?? '';
  }

  static Future<void> descargar(String url, String nombre) async {
    if (!esAndroid) {
      // En escritorio se abre la pagina de descargas del navegador.
      if (Platform.isWindows) {
        await Process.run('cmd', ['/c', 'start', '', url], runInShell: true);
      } else if (Platform.isMacOS) {
        await Process.run('open', [url]);
      } else {
        await Process.run('xdg-open', [url]);
      }
      return;
    }
    await _canal.invokeMethod('descargar', {'url': url, 'nombre': nombre});
  }



  /// Avisos de estado del tunel: {activo: bool, error: String?}
  static Stream<Map<String, dynamic>> estado() {
    if (Platform.isWindows) return TunWindows.avisos;
    if (!esAndroid) {
      return Stream<Map<String, dynamic>>.value({'activo': false, 'error': null});
    }
    return _estado.receiveBroadcastStream().map((evento) {
      final mapa = Map<String, dynamic>.from(evento as Map);
      return mapa;
    });
  }

  /// En escritorio no hay selector de ficheros nativo: se pide pegar el texto.
  static Future<String?> _leerConfDelPortapapeles() async {
    final datos = await Clipboard.getData(Clipboard.kTextPlain);
    final texto = datos?.text ?? '';
    if (texto.toLowerCase().contains('[interface]')) return texto;
    return null;
  }
}
