// GYM TRACKER V1 — "Fotos de perfil guardadas" (R003).
// Lista as fotos de perfil encontradas neste aparelho (armazenamento de imagens, cópias
// internas automáticas, cópia do armazenamento antigo). Somente leitura até o usuário escolher
// "Usar esta foto" e confirmar. Mostra também o histórico de revisões deste aparelho, que
// ajuda a entender uma perda (ex.: dados do app instalados do zero).

import 'package:flutter/material.dart';

import '../../state/fit_state.dart';
import '../../widgets/dialogs.dart';
import '../media/gt_media.dart';
import '../media/photo_guard.dart';
import 'save_indicator.dart' show fmtDateTime;

class PhotoRecoveryScreen extends StatefulWidget {
  const PhotoRecoveryScreen({super.key});

  @override
  State<PhotoRecoveryScreen> createState() => _PhotoRecoveryScreenState();
}

class _PhotoRecoveryScreenState extends State<PhotoRecoveryScreen> {
  List<PhotoCandidate>? _found;
  DeviceHistory? _hist;
  String? _msg;

  @override
  void initState() {
    super.initState();
    _scan();
  }

  Future<void> _scan() async {
    final found = await findStoredProfilePhotos(fit);
    final hist = await deviceHistory();
    if (!mounted) return;
    setState(() {
      _found = found;
      _hist = hist;
    });
  }

  Future<void> _use(PhotoCandidate c) async {
    final ok = await askConfirm(
      context,
      title: 'Usar esta foto no perfil?',
      body: fit.profilePhoto == null
          ? 'A foto será colocada no seu perfil.'
          : 'A foto atual será trocada. Ela continua guardada e aparece nesta lista.',
      confirmLabel: 'Usar esta foto',
      cancelLabel: 'Cancelar',
    );
    if (!ok || !mounted) return;
    final r = await fit.setProfilePhoto(c.bytes);
    if (!mounted) return;
    setState(() => _msg = r.stored ? 'Foto aplicada e gravada.' : 'Foto aplicada; cópia extra não gravada: ${r.error}');
    _scan();
  }

  @override
  Widget build(BuildContext context) {
    final found = _found;
    final current = fit.profile.photoRef;
    final h = _hist;
    return Scaffold(
      appBar: AppBar(title: const Text('Fotos de perfil guardadas')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 48),
        children: [
          const Text('Fotos de perfil encontradas neste aparelho. Nada é alterado até você escolher '
              '"Usar esta foto".'),
          if (_msg != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_msg!)),
          const SizedBox(height: 12),
          if (found == null) const Center(child: CircularProgressIndicator()),
          if (found != null && found.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(14),
                child: Text('Nenhuma foto de perfil foi encontrada neste aparelho: nem no armazenamento de '
                    'imagens, nem nas cópias internas. Se a foto existia, ela não chegou a ser gravada '
                    'aqui ou os dados deste app foram iniciados do zero (veja o histórico abaixo).'),
              ),
            ),
          for (final c in found ?? const <PhotoCandidate>[])
            Card(
              key: ValueKey('gt-photo-${c.id}'),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  ClipOval(
                    child: Image.memory(c.bytes, width: 72, height: 72, fit: BoxFit.cover, gaplessPlayback: true,
                        errorBuilder: (_, _, _) => const SizedBox(width: 72, height: 72, child: Icon(Icons.broken_image))),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(c.id == current ? 'Foto atual' : 'Encontrada em ${fmtDateTime(c.at)}',
                          style: const TextStyle(fontWeight: FontWeight.w700)),
                      Text('${(c.bytes.length / 1024).toStringAsFixed(0)} KB · ${sniffMime(c.bytes)}',
                          style: const TextStyle(fontSize: 12)),
                      for (final s in c.sources.take(4)) Text('• $s', style: const TextStyle(fontSize: 12)),
                      if (c.id != current)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: FilledButton(
                            key: ValueKey('gt-photo-use-${c.id}'),
                            onPressed: () => _use(c),
                            child: const Text('Usar esta foto'),
                          ),
                        ),
                    ]),
                  ),
                ]),
              ),
            ),
          const SizedBox(height: 16),
          if (h != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Histórico deste aparelho', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  Text('Armazenamento: ${h.backend}'),
                  Text('Cópias internas: ${h.snapshots}'
                      '${h.oldest == null ? '' : ' · a mais antiga de ${fmtDateTime(h.oldest)} (${h.oldestRevision})'}'),
                  Text('Revisões vistas nas cópias: ${h.revisions.isEmpty ? '—' : h.revisions.join(', ')}'),
                  Text('Cópias com foto de perfil: ${h.snapshotsWithPhoto}'),
                  Text('Imagens no armazenamento de imagens: ${h.mediaCount}'),
                  const SizedBox(height: 6),
                  const Text(
                    'As cópias internas guardam as últimas gravações e cada atualização. Se a mais antiga '
                    'é da revisão atual, os dados deste app começaram depois da atualização (por exemplo, '
                    'ícone adicionado de novo à tela de início).',
                    style: TextStyle(fontSize: 12),
                  ),
                ]),
              ),
            ),
        ],
      ),
    );
  }
}
