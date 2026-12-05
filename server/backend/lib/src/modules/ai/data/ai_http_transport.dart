import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/data/gemini_response_parser.dart'
    show geminiResponseMaxBytes;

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
    final response = await () async {
      final streamed = await _client.send(request);
      // Stop buffering at the response bound; no raw response is logged.
      final bytes = <int>[];
      await for (final chunk in streamed.stream) {
        if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
          // Non-success bodies are not consumed as provider content.
          break;
        }
        if (bytes.length + chunk.length > geminiResponseMaxBytes) {
          throw const AiProviderException(
            AiProviderErrorKind.invalidOutput,
            'Respons AI terlalu besar.',
            diagnosticCode: 'response_too_large',
          );
        }
        bytes.addAll(chunk);
      }
      final String body;
      try {
        body = utf8.decode(bytes);
      } on FormatException {
        throw const AiProviderException(
          AiProviderErrorKind.invalidOutput,
          'Format respons AI tidak valid.',
          diagnosticCode: 'response_utf8',
        );
      }
      return AiHttpResponse(statusCode: streamed.statusCode, body: body);
    }().timeout(timeout);
    return response;
  }
}
