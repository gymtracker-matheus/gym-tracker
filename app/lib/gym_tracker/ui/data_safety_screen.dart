// GYM TRACKER V1 — tela "Dados e segurança" (R001).

import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../screens/about_screen.dart';
import '../../services/file_share.dart';
import '../../services/local_store.dart';
import '../../state/fit_state.dart';
import '../backup/gt_backup.dart';
import '../persistence/backend.dart';
import '../r003/gt_protocol.dart';
import '../persistence/gt_persistence.dart';
import '../revision.dart';
import '../web/pwa_bridge.dart';
import '../workout_guard.dart';
import 'save_indicator.dart';
import 'photo_recovery_screen.dart';
import 'touch_diagnostics_screen.dart';

String fmtBytes(int? b) {
  if (b == null) return '—';
  if (b < 1024) return '$b B';
  if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(1)} KB';
  if (b < 1024 * 1024 * 1024) return '${(b / 1024 / 1024).toStringAsFixed(1)} MB';
  return '${(b / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}

class DataSafetyScreen extends StatefulWidget {
  const DataSafetyScreen({super.key});

  @override
  State<DataSafetyScreen> createState() => _DataSafetyScreenState();
}

class _DataSafetyScreenState extends State<DataSafetyScreen> {
  StorageInfo? _info;
  List<SnapshotRecord> _snaps = const [];
  String? _msg;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _refresh();
    PwaBridge.instance.refreshStatus();
  }

  Future<void> _refresh() async {
    final gt = Store.instance.gt;
    final info = await gt?.backend.estimate();
    final snaps = await gt?.snapshots() ?? const <SnapshotRecord>[];
    if (mounted) {
      setState(() {
        _info = info;
        _snaps = snaps;
      });
    }
  }

  void _say(String m) {
    if (!mounted) return;
    setState(() => _msg = m);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(m)));
  }

  Future<void> _persistRequest() async {
    final ok = await Store.instance.gt?.backend.requestPersist() ?? false;
    _say(ok
        ? 'O navegador concedeu armazenamento persistente.'
        : 'O navegador não concedeu armazenamento persistente (decisão do navegador). Mantenha backups exportados.');
    await _refresh();
  }

  Future<void> _export() async {
    setState(() => _busy = true);
    try {
      fit.persistNow();
      await Store.instance.flush();
      final now = DateTime.now();
      final text = buildBackup(fit.toJson(), deviceId: deviceIdOf(fit), now: now, midia: await referencedMedia(fit));
      final name = backupFileName(now);
      final res = await PwaBridge.instance.saveFile(name, utf8Bytes(text), 'application/json');
      if (res == 'indisponivel') await shareFile(name, utf8Bytes(text), mime: 'application/json');
      fit.gtMeta['lastExport'] = now.toUtc().toIso8601String();
      fit.gtPersist();
      _say('Backup gerado: $name (${fmtBytes(text.length)}).');
    } catch (e) {
      _say('Falha ao gerar o backup: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importFile() async {
    final res = await FilePicker.platform.pickFiles(type: FileType.any, withData: true);
    final bytes = res?.files.single.bytes;
    if (bytes == null) return;
    await _importText(utf8.decode(bytes, allowMalformed: true), res!.files.single.name);
  }

  Future<void> _importPaste() async {
    final ctrl = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Colar backup (JSON)'),
        content: TextField(controller: ctrl, maxLines: 8, decoration: const InputDecoration(hintText: '{ ... }')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(c, ctrl.text), child: const Text('Validar')),
        ],
      ),
    );
    if (text != null && text.trim().isNotEmpty) await _importText(text, 'texto colado');
  }

  Future<void> _importText(String text, String source) async {
    final check = validateBackup(text);
    if (!check.ok) {
      _say('Backup rejeitado ($source): ${check.errors.join(' · ')}. Nada foi alterado.');
      return;
    }
    if (!mounted) return;
    final c = check.counts;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Restaurar backup?'),
        content: Text([
          'Origem: $source',
          'Formato: ${check.kind}${check.revision != null ? ' · revisão ${check.revision}' : ''}',
          if (check.createdAt != null) 'Criado em: ${fmtDateTime(check.createdAt)}',
          'Treinos: ${c['sessions']} · Fichas: ${c['routines']} · Pesos: ${c['bodyweight']} · '
              'Medidas: ${c['measures']} · Exercícios próprios: ${c['custom']}',
          ...check.warnings,
          '',
          'Os dados atuais serão substituídos. Antes, será criada uma cópia interna de recuperação.',
        ].join('\n')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Restaurar')),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _busy = true);
    final r = await restoreBackup(fit, check);
    if (mounted) setState(() => _busy = false);
    _say(r.message);
    await _refresh();
  }

  Future<void> _restoreSnapshot(SnapshotRecord s) async {
    final check = validateBackup(s.state.text);
    if (!check.ok) {
      _say('Esta cópia interna não passou na validação: ${check.errors.join(' · ')}');
      return;
    }
    await _importText(s.state.text, 'cópia interna de ${fmtDateTime(s.at)} (${s.reason})');
  }

  Future<void> _applyUpdate() async {
    if (workoutInProgress(fit)) {
      _say('Finalize o treino para atualizar.');
      return;
    }
    fit.persistNow();
    await Store.instance.flush();
    if (saveStatus.state == SaveState.error) {
      _say('Há erro de gravação. Resolva antes de atualizar.');
      return;
    }
    PwaBridge.instance.applyUpdate();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Dados e segurança')),
      body: ListenableBuilder(
        listenable: Listenable.merge([saveStatus, PwaBridge.instance, fit]),
        builder: (context, _) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 48),
          children: [
            if (_busy) const LinearProgressIndicator(),
            if (_msg != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_msg!)),
            _saveCard(),
            _storageCard(),
            _offlineCard(),
            _updateCard(),
            _backupCard(),
            _photosCard(),
            _aiCard(),
            _snapshotsCard(),
            _aboutCard(),
          ],
        ),
      ),
    );
  }

  Widget _card(String title, List<Widget> children) => Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            ...children,
          ]),
        ),
      );

  Widget _row(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 170, child: Text(k, style: const TextStyle(fontWeight: FontWeight.w600))),
          Expanded(child: Text(v)),
        ]),
      );

  Widget _saveCard() {
    final s = saveStatus;
    return _card('Gravação', [
      Row(children: [
        Container(width: 14, height: 14, decoration: BoxDecoration(color: saveColor(s.state), shape: BoxShape.circle)),
        const SizedBox(width: 8),
        Text(saveLabel(s.state), style: const TextStyle(fontWeight: FontWeight.w700)),
      ]),
      const SizedBox(height: 6),
      _row('Última gravação confirmada', fmtDateTime(s.lastSavedAt)),
      _row('Armazenamento', s.backendName),
      _row('Gravações nesta sessão', '${s.confirmedWrites} confirmadas · ${s.failedWrites} com falha'),
      if (s.message != null) _row('Detalhe', s.message!),
      for (final n in s.notices) Padding(padding: const EdgeInsets.only(top: 4), child: Text('• $n')),
      if (s.state == SaveState.error)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: FilledButton(
              onPressed: () => Store.instance.gt?.retry() ?? fit.persistNow(), child: const Text('Tentar novamente')),
        ),
      const SizedBox(height: 6),
      const Text('Legenda: laranja = pendente · azul = salvando · verde = salvo · vermelho = erro.',
          style: TextStyle(fontSize: 12)),
    ]);
  }

  Widget _storageCard() {
    final i = _info;
    return _card('Armazenamento do navegador', [
      _row('Ocupado / cota', '${fmtBytes(i?.usage)} / ${fmtBytes(i?.quota)}'),
      _row('Persistente', i?.persisted == null ? 'não informado' : (i!.persisted! ? 'sim' : 'não')),
      const SizedBox(height: 6),
      OutlinedButton(onPressed: _persistRequest, child: const Text('Solicitar armazenamento persistente')),
      const SizedBox(height: 4),
      const Text(
          'Mesmo persistente, o armazenamento do navegador pode ser apagado (ex.: remover o app da Tela de Início, '
          'limpar dados do Safari). Exporte backups regularmente.',
          style: TextStyle(fontSize: 12)),
    ]);
  }

  Widget _offlineCard() {
    final p = PwaBridge.instance;
    if (!kIsWeb) return _card('Uso offline', [const Text('Aplicável apenas à versão web.')]);
    final libPct = p.libTotal == 0 ? 0.0 : p.libCached / p.libTotal;
    return _card('Uso offline', [
      _row('Service Worker', !p.supported
          ? 'não suportado'
          : p.swActive
              ? 'ativo (${p.swRevision})'
              : ((p.lastError ?? '').startsWith('Service Worker') ? 'falhou ao registrar' : 'instalando…')),
      if (!p.swActive && (p.lastError ?? '').startsWith('Service Worker'))
        Text('${p.lastError} — este navegador não permitiu o uso offline. O app continua funcionando com internet.',
            style: const TextStyle(color: kSaveError, fontSize: 12)),
      _row('Recursos essenciais', '${p.coreCached}/${p.coreTotal}'),
      Text(
        p.offlineReady
            ? 'Pronto para uso offline: recursos essenciais confirmados no armazenamento.'
            : 'Ainda NÃO está pronto para uso offline. Mantenha a conexão até concluir.',
        style: TextStyle(fontWeight: FontWeight.w700, color: p.offlineReady ? kSaveSaved : kSavePending),
      ),
      const SizedBox(height: 10),
      _row('Biblioteca de animações', '${p.libCached}/${p.libTotal} baixadas'),
      LinearProgressIndicator(value: libPct),
      if (p.libFailed > 0) Text('${p.libFailed} arquivos falharam.', style: const TextStyle(color: kSaveError)),
      const SizedBox(height: 6),
      Text(
          p.libComplete
              ? 'Biblioteca completa disponível offline.'
              : 'Animações já abertas ficam salvas. Baixe a biblioteca completa para ver todas offline.',
          style: const TextStyle(fontSize: 12)),
      const SizedBox(height: 6),
      FilledButton.tonal(
        onPressed: p.libDownloading || p.libComplete || !p.swActive ? null : p.downloadLibrary,
        child: Text(p.libDownloading
            ? 'Baixando… ${(libPct * 100).toStringAsFixed(0)}%'
            : (p.libFailed > 0 ? 'Tentar novamente' : 'Baixar biblioteca completa')),
      ),
    ]);
  }

  Widget _updateCard() {
    final p = PwaBridge.instance;
    final inWorkout = workoutInProgress(fit);
    return _card('Atualizações', [
      _row('Revisão em uso', '$kGtRevision ($kGtChannel) · build $kGtBuiltAt'),
      if (p.updateAvailable) ...[
        Text('Nova revisão disponível: ${p.newRevision ?? '?'} (${p.newBuild ?? ''})',
            style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        FilledButton(
          onPressed: inWorkout ? null : _applyUpdate,
          child: Text(inWorkout ? 'Finalize o treino para atualizar' : 'Atualizar agora'),
        ),
      ] else
        Text(p.updateInstalling ? 'Baixando nova revisão…' : 'Nenhuma atualização pendente.'),
      if (p.updateError != null)
        Text('Falha ao instalar atualização: ${p.updateError}. A versão atual continua em uso.',
            style: const TextStyle(color: kSaveError)),
      const SizedBox(height: 6),
      OutlinedButton(onPressed: p.checkForUpdate, child: const Text('Verificar atualizações')),
    ]);
  }

  Widget _backupCard() {
    final last = DateTime.tryParse((fit.gtMeta['lastExport'] as String?) ?? '')?.toLocal();
    return _card('Backup externo (arquivo)', [
      const Text('Única proteção contra a perda completa dos dados do navegador. '
          'Guarde o arquivo fora do aparelho (Arquivos/iCloud Drive, PC).'),
      const SizedBox(height: 6),
      _row('Último backup exportado', fmtDateTime(last)),
      const SizedBox(height: 6),
      Wrap(spacing: 8, runSpacing: 8, children: [
        FilledButton(onPressed: _busy ? null : _export, child: const Text('Exportar backup')),
        OutlinedButton(onPressed: _busy ? null : _importFile, child: const Text('Importar arquivo')),
        OutlinedButton(onPressed: _busy ? null : _importPaste, child: const Text('Colar JSON')),
      ]),
      const SizedBox(height: 4),
      const Text('A importação valida o arquivo inteiro antes de alterar qualquer dado.', style: TextStyle(fontSize: 12)),
    ]);
  }

  Future<void> _exportAi() async {
    try {
      final now = DateTime.now();
      final text = const JsonEncoder.withIndent('  ').convert(exportAiProtocol(fit, now: now));
      final name = 'gym-tracker-ia-${now.toIso8601String().substring(0, 10)}.json';
      final res = await PwaBridge.instance.saveFile(name, utf8Bytes(text), 'application/json');
      if (res == 'indisponivel') await shareFile(name, utf8Bytes(text), mime: 'application/json');
      _say('Arquivo para IA gerado: $name (${fmtBytes(text.length)}). Não contém fotos.');
    } catch (e) {
      _say('Não foi possível gerar o arquivo para IA: $e');
    }
  }

  Widget _aiCard() => _card('Arquivo para IA (preliminar)', [
        const Text('Exporta fichas, aparelhos, treinos (planejado × realizado) e substituições no formato '
            'gym-tracker-ia, para análise ou geração de fichas por um assistente. Não inclui fotos. '
            'A importação de fichas geradas fica para a próxima revisão.'),
        const SizedBox(height: 6),
        OutlinedButton(key: const Key('gt-export-ai'), onPressed: _busy ? null : _exportAi, child: const Text('Exportar arquivo para IA')),
      ]);

  Widget _photosCard() => _card('Fotos', [
        Text(fit.profilePhoto == null
            ? 'Perfil sem foto.'
            : 'Foto do perfil gravada em duas cópias (registro principal e armazenamento de imagens).'),
        const SizedBox(height: 6),
        OutlinedButton(
          key: const Key('gt-open-photo-recovery'),
          onPressed: () => Navigator.of(context)
              .push(MaterialPageRoute<void>(builder: (_) => const PhotoRecoveryScreen()))
              .then((_) => mounted ? setState(() {}) : null),
          child: const Text('Fotos de perfil guardadas'),
        ),
      ]);

  Widget _snapshotsCard() {
    return _card('Cópias internas de recuperação', [
      const Text('Ficam neste navegador e servem para desfazer problemas (atualização, restauração, falha). '
          'NÃO protegem contra a exclusão dos dados do navegador.'),
      const SizedBox(height: 6),
      if (_snaps.isEmpty) const Text('Nenhuma cópia ainda.'),
      for (final s in _snaps)
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text('${fmtDateTime(s.at)} — ${s.reason}'),
          subtitle: Text('${fmtBytes(s.state.length)} · ${s.state.appRevision}'),
          trailing: TextButton(onPressed: _busy ? null : () => _restoreSnapshot(s), child: const Text('Restaurar')),
        ),
    ]);
  }

  Widget _aboutCard() => _card('Sobre', [
        _row('Projeto', '$kGtProject · $kGtRevision'),
        _row('Build', '$kGtBuiltAt ($kGtBuildId)'),
        _row('Base', '$kGtBaseName $kGtBaseVersion · ${kGtBaseCommit.substring(0, 7)}'),
        const Text(kGtAttribution, style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        OutlinedButton(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => Scaffold(
                  appBar: AppBar(title: const Text('Sobre')),
                  body: const SingleChildScrollView(
                      padding: EdgeInsets.all(20), child: AboutScreen(embedded: true))))),
          child: const Text('Sobre e licenças'),
        ),
        if (kIsWeb)
          OutlinedButton(
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: (_) => const TouchDiagnosticsScreen())),
            child: const Text('Diagnóstico de toque'),
          ),
      ]);
}
