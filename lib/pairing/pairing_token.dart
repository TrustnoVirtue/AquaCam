import 'dart:convert';
import 'dart:math';

String createPairingToken({Random? random}) {
  final source = random ?? Random.secure();
  final bytes = List<int>.generate(24, (_) => source.nextInt(256));
  return base64UrlEncode(bytes).replaceAll('=', '');
}
