// GYM TRACKER V1 — backup externo exportável e restauração segura (R001).
//
// Backup externo (arquivo) ≠ cópia interna de recuperação (snapshot no navegador).
// Só o backup externo protege contra a limpeza completa dos dados do navegador.

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

import '../../models/exercise.dart';
import '../../models/workout.dart';
import '../../services/local_store.dart';
import '../../state/fit_state.dart';
import '../media/gt_media.dart';
import '../media/photo_guard.dart';
import '../persistence/backend.dart';
import '../persistence/gt_persistence.dart';
import '../revision.dart';
import '../workout_guard.dart';

const kBackupFormat = 'gym-tracker-backup';
const kBackupFormatVersion = 1;

String _two(int n) => n.toString().padLeft(2, '0');

/// DD/MM/AAAA HH:mm:ss (independente da localidade carregada).
String fmtBr(DateTime d) =>
    '${_two(d.day)}/${_two(d.month)}/${d.year} ${_two(d.hour)}:${_two(d.minute)}:${_two(d.second)}';

String deviceIdOf(FitState f) {
  final existing = f.gtMeta['deviceId'];
  if (existing is String && existing.isNotEmpty) return existing;
  final r = Random.secure();
  final id = 'dev-${List.generate(12, (_) => r.nextInt(16).toRadixString(16)).join()}';
  f.gtMeta['deviceId'] = id;
  f.gtPersist();
  return id;
}

/// Monta o arquivo de backup a partir do estado atual.
String buildBackup(Map<String, dynamic> state,
    {required String deviceId, DateTime? now, List<MediaRecord> midia = const []}) {
  final at = now ?? DateTime.now();
  final dadosText = jsonEncode(Store.finite(state));
  final dados = jsonDecode(dadosText) as Map<String, dynamic>;
  final out = <String, dynamic>{
    'formato': kBackupFormat,
    'versao_formato': kBackupFormatVersion,
    'projeto': kGtProject,
    'revisao_app': kGtRevision,
    'build': kGtBuildId,
    'base': '$kGtBaseName $kGtBaseVersion ($kGtBaseCommit)',
    'criado_em': at.toUtc().toIso8601String(),
    'criado_em_local': fmtBr(at),
    'dispositivo': deviceId,
    'contagens': countRecords(dados),
    'sha256': sha256Of(dadosText),
    // R003: imagens referenciadas (aparelhos, cópia da foto do perfil), em base64, cada uma
    // com o seu SHA-256. A foto do perfil também está dentro de "dados".
    'midia': {
      'incluida': midia.isNotEmpty,
      'itens': [
        for (final m in midia)
          {
            'id': m.id,
            'tipo': m.kind,
            'mime': m.mime,
            'sha256': m.sha256,
            'bytes': m.size,
            'base64': base64Encode(m.bytes),
          }
      ],
    },
    // Preparação para mesclagem PC ↔ iPhone (packages/sync).
    'mesclagem': {'suportada': false, 'id_dispositivo': deviceId},
    'dados': dados,
  };
  return const JsonEncoder.withIndent(' ').convert(out);
}

String backupFileName(DateTime at) =>
    'gym-tracker-backup-${at.year}-${_two(at.month)}-${_two(at.day)}_${_two(at.hour)}${_two(at.minute)}.json';

class BackupCheck {
  BackupCheck({
    required this.ok,
    required this.kind,
    this.errors = const [],
    this.warnings = const [],
    this.data,
    this.counts = const {},
    this.createdAt,
    this.revision,
  });

  final bool ok;

  /// gym-tracker · gymmane (JSON bruto do app original) · invalido
  final String kind;
  final List<String> errors;
  final List<String> warnings;
  final Map<String, dynamic>? data;
  final Map<String, int> counts;
  final DateTime? createdAt;
  final String? revision;

  /// Imagens do backup já conferidas (R003).
  List<({String id, String kind, String mime, Uint8List bytes})> media = const [];
}

BackupCheck _bad(String why) => BackupCheck(ok: false, kind: 'invalido', errors: [why]);

/// Valida completamente um backup ANTES de qualquer alteração na base atual.
BackupCheck validateBackup(String raw) {
  var text = raw.trim();
  if (text.startsWith('﻿')) text = text.substring(1);
  if (text.isEmpty) return _bad('Arquivo vazio.');
  Object? decoded;
  try {
    decoded = jsonDecode(text);
  } catch (_) {
    return _bad('O arquivo não é um JSON válido.');
  }
  if (decoded is! Map<String, dynamic>) return _bad('O conteúdo não é um objeto JSON.');

  final warnings = <String>[];
  Map<String, dynamic> data;
  String kind;
  DateTime? createdAt;
  String? revision;

  if (decoded['formato'] == kBackupFormat) {
    kind = 'gym-tracker';
    final v = decoded['versao_formato'];
    if (v is! num) return _bad('Versão do formato ausente.');
    if (v > kBackupFormatVersion) {
      return _bad('Backup criado por uma versão mais nova (formato $v). Atualize o aplicativo.');
    }
    final d = decoded['dados'];
    if (d is! Map<String, dynamic>) return _bad('Seção "dados" ausente ou inválida.');
    final sha = decoded['sha256'];
    if (sha is! String || sha != sha256Of(jsonEncode(d))) {
      return _bad('Soma de verificação (SHA-256) não confere: arquivo alterado ou corrompido.');
    }
    final declared = (decoded['contagens'] as Map?)?.cast<String, dynamic>();
    final actual = countRecords(d);
    if (declared != null) {
      for (final e in actual.entries) {
        final dv = (declared[e.key] as num?)?.toInt();
        if (dv != null && dv != e.value) {
          return _bad('Contagem divergente em "${e.key}": declarado $dv, encontrado ${e.value}.');
        }
      }
    }
    data = d;
    createdAt = DateTime.tryParse((decoded['criado_em'] as String?) ?? '')?.toLocal();
    revision = decoded['revisao_app'] as String?;
  } else if (decoded.containsKey('sessions') || decoded.containsKey('routines') || decoded.containsKey('profile')) {
    kind = 'gymmane';
    data = decoded;
    warnings.add('Backup no formato original do GymMane: sem soma de verificação.');
  } else {
    return _bad('Formato não reconhecido (não é um backup do GYM TRACKER nem do GymMane).');
  }

  // Leitura de prova: todos os registros principais precisam ser interpretáveis.
  final errors = <String>[];
  void probe(String key, void Function(Map<String, dynamic>) parse) {
    final list = data[key];
    if (list == null) return;
    if (list is! List) {
      errors.add('"$key" não é uma lista.');
      return;
    }
    for (var i = 0; i < list.length; i++) {
      try {
        parse((list[i] as Map).cast<String, dynamic>());
      } catch (e) {
        errors.add('"$key"[$i] inválido: $e');
        if (errors.length > 5) return;
      }
    }
  }

  probe('sessions', LoggedSession.fromJson);
  probe('routines', Routine.fromJson);
  probe('bodyweight', BodyweightEntry.fromJson);
  probe('custom', Exercise.fromJson);
  if (data['live'] != null && data['live'] is! Map) errors.add('"live" inválido.');

  final media = <({String id, String kind, String mime, Uint8List bytes})>[];
  final midia = decoded['midia'];
  if (midia is Map && midia['itens'] is List) {
    for (final it in midia['itens'] as List) {
      if (it is! Map) continue;
      try {
        final bytes = base64Decode(it['base64'] as String);
        if (sha256Of64(bytes) != it['sha256']) {
          errors.add('Imagem ${it['id']} do backup não confere (SHA-256).');
          continue;
        }
        media.add((id: '${it['id']}', kind: '${it['tipo'] ?? 'outro'}', mime: '${it['mime'] ?? ''}', bytes: bytes));
      } catch (_) {
        errors.add('Imagem do backup ilegível.');
      }
    }
  }

  return BackupCheck(
    ok: errors.isEmpty,
    kind: kind,
    errors: errors,
    warnings: warnings,
    data: errors.isEmpty ? data : null,
    counts: countRecords(data),
    createdAt: createdAt,
    revision: revision,
  )..media = media;
}

String sha256Of64(List<int> bytes) => crypto.sha256.convert(bytes).toString();

/// Imagens referenciadas pelo estado (para o backup).
Future<List<MediaRecord>> referencedMedia(FitState f) async {
  final ids = <String>{
    if (f.profile.photoRef.isNotEmpty) f.profile.photoRef,
    for (final a in f.gt3.aparelhos) if (a.foto.isNotEmpty) a.foto,
  };
  final out = <MediaRecord>[];
  for (final id in ids) {
    final r = await GtMedia.instance.record(id);
    if (r != null) {
      out.add(r);
    } else {
      final b = GtMedia.instance.bytesOf(id);
      if (b != null) {
        out.add(MediaRecord(
            id: id, kind: 'outro', mime: sniffMime(b), bytes: b, sha256: sha256Of64(b), createdAt: DateTime.now()));
      }
    }
  }
  return out;
}

class RestoreResult {
  RestoreResult(this.ok, this.message);
  final bool ok;
  final String message;
}

/// Restaura com segurança:
/// 1. só aceita backup já validado; 2. recusa com treino em andamento;
/// 3. confirma as gravações pendentes; 4. cria cópia interna "pre-restauracao";
/// 5. aplica (com reversão automática em erro); 6. aguarda a confirmação da gravação.
Future<RestoreResult> restoreBackup(FitState f, BackupCheck check) async {
  if (!check.ok || check.data == null) return RestoreResult(false, 'Backup inválido: nada foi alterado.');
  if (workoutInProgress(f)) {
    return RestoreResult(false, 'Finalize ou descarte o treino em andamento antes de restaurar.');
  }
  f.persistNow();
  await Store.instance.flush();
  // R003: imagens primeiro (verificadas). Nunca sobrescrevem: o id é o próprio conteúdo.
  for (final m in check.media) {
    final r = await GtMedia.instance.put(m.bytes, kind: m.kind, mime: m.mime.isEmpty ? null : m.mime);
    if (r.id != m.id) return RestoreResult(false, 'Imagem do backup com identificação divergente. Nada foi alterado.');
  }
  final gt = Store.instance.gt;
  if (gt != null) {
    final snap = await gt.snapshot('pre-restauracao');
    if (snap == null) {
      return RestoreResult(false, 'Não foi possível criar a cópia de segurança prévia. Nada foi alterado.');
    }
  }
  final applied = f.tryApplyBackup(check.data!);
  if (!applied) return RestoreResult(false, 'Falha ao aplicar o backup; os dados anteriores foram mantidos.');
  await ensureProfilePhoto(f);
  f.persistNow();
  await Store.instance.flush();
  if (saveStatus.state == SaveState.error) {
    return RestoreResult(false, 'Backup aplicado, mas a gravação falhou: ${saveStatus.message}');
  }
  return RestoreResult(true, 'Backup restaurado e gravação confirmada.');
}
