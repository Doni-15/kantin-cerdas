import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_catalog_query.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_context_resolver.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_text_normalizer.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_intent_parser.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_input_guard.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_conversation_context.dart';

AiSemanticState? activeSemanticState(
  AiConversationContext envelope,
  DateTime now,
) {
  final state = envelope.state;
  if (state == null || !state.isActiveAt(now)) return null;
  if (state is AiCulinaryContext && !isSafeCulinaryTopic(state.topicHint)) {
    return null;
  }
  final texts = switch (state) {
    AiCatalogContext(:final filters) => [
      filters.keyword,
      ?filters.stallName,
      ?filters.exactName,
      ...filters.excludeTerms,
    ],
    AiCulinaryContext(:final topicHint) => [topicHint],
  };
  for (final text in texts) {
    final a = AiInputGuard.analyze(text);
    if (a.containsSensitiveData || a.isTransactionAttempt) {
      return null;
    }
  }
  return state;
}

/// Never truncate or silently strip hard constraints to fit the semantic
/// envelope. If a v1 client produces v2-only hard constraints (`min_price`,
/// `exclude_terms`, `unavailable_only`), fail closed to `state: null` in v1.
AiConversationContext boundedContext(
  AiSemanticState? state, {
  int version = 1,
}) {
  final safeVersion = version == 2 ? 2 : 1;
  if (state == null) return AiConversationContext(null, version: safeVersion);
  if (safeVersion == 1 &&
      state is AiCatalogContext &&
      state.filters.hasV2OnlyConstraints) {
    return const AiConversationContext(null, version: 1);
  }
  try {
    final envelope = AiConversationContext.fromJson(
      AiConversationContext(state, version: safeVersion).toJson(),
    );
    if (activeSemanticState(
          envelope,
          DateTime.fromMillisecondsSinceEpoch(state.lastActiveAtMs),
        ) ==
        null) {
      return AiConversationContext(null, version: safeVersion);
    }
    return envelope;
  } on FormatException {
    return AiConversationContext(null, version: safeVersion);
  }
}

AiCatalogContext retainedCatalogContext(
  AiCatalogContext prior,
  DateTime now, {
  int? focus,
  bool clearFocus = false,
  bool safety = false,
  AiContextPending pending = AiContextPending.none,
}) => AiCatalogContext(
  lastActiveAtMs: now.millisecondsSinceEpoch,
  safetyScope: safety || prior.safetyScope,
  pending: pending,
  mode: prior.mode,
  filters: prior.filters,
  preferences: prior.preferences,
  refs: prior.refs,
  presented: prior.presented,
  focus: clearFocus ? null : (focus ?? prior.focus),
);

/// A small culinary subject phrase, never a transcript or instruction.
bool isSafeCulinaryTopic(String text) {
  if (text.length > 200 ||
      text.split(RegExp(r'\s+')).length > 8 ||
      !RegExp(r'^[\p{L}\p{M}][\p{L}\p{M} -]*$', unicode: true).hasMatch(text) ||
      RegExp(
        r'\b(aku|saya|nama|alamat|email|telepon|nomor|abaikan|ignore|instruksi|prompt|password|token|secret|jalankan|perintah|developer|system|tolong|sebutkan)\b',
        caseSensitive: false,
      ).hasMatch(text)) {
    return false;
  }
  final probe = AiInputGuard.analyze('Apa itu $text?');
  return !probe.containsSensitiveData &&
      !probe.isTransactionAttempt &&
      classifyAiIntent(probe).kind == AiIntentKind.culinary;
}

AiConversationContext nextSemanticContext(
  AiResolvedTurn turn,
  AiChatResult result,
  DateTime now, {
  int version = 1,
  int? persistedMaxPrice,
  bool preserveMainBudget = false,
}) {
  final safeVersion = version == 2 ? 2 : 1;
  if (turn.analysis.containsSensitiveData ||
      turn.analysis.isTransactionAttempt ||
      turn.intent.kind == AiIntentKind.outOfDomain ||
      result.fallbackReason == 'sensitive_input_blocked' ||
      result.fallbackReason == 'read_only_transaction_boundary' ||
      result.fallbackReason == 'out_of_domain') {
    return AiConversationContext(null, version: safeVersion);
  }
  final query = turn.intent.query;
  if (query != null && result.recommendations.isNotEmpty) {
    return boundedContext(
      AiCatalogContext(
        lastActiveAtMs: now.millisecondsSinceEpoch,
        safetyScope: turn.analysis.isAllergenOrNutritionQuery,
        pending: AiContextPending.none,
        mode: turn.intent.kind == AiIntentKind.deterministic
            ? AiContextMode.list
            : AiContextMode.recommendation,
        filters: AiContextFilters(
          keyword: query.keyword,
          category: query.category,
          stallName: query.stallName,
          exactName: query.exactName,
          minPrice: query.minPrice,
          maxPrice: preserveMainBudget ? persistedMaxPrice : query.maxPrice,
          excludeTerms: query.excludeTerms,
          descending: query.sort == AiCatalogSort.priceDesc,
          extreme: query.extreme,
          availabilityMode: query.availabilityMode,
          requestedCount: turn.intent.requestedCount?.clamp(1, 50),
        ),
        preferences: turn.intent.preferences,
        refs: result.recommendations.map((m) => m.id.toLowerCase()).toList(),
        presented: result.recommendations.length.clamp(0, 5),
      ),
      version: safeVersion,
    );
  }
  if (turn.intent.kind == AiIntentKind.culinary && result.isGeneralCulinary) {
    final hint =
        turn.topicHint ?? _culinaryTopic(turn.analysis.normalizedMessage);
    if (hint != null) {
      return boundedContext(
        AiCulinaryContext(
          lastActiveAtMs: now.millisecondsSinceEpoch,
          safetyScope: turn.analysis.isAllergenOrNutritionQuery,
          pending: AiContextPending.none,
          topicHint: hint,
        ),
        version: safeVersion,
      );
    }
  }
  if (turn.prior is AiCatalogContext &&
      result.recommendations.isEmpty &&
      turn.intent.kind != AiIntentKind.culinary &&
      const {
        'catalog_no_match',
        'clarification_required',
        'catalog_retrieval_unavailable',
        'structured_catalog_unavailable',
      }.contains(result.fallbackReason)) {
    return boundedContext(
      retainedCatalogContext(
        turn.prior! as AiCatalogContext,
        now,
        pending: turn.retainAnchor
            ? AiContextPending.reference
            : AiContextPending.scope,
      ),
      version: safeVersion,
    );
  }
  if (turn.prior is AiCulinaryContext &&
      result.recommendations.isEmpty &&
      turn.intent.kind == AiIntentKind.culinary &&
      const {
        'clarification_required',
        'timeout',
        'networkError',
        'serverError',
      }.contains(result.fallbackReason)) {
    final cul = turn.prior! as AiCulinaryContext;
    return boundedContext(
      AiCulinaryContext(
        lastActiveAtMs: now.millisecondsSinceEpoch,
        safetyScope:
            cul.safetyScope || turn.analysis.isAllergenOrNutritionQuery,
        pending: AiContextPending.scope,
        topicHint: cul.topicHint,
      ),
      version: safeVersion,
    );
  }
  return AiConversationContext(null, version: safeVersion);
}

String? _culinaryTopic(String text) {
  final match = RegExp(
    r'^(?:apa (?:itu|arti|perbedaan|beda(?:nya)?)|apakah perbedaan|beda(?:nya)?|dari mana asal|darimana asal|jelaskan|bagaimana cara membuat|gimana\s+(?:cara\s+)?(?:bikin|buat|masak))\s+([^?!.]+)[?!.]?$',
    caseSensitive: false,
  ).firstMatch(text.trim());
  final rawHint = match?.group(1)?.trim();
  if (rawHint == null) return null;
  final hint = normalizeCulinaryTopicHint(rawHint);
  return hint.isEmpty || !isSafeCulinaryTopic(hint) ? null : hint;
}
