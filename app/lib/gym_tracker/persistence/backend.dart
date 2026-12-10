// GYM TRACKER V1 — camada de persistência (R001).
// Interface comum a IndexedDB (web) e memória (testes na VM).

import 'dart:typed_data';

/// Tipo de falha de gravação/leitura, usado pelo indicador e pelos relatórios.
enum PersistenceFailure { quota, unavailable, integrity, io }

class PersistenceError implements Exception {
  PersistenceError(this.kind, this.message);
  final PersistenceFailure kind;
  final String message;

  @override
  String toString() => 'PersistenceError(${kind.name}): $message';
}

/// Registro principal do estado, gravado de forma atômica numa transação.
class StateRecord {
  const StateRecord({
    required this.text,
    required this.sha256,
    required this.length,
    required this.rev,
    required this.savedAt,
    required this.schema,
    required this.appRevision,
  });

  final String text;
  final String sha256;
  final int length;
  final int rev;
  final DateTime savedAt;
  final int schema;
  final String appRevision;

  Map<String, Object?> toMap() => {
        'text': text,
        'sha256': sha256,
        'length': length,
        'rev': rev,
        'savedAt': savedAt.toUtc().toIso8601String(),
        'schema': schema,
        'appRevision': appRevision,
      };

  static StateRecord? fromMap(Map<Object?, Object?>? m) {
    if (m == null) return null;
    final text = m['text'];
    if (text is! String) return null;
    return StateRecord(
      text: text,
      sha256: (m['sha256'] as String?) ?? '',
      length: (m['length'] as num?)?.toInt() ?? -1,
      rev: (m['rev'] as num?)?.toInt() ?? 0,
      savedAt: DateTime.tryParse((m['savedAt'] as String?) ?? '')?.toLocal() ?? DateTime.fromMillisecondsSinceEpoch(0),
      schema: (m['schema'] as num?)?.toInt() ?? 0,
      appRevision: (m['appRevision'] as String?) ?? '',
    );
  }
}

/// Cópia interna de recuperação (fica no mesmo navegador).
class SnapshotRecord {
  const SnapshotRecord({required this.id, required this.at, required this.reason, required this.state});
  final String id;
  final DateTime at;
  final String reason;
  final StateRecord state;

  Map<String, Object?> toMap() => {
        'id': id,
        'at': at.toUtc().toIso8601String(),
        'reason': reason,
        'state': state.toMap(),
      };

  static SnapshotRecord? fromMap(Map<Object?, Object?>? m) {
    if (m == null) return null;
    final st = StateRecord.fromMap((m['state'] as Map?)?.cast<Object?, Object?>());
    if (st == null) return null;
    return SnapshotRecord(
      id: (m['id'] as String?) ?? '',
      at: DateTime.tryParse((m['at'] as String?) ?? '')?.toLocal() ?? DateTime.fromMillisecondsSinceEpoch(0),
      reason: (m['reason'] as String?) ?? '',
      state: st,
    );
  }
}

/// Imagem guardada fora do estado principal (R003): perfil, aparelhos, evolução corporal.
/// Os bytes ficam no IndexedDB como Uint8Array (não como URL blob: temporária).
/// O id é derivado do conteúdo (SHA-256), então a mesma imagem nunca é duplicada e um
/// registro nunca é sobrescrito por outra imagem.
class MediaRecord {
  const MediaRecord({
    required this.id,
    required this.kind,
    required this.mime,
    required this.bytes,
    required this.sha256,
    required this.createdAt,
    this.appRevision = '',
  });

  final String id;

  /// perfil · aparelho · evolucao · outro
  final String kind;
  final String mime;
  final Uint8List bytes;
  final String sha256;
  final DateTime createdAt;
  final String appRevision;

  int get size => bytes.length;
}

class StorageInfo {
  const StorageInfo({this.usage, this.quota, this.persisted});
  final int? usage;
  final int? quota;
  final bool? persisted;
}

/// Contrato de armazenamento. Toda gravação só completa após a confirmação
/// efetiva da transação (IndexedDB `complete`).
abstract class PersistenceBackend {
  String get name;

  /// Abre/cria o banco (versionado). Lança [PersistenceError] se indisponível.
  Future<void> open();

  int get dbVersion;

  Future<StateRecord?> readState();
  Future<void> writeState(StateRecord record);

  Future<void> writeSnapshot(SnapshotRecord snap);
  Future<List<SnapshotRecord>> listSnapshots();
  Future<void> deleteSnapshot(String id);

  Future<Object?> readMeta(String key);
  Future<void> writeMeta(String key, Object? value);

  /// Cópia de segurança dos dados antigos do localStorage (migração).
  Future<void> writeLegacyBackup(String key, String text);
  Future<String?> readLegacyBackup(String key);

  Future<StorageInfo> estimate();
  Future<bool> requestPersist();

  /// Imagens (R003). Gravação só completa após a confirmação da transação.
  Future<void> writeMedia(MediaRecord record);
  Future<MediaRecord?> readMedia(String id);
  Future<List<MediaRecord>> listMedia();
}

/// Backend em memória com injeção de falhas — usado nos testes automatizados.
class MemoryBackend implements PersistenceBackend {
  StateRecord? state;
  final Map<String, SnapshotRecord> snapshots = {};
  final Map<String, Object?> meta = {};
  final Map<String, String> legacy = {};
  final Map<String, MediaRecord> media = {};
  bool failMedia = false;
  bool opened = false;

  // Injeção de falhas.
  PersistenceFailure? failOpen;
  PersistenceFailure? failNextWrite;
  int failWrites = 0;
  PersistenceFailure failWritesKind = PersistenceFailure.io;
  bool failLegacyBackup = false;
  bool corruptOnWrite = false;
  bool persistGranted = true;
  int writes = 0;

  @override
  String get name => 'memory';

  @override
  int get dbVersion => 1;

  @override
  Future<void> open() async {
    if (failOpen != null) throw PersistenceError(failOpen!, 'open falhou (simulado)');
    opened = true;
  }

  @override
  Future<StateRecord?> readState() async => state;

  @override
  Future<void> writeState(StateRecord record) async {
    await Future<void>.delayed(Duration.zero);
    if (failNextWrite != null) {
      final k = failNextWrite!;
      failNextWrite = null;
      throw PersistenceError(k, 'gravação falhou (simulado)');
    }
    if (failWrites > 0) {
      failWrites--;
      throw PersistenceError(failWritesKind, 'gravação falhou (simulado)');
    }
    writes++;
    state = corruptOnWrite
        ? StateRecord(
            text: '${record.text.substring(0, record.text.length ~/ 2)}#',
            sha256: record.sha256,
            length: record.length,
            rev: record.rev,
            savedAt: record.savedAt,
            schema: record.schema,
            appRevision: record.appRevision)
        : record;
  }

  @override
  Future<void> writeSnapshot(SnapshotRecord snap) async => snapshots[snap.id] = snap;

  @override
  Future<List<SnapshotRecord>> listSnapshots() async =>
      snapshots.values.toList()..sort((a, b) => b.at.compareTo(a.at));

  @override
  Future<void> deleteSnapshot(String id) async => snapshots.remove(id);

  @override
  Future<Object?> readMeta(String key) async => meta[key];

  @override
  Future<void> writeMeta(String key, Object? value) async => meta[key] = value;

  @override
  Future<void> writeLegacyBackup(String key, String text) async {
    if (failLegacyBackup) throw PersistenceError(PersistenceFailure.io, 'cópia legada falhou (simulado)');
    legacy[key] = text;
  }

  @override
  Future<String?> readLegacyBackup(String key) async => legacy[key];

  @override
  Future<StorageInfo> estimate() async =>
      StorageInfo(usage: state?.length ?? 0, quota: 1 << 30, persisted: persistGranted);

  @override
  Future<bool> requestPersist() async => persistGranted;

  @override
  Future<void> writeMedia(MediaRecord record) async {
    await Future<void>.delayed(Duration.zero);
    if (failMedia) throw PersistenceError(PersistenceFailure.quota, 'gravação de imagem falhou (simulado)');
    media[record.id] = MediaRecord(
        id: record.id,
        kind: record.kind,
        mime: record.mime,
        bytes: Uint8List.fromList(record.bytes),
        sha256: record.sha256,
        createdAt: record.createdAt,
        appRevision: record.appRevision);
  }

  @override
  Future<MediaRecord?> readMedia(String id) async => media[id];

  @override
  Future<List<MediaRecord>> listMedia() async =>
      media.values.toList()..sort((a, b) => b.createdAt.compareTo(a.createdAt));
}
