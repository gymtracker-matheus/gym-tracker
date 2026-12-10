// GYM TRACKER V1 — treino em andamento (R003): aparelho do exercício, motivo e escopo da
// substituição ("Somente nesta sessão" × "Alterar também a ficha"), deixar para depois.

import 'package:flutter/material.dart';

import '../../state/fit_state.dart';
import '../r003/gt_data.dart';
import 'equipment_screens.dart';

/// Detalhes pedidos ao substituir: motivo (opcional), observação e escopo. null = cancelado.
typedef SwapDetails = ({String? reason, String note, EscopoSubstituicao escopo});

Future<SwapDetails?> askSwapDetails(BuildContext context, {required String title, required bool hasPlan}) {
  String? reason;
  var escopo = EscopoSubstituicao.sessao;
  final note = TextEditingController();
  return showModalBottomSheet<SwapDetails>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheet) => StatefulBuilder(
      builder: (sheet, set) => Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(sheet).bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(title, style: Theme.of(sheet).textTheme.titleMedium),
            const SizedBox(height: 12),
            const Text('Motivo (opcional)'),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final m in kMotivosSubstituicao.entries)
                ChoiceChip(
                  key: ValueKey('gt-swap-reason-${m.key}'),
                  label: Text(m.value),
                  selected: reason == m.key,
                  onSelected: (on) => set(() => reason = on ? m.key : null),
                ),
            ]),
            const SizedBox(height: 10),
            TextField(controller: note, decoration: const InputDecoration(labelText: 'Observação (opcional)')),
            const SizedBox(height: 14),
            if (hasPlan) ...[
              RadioGroup<EscopoSubstituicao>(
                groupValue: escopo,
                onChanged: (v) => set(() => escopo = v ?? escopo),
                child: const Column(children: [
                  RadioListTile<EscopoSubstituicao>(
                    key: Key('gt-swap-scope-sessao'),
                    contentPadding: EdgeInsets.zero,
                    value: EscopoSubstituicao.sessao,
                    title: Text('Somente nesta sessão'),
                    subtitle: Text('A ficha continua como está.'),
                  ),
                  RadioListTile<EscopoSubstituicao>(
                    key: Key('gt-swap-scope-ficha'),
                    contentPadding: EdgeInsets.zero,
                    value: EscopoSubstituicao.ficha,
                    title: Text('Alterar também a ficha'),
                    subtitle: Text('Vale para os próximos treinos. A versão anterior da ficha fica guardada.'),
                  ),
                ]),
              ),
              const SizedBox(height: 8),
            ],
            FilledButton(
              key: const Key('gt-swap-confirm'),
              onPressed: () => Navigator.of(sheet).pop((reason: reason, note: note.text.trim(), escopo: escopo)),
              child: const Text('Confirmar'),
            ),
          ]),
        ),
      ),
    ),
  ).whenComplete(note.dispose);
}

bool sessionHasPlanSlot(int exIdx) {
  final s = fit.session;
  if (s == null || s.routineId == null || exIdx < 0 || exIdx >= s.exercises.length) return false;
  return fit.routineById(s.routineId!)?.exerciseIds.contains(s.exercises[exIdx].routineSlot) ?? false;
}

/// Substituição completa: pede motivo/escopo e aplica.
Future<void> gtSwapTo(BuildContext context, int exIdx, String toId) async {
  final d = await askSwapDetails(context,
      title: 'Substituir por ${exerciseLabel(toId)}', hasPlan: sessionHasPlanSlot(exIdx));
  if (d == null) return;
  String? eq;
  final options = fit.gt3.aparelhosDe(toId);
  if (options.length == 1) eq = options.first.id;
  if (options.length > 1 && context.mounted) {
    final c = await pickEquipmentFor(context, toId);
    eq = c?.id;
  }
  fit.swapSessionExercise(exIdx, toId, toEq: eq, reason: d.reason, note: d.note, escopo: d.escopo);
}

/// Troca o aparelho do exercício [exIdx] (cargas vêm do histórico do novo aparelho).
Future<void> gtChangeEquipment(BuildContext context, int exIdx) async {
  final s = fit.session;
  if (s == null || exIdx >= s.exercises.length) return;
  final e = s.exercises[exIdx];
  final c = await pickEquipmentFor(context, e.id, current: e.eq);
  if (c == null || !context.mounted) return;
  if (c.id == e.eq) return;
  final hasPlan = sessionHasPlanSlot(exIdx);
  final started = e.sets.any((st) => st.done);
  if (!hasPlan && !started && e.eq == null) {
    fit.setSessionEquipment(exIdx, c.id);
    return;
  }
  final d = await askSwapDetails(context,
      title: c.id == null ? 'Sem aparelho definido' : 'Usar ${fit.equipmentById(c.id!)?.nome ?? 'aparelho'}',
      hasPlan: hasPlan);
  if (d == null) return;
  fit.setSessionEquipment(exIdx, c.id, reason: d.reason, note: d.note, escopo: d.escopo);
}

/// Chip do aparelho no cabeçalho do exercício: foto + nome; toque para trocar.
class GtEquipmentChip extends StatelessWidget {
  const GtEquipmentChip({super.key, required this.exIdx, this.compact = false});
  final int exIdx;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final s = fit.session;
    if (s == null || exIdx >= s.exercises.length) return const SizedBox.shrink();
    final e = s.exercises[exIdx];
    final a = e.eq == null ? null : fit.equipmentById(e.eq!);
    final known = fit.gt3.aparelhosDe(e.id).isNotEmpty;
    if (a == null && !known && compact) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final reg = a == null
        ? ''
        : [
            if (a.regBanco != null) 'banco ${a.regBanco}',
            if (a.regEncosto != null) 'encosto ${a.regEncosto}',
            if (a.regAltura != null) 'altura ${a.regAltura}',
            for (final r in a.regOutras) '${r.nome} ${r.valor}',
          ].join(' · ');
    return Semantics(
      button: true,
      label: a == null ? 'Escolher aparelho' : 'Aparelho ${a.nome}. Trocar aparelho',
      child: InkWell(
        key: const Key('gt-session-equip'),
        borderRadius: BorderRadius.circular(14),
        onTap: () => gtChangeEquipment(context, exIdx),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Container(
            padding: const EdgeInsets.fromLTRB(4, 4, 12, 4),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: cs.outlineVariant),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              EquipmentThumb(photo: a?.foto ?? '', size: 36, radius: 10),
              const SizedBox(width: 8),
              Flexible(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(a?.rotulo ?? (known ? 'Escolher aparelho' : 'Aparelho'),
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                  if (reg.isNotEmpty)
                    Text(reg, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5)),
                  if (e.eq != null && e.plannedEq != null && e.eq != e.plannedEq)
                    const Text('aparelho diferente do planejado', style: TextStyle(fontSize: 11.5)),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Lista de exercícios pendentes para voltar a um deles.
Future<void> showPendingSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheet) {
        final s = fit.session;
        final pend = fit.pendingSessionExercises;
        return ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 24),
          children: [
            const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text('Exercícios pendentes')),
            if (pend.isEmpty) const ListTile(title: Text('Nenhum pendente.')),
            for (final i in pend)
              ListTile(
                key: ValueKey('gt-pending-$i'),
                minTileHeight: 56,
                title: Text(exerciseLabel(s!.exercises[i].id)),
                subtitle: Text('${s.exercises[i].sets.where((x) => !x.done && x.counts).length} séries por fazer'),
                trailing: i == s.currentIndex ? const Icon(Icons.play_arrow) : null,
                onTap: () {
                  Navigator.of(sheet).pop();
                  fit.goToSessionExercise(i);
                },
              ),
          ],
        );
      },
    );
