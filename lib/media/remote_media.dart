import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:gal/gal.dart';

import 'captured_frame.dart';

Future<CapturedFrame> captureRemoteFrame(MediaStream? stream) async {
  if (stream == null) {
    throw const CapturedFrameException('The camera video is not ready yet.');
  }
  final tracks = stream.getVideoTracks();
  if (tracks.isEmpty) {
    throw const CapturedFrameException('The camera has no video track.');
  }
  final buffer = await tracks.first.captureFrame();
  return capturedFrameFromBytes(buffer.asUint8List());
}

Future<void> saveCapturedFrame(CapturedFrame frame) {
  return Gal.putImageBytes(
    frame.bytes,
    name: 'aquacam_${DateTime.now().millisecondsSinceEpoch}',
  );
}

String gallerySaveErrorMessage(Object error) {
  if (error is GalException) {
    return switch (error.type) {
      GalExceptionType.permissionDenied =>
        'Photo access is required to save pictures. Allow it in Settings '
            'and try again.',
      GalExceptionType.notEnoughSpace =>
        'There is not enough storage space to save the photo.',
      GalExceptionType.notSupportedFormat =>
        'The camera returned an unsupported image format.',
      GalExceptionType.unexpected => 'The photo could not be saved. Try again.',
    };
  }
  if (error is CapturedFrameException) return error.message;
  return 'The photo could not be saved. Try again.';
}
