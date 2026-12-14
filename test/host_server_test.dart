import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:aquacam/pairing/host_server.dart';

void main() {
  test('host server accepts only the pairing token over WebSocket', () async {
    final received = Completer<WebSocket>();
    final server = HostServer(
      token: '0123456789abcdef0123456789abcdef',
      onSocket: received.complete,
      addressResolver: () async => '127.0.0.1',
    );
    final endpoint = await server.start();
    addTearDown(server.close);

    await expectLater(
      WebSocket.connect(
        'ws://127.0.0.1:${endpoint.port}/camera?token=wrong-token',
      ),
      throwsA(isA<WebSocketException>()),
    );

    final viewer = await WebSocket.connect(
      'ws://127.0.0.1:${endpoint.port}/camera?token=0123456789abcdef0123456789abcdef',
    );
    final host = await received.future.timeout(const Duration(seconds: 5));
    expect(host.readyState, WebSocket.open);

    await viewer.close();
    await host.close();
  });
}
