import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:aquacam/media/captured_frame.dart';

void main() {
  test('detects JPEG, PNG and WEBP frames', () {
    expect(
      capturedFrameFromBytes(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0]))
          .mimeType,
      'image/jpeg',
    );
    expect(
      capturedFrameFromBytes(
        Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
      ).mimeType,
      'image/png',
    );
    expect(
      capturedFrameFromBytes(
        Uint8List.fromList([
          0x52,
          0x49,
          0x46,
          0x46,
          0,
          0,
          0,
          0,
          0x57,
          0x45,
          0x42,
          0x50,
        ]),
      ).mimeType,
      'image/webp',
    );
  });

  test('rejects empty and unsupported frames', () {
    expect(
      () => capturedFrameFromBytes(Uint8List(0)),
      throwsA(isA<CapturedFrameException>()),
    );
    expect(
      () => capturedFrameFromBytes(Uint8List.fromList([1, 2, 3, 4])),
      throwsA(isA<CapturedFrameException>()),
    );
  });
}
