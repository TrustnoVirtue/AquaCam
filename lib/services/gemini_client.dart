import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

class GeminiException implements Exception {
  const GeminiException(this.message);

  final String message;

  @override
  String toString() => message;
}

const String fishSystemInstruction =
    'You are AquaCam, a careful aquarium observer. Describe only what is '
    'visible in the supplied photo. Never invent fish, symptoms or water '
    'chemistry. Be honest about blur, glare and uncertainty.';

const String fishPrompt = '''
Analyze this single photo from an aquarium camera.

Report these short sections:
1. Fish visible: how many, their approximate size, colour and body shape. Name a species only when it is distinctive; otherwise say "species uncertain".
2. Behaviour and health: activity level and any clearly visible signs such as surface gasping, clamped fins, unusual spots, lesions or buoyancy problems. Write "none visible" when the photo does not show them.
3. Water and tank: clarity, algae tint, bubbles, reflections or visible equipment.
4. Recommended actions: at most three short actions based only on what is visible. If the photo is dark, blurry, obstructed or empty, say so and ask for a clearer view.

Do not diagnose disease with certainty. Do not comment on sensors or temperature because no sensor data is supplied. Keep the whole answer under 160 words.
''';

class GeminiClient {
  GeminiClient({
    http.Client? client,
    this.timeout = const Duration(seconds: 30),
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null;

  static const String defaultModel = 'gemini-3.5-flash-lite';
  static const String _host = 'generativelanguage.googleapis.com';

  final http.Client _client;
  final bool _ownsClient;
  final Duration timeout;

  Future<String> analyzeFish(
    Uint8List imageBytes, {
    required String apiKey,
    required String mimeType,
    String model = defaultModel,
  }) async {
    final key = apiKey.trim();
    if (key.isEmpty) {
      throw const GeminiException('Add a Gemini API key first.');
    }
    if (imageBytes.isEmpty) {
      throw const GeminiException('The camera photo was empty.');
    }
    final normalizedModel = model.trim();
    if (normalizedModel.isEmpty ||
        !RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(normalizedModel)) {
      throw const GeminiException('Enter a valid Gemini model ID.');
    }
    final uri = Uri.https(
      _host,
      '/v1beta/models/$normalizedModel:generateContent',
    );
    try {
      final response = await _client
          .post(
            uri,
            headers: {
              'x-goog-api-key': key,
              'content-type': 'application/json',
            },
            body: jsonEncode({
              'systemInstruction': {
                'parts': [
                  {'text': fishSystemInstruction},
                ],
              },
              'contents': [
                {
                  'role': 'user',
                  'parts': [
                    {
                      'inline_data': {
                        'mime_type': mimeType,
                        'data': base64Encode(imageBytes),
                      },
                    },
                    {'text': fishPrompt},
                  ],
                },
              ],
              'generationConfig': {'maxOutputTokens': 600, 'temperature': 0.3},
            }),
          )
          .timeout(timeout);
      if (response.statusCode != 200) {
        throw GeminiException(_httpErrorMessage(response.body));
      }
      final text = _textFromPayload(response.body);
      if (text.trim().isEmpty) {
        throw const GeminiException('Gemini returned an empty response.');
      }
      return text.trim();
    } on TimeoutException {
      throw const GeminiException('Gemini timed out. Try again.');
    } on SocketException {
      throw const GeminiException('No internet connection.');
    } on http.ClientException {
      throw const GeminiException('Could not reach Gemini.');
    }
  }

  void dispose() {
    if (_ownsClient) _client.close();
  }

  String _textFromPayload(String payload) {
    final decoded = jsonDecode(payload);
    if (decoded is! Map) return '';
    final feedback = decoded['promptFeedback'];
    if (feedback is Map && feedback['blockReason'] != null) {
      throw GeminiException(
        'The photo was blocked by Gemini (${feedback['blockReason']}).',
      );
    }
    final candidates = decoded['candidates'];
    if (candidates is! List || candidates.isEmpty) return '';
    final first = candidates.first;
    if (first is! Map) return '';
    final content = first['content'];
    if (content is! Map) return '';
    final parts = content['parts'];
    if (parts is! List) return '';
    final buffer = StringBuffer();
    for (final part in parts) {
      if (part is! Map || part['thought'] == true) continue;
      final text = part['text'];
      if (text is String) buffer.write(text);
    }
    return buffer.toString();
  }

  String _httpErrorMessage(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['error'] is Map) {
        final message = (decoded['error'] as Map)['message'];
        if (message is String && message.trim().isNotEmpty) {
          return message.trim();
        }
      }
    } catch (_) {
      // Fall through to a generic message.
    }
    return 'Gemini request failed.';
  }
}
