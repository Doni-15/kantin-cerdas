import 'dart:convert';

import 'package:kantin_cerdas_backend/src/modules/ai/data/ai_http_transport.dart'
    show geminiResponseMaxBytes;
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_tool_contracts.dart';

/// Builds native Gemini REST `v1beta` `:generateContent` payload with function calling.
Map<String, Object?> buildGeminiGeneratePayload(AiLlmTurnRequest request) {
  return {
    'systemInstruction': {
      'parts': [
        {'text': request.systemInstruction},
      ],
    },
    'contents': [for (final c in request.contents) c.toGeminiJson()],
    if (request.tools.isNotEmpty)
      'tools': [
        {
          'functionDeclarations': [
            for (final tool in request.tools) tool.toGeminiJson(),
          ],
        },
      ],
    if (request.tools.isNotEmpty)
      'toolConfig': {
        'functionCallingConfig': {'mode': 'AUTO'},
      },
    'generationConfig': {
      'temperature': request.temperature,
      'maxOutputTokens': request.maxOutputTokens,
    },
  };
}

/// Builds native Gemini REST `v1beta` `:countTokens` payload.
Map<String, Object?> buildGeminiCountTokensPayload({
  required List<AiLlmContent> contents,
  String? systemInstruction,
  List<AiToolDeclaration>? tools,
}) {
  if ((systemInstruction == null || systemInstruction.isEmpty) &&
      (tools == null || tools.isEmpty)) {
    return {
      'contents': [for (final c in contents) c.toGeminiJson()],
    };
  }
  return {
    'generateContentRequest': {
      if (systemInstruction != null && systemInstruction.isNotEmpty)
        'systemInstruction': {
          'parts': [
            {'text': systemInstruction},
          ],
        },
      'contents': [for (final c in contents) c.toGeminiJson()],
      if (tools != null && tools.isNotEmpty)
        'tools': [
          {
            'functionDeclarations': [for (final t in tools) t.toGeminiJson()],
          },
        ],
    },
  };
}

/// Parses `:countTokens` JSON response (`{"totalTokens": N}`).
int parseGeminiCountTokensResponse(String rawBody) {
  if (rawBody.trim().isEmpty) {
    throw const AiProviderException(
      AiProviderErrorKind.missingTokenMetadata,
      'Respons token counting kosong.',
      diagnosticCode: 'count_tokens_empty',
    );
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(rawBody);
  } on FormatException {
    throw const AiProviderException(
      AiProviderErrorKind.missingTokenMetadata,
      'Format JSON token counting tidak valid.',
      diagnosticCode: 'count_tokens_malformed',
    );
  }
  if (decoded is! Map) {
    throw const AiProviderException(
      AiProviderErrorKind.missingTokenMetadata,
      'Struktur respons token counting tidak valid.',
      diagnosticCode: 'count_tokens_shape',
    );
  }
  final rawTotal = decoded['totalTokens'];
  if (rawTotal is int && rawTotal >= 0) return rawTotal;
  if (rawTotal is num && rawTotal == rawTotal.roundToDouble() && rawTotal >= 0) {
    return rawTotal.toInt();
  }
  throw const AiProviderException(
    AiProviderErrorKind.missingTokenMetadata,
    'Field totalTokens tidak tersedia pada respons provider.',
    diagnosticCode: 'count_tokens_missing_total',
  );
}

/// Parses `:generateContent` JSON response preserving exact protocol parts
/// (`functionCall`, opaque `thoughtSignature`) separately from user-visible text
/// (`part['thought'] != true`) and non-overlapping `usageMetadata` (REV-009 #5-#6).
AiLlmTurnResponse parseGeminiTurnResponse(String rawBody) {
  if (rawBody.length > geminiResponseMaxBytes ||
      utf8.encode(rawBody).length > geminiResponseMaxBytes) {
    throw const AiProviderException(
      AiProviderErrorKind.invalidOutput,
      'Respons AI melebihi batas ukuran.',
      diagnosticCode: 'response_too_large',
    );
  }
  if (rawBody.trim().isEmpty) {
    throw const AiProviderException(
      AiProviderErrorKind.invalidOutput,
      'Respons AI kosong.',
      diagnosticCode: 'response_empty',
    );
  }

  final Object? decoded;
  try {
    decoded = jsonDecode(rawBody);
  } on FormatException {
    throw const AiProviderException(
      AiProviderErrorKind.invalidOutput,
      'Format JSON respons AI tidak valid.',
      diagnosticCode: 'response_malformed_json',
    );
  }
  if (decoded is! Map) {
    throw const AiProviderException(
      AiProviderErrorKind.invalidOutput,
      'Struktur respons AI tidak valid.',
      diagnosticCode: 'response_envelope_shape',
    );
  }

  final map = Map<String, Object?>.from(decoded);
  final modelVersion = _optString(map['modelVersion']);
  final usage = _parseUsageMetadata(map['usageMetadata'], modelVersion);

  final feedback = map['promptFeedback'];
  if (feedback is Map) {
    final reason = feedback['blockReason'];
    if ((reason is String &&
            reason.isNotEmpty &&
            reason != 'BLOCK_REASON_UNSPECIFIED') ||
        _hasBlockedSafetyRating(feedback['safetyRatings'])) {
      throw AiProviderException(
        AiProviderErrorKind.safetyBlocked,
        'Permintaan diblokir oleh kebijakan keamanan provider.',
        diagnosticCode: 'response_safety_blocked',
        usageMetadata: usage,
      );
    }
  }

  final candidates = map['candidates'];
  if (candidates is! List || candidates.isEmpty) {
    throw AiProviderException(
      AiProviderErrorKind.invalidOutput,
      'Provider tidak mengembalikan kandidat respons.',
      diagnosticCode: 'response_empty_candidates',
      usageMetadata: usage,
    );
  }

  final first = candidates.first;
  if (first is! Map) {
    throw AiProviderException(
      AiProviderErrorKind.invalidOutput,
      'Format kandidat respons AI tidak valid.',
      diagnosticCode: 'response_candidate_shape',
      usageMetadata: usage,
    );
  }

  final finishReason = _optString(first['finishReason']);
  if (_hasBlockedSafetyRating(first['safetyRatings']) ||
      const {
        'SAFETY',
        'RECITATION',
        'BLOCKLIST',
        'PROHIBITED_CONTENT',
        'SPII',
        'IMAGE_SAFETY',
      }.contains(finishReason)) {
    throw AiProviderException(
      AiProviderErrorKind.safetyBlocked,
      'Respons diblokir oleh kebijakan keamanan provider.',
      diagnosticCode: 'response_safety_blocked',
      usageMetadata: usage,
    );
  }

  final content = first['content'];
  final rawParts = content is Map ? content['parts'] : null;
  if (rawParts is! List || rawParts.isEmpty) {
    throw AiProviderException(
      AiProviderErrorKind.invalidOutput,
      'Konten respons AI kosong.',
      diagnosticCode: finishReason == 'MAX_TOKENS'
          ? 'response_truncated_empty'
          : 'response_empty_parts',
      usageMetadata: usage,
    );
  }
  if (rawParts.length > 64) {
    throw AiProviderException(
      AiProviderErrorKind.invalidOutput,
      'Jumlah bagian respons AI melebihi batas aman.',
      diagnosticCode: 'response_parts_limit',
      usageMetadata: usage,
    );
  }

  final preservedParts = <Map<String, Object?>>[];
  final visibleBuffer = StringBuffer();
  final toolCalls = <AiToolCall>[];

  for (final rawPart in rawParts) {
    if (rawPart is! Map) {
      throw AiProviderException(
        AiProviderErrorKind.invalidOutput,
        'Struktur bagian respons AI tidak valid.',
        diagnosticCode: 'response_part_shape',
        usageMetadata: usage,
      );
    }
    final part = _deepCopyMap(rawPart);
    // Preserve full raw part verbatim (including `thoughtSignature`, `thought`, `functionCall`)
    // for multi-step Gemini protocol continuity (REV-009 #5-#6).
    preservedParts.add(part);

    final isThought = part['thought'] == true;
    final fnCall = part['functionCall'];
    if (fnCall != null) {
      if (fnCall is! Map) {
        throw AiProviderException(
          AiProviderErrorKind.invalidOutput,
          'Format functionCall dari model tidak valid.',
          diagnosticCode: 'response_invalid_function_call',
          usageMetadata: usage,
        );
      }
      final fnName = _optString(fnCall['name']);
      if (fnName == null) {
        throw AiProviderException(
          AiProviderErrorKind.invalidOutput,
          'Nama functionCall dari model kosong.',
          diagnosticCode: 'response_invalid_function_call',
          usageMetadata: usage,
        );
      }
      final rawArgs = fnCall['args'];
      final args = rawArgs == null
          ? <String, Object?>{}
          : rawArgs is Map
          ? _deepCopyMap(rawArgs)
          : throw AiProviderException(
              AiProviderErrorKind.invalidOutput,
              'Argumen functionCall dari model harus berupa objek.',
              diagnosticCode: 'response_invalid_function_args',
              usageMetadata: usage,
            );
      toolCalls.add(AiToolCall(name: fnName, args: args));
      continue;
    }

    if (!isThought) {
      final text = part['text'];
      if (text is String) {
        visibleBuffer.write(text);
      }
    }
  }

  final visibleText = visibleBuffer.toString().trim();

  if (finishReason == 'MAX_TOKENS' && (toolCalls.isNotEmpty || visibleText.isEmpty)) {
    throw AiProviderException(
      AiProviderErrorKind.invalidOutput,
      'Respons AI terpotong sebelum selesai.',
      diagnosticCode: 'response_truncated',
      usageMetadata: usage,
    );
  }

  if (toolCalls.isEmpty && visibleText.isEmpty) {
    throw AiProviderException(
      AiProviderErrorKind.invalidOutput,
      'Respons AI tidak memuat teks maupun pemanggilan tool.',
      diagnosticCode: 'response_empty_text',
      usageMetadata: usage,
    );
  }

  return AiLlmTurnResponse(
    rawModelContent: AiLlmContent(role: 'model', parts: preservedParts),
    visibleText: visibleText,
    toolCalls: toolCalls,
    usageMetadata: usage,
    finishReason: finishReason,
    actualModelVersion: modelVersion,
  );
}

AiProviderUsageMetadata _parseUsageMetadata(
  Object? raw,
  String? modelVersion,
) {
  if (raw is! Map) {
    return AiProviderUsageMetadata.missing(modelVersion: modelVersion);
  }
  final prompt = _optNonNegInt(raw['promptTokenCount']);
  final cached = _optNonNegInt(raw['cachedContentTokenCount']);
  final candidates = _optNonNegInt(raw['candidatesTokenCount']);
  final thoughts = _optNonNegInt(raw['thoughtsTokenCount']);
  final toolUsePrompt = _optNonNegInt(raw['toolUsePromptTokenCount']);
  final total = _optNonNegInt(raw['totalTokenCount']);

  if (prompt == null &&
      candidates == null &&
      thoughts == null &&
      toolUsePrompt == null &&
      total == null) {
    return AiProviderUsageMetadata.missing(modelVersion: modelVersion);
  }

  return AiProviderUsageMetadata(
    promptTokenCount: prompt,
    cachedContentTokenCount: cached,
    candidatesTokenCount: candidates,
    thoughtsTokenCount: thoughts,
    toolUsePromptTokenCount: toolUsePrompt,
    totalTokenCount: total,
    modelVersion: modelVersion,
    missing: false,
  );
}

bool _hasBlockedSafetyRating(Object? ratings) =>
    ratings is List &&
    ratings.any((rating) => rating is Map && rating['blocked'] == true);

String? _optString(Object? raw) {
  if (raw is! String) return null;
  final trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
}

int? _optNonNegInt(Object? raw) {
  if (raw is int && raw >= 0) return raw;
  if (raw is num && raw == raw.roundToDouble() && raw >= 0) return raw.toInt();
  return null;
}

Map<String, Object?> _deepCopyMap(Map<dynamic, dynamic> input) {
  return <String, Object?>{
    for (final entry in input.entries)
      entry.key.toString(): _deepCopyValue(entry.value),
  };
}

Object? _deepCopyValue(Object? value) {
  if (value is Map) return _deepCopyMap(value);
  if (value is List) return [for (final item in value) _deepCopyValue(item)];
  return value;
}
