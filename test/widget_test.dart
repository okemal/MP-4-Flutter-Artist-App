import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mp4_artist_app/artist_api.dart';
import 'package:mp4_artist_app/main.dart';

Future<void> _pumpApp(WidgetTester tester, ArtistApi api) async {
  await tester.binding.setSurfaceSize(const Size(900, 1700));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(ArtistStudioApp(api: api));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('renders header, Art Studio, and Chat Studio controls', (
    tester,
  ) async {
    final api = ArtistApi(
      client: MockClient((_) async => http.Response('{}', 200)),
    );
    await _pumpApp(tester, api);

    expect(find.text('Andy Warhol'), findsOneWidget);
    expect(find.text('Pop Art Studio'), findsOneWidget);
    expect(find.text('Art Studio'), findsOneWidget);
    expect(find.text('Chat Studio'), findsOneWidget);
    expect(find.byKey(const Key('artist-logo')), findsOneWidget);

    for (final key in [
      'settings-button',
      'prompt-input',
      'paint-button',
      'resolution-button',
      'colorize-button',
      'resolution-readout',
      'mic-button',
      'chat-input',
      'send-button',
    ]) {
      expect(
        find.byKey(Key(key)),
        findsOneWidget,
        reason: '$key should render',
      );
    }

    expect(find.text('Paint'), findsOneWidget);
    expect(find.text('Resolution'), findsOneWidget);
    expect(find.text('colorize'), findsOneWidget);
    expect(find.text('Send'), findsOneWidget);
    expect(find.text('Resolution: —'), findsOneWidget);
  });

  testWidgets('runtime settings dialog updates both backend URLs', (
    tester,
  ) async {
    final api = ArtistApi(
      client: MockClient((_) async => http.Response('{}', 200)),
    );
    await _pumpApp(tester, api);

    await tester.tap(find.byKey(const Key('settings-button')));
    await tester.pumpAndSettle();
    expect(find.text('Runtime Settings'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('settings-local-url')),
      ' http://192.168.50.10:8000/ ',
    );
    await tester.enterText(
      find.byKey(const Key('settings-cloud-url')),
      'http://34.118.54.20:9000/// ',
    );
    await tester.tap(find.byKey(const Key('settings-save-button')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('settings-button')));
    await tester.pumpAndSettle();
    final localField = tester.widget<TextField>(
      find.byKey(const Key('settings-local-url')),
    );
    final cloudField = tester.widget<TextField>(
      find.byKey(const Key('settings-cloud-url')),
    );
    expect(localField.controller?.text, 'http://192.168.50.10:8000');
    expect(cloudField.controller?.text, 'http://34.118.54.20:9000');
  });

  testWidgets(
    'disables Send and Paint while chat is in flight, then shows reply',
    (tester) async {
      final completer = Completer<http.Response>();
      String? requestBody;
      final api = ArtistApi(
        client: MockClient((request) async {
          requestBody = request.body;
          return completer.future;
        }),
      );
      await _pumpApp(tester, api);

      await tester.enterText(find.byKey(const Key('chat-input')), 'A soup can');
      await tester.tap(find.byKey(const Key('send-button')));
      await tester.pump();

      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('send-button')))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('paint-button')))
            .onPressed,
        isNull,
      );
      expect(requestBody, contains('A soup can'));

      completer.complete(
        http.Response(
          jsonEncode({'reply': 'Pop Art soup can prompt', 'model': 'qwen'}),
          200,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('A soup can'), findsOneWidget);
      expect(find.text('Pop Art soup can prompt'), findsWidgets);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('send-button')))
            .onPressed,
        isNotNull,
      );
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('paint-button')))
            .onPressed,
        isNotNull,
      );
    },
  );

  testWidgets(
    'assistant reply fills image prompt box and chat messages can be copied',
    (tester) async {
      final clipboardCalls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              clipboardCalls.add(call);
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      const reply = 'Bold silkscreen soup can prompt';
      final api = ArtistApi(
        client: MockClient(
          (_) async =>
              http.Response(jsonEncode({'reply': reply, 'model': 'qwen'}), 200),
        ),
      );
      await _pumpApp(tester, api);

      await tester.enterText(find.byKey(const Key('chat-input')), 'Soup can');
      await tester.tap(find.byKey(const Key('send-button')));
      await tester.pumpAndSettle();

      expect(find.text(reply), findsWidgets);
      final promptField = tester.widget<TextField>(
        find.byKey(const Key('prompt-input')),
      );
      expect(promptField.controller?.text, reply);

      await tester.tap(find.byKey(const Key('copy-message-1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(clipboardCalls, hasLength(1));
      expect(
        (clipboardCalls.first.arguments as Map<Object?, Object?>)['text'],
        reply,
      );
      expect(find.text('Message copied to clipboard.'), findsOneWidget);

      clipboardCalls.clear();
      await tester.tap(find.byKey(const Key('copy-message-0')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(clipboardCalls, hasLength(1));
      expect(
        (clipboardCalls.first.arguments as Map<Object?, Object?>)['text'],
        'Soup can',
      );
    },
  );

  testWidgets('shows SnackBar when chat request fails', (tester) async {
    final api = ArtistApi(
      client: MockClient(
        (_) async =>
            http.Response(jsonEncode({'detail': 'LLM is warming up'}), 503),
      ),
    );
    await _pumpApp(tester, api);

    await tester.enterText(find.byKey(const Key('chat-input')), 'Hello');
    await tester.tap(find.byKey(const Key('send-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.textContaining('LLM is warming up'), findsOneWidget);
    expect(find.text('Hello'), findsOneWidget);
  });

  testWidgets(
    'paint, Resolution, and colorize exercise local and cloud endpoints',
    (tester) async {
      final requests = <String>[];
      final pngBytes = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Z7xkAAAAASUVORK5CYII=',
      );
      final api = ArtistApi(
        client: MockClient((request) async {
          requests.add('${request.method} ${request.url.path}');
          if (request.url.path == '/api/images/generate') {
            return http.Response(
              jsonEncode({
                'image_url': '/generated/artwork_test.png',
                'filename': 'artwork_test.png',
                'prompt': 'Soup can',
                'seed': 42,
                'width': 1,
                'height': 1,
                'elapsed_seconds': 1.2,
              }),
              200,
            );
          }
          if (request.url.path == '/generated/artwork_test.png') {
            return http.Response.bytes(
              pngBytes,
              200,
              headers: {'content-type': 'image/png'},
            );
          }
          if (request.url.path == '/get/resolution') {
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
          }
          if (request.url.path == '/convert/grayscale') {
            return http.Response.bytes(
              pngBytes,
              200,
              headers: {
                'content-type': 'image/png',
                'x-image-resolution': '512x256',
              },
            );
          }
          return http.Response(jsonEncode({'detail': 'not found'}), 404);
        }),
      );
      await _pumpApp(tester, api);

      await tester.enterText(find.byKey(const Key('prompt-input')), 'Soup can');
      await tester.tap(find.byKey(const Key('paint-button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('art-image')), findsOneWidget);
      expect(requests, contains('POST /api/images/generate'));
      expect(requests, contains('GET /generated/artwork_test.png'));

      await tester.tap(find.byKey(const Key('resolution-button')));
      await tester.pumpAndSettle();
      expect(find.text('Resolution: 512x256 (PNG · RGB)'), findsOneWidget);

      await tester.tap(find.byKey(const Key('colorize-button')));
      await tester.pumpAndSettle();
      expect(requests, contains('POST /get/resolution'));
      expect(requests, contains('POST /convert/grayscale'));
      expect(find.text('Grayscale conversion applied.'), findsOneWidget);
    },
  );
}
