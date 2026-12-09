// GYM TRACKER R002 — proteção contra valores corrompidos no localStorage legado (web).
//
// O plugin shared_preferences (web) decodifica as chaves "flutter.*" ao iniciar. Na versão
// em uso (2.4.3) um valor que não é JSON é IGNORADO em silêncio (o app abre sem ele); em
// versões antigas impedia a abertura. Aqui esse valor é copiado para uma chave de
// quarentena (uma única vez, conferida) e o usuário é avisado. Por padrão o original
// permanece intacto; só é retirado se o plugin não conseguir abrir sem isso.

import 'dart:convert';

import 'package:web/web.dart' as web;

/// Uma entrada colocada em quarentena.
class QuarantinedPref {
  const QuarantinedPref(this.key, this.quarantineKey, this.value, {this.fresh = true});
  final String key;
  final String quarantineKey;
  final String value;

  /// Cópia criada agora (falso = já existia de uma abertura anterior).
  final bool fresh;
}

const kQuarantinePrefix = 'gt_quarentena.';

/// Chaves do localStorage que pertencem a este app (R002-P01). Num endereço compartilhado
/// (ex.: usuario.github.io) outros apps podem gravar chaves "flutter.*": essas nunca são
/// lidas, copiadas nem removidas pela quarentena.
final _ownKey = RegExp(r'^flutter\.(?:[A-Za-z0-9_-]+\.)?(?:gymmane_v1|gm_.+|nutri_pending)$');

/// Verdadeiro se a chave do localStorage é do GYM TRACKER.
bool isOwnPrefKey(String key) => _ownKey.hasMatch(key);

/// Copia para a quarentena as chaves do app ([isOwnPrefKey]) cujo valor não é JSON válido.
/// Com [removeOriginal], retira o original depois da cópia conferida.
List<QuarantinedPref> quarantineUndecodablePrefs(DateTime now, {bool removeOriginal = false}) {
  final ls = web.window.localStorage;
  final keys = <String>[];
  for (var i = 0; i < ls.length; i++) {
    final k = ls.key(i);
    if (k != null && isOwnPrefKey(k)) keys.add(k);
  }
  final out = <QuarantinedPref>[];
  final stamp = now.toUtc().toIso8601String();
  for (final k in keys) {
    final v = ls.getItem(k);
    if (v == null) continue;
    try {
      jsonDecode(v);
      continue; // válido
    } on FormatException {
      // segue para a quarentena
    }
    String? existing;
    for (var i = 0; i < ls.length; i++) {
      final c = ls.key(i);
      if (c != null && c.startsWith('$kQuarantinePrefix$k.') && ls.getItem(c) == v) existing = c;
    }
    var q = existing;
    if (q == null) {
      q = '$kQuarantinePrefix$k.$stamp';
      ls.setItem(q, v);
      if (ls.getItem(q) != v) continue; // cópia não confirmada: não mexe na original
    }
    if (removeOriginal) ls.removeItem(k);
    out.add(QuarantinedPref(k, q, v, fresh: existing == null));
  }
  return out;
}

/// Lista o que já está em quarentena (para mostrar na tela Dados e segurança).
List<String> quarantinedKeys() {
  final ls = web.window.localStorage;
  return [for (var i = 0; i < ls.length; i++) ls.key(i)]
      .whereType<String>()
      .where((k) => k.startsWith(kQuarantinePrefix))
      .toList();
}
