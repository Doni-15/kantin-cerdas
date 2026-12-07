import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:kantin_cerdas_backend/src/modules/ai/data/ai_http_transport.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/data/gemini_turn_codec.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider_config.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_tool_contracts.dart';

/// Adapter backend-only Gemini REST API `v1beta` yang mendukung native Function Calling,
/// preservasi protokol `thoughtSignature`, `usageMetadata`, dan `:countTokens`.
class GeminiAiProvider implements AiProvider {
  GeminiAiProvider({
    required AiProviderConfig config,
    AiHttpTransport? transport,
    void Function(String message)? logger,
  }) : this._(
         config: config,
         transport: transport ?? IoAiHttpTransport(),
         logger: logger ?? _defaultSafeLogger,
       );

  GeminiAiProvider._({
    required this._config,
    required this._transport,
    required this._logger,
  });

  final AiProviderConfig _config;
  final AiHttpTransport _transport;
  final void Function(String message) _logger;

  @override
  String get providerId => 'gemini';

  @override
  String get modelName => _config.model.trim();

  @override
  AiActivationCheck checkActivation() => _config.validateActivation();

  @override
  bool get isReady => checkActivation().isValid;

  @override
  Future<int> countTokens({
    required List<AiLlmContent> contents,
    String? systemInstruction,
    List<AiToolDeclaration>? tools,
    Duration? timeoutOverride,
  }) async {
    final endpoint = _requireActivatedEndpoint(_config.resolveCountTokensUri());
    final payload = buildGeminiCountTokensPayload(
      contents: contents,
      systemInstruction: systemInstruction,
      tools: tools,
    );
    final response = await _postToGemini(
      endpoint,
      payload: payload,
      timeout: timeoutOverride ?? const Duration(seconds: 5),
      operationName: 'count_tokens',
    );
    try {
      return parseGeminiCountTokensResponse(response.body);
    } on AiProviderException catch (error) {
      _logger(
        'ai.gemini.count_tokens_validation reason=${error.diagnosticCode ?? error.kind.name} model=$modelName',
      );
      rethrow;
    }
  }

  @override
  Future<AiLlmTurnResponse> generateTurn(AiLlmTurnRequest request) async {
    final endpoint = _requireActivatedEndpoint(
      _config.resolveGenerateContentUri(),
    );
    final payload = buildGeminiGeneratePayload(request);
    final response = await _postToGemini(
      endpoint,
      payload: payload,
      timeout: request.timeoutOverride ?? _config.requestTimeout,
      operationName: 'generate_content',
    );
    try {
      return parseGeminiTurnResponse(response.body);
    } on AiProviderException catch (error) {
      _logger(
        'ai.gemini.response_validation reason=${error.diagnosticCode ?? error.kind.name} model=$modelName',
      );
      rethrow;
    }
  }

  Uri _requireActivatedEndpoint(Uri? endpoint) {
    final activation = checkActivation();
    if (!activation.isValid) {
      throw AiProviderException(
        _config.enabled
            ? AiProviderErrorKind.invalidConfig
            : AiProviderErrorKind.disabled,
        activation.message,
        diagnosticCode: activation.reasonCode,
      );
    }
    if (endpoint == null) {
      throw const AiProviderException(
        AiProviderErrorKind.invalidConfig,
        'Endpoint provider AI tidak valid.',
        diagnosticCode: 'invalid_base_url',
      );
    }
    return endpoint;
  }

  Future<AiHttpResponse> _postToGemini(
    Uri endpoint, {
    required Map<String, Object?> payload,
    required Duration timeout,
    required String operationName,
  }) async {
    final AiHttpResponse response;
    try {
      response = await _transport.postJson(
        endpoint,
        headers: {
          'content-type': 'application/json',
          'x-goog-api-key': _config.apiKey.trim(),
        },
        body: payload,
        timeout: timeout,
      );
    } on AiProviderException catch (error) {
      _logger(
        'ai.gemini.$operationName.transport_error reason=${error.diagnosticCode ?? error.kind.name} model=$modelName',
      );
      rethrow;
    } on TimeoutException {
      _logger('ai.gemini.$operationName.timeout model=$modelName');
      throw const AiProviderException(
        AiProviderErrorKind.timeout,
        'Permintaan ke layanan AI melebihi batas waktu.',
        uncertainOutcome: true,
        diagnosticCode: 'provider_timeout',
      );
    } on SocketException {
      _logger('ai.gemini.$operationName.network_error model=$modelName');
      throw const AiProviderException(
        AiProviderErrorKind.networkError,
        'Koneksi ke layanan AI gagal.',
        uncertainOutcome: true,
        diagnosticCode: 'provider_network_error',
      );
    } on http.ClientException {
      _logger('ai.gemini.$operationName.client_error model=$modelName');
      throw const AiProviderException(
        AiProviderErrorKind.networkError,
        'Koneksi HTTP ke layanan AI terputus.',
        uncertainOutcome: true,
        diagnosticCode: 'provider_client_error',
      );
    }

    if (response.statusCode == 429) {
      _logger('ai.gemini.$operationName.rate_limited status=429 model=$modelName');
      throw const AiProviderException(
        AiProviderErrorKind.rateLimited,
        'Batas rate limit layanan AI tercapai sementara.',
        diagnosticCode: 'provider_rate_limited',
      );
    }

    if (response.statusCode == 401 || response.statusCode == 403) {
      _logger(
        'ai.gemini.$operationName.auth_error status=${response.statusCode} model=$modelName',
      );
      throw const AiProviderException(
        AiProviderErrorKind.invalidConfig,
        'Konfigurasi atau kredensial layanan AI ditolak.',
        diagnosticCode: 'provider_auth_rejected',
      );
    }

    if (response.statusCode == 400 ||
        response.statusCode == 404 ||
        response.statusCode == 422) {
      final safeReason = _extractSafeProviderStatus(response.body);
      _logger(
        'ai.gemini.$operationName.client_error status=${response.statusCode} reason=$safeReason model=$modelName',
      );
      throw AiProviderException(
        AiProviderErrorKind.invalidRequest,
        'Permintaan ke layanan AI ditolak (HTTP ${response.statusCode}).',
        diagnosticCode: 'provider_http_${response.statusCode}',
      );
    }

    if (response.statusCode >= 300 && response.statusCode < 400) {
      _logger(
        'ai.gemini.$operationName.redirect_blocked status=${response.statusCode} model=$modelName',
      );
      throw const AiProviderException(
        AiProviderErrorKind.serverError,
        'Pengalihan respons upstream layanan AI ditolak.',
        diagnosticCode: 'provider_redirect_blocked',
      );
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      _logger(
        'ai.gemini.$operationName.server_error status=${response.statusCode} model=$modelName',
      );
      throw AiProviderException(
        AiProviderErrorKind.serverError,
        'Layanan AI mengembalikan status HTTP ${response.statusCode}.',
        uncertainOutcome: true,
        diagnosticCode: 'provider_http_${response.statusCode}',
      );
    }

    return response;
  }

  static void _defaultSafeLogger(String message) {
    stderr.writeln('${DateTime.now().toUtc().toIso8601String()} WARN $message');
  }

  /// Mengekstrak hanya token status error ASCII huruf besar tanpa mencatat pesan mentah atau secret.
  static String _extractSafeProviderStatus(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        final err = decoded['error'];
        if (err is Map && err['status'] is String) {
          final status = (err['status'] as String).trim();
          if (RegExp(r'^[A-Z0-9_]{1,40}$').hasMatch(status)) {
            return status;
          }
        }
      }
    } catch (_) {
      // Abaikan payload error yang tidak dapat diparsing.
    }
    return 'UNKNOWN';
  }
}
