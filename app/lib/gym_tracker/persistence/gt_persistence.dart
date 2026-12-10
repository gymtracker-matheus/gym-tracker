// GYM TRACKER V1 — orquestração da persistência (R001).
//
// * Grava o estado inteiro do app num registro único e atômico (IndexedDB na web).
// * O status só vira "salvo" depois da confirmação da transação.
// * Migração única e verificada dos dados antigos do localStorage.
// * Cópias internas de recuperação (snapshots) — não substituem o backup exportado.

import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';

import '../revision.dart';
import 'backend.dart';

enum SaveState { idle, pending, saving, saved, error }

/// Estado real da persistência, observado pelo indicador global.
class SaveStatus extends ChangeNotifier {
  SaveState state = SaveState.idle;
  DateTime? lastSavedAt;
  PersistenceFailure? failure;
  String? message;
  String backendName = '—';
  int confirmedWrites = 0;
  int failedWrites = 0;

  /// Mensagens importantes da abertura (migração, recuperação de integridade…).
  final List<String> notices = [];

  bool _dirty = false;

  /// Há alteração ainda não entregue ao banco (debounce em curso).
  bool get dirty => _dirty;

  void markPending() {
    _dirty = true;
    if (state == SaveState.saving || state == SaveState.pending) return;
    state = SaveState.pending;
    notifyListeners();
  }

  void markSaving() {
    _dirty = false;
    state = SaveState.saving;
    notifyListeners();
  }

  void markSaved(DateTime at) {
    state = _dirty ? SaveState.pending : SaveState.saved;
    lastSavedAt = at;
    failure = null;
    message = null;
    confirmedWrites++;
    notifyListeners();
  }

  void markError(PersistenceFailure kind, String msg) {
    state = SaveState.error;
    failure = kind;
    message = msg;
    failedWrites++;
    notifyListeners();
  }

  void reset() {
    state = SaveState.idle;
    _dirty = false;
    lastSavedAt = null;
    failure = null;
    message = null;
    confirmedWrites = 0;
    failedWrites = 0;
    notices.clear();
    notifyListeners();
  }
}

/// Status global único (o indicador e a tela "Dados e segurança" o observam).
final SaveStatus saveStatus = SaveStatus();

String sha256Of(String text) => crypto.sha256.convert(utf8.encode(text)).toString();

/// Chaves de lista de primeiro nível usadas na validação por contagem.
const kCountedKeys = [
  'sessions',
  'routines',
  'bodyweight',
  'measures',
  'custom',
  'notes',
  'shots',
  'circuits',
  'places',
];

Map<String, int> countRecords(Map<String, dynamic> data) => {
      for (final k in kCountedKeys)
        k: switch (data[k]) {
          final List l => l.length,
          final Map m => m.length,
          _ => 0,
        },
      'live': data['live'] is Map ? 1 : 0,
    };

class MigrationReport {
  MigrationReport({required this.ok, required this.steps, this.counts = const {}, this.error});
  final bool ok;
  final List<String> steps;
  final Map<String, int> counts;
  final String? error;

  Map<String, Object?> toMap() => {
        'ok': ok,
        'steps': steps,
        'counts': counts,
        if (error != null) 'error': error,
        'at': DateTime.now().toUtc().toIso8601String(),
        'appRevision': kGtRevision,
      };
}

class LoadResult {
  LoadResult(this.text, this.source, {this.warning});
  final String? text;

  /// indexeddb · migrated · snapshot · empty · legacy-fallback
  final String source;
  final String? warning;
}

class GtPersistence {
  GtPersistence(this.backend,
      {SaveStatus? status, DateTime Function()? clock, this.maxSnapshots = 12, this.maxMilestones = 8})
      : status = status ?? saveStatus,
        _now = clock ?? DateTime.now;

  final PersistenceBackend backend;
  final SaveStatus status;
  final DateTime Function() _now;
  final int maxSnapshots;
  final int maxMilestones;

  static const int schemaVersion = 1;
  static const String legacyKey = 'flutter.gymmane_v1';

  int _rev = 0;
  String? _lastConfirmed;
  String? _pending;
  String? _failed;
  bool _running = false;
  Completer<void>? _idle;
  MigrationReport? migration;
  int _snapSeq = 0;

  String? get lastConfirmedText => _lastConfirmed;
  bool get busy => _running || _pending != null;

  StateRecord _record(String text) => StateRecord(
        text: text,
        sha256: sha256Of(text),
        length: text.length,
        rev: ++_rev,
        savedAt: _now(),
        schema: schemaVersion,
        appRevision: kGtRevision,
      );

  static bool isValid(StateRecord? r) {
    if (r == null) return false;
    if (r.length >= 0 && r.text.length != r.length) return false;
    if (r.sha256.isNotEmpty && sha256Of(r.text) != r.sha256) return false;
    try {
      return jsonDecode(r.text) is Map;
    } catch (_) {
      return false;
    }
  }

  /// Abre o banco e devolve o texto do estado a carregar.
  /// [legacyText] é o conteúdo atual do localStorage (ou null).
  Future<LoadResult> open({String? legacyText}) async {
    status.backendName = backend.name;
    await backend.open(); // lança PersistenceError se indisponível
    final rec = await backend.readState();

    if (rec != null) {
      _rev = rec.rev;
      if (isValid(rec)) {
        _lastConfirmed = rec.text;
        status.lastSavedAt = rec.savedAt;
        status.state = SaveState.saved;
        await _snapshotOnRevisionChange(rec);
        await _completeInterruptedMigration(rec, legacyText);
        return LoadResult(rec.text, 'indexeddb');
      }
      // Registro principal corrompido: guardar para análise e recuperar a cópia válida mais recente.
      await backend.writeMeta('corruptState', rec.toMap());
      for (final s in await backend.listSnapshots()) {
        if (isValid(s.state)) {
          const w = 'O registro principal falhou na verificação de integridade. '
              'Foi recuperada a cópia interna mais recente.';
          status.notices.add(w);
          await backend.writeMeta('lastRecovery', {
            'at': _now().toUtc().toIso8601String(),
            'from': s.id,
          });
          _lastConfirmed = null;
          return LoadResult(s.state.text, 'snapshot', warning: w);
        }
      }
      const w = 'O registro principal está corrompido e não há cópia interna válida.';
      status.notices.add(w);
      return LoadResult(null, 'empty', warning: w);
    }

    final migrated = await backend.readMeta('migration');
    if (legacyText != null && legacyText.isNotEmpty && migrated == null && !_isJsonObject(legacyText)) {
      // R002: dado antigo ilegível. Guardar uma cópia e começar com o banco vazio, sem voltar
      // ao localStorage (cuja próxima gravação substituiria o conteúdo antigo).
      try {
        await backend.writeLegacyBackup(corruptLegacyKey, legacyText);
        if (await backend.readLegacyBackup(corruptLegacyKey) != legacyText) {
          throw StateError('cópia do dado ilegível não confere');
        }
        await backend.writeMeta('migration', {
          'at': _now().toUtc().toIso8601String(),
          'skipped': 'dados antigos ilegíveis',
          'length': legacyText.length,
          'sha256': sha256Of(legacyText),
          'backupKey': corruptLegacyKey,
        });
      } catch (e) {
        status.notices.add('Dados antigos ilegíveis e não foi possível guardar uma cópia ($e). '
            'Nada foi alterado.');
        return LoadResult(legacyText, 'legacy-fallback', warning: '$e');
      }
      const w = 'Os dados antigos deste navegador estão ilegíveis (formato inválido). '
          'Uma cópia foi guardada no banco local e o original não foi apagado. '
          'O app começou sem registros; restaure um backup externo se tiver um.';
      status.notices.add(w);
      status.state = SaveState.idle;
      return LoadResult(null, 'empty', warning: w);
    }
    if (legacyText != null && legacyText.isNotEmpty && migrated == null) {
      final report = await migrateFromLegacy(legacyText);
      migration = report;
      if (report.ok) {
        status.notices.add('Dados antigos migrados do localStorage para IndexedDB '
            '(${report.counts['sessions'] ?? 0} treinos). A cópia antiga foi preservada.');
        return LoadResult(_lastConfirmed, 'migrated');
      }
      status.notices.add('A migração dos dados antigos falhou (${report.error}). '
          'Os dados antigos continuam intactos no localStorage e estão sendo usados.');
      return LoadResult(legacyText, 'legacy-fallback', warning: report.error);
    }
    status.state = SaveState.idle;
    return LoadResult(null, 'empty');
  }

  static const corruptLegacyKey = 'gymmane_v1#ilegivel';

  static bool _isJsonObject(String text) {
    try {
      return jsonDecode(text) is Map<String, dynamic>;
    } on FormatException {
      return false;
    }
  }

  /// Migração em 7 etapas: identificar → copiar → importar → validar → confirmar
  /// → preservar a origem → permitir recuperação (a origem nunca é apagada aqui).
  Future<MigrationReport> migrateFromLegacy(String legacyText) async {
    final steps = <String>[];
    Map<String, int> counts = const {};
    try {
      final decoded = jsonDecode(legacyText);
      if (decoded is! Map<String, dynamic>) throw const FormatException('conteúdo não é um objeto JSON');
      counts = countRecords(decoded);
      steps.add('1-identificado (${legacyText.length} caracteres)');

      await backend.writeLegacyBackup(legacyKey, legacyText);
      final copy = await backend.readLegacyBackup(legacyKey);
      if (copy != legacyText) throw StateError('cópia de segurança não confere');
      steps.add('2-copia-de-seguranca');

      final rec = _record(legacyText);
      await backend.writeState(rec);
      steps.add('3-importado');

      final back = await backend.readState();
      if (!isValid(back) || back!.sha256 != rec.sha256) throw StateError('verificação de integridade falhou');
      final backCounts = countRecords(jsonDecode(back.text) as Map<String, dynamic>);
      if (!mapEquals(backCounts, counts)) throw StateError('contagens divergentes: $backCounts ≠ $counts');
      steps.add('4-validado');

      _lastConfirmed = back.text;
      status.markSaved(back.savedAt);
      steps.add('5-confirmado');
      steps.add('6-origem-preservada');
      final report = MigrationReport(ok: true, steps: steps, counts: counts);
      await backend.writeMeta('migration', report.toMap());
      steps.add('7-registrado');
      await snapshot('pos-migracao');
      return report;
    } catch (e) {
      final report = MigrationReport(ok: false, steps: steps, counts: counts, error: '$e');
      try {
        await backend.writeMeta('migrationFailure', report.toMap());
      } catch (_) {}
      return report;
    }
  }

  /// R002-P01: a migração grava o estado (etapa 3) antes do registro (etapa 7). Se a página
  /// for fechada ou recarregada entre as duas (o WebKit recarrega uma vez ao instalar o Service
  /// Worker), os dados já estão no banco e a cópia do legado existe, mas faltam o registro e a
  /// cópia interna pós-migração. Na abertura seguinte essas etapas são concluídas.
  Future<void> _completeInterruptedMigration(StateRecord rec, String? legacyText) async {
    if (legacyText == null || legacyText.isEmpty) return;
    if (await backend.readMeta('migration') != null) return;
    if (await backend.readLegacyBackup(legacyKey) != legacyText) return;
    Map<String, int> counts = const {};
    try {
      final decoded = jsonDecode(legacyText);
      if (decoded is Map<String, dynamic>) counts = countRecords(decoded);
    } catch (_) {}
    final report = MigrationReport(ok: true, counts: counts, steps: [
      '1-identificado (${legacyText.length} caracteres)', '2-copia-de-seguranca', '3-importado',
      '4-validado (registro principal íntegro)', '5-confirmado', '6-origem-preservada',
      '7-registrado após interrupção',
    ]);
    await backend.writeMeta('migration', report.toMap());
    await snapshot('pos-migracao', text: rec.text);
  }

  Future<void> _snapshotOnRevisionChange(StateRecord rec) async {
    final last = await backend.readMeta('appRevision');
    if (last != kGtRevision) {
      if (last != null) await snapshot('atualizacao $last > $kGtRevision', text: rec.text);
      await backend.writeMeta('appRevision', kGtRevision);
    }
  }

  /// Enfileira a gravação do texto completo do estado. Gravações seguidas são
  /// agrupadas; apenas a mais recente é escrita.
  Future<void> write(String text) {
    if (text == _lastConfirmed && _pending == null && !_running) {
      return Future.value();
    }
    _pending = text;
    _failed = null;
    _idle ??= Completer<void>();
    final done = _idle!.future;
    unawaited(_kick());
    return done;
  }

  Future<void> _kick() async {
    if (_running) return;
    _running = true;
    try {
      while (_pending != null) {
        final text = _pending!;
        _pending = null;
        status.markSaving();
        try {
          final rec = _record(text);
          await backend.writeState(rec);
          _lastConfirmed = text;
          status.markSaved(rec.savedAt);
          await _dailySnapshot(text);
        } on PersistenceError catch (e) {
          _failed = _pending ?? text;
          _pending = null;
          status.markError(e.kind, _humanMessage(e));
        } catch (e) {
          _failed = _pending ?? text;
          _pending = null;
          status.markError(PersistenceFailure.io, 'Erro ao gravar: $e');
        }
      }
    } finally {
      _running = false;
      final c = _idle;
      _idle = null;
      c?.complete();
    }
  }

  /// Tenta novamente a última gravação que falhou.
  Future<void> retry() {
    final t = _failed;
    if (t == null) return Future.value();
    return write(t);
  }

  /// Aguarda a confirmação de tudo que está na fila.
  Future<void> flush() => _idle?.future ?? Future.value();

  static String _humanMessage(PersistenceError e) => switch (e.kind) {
        PersistenceFailure.quota =>
          'Armazenamento cheio: o navegador recusou a gravação. Libere espaço ou exporte um backup.',
        PersistenceFailure.unavailable => 'Banco de dados indisponível neste navegador.',
        PersistenceFailure.integrity => 'Falha de integridade na gravação.',
        PersistenceFailure.io => 'Erro ao gravar: ${e.message}',
      };

  Future<void> _dailySnapshot(String text) async {
    final today = _now().toIso8601String().substring(0, 10);
    final last = await backend.readMeta('lastDailySnapshot');
    if (last == today) return;
    await snapshot('diaria', text: text);
    await backend.writeMeta('lastDailySnapshot', today);
  }

  /// Cria uma cópia interna de recuperação. Fica no mesmo navegador: NÃO protege
  /// contra a limpeza dos dados do site. Para isso existe o backup exportado.
  Future<SnapshotRecord?> snapshot(String reason, {String? text}) async {
    final t = text ?? _lastConfirmed;
    if (t == null) return null;
    final now = _now();
    final snap = SnapshotRecord(
      id: 'snap-${now.millisecondsSinceEpoch}-${_snapSeq++}',
      at: now,
      reason: reason,
      state: StateRecord(
          text: t,
          sha256: sha256Of(t),
          length: t.length,
          rev: _rev,
          savedAt: now,
          schema: schemaVersion,
          appRevision: kGtRevision),
    );
    try {
      await backend.writeSnapshot(snap);
      // R003: as cópias de marco (antes de cada atualização, pós-migração) têm cota própria,
      // para que as cópias diárias/de rotina não as empurrem para fora.
      final all = await backend.listSnapshots();
      var regular = 0, marks = 0;
      for (final old in all) {
        final mark = old.reason.startsWith('atualizacao') || old.reason == 'pos-migracao';
        final keep = mark ? marks++ < maxMilestones : regular++ < maxSnapshots;
        if (!keep) await backend.deleteSnapshot(old.id);
      }
      return snap;
    } catch (e) {
      debugPrint('snapshot falhou: $e');
      return null;
    }
  }

  Future<List<SnapshotRecord>> snapshots() => backend.listSnapshots();
}
