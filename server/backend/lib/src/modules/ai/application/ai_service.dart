import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_catalog_retrieval.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_intent_parser.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_catalog_prompt_safety.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_catalog_query.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_circuit_breaker.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_input_guard.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_response_builder.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider_config.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_store.dart';

class AiService {
  AiService({
    required AiStore store,
    required AiProvider provider,
    required AiProviderConfig config,
    AiCircuitBreaker? circuitBreaker,
    DateTime Function()? clock,
  }) : this._(
         store: store,
         provider: provider,
         config: config,
         circuitBreaker:
             circuitBreaker ??
             AiCircuitBreaker(
               failureThreshold: config.circuitBreakerThreshold,
               cooldown: config.circuitBreakerCooldown,
               rpmLimit: config.projectRpmLimit,
               clock: clock,
             ),
         clock: clock ?? DateTime.now,
       );

  AiService._({
    required this._store,
    required this._provider,
    required this._config,
    required this._circuitBreaker,
    required this._clock,
  });

  final AiStore _store;
  final AiProvider _provider;
  final AiProviderConfig _config;
  final AiCircuitBreaker _circuitBreaker;
  final DateTime Function() _clock;

  Future<AiQuotaSnapshot> _getQuota(String customerId) => _store.getQuotaStatus(
    customerId,
    dailyLimit: _config.dailyUserLimit,
    projectDailyCap: _config.projectDailyCap,
    now: _clock(),
  );

  Future<AiStatusSnapshot> getStatus(String customerId) async {
    final quota = await _getQuota(customerId);
    final activation = _provider.checkActivation();
    final breakerOpen = _circuitBreaker.isCircuitOpen;
    final ready = activation.isValid && !breakerOpen;
    return AiStatusSnapshot(
      providerEnabled: _config.enabled,
      providerReady: ready,
      model: _config.model,
      fallbackActive: !ready,
      reasonCode: breakerOpen ? 'circuit_open' : activation.reasonCode,
      reasonMessage: breakerOpen
          ? 'Layanan AI sedang dalam masa jeda perlindungan otomatis.'
          : activation.message,
      quota: quota,
    );
  }

  Future<({List<AiMenuRecommendation> items, AiQuotaSnapshot quota})>
  recommendCatalog(
    String customerId, {
    String query = '',
    int? maxBudget,
    bool includeUnavailable = false,
  }) async {
    final analysis = AiInputGuard.analyze(
      query,
      explicitMaxBudget: maxBudget,
      explicitIncludeUnavailable: includeUnavailable,
    );
    final intent = classifyAiIntent(analysis, catalogOnly: true);
    final quota = await _getQuota(customerId);
    final catalogQuery = intent.query;
    if (catalogQuery == null || intent.kind == AiIntentKind.clarify) {
      return (items: <AiMenuRecommendation>[], quota: quota);
    }
    final selection = await retrieveCatalog(_store, catalogQuery);
    return (
      items: boundedCatalogCards(
        selection.items
            .where((item) => matchesCatalogConstraints(item, catalogQuery))
            .toList(),
      ),
      quota: quota,
    );
  }

  Future<AiChatResult> chat(
    String customerId, {
    required String message,
    int? maxBudget,
    bool? includeUnavailable,
  }) async {
    final analysis = AiInputGuard.analyze(
      message,
      explicitMaxBudget: maxBudget,
      explicitIncludeUnavailable: includeUnavailable,
    );

    final quotaBefore = await _getQuota(customerId);

    if (analysis.containsSensitiveData) {
      final safeReply = AiInputGuard.enforceFoodSafetyOutput(
        'Demi privasi dan keamanan data, informasi pribadi atau sensitif (seperti email, nomor telepon, atau kode rahasia) tidak dikirim ke layanan AI eksternal. Gunakan kata kunci menu biasa untuk mencari makanan di katalog.',
        requireUncertainty: analysis.isAllergenOrNutritionQuery,
      );
      return AiChatResult(
        status: AiResponseStatus.catalogFallback,
        reply: safeReply.text,
        recommendations: const [],
        isGeneralCulinary: false,
        isVerifiedCatalogData: true,
        hasUncertaintyNotice: safeReply.addedNotice,
        fallbackUsed: true,
        fallbackReason: 'sensitive_input_blocked',
        quota: quotaBefore,
        providerEnabled: _config.enabled,
        providerModel: _config.model,
        appliedMaxBudget: analysis.maxBudget,
      );
    }

    final intent = classifyAiIntent(analysis);
    if (intent.kind == AiIntentKind.outOfDomain) {
      return _localReply(
        analysis,
        quotaBefore,
        'out_of_domain',
        'Aku bisa membantu mencari menu kantin dan menjawab pertanyaan seputar makanan atau minuman. Ada makanan yang ingin kamu cari?',
      );
    }
    if (intent.kind == AiIntentKind.clarify) {
      return _localReply(
        analysis,
        quotaBefore,
        'clarification_required',
        intent.clarification!,
      );
    }
    if (intent.kind == AiIntentKind.deterministic) {
      return _deterministic(
        intent.query!,
        analysis,
        quotaBefore,
        requestedCount: intent.requestedCount,
      );
    }
    if (intent.kind == AiIntentKind.transaction) {
      // Transaction requests never reserve quota or invoke the provider.
      final reply = buildAiReadOnlyOrderReply(
        const [],
        maxBudget: null,
        requireUncertainty: analysis.isAllergenOrNutritionQuery,
      );
      return _localReply(
        analysis,
        quotaBefore,
        'read_only_transaction_boundary',
        reply.text,
      );
    }

    final isCulinary = intent.kind == AiIntentKind.culinary;
    final query = intent.query;
    final AiCatalogSelection selection;
    try {
      selection = query == null
          ? const AiCatalogSelection(items: [], matchingCount: 0)
          : await retrieveRecommendationPool(
              _store,
              AiCatalogQuery(
                keyword: query.keyword,
                category: query.category,
                stallName: query.stallName,
                exactName: query.exactName,
                maxPrice: query.maxPrice,
                sort: query.sort,
                limit: 50,
                includeUnavailable: query.includeUnavailable,
              ),
              intent.preferences,
            );
    } catch (_) {
      return _fallback(
        analysis: analysis,
        catalogMatches: const [],
        quota: quotaBefore,
        status: AiResponseStatus.aiUnavailable,
        fallbackReason: 'catalog_retrieval_unavailable',
      );
    }
    if (selection.clarification != null) {
      return _localReply(
        analysis,
        quotaBefore,
        'clarification_required',
        selection.clarification!,
      );
    }
    final filtered = selection.items
        .where(
          (item) => query == null || matchesCatalogConstraints(item, query),
        )
        .toList();
    final catalogMatches = boundedCatalogCards(filtered);
    // The structured SQL count is exact for its own constraints. Exact-name
    // search applies a second DTO predicate; don't present a token-match count
    // as a count of exact-name matches if the candidate window is incomplete.
    final complete =
        selection.totalKnown &&
        selection.matchingCount <= selection.items.length;
    final total = !selection.totalKnown
        ? null
        : query?.exactName == null
        ? selection.matchingCount
        : complete
        ? filtered.length
        : null;
    final sentCandidates = isCulinary
        ? <AiMenuRecommendation>[]
        : safeProviderCandidates(catalogMatches);
    final requestedCount = intent.requestedCount;
    final outputLimit = (requestedCount ?? 5).clamp(1, 16).toInt();
    final fallbackCards = boundedCatalogCards(
      catalogMatches.take((requestedCount ?? 5).clamp(1, 50).toInt()).toList(),
    );
    if (!isCulinary && catalogMatches.isEmpty) {
      if (total == 0 &&
          query != null &&
          query.keyword.isNotEmpty &&
          query.exactName == null &&
          intent.preferences.isNotEmpty &&
          !analysis.isAllergenOrNutritionQuery) {
        return _localReply(
          analysis,
          quotaBefore,
          'clarification_required',
          'Belum ditemukan pilihan dari kata kunci yang diberikan. Apakah itu nama menu tertentu atau preferensi? Sebutkan nama menu atau anggaran yang diinginkan.',
        );
      }
      return _fallback(
        analysis: analysis,
        catalogMatches: const [],
        quota: quotaBefore,
        status: AiResponseStatus.catalogFallback,
        fallbackReason: total == 0
            ? 'catalog_no_match'
            : 'catalog_retrieval_unavailable',
        matchingCount: total,
        preferences: intent.preferences,
      );
    }
    // Catalog facts cannot establish allergen, ingredient, nutrition or
    // certification safety without verified data. Return an honest local
    // answer before provider activation, RPM acquisition and quota reservation.
    // General culinary education retains its existing provider route.
    if (!isCulinary && analysis.isAllergenOrNutritionQuery) {
      return _fallback(
        analysis: analysis,
        catalogMatches: fallbackCards,
        quota: quotaBefore,
        status: AiResponseStatus.catalogFallback,
        fallbackReason: 'catalog_food_safety',
        matchingCount: total,
        requestedCount: requestedCount,
      );
    }
    if (!isCulinary && sentCandidates.isEmpty) {
      return _fallback(
        analysis: analysis,
        catalogMatches: fallbackCards,
        quota: quotaBefore,
        status: AiResponseStatus.aiUnavailable,
        fallbackReason: 'no_safe_provider_candidates',
        matchingCount: total,
        preferences: intent.preferences,
      );
    }
    // A request for more cards than the provider can evaluate is served as a
    // clearly labelled catalog shortlist, not silently truncated AI success.
    if (!isCulinary && requestedCount != null && requestedCount > 16) {
      return _fallback(
        analysis: analysis,
        catalogMatches: fallbackCards,
        quota: quotaBefore,
        status: AiResponseStatus.catalogFallback,
        fallbackReason: 'catalog_large_result',
        matchingCount: total,
        preferences: intent.preferences,
        requestedCount: requestedCount,
      );
    }

    final activation = _provider.checkActivation();
    if (!activation.isValid) {
      return _fallback(
        analysis: analysis,
        catalogMatches: fallbackCards,
        matchingCount: total,
        preferences: intent.preferences,
        requestedCount: requestedCount,
        quota: quotaBefore,
        status: isCulinary
            ? AiResponseStatus.aiUnavailable
            : AiResponseStatus.catalogFallback,
        fallbackReason: activation.reasonCode,
      );
    }

    if (!_circuitBreaker.tryAcquireSlot()) {
      return _fallback(
        analysis: analysis,
        catalogMatches: fallbackCards,
        matchingCount: total,
        preferences: intent.preferences,
        requestedCount: requestedCount,
        quota: quotaBefore,
        status: AiResponseStatus.aiUnavailable,
        fallbackReason: 'circuit_or_rpm_limited',
      );
    }

    final requestKind = isCulinary ? 'general_culinary' : 'catalog_chat';
    final reservation = await _store.reserveCall(
      customerId,
      requestKind: requestKind,
      providerModel: _provider.modelName,
      dailyLimit: _config.dailyUserLimit,
      projectDailyCap: _config.projectDailyCap,
      now: _clock(),
    );

    if (!reservation.reserved || reservation.attemptId == null) {
      return _fallback(
        analysis: analysis,
        catalogMatches: fallbackCards,
        matchingCount: total,
        preferences: intent.preferences,
        requestedCount: requestedCount,
        quota: reservation.quota,
        status: reservation.reason == 'user_quota_exhausted'
            ? AiResponseStatus.quotaExhausted
            : AiResponseStatus.aiUnavailable,
        fallbackReason: reservation.reason,
      );
    }

    final attemptId = reservation.attemptId!;
    final sentIds = sentCandidates.map((item) => item.id).toSet();
    try {
      await _store.finalizeAttempt(
        customerId,
        attemptId: attemptId,
        status: 'dispatched',
      );

      final aiReply = await _provider.generateReply(
        AiProviderRequest(
          sanitizedPrompt: analysis.normalizedMessage,
          maxBudget: analysis.maxBudget,
          isGeneralCulinaryQuery: isCulinary,
          maxRecommendations: outputLimit,
          preferences: intent.preferences,
          hasAllergenOrNutritionQuery: analysis.isAllergenOrNutritionQuery,
          includeUnavailable: analysis.includeUnavailable,
          catalogCandidates: sentCandidates,
        ),
      );

      final requestedIds = aiReply.recommendedMenuIds
          .where(sentIds.contains)
          .toSet()
          .take(outputLimit)
          .toList();
      final verifiedCards = requestedIds.isEmpty
          ? <AiMenuRecommendation>[]
          : await _store.verifyMenuCandidates(
              requestedIds,
              maxPrice: analysis.maxBudget,
              includeUnavailable: analysis.includeUnavailable,
            );
      final verifiedById = {for (final item in verifiedCards) item.id: item};
      final finalCards = boundedCatalogCards(
        requestedIds
            .map((id) => verifiedById[id])
            .whereType<AiMenuRecommendation>()
            .where(
              (item) => query == null || matchesCatalogConstraints(item, query),
            )
            .toList(),
      );
      if (finalCards.isEmpty && !(isCulinary && aiReply.isGeneralCulinary)) {
        // No model-supplied claims can establish catalog facts.
        throw const AiProviderException(
          AiProviderErrorKind.invalidOutput,
          'Tidak ada rekomendasi provider yang dapat diverifikasi.',
          diagnosticCode: 'no_grounded_ids',
        );
      }
      final groundedText = finalCards.isNotEmpty
          ? buildGroundedRecommendationText(
              finalCards,
              aiReply.recommendationReasons,
              maxBudget: analysis.maxBudget,
              requestedCount: requestedCount,
              matchingCount: total,
              preferences: intent.preferences,
            )
          : aiReply.replyText;
      if (finalCards.isEmpty && !isSafeGeneralProviderText(groundedText)) {
        throw const AiProviderException(
          AiProviderErrorKind.invalidOutput,
          'Respons kuliner mengandung informasi sensitif atau instruksi mencurigakan.',
          diagnosticCode: 'response_general_guard',
        );
      }
      final safeReply = AiInputGuard.enforceFoodSafetyOutput(
        groundedText,
        requireUncertainty:
            analysis.isAllergenOrNutritionQuery ||
            (finalCards.isEmpty && aiReply.hasUncertaintyNotice),
      );

      await _store.finalizeAttempt(
        customerId,
        attemptId: attemptId,
        status: 'succeeded',
      );
      _circuitBreaker.recordSuccess();

      return AiChatResult(
        status: AiResponseStatus.aiResponse,
        reply: safeReply.text,
        recommendations: finalCards,
        isGeneralCulinary: aiReply.isGeneralCulinary && finalCards.isEmpty,
        isVerifiedCatalogData: finalCards.isNotEmpty,
        hasUncertaintyNotice: safeReply.addedNotice,
        fallbackUsed: false,
        fallbackReason: null,
        quota: reservation.quota,
        providerEnabled: _config.enabled,
        providerModel: _provider.modelName,
        appliedMaxBudget: analysis.maxBudget,
      );
    } on AiProviderException catch (error) {
      final attemptStatus = switch (error.kind) {
        AiProviderErrorKind.timeout ||
        AiProviderErrorKind.networkError => 'uncertain',
        AiProviderErrorKind.invalidOutput => 'invalid_output',
        _ => 'provider_error',
      };
      await _store.finalizeAttempt(
        customerId,
        attemptId: attemptId,
        status: attemptStatus,
      );
      _circuitBreaker.recordFailure(
        immediateOpen: error.kind == AiProviderErrorKind.rateLimited,
      );

      return _fallback(
        analysis: analysis,
        catalogMatches: await _revalidateFallback(
          sentCandidates,
          query,
          outputLimit,
        ),
        matchingCount: total,
        preferences: intent.preferences,
        requestedCount: requestedCount,
        quota: await _getQuota(customerId),
        status: AiResponseStatus.aiUnavailable,
        fallbackReason: error.diagnosticCode ?? error.kind.name,
      );
    } catch (_) {
      await _store.finalizeAttempt(
        customerId,
        attemptId: attemptId,
        status: 'uncertain',
      );
      _circuitBreaker.recordFailure();
      return _fallback(
        analysis: analysis,
        catalogMatches: await _revalidateFallback(
          sentCandidates,
          query,
          outputLimit,
        ),
        matchingCount: total,
        preferences: intent.preferences,
        requestedCount: requestedCount,
        quota: await _getQuota(customerId),
        status: AiResponseStatus.aiUnavailable,
        fallbackReason: 'unexpected_provider_failure',
      );
    }
  }

  AiChatResult _localReply(
    AiInputAnalysis analysis,
    AiQuotaSnapshot quota,
    String reason,
    String reply,
  ) {
    final safeReply = AiInputGuard.enforceFoodSafetyOutput(
      reply,
      requireUncertainty: analysis.isAllergenOrNutritionQuery,
    );
    return AiChatResult(
      status: AiResponseStatus.catalogFallback,
      reply: safeReply.text,
      recommendations: const [],
      isGeneralCulinary: false,
      isVerifiedCatalogData: false,
      hasUncertaintyNotice: safeReply.addedNotice,
      fallbackUsed: true,
      fallbackReason: reason,
      quota: quota,
      providerEnabled: _config.enabled,
      providerModel: _config.model,
      appliedMaxBudget: analysis.maxBudget,
    );
  }

  Future<List<AiMenuRecommendation>> _revalidateFallback(
    List<AiMenuRecommendation> candidates,
    AiCatalogQuery? query,
    int limit,
  ) async {
    if (query == null || candidates.isEmpty) return const [];
    try {
      final allowed = candidates.map((item) => item.id).toSet();
      final fresh = await _store.verifyMenuCandidates(
        allowed.toList(),
        maxPrice: query.maxPrice,
        includeUnavailable: query.includeUnavailable,
      );
      final byId = {for (final item in fresh) item.id: item};
      return boundedCatalogCards(
        candidates
            .map((old) => byId[old.id])
            .whereType<AiMenuRecommendation>()
            .where((item) => matchesCatalogConstraints(item, query))
            .take(limit)
            .toList(),
      );
    } catch (_) {
      return const [];
    }
  }

  Future<AiChatResult> _deterministic(
    AiCatalogQuery intent,
    AiInputAnalysis analysis,
    AiQuotaSnapshot quota, {
    int? requestedCount,
  }) async {
    try {
      final selection = await retrieveCatalog(
        _store,
        intent.exactName == null
            ? intent
            : AiCatalogQuery(
                keyword: intent.keyword,
                exactName: intent.exactName,
                category: intent.category,
                stallName: intent.stallName,
                maxPrice: intent.maxPrice,
                includeUnavailable: intent.includeUnavailable,
                sort: intent.sort,
                extreme: intent.extreme,
                limit: 50,
              ),
      );
      if (selection.clarification != null) {
        return _localReply(
          analysis,
          quota,
          'clarification_required',
          selection.clarification!,
        );
      }
      final filtered = selection.items
          .where((item) => matchesCatalogConstraints(item, intent))
          .toList();
      final cards = boundedCatalogCards(filtered.take(intent.limit).toList());
      final exactComplete =
          selection.totalKnown &&
          selection.matchingCount <= selection.items.length;
      final displaySelection = intent.exactName == null
          ? selection
          : AiCatalogSelection(
              items: filtered,
              matchingCount: exactComplete
                  ? filtered.length
                  : selection.matchingCount,
              tieCount: exactComplete && filtered.isNotEmpty
                  ? filtered
                        .where((item) => item.price == filtered.first.price)
                        .length
                  : 0,
              totalKnown: exactComplete,
            );
      final text = buildDeterministicCatalogText(
        intent,
        displaySelection,
        cards,
        requestedCount: requestedCount,
      );
      final safeReply = AiInputGuard.enforceFoodSafetyOutput(
        text,
        requireUncertainty: analysis.isAllergenOrNutritionQuery,
      );
      return AiChatResult(
        status: AiResponseStatus.catalogFallback,
        reply: safeReply.text,
        recommendations: cards,
        isGeneralCulinary: false,
        isVerifiedCatalogData: true,
        hasUncertaintyNotice: safeReply.addedNotice,
        fallbackUsed: true,
        fallbackReason: 'deterministic_catalog',
        quota: quota,
        providerEnabled: _config.enabled,
        providerModel: _config.model,
        appliedMaxBudget: analysis.maxBudget,
      );
    } catch (_) {
      final safeReply = AiInputGuard.enforceFoodSafetyOutput(
        'Pencarian katalog belum tersedia. Tidak ada kuota AI yang dipakai.',
        requireUncertainty: analysis.isAllergenOrNutritionQuery,
      );
      return AiChatResult(
        status: AiResponseStatus.aiUnavailable,
        reply: safeReply.text,
        recommendations: const [],
        isGeneralCulinary: false,
        isVerifiedCatalogData: false,
        hasUncertaintyNotice: safeReply.addedNotice,
        fallbackUsed: true,
        fallbackReason: 'structured_catalog_unavailable',
        quota: quota,
        providerEnabled: _config.enabled,
        providerModel: _config.model,
        appliedMaxBudget: analysis.maxBudget,
      );
    }
  }

  AiChatResult _fallback({
    required AiInputAnalysis analysis,
    required List<AiMenuRecommendation> catalogMatches,
    required AiQuotaSnapshot quota,
    required AiResponseStatus status,
    required String fallbackReason,
    int? matchingCount,
    List<String> preferences = const [],
    int? requestedCount,
  }) => buildAiFallbackResponse(
    config: _config,
    analysis: analysis,
    catalogMatches: catalogMatches,
    quota: quota,
    status: status,
    fallbackReason: fallbackReason,
    matchingCount: matchingCount,
    preferences: preferences,
    requestedCount: requestedCount,
  );
}
