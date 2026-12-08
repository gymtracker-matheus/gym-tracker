// GYM TRACKER — divisão semanal por configuração (R002).
//
// A divisão pessoal do usuário NÃO faz parte do código publicado. Ela entra por:
//  * um arquivo de configuração local servido só no PC (`gt-config-local.json`, lançador
//    do Windows, a partir de `dados/pessoais/`), ou
//  * importação privada no app (arquivo ou texto colado) em "Divisão semanal".
//
// Formato aceito: protocolo `gym-tracker-ia` (tipo "planejamento"), o mesmo da R000:
//   { "protocolo": "gym-tracker-ia", "tipo": "planejamento",
//     "dados": { "divisao": { "id", "nome", "dias": [ { "dia_semana": 1..7, "ficha_id" } ] },
//                "fichas": [ { "id", "nome", "itens": [] } ] } }
//
// Regras (iguais às da R001):
//  * fichas independentes, criadas vazias: nenhum exercício, carga ou repetição inventado;
//  * idempotente pelo id da divisão (marcador em `gtMeta.seeds`): não duplica nem sobrescreve
//    edições ao reabrir, atualizar ou restaurar;
//  * nunca substitui um dia que o usuário já tenha atribuído a outra ficha;
//  * fichas já existentes (mesmo id) não são renomeadas nem alteradas.

import 'dart:convert';

import '../models/workout.dart';
import '../state/fit_state.dart';

class SplitDay {
  const SplitDay(this.weekday, this.routineId);
  final int weekday;
  final String routineId;
}

class SplitRoutine {
  const SplitRoutine(this.id, this.name, {this.itemCount = 0});
  final String id;
  final String name;

  /// Itens (exercícios) presentes no arquivo. Não são importados nesta revisão.
  final int itemCount;
}

class SplitConfig {
  const SplitConfig({required this.id, required this.name, required this.days, required this.routines});
  final String id;
  final String name;
  final List<SplitDay> days;
  final List<SplitRoutine> routines;

  SplitRoutine? routine(String id) {
    for (final r in routines) {
      if (r.id == id) return r;
    }
    return null;
  }
}

class SplitParse {
  const SplitParse(this.config, this.errors);
  final SplitConfig? config;
  final List<String> errors;
  bool get ok => config != null && errors.isEmpty;
}

/// Lê e valida um arquivo de divisão. Nunca lança exceção.
SplitParse parseSplitConfig(String text) {
  final errors = <String>[];
  Object? raw;
  try {
    raw = jsonDecode(text);
  } on FormatException {
    return const SplitParse(null, ['O texto não é um JSON válido.']);
  }
  if (raw is! Map) return const SplitParse(null, ['O JSON não é um objeto.']);
  if (raw['protocolo'] != null && raw['protocolo'] != 'gym-tracker-ia') {
    errors.add('Protocolo desconhecido: ${raw['protocolo']}.');
  }
  final dados = raw['dados'];
  final div = dados is Map ? dados['divisao'] : null;
  final fichas = dados is Map ? dados['fichas'] : null;
  if (div is! Map) return SplitParse(null, [...errors, 'Faltou "dados.divisao".']);
  final id = div['id'];
  if (id is! String || id.trim().isEmpty) errors.add('A divisão precisa de um "id".');
  final name = (div['nome'] as Object?)?.toString() ?? 'Divisão semanal';

  final routines = <SplitRoutine>[];
  if (fichas is List) {
    for (final f in fichas) {
      if (f is! Map || f['id'] is! String || (f['id'] as String).isEmpty) {
        errors.add('Ficha sem "id".');
        continue;
      }
      final itens = f['itens'];
      routines.add(SplitRoutine(f['id'] as String, (f['nome'] ?? f['id']).toString(),
          itemCount: itens is List ? itens.length : 0));
    }
  }
  final days = <SplitDay>[];
  final seen = <int>{};
  final dias = div['dias'];
  if (dias is! List || dias.isEmpty) {
    errors.add('A divisão precisa de "dias".');
  } else {
    for (final d in dias) {
      final wd = d is Map ? d['dia_semana'] : null;
      final rid = d is Map ? d['ficha_id'] : null;
      if (wd is! num || wd < 1 || wd > 7 || wd != wd.roundToDouble()) {
        errors.add('Dia da semana inválido: $wd (use 1 = segunda … 7 = domingo).');
        continue;
      }
      if (!seen.add(wd.toInt())) errors.add('Dia ${wd.toInt()} repetido.');
      if (rid == null) continue; // dia de descanso
      if (rid is! String || rid.isEmpty) {
        errors.add('Dia ${wd.toInt()}: "ficha_id" inválido.');
        continue;
      }
      if (!routines.any((r) => r.id == rid)) routines.add(SplitRoutine(rid, rid));
      days.add(SplitDay(wd.toInt(), rid));
    }
  }
  if (errors.isNotEmpty) return SplitParse(null, errors);
  return SplitParse(SplitConfig(id: (id as String).trim(), name: name, days: days, routines: routines), const []);
}

/// Prévia do que a aplicação faria (sem alterar nada).
class SplitPreview {
  const SplitPreview({required this.alreadyApplied, required this.create, required this.assign, required this.keep});
  final bool alreadyApplied;
  final List<SplitRoutine> create;
  final List<SplitDay> assign;

  /// Dias que já têm outra ficha do usuário: serão preservados.
  final List<SplitDay> keep;
}

bool splitApplied(FitState f, String id) => ((f.gtMeta['seeds'] as Map?) ?? const {}).containsKey(id);

SplitPreview previewSplit(FitState f, SplitConfig c) {
  final create = [for (final r in c.routines) if (!f.routines.any((x) => x.id == r.id)) r];
  final assign = <SplitDay>[];
  final keep = <SplitDay>[];
  for (final d in c.days) {
    final current = f.weeklyPlan[d.weekday];
    if (current == null) {
      assign.add(d);
    } else if (current != d.routineId) {
      keep.add(d);
    }
  }
  return SplitPreview(alreadyApplied: splitApplied(f, c.id), create: create, assign: assign, keep: keep);
}

class SplitResult {
  const SplitResult({required this.applied, this.created = 0, this.assigned = 0, this.keptDays = const []});
  final bool applied;
  final int created;
  final int assigned;
  final List<int> keptDays;
}

/// Aplica a divisão (idempotente). Com [force], reaplica uma divisão já marcada, ainda
/// sem sobrescrever dias atribuídos a outras fichas nem alterar fichas existentes.
SplitResult applySplitConfig(FitState f, SplitConfig c, {DateTime? now, bool force = false, String source = ''}) {
  if (splitApplied(f, c.id) && !force) return const SplitResult(applied: false);
  var created = 0;
  var assigned = 0;
  final kept = <int>[];
  for (final r in c.routines) {
    if (!f.routines.any((x) => x.id == r.id)) {
      f.routines.add(Routine(r.id, r.name, [], group: c.name));
      created++;
    }
  }
  for (final d in c.days) {
    final current = f.weeklyPlan[d.weekday];
    if (current == null) {
      f.weeklyPlan[d.weekday] = d.routineId;
      assigned++;
    } else if (current != d.routineId) {
      kept.add(d.weekday);
    }
  }
  final seeds = <String, dynamic>{...((f.gtMeta['seeds'] as Map?)?.cast<String, dynamic>() ?? const {})};
  seeds[c.id] = {
    'at': (now ?? DateTime.now()).toUtc().toIso8601String(),
    'name': c.name,
    'created': created,
    'assigned': assigned,
    'keptDays': kept,
    if (source.isNotEmpty) 'source': source,
  };
  f.gtMeta['seeds'] = seeds;
  f.gtPersist();
  f.notifyListeners();
  return SplitResult(applied: true, created: created, assigned: assigned, keptDays: kept);
}

/// Exporta a divisão atual no mesmo protocolo (para backup pessoal ou para a IA).
String exportSplitConfig(FitState f, {DateTime? now}) {
  final at = (now ?? DateTime.now()).toUtc();
  final ids = <String>{for (final e in f.weeklyPlan.entries) e.value};
  final dias = [
    for (var d = 1; d <= 7; d++) {'dia_semana': d, 'ficha_id': f.weeklyPlan[d]},
  ];
  final fichas = [
    for (final r in f.routines)
      if (ids.contains(r.id)) {'id': r.id, 'nome': r.name, 'itens': [for (final e in r.exerciseIds) {'exercicio_id': e}]},
  ];
  return const JsonEncoder.withIndent('  ').convert({
    'protocolo': 'gym-tracker-ia',
    'versao': '1.0.0-preliminar',
    'tipo': 'planejamento',
    'gerado_em': at.toIso8601String(),
    'gerado_por': 'gym-tracker',
    'dados': {
      'divisao': {'id': 'div-exportada-${at.millisecondsSinceEpoch}', 'nome': 'Divisão exportada', 'dias': dias},
      'fichas': fichas,
    },
  });
}

const kWeekdayNames = ['', 'Segunda', 'Terça', 'Quarta', 'Quinta', 'Sexta', 'Sábado', 'Domingo'];
