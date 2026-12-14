import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../app_theme.dart';
import '../pairing/host_server.dart';
import '../pairing/pairing_payload.dart';
import '../pairing/pairing_token.dart';
import '../webrtc/ice.dart';
import '../webrtc/signal_message.dart';

class HostPage extends StatefulWidget {
  const HostPage({super.key});

  @override
  State<HostPage> createState() => _HostPageState();
}

class _HostPageState extends State<HostPage> {
  final RTCVideoRenderer _renderer = RTCVideoRenderer();
  MediaStream? _stream;
  RTCPeerConnection? _peer;
  WebSocket? _socket;
  HostServer? _server;
  PairingPayload? _pairing;
  String? _error;
  String? _connectionError;
  bool _rendererReady = false;
  bool _starting = true;
  bool _viewerConnected = false;
  bool _streaming = false;
  bool _stopping = false;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    if (mounted) {
      setState(() {
        _starting = true;
        _error = null;
      });
    }
    try {
      if (!_rendererReady) {
        await _renderer.initialize();
        _rendererReady = true;
      }
      if (_stream == null) {
        final stream = await navigator.mediaDevices.getUserMedia({
          'audio': false,
          'video': {
            'mandatory': {
              'minWidth': '640',
              'minHeight': '480',
              'minFrameRate': '20',
            },
            'facingMode': 'environment',
            'optional': <dynamic>[],
          },
        });
        if (_disposed) {
          await _releaseStream(stream);
          return;
        }
        _stream = stream;
        _renderer.srcObject = stream;
      }
      if (_server == null) {
        final server = HostServer(
          token: createPairingToken(),
          onSocket: _acceptViewer,
        );
        final endpoint = await server.start();
        _server = server;
        _pairing = PairingPayload(endpoint);
        try {
          await WakelockPlus.enable();
        } catch (_) {
          // Hosting still works; the screen may sleep normally.
        }
      }
      if (!mounted) return;
      setState(() => _starting = false);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _starting = false;
        _error = _startErrorMessage(error);
      });
    }
  }

  String _startErrorMessage(Object error) {
    if (error is HostServerException) return error.message;
    if (error is PlatformException) {
      final code = error.code.toLowerCase();
      if (code.contains('permission') ||
          code.contains('access') ||
          code.contains('camera')) {
        return 'Camera access is required to share this phone. Allow it in '
            'Android Settings and try again.';
      }
    }
    return 'Could not start the camera. Close other camera apps and try again.';
  }

  void _acceptViewer(WebSocket socket) {
    if (_disposed) {
      unawaited(_bestEffort(socket.close()));
      return;
    }
    if (_socket != null) {
      unawaited(_bestEffort(socket.close(1013, 'Camera host is busy')));
      return;
    }
    _socket = socket;
    socket.listen(
      (data) => unawaited(_onSignal(socket, data)),
      onDone: () => _onSocketDone(socket),
      onError: (_) => _onSocketDone(socket),
      cancelOnError: true,
    );
    if (mounted) {
      setState(() {
        _viewerConnected = true;
        _streaming = false;
        _connectionError = null;
      });
    }
    unawaited(_negotiate(socket));
  }

  Future<void> _negotiate(WebSocket socket) async {
    try {
      final peer = await createPeerConnection(peerConfiguration);
      if (_disposed || _socket != socket) {
        await peer.dispose();
        return;
      }
      _peer = peer;
      peer.onConnectionState = (state) {
        if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
          if (mounted) {
            setState(() {
              _streaming = true;
              _connectionError = null;
            });
          }
        } else if (state ==
                RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
            state ==
                RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
          if (mounted) setState(() => _streaming = false);
          if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
            unawaited(_bestEffort(socket.close()));
          }
        }
      };
      final stream = _stream;
      if (stream == null) {
        throw StateError('The camera is not ready.');
      }
      for (final track in stream.getVideoTracks()) {
        await peer.addTrack(track, stream);
      }
      final offer = await peer.createOffer();
      await peer.setLocalDescription(offer);
      final complete = await waitForIce(peer);
      socket.add(SignalMessage.offer(complete.sdp!).encode());
    } catch (_) {
      if (mounted) {
        setState(() {
          _connectionError =
              'Could not start the video stream. Ask the other phone to scan '
              'again.';
        });
      }
      unawaited(_bestEffort(socket.close()));
    }
  }

  Future<void> _onSignal(WebSocket socket, dynamic data) async {
    if (socket != _socket || data is! String) return;
    final message = SignalMessage.tryDecode(data);
    if (message == null) return;
    switch (message.type) {
      case SignalType.answer:
        final peer = _peer;
        final sdp = message.sdp;
        if (peer != null && sdp != null) {
          try {
            await peer.setRemoteDescription(
              RTCSessionDescription(sdp, 'answer'),
            );
          } catch (_) {
            if (mounted) {
              setState(() {
                _connectionError = 'The viewer sent an invalid response.';
              });
            }
          }
        }
      case SignalType.bye:
        unawaited(_bestEffort(socket.close()));
      case SignalType.offer:
        break;
    }
  }

  void _onSocketDone(WebSocket socket) {
    if (_socket != socket) return;
    _socket = null;
    unawaited(_closePeer());
    if (mounted) {
      setState(() {
        _viewerConnected = false;
        _streaming = false;
      });
    }
  }

  Future<void> _closePeer() async {
    final peer = _peer;
    _peer = null;
    if (peer == null) return;
    await _bestEffort(peer.close());
    await _bestEffort(peer.dispose());
  }

  Future<void> _releaseStream(MediaStream stream) async {
    for (final track in stream.getTracks()) {
      await _bestEffort(track.stop());
    }
    await _bestEffort(stream.dispose());
  }

  Future<void> _stopHosting() async {
    if (_stopping) return;
    _stopping = true;
    final socket = _socket;
    _socket = null;
    await _bestEffort(socket?.close());
    await _closePeer();
    final server = _server;
    _server = null;
    await _bestEffort(server?.close());
    final stream = _stream;
    _stream = null;
    if (_rendererReady) {
      try {
        _renderer.srcObject = null;
      } catch (_) {
        // The renderer may already be disposed.
      }
    }
    if (stream != null) await _releaseStream(stream);
    await _bestEffort(WakelockPlus.disable());
  }

  Future<void> _exit() async {
    await _stopHosting();
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _bestEffort(Future<void>? work) async {
    if (work == null) return;
    try {
      await work;
    } catch (_) {
      // Cleanup is best effort.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    final socket = _socket;
    _socket = null;
    unawaited(_bestEffort(socket?.close()));
    final peer = _peer;
    _peer = null;
    unawaited(_bestEffort(peer?.dispose()));
    final server = _server;
    _server = null;
    unawaited(_bestEffort(server?.close()));
    final stream = _stream;
    _stream = null;
    if (stream != null) {
      for (final track in stream.getTracks()) {
        unawaited(_bestEffort(track.stop()));
      }
      unawaited(_bestEffort(stream.dispose()));
    }
    unawaited(_bestEffort(WakelockPlus.disable()));
    if (_rendererReady) unawaited(_bestEffort(_renderer.dispose()));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.ink,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        leading: IconButton(
          onPressed: _exit,
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
        ),
        title: const Text(
          'Share camera',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
        ),
      ),
      body: SafeArea(top: false, child: _body()),
    );
  }

  Widget _body() {
    if (_starting) return _loading();
    if (_error != null && _pairing == null) return _errorView(_error!);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      children: [
        _previewCard(),
        const SizedBox(height: 16),
        _statusRow(),
        if (_connectionError != null) ...[
          const SizedBox(height: 12),
          _connectionBanner(_connectionError!),
        ],
        const SizedBox(height: 18),
        _pairingCard(),
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _exit,
            style: FilledButton.styleFrom(
              backgroundColor: Colors.white.withValues(alpha: 0.12),
              foregroundColor: Colors.white,
            ),
            icon: const Icon(Icons.stop_circle_outlined),
            label: const Text('Stop sharing'),
          ),
        ),
        const SizedBox(height: 14),
        const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.lock_outline, size: 13, color: Colors.white54),
            SizedBox(width: 6),
            Flexible(
              child: Text(
                'Video goes directly between the two phones on your network.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white54, fontSize: 11),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _loading() {
    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 30,
            height: 30,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              color: AppColors.cyan,
            ),
          ),
          SizedBox(height: 16),
          Text(
            'Starting camera and pairing...',
            style: TextStyle(color: Colors.white70, fontSize: 13),
          ),
        ],
      ),
    );
  }

  Widget _errorView(String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.videocam_off_outlined,
                color: Colors.white70,
                size: 38,
              ),
              const SizedBox(height: 12),
              const Text(
                'Camera unavailable',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 12.5,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _start,
                icon: const Icon(Icons.refresh),
                label: const Text('Try again'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _previewCard() {
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: AspectRatio(
        aspectRatio: 4 / 3,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(
              color: AppColors.deep,
              child: RTCVideoView(
                _renderer,
                objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
              ),
            ),
            Positioned(
              left: 12,
              top: 12,
              child: _pill(
                'THIS PHONE',
                icon: Icons.videocam,
                color: AppColors.cyan,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statusRow() {
    final (label, color) = _streaming
        ? ('Streaming', AppColors.mint)
        : _viewerConnected
        ? ('Connecting viewer', AppColors.cyan)
        : ('Waiting for viewer', Colors.white70);
    return Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 8),
        Text(
          label,
          style: TextStyle(
            color: color,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        const Spacer(),
        Text(
          _pairing?.address ?? '',
          style: const TextStyle(color: Colors.white54, fontSize: 11),
        ),
      ],
    );
  }

  Widget _connectionBanner(String message) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.danger.withValues(alpha: 0.22),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.danger.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline, color: Colors.white, size: 17),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11.5,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _pairingCard() {
    final pairing = _pairing;
    if (pairing == null) {
      return const SizedBox.shrink();
    }
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(28),
      ),
      child: Column(
        children: [
          const Text(
            'Scan to connect',
            style: TextStyle(
              color: AppColors.ink,
              fontSize: 19,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Open AquaCam on the other phone and choose View camera.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.muted, fontSize: 11.5),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppColors.border),
            ),
            child: QrImageView(
              data: pairing.encode(),
              version: QrVersions.auto,
              size: 216,
              backgroundColor: Colors.white,
              eyeStyle: const QrEyeStyle(
                eyeShape: QrEyeShape.square,
                color: AppColors.ink,
              ),
              dataModuleStyle: const QrDataModuleStyle(
                dataModuleShape: QrDataModuleShape.square,
                color: AppColors.ink,
              ),
            ),
          ),
          const SizedBox(height: 14),
          SelectableText(
            pairing.address,
            style: const TextStyle(
              color: AppColors.ink,
              fontSize: 12,
              fontWeight: FontWeight.w700,
              fontFamily: 'monospace',
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Both phones must be on the same Wi-Fi or hotspot.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.muted, fontSize: 10.5),
          ),
        ],
      ),
    );
  }

  Widget _pill(String label, {required IconData icon, required Color color}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.48),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white24),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 9,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.6,
            ),
          ),
        ],
      ),
    );
  }
}
