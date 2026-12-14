import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../app_theme.dart';
import '../media/captured_frame.dart';
import '../media/remote_media.dart';
import '../pairing/pairing_payload.dart';
import '../services/gemini_client.dart';
import '../services/gemini_key_store.dart';
import '../webrtc/ice.dart';
import '../webrtc/signal_message.dart';

class ViewerPage extends StatefulWidget {
  const ViewerPage({super.key, required this.payload});

  final PairingPayload payload;

  @override
  State<ViewerPage> createState() => _ViewerPageState();
}

class _ViewerPageState extends State<ViewerPage> {
  final RTCVideoRenderer _renderer = RTCVideoRenderer();
  final GeminiKeyStore _keyStore = SecureGeminiKeyStore();
  final GeminiClient _gemini = GeminiClient();
  MediaStream? _remoteStream;
  RTCPeerConnection? _peer;
  WebSocket? _socket;
  String? _error;
  String? _lastAnalysis;
  bool _rendererReady = false;
  bool _connected = false;
  bool _busy = false;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_connect());
  }

  Future<void> _connect() async {
    if (mounted) setState(() => _error = null);
    try {
      if (!_rendererReady) {
        await _renderer.initialize();
        _rendererReady = true;
      }
      final socket = await WebSocket.connect(widget.payload.endpoint.toString())
          .timeout(const Duration(seconds: 8));
      if (_disposed) {
        await _bestEffort(socket.close());
        return;
      }
      _socket = socket;
      socket.listen(
        (data) => unawaited(_onSignal(data)),
        onDone: () => _onSocketDone(socket),
        onError: (_) => _onSocketDone(socket),
        cancelOnError: true,
      );
      if (mounted) setState(() {});
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = _connectionErrorMessage(error));
    }
  }

  String _connectionErrorMessage(Object error) {
    if (error is TimeoutException) {
      return 'Timed out connecting to the camera phone.';
    }
    if (error is SocketException || error is WebSocketException) {
      return 'Could not reach the camera phone. Check that both phones are '
          'on the same Wi-Fi and the host is still sharing.';
    }
    return 'Could not connect to the camera phone. Scan the code again.';
  }

  Future<void> _onSignal(dynamic data) async {
    if (data is! String) return;
    final message = SignalMessage.tryDecode(data);
    if (message == null) return;
    if (message.type == SignalType.offer && message.sdp != null) {
      await _handleOffer(message.sdp!);
    } else if (message.type == SignalType.bye) {
      final socket = _socket;
      _socket = null;
      await _bestEffort(socket?.close());
      _clearRemoteVideo();
      if (mounted) {
        setState(() {
          _connected = false;
          _error = 'The camera phone stopped sharing.';
        });
      }
    }
  }

  Future<void> _handleOffer(String sdp) async {
    if (_peer != null) return;
    try {
      final peer = await createPeerConnection(peerConfiguration);
      if (_disposed) {
        await peer.dispose();
        return;
      }
      _peer = peer;
      peer.onTrack = (event) => unawaited(_attachTrack(event));
      peer.onConnectionState = (state) {
        if (!mounted) return;
        if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
          setState(() {
            _connected = true;
            _error = null;
          });
        } else if (state ==
                RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
            state ==
                RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
          final failed =
              state == RTCPeerConnectionState.RTCPeerConnectionStateFailed;
          if (failed) _clearRemoteVideo();
          setState(() {
            _connected = false;
            if (failed) _error = 'The video connection was lost.';
          });
          if (failed) unawaited(_bestEffort(_socket?.close()));
        }
      };
      await peer.setRemoteDescription(RTCSessionDescription(sdp, 'offer'));
      final answer = await peer.createAnswer();
      await peer.setLocalDescription(answer);
      final complete = await waitForIce(peer);
      _socket?.add(SignalMessage.answer(complete.sdp!).encode());
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error =
            'Could not start the video. Ask the host phone to show the '
            'pairing code again.';
      });
    }
  }

  Future<void> _attachTrack(RTCTrackEvent event) async {
    MediaStream? stream = event.streams.isEmpty ? null : event.streams.first;
    if (stream == null) {
      stream = await createLocalMediaStream('remote-camera');
      await stream.addTrack(event.track);
    }
    if (_disposed) return;
    _remoteStream = stream;
    _renderer.srcObject = stream;
    if (mounted) setState(() {});
  }

  void _onSocketDone(WebSocket socket) {
    if (_socket != socket) return;
    _socket = null;
    unawaited(_closePeer());
    _clearRemoteVideo();
    if (mounted && !_disposed) {
      setState(() {
        _connected = false;
        _error ??= 'The camera phone disconnected.';
      });
    }
  }

  void _clearRemoteVideo() {
    _remoteStream = null;
    if (!_rendererReady) return;
    try {
      _renderer.srcObject = null;
    } catch (_) {
      // The renderer may already be disposed.
    }
  }

  Future<void> _closePeer() async {
    final peer = _peer;
    _peer = null;
    if (peer == null) return;
    await _bestEffort(peer.close());
    await _bestEffort(peer.dispose());
  }

  Future<void> _closeConnection() async {
    final socket = _socket;
    _socket = null;
    await _bestEffort(socket?.close());
    await _closePeer();
    _clearRemoteVideo();
  }

  Future<void> _retry() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _connected = false;
      _error = null;
    });
    await _closeConnection();
    await _connect();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _exit() async {
    await _closeConnection();
    if (mounted) Navigator.of(context).pop();
  }

  Future<CapturedFrame> _capture() => captureRemoteFrame(_remoteStream);

  Future<void> _takePhoto() async {
    if (_busy || !_connected) return;
    setState(() => _busy = true);
    try {
      final frame = await _capture();
      await saveCapturedFrame(frame);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Photo saved to your gallery.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(gallerySaveErrorMessage(error))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _analyze() async {
    if (_busy || !_connected) return;
    setState(() => _busy = true);
    try {
      final frame = await _capture();
      var key = await _keyStore.read();
      if (key == null) {
        key = await _askForKey();
        if (key == null) return;
      }
      final text = await _gemini.analyzeFish(
        frame.bytes,
        apiKey: key,
        mimeType: frame.mimeType,
      );
      if (!mounted) return;
      setState(() => _lastAnalysis = text);
      await _showAnalysis(text);
    } on GeminiException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error.message)));
    } on CapturedFrameException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error.message)));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Fish analysis failed. Try again.')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _askForKey() async {
    final controller = TextEditingController();
    final entered = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Gemini API key'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Analyze this camera photo with Gemini. The key stays on this '
              'phone.',
              style: TextStyle(fontSize: 13, height: 1.4),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: controller,
              autofocus: true,
              obscureText: true,
              decoration: const InputDecoration(
                hintText: 'AIza...',
                labelText: 'API key',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (entered == null || entered.isEmpty) return null;
    await _keyStore.write(entered);
    return entered;
  }

  Future<void> _showAnalysis(String text) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.border,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                const Row(
                  children: [
                    Icon(Icons.auto_awesome, size: 19, color: AppColors.teal),
                    SizedBox(width: 8),
                    Text(
                      'Fish analysis',
                      style: TextStyle(
                        color: AppColors.ink,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Spacer(),
                    _GeminiChip(),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  text,
                  style: const TextStyle(
                    color: AppColors.ink,
                    fontSize: 14,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 14),
                const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.lock_outline,
                      size: 14,
                      color: AppColors.success,
                    ),
                    SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Only the analyzed photo was sent to Gemini. The live '
                        'video stays between the two phones.',
                        style: TextStyle(
                          color: AppColors.muted,
                          fontSize: 10.5,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                const Text(
                  'AI can be wrong. Check the fish and tank yourself.',
                  style: TextStyle(color: AppColors.muted, fontSize: 10.5),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () => Navigator.of(sheetContext).pop(),
                    child: const Text('Back to camera'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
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
    if (_rendererReady) unawaited(_bestEffort(_renderer.dispose()));
    _gemini.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (_remoteStream != null)
              RTCVideoView(
                _renderer,
                objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
              )
            else
              _placeholder(),
            Positioned(top: 0, left: 0, right: 0, child: _topBar()),
            if (_connected)
              Positioned(left: 0, right: 0, bottom: 0, child: _controls()),
          ],
        ),
      ),
    );
  }

  Widget _placeholder() {
    final error = _error;
    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: Colors.white12),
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
                  'Camera offline',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  error,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 12.5,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 18),
                FilledButton.icon(
                  onPressed: _retry,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Try again'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 30,
            height: 30,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              color: AppColors.cyan,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            _socket == null ? 'Connecting to camera...' : 'Starting video...',
            style: const TextStyle(color: Colors.white70, fontSize: 13),
          ),
        ],
      ),
    );
  }

  Widget _topBar() {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.black.withValues(alpha: 0.7), Colors.transparent],
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 16, 28),
          child: Row(
            children: [
              IconButton(
                onPressed: _exit,
                tooltip: 'Back',
                color: Colors.white,
                icon: const Icon(Icons.arrow_back),
              ),
              const SizedBox(width: 4),
              const Expanded(
                child: Text(
                  'Remote camera',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              _statusChip(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statusChip() {
    final (label, color) = _connected
        ? ('LIVE', AppColors.mint)
        : _error != null
        ? ('OFFLINE', AppColors.danger)
        : ('CONNECTING', AppColors.cyan);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white24),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 9,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.5,
            ),
          ),
        ],
      ),
    );
  }

  Widget _controls() {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.black.withValues(alpha: 0.9)],
        ),
      ),
      padding: const EdgeInsets.fromLTRB(16, 48, 16, 8),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_lastAnalysis != null) ...[
              OutlinedButton.icon(
                onPressed: () => _showAnalysis(_lastAnalysis!),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Colors.white38),
                  backgroundColor: Colors.black.withValues(alpha: 0.35),
                ),
                icon: const Icon(Icons.auto_awesome, size: 18),
                label: const Text('Last analysis'),
              ),
              const SizedBox(height: 8),
            ],
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _takePhoto,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      disabledForegroundColor: Colors.white38,
                      side: const BorderSide(color: Colors.white54),
                      backgroundColor: Colors.black.withValues(alpha: 0.4),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    icon: const Icon(Icons.photo_camera_outlined, size: 19),
                    label: const Text('Photo'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _busy ? null : _analyze,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.teal,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    icon: _busy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.auto_awesome, size: 18),
                    label: Text(_busy ? 'Working...' : 'Analyze'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            const Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.lock_outline, size: 12, color: Colors.white54),
                SizedBox(width: 5),
                Flexible(
                  child: Text(
                    'Video is peer-to-peer. Analyze sends one photo to Gemini.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white54, fontSize: 10.5),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _GeminiChip extends StatelessWidget {
  const _GeminiChip();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
      ),
      child: const Text(
        'GEMINI',
        style: TextStyle(
          color: AppColors.teal,
          fontSize: 8.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.4,
        ),
      ),
    );
  }
}
