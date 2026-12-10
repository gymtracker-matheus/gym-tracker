// GYM TRACKER V1 — testes automatizados da R003: imagens (foto do perfil e aparelhos),
// aparelhos, históricos independentes, revisões de ficha, substituição temporária e
// permanente, deixar para depois, apelidos, backup com imagens, cópias de marco.
//
// Dados fictícios. Nenhuma foto ou ficha pessoal.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gymmane/gym_tracker/backup/gt_backup.dart';
import 'package:gymmane/gym_tracker/media/gt_media.dart';
import 'package:gymmane/gym_tracker/media/photo_guard.dart';
import 'package:gymmane/gym_tracker/persistence/backend.dart';
import 'package:gymmane/gym_tracker/persistence/gt_persistence.dart';
import 'package:gymmane/gym_tracker/r003/gt_data.dart';
import 'package:gymmane/gym_tracker/r003/gt_protocol.dart';
import 'package:gymmane/models/workout.dart';
import 'package:gymmane/services/exercise_match.dart';
import 'package:gymmane/services/local_store.dart';
import 'package:gymmane/state/fit_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// "Foto" fictícia: um PNG mínimo válido + bytes variáveis (o conteúdo não importa, só a identidade).
Uint8List fakeImage(int seed, {int size = 3000}) {
  final b = Uint8List(size);
  const png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  for (var i = 0; i < size; i++) {
    b[i] = i < png.length ? png[i] : (i * 31 + seed * 7) & 0xff;
  }
  return b;
}

const bench = 'EIeI8Vf'; // Barbell Bench Press (catálogo GymMane)
const dbBench = 'SpYC0Kp'; // Dumbbell Bench Press
const dbFly = 'yz9nUhF'; // Dumbbell Fly

Future<void> _reset() async {
  SharedPreferences.setMockInitialValues({});
  await Store.instance.init();
  Store.instance.detachBackend();
  GtMedia.instance.debugReset();
  fit.resetAllData();
  fit.routines.clear();
  fit.weeklyPlan.clear();
  fit.gtMeta = {};
  fit.onboarded = true;
  saveStatus.reset();
}

Future<MemoryBackend> _withBackend([MemoryBackend? b]) async {
  final backend = b ?? MemoryBackend();
  await Store.instance.useBackend(backend);
  GtMedia.instance.attach(backend);
  return backend;
}

/// Simula fechar e reabrir o app (processo encerrado): nova leitura do mesmo banco.
Future<void> _reopen(MemoryBackend b) async {
  fit.persistNow();
  await Store.instance.flush();
  Store.instance.detachBackend();
  GtMedia.instance.debugReset();
  fit.resetAllData();
  await Store.instance.useBackend(b);
  fit.loadFromStore();
  await gtMediaBoot(fit);
}

LoggedSession _session(DateTime d, String exId, double w, {String? eq}) => LoggedSession(d, 1800, [
      LoggedExercise(exId, 'Supino', 'chest', [LoggedSet(10, w), LoggedSet(8, w)], eq: eq),
    ]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Imagens — armazenamento verificado', () {
    setUp(_reset);
    tearDown(() => Store.instance.detachBackend());

    test('put grava, relê e confere o SHA-256; id derivado do conteúdo', () async {
      final b = await _withBackend();
      final img = fakeImage(1);
      final r = await GtMedia.instance.put(img, kind: 'perfil');
      expect(r.stored, isTrue);
      expect(r.id, mediaIdFor(img));
      expect(isMediaRef(r.id), isTrue);
      expect(b.media[r.id]!.bytes, img);
      expect(b.media[r.id]!.sha256.startsWith(r.id.substring(4)), isTrue);
      final again = await GtMedia.instance.put(img, kind: 'perfil');
      expect(again.id, r.id);
      expect(b.media.length, 1, reason: 'mesma imagem não duplica');
    });

    test('sem banco de imagens: fica só em memória e avisa (stored=false)', () async {
      final r = await GtMedia.instance.put(fakeImage(2), kind: 'perfil');
      expect(r.stored, isFalse);
      expect(GtMedia.instance.bytesOf(r.id), isNotNull);
    });

    test('falha de gravação de imagem não perde a foto do registro principal', () async {
      final b = await _withBackend();
      b.failMedia = true;
      final img = fakeImage(3);
      final r = await fit.setProfilePhoto(img);
      expect(r.stored, isFalse);
      expect(fit.profilePhoto, img);
      await _reopen(b..failMedia = false);
      expect(fit.profilePhoto, img, reason: 'cópia principal (base64) intacta');
    });
  });

  group('Foto do perfil — persistência', () {
    setUp(_reset);
    tearDown(() => Store.instance.detachBackend());

    test('gravada em duas cópias e preservada ao fechar e reabrir', () async {
      final b = await _withBackend();
      final img = fakeImage(10);
      await fit.setProfilePhoto(img);
      expect(fit.profile.photoRef, mediaIdFor(img));
      expect(b.media.containsKey(fit.profile.photoRef), isTrue);
      await _reopen(b);
      expect(fit.profilePhoto, img);
      expect(fit.profile.photoRef, mediaIdFor(img));
    });

    test('gravada imediatamente (sem esperar o atraso de gravação)', () async {
      final b = await _withBackend();
      await fit.setProfilePhoto(fakeImage(11));
      await Store.instance.flush();
      expect(b.state!.text.contains('"photoRef"'), isTrue);
    });

    test('editar outros campos do perfil não altera a foto', () async {
      final b = await _withBackend();
      final img = fakeImage(12);
      await fit.setProfilePhoto(img);
      fit.profile.name = 'Fictício';
      fit.profile.heightCm = 180;
      fit.persistNow();
      await _reopen(b);
      expect(fit.profilePhoto, img);
      expect(fit.profile.name, 'Fictício');
    });

    test('se o base64 se perder, a cópia do banco de imagens restaura a foto no boot', () async {
      final b = await _withBackend();
      final img = fakeImage(13);
      await fit.setProfilePhoto(img);
      fit.profile.photo = '';
      fit.persistNow();
      await _reopen(b);
      expect(fit.profilePhoto, img);
      expect(fit.profile.photo, isNotEmpty, reason: 'base64 reconstruído');
    });

    test('foto antiga (só base64, anterior à R003) ganha cópia verificada no boot', () async {
      final b = await _withBackend();
      final img = fakeImage(14);
      fit.profile.photo = base64Encode(img);
      fit.profile.photoRef = '';
      fit.persistNow();
      await _reopen(b);
      expect(fit.profile.photoRef, mediaIdFor(img));
      expect(b.media[mediaIdFor(img)]!.bytes, img);
    });

    test('remover + desfazer devolve a mesma foto; a imagem segue guardada', () async {
      final b = await _withBackend();
      final img = fakeImage(15);
      await fit.setProfilePhoto(img);
      final before = fit.clearProfilePhoto();
      expect(fit.profilePhoto, isNull);
      expect(b.media.containsKey(mediaIdFor(img)), isTrue, reason: 'nunca apagada automaticamente');
      fit.restoreProfilePhoto(before);
      expect(fit.profilePhoto, img);
    });

    test('recuperação lista fotos do banco de imagens e das cópias internas (somente leitura)', () async {
      final b = await _withBackend();
      final img = fakeImage(16);
      await fit.setProfilePhoto(img);
      await Store.instance.gt!.snapshot('teste');
      fit.clearProfilePhoto();
      fit.persistNow();
      await Store.instance.flush();
      final stateBefore = b.state!.text;
      final found = await findStoredProfilePhotos(fit);
      expect(found.map((c) => c.id), contains(mediaIdFor(img)));
      final c = found.firstWhere((c) => c.id == mediaIdFor(img));
      expect(c.bytes, img);
      expect(c.sources.length, greaterThanOrEqualTo(1));
      expect(b.state!.text, stateBefore, reason: 'a busca não altera nada');
    });

    test('foto só em cópia interna antiga (sem banco de imagens) também é encontrada', () async {
      final b = await _withBackend();
      final img = fakeImage(17);
      fit.profile.photo = base64Encode(img);
      fit.persistNow();
      await Store.instance.flush();
      await Store.instance.gt!.snapshot('antiga');
      b.media.clear();
      fit.profile.photo = '';
      fit.profile.photoRef = '';
      fit.persistNow();
      await Store.instance.flush();
      final found = await findStoredProfilePhotos(fit);
      expect(found.single.bytes, img);
    });

    test('histórico do aparelho informa cópias e revisões', () async {
      await _withBackend();
      await fit.setProfilePhoto(fakeImage(18));
      await Store.instance.gt!.snapshot('teste');
      final h = await deviceHistory();
      expect(h.snapshots, greaterThanOrEqualTo(1));
      expect(h.snapshotsWithPhoto, greaterThanOrEqualTo(1));
      expect(h.mediaCount, 1);
    });
  });

  group('Backup com imagens', () {
    setUp(_reset);
    tearDown(() => Store.instance.detachBackend());

    test('exporta imagens com SHA-256 e restaura em outro aparelho', () async {
      await _withBackend();
      final face = fakeImage(20), machine = fakeImage(21);
      await fit.setProfilePhoto(face);
      final a = Aparelho(id: 'apa-teste1', nome: 'Supino articulado', exercicios: [bench]);
      fit.addEquipment(a);
      await fit.setEquipmentPhoto(a.id, machine);
      final text = buildBackup(fit.toJson(), deviceId: 'd1', midia: await referencedMedia(fit));
      final check = validateBackup(text);
      expect(check.ok, isTrue, reason: check.errors.join());
      expect(check.media.length, 2);

      Store.instance.detachBackend();
      await _reset();
      final other = await _withBackend();
      final r = await restoreBackup(fit, check);
      expect(r.ok, isTrue, reason: r.message);
      expect(fit.profilePhoto, face);
      expect(other.media[mediaIdFor(machine)]!.bytes, machine);
      expect(fit.equipmentById('apa-teste1')!.foto, mediaIdFor(machine));
    });

    test('imagem adulterada invalida o backup inteiro (nada é alterado)', () async {
      await _withBackend();
      fit.addEquipment(Aparelho(id: 'apa-x', nome: 'Leg press'));
      await fit.setEquipmentPhoto('apa-x', fakeImage(22));
      final map = jsonDecode(buildBackup(fit.toJson(), deviceId: 'd', midia: await referencedMedia(fit)))
          as Map<String, dynamic>;
      final item = (map['midia']['itens'] as List).first as Map;
      item['base64'] = base64Encode(fakeImage(99));
      final check = validateBackup(jsonEncode(map));
      expect(check.ok, isFalse);
    });
  });

  group('Aparelhos', () {
    setUp(_reset);

    test('cadastro, edição, duplicação e arquivamento', () {
      final a = Aparelho(id: 'apa-1', nome: 'Supino máquina', apelido: 'nº 12', exercicios: [bench])
        ..cargaMin = 10
        ..cargaMax = 120
        ..incrementos.addAll([2.5, 5])
        ..modoCarga = 'total'
        ..regBanco = 'furo 4'
        ..regOutras.add(Regulagem('pegada', 'aberta'));
      fit.addEquipment(a);
      expect(fit.equipmentById('apa-1')!.rotulo, contains('nº 12'));
      final edited = Aparelho.fromJson(a.toJson())!..nome = 'Supino articulado';
      fit.updateEquipment(edited);
      expect(fit.equipmentById('apa-1')!.nome, 'Supino articulado');
      final copy = fit.duplicateEquipment('apa-1');
      expect(copy, isNot('apa-1'));
      expect(fit.equipmentById(copy)!.regOutras.single.valor, 'aberta');
      fit.archiveEquipment('apa-1', true);
      expect(fit.gt3.aparelhosDe(bench).map((x) => x.id), isNot(contains('apa-1')));
      expect(fit.gt3.aparelhosDe(bench, arquivados: true).map((x) => x.id), contains('apa-1'));
    });

    test('valores desconhecidos ficam nulos (nunca 0)', () {
      final a = Aparelho(id: 'apa-2', nome: 'Remada');
      final j = a.toJson();
      expect(j.containsKey('cargaMin'), isFalse);
      expect(j.containsKey('modoCarga'), isFalse);
      final back = Aparelho.fromJson(j)!;
      expect(back.cargaMin, isNull);
      expect(back.modoCarga, isNull);
    });

    test('vários aparelhos para o mesmo exercício com históricos independentes', () {
      fit.addEquipment(Aparelho(id: 'apa-a', nome: 'Máquina A', exercicios: [bench]));
      fit.addEquipment(Aparelho(id: 'apa-b', nome: 'Máquina B', exercicios: [bench]));
      fit.sessions
        ..add(_session(DateTime(2026, 12, 1), bench, 50, eq: 'apa-a'))
        ..add(_session(DateTime(2026, 12, 2), bench, 30, eq: 'apa-b'))
        ..add(_session(DateTime(2026, 12, 3), bench, 70));
      expect(fit.equipmentHistory('apa-a').single.ex.sets.first.weight, 50);
      expect(fit.equipmentHistory('apa-b').single.ex.sets.first.weight, 30);
      expect(fit.withEquipment('apa-a', () => fit.lastSetsFor(bench)).first.weight, 50);
      expect(fit.withEquipment('apa-b', () => fit.lastSetsFor(bench)).first.weight, 30);
      expect(fit.withEquipment(null, () => fit.lastSetsFor(bench)).first.weight, 70);
      expect(fit.lastSetsFor(bench).first.weight, 70, reason: 'fora de contexto: comportamento original');
      expect(fit.withEquipment('apa-novo', () => fit.lastSetsFor(bench)), isEmpty,
          reason: 'aparelho sem histórico não herda carga de outro');
    });

    test('excluir aparelho usado não apaga histórico (marca como excluído)', () {
      fit.addEquipment(Aparelho(id: 'apa-u', nome: 'Usado', exercicios: [bench]));
      fit.addEquipment(Aparelho(id: 'apa-n', nome: 'Nunca usado'));
      fit.sessions.add(_session(DateTime(2026, 12, 1), bench, 40, eq: 'apa-u'));
      expect(fit.deleteEquipment('apa-n'), isTrue);
      expect(fit.equipmentById('apa-n'), isNull);
      expect(fit.deleteEquipment('apa-u'), isFalse);
      expect(fit.equipmentById('apa-u')!.excluido, isTrue);
      expect(fit.equipmentList.map((a) => a.id), isNot(contains('apa-u')));
      expect(fit.equipmentHistory('apa-u').length, 1);
      expect(fit.sessions.single.exercises.single.eq, 'apa-u');
    });

    test('aparelhos sobrevivem ao fechar e reabrir', () async {
      final b = await _withBackend();
      fit.addEquipment(Aparelho(id: 'apa-p', nome: 'Puxada', exercicios: [dbFly])..cargaMax = 90);
      await _reopen(b);
      expect(fit.equipmentById('apa-p')!.cargaMax, 90);
      Store.instance.detachBackend();
    });
  });

  group('Biblioteca — nomes da academia e alternativas', () {
    setUp(_reset);

    test('apelido do usuário e nome do aparelho encontram o exercício', () {
      fit.setExerciseAliases(bench, ['supino da articulada', 'Supino da articulada', '']);
      expect(fit.exerciseAliases(bench), ['supino da articulada']);
      final ex = fit.exerciseById(bench)!;
      expect(exerciseSearch('articulada')(ex), isTrue);
      fit.addEquipment(Aparelho(id: 'apa-h', nome: 'Hammer Strength X', exercicios: [bench]));
      expect(exerciseSearch('hammer strength')(ex), isTrue);
      expect(exerciseSearch('zzzzqq')(ex), isFalse);
    });

    test('alternativas pessoais', () {
      fit.setExerciseAlternatives(bench, [dbBench, bench]);
      expect(fit.exerciseAlternatives(bench), [dbBench]);
    });
  });

  group('Fichas — revisões', () {
    setUp(_reset);

    Routine mk() {
      final r = Routine('fic-teste', 'Peito fictício', [bench, dbFly]);
      fit.routines.add(r);
      return r;
    }

    test('revisão só registrada quando a ficha muda', () {
      final r = mk();
      final a = fit.gtRegisterRevision(r, 'edicao');
      final b = fit.gtRegisterRevision(r, 'edicao');
      expect(a.numero, b.numero);
      fit.setSlotGoal(r.id, bench, '+2,5 kg com 12 reps');
      final c = fit.gtRegisterRevision(r, 'edicao');
      expect(c.numero, a.numero + 1);
    });

    test('restaurar uma versão anterior preserva a atual', () {
      final r = mk();
      final v1 = fit.gtRegisterRevision(r, 'edicao');
      fit.replaceRoutineExercise(r.id, bench, dbBench);
      fit.gtRegisterRevision(r, 'edicao');
      expect(fit.routineById(r.id)!.exerciseIds, isNot(contains(bench)));
      expect(fit.restoreRoutineRevision(r.id, v1.id), isTrue);
      expect(fit.routineById(r.id)!.exerciseIds, contains(bench));
      expect(fit.routineRevisions(r.id).length, greaterThanOrEqualTo(3));
    });

    test('duplicar ficha copia aparelhos e metas por exercício', () {
      final r = mk();
      fit.addEquipment(Aparelho(id: 'apa-d', nome: 'Supino A', exercicios: [bench]));
      fit.setSlotEquipment(r.id, bench, 'apa-d');
      fit.setSlotGoal(r.id, bench, 'meta');
      fit.duplicateRoutine(r.id);
      final copy = fit.routines.firstWhere((x) => x.id != r.id);
      expect(fit.slotEquipment(copy.id, bench), 'apa-d');
      expect(fit.slotGoal(copy.id, bench), 'meta');
    });

    test('treino iniciado registra a versão usada e o aparelho planejado', () {
      final r = mk();
      fit.addEquipment(Aparelho(id: 'apa-s', nome: 'Supino A', exercicios: [bench]));
      fit.setSlotEquipment(r.id, bench, 'apa-s');
      fit.startRoutine(r);
      final s = fit.session!;
      expect(s.gid, startsWith('ses-'));
      expect(s.planRev, isNotNull);
      expect(s.exercises.first.eq, 'apa-s');
      expect(s.exercises.first.plannedEq, 'apa-s');
      fit.discardSession();
    });
  });

  group('Substituição durante o treino', () {
    setUp(_reset);

    Routine mk() {
      final r = Routine('fic-sub', 'Peito fictício', [bench, dbFly]);
      fit.routines.add(r);
      return r;
    }

    test('somente nesta sessão: ficha intacta, planejado e realizado registrados', () {
      final r = mk();
      fit.startRoutine(r);
      fit.swapSessionExercise(0, dbBench, reason: 'ocupado');
      expect(fit.routineById(r.id)!.exerciseIds, [bench, dbFly]);
      final e = fit.session!.exercises.first;
      expect(e.id, dbBench);
      expect(e.swappedFrom, bench);
      final sub = fit.gt3.substituicoes.last;
      expect(sub.planejadoEx, bench);
      expect(sub.realizadoEx, dbBench);
      expect(sub.motivo, 'ocupado');
      expect(sub.escopo, EscopoSubstituicao.sessao);
      for (final st in fit.session!.exercises.first.sets) {
        st.done = true;
      }
      fit.finishSession();
      final logged = fit.sessions.last.exercises.first;
      expect(logged.id, dbBench);
      expect(logged.swappedFrom, bench);
      expect(logged.reason, 'ocupado');
      expect(fit.sessions.last.gid, startsWith('ses-'));
    });

    test('alterar também a ficha: nova versão, anterior guardada', () {
      final r = mk();
      fit.startRoutine(r);
      final before = fit.routineRevisions(r.id).length;
      fit.swapSessionExercise(0, dbBench, escopo: EscopoSubstituicao.ficha);
      expect(fit.routineById(r.id)!.exerciseIds.first, startsWith(dbBench));
      expect(fit.routineById(r.id)!.exerciseIds, isNot(contains(bench)));
      expect(fit.routineRevisions(r.id).length, greaterThan(before));
      final old = fit.routineRevisions(r.id).first.ficha['ficha'] as Map;
      expect(old['ex'], contains(bench), reason: 'versão anterior preservada');
      fit.discardSession();
    });

    test('carga do substituto vem do histórico dele, nunca transferida', () {
      final r = mk();
      fit.sessions.add(_session(DateTime(2026, 12, 1), bench, 80));
      fit.startRoutine(r);
      fit.swapSessionExercise(0, dbBench);
      final w = fit.session!.exercises.first.sets.map((s) => s.weight).toSet();
      expect(w.contains(80), isFalse);
      fit.discardSession();
    });

    test('trocar só o aparelho usa o histórico do novo aparelho', () {
      final r = mk();
      fit.addEquipment(Aparelho(id: 'apa-a', nome: 'A', exercicios: [bench]));
      fit.addEquipment(Aparelho(id: 'apa-b', nome: 'B', exercicios: [bench]));
      fit.sessions
        ..add(_session(DateTime(2026, 12, 1), bench, 50, eq: 'apa-a'))
        ..add(_session(DateTime(2026, 12, 2), bench, 30, eq: 'apa-b'));
      fit.setSlotEquipment(r.id, bench, 'apa-a');
      fit.startRoutine(r);
      expect(fit.session!.exercises.first.sets.where((s) => s.counts).first.weight, 50);
      fit.setSessionEquipment(0, 'apa-b', reason: 'ocupado');
      expect(fit.session!.exercises.first.sets.where((s) => s.counts).first.weight, 30);
      expect(fit.session!.exercises.first.plannedEq, 'apa-a');
      expect(fit.slotEquipment(r.id, bench), 'apa-a', reason: 'somente nesta sessão');
      fit.setSessionEquipment(0, 'apa-b', escopo: EscopoSubstituicao.ficha);
      expect(fit.slotEquipment(r.id, bench), 'apa-b');
      fit.discardSession();
    });

    test('deixar para depois leva ao fim e volta como pendente', () {
      final r = mk();
      fit.startRoutine(r);
      fit.postponeSessionExercise(0);
      expect(fit.session!.exercises.last.id, bench);
      expect(fit.session!.exercises[fit.session!.currentIndex].id, dbFly);
      expect(fit.pendingSessionExercises.length, 2);
      fit.goToSessionExercise(fit.session!.exercises.length - 1);
      expect(fit.session!.exercises[fit.session!.currentIndex].id, bench);
      fit.discardSession();
    });
  });

  group('Cópias internas de marco', () {
    test('cópias de atualização não são empurradas pelas de rotina', () async {
      final b = MemoryBackend();
      final p = GtPersistence(b, maxSnapshots: 3, maxMilestones: 2);
      await p.open();
      await p.write('{"a":0}');
      await p.snapshot('atualizacao R002-P02 > R003');
      for (var i = 1; i <= 6; i++) {
        await p.write('{"a":$i}');
        await p.snapshot('diaria');
      }
      final all = await b.listSnapshots();
      expect(all.where((s) => s.reason.startsWith('atualizacao')).length, 1);
      expect(all.where((s) => s.reason == 'diaria').length, 3);
    });
  });

  group('Protocolo JSON preliminar para IA', () {
    setUp(_reset);

    test('semana ISO estável', () {
      expect(weekIdOf(DateTime(2026, 12, 9)), 'sem-2026-W50');
      expect(weekIdOf(DateTime(2027, 1, 1)), 'sem-2026-W53');
      expect(weekIdOf(DateTime(2026, 1, 1)), 'sem-2026-W01');
    });

    test('planejado × realizado, ids estáveis, desconhecido = null', () {
      final r = Routine('fic-p', 'Peito fictício', [bench, dbFly]);
      fit.routines.add(r);
      fit.assignRoutineToDay(2, r.id);
      fit.addEquipment(Aparelho(id: 'apa-a', nome: 'A', exercicios: [bench]));
      fit.setSlotEquipment(r.id, bench, 'apa-a');
      fit.startRoutine(r);
      fit.swapSessionExercise(0, dbBench, reason: 'ocupado');
      for (final e in fit.session!.exercises) {
        for (final st in e.sets) {
          st.done = true;
        }
      }
      fit.finishSession();
      final j = jsonDecode(jsonEncode(exportAiProtocol(fit))) as Map<String, dynamic>;
      expect(j['protocolo'], 'gym-tracker-ia');
      final d = j['dados'] as Map<String, dynamic>;
      expect((d['divisao_semanal'] as List)[1]['ficha_id'], 'fic-p');
      final ficha = (d['fichas'] as List).single as Map;
      expect(ficha['revisao'], isNotNull);
      expect((ficha['itens'] as List).first['aparelho_id'], 'apa-a');
      expect((ficha['itens'] as List).first['meta_progressao'], isNull);
      final ses = (d['sessoes'] as List).single as Map;
      expect(ses['id'], startsWith('ses-'));
      expect(ses['semana_id'], startsWith('sem-'));
      final ex = (ses['exercicios'] as List).first as Map;
      expect(ex['planejado']['exercicio_id'], bench);
      expect(ex['planejado']['aparelho_id'], 'apa-a');
      expect(ex['realizado']['exercicio_id'], dbBench);
      expect(ex['substituido'], isTrue);
      expect(ex['motivo_substituicao'], 'ocupado');
      final s1 = (ex['series'] as List).first as Map;
      expect(s1['id'], '${ses['id']}/ex-1/s-1');
      expect(s1.containsKey('rpe'), isTrue);
      expect(s1['rpe'], isNull, reason: 'desconhecido explícito, não 0');
      final apa = (d['aparelhos'] as List).single as Map;
      expect(apa['carga_min_kg'], isNull);
      expect((d['substituicoes'] as List).length, 1);
      final again = jsonEncode(exportAiProtocol(fit)['dados']);
      expect(again, jsonEncode(exportAiProtocol(fit)['dados']), reason: 'determinístico');
    });
  });

  group('Dados R003 no estado', () {
    setUp(_reset);

    test('gt3 vai e volta pelo JSON do estado', () {
      fit.addEquipment(Aparelho(id: 'apa-j', nome: 'J'));
      fit.setExerciseAliases(bench, ['x y']);
      final j = jsonDecode(jsonEncode(fit.toJson())) as Map<String, dynamic>;
      expect(j['gt3']['v'], 1);
      final g = GtData()..loadJson(j['gt3']);
      expect(g.aparelho('apa-j')!.nome, 'J');
      expect(g.apelidosDe(bench), ['x y']);
    });

    test('estado sem gt3 (R002) carrega normalmente', () {
      final g = GtData()..loadJson(null);
      expect(g.isEmpty, isTrue);
    });
  });
}