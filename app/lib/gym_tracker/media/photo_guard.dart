// GYM TRACKER V1 — proteção e recuperação da foto de perfil (R003).
//
// * Na abertura: a foto do estado ganha uma cópia verificada no armazenamento de imagens
//   (migração das fotos gravadas até a R002-P02) e, se o estado perdeu a foto mas a cópia
//   existe, a foto volta para o estado.
// * Recuperação: procura fotos de perfil já gravadas neste aparelho (armazenamento de imagens,
//   cópias internas automáticas e cópia do armazenamento antigo) SEM alterar nada. Só a
//   escolha explícita do usuário aplica uma delas.
// * Histórico do aparelho: revisões vistas nas cópias internas, para diagnosticar perdas.

import 'dart:convert';
import 'dart:typed_data';

import '../../services/local_store.dart';
import '../../state/fit_state.dart';
import '../persistence/backend.dart';
import '../persistence/gt_persistence.dart';
import 'gt_media.dart';

/// Ids de imagem referenciados pelo estado (perfil, aparelhos…), para pré-carregar.
typedef MediaRefs = Iterable<String> Function(FitState f);
final List<MediaRefs> mediaRefSources = [
  (f) => [if (f.profile.photoRef.isNotEmpty) f.profile.photoRef],
  (f) => [for (final a in f.gt3.aparelhos) if (a.foto.isNotEmpty) a.foto],
];

Future<void> gtMediaBoot(FitState f) async {
  GtMedia.instance.attach(Store.instance.gt?.backend);
  await ensureProfilePhoto(f);
  await GtMedia.instance.preload([for (final s in mediaRefSources) ...s(f)]);
}

/// Garante as duas cópias da foto de perfil. Retorna o que foi feito (para testes e relatório).
Future<String> ensureProfilePhoto(FitState f) async {
  final p = f.profile;
  if (p.photo.isNotEmpty) {
    Uint8List bytes;
    try {
      bytes = base64Decode(p.photo);
    } catch (_) {
      return 'foto-ilegivel';
    }
    final r = await GtMedia.instance.put(bytes, kind: 'perfil');
    if (p.photoRef != r.id) {
      p.photoRef = r.id;
      f.gtPersist();
    }
    return r.stored ? 'copia-verificada' : 'sem-copia (${r.error})';
  }
  if (p.photoRef.isNotEmpty) {
    final bytes = await GtMedia.instance.load(p.photoRef);
    if (bytes == null) return 'referencia-sem-imagem';
    p.photo = base64Encode(bytes);
    f.persistNow();
    f.notifyListeners();
    saveStatus.notices.add('A foto do perfil foi recuperada da cópia guardada no armazenamento de imagens.');
    return 'restaurada-da-copia';
  }
  return 'sem-foto';
}

class PhotoCandidate {
  PhotoCandidate({required this.id, required this.bytes, required this.at, required this.sources});
  final String id;
  final Uint8List bytes;

  /// Data mais antiga em que a foto foi encontrada.
  DateTime at;
  final List<String> sources;
}

/// Procura fotos de perfil guardadas neste aparelho. Somente leitura.
Future<List<PhotoCandidate>> findStoredProfilePhotos(FitState f) async {
  final found = <String, PhotoCandidate>{};
  void add(Uint8List bytes, DateTime at, String source) {
    if (bytes.isEmpty) return;
    final id = mediaIdFor(bytes);
    final c = found[id];
    if (c == null) {
      found[id] = PhotoCandidate(id: id, bytes: bytes, at: at, sources: [source]);
    } else {
      if (at.isBefore(c.at)) c.at = at;
      if (!c.sources.contains(source)) c.sources.add(source);
    }
  }

  for (final m in await GtMedia.instance.list(kind: 'perfil')) {
    add(m.bytes, m.createdAt, 'armazenamento de imagens');
  }
  final gt = Store.instance.gt;
  if (gt != null) {
    List<SnapshotRecord> snaps = const [];
    try {
      snaps = await gt.snapshots();
    } catch (_) {}
    for (final s in snaps) {
      final b = _photoIn(s.state.text);
      if (b != null) add(b, s.at, 'cópia interna ${s.state.appRevision} (${s.reason})');
    }
    try {
      final legacy = await gt.backend.readLegacyBackup(GtPersistence.legacyKey);
      final b = legacy == null ? null : _photoIn(legacy);
      if (b != null) add(b, DateTime.fromMillisecondsSinceEpoch(0), 'cópia do armazenamento antigo');
    } catch (_) {}
  }
  final out = found.values.toList()..sort((a, b) => b.at.compareTo(a.at));
  return out;
}

Uint8List? _photoIn(String stateText) {
  try {
    final d = jsonDecode(stateText);
    final prof = d is Map ? d['profile'] : null;
    final ph = prof is Map ? prof['photo'] : null;
    if (ph is! String || ph.isEmpty) return null;
    return base64Decode(ph);
  } catch (_) {
    return null;
  }
}

/// Histórico deste aparelho a partir das cópias internas (sem conteúdo pessoal).
class DeviceHistory {
  DeviceHistory({
    required this.snapshots,
    required this.oldest,
    required this.oldestRevision,
    required this.revisions,
    required this.snapshotsWithPhoto,
    required this.mediaCount,
    required this.backend,
  });
  final int snapshots;
  final DateTime? oldest;
  final String? oldestRevision;
  final List<String> revisions;
  final int snapshotsWithPhoto;
  final int mediaCount;
  final String backend;
}

Future<DeviceHistory> deviceHistory() async {
  final gt = Store.instance.gt;
  var snaps = <SnapshotRecord>[];
  if (gt != null) {
    try {
      snaps = await gt.snapshots();
    } catch (_) {}
  }
  snaps.sort((a, b) => a.at.compareTo(b.at));
  final revs = <String>[];
  var withPhoto = 0;
  for (final s in snaps) {
    final r = s.state.appRevision;
    if (r.isNotEmpty && !revs.contains(r)) revs.add(r);
    if (_photoIn(s.state.text) != null) withPhoto++;
  }
  final media = await GtMedia.instance.list();
  return DeviceHistory(
    snapshots: snaps.length,
    oldest: snaps.isEmpty ? null : snaps.first.at,
    oldestRevision: snaps.isEmpty ? null : snaps.first.state.appRevision,
    revisions: revs,
    snapshotsWithPhoto: withPhoto,
    mediaCount: media.length,
    backend: saveStatus.backendName,
  );
}
