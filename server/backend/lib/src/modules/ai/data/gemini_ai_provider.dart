// Konfigurasi utama, status DISABLED default, TODO aktivasi, dan contoh URL
// placeholder ada di `ai_provider_config.dart`. Jangan memanggil endpoint
// placeholder maupun menambahkan API key langsung di file ini.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:kantin_cerdas_backend/src/modules/ai/data/ai_http_transport.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/data/gemini_payload_builder.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/data/gemini_response_parser.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider_config.dart';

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
  String get modelName => _config.model;

  @override
  AiActivationCheck checkActivation() => _config.validateActivation();

  @override
  bool get isReady => checkActivation().isValid;

  @override
  Future<AiProviderReply> generateReply(AiProviderRequest request) async {
    final activation = checkActivation();
    if (!activation.isValid) {
      throw AiProviderException(
        _config.enabled
            ? AiProviderErrorKind.invalidConfig
            : AiProviderErrorKind.disabled,
        activation.message,
      );
    }

    final endpoint = _config.resolveEndpointUri();
    if (endpoint == null) {
      throw const AiProviderException(
        AiProviderErrorKind.invalidConfig,
        'Endpoint Gemini tidak valid atau belum disiapkan.',
      );
    }

    final payload = buildGeminiRequestPayload(request);

    final AiHttpResponse response;
    try {
      response = await _transport.postJson(
        endpoint,
        headers: {
          'content-type': 'application/json',
          'x-goog-api-key': _config.apiKey.trim(),
        },
        body: payload,
        timeout: _config.requestTimeout,
      );
    } on AiProviderException catch (error) {
      _logger(
        'ai.gemini.transport_validation reason=${error.diagnosticCode ?? error.kind.name} model=${_config.model}',
      );
      rethrow;
    } on TimeoutException {
      _logger('ai.gemini.timeout model=${_config.model}');
      throw const AiProviderException(
        AiProviderErrorKind.timeout,
        'Permintaan ke Gemini melebihi batas waktu.',
        uncertainOutcome: true,
      );
    } on SocketException {
      _logger('ai.gemini.network_error model=${_config.model}');
      throw const AiProviderException(
        AiProviderErrorKind.networkError,
        'Koneksi ke layanan AI gagal.',
        uncertainOutcome: true,
      );
    } on http.ClientException {
      _logger('ai.gemini.client_error model=${_config.model}');
      throw const AiProviderException(
        AiProviderErrorKind.networkError,
        'Koneksi HTTP ke layanan AI terputus.',
        uncertainOutcome: true,
      );
    }

    if (response.statusCode == 429) {
      _logger('ai.gemini.rate_limited status=429 model=${_config.model}');
      throw const AiProviderException(
        AiProviderErrorKind.rateLimited,
        'Batas rate limit atau kuota proyek Gemini Free Tier tercapai.',
      );
    }

    if (response.statusCode == 401 || response.statusCode == 403) {
      _logger(
        'ai.gemini.auth_or_config_error status=${response.statusCode} model=${_config.model}',
      );
      throw const AiProviderException(
        AiProviderErrorKind.invalidConfig,
        'Konfigurasi atau kredensial layanan Gemini ditolak.',
      );
    }

    if (response.statusCode == 400 ||
        response.statusCode == 404 ||
        response.statusCode == 422) {
      final safeReason = _extractSafeProviderStatus(response.body);
      _logger(
        'ai.gemini.client_error status=${response.statusCode} reason=$safeReason model=${_config.model}',
      );
      throw AiProviderException(
        AiProviderErrorKind.invalidRequest,
        'Permintaan ke layanan Gemini ditolak (HTTP ${response.statusCode}).',
        diagnosticCode: 'provider_http_${response.statusCode}',
      );
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      _logger(
        'ai.gemini.server_error status=${response.statusCode} model=${_config.model}',
      );
      throw AiProviderException(
        AiProviderErrorKind.serverError,
        'Layanan Gemini mengembalikan status HTTP ${response.statusCode}.',
      );
    }

    try {
      return parseGeminiStructuredResponse(response.body);
    } on AiProviderException catch (error) {
      _logger(
        'ai.gemini.response_validation reason=${error.diagnosticCode ?? error.kind.name} model=${_config.model}',
      );
      rethrow;
    }
  }

  static void _defaultSafeLogger(String message) {
    stderr.writeln('${DateTime.now().toIso8601String()} WARN $message');
  }

  /// Extracts only a bounded uppercase ASCII error status code (e.g.
  /// INVALID_ARGUMENT / NOT_FOUND) without logging raw provider messages/PII.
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
      // Ignore unparseable error payloads.
    }
    return 'UNKNOWN';
  }
}
