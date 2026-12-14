import 'package:flutter_secure_storage/flutter_secure_storage.dart';

abstract class GeminiKeyStore {
  Future<String?> read();

  Future<void> write(String key);

  Future<void> clear();
}

class SecureGeminiKeyStore implements GeminiKeyStore {
  SecureGeminiKeyStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  static const String _key = 'aquacam_gemini_api_key';

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read() async {
    final value = (await _storage.read(key: _key))?.trim() ?? '';
    return value.isEmpty ? null : value;
  }

  @override
  Future<void> write(String key) async {
    final trimmed = key.trim();
    if (trimmed.isEmpty) {
      await clear();
      return;
    }
    await _storage.write(key: _key, value: trimmed);
  }

  @override
  Future<void> clear() => _storage.delete(key: _key);
}
