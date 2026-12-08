// GYM TRACKER R002 — "Treino de hoje" quando a ficha planejada para o dia ainda está vazia.
//
// Substitui a sugestão genérica herdada ("Foco de hoje") nesse caso: mostra o nome correto
// da ficha do dia, avisa que os exercícios ainda não foram cadastrados e oferece editar a
// ficha ou fazer um treino livre. Nada é inventado (exercícios, cargas ou repetições).

import 'package:flutter/material.dart';

import '../../models/workout.dart';
import '../../state/fit_state.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';
import '../../widgets/ui_kit.dart';
import '../../widgets/svg_icon.dart';

const kGtTodayLabel = 'TREINO DE HOJE';
const kGtEmptyRoutineMsg = 'Exercícios ainda não cadastrados nesta ficha.';
const kGtEditRoutine = 'Editar ficha';
const kGtFreeWorkout = 'Treino livre';

/// Verdadeiro quando hoje há uma ficha planejada, mas sem exercícios.
bool gtTodayPlannedEmpty(FitState f) {
  if (f.restingToday) return false;
  final r = f.todayRoutine;
  return r != null && r.exerciseIds.isEmpty;
}

class GtTodayPlannedEmpty extends StatelessWidget {
  const GtTodayPlannedEmpty({super.key, required this.routine});
  final Routine routine;

  @override
  Widget build(BuildContext context) {
    final gc = context.gc;
    return Container(
      key: const ValueKey('gt-today-empty'),
      decoration: BoxDecoration(color: gc.bgRaised, borderRadius: BorderRadius.circular(26)),
      padding: const EdgeInsets.fromLTRB(22, 22, 22, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(kGtTodayLabel,
              style: AppTheme.f(10.5, weight: FontWeight.w700, color: gc.textTertiary, letterSpacing: 1.4)),
          const SizedBox(height: 9),
          Text(fit.routineTitle(routine),
              key: const ValueKey('gt-today-name'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppTheme.f(28, weight: FontWeight.w800, color: gc.text, height: 1.1)),
          const SizedBox(height: 8),
          Row(children: [
            Icon(Icons.info_outline_rounded, size: 16, color: gc.warn),
            const SizedBox(width: 6),
            Flexible(
              child: Text(kGtEmptyRoutineMsg,
                  style: AppTheme.f(13.5, weight: FontWeight.w600, color: gc.textSecondary)),
            ),
          ]),
          const SizedBox(height: 18),
          Row(children: [
            Expanded(
              child: PrimaryButton(
                key: const ValueKey('gt-today-edit'),
                label: kGtEditRoutine,
                height: 52,
                onTap: () => fit.openRoutine(routine.id),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: PrimaryButton(
                key: const ValueKey('gt-today-free'),
                label: kGtFreeWorkout,
                icon: Ic.play,
                height: 52,
                bg: gc.bgRaised2,
                fg: gc.text,
                onTap: () => fit.startWorkout(),
              ),
            ),
          ]),
        ],
      ),
    );
  }
}
