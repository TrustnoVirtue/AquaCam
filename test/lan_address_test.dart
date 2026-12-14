import 'package:flutter_test/flutter_test.dart';
import 'package:aquacam/pairing/lan_address.dart';

void main() {
  test('prefers private Wi-Fi addresses over mobile data', () {
    final chosen = chooseLanAddress(const [
      LanAddressCandidate(interfaceName: 'rmnet_data0', address: '10.44.2.8'),
      LanAddressCandidate(interfaceName: 'wlan0', address: '192.168.0.15'),
      LanAddressCandidate(interfaceName: 'dummy0', address: '203.0.113.9'),
    ]);

    expect(chosen, '192.168.0.15');
  });

  test('ignores loopback and link-local addresses', () {
    final chosen = chooseLanAddress(const [
      LanAddressCandidate(interfaceName: 'lo', address: '127.0.0.1'),
      LanAddressCandidate(interfaceName: 'wlan0', address: '169.254.10.2'),
    ]);

    expect(chosen, isNull);
  });

  test('recognizes private IPv4 ranges', () {
    expect(isPrivateIpv4('10.1.2.3'), isTrue);
    expect(isPrivateIpv4('192.168.4.5'), isTrue);
    expect(isPrivateIpv4('172.16.0.9'), isTrue);
    expect(isPrivateIpv4('172.31.255.1'), isTrue);
    expect(isPrivateIpv4('172.32.0.1'), isFalse);
    expect(isPrivateIpv4('8.8.8.8'), isFalse);
    expect(isPrivateIpv4('not-an-ip'), isFalse);
  });
}
