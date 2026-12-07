import 'dart:convert';

import 'package:kantin_cerdas_backend/src/core/http/http_helpers.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_errors.dart';
import 'package:shelf/shelf.dart';

final RegExp _idempotencyKeyPattern = RegExp(r'^[A-Za-z0-9._:-]{8,128}$');

/// Client fields explicitly prohibited to prevent quota, model, endpoint, or
/// authority tampering (SEC-030, A2 #9).
const Set<String> _forbiddenClientFields = <String>{
  'quota',
  'remaining_tokens',
  'used_tokens',
  'reserved_tokens',
  'daily_token_limit',
  'daily_limit',
  'daily_user_limit',
  'model',
  'gemini_model',
  'endpoint',
  'provider_url',
  'base_url',
  'api_key',
  'gemini_api_key',
  'system_prompt',
  'tools',
  'role',
  'customer_id',
  'user_id',
  'is_admin',
  'provider_enabled',
};

Future<Map<String, Object?>> readAiJsonBody(
  Request request, {
  int maxBytes = 16 * 1024,
}) async {
  if (normalizedMediaType(request) != 'application/json') {
    throw const AiFailure(AiFailureCode.unsupportedMediaType);
  }

  final bytes = await readRequestBytesLimited(
    request,
    limit: maxBytes,
    onTooLarge: () => const AiFailure(AiFailureCode.payloadTooLarge),
  );

  if (bytes.isEmpty) {
    throw const AiFailure(
      AiFailureCode.invalidInput,
      'Body JSON tidak boleh kosong.',
      'empty_body',
    );
  }

  final Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(bytes));
  } on FormatException {
    throw const AiFailure(
      AiFailureCode.invalidInput,
      'Format JSON tidak valid.',
      'invalid_json',
    );
  }

  if (decoded is! Map) {
    throw const AiFailure(
      AiFailureCode.invalidInput,
      'Body JSON harus berupa objek.',
      'invalid_json_object',
    );
  }

  return Map<String, Object?>.from(decoded);
}

/// Enforces mandatory `Idempotency-Key` header on chat requests (REV-001) and
/// upgrades legacy v1 clients sending `conversation_context` without v2 support (REV-007).
String readAiIdempotencyKey(Request request, Map<String, Object?> body) {
  final raw = request.headers['idempotency-key']?.trim();
  if (raw == null || raw.isEmpty) {
    if (body.containsKey('conversation_context')) {
      throw const AiFailure(
        AiFailureCode.clientUpgradeRequired,
        'Versi aplikasi perlu diperbarui untuk menggunakan Bow Wow.',
        'legacy_v1_contract_unsupported',
        {'upgrade_required': true, 'min_api_contract_version': 2},
      );
    }
    throw const AiFailure(
      AiFailureCode.idempotencyKeyRequired,
      'Header Idempotency-Key wajib disertakan.',
      'idempotency_key_required',
    );
  }
  if (!_idempotencyKeyPattern.hasMatch(raw)) {
    throw const AiFailure(
      AiFailureCode.invalidInput,
      'Format header Idempotency-Key tidak valid (8-128 karakter alfanumerik/._:-).',
      'invalid_idempotency_key',
    );
  }
  return raw;
}

/// Rejects legacy v1 payload fields and client quota/model/endpoint tampering (SEC-030, A2 #9).
void rejectLegacyOrTamperedChatFields(Map<String, Object?> body) {
  if (body.containsKey('conversation_context')) {
    throw const AiFailure(
      AiFailureCode.clientUpgradeRequired,
      'Kontrak percakapan v1 sudah tidak didukung. Perbarui aplikasi untuk menggunakan Bow Wow.',
      'legacy_v1_contract_unsupported',
      {'upgrade_required': true, 'min_api_contract_version': 2},
    );
  }
  for (final key in body.keys) {
    if (_forbiddenClientFields.contains(key.trim().toLowerCase())) {
      throw const AiFailure(
        AiFailureCode.invalidInput,
        'Permintaan mengandung parameter yang tidak diizinkan.',
        'forbidden_client_field',
      );
    }
  }
}

String readAiMessageText(
  Map<String, Object?> body, {
  String key = 'message',
  int maxLength = 2000,
}) {
  final raw = body[key];
  if (raw is! String) {
    throw const AiFailure(
      AiFailureCode.invalidInput,
      'Pesan wajib diisi sebagai teks.',
      'invalid_message_type',
    );
  }
  if (hasMultilineUnsafeControlChars(raw)) {
    throw const AiFailure(
      AiFailureCode.invalidInput,
      'Pesan mengandung karakter kontrol yang tidak valid.',
      'invalid_message_characters',
    );
  }
  final trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed.length > maxLength) {
    throw AiFailure(
      AiFailureCode.invalidInput,
      'Panjang pesan harus antara 1 sampai $maxLength karakter.',
      'invalid_message_length',
    );
  }
  return trimmed;
}

String? readAiOptionalConversationId(Map<String, Object?> body) {
  if (!body.containsKey('conversation_id') || body['conversation_id'] == null) {
    return null;
  }
  final raw = body['conversation_id'];
  if (raw is! String) {
    throw const AiFailure(
      AiFailureCode.invalidInput,
      'conversation_id harus berupa UUID string.',
      'invalid_conversation_id',
    );
  }
  final normalized = tryNormalizeUuid(raw);
  if (normalized == null) {
    throw const AiFailure(
      AiFailureCode.invalidInput,
      'Format conversation_id tidak valid.',
      'invalid_conversation_id',
    );
  }
  return normalized;
}

String readAiUuidPathParam(String raw) {
  final normalized = tryNormalizeUuid(raw);
  if (normalized == null) {
    throw const AiFailure(
      AiFailureCode.invalidInput,
      'Format ID percakapan tidak valid.',
      'invalid_conversation_id',
    );
  }
  return normalized;
}

int readAiQueryInt(
  Request request,
  String name, {
  required int defaultValue,
  required int min,
  required int max,
}) {
  final raw = request.url.queryParameters[name]?.trim();
  if (raw == null || raw.isEmpty) return defaultValue;
  final parsed = int.tryParse(raw);
  if (parsed == null || parsed < min || parsed > max) {
    throw AiFailure(
      AiFailureCode.invalidInput,
      'Parameter $name harus berupa bilangan bulat antara $min dan $max.',
      'invalid_query_param',
    );
  }
  return parsed;
}

int? readAiOptionalQueryInt(
  Request request,
  String name, {
  required int min,
  required int max,
}) {
  final raw = request.url.queryParameters[name]?.trim();
  if (raw == null || raw.isEmpty) return null;
  final parsed = int.tryParse(raw);
  if (parsed == null || parsed < min || parsed > max) {
    throw AiFailure(
      AiFailureCode.invalidInput,
      'Parameter $name harus berupa bilangan bulat antara $min dan $max.',
      'invalid_query_param',
    );
  }
  return parsed;
}

/// Validates and normalizes a conversation title (1..80 Unicode code points,
/// matching PostgreSQL `char_length`, no strict control chars; Decision 3).
String readAiConversationTitle(Map<String, Object?> body) {
  rejectLegacyOrTamperedChatFields(body);
  final raw = body['title'];
  if (raw is! String) {
    throw const AiFailure(
      AiFailureCode.invalidInput,
      'Judul percakapan wajib berupa teks.',
      'invalid_title_type',
    );
  }
  if (hasStrictControlChars(raw)) {
    throw const AiFailure(
      AiFailureCode.invalidInput,
      'Judul percakapan tidak boleh mengandung karakter kontrol atau baris baru.',
      'invalid_title_characters',
    );
  }
  final normalized = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
  final codePointLength = normalized.runes.length;
  if (codePointLength < 1 || codePointLength > 80) {
    throw const AiFailure(
      AiFailureCode.invalidInput,
      'Panjang judul percakapan harus antara 1 sampai 80 karakter.',
      'invalid_title_length',
    );
  }
  return normalized;
}

String? readAiOptionalSearchQuery(Request request, {int maxLength = 100}) {
  final raw = request.url.queryParameters['q'];
  if (raw == null) return null;
  if (hasStrictControlChars(raw)) {
    throw const AiFailure(
      AiFailureCode.invalidInput,
      'Kata kunci pencarian mengandung karakter yang tidak valid.',
      'invalid_search_query',
    );
  }
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  if (trimmed.runes.length > maxLength) {
    throw AiFailure(
      AiFailureCode.invalidInput,
      'Kata kunci pencarian maksimal $maxLength karakter.',
      'invalid_search_query_length',
    );
  }
  return trimmed;
}

({String? beforeUpdatedAt, String? beforeId})
readAiOptionalConversationCursor(Request request) {
  final rawUpdated = request.url.queryParameters['before_updated_at']?.trim();
  final rawId = request.url.queryParameters['before_id']?.trim();
  final hasUpdated = rawUpdated != null && rawUpdated.isNotEmpty;
  final hasId = rawId != null && rawId.isNotEmpty;
  if (!hasUpdated && !hasId) {
    return (beforeUpdatedAt: null, beforeId: null);
  }
  if (hasUpdated != hasId) {
    throw const AiFailure(
      AiFailureCode.invalidInput,
      'Parameter before_updated_at dan before_id harus disertakan bersama.',
      'invalid_cursor_pair',
    );
  }
  if (DateTime.tryParse(rawUpdated!) == null) {
    throw const AiFailure(
      AiFailureCode.invalidInput,
      'Format parameter before_updated_at tidak valid.',
      'invalid_before_updated_at',
    );
  }
  final normalizedId = tryNormalizeUuid(rawId!);
  if (normalizedId == null) {
    throw const AiFailure(
      AiFailureCode.invalidInput,
      'Format parameter before_id tidak valid.',
      'invalid_before_id',
    );
  }
  return (beforeUpdatedAt: rawUpdated, beforeId: normalizedId);
}

({int? beforeTurnIndex, String? beforeRole, String? beforeId})
readAiOptionalMessageCursor(Request request) {
  final beforeTurnIndex = readAiOptionalQueryInt(
    request,
    'before_turn_index',
    min: 1,
    max: 1000000,
  );
  final rawRole = request.url.queryParameters['before_role']
      ?.trim()
      .toLowerCase();
  final rawId = request.url.queryParameters['before_id']?.trim();
  final hasRole = rawRole != null && rawRole.isNotEmpty;
  final hasId = rawId != null && rawId.isNotEmpty;

  if (beforeTurnIndex == null && (hasRole || hasId)) {
    throw const AiFailure(
      AiFailureCode.invalidInput,
      'Parameter before_turn_index wajib disertakan bersama before_role dan before_id.',
      'invalid_message_cursor',
    );
  }
  if (hasRole != hasId) {
    throw const AiFailure(
      AiFailureCode.invalidInput,
      'Parameter before_role dan before_id harus disertakan bersama.',
      'invalid_message_cursor',
    );
  }
  if (hasRole && rawRole != 'user' && rawRole != 'assistant') {
    throw const AiFailure(
      AiFailureCode.invalidInput,
      'Parameter before_role harus user atau assistant.',
      'invalid_before_role',
    );
  }
  String? normalizedId;
  if (hasId) {
    normalizedId = tryNormalizeUuid(rawId);
    if (normalizedId == null) {
      throw const AiFailure(
        AiFailureCode.invalidInput,
        'Format parameter before_id tidak valid.',
        'invalid_before_id',
      );
    }
  }
  return (
    beforeTurnIndex: beforeTurnIndex,
    beforeRole: hasRole ? rawRole : null,
    beforeId: normalizedId,
  );
}
