import '../state/fit_state.dart';

/// Há treino em andamento (aberto na tela ou estacionado em segundo plano)?
/// Usado para bloquear atualização e restauração durante o treino.
bool workoutInProgress(FitState f) => f.session != null && !f.session!.complete;
