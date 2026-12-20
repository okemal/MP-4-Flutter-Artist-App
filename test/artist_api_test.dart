import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mp4_artist_app/artist_api.dart';

void main() {
  group('ArtistApi helpers', () {
    test('normalizeBaseUrl trims whitespace and trailing slashes', () {
      expect(
        ArtistApi.normalizeBaseUrl('  http://192.168.1.5:8000/// '),
        'http://192.168.1.5:8000',
      );
    });

    test('capHistory keeps only the latest 40 messages', () {
      final messages = List.generate(
        45,
        (index) => ChatMessage(
          role: index.isEven ? 'user' : 'assistant',
          content: 'msg $index',
        ),
      );
      final capped = ArtistApi.capHistory(messages);

      expect(ArtistApi.maxHistoryMessages, 40);
      expect(capped, hasLength(40));
      expect(capped.first['content'], 'msg 5');
      expect(capped.last['content'], 'msg 44');
      expect(capped.first['role'], 'assistant');
    });

    test('timeouts cover model boot/completion and sd-cli generation', () {
      expect(ArtistApi.chatTimeout.inSeconds, greaterThanOrEqualTo(180));
      expect(ArtistApi.paintTimeout.inSeconds, greaterThanOrEqualTo(210));
    });
  });

  group('ArtistApi requests', () {
    test('chat posts capped history and returns reply', () async {
      late Map<String, dynamic> sentBody;
      final api = ArtistApi(
        client: MockClient((request) async {
          expect(request.method, 'POST');
          expect(request.url.toString(), 'http://local.test:8000/api/chat');
          sentBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({'reply': 'Pop!', 'model': 'qwen'}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );

      final messages = List.generate(
        45,
        (index) => ChatMessage(
          role: index.isEven ? 'user' : 'assistant',
          content: 'msg $index',
        ),
      );
      final reply = await api.chat(
        baseUrl: 'http://local.test:8000/',
        messages: messages,
      );

      expect(reply, 'Pop!');
      final sentMessages = sentBody['messages'] as List<dynamic>;
      expect(sentMessages, hasLength(40));
      expect((sentMessages.first as Map<String, dynamic>)['content'], 'msg 5');
      expect((sentMessages.last as Map<String, dynamic>)['content'], 'msg 44');
    });

    test(
      'generateImage and fetchImage parse contract and combine base URL',
      () async {
        final api = ArtistApi(
          client: MockClient((request) async {
            if (request.url.path == '/api/images/generate') {
              final body = jsonDecode(request.body) as Map<String, dynamic>;
              expect(body['prompt'], 'Soup can');
              expect(body['seed'], isNull);
              expect(body['avoid_seed'], isNull);
              return http.Response(
                jsonEncode({
                  'image_url': '/generated/artwork_test.png',
                  'filename': 'artwork_test.png',
                  'prompt': 'Soup can',
                  'seed': 123,
                  'width': 1024,
                  'height': 1024,
                  'elapsed_seconds': 9.5,
                }),
                200,
              );
            }
            if (request.url.path == '/generated/artwork_test.png') {
              return http.Response.bytes(
                Uint8List.fromList([137, 80, 78, 71]),
                200,
              );
            }
            return http.Response('not found', 404);
          }),
        );

        final generated = await api.generateImage(
          baseUrl: 'http://local.test:8000',
          prompt: 'Soup can',
        );
        expect(generated.imageUrl, '/generated/artwork_test.png');
        expect(generated.width, 1024);
        expect(generated.seed, 123);

        final bytes = await api.fetchImage(
          baseUrl: 'http://local.test:8000',
          imageUrl: generated.imageUrl,
        );
        expect(bytes.toList(), [137, 80, 78, 71]);
      },
    );

    test(
      'getResolution sends multipart image field and parses metadata',
      () async {
        final api = ArtistApi(
          client: MockClient((request) async {
            expect(request.method, 'POST');
            expect(
              request.url.toString(),
              'http://cloud.test:8000/get/resolution',
            );
            expect(
              request.headers['content-type'],
              startsWith('multipart/form-data; boundary='),
            );
            expect(request.body, contains('name="image"'));
            return http.Response(
              jsonEncode({
                'width': 512,
                'height': 256,
                'resolution': '512x256',
                'format': 'PNG',
                'mode': 'RGB',
              }),
              200,
            );
          }),
        );

        final result = await api.getResolution(
          baseUrl: 'http://cloud.test:8000/',
          imageBytes: Uint8List.fromList([1, 2, 3]),
        );
        expect(result.summary, '512x256 (PNG · RGB)');
      },
    );

    test(
      'convertToGrayscale returns PNG bytes and errors surface detail',
      () async {
        final api = ArtistApi(
          client: MockClient((request) async {
            if (request.url.path == '/convert/grayscale') {
              return http.Response.bytes(
                Uint8List.fromList([1, 2, 3, 4]),
                200,
                headers: {
                  'content-type': 'image/png',
                  'x-image-resolution': '512x256',
                },
              );
            }
            return http.Response(jsonEncode({'detail': 'Invalid image'}), 400);
          }),
        );

        final bytes = await api.convertToGrayscale(
          baseUrl: 'http://cloud.test:8000',
          imageBytes: Uint8List.fromList([9]),
        );
        expect(bytes.toList(), [1, 2, 3, 4]);

        await expectLater(
          api.getResolution(
            baseUrl: 'http://cloud.test:8000',
            imageBytes: Uint8List.fromList([9]),
          ),
          throwsA(
            isA<ApiException>().having(
              (error) => error.message,
              'message',
              contains('Invalid image'),
            ),
          ),
        );
      },
    );
  });
}
