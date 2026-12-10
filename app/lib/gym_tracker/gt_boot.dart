// GYM TRACKER V1 — inicialização própria, executada após o carregamento do estado.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../models/profile.dart';
import '../services/local_store.dart';
import '../state/fit_state.dart';
import 'backup/gt_backup.dart';
import 'media/photo_guard.dart';
import 'persistence/gt_persistence.dart';
import 'revision.dart';
import 'split_config.dart';
import 'r003/gt_data.dart';
import 'ui/data_safety_screen.dart';
import 'ui/equipment_screens.dart';
import 'ui/gt_routine_ui.dart';
import 'ui/photo_recovery_screen.dart';
import 'ui/save_indicator.dart' show gtNavigatorKey;
import 'ui/today_planned_empty.dart' show gtTodayPlannedEmpty;
import 'ui/touch_diagnostics_screen.dart';
import 'web/pwa_bridge.dart';
import 'workout_guard.dart';

bool _booted = false;

void gtBoot() {
  if (_booted) return;
  _booted = true;

  // Perfil padrão herdado ("InlitX", autor do GymMane) → perfil neutro, uma única vez.
  migrateDefaultProfile(fit);

  // Nutrição (beta) fora do escopo: oculta uma única vez; reativável em Configurações › Beta.
  if (fit.gtMeta['nutritionDefaulted'] != true) {
    fit.setNutritionBeta(false);
    fit.gtMeta['nutritionDefaulted'] = true;
    fit.gtPersist();
  }

  // R003: armazenamento de imagens (cópia verificada da foto; pré-carga das fotos).
  gtMediaBoot(fit);

  if (!kIsWeb) return;

  final pwa = PwaBridge.instance..init();
  gtTestMode = pwa.testMode;

  // Fechamento inesperado / troca de app: grava imediatamente.
  pwa.onHidden(() {
    if (saveStatus.dirty || saveStatus.state == SaveState.pending) fit.persistNow();
  });

  // Treino ativo → bloqueia recarga de atualização e mantém a tela ligada (Wake Lock).
  var lastActive = false;
  var lastLock = false;
  void sync() {
    final active = workoutInProgress(fit);
    if (active != lastActive) {
      lastActive = active;
      pwa.setSessionActive(active);
    }
    final lock = fit.keepScreenOn && fit.isSessionActive && fit.session?.manual == false;
    if (lock != lastLock) {
      lastLock = lock;
      pwa.setWakeLock(lock);
    }
  }

  fit.addListener(sync);
  sync();

  // Solicita armazenamento persistente (o navegador decide; resultado em "Dados e segurança").
  Store.instance.gt?.backend.requestPersist();

  if (!kGtPublicBuild && gtTestMode) _registerTestHooks();

  // Divisão semanal pessoal: arquivo local servido só no PC (nunca publicado). Ausente → nada.
  // Idempotente pelo id da divisão; nunca sobrescreve dias que o usuário já configurou.
  // Na build pública (GitHub Pages) a configuração local não existe e nem é procurada.
  if (!kGtPublicBuild && (!gtTestMode || Uri.base.queryParameters['gt_config'] == '1')) {
    pwa.fetchText(kLocalConfigFile).then((text) {
      if (text == null || text.trim().isEmpty) return;
      final p = parseSplitConfig(text);
      if (p.config == null) {
        saveStatus.notices.add('Configuração local ignorada: ${p.errors.join(' ')}');
        return;
      }
      applySplitConfig(fit, p.config!, source: kLocalConfigFile);
    });
  }
}

/// Arquivo de configuração pessoal opcional, relativo ao endereço do app.
const kLocalConfigFile = 'gt-config-local.json';

/// Troca o perfil padrão do GymMane ("InlitX"/"inlitx") pelo neutro, uma vez.
/// Um nome que o usuário escolheu nunca é alterado.
bool migrateDefaultProfile(FitState f) {
  if (f.gtMeta['profileDefaulted'] == true) return false;
  var changed = false;
  if (f.profile.name == 'InlitX') {
    f.profile.name = kDefaultName;
    changed = true;
  }
  if (f.profile.handle == 'inlitx') {
    f.profile.handle = kDefaultHandle;
    changed = true;
  }
  f.gtMeta['profileDefaulted'] = true;
  f.gtPersist();
  if (changed) f.notifyListeners();
  return changed;
}

void _registerTestHooks() {
  // ?gt_toque=1 (R002-P02): testes de toque com a acessibilidade DESLIGADA, como no iPhone.
  // Com a árvore de acessibilidade ligada, os toques iriam para elementos DOM e não passariam
  // pelo caminho real (canvas -> coordenadas -> hit test do Flutter).
  if (Uri.base.queryParameters['gt_toque'] != '1') SemanticsBinding.instance.ensureSemantics();
  final pwa = PwaBridge.instance;
  String ok([Object? v]) => jsonEncode({'ok': true, 'value': ?v});

  // Só LOCALIZA widgets (por texto ou chave) e diz se o centro deles recebe o toque no hit test
  // do Flutter. Não aciona nada: o teste toca depois com eventos reais de toque.
  pwa.registerTestHook('rects', (arg) {
    final out = <Map<String, Object?>>[];
    final binding = WidgetsBinding.instance;
    final viewId = binding.platformDispatcher.implicitView?.viewId ?? 0;
    void visit(Element e) {
      final w = e.widget;
      String? label;
      if (w is Text) {
        label = w.data ?? w.textSpan?.toPlainText();
      } else if (w is RichText) {
        label = w.text.toPlainText();
      }
      final k = w.key;
      final keyStr = k is ValueKey ? '${k.value}' : null;
      final all = arg == '*' && label != null && label.trim().isNotEmpty;
      if (all || (label != null && label.trim() == arg) || keyStr == arg) {
        final ro = e.renderObject;
        if (ro is RenderBox && ro.attached && ro.hasSize) {
          final o = ro.localToGlobal(Offset.zero);
          final c = ro.localToGlobal(ro.size.center(Offset.zero));
          final hit = HitTestResult();
          binding.hitTestInView(hit, c, viewId);
          out.add({
            'x': o.dx, 'y': o.dy, 'w': ro.size.width, 'h': ro.size.height,
            'hittable': hit.path.any((h) => identical(h.target, ro)),
            if (all) 'label': label.trim(),
          });
        }
      }
      e.visitChildren(visit);
    }

    binding.rootElement?.visitChildren(visit);
    return jsonEncode(out);
  });

  // Só LÊ os textos exibidos sob o widget com a chave dada (ex.: relatório do diagnóstico de toque).
  pwa.registerTestHook('texts', (arg) {
    final out = <String>[];
    void collect(Element e) {
      final w = e.widget;
      if (w is Text) {
        final s = w.data ?? w.textSpan?.toPlainText();
        if (s != null) out.add(s);
      }
      e.visitChildren(collect);
    }

    void find(Element e) {
      final k = e.widget.key;
      if (k is ValueKey && '${k.value}' == arg) {
        collect(e);
        return;
      }
      e.visitChildren(find);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(find);
    return jsonEncode(out);
  });

  pwa.registerTestHook('state', (_) {
    final s = fit.session;
    return jsonEncode({
      'revision': kGtRevision,
      'build': kGtBuildId,
      'save': saveStatus.state.name,
      'lastSavedAt': saveStatus.lastSavedAt?.toIso8601String(),
      'confirmedWrites': saveStatus.confirmedWrites,
      'failedWrites': saveStatus.failedWrites,
      'backend': saveStatus.backendName,
      'notices': saveStatus.notices,
      'loadSource': Store.instance.lastLoad?.source,
      'sessions': fit.sessions.length,
      'routines': [
        for (final r in fit.routines) {'id': r.id, 'name': r.name, 'n': r.exerciseIds.length, 'group': r.group}
      ],
      'weeklyPlan': {for (final e in fit.weeklyPlan.entries) '${e.key}': e.value},
      'bodyweight': fit.bodyweight.length,
      'measures': fit.measures.length,
      'nutritionBeta': fit.nutritionBeta,
      'restSeconds': fit.restSeconds,
      'units': fit.units,
      'gt': fit.gtMeta,
      'theme': fit.themePref,
      'profileName': fit.profile.name,
      'quarantined': [for (final q in Store.instance.quarantined) q.key],
      'todayEmpty': gtTodayPlannedEmpty(fit),
      'todayRoutine': fit.todayRoutine?.id,
      'live': s == null
          ? null
          : {
              'complete': s.complete,
              'active': fit.isSessionActive,
              'exercises': [
                for (final e in s.exercises)
                  {
                    'id': e.id,
                    'swappedFrom': e.swappedFrom,
                    'sets': [
                      for (final st in e.sets) {'done': st.done, 'reps': st.reps, 'w': st.weight}
                    ]
                  }
              ],
              'restEndsAt': s.restEndsAt?.toIso8601String(),
              'restRemaining': s.restRemaining,
            },
      'pwa': {
        'swActive': pwa.swActive,
        'offlineReady': pwa.offlineReady,
        'updateAvailable': pwa.updateAvailable,
        'libCached': pwa.libCached,
        'libTotal': pwa.libTotal,
        'safeTop': pwa.safeTop,
        'safeBottom': pwa.safeBottom,
        'standalone': pwa.standalone,
      },
    });
  });

  pwa.registerTestHook('addToRoutine', (arg) {
    final a = (jsonDecode(arg) as Map).cast<String, dynamic>();
    fit.toggleRoutineExercise(a['routine'] as String, (a['exercise'] as String?) ?? fit.allExercises.first.id);
    return ok();
  });
  pwa.registerTestHook('renameRoutine', (arg) {
    final a = (jsonDecode(arg) as Map).cast<String, dynamic>();
    fit.renameRoutine(a['routine'] as String, a['name'] as String);
    return ok();
  });
  pwa.registerTestHook('startRoutine', (arg) {
    final r = fit.routines.firstWhere((r) => r.id == arg);
    fit.startRoutine(r);
    if (fit.countingDown) fit.endCountdown();
    return ok(fit.session?.exercises.length);
  });
  pwa.registerTestHook('toggleSet', (arg) {
    final a = (jsonDecode(arg) as List).cast<num>();
    fit.toggleSet(a[0].toInt(), a[1].toInt());
    return ok();
  });
  pwa.registerTestHook('setWeight', (arg) {
    final a = (jsonDecode(arg) as List).cast<num>();
    fit.setSessionWeight(a[0].toInt(), a[1].toInt(), a[2].toDouble());
    return ok();
  });
  pwa.registerTestHook('setRest', (arg) {
    fit.setRest(int.parse(arg));
    return ok();
  });
  pwa.registerTestHook('swap', (arg) {
    final a = (jsonDecode(arg) as List);
    fit.swapSessionExercise((a[0] as num).toInt(), a[1] as String);
    return ok();
  });
  pwa.registerTestHook('swapOptions', (arg) => ok([for (final e in fit.swapOptions(arg, n: 3)) e.id]));
  pwa.registerTestHook('finish', (_) {
    fit.finishSession();
    return ok(fit.sessions.length);
  });
  pwa.registerTestHook('addBodyweight', (arg) {
    fit.addBodyweight(double.parse(arg));
    return ok();
  });
  pwa.registerTestHook('addMeasure', (arg) {
    final a = (jsonDecode(arg) as Map).cast<String, dynamic>();
    fit.addMeasure(a['key'] as String, (a['value'] as num).toDouble());
    return ok();
  });
  pwa.registerTestHook('setRestSeconds', (arg) {
    fit.setRestSeconds(int.parse(arg));
    return ok();
  });
  pwa.registerTestHook('exportBackup', (_) => ok(buildBackup(fit.toJson(), deviceId: deviceIdOf(fit))));
  pwa.registerTestHook('importBackup', (arg) {
    final check = validateBackup(arg);
    if (!check.ok) return ok({'ok': false, 'message': check.errors.join(' · ')});
    fit.gtMeta['lastRestore'] = {'done': false};
    restoreBackup(fit, check).then((r) {
      fit.gtMeta['lastRestore'] = {'done': true, 'ok': r.ok, 'message': r.message};
    });
    return ok({'ok': true, 'message': 'restauração iniciada'});
  });
  pwa.registerTestHook('setTheme', (arg) {
    fit.setThemePref(arg);
    return ok(fit.themePref);
  });
  pwa.registerTestHook('assignDay', (arg) {
    final a = jsonDecode(arg) as List;
    fit.assignRoutineToDay((a[0] as num).toInt(), a[1] as String?);
    return ok();
  });
  pwa.registerTestHook('importSplit', (arg) {
    final p = parseSplitConfig(arg);
    if (!p.ok) return ok({'ok': false, 'errors': p.errors});
    final r = applySplitConfig(fit, p.config!, force: true, source: 'teste');
    return ok({'ok': true, 'created': r.created, 'assigned': r.assigned, 'kept': r.keptDays});
  });
  pwa.registerTestHook('persistNow', (_) {
    fit.persistNow();
    return ok();
  });
  // R003 — navegação para capturas de tela (somente build de teste).
  pwa.registerTestHook('route', (arg) {
    fit.pushRoute(arg);
    return ok(fit.route);
  });
  pwa.registerTestHook('openScreen', (arg) {
    final nav = gtNavigatorKey.currentState;
    if (nav == null) return ok(false);
    final Widget? w = switch (arg) {
      'aparelhos' => const EquipmentListScreen(),
      'aparelho-novo' => const EquipmentEditScreen(),
      'dados' => const DataSafetyScreen(),
      'fotos' => const PhotoRecoveryScreen(),
      'toque' => const TouchDiagnosticsScreen(),
      _ when arg.startsWith('aparelho:') => EquipmentDetailScreen(id: arg.substring(9)),
      _ when arg.startsWith('versoes:') => RoutineRevisionsScreen(routineId: arg.substring(8)),
      _ => null,
    };
    if (w == null) return ok(false);
    nav.push(PageRouteBuilder<void>(pageBuilder: (_, _, _) => w));
    return ok(true);
  });
  pwa.registerTestHook('skipOnboarding', (_) {
    if (!fit.onboarded) fit.completeOnboarding();
    return ok(fit.onboarded);
  });
  pwa.registerTestHook('openExercise', (arg) {
    fit.openExercise(arg);
    return ok();
  });
  pwa.registerTestHook('closeScreen', (_) {
    gtNavigatorKey.currentState?.maybePop();
    return ok();
  });
  pwa.registerTestHook('addEquipment', (arg) {
    final m = jsonDecode(arg) as Map<String, dynamic>;
    final a = Aparelho.fromJson(m)!;
    fit.addEquipment(a);
    return ok(a.id);
  });
  pwa.registerTestHook('slotEquipment', (arg) {
    final m = jsonDecode(arg) as Map<String, dynamic>;
    fit.setSlotEquipment(m['ficha'] as String, m['slot'] as String, m['aparelho'] as String?);
    return ok();
  });
}
