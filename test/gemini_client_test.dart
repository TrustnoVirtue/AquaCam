import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:aquacam/services/gemini_client.dart';

void main() {
  test('analyzeFish sends the image inline and returns the text', () async {
    late http.Request request;
    final client = MockClient((incoming) async {
      request = incoming;
      return http.Response(
        jsonEncode({
          'candidates': [
            {
              'content': {
                'parts': [
                  {'text': 'One fish visible; water is clear.'},
                ],
              },
            },
          ],
        }),
        200,
      );
    });
    final gemini = GeminiClient(client: client);

    final text = await gemini.analyzeFish(
      Uint8List.fromList([1, 2, 3, 4]),
      apiKey: 'test-key',
      mimeType: 'image/png',
      model: 'gemini-test',
    );

    expect(text, 'One fish visible; water is clear.');
    expect(request.url.host, 'generativelanguage.googleapis.com');
    expect(request.url.path, '/v1beta/models/gemini-test:generateContent');
    expect(request.headers['x-goog-api-key'], 'test-key');
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    final parts = ((body['contents'] as List).first as Map)['parts'] as List;
    final inline = (parts.first as Map)['inline_data'] as Map;
    expect(inline['mime_type'], 'image/png');
    expect(inline['data'], base64Encode([1, 2, 3, 4]));
  });

  test('a missing key fails before any request', () async {
    var called = false;
    final gemini = GeminiClient(
      client: MockClient((_) async {
        called = true;
        return http.Response('{}', 200);
      }),
    );

    await expectLater(
      gemini.analyzeFish(
        Uint8List.fromList([1]),
        apiKey: '  ',
        mimeType: 'image/jpeg',
      ),
      throwsA(isA<GeminiException>()),
    );
    expect(called, isFalse);
  });

  test('HTTP errors use the Gemini message', () async {
    final gemini = GeminiClient(
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'error': {'message': 'API key not valid.'},
          }),
          400,
        ),
      ),
    );

    await expectLater(
      gemini.analyzeFish(
        Uint8List.fromList([1]),
        apiKey: 'bad-key',
        mimeType: 'image/jpeg',
      ),
      throwsA(
        isA<GeminiException>().having(
          (error) => error.message,
          'message',
          'API key not valid.',
        ),
      ),
    );
  });
}
