// GYM TRACKER V1 — testes automatizados da R001 (persistência, migração, indicador,
// divisão semanal, backup/restauração, cronômetro).

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gymmane/gym_tracker/backup/gt_backup.dart';
import 'package:gymmane/gym_tracker/persistence/backend.dart';
import 'package:gymmane/gym_tracker/persistence/gt_persistence.dart';
import 'package:gymmane/gym_tracker/split_config.dart';
import 'package:gymmane/models/live_session.dart';
import 'package:gymmane/models/workout.dart';
import 'package:gymmane/services/local_store.dart';
import 'package:gymmane/state/fit_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

String legacyState({int sessions = 3}) => jsonEncode({
      'profile': {'name': 'Teste'},
      'units': 'kg',
      'rest': 90,
      'sessions': [
        for (var i = 0; i < sessions; i++)
          LoggedSession(DateTime(2026, 11, 1 + i), 3600, [
            LoggedExercise('barbell-bench-press', 'Supino', 'chest', [LoggedSet(8, 60), LoggedSet(6, 70)]),
          ]).toJson(),
      ],
      'routines': [Routine('r1', 'Antiga', ['barbell-bench-press']).toJson()],
      'bodyweight': [BodyweightEntry(DateTime(2026, 11, 2), 82.5).toJson()],
    });


// R002: a divisão pessoal saiu do código. Os testes usam uma divisão FICTÍCIA no mesmo formato.
const kDemoSplitText = '''
{"protocolo":"gym-tracker-ia","tipo":"planejamento","dados":{
 "divisao":{"id":"div-teste","nome":"Divisão de teste","dias":[
  {"dia_semana":1,"ficha_id":"fic-a"},{"dia_semana":2,"ficha_id":"fic-b"},{"dia_semana":3,"ficha_id":"fic-c"},
  {"dia_semana":4,"ficha_id":"fic-d"},{"dia_semana":5,"ficha_id":"fic-e"},{"dia_semana":6,"ficha_id":"fic-f"},
  {"dia_semana":7,"ficha_id":"fic-g"}]},
 "fichas":[{"id":"fic-a","nome":"Treino A — Inferiores","itens":[]},{"id":"fic-b","nome":"Treino B","itens":[]},
  {"id":"fic-c","nome":"Treino C","itens":[]},{"id":"fic-d","nome":"Treino D","itens":[]},
  {"id":"fic-e","nome":"Treino E","itens":[]},{"id":"fic-f","nome":"Treino F","itens":[]},
  {"id":"fic-g","nome":"Treino G","itens":[]}]}}
''';
SplitConfig get kDemoSplit => parseSplitConfig(kDemoSplitText).config!;
SplitResult applyDemoSplit() => applySplitConfig(fit, kDemoSplit);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => saveStatus.reset());

  group('IndexedDB (contrato via backend em memória)', () {
    test('criação do banco e primeira gravação confirmada', () async {
      final b = MemoryBackend();
      final p = GtPersistence(b, status: saveStatus);
      final r = await p.open();
      expect(b.opened, isTrue);
      expect(r.source, 'empty');
      await p.write('{"a":1}');
      expect(saveStatus.state, SaveState.saved);
      expect(saveStatus.lastSavedAt, isNotNull);
      expect(b.state!.text, '{"a":1}');
      expect(b.state!.sha256, sha256Of('{"a":1}'));
    });

    test('persistência após recarga e após fechar/reabrir', () async {
      final b = MemoryBackend();
      final p1 = GtPersistence(b);
      await p1.open();
      await p1.write('{"treinos":5}');
      final p2 = GtPersistence(b); // nova instância = app reaberto
      final r = await p2.open();
      expect(r.source, 'indexeddb');
      expect(r.text, '{"treinos":5}');
    });

    test('gravações seguidas são agrupadas e a última vence', () async {
      final b = MemoryBackend();
      final p = GtPersistence(b);
      await p.open();
      final f1 = p.write('{"v":1}');
      final f2 = p.write('{"v":2}');
      final f3 = p.write('{"v":3}');
      await Future.wait([f1, f2, f3]);
      expect(b.state!.text, '{"v":3}');
      expect(b.writes, lessThanOrEqualTo(2));
    });

    test('banco indisponível lança erro tratável', () async {
      final b = MemoryBackend()..failOpen = PersistenceFailure.unavailable;
      expect(() => GtPersistence(b).open(), throwsA(isA<PersistenceError>()));
    });
  });

  group('Migração do localStorage', () {
    test('migração completa em 7 etapas, origem preservada', () async {
      final b = MemoryBackend();
      final p = GtPersistence(b);
      final legacy = legacyState();
      final r = await p.open(legacyText: legacy);
      expect(r.source, 'migrated');
      expect(r.text, legacy);
      expect(p.migration!.ok, isTrue);
      expect(p.migration!.steps.length, 7);
      expect(p.migration!.counts['sessions'], 3);
      expect(b.legacy[GtPersistence.legacyKey], legacy, reason: 'cópia de segurança dos dados antigos');
      expect(b.meta['migration'], isNotNull);
      expect(b.snapshots.values.any((s) => s.reason == 'pos-migracao'), isTrue);
      // Segunda abertura não migra de novo.
      final r2 = await GtPersistence(b).open(legacyText: legacy);
      expect(r2.source, 'indexeddb');
    });

    test('falha durante a migração mantém os dados antigos em uso', () async {
      final b = MemoryBackend()..failLegacyBackup = true;
      final legacy = legacyState();
      final r = await GtPersistence(b).open(legacyText: legacy);
      expect(r.source, 'legacy-fallback');
      expect(r.text, legacy);
      expect(b.state, isNull, reason: 'nada foi importado pela metade');
      expect(b.meta['migrationFailure'], isNotNull);
      expect(b.meta['migration'], isNull, reason: 'nova tentativa na próxima abertura');
    });

    test('falha na gravação da migração também preserva a origem', () async {
      final b = MemoryBackend()..failNextWrite = PersistenceFailure.quota;
      final r = await GtPersistence(b).open(legacyText: legacyState());
      expect(r.source, 'legacy-fallback');
    });

    test('integridade divergente após importação é detectada', () async {
      final b = MemoryBackend()..corruptOnWrite = true;
      final r = await GtPersistence(b).open(legacyText: legacyState());
      expect(r.source, 'legacy-fallback');
    });

    test('JSON legado inválido não é migrado (R002: cópia preservada, banco começa vazio)', () async {
      final b = MemoryBackend();
      final r = await GtPersistence(b).open(legacyText: '{quebrado');
      expect(r.source, 'empty');
      expect(b.state, isNull);
      expect(b.legacy[GtPersistence.corruptLegacyKey], '{quebrado');
    });
  });

  group('Falhas de gravação e indicador', () {
    test('falha de gravação → erro → nova tentativa → salvo', () async {
      final b = MemoryBackend();
      final p = GtPersistence(b);
      await p.open();
      b.failNextWrite = PersistenceFailure.io;
      await p.write('{"x":1}');
      expect(saveStatus.state, SaveState.error);
      expect(saveStatus.failedWrites, 1);
      expect(b.state, isNull);
      await p.retry();
      expect(saveStatus.state, SaveState.saved);
      expect(b.state!.text, '{"x":1}');
    });

    test('armazenamento cheio gera mensagem específica', () async {
      final b = MemoryBackend();
      final p = GtPersistence(b);
      await p.open();
      b.failNextWrite = PersistenceFailure.quota;
      await p.write('{"x":2}');
      expect(saveStatus.state, SaveState.error);
      expect(saveStatus.failure, PersistenceFailure.quota);
      expect(saveStatus.message, contains('Armazenamento cheio'));
    });

    test('indicador: pendente → salvando → salvo, e pendente se houve alteração durante a gravação', () async {
      final b = MemoryBackend();
      final p = GtPersistence(b);
      await p.open();
      final seen = <SaveState>[];
      void l() => seen.add(saveStatus.state);
      saveStatus.addListener(l);
      saveStatus.markPending();
      final f = p.write('{"s":1}');
      saveStatus.markPending(); // alteração chega enquanto grava
      await f;
      saveStatus.removeListener(l);
      expect(seen.first, SaveState.pending);
      expect(seen, contains(SaveState.saving));
      expect(saveStatus.state, SaveState.pending, reason: 'ainda há alteração não gravada');
      await p.write('{"s":2}');
      expect(saveStatus.state, SaveState.saved);
    });

    test('registro principal corrompido é recuperado da cópia interna', () async {
      final b = MemoryBackend();
      final p = GtPersistence(b);
      await p.open();
      await p.write('{"bom":true}');
      await p.snapshot('teste');
      b.state = StateRecord(
          text: '{"bom":tr',
          sha256: 'x',
          length: 9,
          rev: 9,
          savedAt: DateTime.now(),
          schema: 1,
          appRevision: 'R001');
      final r = await GtPersistence(b).open();
      expect(r.source, 'snapshot');
      expect(r.text, '{"bom":true}');
      expect(b.meta['corruptState'], isNotNull);
    });

    test('cópias internas são limitadas', () async {
      final b = MemoryBackend();
      final p = GtPersistence(b, maxSnapshots: 3);
      await p.open();
      await p.write('{}');
      for (var i = 0; i < 6; i++) {
        await p.snapshot('s$i');
      }
      expect(b.snapshots.length, 3);
    });
  });

  group('Integração com o Store do app', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({'flutter.gymmane_v1': legacyState(sessions: 2)});
      await Store.instance.init();
    });
    tearDown(() => Store.instance.detachBackend());

    test('app carrega dados migrados e grava alterações no backend', () async {
      final b = MemoryBackend();
      await Store.instance.useBackend(b);
      expect(Store.instance.lastLoad!.source, 'migrated');
      fit.loadFromStore();
      expect(fit.sessions.length, 2);
      fit.addBodyweight(80.0);
      fit.persistNow();
      await Store.instance.flush();
      final saved = jsonDecode(b.state!.text) as Map<String, dynamic>;
      expect((saved['bodyweight'] as List).length, 2);
      expect(saveStatus.state, SaveState.saved);
      // localStorage antigo continua intacto.
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('gymmane_v1'), legacyState(sessions: 2));
    });

    test('configurações persistem (descanso e unidades)', () async {
      final b = MemoryBackend();
      await Store.instance.useBackend(b);
      fit.loadFromStore();
      fit.setRestSeconds(150);
      fit.persistNow();
      await Store.instance.flush();
      Store.instance.detachBackend();
      await Store.instance.useBackend(b);
      fit.setRestSeconds(60);
      fit.loadFromStore();
      expect(fit.restSeconds, 150);
    });
  });

  group('Divisão semanal (configuração)', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await Store.instance.init();
      fit.saveAndExit();
      fit.routines.clear();
      fit.weeklyPlan.clear();
      fit.gtMeta = {};
    });

    test('cria 7 fichas independentes, sem exercícios inventados', () {
      final r = applyDemoSplit();
      expect(r.applied, isTrue);
      expect(r.created, 7);
      expect(fit.routines.length, 7);
      expect(fit.routines.every((x) => x.exerciseIds.isEmpty), isTrue);
      expect(fit.routines.map((x) => x.id).toSet().length, 7);
      expect(fit.weeklyPlan[2], isNot(fit.weeklyPlan[5]), reason: 'terça ≠ sexta');
      expect(fit.weeklyPlan[3], isNot(fit.weeklyPlan[6]), reason: 'quarta ≠ sábado');
      expect(fit.routines.firstWhere((x) => x.id == fit.weeklyPlan[1]).name, contains('Inferiores'));
    });

    test('idempotente: não duplica nem sobrescreve edições do usuário', () {
      applyDemoSplit();
      fit.renameRoutine('fic-a', 'Pernas A (editada)');
      fit.toggleRoutineExercise('fic-a', fit.allExercises.first.id);
      final again = applyDemoSplit();
      expect(again.applied, isFalse);
      expect(fit.routines.length, 7);
      final legs = fit.routines.firstWhere((x) => x.id == 'fic-a');
      expect(legs.name, 'Pernas A (editada)');
      expect(legs.exerciseIds.length, 1);
    });

    test('marcador sobrevive à gravação/recarga (atualização de versão)', () async {
      final b = MemoryBackend();
      await Store.instance.useBackend(b);
      applyDemoSplit();
      fit.persistNow();
      await Store.instance.flush();
      fit.routines.clear();
      fit.gtMeta = {};
      Store.instance.detachBackend();
      await Store.instance.useBackend(b);
      fit.loadFromStore();
      expect(splitApplied(fit, 'div-teste'), isTrue);
      expect(applyDemoSplit().applied, isFalse);
      expect(fit.routines.where((x) => x.group == 'Divisão de teste').length, 7);
      Store.instance.detachBackend();
    });

    test('preserva dia já atribuído pelo usuário', () {
      final mine = fit.createRoutine('Minha ficha');
      fit.assignRoutineToDay(1, mine);
      final r = applyDemoSplit();
      expect(r.keptDays, [1]);
      expect(fit.weeklyPlan[1], mine);
      expect(fit.routines.length, 8);
    });

    test('divisão editável: remanejar dia', () {
      applyDemoSplit();
      fit.assignRoutineToDay(7, 'fic-a');
      expect(fit.weeklyPlan[7], 'fic-a');
    });
  });

  group('Backup e restauração', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await Store.instance.init();
      fit.saveAndExit();
      fit.sessions.clear();
      fit.bodyweight.clear();
      fit.routines.clear();
      fit.weeklyPlan.clear();
      fit.gtMeta = {};
    });
    tearDown(() => Store.instance.detachBackend());

    test('backup válido: versão, data, contagens e SHA-256', () {
      fit.addBodyweight(81);
      final text = buildBackup(fit.toJson(), deviceId: 'dev-teste', now: DateTime(2026, 12, 8, 10, 30));
      final m = jsonDecode(text) as Map<String, dynamic>;
      expect(m['formato'], kBackupFormat);
      expect(m['versao_formato'], 1);
      expect(m['criado_em_local'], '08/12/2026 10:30:00');
      final c = validateBackup(text);
      expect(c.ok, isTrue, reason: c.errors.join());
      expect(c.kind, 'gym-tracker');
      expect(c.counts['bodyweight'], 1);
    });

    test('rejeita JSON inválido, formato desconhecido, versão futura e adulteração', () {
      expect(validateBackup('{oops').ok, isFalse);
      expect(validateBackup('[]').ok, isFalse);
      expect(validateBackup('{"qualquer":1}').ok, isFalse);
      final good = jsonDecode(buildBackup(fit.toJson(), deviceId: 'd')) as Map<String, dynamic>;
      final future = {...good, 'versao_formato': 99};
      expect(validateBackup(jsonEncode(future)).errors.single, contains('mais nova'));
      final tampered = {...good};
      tampered['dados'] = {...(good['dados'] as Map), 'units': 'lb'};
      expect(validateBackup(jsonEncode(tampered)).errors.single, contains('SHA-256'));
    });

    test('rejeita registro interno ilegível', () {
      final bad = jsonEncode({
        'sessions': [
          {'sem': 'data'}
        ]
      });
      final c = validateBackup(bad);
      expect(c.ok, isFalse);
      expect(c.errors.first, contains('sessions'));
    });

    test('aceita backup original do GymMane com aviso', () {
      final c = validateBackup(legacyState());
      expect(c.ok, isTrue);
      expect(c.kind, 'gymmane');
      expect(c.warnings, isNotEmpty);
    });

    test('restauração cria cópia prévia e confirma a gravação', () async {
      final b = MemoryBackend();
      await Store.instance.useBackend(b);
      fit.loadFromStore();
      fit.addBodyweight(90);
      fit.persistNow();
      await Store.instance.flush();
      final check = validateBackup(legacyState(sessions: 4));
      final r = await restoreBackup(fit, check);
      expect(r.ok, isTrue, reason: r.message);
      expect(fit.sessions.length, 4);
      expect(b.snapshots.values.any((s) => s.reason == 'pre-restauracao'), isTrue);
      final saved = jsonDecode(b.state!.text) as Map<String, dynamic>;
      expect((saved['sessions'] as List).length, 4);
    });

    test('backup inválido não altera nada', () async {
      final b = MemoryBackend();
      await Store.instance.useBackend(b);
      fit.loadFromStore();
      fit.addBodyweight(70);
      fit.persistNow();
      await Store.instance.flush();
      final before = b.state!.text;
      final count = fit.bodyweight.length;
      final r = await restoreBackup(fit, validateBackup('{"sessions": 5}'));
      expect(r.ok, isFalse);
      expect(b.state!.text, before);
      expect(fit.bodyweight.length, count);
    });

    test('restauração é recusada durante treino em andamento', () async {
      fit.toggleRoutineExercise(fit.createRoutine('X'), fit.allExercises.first.id);
      fit.startRoutine(fit.routines.last);
      final r = await restoreBackup(fit, validateBackup(legacyState()));
      expect(r.ok, isFalse);
      expect(r.message, contains('treino'));
      fit.saveAndExit();
    });
  });

  group('Cronômetro por timestamps absolutos', () {
    test('descanso sobrevive à serialização (recarga)', () {
      final s = WorkoutSession()..restEndsAt = DateTime.now().add(const Duration(seconds: 75));
      final back = WorkoutSession.fromJson(jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>);
      expect(back.restRemaining, inInclusiveRange(74, 75));
    });

    test('descanso já encerrado durante a suspensão', () {
      final s = WorkoutSession()..restEndsAt = DateTime.now().subtract(const Duration(seconds: 5));
      final back = WorkoutSession.fromJson(jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>);
      expect(back.restRemaining, isNull);
    });
  });
}
