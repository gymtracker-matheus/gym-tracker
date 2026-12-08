// GYM TRACKER V1 — testes automatizados da R002 (identidade, perfil, temas e contraste,
// faixa de estado, áreas seguras, treino do dia, divisão semanal, tamanhos de tela,
// armazenamento antigo corrompido). Todos os dados são fictícios.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gymmane/app/gymmane_app.dart';
import 'package:gymmane/gym_tracker/gt_boot.dart' show migrateDefaultProfile;
import 'package:gymmane/gym_tracker/persistence/backend.dart';
import 'package:gymmane/gym_tracker/persistence/gt_persistence.dart';
import 'package:gymmane/gym_tracker/persistence/legacy_prefs_stub.dart' show isOwnPrefKey;
import 'package:gymmane/gym_tracker/revision.dart';
import 'package:gymmane/gym_tracker/split_config.dart';
import 'package:gymmane/gym_tracker/ui/save_indicator.dart';
import 'package:gymmane/gym_tracker/ui/today_planned_empty.dart';
import 'package:gymmane/gym_tracker/web/pwa_bridge.dart';
import 'package:gymmane/l10n/l10n.dart';
import 'package:gymmane/models/profile.dart';
import 'package:gymmane/services/local_store.dart';
import 'package:gymmane/state/fit_state.dart';
import 'package:gymmane/theme/app_colors.dart';
import 'package:gymmane/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _split = '''
{"protocolo":"gym-tracker-ia","tipo":"planejamento","dados":{
 "divisao":{"id":"div-ficticia","nome":"Divisão fictícia","dias":[
  {"dia_semana":1,"ficha_id":"x-1"},{"dia_semana":2,"ficha_id":"x-2"},{"dia_semana":3,"ficha_id":"x-3"},
  {"dia_semana":4,"ficha_id":"x-4"},{"dia_semana":5,"ficha_id":"x-5"},{"dia_semana":6,"ficha_id":"x-6"},
  {"dia_semana":7,"ficha_id":"x-7"}]},
 "fichas":[{"id":"x-1","nome":"Ficha Um","itens":[]},{"id":"x-2","nome":"Ficha Dois","itens":[]},
  {"id":"x-3","nome":"Ficha Três","itens":[]},{"id":"x-4","nome":"Ficha Quatro","itens":[]},
  {"id":"x-5","nome":"Ficha Cinco","itens":[]},{"id":"x-6","nome":"Ficha Seis","itens":[]},
  {"id":"x-7","nome":"Ficha Sete","itens":[]}]}}
''';

SplitConfig get _cfg => parseSplitConfig(_split).config!;
String _todayName() => 'Ficha ${['', 'Um', 'Dois', 'Três', 'Quatro', 'Cinco', 'Seis', 'Sete'][DateTime.now().weekday]}';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return ((la > lb ? la : lb) + 0.05) / ((la > lb ? lb : la) + 0.05);
}

/// O Store guarda a instância do SharedPreferences: recarrega-a com novos valores simulados.
Future<SharedPreferences> _legacy(Map<String, Object> values) async {
  SharedPreferences.setMockInitialValues(values);
  Store.instance.debugForgetPrefs();
  saveStatus.notices.clear();
  await Store.instance.init();
  return SharedPreferences.getInstance();
}

Future<void> _reset() async {
  SharedPreferences.setMockInitialValues({});
  await Store.instance.init();
  Store.instance.detachBackend();
  fit.resetAllData();
  fit.routines.clear();
  fit.weeklyPlan.clear();
  fit.gtMeta = {};
  fit.onboarded = true;
}

Future<void> _pumpApp(WidgetTester tester) async {
  await tester.pumpWidget(const GymManeApp());
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Identidade', () {
    test('nome oficial e atribuição', () {
      expect(kGtAppName, 'GYM TRACKER');
      expect(kGtAppTitle, 'GYM TRACKER');
      expect(kGtAttribution, contains('GymMane'));
      expect(kGtAttribution, contains('InlitX'));
    });

    test('nenhum texto de interface (traduções) diz "GymMane"', () {
      for (final f in Directory('lib/l10n').listSync().whereType<File>().where((f) => f.path.endsWith('.arb'))) {
        final m = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
        for (final e in m.entries.where((e) => !e.key.startsWith('@') && e.value is String)) {
          expect((e.value as String).toLowerCase().contains('gymmane'), isFalse, reason: '${f.path}: ${e.key}');
        }
      }
    });

    test('nenhum literal "GymMane" visível em telas e widgets', () {
      final re = RegExp(r"""['"]GymMane['" ]""");
      for (final dir in ['lib/screens', 'lib/widgets', 'lib/app']) {
        for (final f in Directory(dir).listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
          final lines = f.readAsLinesSync().where((l) => !l.trimLeft().startsWith('//') && re.hasMatch(l));
          expect(lines, isEmpty, reason: f.path);
        }
      }
    });

    test('imagens padrão próprias (sem foto pessoal)', () {
      // Geradas por scripts/gerar_icones.py; tamanho pequeno = desenho vetorial simples, não fotografia.
      expect(File('assets/img/profile_default.jpg').lengthSync(), lessThan(30000));
      expect(File('assets/img/banner_default.jpg').lengthSync(), lessThan(30000));
    });
  });

  group('Perfil inicial', () {
    setUp(_reset);

    test('perfil padrão neutro', () {
      expect(Profile().name, 'Atleta');
      expect(kDefaultName, isNot('InlitX'));
      expect(kDefaultHandle, 'atleta');
    });

    test('migra "InlitX" uma única vez e nunca troca um nome escolhido', () {
      fit.profile.name = 'InlitX';
      fit.profile.handle = 'inlitx';
      expect(migrateDefaultProfile(fit), isTrue);
      expect(fit.profile.name, 'Atleta');
      expect(fit.profile.handle, 'atleta');
      fit.profile.name = 'InlitX'; // depois da migração, o usuário pode escolher qualquer nome
      expect(migrateDefaultProfile(fit), isFalse);
      expect(fit.profile.name, 'InlitX');

      fit.gtMeta = {};
      fit.profile.name = 'Fulano';
      expect(migrateDefaultProfile(fit), isFalse);
      expect(fit.profile.name, 'Fulano');
    });
  });

  group('Temas', () {
    test('automático (sistema) por padrão em instalação nova', () async {
      SharedPreferences.setMockInitialValues({});
      await Store.instance.init();
      fit.resetAllData();
      fit.loadFromStore();
      expect(fit.themePref, 'system');
      expect(fit.themeMode, ThemeMode.system);
    });

    test('claro, escuro e automático selecionáveis e gravados', () async {
      await _reset();
      for (final p in ['light', 'dark', 'system']) {
        fit.setThemePref(p);
        fit.persistNow();
        fit.loadFromStore();
        expect(fit.themePref, p);
      }
    });

    test('paleta da identidade', () {
      expect(GymColors.dark.bg, const Color(0xFF101419));
      expect(GymColors.dark.bgRaised, const Color(0xFF20282E));
      expect(GymColors.dark.ember, const Color(0xFF39D7AB));
      expect(GymColors.light.bg, const Color(0xFFF3F5F7));
      expect(GymColors.light.bgRaised, const Color(0xFFFFFFFF));
      expect(GymColors.light.accent, const Color(0xFF0F7A61)); // #12866B escurecido (contraste)
      expect(GymColors.light.ember, const Color(0xFF0B5C49));
    });

    for (final (name, c) in [('escuro', GymColors.dark), ('claro', GymColors.light), ('amoled', GymColors.amoled)]) {
      test('legibilidade (contraste WCAG) — tema $name', () {
        for (final surface in [c.bg, c.bgRaised]) {
          expect(_contrast(c.text, surface), greaterThanOrEqualTo(7), reason: 'texto principal');
          expect(_contrast(c.textSecondary, surface), greaterThanOrEqualTo(4.5), reason: 'texto secundário');
          expect(_contrast(c.textTertiary, surface), greaterThanOrEqualTo(4.5), reason: 'texto terciário');
          expect(_contrast(c.ember, surface), greaterThanOrEqualTo(3), reason: 'destaque/componentes');
          expect(_contrast(c.danger, surface), greaterThanOrEqualTo(3), reason: 'erro');
        }
        expect(_contrast(c.onEmber, c.ember), greaterThanOrEqualTo(4.5), reason: 'texto do botão principal');
      });
    }

    test('ThemeData dos três temas é construído', () {
      expect(AppTheme.dark.extension<GymColors>()!.bg, GymColors.dark.bg);
      expect(AppTheme.light.extension<GymColors>()!.bg, GymColors.light.bg);
    });
  });

  group('Faixa de estado e áreas seguras', () {
    tearDown(() {
      saveStatus.markSaved(DateTime.now());
      final p = PwaBridge.instance;
      p.safeTop = p.safeBottom = p.safeLeft = p.safeRight = 0;
    });

    Widget harness(VoidCallback onAction, {void Function(MediaQueryData)? onMq}) => MaterialApp(
          theme: AppTheme.dark,
          builder: (c, child) => GtOverlay(child: child!),
          home: Builder(builder: (c) {
            onMq?.call(MediaQuery.of(c));
            return Scaffold(
              appBar: AppBar(actions: [
                TextButton(key: const ValueKey('acao-topo'), onPressed: onAction, child: const Text('Pular')),
              ]),
              body: const SizedBox.expand(),
            );
          }),
        );

    testWidgets('aviso de erro não cobre o botão "Pular" (faixa no layout)', (tester) async {
      var taps = 0;
      saveStatus.markError(PersistenceFailure.io, 'falha simulada');
      await tester.pumpWidget(harness(() => taps++));
      await tester.pump();
      final banner = tester.getRect(find.byKey(const ValueKey('gt-rail-error')));
      final action = tester.getRect(find.byKey(const ValueKey('acao-topo')));
      expect(action.top, greaterThanOrEqualTo(banner.bottom), reason: 'o botão fica abaixo do aviso');
      await tester.tap(find.byKey(const ValueKey('acao-topo')));
      expect(taps, 1);
    });

    testWidgets('estado normal: faixa fina, botão livre', (tester) async {
      var taps = 0;
      saveStatus.markSaved(DateTime.now());
      await tester.pumpWidget(harness(() => taps++));
      await tester.pump();
      final rail = tester.getRect(find.byKey(const ValueKey('gt-rail')));
      expect(rail.height, lessThanOrEqualTo(GtOverlay.railHeight + 0.5));
      await tester.tap(find.byKey(const ValueKey('acao-topo')));
      expect(taps, 1);
    });

    testWidgets('áreas seguras do iPhone (CSS) chegam ao app', (tester) async {
      final p = PwaBridge.instance;
      p.safeTop = 47;
      p.safeBottom = 34;
      MediaQueryData? seen;
      await tester.pumpWidget(harness(() {}, onMq: (m) => seen = m));
      await tester.pump();
      final inset = tester.getRect(find.byKey(const ValueKey('gt-status-inset')));
      expect(inset.height, 47, reason: 'faixa escura sob a barra de status');
      expect(seen!.padding.top, 0, reason: 'o topo já foi ocupado pela faixa');
      expect(seen!.padding.bottom, 34, reason: 'barra de início');
      expect(seen!.viewPadding.bottom, 34);
    });

    test('gtWithSafeArea mantém o maior valor', () {
      const mq = MediaQueryData(padding: EdgeInsets.only(top: 20), viewPadding: EdgeInsets.only(top: 20));
      final r = gtWithSafeArea(mq, top: 10, bottom: 34);
      expect(r.padding.top, 20);
      expect(r.padding.bottom, 34);
    });
  });

  group('Treino do dia', () {
    setUp(_reset);

    test('ficha planejada vazia → painel próprio (sem sugestão genérica)', () {
      applySplitConfig(fit, _cfg);
      expect(gtTodayPlannedEmpty(fit), isTrue);
      expect(fit.routineTitle(fit.todayRoutine!), _todayName());
    });

    test('ficha com exercícios → painel original da ficha', () {
      applySplitConfig(fit, _cfg);
      fit.toggleRoutineExercise(fit.todayRoutine!.id, fit.allExercises.first.id);
      expect(gtTodayPlannedEmpty(fit), isFalse);
    });

    test('dia de descanso → não mostra ficha vazia', () {
      applySplitConfig(fit, _cfg);
      fit.assignRoutineToDay(DateTime.now().weekday, null);
      expect(gtTodayPlannedEmpty(fit), isFalse);
    });

    testWidgets('tela inicial mostra o nome correto e as ações', (tester) async {
      setAppLanguage('pt');
      applySplitConfig(fit, _cfg);
      fit.refreshAwards(silent: true);
      fit.pendingAwards.clear();
      fit.resetRoute('home');
      await _pumpApp(tester);
      expect(find.byKey(const ValueKey('gt-today-empty')), findsOneWidget);
      expect(find.text(_todayName()), findsWidgets);
      expect(find.text(kGtEmptyRoutineMsg), findsOneWidget);
      expect(find.text(fit.suggestedFocus.title), findsNothing, reason: 'sem a sugestão genérica');
      await tester.tap(find.byKey(const ValueKey('gt-today-edit')));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(fit.activeRoutineId, fit.weeklyPlan[DateTime.now().weekday]);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    for (final size in const [Size(375, 667), Size(390, 844), Size(393, 852), Size(430, 932)]) {
      testWidgets('tela inicial sem estouro em ${size.width.toInt()}×${size.height.toInt()}', (tester) async {
        tester.view.physicalSize = size * 3;
        tester.view.devicePixelRatio = 3;
        addTearDown(tester.view.reset);
        setAppLanguage('pt');
        applySplitConfig(fit, _cfg);
        fit.refreshAwards(silent: true);
        fit.pendingAwards.clear();
        fit.resetRoute('home');
        await _pumpApp(tester);
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('gt-today-empty')), findsOneWidget);
        final r = tester.getRect(find.byKey(const ValueKey('gt-today-edit')));
        expect(r.height, greaterThanOrEqualTo(44), reason: 'alvo de toque');
        expect(r.right, lessThanOrEqualTo(size.width));
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
      });
    }
  });

  group('Divisão semanal por configuração', () {
    setUp(_reset);

    test('cria fichas independentes e vazias', () {
      final r = applySplitConfig(fit, _cfg);
      expect(r.created, 7);
      expect(r.assigned, 7);
      expect(fit.routines.every((x) => x.exerciseIds.isEmpty), isTrue);
      fit.toggleRoutineExercise('x-2', fit.allExercises.first.id);
      expect(fit.routines.firstWhere((x) => x.id == 'x-5').exerciseIds, isEmpty, reason: 'fichas independentes');
    });

    test('rejeita arquivos inválidos sem alterar nada', () {
      for (final bad in [
        'não é json',
        '[]',
        '{"dados":{}}',
        '{"dados":{"divisao":{"id":"a","dias":[{"dia_semana":9,"ficha_id":"x"}]}}}',
        '{"dados":{"divisao":{"id":"a","dias":[{"dia_semana":1,"ficha_id":"x"},{"dia_semana":1,"ficha_id":"y"}]}}}',
        '{"protocolo":"outro","dados":{"divisao":{"id":"a","dias":[{"dia_semana":1,"ficha_id":"x"}]}}}',
      ]) {
        expect(parseSplitConfig(bad).ok, isFalse, reason: bad);
      }
      expect(fit.routines, isEmpty);
    });

    test('dia sem ficha = descanso', () {
      final p = parseSplitConfig('{"dados":{"divisao":{"id":"d","dias":[{"dia_semana":1,"ficha_id":null},'
          '{"dia_semana":2,"ficha_id":"a"}]},"fichas":[{"id":"a","nome":"A"}]}}');
      expect(p.ok, isTrue);
      applySplitConfig(fit, p.config!);
      expect(fit.weeklyPlan.containsKey(1), isFalse);
      expect(fit.weeklyPlan[2], 'a');
    });

    test('edição completa: remanejar, descansar, renomear, nova ficha', () {
      applySplitConfig(fit, _cfg);
      fit.assignRoutineToDay(7, 'x-1');
      fit.assignRoutineToDay(6, null);
      fit.renameRoutine('x-3', 'Ficha Três (editada)');
      final nova = fit.createRoutine('Nova');
      fit.assignRoutineToDay(5, nova);
      expect(fit.weeklyPlan[7], 'x-1');
      expect(fit.weeklyPlan.containsKey(6), isFalse);
      expect(fit.weeklyPlan[5], nova);
      expect(fit.routines.firstWhere((x) => x.id == 'x-3').name, 'Ficha Três (editada)');
    });

    test('preserva alterações do usuário ao reabrir, reimportar ou forçar', () {
      applySplitConfig(fit, _cfg);
      fit.renameRoutine('x-1', 'Minha ficha');
      fit.toggleRoutineExercise('x-1', fit.allExercises.first.id);
      final outra = fit.createRoutine('Outra');
      fit.assignRoutineToDay(2, outra);
      expect(applySplitConfig(fit, _cfg).applied, isFalse);
      final pv = previewSplit(fit, _cfg);
      expect(pv.alreadyApplied, isTrue);
      expect(pv.keep.map((d) => d.weekday), [2]);
      final r = applySplitConfig(fit, _cfg, force: true);
      expect(r.keptDays, [2]);
      expect(fit.weeklyPlan[2], outra);
      final x1 = fit.routines.firstWhere((x) => x.id == 'x-1');
      expect(x1.name, 'Minha ficha');
      expect(x1.exerciseIds.length, 1);
      expect(fit.routines.length, 8);
    });

    test('marcador gravado e sobrevive à recarga', () async {
      final b = MemoryBackend();
      await Store.instance.useBackend(b);
      applySplitConfig(fit, _cfg);
      fit.persistNow();
      await Store.instance.flush();
      fit.routines.clear();
      fit.gtMeta = {};
      Store.instance.detachBackend();
      await Store.instance.useBackend(b);
      fit.loadFromStore();
      expect(splitApplied(fit, 'div-ficticia'), isTrue);
      expect(fit.routines.length, 7);
      Store.instance.detachBackend();
    });

    test('exportar → importar reproduz a divisão', () {
      applySplitConfig(fit, _cfg);
      fit.assignRoutineToDay(6, null);
      final text = exportSplitConfig(fit);
      final p = parseSplitConfig(text);
      expect(p.ok, isTrue);
      expect(p.config!.days.length, 6);
      expect(p.config!.routine('x-1')!.name, 'Ficha Um');
      expect(text.contains('gym-tracker-ia'), isTrue);
    });
  });

  group('Armazenamento antigo corrompido', () {
    tearDown(() => Store.instance.detachBackend());

    test('valor em formato inesperado (não-string) não impede a abertura e é preservado', () async {
      final prefs = await _legacy({'gymmane_v1': 42});
      final b = MemoryBackend();
      await Store.instance.useBackend(b);
      expect(Store.instance.lastLoad!.source, 'empty');
      expect(b.legacy[GtPersistence.corruptLegacyKey], '42');
      expect(saveStatus.notices.join(' '), contains('formato inesperado'));
      expect(prefs.get('gymmane_v1'), 42, reason: 'original nunca apagado');
    });

    test('texto ilegível: cópia guardada, app abre vazio, original intacto', () async {
      final prefs = await _legacy({'gymmane_v1': 'lixo{{'});
      final b = MemoryBackend();
      await Store.instance.useBackend(b);
      expect(Store.instance.lastLoad!.source, 'empty');
      expect(b.legacy[GtPersistence.corruptLegacyKey], 'lixo{{');
      expect(b.meta['migration'], isA<Map>());
      expect(prefs.getString('gymmane_v1'), 'lixo{{');
    });

    test('objeto gravado sem codificação é recuperado como JSON', () async {
      await _legacy({
        'gymmane_v1': {'units': 'kg', 'rest': 75},
      });
      final b = MemoryBackend();
      await Store.instance.useBackend(b);
      expect(Store.instance.lastLoad!.source, isNot('legacy-fallback'));
      fit.loadFromStore();
      expect(fit.restSeconds, 75);
    });
  });

  group('Publicação (R002-P01)', () {
    test('quarentena só considera chaves do próprio app', () {
      for (final k in ['flutter.gymmane_v1', 'flutter.gm_note', 'flutter.nutri_pending', 'flutter.ana.gymmane_v1']) {
        expect(isOwnPrefKey(k), isTrue, reason: k);
      }
      for (final k in ['flutter.outroapp', 'flutter.token', 'gymmane_v1', 'flutter.gymmane_v1x', 'gt_quarentena.x', 'outro']) {
        expect(isOwnPrefKey(k), isFalse, reason: k);
      }
    });

    test('migração interrompida entre gravar o estado e o registro é concluída na abertura seguinte', () async {
      const legacyText = '{"sessions":[],"routines":[]}';
      final b = MemoryBackend();
      await b.open();
      // Simula a interrupção: cópia do legado e estado gravados, sem o registro "migration".
      await b.writeLegacyBackup(GtPersistence.legacyKey, legacyText);
      await b.writeState(StateRecord(text: legacyText, sha256: sha256Of(legacyText), length: legacyText.length, rev: 1,
          savedAt: DateTime.now(), schema: GtPersistence.schemaVersion, appRevision: kGtRevision));
      expect(await b.readMeta('migration'), isNull);
      final p2 = GtPersistence(b); // app reaberto
      final r = await p2.open(legacyText: legacyText);
      expect(r.source, 'indexeddb');
      final meta = await b.readMeta('migration') as Map;
      expect(meta['ok'], isTrue);
      expect((meta['steps'] as List).last, contains('após interrupção'));
      expect(b.snapshots.values.any((s) => s.reason == 'pos-migracao'), isTrue);
      // Idempotente: a próxima abertura não repete nada.
      final n = b.snapshots.length;
      await GtPersistence(b).open(legacyText: legacyText);
      expect(b.snapshots.length, n);
    });

    test('build de teste mantém os ganchos; a pública é decidida na compilação', () {
      // Os testes rodam sem GT_PUBLIC: a constante é falsa e não pode ser alterada em execução.
      expect(kGtPublicBuild, isFalse);
    });
  });
}
