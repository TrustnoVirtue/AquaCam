import 'package:flutter_test/flutter_test.dart';
import 'package:aquacam/webrtc/signal_message.dart';

void main() {
  test('offer and answer carry SDP', () {
    final offer = SignalMessage.decode(
      SignalMessage.offer('v=0 offer').encode(),
    );
    expect(offer.type, SignalType.offer);
    expect(offer.sdp, 'v=0 offer');

    final answer = SignalMessage.decode(
      SignalMessage.answer('v=0 answer').encode(),
    );
    expect(answer.type, SignalType.answer);
    expect(answer.sdp, 'v=0 answer');
  });

  test('bye has no SDP', () {
    final bye = SignalMessage.decode(SignalMessage.bye().encode());
    expect(bye.type, SignalType.bye);
    expect(bye.sdp, isNull);
  });

  test('malformed signaling messages are rejected', () {
    expect(SignalMessage.tryDecode('nope'), isNull);
    expect(SignalMessage.tryDecode('{"v":1,"type":"offer"}'), isNull);
    expect(SignalMessage.tryDecode('{"v":1,"type":"dance","sdp":"x"}'), isNull);
    expect(SignalMessage.tryDecode('{"v":9,"type":"offer","sdp":"x"}'), isNull);
  });
}
