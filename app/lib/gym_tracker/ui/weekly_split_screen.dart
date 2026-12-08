// GYM TRACKER R002 — tela "Divisão semanal".
//
// Edição completa da divisão: ficha de cada dia (ou descanso), renomear, criar ficha,
// abrir a ficha para cadastrar exercícios, importar uma divisão privada (arquivo ou texto,
// com prévia e confirmação) e exportar a divisão atual. Os dados ficam só no aparelho.

import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../services/file_share.dart';
import '../../state/fit_state.dart';
import '../split_config.dart';
import '../web/pwa_bridge.dart';
import 'save_indicator.dart';

void openWeeklySplit() {
  gtNavigatorKey.currentState?.push(MaterialPageRoute<void>(builder: (_) => const WeeklySplitScreen()));
}

class GtWeeklySplitEntry extends StatelessWidget {
  const GtWeeklySplitEntry({super.key});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ListTile(
        key: const ValueKey('gt-split-entry'),
        leading: const Icon(Icons.calendar_view_week_rounded),
        title: const Text('Divisão semanal'),
        subtitle: const Text('Ficha de cada dia, importar ou exportar a divisão'),
        trailing: const Icon(Icons.chevron_right),
        onTap: openWeeklySplit,
      ),
    );
  }
}

class WeeklySplitScreen extends StatefulWidget {
  const WeeklySplitScreen({super.key});

  @override
  State<WeeklySplitScreen> createState() => _WeeklySplitScreenState();
}

class _WeeklySplitScreenState extends State<WeeklySplitScreen> {
  static const _rest = '__descanso__';
  String? _msg;

  void _say(String m) {
    if (mounted) setState(() => _msg = m);
  }

  void _assign(int day, String? id) {
    fit.assignRoutineToDay(day, id == _rest ? null : id);
    setState(() {});
  }

  Future<String?> _askName(String title, String initial) {
    final ctrl = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: 'Nome da ficha'),
          onSubmitted: (v) => Navigator.pop(c, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(c, ctrl.text), child: const Text('Salvar')),
        ],
      ),
    );
  }

  Future<void> _rename(String id) async {
    final r = fit.routines.where((x) => x.id == id).firstOrNull;
    if (r == null) return;
    final name = await _askName('Renomear ficha', r.name);
    if (name == null || name.trim().isEmpty) return;
    fit.renameRoutine(id, name);
    setState(() {});
  }

  Future<void> _newFor(int day) async {
    final name = await _askName('Nova ficha para ${kWeekdayNames[day].toLowerCase()}', '');
    if (name == null || name.trim().isEmpty) return;
    final id = fit.createRoutine(name);
    _assign(day, id);
  }

  void _edit(String id) {
    Navigator.of(context).pop();
    fit.openRoutine(id);
  }

  Future<void> _importFile() async {
    final res = await FilePicker.platform.pickFiles(type: FileType.any, withData: true);
    final bytes = res?.files.single.bytes;
    if (bytes == null) return;
    await _import(utf8.decode(bytes, allowMalformed: true), res!.files.single.name);
  }

  Future<void> _importPaste() async {
    final ctrl = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Colar divisão (JSON)'),
        content: TextField(controller: ctrl, maxLines: 8, decoration: const InputDecoration(hintText: '{ ... }')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(c, ctrl.text), child: const Text('Ver prévia')),
        ],
      ),
    );
    if (text != null && text.trim().isNotEmpty) await _import(text, 'texto colado');
  }

  Future<void> _import(String text, String source) async {
    final p = parseSplitConfig(text);
    if (!p.ok) {
      _say('Divisão rejeitada ($source): ${p.errors.join(' ')} Nada foi alterado.');
      return;
    }
    final c = p.config!;
    final pv = previewSplit(fit, c);
    final items = c.routines.fold<int>(0, (a, r) => a + r.itemCount);
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Importar "${c.name}"?'),
        content: SingleChildScrollView(
          child: Text([
            'Origem: $source',
            if (pv.alreadyApplied) 'Esta divisão já foi importada antes; dias já configurados serão mantidos.',
            for (final d in c.days)
              '${kWeekdayNames[d.weekday]}: ${c.routine(d.routineId)?.name ?? d.routineId}',
            '',
            'Fichas novas (vazias): ${pv.create.length}',
            'Dias a preencher: ${pv.assign.length}',
            if (pv.keep.isNotEmpty)
              'Dias mantidos (já têm outra ficha sua): ${pv.keep.map((d) => kWeekdayNames[d.weekday]).join(', ')}',
            if (items > 0) 'Os $items exercício(s) do arquivo não são importados nesta revisão.',
            '',
            'Nenhum treino, carga ou histórico é alterado.',
          ].join('\n')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Importar')),
        ],
      ),
    );
    if (ok != true) return;
    final r = applySplitConfig(fit, c, force: true, source: source);
    _say('Divisão importada: ${r.created} ficha(s) criada(s), ${r.assigned} dia(s) preenchido(s)'
        '${r.keptDays.isEmpty ? '' : ', ${r.keptDays.length} dia(s) mantido(s)'}.');
  }

  Future<void> _export() async {
    final now = DateTime.now();
    final text = exportSplitConfig(fit, now: now);
    final stamp = now.toIso8601String().substring(0, 10);
    final name = 'gym-tracker-divisao-$stamp.json';
    final res = await PwaBridge.instance.saveFile(name, utf8Bytes(text), 'application/json');
    if (res == 'indisponivel') await shareFile(name, utf8Bytes(text), mime: 'application/json');
    _say('Divisão exportada: $name');
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: fit,
      builder: (context, _) {
        final routines = [...fit.routines]..sort((a, b) => fit.routineTitle(a).compareTo(fit.routineTitle(b)));
        return Scaffold(
          appBar: AppBar(title: const Text('Divisão semanal')),
          body: SafeArea(
            top: false,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                const Text('Escolha a ficha de cada dia. Cada ficha é independente: '
                    'mudar uma não altera as outras.'),
                const SizedBox(height: 12),
                for (var d = 1; d <= 7; d++) _day(d, routines),
                const SizedBox(height: 16),
                if (_msg != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(_msg!, key: const ValueKey('gt-split-msg')),
                  ),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  OutlinedButton.icon(
                      onPressed: _importFile,
                      icon: const Icon(Icons.file_open_outlined),
                      label: const Text('Importar arquivo')),
                  OutlinedButton.icon(
                      onPressed: _importPaste,
                      icon: const Icon(Icons.content_paste),
                      label: const Text('Colar JSON')),
                  OutlinedButton.icon(
                      onPressed: _export, icon: const Icon(Icons.ios_share), label: const Text('Exportar')),
                ]),
                const SizedBox(height: 12),
                const Text(
                  'A divisão é pessoal e fica só neste aparelho (e nos seus backups). '
                  'Formato de importação: protocolo gym-tracker-ia (tipo "planejamento").',
                  style: TextStyle(fontSize: 12.5),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _day(int d, List routines) {
    final current = fit.weeklyPlan[d];
    final known = current != null && fit.routines.any((r) => r.id == current);
    final r = known ? fit.routines.firstWhere((x) => x.id == current) : null;
    return Card(
      key: ValueKey('gt-split-day-$d'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              SizedBox(
                width: 72,
                child: Text(kWeekdayNames[d], style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
              ),
              Expanded(
                child: DropdownButton<String>(
                  key: ValueKey('gt-split-select-$d'),
                  isExpanded: true,
                  value: known ? current : _rest,
                  underline: const SizedBox.shrink(),
                  items: [
                    const DropdownMenuItem(value: _rest, child: Text('Descanso')),
                    for (final x in routines)
                      DropdownMenuItem(
                          value: x.id as String,
                          child: Text(fit.routineTitle(x), overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (v) => _assign(d, v),
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'Opções de ${kWeekdayNames[d].toLowerCase()}',
                onSelected: (a) => switch (a) {
                  'edit' => _edit(current!),
                  'rename' => _rename(current!),
                  'new' => _newFor(d),
                  _ => null,
                },
                itemBuilder: (_) => [
                  if (known) const PopupMenuItem(value: 'edit', child: Text('Editar exercícios da ficha')),
                  if (known) const PopupMenuItem(value: 'rename', child: Text('Renomear ficha')),
                  const PopupMenuItem(value: 'new', child: Text('Nova ficha para este dia')),
                ],
              ),
            ]),
            if (r != null)
              Padding(
                padding: const EdgeInsets.only(left: 72),
                child: Text(
                  r.exerciseIds.isEmpty
                      ? 'Exercícios ainda não cadastrados'
                      : '${r.exerciseIds.length} exercício(s)',
                  style: const TextStyle(fontSize: 12.5),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
