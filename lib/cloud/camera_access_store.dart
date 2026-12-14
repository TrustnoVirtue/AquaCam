import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'camera_access.dart';

class CameraAccessStore {
  CameraAccessStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  static const String _tankIdKey = 'aquacam_tank_id';
  static const String _cameraKey = 'aquacam_camera_key';

  final FlutterSecureStorage _storage;

  Future<CameraAccess?> read() async {
    final tankId = (await _storage.read(key: _tankIdKey))?.trim() ?? '';
    final cameraKey = (await _storage.read(key: _cameraKey))?.trim() ?? '';
    if (tankId.isEmpty || cameraKey.isEmpty) return null;
    try {
      return CameraAccess(tankId: tankId, cameraKey: cameraKey);
    } on FormatException {
      return null;
    }
  }

  Future<void> save(CameraAccess access) async {
    await _storage.write(key: _tankIdKey, value: access.tankId);
    await _storage.write(key: _cameraKey, value: access.cameraKey);
  }

  Future<void> clear() async {
    await _storage.delete(key: _tankIdKey);
    await _storage.delete(key: _cameraKey);
  }
}
