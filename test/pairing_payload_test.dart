import 'package:flutter_test/flutter_test.dart';
import 'package:aquacam/pairing/pairing_payload.dart';

void main() {
  test('pairing payload round-trips through the QR text', () {
    final payload = PairingPayload.create(
      host: '192.168.1.20',
      port: 8123,
      token: '0123456789abcdef0123456789abcdef',
    );

    final decoded = PairingPayload.decode(payload.encode());

    expect(decoded.endpoint, payload.endpoint);
    expect(decoded.address, '192.168.1.20:8123');
    expect(decoded.token, payload.token);
  });

  test('pairing payload rejects malformed codes', () {
    expect(
      () => PairingPayload.decode('not json'),
      throwsA(isA<FormatException>()),
    );
    expect(
      () => PairingPayload.decode(
        '{"v":2,"url":"ws://a:1/camera?token=1234567890123456"}',
      ),
      throwsA(isA<FormatException>()),
    );
    expect(
      () => PairingPayload.decode(
        '{"v":1,"url":"http://a:1/camera?token=1234567890123456"}',
      ),
      throwsA(isA<FormatException>()),
    );
    expect(
      () => PairingPayload.decode(
        '{"v":1,"url":"ws://a:1/other?token=1234567890123456"}',
      ),
      throwsA(isA<FormatException>()),
    );
    expect(
      () =>
          PairingPayload.decode('{"v":1,"url":"ws://a:1/camera?token=short"}'),
      throwsA(isA<FormatException>()),
    );
  });
}
