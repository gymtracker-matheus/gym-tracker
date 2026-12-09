// GYM TRACKER V1 — ponte entre o app Flutter e a camada PWA (index.html + sw.js).

import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'pwa_js_stub.dart' if (dart.library.js_interop) 'pwa_js_web.dart' as js;

class PwaBridge extends ChangeNotifier {
  PwaBridge._();
  static final PwaBridge instance = PwaBridge._();

  bool supported = false;
  bool swActive = false;
  bool coreReady = false;
  int coreTotal = 0;
  int coreCached = 0;
  int libTotal = 0;
  int libCached = 0;
  int libFailed = 0;
  bool libDownloading = false;
  bool updateAvailable = false;
  bool updateInstalling = false;
  String? updateError;
  String? newRevision;
  String? newBuild;
  String swRevision = '';
  bool standalone = false;
  bool online = true;
  bool wakeLockSupported = false;
  bool wakeLockActive = false;
  String? lastError;

  /// Áreas seguras lidas do CSS (env(safe-area-inset-*)), em pixels lógicos.
  double safeTop = 0, safeRight = 0, safeBottom = 0, safeLeft = 0;

  bool get libComplete => libTotal > 0 && libCached >= libTotal;

  /// "Pronto para uso offline": SW ativo e todos os recursos essenciais confirmados no cache.
  bool get offlineReady => swActive && coreReady;

  /// Medidas da janela e último toque (diagnóstico de toque). Null fora da web.
  String? viewportJson() => kIsWeb ? js.viewportJson() : null;

  void init() {
    if (!kIsWeb) return;
    js.listen(_onState);
    final first = js.readState();
    if (first != null) _onState(first);
  }

  void _onState(String json) {
    try {
      final m = jsonDecode(json) as Map<String, dynamic>;
      supported = m['supported'] == true;
      swActive = m['swActive'] == true;
      coreReady = m['coreReady'] == true;
      coreTotal = (m['coreTotal'] as num?)?.toInt() ?? 0;
      coreCached = (m['coreCached'] as num?)?.toInt() ?? 0;
      libTotal = (m['libTotal'] as num?)?.toInt() ?? 0;
      libCached = (m['libCached'] as num?)?.toInt() ?? 0;
      libFailed = (m['libFailed'] as num?)?.toInt() ?? 0;
      libDownloading = m['libDownloading'] == true;
      updateAvailable = m['updateAvailable'] == true;
      updateInstalling = m['updateInstalling'] == true;
      updateError = m['updateError'] as String?;
      newRevision = m['newRevision'] as String?;
      newBuild = m['newBuild'] as String?;
      swRevision = (m['swRevision'] as String?) ?? '';
      standalone = m['standalone'] == true;
      online = m['online'] != false;
      wakeLockSupported = m['wakeLockSupported'] == true;
      wakeLockActive = m['wakeLockActive'] == true;
      lastError = m['error'] as String?;
      double d(String k) => ((m[k] as num?)?.toDouble() ?? 0).clamp(0, 200).toDouble();
      safeTop = d('safeTop');
      safeRight = d('safeRight');
      safeBottom = d('safeBottom');
      safeLeft = d('safeLeft');
      notifyListeners();
    } catch (e) {
      debugPrint('PwaBridge: estado inválido $e');
    }
  }

  void downloadLibrary() => js.call('downloadLibrary');
  void checkForUpdate() => js.call('checkForUpdate');
  void refreshStatus() => js.call('refreshStatus');

  /// Aplica a atualização em espera. O chamador garante que não há treino ativo
  /// e que as gravações foram confirmadas.
  void applyUpdate() => js.call('applyUpdate');

  /// Informa à camada JS se há treino em andamento (bloqueia recarga automática).
  void setSessionActive(bool on) => js.call(on ? 'sessionStarted' : 'sessionEnded');

  void setWakeLock(bool on) => js.call(on ? 'wakeLockOn' : 'wakeLockOff');

  /// Chama [cb] quando a página vai para segundo plano ou é fechada.
  void onHidden(void Function() cb) => js.onHidden(cb);

  /// Salva/compartilha um arquivo (Web Share com arquivos quando disponível; senão download).
  Future<String> saveFile(String name, Uint8List bytes, String mime) => js.saveFile(name, bytes, mime);

  bool get testMode => js.testMode();

  /// Lê um arquivo de texto da mesma origem (null se ausente).
  Future<String?> fetchText(String relativePath) => js.fetchText(relativePath);

  void registerTestHook(String name, String Function(String arg) fn) => js.registerTestHook(name, fn);
}
