// GYM TRACKER V1 — protocolo JSON para IA, versão PRELIMINAR (R003).
//
// Exportação estável e legível de: exercícios usados, aparelhos, fichas (planejado),
// divisão semanal, sessões (planejado × realizado), semanas e substituições.
// Regras: IDs estáveis; campos opcionais; valor desconhecido = null explícito (nunca 0).
// A importação de fichas geradas por IA é da R004 (não implementada aqui).

import '../../models/exercise.dart';
import '../../models/workout.dart';
import '../../state/fit_state.dart';
import 'gt_data.dart';

const kProtocolName = 'gym-tracker-ia';
const kProtocolVersion = '0.3-preliminar';

/// Semana ISO-8601: sem-2026-W49.
String weekIdOf(DateTime d) {
  final day = DateTime.utc(d.year, d.month, d.day);
  final thursday = day.add(Duration(days: 4 - day.weekday));
  final first = DateTime.utc(thursday.year, 1, 1);
  final week = (thursday.difference(first).inDays ~/ 7) + 1;
  return 'sem-${thursday.year}-W${week.toString().padLeft(2, '0')}';
}

String _date(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

String _kind(SetKind k) => switch (k) {
      SetKind.warmup => 'aquecimento',
      SetKind.normal => 'principal',
      _ => k.name,
    };

Map<String, Object?> _plannedSet(PlannedSet p, int n) => {
      'n': n,
      'tipo': _kind(p.kind),
      'reps_min': p.reps,
      'reps_max': p.repsMax ?? p.reps,
      'carga_kg': p.weightKg,
      'tempo_s': p.sec,
      'distancia_km': p.km,
    };

Map<String, Object?> _loggedSet(LoggedSet s, String id, int n) => {
      'id': id,
      'n': n,
      'tipo': _kind(s.kind),
      'reps': s.sided ? null : s.reps,
      'reps_esq': s.left,
      'reps_dir': s.right,
      'carga_kg': s.weight,
      'rpe': s.rpe,
      'tempo_s': s.sec,
      'distancia_km': s.km,
      if (s.note.isNotEmpty) 'obs': s.note,
    };

Map<String, Object?> exportAiProtocol(FitState f, {DateTime? now}) {
  final g = f.gt3;
  final usedEx = <String>{};
  final fichas = <Map<String, Object?>>[];
  for (final r in f.routines) {
    final itens = <Map<String, Object?>>[];
    for (final (i, slot) in r.exerciseIds.indexed) {
      final exId = slotExercise(slot);
      usedEx.add(exId);
      final plan = r.plan[slot] ?? const <PlannedSet>[];
      itens.add({
        'slot': slot,
        'ordem': i + 1,
        'exercicio_id': exId,
        'aparelho_id': g.fichaAparelho[r.id]?[slot],
        'series_planejadas': plan.isEmpty ? (r.sets[slot] ?? r.sets[exId]) : plan.length,
        'series': [for (final (k, p) in plan.indexed) _plannedSet(p, k + 1)],
        'descanso_s': r.rest[slot] ?? r.rest[exId],
        'meta_progressao': (g.fichaMeta[r.id]?[slot] ?? '').isEmpty ? null : g.fichaMeta[r.id]![slot],
        'alternativas': r.alts[slot] ?? const <String>[],
        'obs': r.exerciseNotes[slot] ?? r.exerciseNotes[exId],
        'conjugado_com_proximo': r.chained.contains(slot),
      });
      usedEx.addAll(r.alts[slot] ?? const []);
    }
    fichas.add({
      'id': r.id,
      'nome': r.name,
      'grupo': r.group.isEmpty ? null : r.group,
      'arquivada': r.archived,
      'revisao': g.ultimaRevisao(r.id)?.numero,
      'itens': itens,
    });
  }

  final sessoes = <Map<String, Object?>>[];
  final semanas = <String, List<String>>{};
  for (final s in f.sessions) {
    final sid = s.gid ?? 'ses-legado-${s.date.millisecondsSinceEpoch}';
    final w = weekIdOf(s.date);
    (semanas[w] ??= []).add(sid);
    final ex = <Map<String, Object?>>[];
    for (final (i, e) in s.exercises.indexed) {
      usedEx.add(e.id);
      if (e.swappedFrom != null) usedEx.add(e.swappedFrom!);
      final eid = '$sid/ex-${i + 1}';
      ex.add({
        'id': eid,
        'ordem': i + 1,
        'slot': e.slot,
        'planejado': {
          'exercicio_id': e.swappedFrom ?? (e.slot == null ? null : e.id),
          'aparelho_id': e.plannedEq,
        },
        'realizado': {'exercicio_id': e.id, 'aparelho_id': e.eq},
        'substituido': e.swappedFrom != null || (e.plannedEq != null && e.eq != e.plannedEq),
        'motivo_substituicao': e.reason,
        'escopo_substituicao': e.scope,
        'series': [for (final (k, st) in e.sets.indexed) _loggedSet(st, '$eid/s-${k + 1}', k + 1)],
      });
    }
    sessoes.add({
      'id': sid,
      'data': _date(s.date),
      'inicio': s.date.toIso8601String(),
      'duracao_s': s.durationSec,
      'semana_id': w,
      'ficha_id': s.routineId,
      'ficha_revisao': s.planRev,
      'exercicios': ex,
    });
  }

  String nameOf(String id) {
    final e = f.exerciseById(id);
    return e == null ? id : exerciseName(e);
  }

  return {
    'protocolo': kProtocolName,
    'versao': kProtocolVersion,
    'gerado_em': (now ?? DateTime.now()).toUtc().toIso8601String(),
    'unidade_carga': 'kg',
    'regras': {
      'desconhecido': 'null (nunca 0)',
      'ids_estaveis': true,
      'planejado_e_realizado_separados': true,
    },
    'dados': {
      'exercicios': [
        for (final id in usedEx.toList()..sort())
          {
            'id': id,
            'nome': nameOf(id),
            'nome_original': f.exerciseById(id)?.name,
            'grupo_principal': f.exerciseById(id)?.primary,
            'grupos_secundarios': f.exerciseById(id)?.secondary ?? const <String>[],
            'apelidos': g.apelidosDe(id),
          },
      ],
      'aparelhos': [for (final a in g.aparelhos) _aparelho(a)],
      'divisao_semanal': [
        for (var d = 1; d <= 7; d++) {'dia_semana': d, 'ficha_id': f.weeklyPlan[d]},
      ],
      'fichas': fichas,
      'semanas': [
        for (final e in semanas.entries) {'id': e.key, 'sessoes': e.value},
      ],
      'sessoes': sessoes,
      'substituicoes': [for (final s in g.substituicoes) s.toJson()],
    },
  };
}

Map<String, Object?> _aparelho(Aparelho a) => {
      'id': a.id,
      'nome': a.nome,
      'identificacao': a.apelido.isEmpty ? null : a.apelido,
      'tem_foto': a.foto.isNotEmpty,
      'fabricante': a.fabricante,
      'modelo': a.modelo,
      'grupo_muscular': a.grupo,
      'exercicios': a.exercicios,
      'tipo': a.tipo,
      'tipo_carga': a.tipoCarga,
      'carga_min_kg': a.cargaMin,
      'carga_max_kg': a.cargaMax,
      'incrementos_kg': a.incrementos,
      'modo_carga': a.modoCarga,
      'disponivel': a.disponivel,
      'arquivado': a.arquivado,
      'excluido': a.excluido,
    };
