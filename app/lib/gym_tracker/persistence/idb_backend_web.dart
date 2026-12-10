// GYM TRACKER V1 — backend IndexedDB (somente web).

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'backend.dart';

PersistenceBackend? createPlatformBackend() => IdbBackend();

/// Banco `gym_tracker`, versão 1.
/// Stores: state, snapshots, meta, legacy_backup (migração), e estruturas
/// preparadas para as próximas revisões: media (fotografias), equipment
/// (aparelhos), cardio, imports (fichas JSON / protocolo IA).
class IdbBackend implements PersistenceBackend {
  static const dbName = 'gym_tracker';
  static const version = 1;
  static const stores = ['state', 'snapshots', 'meta', 'legacy_backup', 'media', 'equipment', 'cardio', 'imports'];

  web.IDBDatabase? _db;

  @override
  String get name => 'IndexedDB';

  @override
  int get dbVersion => version;

  static PersistenceError _err(Object? e, String what) {
    var name = '';
    var msg = '$e';
    if (e != null) {
      try {
        final d = (e as JSAny) as web.DOMException;
        name = d.name;
        msg = d.message;
      } catch (_) {}
    }
    final kind = name == 'QuotaExceededError'
        ? PersistenceFailure.quota
        : (name == 'InvalidStateError' || name == 'UnknownError' || name == 'SecurityError')
            ? PersistenceFailure.unavailable
            : PersistenceFailure.io;
    return PersistenceError(kind, '$what: ${name.isEmpty ? '' : '$name — '}$msg');
  }

  @override
  Future<void> open() async {
    final factory = web.window.indexedDB;
    final c = Completer<void>();
    late final web.IDBOpenDBRequest req;
    try {
      req = factory.open(dbName, version);
    } catch (e) {
      throw PersistenceError(PersistenceFailure.unavailable, 'IndexedDB indisponível: $e');
    }
    req.onupgradeneeded = ((web.IDBVersionChangeEvent _) {
      final db = req.result as web.IDBDatabase;
      for (final s in stores) {
        if (!db.objectStoreNames.contains(s)) db.createObjectStore(s);
      }
    }).toJS;
    req.onsuccess = ((web.Event _) {
      final db = req.result as web.IDBDatabase;
      db.onversionchange = ((web.Event _) => db.close()).toJS;
      _db = db;
      if (!c.isCompleted) c.complete();
    }).toJS;
    req.onerror = ((web.Event _) {
      if (!c.isCompleted) c.completeError(_err(req.error, 'abrir banco'));
    }).toJS;
    req.onblocked = ((web.Event _) {
      // Outra aba mantém versão antiga aberta; o open continua aguardando.
    }).toJS;
    await c.future.timeout(const Duration(seconds: 15),
        onTimeout: () => throw PersistenceError(PersistenceFailure.unavailable, 'IndexedDB não respondeu'));
  }

  web.IDBDatabase get _d {
    final db = _db;
    if (db == null) throw PersistenceError(PersistenceFailure.unavailable, 'banco não aberto');
    return db;
  }

  Future<JSAny?> _read(String store, String key) async {
    final tx = _d.transaction(store.toJS, 'readonly');
    final req = tx.objectStore(store).get(key.toJS);
    return _await(req, 'ler $store');
  }

  Future<JSAny?> _await(web.IDBRequest req, String what) {
    final c = Completer<JSAny?>();
    req.onsuccess = ((web.Event _) => c.complete(req.result)).toJS;
    req.onerror = ((web.Event _) {
      if (!c.isCompleted) c.completeError(_err(req.error, what));
    }).toJS;
    return c.future;
  }

  /// Grava e só retorna após `complete` da transação (durabilidade confirmada).
  Future<void> _write(String store, void Function(web.IDBObjectStore s) op, String what) async {
    final web.IDBTransaction tx;
    try {
      tx = _d.transaction(store.toJS, 'readwrite');
    } catch (e) {
      throw _err(e, what);
    }
    final c = Completer<void>();
    tx.oncomplete = ((web.Event _) => c.complete()).toJS;
    tx.onerror = ((web.Event _) {
      if (!c.isCompleted) c.completeError(_err(tx.error, what));
    }).toJS;
    tx.onabort = ((web.Event _) {
      if (!c.isCompleted) c.completeError(_err(tx.error, '$what (abortada)'));
    }).toJS;
    try {
      op(tx.objectStore(store));
    } catch (e) {
      try {
        tx.abort();
      } catch (_) {}
      if (!c.isCompleted) c.completeError(_err(e, what));
    }
    return c.future;
  }

  static Map<Object?, Object?>? _map(JSAny? v) {
    if (v == null) return null;
    final d = v.dartify();
    return d is Map ? d.cast<Object?, Object?>() : null;
  }

  @override
  Future<StateRecord?> readState() async => StateRecord.fromMap(_map(await _read('state', 'main')));

  @override
  Future<void> writeState(StateRecord record) =>
      _write('state', (s) => s.put(record.toMap().jsify(), 'main'.toJS), 'gravar estado');

  @override
  Future<void> writeSnapshot(SnapshotRecord snap) =>
      _write('snapshots', (s) => s.put(snap.toMap().jsify(), snap.id.toJS), 'gravar cópia interna');

  @override
  Future<List<SnapshotRecord>> listSnapshots() async {
    final tx = _d.transaction('snapshots'.toJS, 'readonly');
    final res = await _await(tx.objectStore('snapshots').getAll(), 'listar cópias');
    final out = <SnapshotRecord>[];
    if (res != null) {
      for (final item in (res as JSArray<JSAny?>).toDart) {
        final s = SnapshotRecord.fromMap(_map(item));
        if (s != null) out.add(s);
      }
    }
    out.sort((a, b) => b.at.compareTo(a.at));
    return out;
  }

  @override
  Future<void> deleteSnapshot(String id) => _write('snapshots', (s) => s.delete(id.toJS), 'apagar cópia');

  @override
  Future<Object?> readMeta(String key) async => (await _read('meta', key))?.dartify();

  @override
  Future<void> writeMeta(String key, Object? value) =>
      _write('meta', (s) => s.put(value.jsify(), key.toJS), 'gravar meta');

  @override
  Future<void> writeLegacyBackup(String key, String text) =>
      _write('legacy_backup', (s) => s.put(text.toJS, key.toJS), 'copiar dados antigos');

  @override
  Future<String?> readLegacyBackup(String key) async => (await _read('legacy_backup', key))?.dartify() as String?;

  // ---- Imagens (R003) --------------------------------------------------------------------
  // Bytes gravados como Uint8Array dentro de um objeto simples (sem Blob: o WebKit do iOS
  // teve falhas históricas com Blob no IndexedDB; Uint8Array é clonável e persistente).

  static JSObject _mediaObj(MediaRecord r) {
    final o = JSObject();
    o['id'] = r.id.toJS;
    o['kind'] = r.kind.toJS;
    o['mime'] = r.mime.toJS;
    o['bytes'] = r.bytes.toJS;
    o['sha256'] = r.sha256.toJS;
    o['size'] = r.bytes.length.toJS;
    o['createdAt'] = r.createdAt.toUtc().toIso8601String().toJS;
    o['appRevision'] = r.appRevision.toJS;
    return o;
  }

  static MediaRecord? _mediaFrom(JSAny? v) {
    if (v == null || !v.isA<JSObject>()) return null;
    final o = v as JSObject;
    final b = o['bytes'];
    if (b == null || !b.isA<JSUint8Array>()) return null;
    String str(String k) {
      final x = o[k];
      return x != null && x.isA<JSString>() ? (x as JSString).toDart : '';
    }

    return MediaRecord(
      id: str('id'),
      kind: str('kind'),
      mime: str('mime'),
      bytes: Uint8List.fromList((b as JSUint8Array).toDart),
      sha256: str('sha256'),
      createdAt: DateTime.tryParse(str('createdAt'))?.toLocal() ?? DateTime.fromMillisecondsSinceEpoch(0),
      appRevision: str('appRevision'),
    );
  }

  @override
  Future<void> writeMedia(MediaRecord record) =>
      _write('media', (s) => s.put(_mediaObj(record), record.id.toJS), 'gravar imagem');

  @override
  Future<MediaRecord?> readMedia(String id) async => _mediaFrom(await _read('media', id));

  @override
  Future<List<MediaRecord>> listMedia() async {
    final tx = _d.transaction('media'.toJS, 'readonly');
    final res = await _await(tx.objectStore('media').getAll(), 'listar imagens');
    final out = <MediaRecord>[];
    if (res != null) {
      for (final item in (res as JSArray<JSAny?>).toDart) {
        final m = _mediaFrom(item);
        if (m != null) out.add(m);
      }
    }
    out.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return out;
  }

  @override
  Future<StorageInfo> estimate() async {
    try {
      final storage = web.window.navigator.getProperty<JSObject?>('storage'.toJS);
      if (storage == null) return const StorageInfo();
      final m = web.window.navigator.storage;
      final est = await m.estimate().toDart;
      bool? persisted;
      try {
        persisted = (await m.persisted().toDart).toDart;
      } catch (_) {}
      return StorageInfo(usage: est.usage.toInt(), quota: est.quota.toInt(), persisted: persisted);
    } catch (_) {
      return const StorageInfo();
    }
  }

  @override
  Future<bool> requestPersist() async {
    try {
      final storage = web.window.navigator.getProperty<JSObject?>('storage'.toJS);
      if (storage == null) return false;
      return (await web.window.navigator.storage.persist().toDart).toDart;
    } catch (_) {
      return false;
    }
  }
}
