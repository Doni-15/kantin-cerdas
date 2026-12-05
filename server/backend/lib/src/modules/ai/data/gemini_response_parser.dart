import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_grounded_explanation.dart';
import 'dart:convert';

import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider.dart';

const geminiResponseMaxBytes = 65536;
final _uuidPattern = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);
const _reasonCodes = {
  'within_budget',
  'available_now',
  'lower_price',
  'compare_options',
};

Never _invalid(String code) => throw AiProviderException(
  AiProviderErrorKind.invalidOutput,
  'Jawaban AI belum dapat diverifikasi.',
  diagnosticCode: code,
);

bool _blocked(Object? ratings) =>
    ratings is List &&
    ratings.any((rating) => rating is Map && rating['blocked'] == true);

AiProviderReply parseGeminiStructuredResponse(String rawBody) {
  if (rawBody.length > geminiResponseMaxBytes ||
      utf8.encode(rawBody).length > geminiResponseMaxBytes) {
    _invalid('response_too_large');
  }
  if (rawBody.trim().isEmpty) _invalid('response_empty');
  final Object? decoded;
  try {
    decoded = jsonDecode(rawBody);
  } on FormatException {
    _invalid('response_envelope_json');
  }
  if (decoded is! Map<String, dynamic>) _invalid('response_envelope_shape');
  final feedback = decoded['promptFeedback'];
  if (feedback is Map) {
    final reason = feedback['blockReason'];
    if ((reason is String &&
            reason.isNotEmpty &&
            reason != 'BLOCK_REASON_UNSPECIFIED') ||
        _blocked(feedback['safetyRatings'])) {
      _invalid('response_safety_blocked');
    }
  }
  final candidates = decoded['candidates'];
  if (candidates is! List || candidates.isEmpty) {
    _invalid('response_empty_candidates');
  }
  // Request uses one candidate. Never combine different candidates or accept a
  // later candidate to bypass the first one's safety/termination status.
  final candidate = candidates.first;
  if (candidate is! Map) _invalid('response_candidate_shape');
  final finish = candidate['finishReason'];
  if (_blocked(candidate['safetyRatings']) ||
      const {
        'SAFETY',
        'RECITATION',
        'BLOCKLIST',
        'PROHIBITED_CONTENT',
        'SPII',
        'IMAGE_SAFETY',
      }.contains(finish)) {
    _invalid('response_safety_blocked');
  }
  if (finish == 'MAX_TOKENS') _invalid('response_truncated');
  // Older fake/legacy envelopes omit finishReason; accept only a fully valid JSON.
  if (finish != null && finish != 'STOP') _invalid('response_unfinished');
  final content = candidate['content'];
  final parts = content is Map ? content['parts'] : null;
  if (parts is! List || parts.isEmpty) _invalid('response_empty_parts');
  if (parts.length > 64) _invalid('response_parts_limit');
  final text = StringBuffer();
  for (final part in parts) {
    if (part is! Map) _invalid('response_part_shape');
    if (part['thought'] == true) continue;
    if (part.containsKey('functionCall') ||
        part.containsKey('functionResponse') ||
        part.containsKey('inlineData') ||
        part.containsKey('fileData') ||
        part.containsKey('executableCode') ||
        part.containsKey('codeExecutionResult')) {
      _invalid('response_unsupported_part');
    }
    final fragment = part['text'];
    if (fragment is! String) _invalid('response_part_shape');
    text.write(fragment);
  }
  if (text.toString().trim().isEmpty) _invalid('response_empty_text');
  final Object? structured;
  try {
    structured = jsonDecode(_stripJsonFences(text.toString()));
  } on FormatException {
    _invalid('response_malformed_json');
  }
  if (structured is! Map<String, dynamic>) _invalid('response_schema');
  final summary = structured['summary_text'];
  final rawIds = structured['recommended_menu_ids'];
  final general = structured['is_general_culinary'];
  final uncertainty = structured['has_uncertainty_notice'];
  if (summary is! String ||
      summary.trim().isEmpty ||
      summary.length > 2000 ||
      rawIds is! List ||
      rawIds.length > 16 ||
      general is! bool ||
      uncertainty is! bool) {
    _invalid('response_schema');
  }
  final recommendedIds = <String>{};
  for (final raw in rawIds) {
    if (raw is! String || !_uuidPattern.hasMatch(raw)) {
      _invalid('response_invalid_menu_id');
    }
    recommendedIds.add(raw.toLowerCase());
  }
  // Reasons are optional, limited and validated again by the service.
  // Accept historical object form as well as the fixed-schema array.
  final reasons = <String, List<String>>{};
  void addReason(Object? key, Object? value) {
    if (key is! String ||
        !recommendedIds.contains(key.toLowerCase()) ||
        value is! List) {
      return;
    }
    reasons[key.toLowerCase()] = value
        .whereType<String>()
        .where(_reasonCodes.contains)
        .take(4)
        .toSet()
        .toList();
  }

  final rawReasons = structured['recommendation_reasons'];
  if (rawReasons is Map) {
    for (final entry in rawReasons.entries.take(16)) {
      addReason(entry.key, entry.value);
    }
  } else if (rawReasons is List) {
    for (final entry in rawReasons.take(16)) {
      if (entry is Map) addReason(entry['menu_id'], entry['codes']);
    }
  }
  AiGroundedExplanation? explanation;
  if (structured.containsKey('explanation') &&
      structured['explanation'] != null) {
    try {
      explanation = AiGroundedExplanation.fromJson(structured['explanation']);
    } on AiG2UnsafeMetadataException {
      _invalid('response_g2_unsafe_metadata');
    } on FormatException {
      _invalid('response_explanation_shape');
    }
  }
  final topicHint = structured['topic_hint'];
  if (topicHint != null && (topicHint is! String || topicHint.length > 200)) {
    _invalid('response_topic_hint');
  }
  return AiProviderReply(
    replyText: summary.trim(),
    recommendedMenuIds: recommendedIds.toList(),
    isGeneralCulinary: general,
    hasUncertaintyNotice: uncertainty,
    recommendationReasons: reasons,
    explanation: explanation,
    topicHint: topicHint as String?,
  );
}

String _stripJsonFences(String text) {
  final trimmed = text.trim();
  if (!trimmed.startsWith('```')) return trimmed;
  final lines = trimmed.split('\n');
  if (lines.length >= 3 && lines.last.trim() == '```') {
    return lines.sublist(1, lines.length - 1).join('\n').trim();
  }
  return trimmed;
}
