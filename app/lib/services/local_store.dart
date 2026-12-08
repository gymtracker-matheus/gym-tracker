import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../gym_tracker/persistence/backend.dart';
import '../gym_tracker/persistence/gt_persistence.dart';
import '../gym_tracker/persistence/idb_backend_stub.dart'
    if (dart.library.js_interop) '../gym_tracker/persistence/idb_backend_web.dart' as idb;
import '../gym_tracker/persistence/legacy_prefs_stub.dart'
    if (dart.library.js_interop) '../gym_tracker/persistence/legacy_prefs_web.dart' as legacy;
import '../models/workout.dart';
import 'server/server_link.dart';

class Store {
  Store._();
  static final Store instance = Store._();

  static const _key = 'gymmane_v1';
  SharedPreferences? _prefs;

  Future<void> init() async {
    final person = ServerLink.person;
    if (_prefs == null && person != null) SharedPreferences.setPrefix('flutter.$person.');
    if (_prefs == null) {
      try {
        _prefs = await SharedPreferences.getInstance();
      } catch (e) {
        // GYM TRACKER R002: um valor que não é JSON no localStorage impedia o app de abrir.
        // Os valores ilegíveis vão para a quarentena (copiados e conferidos antes de sair da
        // chave original) e o usuário é avisado. Nada é apagado sem cópia.
        if (!kIsWeb) rethrow;
        // Versões do plugin que não abrem com valor ilegível: copia e só então retira.
        quarantined = legacy.quarantineUndecodablePrefs(DateTime.now(), removeOriginal: true);
        for (final q in quarantined) {
          saveStatus.notices.add('Valor ilegível no armazenamento antigo ("${q.key}") foi guardado em '
              'quarentena ("${q.quarantineKey}") para o app conseguir abrir. Nada foi apagado sem cópia.');
        }
        _prefs = await SharedPreferences.getInstance();
      }
      // O plugin atual ignora em silêncio valores ilegíveis: copia-os (uma vez) e avisa.
      // O original não é alterado.
      if (kIsWeb && quarantined.isEmpty) {
        quarantined = legacy.quarantineUndecodablePrefs(DateTime.now());
        for (final q in quarantined.where((q) => q.fresh)) {
          saveStatus.notices.add('Valor ilegível no armazenamento antigo ("${q.key}") não pôde ser lido. '
              'Uma cópia foi guardada ("${q.quarantineKey}") e o original não foi apagado.');
        }
      }
    }
    // GYM TRACKER R001: o servidor original do GymMane não é usado (nem sondado).
    // GYM TRACKER R001: na web sem o servidor original, o estado vive no IndexedDB.
    if (kIsWeb && !ServerLink.instance.available && gt == null) {
      final backend = idb.createPlatformBackend();
      if (backend != null) await useBackend(backend);
    }
  }

  /// Valores do localStorage colocados em quarentena nesta abertura (R002).
  List<legacy.QuarantinedPref> quarantined = const [];

  /// Lê uma string do armazenamento antigo sem deixar um valor em formato inesperado
  /// derrubar o app (R002). Um objeto/lista JSON gravado sem a codificação esperada pelo
  /// shared_preferences é recuperado como texto JSON.
  String? _safeString(String key) {
    final prefs = _prefs;
    if (prefs == null) return null;
    try {
      return prefs.getString(key);
    } catch (_) {
      final Object? v = prefs.get(key);
      if (v is Map || v is List) {
        saveStatus.notices.add('Dados antigos ("$key") estavam gravados em formato inesperado e foram recuperados.');
        return jsonEncode(v);
      }
      if (v == null) return null;
      saveStatus.notices.add('Valor antigo ("$key") em formato inesperado foi lido como texto.');
      return v.toString();
    }
  }

  /// Persistência GYM TRACKER (IndexedDB). Nula = caminho original do GymMane.
  GtPersistence? gt;
  LoadResult? lastLoad;
  String? _gtText;

  /// Liga um backend de persistência (IndexedDB na web; memória nos testes).
  /// Em caso de falha, o caminho original (localStorage) continua ativo e os dados
  /// antigos permanecem intactos.
  Future<void> useBackend(PersistenceBackend backend) async {
    final p = GtPersistence(backend);
    try {
      final r = await p.open(legacyText: _safeString(_key));
      // Cópia dos valores em quarentena também no IndexedDB (R002).
      for (final q in quarantined) {
        try {
          await backend.writeLegacyBackup('quarentena:${q.key}', q.value);
        } catch (_) {/* a cópia no localStorage continua existindo */}
      }
      lastLoad = r;
      if (r.source == 'legacy-fallback') {
        gt = null;
        return;
      }
      gt = p;
      _gtText = r.text;
    } on PersistenceError catch (e) {
      gt = null;
      saveStatus.backendName = 'localStorage (contingência)';
      saveStatus.notices.add('IndexedDB indisponível (${e.message}). Usando o armazenamento antigo, limitado.');
    }
  }

  /// Testes (R002): esquece a instância do SharedPreferences para reler valores simulados.
  @visibleForTesting
  void debugForgetPrefs() => _prefs = null;

  /// Desliga o backend (usado pelos testes).
  void detachBackend() {
    gt = null;
    lastLoad = null;
    _gtText = null;
  }

  Map<String, dynamic> load() {
    final g = gt;
    if (g != null) return decodeState(_gtText);
    final link = ServerLink.instance;
    var raw = link.available ? link.remoteText : null;
    if (raw == null) {
      raw = _safeString(_key);
      if (link.available && raw != null && raw.isNotEmpty) link.push(raw);
    }
    return decodeState(raw);
  }

  static Map<String, dynamic> decodeState(String? raw) {
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : {};
    } catch (_) {
      return {};
    }
  }

  String? note(String key) => _safeString('gm_$key');

  void setNote(String key, String value) => _prefs?.setString('gm_$key', value);

  Future<void> save(Map<String, dynamic> data, {Map<String, String> raw = const {}}) async {
    try {
      var text = encode(data);
      for (final e in raw.entries) {
        text = text.replaceFirst(jsonEncode(rawMark(e.key)), e.value);
      }
      final link = ServerLink.instance;
      if (link.available) {
        link.push(text);
        return;
      }
      final g = gt;
      if (g != null) {
        await g.write(text);
        return;
      }
      saveStatus.markSaving();
      final ok = await _prefs?.setString(_key, text) ?? false;
      if (ok) {
        saveStatus.markSaved(DateTime.now());
      } else {
        saveStatus.markError(PersistenceFailure.io, 'O armazenamento recusou a gravação.');
      }
    } catch (e) {
      debugPrint('Store.save failed: $e');
      final quota = '$e'.contains('Quota') || '$e'.contains('quota');
      saveStatus.markError(quota ? PersistenceFailure.quota : PersistenceFailure.io,
          quota ? 'Armazenamento cheio: a gravação foi recusada.' : 'Erro ao gravar: $e');
    }
  }

  /// Aguarda a confirmação de todas as gravações pendentes.
  Future<void> flush() => gt?.flush() ?? Future.value();

  static String rawMark(String tag) => '\u0000$tag\u0000';

  static String encode(Object? data) {
    try {
      return jsonEncode(data);
    } on JsonUnsupportedObjectError {
      return jsonEncode(finite(data));
    }
  }

  static Object? finite(Object? v) => switch (v) {
        double d when !d.isFinite => 0.0,
        Map m => {for (final e in m.entries) '${e.key}': finite(e.value)},
        List l => [for (final x in l) finite(x)],
        _ => v,
      };

  String exportJson(Map<String, dynamic> data) =>
      const JsonEncoder.withIndent('  ').convert(finite(data));

  String exportCsv(List<LoggedSession> sessions) {
    final rows = StringBuffer(
        'date,exercise,muscle,set,reps,weight_kg,volume_kg,est_1rm_kg,distance_km,duration_s,set_type,rpe,rir,note\n');
    final ordered = [...sessions]..sort((a, b) => a.date.compareTo(b.date));
    for (final s in ordered) {
      final day = s.date.toIso8601String().split('T').first;
      for (final e in s.exercises) {
        for (var i = 0; i < e.sets.length; i++) {
          final st = e.sets[i];
          rows.writeln([
            day,
            _csv(e.name),
            e.primary,
            i + 1,
            st.reps,
            _num(st.weight),
            _num(st.volume),
            _num(st.oneRm),
            st.km == null ? '' : _num(st.km!),
            st.sec ?? '',
            st.kind.name,
            st.rpe == null ? '' : _num(st.rpe!),
            st.rir == null ? '' : _num(st.rir!),
            _csv(st.note),
          ].join(','));
        }
      }
    }
    return rows.toString();
  }

  static String _csv(String v) =>
      v.contains(RegExp('[",\n]')) ? '"${v.replaceAll('"', '""')}"' : v;

  static String _num(double v) => v.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

  Map<String, dynamic>? tryParse(String raw) {
    try {
      final decoded = jsonDecode(raw.trim());
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }
}
