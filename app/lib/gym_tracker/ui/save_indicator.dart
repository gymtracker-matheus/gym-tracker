// GYM TRACKER V1 — indicador global de salvamento + aviso de atualização.

import 'package:flutter/material.dart';
import '../backup/gt_backup.dart' show fmtBr;

import '../../state/fit_state.dart';
import '../../services/local_store.dart';
import '../persistence/gt_persistence.dart';
import '../web/pwa_bridge.dart';
import '../workout_guard.dart';
import 'data_safety_screen.dart';
import '../../theme/app_colors.dart';

final GlobalKey<NavigatorState> gtNavigatorKey = GlobalKey<NavigatorState>();

const kSavePending = Color(0xFFF59E0B);
const kSaveSaving = Color(0xFF3B82F6);
const kSaveSaved = Color(0xFF22C55E);
const kSaveError = Color(0xFFEF4444);
const kSaveIdle = Color(0xFF9CA3AF);

Color saveColor(SaveState s) => switch (s) {
      SaveState.pending => kSavePending,
      SaveState.saving => kSaveSaving,
      SaveState.saved => kSaveSaved,
      SaveState.error => kSaveError,
      SaveState.idle => kSaveIdle,
    };

String saveLabel(SaveState s) => switch (s) {
      SaveState.pending => 'Alterações pendentes',
      SaveState.saving => 'Salvando…',
      SaveState.saved => 'Salvo',
      SaveState.error => 'Erro ao salvar',
      SaveState.idle => 'Nada a salvar ainda',
    };

String fmtDateTime(DateTime? d) => d == null ? '—' : fmtBr(d);

void openDataSafety() {
  gtNavigatorKey.currentState?.push(MaterialPageRoute<void>(builder: (_) => const DataSafetyScreen()));
}

/// Cor fixa da faixa sob a barra de status do sistema (ver GtOverlay).
const kGtStatusInset = Color(0xFF101419);

/// Junta as áreas seguras do Flutter com as lidas do CSS (o Flutter web informa sempre 0).
MediaQueryData gtWithSafeArea(MediaQueryData mq, {double top = 0, double right = 0, double bottom = 0, double left = 0}) {
  EdgeInsets m(EdgeInsets e) => EdgeInsets.fromLTRB(
      e.left > left ? e.left : left, e.top > top ? e.top : top, e.right > right ? e.right : right,
      e.bottom > bottom ? e.bottom : bottom);
  return mq.copyWith(padding: m(mq.padding), viewPadding: m(mq.viewPadding));
}

/// Camada do GYM TRACKER (R002): uma faixa de estado fina, logo abaixo da área segura
/// superior, que faz parte do layout (não flutua sobre o app). Por isso o indicador nunca
/// cobre botões. Em erro, a faixa vira um aviso vermelho com "Tentar de novo"; havendo
/// nova versão (e nenhum treino em andamento), um aviso azul. O conteúdo do app recebe o
/// espaço restante, sem a margem superior que a faixa já ocupa. As áreas seguras do iPhone
/// (barra de status, recorte, barra de início) são aplicadas aqui para todo o app.
class GtOverlay extends StatelessWidget {
  const GtOverlay({super.key, required this.child});
  final Widget child;

  static const railHeight = 18.0;

  @override
  Widget build(BuildContext context) {
    final bg = Theme.of(context).extension<GymColors>()?.pageBg ?? Theme.of(context).scaffoldBackgroundColor;
    return ListenableBuilder(
      listenable: PwaBridge.instance,
      builder: (context, _) {
        final p = PwaBridge.instance;
        final mq = gtWithSafeArea(MediaQuery.of(context),
            top: p.safeTop, right: p.safeRight, bottom: p.safeBottom, left: p.safeLeft);
        return ColoredBox(
          color: bg,
          child: Column(children: [
            // Área da barra de status: sempre escura. No iPhone instalado a barra é
            // "black-translucent" (texto branco) e precisaria de fundo escuro também no tema claro.
            Container(key: const ValueKey('gt-status-inset'), height: mq.padding.top, color: kGtStatusInset),
            // Material transparente: esta camada fica acima do Navigator (sem estilo de texto herdado).
            const Material(type: MaterialType.transparency, child: GtStatusRail()),
            // R003: recorte global. Várias listas herdadas usam clipBehavior: Clip.none (para o
            // desfoque das bordas) e, ao rolar, pintavam por cima da faixa de status e do
            // indicador de gravação. O recorte vale para todas as telas, atuais e futuras.
            Expanded(
              child: ClipRect(
                key: const ValueKey('gt-content-clip'),
                child: MediaQuery(data: mq.removePadding(removeTop: true), child: child),
              ),
            ),
          ]),
        );
      },
    );
  }
}

/// Faixa de estado: ponto colorido + "Salvo · 14:32"; aviso de erro; aviso de atualização.
class GtStatusRail extends StatelessWidget {
  const GtStatusRail({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([saveStatus, PwaBridge.instance, fit]),
      builder: (context, _) {
        final s = saveStatus.state;
        final p = PwaBridge.instance;
        if (s == SaveState.error) {
          return _Banner(
            key: const Key('gt-rail-error'),
            color: kSaveError,
            text: 'Erro ao salvar. Seus dados desta tela ainda não estão gravados.',
            action: 'Tentar de novo',
            semantics: 'Erro ao salvar. Tocar em Tentar de novo',
            onAction: () => Store.instance.gt?.retry() ?? fit.persistNow(),
            onTap: openDataSafety,
          );
        }
        if (p.updateAvailable && !workoutInProgress(fit)) {
          return _Banner(
            key: const Key('gt-rail-update'),
            color: kSaveSaving,
            text: 'Nova versão ${p.newRevision ?? ''} disponível.',
            action: 'Ver',
            semantics: 'Nova versão disponível. Tocar em Ver',
            onAction: openDataSafety,
            onTap: openDataSafety,
          );
        }
        final gc = Theme.of(context).extension<GymColors>();
        final at = saveStatus.lastSavedAt;
        final hhmm = at == null ? '' : ' · ${fmtBr(at).substring(11, 16)}';
        final label = '${saveLabel(s)}$hhmm';
        return Semantics(
          key: const Key('gt-rail'),
          label: 'Indicador de salvamento: ${saveLabel(s)} · última gravação confirmada: ${fmtDateTime(at)}',
          child: ExcludeSemantics(
            child: SizedBox(
              height: GtOverlay.railHeight,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(color: saveColor(s), shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 10.5,
                          height: 1,
                          fontWeight: FontWeight.w600,
                          color: gc?.textTertiary ?? Colors.grey)),
                  ),
                ]),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    super.key,
    required this.color,
    required this.text,
    required this.action,
    required this.semantics,
    required this.onAction,
    required this.onTap,
  });
  final Color color;
  final String text;
  final String action;
  final String semantics;
  final VoidCallback onAction;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: semantics,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: double.infinity,
          color: color,
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.only(left: 14, right: 4),
          child: Row(children: [
            Expanded(
              child: Text(text,
                  style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600, height: 1.2)),
            ),
            TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(
                foregroundColor: Colors.white,
                minimumSize: const Size(64, 44),
                textStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
              ),
              child: Text(action),
            ),
          ]),
        ),
      ),
    );
  }
}


/// Entrada para "Dados e segurança" em Configurações → Dados (somente na web).
class GtDataSafetyEntry extends StatelessWidget {
  const GtDataSafetyEntry({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: saveStatus,
      builder: (context, _) => Card(
        child: ListTile(
          leading: Icon(Icons.shield_outlined, color: saveColor(saveStatus.state)),
          title: const Text('Dados e segurança'),
          subtitle: Text('${saveLabel(saveStatus.state)} · backup, cópias internas, offline e atualizações'),
          trailing: const Icon(Icons.chevron_right),
          onTap: openDataSafety,
        ),
      ),
    );
  }
}
