import 'dart:typed_data';

void listen(void Function(String json) cb) {}
String? readState() => null;
String? viewportJson() => null;
void call(String method) {}
void onHidden(void Function() cb) {}
Future<String> saveFile(String name, Uint8List bytes, String mime) async => 'indisponivel';
bool testMode() => false;
void registerTestHook(String name, String Function(String arg) fn) {}
Future<String?> fetchText(String relativePath) async => null;
