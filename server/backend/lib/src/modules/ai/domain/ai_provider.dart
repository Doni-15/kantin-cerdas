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

  /// True if the external provider may have processed the request (e.g. timeout/network drop).
  final bool uncertainOutcome;

  /// Fixed sanitized internal diagnostic code; never raw model text or secrets.
  final String? diagnosticCode;

  /// Optional provider usage metadata if parsed before throwing (e.g. safety block).
  final AiProviderUsageMetadata? usageMetadata;

  bool get isRetryable =>
      kind == AiProviderErrorKind.timeout ||
      kind == AiProviderErrorKind.networkError ||
      kind == AiProviderErrorKind.serverError ||
      kind == AiProviderErrorKind.rateLimited;

  @override
  String toString() => 'AiProviderException(${kind.name}: $message)';
}

/// Multi-turn conversation content item sent to / received from Gemini.
/// Preserves raw `parts` verbatim so required protocol fields (including opaque
/// `thoughtSignature` and `functionCall`) are echoed back intact (REV-009 #5-#6).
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

  /// Exact model turn preserving `functionCall`, `thoughtSignature`, etc.
  final AiLlmContent rawModelContent;

  /// Extracted non-thought text parts (`part['thought'] != true`).
  final String visibleText;

  /// Zero or more native function calls emitted by the model in this step.
  final List<AiToolCall> toolCalls;

  /// Actual provider usage metadata (or `missing: true` when omitted).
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

  /// Counts tokens using Gemini's authoritative `:countTokens` endpoint for
  /// standalone user/assistant text (user-visible quota) or full payload preflight.
  Future<int> countTokens({
    required List<AiLlmContent> contents,
    String? systemInstruction,
    List<AiToolDeclaration>? tools,
    Duration? timeoutOverride,
  });

  /// Executes a single Gemini `:generateContent` turn with native tool calling.
  Future<AiLlmTurnResponse> generateTurn(AiLlmTurnRequest request);
}
