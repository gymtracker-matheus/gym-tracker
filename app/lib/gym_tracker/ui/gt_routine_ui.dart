// GYM TRACKER V1 — ficha (R003): aparelho e meta de progressão por exercício da ficha,
// e versões anteriores da ficha (revisões) com restauração não destrutiva.

import 'package:flutter/material.dart';

import '../../state/fit_state.dart';
import '../../widgets/dialogs.dart';
import '../r003/gt_data.dart';
import 'equipment_screens.dart';
import 'save_indicator.dart' show fmtDateTime;

class GtSlotRows extends StatelessWidget {
  const GtSlotRows({super.key, required this.routineId, required this.slot, required this.exId});
  final String routineId;
  final String slot;
  final String exId;

  Future<void> _goal(BuildContext context) async {
    final c = TextEditingController(text: fit.slotGoal(routineId, slot));
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Meta de progressão'),
        content: TextField(
          key: const Key('gt-slot-goal-field'),
          controller: c,
          autofocus: true,
          maxLines: 3,
          decoration: const InputDecoration(hintText: 'Ex.: subir 2,5 kg quando fizer 12 reps em todas as séries'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Salvar')),
        ],
      ),
    );
    if (ok == true) fit.setSlotGoal(routineId, slot, c.text.trim());
    c.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: fit,
      builder: (context, _) {
        final eqId = fit.slotEquipment(routineId, slot);
        final a = eqId == null ? null : fit.equipmentById(eqId);
        final goal = fit.slotGoal(routineId, slot);
        return Column(children: [
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              key: const Key('gt-slot-equip'),
              minTileHeight: 60,
              leading: EquipmentThumb(photo: a?.foto ?? '', size: 40),
              title: const Text('Aparelho'),
              subtitle: Text(a?.rotulo ?? 'Não definido'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                final c = await pickEquipmentFor(context, exId, current: eqId);
                if (c != null) fit.setSlotEquipment(routineId, slot, c.id);
              },
            ),
          ),
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              key: const Key('gt-slot-goal'),
              minTileHeight: 56,
              leading: const Icon(Icons.flag_outlined),
              title: const Text('Meta de progressão'),
              subtitle: Text(goal.isEmpty ? 'Não definida' : goal, maxLines: 2, overflow: TextOverflow.ellipsis),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _goal(context),
            ),
          ),
        ]);
      },
    );
  }
}

const _motivos = {
  'inicio-treino': 'versão usada em um treino',
  'edicao': 'edição',
  'antes-da-alteracao': 'antes de uma alteração',
  'substituicao-permanente': 'substituição permanente',
  'antes-de-restaurar': 'antes de restaurar',
};

String _motivo(String m) {
  if (m.startsWith('restaurada')) return m;
  if (m.startsWith('duplicada')) return m;
  return _motivos[m] ?? m;
}

class RoutineRevisionsScreen extends StatelessWidget {
  const RoutineRevisionsScreen({super.key, required this.routineId});
  final String routineId;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Versões da ficha')),
      body: ListenableBuilder(
        listenable: fit,
        builder: (context, _) {
          final revs = fit.routineRevisions(routineId).reversed.toList();
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 48),
            children: [
              const Text('Cada versão é guardada quando a ficha é editada, usada em um treino ou alterada por '
                  'uma substituição. Restaurar cria uma nova versão; nenhuma é apagada.'),
              const SizedBox(height: 12),
              if (revs.isEmpty) const Text('Ainda sem versões registradas.'),
              for (final (i, r) in revs.indexed) _tile(context, r, i == 0),
            ],
          );
        },
      ),
    );
  }

  Widget _tile(BuildContext context, FichaRevisao r, bool current) {
    final ficha = r.ficha['ficha'];
    final ids = ficha is Map ? ficha['ex'] : null;
    final n = ids is List ? ids.length : null;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        key: ValueKey('gt-rev-${r.id}'),
        title: Text('Versão ${r.numero}${current ? ' (atual)' : ''}'),
        subtitle: Text('${fmtDateTime(r.at)} · ${_motivo(r.motivo)}${n == null ? '' : ' · $n exercícios'}'),
        trailing: current
            ? null
            : TextButton(
                key: ValueKey('gt-rev-restore-${r.numero}'),
                onPressed: () async {
                  final ok = await askConfirm(
                    context,
                    title: 'Restaurar a versão ${r.numero}?',
                    body: 'A ficha volta a ser como era nessa versão. A versão atual fica guardada nesta lista.',
                    confirmLabel: 'Restaurar',
                    cancelLabel: 'Cancelar',
                  );
                  if (ok) fit.restoreRoutineRevision(routineId, r.id);
                },
                child: const Text('Restaurar'),
              ),
      ),
    );
  }
}
