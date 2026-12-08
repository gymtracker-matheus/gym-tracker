// GYM TRACKER R002 — fora da web não há localStorage: nada a fazer.

class QuarantinedPref {
  const QuarantinedPref(this.key, this.quarantineKey, this.value, {this.fresh = true});
  final String key;
  final String quarantineKey;
  final String value;
  final bool fresh;
}

const kQuarantinePrefix = 'gt_quarentena.';

List<QuarantinedPref> quarantineUndecodablePrefs(DateTime now, {bool removeOriginal = false}) => const [];

List<String> quarantinedKeys() => const [];

final _ownKey = RegExp(r'^flutter\.(?:[A-Za-z0-9_-]+\.)?(?:gymmane_v1|gm_.+|nutri_pending)$');

/// Verdadeiro se a chave do localStorage é do GYM TRACKER (mesma regra da web).
bool isOwnPrefKey(String key) => _ownKey.hasMatch(key);
