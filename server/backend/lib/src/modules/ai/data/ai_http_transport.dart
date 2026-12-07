import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider.dart';

const int geminiResponseMaxBytes = 256 * 1024;
const int geminiErrorBodyMaxBytes = 8 * 1024;

class AiHttpResponse {
  const AiHttpResponse({required this.statusCode, required this.body});

  final int statusCode;
  final String body;
}

abstract class AiHttpTransport {
  Future<AiHttpResponse> postJson(
    Uri uri, {
    required Map<String, String> headers,
    required Map<String, Object?> body,
    required Duration timeout,
  });
}

/// Transport HTTP terhardening yang memaksa `followRedirects = false` (non-konfigurabel)
/// serta membatasi pembacaan respons UTF-8 agar API key tidak pernah bocor lewat redirect.
class IoAiHttpTransport implements AiHttpTransport {
  IoAiHttpTransport({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  @override
  Future<AiHttpResponse> postJson(
    Uri uri, {
    required Map<String, String> headers,
    required Map<String, Object?> body,
    required Duration timeout,
  }) async {
    final request = http.Request('POST', uri)
      ..followRedirects = false
      ..headers.addAll(headers)
      ..body = jsonEncode(body);
    return () async {
      final streamed = await _client.send(request);
      final isSuccess = streamed.statusCode >= 200 && streamed.statusCode < 300;
      final limit = isSuccess
          ? geminiResponseMaxBytes
          : geminiErrorBodyMaxBytes;
      final bytes = <int>[];
      await for (final chunk in streamed.stream) {
        if (!isSuccess) {
          // Kumpulkan hanya prefiks terbatas untuk parsing kode status error secara aman.
          final remaining = limit - bytes.length;
          if (remaining <= 0) break;
          bytes.addAll(
            chunk.length <= remaining ? chunk : chunk.sublist(0, remaining),
          );
          continue;
        }
        if (bytes.length + chunk.length > limit) {
          throw const AiProviderException(
            AiProviderErrorKind.invalidOutput,
            'Respons AI terlalu besar.',
            diagnosticCode: 'response_too_large',
          );
        }
        bytes.addAll(chunk);
      }
      final String decodedBody;
      try {
        decodedBody = utf8.decode(bytes, allowMalformed: !isSuccess);
      } on FormatException {
        throw const AiProviderException(
          AiProviderErrorKind.invalidOutput,
          'Format respons AI tidak valid.',
          diagnosticCode: 'response_utf8',
        );
      }
      return AiHttpResponse(statusCode: streamed.statusCode, body: decodedBody);
    }().timeout(timeout);
  }
}
