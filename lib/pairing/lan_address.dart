import 'dart:io';

class LanAddressCandidate {
  const LanAddressCandidate({
    required this.interfaceName,
    required this.address,
  });

  final String interfaceName;
  final String address;
}

Future<String?> findLanAddress() async {
  final interfaces = await NetworkInterface.list(
    type: InternetAddressType.IPv4,
    includeLoopback: false,
    includeLinkLocal: false,
  );
  return chooseLanAddress([
    for (final interface in interfaces)
      for (final address in interface.addresses)
        LanAddressCandidate(
          interfaceName: interface.name,
          address: address.address,
        ),
  ]);
}

String? chooseLanAddress(Iterable<LanAddressCandidate> candidates) {
  final usable = candidates.where((candidate) {
    final parts = candidate.address.split('.');
    if (parts.length != 4) return false;
    if (candidate.address.startsWith('127.') ||
        candidate.address.startsWith('169.254.')) {
      return false;
    }
    return parts.every((part) => int.tryParse(part) != null);
  }).toList();
  if (usable.isEmpty) return null;

  int score(LanAddressCandidate candidate) {
    final name = candidate.interfaceName.toLowerCase();
    final wireless =
        name.contains('wlan') ||
        name.contains('wifi') ||
        name.contains('ap') ||
        name.contains('en0');
    final hotspot = name.contains('ap') || name.contains('hotspot');
    final private = isPrivateIpv4(candidate.address);
    if (private && wireless && !hotspot) return 0;
    if (private && wireless) return 1;
    if (private) return 2;
    if (wireless) return 3;
    return 4;
  }

  usable.sort((a, b) => score(a).compareTo(score(b)));
  return usable.first.address;
}

bool isPrivateIpv4(String address) {
  final parts = address.split('.').map(int.tryParse).toList();
  if (parts.length != 4 || parts.any((part) => part == null)) return false;
  final first = parts[0]!;
  final second = parts[1]!;
  if (first == 10) return true;
  if (first == 192 && second == 168) return true;
  if (first == 172 && second >= 16 && second <= 31) return true;
  return false;
}
