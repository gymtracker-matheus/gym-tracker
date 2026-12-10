// GYM TRACKER V1 — armazenamento de imagens (R003).
//
// Arquitetura única para foto de perfil, fotos de aparelhos e (próximas revisões) fotos de
// evolução corporal:
//  * os bytes ficam no IndexedDB (store `media`), como Uint8Array — nunca uma URL `blob:`,
//    que só vale enquanto a página está aberta;
//  * o id vem do conteúdo (`img-` + 24 hex do SHA-256): a mesma imagem não duplica e um id
//    nunca passa a apontar para outra imagem;
//  * a gravação só é considerada concluída depois de RELIDA e conferida (SHA-256);
//  * nada é apagado automaticamente: remover a foto do perfil ou de um aparelho apenas
//    desfaz a referência; a imagem continua recuperável em "Dados e segurança";
//  * cache em memória para o desenho síncrono dos widgets.

import 'dart:async';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';

import '../persistence/backend.dart';
import '../revision.dart';

const kMediaPrefix = 'img-';

bool isMediaRef(String v) => v.startsWith(kMediaPrefix) && v.length == kMediaPrefix.length + 24;

String mediaIdFor(Uint8List bytes) => '$kMediaPrefix${crypto.sha256.convert(bytes).toString().substring(0, 24)}';

String sniffMime(Uint8List b) {
  if (b.length >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) return 'image/jpeg';
  if (b.length >= 8 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47) return 'image/png';
  if (b.length >= 12 && b[0] == 0x52 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x46 && b[8] == 0x57) {
    return 'image/webp';
  }
  if (b.length >= 6 && b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46) return 'image/gif';
  if (b.length >= 12 && b[4] == 0x66 && b[5] == 0x74 && b[6] == 0x79 && b[7] == 0x70) return 'image/heic';
  return 'application/octet-stream';
}

/// Resultado de uma gravação verificada.
class MediaSaveResult {
  const MediaSaveResult(this.id, {this.stored = true, this.error});
  final String id;

  /// false = a imagem ficou só na memória (sem banco disponível ou falha de gravação).
  final bool stored;
  final String? error;
}

class GtMedia extends ChangeNotifier {
  GtMedia._();
  static final GtMedia instance = GtMedia._();

  PersistenceBackend? _backend;
  final Map<String, Uint8List> _cache = {};
  final Map<String, Future<Uint8List?>> _loading = {};

  /// Liga ao banco do app (IndexedDB na web; memória nos testes).
  void attach(PersistenceBackend? backend) {
    _backend = backend;
  }

  bool get persistent => _backend != null;

  @visibleForTesting
  void debugReset() {
    _backend = null;
    _cache.clear();
    _loading.clear();
  }

  /// Bytes já carregados (desenho síncrono). Null = ainda não carregado ou inexistente.
  Uint8List? bytesOf(String id) => _cache[id];

  /// Carrega do banco para a memória.
  Future<Uint8List?> load(String id) {
    final hit = _cache[id];
    if (hit != null) return Future.value(hit);
    final b = _backend;
    if (b == null) return Future.value(null);
    return _loading[id] ??= () async {
      try {
        final r = await b.readMedia(id);
        if (r == null || r.bytes.isEmpty) return null;
        _cache[id] = r.bytes;
        notifyListeners();
        return r.bytes;
      } catch (e) {
        debugPrint('GtMedia.load($id): $e');
        return null;
      } finally {
        unawaited(Future<void>.microtask(() => _loading.remove(id)));
      }
    }();
  }

  Future<void> preload(Iterable<String> ids) async {
    await Future.wait([for (final id in ids.where(isMediaRef).toSet()) load(id)]);
  }

  /// Guarda a imagem com verificação: grava, relê e compara o SHA-256.
  Future<MediaSaveResult> put(Uint8List bytes, {required String kind, String? mime}) async {
    final id = mediaIdFor(bytes);
    _cache[id] = bytes;
    final b = _backend;
    if (b == null) {
      notifyListeners();
      return MediaSaveResult(id, stored: false, error: 'banco indisponível');
    }
    final sha = crypto.sha256.convert(bytes).toString();
    try {
      final existing = await b.readMedia(id);
      if (existing == null || existing.sha256 != sha) {
        await b.writeMedia(MediaRecord(
          id: id,
          kind: kind,
          mime: mime ?? sniffMime(bytes),
          bytes: bytes,
          sha256: sha,
          createdAt: DateTime.now(),
          appRevision: kGtRevision,
        ));
        final back = await b.readMedia(id);
        if (back == null || crypto.sha256.convert(back.bytes).toString() != sha) {
          throw StateError('a imagem relida não confere');
        }
      }
      notifyListeners();
      return MediaSaveResult(id);
    } catch (e) {
      notifyListeners();
      return MediaSaveResult(id, stored: false, error: '$e');
    }
  }

  Future<List<MediaRecord>> list({String? kind}) async {
    final b = _backend;
    if (b == null) return const [];
    try {
      final all = await b.listMedia();
      return kind == null ? all : [for (final m in all) if (m.kind == kind) m];
    } catch (_) {
      return const [];
    }
  }

  Future<MediaRecord?> record(String id) async {
    final b = _backend;
    if (b == null) return null;
    try {
      return await b.readMedia(id);
    } catch (_) {
      return null;
    }
  }
}
