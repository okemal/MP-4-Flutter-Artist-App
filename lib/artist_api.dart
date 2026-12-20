import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// Error surfaced to the UI when a backend request fails.
class ApiException implements Exception {
  const ApiException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A single turn in the chat log sent to/from Backend 1.
class ChatMessage {
  const ChatMessage({required this.role, required this.content});

  final String role;
  final String content;

  Map<String, String> toJson() => {'role': role, 'content': content};
}

/// Metadata returned by Backend 1 POST /api/images/generate.
class GeneratedImage {
  const GeneratedImage({
    required this.imageUrl,
    required this.filename,
    required this.prompt,
    required this.seed,
    required this.width,
    required this.height,
    required this.elapsedSeconds,
  });

  factory GeneratedImage.fromJson(Map<String, dynamic> json) {
    return GeneratedImage(
      imageUrl: json['image_url'] as String? ?? '',
      filename: json['filename'] as String? ?? '',
      prompt: json['prompt'] as String? ?? '',
      seed: (json['seed'] as num?)?.toInt() ?? 0,
      width: (json['width'] as num?)?.toInt() ?? 0,
      height: (json['height'] as num?)?.toInt() ?? 0,
      elapsedSeconds: (json['elapsed_seconds'] as num?)?.toDouble() ?? 0,
    );
  }

  final String imageUrl;
  final String filename;
  final String prompt;
  final int seed;
  final int width;
  final int height;
  final double elapsedSeconds;
}

/// JSON payload returned by Backend 2 POST /get/resolution.
class CloudResolution {
  const CloudResolution({
    required this.width,
    required this.height,
    required this.resolution,
    required this.format,
    required this.mode,
  });

  factory CloudResolution.fromJson(Map<String, dynamic> json) {
    return CloudResolution(
      width: (json['width'] as num?)?.toInt() ?? 0,
      height: (json['height'] as num?)?.toInt() ?? 0,
      resolution: json['resolution'] as String? ?? '',
      format: json['format'] as String? ?? '',
      mode: json['mode'] as String? ?? '',
    );
  }

  final int width;
  final int height;
  final String resolution;
  final String format;
  final String mode;

  String get summary => '$resolution ($format · $mode)';
}

/// HTTP wrapper for Backend 1 (local AI) and Backend 2 (cloud image tools).
class ArtistApi {
  ArtistApi({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  /// Chat can take 45s for llama-server boot + 120s completion.
  static const Duration chatTimeout = Duration(seconds: 200);

  /// Paint can take 5.3s LLM teardown + 180s sd-cli generation.
  static const Duration paintTimeout = Duration(seconds: 240);
  static const Duration imageFetchTimeout = Duration(seconds: 60);
  static const Duration cloudTimeout = Duration(seconds: 30);

  /// Backend 1 accepts at most 40 messages per chat request.
  static const int maxHistoryMessages = 40;

  void dispose() => _client.close();

  static String normalizeBaseUrl(String raw) =>
      raw.trim().replaceAll(RegExp(r'/+$'), '');

  static Uri _parseUri(String raw, String label) {
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw ApiException(
        'Invalid $label URL: "$raw". Use http://<host>:<port>.',
      );
    }
    return uri;
  }

  static Uri _endpoint(String baseUrl, String path) {
    return _parseUri('${normalizeBaseUrl(baseUrl)}$path', 'backend');
  }

  /// Keep only the latest [maxHistoryMessages] turns for outbound chat requests.
  static List<Map<String, String>> capHistory(List<ChatMessage> messages) {
    final start = messages.length > maxHistoryMessages
        ? messages.length - maxHistoryMessages
        : 0;
    return messages
        .sublist(start)
        .map((message) => message.toJson())
        .toList(growable: false);
  }

  Future<http.Response> _run(
    Future<http.Response> Function() send,
    Duration timeout,
    String action,
  ) async {
    try {
      return await send().timeout(timeout);
    } on TimeoutException {
      throw ApiException('$action timed out after ${timeout.inSeconds}s.');
    } on http.ClientException catch (error) {
      throw ApiException('$action failed: ${error.message}');
    } on SocketException catch (error) {
      throw ApiException('$action failed: ${error.message}');
    } on FormatException catch (error) {
      throw ApiException('$action failed: ${error.message}');
    }
  }

  Future<http.StreamedResponse> _sendMultipart(
    http.MultipartRequest request,
    String action,
  ) async {
    try {
      return await _client.send(request).timeout(cloudTimeout);
    } on TimeoutException {
      throw ApiException('$action timed out after ${cloudTimeout.inSeconds}s.');
    } on http.ClientException catch (error) {
      throw ApiException('$action failed: ${error.message}');
    } on SocketException catch (error) {
      throw ApiException('$action failed: ${error.message}');
    } on FormatException catch (error) {
      throw ApiException('$action failed: ${error.message}');
    }
  }

  static String _detailFromBody(http.Response response) {
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map<String, dynamic>) {
        final detail = decoded['detail'];
        if (detail is String && detail.isNotEmpty) {
          return detail;
        }
        if (detail != null) {
          return detail.toString();
        }
      }
    } on FormatException {
      // Fall back to the raw response body below.
    }
    final text = utf8.decode(response.bodyBytes, allowMalformed: true).trim();
    if (text.isNotEmpty) {
      return text.length > 300 ? '${text.substring(0, 300)}...' : text;
    }
    return response.reasonPhrase ?? 'request failed';
  }

  static http.Response _checked(http.Response response, String action) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(
        '$action failed (HTTP ${response.statusCode}): ${_detailFromBody(response)}',
      );
    }
    return response;
  }

  /// POST Backend 1 /api/chat with the latest 40 messages at most.
  Future<String> chat({
    required String baseUrl,
    required List<ChatMessage> messages,
  }) async {
    final uri = _endpoint(baseUrl, '/api/chat');
    final response = await _run(
      () => _client.post(
        uri,
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode({'messages': capHistory(messages)}),
      ),
      chatTimeout,
      'Chat request',
    );
    _checked(response, 'Chat request');
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map<String, dynamic>) {
        final reply = decoded['reply'];
        if (reply is String && reply.trim().isNotEmpty) {
          return reply.trim();
        }
      }
    } on FormatException catch (error) {
      throw ApiException(
        'Chat request returned invalid JSON: ${error.message}',
      );
    }
    throw const ApiException('Local backend returned an empty reply.');
  }

  /// POST Backend 1 /api/images/generate.
  Future<GeneratedImage> generateImage({
    required String baseUrl,
    required String prompt,
    int? seed,
    int? avoidSeed,
  }) async {
    final uri = _endpoint(baseUrl, '/api/images/generate');
    final response = await _run(
      () => _client.post(
        uri,
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode({
          'prompt': prompt,
          'seed': seed,
          'avoid_seed': avoidSeed,
        }),
      ),
      paintTimeout,
      'Image generation',
    );
    _checked(response, 'Image generation');
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Expected a JSON object.');
      }
      final image = GeneratedImage.fromJson(decoded);
      if (image.imageUrl.isEmpty) {
        throw const ApiException('Local backend did not return an image URL.');
      }
      return image;
    } on FormatException catch (error) {
      throw ApiException(
        'Image generation returned invalid JSON: ${error.message}',
      );
    }
  }

  /// GET `<baseUrl><image_url>` to fetch generated PNG bytes.
  Future<Uint8List> fetchImage({
    required String baseUrl,
    required String imageUrl,
  }) async {
    final Uri uri;
    if (imageUrl.startsWith('http://') || imageUrl.startsWith('https://')) {
      uri = _parseUri(imageUrl, 'image');
    } else {
      final base = normalizeBaseUrl(baseUrl);
      final path = imageUrl.startsWith('/') ? imageUrl : '/$imageUrl';
      uri = _parseUri('$base$path', 'image');
    }
    final response = await _run(
      () => _client.get(uri),
      imageFetchTimeout,
      'Fetching generated image',
    );
    _checked(response, 'Fetching generated image');
    if (response.bodyBytes.isEmpty) {
      throw const ApiException('Generated image response was empty.');
    }
    return response.bodyBytes;
  }

  /// POST Backend 2 /get/resolution with multipart field `image`.
  Future<CloudResolution> getResolution({
    required String baseUrl,
    required Uint8List imageBytes,
    String filename = 'artwork.png',
  }) async {
    final request = http.MultipartRequest(
      'POST',
      _endpoint(baseUrl, '/get/resolution'),
    );
    request.files.add(
      http.MultipartFile.fromBytes('image', imageBytes, filename: filename),
    );
    final streamed = await _sendMultipart(request, 'Resolution request');
    final response = await _run(
      () => http.Response.fromStream(streamed),
      cloudTimeout,
      'Resolution request',
    );
    _checked(response, 'Resolution request');
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map<String, dynamic>) {
        final resolution = decoded['resolution'];
        final format = decoded['format'];
        final mode = decoded['mode'];
        if (resolution is String && format is String && mode is String) {
          return CloudResolution.fromJson(decoded);
        }
      }
    } on FormatException catch (error) {
      throw ApiException(
        'Resolution request returned invalid JSON: ${error.message}',
      );
    }
    throw const ApiException(
      'Cloud backend returned an unexpected resolution payload.',
    );
  }

  /// POST Backend 2 /convert/grayscale with multipart field `image`.
  Future<Uint8List> convertToGrayscale({
    required String baseUrl,
    required Uint8List imageBytes,
    String filename = 'artwork.png',
  }) async {
    final request = http.MultipartRequest(
      'POST',
      _endpoint(baseUrl, '/convert/grayscale'),
    );
    request.files.add(
      http.MultipartFile.fromBytes('image', imageBytes, filename: filename),
    );
    final streamed = await _sendMultipart(request, 'Grayscale conversion');
    final response = await _run(
      () => http.Response.fromStream(streamed),
      cloudTimeout,
      'Grayscale conversion',
    );
    _checked(response, 'Grayscale conversion');
    final contentType = response.headers['content-type'] ?? '';
    if (!contentType.contains('image/png')) {
      throw ApiException(
        'Grayscale conversion returned unexpected content type: "$contentType".',
      );
    }
    if (response.bodyBytes.isEmpty) {
      throw const ApiException('Grayscale conversion returned an empty image.');
    }
    return response.bodyBytes;
  }
}
