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
    if (analysis.containsSensitiveData) {
      return (items: <AiMenuRecommendation>[], quota: await _getQuota(customerId));
    }
    final intent = parseCatalogIntent(analysis);
    final store = _store;
    if (intent != null) {
      if (store is! AiStructuredCatalogStore) {
        return (items: <AiMenuRecommendation>[], quota: await _getQuota(customerId));
      }
      final selection = intent.clarification == null ? await (store as AiStructuredCatalogStore).selectCatalog(intent) :
          AiCatalogSelection(items: const [], matchingCount: 0, clarification: intent.clarification);
      return (items: boundedCatalogCards(selection.items), quota: await _getQuota(customerId));
    }
    final results = await Future.wait([
      _store.searchCatalog(
        query: analysis.catalogQuery.isNotEmpty
            ? analysis.catalogQuery
            : query.trim(),
        maxPrice: analysis.maxBudget,
        includeUnavailable: analysis.includeUnavailable,
      ),
      _getQuota(customerId),
    ]);
    return (
      items: boundedCatalogCards(results[0] as List<AiMenuRecommendation>),
      quota: results[1] as AiQuotaSnapshot,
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
      return AiChatResult(
        status: AiResponseStatus.catalogFallback,
        reply:
            'Demi privasi dan keamanan data, informasi pribadi atau sensitif (seperti email, nomor telepon, atau kode rahasia) tidak dikirim ke layanan AI eksternal. Gunakan kata kunci menu biasa untuk mencari makanan di katalog.',
        recommendations: const [],
        isGeneralCulinary: false,
        isVerifiedCatalogData: true,
        hasUncertaintyNotice: false,
        fallbackUsed: true,
        fallbackReason: 'sensitive_input_blocked',
        quota: quotaBefore,
        providerEnabled: _config.enabled,
        providerModel: _config.model,
        appliedMaxBudget: analysis.maxBudget,
      );
    }

    final intent = parseCatalogIntent(analysis);
    if (intent != null) {
      return _deterministic(intent, analysis, quotaBefore);
    }
    final catalogMatches = analysis.isGeneralCulinaryQuery &&
            !analysis.isTransactionAttempt
        ? <AiMenuRecommendation>[]
        : boundedCatalogCards(await _store.searchCatalog(
      query: analysis.catalogQuery,
      maxPrice: analysis.maxBudget,
      includeUnavailable: analysis.includeUnavailable,
    ));

    if (analysis.isTransactionAttempt) {
      final reply = buildAiReadOnlyOrderReply(
        catalogMatches,
        maxBudget: analysis.maxBudget,
        requireUncertainty: analysis.isAllergenOrNutritionQuery,
      );
      return AiChatResult(
        status: AiResponseStatus.catalogFallback,
        reply: reply.text,
        recommendations: catalogMatches,
        isGeneralCulinary: false,
        isVerifiedCatalogData: true,
        hasUncertaintyNotice: reply.addedNotice,
        fallbackUsed: true,
        fallbackReason: 'read_only_transaction_boundary',
        quota: quotaBefore,
        providerEnabled: _config.enabled,
        providerModel: _config.model,
        appliedMaxBudget: analysis.maxBudget,
      );
    }

    final activation = _provider.checkActivation();
    if (!activation.isValid) {
      return _fallback(
        analysis: analysis,
        catalogMatches: catalogMatches,
        quota: quotaBefore,
        status: analysis.isGeneralCulinaryQuery
            ? AiResponseStatus.aiUnavailable
            : AiResponseStatus.catalogFallback,
        fallbackReason: activation.reasonCode,
      );
    }

    if (!_circuitBreaker.tryAcquireSlot()) {
      return _fallback(
        analysis: analysis,
        catalogMatches: catalogMatches,
        quota: quotaBefore,
        status: AiResponseStatus.aiUnavailable,
        fallbackReason: 'circuit_or_rpm_limited',
      );
    }

    final requestKind = analysis.isGeneralCulinaryQuery
        ? 'general_culinary'
        : 'catalog_chat';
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
        catalogMatches: catalogMatches,
        quota: reservation.quota,
        status: reservation.reason == 'user_quota_exhausted'
            ? AiResponseStatus.quotaExhausted
            : AiResponseStatus.aiUnavailable,
        fallbackReason: reservation.reason,
      );
    }

    final attemptId = reservation.attemptId!;
    final sentCandidates = analysis.isGeneralCulinaryQuery
        ? <AiMenuRecommendation>[]
        : safeProviderCandidates(catalogMatches);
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
          isGeneralCulinaryQuery: analysis.isGeneralCulinaryQuery,
          hasAllergenOrNutritionQuery: analysis.isAllergenOrNutritionQuery,
          includeUnavailable: analysis.includeUnavailable,
          catalogCandidates: sentCandidates,
        ),
      );

      final verifiedCards = await _store.verifyMenuCandidates(
        aiReply.recommendedMenuIds.where(sentIds.contains).toSet().toList(),
        maxPrice: analysis.maxBudget,
        includeUnavailable: analysis.includeUnavailable,
      );

      final finalCards = boundedCatalogCards(
        verifiedCards.where((item) => sentIds.contains(item.id)).toList(),
      );
      if (finalCards.isEmpty && !(analysis.isGeneralCulinaryQuery && aiReply.isGeneralCulinary)) {
        // No model-supplied claims can establish catalog facts.
        throw const AiProviderException(AiProviderErrorKind.invalidOutput,
          'Tidak ada rekomendasi provider yang dapat diverifikasi.');
      }
      final groundedText = finalCards.isNotEmpty
          ? buildGroundedRecommendationText(
              finalCards,
              aiReply.recommendationReasons,
              maxBudget: analysis.maxBudget,
            )
          : aiReply.replyText;
      if (finalCards.isEmpty && !isSafeGeneralProviderText(groundedText)) {
        throw const AiProviderException(
          AiProviderErrorKind.invalidOutput,
          'Respons kuliner mengandung informasi sensitif atau instruksi mencurigakan.',
        );
      }
      final safeReply = AiInputGuard.enforceFoodSafetyOutput(
        groundedText,
        requireUncertainty: analysis.isAllergenOrNutritionQuery ||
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
        catalogMatches: sentCandidates,
        quota: await _getQuota(customerId),
        status: AiResponseStatus.aiUnavailable,
        fallbackReason: error.kind.name,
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
        catalogMatches: sentCandidates,
        quota: await _getQuota(customerId),
        status: AiResponseStatus.aiUnavailable,
        fallbackReason: 'unexpected_provider_failure',
      );
    }
  }

  Future<AiChatResult> _deterministic(
    AiCatalogQuery intent, AiInputAnalysis analysis, AiQuotaSnapshot quota,
  ) async {
    final store = _store;
    try {
      if (store is! AiStructuredCatalogStore) {
        throw StateError('Structured catalog unavailable');
      }
      final selection = intent.clarification == null ? await (store as AiStructuredCatalogStore).selectCatalog(intent) :
          AiCatalogSelection(items: const [], matchingCount: 0, clarification: intent.clarification);
      final cards = boundedCatalogCards(selection.items);
      final scope = switch (intent.category) {
        'makanan' =>
          'kategori makanan yang dikenali (Makanan, Makanan Utama, Makanan Berat, Makanan Ringan, Camilan, Makanan Penutup)',
        null => 'menu',
        final category => 'kategori $category',
      };
      final text = selection.clarification ?? (cards.isEmpty
          ? 'Tidak ada menu yang dapat ditampilkan sesuai kriteria.'
          : intent.extreme
              ? 'Harga ${intent.sort == AiCatalogSort.priceDesc ? 'tertinggi' : 'terendah'} untuk $scope: Rp${cards.first.price}. '
                '${selection.tieCount > 1 ? 'Ada ${selection.tieCount} menu dengan harga yang sama. ' : ''}'
                'Menampilkan ${cards.length} dari ${selection.matchingCount} menu yang cocok.'
              : 'Menampilkan ${cards.length} dari ${selection.matchingCount} menu yang sesuai kriteria ($scope).');
      return AiChatResult(status: AiResponseStatus.catalogFallback,
        reply: 'Katalog nyata · Tanpa kuota AI. $text',
        recommendations: cards, isGeneralCulinary: false, isVerifiedCatalogData: true,
        hasUncertaintyNotice: false, fallbackUsed: true, fallbackReason: 'deterministic_catalog',
        quota: quota, providerEnabled: _config.enabled, providerModel: _config.model,
        appliedMaxBudget: analysis.maxBudget);
    } catch (_) {
      return AiChatResult(status: AiResponseStatus.aiUnavailable,
        reply: 'Pencarian katalog terstruktur belum tersedia. Tidak ada kuota AI yang dipakai.',
        recommendations: const [], isGeneralCulinary: false, isVerifiedCatalogData: false,
        hasUncertaintyNotice: false, fallbackUsed: true, fallbackReason: 'structured_catalog_unavailable',
        quota: quota, providerEnabled: _config.enabled, providerModel: _config.model,
        appliedMaxBudget: analysis.maxBudget);
    }
  }

  AiChatResult _fallback({
    required AiInputAnalysis analysis,
    required List<AiMenuRecommendation> catalogMatches,
    required AiQuotaSnapshot quota,
    required AiResponseStatus status,
    required String fallbackReason,
  }) => buildAiFallbackResponse(
    config: _config,
    analysis: analysis,
    catalogMatches: catalogMatches,
    quota: quota,
    status: status,
    fallbackReason: fallbackReason,
  );
}
