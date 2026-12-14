import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'camera_access.dart';

class CameraAccessStore {
  CameraAccessStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  static const String _tankIdKey = 'aquacam_tank_id';
  static const String _cameraKey = 'aquacam_camera_key';
  static const String _relayKey = 'aquacam_relay';

  final FlutterSecureStorage _storage;

  Future<CameraAccess?> read() async {
    final tankId = (await _storage.read(key: _tankIdKey))?.trim() ?? '';
    final cameraKey = (await _storage.read(key: _cameraKey))?.trim() ?? '';
    if (tankId.isEmpty || cameraKey.isEmpty) return null;
    CameraRelay relay = const CameraRelay();
    try {
      final rawRelay = await _storage.read(key: _relayKey);
      if (rawRelay != null && rawRelay.trim().isNotEmpty) {
        final decoded = jsonDecode(rawRelay);
        if (decoded is Map) relay = CameraRelay.fromJson(decoded);
      }
    } catch (_) {
      relay = const CameraRelay();
    }
    try {
      return CameraAccess(tankId: tankId, cameraKey: cameraKey, relay: relay);
    } on FormatException {
      return null;
    }
  }

  Future<void> save(CameraAccess access) async {
    await _storage.write(key: _tankIdKey, value: access.tankId);
    await _storage.write(key: _cameraKey, value: access.cameraKey);
    await _storage.write(
      key: _relayKey,
      value: jsonEncode(access.relay.toJson()),
    );
  }

  Future<void> clear() async {
    await _storage.delete(key: _tankIdKey);
    await _storage.delete(key: _cameraKey);
    await _storage.delete(key: _relayKey);
  }
}
