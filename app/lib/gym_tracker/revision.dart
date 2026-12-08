// GYM TRACKER V1 — identificação da revisão (preenchida no build por --dart-define).

const String kGtProject = 'GYM TRACKER V1';
const String kGtRevision = String.fromEnvironment('GT_REVISION', defaultValue: 'R002-dev');

/// Data/hora do build, ex.: "08/12/2026 14:05".
const String kGtBuiltAt = String.fromEnvironment('GT_BUILT_AT', defaultValue: 'local');

/// Identificador único do build (também usado pelo Service Worker).
const String kGtBuildId = String.fromEnvironment('GT_BUILD_ID', defaultValue: 'dev');

const String kGtBaseName = 'GymMane';
const String kGtBaseVersion = '2.7.0+18';
const String kGtBaseCommit = '363ff5e5a56169bdf5335bb75b16c151aa69258f';
const String kGtBaseRepo = 'https://github.com/InlitX/GymMane';
const String kGtAttribution = 'Baseado no GymMane por InlitX';

/// Build destinada à publicação (R002-P01): `--dart-define=GT_PUBLIC=true`.
/// Constante de compilação: com ela os ganchos de teste (`?gt_test=1`) e a leitura da
/// configuração local do PC nem são compilados (eliminados pelo compilador).
const bool kGtPublicBuild = bool.fromEnvironment('GT_PUBLIC');

/// Ativa ganchos de teste e semântica para automação (`?gt_test=1`). Nunca na build pública.
bool gtTestMode = false;

/// Título curto da janela/aba (nome do projeto, não traduzido).
const kGtAppTitle = 'GYM TRACKER';

/// Nome oficial do aplicativo, exibido na interface (R002).
const kGtAppName = 'GYM TRACKER';

/// Canal de distribuição. As revisões publicadas para homologação são experimentais (R002).
const kGtChannel = 'versão experimental';
