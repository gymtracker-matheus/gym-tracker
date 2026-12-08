// GYM TRACKER V1 — avisos legais exigidos (GPL-3.0 §7(b) do GymMane, CC BY-SA 4.0, OFL).

import 'package:flutter/material.dart';

import '../revision.dart';

class GtAboutCard extends StatelessWidget {
  const GtAboutCard({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(kGtProject, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Text('Revisão $kGtRevision ($kGtChannel) · build $kGtBuiltAt', style: theme.textTheme.bodyMedium),
        const SizedBox(height: 10),
        const Text(kGtAttribution, style: TextStyle(fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Text('Versão original utilizada: $kGtBaseName $kGtBaseVersion (commit ${kGtBaseCommit.substring(0, 7)}) — '
            '$kGtBaseRepo', style: small),
        const SizedBox(height: 10),
        Text('Licenças', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(
          '• Código: GNU GPL-3.0, com o termo adicional §7(b) do GymMane (atribuição). '
          'O código-fonte correspondente acompanha cada revisão publicada.\n'
          '• Ilustrações e animações de exercícios: CC BY-SA 4.0 — Workout Guide (Bryl Lim), '
          'Everkinetic e Open Exercise Art (Alex Mollard). Alterações: traçados convertidos para '
          'desenho vetorial tingido pelo tema.\n'
          '• Fontes Nunito, Anton, Archivo, Space Mono e Instrument Serif: SIL Open Font License 1.1. Roboto: Apache-2.0.\n'
          '• Ícones Phosphor: MIT. Demais bibliotecas: ver "Licenças de software".',
          style: small,
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () => showLicensePage(
            context: context,
            applicationName: kGtProject,
            applicationVersion: '$kGtRevision — $kGtAttribution',
          ),
          child: const Text('Licenças de software'),
        ),
      ]),
    );
  }
}
