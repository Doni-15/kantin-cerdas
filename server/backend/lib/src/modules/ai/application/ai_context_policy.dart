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
/// Soft `preference_traits` are persisted strictly in v3 and degrade gracefully
/// in v1/v2 without losing hard constraints.
AiConversationContext boundedContext(
  AiSemanticState? state, {
  int version = 1,
}) {
  final safeVersion = version == 3
      ? 3
      : version == 2
      ? 2
      : 1;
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
  bool clearRefs = false,
  bool safety = false,
  bool resetSafetyScope = false,
  AiContextFilters? filters,
  List<String>? preferences,
  List<String>? preferenceTraits,
  AiContextPending pending = AiContextPending.none,
}) => AiCatalogContext(
  lastActiveAtMs: now.millisecondsSinceEpoch,
  safetyScope: resetSafetyScope ? safety : (safety || prior.safetyScope),
  pending: pending,
  mode: prior.mode,
  filters: filters ?? prior.filters,
  preferences: preferences ?? prior.preferences,
  preferenceTraits: preferenceTraits ?? prior.preferenceTraits,
  refs: clearRefs ? const [] : prior.refs,
  presented: clearRefs ? 0 : prior.presented,
  focus: clearRefs || clearFocus ? null : (focus ?? prior.focus),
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
  final safeVersion = version == 3
      ? 3
      : version == 2
      ? 2
      : 1;
  if (turn.analysis.containsSensitiveData ||
      turn.analysis.isTransactionAttempt ||
      turn.analysis.invalidBudget ||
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
        preferenceTraits: turn.intent.preferenceTraits,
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
  const retainableFailures = {
    'catalog_no_match',
    'clarification_required',
    'catalog_retrieval_unavailable',
    'structured_catalog_unavailable',
  };
  if (result.recommendations.isEmpty &&
      turn.intent.kind != AiIntentKind.culinary &&
      retainableFailures.contains(result.fallbackReason)) {
    final isTransientRetrievalFailure =
        result.fallbackReason == 'catalog_retrieval_unavailable' ||
        result.fallbackReason == 'structured_catalog_unavailable';
    if (turn.prior is AiCatalogContext) {
      final prior = turn.prior! as AiCatalogContext;
      // H2: Only treat as explicit scope change when the turn actually merged
      // with prior context (e.g., budgetOnly/correction/subjectRefinement) OR
      // when an unmerged fresh turn explicitly supplied new hard constraints.
      // Standalone absent-dish probes ("Cari sushi", "Ada sushi?") without new
      // hard constraints MUST retain prior intact instead of wiping it!
      final explicitFreshConstraint =
          !turn.mergedWithPrior &&
          (turn.analysis.maxBudget != null ||
              turn.analysis.minPrice != null ||
              (query?.category != null) ||
              (query?.excludeTerms.isNotEmpty ?? false) ||
              turn.analysis.availabilityMode !=
                  AiAvailabilityMode.orderableOnly);
      final scopeChanged =
          (turn.mergedWithPrior || explicitFreshConstraint) &&
          query != null &&
          (query.minPrice != prior.filters.minPrice ||
              query.maxPrice != prior.filters.maxPrice ||
              query.category != prior.filters.category ||
              query.stallName != prior.filters.stallName ||
              query.availabilityMode != prior.filters.availabilityMode ||
              !_sameStrings(query.excludeTerms, prior.filters.excludeTerms));
      if (scopeChanged) {
        final categoryOrStallChanged =
            query.category != prior.filters.category ||
            query.stallName != prior.filters.stallName;
        // H2: Never stitch stale prior.filters.keyword onto a failed category/
        // stall switch or fresh turn; only preserve keyword when unchanged.
        final safeKeyword =
            turn.mergedWithPrior &&
                !categoryOrStallChanged &&
                query.keyword == prior.filters.keyword
            ? prior.filters.keyword
            : '';
        // L4: Never trap follow-up turns in an unverified nonexistent stall.
        final safeStall =
            query.stallName != prior.filters.stallName &&
                !isTransientRetrievalFailure
            ? null
            : query.stallName;
        final updatedFilters = AiContextFilters(
          keyword: safeKeyword,
          category: query.category,
          stallName: safeStall,
          exactName: null,
          minPrice: query.minPrice,
          maxPrice: query.maxPrice,
          excludeTerms: query.excludeTerms,
          descending: query.sort == AiCatalogSort.priceDesc,
          extreme: query.extreme,
          availabilityMode: query.availabilityMode,
          requestedCount: turn.intent.requestedCount?.clamp(1, 50),
        );
        return boundedContext(
          retainedCatalogContext(
            prior,
            now,
            filters: updatedFilters,
            preferences: turn.intent.preferences,
            preferenceTraits: turn.intent.preferenceTraits,
            safety: turn.analysis.isAllergenOrNutritionQuery,
            resetSafetyScope: categoryOrStallChanged || explicitFreshConstraint,
            clearRefs: true,
            pending: AiContextPending.scope,
          ),
          version: safeVersion,
        );
      }
      // Absent-dish attempt or unresolved reference without hard-constraint
      // change: keep confirmed filters/preferences; clear stale refs only on
      // transient backend retrieval outage when not anchored to a reference.
      return boundedContext(
        retainedCatalogContext(
          prior,
          now,
          clearRefs: isTransientRetrievalFailure && !turn.retainAnchor,
          pending: turn.retainAnchor
              ? AiContextPending.reference
              : AiContextPending.scope,
        ),
        version: safeVersion,
      );
    }
    // Turn 1 (prior == null) with confirmed hard constraints parsed: never drop
    // confirmed budget/range/category/exclusions solely because retrieval failed
    // or an absent dish had 0 matches. Never persist unverified failed keyword
    // or unverified nonexistent stall name (L4).
    final confirmedMin = query?.minPrice ?? turn.analysis.minPrice;
    final confirmedMax = query?.maxPrice ?? turn.analysis.maxBudget;
    final confirmedCategory = query?.category;
    final confirmedStall = isTransientRetrievalFailure
        ? query?.stallName
        : null;
    final confirmedExcludes = query?.excludeTerms ?? const <String>[];
    final confirmedAvailability =
        query?.availabilityMode ?? turn.analysis.availabilityMode;
    final hasConfirmedConstraint =
        confirmedMin != null ||
        confirmedMax != null ||
        confirmedCategory != null ||
        confirmedStall != null ||
        confirmedExcludes.isNotEmpty ||
        confirmedAvailability != AiAvailabilityMode.orderableOnly;
    if (hasConfirmedConstraint && !turn.analysis.isAllergenOrNutritionQuery) {
      return boundedContext(
        AiCatalogContext(
          lastActiveAtMs: now.millisecondsSinceEpoch,
          safetyScope: turn.analysis.isAllergenOrNutritionQuery,
          pending: AiContextPending.scope,
          mode: turn.intent.kind == AiIntentKind.deterministic
              ? AiContextMode.list
              : AiContextMode.recommendation,
          filters: AiContextFilters(
            keyword: '',
            category: confirmedCategory,
            stallName: confirmedStall,
            exactName: null,
            minPrice: confirmedMin,
            maxPrice: confirmedMax,
            excludeTerms: confirmedExcludes,
            descending: query?.sort == AiCatalogSort.priceDesc,
            extreme: query?.extreme ?? false,
            availabilityMode: confirmedAvailability,
            requestedCount: turn.intent.requestedCount?.clamp(1, 50),
          ),
          preferences: turn.intent.preferences,
          preferenceTraits: turn.intent.preferenceTraits,
          refs: const [],
          presented: 0,
        ),
        version: safeVersion,
      );
    }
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

bool _sameStrings(List<String> a, List<String> b) =>
    a.length == b.length &&
    Iterable<int>.generate(a.length).every((i) => a[i] == b[i]);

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
