import 'dart:io';

import 'package:flutter/material.dart';

import '../i18n.dart';
import '../services/ajustes.dart';
import '../services/nativo.dart';
import '../theme.dart';

/// Ajustes de la app: idioma, tema y "Acerca de".
class AjustesScreen extends StatefulWidget {
  AjustesScreen({super.key});

  @override
  State<AjustesScreen> createState() => _AjustesScreenState();
}

class _AjustesScreenState extends State<AjustesScreen>
    with WidgetsBindingObserver {
  String _version = '';
  Map<String, dynamic> _auto = {};

  static const String _sistema = '__sistema__';

  static const Map<String, String> _nombres = {
    'es': 'Español',
    'en': 'English',
    'ru': 'Русский',
    'fr': 'Français',
    'de': 'Deutsch',
    'it': 'Italiano',
    'ja': '日本語',
    'ko': '한국어',
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Nativo.version().then((v) {
      if (mounted) setState(() => _version = v);
    });
    _leerAutoVpn();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState estado) {
    if (estado == AppLifecycleState.resumed) _leerAutoVpn();
  }

  Future<void> _leerAutoVpn() async {
    if (!Platform.isAndroid) return;
    final estado = await Nativo.autoVpnEstado();
    if (!mounted) return;
    Ajustes.autoVpn.value = estado['activado'] == true;
    setState(() => _auto = estado);
  }

  bool get _autoIncompleto =>
      Ajustes.autoVpn.value &&
      (_auto['permisoUso'] != true || _auto['permisoNotificaciones'] != true);

  String _textoAutoVpn() {
    final base = t('auto_vpn_detalle');
    if (!Ajustes.autoVpn.value || _auto.isEmpty) return base;
    final faltan = <String>[];
    if (_auto['permisoUso'] != true) faltan.add(t('auto_vpn_uso'));
    if (_auto['permisoNotificaciones'] != true) faltan.add(t('auto_vpn_notif'));
    if (faltan.isEmpty) return '${t('auto_vpn_activa')} $base';
    return '${t('auto_vpn_falta')} ${faltan.join(', ')}.';
  }

  Future<void> _cambiarAutoVpn(bool valor) async {
    try {
      final estado = await Nativo.autoVpnActivar(valor);
      Ajustes.autoVpn.value = estado['activado'] == true;
      if (!mounted) return;
      setState(() => _auto = estado);
      if (!Ajustes.autoVpn.value) return;
      final uso = estado['permisoUso'] == true;
      final notif = estado['permisoNotificaciones'] == true;
      if (!uso || !notif) {
        await _dialogoPermisosAuto(uso, notif);
      }
    } catch (_) {
      if (mounted) setState(() => _auto = {});
    }
  }

  Future<void> _cambiarAutoInicio(bool valor) async {
    final estado = await Nativo.autoVpnEnInicio(valor);
    if (!mounted) return;
    setState(() => _auto = estado);
  }

  Future<void> _dialogoPermisosAuto(bool uso, bool notif) async {
    final elegido = await showDialog<String>(
      context: context,
      builder: (dialogo) => AlertDialog(
        backgroundColor: GeoidColors.panel,
        title: Text(
          t('auto_vpn_permisos_titulo'),
          style: TextStyle(color: GeoidColors.texto, fontSize: 16),
        ),
        content: Text(
          t('auto_vpn_permisos_texto'),
          style: TextStyle(
            color: GeoidColors.textoSuave,
            fontSize: 13,
            height: 1.35,
          ),
        ),
        actions: [
          if (!uso)
            TextButton(
              onPressed: () => Navigator.of(dialogo).pop('uso'),
              child: Text(
                t('auto_vpn_abrir_uso'),
                style: TextStyle(color: GeoidColors.acento),
              ),
            ),
          if (!notif)
            TextButton(
              onPressed: () => Navigator.of(dialogo).pop('notif'),
              child: Text(
                t('auto_vpn_abrir_notif'),
                style: TextStyle(color: GeoidColors.acento),
              ),
            ),
          TextButton(
            onPressed: () => Navigator.of(dialogo).pop(),
            child: Text(
              t('cerrar'),
              style: TextStyle(color: GeoidColors.textoSuave),
            ),
          ),
        ],
      ),
    );
    if (elegido == 'uso') {
      await Nativo.autoVpnAbrirAjustesUso();
    } else if (elegido == 'notif') {
      await Nativo.autoVpnAbrirAjustesNotificaciones();
    }
    await _leerAutoVpn();
  }

  @override
  Widget build(BuildContext context) {
    final esEscritorio = Platform.isWindows || Platform.isMacOS || Platform.isLinux;

    return Scaffold(
      backgroundColor: GeoidColors.fondo,
      appBar: AppBar(
        backgroundColor: GeoidColors.fondo,
        foregroundColor: GeoidColors.acento,
        elevation: 0,
        title: Text(
          t('configuracion'),
          style: TextStyle(fontSize: 16, letterSpacing: 1.2),
        ),
      ),
      body: ListView(
        padding: EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        children: [
          _fila(
            icono: Icons.translate,
            titulo: t('idioma'),
            valor: _nombreIdioma(I18n.idioma),
            alPulsar: _elegirIdioma,
          ),
          _fila(
            icono: Ajustes.oscuro.value ? Icons.dark_mode : Icons.light_mode,
            titulo: t('tema'),
            valor: Ajustes.oscuro.value ? t('tema_oscuro') : t('tema_claro'),
            alPulsar: _elegirTema,
          ),
          _interruptor(
            icono: Icons.block,
            titulo: t('bloquear_anuncios'),
            valor: Ajustes.bloqueo.value,
            alCambiar: (v) async {
              await Ajustes.ponerBloqueo(v);
              if (mounted) setState(() {});
            },
          ),
          if (Platform.isAndroid) ...[
            _interruptor(
              icono: Icons.swap_horiz,
              titulo: t('auto_vpn'),
              valor: Ajustes.autoVpn.value,
              alCambiar: _cambiarAutoVpn,
            ),
            Padding(
              padding: const EdgeInsets.only(left: 36, right: 8, bottom: 12),
              child: Text(
                _textoAutoVpn(),
                style: TextStyle(
                  color: _autoIncompleto
                      ? const Color(0xFFFFB74D)
                      : GeoidColors.textoSuave,
                  fontSize: 11,
                  height: 1.35,
                ),
              ),
            ),
            if (Ajustes.autoVpn.value) ...[
              _interruptor(
                icono: Icons.home_outlined,
                titulo: t('auto_vpn_inicio'),
                valor: _auto['enInicio'] != false,
                alCambiar: _cambiarAutoInicio,
              ),
              Padding(
                padding: const EdgeInsets.only(left: 36, right: 8, bottom: 12),
                child: Text(
                  t('auto_vpn_inicio_detalle'),
                  style: TextStyle(
                    color: GeoidColors.textoSuave,
                    fontSize: 11,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ],
          _fila(
            icono: Icons.info_outline,
            titulo: t('acerca_de'),
            valor: _version.isEmpty ? 'GeoiD-vpn' : 'GeoiD-vpn v$_version',
            alPulsar: _acercaDe,
          ),
          if (esEscritorio)
            _fila(
              icono: Icons.close,
              titulo: t('cerrar_app'),
              alPulsar: () => exit(0),
            ),
          SizedBox(height: 18),
          Row(
            children: [
              Icon(Icons.telegram, size: 15, color: GeoidColors.textoTenue),
              SizedBox(width: 8),
              Text(
                '@geoidvpn_bot',
                style: TextStyle(color: GeoidColors.textoTenue, fontSize: 12),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _nombreIdioma(String codigo) {
    return _nombres[codigo] ?? codigo.toUpperCase();
  }

  Future<void> _elegirIdioma() async {
    final elegido = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: GeoidColors.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (hoja) {
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              _tituloHoja(t('idioma')),
              _opcion(
                hoja,
                valor: _sistema,
                texto: t('idioma_sistema'),
                activo: Ajustes.idioma == null,
              ),
              for (final codigo in I18n.soportados)
                _opcion(
                  hoja,
                  valor: codigo,
                  texto: _nombres[codigo] ?? codigo,
                  activo: Ajustes.idioma == codigo,
                ),
              SizedBox(height: 10),
            ],
          ),
        );
      },
    );

    if (elegido == null) return;
    await Ajustes.ponerIdioma(elegido == _sistema ? null : elegido);
    if (mounted) setState(() {});
  }

  Future<void> _elegirTema() async {
    final elegido = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: GeoidColors.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (hoja) {
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              _tituloHoja(t('tema')),
              _opcion(
                hoja,
                valor: 'oscuro',
                texto: t('tema_oscuro'),
                activo: Ajustes.oscuro.value,
              ),
              _opcion(
                hoja,
                valor: 'claro',
                texto: t('tema_claro'),
                activo: !Ajustes.oscuro.value,
              ),
              SizedBox(height: 10),
            ],
          ),
        );
      },
    );

    if (elegido == null) return;
    await Ajustes.ponerOscuro(elegido == 'oscuro');
    if (mounted) setState(() {});
  }

  Widget _tituloHoja(String texto) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 20, 20, 8),
      child: Text(
        texto,
        style: TextStyle(
          color: GeoidColors.texto,
          fontSize: 15,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }

  Widget _opcion(
    BuildContext hoja, {
    required String valor,
    required String texto,
    required bool activo,
  }) {
    return ListTile(
      onTap: () => Navigator.of(hoja).pop(valor),
      title: Text(
        texto,
        style: TextStyle(
          color: activo ? GeoidColors.acento : GeoidColors.texto,
          fontSize: 14,
        ),
      ),
      trailing:
          activo ? Icon(Icons.check, color: GeoidColors.acento, size: 18) : null,
    );
  }

  void _acercaDe() {
    showDialog<void>(
      context: context,
      builder: (dialogo) => AlertDialog(
        backgroundColor: GeoidColors.panel,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: GeoidColors.borde),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 74,
              height: 74,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: GeoidColors.botonApagado,
                border: Border.all(color: GeoidColors.acento, width: 1.4),
              ),
              child: Icon(Icons.hub, color: GeoidColors.acento, size: 36),
            ),
            SizedBox(height: 14),
            Text(
              'GeoiD-vpn',
              style: TextStyle(
                color: GeoidColors.marca,
                fontSize: 18,
                letterSpacing: 1.6,
              ),
            ),
            SizedBox(height: 4),
            Text(
              _version.isEmpty ? '' : 'v$_version',
              style: TextStyle(color: GeoidColors.textoTenue, fontSize: 12),
            ),
            SizedBox(height: 16),
            Text(
              t('acerca_texto'),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: GeoidColors.textoSuave,
                fontSize: 12,
                height: 1.35,
              ),
            ),
            SizedBox(height: 14),
            Text(
              '@geoidvpn_bot',
              style: TextStyle(color: GeoidColors.marca, fontSize: 12),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogo).pop(),
            child: Text(
              t('cerrar'),
              style: TextStyle(color: GeoidColors.acento),
            ),
          ),
        ],
      ),
    );
  }

  Widget _interruptor({
    required IconData icono,
    required String titulo,
    required bool valor,
    required ValueChanged<bool> alCambiar,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: GeoidColors.linea)),
      ),
      child: Row(
        children: [
          Icon(icono, size: 20, color: GeoidColors.textoSuave),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              titulo,
              style: TextStyle(color: GeoidColors.texto, fontSize: 14),
            ),
          ),
          Switch(
            value: valor,
            onChanged: alCambiar,
            activeThumbColor: GeoidColors.acento,
          ),
        ],
      ),
    );
  }

  Widget _fila({
    required IconData icono,
    required String titulo,
    String? valor,
    VoidCallback? alPulsar,
  }) {
    return InkWell(
      onTap: alPulsar,
      child: Container(
        padding: EdgeInsets.symmetric(vertical: 16),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: GeoidColors.linea)),
        ),
        child: Row(
          children: [
            Icon(icono, size: 20, color: GeoidColors.textoSuave),
            SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    titulo,
                    style: TextStyle(color: GeoidColors.texto, fontSize: 14),
                  ),
                  if (valor != null && valor.isNotEmpty) ...[
                    SizedBox(height: 2),
                    Text(
                      valor,
                      style: TextStyle(
                        color: GeoidColors.textoSuave,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Icon(Icons.chevron_right,
                size: 20, color: GeoidColors.textoTenue),
          ],
        ),
      ),
    );
  }
}
