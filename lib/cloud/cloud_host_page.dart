import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../app_theme.dart';
import '../webrtc/ice.dart';
import 'camera_access.dart';
import 'camera_access_store.dart';
import 'cloud_camera_room.dart';
import '../host/host_page.dart';

class CloudHostPage extends StatefulWidget {
  const CloudHostPage({super.key});

  @override
  State<CloudHostPage> createState() => _CloudHostPageState();
}

class _CloudHostPageState extends State<CloudHostPage> {
  final RTCVideoRenderer _renderer = RTCVideoRenderer();
  final CameraAccessStore _store = CameraAccessStore();
  final TextEditingController _tankController = TextEditingController();
  final TextEditingController _keyController = TextEditingController();
  final String _hostId = createCameraKey();
  MediaStream? _stream;
  RTCPeerConnection? _peer;
  CloudCameraRoom? _room;
  CloudCameraSession? _session;
  StreamSubscription<CloudCameraSession?>? _activeSubscription;
  Timer? _heartbeatTimer;
  CameraAccess? _access;
  CameraRelay _relay = const CameraRelay();
  String? _error;
  String? _appliedAnswer;
  bool _loadingSetup = true;
  bool _editingSetup = false;
  bool _rendererReady = false;
  bool _starting = false;
  bool _viewerConnected = false;
  bool _peerConnected = false;
  bool _handlingReplaced = false;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadSetup());
  }

  Future<void> _loadSetup() async {
    final access = await _store.read();
    if (!mounted) return;
    setState(() {
      _access = access;
      _relay = access?.relay ?? const CameraRelay();
      _loadingSetup = false;
      if (access != null) {
        _tankController.text = access.tankId;
        _keyController.text = access.cameraKey;
      }
    });
  }

  Future<void> _pasteSetupCode() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) {
      setState(() => _error = 'The clipboard is empty.');
      return;
    }
    try {
      final access = CameraAccess.decodeSetupCode(text);
      setState(() {
        _tankController.text = access.tankId;
        _keyController.text = access.cameraKey;
        _relay = access.relay;
        _error = null;
      });
    } catch (error) {
      setState(() {
        _error = error is FormatException
            ? error.message
            : 'That setup code could not be read.';
      });
    }
  }

  Future<void> _saveSetup() async {
    try {
      final access = CameraAccess(
        tankId: _tankController.text,
        cameraKey: _keyController.text,
        relay: _relay,
      );
      await _store.save(access);
      if (!mounted) return;
      setState(() {
        _access = access;
        _editingSetup = false;
        _error = null;
      });
    } on FormatException catch (error) {
      setState(() => _error = error.message);
    } catch (_) {
      setState(() => _error = 'Could not save the camera setup.');
    }
  }

  void _editSetup() {
    final access = _access;
    setState(() {
      _editingSetup = true;
      _error = null;
      if (access != null) {
        _tankController.text = access.tankId;
        _keyController.text = access.cameraKey;
      }
    });
  }

  Future<void> _startStreaming() async {
    final access = _access;
    if (access == null || _starting || _session != null) return;
    setState(() {
      _starting = true;
      _error = null;
    });
    try {
      await ensureCameraUserSignedIn();
      final room = _room ??= CloudCameraRoom(roomId: access.roomId);
      await _openCamera();
      final now = DateTime.now().millisecondsSinceEpoch;
      final session = CloudCameraSession(
        sessionId: createCameraKey(),
        hostId: _hostId,
        hostName: 'AquaCam camera',
        startedAt: now,
        heartbeatAt: now,
      );
      var claim = await room.claim(session);
      if (!claim.claimed) {
        final active = claim.active;
        if (!mounted) return;
        final override = await _askOverride(active);
        if (override != true) {
          await _releaseCamera();
          if (mounted) setState(() => _starting = false);
          return;
        }
        claim = await room.claim(
          session,
          override: true,
          replaceSessionId: active?.sessionId,
        );
        if (!claim.claimed) {
          throw StateError(
            'The other camera changed while you were deciding. Try again.',
          );
        }
      }
      _session = session;
      _listenToSession(room, session.sessionId);
      await _negotiate(room, session.sessionId);
      _heartbeatTimer = Timer.periodic(const Duration(seconds: 5), (_) {
        unawaited(_heartbeat(room, session.sessionId));
      });
      if (mounted) setState(() => _starting = false);
    } catch (error) {
      await _stopStreaming();
      if (!mounted) return;
      setState(() {
        _starting = false;
        _error = _startErrorMessage(error);
      });
    }
  }

  String _startErrorMessage(Object error) {
    if (error is PlatformException) {
      final code = error.code.toLowerCase();
      if (code.contains('permission') ||
          code.contains('access') ||
          code.contains('camera')) {
        return 'Camera access is required. Allow it in Android Settings and '
            'try again.';
      }
    }
    if (error is FirebaseException) {
      if (error.code == 'permission-denied') {
        return 'Firebase denied the camera room. Add the cameraRooms rules in '
            'the Firebase console.';
      }
      return error.message ?? 'Firebase could not start the camera session.';
    }
    if (error is StateError) return error.message;
    return 'Could not start the livestream. Close other camera apps and try '
        'again.';
  }

  Future<bool?> _askOverride(CloudCameraSession? active) {
    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Camera already live'),
        content: Text(
          '${active?.hostName ?? 'Another phone'} is already streaming this '
          'camera. Start this one and stop the other stream?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Override stream'),
          ),
        ],
      ),
    );
  }

  Future<void> _openCamera() async {
    if (!_rendererReady) {
      await _renderer.initialize();
      _rendererReady = true;
    }
    if (_stream != null) return;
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

  Future<void> _negotiate(CloudCameraRoom room, String sessionId) async {
    final peer = await createPeerConnection(
      peerConfigurationWith(_access!.relay.iceServers),
    );
    _peer = peer;
    peer.onConnectionState = (state) {
      if (!mounted) return;
      final connected =
          state == RTCPeerConnectionState.RTCPeerConnectionStateConnected;
      final failed =
          state == RTCPeerConnectionState.RTCPeerConnectionStateFailed;
      setState(() {
        _peerConnected = connected;
        if (failed) {
          _error = 'The video connection failed. Stop and start again.';
        }
      });
    };
    final stream = _stream;
    if (stream == null) throw StateError('The camera is not ready.');
    for (final track in stream.getVideoTracks()) {
      await peer.addTrack(track, stream);
    }
    final offer = await peer.createOffer();
    await peer.setLocalDescription(offer);
    final complete = await waitForIce(peer);
    final published = await room.publishOffer(sessionId, complete.sdp!);
    if (!published) {
      throw StateError('Another phone took over this camera.');
    }
  }

  void _listenToSession(CloudCameraRoom room, String sessionId) {
    unawaited(_activeSubscription?.cancel());
    _activeSubscription = room.watchActive().listen((active) {
      if (_disposed) return;
      if (active == null || active.sessionId != sessionId) {
        unawaited(_handleReplaced());
        return;
      }
      final answer = active.answer;
      if (answer != null) {
        if (mounted && !_viewerConnected) {
          setState(() => _viewerConnected = true);
        }
        unawaited(_applyAnswer(answer));
      }
    });
  }

  Future<void> _applyAnswer(String answer) async {
    if (_appliedAnswer == answer) return;
    _appliedAnswer = answer;
    final peer = _peer;
    if (peer == null) return;
    try {
      await peer.setRemoteDescription(RTCSessionDescription(answer, 'answer'));
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'The viewer sent an invalid response. Stop and start again.';
        });
      }
    }
  }

  Future<void> _heartbeat(CloudCameraRoom room, String sessionId) async {
    try {
      final alive = await room.heartbeat(sessionId);
      if (!alive) await _handleReplaced();
    } catch (_) {
      // A transient network error should not stop the local stream.
    }
  }

  Future<void> _handleReplaced() async {
    if (_handlingReplaced || _session == null) return;
    _handlingReplaced = true;
    await _stopStreaming();
    if (mounted) {
      setState(() {
        _error = 'Another phone took over this camera.';
      });
    }
    _handlingReplaced = false;
  }

  Future<void> _stopStreaming() async {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    final subscription = _activeSubscription;
    _activeSubscription = null;
    await subscription?.cancel();
    final session = _session;
    _session = null;
    _appliedAnswer = null;
    _viewerConnected = false;
    _peerConnected = false;
    if (session != null && _room != null) {
      try {
        await _room!.stop(session.sessionId);
      } catch (_) {
        // The session may already have been replaced.
      }
    }
    await _closePeer();
    await _releaseCamera();
  }

  Future<void> _closePeer() async {
    final peer = _peer;
    _peer = null;
    if (peer == null) return;
    try {
      await peer.close();
    } catch (_) {}
    try {
      await peer.dispose();
    } catch (_) {}
  }

  Future<void> _releaseStream(MediaStream stream) async {
    for (final track in stream.getTracks()) {
      try {
        await track.stop();
      } catch (_) {}
    }
    try {
      await stream.dispose();
    } catch (_) {}
  }

  Future<void> _releaseCamera() async {
    final stream = _stream;
    _stream = null;
    if (_rendererReady) {
      try {
        _renderer.srcObject = null;
      } catch (_) {}
    }
    if (stream != null) await _releaseStream(stream);
  }

  Future<void> _stopPressed() async {
    await _stopStreaming();
    if (mounted) setState(() {});
  }

  Future<void> _exit() async {
    await _stopStreaming();
    if (mounted) Navigator.of(context).pop();
  }

  void _openLanFallback() {
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const HostPage()));
  }

  @override
  void dispose() {
    _disposed = true;
    _heartbeatTimer?.cancel();
    unawaited(_activeSubscription?.cancel());
    final session = _session;
    if (session != null) unawaited(_room?.stop(session.sessionId));
    final peer = _peer;
    if (peer != null) unawaited(peer.dispose());
    final stream = _stream;
    if (stream != null) {
      for (final track in stream.getTracks()) {
        unawaited(track.stop());
      }
      unawaited(stream.dispose());
    }
    if (_rendererReady) unawaited(_renderer.dispose());
    _tankController.dispose();
    _keyController.dispose();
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
    if (_loadingSetup) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.cyan),
      );
    }
    if (_access == null || _editingSetup) return _setupView();
    return _hostView();
  }

  Widget _setupView() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      children: [
        const Text(
          'Connect this camera',
          style: TextStyle(
            color: Colors.white,
            fontSize: 26,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.6,
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'In AquaSmart, open Remote camera setup, then copy its setup code. '
          'Paste it here once; this phone remembers it.',
          style: TextStyle(color: Colors.white70, fontSize: 12.5, height: 1.5),
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _tankController,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            labelText: 'Tank ID',
            hintText: 'Paste the UID from AquaSmart',
            filled: true,
            fillColor: Colors.white10,
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _keyController,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            labelText: 'Camera key',
            hintText: 'Paste the key from AquaSmart',
            filled: true,
            fillColor: Colors.white10,
          ),
        ),
        const SizedBox(height: 14),
        OutlinedButton.icon(
          onPressed: _pasteSetupCode,
          style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
          icon: const Icon(Icons.content_paste, size: 18),
          label: const Text('Paste setup code'),
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: _saveSetup,
          icon: const Icon(Icons.check),
          label: const Text('Save camera setup'),
        ),
        if (_access != null) ...[
          const SizedBox(height: 6),
          TextButton(
            onPressed: () => setState(() => _editingSetup = false),
            child: const Text('Cancel'),
          ),
        ],
        const SizedBox(height: 10),
        TextButton.icon(
          onPressed: _openLanFallback,
          style: TextButton.styleFrom(foregroundColor: Colors.white54),
          icon: const Icon(Icons.qr_code_2, size: 17),
          label: const Text('Use the same Wi-Fi QR instead'),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          _errorBanner(_error!),
        ],
      ],
    );
  }

  Widget _hostView() {
    final access = _access!;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: AspectRatio(
            aspectRatio: 4 / 3,
            child: ColoredBox(
              color: AppColors.deep,
              child: _rendererReady
                  ? RTCVideoView(
                      _renderer,
                      objectFit:
                          RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                    )
                  : const Center(
                      child: Icon(
                        Icons.videocam_outlined,
                        color: Colors.white54,
                        size: 40,
                      ),
                    ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        _statusRow(),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Paired with AquaSmart',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                'Tank ${_shortId(access.tankId)} - Room ${access.fingerprint}',
                style: const TextStyle(
                  color: Colors.white60,
                  fontSize: 11.5,
                  fontFamily: 'monospace',
                ),
              ),
              const SizedBox(height: 2),
              Text(
                access.relay.isConfigured
                    ? 'Camera key and TURN relay saved on this phone.'
                    : 'Camera key saved. Relay not set: STUN only.',
                style: TextStyle(
                  color: access.relay.isConfigured
                      ? AppColors.mint
                      : Colors.white60,
                  fontSize: 11.5,
                ),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: _session == null ? _editSetup : null,
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.cyan,
                  padding: EdgeInsets.zero,
                ),
                child: const Text('Change camera setup'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _starting
                ? null
                : _session == null
                ? _startStreaming
                : _stopPressed,
            style: FilledButton.styleFrom(
              backgroundColor: _session == null
                  ? AppColors.teal
                  : Colors.white12,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 15),
            ),
            icon: _starting
                ? const SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Icon(
                    _session == null
                        ? Icons.play_circle_outline
                        : Icons.stop_circle_outlined,
                  ),
            label: Text(
              _starting
                  ? 'Starting livestream...'
                  : _session == null
                  ? 'Start livestream'
                  : 'Stop livestream',
            ),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          _errorBanner(_error!),
        ],
        const SizedBox(height: 16),
        const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.lock_outline, size: 13, color: Colors.white54),
            SizedBox(width: 6),
            Flexible(
              child: Text(
                'Video goes directly between phones. STUN only: some mobile '
                'networks may block it.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white54, fontSize: 10.5),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _statusRow() {
    final (label, color) = _starting
        ? ('Starting camera', AppColors.cyan)
        : _peerConnected
        ? ('Streaming to AquaSmart', AppColors.mint)
        : _viewerConnected
        ? ('Viewer connected', AppColors.cyan)
        : _session != null
        ? ('Waiting for AquaSmart', Colors.white70)
        : ('Camera idle', Colors.white54);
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
      ],
    );
  }

  Widget _errorBanner(String message) {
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

  String _shortId(String value) {
    if (value.length <= 12) return value;
    return '...${value.substring(value.length - 10)}';
  }
}
