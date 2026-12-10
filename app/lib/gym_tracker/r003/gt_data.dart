// GYM TRACKER V1 — dados da R003: aparelhos, biblioteca pessoal, fichas (revisões e
// aparelho por exercício) e substituições.
//
// Regras:
//  * identificadores estáveis e legíveis por prefixo: apa- (aparelho), rev- (revisão de
//    ficha), sub- (substituição). Exercícios usam o id da biblioteca do GymMane (ou o id do
//    exercício personalizado), que já é estável;
//  * valor desconhecido = ausente (null), nunca 0. No protocolo JSON ele sai como null;
//  * nada aqui inventa exercício, carga ou resultado: tudo nasce vazio e é preenchido pelo
//    usuário;
//  * arquivar/excluir um aparelho nunca altera treinos registrados (o histórico guarda o id).

import 'dart:convert';
import 'dart:math';

String gtNewId(String prefix, {Random? rng}) {
  final r = rng ?? Random.secure();
  return '$prefix-${List.generate(12, (_) => r.nextInt(16).toRadixString(16)).join()}';
}

double? _d(Object? v) => v is num ? v.toDouble() : null;
String? _s(Object? v) => v is String && v.trim().isNotEmpty ? v : null;
DateTime _t(Object? v) => DateTime.tryParse(v is String ? v : '')?.toLocal() ?? DateTime.fromMillisecondsSinceEpoch(0);

// ---------------------------------------------------------------------------------------
// Aparelhos
// ---------------------------------------------------------------------------------------

const kTiposAparelho = {
  'maquina': 'Máquina',
  'maquina_articulada': 'Máquina articulada',
  'polia': 'Polia / cross',
  'smith': 'Smith',
  'banco': 'Banco',
  'barra': 'Barra',
  'halteres': 'Halteres',
  'peso_corporal': 'Peso corporal',
  'cardio': 'Cardio',
  'outro': 'Outro',
};

const kTiposCarga = {
  'placas': 'Placas selecionáveis (pino)',
  'anilhas': 'Anilhas',
  'halteres': 'Halteres',
  'peso_corporal': 'Peso corporal',
  'eletronica': 'Eletrônica',
  'sem_carga': 'Sem carga',
  'outro': 'Outro',
};

const kModoCarga = {'total': 'Carga total', 'por_lado': 'Carga por lado'};

class Regulagem {
  const Regulagem(this.nome, this.valor);
  final String nome;
  final String valor;
  Map<String, dynamic> toJson() => {'n': nome, 'v': valor};
  static Regulagem? fromJson(Object? j) {
    if (j is! Map) return null;
    final n = _s(j['n']);
    return n == null ? null : Regulagem(n, (j['v'] as String?) ?? '');
  }
}

class Aparelho {
  Aparelho({
    required this.id,
    required this.nome,
    this.apelido = '',
    this.foto = '',
    this.fabricante,
    this.modelo,
    this.grupo,
    List<String>? exercicios,
    this.tipo,
    this.tipoCarga,
    this.cargaMin,
    this.cargaMax,
    List<double>? incrementos,
    this.modoCarga,
    this.regBanco,
    this.regEncosto,
    this.regAltura,
    List<Regulagem>? regOutras,
    this.obs = '',
    this.disponivel = true,
    this.arquivado = false,
    this.excluido = false,
    DateTime? criadoEm,
    DateTime? atualizadoEm,
  })  : exercicios = exercicios ?? [],
        incrementos = incrementos ?? [],
        regOutras = regOutras ?? [],
        criadoEm = criadoEm ?? DateTime.now(),
        atualizadoEm = atualizadoEm ?? criadoEm ?? DateTime.now();

  final String id;
  String nome;

  /// Identificação personalizada (ex.: "nº 12", "a do canto").
  String apelido;

  /// Id da imagem no armazenamento de imagens ('' = sem foto).
  String foto;
  String? fabricante;
  String? modelo;

  /// Grupo muscular (ids do GymMane: chest, back, legs…). Null = não informado.
  String? grupo;
  final List<String> exercicios;
  String? tipo;
  String? tipoCarga;
  double? cargaMin;
  double? cargaMax;
  final List<double> incrementos;

  /// 'total' · 'por_lado' · null (desconhecido).
  String? modoCarga;
  String? regBanco;
  String? regEncosto;
  String? regAltura;
  final List<Regulagem> regOutras;
  String obs;
  bool disponivel;
  bool arquivado;

  /// Excluído pelo usuário, mas citado em treinos/fichas antigos: some de todas as listas e
  /// fica só para o histórico continuar legível.
  bool excluido;
  final DateTime criadoEm;
  DateTime atualizadoEm;

  String get rotulo => apelido.trim().isEmpty ? nome : '$nome · ${apelido.trim()}';

  Map<String, dynamic> toJson() => {
        'id': id,
        'nome': nome,
        if (apelido.isNotEmpty) 'apelido': apelido,
        if (foto.isNotEmpty) 'foto': foto,
        if (fabricante != null) 'fabricante': fabricante,
        if (modelo != null) 'modelo': modelo,
        if (grupo != null) 'grupo': grupo,
        if (exercicios.isNotEmpty) 'exercicios': exercicios,
        if (tipo != null) 'tipo': tipo,
        if (tipoCarga != null) 'tipoCarga': tipoCarga,
        if (cargaMin != null) 'cargaMin': cargaMin,
        if (cargaMax != null) 'cargaMax': cargaMax,
        if (incrementos.isNotEmpty) 'incrementos': incrementos,
        if (modoCarga != null) 'modoCarga': modoCarga,
        if (regBanco != null) 'regBanco': regBanco,
        if (regEncosto != null) 'regEncosto': regEncosto,
        if (regAltura != null) 'regAltura': regAltura,
        if (regOutras.isNotEmpty) 'regOutras': regOutras.map((r) => r.toJson()).toList(),
        if (obs.isNotEmpty) 'obs': obs,
        if (!disponivel) 'disponivel': false,
        if (arquivado) 'arquivado': true,
        if (excluido) 'excluido': true,
        'criadoEm': criadoEm.toUtc().toIso8601String(),
        'atualizadoEm': atualizadoEm.toUtc().toIso8601String(),
      };

  static Aparelho? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = _s(raw['id']);
    if (id == null) return null;
    return Aparelho(
      id: id,
      nome: (raw['nome'] as String?) ?? '',
      apelido: (raw['apelido'] as String?) ?? '',
      foto: (raw['foto'] as String?) ?? '',
      fabricante: _s(raw['fabricante']),
      modelo: _s(raw['modelo']),
      grupo: _s(raw['grupo']),
      exercicios: [for (final e in (raw['exercicios'] as List?) ?? const []) if (e is String) e],
      tipo: _s(raw['tipo']),
      tipoCarga: _s(raw['tipoCarga']),
      cargaMin: _d(raw['cargaMin']),
      cargaMax: _d(raw['cargaMax']),
      incrementos: [for (final e in (raw['incrementos'] as List?) ?? const []) if (e is num) e.toDouble()],
      modoCarga: _s(raw['modoCarga']),
      regBanco: _s(raw['regBanco']),
      regEncosto: _s(raw['regEncosto']),
      regAltura: _s(raw['regAltura']),
      regOutras: [for (final e in (raw['regOutras'] as List?) ?? const []) ?Regulagem.fromJson(e)],
      obs: (raw['obs'] as String?) ?? '',
      disponivel: raw['disponivel'] != false,
      arquivado: raw['arquivado'] == true,
      excluido: raw['excluido'] == true,
      criadoEm: _t(raw['criadoEm']),
      atualizadoEm: _t(raw['atualizadoEm'] ?? raw['criadoEm']),
    );
  }

  Aparelho duplicado(String novoId) {
    final j = toJson()..remove('id');
    final c = Aparelho.fromJson({...j, 'id': novoId})!;
    c.nome = '$nome (cópia)';
    c.arquivado = false;
    c.excluido = false;
    return c;
  }
}

// ---------------------------------------------------------------------------------------
// Fichas: revisões e dados por exercício da ficha
// ---------------------------------------------------------------------------------------

class FichaRevisao {
  FichaRevisao({required this.id, required this.numero, required this.at, required this.motivo, required this.ficha});
  final String id;
  final int numero;
  final DateTime at;

  /// edicao · inicio-treino · substituicao-permanente · importacao · restauracao
  final String motivo;

  /// Cópia completa da ficha (formato do app) + dados GYM TRACKER do momento.
  final Map<String, dynamic> ficha;

  Map<String, dynamic> toJson() =>
      {'id': id, 'n': numero, 'at': at.toUtc().toIso8601String(), 'motivo': motivo, 'ficha': ficha};

  static FichaRevisao? fromJson(Object? raw) {
    if (raw is! Map || raw['ficha'] is! Map) return null;
    return FichaRevisao(
      id: (raw['id'] as String?) ?? '',
      numero: (raw['n'] as num?)?.toInt() ?? 0,
      at: _t(raw['at']),
      motivo: (raw['motivo'] as String?) ?? '',
      ficha: (raw['ficha'] as Map).cast<String, dynamic>(),
    );
  }
}

// ---------------------------------------------------------------------------------------
// Substituições
// ---------------------------------------------------------------------------------------

const kMotivosSubstituicao = {
  'ocupado': 'Aparelho ocupado',
  'indisponivel': 'Aparelho indisponível / quebrado',
  'desconforto': 'Desconforto ou dor',
  'preferencia': 'Preferência',
  'variacao': 'Variação planejada',
  'outro': 'Outro',
};

/// sessao = só nesta sessão · ficha = também nas próximas sessões (altera a ficha).
enum EscopoSubstituicao { sessao, ficha }

class Substituicao {
  Substituicao({
    required this.id,
    required this.at,
    this.fichaId,
    this.slot,
    required this.planejadoEx,
    this.planejadoEq,
    required this.realizadoEx,
    this.realizadoEq,
    this.motivo,
    this.obs = '',
    required this.escopo,
  });
  final String id;
  final DateTime at;
  final String? fichaId;
  final String? slot;
  final String planejadoEx;
  final String? planejadoEq;
  final String realizadoEx;
  final String? realizadoEq;
  final String? motivo;
  final String obs;
  final EscopoSubstituicao escopo;

  Map<String, dynamic> toJson() => {
        'id': id,
        'at': at.toUtc().toIso8601String(),
        if (fichaId != null) 'ficha': fichaId,
        if (slot != null) 'slot': slot,
        'planEx': planejadoEx,
        if (planejadoEq != null) 'planEq': planejadoEq,
        'feitoEx': realizadoEx,
        if (realizadoEq != null) 'feitoEq': realizadoEq,
        if (motivo != null) 'motivo': motivo,
        if (obs.isNotEmpty) 'obs': obs,
        'escopo': escopo.name,
      };

  static Substituicao? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final pe = _s(raw['planEx']);
    final fe = _s(raw['feitoEx']);
    if (pe == null || fe == null) return null;
    return Substituicao(
      id: (raw['id'] as String?) ?? '',
      at: _t(raw['at']),
      fichaId: _s(raw['ficha']),
      slot: _s(raw['slot']),
      planejadoEx: pe,
      planejadoEq: _s(raw['planEq']),
      realizadoEx: fe,
      realizadoEq: _s(raw['feitoEq']),
      motivo: _s(raw['motivo']),
      obs: (raw['obs'] as String?) ?? '',
      escopo: raw['escopo'] == 'ficha' ? EscopoSubstituicao.ficha : EscopoSubstituicao.sessao,
    );
  }
}

// ---------------------------------------------------------------------------------------
// Conjunto
// ---------------------------------------------------------------------------------------

class GtData {
  final List<Aparelho> aparelhos = [];

  /// Nomes que o usuário usa na academia, por exercício da biblioteca.
  final Map<String, List<String>> apelidos = {};

  /// Exercícios alternativos (além das alternativas por ficha do GymMane).
  final Map<String, List<String>> alternativas = {};

  /// Aparelho planejado por exercício da ficha: fichaId → slot → aparelhoId.
  final Map<String, Map<String, String>> fichaAparelho = {};

  /// Meta de progressão (texto livre do usuário) por exercício da ficha: fichaId → slot → meta.
  final Map<String, Map<String, String>> fichaMeta = {};

  /// Revisões das fichas: fichaId → revisões (mais antiga primeiro).
  final Map<String, List<FichaRevisao>> revisoes = {};

  /// Registro de substituições (mais recentes ao fim).
  final List<Substituicao> substituicoes = [];

  static const maxRevisoesPorFicha = 60;
  static const maxSubstituicoes = 2000;

  bool get isEmpty =>
      aparelhos.isEmpty &&
      apelidos.isEmpty &&
      alternativas.isEmpty &&
      fichaAparelho.isEmpty &&
      fichaMeta.isEmpty &&
      revisoes.isEmpty &&
      substituicoes.isEmpty;

  Aparelho? aparelho(String? id) {
    if (id == null) return null;
    for (final a in aparelhos) {
      if (a.id == id) return a;
    }
    return null;
  }

  /// Aparelhos (não arquivados, salvo [arquivados]) associados a um exercício.
  List<Aparelho> aparelhosDe(String exId, {bool arquivados = false}) =>
      [for (final a in aparelhos) if (!a.excluido && a.exercicios.contains(exId) && (arquivados || !a.arquivado)) a];

  /// Aparelhos visíveis (não excluídos); [arquivados] inclui os arquivados.
  List<Aparelho> visiveis({bool arquivados = false}) =>
      [for (final a in aparelhos) if (!a.excluido && (arquivados || !a.arquivado)) a];

  List<String> apelidosDe(String exId) => apelidos[exId] ?? const [];

  Map<String, dynamic> toJson() => {
        'v': 1,
        if (aparelhos.isNotEmpty) 'aparelhos': aparelhos.map((a) => a.toJson()).toList(),
        if (apelidos.isNotEmpty) 'apelidos': apelidos,
        if (alternativas.isNotEmpty) 'alternativas': alternativas,
        if (fichaAparelho.isNotEmpty) 'fichaAparelho': fichaAparelho,
        if (fichaMeta.isNotEmpty) 'fichaMeta': fichaMeta,
        if (revisoes.isNotEmpty)
          'revisoes': revisoes.map((k, v) => MapEntry(k, v.map((r) => r.toJson()).toList())),
        if (substituicoes.isNotEmpty) 'substituicoes': substituicoes.map((s) => s.toJson()).toList(),
      };

  static Map<String, List<String>> _strLists(Object? raw) {
    final out = <String, List<String>>{};
    if (raw is Map) {
      raw.forEach((k, v) {
        final l = [for (final e in (v is List ? v : const [])) if (e is String && e.trim().isNotEmpty) e];
        if (k is String && l.isNotEmpty) out[k] = l;
      });
    }
    return out;
  }

  static Map<String, Map<String, String>> _nested(Object? raw) {
    final out = <String, Map<String, String>>{};
    if (raw is Map) {
      raw.forEach((k, v) {
        if (k is! String || v is! Map) return;
        final m = <String, String>{};
        v.forEach((a, b) {
          if (a is String && b is String && b.isNotEmpty) m[a] = b;
        });
        if (m.isNotEmpty) out[k] = m;
      });
    }
    return out;
  }

  void loadJson(Object? raw) {
    aparelhos.clear();
    apelidos.clear();
    alternativas.clear();
    fichaAparelho.clear();
    fichaMeta.clear();
    revisoes.clear();
    substituicoes.clear();
    if (raw is! Map) return;
    for (final a in (raw['aparelhos'] as List?) ?? const []) {
      final ap = Aparelho.fromJson(a);
      if (ap != null && aparelho(ap.id) == null) aparelhos.add(ap);
    }
    apelidos.addAll(_strLists(raw['apelidos']));
    alternativas.addAll(_strLists(raw['alternativas']));
    fichaAparelho.addAll(_nested(raw['fichaAparelho']));
    fichaMeta.addAll(_nested(raw['fichaMeta']));
    final rv = raw['revisoes'];
    if (rv is Map) {
      rv.forEach((k, v) {
        if (k is! String || v is! List) return;
        final l = [for (final e in v) ?FichaRevisao.fromJson(e)];
        if (l.isNotEmpty) revisoes[k] = l;
      });
    }
    for (final s in (raw['substituicoes'] as List?) ?? const []) {
      final x = Substituicao.fromJson(s);
      if (x != null) substituicoes.add(x);
    }
  }

  /// Mescla de restauração de backup: o backup manda nos itens que ele traz; itens que só
  /// existem aqui (criados depois do backup) são mantidos. Nada é apagado.
  void mergeFrom(GtData other) {
    for (final a in other.aparelhos) {
      final i = aparelhos.indexWhere((x) => x.id == a.id);
      if (i < 0) {
        aparelhos.add(a);
      } else {
        aparelhos[i] = a;
      }
    }
    other.apelidos.forEach((k, v) => apelidos[k] = v);
    other.alternativas.forEach((k, v) => alternativas[k] = v);
    other.fichaAparelho.forEach((k, v) => fichaAparelho[k] = {...?fichaAparelho[k], ...v});
    other.fichaMeta.forEach((k, v) => fichaMeta[k] = {...?fichaMeta[k], ...v});
    other.revisoes.forEach((k, v) {
      final have = {for (final r in revisoes[k] ?? const <FichaRevisao>[]) r.id};
      final all = [...?revisoes[k], for (final r in v) if (!have.contains(r.id)) r]
        ..sort((a, b) => a.at.compareTo(b.at));
      revisoes[k] = all;
    });
    final have = {for (final s in substituicoes) s.id};
    substituicoes.addAll([for (final s in other.substituicoes) if (!have.contains(s.id)) s]);
    substituicoes.sort((a, b) => a.at.compareTo(b.at));
  }

  // ---------- revisões ----------

  FichaRevisao? ultimaRevisao(String fichaId) {
    final l = revisoes[fichaId];
    return l == null || l.isEmpty ? null : l.last;
  }

  /// Registra uma revisão se a ficha mudou desde a última. Retorna a revisão vigente.
  FichaRevisao registrarRevisao(String fichaId, Map<String, dynamic> ficha, String motivo, {DateTime? at}) {
    final last = ultimaRevisao(fichaId);
    if (last != null && jsonEncode(last.ficha) == jsonEncode(ficha)) return last;
    final rev = FichaRevisao(
      id: gtNewId('rev'),
      numero: (last?.numero ?? 0) + 1,
      at: at ?? DateTime.now(),
      motivo: motivo,
      ficha: jsonDecode(jsonEncode(ficha)) as Map<String, dynamic>,
    );
    final l = revisoes.putIfAbsent(fichaId, () => []);
    l.add(rev);
    // Limite: mantém a primeira revisão (planejamento original) e as mais recentes.
    while (l.length > maxRevisoesPorFicha) {
      l.removeAt(1);
    }
    return rev;
  }

  void registrarSubstituicao(Substituicao s) {
    substituicoes.add(s);
    if (substituicoes.length > maxSubstituicoes) substituicoes.removeAt(0);
  }
}
