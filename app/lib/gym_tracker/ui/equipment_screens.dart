// GYM TRACKER V1 — cadastro de aparelhos reais da academia (R003).
//
// Lista, detalhe (com histórico de cargas do aparelho), edição, duplicação, arquivamento e
// exclusão sem perda de histórico. Fotos no armazenamento de imagens (IndexedDB).

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../../catalog/exercise_catalog.dart' show kFilterMuscles;
import '../../models/exercise.dart';
import '../../services/exercise_match.dart';
import '../../state/fit_state.dart';
import '../../widgets/dialogs.dart';
import '../../widgets/photo_source_sheet.dart';
import '../media/gt_media.dart';
import '../r003/gt_data.dart';
import 'save_indicator.dart' show fmtDateTime;

// ---------------------------------------------------------------------------------------
// utilidades
// ---------------------------------------------------------------------------------------

String fmtKg(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '').replaceAll('.', ',');

double? parseDecimal(String raw) {
  final v = raw.trim().replaceAll(',', '.');
  if (v.isEmpty) return null;
  return double.tryParse(v);
}

List<double> parseIncrements(String raw) => [
      for (final p in raw.split(RegExp(r'[;\s/]+|,\s+')))
        ?_positive(parseDecimal(p)),
    ];

double? _positive(double? v) => v != null && v > 0 ? v : null;

String exerciseLabel(String id) {
  final e = fit.exerciseById(id);
  return e == null ? id : exerciseName(e);
}

/// Miniatura da foto (carrega do banco sob demanda).
class EquipmentThumb extends StatelessWidget {
  const EquipmentThumb({super.key, required this.photo, this.size = 48, this.radius = 12});
  final String photo;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget empty() => Container(
          width: size,
          height: size,
          decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(radius)),
          child: Icon(PhosphorIconsRegular.barbell, size: size * 0.45, color: cs.onSurfaceVariant),
        );
    if (photo.isEmpty) return empty();
    return ListenableBuilder(
      listenable: GtMedia.instance,
      builder: (context, _) {
        final b = GtMedia.instance.bytesOf(photo);
        if (b == null) {
          GtMedia.instance.load(photo);
          return empty();
        }
        return ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: Image.memory(b, width: size, height: size, fit: BoxFit.cover, gaplessPlayback: true,
              errorBuilder: (_, _, _) => empty()),
        );
      },
    );
  }
}

String equipmentSubtitle(Aparelho a) {
  final parts = <String>[
    if (a.grupo != null) muscleLabel(a.grupo!),
    if (a.tipo != null) kTiposAparelho[a.tipo] ?? a.tipo!,
    if (a.exercicios.isNotEmpty) '${a.exercicios.length} exercício${a.exercicios.length == 1 ? '' : 's'}',
    if (!a.disponivel) 'indisponível',
    if (a.arquivado) 'arquivado',
  ];
  return parts.join(' · ');
}

// ---------------------------------------------------------------------------------------
// lista
// ---------------------------------------------------------------------------------------

class EquipmentListScreen extends StatefulWidget {
  const EquipmentListScreen({super.key});

  @override
  State<EquipmentListScreen> createState() => _EquipmentListScreenState();
}

class _EquipmentListScreenState extends State<EquipmentListScreen> {
  final _q = TextEditingController();
  bool _archived = false;

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _new() async {
    final id = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const EquipmentEditScreen()));
    if (id != null && mounted) openEquipment(context, id);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Aparelhos')),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('gt-equip-new'),
        onPressed: _new,
        icon: const Icon(Icons.add),
        label: const Text('Novo aparelho'),
      ),
      body: ListenableBuilder(
        listenable: fit,
        builder: (context, _) {
          final q = _q.text.trim().toLowerCase();
          final all = fit.equipmentList.where((a) => _archived || !a.arquivado).where((a) {
            if (q.isEmpty) return true;
            return [a.nome, a.apelido, a.fabricante ?? '', a.modelo ?? '', for (final e in a.exercicios) exerciseLabel(e)]
                .any((s) => s.toLowerCase().contains(q));
          }).toList()
            ..sort((a, b) => a.nome.toLowerCase().compareTo(b.nome.toLowerCase()));
          final archivedCount = fit.equipmentList.where((a) => a.arquivado).length;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
            children: [
              TextField(
                controller: _q,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Buscar aparelho ou exercício'),
              ),
              if (archivedCount > 0)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _archived,
                  onChanged: (v) => setState(() => _archived = v),
                  title: Text('Mostrar arquivados ($archivedCount)'),
                ),
              const SizedBox(height: 8),
              if (all.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 32),
                  child: Text(
                    fit.equipmentList.isEmpty
                        ? 'Nenhum aparelho cadastrado.\nCadastre os aparelhos que você usa na academia para '
                            'guardar cargas, regulagens e foto de cada um.'
                        : 'Nenhum aparelho encontrado.',
                    textAlign: TextAlign.center,
                  ),
                ),
              for (final a in all)
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    key: ValueKey('gt-equip-${a.id}'),
                    minTileHeight: 64,
                    leading: EquipmentThumb(photo: a.foto),
                    title: Text(a.rotulo, maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: Text(equipmentSubtitle(a)),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => openEquipment(context, a.id),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

void openEquipmentList(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const EquipmentListScreen()));

void openEquipment(BuildContext context, String id) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => EquipmentDetailScreen(id: id)));

// ---------------------------------------------------------------------------------------
// detalhe
// ---------------------------------------------------------------------------------------

class EquipmentDetailScreen extends StatelessWidget {
  const EquipmentDetailScreen({super.key, required this.id});
  final String id;

  Future<void> _delete(BuildContext context, Aparelho a) async {
    final uses = fit.equipmentUses(a.id);
    final ok = await askConfirm(
      context,
      title: 'Excluir "${a.nome}"?',
      body: uses == 0
          ? 'O aparelho será removido. Ele não aparece em nenhum treino ou ficha.'
          : 'O aparelho sai das listas e das fichas futuras. Os $uses registros que o citam '
              '(treinos, revisões de ficha, substituições) continuam intactos e mostrando o nome. '
              'Para só escondê-lo, use "Arquivar".',
      confirmLabel: 'Excluir',
      cancelLabel: 'Cancelar',
      danger: true,
    );
    if (!ok || !context.mounted) return;
    fit.deleteEquipment(a.id);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: fit,
      builder: (context, _) {
        final a = fit.equipmentById(id);
        if (a == null || a.excluido) {
          return Scaffold(appBar: AppBar(), body: const Center(child: Text('Aparelho não encontrado.')));
        }
        final hist = fit.equipmentHistory(a.id);
        Widget row(String k, String? v) => v == null || v.isEmpty
            ? const SizedBox.shrink()
            : Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 130, child: Text(k, style: const TextStyle(fontWeight: FontWeight.w600))),
                  Expanded(child: Text(v)),
                ]),
              );
        final cargas = [
          if (a.cargaMin != null) 'mín. ${fmtKg(a.cargaMin!)} kg',
          if (a.cargaMax != null) 'máx. ${fmtKg(a.cargaMax!)} kg',
        ].join(' · ');
        return Scaffold(
          appBar: AppBar(
            title: Text(a.nome, maxLines: 1, overflow: TextOverflow.ellipsis),
            actions: [
              IconButton(
                key: const Key('gt-equip-edit'),
                tooltip: 'Editar',
                icon: const Icon(Icons.edit_outlined),
                onPressed: () => Navigator.of(context)
                    .push(MaterialPageRoute<String>(builder: (_) => EquipmentEditScreen(initial: a))),
              ),
              PopupMenuButton<String>(
                key: const Key('gt-equip-menu'),
                onSelected: (v) async {
                  switch (v) {
                    case 'dup':
                      final c = fit.duplicateEquipment(a.id);
                      if (c.isNotEmpty) openEquipment(context, c);
                    case 'arq':
                      fit.archiveEquipment(a.id, !a.arquivado);
                    case 'del':
                      await _delete(context, a);
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'dup', child: Text('Duplicar')),
                  PopupMenuItem(value: 'arq', child: Text(a.arquivado ? 'Desarquivar' : 'Arquivar')),
                  const PopupMenuItem(value: 'del', child: Text('Excluir')),
                ],
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 48),
            children: [
              if (a.foto.isNotEmpty)
                Center(child: EquipmentThumb(photo: a.foto, size: 220, radius: 20)),
              const SizedBox(height: 12),
              Text(a.rotulo, style: Theme.of(context).textTheme.titleLarge),
              if (a.arquivado) const Text('Arquivado — não aparece nas escolhas do treino.'),
              if (!a.disponivel) const Text('Marcado como indisponível.'),
              const SizedBox(height: 8),
              row('Grupo muscular', a.grupo == null ? null : muscleLabel(a.grupo!)),
              row('Tipo', a.tipo == null ? null : kTiposAparelho[a.tipo] ?? a.tipo),
              row('Fabricante', a.fabricante),
              row('Modelo', a.modelo),
              row('Tipo de carga', a.tipoCarga == null ? null : kTiposCarga[a.tipoCarga] ?? a.tipoCarga),
              row('Cargas', cargas),
              row('Incrementos', a.incrementos.isEmpty ? null : '${a.incrementos.map(fmtKg).join(' · ')} kg'),
              row('Registro da carga', a.modoCarga == null ? 'não informado' : kModoCarga[a.modoCarga]),
              row('Banco', a.regBanco),
              row('Encosto', a.regEncosto),
              row('Altura', a.regAltura),
              for (final r in a.regOutras) row(r.nome, r.valor),
              row('Observações', a.obs),
              const SizedBox(height: 12),
              Text('Exercícios', style: Theme.of(context).textTheme.titleMedium),
              if (a.exercicios.isEmpty) const Text('Nenhum exercício associado.'),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final e in a.exercicios) Chip(label: Text(exerciseLabel(e))),
              ]),
              const SizedBox(height: 16),
              Text('Histórico neste aparelho', style: Theme.of(context).textTheme.titleMedium),
              const Text('Somente treinos feitos neste aparelho. Cargas de outros aparelhos não entram aqui.',
                  style: TextStyle(fontSize: 12)),
              if (hist.isEmpty) const Padding(padding: EdgeInsets.only(top: 6), child: Text('Ainda sem treinos registrados.')),
              for (final h in hist.take(60))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text('${fmtDateTime(h.date).substring(0, 10)} · ${exerciseLabel(h.ex.id)}'),
                  subtitle: Text(fit.setsSummary(h.ex.sets)),
                ),
              const SizedBox(height: 16),
              Text('Cadastrado em ${fmtDateTime(a.criadoEm)} · alterado em ${fmtDateTime(a.atualizadoEm)}',
                  style: const TextStyle(fontSize: 12)),
            ],
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------------------
// edição
// ---------------------------------------------------------------------------------------

class EquipmentEditScreen extends StatefulWidget {
  const EquipmentEditScreen({super.key, this.initial, this.forExercise});
  final Aparelho? initial;

  /// Ao cadastrar a partir de um exercício (treino/biblioteca), já vem associado.
  final String? forExercise;

  @override
  State<EquipmentEditScreen> createState() => _EquipmentEditScreenState();
}

class _EquipmentEditScreenState extends State<EquipmentEditScreen> {
  late final Aparelho _a = widget.initial == null
      ? Aparelho(id: gtNewId('apa'), nome: '', exercicios: [?widget.forExercise])
      : Aparelho.fromJson(widget.initial!.toJson())!;
  late final _nome = TextEditingController(text: _a.nome);
  late final _apelido = TextEditingController(text: _a.apelido);
  late final _fab = TextEditingController(text: _a.fabricante ?? '');
  late final _modelo = TextEditingController(text: _a.modelo ?? '');
  late final _min = TextEditingController(text: _a.cargaMin == null ? '' : fmtKg(_a.cargaMin!));
  late final _max = TextEditingController(text: _a.cargaMax == null ? '' : fmtKg(_a.cargaMax!));
  late final _inc = TextEditingController(text: _a.incrementos.map(fmtKg).join('; '));
  late final _banco = TextEditingController(text: _a.regBanco ?? '');
  late final _encosto = TextEditingController(text: _a.regEncosto ?? '');
  late final _altura = TextEditingController(text: _a.regAltura ?? '');
  late final _obs = TextEditingController(text: _a.obs);
  late final List<(TextEditingController, TextEditingController)> _outras = [
    for (final r in _a.regOutras) (TextEditingController(text: r.nome), TextEditingController(text: r.valor)),
  ];
  String? _error;
  bool _saving = false;
  dynamic _newPhoto; // Uint8List? (null = sem mudança)
  bool _removePhoto = false;

  @override
  void dispose() {
    for (final c in [_nome, _apelido, _fab, _modelo, _min, _max, _inc, _banco, _encosto, _altura, _obs]) {
      c.dispose();
    }
    for (final (a, b) in _outras) {
      a.dispose();
      b.dispose();
    }
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    final source = await pickPhotoSource(context);
    if (source == null) return;
    final shot = await ImagePicker().pickImage(source: source, maxWidth: 1280, maxHeight: 1280, imageQuality: 82);
    if (shot == null) return;
    final bytes = await shot.readAsBytes();
    if (!mounted) return;
    setState(() {
      _newPhoto = bytes;
      _removePhoto = false;
    });
  }

  String? _opt(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();

  Future<void> _save() async {
    final nome = _nome.text.trim();
    final min = parseDecimal(_min.text);
    final max = parseDecimal(_max.text);
    String? err;
    if (nome.isEmpty) err = 'Informe o nome do aparelho.';
    if (_min.text.trim().isNotEmpty && min == null) err = 'Carga mínima inválida.';
    if (_max.text.trim().isNotEmpty && max == null) err = 'Carga máxima inválida.';
    if (min != null && max != null && min > max) err = 'A carga mínima é maior que a máxima.';
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    setState(() => _saving = true);
    _a
      ..nome = nome
      ..apelido = _apelido.text.trim()
      ..fabricante = _opt(_fab)
      ..modelo = _opt(_modelo)
      ..cargaMin = min
      ..cargaMax = max
      ..regBanco = _opt(_banco)
      ..regEncosto = _opt(_encosto)
      ..regAltura = _opt(_altura)
      ..obs = _obs.text.trim();
    _a.incrementos
      ..clear()
      ..addAll(parseIncrements(_inc.text));
    _a.regOutras
      ..clear()
      ..addAll([
        for (final (n, v) in _outras)
          if (n.text.trim().isNotEmpty) Regulagem(n.text.trim(), v.text.trim()),
      ]);
    final isNew = fit.equipmentById(_a.id) == null;
    if (isNew) {
      fit.addEquipment(_a);
    } else {
      fit.updateEquipment(_a);
    }
    if (_removePhoto) await fit.setEquipmentPhoto(_a.id, null);
    if (_newPhoto != null) await fit.setEquipmentPhoto(_a.id, _newPhoto);
    if (!mounted) return;
    Navigator.of(context).pop(_a.id);
  }

  Widget _field(TextEditingController c, String label,
          {String? hint, bool number = false, int lines = 1, Key? key, String? suffix}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(
          key: key,
          controller: c,
          maxLines: lines,
          keyboardType: number ? const TextInputType.numberWithOptions(decimal: true) : null,
          inputFormatters: number ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))] : null,
          decoration: InputDecoration(labelText: label, hintText: hint, suffixText: suffix),
        ),
      );

  Widget _drop(String label, String? value, Map<String, String> options, ValueChanged<String?> onChanged, {Key? key}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: DropdownButtonFormField<String?>(
          key: key,
          initialValue: value,
          isExpanded: true,
          decoration: InputDecoration(labelText: label),
          items: [
            const DropdownMenuItem<String?>(value: null, child: Text('Não informado')),
            for (final e in options.entries) DropdownMenuItem<String?>(value: e.key, child: Text(e.value)),
          ],
          onChanged: onChanged,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final photo = _removePhoto ? '' : _a.foto;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.initial == null ? 'Novo aparelho' : 'Editar aparelho'),
        actions: [
          TextButton(key: const Key('gt-equip-save'), onPressed: _saving ? null : _save, child: const Text('Salvar')),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 160),
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          Row(children: [
            if (_newPhoto != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.memory(_newPhoto, width: 72, height: 72, fit: BoxFit.cover),
              )
            else
              EquipmentThumb(photo: photo, size: 72),
            const SizedBox(width: 12),
            Expanded(
              child: Wrap(spacing: 8, children: [
                OutlinedButton.icon(
                  key: const Key('gt-equip-photo'),
                  onPressed: _pickPhoto,
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: Text(photo.isEmpty && _newPhoto == null ? 'Adicionar foto' : 'Trocar foto'),
                ),
                if (photo.isNotEmpty || _newPhoto != null)
                  TextButton(
                    onPressed: () => setState(() {
                      _newPhoto = null;
                      _removePhoto = true;
                    }),
                    child: const Text('Remover foto'),
                  ),
              ]),
            ),
          ]),
          const SizedBox(height: 12),
          _field(_nome, 'Nome do aparelho *', hint: 'Ex.: Supino máquina articulada', key: const Key('gt-equip-name')),
          _field(_apelido, 'Identificação personalizada', hint: 'Ex.: nº 12, a do canto', key: const Key('gt-equip-tag')),
          _drop('Grupo muscular', _a.grupo, {for (final m in kFilterMuscles) m: muscleLabel(m)},
              (v) => setState(() => _a.grupo = v), key: const Key('gt-equip-group')),
          _drop('Tipo de equipamento', _a.tipo, kTiposAparelho, (v) => setState(() => _a.tipo = v)),
          Text('Exercícios associados', style: Theme.of(context).textTheme.titleSmall),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final e in _a.exercicios)
              InputChip(label: Text(exerciseLabel(e)), onDeleted: () => setState(() => _a.exercicios.remove(e))),
            ActionChip(
              key: const Key('gt-equip-add-ex'),
              avatar: const Icon(Icons.add, size: 18),
              label: const Text('Associar exercício'),
              onPressed: () async {
                final picked = await pickExercises(context, initial: _a.exercicios);
                if (picked != null) {
                  setState(() => _a.exercicios
                    ..clear()
                    ..addAll(picked));
                }
              },
            ),
          ]),
          const SizedBox(height: 14),
          _field(_fab, 'Fabricante (opcional)'),
          _field(_modelo, 'Modelo (opcional)'),
          _drop('Tipo de carga', _a.tipoCarga, kTiposCarga, (v) => setState(() => _a.tipoCarga = v)),
          Row(children: [
            Expanded(child: _field(_min, 'Carga mínima', number: true, suffix: 'kg', key: const Key('gt-equip-min'))),
            const SizedBox(width: 10),
            Expanded(child: _field(_max, 'Carga máxima', number: true, suffix: 'kg', key: const Key('gt-equip-max'))),
          ]),
          _field(_inc, 'Incrementos disponíveis', hint: 'Ex.: 2,5; 5', suffix: 'kg', key: const Key('gt-equip-inc')),
          const Text('Como a carga é registrada'),
          const SizedBox(height: 6),
          SegmentedButton<String?>(
            segments: const [
              ButtonSegment(value: 'total', label: Text('Total')),
              ButtonSegment(value: 'por_lado', label: Text('Por lado')),
              ButtonSegment(value: null, label: Text('Não sei')),
            ],
            selected: {_a.modoCarga},
            onSelectionChanged: (v) => setState(() => _a.modoCarga = v.first),
          ),
          const SizedBox(height: 14),
          Text('Regulagens', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          _field(_banco, 'Banco', hint: 'Ex.: furo 4'),
          _field(_encosto, 'Encosto', hint: 'Ex.: posição 2'),
          _field(_altura, 'Altura', hint: 'Ex.: pino 7'),
          for (final (i, (n, v)) in _outras.indexed)
            Row(children: [
              Expanded(child: _field(n, 'Regulagem')),
              const SizedBox(width: 8),
              Expanded(child: _field(v, 'Valor')),
              IconButton(
                tooltip: 'Remover regulagem',
                onPressed: () => setState(() => _outras.removeAt(i)),
                icon: const Icon(Icons.close),
              ),
            ]),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => _outras.add((TextEditingController(), TextEditingController()))),
              icon: const Icon(Icons.add),
              label: const Text('Outra regulagem'),
            ),
          ),
          _field(_obs, 'Observações', lines: 3),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _a.disponivel,
            onChanged: (v) => setState(() => _a.disponivel = v),
            title: const Text('Disponível'),
            subtitle: const Text('Desligue se o aparelho estiver quebrado ou fora da academia.'),
          ),
          const SizedBox(height: 12),
          FilledButton(onPressed: _saving ? null : _save, child: const Text('Salvar aparelho')),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------
// seletores
// ---------------------------------------------------------------------------------------

/// Escolha de exercícios da biblioteca (pesquisa em português, apelidos e aparelhos).
Future<List<String>?> pickExercises(BuildContext context, {List<String> initial = const [], bool single = false}) =>
    Navigator.of(context).push<List<String>>(
        MaterialPageRoute(builder: (_) => _ExercisePicker(initial: initial, single: single)));

class _ExercisePicker extends StatefulWidget {
  const _ExercisePicker({required this.initial, required this.single});
  final List<String> initial;
  final bool single;

  @override
  State<_ExercisePicker> createState() => _ExercisePickerState();
}

class _ExercisePickerState extends State<_ExercisePicker> {
  final _q = TextEditingController();
  late final Set<String> _sel = {...widget.initial};

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final match = exerciseSearch(_q.text);
    final list = [for (final e in fit.allExercises) if (!fit.isArchived(e.id) && match(e)) e]
      ..sort((a, b) {
        final sa = _sel.contains(a.id) ? 0 : 1, sb = _sel.contains(b.id) ? 0 : 1;
        return sa != sb ? sa - sb : exerciseName(a).compareTo(exerciseName(b));
      });
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.single ? 'Escolher exercício' : 'Exercícios (${_sel.length})'),
        actions: [
          if (!widget.single)
            TextButton(
                key: const Key('gt-pick-done'),
                onPressed: () => Navigator.of(context).pop(_sel.toList()),
                child: const Text('Concluir')),
        ],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: TextField(
            key: const Key('gt-pick-search'),
            controller: _q,
            autofocus: false,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Pesquisar (nome, apelido, aparelho)'),
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.only(bottom: 120),
            itemCount: list.length.clamp(0, 300),
            itemBuilder: (context, i) {
              final e = list[i];
              final on = _sel.contains(e.id);
              return ListTile(
                key: ValueKey('gt-pick-${e.id}'),
                minTileHeight: 56,
                title: Text(exerciseName(e)),
                subtitle: Text(muscleLabel(e.primary)),
                trailing: widget.single ? null : Icon(on ? Icons.check_circle : Icons.circle_outlined),
                onTap: () {
                  if (widget.single) {
                    Navigator.of(context).pop([e.id]);
                    return;
                  }
                  setState(() => on ? _sel.remove(e.id) : _sel.add(e.id));
                },
              );
            },
          ),
        ),
      ]),
    );
  }
}

/// Resultado do seletor de aparelho. [id] null = "sem aparelho".
class EquipmentChoice {
  const EquipmentChoice(this.id);
  final String? id;
}

/// Escolha do aparelho para um exercício. null = cancelado.
Future<EquipmentChoice?> pickEquipmentFor(BuildContext context, String exId, {String? current}) {
  return showModalBottomSheet<EquipmentChoice>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheet) {
      final mine = fit.gt3.aparelhosDe(exId);
      final others = [for (final a in fit.gt3.visiveis()) if (!a.exercicios.contains(exId)) a];
      Widget tile(Aparelho a) => ListTile(
            key: ValueKey('gt-eqpick-${a.id}'),
            minTileHeight: 60,
            leading: EquipmentThumb(photo: a.foto, size: 44),
            title: Text(a.rotulo),
            subtitle: Text([if (!a.disponivel) 'indisponível', equipmentSubtitle(a)].where((s) => s.isNotEmpty).join(' · ')),
            trailing: a.id == current ? const Icon(Icons.check) : null,
            onTap: () => Navigator.of(sheet).pop(EquipmentChoice(a.id)),
          );
      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.92,
        builder: (context, scroll) => ListView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 32),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Text('Aparelho para ${exerciseLabel(exId)}', style: Theme.of(context).textTheme.titleMedium),
            ),
            ListTile(
              key: const Key('gt-eqpick-none'),
              minTileHeight: 56,
              leading: const Icon(Icons.block),
              title: const Text('Sem aparelho definido'),
              trailing: current == null ? const Icon(Icons.check) : null,
              onTap: () => Navigator.of(sheet).pop(const EquipmentChoice(null)),
            ),
            for (final a in mine) tile(a),
            if (others.isNotEmpty) ...[
              const Padding(padding: EdgeInsets.fromLTRB(16, 12, 16, 4), child: Text('Outros aparelhos')),
              for (final a in others) tile(a),
            ],
            ListTile(
              key: const Key('gt-eqpick-new'),
              minTileHeight: 56,
              leading: const Icon(Icons.add),
              title: const Text('Cadastrar novo aparelho'),
              onTap: () async {
                final id = await Navigator.of(sheet).push<String>(
                    MaterialPageRoute(builder: (_) => EquipmentEditScreen(forExercise: exId)));
                if (id != null && sheet.mounted) Navigator.of(sheet).pop(EquipmentChoice(id));
              },
            ),
          ],
        ),
      );
    },
  );
}
