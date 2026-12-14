import 'dart:io';

import '../pairing/lan_address.dart';

class HostServerException implements Exception {
  const HostServerException(this.message);

  final String message;

  @override
  String toString() => message;
}

class HostServer {
  HostServer({
    required this.token,
    required this.onSocket,
    Future<String?> Function()? addressResolver,
  }) : _addressResolver = addressResolver ?? findLanAddress;

  final String token;
  final void Function(WebSocket socket) onSocket;
  final Future<String?> Function() _addressResolver;

  HttpServer? _server;
  Uri? _endpoint;

  Uri get endpoint {
    final value = _endpoint;
    if (value == null) {
      throw StateError('The camera host is not running.');
    }
    return value;
  }

  Future<Uri> start() async {
    if (_server != null) return endpoint;
    final address = await _addressResolver();
    if (address == null) {
      throw const HostServerException(
        'Connect this phone to Wi-Fi or a hotspot, then try again.',
      );
    }
    final server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    _server = server;
    _endpoint = Uri(
      scheme: 'ws',
      host: address,
      port: server.port,
      path: '/camera',
      queryParameters: {'token': token},
    );
    server.listen(_handleRequest, onError: (_) {}, cancelOnError: false);
    return _endpoint!;
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final response = request.response;
    try {
      if (request.uri.path != '/camera' ||
          request.uri.queryParameters['token'] != token) {
        response.statusCode = HttpStatus.forbidden;
        await response.close();
        return;
      }
      if (!WebSocketTransformer.isUpgradeRequest(request)) {
        response.statusCode = HttpStatus.upgradeRequired;
        await response.close();
        return;
      }
      final socket = await WebSocketTransformer.upgrade(request);
      onSocket(socket);
    } catch (_) {
      try {
        response.statusCode = HttpStatus.internalServerError;
        await response.close();
      } catch (_) {
        // The socket was already handed to the caller.
      }
    }
  }

  Future<void> close() async {
    _endpoint = null;
    final server = _server;
    _server = null;
    await server?.close(force: true);
  }
}
