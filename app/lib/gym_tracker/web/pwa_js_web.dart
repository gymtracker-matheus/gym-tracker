import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import '../revision.dart' show kGtPublicBuild;

JSObject? get _pwa => globalContext.getProperty<JSObject?>('gtPwa'.toJS);

void listen(void Function(String json) cb) {
  globalContext.setProperty('gtPwaListener'.toJS, ((JSString s) => cb(s.toDart)).toJS);
}

String? readState() {
  final p = _pwa;
  if (p == null) return null;
  try {
    final r = p.callMethod<JSString?>('stateJson'.toJS);
    return r?.toDart;
  } catch (_) {
    return null;
  }
}

/// Medidas da janela e último toque vistos pelo navegador (gt_pwa.js), em JSON.
String? viewportJson() {
  final p = _pwa;
  if (p == null) return null;
  try {
    return p.callMethod<JSString?>('viewportJson'.toJS)?.toDart;
  } catch (_) {
    return null;
  }
}

void call(String method) {
  final p = _pwa;
  if (p == null) return;
  try {
    p.callMethod<JSAny?>(method.toJS);
  } catch (_) {}
}

void onHidden(void Function() cb) {
  web.document.addEventListener(
      'visibilitychange',
      ((web.Event _) {
        if (web.document.visibilityState == 'hidden') cb();
      }).toJS);
  web.window.addEventListener('pagehide', ((web.Event _) => cb()).toJS);
}

Future<String> saveFile(String name, Uint8List bytes, String mime) async {
  final p = _pwa;
  if (p == null) return 'indisponivel';
  try {
    final r = await p.callMethod<JSPromise<JSString>>('saveFile'.toJS, name.toJS, bytes.toJS, mime.toJS).toDart;
    return r.toDart;
  } catch (e) {
    return 'erro: $e';
  }
}

bool testMode() => !kGtPublicBuild && Uri.base.queryParameters['gt_test'] == '1';

void registerTestHook(String name, String Function(String arg) fn) {
  if (kGtPublicBuild) return;
  var hooks = globalContext.getProperty<JSObject?>('gtTest'.toJS);
  if (hooks == null) {
    hooks = JSObject();
    globalContext.setProperty('gtTest'.toJS, hooks);
  }
  hooks.setProperty(name.toJS, ((JSString a) => fn(a.toDart).toJS).toJS);
}

/// Busca um arquivo de texto relativo à página (mesma origem). Null se não existir (ex.: 404).
Future<String?> fetchText(String relativePath) async {
  try {
    final url = Uri.base.resolve(relativePath).replace(query: '').toString().replaceAll(RegExp(r'\?$'), '');
    final r = await web.window.fetch(url.toJS, web.RequestInit(cache: 'no-store')).toDart;
    if (!r.ok) return null;
    return (await r.text().toDart).toDart;
  } catch (_) {
    return null;
  }
}
