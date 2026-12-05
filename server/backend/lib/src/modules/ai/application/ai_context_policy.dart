import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_catalog_query.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_context_resolver.dart';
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

/// Never truncate hard constraints to fit the semantic envelope.
AiConversationContext boundedContext(AiSemanticState? state) {
  if (state == null) return const AiConversationContext(null);
  try {
    final envelope = AiConversationContext.fromJson(
      AiConversationContext(state).toJson(),
    );
    if (activeSemanticState(
          envelope,
          DateTime.fromMillisecondsSinceEpoch(state.lastActiveAtMs),
        ) ==
        null) {
      return const AiConversationContext(null);
    }
    return envelope;
  } on FormatException {
    return const AiConversationContext(null);
  }
}

AiCatalogContext retainedCatalogContext(
  AiCatalogContext prior,
  DateTime now, {
  int? focus,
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
  focus: focus,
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
  DateTime now,
) {
  if (turn.analysis.containsSensitiveData ||
      turn.analysis.isTransactionAttempt ||
      turn.intent.kind == AiIntentKind.outOfDomain) {
    return const AiConversationContext(null);
  }
  if (turn.retainAnchor &&
      turn.prior is AiCatalogContext &&
      result.recommendations.isEmpty &&
      turn.intent.kind == AiIntentKind.clarify) {
    return boundedContext(
      retainedCatalogContext(
        turn.prior! as AiCatalogContext,
        now,
        pending: AiContextPending.reference,
      ),
    );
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
          maxPrice: query.maxPrice,
          descending: query.sort == AiCatalogSort.priceDesc,
          extreme: query.extreme,
          includeUnavailable: query.includeUnavailable,
          requestedCount: turn.intent.requestedCount?.clamp(1, 50),
        ),
        preferences: turn.intent.preferences,
        refs: result.recommendations.map((m) => m.id.toLowerCase()).toList(),
        presented: result.recommendations.length.clamp(0, 5),
      ),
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
      );
    }
  }
  return const AiConversationContext(null);
}

String? _culinaryTopic(String text) {
  final match = RegExp(
    r'^(?:apa itu|apa arti|dari mana asal|darimana asal|jelaskan|bagaimana cara membuat)\s+([^?!.]+)[?!.]?$',
    caseSensitive: false,
  ).firstMatch(text.trim());
  final hint = match?.group(1)?.trim();
  return hint == null || !isSafeCulinaryTopic(hint) ? null : hint;
}
