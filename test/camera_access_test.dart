import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:aquacam/cloud/camera_access.dart';
import 'package:aquacam/cloud/cloud_camera_room.dart';

void main() {
  test('camera setup code round-trips', () {
    final access = CameraAccess.generate(
      tankId: 'tank-123',
      random: Random(7),
      relay: const CameraRelay(
        url: 'turn:relay.example:3478',
        username: 'relay-user',
        credential: 'relay-pass',
      ),
    );

    final decoded = CameraAccess.decodeSetupCode(access.setupCode);

    expect(decoded.tankId, 'tank-123');
    expect(decoded.cameraKey, access.cameraKey);
    expect(decoded.relay.url, 'turn:relay.example:3478');
    expect(
      decoded.relay.iceServers.where(
        (server) => server['urls']!.startsWith('turn:'),
      ),
      hasLength(1),
    );
    expect(decoded.fingerprint, hasLength(6));
  });

  test('room id is stable and hides the tank id', () {
    final room = cameraRoomId(
      tankId: 'tank-123',
      cameraKey: '0123456789abcdef0123456789abcdef',
    );

    expect(room, 'eMuJ9XdBaviNXLZPQ5y4Ghvakat-1XEDeMLL4gFr2AY');
    expect(room, isNot(contains('tank-123')));
    expect(
      cameraRoomId(
        tankId: 'tank-123',
        cameraKey: '0123456789abcdef0123456789abcdef',
      ),
      room,
    );
  });

  test('short keys are rejected', () {
    expect(
      () => CameraAccess(tankId: 'tank-123', cameraKey: 'short'),
      throwsA(isA<FormatException>()),
    );
  });

  test('camera session freshness expires', () {
    final now = DateTime(2026, 12, 14, 10);
    final heartbeat = now
        .subtract(const Duration(seconds: 5))
        .millisecondsSinceEpoch;
    final session = CloudCameraSession(
      sessionId: 'session',
      hostId: 'host',
      hostName: 'Camera',
      startedAt: heartbeat,
      heartbeatAt: heartbeat,
    );

    expect(session.isFresh(now: now), isTrue);
    expect(session.isFresh(now: now.add(const Duration(seconds: 30))), isFalse);
  });

  test('a fresh camera claim needs an override', () {
    final now = DateTime(2026, 12, 14, 10);
    final existing = CloudCameraSession(
      sessionId: 'old-session',
      hostId: 'old-host',
      hostName: 'Old camera',
      startedAt: now.millisecondsSinceEpoch,
      heartbeatAt: now.millisecondsSinceEpoch,
    );
    final next = CloudCameraSession(
      sessionId: 'new-session',
      hostId: 'new-host',
      hostName: 'New camera',
      startedAt: now.millisecondsSinceEpoch,
      heartbeatAt: now.millisecondsSinceEpoch,
    );

    expect(
      canClaimCameraSession(next: next, existing: existing, now: now),
      isFalse,
    );
    expect(
      canClaimCameraSession(
        next: next,
        existing: existing,
        override: true,
        replaceSessionId: 'old-session',
        now: now,
      ),
      isTrue,
    );
    expect(
      canClaimCameraSession(
        next: next,
        existing: existing,
        override: true,
        replaceSessionId: 'different-session',
        now: now,
      ),
      isFalse,
    );
    expect(
      canClaimCameraSession(
        next: next,
        existing: existing,
        now: now.add(const Duration(seconds: 30)),
      ),
      isTrue,
    );
  });
}
