import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider_config.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_tool_contracts.dart';

enum AiProviderErrorKind {
  disabled,
  invalidConfig,
  invalidRequest,
  rateLimited,
  timeout,
  serverError,
  invalidOutput,
  safetyBlocked,
  missingTokenMetadata,
  networkError,
}

class AiProviderException implements Exception {
  const AiProviderException(
    this.kind,
    this.message, {
    this.uncertainOutcome = false,
    this.diagnosticCode,
    this.usageMetadata,
  });

  final AiProviderErrorKind kind;
  final String message;

  /// Bernilai `true` bila provider eksternal mungkin sudah memproses permintaan (mis. timeout/putus jaringan).
  final bool uncertainOutcome;

  /// Kode diagnostik internal tersanitasi; tidak pernah berisi teks model mentah atau secret.
  final String? diagnosticCode;

  /// Metadata pemakaian provider opsional bila sempat diparsing sebelum error (mis. safety block).
  final AiProviderUsageMetadata? usageMetadata;

  bool get isRetryable =>
      kind == AiProviderErrorKind.timeout ||
      kind == AiProviderErrorKind.networkError ||
      kind == AiProviderErrorKind.serverError ||
      kind == AiProviderErrorKind.rateLimited;

  @override
  String toString() => 'AiProviderException(${kind.name}: $message)';
}

/// Item konten percakapan multi-turn yang dikirim ke dan diterima dari Gemini.
/// Mempertahankan `parts` mentah secara utuh agar field protokol wajib (seperti
/// `thoughtSignature` dan `functionCall`) dikirim ulang tanpa perubahan.
class AiLlmContent {
  const AiLlmContent({required this.role, required this.parts});

  factory AiLlmContent.userText(String text) => AiLlmContent(
    role: 'user',
    parts: [
      {'text': text},
    ],
  );

  factory AiLlmContent.modelText(String text) => AiLlmContent(
    role: 'model',
    parts: [
      {'text': text},
    ],
  );

  factory AiLlmContent.functionResponses(
    List<AiToolExecutionResult> results,
  ) => AiLlmContent(
    role: 'user',
    parts: [
      for (final r in results)
        {
          'functionResponse': {
            'name': r.name,
            'response': r.response,
          },
        },
    ],
  );

  final String role; // 'user' | 'model'
  final List<Map<String, Object?>> parts;

  Map<String, Object?> toGeminiJson() => {'role': role, 'parts': parts};
}

class AiLlmTurnRequest {
  const AiLlmTurnRequest({
    required this.systemInstruction,
    required this.contents,
    required this.tools,
    required this.maxOutputTokens,
    this.temperature = 0.4,
    this.timeoutOverride,
  });

  final String systemInstruction;
  final List<AiLlmContent> contents;
  final List<AiToolDeclaration> tools;
  final int maxOutputTokens;
  final double temperature;
  final Duration? timeoutOverride;
}

class AiLlmTurnResponse {
  const AiLlmTurnResponse({
    required this.rawModelContent,
    required this.visibleText,
    required this.toolCalls,
    required this.usageMetadata,
    this.finishReason,
    this.actualModelVersion,
  });

  /// Konten turn model mentah yang mempertahankan `functionCall`, `thoughtSignature`, dan bagian protokol lain.
  final AiLlmContent rawModelContent;

  /// Bagian teks non-thought yang diekstrak (`part['thought'] != true`).
  final String visibleText;

  /// Daftar function call native yang dihasilkan model pada langkah ini.
  final List<AiToolCall> toolCalls;

  /// Metadata penggunaan provider aktual (atau `missing: true` jika tidak disertakan).
  final AiProviderUsageMetadata usageMetadata;

  final String? finishReason;
  final String? actualModelVersion;

  bool get hasToolCalls => toolCalls.isNotEmpty;
}

abstract class AiProvider {
  String get providerId;
  String get modelName;
  AiActivationCheck checkActivation();
  bool get isReady;

  /// Menghitung token melalui endpoint `:countTokens` resmi Gemini untuk
  /// teks pengguna/asisten (kuota user-visible) maupun preflight payload penuh.
  Future<int> countTokens({
    required List<AiLlmContent> contents,
    String? systemInstruction,
    List<AiToolDeclaration>? tools,
    Duration? timeoutOverride,
  });

  /// Menjalankan satu langkah `:generateContent` Gemini dengan native tool calling.
  Future<AiLlmTurnResponse> generateTurn(AiLlmTurnRequest request);
}
