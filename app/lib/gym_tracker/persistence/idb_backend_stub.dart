import 'backend.dart';

/// Fora da web (Android/iOS nativos e testes na VM) não há IndexedDB:
/// o armazenamento original (SharedPreferences) continua em uso.
PersistenceBackend? createPlatformBackend() => null;
