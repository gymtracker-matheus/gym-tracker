// GYM TRACKER V1 — bloco do exercício (R003): nomes usados na academia, aparelhos,
// alternativas e histórico separado por aparelho.

import 'package:flutter/material.dart';

import '../../state/fit_state.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';
import 'equipment_screens.dart';
import 'save_indicator.dart' show fmtDateTime;

class GtExerciseSection extends StatelessWidget {
  const GtExerciseSection({super.key, required this.exId});
  final String exId;

  Future<void> _editAliases(BuildContext context) async {
    final c = TextEditingController(text: fit.exerciseAliases(exId).join('; '));
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Como você chama este exercício'),
        content: TextField(
          key: const Key('gt-alias-field'),
          controller: c,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Ex.: supino da articulada; peck deck'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancelar')),
          FilledButton(key: const Key('gt-alias-save'), onPressed: () => Navigator.pop(d, true), child: const Text('Salvar')),
        ],
      ),
    );
    if (ok == true) fit.setExerciseAliases(exId, c.text.split(RegExp(r'[;\n]')));
    c.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final gc = context.gc;
    return ListenableBuilder(
      listenable: fit,
      builder: (context, _) {
        final aliases = fit.exerciseAliases(exId);
        final eqs = fit.gt3.aparelhosDe(exId, arquivados: true);
        final alts = fit.exerciseAlternatives(exId);
        final byEq = <String?, int>{};
        for (final h in fit.exerciseHistory(exId)) {
          byEq[h.ex.eq] = (byEq[h.ex.eq] ?? 0) + 1;
        }
        TextStyle h() => AppTheme.f(15, weight: FontWeight.w800, color: gc.text);
        TextStyle small() => AppTheme.f(12.5, weight: FontWeight.w500, color: gc.textSecondary, height: 1.35);
        return Container(
          key: const Key('gt-exercise-section'),
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 20),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: gc.bgRaised, borderRadius: BorderRadius.circular(20)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text('Na minha academia', style: h())),
              TextButton(key: const Key('gt-alias-edit'), onPressed: () => _editAliases(context), child: const Text('Nomes')),
            ]),
            Text(aliases.isEmpty ? 'Sem nomes próprios. Toque em "Nomes" para usar os nomes que você conhece.'
                : 'Também chamo de: ${aliases.join(', ')}', style: small()),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: Text('Aparelhos', style: h())),
              TextButton(
                key: const Key('gt-ex-add-equip'),
                onPressed: () => Navigator.of(context)
                    .push(MaterialPageRoute<String>(builder: (_) => EquipmentEditScreen(forExercise: exId))),
                child: const Text('Cadastrar'),
              ),
            ]),
            if (eqs.isEmpty) Text('Nenhum aparelho associado.', style: small()),
            for (final a in eqs)
              ListTile(
                contentPadding: EdgeInsets.zero,
                minTileHeight: 56,
                leading: EquipmentThumb(photo: a.foto, size: 44),
                title: Text(a.rotulo),
                subtitle: Text(
                    '${byEq[a.id] ?? 0} treino${(byEq[a.id] ?? 0) == 1 ? '' : 's'} neste aparelho'
                    '${a.arquivado ? ' · arquivado' : ''}'),
                onTap: () => openEquipment(context, a.id),
              ),
            if (byEq.containsKey(null) && eqs.isNotEmpty)
              Text('${byEq[null]} treino(s) sem aparelho definido (antes do cadastro ou sem escolha).', style: small()),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: Text('Alternativas', style: h())),
              TextButton(
                key: const Key('gt-alt-edit'),
                onPressed: () async {
                  final picked = await pickExercises(context, initial: alts);
                  if (picked != null) fit.setExerciseAlternatives(exId, picked);
                },
                child: const Text('Editar'),
              ),
            ]),
            Text(alts.isEmpty ? 'Sem alternativas definidas. Elas aparecem primeiro ao substituir no treino.'
                : alts.map(exerciseLabel).join(' · '), style: small()),
            if (eqs.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('Última vez por aparelho', style: h()),
              for (final a in eqs)
                if (fit.exerciseEquipmentHistory(exId, a.id) case final hs when hs.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text('${a.nome}: ${fit.setsSummary(hs.first.ex.sets)} '
                        '(${fmtDateTime(hs.first.date).substring(0, 10)})', style: small()),
                  ),
            ],
          ]),
        );
      },
    );
  }
}
